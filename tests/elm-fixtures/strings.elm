module Strings exposing (..)

-- M3 gate: string ops end-to-end — escape decoding to raw bytes, the DUAL
-- string layers (String.* counts CODE POINTS, ByteString.* counts BYTES),
-- cn concat, fromInt rendering (cn ""), elm/core's String.concat, and the
-- code-point index/slice/toList seats on a non-ASCII literal.

line =
    String.append "a\nb" "\tq"


main =
    let
        -- "héllo" is 5 CODE POINTS and 6 UTF-8 BYTES; escapes decode at
        -- compile time, so line = a \n b \t q -> 5 of each.
        l1 =
            String.length "héllo"

        b1 =
            ByteString.length "héllo"

        l2 =
            String.length line

        b2 =
            ByteString.length line

        joined =
            Prelude.join ", " [ "x", "y", "z" ]

        -- elm/core's `String.concat` IS `String.join ""`.  The S5 residue fix
        -- repointed the alias row from the LIST `concat` (which refused this
        -- expression `cannot unify List a with String`) to Prelude.stringConcat;
        -- the empty list pins that the element type is String, not a free var.
        concatenated =
            String.append (String.concat [ "a", "b", "c" ]) (String.concat [])

        -- THE CODE-POINT SURFACE: each of these is a code-point answer on
        -- "héllo" (é is ONE code point, TWO bytes), so a byte-indexed
        -- implementation would show "é", "éllo"/"\xA9llo", a 2-entry split,
        -- byte offsets 2/3 vs 2/3 (same here) and a mangled uncons.
        cp =
            String.join ","
                [ String.slice 1 3 "héllo"
                , String.dropLeft 1 "héllo"
                , String.right 2 "héllo"
                , String.fromInt (List.length (String.toList "héllo"))
                , String.join ":" (List.map String.fromInt (String.indexes "l" "héllo"))
                , String.fromInt (List.length (String.split "" "héllo"))
                , String.replace "l" "L" "héllo"
                , case String.uncons "héllo" of
                    Just ( c, rest ) ->
                        String.append (String.fromChar c) (String.append "|" rest)

                    Nothing ->
                        "-"
                ]

        -- "5" ++ ":" ++ "6" ++ ":" ++ "5" ++ ":" ++ "5" ++ ":" ++ "x, y, z"
        parts =
            String.append
                (String.append
                    (String.append
                        (String.append (String.fromInt l1) ":")
                        (String.append (String.fromInt b1) ":")
                    )
                    (String.append (String.fromInt l2) ":")
                )
                (String.append (String.fromInt b2) ":")
    in
    String.append (String.append parts joined)
        (String.append "|" (String.append concatenated (String.append "|" cp)))
