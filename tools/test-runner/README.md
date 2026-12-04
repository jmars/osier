# tools/test-runner — the one test runner, first slice

The skeleton of the runner `handoff-test-runner-plan` designs: rows, units, a
content-keyed unit cache, four expectation kinds, per-row timing, deterministic
output and `--jobs N` row processes. It is **additive** — it drives the existing
`node run.js` CLI and the vendored QBE backend and changes no compiler file.

```sh
node tools/test-runner/runner.js                 # every row, tier=full (default)
node tools/test-runner/runner.js --tier fast     # only rows tagged `fast`
node tools/test-runner/runner.js --filter corpus # rows whose id matches a regex
node tools/test-runner/runner.js --jobs 4        # row/compile processes
node tools/test-runner/runner.js --list          # ids, no compile, no run
node tools/test-runner/runner.js --no-timing     # a transcript two runs `cmp`s
```

Exit: `0` every selected row passed; `1` a row failed; `2` usage/environment —
a missing `compiler.js` (`osier-compiler/build.sh`), a missing `vendor/qbe/qbe`
(`tools/qbe-build.sh`), a missing cache-key input, or a filter that selects
nothing (a vacuous green is refused, as the gate refuses it).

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

## The unit key

`sha256` over: each source's **bytes** in order (with its path), the entry, the
width, every flag, `compiler.js`'s bytes and `runtime.mid`'s bytes. Content, not
mtime — touching a source costs nothing — so a changed input **cannot** serve a
stale artifact: it moves the key, compiles, and leaves the old artifact
unreachable. A key input that is missing is a refusal (exit 2), never a silently
narrower key; an empty artifact is treated as a broken cache entry and re-built.

Artifacts land at `out/test-cache/artifacts/<key>.ssa` (`out/` is gitignored),
native builds at `out/test-cache/bins/<build-key>` keyed on (unit key, artifact
bytes, the QBE binary, `cc`), and every row's ms in `out/test-cache/timings.tsv`.

## Not in this slice (P1's job, named rather than left implicit)

- The **fixed corpus** `run.js` appends to every compile (`src/Prelude.elm`,
  `src/Runtime.elm`, `core-libs/*.elm`) and any `QBE_*`/`OSIER_*` knob in the
  ambient environment are **not** in the key yet. Editing a core-lib does not
  move it — the plan's `--trace-inputs` measured-inputs tripwire is what closes
  that, and it is not here.
- No `internals` engine, no `--update`/bless, no `shell` rows, no registry
  generation: one engine (`artifact`) and one hand-transcribed rows file.
