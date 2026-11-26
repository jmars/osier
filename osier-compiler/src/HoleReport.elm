module HoleReport exposing (encode, json)

-- HoleReport — M1 U3: THE REPORTING CHANNEL's renderer.
--
-- The checker's closed annotation holes (`CheckedUnit.inferredHoles`) become
-- the JSON M2's route generator consumes, in ONE place, so the in-process
-- surface, the `<output>.types.json` sidecar and the `--stage` lane's
-- `M1Types.elm` cannot disagree about a type or its rendering.
--
-- THE SHAPE (one entry per CLOSED hole, in declaration order):
--
--     [ { "name": "M.handle", "range": [4, 10], "type": "{user:String} -> String" } ]
--
-- `range` is the `_` node's OWN start position, `[row, column]`; `type` is
-- `Type.Synthesize.renderType`'s rendering — the SAME renderer the diagnostics
-- use, so the reported type and the error's type are one rendering and cannot
-- drift.
--
-- WHY THIS MODULE AND NOT `Main.elm`: the JSON must be FAIL-ABLE — a TestMain
-- row pins it — and `Main.elm` is a `port module` whose entry the tests must
-- not drag in. `HoleReport` is pure, so both the driver and the suite call the
-- same function. It is deliberately NOT in the selfhost manifest: the compiler
-- does not consume its own report, so this file is not part of the seed (the
-- `src/Main.elm` precedent).

import Elm.Syntax.Range exposing (Range)
import Json.Encode as JE
import Type.Representation as Rep exposing (Type)
import Type.Synthesize as Synth


{-| The report as a JSON value — what `Main.elm` puts in the emit payload's
`types` array (per group, as TEXT: the sidecar's bytes are produced HERE, not
by a second renderer on the JS side).
-}
encode : List ( String, Range, Type ) -> JE.Value
encode holes =
    JE.list encodeHole holes


{-| The report as JSON TEXT — the `.types.json` sidecar's whole content and the
`typesJson` string the `--stage` lane embeds in `M1Types.elm`.
-}
json : List ( String, Range, Type ) -> String
json holes =
    JE.encode 2 (encode holes)


encodeHole : ( String, Range, Type ) -> JE.Value
encodeHole ( name, range, ty ) =
    JE.object
        [ ( "name", JE.string name )
        , ( "range", JE.list JE.int [ range.start.row, range.start.column ] )
        , ( "type", JE.string (Synth.renderType ty) )
        ]
