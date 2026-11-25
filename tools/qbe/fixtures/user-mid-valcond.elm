module UserMidVcRun exposing (main)

-- THIS UNIT: the end-to-end row for a `val`-CLASS CONDITION in a `-> word`
-- defun's tail `if`.  This Osier module calls the mid-c defun
-- `UserMidVc.answer` (user-mid-valcond.mid), whose `pick` tests a `mkbool(..)`
-- condition and returns a word from both branches.  answer(0) = pick(0) +
-- pick(1) = 22 + 11 = 33 on BOTH arms; the word arm used to read a payload at
-- `slot+8` that does not exist there and printed 22 (every call took the
-- then-branch).
main =
    UserMidVc.answer 0
