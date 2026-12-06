module HoleReport exposing (json)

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
-- same function.
--
-- THE ENCODER IS HAND-WRITTEN (P-b S3): `Json.Encode` is not in the selfhost
-- corpus, so this module could not join the manifest while it imported one —
-- the driver would have needed elm/json to compile a module the compiler
-- compiles.  The TEXT it writes is `Json.Encode.encode 2`'s, byte for byte:
-- TestMain's `m1ReportRows` pin that layout (a two-space indent, one array
-- element per line, the empty report `[]`), so the artifact the sidecar carries
-- does not move when the producer does.  The shape is FIXED (an array of
-- objects with three known fields, one of them a two-integer array), which is
-- why a builder is enough and a general `Value` type is not needed.

import Elm.Syntax.Range exposing (Range)
import Type.Representation as Rep exposing (Type)
import Type.Synthesize as Synth


{-| The report as JSON TEXT — the `.types.json` sidecar's whole content and the
`typesJson` string the `--stage` lane embeds in `M1Types.elm`.
-}
json : List ( String, Range, Type ) -> String
json holes =
    case holes of
        [] ->
            -- `Json.Encode.encode 2` renders an empty list as `[]`, not as
            -- `[\n]`: the elements are what get one line each.
            "[]"

        _ ->
            "[\n" ++ ByteString.join ",\n" (List.map holeText holes) ++ "\n]"


-- One entry at the array's indent (two spaces); `range` is the one nested
-- array, so its elements and its closing bracket carry the next indent.
holeText : ( String, Range, Type ) -> String
holeText ( name, range, ty ) =
    ByteString.join "\n"
        [ "  {"
        , "    \"name\": " ++ jsonString name ++ ","
        , "    \"range\": ["
        , "      " ++ ByteString.fromInt range.start.row ++ ","
        , "      " ++ ByteString.fromInt range.start.column
        , "    ],"
        , "    \"type\": " ++ jsonString (Synth.renderType ty)
        , "  }"
        ]


jsonString : String -> String
jsonString s =
    "\"" ++ ByteString.join "" (List.map jsonChar (ByteString.toList s)) ++ "\""


-- `Json.Encode.string`'s escaping, which for a JSON string is the set every
-- encoder agrees on: the quote and the backslash, the five characters with a
-- short spelling, and `\u00XX` for the rest of the control range.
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


-- `\u00XX` with LOWERCASE digits, which is what `JSON.stringify` (and so
-- `Json.Encode.string`) writes for a control character.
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
