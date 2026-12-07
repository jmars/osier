module Lsp exposing (main)

-- THE OSIER LANGUAGE SERVER, STAGE 3 (the front end on the SPAWNED session).
-- An OSIER program on the CEK/effect host (`Platform.program`): it speaks LSP
-- JSON-RPC over stdio byte-exactly, writes each document to a temp file and
-- hands the PATH to ONE check-server child that it started at boot and keeps
-- for the whole session (S3's seat: Io.spawn / Io.ask / Io.stdinReady).
--
-- WHY THE READER LOOKS LIKE THIS — each shape below is a filed wall (the
-- F-items in the unit's report), not a preference:
--   * the effect host's stdin seats are LINE-oriented (Io.readLine: stopped at
--     0x0A, CR kept, and EOF answers the SAME empty string as a blank line) and
--     BYTE-oriented (the prim `readByte stdin`: exactly one byte, -1 at EOF).  A
--     Content-Length frame is byte-counted, so it is read with `readByte` — the
--     line seat CANNOT delimit it: MEASURED, a line-reader sits one frame behind
--     because a body that does not end at 0x0A never finishes a line.
--   * the peer is ONE spawned child (S3's `Io.spawn`, the F-E seat), so a
--     request is one `Io.ask` round trip: write `Q<path>` + newline to the
--     child's stdin, read ONE line of its stdout.  The per-request path (one
--     `Io.exec` per keystroke, ~39 s of corpus check each time) stays behind
--     OSIER_LSP_PER_REQUEST=1 as the documented fallback.
--   * a `Platform.program` has no quiet exit: Rt.main prints the final MODEL on
--     stdout and then exits 0 (osier-compiler/runtime-roots.mid, the program
--     arm).  The model here is "" and the gate knows those three bytes are
--     there; the last frame of the session is still byte-exact.
--
-- COALESCING: a client sends one `didChange` per keystroke, so a burst can
-- arrive while one check is in flight.  The front end DRAINS every frame
-- already sitting on stdin (`Io.stdinReady`, a zero-timeout poll) while it
-- belongs to the same document — the latest text wins — and only THEN writes
-- the temp file and spends ONE `Io.ask` on the result (write-before-drain was
-- MEASURED wrong: the peer hashed the first edit of the burst).  The first
-- frame that is not that document is CARRIED in the continuation and handled
-- after the answer, so nothing is dropped and the client's order is unchanged.
--
-- The state machine is CONTINUATION-PASSING: the reader/check/responder chain
-- is one Task that never completes until `exit`, and the reader's state lives
-- in the chain's closures, never in the model (the model is printed at exit).

type Msg
    = Ended


-- THE SESSION: the spawned peer's pid (0 = none: per-request mode or a spawn
-- that failed), the peer's path, THIS process's temp file, and which mode.
type alias Sess =
    { pid : Int
    , peer : String
    , tmp : String
    , perRequest : Bool
    }


main =
    Platform.program { init = init, update = update, subscriptions = \_ -> Sub.none }


init () =
    ( "", Task.perform (\_ -> Ended) (boot ()) )


update msg model =
    ( model, Cmd.none )


