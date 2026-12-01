# Lenses in Osier (A4, v1) — van Laarhoven's lens at the size the checker admits

A4 landed in four units on `main`: **U0** the two alias soundness fixes the lens sits on
(`27da1cf`), **U1** P5 — a nested `type f.` binder whose constructor variable takes its kind
from its uses (`04a24f2`), **U2** the library, the example and the seven laws (`ecd6ba7`), and
**U3** this document. What it buys: a working van Laarhoven lens — `view`/`over`/`set`, a
builder, `compose`, a type-changing lens — as a **record of a rank-2 `run` and a `get`**, with
every law checked by one gate row and the boundary pinned by another.

The one-sentence version: **a lens is `{ run : (type f. Functor f -> (a -> f b) -> s -> f t),
get : s -> a }`; `run` is rank-2 over a constructor variable, the dictionary is an ordinary
explicit argument, and the `case` on that dictionary may project its field at ANY instantiation —
concrete or skolem — because the constructor's payload variables are quantified AT THE FIELD that
mentions them, not at the constructor.**

Everything below was re-measured on this docs unit's build (`main @16e5dc9` + docs only;
seam-built `compiler.js`, 3,374,108 B). The gate rows are the register; the probe sentences are
quoted verbatim from the compiler's own first line.

## 1. The surface

```elm
type alias Lens s t a b =
    { run : (type f. Functor f -> (a -> f b) -> s -> f t)
    , get : s -> a
    }
```

- The **alias of record** is the only lens-as-value spelling the position rule admits
  (`A4 Q4`). The alternatives are refused BY NAME by the A2b position rule — a constructor
  argument or a bare alias top gets ``a `type` binder is allowed only in a function's argument
  or result position, a record field, or a let annotation``. Opening either is a new position
  with no row, and A4 does not.
- The simple lens is an **alias of an alias**: `type alias Lens_ s a = Lens s s a a`. This
  is the shape U0's sentinel fix unblocked; before it, `Lens_` expanded with an empty
  substitution (§9).
- **`Lens'` does not parse.** Primes are not identifier characters: `type alias Lens' s a = …`
  → `err parse error at row 4 column 16: unexpected character`. `Lens_` parses and is the
  spelling the library uses.
- The record-alias **CONSTRUCTOR** is available too: `age = Lens runA getA` (plain top-level
  functions as the arguments) typechecks and runs (MEASURED, `"36"`), so a literal, the
  constructor and `lens get set` are all admitted. An alias ctor over a POLYTYPE FIELD is the
  one shape §3 still refuses.
- The **class** is A5's, declared beside its instance in the library module:
  `type Functor f = Functor { fmap : (a -> b) -> f a -> f b }`, `given functorIdentity :
  Functor Identity`. The dictionary is an **ordinary explicit argument** (`Functor f -> …`
  inside the binder), which is A3's D3 elaboration of `given`: `Functor f => …` *is* this arrow
  after dictionary passing. `(given Functor f)` inside a polymorphic binder stays parked
  (§8, U4/P6).
- Kinds are per FILE (A5), so the class lives in the lens module and a user module imports its
  functions, never spells `Functor f` (§7).

## 2. The admitted shape, and the one dictionary case

The library's builder:

```elm
runFor : (s -> a) -> (s -> b -> t) -> Functor f -> (a -> f b) -> s -> f t
runFor get set d k s =
    mapD d (\b -> set s b) (k (get s))


lens : (s -> a) -> (s -> b -> t) -> Lens s t a b
lens get set =
    { run = runFor get set
    , get = get
    }
```

`mapD` is **the seat**: the ONE `case` on a dictionary in the library, in a plain top-level
function whose `f` is a **flexible** variable:

```elm
mapD : Functor f -> (a -> b) -> f a -> f b
mapD d g xs =
    case d of
        Functor r ->
            r.fmap g xs
```

