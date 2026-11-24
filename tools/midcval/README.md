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
every artifact **and** over the 68 MB bootstrap seed, and prints the table an
operator reads.

## Status

    Harness:   PROVEN (stub)   — the four proofs in "How this was proven" below
    Validator: <pending the Lean unit>

The validator's own unit updates the second line after it lands; this file does
not claim it early.

## The invariants

Each row is decidable on the `.ssa` text alone. Paths are repo-relative;
`Lower.elm` is `osier-compiler/src/Mid/Qbe/Lower.elm`, `runtime.mid` is
`osier-compiler/runtime.mid`.

| id | invariant | contract it encodes |
| --- | --- | --- |
| **R1** | **ROOTED** — at every safepoint of a framed defun, every VAL-origin temp live AFTER the call was stored into a slot `%s<k>` with `k <` the live constant stored before the call, and every post-call use is a `loadl` from such a slot, never the pre-call `%t`. | `runtime.mid:449-454`, `docs/qbe-backend.md:137-150`, `Lower.elm:7151` |
| **R2** | **SCAN-SAFE** — every slot `k < live` at a safepoint holds a VAL-origin or the constant `0`, never WORD/RAWPTR. | `Lower.elm:15580-15585`, `docs/qbe-backend.md:165` |
| **R3** | **FRAME-FREE SOUND** — a defun with no frame prologue reaches no safepoint under the validator's OWN call-graph fixpoint (roots = the `Rt.alloc*` seats + externs + every indirect/unknown target, **deny by default**) AND passes no frame-derived address to a call. | P5, `Lower.elm:205-215`; `PLeaf/PAlloc` `Lower.elm:490-506`; deny-by-default `Lower.elm:149` |
| **R4** | **NO INTERFERENCE** — no two VALs with overlapping may-live ranges share a slot; an OBSERVED slot address pins its suffix. | **unit 2, not checked by v1** (the FM-2 oracle) |
| **R5** | **FRAME GEOMETRY** — every `%s<k>` / `%s<k>_j` referenced has `k+j < (alloc8 size − 24)/8`; `live ≤ nslots` at every bump; `%lp = %f−24` exactly. | `Lower.elm:15700` (`nativeFrameHdrBytes`), `runtime.mid:7319-7321` |
| **R6** | **ENTER/LEAVE BALANCE** — every path from the LINK store to `ret`/`tcall`/`hlt` passes the UNLINK; the watermark truncation exists iff the defun calls a rootPush caller. | `Lower.elm:15590-15600`, `Lower.elm:220` |
| **R7** | **SAFEPOINT DIFFERENTIAL** — defuns the compiler framed that the validator's fixpoint says cannot collect (a perf finding), and the converse (an R3 violation). **A WARNING in v1, not a violation.** | `Lower.elm:3823` (`Liveness.frameFree`) |

## The trust base

Stated once, so nobody has to guess what is assumed:

- **The input is the `.ssa` text** and nothing else. It is deterministic
  (`docs/qbe-backend.md:645`) and frozen for 159 artifacts
  (`tools/osier-corpus-baseline.ssa.sha256`).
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
  which is a HARNESS failure (exit 2), not a validator finding.

## The wording guard

Stated here so no later sentence can drift:

> The validator checks the frame contract on the emitted text. It proves nothing
> about the collector until the GC-model unit lands; it does not check that the
> lowering is semantically faithful (a GC-safe miscompile passes — that is the
> differential gate's job); it never reads mid-c source.

## How to run

    cd lean && lake build                      # builds lake exe midcval
    tools/midcval/abi-probe.sh                 # the ABI tripwire: run it first
    tools/midcval/run-corpus.sh                # emit + baseline + validate + table

Env vars:

| var | default | meaning |
| --- | --- | --- |
| `OSIER_ROOT` | this repo's root | the checkout holding `osier-compiler/compiler.js` + `run.js` and the seed. **A fresh worktree has no `compiler.js` (it is gitignored), so set `OSIER_ROOT=/workspace`** until the main checkout is the one you are in. The compiler under `OSIER_ROOT` is the one the frozen baseline was emitted from, so the artifacts hash-match it. |
| `MIDCVAL_BIN` | `<repo>/lean/.lake/build/bin/midcval`, else `lake env lean --run Midcval/Main.lean` (run from `lean/`) | the validator. The binary is preferred: the interpreter fallback re-elaborates the library on EVERY invocation. |
| `MIDCVAL_KEEP_DIR` | `/tmp/midcval-corpus` | where the artifacts, logs and the report are kept (unlike `tools/osier-corpus-ssa.sh`, which `rm -rf`s its work dir). |
| `OSIER_CORPUS_J` | `8` | parallel emitters. |

Flags: `--emit-only` (emit + baseline, no validator), `--validate-only` (reuse
the kept dir; nothing is emitted), `--no-seed` (skip the 68 MB seed), `--help`.

Exit codes:

| code | meaning |
| --- | --- |
| **0** | every artifact PASS (and the seed PASS, unless `--no-seed`) |
| **1** | at least one violation |
| **2** | **HARNESS** failure: missing tool, baseline mismatch, an artifact REFUSED by the validator, a malformed validator report, or no validator at all. Never a corpus verdict. |

**Not every artifact is IL.** The gate registers compile_error rows, and those
groups emit the compiler's `err ...` payload — which the frozen baseline pins
exactly as it pins a `.ssa` (**MEASURED: 34 of the 159**). They have no frame to
check, so they are tallied **NON-IL** and never handed to the validator: a
validator that REFUSED them (exit 2, its fail-closed rule) would turn every
corpus run into a harness failure instead of a measurement. The invariant table
therefore covers the **125** IL artifacts plus the seed.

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
exits 1 with no output) exit 2 instead of being read as 159 violations. The
summary line wins over counting violation lines when both are present; without
it the violation lines are counted. Violation lines naming an invariant outside
R1/R2/R3/R5/R6/R7 are counted in an `R?` row rather than dropped silently.

## Known findings to expect on the first real run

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
`garbage`. With it, on the real 159-artifact corpus:

| proof | result |
| --- | --- |
| `--emit-only` into a fresh dir | `BASELINE: 159 of 159 match`, exit 0, emit 135.9 s |
| `--validate-only`, stub failing 3 real names | table `PASS 122 FAIL 3 NON-IL 34`, `R1 3`, exit 1 |
| `--validate-only`, default stub (corpus + seed) | `PASS 125 NON-IL 34`, seed `PASS`, exit 0 |
| `MIDCVAL_BIN=/bin/false` | `MALFORMED 125` (the 34 NON-IL are never invoked), exit 2 |
| stub REFUSED on one artifact | exit 2 |
| `--emit-only` twice, `diff -r` the two kept dirs | byte-identical, exit 0 both |

What is **not** proven: anything about the real validator's output. The counts
in the table are the stub's until the Lean unit lands, and the first real run is
the first real measurement — its numbers are the deliverable, and they go to the
triage column.
