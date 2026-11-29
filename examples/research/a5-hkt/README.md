# Higher-kinded types: a class over a type constructor, one instance, a program

A5 landed higher-kinded types in four units (U1 parse + representation, U2 kind
inference + the unifier + the door, U3 the given-Functor composition — a PROVE
unit with zero checker change — and U4 this directory). This example is the arc's
program, and the reason it is a program rather than three fixtures: the thing the
feature buys is a **class whose parameter is a type constructor**, an **instance**,
and a **consumer that is parametric in the constructor** — and the printed line is
what fails if any of those seats is wrong.

The reference is `docs/hkt.md` (surface, kind rules, refusals, parked list). This
README is the example's own register: what the two programs are, the lines they
print, and the boundaries a reader hits first.

## The two programs

`Functor.elm` (module `A5Functor`) — the List half:

- the **class** `type Functor f = Functor { fmap : (a -> b) -> f a -> f b }`. `a`
  and `b` are the constructor's own generics; `f` is the ADT's parameter, kinded
  `Type -> Type` by the declaration (the field says `f a`, and
  `collectFileTypeKinds` reads that head application);
- the **instance** `given functorList : Functor List` — a record holding the
  Prelude `map`. The scheme body is `TCon "A5Functor.Functor" [TCon "List" []]`,
  and the bare constructor is exactly what `bindVar`'s `KArrow` branch admits;
- the **consumer** `fmap : (given Functor f) -> (a -> b) -> f a -> f b`, body
  `case d of Functor r -> r.fmap g xs`. The field's `f' a'` meets the use site's
  `f a` by the TApp/TApp decomposition — the head is SHARED, not duplicated;
- **three uses at two element types**, one nested:
  `fmap String.fromInt [ 1, 2 ]`, `fmap String.fromInt (fmap double [ 3, 4 ])`.
  Each use instantiates the signature's quantifiers independently (`f` is a free
  variable of the TApp, so `generalize` quantifies it), which is what lets one
  signature be read at two element types in one module.

`FunctorMaybe.elm` (module `A5FunctorMaybe`) — the Maybe twin: the same class and
consumer, `given functorMaybe : Functor Maybe`, and `fmap String.fromInt (Just 7)`
whose RESULT is `Maybe String` (the constructor variable is genuinely the
constructor of the result). It is a separate module for a measured reason — see
the boundary below — and it carries its own `main`.

## The measured lines

Built through the ordinary native path (`tools/qbe/qbe-mk.sh` over each file), on
the A5 tree:

```
$ /tmp/a5/Functor A5Functor.main
"1,2|6,8"
$ /tmp/a5m/FunctorMaybe A5FunctorMaybe.main
"7"
```

`"1,2|6,8"` is three reads of one signature: the first list maps `Int -> String`
directly; the second maps `Int -> Int` and then `Int -> String` in one nested
expression, so a consumer that shared one instantiation per clause would red the
inner call; the `6,8` half is `double` applied through the SAME dictionary. The
gate row `hkt_example` pins the List line
(`tests/elm-fixtures/expected/hkt_example.txt`) and registers **no compile
group** (the `a3f_example` shape), so the corpus baseline's artifact set stays
189 and byte-identity keeps proving no live program moved. The Maybe twin is not
a row; its line is quoted above and is reproduced by the command in §Reproduce.

Two compiles of `Functor.elm` into separate files are **byte-identical**
(1,871,472 B each, `cmp` clean), the ordinary emit-determinism pin every example
in this directory carries. The artifact carries no kind bytes at all (`rg -c
'KArrow|TApp'` on it = 0): a constructor application is erased like any other
type, so nothing in the lowerer or the runtime knows HKT exists.

## The surface

A constructor variable is a **lowercase head applied to arguments, on one line**:
`f a`, `f a b`, `f (g a)`. It is an ordinary type — legal in a signature, an ADT
constructor's arguments or result, an alias body, a `let` signature and a port.
The parser seat is a non-committing same-line peek, so `f` on one line and `a` on
the next is a **parse** refusal (MEASURED):

```
err parse error at row 5 column 5: expected `)`
```

The only spelling of a constructor KIND is a class parameter's position: there is
no `(f : Type -> Type)` annotation syntax in v1, and `Type` is not a type. So the
class declaration above is the whole language for `Type -> Type`, and the `f a`
inside the field is what kinds `f`.

## The kind rules, as implemented

1. `Kind` is curried `KArrow Kind Kind`; v1's domains are `KType` only, so
   `List : Type -> Type` and `Result : Type -> Type -> Type`.
2. A kind is **inferred syntactically** from the annotation's shape: a head
   applied to `n` arguments gets `Type -> … -> Type`; a bare generic at a known
   ADT's `KArrow` parameter takes that parameter's kind; otherwise `KType`. The
   two must agree where both apply, and the disagreement is refused by name.
