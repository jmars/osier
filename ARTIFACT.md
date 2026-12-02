# Osier — artifact evaluation note

This note is the referee's entry point. It says what the artifact is, which tag the paper's
numbers are frozen at, the one command that reproduces them, what that command must print, what
to do when a prerequisite is missing, and what is deliberately not in this repository.

**For the tip of the repository, start elsewhere.** This note is the *tag's* note (§9 records the
retirement it was frozen at). The tip's per-claim evaluation package — one command per claim of
the paper's spine, the prerequisites a fresh clone lacks, the `lean/`/`lake` gotcha, and the
claims it does not verify — is **`docs/artifact/README.md`**, driven by
**`tools/artifact-check.sh`** (its generated claim → command table is
`docs/artifact/claims.md`).

**License:** the code (everything outside `docs/`) is MIT-licensed; `docs/` — the paper and the
research notes — is CC-BY-4.0. See `LICENSE` and `LICENSE-CC-BY-4.0` at the repository root.

## 1. What this is

Osier is a small statically-typed functional language, its compiler and its native runtime, plus
the machine-checked metatheory behind the row-refinement discipline the paper
(`docs/research/osier-paper.md`) describes and measures. Concretely:

- **`osier-compiler/`** — the compiler and its corpus. Frontend (lexer/parser, arrow-spelling GADT
  constructors), the type checker (`src/Type/`: unification with a row rewrite, branch-local row
  refinement, GADT-style index refinement, let-generalization, exhaustiveness/refutation,
  the escape/discharge checks), the lowerer, the corpus it is built from (`src/Prelude.elm`,
  `src/Runtime.elm`, and the eight core libraries in `core-libs/`), the batch driver `run.js`,
  and the compiler's own unit suite `src/TestMain.elm`.
- **`vendor/osier-rt/` + `src/effectloop.zig`** — the language host, and the runtime every
  compiled program links: a CEK effect manager over exec plans (stream/file prims, monotonic
  time, `stat`/`listDir` leaves, `Quit`) on top of the pool allocator and the prims. The gate's
  fixtures are compiled to a native binary and run against it (`tools/qbe/qbe-mk.sh`: elm →
  `.ssa` → vendored qbe → cc + `rt.o`); there is no interpreter to build and `zig-out/bin/elmvm`
  no longer exists. The UI effects (renderer, terminal input) are **not** handled here — see §6.
  *Until P8 this bullet described a third component, the ZINC interpreter
  (`vendor/zinc-vm/`, built as `zig-out/bin/elmvm`); it and the csexp backend were deleted on
  2026-10-10 — see §9.*
- **`lean/`** — the Lean 4 mechanization of the calculus's metatheory (§4).
- **`tests/elm-fixtures/`** — the fixture gate: 154 registered checks (`MATRIX.md`, §5) — 113
  rows execute a natively built binary, 41 assert a compile outcome only.
- **`tools/`** — the evidence chain: `osier-numbers.sh` (the one command), the committed corpus
  byte-identity manifest `osier-corpus-baseline.ssa.sha256` (one hash per gate group over the
  compiler's QBE emit), `qbe/qbe-check.sh` (the native slice runner, against its committed
  goldens), the runTask branch recount, the fixture-matrix generator.
- **`docs/research/`** — the paper and its related-work survey.

**Read §9 before trusting any count in this note.** §9 records the ZINC retirement (P8,
2026-10-10): which anchors replaced which, the tip's own figures, and the one thing that was
**lost rather than replaced** — with a single backend, the VM-vs-native differential is gone.

