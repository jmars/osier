module LspCheck exposing
    ( corpus
    , diagnostics
    , failure
    )

{-| LspCheck — the CHECK SERVER's pure half: one document's source text and the
precomputed corpus environment become ONE JSON array of LSP diagnostics.

WHY IT IS A COMPILER SOURCE AND NOT A `tools/` MODULE: the diagnostics it
reports are the compiler's OWN. The structured errors live one level below the
public doors (every public door returns a rendered `String`): `Elm.Parser.parseToFile`
gives `List Parser.DeadEnd` ({row, col, problem}: Parser.elm:39-43),
`Type.Infer.inferUnit` gives `Type.Error.TypeError` ({range, summary, detail}:
Type/Error.elm:20-25), and `Type.Check.checkBuiltins` gives the corpus `Env`
(Check.elm:92). This module composes exactly those, so it must be compiled into
the compiler's own group (the selfhost manifest's sources) — it is the check
server of `handoff-osier-lsp-plan` §4 shape B, whose Elm half is a
long-lived Osier process (LspServer.elm).

THE PIPELINE IS THE COMPILER'S, NOT A SECOND ONE: `LspServer` calls `corpus`
ONCE per process, and `diagnostics` per request is `Type.Check.checkUserGroup`'s
single-file case spelled with its own two lines (Check.elm:185-189): lift the
file, merge ITS declarations into the corpus env, infer the unit. The parity
oracle (tools/lsp/parity.py) is what keeps this honest against `run.js`.

NO `Json.Encode` AT THIS TIER: elm/json is a dependency of `elm make`'s build
(src/Main.elm imports it), but it is NOT in the selfhost corpus — `Json.Encode`
is absent from Type.Builtins and HoleReport.elm hand-writes its encoder for
exactly that reason (HoleReport.elm:24-31). So this encoder is hand-written too,
and it copies HoleReport's `jsonString` escaping byte for byte: the set every
encoder agrees on, and `\u00XX` for the rest of the control range.

THE ARRAY IS ONE LINE, ALWAYS: a newline in a message is JSON-escaped by
`jsonString`, so a caller may frame the array by line (LspServer's session mode)
or strip a trailing line (tools/lsp/check-server, the per-request launcher).

POSITIONS: the parser's rows/columns are 1-based and LSP's are 0-based, so the
encoder converts both. The ROW converts by subtracting one; the CHARACTER does
NOT, because the parser's column unit is NOT LSP's: under the native runtime a
column is a BYTE offset into its row (MEASURED — the same source read by
`node run.js` and by this server reports 12 and 15 for the identifier after one
`😀`, and 12 and 13 after one `é`: the native numbers are the byte counts, the
node numbers the code-point counts; the parser's two surrogate arms that could
have made it code-point based are unreachable, because they test a ONE-BYTE
slice for a code point above U+FFFF). The front end advertises
`positionEncoding: "utf-16"` (tools/lsp/Lsp.elm), so the encoder converts the
byte column to UTF-16 CODE UNITS against the document text itself: one unit per
code point, two for every code point above U+FFFF. For a line whose prefix is
ASCII — every parity fixture but the falsifier — bytes and units agree and the
conversion is the identity.

-}

import Elm.Parser
import Elm.Syntax.Range exposing (Range)
import Frontend.Lift as Lift
import Mid.Module as MidModule
import Parser
import Type.Check as Check
import Type.Env as Env exposing (Env)
import Type.Error exposing (TypeError)
import Type.Infer as Infer


{-| One reported problem, in the two units the encoder needs: the compiler's
own 1-based range and the text `Type.Error.render` would print after its
`type error at R:C: ` prefix (so `run.js`'s text and this message are one
string apart, and the parity runner compares them exactly).
-}
type alias Diagnostic =
    { range : Range
    , severity : Int
    , message : String
    }


{-| THE CORPUS: parse every corpus source and check it, ONCE per process.
`Mid.Module.parseAll` is the parser door that renders its refusal with the
problem's own text (Module.elm:57-94), so a broken corpus is a named startup
failure rather than a silent empty environment.
-}
corpus : List String -> Result String Env
corpus sources =
    case MidModule.parseAll sources of
        Err msg ->
            Err msg

        Ok files ->
            case Check.checkBuiltins files of
                Err msg ->
                    Err msg

                Ok builtins ->
                    Ok builtins.env