3. The **declaration is the authority** for an ADT's generics (row tail, then
   label position, then head-applied, then plain type); one generic with two
   roles in one declaration is refused.
4. A **known constructor's arity** is checked at the declaration seat (the file's
   own ADTs plus the builtin table `List 1, Maybe 1, Result 2, Array 1, Dict 2,
   Set 1, Code 2, Label 1`), with the name dequalified first; an **unknown name is
   a refusal**, never a default.
5. The unifier decomposes applications and binds a constructor variable only to a
   bare constructor name or a same-kind variable. Every other pairing refuses.
6. `zonk` reduces a resolved head, so no reader behind the checker meets a stuck
   application whose head is known.

## The v1 refusals a reader hits first (each a gate row)

| you wrote | row | the checker says |
|---|---|---|
| `f` at two head arities | `hkt_arity` | `f is applied to 1 argument and to 2` |
| a constructor variable used as a type | `hkt_typepos` | `f is applied as a type constructor elsewhere in this annotation and cannot also be used as a type` |
| `f g a` | `hkt_domain` | `a type constructor variable may not take a constructor variable as an argument` |
| `type f. f a -> f a` | `hkt_binder` | LANDED (P5): runs — the binder's constructor variable is kinded by its uses; under a binder the refusals are `hkt_binder_arity`/`_typepos`/`_rigid`/`_escape` |
| `Functor Int` | `hkt_wrongarg` | `Int is a type, not a type constructor: Wrapped's parameter f expects Type -> Type` |
| `given fm : Functor Map` (Map arity 2) | `hkt_functor_wrongarity` | `Map has kind Type -> Type -> Type but Functor's parameter f expects Type -> Type` |
| the List instance used at `Just 7` | `hkt_functor_wrongtype` | `cannot unify List Int with Prelude.Maybe number` |
| `l : List Int Int` (no convert-time arity check) | `hkt_noarity` | `cannot unify number with List Int Int` |

## The same-module boundary

**One instance per parametric consumer per module.** Resolution runs once per
callee clause against the module's scoped table, so two `Functor` instances in one
module make `fmap` refuse at its own signature — gate row `hkt_functor_ambig`:

```
err type error at 45:8: ambiguous instance for HktFunctorAmbig.Functor a: HktFunctorAmbig, HktFunctorAmbig
```

That is why `FunctorMaybe.elm` is its own module rather than a second `given` in
`Functor.elm`. The same boundary has a kind-side twin: the kinds table is per
file, so a class declared in one module cannot kind its parameter in another
(parked P1; the imported-ADT false reject is quoted in `docs/hkt.md` §6).

## What is not claimed

Not kind-polymorphic (no `type k.`, no binder over a constructor variable); not
higher-rank in kinds (`f g a` refused); no kind-annotation syntax; no cross-module
classes or kinds; no lenses (`forall f. Functor f => …` needs rank-2 OVER a
constructor variable — that is A4, the next arc); no convert-time arity or
unknown-name validation; no Lean mechanization (R-KIND-APP is implemented and not
mechanized, its injectivity premise named in
`docs/research/row-gadt-calculus.md` §8); and no type-level lambda, type family,
superclass, or impredicative instantiation.

The parked list is `docs/hkt.md` §8: **P1** cross-module kinds, **P2** the
arity/unknown-name tightening at convert, **P3** kind-annotation syntax, **P4**
higher-rank and row/label-transformer kinds, **P5** kind polymorphism, **P6**
per-call-site `given` resolution, **P7** Lean R-KIND-APP, **P8** a pretty-printer
for `KArrow` variables, **P9** A4 lenses.

## Reproduce

```sh
cd vendor/qbe && make                       # once per checkout

# the measured lines, natively
tools/qbe/qbe-mk.sh examples/research/a5-hkt/Functor.elm A5Functor.main /tmp/a5 \
  && /tmp/a5/Functor A5Functor.main                       # -> "1,2|6,8"
tools/qbe/qbe-mk.sh examples/research/a5-hkt/FunctorMaybe.elm A5FunctorMaybe.main /tmp/a5m \
  && /tmp/a5m/FunctorMaybe A5FunctorMaybe.main            # -> "7"

# the artifact, as text: a bundle = accepted, "err …" = refused
QBE_ENTRY=A5Functor.main node osier-compiler/run.js \
  examples/research/a5-hkt/Functor.elm /tmp/a5.ssa

# determinism
for i in 1 2; do QBE_ENTRY=A5Functor.main node osier-compiler/run.js \
  examples/research/a5-hkt/Functor.elm /tmp/d$i.ssa; done
cmp /tmp/d1.ssa /tmp/d2.ssa

# the rows this example is the program for: hkt_example, plus the hkt_* register
tests/elm-fixtures/run-elm-gate.sh
```
