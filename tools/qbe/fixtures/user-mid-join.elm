module UserMidJoinRun exposing (main)

-- THIS UNIT: the end-to-end row for a CONDITIONAL TAIL on a `-> word` defun.
-- This Osier module calls the mid-c defun `UserMidJoin.answer`
-- (user-mid-join.mid), whose four word-valued defuns each end in a
-- conditional — the early return, the `?:`, the nested one-sided `if` and the
-- two-armed final `if`.  The three arguments 0/1/2 take every branch of every
-- defun, so the printed 139 is the BEHAVIOURAL proof: answer(0) = 55,
-- answer(1) = 30, answer(2) = 54.  A branch's word read from the wrong place
-- (a stale slot, or a join that returned the other arm's temp) prints a
-- different number, which is what this row is for.
main =
    UserMidJoin.answer 0 + UserMidJoin.answer 1 + UserMidJoin.answer 2
