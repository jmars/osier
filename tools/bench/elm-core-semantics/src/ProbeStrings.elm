module ProbeStrings exposing (report)

import Char


l : String -> String -> String
l name v =
    name ++ "=" ++ v ++ "|"


fi : Int -> String
fi =
    String.fromInt


cfg : Char -> String
cfg c =
    fi (Char.toCode c)


cps : String -> String
cps s =
    String.join "," (List.map cfg (String.toList s))


cs : List Int -> String
cs codes =
    String.fromList (List.map Char.fromCode codes)


report : String
report =
    String.join ""
        [ l "len-ascii" (fi (String.length "hello"))
        , l "len-utf8-e" (fi (String.length (cs [ 233 ] ++ "llo")))
        , l "codes-utf8-e" (cps (cs [ 233 ] ++ "llo"))
        , l "slice1_3" (String.slice 1 3 "hello")
        , l "slice-2_-1" (String.slice -2 -1 "hello")
        , l "slice-3_100" (String.slice -3 100 "hello")
        , l "slice3_1" (String.slice 3 1 "hello")
        , l "slice0_0" (String.slice 0 0 "hello")
        , l "dropLeft10" (String.dropLeft 10 "abc")
        , l "dropLeft-1" (String.dropLeft -1 "abc")
        , l "dropRight1" (String.dropRight 1 "abc")
        , l "startsWith" (if String.startsWith "ab" "abc" then "T" else "F")
        , l "endsWith" (if String.endsWith "bc" "abc" then "T" else "F")
        , l "startsWith-empty" (if String.startsWith "" "abc" then "T" else "F")
        , l "toUpper-ascii" (String.toUpper "aB")
        , l "toUpper-latin1" (cps (String.toUpper (cs [ 1072 ])))
        , l "toLower-ascii" (String.toLower "Ab")
        , l "toLower-latin1" (cps (String.toLower (cs [ 193 ])))
        , l "fromChar200-codes" (cps (String.fromChar (Char.fromCode 200)))
        , l "fromChar-astral" (cps (String.fromChar (Char.fromCode 128512)))
        , l "uncons" (case String.uncons "abc" of
                        Just ( c, r ) ->
                            cfg c ++ "," ++ r

                        Nothing ->
                            "NOTHING"
                     )
        , l "uncons-empty" (case String.uncons "" of
                                Just ( c, r ) ->
                                    cfg c ++ "," ++ r

                                Nothing ->
                                    "NOTHING"
                           )
        , l "toList-len" (fi (List.length (String.toList (cs [ 233 ]))))
        , l "toList-codes" (cps (cs [ 97, 233 ]))
        , l "fromList" (String.fromList (String.toList "abc"))
        , l "join" (String.join ", " [ "a", "b" ])
        , l "cons" (String.cons 'a' "bc")
        , l "any" (if String.any (\c -> c == 'x') "axb" then "T" else "F")
        , l "foldr" (String.foldr (\c acc -> acc ++ String.fromChar c) "|" "abc")
        , l "isEmpty" (if String.isEmpty "" then "T" else "F")
        , l "charIsUpper" (if Char.isUpper 'A' then "T" else "F")
        , l "charIsUpper-GreekAlpha" (if Char.isUpper (Char.fromCode 913) then "T" else "F")
        , l "charIsAlphaNum" (if Char.isAlphaNum '9' then "T" else "F")
        , l "charIsDigit" (if Char.isDigit 'x' then "T" else "F")
        , l "charFromCode-toCode" (cfg (Char.fromCode 200))
        , l "compare" (if "a" < "b" then "T" else "F")
        , l "append" ("ab" ++ "cd")
        ]
