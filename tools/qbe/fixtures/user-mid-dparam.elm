module UserMidDparamRun exposing (main)

-- THIS UNIT: the end-to-end row for a `float` PARAMETER on the word ABI in
-- mid-c (a MIXED class parameter list, C's `double f(double x, long y)`).
-- This Osier module calls the mid-c defun `UserMidDparam.answer`
-- (user-mid-dparam.mid), whose defuns cover every shape the `d` register
-- class serves: the mixed list itself with a `float` result, the parameter as
-- a compare operand, the parameter LIVE ACROSS AN ALLOCATING CALL (a `d` is
-- not a GC root — the churn row is what says it survives a collection), and
-- the parameter BOXED at a value boundary (`mkflt(x)`).
--
-- The two arguments 2 and 5 take both sides of the compare, so the printed
-- 30.5 (10.75 + 19.75, exact in binary) is the BEHAVIOURAL proof: a `d`
-- argument passed as `l`, a parameter stored to a frame slot as a word, or a
-- lost `d` register class across the call moves it.
main =
    UserMidDparam.answer 2 + UserMidDparam.answer 5
