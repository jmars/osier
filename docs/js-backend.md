# The JS/WASM backend (osier/mid split) — design, usage, limits

Status: landed on main (arc: U1–U4, W1–W8f, merges through `1c7adbf`). The language gate pins
113 `jsrun` rows and 121 `jsfallback` rows (gate `PASS=745 FAIL=0` at last measure).

## The split (owner decision 2026-11-26)

- **Osier-surface programs** (the Elm-like language) lower to **generated JS** (`Mid/Js/Emit.elm`).
- **ALL mid parts** — `runtime.mid`'s `Rt.*` defuns AND user-written `.mid` modules — lower to a
  **compiler-emitted WebAssembly binary** (`Mid/Wasm/Bin.elm` + `Mid/Wasm/Emit.elm`), emitted by
  `Mid/WasmModule.elm` and embedded as base64 inside the generated `.js`. No new toolchain: node
  hosts the wasm via its built-in `WebAssembly`; the compiler emits the binary itself (LEB128 +
  sections). QBE has no wasm target and mid-c emits IL, not C, so no off-the-shelf path existed.

## Usage

```
cd osier-compiler
OSIER_BACKEND=js QBE_VALREP=val QBE_ENTRY=<Mod>.main node run.js <input.elm> [input2.elm ...] out.js
node out.js            # wasm path
OSIER_NO_WASM=1 node out.js   # wasm2js fallback sidecar path (needs tools/wasm/wasm-fallback.sh run first)
```