{-| The diagnostics for ONE document against the corpus environment, as the
JSON array that belongs inside `textDocument/publishDiagnostics`. Parse errors
first (a source that does not parse has no type error to report); otherwise the
ONE type error `Type.Infer` raises — the checker stops at its first failing
unit and a unit yields one error (the plan's F7).

THE TEXT TRAVELS WITH THE DIAGNOSTICS because the encoder needs it: the
parser's column is a byte offset and LSP's is a UTF-16 code-unit offset, so the
conversion is a walk of the row's own bytes (see `characterAt`).
-}
diagnostics : Env -> String -> String
diagnostics env text =
    encode text (check env text)


{-| The array a caller that cannot answer at all gets: ONE diagnostic at the
document's first position carrying the reason. It is a well-formed LSP answer,
so a client sees a reason instead of a hang — and an Osier program has no
stderr seat to put it on (Runtime.elm's Task set has one write effect).
-}
failure : String -> String
failure reason =
    encode ""
        [ { range = { start = { row = 1, column = 1 }, end = { row = 1, column = 2 } }
          , severity = 1
          , message = "check server: " ++ reason
          }
        ]


check : Env -> String -> List Diagnostic
check env text =
    case Elm.Parser.parseToFile text of
        Err deadEnds ->
            List.map deadEndDiagnostic deadEnds

        Ok file ->
            let
                lifted =
                    Lift.liftFile file

                env0 =
                    Env.merge env (Env.collectFile lifted)
            in
            case Infer.inferUnit env0 lifted of
                Err err ->
                    [ typeDiagnostic err ]

                Ok _ ->
                    []


deadEndDiagnostic : Parser.DeadEnd -> Diagnostic
deadEndDiagnostic de =
    { range =
        { start = { row = de.row, column = de.col }
        , end = { row = de.row, column = de.col + 1 }
        }
    , severity = 1
    , message = problemText de.problem
    }


{-| `Mid.Module.parseProblemText`'s rendering (Module.elm:97-141), duplicated
because that function is module-private: the parity runner compares this text
against `run.js`'s own `parse error at row R column C: <this>` line, and only
the constructors the parity fixture set exercises are pinned by it.
-}
problemText : Parser.Problem -> String
problemText problem =
    case problem of
        Parser.Expecting str ->
            "expected " ++ str

        Parser.ExpectingInt ->
            "expected an integer"

        Parser.ExpectingHex ->
            "expected hexadecimal digits"

        Parser.ExpectingOctal ->
            "expected octal digits"

        Parser.ExpectingBinary ->
            "expected binary digits"

        Parser.ExpectingFloat ->
            "expected a float"

        Parser.ExpectingNumber ->
            "expected a number"

        Parser.ExpectingVariable ->
            "expected a variable"

        Parser.ExpectingSymbol str ->
            "expected `" ++ str ++ "`"

        Parser.ExpectingKeyword keyword ->
            "expected keyword `" ++ keyword ++ "`"

        Parser.ExpectingEnd ->
            "unexpected input after the expression"

        Parser.UnexpectedChar ->
            "unexpected character"

        Parser.Problem message ->
            message

        Parser.BadRepeat ->
            "repetition"


{-| `Type.Error.render`'s message half (Error.elm:47-60): the summary, then the
detail on following lines when there is one, and NOT the `type error at R:C: `
prefix — the position travels in `range`, which is where a client wants it.
-}
typeDiagnostic : TypeError -> Diagnostic
typeDiagnostic err =
    { range = nonEmpty err.range
    , severity = 1
    , message =
        err.summary
            ++ (if err.detail == "" then
                    ""

                else
                    "\n" ++ err.detail
               )
    }


{-| LSP requires a non-empty range; the checker can raise an error at a
zero-width node. The end is widened by one column, never moved backwards.
-}
nonEmpty : Range -> Range
nonEmpty range =
    if
        (range.end.row > range.start.row)
            || (range.end.row == range.start.row && range.end.column > range.start.column)
    then
        range

    else
        { start = range.start
        , end = { row = range.start.row, column = range.start.column + 1 }
        }


-- ============================ encoding ============================


encode : String -> List Diagnostic -> String
encode text diagnostics_ =
    "[" ++ ByteString.join "," (List.map (diagnosticText text) diagnostics_) ++ "]"


diagnosticText : String -> Diagnostic -> String
diagnosticText text diagnostic =
    ByteString.join ""
        [ "{\"range\":{\"start\":"
        , positionText text diagnostic.range.start
        , ",\"end\":"
        , positionText text diagnostic.range.end
        , "},\"severity\":"
        , ByteString.fromInt diagnostic.severity
        , ",\"source\":\"osier\",\"message\":"
        , jsonString diagnostic.message
        , "}"
        ]


-- 1-based compiler row -> 0-based LSP line; 1-based BYTE column -> 0-based
-- UTF-16 code-unit character (the document text is what makes the second one
-- possible; see the module doc).
positionText : String -> { row : Int, column : Int } -> String
positionText text location =
    ByteString.join ""
        [ "{\"line\":"
        , ByteString.fromInt (location.row - 1)
        , ",\"character\":"
        , ByteString.fromInt (characterAt text location.row location.column)
        , "}"
        ]


{-| The 0-based UTF-16 code-unit offset of the parser's 1-based byte column
within `row`: walk to the row's first byte, take the `column - 1` bytes before
the position as a code-point list, and charge one unit per code point and two
above U+FFFF (which is exactly `String.length` in the JSON-RPC units an editor
counts, with the SAME astral rule the parser's own surrogate arms aim at).

A row the text does not have (a failure array carries no text at all) falls back
to the column itself, which is what the ASCII case computes anyway — a total
function instead of a crash on a range past the end.
-}
characterAt : String -> Int -> Int -> Int
characterAt text row column =
    let
        start =
            rowStart text row

        -- the row's own bytes only: a column past the row's end (an `end` one
        -- past the last char, say) must not charge the NEXT row's characters
        end =
            min (start + (column - 1)) (rowEnd text start)
    in
    if start < 0 || column <= 1 then
        max 0 (column - 1)

    else
        List.foldl
            (\c units ->
                if Char.toCode c >= 65536 then
                    units + 2

                else
                    units + 1
            )
            0
            (String.toList (ByteString.slice start end text))


{-| The byte offset of `row`'s first byte (1-based rows, `\n` is the only line
break the parser counts), or -1 when the text has fewer rows.
-}
rowStart : String -> Int -> Int
rowStart text row =
    rowStartGo text 0 (ByteString.length text) row


rowStartGo : String -> Int -> Int -> Int -> Int
rowStartGo text i n remaining =
    if remaining <= 1 then
        i

    else if i >= n then
        -1

    else if charCode text i == 10 then
        rowStartGo text (i + 1) n (remaining - 1)

    else
        rowStartGo text (i + 1) n remaining


{-| The byte offset of the `\n` that ends the row starting at `start`, or the
text's length when it is the last row.
-}
rowEnd : String -> Int -> Int
rowEnd text start =
    rowEndGo text start (ByteString.length text)


rowEndGo : String -> Int -> Int -> Int
rowEndGo text i n =
    if i >= n then
        n

    else if charCode text i == 10 then
        i

    else
        rowEndGo text (i + 1) n


jsonString : String -> String
jsonString s =
    "\"" ++ ByteString.join "" (List.map jsonChar (ByteString.toList s)) ++ "\""


-- `Json.Encode.string`'s escaping (HoleReport.elm:75-110, the same table).
jsonChar : Char -> String
jsonChar c =
    if c == '"' then
        "\\\""

    else if c == '\\' then
        "\\\\"

    else if c == '\n' then
        "\\n"

    else if c == '\r' then
        "\\r"

    else if c == '\t' then
        "\\t"

    else if c == Char.fromCode 8 then
        "\\b"

    else if c == Char.fromCode 12 then
        "\\f"

    else if Char.toCode c < 32 then
        "\\u" ++ hex4 (Char.toCode c)

    else
        ByteString.fromChar c


hex4 : Int -> String
hex4 n =
    let
        m =
            modBy 65536 n
    in
    ByteString.fromList
        [ hexDigit (m // 4096)
        , hexDigit (modBy 16 (m // 256))
        , hexDigit (modBy 16 (m // 16))
        , hexDigit (modBy 16 m)
        ]


hexDigit : Int -> Char
hexDigit d =
    if d < 10 then
        Char.fromCode (48 + d)

    else
        Char.fromCode (87 + d)
