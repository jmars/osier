module Sh64elm exposing (main)

-- THE SHIFT FAMILY ON BOTH LANES — AND THE SEATS' INT32 CONTRACT (the interp
-- half of W8; re-recorded by w643 when the seats were re-narrowed).
--
-- `sh64shr`/`sh64cnt`/`sh64shl`/`sh64sign` pin the WORD-level shift arms
-- through user `.mid` defuns, and the `--interpret` lane REFUSES user `.mid`
-- modules BY NAME (`Mid/Interp.elm`'s `buildProgram`), so none of the four can
-- run there.  This fixture reaches the SAME three raw ops from plain Elm
-- instead: `Bitwise.shiftLeftBy`/`shiftRightBy`/`shiftRightZfBy` are the
-- runtime's `Rt.bitwise-shift-*` defuns, runtime.mid's defuns are lowered by
-- `Mid.RtLang` into `RawBin RShl/RShAr/RShR`, and `Mid/Interp.elm`'s `binOp`
-- implements that family a THIRD time.
--
-- MEASURED, both lanes at every point: `1705|2147483648|-4294967295` — native
-- and interpreted alike.  The values are the SEATS' int32 contract, not the
-- raw 64-bit shift: `Rt.bitwise-shift-*` narrow the operand to i32 and the
-- result back (`<< 32 >> 32`, `<< 32 >>> 32`), so 3000000000 reaches `<<` as
-- -1294967296 and 2^35 reaches `>>>` as 0.  These points are therefore not a
-- probe of 64-bit reach any more — the wide answers they pinned before the
-- seats were re-narrowed (`6000|0|1` on NATIVE, both lanes agreeing, which
-- cured a lane split by moving native onto the contract-violating answer) are
-- what `tests/elm-fixtures/bitwise.elm`'s 446 pin is about, and this row moved
-- with that fix.  The interpreter's pre-port answer happened to BE
-- `1705|2147483648|-4294967295` already: a 32-bit shift path is the contract
-- for these seats, which is why the fix is the seats narrowing and not the
-- interp widening back.
--
-- Every value stays under 2^53 on purpose: an Elm `Int` IS a JS double, so the
-- interp cannot hold a word above that (Mid/Interp.elm's memory header) and a
-- pin above it would measure the representation, not the shift.
import Bitwise


main : String
main =
    String.join "|"
        [ -- (a) A NARROWED `<<`: 3000000000 as i32 is -1294967296, whose `<< 1`
          -- wraps to 1705032704 (6000000000 if the operand were carried whole),
          -- i.e. 1705 after the reduction.
          String.fromInt (Bitwise.shiftLeftBy 1 3000000000 // 1000000)
        , -- (b) A NARROWED `>>`: -(2^34) as i32 is 0, so `>> 3` answers 0 and
          -- adding 2^31 gives 2^31 (a whole-word operand would answer
          -- -2147483648 + 2^31 = 0).
          String.fromInt (Bitwise.shiftRightBy 3 (0 - 17179869184) + 2147483648)
        , -- (c) A NARROWED `>>>`: 2^35 as i32 is 0, so `>>> 3` answers 0 and the
          -- subtraction gives -(2^32 - 1) (a whole-word operand would answer
          -- 2^32, i.e. 1 after the subtraction).
          String.fromInt (Bitwise.shiftRightZfBy 3 34359738368 - 4294967295)
        ]
