module UserMidFltRun exposing (main)

-- THIS UNIT: the end-to-end row for a `-> float` defun RESULT on the word ABI.
-- This Osier module calls the mid-c defun `UserMidFlt.answer`
-- (user-mid-flt.mid), whose float result crosses as a `d` register all the way
-- into `mkflt`.  The printed value 1.625 (13/8, exact in binary) is the
-- BEHAVIOURAL proof: the arithmetic is half(5) = 2.5, then scaled(5) = 2.5 / 4
-- = 0.625 (the `n > 2` branch of the float `if`), then + 1.  A `d` read out of
-- the wrong register prints garbage, so the value — not the compile — is what
-- this row is for.
main =
    UserMidFlt.answer 5