-- ============================== THE BOOT ==============================
-- One spawn for the whole session, BEFORE the first frame is read, so the
-- check server's one-off corpus load overlaps the client's own `initialize`
-- instead of the first keystroke (the plan's Q2/R2).
boot _ =
    Task.andThen
        (\mode -> Task.andThen (\peer -> bootWith mode peer) (Io.getenv "OSIER_LSP_MOCK"))
        (Io.getenv "OSIER_LSP_PER_REQUEST")


bootWith mode peer =
    Task.andThen
        (\pid ->
            let
                s =
                    { pid = pid
                    , peer = peer
                    , tmp = tmpPath pid
                    , perRequest = mode == "1"
                    }
            in
            if s.perRequest || peer == "" then
                readFrame s ""

            else
                Task.andThen (\child -> readFrame { s | pid = child } "") (Io.spawn (planFor peer))
        )
        Io.getpid


-- ============================ THE FRAME READER ============================
-- BYTE-WISE, NOT LINE-WISE, and that is MEASURED rather than chosen: an earlier
-- version of this file read the frame with Io.readLine, and the gate caught it
-- one frame BEHIND — a Content-Length body that does not end at 0x0A cannot
-- finish a line, so the frame only completed when the NEXT frame's bytes
-- arrived.  Io.readLine is LINE-oriented (and answers "" at EOF, the same as a
-- blank line).  The byte prim `readByte stdin` reads exactly ONE byte and
-- answers -1 at EOF, so the frame boundary is exact and the EOF signal is real;
-- the price is one read(2) per byte, filed as the read-N seat requirement.
--
-- `readFrameBody` answers ONE body (or "" at EOF) and DISPATCHES NOTHING, which
-- is what lets the coalescer drain frames without answering them.

readFrame sess carry =
    Task.andThen (\body -> if body == "" then finish () else handleFrame sess carry body) (readFrameBody ())


readFrameBody _ =
    let
        hdr = headerText []
    in
    if hdr == "" then
        -- EOF at a frame boundary: the client is gone (or sent `exit`).
        Task.succeed ""

    else
        let
            need = contentLength hdr
        in
        if need <= 0 then
            -- no usable Content-Length: nothing can delimit the frame, so
            -- resynchronise on the next header block.
            readFrameBody ()

        else
            Task.succeed (readN need [])


-- The header block, as text, terminator included.  "" means EOF before a byte.
headerText acc =
    let
        b = readByte stdin
    in
    if b < 0 then
        bytesToString (reverse acc)

    else if b == 10 && endsHeader (b :: acc) then
        bytesToString (reverse (b :: acc))

    else
        headerText (b :: acc)


-- The last three bytes read (newest first) closed an empty line: 0A 0A, or
-- 0A 0D 0A (that is "\n\n" / "\n\r\n" / the tail of "\r\n\r\n").
endsHeader acc =
    case acc of
        10 :: 10 :: _ ->
            True

        10 :: 13 :: 10 :: _ ->
            True

        _ ->
            False


contentLength : String -> Int
contentLength hdr =
    contentLengthLines (ByteString.split "\n" hdr)


contentLengthLines lines =
    case lines of
        [] ->
            -1

        line :: rest ->
            if ByteString.startsWith "content-length:" (ByteString.toLower line) then
                digitsOf (ByteString.dropLeft 15 line)

            else
                contentLengthLines rest


digitsOf : String -> Int
digitsOf s =
    foldl
        (\c acc ->
            let
                b = Char.toCode c
            in
            if b >= 48 && b <= 57 then
                acc * 10 + (b - 48)

            else
                acc
        )
        0
        (ByteString.toList s)


-- Exactly n bytes off stdin.  EOF before n delivers the bytes already read
-- (the truncation is the front end's to report, not to hang on).
readN n acc =
    if n <= 0 then
        bytesToString (reverse acc)

    else
        let
            b = readByte stdin
        in
        if b < 0 then
            bytesToString (reverse acc)

        else
            readN (n - 1) (b :: acc)


-- ============================== THE DISPATCH ==============================

handleFrame sess carry body =
    let
        sc = scanBody body
    in
    if sc.method == "initialize" then
        thenContinue sess carry (frame (response sc.id capabilities))

    else if sc.method == "shutdown" then
        thenContinue sess carry (frame (response sc.id "null"))

    else if sc.method == "exit" then
        finish ()

    else if sc.method == "textDocument/didOpen" then
        checkDocument sess carry sc

    else if sc.method == "textDocument/didChange" then
        checkDocument sess carry sc

    else if sc.method == "textDocument/didClose" then
        if sc.uri == "" then
            readFrame sess carry

        else
            thenContinue sess carry (frame (diagNotification sc.uri "[]"))

    else if sc.id == "" then
        -- `initialized`, `$/...`: notifications are answered with silence.
        -- A body that is not an object at all is a JSON-RPC parse error.
        if startsBrace body then
            readFrame sess carry

        else
            thenContinue sess carry (frame (errorResponse "null" -32700 "parse error"))

    else
        thenContinue sess carry (frame (errorResponse sc.id -32601 "method not found"))


-- `thenContinue` writes ONE ALREADY-FRAMED payload (every caller passes
-- `frame ...`), then handles the CARRIED frame if there is one, else reads the
-- next one.  The carry exists so a coalescer's drain never loses a frame it
-- read but did not answer.
thenContinue sess carry framed =
    Task.andThen
        (\_ ->
            if carry == "" then
                readFrame sess ""

            else
                handleFrame sess "" carry
        )
        (Io.writeString framed)


-- One document in, one diagnostics line out.  THE TEMP FILE IS WRITTEN LAST,
-- with the FINAL text: coalescing happens first (below), because a file
-- written before the drain holds the FIRST edit of the burst while the ask
-- names the last — MEASURED: every burst answered with the first document's
-- digest until the write moved after the coalescer.
checkDocument sess carry sc =
    if not sc.hasText then
        readFrame sess carry

    else if sess.perRequest then
        -- THE FALLBACK (OSIER_LSP_PER_REQUEST=1): one `Io.exec` per request —
        -- the landed S1 path.  Correct, and it pays the corpus check every
        -- time (~39 s MEASURED); it is what a peer without a session mode (or
        -- a spawn that failed) falls back to.
        if sess.peer == "" then
            thenContinue sess carry (frame (diagNotification sc.uri (failed "no check server: OSIER_LSP_MOCK is unset")))

        else
            Task.andThen (\_ -> perRequestRun sess carry sc) (Io.writeFile sess.tmp sc.text)

    else if sess.pid == 0 then
        -- NO SESSION (the boot spawn failed, or a previous one died): try ONE
        -- fresh spawn on this request, so a transient failure does not brick
        -- the server for the rest of the session; if it fails again, say so by
        -- name instead of silently returning no diagnostics.
        Task.andThen
            (\child ->
                if child == 0 then
                    thenContinue sess carry (frame (diagNotification sc.uri (failed "check server: could not start (Io.spawn answered 0)")))

                else
                    coalesce { sess | pid = child } carry sc
            )
            (Io.spawn (planFor sess.peer))

    else
        coalesce sess carry sc


perRequestRun sess carry sc =
    Task.andThen (\r -> afterCheck sess carry sc r) (Io.exec (execPlanFor sess.peer sess.tmp))


-- DRAIN, THEN ASK: while a frame is already waiting on stdin and it is the
-- SAME document, take its text (the latest edit wins) and look again.  The
-- first frame that is not ours stops the drain and rides the carry.
coalesce sess carry sc =
    Task.andThen
        (\ready ->
            if ready then
                Task.andThen (\body -> coalesceNext sess carry sc body) (readFrameBody ())

            else
                askPeer sess carry sc
        )
        Io.stdinReady


coalesceNext sess carry sc body =
    if body == "" then
        -- EOF while draining: the client closed didn't, the stream is over.
        finish ()

    else
        let
            next = scanBody body
        in
        if (next.method == "textDocument/didChange" || next.method == "textDocument/didOpen") && next.hasText && next.uri == sc.uri then
            coalesce sess carry { sc | text = next.text }

        else
            -- NOT ours to merge: keep it for after the answer (never dropped,
            -- and the order the client sees is unchanged).
            askPeer sess body sc


askPeer sess carry sc =
    Task.andThen (\_ -> askPeerGo sess carry sc) (Io.writeFile sess.tmp sc.text)


askPeerGo sess carry sc =
    Task.andThen (\answer -> afterAsk sess carry sc answer) (Io.ask sess.pid ("Q" ++ sess.tmp))


afterAsk sess carry sc answer =
    if answer == "" then
        -- THE CHILD IS GONE (EOF on its stdout): report it by name and mark the
        -- session dead so the next document tries a fresh spawn instead of
        -- failing forever.
        thenContinue { sess | pid = 0 } carry (frame (diagNotification sc.uri (failed "check server: the session ended (EOF)")))

    else if isArrayText answer then
        thenContinue sess carry (frame (diagNotification sc.uri (stripEnds answer)))

    else
        thenContinue sess carry (frame (diagNotification sc.uri (failed ("check server: answer is not a JSON array: " ++ ByteString.left 80 answer))))


afterCheck sess carry sc ( code, out, err ) =
    let
        diags =
            if out == "" then
                failed ("check server: rc " ++ String.fromInt code ++ " " ++ err)

            else if isArrayText out then
                stripEnds out

            else
                failed ("check server: answer is not a JSON array: " ++ ByteString.left 80 out)
    in
    thenContinue sess carry (frame (diagNotification sc.uri diags))


-- The peer's answer is spliced into the frame verbatim, so it must BE an array
-- before it is spliced: a peer that printed a refusal, a log line or half a
-- document with rc 0 would otherwise put invalid JSON on the wire and the
-- client would drop the whole frame.  The same test tools/lsp/check-server
-- makes at its own door, on the front end's side of the same contract.
isArrayText : String -> Bool

isArrayText raw =
    let
        s = stripEnds raw

        n = ByteString.length s
    in
    n >= 2 && charCode s 0 == 91 && charCode s (n - 1) == 93


finish _ =
    quit ()


quit _ =
    Task.map (\_ -> Ended) Io.quit


tmpPath : Int -> String
tmpPath pid =
    "/tmp/osier-lsp-" ++ String.fromInt pid
-- ============================ THE JSON SCANNER ============================
-- A minimal, escape-aware scan for the four members this protocol needs.  It
-- is deliberately not a general parser: the values of the keys it captures are
-- skipped whole (so `"text": "...\"uri\":..."` can never be read as a key),
-- and the last occurrence of a member wins (a full-sync client sends one
-- `contentChanges` entry).

type alias Scan =
    { id : String
    , method : String
    , uri : String
    , text : String
    , hasText : Bool
    }


scanBody : String -> Scan

scanBody body =
    scanGo body 0 (ByteString.length body) { id = "", method = "", uri = "", text = "", hasText = False }


scanGo : String -> Int -> Int -> Scan -> Scan

scanGo body i n acc =
    if i >= n then
        acc

    else if charCode body i == 34 then
        let
            key = Tuple.first (readString body i n)

            after = Tuple.second (readString body i n)

            k = skipWs body after n
        in
        if k < n && charCode body k == 58 then
            let
                v = skipWs body (k + 1) n

                e = valueEnd body v n
            in
            if isKey key then
                -- a captured member: skip its value whole, so no byte of it can
                -- ever be read as a key (a document's own "text": "..." text
                -- is the case this exists for).
                scanGo body e n (storeKey key (ByteString.slice v e body) (valueText body v n) acc)

            else
                -- any other member: scan INSIDE its value — an object or an
                -- array is where the members this protocol needs actually live
                -- (`params`, `contentChanges`).
                scanGo body v n acc

        else
            scanGo body after n acc

    else
        scanGo body (i + 1) n acc


isKey : String -> Bool

isKey key =
    key == "id" || key == "method" || key == "uri" || key == "text"


storeKey : String -> String -> String -> Scan -> Scan

storeKey key raw unesc acc =
    if key == "id" then
        -- verbatim, quotes and escapes included: echoing it back cannot
        -- re-escape anything wrongly.
        { acc | id = raw }

    else if key == "method" then
        { acc | method = unesc }

    else if key == "uri" then
        { acc | uri = unesc }

    else if key == "text" then
        { acc | text = unesc, hasText = True }

    else
        acc


valueText : String -> Int -> Int -> String

valueText body v n =
    if v < n && charCode body v == 34 then
        Tuple.first (readString body v n)

    else
        ByteString.slice v (valueEnd body v n) body


valueEnd : String -> Int -> Int -> Int

valueEnd body v n =
    if v < n && charCode body v == 34 then
        stringEnd body (v + 1) n

    else
        tokenEnd body v n


stringEnd : String -> Int -> Int -> Int

stringEnd body i n =
    if i >= n then
        i

    else if charCode body i == 92 then
        stringEnd body (i + 2) n

    else if charCode body i == 34 then
        i + 1

    else
        stringEnd body (i + 1) n


tokenEnd : String -> Int -> Int -> Int

tokenEnd body i n =
    let
        b = charCode body i
    in
    if i >= n then
        i

    else if b == 44 || b == 125 || b == 93 || b == 32 || b == 10 || b == 13 || b == 9 then
        i

    else
        tokenEnd body (i + 1) n


skipWs : String -> Int -> Int -> Int

skipWs body i n =
    if i >= n then
        i

    else
        let
            b = charCode body i
        in
        if b == 32 || b == 10 || b == 13 || b == 9 then
            skipWs body (i + 1) n

        else
            i


startsBrace : String -> Bool

startsBrace body =
    let
        i = skipWs body 0 (ByteString.length body)
    in
    i < ByteString.length body && charCode body i == 123


-- readString: the UNESCAPED value of the JSON string starting at index i (the
-- opening quote), and the index just past the closing quote.
readString : String -> Int -> Int -> ( String, Int )

readString s i n =
    unescape s (i + 1) n [] (i + 1)


unescape : String -> Int -> Int -> List String -> Int -> ( String, Int )

unescape s i n pieces start =
    if i >= n then
        ( String.concat (reverse pieces), n )

    else if charCode s i == 34 then
        ( String.concat (reverse (ByteString.slice start i s :: pieces)), i + 1 )

    else if charCode s i == 92 then
        let
            esc = escapeAt s i n
        in
        unescape s
            (Tuple.second esc)
            n
            (Tuple.first esc :: ByteString.slice start i s :: pieces)
            (Tuple.second esc)

    else
        unescape s (i + 1) n pieces start


escapeAt : String -> Int -> Int -> ( String, Int )

escapeAt s i n =
    let
        e = charCode s (i + 1)
    in
    if e == 117 then
        let
            hi = hexAt s (i + 2) n
        in
        if Tuple.first hi < 0 then
            -- a malformed \u: drop the escape, keep scanning
            ( "", i + 2 )

        else if Tuple.first hi >= 55296 && Tuple.first hi <= 56319 then
            -- a high surrogate: a following low surrogate is ONE code point
            if i + 7 < n && charCode s (i + 6) == 92 && charCode s (i + 7) == 117 then
                let
                    lo = hexAt s (i + 8) n
                in
                if Tuple.first lo >= 56320 && Tuple.first lo <= 57343 then
                    ( String.fromChar
                        (Char.fromCode
                            (65536 + (Tuple.first hi - 55296) * 1024 + (Tuple.first lo - 56320))
                        )
                    , i + 12
                    )

                else
                    ( String.fromChar (Char.fromCode (Tuple.first hi)), i + 6 )

            else
                ( String.fromChar (Char.fromCode (Tuple.first hi)), i + 6 )

        else
            ( String.fromChar (Char.fromCode (Tuple.first hi)), i + 6 )

    else
        ( escapeByte e, i + 2 )


-- A Char IS its UTF-8 sequence (Prelude's code-point model), so Char.fromCode
-- is the whole encoder: 10 is one byte, 233 is two, an astral pair is four.
escapeByte : Int -> String

escapeByte e =
    if e == 110 then
        String.fromChar (Char.fromCode 10)

    else if e == 114 then
        String.fromChar (Char.fromCode 13)

    else if e == 116 then
        String.fromChar (Char.fromCode 9)

    else if e == 98 then
        String.fromChar (Char.fromCode 8)

    else if e == 102 then
        String.fromChar (Char.fromCode 12)

    else if e == 34 then
        "\""

    else if e == 92 then
        "\\"

    else if e == 47 then
        "/"

    else
        String.fromChar (Char.fromCode e)


hexAt : String -> Int -> Int -> ( Int, Int )

hexAt s i n =
    let
        a = hexByte s i n

        b = hexByte s (i + 1) n

        c = hexByte s (i + 2) n

        d = hexByte s (i + 3) n
    in
    if a < 0 || b < 0 || c < 0 || d < 0 then
        ( -1, i + 4 )

    else
        ( a * 4096 + b * 256 + c * 16 + d, i + 4 )


hexByte : String -> Int -> Int -> Int

hexByte s i n =
    if i >= n then
        -1

    else
        let
            b = charCode s i
        in
        if b >= 48 && b <= 57 then
            b - 48

        else if b >= 97 && b <= 102 then
            b - 87

        else if b >= 65 && b <= 70 then
            b - 55

        else
            -1


-- ============================== THE WRITERS ==============================

frame : String -> String

frame body =
    "Content-Length: " ++ String.fromInt (ByteString.length body) ++ "\r\n\r\n" ++ body


response : String -> String -> String

response idJson resultJson =
    "{\"jsonrpc\":\"2.0\",\"id\":" ++ idJson ++ ",\"result\":" ++ resultJson ++ "}"


errorResponse : String -> Int -> String -> String

errorResponse idJson code message =
    "{\"jsonrpc\":\"2.0\",\"id\":"
        ++ idJson
        ++ ",\"error\":{\"code\":"
        ++ String.fromInt code
        ++ ",\"message\":"
        ++ jsonString message
        ++ "}}"


capabilities : String

capabilities =
    "{\"capabilities\":{\"textDocumentSync\":1,\"positionEncoding\":\"utf-16\"}}"


diagNotification : String -> String -> String

diagNotification uri diags =
    "{\"jsonrpc\":\"2.0\",\"method\":\"textDocument/publishDiagnostics\",\"params\":{\"uri\":"
        ++ jsonString uri
        ++ ",\"diagnostics\":"
        ++ diags
        ++ "}}"


failed : String -> String

failed message =
    "[{\"range\":{\"start\":{\"line\":0,\"character\":0},\"end\":{\"line\":0,\"character\":0}},\"severity\":1,\"source\":\"osier\",\"message\":"
        ++ jsonString message
        ++ "}]"


jsonString : String -> String

jsonString s =
    "\"" ++ jsonEscape s ++ "\""


jsonEscape : String -> String

jsonEscape s =
    jsonEscapeGo s 0 (ByteString.length s) [] 0


jsonEscapeGo : String -> Int -> Int -> List String -> Int -> String

jsonEscapeGo s i n pieces start =
    if i >= n then
        String.concat (reverse (ByteString.slice start n s :: pieces))

    else
        let
            b = charCode s i
        in
        if b == 34 then
            jsonEscapeGo s (i + 1) n (ByteString.slice start i s :: "\\\"" :: pieces) (i + 1)

        else if b == 92 then
            jsonEscapeGo s (i + 1) n (ByteString.slice start i s :: "\\\\" :: pieces) (i + 1)

        else if b < 32 then
            jsonEscapeGo s (i + 1) n (ByteString.slice start i s :: ("\\u00" ++ hex2 b) :: pieces) (i + 1)

        else
            jsonEscapeGo s (i + 1) n pieces start


hex2 : Int -> String

hex2 b =
    hexDigit (b // 16) ++ hexDigit (b - (b // 16) * 16)


hexDigit : Int -> String

hexDigit d =
    if d < 10 then
        String.fromChar (Char.fromCode (48 + d))

    else
        String.fromChar (Char.fromCode (87 + d))


stripEnds : String -> String

stripEnds s =
    let
        n = ByteString.length s
    in
    if n == 0 then
        s

    else if charCode s (n - 1) == 10 then
        stripEnds (ByteString.slice 0 (n - 1) s)

    else if charCode s (n - 1) == 13 then
        stripEnds (ByteString.slice 0 (n - 1) s)

    else
        s


-- ============================ THE CHECK PLANS =============================
-- The Shen TAGGED-LIST exec plan (Runtime.elm's tCons/tStr/tSym/tNil), one
-- nesting level per builder (plan -> chain list -> pipeline list -> cmd).
--
-- TWO plans, one per mode:
--   * The SESSION plan is ONE argv word: the check-server launcher, whose
--     stdin/stdout the host wires to pipes (Io.spawn).  No `sh -c`: the
--     launcher is an executable script, and a shell in the middle would add a
--     process whose stdin the child's EOF would never reach.
--   * The PER-REQUEST plan is S1's: `sh -c '"$0" "$1"' <peer> <tmp>` keeps the
--     peer path and the temp path unquoted by us.

planFor : String -> List String

planFor peer =
    Plan.cons (chainFor peer) Plan.nil


chainFor : String -> List String

chainFor peer =
    Plan.cons (Plan.sym "seq") (Plan.cons (Plan.cons (cmdFor peer) Plan.nil) Plan.nil)


cmdFor : String -> List String

cmdFor peer =
    Plan.cons (argvFor peer) (Plan.cons Plan.nil (Plan.cons Plan.nil Plan.nil))


argvFor : String -> List String

argvFor peer =
    Plan.cons (Plan.str peer) Plan.nil


execPlanFor : String -> String -> List String

execPlanFor peer tmp =
    Plan.cons (execChainFor peer tmp) Plan.nil


execChainFor : String -> String -> List String

execChainFor peer tmp =
    Plan.cons (Plan.sym "seq") (Plan.cons (Plan.cons (execCmdFor peer tmp) Plan.nil) Plan.nil)


execCmdFor : String -> String -> List String

execCmdFor peer tmp =
    Plan.cons (execArgvFor peer tmp) (Plan.cons Plan.nil (Plan.cons Plan.nil Plan.nil))


execArgvFor : String -> String -> List String

execArgvFor peer tmp =
    Plan.cons (Plan.str "sh")
        (Plan.cons (Plan.str "-c")
            (Plan.cons (Plan.str "\"$0\" \"$1\"")
                (Plan.cons (Plan.str peer) (Plan.cons (Plan.str tmp) Plan.nil))
            )
        )
