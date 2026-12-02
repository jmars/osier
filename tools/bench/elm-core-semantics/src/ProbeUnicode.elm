module ProbeUnicode exposing (report)

import Char


l : String -> String -> String
l name v =
    name ++ "=" ++ v ++ "|"


fi : Int -> String
fi =
    String.fromInt


cps : String -> String
cps s =
    String.join "," (List.map (\c -> fi (Char.toCode c)) (String.toList s))


e233 : String
e233 =
    String.fromChar (Char.fromCode 233)


astral : String
astral =
    String.fromChar (Char.fromCode 128512)


report : String
report =
    String.join ""
        [ l "len-literal-hello" (fi (String.length "héllo"))
        , l "codes-literal-hello" (cps "héllo")
        , l "len-fromChar233" (fi (String.length e233))
        , l "codes-fromChar233" (cps e233)
        , l "len-fromCharAstral" (fi (String.length astral))
        , l "codes-fromCharAstral" (cps astral)
        , l "len-toList-fromCharAstral" (fi (List.length (String.toList astral)))
        , l "toUpper-cyrillic-a" (cps (String.toUpper (String.fromChar (Char.fromCode 1072))))
        , l "toLower-Aacute" (cps (String.toLower (String.fromChar (Char.fromCode 193))))
        , l "slice-literal-utf8" (cps (String.slice 0 2 "héllo"))
        , l "literal-eq-fromChar" (if "é" == e233 then "T" else "F")
        ]
