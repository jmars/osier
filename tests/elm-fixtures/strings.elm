module Strings exposing (..)

-- M3 gate: string ops end-to-end — escape decoding to raw bytes, the DUAL
-- string layers (String.* counts CODE POINTS, ByteString.* counts BYTES),
-- cn concat, fromInt rendering (cn ""), elm/core's String.concat, the
-- code-point index/slice/toList seats on a non-ASCII literal, and (last row)
-- MALFORMED UTF-8, where the runtime seats and the Prelude walk must agree.

line =
    String.append "a\nb" "\tq"


-- ===================== MALFORMED UTF-8 (w680) ==============================
-- The owner decision: malformed bytes are BYTES.  A continuation byte with no
-- lead is one 1-byte code point; a truncated sequence at end of string decodes
-- as far as it can.  THE POINT OF THESE ROWS: runtime.mid's Rt.cp-length /
-- Rt.cp-index and Prelude.utf8WidthAt must implement ONE rule, or String.length
-- and List.length (String.toList) contradict each other on input elm/core never
-- sees (the reviewer's F2, handoff-dual-string-review).  Before the fix
-- `bytesToString [97,128,98]` answered length 2 here and 3 there.
--
--   bad   = a \x80 b            three code points (128 on its own)
--   lost  = E2 82 82 82         one 3-byte point, then a left-over continuation
--   trunc = a E2 82             "a", then the 2 bytes that remain
bad =
    bytesToString [ 97, 128, 98 ]


lost =
    bytesToString [ 226, 130, 130, 130 ]


trunc =
    bytesToString [ 97, 226, 130 ]


codeStr : Char -> String
codeStr c =
    String.fromInt (Char.toCode c)


-- The CODES, not the bytes themselves: a malformed string must never be
-- printed raw (the gate's expected file is text).
codesOf : String -> String
codesOf s =
    String.join "," (List.map codeStr (String.toList s))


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

        -- THE MALFORMED ROWS: length and toList in the SAME cell, then the
        -- derived seats (uncons, slice, split "", dropLeft) on the same input.
        malformed =
            String.join "|"
                [ String.fromInt (String.length bad)
                , String.fromInt (List.length (String.toList bad))
                , codesOf bad
                , String.fromInt (String.length lost)
                , String.fromInt (List.length (String.toList lost))
                , codesOf lost
                , String.fromInt (String.length trunc)
                , codesOf trunc
                , case String.uncons bad of
                    Just ( c, rest ) ->
                        String.append (String.fromInt (Char.toCode c))
                            (String.append "/" (codesOf rest))

                    Nothing ->
                        "-"
                , codesOf (String.slice 1 2 bad)
                , String.fromInt (List.length (String.split "" bad))
                , String.fromInt (String.length (String.dropLeft 1 bad))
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
        (String.append "|"
            (String.append concatenated
                (String.append "|" (String.append cp (String.append "|" malformed))))
        )
