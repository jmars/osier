module Rank2AliasField exposing (main)

-- POSITIVE (A2b U1) — THE ALIAS ROUTE INTO A RECORD FIELD, NOW LEGAL.
--
-- This row was a NEGATIVE under rank-2 U2: `type alias F = (type a. a -> a) ->
-- Int` is legal on its own (the binder is F's own arrow domain), and `type
-- alias R = { g : F }` then composes that polytype into a RECORD FIELD by NAME,
-- which the syntactic walk could not see — so U2 closed it with the CONVERTED
-- walk (`Env.firstBadPolyPosition`), which refused the composed position.
--
-- A2b U1 widens the position rule: a record field's type IS a legal position
-- (`Env.polyPositionsOk`'s `TRecord` arm, `Env.mispositioned`'s field arm), so
-- the same program now runs. The alias-composed route is the one a NAME hides,
-- so this row is the field position's proof at the CONVERTED walk (and the
-- field is also USED here — `use r = r.g (\x -> x)` reads it and the callee
-- applies the polytyped argument, which is the argument-position check).
--
-- The field's own TYPE is a polytype whose binder sits at the field's arrow
-- domain; a binder at the TOP of a field type (`{ g : type a. a -> a }`, the
-- `mk = { g = \x -> x }` shape) is A2b U2's CHECK SEAT — measured REFUSED here
-- by the unifier (`a polymorphic type may not be unified`) with the position
-- rule already out of the way, and U2's row pins the accept.
--
-- Output: 41 (`mk`'s payload comes from the polymorphic argument `h 41`).


type alias F =
    (type a. a -> a) -> Int


type alias R =
    { g : F }


mk : F
mk h =
    h 41


use : R -> Int
use r =
    r.g (\x -> x)


main : Int
main =
    use { g = mk }
