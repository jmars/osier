module ProbeBasics exposing (report)


l : String -> String -> String
l name v =
    name ++ "=" ++ v ++ "|"


fi : Int -> String
fi =
    String.fromInt


ff : Float -> String
ff =
    String.fromFloat


ffo : Maybe Float -> String
ffo m =
    case m of
        Just f ->
            String.fromFloat f

        Nothing ->
            "NOTHING"


report : String
report =
    String.join ""
        [ l "intdiv-7_2" (fi (-7 // 2))
        , l "intdiv7_-2" (fi (7 // -2))
        , l "intdiv-7_-2" (fi (-7 // -2))
        , l "intdiv0_5" (fi (0 // 5))
        , l "modBy3_-7" (fi (modBy 3 -7))
        , l "modBy-3_7" (fi (modBy -3 7))
        , l "max35" (fi (max 3 5))
        , l "min35" (fi (min 3 5))
        , l "clamp15_9" (fi (clamp 1 5 9))
        , l "round2.5" (fi (round 2.5))
        , l "round-2.5" (fi (round -2.5))
        , l "round-0.5" (fi (round -0.5))
        , l "round0.5" (fi (round 0.5))
        , l "round3.7" (fi (round 3.7))
        , l "round-3.7" (fi (round -3.7))
        , l "floor-2.5" (fi (floor -2.5))
        , l "ceiling-2.5" (fi (ceiling -2.5))
        , l "truncate-2.5" (fi (truncate -2.5))
        , l "truncate-3.7" (fi (truncate -3.7))
        , l "toFloat-big" (ff (toFloat 9007199254740993))
        , l "toFloat-3" (ff (toFloat 3))
        , l "truncate1e18" (fi (truncate 1.0e18))
        , l "pow2_70" (fi (2 ^ 70))
        , l "pow2_62" (fi (2 ^ 62))
        , l "powneg2_3" (fi ((-2) ^ 3))
        , l "sqrt2" (ff (sqrt 2))
        , l "sqrt-1" (ff (sqrt -1))
        , l "isNaN-nan" (if isNaN (0 / 0) then "T" else "F")
        , l "isInf" (if isInfinite (1 / 0) then "T" else "F")
        , l "fromFloat1.0" (ff 1.0)
        , l "fromFloat0.1+0.2" (ff (0.1 + 0.2))
        , l "fromFloat1/3" (ff (1 / 3))
        , l "fromFloat1e21" (ff 1.0e21)
        , l "fromFloat1e-7" (ff 1.0e-7)
        , l "fromFloat-0.0" (ff -0.0)
        , l "fromFloat1e300" (ff 1.0e300)
        , l "fromFloat5e-324" (ff 5.0e-324)
        , l "fromFloat123456789012345678" (ff 123456789012345678.0)
        , l "fromFloat-1.5" (ff -1.5)
        , l "toFloat-str1" (ffo (String.toFloat "1"))
        , l "toFloat-str1.5" (ffo (String.toFloat "1.5"))
        , l "toFloat-str1e3" (ffo (String.toFloat "1e3"))
        , l "toFloat-str6.022e23" (ffo (String.toFloat "6.022e23"))
        , l "toFloat-str-space1" (ffo (String.toFloat " 1"))
        , l "toFloat-str1dot" (ffo (String.toFloat "1."))
        , l "toFloat-strplus1" (ffo (String.toFloat "+1"))
        , l "toFloat-strInfinity" (ffo (String.toFloat "Infinity"))
        , l "toFloat-str-0" (ffo (String.toFloat "-0"))
        , l "toFloat-str-1e-3" (ffo (String.toFloat "-1e-3"))
        , l "toFloat-str1e400" (ffo (String.toFloat "1e400"))
        , l "cmpAb"
            (case compare "a" "b" of
                LT ->
                    "LT"

                EQ ->
                    "EQ"

                GT ->
                    "GT"
            )
        ]
