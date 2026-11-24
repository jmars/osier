{- THE EXPANSION STEP'S ENTRY POINT (handoff expand): a plain-Elm PORT module
that expands a whole tree of modules in one process, so `elm make` can run over
the expanded copy while `src/` keeps its Osier-only syntax.

The engine is `src/Expand.elm`; this module is only the I/O shell — the
filesystem lives on the node side (`tools/elm-make-expanded.sh`), because a
`Platform.worker` cannot read or write files and this module must not grow a
second reason to exist.

  in   flags: [{ path, text }]        — every module to expand, path verbatim
  out  port:  [{ path, text, error }] — text = the expanded source, or "" with
                                        `error` set to the front end's refusal

BOOTSTRAP FLOOR INVARIANT — STANDING RULE. This module and everything in its
import graph (`Expand.elm`, `Elm/Parser/*`, `Elm/Syntax/*`, `ParserFast`, …)
must stay INTERSECTION-GRAMMAR FOREVER: plain Elm only, no `let*`, no `let+`,
no `.< … >.`, no `>>`. It is what lifts the two-grammar wall for the rest of
`src/`, so it can never use the syntax it expands — `expand.js` would then
have to be built by itself (deadlock).

TWO-STEP DISCIPLINE — STANDING RULE. A new Osier-only form lands its parser
support FIRST; `src/` adopts it in a LATER commit. `expand.js` is built from the
previous tree's parser and cannot know a form introduced in the same tree as its
first `src/` use.
-}

port module ExpandMain exposing (main)

import Expand
import Platform


type alias InFile =
    { path : String
    , text : String
    }


type alias OutFile =
    { path : String
    , text : String
    , error : String
    }


port filesOut : List OutFile -> Cmd msg


main : Program (List InFile) () ()
main =
    Platform.worker
        { init = \files -> ( (), filesOut (List.map expandOne files) )
        , update = \_ model -> ( model, Cmd.none )
        , subscriptions = \_ -> Sub.none
        }


expandOne : InFile -> OutFile
expandOne file =
    case Expand.expand file.text of
        Ok text ->
            { path = file.path, text = text, error = "" }

        Err message ->
            { path = file.path, text = "", error = message }
