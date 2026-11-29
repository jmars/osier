module UserMidFloatnegRun exposing (main)

-- F8: the end-to-end row for UNARY MINUS ON A FLOAT EXPRESSION.  This Osier
-- module calls the mid-c defun `UserMidFloatneg.answer`
-- (user-mid-floatneg.mid), whose body is
-- `1.0 f/ (-(-(-0.0)))` — a double flip and a single negation of a positive
-- zero, then the division that turns the result's SIGN into the printed value.
--
-- The printed `-Infinity` is the BEHAVIOURAL proof: IEEE's negations give
-- dbl(+0) = +0, neg(+0) = -0, and 1.0 / -0.0 = -Infinity.  The old lowering
-- (`itof(0) f- x`, i.e. (+0) - x) collapses every one of those to +0, so the
-- same expression printed `Infinity` — the red-first output.  A rewrite that
-- negated the wrong operand, or that only flipped the sign once, moves it too.
main =
    UserMidFloatneg.answer 0
