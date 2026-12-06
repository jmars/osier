# tools/midc-coldstart — the cold-start instrument for mid-c

What it measures, in one sentence: **for an LLM that knows C and has never seen this
repo, how many tries does it take to get a user `.mid` module to compile?**

The population is the one `plan.md` §2.5 creates: new clients writing new Osier programs
whose low-level part is a `.mid` module, authored cold — not a runtime author with warm
context. So the metric is not "how many sites in `runtime.mid` want the C spelling"; it is
**first-draft reject-to-green**, which is exactly what a fixed prose spec, one example and
a compile command can measure.

## Files

| file | what it is |
|---|---|
| `example.mid` | THE ONE example given to every model, in the CURRENT canonical spelling. It must never contain a spelling that is still landing (bare calls, `(T)e` casts, unary minus) — that would measure the prompt instead of the C prior. |
| `tasks/task1.md` … `task6.md` | six user-shaped specs. Each begins with a `<!-- harness: module=… entry=… args=… [extra=…] -->` line the runner reads; the prose below it is the prompt. |
| `verify.sh` | compile one `.mid` (or a small group) with a tiny generated Osier driver; PASS/FAIL on one line. |
| `run.sh` | the runner: one model session per task, then an **independent** `verify.sh` on the artifact, then a row in `results.tsv`. |
| `results-smoke.tsv` | the runner's self-test row (a stub model, see below). |
| `results-canonical.tsv` | the six tasks verified against a hand-written canonical solution: every task is solvable and the verifier agrees. |

## The six tasks, and why each one

| # | task | the delta it presses on |
|---|---|---|
| 1 | an extern syscall wrapper returning a boxed int | `extern` declaration, `rawcall` vs `call`, `payload`/`mknum` |
| 2 | a struct written through its fields and handed to a C function | `struct` field syntax and width spellings (`fd : i32`), `&p`, `ptr` |
| 3 | a word loop summing into a boxed value | `while`, reassignable `word` binder, and the `val`-accumulator marshalling idiom (a `val` local cannot be assigned — the reject names `recur`) |
| 4 | a float at the FFI edge | `f/` on float operands, the `f64` argument position, `allocraw`/`rawstr`/`mkstr` |
| 5 | a rooted array across a collection | `withroots`, `allocvec`/`vecstore`/`vecload`, a `recur` churn loop |
| 6 | a cross-module call | two modules, `call Mod.f(..)` — the dotted name shape |

**What the task prose names and what it does not.** It names the *runtime primitives* it
needs (`allocraw`, `rawstr`, `mkstr`, `allocvec`, `vecstore`, `vecload`, `mknil`) and the
one language form whose *use* is the task's subject (`withroots` in task 5). It does not
name any of the language's rules — classes, `call` vs `rawcall`, `f+ f- f* f/`, the
terminator discipline, the struct field spelling. Those are the measurement. Guessing a
library primitive's name is archaeology; guessing the language's semantics is the prior.

**What a PASS means, honestly.** `verify.sh` compiles; it does not run. So a PASS is
"parses, checks and lowers", not "behaves as specified" — a body that ignores its spec but
compiles is a PASS. That is the metric the finding names (rejects-to-green) and it is
stated here so nobody reads a green row as a behavioural guarantee.

## Running it

```sh
# the arm's tree must be BUILT (compiler.js is gitignored, so a fresh worktree has none).
# Go through the seam: it expands a copy of src/ and rewrites the byte layer
# (ByteString.*) back to real elm's spelling, so a bare `elm make src/Main.elm`
# fails with "I cannot find a ByteString import".
cd <tree>/osier-compiler && ../tools/elm-make-expanded.sh make . src/Main.elm compiler.js

# then, from anywhere:
tools/midc-coldstart/run.sh <tree> <outdir> [task ...]     # default: all six
```

`<tree>` is the ARM. The runner never inspects the grammar: a tree without the bare-call /
cast / unary-minus spellings is the BEFORE arm, a tree with them is the AFTER arm, and the
only thing that changes is which tree is passed.

Knobs (all optional, all documented at the top of `run.sh`):

| env | default | why you would set it |
|---|---|---|
| `COLDSTART_HAX` | `hax` | a different model CLI |
| `COLDSTART_HAX_FLAGS` | empty | extra flags (word-split) |
| `COLDSTART_HAX_TIMEOUT` | `900` | per-task wall cap, enforced with `timeout` |
| `COLDSTART_SKIP_MODEL=1` | off | verify whatever artifacts already exist — how the harness itself is smoked, and how a hand-written canonical solution is checked |
| `COLDSTART_DOC=1` | off | prepend the ARM's `docs/mid-c.md` (`$DOC`, default `$TREE/docs/mid-c.md` — never the harness's copy) to the prompt. **Off by default**: the measured population is cold, and the doc is the thing this package is trying to make unnecessary. On gives you a third arm (spec-only vs spec+doc). |
| `COLDSTART_KEEP_LOGS=0` | keep | discard session transcripts |

## results.tsv

```
task  module  attempts  verify  timed_out  wall_s  note
```

- `attempts` is the model's **self-report**, parsed from its `ATTEMPTS=<n>` line. It is
  recorded as a claim, and it is the one column the harness cannot verify — which is why
  `verify` exists beside it.
- `verify` is the harness's own re-run of `verify.sh` on the artifact. This is the
  instrument's validity: a self-reporting harness cannot tell "compiles" from "says it
  compiles".
- `timed_out` is `yes` when the wall cap fired (`timeout` exit 124). A timed-out task still
  gets a `verify` row, because a partial artifact is a data point.

## Cost

One real-model session per task, so a six-task arm is six sessions. The bounded plan for
this package is 1 smoke + 6 BEFORE + 6 AFTER = 13 sessions total, and the harness refuses
to invent sessions: if the CLI is absent it says so and exits 2 rather than reporting an
empty arm.

## Self-test (what was actually run here)

- `results-canonical.tsv` — all six tasks verified PASS against a canonical solution
  written by hand. This is the proof that each task is *solvable in the current spelling*
  and that `verify.sh` distinguishes green from red (a deliberately wrong module fails
  with the checker's rule; see `verify.sh`'s own FAIL path).
- `results-smoke.tsv` — one row produced by a **stub** model (`COLDSTART_HAX=<script>`
  that writes a known-good artifact and prints `ATTEMPTS=2`), exercising the whole path:
  prompt assembly, session invocation, `ATTEMPTS=` parsing, the independent re-verify and
  the TSV row.

**The real-model BEFORE arm was NOT run in the container this harness was built in**:
`hax` is refused from inside an agent (`cnc: running hax from inside an agent is not
allowed — delegate with the spawn tool`), so no session could be spent. The harness is
complete and the arm is one command away on a host where the CLI is allowed.