Every user of the library gets `f` instantiated per use; `over`/`set` pass the concrete
`functorIdentity` **through** the field's polytype, so it arrives at `mapD`'s own check at fresh
variables and the case still sees a flex `f`.

**A lambda field is admitted when the setter is consistent** — a correction to the arc's own
probe record. The probes that recorded a generic builder as refused (`annotation is too
general`, `q3`/`p2i`, 34:1/29:1) spelled the setter `s -> b -> s` under a `Lens s t a b`
annotation, which forces `t ~ s` — the *definition specializes a type variable the annotation
promises to keep general*. Re-measured here with the **consistent** setter type `s -> b -> t`:

| builder field (`lens : (s -> a) -> (s -> b -> t) -> Lens s t a b`) | verdict |
| --- | --- |
| `run = \d k s -> mapD d (\b -> set s b) (k (get s))` | **compiles**; a type-changing lens over it runs natively `"36"` |
| `run = \d -> \k -> \s -> mapD d (\b -> set s b) (k (get s))` (curried) | **compiles** |
| `run = runFor get set` (the library) | **compiles** |
| the same lambda with the setter `s -> b -> s` | `err type error at 32:1: annotation is too general …` |
| the same lambda with the helper, setter `s -> b -> s` | the same sentence |

So the wall in that family is the **setter's type**, never the lambda: `s -> b -> s` cannot
produce an `f t` with `t` distinct from `s`. The library still spells the field as an
application of `runFor` because that is what keeps the dictionary case in `mapD` at one named
seat; it is a choice, not a requirement. The OTHER refused field spelling — the dictionary
cased inside the field — was §3's case, and §3 is that wall opened.

## 3. The wall, opened

**The class that used to be refused: a projection taken inside a `case` on a dictionary whose
constructor parameter is not a flexible variable — concrete or skolem.** It is ADMITTED now, and
the row that pinned it (`lens_dict_case`) is a positive. The program is the natural lens spelling,
unchanged:

```elm
age : Lens Person Person Int Int
age =
    { run = \d k s -> case d of Functor r -> r.fmap (\b -> { name = s.name, age = b }) (k s.age)
    , get = .age
    }
```

> `PASS lens_dict_case (native LensDictCase.main ) -> "36"`

