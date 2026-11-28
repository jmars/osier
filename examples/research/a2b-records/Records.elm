module A2bRecords exposing (main)

-- A2b U4 — MODULES AS RECORDS: a record whose FIELDS are polytyped functions.
--
-- A2b legalized a nested `type` binder at three positions — a record field, an
-- arrow's result, and a `let` annotation — and added the CHECK at each. This
-- example is the shape the field position is for: a record that acts as a
-- MODULE, where each field is a separately-polymorphic operation, and a
-- consumer that uses each field at two instantiations.
--
-- `Module` is the module's SIGNATURE: two fields, each with its own binder
-- (`type a.` on `twice`, `type b.` on `pair`). `impl` is the module's
-- IMPLEMENTATION: the record literal is checked against the signature, so each
-- field's lambda is CHECKED against that field's skolemised binder
-- (skolemise → check → escape → unmark), not inferred and unified. That check
-- is what makes the signature a contract rather than a comment: `RefuseRigid`
-- is the same record with a monomorphic `twice`, and it refuses in the
-- unifier.
--
-- `use` takes the module as a PARAMETER and reads each field at two
-- instantiations — `twice` at Int and at String, `pair` at Int and at String.
-- Each READ instantiates the field's binder freshly, which is what the two
-- differently-typed halves of the printed line prove; a checker that shared one
-- instantiation per field would red the second read with the rank-1 wall
-- (`cannot unify Int with String`).
--
-- WHAT THIS IS NOT (the parked A2b item): the module is an ordinary VALUE of an
-- ordinary record type. A first-class module value whose TYPE is a polytype
-- (the functor elaboration that consumes such records) is still parked; this
-- example is the record-of-binders form the positions admit, and the paper's
-- §5.4 boundary says so.
--
-- Output: "3|x!!|3|y".


-- THE MODULE SIGNATURE: each field's type is a nested `type` binder at the
-- field's TOP — a legal position since A2b U1.
type alias Module =
    { twice : (type a. (a -> a) -> a -> a)
    , pair : (type b. b -> ( b, b ))
    }


-- THE MODULE IMPLEMENTATION. Each field's lambda is CHECKED against the
-- field's skolemised type: inside `twice`, `a` is rigid, so `f (f x)` has type
-- `a` for any `a`; inside `pair`, `b` is rigid, so `( x, x )` is a `b` pair.
impl : Module
impl =
    { twice = \f x -> f (f x)
    , pair = \x -> ( x, x )
    }


-- THE CONSUMER: a module is passed like any record, and each field is used at
-- two instantiations (Int and String).
use : Module -> String
use m =
    String.fromInt (m.twice (\n -> n + 1) 1)
        ++ "|"
        ++ m.twice (\s -> s ++ "!") "x"
        ++ "|"
        ++ String.fromInt (Tuple.first (m.pair 3))
        ++ "|"
        ++ Tuple.second (m.pair "y")


main : String
main =
    use impl
