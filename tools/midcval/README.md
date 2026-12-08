# midcval — the frame-contract validator, and the harness that runs it

`midcval` is a **decidable checker over the EMITTED QBE IL** (the `.ssa` text a
corpus group compiles to), written in Lean. It reports violations of the GC and
frame contracts that the mid-c typechecker cannot see, because those contracts
are properties of the *emitted frame*, not of the source: the typechecker says
"this value is a `Val`", the validator says "this `Val` was still reachable from
a slot the collector will scan when the call happened". Its soundness theorems
are proven **once**, in a Lean file that never runs; nothing is proven per run,
nothing is searched for, and the exit code is a decision, not a proof search. It
is **not** a typechecker (J1–J16 stay in `osier-compiler/src`, which the
validator never reads) and it is **not** a proof of the compiler (a GC-safe
miscompile passes — that stays with the differential gates).

`run-corpus.sh` is the other half: it emits the whole corpus into a kept
directory, pins the emit against the frozen baseline, runs the validator over
every **IL** artifact (the gate's compile_error rows are not IL — see below)
**and** over the 68 MB bootstrap seed, and prints the table an operator reads.
Every count it prints is counted from the run it just did; the numbers quoted
in this file are dated measurements, and the script is the authority.

**The seed is UNTRACKED** (`tools/bootstrap/compiler.ssa` is gitignored and has
been absent from a fresh tree since `065d34b`), so a run in a fresh worktree has
no seed to measure. That is not a corpus verdict: the seed step **skips with a
notice** and the exit code stays the corpus's own —

    SEED: tools/bootstrap/compiler.ssa absent (untracked since 065d34b) — skipped; --freeze locally to measure a seed

`--require-seed` makes the absence a harness failure (exit 2) for a run that
must have it. Every seed number on record was measured on the last **tracked**
seed; re-freeze one locally (never in this unit — `--freeze` is 58 minutes) to
measure a seed again.

## Status

    Harness:   PROVEN (stub)   — the proofs in "How this was proven" below
    Validator: <pending the Lean unit>

The validator's own unit updates the second line after it lands; this file does
not claim it early.

## The invariants

Each row is decidable on the `.ssa` text alone. Paths are repo-relative;
`Lower.elm` is `osier-compiler/src/Mid/Qbe/Lower.elm`, `runtime.mid` is
`osier-compiler/runtime.mid`.

| id | invariant | contract it encodes |
| --- | --- | --- |
| **R1** | **ROOTED** — at every safepoint of a framed defun, every VAL-origin temp live AFTER the call was stored into a slot `%s<k>` with `k <` the live constant stored before the call, and every post-call use is a `loadl` from such a slot, never the pre-call `%t`. R1a reports a heap-derived temp the program ever READS AS A POINTER (a `load`/`store`/`blit` address, an `l`/`env` argument, an indirect call target, a `storel`/`stored`, a `ret`, a tag idiom such as `and x, 7`, `or x, 1` or `sub x, 1`, and any op outside the integer vocabulary — deny by default, among others); a name whose uses are only integer uses, and which no FOLLOWED WORD-class (`=l`) bin op derives, refines away (the use-shape pass). | `runtime.mid:449-454`, `docs/qbe-backend.md:137-150`, `Lower.elm:7151` |
| **R2** | **SCAN-SAFE** — every slot `k < live` at a safepoint holds a VAL-origin or the constant `0`, never WORD/RAWPTR. | `Lower.elm:15580-15585`, `docs/qbe-backend.md:165` |
| **R3** | **FRAME-FREE SOUND** — a defun with no frame prologue reaches no safepoint under the validator's OWN call-graph fixpoint (roots = the `Rt.alloc*` seats + externs + every indirect/unknown target, **deny by default**) AND passes no frame-derived address to a call. | P5, `Lower.elm:205-215`; `PLeaf/PAlloc` `Lower.elm:490-506`; deny-by-default `Lower.elm:149` |
| **R4** | **NO INTERFERENCE** — no two VALs with overlapping may-live ranges share a slot; an OBSERVED slot address pins its suffix. | **unit 2, not checked by v1** (the FM-2 oracle) |
| **R5** | **FRAME GEOMETRY** — every `%s<k>` / `%s<k>_j` referenced has `k+j < (alloc8 size − 24)/8`; `live ≤ nslots` at every bump; `%lp = %f−24` exactly. | `Lower.elm:15700` (`nativeFrameHdrBytes`), `runtime.mid:7319-7321` |
| **R6** | **ENTER/LEAVE BALANCE** — every path from the LINK store to `ret`/`tcall`/`hlt` passes the UNLINK; the watermark truncation exists iff the defun calls a rootPush caller. | `Lower.elm:15590-15600`, `Lower.elm:220` |
| **R7** | **SAFEPOINT DIFFERENTIAL** — defuns the compiler framed that the validator's fixpoint says cannot collect (a perf finding), and the converse (an R3 violation). **A WARNING in v1, not a violation.** | `Lower.elm:3823` (`Liveness.frameFree`) |

## The trust base

Stated once, so nobody has to guess what is assumed:

- **The input is the `.ssa` text** and nothing else. It is deterministic
  (`docs/qbe-backend.md:645`) and frozen in
  `tools/osier-corpus-baseline.ssa.sha256` — one entry per artifact; the script
  counts them (`n_base`) and prints `BASELINE: N of N match`, so the number
  moves with the corpus and is never restated here — the tree's file is the
  count (196 lines at W500, MEASURED `wc -l`: one per artifact, against the
  gate's 228 REGISTRATIONS; counting registrations is not counting artifacts).
- **The frame ABI constants are axioms**: a 24-byte header (`live` in slot 0),
  slots at `%f`, `%lp = %f−24`, `live = 0` at enter, the link stored **last**,
  the `storel N, %lp` bump before a safepoint. An `.ssa` whose prologue does not
  match that shape is **REFUSED** (exit 2), never accepted vacuously.
- **`tools/midcval/abi-probe.sh` is the tripwire** for ABI drift. Run it FIRST
  after any change to `Lower.elm`'s frame shape; if it goes red, re-read the
  emit before believing any validator output.
- **The safepoint derivation is the validator's OWN** and denies by default: an
  unknown call target is a safepoint, an unknown `l` is a VAL. It never reads
  the compiler's own tables (`noCollect`, `allocating`, the live counts,
  `Liveness.frameFree`) — it recomputes them, and a disagreement is a finding.
- The baseline oracle is **Lean-free**: `sha256sum` of every emitted `.ssa`
  against the frozen file. A mismatch means the emit loop or the compiler moved,
  which is a HARNESS failure (exit 2), not a validator finding. **A validator
  run never needs the frozen oracle**: the validator reads a CURRENT emit, and
  the oracle exists for the compiler's own regression, so `--no-baseline` skips
  the comparison (the run's `current.sha256` is still written, as the record of
  what was checked) and prints `BASELINE: skipped (--no-baseline)` instead of a
  count. A stale oracle is a compiler fact, never a reason to refuse a validator
  run.

**The integer use-shape rule (unit 7).** R1a and R3 ask "may this word be, or be
derived from, a tagged heap pointer" (`Origin.Fact.heap`), and a name whose
DEFINITION SITES disagree — the emit's three-way unbox, `extsw` | `loadl` of a
payload cell | `sar` — carries that bit on the strength of the `loadl` arm alone.
The validator therefore adopts the program's view of such a word **as an
integer** when every use of it is integer arithmetic, and clears `heap` on its
sites (`Origin.lean` §5, run after the fixpoint converges, before `Masks.ofCtx`).
It never adopts the program's view of a word **as an address**: an untagged
interior pointer into a moving heap object held across a collecting call is the
byte-cursor hazard, so an address use — or a name an address is DERIVED from:
a TEMP operand of a bin op whose result the program then reads as a value or an
address (`add %t8, 8`, then a `loadl`; and the IL's copy, `or %v, 0`, or
`or %v, %z` where `%z` is a temp that is 0 at run time, or `mul %v, %u` with
`%u` = 1) — blocks the refinement even when the name has integer uses too. The
derivation edge is recorded for a bin op's TEMP operands (both, when both are
temps) and for an identity constant's copied operand — the non-`add`/`sub` arms
only for a WORD-class (`=l`) destination, since a `=d` (float64) or `=w`
(32-bit) result is not a pointer and nothing pointer-shaped is derived through
it (a DIRECT use of that result — `stored %t16`, a `ret`, an `l` argument —
still blocks the result, and `add`/`sub` stay unscoped for every class) — and it
is the RESULT's use that decides, so a copy is not a place the backward closure
may stop. A NON-identity constant operand (`div %t74, 1048576`) records no edge:
that result is a scale the pass already reads as an integer use. Nor does it
adopt a tagged-word use: a mask that
clears high bits (`and x, 7`, `and x, -8`), the re-tag `or x, 1`, the untag
`sub x, 1`, an `l`-class call argument, an `env` argument, an indirect call
target, `ret` or a `storel` of the word all keep the row. The mask list is not
exhaustive of `and`: the two FULL-WIDTH masks `and x, -1` and
`and x, 4294967295` are zero/sign extensions, hence integer uses — what blocks
there is the copy they make, not the mask; and the 32-bit one is a truncation
of an `l`, so reading it as an integer is conservative exactly where it can
matter (a pointer that fits in 32 bits). **In one line, R1a now means "no
heap-derived temp that is ever READ AS A POINTER is live across a collecting
call"**: a word the program only compares, branches on, passes as `w`, stores
narrowly or copies and never follows is not reported.
The pass only ever NARROWS (`Soundness.refine_narrows`,
proved), so it cannot invent a row; the step from "the text only treats it as an
integer" to "it is not a pointer" is the typechecker's guarantee and is recorded
as an ASSUMPTION, not a theorem (`Soundness.lean` (b''')). Each arm is pinned by
a fixture: `use-shape-unbox.ssa` (all uses integer → the row goes),
`use-shape-tag.ssa` (one `and %t8, 7` → it stays), `use-shape-arg.ssa` (one
`l %t8` argument → it stays), `use-shape-addr.ssa` (a base address, plus a dead
integer use → it stays), `use-shape-ident.ssa` (a pointer copied through
`or %v, 0` and then dereferenced → it stays), `use-shape-ident-int.ssa` (the
emit's three-way unbox JOIN — `extsw` | `loadl` | `sar` — copied through
`and %t8, -1` and then used only in arithmetic → the row goes, no over-block),
`n2-ortemp.ssa` and `n2-multemp.ssa` (the same copy spelled with a TEMP that is
0 or 1 at run time, `or %v, %z` / `mul %v, %u`, then a `loadl` after a
collecting call: both were HOLES before unit 8 and both report the row now),
`float-div-edge.ssa` (a `=d` temp-on-temp `div` whose float result is `stored`:
the store used to come back through the result and block the operand, so the
operand carried a row it must not — no row now), `float-add-edge.ssa` (the same
bin spelled `add`: the edge is unscoped, so the row stays on both binaries) and
`word-div-edge.ssa` (the same `div` with a `=l` destination: a word-class edge,
so the row stays on both binaries).
The fixture set is **62 files** under
`tools/midcval/fixtures/` (MEASURED `ls | wc -l`; this line said 53 while the
directory already held 60 — a stale count is the one thing this README keeps
producing, so it is measured, not recalled), 42 of them from units 1–6 and
byte-identical across these changes, 18 from units 7–11 + the slot-layout unit
(the REMAINDER, 62 − 42 − 2 — this said 11, the number it was when the headline
still said 53 — and `r5-width-clean.ssa` is the slot-layout unit's),
`escape-ghost-middefun`
(w497) and `escape-ghost-middefun-slot` (W500) the last two. The derivation edge is scoped to the shapes that are genuinely a
copy or a derivation through temps (unit 8): `add`/`sub` record both operands
whatever their shapes; every other op records both operands when BOTH are
temps, plus the copied operand of an identity constant — for a WORD-class (`=l`)
destination only (unit 9): a `=d` (float64) or `=w` (32-bit) result is not a
pointer, so nothing pointer-shaped is derived through it, while a DIRECT use of
that result still blocks the result. The identity-constant
class costs nothing: those shapes number 27 (BigLitRepro) / 28 (the full emit),
10 of each with a `loadl`-origin operand, and none of their results is followed
by a value or an address use. The temp-on-temp class added 2 full-emit rows and
no BigLitRepro row (R1a stayed 989, row-for-row identical); unit 9 removed the
2 again: both were `q_Rt_x2elogBase` %t7 rows reached through `%t16 =d div %t7,
%t15`, a float `div` whose `=d` result the pass used to read like any other
`div` because `.bin` ignored the destination class. The class scoping is
MEASURED cost 0 on both oracles — BigLitRepro R1a 989 and the full emit 1019,
row-for-row, R2/R3 identical on each, and no `=w` row moves on either — and the
baseline's 8 rows on `=d` temps stay: each is a DIRECT use (`stored %t7, ...`)
of a float call result, which this rule does not touch. Recording
EVERY temp operand of every bin op is the safe direction (a wider edge can only
block a refinement, never grant one) but it also blocks a scaled word on its
CONSTANT scale — the rows on `q_Rt_x2egcAlloc` %t74 (`div %t74, 1048576`) and
`q_Rt_x2eintGrow` %t6, which this rule does not add — words the program never
follows as pointers, which is why the rule is the narrow one.

## The wording guard

Stated here so no later sentence can drift:

> The validator checks the frame contract on the emitted text. It proves nothing
> about the collector until the GC-model unit lands; it does not check that the
> lowering is semantically faithful (a GC-safe miscompile passes — that is the
> differential gate's job); it never reads mid-c source.

## How to run

    cd lean && lake build                      # builds lake exe midcval
    tools/midcval/abi-probe.sh                 # the ABI tripwire: run it first
    tools/midcval/fixture-check.sh             # the 62 hand-written pins (< 5 s)
    tools/midcval/run-corpus.sh                # emit + baseline + validate + table

The first two lines land with the Lean unit (`lean/Midcval/`, and the probe
script) and must be in place **before the first real run**; on a tree without
them, run `run-corpus.sh` with `MIDCVAL_BIN=<a built midcval>` or not at all —
the script refuses with `no validator` rather than inventing a result.

The harness itself can be run **from any directory**: it resolves its own repo
root from `$0` and `cd`s there for the language gate, whose cwd guard
(`tests/elm-fixtures/run-elm-gate.sh:115`) is unconditional. The gate's refusal
message is shown, not discarded.

Env vars:

| var | default | meaning |
| --- | --- | --- |
| `OSIER_ROOT` | this repo's root | the checkout holding `osier-compiler/compiler.js` + `run.js` and the seed. **A fresh worktree has no `compiler.js` (it is gitignored), so set `OSIER_ROOT=/workspace`** until the main checkout is the one you are in. The compiler under `OSIER_ROOT` is the one the frozen baseline was emitted from, so the artifacts hash-match it. |
| `MIDCVAL_BIN` | `<repo>/lean/.lake/build/bin/midcval`, else `lake env lean --run Midcval/Main.lean` (run from `lean/`) | the validator. The binary is preferred: the interpreter fallback re-elaborates the library on EVERY invocation. |
| `MIDCVAL_KEEP_DIR` | `/tmp/midcval-corpus` | where the artifacts, logs and the report are kept (unlike `tools/osier-corpus-ssa.sh`, which `rm -rf`s its work dir). |
| `OSIER_CORPUS_J` | `8` | parallel emitters. |

Flags: `--emit-only` (emit + baseline, no validator), `--validate-only` (reuse
the kept dir; nothing is emitted), `--no-seed` (skip the 68 MB seed),
`--require-seed` (a seed that is not in this tree is exit 2, not a skip),
`--no-baseline` (skip the frozen-oracle comparison — see "The trust base"),
`--help`.

Exit codes:

| code | meaning |
| --- | --- |
| **0** | every artifact PASS (and the seed PASS, unless `--no-seed`) |
| **1** | at least one violation |
| **2** | **HARNESS** failure: missing tool, baseline mismatch (only without `--no-baseline`), an artifact REFUSED by the validator, a malformed validator report, no validator at all, or `--require-seed` with the seed absent. Never a corpus verdict — and an ABSENT seed is a skip, not a failure (see above). |

**Not every artifact is IL.** The gate registers compile_error rows, and those
groups emit the compiler's `err ...` payload — which the frozen baseline pins
exactly as it pins a `.ssa` (**MEASURED: 45 of this branch's 196**; the
registration count moves that split, so read the live `NON-IL` count the run
prints). They have no frame to check, so they are tallied **NON-IL** and
never handed to the validator: a validator that REFUSED them (exit 2, its
fail-closed rule) would turn every corpus run into a harness failure instead of
a measurement. The invariant table therefore covers the IL artifacts (151 of
196 here) plus the seed.

Where things land: `<KEEP_DIR>/ssa/*.ssa` (the artifacts), `<KEEP_DIR>/logs/`
(per-group emit logs + per-artifact validator captures), `<KEEP_DIR>/plan.tsv`
(the deduped plan), `<KEEP_DIR>/current.sha256` (the hashes the oracle compared),
and `<KEEP_DIR>/midcval-report.txt` (the full per-violation report).

## The validator's report contract (what the harness parses)

The two halves are written in parallel, so the shape is stated on both sides:

    R1 <defun> <block> <instr> <temp-or-slot> <live>     # one line per violation
    R1 <count>                                          # one summary line per invariant
    PASS | FAIL <n> | REFUSED <reason>                  # the last line

The exit code must agree with that last line (0/1/2). A validator whose exit
code and last line disagree is **malformed** = harness failure, not a
corpus-wide FAIL — that is what makes a broken binary (e.g. `/bin/false`, which
exits 1 with no output) exit 2 instead of being read as a corpus-wide FAIL.

**`FAIL <n>` must equal the sum of the per-invariant counts** the harness read
from the same report. A disagreement is **malformed** (exit 2), and that is the
tripwire: a report shape the parser does not recognise can no longer zero the
table and still look like a measurement.

The summary line wins over counting violation lines when both are present;
without it the violation lines are counted. Classification, field by field —
a first field that is not `R<digits>…` is not part of the contract at all
(timing lines, defun names, indented warning text) and is ignored:

| first field | second field | read as |
| --- | --- | --- |
| `R<k>`, exactly two fields | numeric | **summary** for `R<k>` |
| `R<k>`, `k ≠ 7` | not numeric | **violation** of `R<k>` |
| `R<k><letter>`, `k ≠ 7` (`R1a`, `R1b`) | not numeric | **violation** of `R<k>` — a sub-id is a detail, not a different invariant |
| `R7…` (bare `R7`, `R7 <n> warning(s)`, `R7w`) | numeric | the **warning** count |
| `R7 <defun> …` | not numeric | a **violation** of R7, like any other violation line |
| anything else | — | neither: ignored, never counted as a violation |

Two shapes exist in the wild and both are read correctly: **unit 1** prints one
combined `R1a 1001  R1b 106  R2 2226  R3 97  R5 0` line plus an unconditional
`R7 <n> warning(s)` line (the first is "neither" — the counts come from its
`R1a`/`R1b`/`R2`/`R3` violation lines; the second is the warning count), and
**unit 2** prints one two-field `R<k> <count>` summary per invariant, renders
R1a/R1b violations under the tag `R1` with the sub-id in the message, and
carries its warning count on `R7w` inside its combined counts line, which is
scanned for that pair wherever it appears. Measured on the same artifact
(`fib.ssa`): unit 1 `R1 1107 R2 2226 R3 97` with `FAIL 3430`; unit 2
`R1 1107 R2 0 R3 130` with `FAIL 1237` — both agree with their own total.

**`R7` is a WARNING, not a violation.** Any `R7` line whose second field is a
number — unit 1's unconditional `R7 <n> warning(s)`, unit 2's `R7w <n>` — is
tallied into a `warn` row and **never enters the exit code**; that is why a
clean artifact cannot exit 1 over its own warning summary. An `R7 <defun> …`
line is still an ordinary violation line.

Violation lines naming an invariant outside R1/R2/R3/R5/R6/R7 are counted in an
`R?` row rather than dropped silently; a line whose first field is not
`R<digits>` at all is outside the contract and is not counted.

## Known findings to expect on the first real run

**THE FROZEN SET, MEASURED 2026-12-08 (this unit) by summing
`tools/midcval/gate-baseline.tsv` on main @ `6f37062` — the CLOSURE-FOLD ARC's
emit, which is the current one:** `midcval` reports **310,722 rows over 154 of
199 artifacts** (R1 155,212 / R2 143,330 / R3 12,180 / R5 0 / R6 0; the other
45 artifacts are `err` payloads, not IL), all 154 verdicts `FAIL` and none
`REFUSED`. Every class and its verdict below is the triage of that set; the
history, so an older run can be placed: 256,800 rows over 151 of 196 artifacts
at `77e5312` (2026-12-01, unit `handoff-midcval-sweepfix`, F12's frame-free
seats included), 267,218 rows at `e41669c` before F12 moved the emit.

| class (mechanism) | verdict |
| --- | --- |
| R2 at a call handed a frame-slot ADDRESS (an out-parameter) | **STALE CHECK, FIXED** — `Flow.escapeSlots` erased the slot to TOP, so every later safepoint in the defun reported it. A `q_*` callee THE ARTIFACT DEFINES writes under the emit's own slot discipline (a VAL or 0), so the slot's fact is `Fact.valueCell`; an extern, an INDIRECT callee, or an UNDEFINED `q_*` (W500: `Ctx.defined`, the R2 twin of R3's `escapesToUnchecked`) still keeps TOP (deny by default) — that last one is pinned by `fixtures/escape-ghost-middefun-slot.ssa`, which was PASS on the pre-fix binary. 1,470 of the 2,110 R2 rows on a w64 Vecfill emit. |
| R1a on an unboxed word handed to `Rt.boxInt`/`Rt.boxFloat` | **STALE CHECK, FIXED** — the boxers' `l` parameter is the RAW number they box (`Abi.isAllocSeat` names them as allocation seats), so `Origin.callInfo` reads it as an integer use, not a Value use. 490 rows on that emit. |
| R1a on the three-way UNBOX join (`extsw`/`loadl`-of-a-cell/`sar`, then `add x, y` then `shl x, 3`) | **STALE CHECK, FIXED** — the use-shape pass's integer closure had no anchor when both operands of a sum are each other's only candidate; the arithmetic arms now propagate integer-ness BACKWARD along `add`/`sub` edges (`UseInfo.arithEdges`). 498 rows on that emit. |
| R1a on a `%t`/`%a` held in a register across a collecting call inside a runtime seat (`Rt.applyGo`, `Rt.execGo`, `Rt.gcScavenge`, …) | **KNOWN IMPRECISION, NOT FIXED** — the plan's D4/Q1 class (§8 Q1): the value or its derivation is a `q_*` word the origin table cannot resolve; the row ranks, it does not convict. |
| R2 on a slot written by a `blit` out of a temp, or by a store of a `Rt.alloc*` address (`bin(…,allocRaw…)`) | **KNOWN GAP, NOT FIXED** — the value is a computed word the tag analysis cannot narrow; whether it is a Value is a question the emit's own tag discipline answers, which the validator does not model. |
| R3 `frame-free defun passes a frame-derived address` | **NARROWED TO THE TRUST BOUNDARY, 0 ROWS ON THE CORPUS** (`handoff-midcval-sweepfix`): the rule now fires only when the address goes to code this artifact does NOT define (`Safepoints.escapesToUnchecked`: an extern, `rt_call*`, or an indirect call). A `q_*` callee is a defun the artifact itself checks, and the model already assumes its write through a caller slot is a VAL or 0 (`Flow.escapeSlots`). MEASURED: 13,593 corpus rows, every one a `q_*` target (`Rt.collect` 1,812 / `Rt.gcAlloc` 1,359 / `Rt.gcVerify` 1,057 / the six lean seats 453 each) — the rule was reporting the emit's out-parameter ABI, and the F12 seats that moved 24 of them per artifact left R2 flat. Pinned by `fixtures/escape-extern-framefree.ssa` and `fixtures/escape-indirect-framefree.ssa`. |
| R3 `unscanned defun keeps a val temp live across a collecting call` | **PRE-EXISTING FINDING, NOT A REGRESSION** — ledger #350's real half (the `PAlloc`/lean-seat class in `Lower.elm`): 10,117 corpus rows, open in the emitter and not this validator's to fix. |
| R2 on an escape through an address the text cannot place (`add %sK, %temp`, or a slot address stored to memory and reloaded) | **FAIL-CLOSED ARM ADDED** (`handoff-midcval-sweepfix`, the review's F3): `Flow.argUnplaced`/`topSlots` makes the whole slot domain TOP for a call argument `Cfg.unresolvedAddrTemps` could not place, and — in a defun that leaked a slot address to a non-slot destination (`Cfg.addrLeakOf`) — for every store/blit/call argument the text cannot resolve. 0 rows on the corpus (MEASURED: 0 such sites over the 196 artifacts); pinned by `fixtures/escape-computed-offset.ssa` and `fixtures/escape-by-store.ssa`. |
| R5 | **0 ROWS AT BOTH WIDTHS ON A FIXED EMIT** (`checkR5` bounds the ACCESS WIDTH: `k*stride + j + width <= nslots*stride`) — the rule's first catch was REAL and is now FIXED in the emitter: the w32 `alloc8 16` + `%s3 = add %f, 12` + `storel`/`loadl` geometry of `Rt.gcScanValueArray`/`Rt.gcScavValueArray`/`Rt.argvLowCopy` (9 rows over 3 defuns on the w32 `vecfill` emit) wrote 8-byte `l`-class words into 4-byte slots. THE CAUSE was the result-cell reservation (`Lower.elm`'s `floatRetSlot`/`wordRetSlot` held a MACHINE word in ONE `valSizeBytes` slot), and the fix reserves the second slot at allocation time (`wideRetCellFor`/`freshRetSlot`, w32 only) so the access stays inside the block and the high half is storage no temp is given. Pinned BOTH ways: `fixtures/r5-width-overrun.ssa` still FAILs R5 2 (the rule must keep reporting the bad geometry) and `fixtures/r5-width-clean.ssa` PASSes R5 0 (the geometry the emitter now produces). |
| R6 | **0 rows on the corpus at BOTH word widths** — the enter/leave balance holds on the 4-byte arm too. |

**The projection that FOLLOWS is kept as written** (it is what the harness unit
predicted before the validator existed, and the delta is itself a measurement):

- **R5 flags roughly 165 derived addresses past the last slot on the seed.**
  Measured earlier by another worker (`handoff-fm2-coalesce-result` obs 7) and
  expected here as the first real finding: triage it, do not assume it.
- **R1 may over-report rawAbi word results live across a safepoint.** v1's value
  origin is conservative (an `l` is a VAL unless proven otherwise), which is
  sound but imprecise there; whether to buy an ABI sidecar is the owner's call
  (Q1), taken after the count is measured.
- A run that reports **NOTHING** on a seed with known quirks is the thing to
  distrust, not the thing to celebrate.

## The word width (VAL-REMOVAL U1c) and the gate phase

The validator is **width-parameterized**. `Abi.Layout` carries the two numbers
that move — `width` (32|64) and `slotStride` (4|8) — and every slot rule reads
them: the slot-address map (`add %f, stride*k`), the whole-word store/load ops
(`storel`/`loadl` at 8, `storew`/`loadw` at 4), the overlap arithmetic of a
partial store, the slot count inside `alloc8`, and the Value-cell stride. The
HEADER does not move: 24 bytes, `%lp = %f - 24`, `%fg = add $rt_glob, 8`,
`%fwm = add $rt_glob, 40` are the same at both widths (MEASURED on both emits —
the 32-byte-header instrument the U1c-2b probe carried is NOT in the shipping
emit).

**The width is SNIFFED, never passed.** The emit declares it in its own prologue
(`type :val = align 8 { l }` = word 64, `{ w }` = word 32, and the five-field
aggregate = the val arm, REFUSED as a pooled frame); `Midcval/Main.lean`'s
`sniffLayout` reads that line, cross-checks it against the store op the text
actually uses, and refuses a `--width` flag that disagrees with the text. A
caller cannot pass the wrong width, and a 4-byte slot store in a file that claims
`{ l }` is a REFUSAL rather than a silently wrong verdict.

`tools/midcval/gate-sweep.sh` is the gate's phase (`run-elm-gate.sh`'s PHASE
2.9, between PHASE 2.5 and PHASE 3): every artifact of a fixture gate run,
judged against `tools/midcval/gate-baseline.tsv` (per-artifact per-invariant
counts, frozen exactly like the corpus baseline and re-frozen by the unit that
moves the emit), **plus every hand-written fixture against the `# expect:` line
in its own header** (`tools/midcval/fixture-check.sh`). An artifact whose count
RISES, an artifact the baseline does not name, a REFUSED file, a validator whose
exit code disagrees with its last line, or a fixture off its pin FAILS the
phase; a count that FALLS is what the analysis units are for and needs no
baseline edit. **A VERDICT THAT DIFFERS FROM THE BASELINE ALSO FAILS** — the
header claimed that from the start and the code did not do it until W500 (it
refused only `REFUSED`; MEASURED: a row claiming PASS for an artifact the
validator FAILs exited 0). The direction that matters is baseline FAIL → now
PASS, the stale-freeze shape a count comparison cannot see, and the rule is
**self-probed on every run** (the first IL artifact against a one-row baseline
claiming the opposite verdict; `GATE_SWEEP_NO_PROBE=1` is the recursion guard),
because a rule no clean run can exercise is a rule that is asserted or
forgotten.

**THE PHASE IS A HUNK, AND IT HAS BEEN LOST ONCE.**  It was added by `4ac8dd9`,
deleted by a later WHOLE-FILE take of `run-elm-gate.sh` (`d3be8ad`), and
re-landed as hunks by `handoff-midcval-sweepfix` — the ledger-#1023 class. The
falsifier is one command: `rg -n 'midcval-sweep' tests/elm-fixtures/run-elm-gate.sh`
must name the phase.

**THE FREEZE DOOR ASKS THE VALIDATOR TOO** (the recurrence `w754` named, after
`1019daa` staled this baseline silently). The phase runs only inside the gate,
so a landing that re-froze the corpus (`tools/osier-corpus-ssa.sh --freeze`,
or `--update` through the runner) and did not run the gate moved
`gate-baseline.tsv` with nobody noticing. That door now runs a CANARY before it
writes a baseline: one artifact (`dictbasic`) emitted the way the gate emits its
own (a one-group `run.js --batch`, byte-identical to the script's per-group
shape — MEASURED) and swept against this file through `gate-sweep.sh`. It is
SILENT on agreement; a disagreement REFUSES the freeze (`--allow-midcval-stale`
downgrades it to a warning), and a canary that cannot run (no Lean binary) says
so loudly rather than passing.

**THE BASELINE IS FROZEN FROM THE GATE'S OWN ARTIFACT SET, NOT `run-corpus.sh`'s
PLAN.**  Those are different accumulations of the same groups (a directory glob
double-counts the multiply-registered groups), and a baseline frozen from the
wrong one fails the phase on the FIRST run — MEASURED here: 228 registered
outputs / 196 distinct names, and the `run-corpus.sh` plan's `affinev` differed
R2 734 vs 730. The plan's dedupe was ALSO a no-op until W500 (`awk` without
`-F'|'`, so the whole line was the key: 227 plan lines over 196 names, and the
multiply-registered `affinev`/`defuncv`/`affince` artifacts were whichever
writer finished last under `-P` — MEASURED: 193 of 196 against the corpus
sha256 on one run, 196 of 196 on the next). With `-F'|'` those three artifacts
are the FIRST registration, i.e. the bytes the corpus baseline pins.  The discipline: `ELM_GATE_MANIFEST_ONLY=1` to get the gate's
manifest, `node run.js --batch` on it, then `gate-sweep.sh --freeze` over that
set.


**PROJECTION** (from the plan, not measured — this harness has never run the
real validator):

- **R5 flags roughly 165 derived addresses past the last slot on the seed.**
  Measured earlier by another worker (`handoff-fm2-coalesce-result` obs 7) and
  expected here as the first real finding: triage it, do not assume it.
- **R1 may over-report rawAbi word results live across a safepoint.** v1's value
  origin is conservative (an `l` is a VAL unless proven otherwise), which is
  sound but imprecise there; whether to buy an ABI sidecar is the owner's call
  (Q1), taken after the count is measured.
- A run that reports **NOTHING** on a seed with known quirks is the thing to
  distrust, not the thing to celebrate.

## How this was proven (the stub run)

The harness was proven **before** the validator exists, with a throwaway stub
validator in `/tmp` (never committed): exit 0 for ordinary names, exit 1 + one
fake violation for names matching `unrooted|scan-unsafe|framefree`, exit 2 for
`garbage`. With it, on this branch's 159-artifact baseline:

| proof | result |
| --- | --- |
| `--emit-only` into a fresh dir | `BASELINE: 159 of 159 match`, exit 0, emit 135.9 s |
| `--validate-only`, stub failing 3 real names | table `PASS 122 FAIL 3 NON-IL 34`, `R1 3`, exit 1 |
| `--validate-only`, default stub (corpus + seed) | `PASS 125 NON-IL 34`, seed `PASS`, exit 0 |
| `MIDCVAL_BIN=/bin/false` | `MALFORMED 125` (the 34 NON-IL are never invoked), exit 2 |
| stub REFUSED on one artifact | exit 2 |
| `--emit-only` twice, `diff -r` the two kept dirs | byte-identical, exit 0 both |

### The report-shape stubs (the parser's own proof)

Four stubs reproduce the two shapes the parser must not confuse, run over the
125 IL artifacts of a 159-artifact kept dir (`/tmp` only, never committed):

| stub | shape | result |
| --- | --- | --- |
| S1, unit 1 clean | `R7 3 warning(s)` + `PASS`, exit 0 | `PASS 125 NON-IL 34`, `R7 0`, `warn 375`, **exit 0** |
| S2, unit 1 sub-ids | six `R1a q_x @b 1 %t0 2` + `FAIL 6`, exit 1 | `R1 750` (6 × 125), **exit 1** |
| S3, unit 2 | `R2 …` ×3 + `R2 3` + `FAIL 3`, exit 1 | `R2 375`, **exit 1** |
| S4, shape drift | `R2 3` summary + `FAIL 4` | `MALFORMED 125`, `COUNT MISMATCH` in the report, **exit 2** |
| `/bin/false` | exit 1, no output | `MALFORMED 125`, exit 2 |
| a REFUSED report | `REFUSED …`, exit 2 | `REFUSED 125`, exit 2 |
| `bash -n` / `--help` / an unknown flag | — | exit 0 / exit 0 / exit 2 |

**The same script against the real unit-1 exe** (`/tmp/midcval-before`, never
committed) over the same 125 IL artifacts: `PASS 0 FAIL 125 MALFORMED 0
NON-IL 34`, table `R1 139357 R2 283884 R3 12127 R5 0 R6 0 R7 0`, `warn 189`,
exit 1. `R1 139357` is exactly that exe's own `R1a 125841 + R1b 13516`, `R2`
and `R3` are its own totals, and all 125 reports agree with their `FAIL <n>`
total (0 malformed). The same exe under the previous script reads `R1 0
R2 283884 R3 12127 R7 125`, exit 1 — the sub-id rows dropped and the warning
summary counted as 125 violations.

### The cwd and the kept dir

| proof | result |
| --- | --- |
| `--emit-only` from `/tmp`, previous script | exit 2 at the gate's cwd guard, and the kept dir's `ssa/` + `logs/` **wiped** (both markers gone) |
| `--emit-only` from `/tmp`, this script | the gate is run from the repo root and answers a 160-group manifest, the emit runs, and the baseline oracle is what reports the moved compiler |
| kept dir with `ssa/` but no `logs/`, `--validate-only` | `logs/` created, `PASS 125`, exit 0 (previous script: `MALFORMED 125`, exit 2) |

That last baseline mismatch is the TREE, not this harness: the compiler under
`OSIER_ROOT` was rebuilt after this branch's baseline was frozen, and the
**previous** script emits the same `BASELINE: 33 of 159 match` on the same
tree. The oracle is doing its job; re-take the baseline where the compiler is
the one you mean to measure.

What is **not** proven: anything about the real validator's output. The counts
in the table are the stub's until the Lean unit lands, and the first real run is
the first real measurement — its numbers are the deliverable, and they go to the
triage column.
