module Tofloatexp exposing (..)

-- String.toFloat: THE EXPONENT PATH AND THE SIGN ARM.
--
-- THE DEFECT THIS PINS (MEASURED before the fix): `String.toFloat "6.022e23"`
-- answered 6039713751687496000, "1e22" answered 1864712049423024000, "1e23"
-- answered 200376420520689660, "1e308" and "5e-324" answered 0, and
-- "-2.5e-3" answered Nothing.  Only the small-exponent shapes were right.
--
-- THE ROOT CAUSE, three faults in one hand-rolled conversion (Prelude
-- stringToFloat): (1) the significand was an Int and the scale shift
-- MULTIPLIED it by ten until it fit, so the shift wrapped i64 the moment the
-- value passed 2^63 — 10^22 as an i64 is 1864712049423024128, which is
-- literally what "1e22" printed; (2) `pow10Float` was itself Int arithmetic
-- (pow10Float 19 printed -8446744073709551616), so the table the division
-- relied on was wrong for every n >= 19; (3) the grammar walk required the
-- FIRST byte to be a digit, so a leading '-' or '+' was rejected outright.
-- None of the three is fixable by arithmetic in Elm: a correctly rounded
-- decimal->binary conversion needs more working precision than one f64
-- carries.  The fix routes the DIGITS to libc's strtod (the runtime's
-- `strToFloat` seat — the same call the printer's shortest-round-trip search
-- already uses) and leaves the grammar VALIDATION in Elm, because strtod
-- accepts far more than String.toFloat may.
--
-- THE ORACLE, which is why these rows can be read without trusting the
-- implementation: `String.fromFloat` re-renders the runtime's digits in JS
-- Number::toString form, so every expected value below is EXACTLY what node
-- prints for `String(parseFloat(s))` — the numbers in the expectations were
-- checked against node, not copied from this compiler's output.
--
-- THE TWO EXTREMES ARE PINNED SCALED, and the reason is the PRINTER, not the
-- parse: the runtime's float text is a FIXED decimal expansion truncated at
-- 64 bytes (the float-maxF / float-denorm goldens are that contract), so
-- 5e-324's own expansion is 324 zeros and 1e308's is 309 digits — both print
-- as garbage through no fault of the parse.  `denormal` therefore multiplies
-- by 1e308 (the product is 4.9406564584124655e-16: 33 bytes, 17 significant
-- digits, so the digits ARE the denormal's) and `bits` compares the raw
-- doubles with `==`, which is exact.

-- the parsed value, rendered (JS Number::toString parity — see the header)
show : String -> String
show s =
    case String.toFloat s of
        Just f ->
            String.fromFloat f

        Nothing ->
            "Nothing"


-- the parsed value against the double the decimal DENOTES: an exact-bits
-- comparison (the literal is the same double node's parseFloat produces)
same : String -> Float -> String
same s want =
    if String.toFloat s == Just want then
        "ok"

    else
        "BAD"


-- 5e-324 scaled into the printer's range (see the header)
denorm : String -> String
denorm s =
    case String.toFloat s of
        Just f ->
            String.fromFloat (f * 1.0e308)

        Nothing ->
            "Nothing"


e6022 =
    show "6.022e23"


eneg7 =
    show "1e-7"


denormal =
    denorm "5e-324"


negfrac =
    show "-2.5e-3"


plain =
    show "1.602177e0"


bigexp =
    String.append (String.append (show "1e22") " ") (show "1e23")


tinyexp =
    show "1e-22"


bits =
    String.join " "
        [ same "5e-324" 5e-324
        , same "1e308" 1e308
        , same "1.7976931348623157e308" 1.7976931348623157e308
        , same "2.2250738585072014e-308" 2.2250738585072014e-308
        , same "-1e-323" -1e-323
        , same "6.022e23" 6.022e23
        , same "1e-7" 1e-7
        , same "+1.5" 1.5
        ]


-- THE GRAMMAR BOUNDARY: every shape here is one strtod ACCEPTS and
-- String.toFloat must not (" 1.5" and "1.5 " are JS unary +'s whitespace,
-- "1." and ".5" its dot forms, "0x10" its hex, "Infinity" its spelling).
rejects =
    String.join " "
        [ show ""
        , show "1."
        , show ".5"
        , show " 1.5"
        , show "1.5 "
        , show "0x10"
        , show "1e"
        , show "1e+"
        , show "1.2.3"
        , show "--1"
        , show "Infinity"
        , show "1e5x"
        ]