Nothing in this note is a new claim about the work: every figure here that describes the current
tree is printed by `tools/osier-numbers.sh`, whose output the paper cites as the source of its
numbers. (The §2 figures are the frozen tag's, printed by the tag's own copy of that script —
§9.5 says how they differ from the tip's.)

## 2. The one command

```sh
git clone <this repository's URL> osier
cd osier
tools/osier-numbers.sh
```

The numbers below are frozen at the annotated tag `osier-paper-artifact-1` — **the same commit**
(`de57bad`) the pre-rename tag `withe-paper-artifact-1` points at, which is kept and not moved
(an already-published deposit references it). Both tags therefore predate the rename: in the tag's
tree the language is still called *Withe*, the command above is spelled `tools/withe-numbers.sh`
and the paper is `docs/research/withe-paper.md`. They also predate the ZINC retirement, so the
figures below are **the tag's alone**: the tip registers 154 gate checks and 95 unit-suite
assertions, not 152 and 114, and its gate executes natively instead of on the interpreter. What
moved and what did not is tabulated in §9.5 — read it before quoting any number here. To
reproduce the tag's figures exactly:

```sh
git checkout osier-paper-artifact-1 && tools/withe-numbers.sh
```

Run it from the repository root (the script `cd`s there itself). At the tag it performs, in order:

1. builds the gate harness `zig-out/bin/elmvm` (skipped if already built);
2. rebuilds **both** compiler artifacts from source (`osier-compiler/compiler.js` and
   `test-compiler.js`) — deliberately always, so a stale gitignored artifact cannot answer with
   the wrong bytes;
3. runs the fixture gate (`tests/elm-fixtures/run-elm-gate.sh`) — PASS/FAIL counts;
4. compiles the corpus once as a batch and sha256-compares **every** artifact against
   `tools/osier-corpus-baseline.sha256` (csexp byte-identity; that manifest is deleted at the
   tip — see the note below);
5. runs the compiler's unit suite `TestMain`;
6. runs `lake build` in `lean/` and counts theorems / axioms / `sorry`;
7. re-derives the runTask branch recount (`tools/osier-recount-runTask.sh`).

**The same command at the tip** differs in exactly two places inside the numbered list, both from
the ZINC retirement (§9.5). The harness in step 1 no longer exists and is no longer built: the
gate compiles each executable row to a native binary on demand through `tools/qbe/qbe-mk.sh`.
And step 4's anchor is the QBE emit — `tools/osier-corpus-baseline.ssa.sha256`, one hash per gate
group, written by `tools/osier-corpus-ssa.sh`. Steps 2, 3, 5, 6 and 7 are as listed. Its printed
output additionally carries a `seed status:` line that the tag's output above does not have
(`none — no LOCAL .ssa seed (release-time artifact; report-only, nothing gates it)`, report-only by
design — since 2026-11-24 the seed itself is a release-time artifact, so a clean checkout
legitimately reports `none`; see §9.7).

**Scope of step 4's check — it is narrower than it looks.** The baseline is a snapshot of the
bytes the compiler emits, and the fixed corpus (`Prelude.elm`, `Runtime.elm`, `core-libs/*`)
is *folded into every artifact*. So the check proves "the compiler's output did not change",
and it holds only while neither the corpus text nor the emitter's semantics change. Editing
`Prelude.elm` — even to make a helper tail-recursive — changes all 149 artifacts **by
construction**, as does any semantic change to the QBE emitter
(`osier-compiler/src/Mid/Qbe/Lower.elm`, `Print.elm`). When that is deliberate, the baseline
must be **re-frozen on purpose** (`tools/osier-corpus-ssa.sh --freeze`) and the reason
recorded; a bare `DIFFERS` is how a real regression and a legitimate corpus edit arrive
looking identical. Last re-frozen 2026-10-09, for `Prelude.filterMap` becoming a
tail-recursive accumulator walker (one of the two stack-exhaustion fixes); 115 of 149
artifacts moved. Note also that a name added to `Prelude.elm` becomes visible to compiled
programs, because that file *is* the prelude compiled into every program.

One consequence of the `.ssa` anchor, stated rather than hidden: it pins the **entry-reachable**
defun graph per group, not the whole serialized bundle, and it says nothing about any other
backend — there is none left (`tools/osier-corpus-ssa.sh`'s header). The `.ssa` manifest's
`--freeze` regenerates from the compiler's own output and never needed a VM.

### What a good run prints

Exactly this (verbatim from a clean clone at the tag, cold — no `zig-out/`, no `compiler.js`,
no `lean/.lake`; the only machine-dependent lines are the `@ <commit>` header and the absolute
paths on the `lean axioms:` lines. It was taken before the rename, so the two `@ <commit>`
headers and the `/tmp/withe-clean` clone path still carry the pre-rename names; the tip's run
differs only in those):

```
withe-numbers @ de57bad

gate:                        PASS=152 FAIL=0
corpus:                      BYTE-IDENTICAL (149 artifacts = 149 manifest entries)
TestMain:                    All 114 assertions passed.
lake build:                  exit 0, output 0 bytes
    lakefile.lean        0
    Preserve.lean        18
    RowGadtEscape.lean   4
    RowGadt.lean         28
    Typing.lean          0
    TypingStore.lean     29
    Update.lean          11
lean theorems:               90 total
lean axioms:                 3 declared:
    /tmp/withe-clean/lean/Preserve.lean:213:axiom unifies_field_projection (R : Rigid) (r : Row) (ℓ : Label) (a : TyVar) (β : RowVar) (tᵢ : Ty) :
    /tmp/withe-clean/lean/Typing.lean:221:axiom Unifies : Rigid -> Ty -> Ty -> Prop
    /tmp/withe-clean/lean/Typing.lean:229:axiom Captures : Rigid -> Ty -> Ty -> Store -> Prop
lean sorry/admit:            0
withe-recount-runTask @ de57bad

CONDITION (honest): runTask is UNTRUSTED (removed from trustedBodies) and
  its body is checked under a `type x a.` binder.  The committed signature
  has NO binder; the binder is what the branch-local discharge the paper
  measures requires (a rigid result index).  This count is UNDER that binder.

runTask branches: 20 total

fail-fast (untrusted, no masks):
    err type error at 156:29: type variable a is rigid (from the signature) and cannot be unified with List a
    -> exactly ONE error (TaskExec) — this is how "29 of 30" was born
    class: TaskExec = DEFECT: existential cast a ~ List a

bisection (mask each failure to reveal the next):
  [1] mask TaskExec     -> reveals TaskNow
        err type error at 179:13: cannot unify number with a
        OK : expected line 179 (TaskNow)
        class: DEFECT: number literal FlexConflict
  [2] mask TaskNow      -> reveals TaskQuit
        err type error at 185:13: type variable a is rigid (from the signature) and cannot be unified with ()
        OK : expected line 185 (TaskQuit)
        class: DESIGN: un-annotated nullary ctor
  [3] mask TaskQuit     -> reveals TaskStat
        err type error at 195:13: escaping row equation: the branch's refinement of a ({size:number, mode:number, mtimeMs:number, isDir:Bool, isFile:Bool}) is needed to type the result, but a branch equation may not escape its branch
        OK : expected line 195 (TaskStat)
        class: OVER-APPROX: closed-record discharge
  [4] mask TaskStat     -> no runTask branch error remains
        (([11:s]Prelude.not (c (a [1:n]0 f [1:n]4 b [5:b]false j [1:...
        OK : no further runTask branch fails

RESULT: 16 of 20 branches check honestly; 4 fail —
  1 existential cast (TaskExec)
  1 number literal FlexConflict (TaskNow)
  1 deliberate generalization (TaskQuit)
  1 record-discharge over-approximation (TaskStat)

VERDICT: count reproduced (16/20 under the `type x a.` binder)
working tree:                byte-identical (Builtins.elm + Runtime.elm sha256 unchanged)

VERDICT: all checks pass
```

Exit status **0**, last line `VERDICT: all checks pass`.

Note on the `err …` lines in the middle: they are the *output* of the recount measurement (four
interpreter branches that fail on purpose to reveal the next one), not failures. Only the exit
code and the final `VERDICT:` line decide.

### What each line means

| line | what it is |
|---|---|
| `gate: PASS=152 FAIL=0` | all 152 registered fixture checks passed — the tag's gate, which still executed its `run` rows on the interpreter. The tip registers **154** and executes them natively (§9.5) |
| `corpus: BYTE-IDENTICAL (149 artifacts = 149 manifest entries)` | the corpus (Prelude + Runtime + eight core-libs) compiled once, and each of the 149 compiled artifacts matches the committed sha256 manifest entry-for-entry. At the tag the manifest is the csexp one; the tip's line is spelled `corpus .ssa:` and compares the same 149 groups against `tools/osier-corpus-baseline.ssa.sha256` (§9.5) |
| `TestMain: All 114 assertions passed.` | the compiler's own unit suite, at the tag. The tip's suite is **95** assertions: the 19 that went were all ZINC unit tests (§9.5) |
| `lake build: exit 0, output 0 bytes` | `lake build -q` from `lean/`: no errors, no warnings, no output |
| per-file counts, `lean theorems: 90 total` | theorems per mechanization file (§4) |
| `lean axioms: 3 declared:` … | the three axiom **parameters**, listed with file:line (§4) |
| `lean sorry/admit: 0` | no `sorry`/`admit` anywhere in the mechanization |
| `runTask branches: 20 total` … `VERDICT: count reproduced (16/20 under the `type x a.` binder)` | the corrected branch-honesty count, re-derived by masking each failure in a scratch copy; the script proves the working tree is byte-identical afterwards |
| `VERDICT: all checks pass` | every check above passed — this is the exit code |

### Runtime, self-containedness, idempotence

- **Runtime: ~45 s cold** (clean clone, everything built from scratch, paper's build host) and
  **~20 s warm**. The Lean project is the slowest part.
- **Self-contained**: it builds the runtime and every native fixture binary (the gate's `qbe-mk.sh`
  lane does this on demand), both compiler artifacts and the Lean project itself. Nothing
  is downloaded, and no network access is needed — verified by running the whole chain inside
  `unshare -rn` (a network namespace with no interfaces) from a checkout stripped of
  `zig-out/`, `compiler.js` and `lean/.lake`: same numbers, exit 0. The elm package cache is
  committed (`osier-compiler/.elm-cache/`), and `lean/lake-manifest.json` has no external packages.
- **Idempotent**: re-runs print the same numbers and the corpus diff stays empty; the recount
  edits only a scratch copy and asserts the working tree is unchanged.
- **One tracked file is refreshed on the first run of a fresh checkout**:
  `osier-compiler/.elm-cache/0.19.2/packages/registry.dat`, which elm 0.19.2 rewrites
  (deterministically, same bytes every time) when it has to rebuild `osier-compiler/elm-stuff/`.
  So `git status` shows that one file as modified after the first run. It is a cache refresh, not
  a change to the artifact, and it does not affect any number.

## 3. Prerequisites

| prerequisite | version measured on the build host | how it is found | if missing |
|---|---|---|---|
| `node` | v26.8.1 (any recent) | `PATH` | exits 2: `FAIL: node is required and was not found on PATH.` |
| `jq` | 1.8.2 | `PATH` | exits 2, naming `jq` |
| `zig` | 0.16.0 | `PATH` | exits 2, naming `zig` |
| `rg` (ripgrep) | 15.2.0 | `PATH` | exits 2, naming `rg` — **it counts the Lean theorems/axioms, so without the guard those lines would silently print `0`** |
| `python3` | 3.13 | `PATH` | exits 2, naming `python3` (the recount is a python script) |
| elm | 0.19.2 | `$ELM_BIN`, default `$HOME/.npm-global/lib/node_modules/elm/bin/elm` | exits 2 with the `ELM_BIN` block below |
| Lean 4 + lake | `leanprover/lean4:v4.34.1` (from `lean/lean-toolchain`) | `lake` on `PATH`, else `$ELAN_HOME/bin/lake` | exits 2 with the `ELAN_HOME` block below |

Each missing prerequisite prints its own message and exits **2** (a complete run exits 0, a check
that ran and failed exits 1).

### Gotcha (a): `elm` is not on `PATH`

The elm 0.19.2 binary on the build host is a local install, not a `PATH` entry. The script takes
`ELM_BIN` and defaults to `~/.npm-global/lib/node_modules/elm/bin/elm`. If that default does not
exist you get, before anything is measured:

```
FAIL: the elm 0.19.2 binary was not found.
      ELM_BIN=/no/such/elm
      elm 0.19.2 is NOT on PATH in the paper's build host, so ELM_BIN must be
      set to your elm binary, e.g.

          ELM_BIN="$(npm root -g)/elm/bin/elm" tools/osier-numbers.sh

      (the default is $HOME/.npm-global/lib/node_modules/elm/bin/elm)
```

### Gotcha (b): the Lean toolchain, `ELAN_HOME`, and why a bare `lean` does not work

`lean/` is a **Lake project**. `lake` is looked up on `PATH` first, then at
`$ELAN_HOME/bin/lake`; `ELAN_HOME` defaults to `/var/data/workspace/lean/elan` (the paper
author's elan home) and must be set to yours if `lake` is not on `PATH`:

```
FAIL: the Lean 4 toolchain was not found — no `lake` on PATH and none at
      ELAN_HOME/bin/lake.
      ELAN_HOME=/no/such/elan
      Set ELAN_HOME to your elan home (the default is
      /var/data/workspace/lean/elan), or put `lake` on PATH.  Note that a bare
      `lean <file>` does NOT work: lean/ is a Lake project and must be built
      with `lake build` from lean/.
```

**A bare `lean Foo.lean` does not check these files.** The six mechanization files are one
project with a shared module graph; `lake build` (run from `lean/`) is the only way to build it.
Lake also needs no network here: `lean/lake-manifest.json` declares no external packages.

## 4. The Lean layout

`lean/` is **one Lake project** holding the whole mechanization:

| file | role | theorems |
|---|---|---|
| `lean/lakefile.lean` | the project: package `rowgadt`, `lean_lib RowGadtLib` with roots `RowGadt, RowGadtEscape, Update, Typing, TypingStore, Preserve` | — |
| `lean/lean-toolchain` | `leanprover/lean4:v4.34.1` | — |
| `lean/lake-manifest.json` | no external packages (nothing to fetch) | — |
| `lean/RowGadt.lean` | the row algebra; H1, H2-a, H2-b, the counterexample lemmas | 28 |
| `lean/RowGadtEscape.lean` | the two hunt counterexamples, mechanized | 4 |
| `lean/Update.lean` | the update theorem and its insertion dual | 11 |
| `lean/Typing.lean` | the constraint-based judgment skeleton — the rule set, with `Unifies`/`Captures` as axiom parameters (no theorems by design) | 0 |
| `lean/TypingStore.lean` | store lemmas: weakening, monotonicity, the R-LET refined-tail exclusions | 29 |
| `lean/Preserve.lean` | record-operation preservation and the two-tier soundness | 18 |
| | **total** | **90** |

**90 theorems, 3 axiom parameters, 0 `sorry`/`admit`** — the same inventory as the paper's
Appendix B. The three axioms are **parameters, not holes**:

- `Typing.lean:221` `axiom Unifies : Rigid -> Ty -> Ty -> Prop`
- `Typing.lean:229` `axiom Captures : Rigid -> Ty -> Ty -> Store -> Prop`
- `Preserve.lean:213` `axiom unifies_field_projection …`

`Unifies`/`Captures` are the unifier taken as a parameter of the theory; `unifies_field_projection`
is the one property the plain-selection preservation case needs of that abstract unifier. Every
other theorem closes against the local Lean binary with no `sorry`.

## 5. The fixture matrix

`tests/elm-fixtures/MATRIX.md` lists **every** check the gate registers — name, kind (`run` /
`compile_clean` / `compile_error` / `run_io` / `run2` / `out_cmp` / `sigdeath` / `natdepth`), entry
point, expected
value or expected error substring, argv, stdin, fixture — with the count printed by the gate.

It is **generated from the gate's own registration calls**, never hand-copied, and can be
regenerated or checked for staleness:

```sh
tools/gen-fixture-matrix.sh           # (re)write tests/elm-fixtures/MATRIX.md
tools/gen-fixture-matrix.sh --check   # exit 1 + a diff if the listing has gone stale
tools/gen-fixture-matrix.sh --stdout  # print it
```

The raw dump it is rendered from is `ELM_GATE_MATRIX=1 tests/elm-fixtures/run-elm-gate.sh` (TSV;
no elm, node or jq needed in that mode). The paper's **Appendix A** is the prose
counterpart: the *designed* programs the paper cites and the claim each one pins. Appendix A is a
selected subset; `MATRIX.md` is the complete registry, and where the two disagree the gate is the
oracle.

## 6. What is **not** in this repository

- **The UI/toolkit.** It lives in the separate `fx-ui` repository
  (`https://github.com/fixpoint-linux/fx-ui`): the renderer, terminal input, the pty/GUI examples
  and the terminal-UI fixtures. This artifact is the language, its host effect loop, the
  mechanization and the language evidence chain.
- **The terminal-UI fixtures — deferred, and they do not run.** The 19 UI-host rows that used to
  be part of the gate were moved out to `fx-ui`'s `tests/elm-fixtures/run-ui-gate.sh`, which
  **exits 1 on purpose** (`run-ui-gate: DEFERRED — all rows require the re-attached renderer /
  UI libs`). They require a renderer that is not part of this artifact; the 154 checks here do not
  cover them, and nothing in this note claims they pass.
- **UI effects in the host.** `src/effectloop.zig` handles exec plans, stream/file prims, time and
  the `stat`/dir leaves; an effect the host does not implement fails loudly and fast by design.
- No network access, no external Lean packages, no apt/npm installs: everything the command needs
  is in the checkout (plus the toolchain versions in §3).

## 7. Provenance

- **The tag the numbers are frozen at: `osier-paper-artifact-1`** — the annotated tag the paper's
  §6 provenance line names, and the commit it was made on (`de57bad`) is therefore fixed even as
  later commits move the branch tip. Its message records the expected figures. It is the
  re-minted (renamed) alias of `withe-paper-artifact-1`: **the same commit**, not a new freeze.
- **This note's tag: `osier-artifact-eval-1`** — the same tree plus this note, the
  fixture matrix, the matrix generator and the prerequisite messages. Only docs and tooling
  differ; you can check that yourself:

  ```sh
  git diff --stat osier-paper-artifact-1 osier-artifact-eval-1
  ```

  The changes are `README.md`, this file, `tests/elm-fixtures/MATRIX.md` (new),
  `tools/gen-fixture-matrix.sh` (new), and the preflight/dump additions to
  `tests/elm-fixtures/run-elm-gate.sh`, `tools/withe-numbers.sh` and
  `tools/withe-recount-runTask.sh` (both tags predate the rename, so the diff renders those
  scripts under their pre-rename names — the same files the tip calls `tools/osier-numbers.sh`
  and `tools/osier-recount-runTask.sh`). **No fixture, expected output or measured number
  changed:** the gate's output is byte-identical between the two tags (156 lines,
  `PASS=152 FAIL=0`), and `tools/gen-fixture-matrix.sh --check` confirms the registered checks
  and their expected values are unchanged. On `osier-paper-artifact-1` itself, run the command
  from §2 without checking out anything else — in that tree it is spelled
  `tools/withe-numbers.sh` — and it prints the same numbers.
- **Split out of `fx-ui`.** This repository was created by importing the language tree from the
  fx-ui toolkit repository; the source commit is recorded in osier's first commit message
  (`Split from fx-ui at c022efa…`, with the intervening fx-ui commits listed in the paper's
  provenance paragraph).

## 8. How this artifact was made (AI use)

Per the ACM Policy on Authorship, AI assistance that *conducts the research* — implementing,
testing, validating, and archiving the artifacts the conclusions rest on — must be described
in detail; the paper states the same facts as §6.7 of `docs/research/osier-paper.md`.

- **What was AI-assisted.** The project's own code was written by AI coding agents (several
  underlying models, dispatched per work unit), working from the author's briefs and reviewed
  by the author: the compiler (`osier-compiler/`, including the eight core libraries), the host
  effect loop (`src/effectloop.zig`), the branch-local refinement extension
  (`osier-compiler/src/Type/`), the frontend lambda-lifting pass
  (`osier-compiler/src/Frontend/Lift.elm`), the Lean mechanization (`lean/`), the verification
  harness (`tools/osier-numbers.sh`, `tests/elm-fixtures/run-elm-gate.sh`,
  `tools/osier-corpus-ssa.sh` and `tools/osier-corpus-baseline.ssa.sha256`,
  `tools/osier-recount-runTask.sh`), the adversarial
  test passes and their fixtures, and this note's own packaging (`ARTIFACT.md`,
  `tests/elm-fixtures/MATRIX.md`, `tools/gen-fixture-matrix.sh`).
- **The degree, as the record shows it.** Every commit in this repository is authored by the
  author, but the project's working records show the code was agent-written and the author
  committed the results; two early commits in the parent repository (`fx-ui`) carry the
  coding agents' sandbox identity. No per-line percentage is claimed. Parts of the artifact
  are ports of third-party code — the vendored elm-syntax parser, `vendor/osier-rt` (descended
  from a Zig port of the Shen ZINC VM; `vendor/osier-rt/README.md` records the lineage), the
  elm/core core libraries — where the assistance was in the porting.
- **The human role.** The author directed the work, made the design decisions, constructed
  the motivating example, and independently re-verified the numbers printed above. No AI
  system is an author — the ACM policy bars listing generative AI tools as authors under any
  conditions — and the author is accountable for the content regardless of its source.
- **Writing.** Drafting and review of the paper's prose were also AI-assisted; the policy
  does not require that disclosure, and it is stated here for completeness.

## 9. The evidence chain after the ZINC retirement (P7, 2026-10-10) — what changed, and what was LOST

> **Superseded in one respect — see §9.5.** The caveat below ("still exist and still pass at
> this commit") was true when written and is **no longer**: the deletion has since been
> carried out and the tip's figures are in §9.5.

*Appended on 2026-10-10, before any deletion: this section describes the tip of the branch; the
frozen-tag figures in §2 are untouched. The ZINC interpreter, the csexp backend and their tooling
still exist and still pass at this commit — the replacements below were built and proven while the
old chain was alive, which is the only way to prove they are replacements rather than holes.*

### 9.1 The four replacements (each proven to FIRE — a check that cannot fail is not a check)

1. **The gate's execution model goes native.** Every executable row of the language gate
   (`run` / `run2` / `io` / `sigdeath` — 112 rows) now has a **native twin**: the same sources
   are compiled through the QBE backend (`tools/qbe/qbe-mk.sh`: elm → `.ssa` → the vendored qbe
   → cc + `rt.o`) and the native binary must print the row's pinned `expected/*.txt`. The twins
   build in parallel (`ELM_GATE_J`, default 8; the first build is serial so a stale `rt.o` is
   rebuilt without a write race). The gate prints `PASS=268 FAIL=0` (156 VM rows + 112 native
   twins) in **~28 s** measured (the VM-only gate is 17.7 s; `ELM_GATE_NATIVE=0` reproduces it
   verbatim, `PASS=156 FAIL=0`). The batch *compile* of the gate stays on the elm+node fast
   lane (~3 s, unchanged) — only execution is native. Failure proof: a native-only runtime
   defect leaves all 155 VM rows green and fails all 113 native rows (112 twins + `natdepth`).
2. **The corpus baseline is re-anchored on the QBE emit.** `tools/osier-corpus-baseline.ssa.sha256`
   pins the sha256 of the `.ssa` (or the `err …` payload — compile-error groups are pinned too)
   that `QBE=1 QBE_ENTRY=<group entry> node run.js` emits for **every one of the 149 gate
   groups** (`tools/osier-corpus-ssa.sh`, ~10 s at -P8). *Why the `.ssa` text and not the
   native binaries' outputs:* it is the direct analogue of the old anchor (the compiler's own
   output bytes — lowering drift is caught at emit time, independent of qbe/cc and of the
   runtime); behaviour is already pinned by the gate's `expected/*.txt`; and the `.ssa` is
   deterministic and target-neutral. *What this baseline cannot see that the csexp one could:*
   it pins the **entry-reachable** defun graph per group, not the whole serialized bundle — a
   change to code unreachable from every group's entry moves nothing — and it says nothing
   about the ZINC emitter (which dies with the backend). A moved hash is a bug or a deliberate
   re-freeze (`--freeze`), the 8da6fd7 discipline.
3. **`qbe-check.sh`'s differential became golden outputs.** The VM-vs-native byte identity
   (219 checks) is replaced by **104 golden output files** (`tools/qbe/golden/`) harvested from
   the differential's *last* run: its freeze mode (`QBE_CHECK_FREEZE=1`, deleted with the VM it
   required) ran the old differential one final time
   and wrote a golden **only where native and VM agreed byte-for-byte** (104 frozen, 0
   refused). Compare mode (no elmvm anywhere): `PASS=221 FAIL=0` in ~56 s — the 219 original
   rows as goldens, plus two new cross-target smoke rows (`qbe -t arm64` / `-t rv64` must
   *compile* the emitted `.ssa`; the IL is target-neutral by construction). The GC-churn arm,
   the structural root-store check, the flatten/norep A/B counters and the mutual-tail bound
   all survive unchanged (churn now compares against the golden).
