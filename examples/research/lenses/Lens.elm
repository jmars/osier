module Lens exposing
    ( Functor(..)
    , Identity(..)
    , Lens
    , Lens_
    , compose
    , functorIdentity
    , lens
    , mapD
    , over
    , runComp
    , runFor
    , runIdentity
    , set
    , view
    )

-- A4 U2 — VAN LAARHOVEN LENSES, at the size the LANDED checker admits.
--
-- The lens type is van Laarhoven's:
--
--   Lens s t a b = { run : (type f. Functor f -> (a -> f b) -> s -> f t)
--                  , get : s -> a }
--
-- `run` is the composable encoding: for any functor `f`, given a way to put a
-- `b` into `f` and a way to read an `a` out of an `s`, produce an `f t`. The
-- `type f.` binder makes `f` a RIGID constructor variable inside the field
-- (A4 U1's body-kinded binder: `f` is applied to one argument in the field, so
-- it is kinded `Type -> Type`), and `Functor f` is an ordinary ARGUMENT — A3's
-- elaborations of `given` are dictionary passing, so `Functor f =>` is this
-- arrow, passed by hand. There is no `given` resolution anywhere in this file.
--
-- `get` is a SEPARATE field, not derived from `run`: deriving it needs
-- `f := Const b`, a PARTIALLY APPLIED constructor, which `kindAdmitsBinding`
-- refuses by design (`cannot unify a b with Const a b`) — the Const limit.
-- `view l = l.get` is the honest way to read, and it is the shape van Laarhoven
-- himself recommends beside the composable encoding.
--
-- THE ONE STRUCTURAL RULE THIS LIBRARY EXISTS TO SHOW: **the dictionary is
-- never cased inside a polymorphic-record field.** Three measured spellings,
-- and only the third typechecks (all on the A4 U0+U1 tree, quoting the
-- compiler's own first line):
--
--   1. `run = \d k s -> case d of Functor r -> r.fmap (...) (...)` inside the
--      `Lens` literal refuses `type variable a is rigid (from the signature)
--      and cannot be unified with ...` — the branch capture of a dictionary
--      whose `f` is the field's rigid skolem, then the field projection.
--   2. the same body hoisted into a top-level helper whose `f` is an ordinary
--      generic (`mapD` below) still refuses INSIDE A GENERIC BUILDER — one whose
--      own parameters are the lens's `s t a b` — when the field is written as a
--      LAMBDA is FINE: MEASURED, a generic builder with field
--      `run = \d k s -> mapD d (\b -> set s b) (k (get s))` compiles and runs.
--      The `annotation is too general` refusals the probes recorded came from
--      the probe's SETTER TYPE `s -> b -> s`, which forces `t ~ s` — the
--      helper spelling refuses identically with that setter.
--   3. the field written as an APPLICATION of a top-level helper
--      (`run = runFor get set`) typechecks at ANY generality, which is what this
--      builder needs. (A hand-written literal at concrete types accepts either
--      form — `run = \d k s -> mapD d … ` works there — and so does the
--      record-alias constructor `Lens run get` — the builder accepts either
--      form; the APPLICATION is a style choice, not a requirement.)
--
-- So `mapD` is the seat: it is where the case on the dictionary happens, and it
-- only ever happens at a FLEX `f`. Every user of this library gets `f`
-- instantiated per use, and `over`/`set` pass the concrete `functorIdentity` at
-- the USE site (through `run`'s polytype), never at a case site.
--
-- WHY THE WALL IS NOT "THE BINDER" (MEASURED, and the sharpest datum here): a
-- dictionary at a CONCRETE type fails the same way with no binder, no skolem
-- and no record field at all —
--
--   fmapI : Functor Identity -> (Int -> Int) -> Identity Int -> Identity Int
--   fmapI d g xs = case d of Functor r -> r.fmap g xs
--
-- refuses `type variable a is rigid (from the signature) and cannot be unified
-- with Int` at `r.fmap`. Casing on a dictionary is admitted only while the
-- dictionary's constructor parameter is still a plain flexible variable
-- (`fmapGen : Functor f -> (a -> b) -> f a -> f b` works). The binder-skolem and
-- the concrete-type cases are the same seat.
--
-- NOT HERE, and each is a checker unit of its own: the Const route (P10), a
-- polymorphic record update (`{ p | f = x }` is monomorphic — setters are
-- record literals, which is why `lens` takes `s -> b -> t`), `given` resolution
-- inside the binder (U4/P6), a trait-style `Lens'` spelling (primes do not
-- parse; `Lens_` does), and cross-module kinds (a USER module cannot spell
-- `Functor f` in its own signature — keep the class here).


-- THE INSTANCE. One functor is all a `view`/`set`/`over` needs; composition is
-- parametric in `f`, so `compose` needs no second instance. Two instances MAY
-- coexist in this module because nothing here consumes a `given` — the
-- dictionary is always an explicit argument (A5's ambiguity rule is about
-- resolution, and this file never resolves).
type Identity a
    = Identity a


type Functor f
    = Functor { fmap : (a -> b) -> f a -> f b }


functorIdentity : Functor Identity
functorIdentity =
    Functor { fmap = \g (Identity a) -> Identity (g a) }


runIdentity : Identity a -> a
runIdentity (Identity a) =
    a


-- THE SEAT. A case on a dictionary, at a FLEX `f`, in a plain top-level
-- function. This one shape is admitted; the same shape under a binder's skolem
-- or at a concrete `f` is not (see the header).
mapD : Functor f -> (a -> b) -> f a -> f b
mapD d g xs =
    case d of
        Functor r ->
            r.fmap g xs


type alias Lens s t a b =
    { run : (type f. Functor f -> (a -> f b) -> s -> f t)
    , get : s -> a
    }


-- The simple (non-type-changing) lens, spelled as an ALIAS OF AN ALIAS. This is
-- the shape U0's sentinel fix unblocked: before it, `Lens_` expanded with an
-- empty substitution.
type alias Lens_ s a =
    Lens s s a a


-- The builder's field body: an application OR a lambda both typecheck (see
-- rule 2/3 above — the earlier "never a lambda" was the setter-type wall).
runFor : (s -> a) -> (s -> b -> t) -> Functor f -> (a -> f b) -> s -> f t
runFor get set d k s =
    mapD d (\b -> set s b) (k (get s))


lens : (s -> a) -> (s -> b -> t) -> Lens s t a b
lens get set =
    { run = runFor get set
    , get = get
    }


-- Composition, inner lens first: `compose outer inner` reads `inner` then
-- `outer`. The inner lens's `a b` are the outer's `s t`, which is the whole
-- point of the encoding: `run` threads ONE dictionary and ONE continuation
-- through both.
runComp : Lens a b x y -> Lens s t a b -> Functor f -> (x -> f y) -> s -> f t
runComp l1 l2 d k s =
    l2.run d (\a -> l1.run d k a) s


compose : Lens a b x y -> Lens s t a b -> Lens s t x y
compose l1 l2 =
    { run = runComp l1 l2
    , get = \s -> l1.get (l2.get s)
    }


view : Lens s t a b -> s -> a
view l =
    l.get


-- `over`/`set` are the USE SITE where the dictionary is CONCRETE
-- (`functorIdentity`): it is passed THROUGH the field's polytype, so it is
-- instantiated at fresh variables and the case downstream still sees a flex
-- `f`. Passing it to a `case` directly is what refuses.
over : Lens s t a b -> (a -> b) -> s -> t
over l g s =
    runIdentity (l.run functorIdentity (\a -> Identity (g a)) s)


set : Lens s t a b -> b -> s -> t
set l b =
    over l (\_ -> b)
