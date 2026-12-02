# The artifact evaluation package

This directory is the referee's entry point for the **tip** of the Osier repository: one
command per claim, the prerequisites a fresh clone does not have, and a plain list of what this
package does **not** verify.

Two files:

- **`README.md`** (this file) — the prerequisites, the one command, the tiers and their measured
  costs, the `lean/` gotcha, and the exclusions.
- **`claims.md`** — the machine-readable claim → command table, **generated** from the check
  table inside `tools/artifact-check.sh` (`tools/artifact-check.sh --list`, with
  `--check-list` failing when it is stale). Do not edit it by hand.

`ARTIFACT.md` at the repository root is the **historical** artifact note: it was written for the
annotated tag `osier-paper-artifact-1` (`de57bad`, pre-rename: the language was then called
*Withe*) and its §9 records what that retirement cost. Its figures are the tag's figures. Read it
for what was lost; read **this** directory for the tree you have.

## 1. Prerequisites — what a fresh clone does not have

The repository ships the compiler's sources, the corpus, the fixtures, the Lean development and
the offline package cache, but no build product. `tools/artifact-check.sh` checks the tools and
builds the four products; the table is here so a failure is diagnosable.

| needed | what it is for | how the script finds it |
|---|---|---|
| `node` | runs the compiler driver `run.js`, the batch corpus and the suites | on `PATH` |
| `jq` | builds the gate's batch manifests and the corpus plan | on `PATH` |
| `rg` (ripgrep) | counts the Lean theorems/axioms — **without it those counts print 0** | on `PATH` |
| `cc`, `make` | builds every native fixture and the vendored qbe | on `PATH` |
| `python3` | the runTask branch recount (`--all`) | on `PATH` |
| `sha256sum` | the corpus byte-identity oracle | on `PATH` |
| **elm 0.19.2** | builds `compiler.js` / `test-compiler.js` through the Osier-only-syntax seam | `$ELM_BIN`, else `elm` on `PATH` |
| **Lean 4 (`lake`)** | builds the mechanization and the `midcval` validator | `lake` on `PATH`, else `$ELAN_HOME/bin/lake` |

Build products, and the exact commands (all run by the script when the product is absent):

```sh
# 1. the compiler (13 s warm, measured) — osier-compiler/.elm-cache is the offline package cache
tools/elm-make-expanded.sh make osier-compiler src/Main.elm compiler.js
# 2. the unit suite's artifact (only with --all; 14 s measured)
tools/elm-make-expanded.sh make osier-compiler src/TestMain.elm test-compiler.js
# 3. the vendored QBE backend (plain C, no network: `make -C vendor/qbe -j"$(nproc)"`)
# 4. the Lean project (one Lake project — see §2) and the validator binary
( cd lean && lake build && lake build midcval )
```

Two environment facts that cost every newcomer a minute:

- `elm` is not on `PATH` on the paper's build host; `ELM_BIN` is the variable the tools read.
  `elm` **0.19.2** specifically (the compiler's sources are compiled by real elm through
  `tools/elm-make-expanded.sh`).
- `lake` lives in the elan toolchain directory; `ELAN_HOME=/agent-home/.elan` is where it is on
  this host. Lean's `lake` is what builds `lean/`; a bare `lean somefile.lean` does not (see §2).

**Network.** The chain itself is offline (`OSIER_HOLE_MODEL` is a local path; the corpus, the
gate and the suite read only the tree). The ONE step that may reach the network is elm 0.19.2
validating the package registry on a **cold** `ELM_HOME`; the tracked
`osier-compiler/.elm-cache` makes a warm run offline, and `osier-compiler/build.sh`'s header says
what to do when the registry fetch fails in a DNS-less sandbox.

**Host.** 32 cores / several GB were used for the measurements below. Wall times move with load;
§6 says which numbers are the claim and which are the host's.

## 2. The `lean/` gotcha: `lake build`, from `lean/`

`lean/` is **one Lake project** (`lakefile.lean`), and its files import each other: `Staging.lean`
imports `CodeExpr`/`Residual`/`Emit`, `Preserve.lean` imports `Typing`/`TypingStore`/`RowGadt`. So

```sh
cd lean && lake build          # the whole development (exit 0, no output on success)
cd lean && lake build midcval  # the frame-contract validator (§6.6), a separate executable
```

is the only way to check it. `lean Staging.lean` (bare lean, outside the Lake project) fails on
the imports — missing oleans for the modules it imports — and a file that "builds" that way
proves nothing about the tree. Two more traps, both measured on this project:

- The toolchain is `ELAN_HOME`-relative. If `lake` is not on `PATH`, run
  `ELAN_HOME=/agent-home/.elan PATH="$PATH:/agent-home/.elan/bin" lake build` (the gate's PHASE
  2.9 does exactly this).
