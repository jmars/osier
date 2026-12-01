# Lenses: van Laarhoven's lens at the size the landed checker admits

A4's U2. The plan for this arc (`handoff-a4-plan`, ratified) said the whole
library typechecks and the seven laws print natively. **That claim was
falsified on the landed tree** (`handoff-a4-u1-review` F2), and this unit
re-measured the whole boundary probe-first on `main @04a24f2` (A4 U0's alias
fixes + U1's body-kinded `type f.` binder) before writing a line of library.
What follows is the map: the shape that compiles, the shapes that do not, with
the compiler's own verdict quoted verbatim, and the laws that hold.

**UPDATE — the boundary this file pinned has been OPENED** (A4's existential
payload seat, on `main @16e5dc9`): the case inside the field and a dictionary at
a concrete type now compile, because the ctor's payload variables are quantified
AT THE FIELD (a `TForall` there) instead of at the constructor. Both rows are
positives now — `lens_dict_case` prints `"36"`, `lens_dict_proj` `"42|42|7"` —
and construction is checked against the field's polytype (a restricted field is
refused at the constructor). "The wall, opened" below is the current table; the
sections before it are kept as the record of what was measured when.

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

`lens`'s field is an **application of a top-level helper**:

```elm
runFor : (s -> a) -> (s -> b -> t) -> Functor f -> (a -> f b) -> s -> f t
runFor get set d k s = mapD d (\b -> set s b) (k (get s))

lens : (s -> a) -> (s -> b -> t) -> Lens s t a b
lens get set = { run = runFor get set, get = get }
```

Three spellings were measured. All three now compile at any generality; the one
still refused in this family is the SETTER'S TYPE.

**(a) the case inside the field** — ADMITTED (A4's existential payload seat):

```elm
age : Lens Person Person Int Int
age = { run = \d k s -> case d of Functor r -> r.fmap (\b -> { name = s.name, age = b }) (k s.age)
      , get = .age }
```

This is the `lens_dict_case` fixture: a natrun printing `"36"`, the same value
the library's helper spelling prints. It refused on the landed U0+U1 checker:

> `err type error at 55:21: type variable a is rigid (from the signature) and cannot be unified with {name:String, age:a}`

The seat was the QUANTIFICATION POSITION, not the case. `a`/`b` are free in the
ctor's record argument and absent from its result, so `Env.ctorScheme` quantified
them at the CONSTRUCTOR and a `case` bound them as rigid existentials.
`Env.quantifyPayloadFields` quantifies a variable PRIVATE to one FUNCTION-typed
field of a record argument AT THAT FIELD, so the branch binds a record whose
field is a POLYTYPE and every projection instantiates it afresh — exactly what
the explicit `{ fmap : (type a b. …) }` field always did. The implicit and the
explicit spelling now agree.

**(b) the case hoisted, but a GENERIC builder whose SETTER TYPE is inconsistent**
— refused:

```elm
lens : (s -> a) -> (s -> b -> s) -> Lens s t a b
lens get set = { run = \d -> \k -> \s -> mapD d (\b -> set s b) (k (get s)), get = get }
```

> `err type error at 34:1: annotation is too general: the definition specializes a type variable the annotation promises to keep general`

The refusing ingredient is the SETTER TYPE `s -> b -> s`, not the lambda: under a
`Lens s t a b` annotation it forces `t ~ s`, so the definition specializes a variable
the annotation promises to keep general. Re-measured on this docs unit's build (29 Nov
2026, `docs/lenses.md` §2): the SAME lambda field with the CONSISTENT setter `s -> b -> t`
**compiles**, and a type-changing lens over it runs natively `"36"`; the helper spelling
(`run = runFor get set`) refuses identically to the lambda when the setter is
`s -> b -> s` (32:1). A monomorphic builder with the same lambda compiles too
(`mkAge : (Person -> Int) -> (Person -> Int -> Person) -> Lens Person Person Int Int`).
So the library uses the helper application because it keeps the one dictionary case at
a named seat (`mapD`), not because a lambda is refused.

**(c) the field an APPLICATION of the helper** — typechecks at any generality.
This is the library.

