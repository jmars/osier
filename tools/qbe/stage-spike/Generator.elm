module Generator exposing (main)

-- STAGE 1 of the staging spike (handoff-stage-spike).  This program is the
-- GENERATOR: its entry RETURNS THE SOURCE TEXT of a small stage-2 program and
-- writes the same text, raw, to $STAGE2_OUT.  Nothing else crosses the stage
-- boundary -- no tree, no store, no equation set -- so the stage-2 compile
-- below has to go through the ordinary parse + typecheck front end from
-- scratch.  That is the property the spike exists to measure.
--
-- The emitted stage-2 program is a real one, not a toy: an UNROLLED
-- SPECIALIZATION (`pow5`, the multiplication chain built here from a factor
-- list) plus a GENERATED GADT dispatch table (the `readAfter` arms below are
-- emitted one per constructor of a row-indexed witness type), so the stage-2
-- re-typecheck has to run the row-GADT refinement machinery -- the branch-local
-- equation store -- and not just HM.
--
-- Determinism: the text is a pure function of the constants in this file
-- (String.join over fixed literals and a fixed arm list), so two runs must
-- produce byte-identical files.  The script asserts that with sha256.


type Msg
    = Wrote


main =
    Platform.program { init = init, update = update, subscriptions = \_ -> Sub.none }


-- The model is the emitted TEXT itself (so the entry really does "return the
-- source text"); the write to $STAGE2_OUT is the same bytes on disk.  A missing
-- STAGE2_OUT writes to "" and Io.writeFile swallows the failure, which is why
-- the script asserts the FILE, never this program's exit status.
init () =
    let
        text =
            emitStage2
    in
    ( text
    , Task.perform (\_ -> Wrote)
        (Task.andThen
            (\path -> Io.writeFile path text)
            (Io.getenv "STAGE2_OUT")
        )
    )


update msg model =
    case msg of
        Wrote ->
            ( model, Cmd.none )



-- THE EMITTED STAGE-2 PROGRAM -------------------------------------------------


-- THE TEXT AS AN ENTRY RESULT (`--lane interp`).  The interpreter lane has no
-- file I/O at all (its host surface is stubs), so the text leaves it the way
-- every value leaves that lane: as the entry's RESULT, printed by the runtime's
-- own value printer.  `main` below still writes the raw bytes for the node and
-- native lanes; this entry is the same `emitStage2`, called directly.
text : String
text =
    emitStage2


emitStage2 : String
emitStage2 =
    joinAll
        [ "module Stage2 exposing (main)\n"
        , "\n"
        , "-- GENERATED TEXT (stage 2 of the staging spike).  This file was\n"
        , "-- produced by the stage-1 program Generator.elm, which emitted the\n"
        , "-- unrolled `pow5` body and the `readAfter` dispatch arms below.\n"
        , "\n"
        , "\n"
        , "type Event from to\n"
        , "    = Unlock : Event {} { closed : Int }\n"
        , "    | Open : Event { closed : Int } { open : Int }\n"
        , "    | Close : Event { open : Int } { closed : Int }\n"
        , "    | Lock : Event { closed : Int } {}\n"
        , "\n"
        , "\n"
        , "-- The GADT MATCH: `to` is refined per branch, so the arm reads the\n"
        , "-- field that the transition PRODUCES.  A checker that only ran HM\n"
        , "-- would have no reason to accept these reads.\n"
        , "--\n"
        , "-- The RECORD comes FIRST on purpose: with the witness first, the\n"
        , "-- checker has already fixed `to` from the constructor's result index\n"
        , "-- and then refuses to unify it with the literal (MEASURED: \"cannot\n"
        , "-- unify a with {closed:Int}\").  That is a property of this checker,\n"
        , "-- not of staging -- the text below is the shape it accepts.\n"
        , "readAfter : type from to. { to | n : Int } -> Event from to -> String\n"
        , "readAfter rec ev =\n"
        , "    case ev of\n"
        , emitArms arms
        , "\n"
        , "\n"
        , "-- THE UNROLLED SPECIALIZATION: pow-5, body emitted from a factor list.\n"
        , "pow5 : Int -> Int\n"
        , "pow5 x =\n"
        , "    "
        , powBody factors
        , "\n"
        , "\n"
        , "main : String\n"
        , "main =\n"
        , "    String.fromInt (pow5 3) ++ \":\" ++ readAfter { n = 7, closed = 42 } Close\n"
        ]


-- One arm per constructor of the row-indexed witness.  `field` is the field
-- the branch's refinement makes visible: `to` for Unlock/Open/Close (rows with
-- a closed/open payload) and the OPEN row's `n` for Lock (`to` = {}).
type alias Arm =
    { ctor : String
    , tag : String
    , field : String
    }


arms : List Arm
arms =
    [ { ctor = "Unlock", tag = "unlock", field = "closed" }
    , { ctor = "Open", tag = "open", field = "open" }
    , { ctor = "Close", tag = "close", field = "closed" }
    , { ctor = "Lock", tag = "lock", field = "n" }
    ]


emitArms : List Arm -> String
emitArms list =
    case list of
        [] ->
            ""

        arm :: rest ->
            joinAll
                [ "        "
                , arm.ctor
                , " ->\n            \""
                , arm.tag
                , ":\" ++ String.fromInt rec."
                , arm.field
                , "\n"
                , emitArms rest
                ]


factors : List Int
factors =
    [ 1, 2, 3, 4, 5 ]


powBody : List Int -> String
powBody list =
    case list of
        [] ->
            "1"

        _ :: [] ->
            "x"

        _ :: rest ->
            "x * " ++ powBody rest


-- `String.join ""` is NOT usable on the interpreter lane (MEASURED, w42): there
-- the joined string's data pointer is the LAST chunk's, so a 12-byte join
-- prints as the last piece plus NULs (`"cccc\0\0\0\0\0\0\0\0"` for
-- `String.join "" [ "aaaa", "bbbb", "cccc" ]`).  `++` (String.append) is exact
-- on both lanes, including a 40-piece 1520-byte chain, so the text is built
-- with the same `++` recursion as `powBody` above.
joinAll : List String -> String
joinAll list =
    case list of
        [] ->
            ""

        x :: rest ->
            x ++ joinAll rest
