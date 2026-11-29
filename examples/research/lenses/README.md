# Lenses: van Laarhoven's lens at the size the landed checker admits

A4's U2. The plan for this arc (`handoff-a4-plan`, ratified) said the whole
library typechecks and the seven laws print natively. **That claim was
falsified on the landed tree** (`handoff-a4-u1-review` F2), and this unit
re-measured the whole boundary probe-first on `main @04a24f2` (A4 U0's alias
fixes + U1's body-kinded `type f.` binder) before writing a line of library.
What follows is the map: the shape that compiles, the shapes that do not, with
the compiler's own verdict quoted verbatim, and the laws that hold.

> The reference document is `docs/lenses.md`; this file is the working record — every probe, the
> three field spellings, the boundary table and the next-unit spec.

**The printed line:** `"36|7|37|36|jo!|TTTTTTT|n=36"` (the `lens_example` gate
row). `37` is an `Int` and `jo!` a `String` computed through the SAME `run`, so
a checker that shared one instantiation of the field would red it; `n=36` is the
TYPE-CHANGING lens reading back through a different record type.

## The two files

`Lens.elm` (module `Lens`) — the library, self-contained:

- `type Functor f = Functor { fmap : (a -> b) -> f a -> f b }` — A5's class, the
  parameter a `Type -> Type` constructor;
- `type Identity a = Identity a` and `functorIdentity : Functor Identity` — the
  one instance `view`/`over`/`set` need. Two instances MAY coexist in this
  module because nothing here consumes a `given` (see "the same-module rule");
- `mapD : Functor f -> (a -> b) -> f a -> f b` — **the seat**: the ONE case on a
  dictionary in the library, in a plain top-level function;
- `type alias Lens s t a b = { run : (type f. Functor f -> (a -> f b) -> s -> f
  t), get : s -> a }` and `type alias Lens_ s a = Lens s s a a` (an alias of an
  alias — U0's sentinel fix is what lets it expand);
- `runFor`, `lens`, `runComp`, `compose`, `view`, `over`, `set`.

`LensExample.elm` (module `LensExample`) — the program: two `Person` lenses, a
pair lens, a composition, the seven laws, and one type-changing use.

## The shape, and why it is this shape

`lens`'s field is an **application of a top-level helper** (a lambda over the same
helper also compiles when the setter is consistent — see (b) below):

```elm
runFor : (s -> a) -> (s -> b -> t) -> Functor f -> (a -> f b) -> s -> f t
runFor get set d k s = mapD d (\b -> set s b) (k (get s))

lens : (s -> a) -> (s -> b -> t) -> Lens s t a b
lens get set = { run = runFor get set, get = get }
```

Three spellings were measured; for a builder generic in `s t a b` only the third
works (and (b) says why, with the monomorphic control that does accept it).

**(a) the case inside the field** — refused:

```elm
age : Lens Person Person Int Int
age = { run = \d k s -> case d of Functor r -> r.fmap (\b -> { name = s.name, age = b }) (k s.age)
      , get = .age }
```

> `err type error at 55:21: type variable a is rigid (from the signature) and cannot be unified with {name:String, age:a}`

This is the `lens_dict_case` fixture: the boundary pinned as a red-first row for
whatever checker unit closes it.

**(b) the case hoisted, but a GENERIC builder whose SETTER TYPE is inconsistent**
— refused:

```elm
lens : (s -> a) -> (s -> b -> s) -> Lens s t a b
lens get set = { run = \d -> \k -> \s -> mapD d (\b -> set s b) (k (get s)), get = get }
```

> `err type error at 34:1: annotation is too general: the definition specializes a type variable the annotation promises to keep general`

The refusing ingredient is the SETTER TYPE `s -> b -> s`, not the lambda: under a
`Lens s t a b` annotation it forces `t ~ s`, so the definition specializes a variable
the annotation promises to keep general. Re-measured on A4 U3's build (28 Nov 2026,
`docs/lenses.md` §2): the SAME lambda field with the CONSISTENT setter `s -> b -> t`
**compiles**, and a type-changing lens over it runs natively `"36"`; the helper spelling
(`run = runFor get set`) refuses identically to the lambda when the setter is
`s -> b -> s` (32:1). A monomorphic builder with the same lambda compiles too
(`mkAge : (Person -> Int) -> (Person -> Int -> Person) -> Lens Person Person Int Int`).
So the library uses the helper application because it keeps the one dictionary case at
a named seat (`mapD`), not because a lambda is refused.

