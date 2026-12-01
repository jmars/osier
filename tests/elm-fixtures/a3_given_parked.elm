module A3GivenParked exposing (main)

-- POSITIVE (A3 P6/U4) — THE `given` INSIDE A POLYMORPHIC `type` BINDER.
--
-- This file was the NEGATIVE row of the same name (`a `given` constraint inside
-- a polymorphic `type` binder is parked (A2b)`): a constraint under a SKOLEM was
-- its own rule, and A3 U1 refused it by name rather than resolving an instance
-- for a variable the signature promises to keep abstract. P6/U4 lands the rule,
-- and the row FLIPS here to the positive it was parked for. Both binder seats
-- are in this one program:
--
--   * `twice`'s `type f.` is a SIGNATURE-level binder (the `bound` prefix). Its
--     `(given Functor f)` is the DEFERRED seat: resolution is ANSWERED `Nothing`
--     for it (Env.givenParameterNodes), so no instance is looked up, no choice
--     is recorded, and no call site of `twice` is spliced. Under the erased
--     reading the constraint IS the first ordinary parameter of a first-class
--     function type (`Functor f -> f Int -> f Int`), and `twice`'s body uses it
--     as exactly that: `r.fmap identity xs`. The dictionary arrives from
--     whoever instantiates `f` — here `use`'s body does it with `functorList`.
--     Resolving at the clause instead is what the old row pinned: `f` is a
--     skolem, no table row unifies, and the refusal read
--     `no instance for … Functor f matches … functorList : … Functor List`.
--   * `use`'s `(type f. …)` is a NESTED binder, i.e. a `TypeAnnotation.Bound`
--     inside a domain, and its body's arrow domains are dictionary positions
--     again (the door's `TA.Bound` arm restarts the spine) — so the surface is
--     legal where the parked rule used to refuse it.
--
-- WHAT THIS MEASURES, end to end: `main = use twice` with `twice` returning its
-- argument unchanged through the dictionary — 7 + 8 = 15. A door that refused
-- the nested binder reds the compile; a clause that resolved `twice`'s
-- constraint reds it too; a splice of `twice`'s dictionary at a call site
-- (`use twice functorList`) reds it by arity; and reading the dictionary as
-- anything but `f Int -> f Int` reds the 15.
--
-- WOULD FAIL: a `type f.` binder whose variable is kinded `KType` (the class
-- application `Functor f` is then kind-ill-formed — prescan clause (2),
-- `bindBinderNames` reads `Ctx.typeKinds`), a deferred parameter that still
-- records a choice (`a3GivenU2Rows` pins the count), and the two refusals the
-- unit must NOT widen: `a3_given_rank2` (a binder INSIDE a class argument) and
-- `given_codec_parametric` (a GADT index, rigid) stay refused, both on their own
-- gate rows.


type Functor f
    = Functor { fmap : (a -> b) -> f a -> f b }


given functorList : Functor List
functorList =
    Functor { fmap = map }


twice : type f. (given Functor f) -> f Int -> f Int
twice d xs =
    case d of
        Functor r ->
            r.fmap identity xs


use : (type f. (given Functor f) -> f Int -> f Int) -> Int
use g =
    sum (g functorList [ 7, 8 ])


main : Int
main =
    use twice