**What the seat was.** Not the case, not the binder, not the record field: the QUANTIFICATION
POSITION of the constructor argument's variables. `Env.ctorScheme` built
`generalize (List.foldr TFun resultType argTypes)`, so a variable free in a ctor's RECORD argument
and absent from its RESULT (`Functor`'s `a`/`b`) was quantified at the CONSTRUCTOR (rank-1); the
`case` then bound it RIGID through the existential reading, and the projection's application
forced `a ~ Int` into the rigid ladder. `Env.quantifyPayloadFields` now wraps a variable PRIVATE
to one FUNCTION-typed field of a RECORD argument in a `TForall` AT THAT FIELD, so the branch binds
a record whose field is a POLYTYPE and every projection instantiates it fresh. The implicit
spelling now equals the explicit `(type a b. …)` field spelling, which already worked — the seat
adds no new form, it makes the default match the explicit one.

Calibrated by probes one variable away from the boundary, all re-measured on this build (the
`.ssa` verdict, then the native stdout):

| probe | verdict |
| --- | --- |
| `fmapGen : Functor f -> (a -> b) -> f a -> f b`, body `case d of Functor r -> r.fmap g xs` (generic `f`, plain function) | compiles, native `"1,2"` |
| `fmapI : Functor Identity -> (Int -> Int) -> Identity Int -> Identity Int`, same body (**concrete `f`**, no binder, no field) | **compiles, native `"42"`** — was `err type error at 20:13: type variable a is rigid (from the signature) and cannot be unified with Int` |
| the SAME program with an EXPLICIT `{ fmap : (type a b. …) }` field | compiles, native `"42"` — the two spellings now agree |
| `ignore : Functor Identity -> Int`, body `case d of Functor r -> 0` (**case only**) | compiles |
| record-alias dictionary, `d.fmap g xs` at a concrete `f` (**projection only**, no case) | compiles |
| `lens_dict_proj`: the SAME captured field projected TWICE in one branch, at `Int -> Int` and at `Int -> String` | **compiles, native `"42\|42\|7"`** — a checker that shared one instantiation reds the line |

**The tightening, and why the opening is sound.** Construction is now checked against the field's
POLYTYPE, so the supplied field must be PARAMETRIC in the variables the projection will
instantiate. A dictionary field restricted to one instantiation was an UNSOUND ACCEPT before the
seat — it could still be used at another instantiation afterwards — and is refused AT THE
CONSTRUCTOR now:

> `err type error at 24:5: type variable a is rigid (from the signature) and cannot be unified with Int`

**What remains refused**, each with its row or probe, all MEASURED on this build:

1. **The pattern seats (LANDED — quantification, then the pattern seats themselves):**
   `recordAliasCtorScheme`
   now runs the SAME field quantification as the ADT path (`Env.quantifyField` over the alias
   body, `argTypes = [alias.body]`), and the pre-seat spelling was measured an UNSOUND ACCEPT —
   plain field access on the alias spelling was per-use polymorphic (`W (\x -> x + 1)` read at
   `mk.f 41 : Int` AND `mk.f "hi" : String` in one program was accepted, base build), so the
   tightening closes a real hole with no `case` needed. **The `case` seat on a record-ALIAS ctor
   is LANDED TOO, and this paragraph used to say it did not exist:** `Type.Exhaustive.specializeRecord`
   now KEEPS a constructor-headed row over a record column (an ADT tag's result type can never
   meet a record column, and the GADT spelling that could is refused at the declaration by
   `Env.firstForeignCtorResult`), and the pattern compiler (`Mid.FromAst.aliasCtorMatch`) binds
   the alias's fields by `VField` with **no test at all** — a record value matches by
   construction. THE SPELLING MATRIX, MEASURED on gate rows (`aliassador_*`): bare-exposed `W v`
   works (`case`/`funarg`/`wild`/`poly`); a QUALIFIED spelling — `AliassadorXaux.W v`, and `Y.W v`
   under `import … as Y` — works whenever the defining module is in the program
   (`aliassador_xqualrun`, end to end), because the checker's `env.ctors` is program-wide and the
   lowering's qualified token branch resolves the same table; the same spellings with the module
   ABSENT are refused loudly (`unknown name: AliassadorXaux.W`, rows `xqual`/`xas`). What is
   still refused is a sub-pattern that would need a SECOND TEST on a field: `C (Just v)` dies
   with a named sentence (`aliassador_nest`), because the field-bind path (`VField`) carries no
   continuation — while an IRREFUTABLE `as` binder in that position, `C (v as x)`, is accepted and
   binds the field's own value under both names (`aliassador_as`).
2. **The setter-type wall.** A builder generic in `s t a b` whose setter returns `s` still
   refuses, because `s -> b -> s` forces `t ~ s`:

   > `err type error at 29:1: annotation is too general: the definition specializes a type variable the annotation promises to keep general`
3. **A variable shared between two payload fields stays ONE rigid variable.** On
   `type Two = Two { v : a, f : a -> Int }`, `r.f 1` refuses: `outside` is the free variables of
   the whole ctor type minus the audited field, so a shared variable is never quantified.

   > `err type error at 17:13: cannot unify number with a`
4. **Non-function fields stay existential.** `type Box = Box { v : a }` projects only at a
   concrete `Int`. A variable in a NON-FUNCTION field is not quantified: a polytype there would
   promise a value usable at any `a`, which no constructor can supply (a riderless polytype is
   uninhabited).

   > `err type error at 12:1: type variable a is rigid (from the signature) and cannot be unified with Int`
5. **A ctor applied to a record VARIABLE refuses.** `Functor rec`, or `let r = … in Functor r`:

   > `err type error at 19:5: a polymorphic type may not be unified — annotate the argument ((a -> b) -> List a -> List b vs (type a b. (a -> b) -> c a -> c b))`

   That is PRE-EXISTING under the explicit spelling too, and no in-tree program does it: every
   dictionary construction is a record LITERAL (`rg 'Functor {'` = 10 sites, all literals).

**The library, and the helper.** `Lens.mapD` + `Lens.runFor` stay exactly as they are: one named
place where the dictionary is cased, with `over`/`set` passing the concrete `functorIdentity`
THROUGH the field's polytype. That is now a STYLE choice, not a capability — the direct case in
the field works at any generality, and `lens_dict_case` prints the value the library prints.
`lens_dict_proj` is the per-use detector: the same captured field projected twice in one branch,
at `Int -> Int` and at `Int -> String`, so a checker that shared one instantiation would red the
row.

## 4. view, over, set, compose, the builder

```elm
view : Lens s t a b -> s -> a
view l = l.get

over : Lens s t a b -> (a -> b) -> s -> t
over l g s = runIdentity (l.run functorIdentity (\a -> Identity (g a)) s)

set : Lens s t a b -> b -> s -> t
set l b = over l (\_ -> b)

runComp : Lens a b x y -> Lens s t a b -> Functor f -> (x -> f y) -> s -> f t
runComp l1 l2 d k s = l2.run d (\a -> l1.run d k a) s

compose : Lens a b x y -> Lens s t a b -> Lens s t x y
compose l1 l2 = { run = runComp l1 l2, get = \s -> l1.get (l2.get s) }
```

Composition is **inner lens first**: `compose outer inner` reads `inner` then `outer`. One
dictionary and one continuation thread through both, which is the whole point of the encoding.
It is a NAMED function — shadowing `<<` is a nicety, not a step.

## 5. The seven laws as the oracle

The library's program (`examples/research/lenses/LensExample.elm`) prints one line; the gate row
`lens_example` checks it verbatim:

```
"36|7|37|36|jo!|TTTTTTT|n=36"
```

| field | what it proves |
| --- | --- |
| `36` | `view age jo` — the builder and `get` |
| `7` | `view age (set age 7 jo)` — `set` at a concrete dictionary |
| `37` | `view age (over age (+1) jo)` — `over` |
| `36` | `view (compose age fst_) (jo, jo)` — composition reads through |
| `jo!` | `view (compose name snd_) (over (compose name snd_) (++ "!") (jo, jo))` — a **String** through the same `run` |
| `TTTTTTT` | the seven laws |
| `n=36` | the TYPE-CHANGING lens (§6) |

`37` is an `Int` and `jo!` a `String` computed through the SAME `run`, so a checker that shared
one instantiation of the field would red the line.

The seven laws, each a plain function equation because `get` sits beside `run`:

1. `view l (set l v s) == v`
2. `set l (view l s) s == s`
3. `set l v2 (set l v1 s) == set l v2 s`
4. `over l id s == s`
5. `over l f (over l g s) == over l (f ∘ g) s`
6. `view (compose l1 l2) s == view l1 (view l2 s)`
7. `over (compose l1 l2) f s == over l1 (over l2 f) s`

Laws 1 and 2 read through `get`, which is the library's own field. (The Const route — `view`
derived from `run` — is LANDED, §8; the library still keeps `get` because it is the cheaper
read.)

