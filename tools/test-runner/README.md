# tools/test-runner — the one test runner

The first slice built the skeleton of `handoff-test-runner-plan`'s runner: rows,
units, a content-keyed unit cache, four expectation kinds, per-row timing,
deterministic output and `--jobs N` row processes. P1 made the
cache trustworthy: the unit key is built from what the compiler *measurably
read*, not from what the rows file declared, and a hit that cannot be justified
today is refused by name instead of served. **This slice pins the CONTRACT** —
the schema, the flags, the exit codes and the transcript lines are frozen
because the runner is the second self-host target — and adds
`--self-conformance`, which replays the runner against its own recorded
transcript.

It is **additive** — it drives the existing `node run.js` CLI and the vendored
QBE backend. The one compiler file it changes is `osier-compiler/run.js`, and
only by adding a flag (`--trace-inputs`); no emit behaviour changes.

```sh
node tools/test-runner/runner.js                 # every row, tier=full (default)
node tools/test-runner/runner.js --tier fast     # only rows tagged `fast`
node tools/test-runner/runner.js --filter corpus # rows whose id matches a regex
node tools/test-runner/runner.js --jobs 4        # row/compile processes
node tools/test-runner/runner.js --list          # ids, no compile, no run
node tools/test-runner/runner.js --no-timing     # a transcript two runs `cmp`s
node tools/test-runner/runner.js --trace-sample 0  # skip the re-trace sample
node tools/test-runner/runner.js --self-conformance # the port harness
```

Exit: `0` every selected row passed; `1` a row failed, a cached artifact is not
the bytes its key recorded, or the re-trace found an undeclared input; `2`
usage/environment — a missing `compiler.js` (`osier-compiler/build.sh`), a
missing `vendor/qbe/qbe` (`tools/qbe-build.sh`), a missing declared key input,
or a filter that selects nothing (a vacuous green is refused, as the gate
refuses it). **A row FAIL is exit 1; a driver failure is exit 2** — the section
below says which is which.

## The contract (what the port must reproduce byte-for-byte)

The runner stays node: it is development tooling. What is FROZEN is its
interface, because the owner's decision is that the runner is eventually
rewritten in Osier as the second self-host target (after the compiler). For an
Osier port, **each item below must reproduce byte-for-byte**: same schema, same
flags, same exit codes, same transcript lines. Nothing here is a suggestion.

### 1. The row schema

The file is `{"units": {…}, "rows": […]}` (an optional `"comment"` is ignored).
`units` is a **top-level map** from unit name to unit; a row names a unit by
that key. **An inline unit object is accepted in place of the key** (a row's
`unit` may be the object itself, and the `units` map may be absent), so a file
written with the unit inlined in every row loads unchanged.

- **unit** — `{"sources": [<path>…], "entry": "<Mod>.<fn>", "width": 64|32, "flags": {<ENV>: <value>}}`.
  `sources` (≥1, repo-relative), `entry` (required, must be `<Mod>.<fn>`) and
  `width` (default `64`) name the compile; `flags` are environment overrides
  for it (`{"QBE_WORDWIDTH": "32"}`, say) and are part of the key. The unit is
  the atom: **the compiler runs once per distinct unit**, and every row naming
  it shares that artifact. An inline unit's identity is
  `entry + '+' + sources.join(',')`.
- **row** — `{"id": "<stable slug>", "engine": "artifact", "unit": <key|object>, "expect": [<expectation>…], "tags": ["fast"|"full"|…], "doc": "<why>"}`.
  `id` is the row's identity (a duplicate is exit 2) and orders the transcript;
  `engine` is `artifact` and nothing else in this slice; `expect` is a list and
  **a row passes iff every entry passes**; `tags` decides `--tier fast`
  (membership of `fast`); `doc` is free text and never parsed.
