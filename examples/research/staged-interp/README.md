# L1 — the staged interpreter: a GADT DSL, specialized at compile time

The flagship example of the staging arc (TODOS group L): a small **GADT DSL**
with **static programs as values**, a **staged interpreter** that cases over
those values at COMPILE time and emits the residual program text (through
H1a's `.< … >.` quote and `.~e.` splice), and a **generic interpreter twin**
over the same values as the baseline.  The residual goes through H4's
`--stage` hook, so it is re-parsed and re-typechecked before it is compiled —
nothing but bytes crosses the stage boundary.

The claim this directory supports, in three parts, all measured (the gate pins
A and C, `tools/osier-staged-interp.sh` prints B):

| | property | result |
|---|---|---|
| A | the staged program and the generic twin answer **byte-identical** output over a corpus covering every DSL constructor and both type indices | gate rows `stagedinterp` + `stagedinterptwin` |
| B | the staged artifact carries **no DSL machinery**, and the staged program is **faster at run time** | 41× median, below |
| C | two `--stage` runs write **byte-identical** residual text (§9.7) | gate row `stagedinterpdet` |

## The files

| file | what it is |
|---|---|
| `StagedDsl.elm` | the DSL: `Expr env a` indexed by result type (`Int`/`Bool`) and by a de Bruijn environment, plus `eval`, the **generic interpreter** (the twin's evaluator) |
| `StagedPrograms.elm` | the **static programs** — one per constructor, plus nested lets with a shadowed variable, a Bool-valued program, and `benchProg`, the timed workload (a balanced 511-node tree open in one variable) |
| `StagedGen.elm` | the **staged interpreter**: `compile` cases over the static value and answers the residual text; `emit` assembles the generated module |
| `StagedMain.elm` | the **stage-2 program**: imports ONLY the generated module, prints the corpus answers and the workload sum |
| `StagedTwin.elm` | the **generic twin**: the same values through `eval`, prints the same line |
| `StagedEmit.elm` | **not committed** — the generated residual, written by the hook into the staging dir; `--stage` re-creates it every build |

## The DSL, and the environment shape the compiler actually clears

```elm
type Expr env a
    = Lit : Int -> Expr env Int
    | Var : Idx env -> Expr env Int
    | Add : Expr env Int -> Expr env Int -> Expr env Int
    | Lt  : Expr env Int -> Expr env Int -> Expr env Bool
    | If  : Expr env Bool -> Expr env a -> Expr env a -> Expr env a
    | Let : Expr env Int -> Expr ( Int, env ) a -> Expr env a
```

`If` returns whatever its branches return; `Let` binds an Int and runs its body
in the extended environment, so `Var Here` is the innermost binding and
`Var (There Here)` the one before it.  `Var` is **Int-valued by construction**
(`Var : Idx env -> Expr env Int`): Bool is an index but never a binding, which
is what lets the twin's run-time environment be a homogeneous `List Int`
instead of an existential value list.

**The environment probe is the interesting part, because the aspirational shape
does not clear.**  The plan's first choice was a **row-indexed environment with
label-typed staged variables** — a `Var` carrying a literal label and a
membership witness tying it to the environment row:

```elm
type Has l t rho
    = Here : Has l t { l : t | rho }
    | There : Has l t rho -> Has l t { k : s | rho }

type Expr rho a
    = Var : String -> Has l a rho -> Expr rho a
```

The declaration and a generator that cases over it **compile clean** — but no
`Var` can be **constructed**, which is the whole point:

```
prog : Expr { x : Int } Int ; prog = Add (Lit 1) (Var "x" Here)
  err type error at 16:1: missing field l
prog : Expr rho Int ; prog = Var "x" Here
  err type error at 16:1: type variable a is rigid (from the signature) and
  cannot be unified with {l:a| b}
```

That is the recorded `tier_R` boundary: a row-GADT-refined index cannot be
supplied by a later argument, and a bare row variable cannot be unified with a
concrete record outside branch refinement.  And even if the witness could be
built, the generator's only source of the residual name would be the carried
String — Osier has no singleton type tying a value-level label to the type-level
`l`, so the "tie" would be documentation, not a check.

So the demo ships the **classic de Bruijn witness** (the plan's fallback (b)):

```elm
type Nil = Nil

type Idx env
    = Here : Idx ( a, env )
    | There : Idx env -> Idx ( b, env )
```

The witness is the existence proof *and* the run-time index: the generator's
environment is a `List String` of residual names, and the same `Idx` value that
typechecks the lookup also walks the list.  **The row-indexed upgrade is not
attempted here** — it needs label variables (A7), and the wording above is the
honest scope: this is the de Bruijn discipline, not "no work above".

## How the staged interpreter works

```elm
compile : type env a. Expr env a -> List String -> Code
compile e names =
    case e of
        Lit n   -> String.fromInt n
        Var i   -> lookup i names
        Add x y -> "(" ++ compile x names ++ " + " ++ compile y names ++ ")"
        ...
        Let bound body ->
            let n = "v" ++ String.fromInt (List.length names) in
            "(let " ++ n ++ " = " ++ compile bound names
                ++ " in " ++ compile body (n :: names) ++ ")"
```

Every node is emitted where it will run, so the residual contains **no tag
dispatch, no `Idx` walk and no DSL value**.  The generated module is:

```
$ QBE_ENTRY=StagedMain.main node run.js --stage StagedGen.emit \
    core-libs/Staging.elm StagedDsl.elm StagedPrograms.elm StagedGen.elm \
    -- StagedMain.elm out.ssa
```

(run from `osier-compiler/`; `--` separates stage 1 from stage 2, see
`docs/staging.md`).  `StagedMain.elm` imports only the generated `StagedEmit`,
so a residual that did not typecheck fails the build with the checker's words.

## The economic half (B), measured

`tools/osier-staged-interp.sh` (from the repo root) builds both artifacts,
checks they answer the same bytes, and prints:

```
-- 1. .ssa size (both artifacts carry the ~2.1 MB Mid runtime) --
  staged .ssa           2159669 bytes
  twin   .ssa           2220692 bytes
  delta (staged-twin)   -61023 bytes (-2.75%)
  generated module         2190 bytes  (the residual text)

-- 2. DSL machinery in the artifact (occurrences of its names) --
  staged : StagedDsl=0 StagedPrograms=0 StagedDsl.eval=0  functions=298
  twin   : StagedDsl=98 StagedPrograms=35 StagedDsl.eval=16  functions=314

-- 3. wall time per run (us), 7 runs a side, same workload --
  median : staged 8.75 ms  twin 358.59 ms
  ratio  : twin/staged = 41.0x
```

Read honestly:

- **The .ssa win is small and must be read with its denominator.**  Both
  artifacts carry the whole Mid runtime emitted into the `.ssa` (~2.1 MB of
  each since Z6), so the 61 KB delta is not "2.75% of the program" — it is the
  whole difference between a specialized residual and an interpreter over the
  same program.  For a 511-node program the residual's adds cost about what
  the interpreter and constructor code they replace cost.  **Unrolling is not a
  code-size optimisation**; a specialized residual is O(program size) while an
  interpreter is O(DSL size).  The crisp, re-measurable fact is section 2: the
  staged artifact contains **zero** `StagedDsl`/`StagedPrograms` symbols — the
  DSL, its constructors and `eval` ran at compile time.
- **The run-time win is the point.**  Both binaries do the same work — 2000
  calls of a 511-node program over the same input sequence — and print the same
  bytes.  The twin walks 511 nodes per call (allocation, case dispatch, list
  environment); the staged residual is 511 straight-line adds.  The
  distributions do not overlap (twin 355–364 ms, staged 8.5–9.5 ms).

Numbers are from this host on this tree; re-run the command to reproduce them
(they are not gate assertions — machine timing is not a pass/fail property).

## The gate rows

`tests/elm-fixtures/run-elm-gate.sh` (the fixtures live here, not in
`tests/elm-fixtures/`, because this is the paper's example):

| row | what it pins |
|---|---|
| `stagedinterp` | end-to-end: one `--stage` invocation, then qbe + cc + run — the printed line is the corpus answers and the workload sum |
| `stagedinterptwin` | the SAME values through `eval`, built natively, must answer the SAME line — the behavioural oracle (A) |
| `stagedinterpdet` | two `--stage` runs write byte-identical `StagedEmit.elm` — determinism (C) |

The expected line, `"3:10:3:10:104:true:512256000"`, is the join of `p1..p5`,
the Bool program and the workload sum; every constructor and both indices
discriminate, so a broken residual cannot answer it.

## Boundaries and measured gotchas

- **Records/Lists, not tuples, in generator data (B6).**  Stage 1 runs on the
  interpreter lane, which answers a shifted Int through a tuple.  The
  generator's environment is a `List String`; the `( Int, Nil )` in
  `StagedPrograms` is a TYPE-level index, never a tuple value.
- **`import M exposing (..)` does NOT re-export constructors** in this
  compiler (MEASURED: `unknown name: A` for a two-constructor module).  Import
  the type explicitly — `import StagedDsl exposing (Expr, Idx(..), Nil(..))` —
  or name the constructors.
- **`--stage` needs two source lists** (see `docs/staging.md`): stage 1
  typechecks its whole set before running, so a single list cannot reference a
  module that does not exist yet.
- **Not claimed:** a row-indexed (label-typed) environment — refused above,
  awaits A7; `Code τ` as a checker type (H2) and the AST-building translation
  (H3) — this is the string-code v1; more than one generated module per
  invocation.