`QBE_VALREP=val` is required: the word arm refuses loudly on the JS side (i61 does not fit a JS
double's 53-bit mantissa). The batch CLI takes the same env; the gate's PHASE 2b compiles all js
groups in one (sharded) batch. Unknown `OSIER_BACKEND` exits 2.

## Architecture

- `Main.elm` has one `backend` flag; the js arm calls `Mid.WasmModule.compileEntry`, which splits the
  program: front-end defuns → `Mid.Js.Emit`, the reached mid half (runtime + user `.mid`, via the
  QBE lane's own `loadUserMids`/`spliceSurface`) → `Mid.Wasm.Emit`. The emit port stays strings; the
  wasm rides as base64 in the artifact. `run.js` needed no change for the payload.
- **Boundary**: every reached mid defun is exported by key; JS calls `wasm.exports[key](...)` with
  values as i32 pointers into wasm linear memory, boxed/unboxed by wasm-exported `__box_*`/
  `__unbox_*` helpers. Wasm owns the heap (bump arena + immortal floor for `malloc`); the JS side
  does box→call→unbox→`__reset` per call, so no box outlives its call and no JS-side GC is needed.
  A JS closure crosses as a tag-6 cell whose payload is an id into the host's `$fnTab` (identity-
  preserving; `__unbox_lambda` reads it back), and the synthesized `rt_callN` dispatchers' `fn < 0`
  branch forwards to the `__host_call` import, which re-enters JS (`$app`). The reverse direction
  (wasm closure called from JS) works through the function table + `call_indirect` (W8b).
- **Boot**: the wasm module's `__boot` calls the osier entry through the `__osier_entry` import,
  runs the effect loop (`Rt.hostRun`, seeded from W8e) when the entry is a Program (classified by the
  runtime's own `Rt.hostIsProgram`), and prints with the runtime's own `Rt.printValue` in wasm — no
  JS copies of runtime behavior remain (W6b deleted the last shim seats; the sweep was byte-identical
  before/after the deletion).
- **Exec seam** (W8f): `rawcall fork()` (a `RawCallExtern`) lowers to an `__osier_spawn(argc, argv)`
  import — node `child_process.spawn` with a real pid, pipes as unlinked temp files, `waitpid` via
  `/proc/<pid>/stat`, `poll` in 2 ms `Atomics.wait` slices; the child arm (`dup2`/`execvp`/`_exit`)
  is compiled but unreachable. Pipelines/subshells/redirects refuse by name at run time.
- **Heap policy** (W8d): bump heap; `Rt.gcAlloc` is synthesized onto the immortal `__malloc`;
  `Rt.collect` is a documented no-op (no collector — same reason `WithRoots` is a no-op since W7b).
  Memory max is pinned at 1024 pages (64 MiB = the native arm's `QBE_HEAP_MB` default; census peak of
  the effect rows was 8,128 B). Exhaustion is loud: `osier_out_of_memory` import → one stderr line,
  exit 1 (the old dropped `memory.grow` result is now bounds-checked).
- **Stack**: self-tail calls compile to wasm `while`-equivalent loops (node has no PTC); a depth guard
  pinned at 2000 wasm frames (half the fattest measured ceiling) fires a named diagnostic. The JS arm
  re-execs at 8192 KiB and turns V8's RangeError into one named line (U3).

## The wasm2js fallback (no-WebAssembly browsers)

`Containerfile` installs `binaryen wabt` (owner-authorized; also installed into the running
container). `tools/wasm/wasm-fallback.sh <artifact.js>` extracts the embedded wasm, runs
`wasm2js --enable-bulk-memory` after `wasm-opt --dealign` (unaligned word stores), converts
binaryen-130's ESM output to CJS, and aliases mangled export names (`Rt.<-address` → `Rt___address`)
back from the artifact's own export list, with the keys checked position-for-position against
wasm2js's own export table (a disagreement dies loudly, no sidecar). The generated host
feature-detects `typeof WebAssembly`; with no wasm it loads `<artifact>.fallback.js`; with neither,
one named stderr line + exit 1. The gate pins 121 `jsfallback` rows (wasm / sidecar /
WebAssembly-undefined all byte-identical).

## Limits (all measured, recorded on the handoff-* nodes)

- Word arm on the JS side: refused by design (i61 > 2^53); Int literals > 2^53 refuse at emit. The
  wasm side would take i64 natively but the osier JS side cannot — parked BigInt unit.
- Floats: type-aware boxing (W#4a) fixed the `.0` divergences (19-float zoo byte-identical to native).
  The two residuals w324 recorded are CLOSED (w382): R1 a float inside a container (`[ 2.0, 1.5 ]`,
  `[ [ 2.0 ], … ]`, a float in a list's TAIL) now boxes with the container's element SHAPES read off
  the checker's type (`Mid.Js.Emit.FloatShape`), so it is byte-identical to native; R2
  `Str.fromFloat (Basics.toFloat 4)` prints `4` on both arms — a wrapper defun whose body is a
  saturated call to a prim wrapper (`Str.fromFloat f = strPrim f`) is inlined at its call site when
  every argument's shape is decidable, so the argument's own tag wins over the declared `Float`
  parameter, while an undecidable argument (`fromFloat (1.5 + 0.5)`) keeps the parameter's tag.
  Still open, named: a RECORD value differs from native on its REPRESENTATION (the js half builds
  the pre-(E) assoc chain, native is positional: `{ x = 3 }` prints `[cons [cons x . 3] . []]` vs
  `[record 3]`), so `{ x = 2.0 }` is not byte-identical for that reason and not for the tag's.
- 64 MiB heap ceiling (loud OOM past it); node reaps spawned children only at exit (zombies per exec
  in a long-running exec loop); `/proc`-based waitpid is Linux-only; the wasm2js sidecar needs
  BigInt (any modern engine).
- `execfallback` silently exits 1 (pre-existing `rt_halt` after mkstemp/unlink); the O_DIRECTORY
  listing is a snapshot, not live.
- Selfhost: the `Mid/Js*`/`Mid/Wasm*` modules ARE in `selfhost/manifest.json` since `762d43a` —
  `--emit-check` typechecks them with the compiler itself (it caught six non-subset constructs,
  all fixed in Osier-subset). They are not lowered by the selfhost emit because `NativeMain.elm`
  does not import them (entry probe: 55 MB emit with 1,892 `Mid_x2eWasm` names); wiring
  `NativeMain` to drive the js/wasm lane is the remaining selfhost decision.

## Records

Memory chain: `handoff-jsbackend-ctx` → `handoff-jsbackend-plan` (REV 1–4) →
`handoff-jsbackend-plan-review` → `handoff-jsbackend-wasm-plan` → per-unit `handoff-jsbackend-*`
(U1–U4, W1–W8f, shard) result nodes; ledger rows #524, #530, #536, #543, #552, #553, #554, #559,
#564, #577, #581, #593, #601, #603, #604, #609, #619, #624, #646, #661, #665, #676, #679, #706,
#718, #723, #730, #738, #791, #793. Sweep oracle: the 180-row no-arg natrun set through the js/wasm
arm; final state 154 MATCH / 26 REFUSE / 0 DIVERGE (the 26 refusals are named: StreamRef, staging
type errors, exec-redirect plans).

## Perf vs native (measured 2026-11-28, tools/bench/osier-bench-js.sh, median of 3, arms alternated, host load 2.09/32 cores — a shared box, so treat ratios as indicative)

| program | native ms | wasm ms | ratio | fallback ms | ratio | js artifact | wasm module | fallback sidecar |
|---|---|---|---|---|---|---|---|---|
| nestagg | 100 | 10507 | 105× | 35646 | 356× | 267,625 B | 154,558 B | 9,492,354 B |
| numloop | 9 | 1586 | 176× | 8065 | 896× | 260,761 B | 150,401 B | 9,256,809 B |

- Compile time is the js arm's win: 1.1–1.7 s vs 3.0–4.2 s for native qbe+cc per fixture (js total 5.1 s vs native 13.1 s over 4 fixtures); the wasm2js sidecar build costs 8–10 s per fixture.
- Runtime: the wasm arm is ~100–180× slower than native on compute-heavy fixtures (boundary box/call/unbox per prim plus the bump heap; plan R4's predicted cost, now measured). The fallback is another ~3.4× on top.
- `listbuild`/`mono_int` did NOT finish on the wasm arm within the 120 s probe timeout — reported as not-measured, not dropped; likely the 2000-frame depth guard or heap growth on those shapes (a finding, not hidden).
- Every measured arm agreed byte-for-byte with native (the runner fails the pair on disagreement).
