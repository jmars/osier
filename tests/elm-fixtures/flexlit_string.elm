module FlexlitString exposing (main)

-- NEGATIVE (O1, MUST STAY RED): a `number` answer at a `STRING`-indexed branch.
-- The equation says `a ~ String`, so the discharge substitutes `String` for the
-- index and the literal's flex marker meets it — `propagate` refuses
-- (`number` ranges over Int/Float, never String).  A fix that dropped the
-- marker to accept the literal would turn this row GREEN, which is the one way
-- O1's fix can be unsound.
--
-- THE MEASURED MESSAGE IS THE PLAIN PATH'S, and that is the point of the row's
-- placement: `err type error at 10:1: cannot unify number with a`.  The retry
-- (which sees the equation, and whose own refusal is `cannot unify number with
-- String`) is not what gets reported — `orElse (\_ -> fail plainErr)` reports the
-- abandoned plain path's error.  So the row pins "still refused"; the specific
-- words are the masking defect's, recorded as a diagnostics follow-up in
-- label-variables.md §15.6 and NOT fixed here (this unit changes no reporting).


type E a
    = I : E Int
    | S : E String


pick : type a. E a -> a
pick e =
    case e of
        I ->
            1

        S ->
            2


main : Int
main =
    pick I