## 6. The type-changing lens, and record-literal setters

The four parameters `s t a b` are not decoration: a lens may change the type of what it focuses.

```elm
type alias Wrapped a = { tag : String, value : a }

value : Lens (Wrapped a) (Wrapped b) a b
value =
    lens .value (\w x -> { tag = w.tag, value = x })
```

The example applies it at `a = Int`, `b = String`: `over value String.fromInt { tag = "n", value =
36 }` prints `n=36`.

A type-changing setter must be a **record literal**. `{ p | fld = x }` is MONOMORPHIC in the
updated field: `up : { fst : a, snd : b } -> c -> { fst : c, snd : b }` with `{ p | fst = x }`
refuses `err type error at 11:1: annotation is too general: the definition specializes a type
variable the annotation promises to keep general`. A polymorphic record update is its own parked
checker unit.

## 7. The same-module rule (A5's P19)

`typeKinds` is per file, so the class and its only instance are siblings in `Lens.elm`, and the
program is a second module that imports the functions. Two consequences, both MEASURED:

- **Two instances may coexist** beside `functorIdentity` (a `functorList`, say) **because this
  library has no parametric `given` consumer**: every dictionary is explicit, so there is
  nothing to resolve and nothing to make ambiguous. A consumer that DID spell
  `(given Functor f)` here would be refused as soon as a second instance landed
  (`hkt_functor_ambig`, A5).
