module LensDictProj exposing (main)

-- POSITIVE (A4: the existential payload seat) — A PROJECTION TAKEN INSIDE A
-- `case` ON A DICTIONARY whose constructor parameter is CONCRETE, at a plain
-- ADT declaration (no explicit `type` binder in the field).
--
-- THE PROGRAM IS THE ARC'S SMALLEST WALL, RED-FIRST. Measured on main @
-- 3643213 with the rank-1 reading of the ctor's payload, `fmapI` refused:
--
--   err type error at 20:13: type variable a is rigid (from the signature)
--   and cannot be unified with Int
--
-- with NO binder, NO skolem and NO record field in sight: `a`/`b` are free in
-- the ctor's ARGUMENT and absent from its RESULT, so they were quantified at
-- the CONSTRUCTOR, a `case` bound them as branch-scoped rigid existentials and
-- the projection met them at `Int`. The seat was the QUANTIFICATION POSITION:
-- a variable private to one FUNCTION-typed field of a record argument is now
-- quantified AT THAT FIELD (`Env.quantifyPayloadFields`), so `r` binds the
-- payload as a record whose field is a POLYTYPE and every projection
-- re-instantiates it (the A2b field position, which the explicit spelling
-- `{ fmap : (type a b. …) }` already used).
--
-- WHAT THIS ROW PINS, beyond "it compiles": TWO PROJECTIONS OF THE SAME FIELD
-- IN ONE BRANCH AT DIFFERENT INSTANTIATIONS (`Int -> Int` and `Int -> String`).
-- A checker that shared ONE instantiation of the captured field would refuse
-- the second one; a checker that made the field monomorphic would refuse the
-- first. The printed line carries both answers.
--
-- The dictionary is the A5 class, spelled the way every a5-hkt fixture and the
-- landed lens library spell it (the plain field), and the instance's body is
-- PARAMETRIC in `a`/`b` — which the constructor now requires, because the
-- projection may use any instantiation.

type Identity a
    = Identity a


type Functor f
    = Functor { fmap : (a -> b) -> f a -> f b }


functorIdentity : Functor Identity
functorIdentity =
    Functor { fmap = \g (Identity a) -> Identity (g a) }


fmapI : Functor Identity -> (Int -> Int) -> Identity Int -> Identity Int
fmapI d g xs =
    case d of
        Functor r ->
            r.fmap g xs


-- per-use instantiation: the SAME projected field, twice, at two types
twoUses : Functor Identity -> String
twoUses d =
    case d of
        Functor r ->
            let
                n =
                    r.fmap (\k -> k + 1) (Identity 41)

                s =
                    r.fmap String.fromInt (Identity 7)
            in
            case ( n, s ) of
                ( Identity a, Identity b ) ->
                    String.fromInt a ++ "|" ++ b


main : String
main =
    case fmapI functorIdentity (\n -> n + 1) (Identity 41) of
        Identity n ->
            String.fromInt n ++ "|" ++ twoUses functorIdentity