So the builder typechecks in all three shapes now, and the helper (c) is a STYLE
choice, not a capability: `mapD` is one call away and keeps the case at one named
seat. With (b) the definition is still refused at its own signature — that wall is
the setter's type, and it is load-bearing.

## The wall, opened

The refused class on the landed U0+U1 checker was **"a projection taken inside a
`case` on a dictionary whose constructor parameter is not a flexible variable —
concrete or skolem"**. Both halves are now admitted. Calibrated by probes one
variable away from the boundary; every line re-measured on this docs unit's
build (`main @16e5dc9`, seam `compiler.js`, 3,374,108 B), the verdict quoted
from the `.ssa`'s first line and, where it runs, the native stdout:

| probe | verdict |
| --- | --- |
| `fmapGen : Functor f -> (a -> b) -> f a -> f b`, body `case d of Functor r -> r.fmap g xs` (generic `f`) | compiles, native `"1,2"` |
| `fmapI : Functor Identity -> (Int -> Int) -> Identity Int -> Identity Int`, same body (**concrete `f`**) | **compiles, native `"42"`** — was `err type error at 20:13: type variable a is rigid (from the signature) and cannot be unified with Int` |
| the SAME program with an EXPLICIT `{ fmap : (type a b. …) }` field | compiles, native `"42"` — the implicit and explicit spellings now agree |
| `ignore : Functor Identity -> Int`, body `case d of Functor r -> 0` (**case only**) | compiles |
| `type alias Functor f = { fmap : … }`, `fmapRI d g xs = d.fmap g xs` at a concrete `f` (**projection only**) | compiles |
| the DIRECT case in a `Lens` field (gate row `lens_dict_case`) | **compiles, native `"36"`** |
| the SAME captured field projected TWICE in one branch, at `Int -> Int` and `Int -> String` (gate row `lens_dict_proj`) | **compiles, native `"42\|42\|7"`** — a checker that shared one instantiation reds the line |
| a dictionary field RESTRICTED to one instantiation (`fmap = restricted`), constructed then used at another through a generic `fmap` | **refused at the CONSTRUCTOR**: `err type error at 24:5: type variable a is rigid (from the signature) and cannot be unified with Int` — an UNSOUND ACCEPT before the seat |

The last line is the TIGHTENING, and it is what makes the opened projection
sound: construction is checked against the field's POLYTYPE, so the supplied
field must be parametric in the variables the projection will instantiate.

What remains refused, each measured here and each one row or probe away from
the boundary:

| wall | verdict | seat |
| --- | --- | --- |
| the record-ALIAS ctor spelling: `type alias W = { f : a -> a }`, `W (\x -> x)`, `case w of W f -> f 1` | `err type error at 14:13: cannot unify number with a` (the ADT twin compiles) | `recordAliasCtorScheme` does not share `ctorScheme` (`Env.elm:336-353`) — the next checker unit, named as such |
| SETTER TYPE `s -> b -> s` in a generic builder | `err type error at 29:1: annotation is too general …` (forces `t ~ s`) | the too-general police, by design |
| `{ v : a, f : a -> Int }`, `r.f 1` | `err type error at 17:13: cannot unify number with a` — a shared variable stays ONE rigid var | the narrowness of `outside` — wanted |
| a NON-FUNCTION field `Box { v : a }` | `err type error at 12:1: type variable a is rigid (from the signature) and cannot be unified with Int` — stays existential | wanted |
| a ctor applied to a record VARIABLE, not a literal (`Functor rec`, `let r = … in Functor r`) | `err type error at 19:5: a polymorphic type may not be unified — annotate the argument ((a -> b) -> List a -> List b vs (type a b. (a -> b) -> c a -> c b))` | PRE-EXISTING under the explicit spelling; every in-tree dictionary is a record LITERAL |

