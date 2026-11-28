# Functors: a package `{ m : S } -> t` whose signature is a record of binders

A2b made a nested `type` binder legal and **checked** at three positions (a
record field, an arrow's result, an annotated `let`) and the modules-as-records
example (`../a2b-records/`) shows the field position used as a module signature.
A3f is the shape that **composes** them: a *functor* whose domain is a one-field
record whose field type **contains** a binder without *being* one —
`{ m : S } -> t`, with `S` a record of polytyped fields.

The difference is the whole feature. A2b's field seat fires when the field's
type **is** a `TForall`; here the field `m` has type `S`, an ordinary record
type that happens to have binders inside it. The pre-A3f checker dispatched the
field on `isForall`, so a package literal was inferred and its record died in
the unifier. Re-measured on this tree by reverting that one dispatch arm in a
scratch build (`isForall`/`containsForall` at `Type/Infer.elm:2502`/`:2539`),
`Functors.elm` refuses at the inline application:

```
err type error at 86:5: a polymorphic type may not be unified — annotate the
argument ((a -> a) -> a -> a vs (type a. (a -> a) -> a -> a))
```

and the same build refuses the result-seat twin `tests/elm-fixtures/a3f_pkg_result.elm`
at `26:1` with the same message — the two rows the gate pinned as RED-FIRST on
`main @860ebf5` (`a3f_pkg_inline`, `a3f_pkg_result`). With the arm in place A3f
dispatches on `containsForall` and **checks**
the field's value against the field type, so the literal re-enters the record
seat one level down and each nested binder meets A2b U2's field seat
(skolemise → check → escape against the immediate enclosing record type →
unmark). The unifier is untouched: the fix routes around it at check seats only.

## `Functors.elm`

- the **package signature** `S`, a record alias whose two fields each carry
  their own binder:

  ```elm
  type alias S =
      { twice : (type a. (a -> a) -> a -> a)
      , pair : (type b. b -> ( b, b ))
      }
  ```

- the **package implementation** `impl : S`, a record literal checked
  **field by field** against the signature, so each field's lambda meets that
  field's skolemised binder;

- the **functor** `mk : { m : S } -> String`, which takes the package as its
  domain and opens it (`p.m.twice`, `p.m.pair`), reading each field at **two
  instantiations** — `twice` at `Int` and at `String`, `pair` at `Int` and at
  `String`. A seat that shared one instantiation per field would red the second
  read with the rank-1 wall (`cannot unify Int with String`), so the printed
  line is the discriminator, not the acceptance;

- **three applications**, the three routes into the shape:

  | route | spelling | row |
  |---|---|---|
  | the **named** package | `mk { m = impl }` | `a3f_pkg_named` (green before A3f: the field's value is a name) |
  | an **inline** package literal | `mk { m = { twice = …, pair = … } }` | `a3f_pkg_inline` (**RED-FIRST**, the route A3f adds) |
  | **higher-order** | `run : ({ m : S } -> String) -> String`, called as `run mk` | `a3f_pkg_hof` (green before A3f: the `containsForall` arm of `applyPolyArgs` predates it) |

  `main` prints all three in one line, so the artifact proves the same package
  value flows through the named route, the inline route and the higher-order
  route.

## The measured line

Built through the ordinary native path (`tools/qbe/qbe-mk.sh` over
`Functors.elm`), `A3fFunctors.main` prints, verbatim:

```
"3|x!!|3|y/3|x!!|3|y/3|x!!|3|y#3|x!!|3|y"
```

Three applications, one value: `twice` applied twice to `(+1)` from `1` gives
`3` and twice to `(++ "!")` from `"x"` gives `x!!`; `pair` at `3` gives
`(3, 3)` whose first is `3` and at `"y"` gives `("y", "y")` whose second is `y`.
The `/`-separated first two quarters are the named and the inline package; the
`#`-separated halves of the third are the two calls `run` makes to the functor
it was handed. The gate row `a3f_example` pins that line
(`tests/elm-fixtures/expected/a3f_example.txt`) and registers no compile group,
so the corpus baseline's artifact set stays 170.

## A package is an ordinary record at runtime

The emitted `.ssa` for `{ m = impl }` carries ordinary record layouts — a
one-field record over its field-name item, the same shapes any record gets:

```
data $d0 = align 8 { b "m", b 0 }
data $d1 = align 8 { l $d0 }
```

So the functor seat buys a **type** and a **check**, and nothing in the lowerer
or the runtime. That is also why the example needs no staging and is not listed
in `docs/staging.md`.

## Determinism

Two compiles of `Functors.elm` into separate files are **byte-identical**
(1,869,172 B each, `cmp` clean), which is the ordinary emit-determinism pin
every example in this directory carries.

## The boundaries this example states

v1 is deliberately narrower than WBY's elaboration, and the two refusals beside
the positive row are the first things a reader tries:

1. **Non-dependent.** `mk`'s result type may not mention the package's fields,
   and the binder `m` is an **ordinary pattern name** at the clause — the
   package is not a module whose signature feeds its result type. A package
   field that tries to **escape** as the functor's result stays refused (the
   sound direction; gate row `a3f_pkg_escape`: `type variable a is rigid (from
   the signature) and cannot be unified with a -> a`).
2. **The capital-M spelling does not parse.** WBY writes `{ M : S } -> t`;
   Osier's record type fields are parsed lowercase-only, so
   `RefuseCapitalM.elm` is refused before the checker ever sees a package:

   ```
   err parse error at row 25 column 8: unexpected character
   ```

   The surface is therefore the ordinary record spelling with a **lowercase**
   field. Introducing a `Package` AST node and a capitalised binder parse was
   ruled out for v1: the parser module set is the bootstrap floor, and the
   record encoding is semantically exact (above).
3. **The record UPDATE accepts a package, and still refuses one instantiation.**
   A3f U1 widened the record-LITERAL seat and its result twin; A3f **U3** made
   the same widening at the update seat (`Infer.polyFieldOf` dispatches on
   `containsForall` now), so a package-valued update is CHECKED — gate row
   `a3f_upd_inline`:

   ```elm
   bump : { m : S } -> { m : S }
   bump p =
       { p | m = { twice = \f x -> f (f x) } }
   ```

   What still refuses there is a value that only works at ONE instantiation:
   the field's binder is skolemised before the lambda is checked, so
   `RefuseUpdate.elm` (`{ p | m = { twice = \f x -> f 1 } }`, ledger **#844**,
   row `a3f_upd_rigid`) answers

   ```
   err type error at 34:33: cannot unify number with a
   ```

   Before U3 the same program was refused one seat earlier and for a different
   reason — `a polymorphic type may not be unified — annotate the argument
   ((number -> a) -> b -> a vs (type a. (a -> a) -> a -> a))` at 30:11 — which
   is exactly the difference between "the value was inferred and the unifier
   refused it" and "the value was checked". Sound direction: an over-refusal,
   not a hole.

What is **not** here, and is not claimed: inference (a package type is never a
definition's inferred type — every route above is annotation-directed), HKT
(`A5`), lenses (`A4`), impredicativity, and the **functor elaboration** itself —
WBY's `given` re-elaboration into package application, parked as **A3b** in
`docs/implicits.md` §3/§6. A3's dictionary passing and this type-level seat
**coexist**: a functor may take a `given` dictionary as an ordinary argument,
and neither unit changed the other.

## Reproduce

```sh
cd vendor/qbe && make                       # once per checkout

# the artifact, as text: a bundle = accepted, "err …" = refused
QBE_ENTRY=A3fFunctors.main node osier-compiler/run.js \
    examples/research/a3f-functors/Functors.elm /tmp/f.ssa

# the measured line, natively
tools/qbe/qbe-mk.sh examples/research/a3f-functors/Functors.elm \
    A3fFunctors.main /tmp/ff && /tmp/ff/Functors A3fFunctors.main

# the two boundaries
QBE_ENTRY=A3fRefuseCapitalM.main node osier-compiler/run.js \
    examples/research/a3f-functors/RefuseCapitalM.elm /tmp/cap.ssa; cat /tmp/cap.ssa
QBE_ENTRY=A3fRefuseUpdate.main node osier-compiler/run.js \
    examples/research/a3f-functors/RefuseUpdate.elm /tmp/upd.ssa; cat /tmp/upd.ssa

# determinism
for i in 1 2; do QBE_ENTRY=A3fFunctors.main node osier-compiler/run.js \
    examples/research/a3f-functors/Functors.elm /tmp/d$i.ssa; done
cmp /tmp/d1.ssa /tmp/d2.ssa
```
