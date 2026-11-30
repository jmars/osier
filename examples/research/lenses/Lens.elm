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
-- `get` is a SEPARATE field, and this file keeps it as the library's read:
-- deriving `view` from `run` needs `f := Const b`, a PARTIALLY APPLIED
-- constructor, which the checker refused when A4 landed (`cannot unify a b with
-- Const a b`) — the Const limit. THAT IS NO LONGER REFUSED (P10: the gate row
-- `lens_view_const` derives `view` through Const, `docs/lenses.md` §8); `get`
-- stays because it is one field and reads without a functor dictionary, and it
-- is the shape van Laarhoven himself recommends beside the composable
-- encoding.
--
-- THE DICTIONARY CASE, AND WHERE IT IS ADMITTED. A `case` on a dictionary may
-- project its payload field at ANY instantiation — a concrete constructor
-- parameter (`Functor Identity`, the `fmapI` shape) and this file's `type f.`
-- skolem alike. That is A4's existential payload seat
-- (`Env.quantifyPayloadFields`): a variable PRIVATE to one FUNCTION-typed field
-- of a record ARGUMENT is quantified in a `TForall` AT THAT FIELD, so a branch
-- binds a record whose field is a POLYTYPE and every projection instantiates it
-- fresh. So all three spellings typecheck:
--
--   1. `run = \d k s -> case d of Functor r -> r.fmap (...) (...)` — the DIRECT
--      spelling, inside the `Lens` literal. This refused before the seat
--      (`type variable a is rigid (from the signature) and cannot be unified
--      with ...`: the payload variables were quantified at the CONSTRUCTOR and
--      the branch bound them rigid). It is the shape `lens_dict_case` pins,
--      printing "36".
--   2. the same body hoisted into a top-level helper whose `f` is an ordinary
--      generic (`mapD` below) — always worked, still does.
--   3. the field written as an APPLICATION of a top-level helper
--      (`run = runFor get set`) — what this builder uses. It is now a STYLE
--      choice, not a requirement: (1) and (2) work at any generality. What is
--      still refused in this family is the SETTER'S TYPE `s -> b -> s`
--      (`annotation is too general`: it forces `t ~ s`), never the lambda.
--
-- CONSTRUCTION is checked against the field's POLYTYPE, so an instance must be
-- PARAMETRIC in the field's variables: a dictionary field restricted to one
-- instantiation is refused at the constructor. That tightening is what makes
-- the opened projection sound.
--
-- So `mapD` stays the seat by choice: one named place where the dictionary is
-- cased, at a FLEX `f`. `over`/`set` pass the concrete `functorIdentity` at the
-- USE site, THROUGH `run`'s polytype, so each use is instantiated afresh.
--
-- STILL REFUSED, each a checker unit of its own: the record-ALIAS CONSTRUCTOR
-- spelling (`W (\x -> x)` + case + projection) keeps the OLD existential
-- reading — `recordAliasCtorScheme` does not share the ADT ctor path, so it
-- refuses `cannot unify number with a` where the ADT twin compiles; a
-- constructor applied to a record VARIABLE instead of a literal (`a polymorphic
-- type may not be unified`); a variable SHARED between two payload fields (it
-- stays ONE rigid variable, so `r.f 1` on `{ v : a, f : a -> Int }` refuses); a
-- non-function field (still existential); a polymorphic
-- record update (`{ p | f = x }` is monomorphic — setters are record literals,
-- which is why `lens` takes `s -> b -> t`); `given` resolution inside the
-- binder (U4/P6); a trait-style `Lens'` spelling (primes do not parse; `Lens_`
-- does); and cross-module kinds (a USER module cannot spell `Functor f` in its
-- own signature — keep the class here).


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


-- THE LIBRARY'S SEAT, kept by choice. A case on a dictionary, at a FLEX `f`, in
-- a plain top-level function: one named place where the payload is projected, so
-- `over`/`set` never case on the concrete instance. The DIRECT spelling inside a
-- lens field is admitted too (see the header), so this is a style choice.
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
-- (`functorIdentity`): it is passed THROUGH the field's polytype, so it arrives
-- at every use instantiated at fresh variables and `mapD`'s own `f` takes them.
over : Lens s t a b -> (a -> b) -> s -> t
over l g s =
    runIdentity (l.run functorIdentity (\a -> Identity (g a)) s)


set : Lens s t a b -> b -> s -> t
set l b =
    over l (\_ -> b)
