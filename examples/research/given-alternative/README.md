# The trout `Alternative` shape, resolved

A3 (modular implicits) made the **class-shaped** half of trout's `Alternative`
spellable: a class with an `empty` and a choice operation, an instance per payload
type, and a consumer written once against the constraint. This is that shape in
the smallest program that runs natively.

`GivenAlt.elm` is:

- **the class** — `type Alt a = Alt { empty : a, orElse : a -> a -> a }`. Its
  dictionary is a record of functions, which is what a hand-written instance
  already was before A3: the feature adds a resolution table, not a runtime
  representation.
- **the instance** — `given altFirst : Alt (First Int)`, with
  `First a = First (Maybe a)`. The marker makes the declaration a row of the
  instance table; the signature is the class constraint; the value is the
  ordinary dictionary it names.
- **the consumer** — `choice : (given Alt a) -> List a -> a`, PARAMETRIC in `a`
  and never naming the dictionary type. It takes the class's own record payload
  (`foldAlt`, an ordinary function over the record) and folds with it, so the
  instance is chosen by the RESOLVER at the clause, not by the caller.

`choice` is called twice from `main`: with a list that has a `Just` in it, and
with a list of one `Nothing` (the `empty` path).

## The measured line

Built through the ordinary native path (`tools/qbe/qbe-mk.sh` over
`GivenAlt.elm`), `GivenAlt.main` prints, verbatim:

```
"7|none"
```

`7` is the first non-empty alternative found by `orElse`; `none` is `empty`
winning. The gate row `given_alt` pins that line
(`tests/elm-fixtures/expected/given_alt.txt`).

The insertion is visible in the emitted artifact: `main`'s body calls
`$q_GivenAlt_x2ealtFirst()` and stores the result where `choice`'s first argument
goes — a direct call to the dictionary's top-level defun, no dispatch, no new
runtime construct.

## What this example deliberately does NOT do — a measured boundary

trout's `Alternative` wants instances for **First and Last** (and for a parser's
alternatives). Two instances of `Alt` in one unit make the PARAMETRIC consumer
refuse — `GivenAltTwoInstances.elm` in this directory is that variant, kept as a
reproducer (it is EXPECTED to be refused; it carries no gate row):

```
err type error at 116:10: ambiguous instance for GivenAltTwoInstances.Alt a: GivenAltTwoInstances, GivenAltTwoInstances
```

`a` is flexible at the clause head, so both `Alt (First Int)` and `Alt (Last Int)`
unify with `Alt a`, and uniqueness-per-resolution fails. That is the *admitted
incompleteness* of v1's resolution (White/Bour/Yallop §2.2: uniqueness checking
"can report ambiguity errors in cases which are not actually ambiguous"; plan
§10-iii, over-refusal is the documented price — never a soundness hole).

Today's workarounds are: one instance per class in scope (this example), or a
CONCRETE constraint (`(given Alt (First Int))`, the shape
`examples/research/given-codec/GivenCodec.elm` uses). Two more things this
example's shape ran into, both recorded in `docs/implicits.md` §5:

- a `given` consumer that calls another `given` function at the SAME constraint
  type is refused `annotation is too general` — including calling itself
  recursively (`choice` calling `choice rest`). The inserted dictionary at the
  inner call site commits the constraint's flexible variable to the instance's
  type, so the body specializes a variable the annotation promises to keep
  general (measured three ways: the recursive form refuses, a non-recursive call
  to a trivial `identity : (given Alt a) -> a -> a` refuses identically, and the
  same recursion with a CONCRETE constraint compiles). Hence `foldAlt`, which
  takes the record as an ordinary argument.
- the HKT half of trout's `Alternative` (`Alt f` over a type constructor) is A5,
  parked; `Alt a` here is over a payload TYPE.

## Build and run

```sh
cd vendor/qbe && make                     # once per checkout
tools/qbe/qbe-mk.sh examples/research/given-alternative/GivenAlt.elm \
    GivenAlt.main /tmp/givenalt           # elm -> .ssa -> qbe -> cc
/tmp/givenalt/GivenAlt GivenAlt.main
```

Or through the gate (from the repo root): `tests/elm-fixtures/run-elm-gate.sh`
(the `given_alt` row registers no compile group, so the corpus artifact set does
not move).
