module Sh64cnt exposing (main)

-- ROW (b) OF THE 64-BIT SHIFT LIFT: the COUNT is at the word's own width.
--
-- `Shift64Mid.cnt` shifts 2^32 right by 32 with the zero-fill shift, so the
-- answer is 1.  A shift lowered at the 32-bit class masks the count mod 32 (to
-- 0) AND truncates the operand (to 0), and answers 0 (MEASURED pre-lift).
--
-- Expected stdout: 1.
main =
    Shift64Mid.cnt 0