- **expectation** — the closed set, each with its exact keys:
  `{"compileOk": true}` · `{"compileError": {"contains": "<text>"}}` ·
  `{"artifact": {"contains"|"notContains": "<text>", "countIs": {"text": "<text>", "n": <int>}}}` ·
  `{"sha256": "<hex>"}` · `{"run": {"args": [<arg>…], "stdin": "<text>", "exit": <int>, "stdout": "<text>", "stderr": "<text>"}}>`.
  A `run` compares stdout/stderr with trailing newlines stripped (the gate's
  `$(cat out)` rule) and passes the unit's `entry` as the binary's `argv[1]`
  (the gate's `"$bin" "$qname"` rule). An expectation outside this set FAILs
  with `expectation <json> is not in the closed set`.

### 2. The CLI surface (frozen)

| flag | contract |
|---|---|
| `--jobs N` | concurrent children (rows and compiles share the bound); default `ncpu/4`, min 2; a non-positive or non-integer N is exit 2 |
| `--filter ERE` | a case-sensitive JS `RegExp` over row `id`. **A filter that selects nothing is exit 2**, never a vacuous green: `no row selected (tier=…, filter=…) — a vacuous green is refused` |
| `--tier fast\|full` | `fast` = rows tagged `fast`; `full` = every row (the default); any other value is exit 2 |
| `--no-timing` | no per-row ms, no lookup/compile/build ms, no `wall=` — two runs of the same tree and cache state are **byte-identical** (`cmp`) |
| `--trace-sample N` | re-trace up to N HIT units per run and compare the measured input sets; default `1`, `0` disables; a negative or non-integer N is exit 2 |
| `--update --reason "<text>"` | the **only** door that rewrites a recorded baseline. `--update` without `--reason` is exit 2; the reason is appended to the baseline's ledger file (one line per update). Nothing else may rewrite a baseline quietly |
| `--list` | the selected rows as `id\tengine\tunit\ttags`, then `rows=N units=M tier=T`; no compile, no run, exit 0 |
| `--rows <file>`, `--cache-dir <dir>`, `--self-conformance`, `-h` | where the rows/cache are, the port harness (below), usage |

### 3. The exit contract

| rc | meaning |
|---|---|
| 0 | every selected row passed, and at least one row was selected |
| 1 | a row FAILed — an expectation mismatch, **a `run` row over a unit the compiler refused**, a corrupt cache artifact (`RED`), or an undeclared input found by the sample (`RED`) |
| 2 | usage/environment: a missing build product (`compiler.js`, `vendor/qbe/qbe`, `cc`), a missing declared key input, a vacuous selection, a malformed flag, `--update` without `--reason`, or no recorded golden |

**The rule: a row FAIL is exit 1, a driver failure is exit 2.** The dividing
question is *whose fact is it*. A refusal the compiler produced (`err … at …`),
an expectation that did not hold, a cache entry that is not what it says — those
are facts about the ROW, so a row FAILs and a sibling row on the same unit still
passes. run.js exiting nonzero on a compile, qbe or cc failing on a real emit, a
missing build product — those are facts about the RUNNER'S ENVIRONMENT, so the
run stops with exit 2 and no verdicts. (A `run` row over a refusal artifact used
to take the second path, exit 2, from qbe's `unknown keyword err`; this slice
moves it to the first, exit 1 — `conformance/run/dup-over-refusal` pins it.)

### 4. The transcript shape (frozen)

Lines appear in this order, each in this exact shape (a port must emit these
bytes; `<…>` is a substituted value).

```
rows: <rows file>  tier=<fast|full>  jobs=<N>  rows=<n>  units=<m>
cache: unit <name> MISS <key8> (traced <F> files + <P> probes[; compiled in <ms> ms])
cache: unit <name> MISS <key8> (refused a hit: <why>; traced <F> files + <P> probes[; compiled in <ms> ms])
cache: unit <name> HIT <key8> ([lookup <ms> ms; ][refused a hit: <why>; ]<F> files + <P> probes verified[; compiled earlier in <ms> ms])
build: unit <name> HIT|MISS ([<ms> ms])
build: unit <name> SKIP (compiler refusal — a run row FAILs)
PASS <id> ([<ms> ms, unit <name>])
FAIL <id> ([<ms> ms, unit <name>]): <why>[; <why>…]
trace-sample: unit <name> re-traced ([<ms> ms]) — same <F> files, <P> probes; artifact byte-identical
trace-sample: unit <name> RED ([<ms> ms]): <why>
PASS=<p> FAIL=<f> cache=<hits>/<units> units, <bh> hit + <bm> miss of <b> builds [wall=<s.N>s ]jobs=<N> tier=<tier> sample=<N>
timings: <cache dir>/timings.tsv
```

Rules the port must keep:

- **cache lines sorted by their own text, build lines sorted by their own text**;
  `PASS`/`FAIL` in **row-id order**, whatever order the children finished in;
  the summary line is **last but one** and `timings:` is the last line.
- A unit's cache line appears even when nothing among the rows needs its binary;
  a `build:` line appears only for a unit with a `run` row.
- `<key8>` is the first 8 hex digits of the unit key; counts read
  `1 file`/`2 files` and `1 probe`/`2 probes`.
- Under `--no-timing` every `(<ms> ms…)` group and the `wall=` field are ABSENT
  (not zero), which is what makes two runs `cmp`-identical.
- The summary's counters are exact: `cache=<hits>/<units>`, `<bh> hit + <bm> miss
  of <b> builds` (`b` excludes a `SKIP`), `sample=<units actually re-traced>`.

### 5. The provenance rule

**An auditor must be able to tell, from the transcript alone, whether the bytes
a row was judged on were SERVED FROM THE CACHE or RECOMPILED NOW.** So the two
never share a spelling:

- a served hit says `HIT <key8> (… <N> files + <M> probes verified…)`;
- a fresh compile says `MISS <key8> (… traced <N> files + <M> probes…)`;

and any line that reports byte-identity uses the same vocabulary —
`via cache (<N> inputs verified)` for a served hit, `(recompiled)` /
`recompiled (<N> inputs traced)` for a fresh compile. A port that prints the
same words for both has broken this rule even if every row passed.

## A row, a unit

A **row** is `{id, engine, unit, expect[], tags[], doc?}` — one assertion, one
defect class, addressed by a stable id. A **unit** is
`{sources[], entry, width, flags{}}` — the smallest thing the compiler compiles
**once**. Rows name a unit by key in the file's `units` map (an inline unit
object is accepted too).

`rows.json` here transcribes 11 real rows from `tests/elm-fixtures/MATRIX.md`
and `tools/osier-corpus-baseline.ssa.sha256` over 6 units — including two
`sub` runs and four `fib` rows that share **one** compile each.

## The expectation kinds (this slice's closed set)

| kind | asserts |
|---|---|
| `{"compileOk": true}` | the artifact is not an `err …` payload |
| `{"compileError": {"contains": "…"}}` | an `err …` payload containing the text |
| `{"artifact": {"contains"/"notContains"/"countIs": {"text","n"}}}` | a predicate over the emitted `.ssa` text |
| `{"sha256": "<hex>"}` | the artifact's exact bytes (the corpus' vocabulary) |
| `{"run": {"args", "stdin", "exit", "stdout", "stderr"}}` | build + execute; stdout/stderr compare with trailing newlines stripped, as the gate's `$(cat out)` does. The binary's argv[1] is the unit's entry key, exactly as a `natrun` row calls `"$bin" "$qname" "$*"` |

A row passes iff **every** entry in its `expect` list passes.

## The key: a declared half and a measured half

The key has two halves because the second is only knowable **after** a compile.

**The lookup id `L`** is computable up front, so a hit can be found without
compiling. It is a `sha256` over: `run.js`'s bytes, `compiler.js`'s bytes,
`runtime.mid`'s bytes, the unit's declared sources (path + bytes), the entry,
the width, the flags, and every `QBE_*`/`OSIER_*`/`RUN_STACK_KB` knob the
environment sets. It names the index entry
`out/test-cache/units/<L>.json`.

**The unit key** is `L` plus the **measured** set, taken from
`run.js --trace-inputs`: every file the compile *read* (path + sha256 + size)
and every path it *probed* (path + the answer: file or absent). The artifact
lands at `out/test-cache/artifacts/<key>.ssa`, and the measured set is stored
**with** the cache entry — it is the key's own evidence.

`run.js --trace-inputs <file>` records that set by wrapping the fs entry points
the driver itself uses (`readFileSync`, `statSync`, `existsSync`), installed
before the module-load reads of the fixed corpus, so anything the driver opens
is recorded *by construction*. A hand-maintained list of corpus files would rot;
a wrapped reader cannot forget a file it read.

So: `src/Prelude.elm`, `src/Runtime.elm`, all eight `core-libs/*.elm`,
`runtime.mid`, `compiler.js`, the unit's own sources, any `.mid` a source
imports, and the ambient knobs are all in the key. Editing a core-lib moves it.

## The tripwires

1. **At lookup (always).** Before an entry can be a HIT, every file its trace
   recorded is re-hashed and every probe re-asked. Any answer that moved
   **refuses the hit and is named** —

   ```
   cache: unit fib MISS bc70a380 (refused a hit: traced input MOVED: osier-compiler/src/Prelude.elm; traced 13 files + 0 probes; compiled in 51648 ms)
   ```

   The unit then recompiles under a NEW key and the row still passes: a moved
   input is not a failure, it is a different build. Flipping a file back
   re-hits the **original** key, because the index keeps every trace it has
   recorded for a unit (most recent first), so an A/B edit costs one compile
   each way, not one per run.

2. **The re-trace sample (`--trace-sample N`, default 1).** A trace is only as
   good as the mechanism that made it: if a read stops going through the
   wrapped fs entry points, every stored entry keeps verifying and a hit is
   served for bytes it never covered. So `N` HIT units per run are re-traced
   from scratch — one compile, which is the point, it re-measures — and the two
   measured sets are compared. A path read now and absent from the stored trace
   is an **undeclared input** and is RED (exit 1), naming the file:

   ```
   trace-sample: unit sub RED (50969 ms): UNDECLARED INPUT — …; read but not in the key: osier-compiler/core-libs/Tuple.elm
   ```

   The same re-trace also re-checks determinism: the artifact the sampled unit
   compiles must be **byte-identical** to the cached one, or the key is not a
   function of the emit. `--trace-sample 0` turns the sample off; the warm path
   is then 0.1 s instead of one compile, and the tripwire is proven only on
   cold runs.

3. **A corrupt artifact is RED, not a recompile.** A verified entry whose
   artifact exists but whose bytes are not the sha256 it recorded fails the run
   and names the file and both hashes. Silently recompiling would hide a real
   problem (a truncated write, a foreign writer, a bad copy); the message says
   which file to delete. (An artifact that is **missing or empty** is an
   ordinary MISS — a cleaned cache is not corruption.)

## Self-conformance: the recorded golden

`--self-conformance` is the port harness, and it is the reason the contract
above is worth freezing:

```sh
node tools/test-runner/runner.js --self-conformance
# conformance: runner.js --rows tools/test-runner/conformance.rows.json ... (187678 ms)
# conformance: replay exit=1 sha256=a9c6bfab7d711e7e…
# conformance: MATCHES tools/test-runner/conformance.golden.json — the same 12
#              transcript lines and exit 1, recorded 2026-12-05T13:14:01Z
```

It replays **one frozen invocation** — `tools/test-runner/conformance.rows.json`
(four rows over two units: `run` PASS rows on `fib`, a `compileError` PASS and a
`run`-over-refusal FAIL on `dup`), `--no-timing`, `--jobs 2`, `--trace-sample
0`, into a PRIVATE cache dir `out/test-conformance` — then hashes the transcript
and compares **the hash, the lines and the exit code** with
`tools/test-runner/conformance.golden.json`. On a mismatch it names the FIRST
divergent line (as the corpus check names the first divergent byte) and exits 1.

- **The replay is always COLD**: the private cache dir is removed before every
  run. The transcript carries the cache lines, so a warm directory would say
  `HIT` where the golden says `MISS`; cold is the only shape that is a function
  of the tree and the flags alone. The recorded exit is `1` **on purpose** — the
  refusal row is a row FAIL, which is the exit-contract row.
- **Re-recording is a decision**: `--self-conformance --update --reason "<why>"`
  rewrites the golden and appends the reason to
  `conformance.golden.json.reasons` (one timestamped line per update). The
  golden is a statement about ONE tree: it holds the unit keys, so a landing
  that moves `compiler.js`, `run.js` or a source moves it, and the golden must
  be re-recorded with a reason rather than edited.
- **What it costs**: two cold unit compiles (~3 minutes on a contended host,
  ~70 s alone). It is a harness, not a gate: nothing runs it automatically, and
  it adds no MATRIX row.

For the osier port of the runner, the workflow is: run this on the node
runner, run the port with the same four rows, `cmp` the transcripts. A port that
passes its own rows but not this transcript has diverged from the contract.

## What the key does NOT cover (named, not implied)

- **A read performed by a CHILD process.** The trace sees this process's fs
  calls. `OSIER_HOLE_MODEL=<path>`'s weight file is read by `tools/m3-runner.mjs`
  in a child, so the knob's *value* is in the key but the file's *content* is
  not. Nothing in `rows.json` uses it; a row that does must not trust the hit.
- **Time, locale, host.** Nothing in the emit reads them (the corpus proof is
  byte-identical across runs, `--jobs` and hosts), and nothing here claims
  otherwise.
- **A `run` row's RESULT** is never cached (a run is ms-class and depends on
  time/fs/env); only the artifact and the native build are.
- **An expanded seam copy.** If `run.js` is run from a `tools/elm-make-expanded.sh`
  temp tree, its traced paths are that temp tree's absolute paths, so the key
  never matches a checkout's. The runner invokes the repo's own `run.js`.

## Cache layout (`out/test-cache/`, gitignored)

| path | what |
|---|---|
| `units/<L>.json` | the index for one unit: every trace recorded for it, newest first, each with its key, measured set, artifact sha256 and compiled ms |
| `artifacts/<key>.ssa` | the emitted artifact, under its key |
| `bins/<build-key>` | the native binary, keyed on (unit key, artifact bytes, the QBE binary, `cc`) |
| `timings.tsv` | every row's ms — the input to longest-first scheduling |

## Known cost, and the one build precondition

A MISS pays a whole-corpus check+lower (MEASURED 32–69 s per unit on this tree,
wall ~70 s for the six units at `--jobs 8`); a warm run with `--trace-sample 0`
is 0.2 s; a warm run with the default sample is one compile (~50 s). A fresh
worktree has neither `compiler.js` (`osier-compiler/build.sh`, ~13 s) nor
`vendor/qbe/qbe` (`tools/qbe-build.sh`, ~3 s) — both are gitignored build
products, and the runner refuses with that remedy rather than building them.

## Still not in this slice

No `internals` engine, no `--shell` rows, no registry generation, and no
`--update` for anything but the recorded conformance golden: one engine
(`artifact`), one hand-transcribed rows file, one frozen conformance file.
`run.js --batch` accepts `--trace-inputs` only when it is NOT sharded
(`--jobs 1`, the default): a sharded batch fans out to one process per shard, so
the parent would record only the manifest, and the driver refuses that loudly.
