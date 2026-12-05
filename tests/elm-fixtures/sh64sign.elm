module Sh64sign exposing (main)

-- ROW (d) OF THE 64-BIT SHIFT LIFT: ARITHMETIC vs ZERO-FILL, on a high-bit word.
--
-- `Shift64Mid.sign` puts 0-8 through both right shifts: `>>` (arithmetic) on a
-- word whose top bits are set is -1, and `>>>` (zero-fill) is 2^61-1.  The
-- fixture folds both into one printable number — `(0 - a)` is 1 only if the
-- arithmetic result is exactly -1, and `(b > 4294967295)` is 1 only if the
-- zero-fill result is wider than 32 bits — so the answer is 3 after the lift
-- and 1 before it (MEASURED pre-lift: the 32-bit path answers -1 and
-- 536870911, both of which fit `a` and `b` as 32-bit values).
--
-- Expected stdout: 3.
main =
    Shift64Mid.sign 0