- **A user module cannot spell `Functor f`** in its own signature. Over an imported class:

  ```elm
  import XClass exposing (Functor)
  fmap2 : Functor f -> (a -> b) -> f a -> f b
  ```

  > `err type error at 9:17: f is applied as a type constructor elsewhere in this annotation and cannot also be used as a type`

  The imported class has no `typeKinds` entry in the caller. This is A5's **P1** (cross-module
  kinds) from the lens side — a KNOWN FALSE REJECT, not a hole. `LensExample.elm` therefore
  imports `Lens`, `Lens_`, `lens`, `view`, `over`, `set`, `compose` and never names the class.
  (`import Lens exposing (..)` does not bring a plain function into scope; the explicit list is
  the working spelling.)

## 8. The Const route (P10) — LANDED, and what is NOT claimed

**As published when A4 landed, the Const route was refused.** The van Laarhoven derivation of
`view` needs `f := Const b`, a **partially applied** constructor, and `kindAdmitsBinding`
admitted under a `KArrow` variable only a BARE `TCon n []` (docs/hkt.md §2.5) — so v1's `view`
read the `get` field, which is van Laarhoven's own practical form beside the composable
encoding.

**P10 LANDED (row `lens_view_const`, `"ada|ada|36"`): `view` is now derived from `run`.**

```elm
type Const b a = Const b

fmapConst : (a -> b) -> Const c a -> Const c b
fmapConst g (Const x) = Const x

functorConst : Functor (Const c)          -- Const c is PARTIALLY APPLIED: kind Type -> Type
functorConst = Functor { fmap = fmapConst }

view : Lens s t a b -> s -> a
view l s = getConst (l.run functorConst (\x -> Const x) s)
```

Three facts make that work, and each is the answer to a MEASURED refusal on the pre-P10 tree:

1. **The arity.** `Const c` (a partial application, kind `Type -> Type`) and `List Int` (a
   saturated application, a value type) are the SAME `TCon` shape in the representation, so a
   guard cannot tell them apart from the type alone. That is why the old guard admitted only a
   bare `TCon n []`: opening it naively would bind a constructor variable to a COMPLETE type.
   P10 gives the unifier the constructor's arity (`Env.ctorArities` -> `Unify.State.ctorArities`,
   derived from each constructor's own scheme) and the guard admits `TCon n args` at kind `k`
   exactly when `arity n - length args == k` — `Const` (2) with one argument leaves
   `Type -> Type`; `List` (1) with one argument leaves `Type`. An unknown name is a refusal.
2. **The application rule.** The instance's own field check unifies `f b ~ Const c b`, where the
   written application is LONGER than the head's arity; rule (ii) required equal arities and
   refused (`cannot unify Const a b with a b`). It now binds the head to the constructor's
   PREFIX (`f := Const c`) and unifies the remaining argument.
3. **The bare position.** `l.run functorConst …` meets `Functor f` with `f` a fresh `Type ->
   Type` variable and `functorConst : Functor (Const c)` on the other side; the bare binding is
   the arity rule of (1).