INTERPRETATION (the root cause is the seat unit's, re-measured here, not
re-derived): the branch bound the payload's field at generics quantified at the
CONSTRUCTOR, so the rigid ladder (`Unify.elm`'s `bindVar`) refused to identify
them with the concrete ones. Quantifying at the field moves the quantifier to a
position the checker already instantiates per projection.

`lens_dict_case` is therefore a POSITIVE now; it is the row the seat flipped.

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

The two laws that would otherwise not be expressible are 1 and 2; the library
reads them off `get`, which is the practical form van Laarhoven recommends
beside the composable encoding (the Const route exists now — see below — and
still leaves `get` the cheaper read).

## `get` beside the Const route (P10, LANDED)

When A4 landed, `view` could NOT be derived from `run`: the derivation needs
`f := Const b`, a **partially applied** constructor, which `kindAdmitsBinding`
refused by design. That was parked as P10 and has since LANDED — the checker
rule is `docs/hkt.md` §8's P10 row and `docs/lenses.md` §8, the gate row is
`lens_view_const`:

```elm
type Const b a = Const b

fmapConst : (a -> b) -> Const c a -> Const c b
fmapConst g (Const x) = Const x

functorConst : Functor (Const c)
functorConst = Functor { fmap = fmapConst }

viewConst : Lens s t a b -> s -> a
viewConst l s = getConst (l.run functorConst (\x -> Const x) s)
```

The unifier needed the constructor's ARITY to tell that partial application from
a saturated one (`List Int` is the same `TCon` shape), so `Env.ctorArities`
feeds `Unify.State.ctorArities` and the guard admits `TCon n args` at kind `k`
iff `arity n - length args == k`. Saturated and over-applied applications are
still refused (`hkt_partial_saturated`, `hkt_partial_overapply`).

The Identity-only spelling is still refused, and correctly — `over l id`:

```elm
viewViaRun : Lens s t a b -> s -> t
viewViaRun l s = runIdentity (l.run functorIdentity (\a -> Identity a) s)
```

> `err type error at 50:1: annotation is too general: the definition specializes a type variable the annotation promises to keep general`

That refusal is the police doing its job (`\a -> Identity a` forces `t ~ a`,
which the annotation promises to keep general) and has nothing to do with Const.

This library keeps `get` anyway: it is one field, it reads without building a
functor dictionary, and the laws above are stated with it.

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

No `view` through `run` in this file (`get` is the library's read; the Const
derivation is `docs/lenses.md` §8's, row `lens_view_const`). No `given` resolution inside the
binder (U4/P6 — the dictionary is always explicit). No profunctor optics,
prisms, traversals, Isos, `to`, `ix`, `at`. No `<<`/`>>` shadowing. No
type-changing record update (setters are literals). No `Lens'` spelling (primes
do not parse; `Lens_` does). The record-alias CONSTRUCTOR spelling is available
when its arguments are plain functions (`age = Lens runA getA`, MEASURED on this
build: compiles, native `"36"`), so a literal, that constructor and
`lens get set` all work; this file uses the builder. What the seat did NOT
reach is an alias ctor over a POLYTYPE FIELD (`W (\x -> x)` — see the section
below).

## The alias-ctor pattern seats, as landed

The checker seat is landed AND the alias-ctor seat is landed after it
(`recordAliasCtorScheme` runs the same field quantification as the ADT path; the
pre-seat spelling was an unsound accept — plain field access through the alias
was per-use polymorphic, no case needed). **This section used to say the `case`
had no seat; it has one, and it is measured.** `Type.Exhaustive.specializeRecord`
keeps a constructor-headed row over a record column (an ADT tag's result type
cannot meet a record column, and the GADT spelling that could is refused at the
declaration), and the pattern compiler binds the alias's fields by `VField` with
no test at all. Measured by gate row (`aliassador_*`): bare-exposed `W v` works;
a qualified `AliassadorXaux.W v` or `Y.W v` (import-as) works when the defining
module is in the program (`aliassador_xqualrun`) and is refused loudly when it is
not (`xqual`/`xas`); a sub-pattern that would need a SECOND TEST on a field
(`C (Just v)`) is refused by a named sentence (`aliassador_nest`), while the
irrefutable `C (v as x)` binds the field's own value under both names
(`aliassador_as`). Nothing the seven laws, `compose`, `set`/`over` or the
type-changing lens need depends on it.
