module UserMidBareRun exposing (main)

-- midc-converge S6: the end-to-end row for the C spellings.  This Osier module
-- calls the mid-c defun `UserMidBare.answer` (user-mid-bare.mid), which is
-- written ENTIRELY in the spellings this unit added — a bare cross-module call,
-- a bare cast, unary minus and a bare C-symbol call.  The printed value is the
-- negation of 5, so the row is load-bearing on the negation and on the call
-- resolving; a grammar or lowering regression fails the COMPILE, not the value.
main =
    UserMidBare.answer 5
