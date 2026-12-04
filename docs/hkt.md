# Higher-kinded types in Osier (A5, v1) — the surface, the kind rules, the refusals

A5 landed in four units on `main` (U1 parse + representation, U2 kind inference + the
unifier + the door, U3 the given-Functor composition — a PROVE unit, zero checker
change — and U4 this document plus the example). What it buys: a **class over a type
constructor** — `Functor List`, `Functor Maybe` — with a **parametric consumer**
`fmap : (given Functor f) -> (a -> b) -> f a -> f b` and a **real program** behind it
(`examples/research/a5-hkt/`). What it does not buy is at the end, and none of it is
hedged.

The one-sentence version: **a lowercase type head may be applied to arguments on one
line; its kind is inferred syntactically from that use and from a class parameter's
position; the unifier decomposes applications and binds a constructor variable only to a
bare constructor name; every other shape is refused by name.** Kinds never flow through
the unifier — a `VarId`'s kind is fixed at construction
(`Type/Representation.elm:88-92`) and the substitution maps ids to TYPES, not kinds — so
the kind is a front-end prescan, and the unifier only ever *checks* what the prescan
decided.

## 1. The surface

A type-constructor variable is a **lowercase head applied to arguments**, written on ONE
line:

```elm
idk : f a -> f a                        -- a signature
type Wrapped f = W (f Int)              -- an ADT parameter applied in a ctor
type alias Hk g = g Int                 -- an alias parameter applied in the body
type Functor f = Functor { fmap : (a -> b) -> f a -> f b }
```

`f a` is an ordinary `Type`: it may appear wherever a type may (a signature, a ctor
argument or result, an alias body, a `let` signature, a port). The AST gains nothing —
the parser emits the existing `Typed (Node ([], "f")) [a]`, and `Env.convert`'s lowercase
arm builds the representation's `TApp` (`Type/Representation.elm:147-151`). The parser
seat is `Elm/Parser/TypeAnnotation.elm:367` (`lowerHeadTypeAnnotation`), a **non-committing
same-line peek**: it consumes arguments only when the same line holds whitespace and
something that can start a type, so it cannot swallow the next declaration.

The only way to **spell a constructor kind** in v1 is a class parameter's position. There
is no kind-annotation syntax (`(f : Type -> Type)` is not in the grammar; `Type` is not a
type). So `type Functor f = Functor { fmap : … f a … }` is the whole declaration language
for `Type -> Type`, and the `f a` in the ctor's field is what kinds `f`.

An instance is the bare constructor as a value:

```elm
given functorList : Functor List
functorList =
    Functor { fmap = map }
```

and the dictionary is inserted at the call site (`fmap double [ 1, 2 ]` — three arguments
where the signature has four). Spelling it by hand inside the module that holds the
instance is refused (`cannot unify a -> b with A5Functor.Functor List`, MEASURED); passing
it explicitly is the **cross-module** spelling, where the caller's table holds no
candidate (`docs/implicits.md` §5.3).

## 2. The kind rules, as implemented

1. **The kind.** `Kind` gains `KArrow Kind Kind`, curried, so kind equality stays
   structural `==` (`Type/Representation.elm:68-72`). `List : KArrow KType KType`,
   `Result : KArrow KType (KArrow KType KType)`. **v1 domains are `KType` only** — a
   row-transformer kind (`KArrow KRow KType`) and a higher-rank kind (`f g a`) are
   representable and refused by name (P4).
2. **A kind comes from the annotation's shape**, by a syntactic prescan — not from
   unification, and not from first use alone:
   - *(a) head application*: a generic applied as a head to `n` arguments gets
     `KArrow^n KType KType` (`collectHeadArities`, `Type/Env.elm:1439`; pre-bound in
     `signatureScheme`, `Type/Env.elm:587-593`);
   - *(b) a class parameter's position*: a BARE generic at a known ADT's `KArrow`
     parameter takes that parameter's kind (`collectKarrowArgNames`, `Type/Env.elm:590`);
   - *(c)* otherwise `KType`.
   (a) and (b) must **agree** where both apply (`h : Functor f -> f Int` — both say
   `Type -> Type`); the disagreement is refused by name (`hkt_overapply`), never silently
   picked.