The bars stay, and the rows pin them: a SATURATED application at a constructor parameter
(`Functor (List Int)`) is still a value type — `hkt_partial_saturated`; an OVER-APPLIED `TCon`
(`Const Int String Int`, where the prefix would be a saturated application) is still refused —
`hkt_partial_overapply`. TestMain's P10 (a)-(j) pin the same judgments on the unifier itself,
including the empty-arity-table reading every pre-P10 state keeps.

Two residual limits, both MEASURED and neither this unit's:

- **The instance's field body must be a NAMED helper, not a lambda.** `Functor { fmap = \g
  (Const x) -> Const x }` refuses `type variable a is rigid (from the signature) and cannot be
  unified with Const a` — the constructor's polytype argument is checked against a skolemised
  parameter, which is a SEPARATE, PRE-EXISTING wall (the base refuses the same program, with
  the arity message). The helper spelling is what the landed library uses (`runFor`).
- **The Identity-only spelling is still refused, and correctly.** `over l id`:

```elm
viewViaRun : Lens s t a b -> s -> t
viewViaRun l s = runIdentity (l.run functorIdentity (\a -> Identity a) s)
```

> `err type error at 50:1: annotation is too general: the definition specializes a type variable the annotation promises to keep general`

That is the too-general police doing its job (`\a -> Identity a` forces `t ~ a`) — it needs
NO Const and is not P10's business.

Not claimed, each refused by name or simply absent:

- **No profunctor optics, prisms, traversals, Isos, `to`, `ix`, `at`.** This is one encoding at
  v1's size.
- **No kind polymorphism.** The binder is body-determined and KIND-MONOMORPHIC; no kind
  variables, no `type k.` (P5-general).
- **No polymorphic record update** (§6).
- **No `given` resolution inside the binder** — the dictionary is always explicit (U4/P6).
- **No `Lens'`** (primes do not parse; `Lens_` does), no `<<`/`>>` shadowing.
- **No cross-module kinds** (P1): the class stays in the lens module.
- **No new polytype position**: the constructor, bare-alias and tuple spellings are still refused
  by the A2b position rule.
- **No Lean mechanization.** The three rules the arc leans on — R-KIND-APP (with its injectivity
  premise), a KINDED `appPoly` skolem, and R-CHECK-POLY (the polytype check A2b landed) — are
  named in `docs/research/row-gadt-calculus.md` §8 item 12 as implemented and not mechanized.

Parked, with the row that flips each: **P1** cross-module kinds (the imported-class false reject
above — no gate row yet, only the two-module probe); **P3** kind annotations; **P5-general** kind
polymorphism; **P6/U4** the `given` inside a binder is LANDED (`a3_given_parked` flipped to a
positive — the deferred dictionary, `docs/implicits.md` §6; `a3_given_rank2`
stays); **P7** Lean R-KIND-APP; **P8** the `KArrow`-variable pretty-printer is LANDED (a
constructor variable now prints from the `f` series, so a refusal says `f` where the user
wrote `f`: `docs/hkt.md` §8). **P10** the Const route is LANDED (§8, `lens_view_const`).

The case-projection wall of §3 is OPENED (the existential payload seat): the field-cased lens and
the concrete dictionary compile, and `lens_dict_case`/`lens_dict_proj` are positive rows. The
record-ALIAS ctor spelling is LANDED too (the pattern seats + the qualified spellings:
`aliassador_case`/`aliassador_xmod`/`aliassador_xqualrun` are positive rows; qualified/import-as
with the defining module absent refuse loudly — `aliassador_xqual`/`aliassador_xas`; the GADT
escape refuses at the declaration). Nothing the seven laws need is missing.

## 9. The foundations this library sits on