4. **`osier-numbers.sh` chains the new anchors** (exit 0, `VERDICT: all checks pass`, ~47 s):
   gate 268 → corpus csexp 149 = 149 (until the csexp baseline retires) → **corpus `.ssa`
   149 = 149** → a **seed-status report** (`FRESH`/`DRIFTED`, report-only by design — the
   load-bearing freshness oracles are `qbe-selfhost.sh`'s two fixed points, which compare two
   CURRENT products of the same tree rather than a frozen past artifact; a check that fails on
   legitimate source movement is a check that generates re-freeze rituals) → TestMain → Lean →
   the runTask recount.

### 9.2 The differential is gone — say so plainly

The strongest net this repository ever had was **two backends disagreeing on the same input**:
`qbe-check.sh`'s 219 byte-identity checks and `osier-bench.sh`'s 12 cross-checks ran the same
program on the ZINC VM (an emitted csexp bundle) and on a native binary (emitted `.ssa`), and
required identical output. That net caught the pre-fix float `0.0`, the argvPrimThunk arity
bug, the TCO/closure bugs, and pinned the depth guard. **After the retirement there is ONE
backend, so a same-input backend disagreement on an unpinned shape is invisible.** The
replacements above are a **regression net, not a differential**: goldens catch what is pinned,
the `.ssa` baseline catches emit drift, the fixed point catches whole-compiler divergence —
none of them can notice that the one backend computes something wrong in a way no fixture
pins. The eventual restoration is the planned **Lua backend**: lua-vs-native would be a true
differential again (two backends, two value representations, Lua's own GC), and nothing in
this chain precludes it — the golden/corpus machinery compares artifacts any correct backend
must produce.

`osier-bench.sh`'s 12 cross-checks get the same treatment as `qbe-check.sh`'s: per-program
golden outputs (`tools/bench/golden/*.expected`, 12 files frozen from the live differential's
agreeing pairs by that run's freeze mode, `OSIER_BENCH_FREEZE=1`, also deleted with the VM it
required; the VM rows themselves are gone, so every row is a native row now).
Proven to fire both ways: a perturbed golden mismatches exactly that program, and a native-only
runtime defect mismatches all 12.

Also lost, and not replaced (stated rather than hidden): the gate's `rawrun` row (a
hand-written csexp bundle no Elm source can produce — it cannot survive the format) and the
`depth` row's interpreter-cap assertion (its native counterpart, `natdepth`, already existed).