3. **The declaration is the authority for an ADT's own generics.** `collectFileTypeKinds`
   / `collectTypeKind` (`Type/Env.elm:892-1017`) gives, per generic, `KRow` if it is a
   row tail, else `KLabel` if it is a label position, else `KArrow` if it is head-applied
   in ANY constructor's annotation, else `KType`. A generic with **two roles** in one
   declaration (`type Bad f = B (f Int) { x : Int | f }`) is refused by name
   (`hkt_role`) — never a silent precedence. Aliases kind their parameters the same way,
   which is what makes `type alias Hk g = g Int` usable as `Hk List` and checkable as
   `Hk Int`.
4. **A known constructor's arity is checked at the DECLARATION seat.** `kindOfAnn`
   (`Type/Env.elm:2432`) with `parameterKinds`/`parameterNamesAndKinds` (`:2505`/`:2512`)
   looks the argument up in the file's own ADTs plus the builtin table
   `Type/Builtins.elm` (`List 1, Maybe 1, Result 2, Array 1, Dict 2, Set 1, Code 2,
   Label 1`), **dequalifying** the name first (`Prelude.Maybe` → `Maybe`). An **unknown
   name is a refusal, never a default** — a default would move the failure to a use site
   with someone else's message.
5. **The unifier** has exactly two application rules plus a fail-closed catch-all
   (`Type/Unify.elm:422-458`):
   - `(TApp h1 as1, TApp h2 as2)` — equal arity, unify the heads then the arguments
     pointwise. Constructor application is **injective** (the standard HKT rule; the
     premise is named in `docs/research/row-gadt-calculus.md` §8 item 12);
   - `(TApp (TVar f) as, TCon n args)` and its mirror — equal arity, bind `f` to the bare
     `TCon n []`, then the arguments pointwise. Since P10 (§8) a LONGER written
     application binds `f` to the constructor's PREFIX instead — `f b ~ Const c b` is
     `f := Const c` — which is what a partially applied constructor is.
   Everything else — a `TApp` against a function, tuple, record, label, polytype, or an
   arity mismatch — is `CannotUnify`. `bindVar`'s kind guard
   (`Type/Unify.elm:760`, predicate `kindAdmitsBinding`) admits, under a
   `KArrow` variable, a bare `TCon _ []`, a same-kind variable, or — P10 — a PARTIALLY
   APPLIED constructor whose remaining kind IS the variable's kind
   (`arity n - length args == kindArity kind`, with `n`'s arity from
   `Env.ctorArities`; an unknown name is a refusal, never a guess).
   The SAME table answers the `KType` arm (P0_BARE, §8): a value type is a COMPLETE
   type, so a `TCon n args` binds a value-type variable only once
   `arity n <= length args` — a partially applied constructor, including the bare
   `Const` of arity 2, is refused there, the zero-argument case of the same kind
   error. The table is `Env.ctorArities` UNIONED with `Builtins.typeConstructorArities`
   (`List` has no declaring type, so the environment's qualified keys omit it; the
   opaque VM types `Stream`/`JsArray` have no declaring unit either, and the
   primitives — `Int`, `String`, … — are `TCon`s with arity 0 that an ordinary value
   bind must still answer). A name NEITHER table knows is FAIL-CLOSED REFUSED: no
   arity is the `List`-shaped hole under a spelling nobody declares, which is the
   residual class the first P0_BARE review measured end to end (`p0_bare_undecl`
   pins it). The refusal is sound only because the table is COMPLETE for the
   spellings the converter emits — the declared types, the builtin constructors,
   the primitives, and the opaque names it can emit (`Stream`/`JsArray`, and the
   `.mid` `Word` opaque at arity 0, `p0_bare_word`). Its limit is the names it
   cannot RESOLVE: a name the converter's type tables fail to look up keeps its
   self-qualified spelling (the `exposing (..)` limitation, TODOS 2026-11-24 (9))
   and is unknown here too, so a legitimately declared name refuses as this kind
   error instead of reaching instance resolution (§8 names the moved row); every
   future opaque the backend emits without a row falls in the same class.
   An EMPTY table is "no table" (the `emptyState` readings) and keeps the historical
   admission; an over-applied `TCon` (`Const Int String Int`, the parked P2 seat)
   stays admitted too — it has no kind at all.
   `sameKindUnifiable` (`:611-615`) is structural, so `Type -> Type` never aliases
   `Type -> Type -> Type`.
