module Sh64shl exposing (main)

-- ROW (c) OF THE 64-BIT SHIFT LIFT: the LEFT shift, on the same wide word.
--
-- `Shift64Mid.shl3` shifts 2^34 left by 3 — 2^37, a value no 32-bit word can
-- hold — and reduces it with `>> 24`, so the answer is 8192.  A shift lowered
-- at the 32-bit class sees the operand truncate to 0 and answers 0 (MEASURED
-- pre-lift).
--
-- Expected stdout: 8192.
main =
    Shift64Mid.shl3 0