The lens is exactly the shape of two PRE-EXISTING alias defects, fixed in U0 because A4 could
not stand on them (`handoff-a4-plan` §0b; ledger #923/#931):

- **Finding A — a generic first used under a binder now expands CONNECTED.** `convert`'s
  `TA.Bound` arm restored the whole name map, so an enclosing annotation's generic whose FIRST
  use lay inside a nested `type` binder never reached `buildAlias`'s `genericVars`; the alias
  expanded with an EMPTY substitution and could pass a `String` through a declared `Int` at
  native speed. Every generic of `Lens s t a b` is first used under the binder, so this library
  would have been the hole's first user. Row `alias_poly_field_disconnect` (was: compiled).
- **Finding B — each alias owns its sentinel range.** Every alias numbered from `-1`, so an
  alias of an alias (`Lens_ s a = Lens s s a a`) substituted a sentinel for itself and `Rep.zonk`
  diverged — a compiler HANG. Each alias now gets a 1000-id range, and the budget is
  **fail-closed by name**: `aliasSentinelLimit = 998` per module (index 998's lowest id is
  exactly `binderVarBase`), so

  > 999 aliases: `err type error at 1999:21: too many type aliases in one module: each alias numbers its own 1000-id sentinel range and only 998 such ranges fit above the nested-binder range`

  (998 compiles; MEASURED on this build). The tree's largest module has 19 aliases, so the bound
  has ~50× headroom.

And the binder facts U1's review recorded (all fail-closed, none on the library's path):

- **The binder is kinded by its USES** in the binder's body: head application → `KArrow` at the
  first arity, row tail → `KRow`, else `KType`. `hkt_binder` flips from a refusal to a live
  program (`"ok"`); `hkt_binder_arity2` pins that the kind is the body's arity, not a fixed
  `Type -> Type`.
- **Sibling binders are scope-blind for the arity rule.** Two alpha-distinct binders reusing one
  name are refused because the prescan walks the whole annotation:
  `use : (type f. f Int -> Int) -> (type f. f Int Int -> Int) -> Int` →
  `err type error at 6:42: f is applied to 1 argument and to 2` (review N3/F3). Fail-closed and
  misleading; the library never spells two binders.
- **The binder's kind prescan reads row TAILS only.** A name used only as a bare argument at a
  `KRow` ADT parameter is kinded `KType`:
  `use : (type r. Has r -> Int) -> Int` with `type Has r = Mk { x : Int | r }` →
  `err type error at 20:42: cannot unify a with a (kind mismatch: a row variable vs a value type
  variable)` (review N4/F4). Fail-closed; the top-level prescan would have said `KRow`.

## 10. Reproduce

```sh
cd vendor/qbe && make -j8                    # once per checkout

# the library + the example, compiled together, natively
tools/qbe/qbe-mk.sh examples/research/lenses/Lens.elm examples/research/lenses/LensExample.elm \
  LensExample.main /tmp/lens && /tmp/lens/LensExample LensExample.main
#   -> "36|7|37|36|jo!|TTTTTTT|n=36"

# the two seat rows, natively
tools/qbe/qbe-mk.sh tests/elm-fixtures/lens_dict_case.elm LensDictCase.main /tmp/ldc \
  && /tmp/ldc/LensDictCase LensDictCase.main      #   -> "36"
tools/qbe/qbe-mk.sh tests/elm-fixtures/lens_dict_proj.elm LensDictProj.main /tmp/ldp \
  && /tmp/ldp/LensDictProj LensDictProj.main      #   -> "42|42|7"

# the one shape still refused in this family (the record-ALIAS ctor spelling):
#   type alias W = { f : a -> a }; W (\x -> x); case w of W f -> f 1
#   -> err type error at 14:13: cannot unify number with a

# the rows
tests/elm-fixtures/run-elm-gate.sh
```

The gate rows: `lens_example` (the `natrun` over the example), and the two seat rows
`lens_dict_case` and `lens_dict_proj` — natruns that register no corpus group. The raw material —
every probe, the three spellings, the boundary table, the next-unit spec — is
`examples/research/lenses/README.md`; this document is the reference, that file is the working
record. The HKT surface the binder rests on is `docs/hkt.md`.
