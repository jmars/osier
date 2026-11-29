module HktFunctorList exposing (main)

-- POSITIVE (A5 U3) — THE GIVEN-FUNCTOR COMPOSITION: A CLASS OVER A TYPE
-- CONSTRUCTOR, ONE INSTANCE, ONE PARAMETRIC CONSUMER, RUN.
--
-- This is the plan's §1 D6 program, and the whole point of A5 U3: HKT (the
-- kind `Type -> Type`, `TApp`, the unifier's two rules) meets A3 (the `given`
-- instance table and the once-per-callee-clause resolution) and NOTHING NEW
-- HAS TO BE WRITTEN. `type Functor f` kinds `f` by its DECLARATION (the ctor's
-- field says `f a`, so `collectFileTypeKinds`' clause gives `Type -> Type`);
-- `given functorList : Functor List` is checked by the declaration seat (List
-- is arity 1 in the builtin table); the consumer's `(given Functor f)` is a
-- `Type -> Type` variable — prescan clause (2) kinds it from the class's
-- parameter and clause (1) from the body's `f a`, and they agree.
--
-- THREE SEATS, all A5 U2's or A3's:
--   * `Functor { fmap : (a -> b) -> f a -> f b }` — the class. `a`/`b` are the
--     ctor's existentials; `f` is the ADT's parameter, kinded by the
--     declaration.
--   * `given functorList : Functor List` — the INSTANCE. Its scheme body is
--     `TCon "HktFunctorList.Functor" [TCon "List" []]`; the bare
--     constructor `List` is exactly what `bindVar`'s KArrow branch admits.
--   * `fmap : (given Functor f) -> (a -> b) -> f a -> f b` — the USE SITE.
--     Resolution runs ONCE at this clause, before the body, against a table
--     holding exactly one `Functor` instance, and the dictionary is an
--     ordinary argument (the body cases over it).
--
-- The body's `Functor r` pattern unifies `Functor f'` with `Functor f` and the
-- field's `f' a'` with `f a` — a TApp/TApp decomposition (unifier rule (i), the
-- head is SHARED, not duplicated). The call `fmap String.fromInt [ 1, 2 ]`
-- binds `f := List` from the argument (rule (ii)), so `a := Int`, `b := String`
-- and the result is `List String`.
--
-- NOT RED-FIRST, BY DESIGN: this unit is a PROVE unit (plan §6 U3 — "EXPECT
-- ZERO src change"). The A5 U2 worker measured this exact program compiling
-- and printing `1,2` on the U2 tree, with no U3 code written for it; the row
-- exists so a regression in the kind prescan, the TApp rules or the resolver
-- has a fixture that reds. The `given` marker is what makes it a row of the
-- instance table; the printed value is what makes it a COMPOSITION and not
-- three separate features.
--
-- WOULD FAIL: a class parameter that never gets its KArrow kind (the
-- declaration seat refuses `Functor List` — "List has kind …" or "is a type,
-- not a type constructor"), a `bindVar` that refuses a bare `TCon _ []` under a
-- KArrow var (no instance / cannot unify), a resolution that runs per BRANCH
-- (a second recorded choice) or per CALL (two different dictionaries), and a
-- TApp that survives `zonk` (the lowered field would not be a record).
--
-- Output: "1,2".


type Functor f
    = Functor { fmap : (a -> b) -> f a -> f b }


given functorList : Functor List
functorList =
    Functor { fmap = map }


fmap : (given Functor f) -> (a -> b) -> f a -> f b
fmap d g xs =
    case d of
        Functor r ->
            r.fmap g xs


main : String
main =
    String.join "," (fmap String.fromInt [ 1, 2 ])