- A cold elan **toolchain download** can fail the first `lake build` with a network artifact; the
  previous units' record says re-run `lake build -q` once and it completes. It is a toolchain
  fetch, not a proof failure.

The trust base the paper states is three `axiom` declarations — `Unifies` (`Typing.lean:230`),
`Captures` (`Typing.lean:238`) and `unifies_field_projection` (`Preserve.lean:234`) — and the
script asserts that number. (The chain's own count prints **four** `axiom` *lines* because a
doc-comment sentence at `TypingStore.lean:611` begins with the word; the artifact check counts
declarations, `^\s*axiom\s+<name>`, and gets three.)

## 3. The one command

```sh
tools/artifact-check.sh             # the default tier (below)
tools/artifact-check.sh --fast      # build + Lean + counts + matrix + the document claims
tools/artifact-check.sh --all       # every claim this script can run
tools/artifact-check.sh --only 'S8|C17'   # one claim id, or a regex of them
tools/artifact-check.sh --list      # the claim -> command table (docs/artifact/claims.md)
tools/artifact-check.sh --jobs 16 --keep  # parallelism; keep the scratch logs
```

It runs the instrument each claim of the paper's spine names — `C1–C27` (`paper-plan.md` §5) and
`S1–S21` (§5b) — plus the four claims those tables do not carry: `BAT` (the adversarial battery,
paper §8), `MAT` (the fixture matrix is generated and current), `M1` (the frame-contract validator
and its sweep, §6.6) and `M2` (the Datalog pilot). One line per selected claim; these are the
SHAPES (the C21/S13 lines are this tree's, the S6/FAIL ones are illustrative):

```
PASS  S6   PASS lines: stagegen=1 stageemit=1 stagewords=2 stagenoq=1 stageopen=1 stagensp=1
FAIL  S18  missing or failing row(s): links_main=1 … links_openrender=0 [FAIL links_openrender:
           expected err containing […], got []] — a `got []` row LOST ITS COMPILE … re-run with a smaller --jobs
STALE C21  SUPERSEDED: the spine says "no TForall in the type representation"; TForall is
           declared at osier-compiler/src/Type/Representation.elm:155 by the rank-2 arc (S17)
SKIP  S13  ~58-minute CHECKPOINT instrument: not a gate, not run here  command: tools/qbe-bootstrap.sh --verify
```

and a summary `artifact-check: PASS n FAIL m STALE s SKIP k (T s) tier=…`. **Exit 0** iff no
claim FAILED; a STALE or SKIP is reported and never hidden, so the summary says how many were
not decided and the per-claim lines say why. **Exit 1** = a claim failed (logs are printed).
**Exit 2** = the environment or a build step is missing.

How a claim is decided, by class (`claims.md`'s `tier` column and the script's check table):

- **gate** — the fixture gate, in **one `--only` invocation** over the union of the spine's own
  rows. A gate claim PASSes when every row it names prints `PASS` **with the expected
  multiplicity** (a name registered four times must appear four times) and, where the claim quotes
  a pinned artifact, the row's own PASS text matches the pin (e.g. `byte-identical to
  expected/stagedtyped.module.txt`). One invocation, not one per claim: same evidence, one corpus
  typecheck instead of twenty.
- **lean** — the Lean build succeeded, and each theorem the claim names is **declared** in
  `lean/*.lean` (the paper cites theorem *names*; the script checks the name exists, the build
  checks it proves).
- **script** — the claim's own instrument (`tools/…`) exits 0 and its output matches the line the
  paper quotes. Commands shared by several claims run **once** (S8/S11 share one staged-interp
  run).
- **count** — a count is measured and printed beside the verdict, with the tree's own value at
  this freeze as the floor (a count that moves is quoted with its commit — §4 records three that
  did).
- **skip** / **stale** — named with the command, the cost and the reason. Never silent.

`--list`'s `tier` column: **fast** (seconds: the Lean build, the counts, the matrix, the document
greps), **mid** (the default tier adds the gate `--only` run, the validator's sweep, the battery
and the corpus identity), **all** (`--all` adds the staged-interp measure and the runTask
recount), **never** (named and not run: §5).

**Measured cost of each tier** on a host running five other lanes (so: upper bounds):

| tier | what runs | wall time |
|---|---|---|
| `--fast` | the four builds (present after the first run) + `lake build` + the counts + the matrix + the document greps | **15 s** |
| default | `--fast` + the gate `--only` over the spine's 105 rows (one invocation) + the validator's sweep + the battery + the corpus emit | **~60 min** (gate 1013 s, corpus 1218 s, battery 996 s) |
| `--all` | the default + the staged-interp measure + the runTask recount | **~75 min** (staged 166 s, recount 267 s) |

That is the honest arithmetic of the instruments the claims name; `--fast` is the ten-second look,
and the tier you run is the budget you choose. A quiet host is several times faster — the corpus
emit alone went from 37 min at its default width to 20 min at `OSIER_CORPUS_J=24`.

## 4. Measured on this tree, with the paper's frozen figures beside them

The paper's number freeze is **`123f0f1`** (`osier-paper.md`, head note). The tip measured here is
**`afc0d5b`**. The artifact's rule is the paper's own: a count that moves with the tree is quoted
with the commit, never presented as the claim.

| figure | paper @ `123f0f1` | measured @ `afc0d5b` | how |
|---|---|---|---|
| Lean theorems (the chain's method, `rg -c '^\s*theorem\b'`) | 224 | **235** | `tools/artifact-check.sh --fast` (C27) |
| Lean axioms (declarations) / `sorry` | 3 / 0 | **3 / 0** | C27 |
| gate registry rows | 597 | **591** | the gate's own `FILTERED … of N declared rows` line; `MATRIX.md` agrees and `--check` is green |
| corpus artifacts (byte-identity groups) | 170 | **196** | `tools/osier-corpus-ssa.sh` (S14/C16) |
| unit-suite assertions | 1502 | not re-derived | the full suite is **not** minutes-scale here, and neither is a filtered block (§5) |
| staged vs twin (wall-clock ratio) | ~40× | **33.0×** in the full `--all` run (31.0× in an earlier run), on a host running five other lanes | `tools/osier-staged-interp.sh` (S8; §6) |
| interpreter branches that check honestly (C17) | 16 of 20 | **17 of 20** (3 fail) | `tools/osier-recount-runTask.sh` — see the note below |
| staged `.ssa` / twin `.ssa` / delta | 1,956,816 / 2,051,254 / −4.60 % | **1,875,947 / 1,968,553 / −4.70 %** | S11 |
| the generated residual module | 2,466 B | **2,466 B** | S10/S11 — byte-pinned by the gate row |

**The branch recount moved UP (16 of 20 → 17 of 20)** between the paper's C17 measurement and this
tip: the recount's own header records the cause (the O1 flex-literal discharge gained a second
door, `TaskNow` stopped failing, and the script's mask list lost its `TaskNow` step — "the count
moved 16/20 -> 17/20 and the bisection is three masks, not four"). Measured here:
`RESULT: 17 of 20 branches check honestly; 3 fail`. The claim ("the interpreter's branches mostly
check honestly, and the residue is enumerated") still holds; the *number* in the spine is one
behind. The script asserts the instrument's line, prints the number it got, and this note is why.

**The registry count moved DOWN (597 → 591)** between the paper's freeze and this tip. The paper's
S14 row words the invariant as "the count only grows"; on this range it did not (six rows left the
registry). That is a *count*, not a corpus: no artifact left the corpus (170 → 196). It is recorded
here because a referee who counts the tip's rows will see 591 and should not read it as a
regression; the registration dump is the authority (`ELM_GATE_MATRIX=1 tests/elm-fixtures/run-elm-gate.sh`).

## 5. What this package does NOT verify

Named here with the command and the reason, so nothing is silently absent. The first two are
deliberate exclusions (they are the chain's long instruments); the rest are claims whose evidence
is not in the tree.

| claim | the command | why it is not run here |
|---|---|---|
| `S13` the self-host fixed point | `tools/qbe-bootstrap.sh --verify` | a ~**58-minute** checkpoint instrument (three stdout lines, exit 0 iff emit OK and fixpoint EXACT). Never a gate; it reads no seed. |
| the full fixture gate (591 rows) | `tests/elm-fixtures/run-elm-gate.sh` | the whole gate is the chain's own step (`tools/osier-numbers.sh`); this package asks the gate only for the spine's rows (`--only`). |
| the unit suite (S14's second half) | `(cd osier-compiler && node test-run.js)` | measured **>25 min** with three other suites on the host, and a **filtered** block (`TESTMAIN_FILTER=…`, the suite's own seam) still took **>10 min**: the cost is the harness's setup, not the number of assertions. So the paper's assertion count is **not** re-derived here, and S14 is decided on its corpus half. The suite is cheap to run *once* on a quiet host, which is what `tools/osier-numbers.sh` does. |
| `M2` the Datalog pilot | `tools/midcval/souffle/gate.sh` | needs `souffle` on `PATH`; it is an **optional stage** no gate phase calls (paper §6.6 says so). Its committed fixture pair runs in seconds when the tool is present. |
| `C18` the typed-representation probes | — | `probeA`/`probeA2`/`probeA_neg` are `/tmp` artifacts: gap **G3**, nothing in the tree to run. |
| `C24` the retry-completeness probe | — | `gNeg_letcase` is a `/tmp` artifact: gap **G3**. |
| `C20`, `C23`, `C26` | — | honest absence (`C20`): no general soundness theorem exists, so there is nothing to execute. `C23` is stated as `[U]` in the plan (a cross-file kinding claim no corpus program exercises once). `C26` is build history. |
| the M3 benchmark's model-dependent arms | `tools/m3-distill.mjs`, `tools/m3-train.mjs`, `tools/m3-bench.mjs` | the distiller's output and any trained `.m3bin` are `/tmp` artifacts (`*.m3bin` is gitignored); paper §6.9 says a clean checkout reproduces the gate rows, not the table's two arms. |

**Two spine rows are now stale against the paper, and the script says so rather than turning them
green.** Both are findings for the drafting lane, recorded verbatim:

1. **`C21` is SUPERSEDED.** The spine row says "rank-2/higher-rank is absent (no `TForall` in the
   type representation)". Since then the rank-2 arc landed: `TForall (List VarId) Type` is a
   constructor of `Type` at `osier-compiler/src/Type/Representation.elm:155`, and S17's fourteen
   gate rows are its evidence. The paper's own §5.4 ("rank-2 is checkable, never inferable") is
   the replacement text; the plan's `C21` row was not updated. The script reports `STALE C21`, not
   `PASS`, and not a red the tree has to answer for.
2. **`BAT` is GREEN, and the paper's §8 sentence predates the fix.** `osier-paper.md` §8 says the
   battery's "first pass found two unsound accepts in the current rule … (row `G13-U1` … fix
   owed)". Measured at the tip: `tools/g13-battery.sh` answers **`30 probes — 22 refused, 8 accepted
   (30 sound, 0 unsound holes)`** and `GREEN`. The project's ledger records the G13-U1 fix as
   landed at `afc0d5b`. The artifact check asserts `GREEN`; the paper sentence needs the drafting
   lane's edit.

## 6. Known load-dependence (stated, not hidden)

- **S8's ratio is not the claim.** The claim is that the staged residual and the generic twin do
  the same work and print the same bytes, and that the specialisation **pays** (non-overlapping
  per-run ranges, ratio > 10). The *number* moves with the host and its load: the paper prints
  41.0× / 39.6× / 40.8× from three earlier sessions, and this artifact run measured **31.0×**
  while four other lanes were running suites and gates on the same 32 cores (staged median
  14.79 ms vs twin 457.91 ms, ranges still disjoint). The script asserts the agreement and a
  ratio ≥ 10, and prints the number it got.
- **Wall times.** Every cost in this README was measured on a host running several lanes at once;
  a quiescent host is faster, a slower one is slower. The corpus emit is the one that varies most
  (per-group, one node process each: 37 min measured here with 5-way contention; the script's own
  header records ~0.4–0.9 s per group on an idle host, which is the same instrument).
- **The gate's own 120-second compile budget is the fragile edge under load.** In the verification
  run of this package (`--all --jobs 24`) five gate rows reported `expected err containing […], got
  []` — `links_openrender`, `links_rigid`, `hole_unchecked`, `m1_rigid` and one `m3_refuse`: the
  row's compile produced no output at all, because the compile-only / reject rows run under an
  explicit `timeout 120` (and the batch's shards write the rest) while five other lanes were
  compiling on the same cores. All five PASS when re-run — measured individually with
  `--serial`: `PASS=8 FAIL=0` for exactly those rows. So this is a **budget-vs-load** edge of the
  gate, not a red in the tree: it is pre-existing, it is not specific to the claims, and the
  package's answer is to *say so* on the claim's line ("a `got []` row LOST ITS COMPILE … re-run
  with a smaller `--jobs`") rather than to retry a red away. On a quiet host the same invocation is
  green; if you see this, lower `--jobs`.
- **The gate's transcript is deterministic** (serial and parallel runs are byte-identical; the
  gate buffers each row and prints in declaration order), so a PASS count is comparable across
  runs even when the wall time is not.

## 7. Where the paper's own numbers come from

`tools/osier-numbers.sh` is the chain's single command: it rebuilds both compiler artifacts, runs
the **whole** gate, checks the corpus byte-identity, runs the unit suite, builds the Lean project
and re-derives the runTask recount, printing every number the paper cites. This directory is the
**per-claim** decomposition of that chain — the same instruments, asked one claim at a time, with
the minutes-scale budget and the exclusions stated up front. When the two disagree, the chain's
instrument wins: `osier-numbers.sh` is what the paper's numbers were taken with.