### 9.3 Architecture posture (the honest wording)

The gate's native execution is **architecture-bound**: the pipeline is elm+node (host-neutral)
→ QBE IL (target-neutral by construction) → vendored qbe (targets amd64/arm64/rv64) → cc (the
host's). So the chain is **structurally portable** across qbe's three targets, but every
number in this note was **measured on x86_64 Linux only**; the `qbe -t arm64`/`-t rv64` rows
prove the IL *compiles* for the other targets, not that it runs there. Two build lanes exist
and both are load-bearing: the elm+node fast lane (the gate's batch compile, TestMain, ~3 s)
and the native lane (execution, the corpus `.ssa`, the fixed point). The 200× compile-cost
regression of the self-hosted native compiler (~590 s/corpus vs node's 3 s) is exactly why the
fast lane is not retired.

### 9.4 Two incidental finds this work surfaced

- `tools/qbe/rt.zig` never wired `*stinput*`/`*stoutput*`/`*sterror*` (its comment claimed
  `initGlobals` did; `initGlobals` registers only the prim globals — `tools/elmvm.zig:107` did
  the wiring on the VM side). A native program reading stdin died with
  `prim read-byte failed: Halt`. The gate's `ioecho` native twin is the fixture that catches
  its absence; the fix wires the three streams exactly as elmvm does.
- The `.ssa` corpus freeze re-derived the old csexp baseline's discipline for free: a
  compile-error group's payload is byte-identical in both formats (`adtgaps`'s hash is the
  same in both baseline files), which is the err-payload pinning working as intended.

### 9.5 The deletion is now DONE — the tip's figures (P8, `osier-delete-zinc`, 2026-10-10)

*Appended after the fact. §9.1–9.4 above were written **before** any deletion, when the ZINC
interpreter and the csexp backend still existed and still passed; their "still exist and still
pass at this commit" caveat and their future tense are now history. This is what actually
happened and what the tip measures. The frozen-tag figures in §2 remain untouched and correct
**for the tag**.*

**What left the tree.** The ZINC interpreter package `vendor/zinc-vm` (and, separately, the
`.zig-cache` ghost directory it left behind); everything that linked it — `tools/elmvm.zig`,
`tools/vmbench.zig`, `tools/aot/` (all of it), `tools/elmc.sh`, `tools/bootstrap-compile.sh`,
`tools/selfhost-compile.sh`, `tools/selfhost-gate.sh`; the csexp backend
(`osier-compiler/src/Zinc/{Emit,Csexp}.elm`, `Mid/ToZinc.elm`, `Lower/{Module,Pattern}.elm`) and
the ZINC-only mid-tier passes (`Mid/{Arity,ConstFold,DeadGlobals,Inline,Shrink,Simplify}.elm`);
the MIDTIER=0-vs-1 differential and its measurement tooling (`tools/midtier-{diff,runtime}.sh`,
`tools/midtier-emit-stats.py`); the committed bootstrap seed
(`tools/bootstrap/selfhost.csexp` + provenance); and — the point of the whole exercise — the
**differential** itself. `vendor/osier-rt` is the runtime and stays.

**What the anchors became.**

| anchor | before P8 | at the tip |
| --- | --- | --- |
| fixture gate | `PASS=268 FAIL=0` (156 VM rows + 112 native twins) | **`PASS=154 FAIL=0`** — the 114 VM-exec rows are gone; `rawrun` (hand-csexp, no native twin) and `depth` (it asserted the *interpreter's* call cap; its native twin `natdepth` stays) went with them, and `ELM_GATE_NATIVE` (which selected the VM-only mode) with those |
| `qbe-check.sh` | 219-row VM/native differential | **221 PASS / 0 FAIL** — no row lost; the differential became 104 committed goldens + 2 cross-target IL-compile rows |
| corpus byte anchor | `osier-corpus-baseline.sha256` (csexp, 149) | **`osier-corpus-baseline.ssa.sha256`** (149), `BYTE-IDENTICAL 149 = 149`; the csexp manifest is deleted |
| self-host fixed point | csexp fixed point **and** `.ssa` fixed point | **the `.ssa` FIXED POINT only** — the csexp one died with the csexp output path it compared, and the script says so |
| seed status | `FRESH`/`DRIFTED` vs a committed seed | **`none — retired at P8 pending the Lua backend`**, report-only; the step no longer calls the deleted `tools/selfhost-compile.sh` |
| `TestMain` | `All 114 assertions passed.` | **`All 95 assertions passed.`** — the 19 lost assertions were all ZINC unit tests (the `Csexp` atom/utf8 helpers, `Emit.addressMap`/`flatten`, the nine `Emit.fuse` cases, jump-retargeting); the 3 `utf8ByteLength` cases moved to `Char.Extra` and survive |
| `zig build gate` | gc suite + VM suite | **gc suite only** (Debug + ReleaseSafe + ReleaseFast); the VM suite lived in the deleted package |

**The honest cost, restated for the tip.** §9.2's loss stands and is now unmitigated by any VM:
there is ONE backend, so a backend disagreement on an unpinned shape is invisible. The
replacements are a regression net, not a differential. The restoration path is unchanged and
is the reason the seed is *retired* rather than *replaced*: a **Lua backend** would be a second
backend again (two value representations, Lua's own GC) and would become the next committed
seed. Nothing here precludes it.

**Verified at the tip** (each read from the command's own output, exit code included, on
x86_64 Linux): `zig build` 0 · `zig build gate` 0 · `zig build test` 0 ·
`run-elm-gate.sh` exit 0, `PASS=154 FAIL=0` · `qbe-check.sh` exit 0, 221 PASS / 0 FAIL ·
`qbe-selfhost.sh` exit 0, the `.ssa` FIXED POINT byte-identical · `osier-numbers.sh` exit 0,
`VERDICT: all checks pass`, corpus `.ssa` byte-identical 149 = 149.

The goldens those runs compare against can be re-derived again — from the one backend that is
left. What that makes them, and what it does not, is §9.6.

### 9.6 What a golden means now — and what it costs to keep one

*Appended 2026-10-11, with the freeze path restored. §9.1 item 3 and §9.2 above describe the
goldens as they were **created**; this says what they are now.*

The 104 goldens in `tools/qbe/golden/` and the 12 in `tools/bench/golden/` were harvested while
the differential was still alive: each file was written only where the VM and the native binary
agreed byte-for-byte. That was the only moment at which a golden was verified by something other
than itself. The freeze mode that did it (`QBE_CHECK_FREEZE=1`, `OSIER_BENCH_FREEZE=1`) required
the interpreter and died with it, so afterwards no route existed to re-derive a golden at all —
a missing golden was a hard FAIL. The 116 committed files were therefore frozen evidence that no
*deliberate* behaviour change could legally be recorded against.

**What a golden is, now.** Both runners have their freeze path back, and it takes the only engine
left:

```sh
tools/qbe/qbe-check.sh --freeze[=DIR]     # default DIR: tools/qbe/golden
tools/osier-bench.sh   --freeze[=DIR]     # default DIR: tools/bench/golden
```

Freeze mode writes each golden from **the current native pipeline's own output**. Nothing
verifies the value written — there is no second implementation to agree with it — so what a
golden now pins is exactly one thing: **the output did not change**, for the shapes that were
pinned on 2026-10-10. That is a legitimate regression anchor: a lowering, emitter or runtime
regression that moves a pinned shape still fails loudly, and the GC-churn reruns, the structural
root-store check and the A/B counters fire independently of the golden. It is **not evidence that
the output is right**, and it is not a substitute for the differential §9.2 records as lost. A
golden must not be read as agreement between two engines; there is one engine.

**The maintenance consequence.** A golden you cannot re-derive is a liability the moment
behaviour deliberately changes — the alternatives were to hand-edit committed files, or to leave
the suite red. `--freeze` restores the named, reviewable route (a commit that says what moved and
why, the `8da6fd7` discipline), but note what freezing destroys: re-freezing **is** discarding the
only thing the golden was holding. Nothing else in this chain notices that an unpinned shape
changed, so a freeze should be per-shape and justified, never a bulk "make it green". Both
runners say this in the freeze run itself — the qbe runner on stderr as it starts, the bench
runner in its summary — so the record of a freeze carries its own caveat. Freeze into a scratch
directory (`--freeze=DIR`) to diff a candidate set against the committed one before touching it;
that is how the restored path was proven, and `diff -rq` of the committed goldens against a
freshly frozen copy is empty.

Also unchanged and worth repeating: the **corpus** `.ssa` baseline is a different instrument.
`tools/osier-corpus-ssa.sh --freeze` regenerates from the compiler's own output and never needed
a VM, so it always had a live re-derivation route — and it is still not independent evidence
either, for the same single-backend reason.

### 9.7 The bootstrap seed is a release-time artifact (2026-11-24)

*Appended after the fact. §2's `seed status:` line and §9.5's table row were written while the
seed was still committed; this is what changed.*

`tools/bootstrap/compiler.ssa` and its `.abi` marker are **not tracked any more**. The owner's
question was the reason: *"why are we keeping frozen baselines and seeds for a compiler which is
actively in flux?"* The seed was doing four jobs, and only one of them needs git:

| job | what replaced it |
| --- | --- |
| a change detector ("did the emit move?") | the **corpus `.ssa` baseline** (`tools/osier-corpus-baseline.ssa.sha256`), which stays committed; a move forces an accounted re-freeze that folds into the unit's own commit |
| the bootstrap property | `tools/qbe-bootstrap.sh --verify`, now **self-contained**: emit₁ (node lane) → build `elmc` from emit₁ → emit₂ (`elmc` compiling the same sources) → byte-compare. No seed is read |
| the always-on invariant ("the emit succeeds and the ABI marker is sane") | `--verify`'s first two lines, printed **before** the compare, so a red there is distinguishable from a fixpoint red |
| a known-good compiler for a fresh checkout / this artifact | **release time**: a human commits the seed deliberately at the paper freeze |

`--verify` prints exactly three lines and exits 0 iff the first and the third are green (0 = the
fixed point holds, the semantic the other gates depend on):

```
emit: OK <bytes> | emit: FAIL <the compiler's words>
abi: sane <detail> | abi: DRIFTED <detail>
fixpoint: EXACT <bytes> | fixpoint: DIFFERS <n1 vs n2 B> <first divergence>
```

The release step, in full, is in `tools/qbe-bootstrap.sh`'s header and in
`tools/bootstrap/PROVENANCE.md`: `--freeze`, then `--verify` green, then
`git add -f tools/bootstrap/compiler.ssa tools/bootstrap/compiler.ssa.abi` (both paths are in
`.gitignore`, so the `-f` is the deliberate act). A release must carry a seed whose `--verify` is
EXACT — a committed seed that is not a fixed point of its own tree ships a wrong answer.

The cost, stated: a fresh checkout can no longer build a compiler **without node and elm**, because
that was the seed's whole value and a checkout now has none. The two ways back are `--freeze` (needs
node) or the release artifact. `--verify` is the instrument that makes the release-time seed
checkable rather than trusted, and it is the one that was never run before this change.
