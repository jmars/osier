# L1 — the staged interpreter: a GADT DSL whose residual variable names are row labels

The flagship example of the staging arc (TODOS group L): a small **GADT DSL**
with **static programs as values**, a **staged interpreter** that cases over
those values at COMPILE time and emits the residual program text (through
H1a's `.< … >.` quote and `.~e.` splice), and a **generic interpreter twin**
over the same values as the baseline.  The residual goes through H4's
`--stage` hook, so it is re-parsed and re-typechecked before it is compiled —
nothing but bytes crosses the stage boundary.

The environment is **row-indexed**, and every variable is named by the **label
term** it carries: the residual reads `(x + y)`, not `v0 + v1`.  That is the
label story (ledger #222) made true for the names themselves.

The claim, in four parts, all measured (the gate pins A, C and D;
`tools/osier-staged-interp.sh` prints B):

| | property | result |
|---|---|---|
| A | the staged program and the generic twin answer **byte-identical** output over a corpus covering every DSL constructor and both type indices | gate rows `stagedinterp` + `stagedinterptwin` |
| B | the staged artifact carries **no DSL machinery**, and the staged program is **faster at run time** | 39.6× median, below |
| C | two `--stage` runs write **byte-identical** residual text (§9.7) | gate row `stagedinterpdet` |
| D | the residual's **variable names are the row labels** — the text itself is pinned | gate row `stagedinterptext`, `answer5 x y = (x + y)` |

## The files

| file | what it is |
|---|---|
| `StagedDsl.elm` | the DSL: `Expr env a` indexed by result type (`Int`/`Bool`) and by a **row** environment, the `Has l t rho` membership witness, and `eval`, the **generic interpreter** (the twin's evaluator) |
| `StagedPrograms.elm` | the **static programs** — one per constructor, one-variable programs over `{ x : Int }`, the two-variable **row-story program** `p5` over `{ x : Int, y : Int }`, a Bool-valued program, and `benchProg`, the timed workload (a balanced 511-node tree open in one variable) |
| `StagedGen.elm` | the **staged interpreter**: `compile` cases over the static value and answers the residual text; `emit` assembles the generated module |
| `StagedMain.elm` | the **stage-2 program**: imports ONLY the generated module, prints the corpus answers and the workload sum |
| `StagedTwin.elm` | the **generic twin**: the same values through `eval`, prints the same line |
| `StagedEmit.elm` | **not committed** — the generated residual, written by the hook into the staging dir; `--stage` re-creates it every build |

## The DSL, and the witness that carries its label

```elm
type Has l t rho
    = Here : Has l t { l : t | rho }
    | There : Label k -> Has l t rho -> Has l t { k : s | rho }

type Expr env a
    = Lit : Int -> Expr env Int
    | Var : Label l -> Has l Int env -> Expr env Int
    | Add : Expr env Int -> Expr env Int -> Expr env Int
    | Lt  : Expr env Int -> Expr env Int -> Expr env Bool
    | If  : Expr env Bool -> Expr env a -> Expr env a -> Expr env a
```

`Var` carries a **`Label l` term** and a witness `Has l Int env` that ties the
label to the environment row.  `l` is a **label variable** (it is a field in
`Here`'s result row *and* a bare argument of `Has`), so `Here` over the concrete
row `{ x : Int }` typechecks — that is A7a's acceptance shape, and it is what
lets a program read a variable by name:

```elm
p3 : Expr { x : Int } Int
p3 = Add (Var (Label "x") Here) (Lit 3)      -- residual: (x + 3)
```

`Var` is **Int-valued by construction** (`Var : Label l -> Has l Int env -> Expr
env Int`): the environment only ever holds Ints (Bool is a result index, never a
binding), which is what lets the twin carry a homogeneous name→Int environment.
Putting the value type on the witness instead (`Has l a env` with the result
index `a`) is refused in `eval` — MEASURED: `escaping row equation: this
branch's refinement of a (to Int) is needed to type the result`.

### What does NOT clear (probed first, verbatim)

Every refusal below was measured on the pristine compiler before the rewrite;
none of them is patched here (this unit makes no compiler change).

- **`There` cannot be CONSTRUCTED against a concrete row.**  `Var (Label "y")
  (There (Label "x") Here)` over `{ x : Int, y : Int }` errs

  ```
  err type error at 16:22: cannot unify a with {a:b| c}
  ```

  This is the *second wall* already on record in
  `docs/research/label-variables.md` §1 (pa4) and §11.4: `There`'s `{ k : s |
  rho }` result index meets a non-empty record outside branch mode (bindVar's
  kind guard).  It is not the label term — the label-free `There Here` is
  refused identically, and every field order tried fails the same way.
  `There (Label "k") h` over a **parameter** witness *does* typecheck
  (`g : type rho l. Has l Int rho -> Has l Int { k : Int | rho }`), so the
  constructor's definition is fine; only construction is refused.
  **The demo therefore builds both witnesses with `Here`**: a record row is
  unordered, so `Here`'s `{ l : t | rho }` splits at whichever field the label
  names (`rho` is the rest of the row).  `There` stays declared — it is the
  shape the design is about — but no program constructs one.
- **`Let` is refused.**  `Let : Label k -> Expr env Int -> Expr ({ k : Int | env
  }) a -> Expr env a` DECLARES clean; constructing one errs

  ```
  err type error at 21:5: cannot unify a with a (kind mismatch: a row variable vs a value type variable)
  ```

  and the prefix spelling `{ env | k : Int }` fails the same way.  There is no
  `Let` in the DSL.  The de Bruijn version's shadowing program is consequently
  a **two-distinct-name program** (`p5`) — which is also the program the row
  story is about.
- **`getField` cannot be used behind a generic environment.**  `eval … getField
  lbl env` is refused both generically (`type env a. … -> env -> a`) and over a
  rigid row (`type l t rho a. … -> { l : t | rho } -> a`): `type variable a is
  rigid (from the signature) and cannot be unified with {l:a| b}`.  The twin
  therefore reads a variable by its **name** (`labelName lbl` + an association
  list) — which is the same name the residual text carries, and `labelName`
  works at RUN time, not only on the staged lane (MEASURED).
- **A type-level string literal outside a `Label` position does not parse**
  (`w : Has "y" Int { x : Int }` → `must be on top indentation`); and **the
  plan's `{ k : t' | rho }` spelling is a parse error** (`expected \`}\``) —
  the prime in a type variable is refused, so the extension's value type is
  spelled `s`.

## How the staged interpreter works — the row story in one line

```elm
compile : type env a. Expr env a -> Code
compile e =
    case e of
        Lit n      -> String.fromInt n
        Var lbl _  -> Staging.text (labelName lbl)   -- ← the whole claim
        Add x y    -> "(" ++ compile x ++ " + " ++ compile y ++ ")"
        Lt x y     -> "(" ++ compile x ++ " < " ++ compile y ++ ")"
        If c t f   -> "(if " ++ compile c ++ " then " ++ compile t ++ " else " ++ compile f ++ ")"
```

There is **no environment argument and no position counter**: the name is read
off the witness's label term at compile time.  So the name is a pure function
of the program (§9.7 determinism), two programs that carry the same label print
the same name, and two distinct labels print two distinct names — hygiene comes
from the row, not from a scope walk that could be confused by nesting.  The
generated module is:

```
module StagedEmit exposing (answer1, answer2, answer3, answer4, answer5, answer6, run)
...
answer3 : Int -> Int
answer3 x = (x + 3)

answer4 : Int -> Int
answer4 x = (if (x < 5) then (x + 100) else 0)

-- THE ROW-STORY LINE: two labels, two names, one residual — `(x + y)`.
answer5 : Int -> Int -> Int
answer5 x y = (x + y)

answer6 : Bool
answer6 = ((1 + 2) < 4)

run : Int -> Int
run x = ((((((((x + x) + (x + x)) + ((x + x) + (x + x))) + …
```

`answer5 x y = (x + y)` is the figure: the two variable names in the residual
are the two **row labels** the program carries, and the binding's parameters
are the same words — a residual whose body named a variable the binding does not
introduce would not compile, which is what ties the emitted parameter list to
the residual text.

Command (run from `osier-compiler/`; `--` separates stage 1 from stage 2, see
`docs/staging.md`):

```
$ QBE_ENTRY=StagedMain.main node run.js --stage StagedGen.emit \
    core-libs/Staging.elm StagedDsl.elm StagedPrograms.elm StagedGen.elm \
    -- StagedMain.elm out.ssa
```

`StagedMain.elm` imports only the generated `StagedEmit`, so a residual that did
not typecheck fails the build with the checker's words.

## The economic half (B), measured

`tools/osier-staged-interp.sh` (from the repo root) builds both artifacts,
checks they answer the same bytes, and prints (`OSIER_STAGED_RUNS=9`):

```
-- 1. .ssa size (both artifacts carry the ~2.1 MB Mid runtime) --
  staged .ssa           1953734 bytes
  twin   .ssa           2044872 bytes
  delta (staged-twin)   -91138 bytes (-4.46%)
  generated module         2466 bytes  (the residual text)

-- 2. DSL machinery in the artifact (occurrences of its names) --
  staged : StagedDsl=0 StagedPrograms=0 StagedDsl.eval=0  functions=298
  twin   : StagedDsl=74 StagedPrograms=35 StagedDsl.eval=15  functions=317

-- 3. wall time per run (us), 9 runs a side, same workload --
  median : staged 6.43 ms (6148..7189)  twin 254.87 ms (250413..258911)
  ratio  : twin/staged = 39.6x
```

Read honestly:

- **The .ssa win is small and must be read with its denominator.**  Both
  artifacts carry the whole Mid runtime emitted into the `.ssa` (~2 MB of each
  since Z6), so the 91 KB delta is not "4.5% of the program" — it is the whole
  difference between a specialized residual and an interpreter over the same
  program.  For a 511-node program the residual's adds cost about what the
  interpreter and constructor code they replace cost.  **Unrolling is not a
  code-size optimisation**; a specialized residual is O(program size) while an
  interpreter is O(DSL size).  The crisp, re-measurable fact is section 2: the
  staged artifact contains **zero** `StagedDsl`/`StagedPrograms` symbols — the
  DSL, its constructors and `eval` ran at compile time.
- **The run-time win is the point.**  Both binaries do the same work — 2000
  calls of a 511-node program over the same input sequence — and print the same
  bytes.  The twin walks 511 nodes per call (allocation, case dispatch, a
  name-keyed environment lookup); the staged residual is 511 straight-line adds.
  The distributions do not overlap (twin 250–259 ms, staged 6.1–7.2 ms).
- **The ratio moved DOWN from the de Bruijn version's recorded 41.0×.**  This
  run reads 39.6× on the same 511-node workload.  Both sides ran faster than
  that recorded run (staged 6.43 vs 8.75 ms, twin 254.9 vs 358.6 ms), so the
  host's load differs between the two measurements; the twin's environment
  lookup also changed from a list position to a name walk.  Reported as
  measured, not as a claim of improvement.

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
| `stagedinterptext` | the hook's `StagedEmit.elm` is byte-identical to `expected/stagedinterp.module.txt` — **the residual text itself** (D) |

The expected line, `"3:10:7:104:9:true:512256000"`, is the join of `p1`…`p5`,
the Bool program and the workload sum (`256 leaves × Σ1..2000`, unchanged from
the de Bruijn version, so the workload is like-for-like); every constructor and
both indices discriminate, so a broken residual cannot answer it.

## L1c — the TYPED route: the same flagship through `.[ e ].` and `Code τ`

`StagedGen.compile` answers TEXT: it concatenates (`"(" ++ compile x ++ " + " ++
compile y ++ ")"`), and the only thing keeping a `Bool` fragment out of an `Int`
hole is the shape of the generator.  **L1c** builds the same residual out of
H2's TYPED QUOTES, so the CHECKER keeps the index:

```elm
compile : type env a. Expr env a -> Code a
compile e =
    case e of
        Lit n      -> codeOfInt n
        Var lbl _  -> codeOfInt (1 // 0)          -- refused: see below
        Add x y    -> .[ (.~(compile x). + .~(compile y).) ].
        Lt x y     -> .[ (.~(compile x). < .~(compile y).) ].
        If c t f   -> .[ (if .~(compile c). then .~(compile t). else .~(compile f).) ].
```

Two surface functions carry it (`docs/staging.md` has the contract):

| function | scheme | why it is sound |
|---|---|---|
| `render` | `Code a -> String` | the identity — a typed quote's value already IS its text.  The ONE-WAY door: no `String -> Code τ` exists, and `Code τ` never unifies with `String`. |
| `codeOfInt` | `Int -> Code Int` | prints the literal, so the text IS a well-typed `Int` literal — no trust spent. |

| file | what it is |
|---|---|
| `StagedTypedGen.elm` | the TYPED staged interpreter (`compile`) and the emit (a raw template with `render` splices) |
| `StagedTypedMain.elm` | the stage-2 program of the typed path — imports only the generated module |
| `StagedTypedOracle.elm` | THE BYTE-IDENTITY ORACLE: both compilers in one binary, their text compared byte for byte |
| `StagedTypedOpenGen.elm` | the NEGATIVE control: the same generator driven by an open program (p3) |

**What it covers, and what it refuses.**  The closed fragment — `p1`, `p2`,
`pb`: every constructor except `Var`, both indices, and `If`/`Lt` over them.
`Var` is REFUSED, by decision, not by omission: a label lift
(`codeOfLabel : Label l -> Has l a env -> Code a`) would carry an identifier
token whose SPELLING no type mentions, so the checker could not discharge its
precondition at the call site the way `getField`'s head-field rule is
discharged — the stage-2 re-typecheck catches an unbound token but not a token
naming the wrong binder of the right type.  The `Var` arm is therefore a loud
trap at stage 1, and `stagedtypedopen` pins the refusal.

**The oracle, measured.**  `StagedTypedOracle` answers `p1=ok:p2=ok:pb=ok`:
`render (compile p)` is BYTE-IDENTICAL to `StagedGen.compile p` for each covered
program, and the typed residual module's three bodies are byte-identical to the
raw module's three lines.  The staged typed program answers `3:10:true` — the
raw route's first three fields.

**Two shape constraints** (both measured, both in `StagedTypedGen`'s comment):

- Every branch of a rigid-`a` typed twin must answer a CONCRETE `Code τ`.  The
  brief's single `type env a. Expr env a -> Code a` CHECKS — but with `.[ 1 ].`
  (a flex `number`) in one `Int`-indexed branch, the same function is refused
  `cannot unify Bool with Int` at a later `Bool`-indexed branch.  This cost the
  unit its first design (a per-index pair) before the probe was narrowed.
- The template's text pieces are SOURCE SLICES, so the bytes match the raw
  route only when the holes are NOT wrapped in their own parentheses:
  `.[ (.~ x . + .~ y .) ].`, not `.[ (.~ x .) + (.~ y .) ].` (the latter emits
  `(1) + (2)` where the raw route emits `(1 + 2)`).

## Boundaries and measured gotchas

- **Records/Lists, not tuples, in generator data (B6).**  Stage 1 runs on the
  interpreter lane, which answers a shifted Int through a tuple.  The twin's
  environment is a `List Binding` (records); the generator carries no tuple at
  all.
- **`import M exposing (..)` does NOT re-export constructors** in this
  compiler.  `Here` needs `import StagedDsl exposing (Has(..))` — the bare
  `(..)` leaves it `unknown name: Here`.
- **`--stage` needs two source lists** (see `docs/staging.md`): stage 1
  typechecks its whole set before running, so a single list cannot reference a
  module that does not exist yet.
- **Not claimed:** a `There` chain (refused above — a compiler wall, not a DSL
  choice); a `Let`/shadowing program (refused above); `getField` behind a
  generic env (refused above); more than one generated module per invocation.
  `Code τ` IS a checker type (H2) and the expander expands a typed quote (H3);
  what is still string-code v1 is the HOOK (stage 1 takes the generator's result
  as text) — which is why the typed path reaches stage 2 through `render`.
- **Not claimed by the TYPED path (L1c):** a staged VARIABLE.  See "L1c — the
  typed route": no label lift, an open program is refused at stage 1.

## The de Bruijn predecessor, and why labels win

The first version of this demo (handoff L1, landed `d934f6d`, still in the
history: `git log -- examples/research/staged-interp`) used the **classic de
Bruijn witness** — `Idx env = Here : Idx (a, env) | There : Idx env -> Idx (b,
env)` over a nested type-level tuple, a `List Int` run-time environment, and
`List String` of residual names in the generator, which printed `v<n>` from the
environment's depth.  It was honest about its own limit: a row-indexed
environment with label-typed variables was the goal and was refused at the time
(no label variables before A7).

Labels win on three counts, and only one of them is cosmetic:

1. **Hygiene by construction.**  A `v<n>` name is a function of the *position*
   the generator happens to be at; a label name is a function of the *program*.
   Two variables can never collide because their labels differ, and a
   re-ordering of the environment cannot rename a variable.
2. **The name is CHECKED, not carried.**  In the de Bruijn version the residual
   name came from a `String` the generator carried beside the index — nothing
   tied it to the type.  Now the name comes from `Label l`, whose index is the
   row's field by construction (that is A7's point), so the name and the
   environment are the same object.
3. **Readability of the residual**, which is what makes the figure in the paper
   possible: `answer5 x y = (x + y)` against `v0`/`v1`.

What the conversion cost, stated plainly: the `Let`/shadowing program is gone
(refused), the two-variable program builds both witnesses with `Here` because a
`There` chain cannot be constructed, and the twin's environment is keyed by name
because `getField` cannot be used behind a generic environment.  None of that is
a compiler patch — this unit touches examples and fixtures only.
