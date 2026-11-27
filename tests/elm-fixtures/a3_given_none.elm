module A3GivenNone exposing (main)

-- NEGATIVE (A3 U2) — NO INSTANCE FOR THE CLASS, REFUSED BY NAME.
--
-- `Decode` has no row in the table at all, so the constraint cannot resolve and
-- the refusal names the constraint's converted type (`A3GivenNone.Decode a`).
-- The class exists as a type, so this is the "table is empty for this class"
-- case, distinct from the wrong-type refusal below.
--
-- Pinned substring: `no instance for A3GivenNone.Decode a`.

type Decode a
    = Decode { decode : String -> Maybe a }


run : (given Decode a) -> String -> Int
run d s =
    0


main : Int
main =
    run (Decode { decode = \_ -> Nothing }) ""
