module Strings exposing (..)

-- M3 gate: string ops end-to-end — escape decoding to raw bytes, UTF-8
-- byte-length String.length, cn concat, fromInt rendering (cn "").

line =
    String.append "a\nb" "\tq"


main =
    let
        -- "héllo" is 6 BYTES (UTF-8 é = 2 bytes); escapes decode at compile
        -- time, so line = a \n b \t q -> 5 raw bytes.
        l1 =
            String.length "héllo"

        l2 =
            String.length line

        joined =
            Prelude.join ", " [ "x", "y", "z" ]

        -- elm/core's `String.concat` IS `String.join ""`.  The S5 residue fix
        -- repointed the alias row from the LIST `concat` (which refused this
        -- expression `cannot unify List a with String`) to Prelude.stringConcat;
        -- the empty list pins that the element type is String, not a free var.
        concatenated =
            String.append (String.concat [ "a", "b", "c" ]) (String.concat [])

        -- "6" ++ ":" ++ "5" ++ ":" ++ "x, y, z"
        parts =
            String.append
                (String.append (String.fromInt l1) ":")
                (String.append (String.fromInt l2) ":")
    in
    String.append (String.append parts joined) (String.append "|" concatenated)