6. **`zonk` reduces a resolved head** (`TApp (TCon n as) args` → `TCon n (as ++ args)`,
   `Type/Representation.elm:287`), so no reader behind the checker — exhaustiveness,
   monomorphise, the pretty-printer — ever meets a stuck application whose head is known.
   The two Mid-side touches are one arm each (`collectTypeVars`, `matchInto`); the
   lowerer, the runtime and the JS backend are untouched.
7. **The dictionary is A3's**, unchanged: resolution runs once per callee clause, before
   the body, against the module's scoped table.

## 3. The spelling limit

A constructor-variable application must be written on **one line**. Measured:

```
err parse error at row 5 column 5: expected `)`
```

for `idk : (f` / `    a) -> f a`. This is the price of the same-line peek, and the peek
is what keeps the parser from eating the next declaration: `u : List` followed by a blank
line and `main : String` was a MEASURED failure mode of the uppercase arm before A5 (a
type argument consumed across the newline), so the lowercase arm's continuation test is
same-line by construction. The corpus byte-identity check (196 = 196) is the bulk proof
that no existing parse moved.

## 4. The v1 refusals (each pinned by a gate row)

Every sentence below was measured on the tree that introduced its rule (the A5 rows on A5's
tree, the four `hkt_binder_*` rows on A4 U1's); the row name is what the gate pins.

| shape | row | measured refusal |
|---|---|---|
| one name at two head arities (`f a` and `f a b`) | `hkt_arity` | `f is applied to 1 argument and to 2` |
| one generic with two roles in one declaration | `hkt_role` | `type Bad gives f two kind roles: it is applied as a type constructor and used as a record tail` |
| a constructor variable used as a type | `hkt_typepos` | `f is applied as a type constructor elsewhere in this annotation and cannot also be used as a type` |
| a constructor variable as a constructor variable's argument (`f g a`) | `hkt_domain` | `a type constructor variable may not take a constructor variable as an argument` |
| one name at two head arities UNDER a binder | `hkt_binder_arity` | `f is applied to 1 argument and to 2` |
| a binder's constructor variable used as a type | `hkt_binder_typepos` | `f is applied as a type constructor elsewhere in this annotation and cannot also be used as a type` |
| a body that needs the binder's constructor to be concrete | `hkt_binder_rigid` | `type variable a is rigid (from the signature) and cannot be unified with List` |
| a binder variable escaping its position | `hkt_binder_escape` | `the polymorphic binder's type variable escapes its position` |
| a non-constructor at a constructor position | `hkt_wrongarg` | `Int is a type, not a type constructor: Wrapped's parameter f expects Type -> Type` |
| a constructor variable applied to too many arguments | `hkt_overapply` | `f has kind Type -> Type but is applied to 2 arguments` |
| a resolved head disagreeing with the argument's constructor | `hkt_mismatch` | `cannot unify Prelude.Maybe with List` |
| an instance whose constructor has the wrong arity | `hkt_functor_wrongarity` | `Map has kind Type -> Type -> Type but Functor's parameter f expects Type -> Type` |
| an instance whose constructor is not the argument's | `hkt_functor_wrongtype` | `cannot unify List Int with Prelude.Maybe number` |
| two instances of one class + a parametric consumer | `hkt_functor_ambig` | `ambiguous instance for HktFunctorAmbig.Functor a: HktFunctorAmbig, HktFunctorAmbig` |
| an unsaturated constructor is still a TYPE (no convert-time arity check) | `hkt_noarity` | `cannot unify number with List Int Int` |

The last row is deliberate: v1 does **not** add a general arity check at `convert`
(`List Int Int`, a bare `Maybe`, `List F` keep their unifier messages, and an
unsaturated `TCon n []` stays legal — that is exactly what lets `Functor List` hold a
bare `List`). Making those named kind errors is a TIGHTENING with row-moving risk, parked
as P2.

**The nested `type f.` binder is no longer a refusal — A4 U1 landed it** (`04a24f2`). A
binder whose constructor variable takes its KIND from its uses in the binder's body is
admitted (head application → `KArrow` at the first arity, a row tail → `KRow`, else
`KType`; body-determined and kind-MONOMORPHIC). The gate row is now a live program:

```
PASS hkt_binder (native HktBinder.main ) -> "ok"
```

What remains refused UNDER a binder is the four `hkt_binder_*` rows above (two arities, a
bare use, a concrete body, an escape), and `hkt_binder_arity2` pins that the kind is the
body's first arity, not a fixed `Type -> Type`. Kind polymorphism proper — kind variables,
`type k.` — is still parked as P5-general (§8).

## 5. The same-module boundary

`typeKinds` is per file, so a class and its consumer live in ONE module: resolution runs
once per callee clause against the module's scoped table, and **two instances of one class
make a parametric consumer ambiguous at its own signature** (`hkt_functor_ambig`). The
example's Maybe twin is therefore its own module (`examples/research/a5-hkt/
FunctorMaybe.elm`), and the fixture pair `hkt_functor_list`/`hkt_functor_maybe` pins both
halves of the rule. The same boundary shows up on the kind side: a class declared in M and
used in N finds no `typeKinds` entry for its parameter in N.

## 6. The known false rejects (fail-closed, and loud)

Two sound programs are refused today, both because a table is per-file, and both pinned so
that a fix is visible:

1. **An imported ADT as an instance's constructor.** `type Box a = B a` declared in
   module A, `given functorBox : Functor Box` in module B — B has no kinds entry for `Box`,
   so the declaration seat's unknown-name branch fires:

   ```
   err type error at 10:28: Box is a type, not a type constructor: Functor's parameter f expects Type -> Type
   ```

   (MEASURED on a two-module probe — `Box` in one module, the class and the instance in the other; not a
   gate row. The same program with `Box` declared locally compiles.) A5's parked **P1**
   moves `typeKinds` into `Env` and flips this.
2. **A row-tail alias imported from another module.** `aliasrow_xmodule` — a
   `type alias State marker = { marker | n : Int }` imported and used at
   `State rho -> Int` — refuses `cannot unify a with {| a}` because the imported alias has
   no kinds entry, so its row generic stays `KType`. The row is pinned as a
   `compile_error2` on purpose: the refusal is a known false reject, not a rule.

Both are over-refusals (sound direction), never a hole.

## 7. What is not claimed

- **Not kind-polymorphic.** No kind variables and no `type k.`. A constructor variable CAN be
  bound by a nested `type` binder (A4 U1, §4): body-determined and kind-MONOMORPHIC, one kind per
  name per annotation. Kind polymorphism proper stays parked as **P5-general**.
- **Not higher-rank in kinds.** A `KArrow` whose domain is a `KArrow` (`f g a`) is refused
  by name (`hkt_domain`, parked P4).
- **No kind-annotation syntax** (`(f : Type -> Type)`), parked P3.
- **No cross-module classes / cross-module kinds** (P1).
- **Lenses exist** — A4 landed them at exactly this surface's size (`docs/lenses.md`): a record
  of a rank-2 `run` over a constructor variable plus `get`, the dictionary passed explicitly.
  A projection inside a `case` on a NON-FLEX constructor parameter is ADMITTED since the
  existential payload seat (rows `lens_dict_case` `"36"`, `lens_dict_proj` `"42|42|7"`); the one
  spelling still refused in that family is a record-ALIAS ctor's payload field — not the lens.
- **A partially applied constructor IS a constructor** since P10 (§8): `Const b` — a
  constructor of arity 2 applied to one argument, kind `Type -> Type` — may be bound to a
  constructor variable, at the bare position (`Functor f` meeting `Functor (Const c)`) and at
  the applied one (`f b ~ Const c b`). The bar is unchanged: a SATURATED application
  (`List Int`) and an over-applied `TCon` are still refused (`hkt_partial_saturated`,
  `hkt_partial_overapply`), because the guard reads the constructor's arity.
- **No convert-time arity or unknown-name validation** (P2).
- **No Lean mechanization.** R-KIND-APP is implemented and not mechanized, with its
  injectivity premise named (`docs/research/row-gadt-calculus.md` §8 item 12); the
  soundness claim is gate-level.
- **Not a type-level lambda, a type family, an associated type, a superclass, or an
  impredicative instantiation** (a `TApp` never unifies with a `TForall`).

## 8. The parked list

| id | what | what flips |
|---|---|---|
| P1 | cross-module kinds: `typeKinds` into `Env` + a two-pass collect | the imported-ADT false reject (§6.1) |
| P2 | arity/unknown-name validation at `convert` | `hkt_noarity`'s message becomes a named kind error (enumerate first: unsaturated `TCon`s are legal today) |
| P3 | kind-annotation syntax | a signature whose uses disagree with its annotation refuses by name |
| P4 | higher-rank and row/label-transformer kinds | `hkt_domain` flips; a row-transformer GADT compiles |
| P5 | kind polymorphism proper: kind variables / `type k.` (the binder itself LANDED in A4 U1, §4 — body-determined, kind-monomorphic) | a kind judgement the tree has no seat for; `type k.` is a parser refusal |
| P6 | per-call-site `given` resolution (A3's follow-up) | one parametric consumer serves List and Maybe in one module |
| P7 | Lean R-KIND-APP + the injectivity premise | a kind judgement in `lean/Typing.lean` first |
| P8 | a pretty-printer for `KArrow` variables — LANDED: `Rep.pretty` named every kind from one alphabet, so a constructor variable printed `a` and read as a value variable. `namesFor` (`Type/Representation.elm`) now assigns a `KArrow` variable the next CONSTRUCTOR letter (`f`, `g`, …, 21 letters) and a value/row/label variable the next value letter (`a`, `b`, …), skipping a name already assigned so two variables never print alike | MEASURED both sides: `hkt_binder_rigid` printed `type variable a is rigid … List` and prints `type variable f is rigid … List`; `hkt_partial_overapply` printed `cannot unify a with …` and prints `cannot unify f with …` (both gate rows re-pinned). TestMain pins the unit shapes (`f`, `f a`, the skip); the row that asks `Rep.pretty` to print `a` for a KArrow variable is the one that had to move |
| P9 | A4 lenses — LANDED (U2 `ecd6ba7`, `docs/lenses.md`): the alias-of-record hybrid, the dictionary explicit; the case-in-field boundary OPENED by the existential payload seat (`lens_dict_case`, `lens_dict_proj`); the record-ALIAS ctor spelling LANDED by the pattern seats (positive rows `aliassador_case`/`aliassador_xmod`/`aliassador_xqualrun`) | nothing left in that family — the GADT escape refuses at the declaration (`aliassador_nest`/`Env.firstForeignCtorResult`) |
| P10 | the PARTIALLY APPLIED CONSTRUCTOR at a constructor variable — LANDED (`docs/lenses.md` §8 has the A4-side history): the application rule binds the head to the constructor's PREFIX and `kindAdmitsBinding` admits `TCon n args` at kind `k` iff `arity n - length args == k`, with the arity from `Env.ctorArities` -> `Unify.State.ctorArities` | `lens_view_const` (a `view` DERIVED from `run` through the Const functor, `"ada|ada|36"`); the bars `hkt_partial_saturated`/`hkt_partial_overapply` stay refused |
| P0_BARE | a VALUE-type variable holding a PARTIALLY APPLIED or UNDECLARED constructor name — closed in TWO steps, and the second is the residual class the first review left open: (1) `kindAdmitsBinding`'s `KType` arm asks `Env.ctorArities` UNIONED with `Builtins.typeConstructorArities` (builtin constructors, the opaque `Stream`/`JsArray`, and the primitives at arity 0), where `TCon n args` binds a value variable only when `arity n <= length args`; (2) a name NEITHER table knows has no arity, which is exactly the `List`-shaped hole, so it is FAIL-CLOSED REFUSED where the old `Nothing -> True` admitted it. The class as stated — "any undeclared type name spelling reaches the fallback" — is CLOSED for every name the arity tables can KEY. What remains is not a fallback but the table's honest limit: EVERY name the converter self-qualifies that no table keys, wildcard imports included. A name that IS declared somewhere but is unresolvable through the type tables (`exposing (..)` does not populate the bare ones, TODOS 2026-11-24 (9)) keeps its self-qualified spelling and is unknown HERE too, so `a3_given_wildcard` refuses as this kind error instead of the missing-instance message it used to reach (the missing-instance path stays pinned by `a3_given_none`). Every opaque a backend emits without a row is the same class: the `.mid` `Word` opaque (`QbeModule.otyToElm`'s `OWord` arm, a bare `TCon "Word" []`) WAS one — a legal complete arity-0 value type falsely refused — and it now carries its `( "Word", 0 )` row, pinned by the must-compile row `p0_bare_word`; a future opaque will need the same row. An EMPTY arity table is "no table" and keeps the historical admission | the fixtures `p0_bare` (`cannot unify a with P0Bare.Const a`), `p0_bare_builtin` (`cannot unify a with List` — `List` has no declaring type, so only the builtin table answers its arity), `p0_bare_undecl` (`cannot unify a with P0BareUndecl.Foo`, a name declared NOWHERE — the class the first review measured) and `p0_bare_jsarray` (the F2 falsifier) are REFUSED; all four COMPILED before. Its class-position twin is NOT this hole — clause (2) kinds it `Type -> Type` and the partial-application bind there is P10's legal accept (`lens_view_const`) |

## 9. Reproduce

```sh
cd vendor/qbe && make                       # once per checkout

# the example's measured line, natively
tools/qbe/qbe-mk.sh examples/research/a5-hkt/Functor.elm A5Functor.main /tmp/a5 \
  && /tmp/a5/Functor A5Functor.main                       # -> "1,2|6,8"
tools/qbe/qbe-mk.sh examples/research/a5-hkt/FunctorMaybe.elm A5FunctorMaybe.main /tmp/a5m \
  && /tmp/a5m/FunctorMaybe A5FunctorMaybe.main            # -> "7"

# a refusal, as text ("err …" = refused; the oracle is the output file)
QBE_ENTRY=Main.main node osier-compiler/run.js tests/elm-fixtures/hkt_domain.elm /tmp/d.ssa
cat /tmp/d.ssa

# the rows: 25 `hkt_*` plus `hkt_example`
tests/elm-fixtures/run-elm-gate.sh
```

The gate rows are the register of what is pinned: `hkt_id`, `hkt_wrap`, `hkt_param`,
`hkt_flip`, `hkt_alias` (positives), the eight U2 refusals above, `hkt_functor_list`,
`hkt_functor_maybe`, `hkt_peruse` (positives), the four U3 refusals, and `hkt_example`
(the example). TestMain's `a5HktU1Rows` / `a5HktU2Rows` / `a5HktU3Rows` pin what a
fixture cannot read: the parser node, the `zonk` reduction, the `kindName` spellings, the
validator's by-name refusals, and the recorded dictionary choice.
