module A3GivenWrong exposing (main)

-- NEGATIVE (A3 U2) — A CANDIDATE THAT DOES NOT MATCH, REFUSED BY NAME.
--
-- The table HAS a `Show` instance — `showInt : Show Int` — but the constraint
-- is `Show Bool`, and `Show Int` does not unify with it. That is the
-- single-candidate-unifiable-fail case: not "no instance" (the class is
-- populated) and not ambiguity (one candidate), so the refusal names BOTH the
-- constraint and the candidate's type, which is what tells a reader whether the
-- missing thing is an instance or a type.
--
-- Pinned substring: `no instance for A3GivenWrong.Show Bool matches
-- A3GivenWrong.showInt : A3GivenWrong.Show Int`.

type Show a
    = Show { show : a -> String }


given showInt : Show Int
showInt =
    Show { show = \n -> "int" }


run : (given Show Bool) -> Bool -> String
run d x =
    "x"


main : String
main =
    run showInt True
