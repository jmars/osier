module A3fPkgShape exposing (main)

-- NEGATIVE (A3f U1) — THE CHECKED PATH KEEPS THE RECORD'S SHAPE (P8).
--
-- An extra label in the package literal. The checked path builds the row from
-- the EXPECTED field types and still unifies it with the expected record, so
-- the extra label is refused exactly as the infer-then-unify path refused it
-- (MEASURED on main: `missing field extra`).
--
-- A seat that checked only the fields it recognised and skipped that final
-- unify would accept a package with a field the functor never asked for.


type alias S =
    { twice : (type a. (a -> a) -> a -> a)
    }


impl : S
impl =
    { twice = \f x -> f (f x) }


apply : { m : S } -> String
apply p =
    String.fromInt (p.m.twice (\n -> n + 1) 1)


main : String
main =
    apply { m = impl, extra = 1 }
