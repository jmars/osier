module Sh64elm exposing (main)

-- THE 64-BIT SHIFT FAMILY ON THE INTERPRETER LANE (the interp half of W8).
--
-- `sh64shr`/`sh64cnt`/`sh64shl`/`sh64sign` pin the WORD-level shift arms
-- through user `.mid` defuns, and the `--interpret` lane REFUSES user `.mid`
-- modules BY NAME (`Mid/Interp.elm`'s `buildProgram`), so none of the four can
-- run there.  This fixture reaches the SAME three raw ops from plain Elm
-- instead: `Bitwise.shiftLeftBy`/`shiftRightBy`/`shiftRightZfBy` are the
-- runtime's `Rt.bitwise-shift-*` defuns, runtime.mid's defuns are lowered by
-- `Mid.RtLang` into `RawBin RShl/RShAr/RShR`, and `Mid/Interp.elm`'s `binOp`
-- implements that family a THIRD time.  Each point shifts something the
-- 32-bit path cannot carry and reduces the result to a small printable number.
--
-- MEASURED on the pre-port interpreter: `1705|2147483648|-4294967295`; native
-- (this file's pin) `6000|0|1`; the interpreter matches native after the port.
--
-- Every value stays under 2^53 on purpose: an Elm `Int` IS a JS double, so the
-- interp cannot hold a word above that (Mid/Interp.elm's memory header) and a
-- pin above it would measure the representation, not the shift.
import Bitwise


main : String
main =
    String.join "|"
        [ -- (a) THE OPERAND IS ABOVE 2^32: 3000000000 << 1 is 6000000000 at 64
          -- bits, 1705032704 if the operand is truncated through 32 first.
          String.fromInt (Bitwise.shiftLeftBy 1 3000000000 // 1000000)
        , -- (b) THE ARITHMETIC `>>` OF A WIDE NEGATIVE WORD: -(2^34) >> 3 is
          -- -2147483648, so adding 2^31 answers 0 (2^31 if the operand
          -- truncates to 0).
          String.fromInt (Bitwise.shiftRightBy 3 (0 - 17179869184) + 2147483648)
        , -- (c) THE ZERO-FILL `>>>`: 2^35 >>> 3 is 2^32, one above 2^32 - 1, so
          -- the subtraction answers 1 (a 32-bit read answers -(2^32 - 1)).
          String.fromInt (Bitwise.shiftRightZfBy 3 34359738368 - 4294967295)
        ]
