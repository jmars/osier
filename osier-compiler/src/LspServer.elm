module LspServer exposing (main)

{-| LspServer — the CHECK SERVER of the Osier language server (`handoff-osier-lsp-plan`
§4 shape B, stage S2): the compiler's front end in a native Osier process, with
the corpus environment held in its MODEL.

TWO WAYS IN, one answer. The answer is always ONE JSON array of LSP diagnostics
(LspCheck.diagnostics), stripped of framing:

1. PER REQUEST — the S1 front end's original contract: `<this program>
   <document path>`, the array on stdout, exit. One `Io.exec` per request, so the
   client points `OSIER_LSP_MOCK` at tools/lsp/check-server, which is the
   launcher this mode needs (the by-name driver's entry argument, AOTRUN_ARGV=1,
   and the model line stripped — see that script). THE COST IS THE FINDING: this
   mode pays the corpus check per invocation (~40 s MEASURED), and S3's seat
   (Io.spawn/Io.ask, the F-E gap closed in osier-compiler/runtime-effect.mid) is
   what let the front end stop using it: mode 2 below is now the default.

2. AS A SESSION — the plan's S2 shape: one process, one request line per answer.
   `Q<path>` in, the array + newline out; an empty line is end-of-stream (the
   effect host maps EOF to "", the plan's F2). The corpus check happens ONCE, in
   `init`, and costs ~40 s of cold start; after it a request is ~20 ms.

THE MODEL HOLDS THE CORPUS, and that is the unit's dogfood: `Type.Check.checkBuiltins`
over the nine corpus files runs ONCE, and the resulting `Env` lives in the model
across the whole session, through every collect. It is reachable only through
the host lane's registered slot array (runtime-effect.mid: `Rt.hostRun` stores
the model in slot 0 and registers the array before the first store), so the
collector must keep it alive and must move nothing it points at — a non-moving
collector is what that costs (handoff-js-gc-plan D2/D4).

WHY THE MODEL BECOMES `Done` AT END OF STREAM: `Rt.main` prints the final model
after the effect loop and a LAMBDA does not print (`Rt.pvV`'s tag-6 arm dies by
name, runtime-literals.mid:1271-1272). A model still carrying the `Env` would be
walked record by record at exit — through every scheme, into lambdas — so the
last transition DROPS the corpus and leaves a nullary constructor to print
(`[vector 1]`, one line). That trailing line is the driver's, not this protocol's
(the plan's F4/F-F); the per-request launcher strips it.

-}

import LspCheck
import Type.Env as Env exposing (Env)


type Model
    = Live Env
    | Done


type Msg
    = CorpusLoaded (Result String Env)
    | Finished
    | GotLine String


main =
    Runtime.program
        { init = init
        , update = update
        , subscriptions = \_ -> ()
        }


-- ============================ the session ============================


init () =
    case Runtime.argv () of
        path :: _ ->
            -- ONE DOCUMENT, ONE ANSWER (the S1 contract, above).
            ( Done, Task.perform (\_ -> Finished) (lspOneShot path) )

        [] ->
            ( Done, Task.perform CorpusLoaded lspLoadCorpus )


update msg model =
    case msg of
        CorpusLoaded loaded ->
            case loaded of
                Err reason ->
                    -- A corpus that does not check is a STARTUP failure, not a
                    -- per-request one: say so once and stop reading, instead of
                    -- answering every line with the same complaint.
                    ( Done, Task.perform (\_ -> Finished) (Io.writeString (LspCheck.failure reason ++ "\n")) )

                Ok env ->
                    ( Live env, Task.perform GotLine Io.readLine )

        Finished ->
            ( Done, Cmd.none )

        GotLine line ->
            case model of
                Done ->
                    ( Done, Cmd.none )

                Live env ->
                    if line == "" then
                        ( Done, Cmd.none )

                    else
                        ( Live env, Task.perform GotLine (lspStep env line) )


-- ============================ per request ============================


{-| `Io.readFile` maps a failed open to "" (the host's documented arm) and ""
parses as an empty document — a missing path would be reported as a parse error
at 1:1. One STAT keeps the answer about the file that is not there.

EVERY ANSWER ENDS WITH A NEWLINE: the driver's model print follows the last
write WITHOUT one, so an unterminated array would glue the model onto it
(`[...][vector 1]` — MEASURED) and the launcher's line filter would hand the
front end a broken frame.
-}
lspOneShot : String -> Runtime.Task x ()
lspOneShot path =
    Task.andThen
        (lspEmitting path)
        (lspLoadCorpus)


lspEmitting : String -> Result String Env -> Runtime.Task x ()
lspEmitting path corpusResult =
    case corpusResult of
        Err reason ->
            Task.andThen (\_ -> Io.quit) (Io.writeString (LspCheck.failure reason ++ "\n"))

        Ok env ->
            Task.andThen
                (\st ->
                    if st.isFile then
                        Task.andThen
                            (\text -> Task.andThen (\_ -> Io.quit) (Io.writeString (LspCheck.diagnostics env text ++ "\n")))
                            (Io.readFile path)

                    else
                        Task.andThen (\_ -> Io.quit) (Io.writeString (LspCheck.failure ("no such file: " ++ path) ++ "\n"))
                )
                (Io.stat path)


-- ============================ one session request ============================


{-| Answer ONE request line, then read the next one: the round trip is one task
chain, so a client that writes one line and waits always sees its answer before
the server blocks on stdin again.
-}
lspStep : Env -> String -> Runtime.Task x String
lspStep env line =
    case lspPath line of
        Err reason ->
            lspAnswerThenRead (LspCheck.failure reason)

        Ok path ->
            Task.andThen
                (\st ->
                    if st.isFile then
                        Task.andThen
                            (\text -> lspAnswerThenRead (LspCheck.diagnostics env text))
                            (Io.readFile path)

                    else
                        lspAnswerThenRead (LspCheck.failure ("no such file: " ++ path))
                )
                (Io.stat path)


lspPath : String -> Result String String
lspPath line =
    if ByteString.startsWith "Q" line then
        Ok (ByteString.dropLeft 1 line)

    else
        Err ("bad request line, expected Q<path>: " ++ line)


lspAnswerThenRead : String -> Runtime.Task x String
lspAnswerThenRead answer =
    Task.andThen (\_ -> Io.readLine) (Io.writeString (answer ++ "\n"))


-- ============================ the corpus ============================


{-| `ELMC_ROOT` is the repo root (NativeMain's env contract); unset or empty
means the plain relative `osier-compiler`, i.e. the process CWD is the repo
root.
-}
lspLoadCorpus : Runtime.Task x (Result String Env)
lspLoadCorpus =
    Task.andThen
        (\root ->
            Task.map (lspCorpusAt root) (Task.sequence (List.map Io.readFile (lspCorpusPaths root)))
        )
        (Io.getenv "ELMC_ROOT")


{-| A CORPUS THAT DOES NOT CHECK NAMES THE DIRECTORY IT WAS READ FROM: the host
maps a failed open to "" (the same arm as above), so a wrong CWD or a missing
ELMC_ROOT reads nine EMPTY files and the parser's complaint is `parse error at
row 1 column 1` with no path anywhere in it (NativeMain.elm:536-568's
measurement, the same trap one level up).
-}
lspCorpusAt : String -> List String -> Result String Env
lspCorpusAt root texts =
    case LspCheck.corpus texts of
        Err reason ->
            Err ("corpus " ++ lspCorpusRoot root ++ ": " ++ reason)

        Ok env ->
            Ok env


lspCorpusPaths : String -> List String
lspCorpusPaths root =
    List.map (\p -> lspCorpusRoot root ++ "/" ++ p)
        ([ "src/Prelude.elm", "src/Runtime.elm" ]
            ++ List.map (\f -> "core-libs/" ++ f) lspCoreLibs
        )


lspCoreLibs : List String
lspCoreLibs =
    [ "Dict.elm", "Set.elm", "Maybe.elm", "Result.elm"
    , "Tuple.elm", "JsArray.elm", "Array.elm", "Str.elm"
    ]


lspCorpusRoot : String -> String
lspCorpusRoot root =
    if root == "" then
        "osier-compiler"

    else
        root ++ "/osier-compiler"
