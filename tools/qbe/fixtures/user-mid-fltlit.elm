module UserMidFltlitRun exposing (main)

-- THIS UNIT: the end-to-end row for a FLOAT LITERAL in a raw float-word
-- operand position in mid-c.  This Osier module calls the mid-c defun
-- `UserMidFltlit.answer` (user-mid-fltlit.mid), whose seven defuns cover every
-- position the classifier serves: the literal as a divisor, as a left operand,
-- as a `-> float` TAIL, twice in one defun (ONE `flt:` data item), as a `f==`
-- operand, as a one-sided `f<` operand, and as a declared `f64` extern's
-- arguments.  The two arguments 2 and 5 take both sides of both compares, so
-- the printed 33.5 (14.0 + 19.5, exact in binary) is the BEHAVIOURAL proof: a
-- literal that landed as the wrong operand, a lost `d` register class, or a
-- second data item for one value moves it.
main =
    UserMidFltlit.answer 2 + UserMidFltlit.answer 5
