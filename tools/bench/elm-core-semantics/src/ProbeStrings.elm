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


fs : List Int -> String
fs xs =
    String.join "," (List.map fi xs)


-- A List String rendered so that EMPTY ENTRIES stay visible: the count, then
-- the pieces joined with ";" (a split row's whole point is where the empties
-- land).
jl : List String -> String
jl xs =
    fi (List.length xs) ++ ":" ++ String.join ";" xs


-- A Maybe Int (String.toInt's answer).
mb : Maybe Int -> String
mb m =
    case m of
        Just x ->
            fi x

        Nothing ->
            "NOTHING"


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

        -- ================== S5: the elm/core String surface ==================
        -- One row per EDGE CASE of each shimmed function, so a body that ports
        -- the happy path only goes red here rather than in TestMain.  Every
        -- value is ASCII (the byte model shows up as counts, not as bytes).
        , l "contains-hit" (if String.contains "ell" "hello" then "T" else "F")
        , l "contains-empty-needle" (if String.contains "" "abc" then "T" else "F")
        , l "contains-miss" (if String.contains "z" "abc" then "T" else "F")
        , l "contains-empty-hay" (if String.contains "a" "" then "T" else "F")
        , l "contains-self" (if String.contains "hello" "hello" then "T" else "F")
        , l "split-empty-sep" (jl (String.split "" "abc"))
        , l "split-empty-sep-empty" (jl (String.split "" ""))
        , l "split-empty-str" (jl (String.split "," ""))
        , l "split-trailing" (jl (String.split "," "a,"))
        , l "split-leading" (jl (String.split "," ",a"))
        , l "split-absent" (jl (String.split "," "abc"))
        , l "split-solo" (jl (String.split "," ","))
        , l "split-overlap" (jl (String.split "aa" "aaaa"))
        , l "split-words" (jl (String.split " " "a b  c"))
        , l "lines-empty" (jl (String.lines ""))
        , l "lines-simple" (jl (String.lines "a\nb"))
        , l "lines-trailing" (jl (String.lines "a\n"))
        , l "lines-crlf" (jl (String.lines "a\r\nb"))
        , l "lines-cr" (jl (String.lines "a\rb"))
        , l "lines-cr-cr" (jl (String.lines "a\r\rb"))
        , l "lines-two-newlines" (jl (String.lines "a\n\nb"))
        , l "words-empty" (jl (String.words ""))
        , l "words-spaces" (jl (String.words " a  b "))
        , l "words-one" (jl (String.words "abc"))
        , l "words-ws-only" (jl (String.words " \t\n"))
        , l "words-mixed-ws" (jl (String.words "a\tb\nc"))
        , l "indexes-simple" (fs (String.indexes "a" "banana"))
        , l "indexes-empty-needle" (fs (String.indexes "" "abc"))
        , l "indexes-overlap" (fs (String.indexes "aa" "aaaa"))
        , l "indexes-absent" (fs (String.indexes "z" "abc"))
        , l "indices-alias" (fs (String.indices "a" "banana"))
        , l "trim-both" (String.trim "  ab  ")
        , l "trim-empty" (String.trim "")
        , l "trim-ws-only" (String.trim " \t\n ")
        , l "trim-inner" (String.trim "a b")
        , l "trimLeft" (String.trimLeft "  ab  ")
        , l "trimRight" (String.trimRight "  ab  ")
        , l "replace-simple" (String.replace "," ";" "a,b,c")
        , l "replace-empty-hay" (String.replace "," ";" "")
        , l "replace-empty-needle" (String.replace "" "-" "abc")
        , l "replace-absent" (String.replace "x" "y" "abc")
        , l "replace-delete" (String.replace "ab" "" "abab")
        , l "repeat-3" (String.repeat 3 "ab")
        , l "repeat-0" (String.repeat 0 "ab")
        , l "repeat-neg" (String.repeat -1 "ab")
        , l "repeat-empty-chunk" (String.repeat 3 "")
        , l "left2" (String.left 2 "hello")
        , l "left0" (String.left 0 "hello")
        , l "left-neg" (String.left -3 "hello")
        , l "left-long" (String.left 10 "hello")
        , l "right2" (String.right 2 "hello")
        , l "right-long" (String.right 10 "hello")
        , l "right0" (String.right 0 "hello")
        , l "toInt-pos" (mb (String.toInt "42"))
        , l "toInt-neg" (mb (String.toInt "-42"))
        , l "toInt-plus" (mb (String.toInt "+42"))
        , l "toInt-empty" (mb (String.toInt ""))
        , l "toInt-space" (mb (String.toInt "4 2"))
        , l "toInt-decimal" (mb (String.toInt "1.0"))
        , l "toInt-leading-zeros" (mb (String.toInt "007"))
        , l "toInt-double-sign" (mb (String.toInt "--1"))
        , l "toInt-sign-only" (mb (String.toInt "-"))
        , l "toInt-hex" (mb (String.toInt "0x1A"))
        , l "all-true" (if String.all (\c -> c /= 'x') "abc" then "T" else "F")
        , l "all-false" (if String.all (\c -> c /= 'x') "axb" then "T" else "F")
        , l "all-empty" (if String.all (\c -> c /= 'x') "" then "T" else "F")
        , l "filter" (String.filter (\c -> c /= 'b') "abcabc")
        , l "filter-empty" (String.filter (\c -> c /= 'b') "")
        ]