**(c) the field an APPLICATION of the helper** — typechecks at any generality.
This is the library.

So the builder typechecks in shape (c), and with a consistent setter in (b)'s lambda
spelling too; with (a) the branch capture
meets the field's rigid skolem, and with (b) the definition is refused at its
own signature. `mapD` is one call away, so the cost of (c) is a helper, not a
capability.

## The boundary

The refused class is **"a projection taken inside a `case` on a dictionary whose
constructor parameter is not a flexible variable"**. Calibrated by four probes,
each one variable away from the boundary:

| probe (this unit's, on `main @04a24f2`) | verdict |
| --- | --- |
| `fmapGen : Functor f -> (a -> b) -> f a -> f b`, body `case d of Functor r -> r.fmap g xs` (generic `f`, plain function) | compiles, native `"1,2"` (the reviewer's `p2g`, re-run) |
| `fmapI : Functor Identity -> (Int -> Int) -> Identity Int -> Identity Int`, same body (**concrete `f`**, no binder, no field) | `err type error at 20:13: type variable a is rigid (from the signature) and cannot be unified with Int` |
| `ignore : Functor Identity -> Int`, body `case d of Functor r -> 0` (**case only**, branch ignores the payload) | compiles |
| `type alias Functor f = { fmap : … }`, `fmapRI d g xs = d.fmap g xs` at `Functor Identity` (**projection only**, no case) | compiles |
| the same four in a **polytype record field** | (a) refuses; (c) works |

So: the case alone is fine, the projection alone is fine, and a dictionary at a
concrete type refuses with **no binder, no skolem and no record field at all**.
The p2d class the review found is not "the binder" and not "the record field":
it is the pair, and it is pre-existing (the reviewer measured it identically on
the BASE build). This is why the library never spells `Functor Identity` — the
concrete dictionary is only ever passed THROUGH the field's polytype (`over`,
`set`), where it is instantiated at fresh variables and `mapD`'s own `f` unifies
with it at its own check.

INTERPRETATION (the root cause is the review's, not re-derived here): the
branch's field type is captured at the case (`Infer.elm`'s branch unification)
and the rigid ladder (`Unify.elm`'s `bindVar` rigid branch) refuses to identify
the captured generics with the concrete ones.

## The laws, and which of them the subset expresses

All seven are expressible and hold (`TTTTTTT`), because `get` beside `run` makes
every law a plain function equation:

1. `view l (set l v s) == v`
2. `set l (view l s) s == s`
3. `set l v2 (set l v1 s) == set l v2 s`
4. `over l id s == s`
5. `over l f (over l g s) == over l (f ∘ g) s`
6. `view (compose l1 l2) s == view l1 (view l2 s)`
7. `over (compose l1 l2) f s == over l1 (over l2 f) s`

`compose l1 l2` reads `l2` first (`runComp l1 l2 d k s = l2.run d (\a -> l1.run d
k a) s`), which is the order the laws are written in. Composition is a NAMED
function: shadowing `<<` is a nicety, not a step.

The two laws that would NOT be expressible without `get` are 1 and 2 — `view`
would have nowhere to come from; see the Const limit.

## The Const limit: why `get` is a field

`view` CANNOT be derived from `run` with one functor. The van Laarhoven
derivation needs `f := Const b`, a **partially applied** constructor, which
`kindAdmitsBinding` refuses by design. The closest spelling with Identity alone
is `over l id`, and it is correctly refused:

```elm
viewViaRun : Lens s t a b -> s -> t
viewViaRun l s = runIdentity (l.run functorIdentity (\a -> Identity a) s)
```

> `err type error at 50:1: annotation is too general: the definition specializes a type variable the annotation promises to keep general`

That refusal is the police doing its job (`\a -> Identity a` forces `t ~ a`,
which the annotation promises to keep general). `get` is the practical form van
Laarhoven himself recommends beside the composable encoding. Widening
`kindAdmitsBinding` to admit a partially applied constructor is parked as P10 —
a soundness-relevant change with its own row set, not this unit's.

## The same-module rule

The class and its only instance are siblings in `Lens.elm`. A SECOND `Functor`
instance (say `functorConst`) may sit beside `functorIdentity` **because this
library has no parametric `given` consumer**: every dictionary is an explicit
argument, so there is nothing to resolve and nothing to make ambiguous (A5's
`ambiguous instance` rule is about resolution). MEASURED: `functorIdentity` and
`functorList` side by side with a `mapD` use compile clean. A consumer that DID
spell `(given Functor f)` in this module would be refused the moment a second
instance landed.

A user module that spells the class in its own signature is refused (A5's P1,
from the lens side, MEASURED on this build):

```elm
import XClass exposing (Functor)
fmap2 : Functor f -> (a -> b) -> f a -> f b
```

> `err type error at 9:17: f is applied as a type constructor elsewhere in this annotation and cannot also be used as a type`

The kind table is per-file. `LensExample.elm` therefore never spells `Functor f`
— it imports `Lens`, `Lens_`, `lens`, `view`, `over`, `set`, `compose` and uses
them. (`import Lens exposing (..)` does not bring a plain function into scope;
the explicit list is the working spelling.)

## The alias findings (U0) this library sits on

Two PRE-EXISTING defects were fixed in A4 U0 because the lens is exactly their
shape (`handoff-a4-plan` §0b; `handoff-a4-u0-review`):

- **Finding A** — an alias whose generic's FIRST use is inside a nested `type`
  binder expanded with an EMPTY substitution: `Lens s t a b` would have been
  disconnected from its arguments and a `String` could flow through a declared
  `Int` at native speed. U0's `alias_poly_field_disconnect` row pins the fix;
  every generic of `Lens` is first used under the binder, so this library would
  have been the hole's first user.
- **Finding B** — two aliases shared one sentinel space, so `Lens_ s a = Lens s
  s a a` (an alias of an alias) hung the compiler. U0 gives each alias its own
  range; `Lens_` compiles here and the `alias_swap_hang` row pins the twin.

## The binder findings (U1's review), as this library meets them

- **N3 (review F3) — sibling binders are scope-blind.** Two ALPHA-DISTINCT
  binders reusing one name in one annotation are refused by rule (2)'s prescan,
  which walks the whole annotation. MEASURED on this build:
  `use : (type f. f Int -> Int) -> (type f. f Int Int -> Int) -> Int` →
  `err type error at 6:42: f is applied to 1 argument and to 2`. Fail-closed and
  misleading, not unsound; nothing in this library spells two binders.
- **N4 (review F4) — the binder's kind prescan reads row TAILS only.** A binder
  name used only as a BARE argument at a `KRow` ADT parameter is kinded `KType`.
  MEASURED: `use : (type r. Has r -> Int) -> Int` with `type Has r = Mk { x :
  Int | r }`, body projecting the row →
  `err type error at 20:42: cannot unify a with a (kind mismatch: a row variable
  vs a value type variable)` (fail-closed; the top-level prescan would have said
  `KRow`). `Lens`'s binder is head-applied (`f a`), so clause (1) kinds it and
  this edge is not on the library's path.

One more limit a library author meets immediately: `{ p | fld = x }` is
**monomorphic** in the updated field (`err type error at 11:1: annotation is too
general …`), which is why `lens` takes `s -> b -> t` and every setter is a
record LITERAL (`{ name = p.name, age = x }`). A polymorphic record update is
its own parked checker unit.

## Not here

No `view` through `run` (P10, the Const route). No `given` resolution inside the
binder (U4/P6 — the dictionary is always explicit). No profunctor optics,
prisms, traversals, Isos, `to`, `ix`, `at`. No `<<`/`>>` shadowing. No
type-changing record update (setters are literals). No `Lens'` spelling (primes
do not parse; `Lens_` does). The record-alias CONSTRUCTOR spelling is available
(`age = Lens run get`, MEASURED: compiles and runs), so a literal, the
constructor and `lens get set` all work; this file uses the builder.

## The next unit, if one is taken

The library is COMPLETE without a checker change; what a change would buy is the
ERGONOMIC spelling: `lens get set = { run = \d k s -> case d of … }` with the
dictionary cased in the field, and casing a dictionary at a concrete type. Both
are the same seat (the table above). Red-first rows are already in place:
`lens_dict_case` (the field-cased lens) — a checker unit that admits it flips
that row to a positive; the concrete-`Functor Identity` twin is one line of the
probe table above and should be pinned beside it. Neither is needed for the
seven laws, `compose`, `set`/`over`, or the type-changing lens.
