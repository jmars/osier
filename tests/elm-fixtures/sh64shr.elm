module Sh64shr exposing (main)

-- ROW (a) OF THE 64-BIT SHIFT LIFT: the OPERAND is wider than 32 bits.
--
-- `Shift64Mid.shr3` shifts 2^34 right by 3 and then by 16, so the answer is
-- 2^31 >> 16 = 32768.  A shift lowered at the 32-bit class truncates the
-- operand to 0 first and answers 0 (MEASURED pre-lift), which is what makes
-- this row red before the change and the pin after it.
--
-- Expected stdout: 32768.
main =
    Shift64Mid.shr3 0
