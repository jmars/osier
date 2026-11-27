module UserMidElseifRun exposing (main)

-- THIS UNIT: the end-to-end row for C's `else if` chain in mid-c.  This Osier
-- module calls the mid-c defun `UserMidElseif.answer` (user-mid-elseif.mid),
-- whose three defuns are written ONLY in the chain spelling — a term-position
-- chain with a final `else`, a one-sided chain, and a chain in statement
-- position.  The four arguments 0/1/2/3 take every branch of every defun, so
-- the printed 517 is the BEHAVIOURAL proof: answer(0)=121, answer(1)=51,
-- answer(2)=263, answer(3)=82.  A chain that binds to the wrong `if`, or a
-- desugar that drops an arm, prints a different number.
main =
    UserMidElseif.answer 0 + UserMidElseif.answer 1 + UserMidElseif.answer 2 + UserMidElseif.answer 3
