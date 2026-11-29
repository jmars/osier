module A5Functor exposing (main)

-- A5 — HIGHER-KINDED TYPES: A CLASS OVER A TYPE CONSTRUCTOR, ONE INSTANCE, A
-- PARAMETRIC CONSUMER, RUN.
--
-- The WBY/Kmett `Functor` shape, at the size v1 admits. `type Functor f` is an
-- ordinary ADT whose PARAMETER `f` is a type constructor (`Type -> Type`),
-- kinded by the declaration: the ctor's field says `f a`, and A5 U2's
-- `collectFileTypeKinds` clause reads that head application. `given functorList
-- : Functor List` is the instance, and its scheme body is
-- `TCon "A5Functor.Functor" [TCon "List" []]` — a BARE constructor, which is
-- exactly what `bindVar`'s KArrow branch admits. `fmap` is the parametric
-- consumer: its `(given Functor f)` is a constructor variable, kinded from the
-- class's parameter POSITION (prescan clause 2) and from its body's `f a`
-- (prescan clause 1), and the two agree.
--
-- WHAT THE PROGRAM SHOWS, in order:
--
--   * the CLASS — `Functor { fmap : (a -> b) -> f a -> f b }`. `a` and `b` are
--     the ctor's own generics; `f` is the ADT's parameter. The field's type is
--     the one place a constructor kind is spelled today: there is no
--     `(f : Type -> Type)` annotation syntax in v1 (docs/hkt.md, P3).
--   * the INSTANCE — `given functorList : Functor List`, a record holding the
--     List map. The `given` marker is what puts it in the instance table; the
--     declaration seat checks that `List` really is a `Type -> Type` (it is
--     arity 1 in the builtin table).
--   * the CONSUMER — `fmap : (given Functor f) -> (a -> b) -> f a -> f b`. The
--     dictionary is an ordinary argument (A3's elaboration), so the body cases
--     over it and calls its field: `r.fmap g xs` at the field's `f' a'`, which
--     unifies with `f a` by the TApp/TApp decomposition (unifier rule (i), the
--     head is SHARED).
--   * THREE USES AT TWO ELEMENT TYPES — `fmap String.fromInt [ 1, 2 ]`,
--     `fmap String.fromInt (fmap double [ 3, 4 ])` (nested: the inner call's
--     result is a `List Int`, which the outer maps to `List String`) and
--     `fmap double` under it. Each use instantiates the signature's quantifiers
--     independently (`f` is a free var of the TApp, so `generalize` quantifies
--     it), which is why one signature can be read at two element types in one
--     module.
--   * THE DICTIONARY IS INSERTED, NOT SPELLED — the call sites write
--     `fmap double [ 3, 4 ]`, three arguments where the signature has four: the
--     resolver supplies `functorList` at the `given` position. Spelling it by
--     hand (`fmap functorList double [ 3, 4 ]`) is REFUSED in this module
--     (`cannot unify a -> b with A5Functor.Functor List` — MEASURED): with a
--     candidate in the table the parameter is filled, and the explicit argument
--     then lands on the next one. Passing it by hand is the CROSS-module
--     spelling, where the caller's table holds no candidate (docs/implicits.md
--     §5.3).
--
-- THE ONE-INSTANCE BOUNDARY: a SECOND `Functor` instance in this module would
-- make `fmap` refuse at its own signature — resolution runs once per callee
-- clause against the scoped table, so two candidates for the same parametric
-- constraint are ambiguous (`ambiguous instance for …Functor a`, the
-- `hkt_functor_ambig` row). The Maybe twin therefore lives in its own module
-- beside this one (`FunctorMaybe.elm`), which is the v1 rule and not tidiness.
--
-- NOT CLAIMED: kind polymorphism (no `type f.` binder over a constructor
-- variable — `hkt_binder`), higher-rank kinds (`f g a` — `hkt_domain`), kind
-- annotation syntax, cross-module classes (the kind table is per-file), or
-- lenses (`forall f. Functor f => …` needs rank-2 OVER a constructor variable).
--
-- Output: "1,2|6,8".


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


double : Int -> Int
double n =
    n * 2


main : String
main =
    String.join "," (fmap String.fromInt [ 1, 2 ])
        ++ "|"
        ++ String.join "," (fmap String.fromInt (fmap double [ 3, 4 ]))
