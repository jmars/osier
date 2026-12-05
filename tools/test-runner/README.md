# tools/test-runner — the one test runner

The first slice built the skeleton of `handoff-test-runner-plan`'s runner: rows,
units, a content-keyed unit cache, four expectation kinds, per-row timing,
deterministic output and `--jobs N` row processes. **P1 (this slice) makes the
cache trustworthy**: the unit key is built from what the compiler *measurably
read*, not from what the rows file declared, and a hit that cannot be justified
today is refused by name instead of served.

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
```

Exit: `0` every selected row passed; `1` a row failed, a cached artifact is not
the bytes its key recorded, or the re-trace found an undeclared input; `2`
usage/environment — a missing `compiler.js` (`osier-compiler/build.sh`), a
missing `vendor/qbe/qbe` (`tools/qbe-build.sh`), a missing declared key input,
or a filter that selects nothing (a vacuous green is refused, as the gate
refuses it).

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

No `internals` engine, no `--update`/bless, no `shell` rows, no registry
generation: one engine (`artifact`) and one hand-transcribed rows file.
`run.js --batch` accepts `--trace-inputs` only when it is NOT sharded
(`--jobs 1`, the default): a sharded batch fans out to one process per shard, so
the parent would record only the manifest, and the driver refuses that loudly.
