# The JS/WASM backend (osier/mid split) — design, usage, limits

Status: landed on main (arc: U1–U4, W1–W8f, shard, docs, perf, selfhost wiring; merges through
`762d43a`/`9061178`). VAL-REMOVAL V2 wave 1 (`6b042b9`, ledger #929) made the emitters' VALUE
LAYOUT a parameter (`RtLayout.ValLayout` selected at ONE site, `WasmModule.layoutOf`); V3 (`2917c78`)
deleted the val arm, and phase 0 (0.2–0.7) finished the removal — `RtLayout.valLayout` is gone and
`QBE_VALREP` refuses every value. The lane's ONE value model is now the 4-byte tagged word
(`QBE_WORDWIDTH=32`), and a w32 PROGRAM compiles: `word32ProgramRefusal` is deleted (J4/J6 P1) and
`run-elm-gate.sh` proves the model end-to-end with `jsrun`/`jsfallback` rows. Current main also
carries the row-filtered dev gate (`--only`/`--skip` re-landed at `5c66a43` after the cafc843
whole-file-take loss) and `TESTMAIN_FILTER` — the per-landing oracle (ledger #992).

## LANING STATE (2026-12-04, J4/J6 P1 — the gate opened)

- **The flip**: `Mid/WasmModule.elm`'s `compileEntryAt` has no w32 refusal branch; `layoutOf` is a
  SELECTION check (32 → `word32Layout`, every other width refuses by name — the js host has no
  64-bit word, plan F1). The doc block where the refusal lived names the frontier instead.
- **The rows are back, measured**: `run-elm-gate.sh` PHASE 2b compiles the `jsrun` groups in ONE
  batch at `OSIER_BACKEND=js QBE_WORDWIDTH=32` (no `QBE_VALREP`), and each row's stdout must equal
  the SAME `expected/<name>.txt` its native twin checks in that run; `jsfallback` re-runs the same
  artifact through the wasm2js sidecar under `OSIER_NO_WASM=1`. THE REGISTERED SET IS A MEASURED
  LIST, never "every native row": a compile refusal in the js batch kills the batch and hides every
  other verdict (run.js writes no `err ` bundle for a js lowering refusal). Since P2/P3 it holds SIX
  pairs — `nested`, `w32vunit`, `w32biglit`, `w32clos`, `dictbasic`, `setops` — each one measured
  green at `QBE_WORDWIDTH=32` (stdout == its pin, rc 0) at js AND through the wasm2js sidecar. The
  arm's FIRST row also runs the boundary probe (`tools/wasm/w32-boundary-probe.js`, 25/25 since the
  closure port) so the marshalling ABI is a gate row, not a hand step.
  THE SEVEN EFFECT ROWS ARE REGISTERED TOO (the EFFECT-HOST unit fixed the boot seat; the
  HARNESS-PASS unit wrote the rows): `asyncorder asyncpure dirunit fastexec nowunit statplus
  statunit` each compile at `OSIER_BACKEND=js QBE_WORDWIDTH=32` and print their native twins' own
  `expected/<name>.txt` byte for byte, so each is a `jsrun` row with its no-arg `natrun` twin (the
  gate's own resolution rule). Three of them address their inputs REPO-RELATIVE
  (`tests/elm-fixtures/input/dirlist`), which is why the `jsrun` arm runs the artifact from the
  repo root — the native arm's cwd. The set is TWENTY rows today.
- **THE BOOT CONTRACT IS PORTED (2026-12-06, the js-argv unit)**: `__boot` now runs the same two
  runtime seats `Rt.main`'s prologue does — `Rt.boot(mknil)` then
  `Rt.argvInstall(mode, nargs, argv)` — fed by two new host imports `__osier_argc`/`__osier_argv`
  (node's `process.argv.slice(2)` staged as the C `char**`). So `Runtime.argv ()` answers a real list
  inside a js artifact instead of `Rt.value`'s interned-symbol MISS. MEASURED: `""` for no arguments,
  `"alpha|beta|gamma"` for three, rc 0; the full `jsrun` set (ten rows then, twenty now) still green. Also fixed on the
  way: the arena's `malloc` seat reserves the 2-word cell header the runtime writes before a block
  (the JS arena had none, so `Rt.boot`'s first stream cell clobbered the values table's last row).
  The loop's W2 wall is MET. W1 (the manifest's w64 literals) also moved with the w64-literal unit:
  the js lane now emits the entire self-host manifest at w32 in ~60-77 s. What still stops the loop is
  the DOOR — see the loop section below, where W3/W4/W5 are MET and W6 is the wall that stands.
- **THE JS LANE'S ENV READ WAS BROKEN AND IS FIXED (2026-12-06, the JS-DOOR unit)**: `Io.getenv`
  inside a js artifact answered the right LENGTH and NUL BYTES (`PROBE_ENV=hello` -> a 5-char string
  of zeros), so `NativeMain` read `QBE_WORDWIDTH`/`OSIER_BACKEND` as `"\0\0"`/`"\0\0\0\0\0"` and
  refused every door. Cause, ONE place: `Mid.Wasm.Emit`'s w32 heap-cell writer `wordMkValueBytes`
  took its three locals from the state BEFORE `emitExps` (`st.next`) instead of the operands' answer
  state (`st1.next`), so an operand that allocates a temporary — `mkstr(dstW, payload(len2, 0))` in
  runtime.mid's `Rt.getenv` — landed ON `slot`, and the cell's unit 0 became `mknum(len)` (40 for a
  5-byte value) instead of the byte base. Also fixed: `Mid.Js.Emit`'s `$stageWords` held ONE memory
  view across an allocating `$boxVal` (a `memory.grow` detaches it: `TypeError: ... setInt32 on a
  detached ... ArrayBuffer`). MEASURED after: `PROBE_ENV=hello` -> `"5|EQ|h"`; the whole `jsrun`
  set still green; `tools/js-selfhost.sh --wall` pins both halves.
- **The frontier, named** (as-built after the EFFECT-HOST unit):
  (a) THE CLOSURE IS A SCANNED GC CELL FROM CREATION (the closure-fold arc, M1+M2, landed `aad749b`;
  it began as P3's "crossing"). A JS closure's VALUE is the runtime's own tag-6 cell —
  `[desc, arity<<3, handle+1, 0, cap 0..cnt-1]`, with the NEGATIVE host marker at the descriptor's
  word 0 and the descriptor at `body+(4+cnt)*4`, past the counted range — built by `__box_lambda` and
  read back by `__unbox_lambda`, and applied from inside wasm by a host arm in BOTH dispatchers
  (`rt_callN` and the two-range `rt_call2r`, which had none: a boxed closure applied through
  `Rt.apply` used to trap `table index is out of bounds`). THE COUNT WORD IS REWRITTEN to `4+cnt`
  AFTER the allocation, so the collector's walk reads the four fixed words and then the captures AS
  VALUES — that rewrite is what makes the captures collectable, and it is why `$fnIdOf` skips every
  handle id ≡ 6 (mod 8) (1/8 of the ids are burned: body 2 is `handle+1`, and `111` is the runtime's
  reserved dead-body tag the walk dies on). THE JS FUNCTION SURVIVES ONLY AS THE CODE HALF,
  `$fnTab[handle]`: the host's `$mkClosure(g, caps)` builds the cell and roots the captures in a
  TEMPORARY GC frame across its one allocation — LOAD-BEARING, not belt-and-braces, because frames
  mirror a defun's OWN binders, so a nested Lam's capture of an OUTER Lam's capture is in no frame at
  the inner Lam's creation and the new cell is its only root. `$app` roots the CELL in slot 0 of its
  frame (a WORD the walk can mark — the reason the fold moved the VALUE model and not just the
  boxing) with the arguments in 1..n, resolves the code with `$closureFn` (`$fnTab[handle]`) BEFORE
  the arity check, and `$part` builds its cell with the OUTER cell as capture 0. `$bnd` passes a
  closure through unchanged; `$boxVal` boxes a BARE JS function (a `GRef` name) once and passes a
  cell word through; `$unboxVal` returns the CELL WORD — crossing is the identity, with the named die
  kept for a handle that is not in `$fnTab`. THE CAPTURE REGISTRY IS GONE (M2): the roots are the
  frames and the heap.
  The `argv` contract is settled at the VALUE WORD: the block holds 4-byte words (the value stride)
  and the host reads `getInt32(argv + 4*i)` — MEASURED, the old 8-byte store at a 4-byte stride
  answered `arg1<<32 | arg0` for argument 0.
  F2 PLACEHOLDER (NOT LANDED): the handle is PER CLOSURE EVALUATION today, so V8's `$fnIdOf` Map
  reaches its 2^24-entry cap — MEASURED, the self-host door dies at 19,173,963 distinct closures
  (4.5 min, `RangeError: Map maximum size exceeded`). F2 interns a handle per SITE (`g` hoisted to a
  per-site constant, captures read `$capGet(self, k)` from the cell, `__host_call` handed the cell
  instead of the handle); this paragraph is rewritten when it lands.
  (b) THE EFFECT HOST IS PORTED and the seven effect/timing rows RUN (2026-12-06). The trap that
  blocked them was `memory access out of bounds` inside the wasm boot, and it was FOUR defects, each
  found by running one seat further: (i) `Rt.hostInit` sized the host blob at the VALUE stride
  (`33031 * VALBYTES` = 4 at this width) while `struct Host { slots : word[33031] }` is laid out at
  the checker's 8-byte word under every knob, so `evals`/`npoll`/`poll` (264304/804976/804984) sat
  past a 672868-byte allocation — the blob is 804992 bytes at BOTH widths and the whole host family
  addresses slots at `h + 8 + slot * 8` (the value stride stays the stride of VALUE ARRAYS, i.e.
  `Rt.apply-at`'s argument buffer); (ii) `__boot` handed `Rt.hostRun` RAW WORDS where the native
  `Rt.main` passes `mknum(ADDRESS)` of a cell, and `__box_int` is the IDENTITY at this layout (the
  word IS the box), so `payload(progAddrN, 0)` decoded the entry vector as its own first element —
  the boot now allocates an ENTRY cell, stores the entry's value word in it and passes `mknum` of
  both addresses (`<< tagBits`); (iii) `$stageWords` staged constructor arguments raw, so a JS
  function handed to `$con` became `setInt32(addr, fn)` -> NaN -> 0 (`TaskAndThen`'s continuation
  arrived as NIL and the loop died on "apply of a non-function value") — every staged word now goes
  through `$boxVal`; (iv) BOTH host arms of the dispatchers returned the host's VALUE WORD where
  their callers (`Rt.callArity`, `Rt.apply-at`) do `vecload(r, 0)` because a `call_indirect` returns
  the callee's cell — each arm now stores the answer in a fresh cell and returns that. The boot also
  reads the model back OUT of the destination cell (`Rt.main`'s `vecload(modelslot, 0)`); printing
  the cell address printed an untagged word as a number (MEASURED: `9269`).
  (c) 12 StreamRef rows: THE `StreamRef` SEAT IS PORTED (2026-12-07, the
  STREAMREF unit); what still blocks the twelve is the WORKER SHAPE, not the
  stream. `stdin`/`stdout` are not prims — `Mid.FromAst` rewrites the names to
  `StreamRef`s and both backends lower one the same way, `value (symbol name)`,
  the runtime's lookup in the values table `Rt.boot` installs. Two facts that
  the old refusal had WRONG, both MEASURED: (i) the values table IS built on
  this lane — `__boot` runs `Rt.boot(mknil)` (the js-argv unit), so the
  `*stinput*`/`*stoutput*` rows and their code-11 `[fd, flags]` cells exist
  before any program code runs; (ii) a stream needs NO effect loop to be
  CONSUMED — `read-byte`/`write-byte`/`open`/`close` are ordinary served prims,
  so a plain `main : Int` reads and writes both streams (`streamref`: 'S' to
  `stdout`, hello.txt read as a 4-byte-chunk stream, sum 542 — native w64
  `S542`, js/w32 `S542`). The one thing the port DID need was a reach edge: a
  `StreamRef` is a call (`Mid.WasmModule.edges`), and without it the emitted
  boundary call named a seat the compile had not emitted. The twelve fixtures then
  refused at the next seat — every one is a `Platform.worker` program — and
  `Rt.exec-plan` — the worker driver's prim — was SERVED by the `exec-host` unit
  (2026-12-08), which is what the twelve `Platform.worker` fixtures were waiting on:
  the refusal `js: the prim 'exec-plan' is declared by the runtime (Mid.Rt.impls) but
  is NOT served by this compile's wasm module` was STALE AS A REASON even before it
  was removed, because W8f's exec seam already provided every import its closure
  names (`fork` is intercepted to `__osier_spawn`, the pipes are files, waitpid/exit
  status via `/proc`). MEASURED, all twelve LINK and four RUN GREEN: `taskpure` 42,
  `taskseq` 6, `execenv` `"hello|1|/tmp"`, `taskattempt` `"boom"` — registered as
  `jsrun` rows over their existing native twins. The other eight, each with the
  measured verdict: the five pipeline/subshell/redirect rows (execpipe execchain
  execsubchain execbig execnofile) refuse at the host's NAMED run-time seat
  (`… need a real fork or a seekable fd, and one wasm instance has neither …
  [seat: __osier_spawn]`, rc 1) because the synchronous prim runner forks a plan
  with its own dup2 wiring and the exec seam hosts the single-command leaf only;
  `execglob` runs and DIVERGES (the `.`/`..` dirents are missing — the host
  `readdir` seat, not exec); `execmal`'s malformed-plan HALT is lost (rc 1, no
  output, where native prints `qbe-rt: qbe-rt: halt (a Mid prim reached its halt
  arm)` — the decode's `rawcall rt_halt` is retargeted to `Rt.halt` on the NATIVE
  lane and to a silent `process.exit(1)` by the js host seat, a gap every halt arm
  on this lane shares); `readfile` MATCHES on both streams but its pin is the 2>&1
  combination and the `jsrun` arm compares stdout only.
  (d) the 3 int-literal refusals (arraybasic arraystress bitwise) are NOT the i32 band any more: the
  fixture spells `4294967295`, outside `[-2^31, 2^31)`, i.e. an Int the 4-byte word cannot represent
  at all — refused by name and correctly so. `fdstream` compiles and runs and dies in the host's
  `write` seat with `EBADF` (the runtime hands it a stream word that is not an OS fd), a host-seat
  gap at any width.
  (e) THE TWO w32 CORRECTNESS DEBTS ARE CLOSED (P2): `RawWordLoad`/`RawWordStore` read the IR's
  `unit` (rows `w32vunit`, `w32biglit`), and the [2^28, 2^31) Int literal boxes to a code-13 cell
  (`$boxedInt`) instead of crossing as a raw integer.
- **The sweep is P4's and is still OWED**: the measured list above is the SET; re-registering the
  rest of the 113 + 8 (and the rows added since) is the sweep unit, which owns
  `tools/wasm/w32-sweep.sh` and the row list. Nothing here may be widened by hand: register only
  what a measurement calls MATCH, at js AND through the sidecar, over a green native twin.
- **Per-landing protocol**: touched rows + `--emit-check` + the probe; the sweep only when the row
  set widens; TestMain full is ORCHESTRATOR-ONLY (ledger #1156).

## LANING STATE (2026-11-30, for the consolidation — SUPERSEDED by the 2026-12-04 block above)

- **Lane owner**: the `javascript` agent (js/wasm lane). Queue: V2 WAVE 2 only (below).
- **V2 wave 1 LANDED** (`6b042b9`; worker w434, review node `handoff-jsbackend-v2w1-review`,
  OK-TO-LAND 0 blockers): J1 knob plumbing (js+word+32 admitted; js+word+64 refuses by name —
  BigInt parked, plan F1; js+val unchanged and byte-identical); J2 layout parameterization of
  `Wasm/Emit.elm` (every cell constant via `cellOf`, tags via the record) + a validating 96-byte
  word32 probe module (`OSIER_WORD32_PROBE` seam); J3 `Js/Emit.elm` layout-derived shims, Int
  literals at 32: [-2^28, 2^28) fixnum n*8, [-2^31, 2^31) boxed i32, outside refused by name; +5
  red-first TestMain rows (1694 at the landing).
- **V2 wave 2 (J4–J7) PARKED** — blocked on the VAL-REMOVAL collector arc: U1c-2b/2bfix/3b/3c/3d
  found and fixed the w32 scavenger/sweep/con-args-staging defects; U1c-3d (w485) removed the
  fail-closed dies and staged the con/closure args in rooted C-heap blocks (`stageCHeapValues`,
  emitter-only, w64 emit unchanged by construction). J4 = the actual word32 value-model port
  (boundary marshalling, `__boot` printer, statics, `Unsafe` arms at 4 bytes) + the behavioral
  sweep vs the live val arm (oracle: byte-identical per step; wave 1's emit-shape oracle
  retires); J5 wasm2js fallback re-proof (export keys, i64→i32 type tables); J6 jsrun/jsfallback
  re-registration (the rows were DROPPED by V3, `2917c78` — re-pin them onto the word32 emit); J7
  DONE by V3 (run.js refuses val by name). J4's brief must also carry the
  safepoint-discipline audit (ledger #952): a Value live only in an i32 LOCAL across a collect
  seat is the wasm analog of the QBE spill-slot hazard class.
- **Per-landing protocol** (owner, ledger #992): `--only <ERE>` + `TESTMAIN_FILTER` + corpus +
  interp; the sweep (180 rows) added whenever the value model moves; full matrix at milestones
  only (wave 2's landing, J6, V3, seat-flip batches). TestMain integrity rule (ledger #1026):
  after any merge, diff merged files for untouched regions AND grep `assertions passed` — a
  crashed wrapper has an empty FAIL list.
- **In-flight**: none. No workers, no worktrees.

## LANING STATE (2026-12-03, orchestrator2 — supersedes the block above where they disagree; itself SUPERSEDED by the 2026-12-04 block: the program gate is OPEN)

Main tip: `e5324b3`. TestMain **All 1803**; interp 87/0; gate 592 rows.

- **J4 progress this arc** (all landed; the w32 PROGRAM gate stays CLOSED, refusal names what remains):
  - **F1, the `rt_glob` data-symbol arm** (`06193d7`, w557+w563): `globDataAddress` resolves the one data symbol at the word layout, `needsCells` takes the word layout as a trigger; the measured correction: `hostCellsBytes` stays 8-byte worded at BOTH layouts (the runtime globals text is machine-word `wload`/`wstore`; sizing the wasm block in `wordBytes` would put the intern table past the block's end).
  - **The boundary ABI** (`a4392e8`, w564): `wordHelperFunc` — the w32 twins of the whole `__box_*`/`__unbox_*` marshalling surface (closure helpers TRAP fail-closed); `shimWord32` gains `$stageWords`/`$stageZ`/word-correct `$mkstr`/`$sym`/`$con`/`$boxedInt` (the i29 scale + named `$die`); `boundaryBoxText` splits the shared box/unbox block. Proved 22/22 by the boundary probe; seven bytecode defects caught by the probe (recorded in the result node — the header KIND code is the MODULE constant, not the instance tag field; negative i32 immediates need signed LEB; a word-arm vector's length is the header count word).
  - **The arms** (`0c540f0`, w567+w569; + `d0e295c` the two fixes the harvest missed): `wordTagIs`/`wordPayload`/`wordField32`/`wordMkValue` + `gcAllocCoreWord`/`collectCore`/`gcInitCore`, `RawVecBody/Len/StrByte/Load/Store` (RawVecLoad reads the element's VALUE), `RawStrByte`'s slot discipline, `emitStaticCell` takes the MODULE kind code (a w32 symbol cell's header was kind 1 = string), `emitMatch`'s tests wrap `$cond` (a JS-side value IS the word; every non-zero number is truthy — the first case alt was always taken). MEASURED frontier: every 0-arity natrun row compiles+instantiates at w32; sample sweep 13 pass / 5 diff / 4 cfail.
  - **The durable probe** (`53ebb21`): `tools/wasm/w32-boundary-probe.js` + `tools/wasm/README.md` — 22 properties, mutant-verified, the artifact recipe while the gate is closed.
- **REMAINING (the queue, in order — handoff-jswave2c-result is the work list)**: (1) the float printer (`3.5` renders `"4.0"`; values compare correctly); (2) the ~10 rows trapping at the kind-0 read (candidates: `__allocVector`'s val-shaped zero-fill stride, `mkval(code, allocvec(n))`); (3) the two closure seats (the w32 body layout is read and recorded: `[desc, arity*8, caps+1, cnt*8]`, `apply-at`'s `payload32(cN,1)/8`; the host marker's polarity is UNPROVEN — they trap fail-closed); (4) THEN the 175-row natrun sweep, and only when it is green the `word32ProgramRefusal` flips (J6 re-registration at the end). The trap-site instrument (scratch: every w32 trap arm stores its site id into MEM0) named RawStrByte in one run — reuse it.
- **Per-landing protocol**: touched rows + `--emit-check` + the probe; the sweep ONLY at the end; TestMain full is ORCHESTRATOR-ONLY (ledger #1156).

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
OSIER_BACKEND=js QBE_WORDWIDTH=32 QBE_ENTRY=<Mod>.main node run.js <input.elm> [input2.elm ...] out.js
node out.js            # wasm path
OSIER_NO_WASM=1 node out.js   # wasm2js fallback sidecar path (needs tools/wasm/wasm-fallback.sh run first)
```

V3 (VAL-REMOVAL, `2917c78`) deleted the val arm and phase 0 (0.2–0.7) finished the removal:
`QBE_VALREP` refuses EVERY value at run.js — `=val` with the deletion sentence, `=word` with the
knob-is-gone one — `RtLayout.valLayout` is deleted, `Mid.Rt`'s splice has no arm parameter left,
`QBE_WORDVAL` is gone from the driver, and the suite's base runtime is the word arm (the 325 rows
that only observed the val arm were cut). So the lane has ONE representation and nothing selects it:
`OSIER_BACKEND=js QBE_WORDWIDTH=32` compiles a PROGRAM (J4/J6 P1 deleted `word32ProgramRefusal`),
and the gate's `jsrun`/`jsfallback` rows are registered again against it. The set is a MEASURED
list and starts at ONE pair (`nested`); everything the w32 model does not do yet is named in the
2026-12-04 laning block above and in the gate's registration header — a row is added by measuring
it green, never by hand.

## The self-host dev loop (js-first) — `tools/js-selfhost.sh`

Design (owner, todo #22): the cost a compiler change pays is ONE `emit₁` of
`selfhost/manifest.json` plus a run of the compiler's own doors. `emit₁` is node's `run.js --batch`
over the tracked sources, so the artifact that boots the loop is Osier-compiler-EMITTED from them,
never elm-built (`compiler.js` is only the driver the emit runs on). The js lane is the target door
runner: `node <artifact> --js <fixture> <out>` then `node <out>`, compared against that fixture's own
native pin. The native QBE lane stays the MILESTONE oracle (`tools/qbe/qbe-selfhost.sh`, the `.ssa`
fixed point), not a per-change cost.

`tools/js-selfhost.sh` runs both halves — `--lane js` (default) and `--lane native --emit` (the same
emit → qbe → cc, then the same doors) — over a door set that defaults to the FIVE single-source gate
rows with both a js-lane measurement and a native pin (`nested w32biglit w32clos dictbasic setops`;
the entry key is read from each fixture's own `module` line, never hand-copied). Two rows of that
registration are excluded by their own shape, not by preference: `w32vunit` is a `runmid` row whose
group also carries `W32VUnitMid.mid` (a single-fixture door refuses `unknown name: W32VUnitMid.el` —
MEASURED), and the four `sh64*` rows pin the 64-bit shift shims rather than the word boundary. A
door the lane REFUSES BY NAME is reported REFUSED, not FAILED (frontier (c)/(d) above; `StreamRef` itself
is ported and `exec-plan` is served, so a worker door now reaches the exec seam's own seat refusals). Exit: 0 the selected doors PASSed, 1 a door disagreed with its
pin, 3 a lane wall (the emit refused, or every selected door stopped on one of the lane's own
sentences — per DOOR, and today the GC heap's 30 MB ceiling), 2 tooling. `--wall` pins the two things
that HOLD — W1 the emit completes, W2 an artifact is handed its argv AND reads its environment — and
fails the moment either regresses.

THE LANE'S STATE, MEASURED 2026-12-08 on main `6f37062` (the closure fold's
F1/F2 landings; 32 cores): the loop RUNS end to end and still stops on a wall
the compiler has — not on the script's plumbing. `--only '^(nested)$'` emits the
manifest in 134.8 s (9,344,546 B artifact) and the door then runs ~5m40s into
the self-hosted compile (8m10s for the whole run) before dying on the GC heap's
own 30 MB ceiling; the script exits 3 naming the door AND the class:
`nested: GC heap ceiling (midgc): qbe-rt: midgc: out of memory: heap at its
ceiling of 30 MB (initial 30 MB)`. W3, W4 and W5 are MET (below), and the wall
that replaced them has MOVED twice since it was first measured (2026-12-07:
`wasm: stack depth exceeded` at 0.79-0.81 s): see (W6), which is the arc's
history and today's class.

REGRESSION NOTE (2026-12-06, the JS-DOOR unit, MEASURED): the ten `jsrun` rows were compiled and
run at `OSIER_BACKEND=js QBE_WORDWIDTH=32` through `tests/elm-fixtures/run-elm-gate.sh --only
'^(nested|w32vunit|w32biglit|w32clos|dictbasic|setops|sh64shr|sh64cnt|sh64shl|sh64sign)$'` AFTER the
two fixes above (the slot collision and `$stageWords`). Verdict: `PASS=21 FAIL=0` — the ten native
twins, the ten `jsrun` rows (`nested 7`, `w32vunit 160`, `w32biglit 300000000`, `w32clos 42`,
`dictbasic -1956`, `setops 168`, `sh64shr 32768`, `sh64cnt 1`, `sh64shl 8192`, `sh64sign 3`) and the
`nested` `jsfallback` canary, 65.6 s. The js artifacts are what those two fixes change, so this is the
arm they could break.

MEASURED 2026-12-06 on this tree (32 cores; loadavg 0.2–1.4; the js emit run four times, 58.8–60.2 s),
except the js cells marked †, re-measured 2026-12-08 after the closure fold:

| stage | native lane | js lane |
|---|---|---|
| `emit₁` | 186.5–192.5 s → 96,552,097 B `.ssa`; `qbe` 46–47 s → 107,624,489 B `.s`; `cc` 5 s → 26,613,496 B compiler | **134.8 s → 9,344,546 B artifact** † (W1 is gone; 58.8–60.2 s → 6.0 MB was the pre-fold size) |
| one door (`nested`) | 89.6–93.3 s (504,016 B artifact; `7` = `expected/nested.txt`) | reaches the door and stops on the lane's own wall: 134.8 s emit + ~5m40s door, exit 3 † (W6, the GC heap's 30 MB ceiling) |
| the default five doors | 463.3 s (91.4–94.0 s each; PASS=5 FAIL=0) | not reachable (W6 stops every door the same way) |
| one change → a compiler → one door | **332.2 s** (`--lane native --emit --only '^(nested)$'`) | — |
| one change → a compiler → the five doors | **702.1 s** (238.8 + 463.3) | — |

THE LOOP'S PLUMBING IS DONE, AND ITS DOOR STILL STOPS — on a wall the compiler has. The walls were
found one at a time (the arena pin temporarily, the stack rung by rung) and W1-W5 are now closed; each
paragraph below records the wall, and (W6) is the one that stands today.

(W1) **MOVED** (the w64-literal unit, e5b70d7): the js lane EMITS the whole self-host manifest at
w32. `tools/js-selfhost.sh --wall` pins the emit and fails the moment it refuses again.

(W2) **MET** (the js-argv unit + this one) — A JS ARTIFACT IS HANDED ITS ARGV **AND READS ITS
ENVIRONMENT**. The argv half: `__boot` runs `Rt.main`'s boot contract (`Rt.boot(mknil)`,
`Rt.argvInstall(mode, nargs, argv)` — runtime.mid:10187/:10239) with `argc`/`argv` from the host's two
imports `__osier_argc`/`__osier_argv` (node's `process.argv.slice(2)`, staged as the C `char**`
`Rt.argvGo` walks). The env half is this unit's: `Io.getenv` used to answer the right LENGTH with NUL
bytes, so `NativeMain` read `QBE_WORDWIDTH` as `"\0\0"` and refused every door. The cause was ONE
place — `Mid.Wasm.Emit`'s w32 heap-cell writer `wordMkValueBytes` took its locals from `st.next`
(the state BEFORE `emitExps`) instead of `st1.next` (the operands' answer state), so an operand that
allocates a temporary landed ON `slot`: `mkstr(dstW, payload(len2, 0))` (runtime.mid's `Rt.getenv`)
built a cell whose unit 0 was `mknum(len)` (40 for a 5-byte value) instead of the byte base. Fixed,
plus `Mid.Js.Emit`'s `$stageWords`, which held one memory view across an allocating `$boxVal` (a grow
detaches it). `--wall` pins both: argv `""`/`"alpha|beta|gamma"`, env `"5|EQ|h"` for
`PROBE_ENV=hello`.

(W3) **MET** (the W3 unit, 56a7973) — THE JS HALF HAD NO SELF-TAIL REWRITE FOR A LIFTED LOCAL
FUNCTION. `Mid.Js.Emit`'s tail emitter accepted a BARE `GRef` head applied at exactly the defun's
arity; a local function lifted out of a `let` closes over its free variables, so its calls were
emitted `$app($app(go, [s]), [start, i, acc])` — three arguments against an arity-4 defun — and NEVER
became the in-frame loop the defun's `while (true)` wrapper exists for. `Mid.RtLang.Ast.splitLines`
over runtime.mid (707,791 B, one JS frame per 8 bytes = 88,474) was therefore 88,474 non-tail frames:
MEASURED before the fix, 256 MiB of `--stack-size` still died (`js/wasm: stack depth exceeded`), 1 GiB
got past it, 2 GiB is a V8 fatal (`Check failed: IsOnCentralStack()`). The script therefore ran the
artifact as `ulimit -s unlimited` + `node --stack-size=1048576` + `OSIER_JS_STACK_DONE=1` (the emitted
driver re-execs to its OWN pinned 8192 KiB `stackKib`, so the caller has to own the budget).
THE FIX: `emitTail` FLATTENS the `App` spine first (`spine`, `Mid.Qbe.Lower.spine`'s rule — a nested
`App` is the raw tree's curried application and `NoTail` is transparent), then applies the unchanged
saturation test, so the lifted helper's self-call is the loop it already was on the native lane;
`emitSelfTail` now refuses a length mismatch instead of silently truncating the blit.
`liftselfloop` is a `jsrun` row, so the rewrite is a gate row and not a doc sentence. The 1 GiB stack
pin is a MARGIN now (MEASURED 2026-12-07: the door's wall then arrived in 0.81 s at the artifact's own
8192 KiB and 0.79 s at 1 GiB, the same sentence — a wall since replaced by the GC heap's ceiling,
(W6)), and `JS_SELFHOST_STACK_KB` overrides it.

(W4) **MET** (the GC arc's U4) — THE PINNED 64 MiB ARENA WAS A NO-COLLECTOR CEILING. The wasm arena
was the monotone bump heap with NO collector (`Rt.collect` a documented no-op), pinned at
`Mid.Wasm.Emit.pinnedMaxPages = 1024` pages. MEASURED before the collector, by laddering ONLY that
constant (and putting it back): at 64 MiB the door died on the ceiling (`wasm: out of memory: the bump
heap reached the 65536 KiB ceiling`), at 128 MiB it ran 63.9 s and died on the ceiling again, at
256 MiB it got past the compile. `pinnedMaxPages` was deliberately NOT raised — its own comment said a
pin that is exhausted is the COLLECTING-GC unit's signal — and that unit landed:
`Mid.Wasm.Emit.synthesizedKeys` no longer replaces `Rt.gcAlloc`/`Rt.collect`, both lower from their
runtime.mid trees, and only `Rt.gcInit` stays a lane thunk. The pin is still 1024 pages; it is a
budget again, not a wall, and the door no longer stops on allocation at all.

(W5) **MET** (the width-aware bound) — `ParserFast.maxExactInteger` WAS 0 AT w32, THE WALL THE LOOP
WAS BUILT TO FIND. The w64-literal
unit respelled the bound as `67108864 * 134217728` (2^26 * 2^27) so the LITERAL fits a 4-byte word;
the VALUE is 2^53, and 2^53 mod 2^32 = 0. With the arena and the stack out of the way the self-hosted
w32 compiler therefore refused every positive integer literal, its own runtime first:

    -- SYNTAX PROBLEM ---- runtime.mid:857:22
    integer literal `256` at row 857 column 22 cannot be represented exactly: it is above the
    largest integer this frontend holds exactly (0)

(`frames : HostFrame[256]`, runtime.mid:857.) So the w32 manifest EMITTED and the emitted compiler
could not parse. THE FIX LANDED: the bound is decided by ARITHMETIC rather than by a constant —
`if 2147483647 + 1 < 0 then 2147483647 else 67108864 * 134217728` (`ParserFast.elm:2517`), so w32
answers the positive i32 half and w64 is unchanged.

(W6) **THE WALL THAT STANDS, AND THE TWO IT REPLACED: THE GC HEAP'S 30 MB CEILING** (as of
2026-12-08; this paragraph is the arc, so read the dates). The wasm half's 2000-frame NON-TAIL budget
(`Mid.Wasm.Emit.stackLimit`) was the wall when this section was written: MEASURED 2026-12-07,
`tools/js-selfhost.sh --only '^(nested)$'` emitted in 75.3–77.1 s and the door died on
`wasm: stack depth exceeded` in 0.79–0.81 s — the emitted program's own budget, so no `--stack-size`
moved it. The GC arc's U4 made the mid heap COLLECTED, and the class moved to the collector's own
budget: w749's door died on `qbe-rt: midgc: out of memory` (heap at its ceiling of 30 MB, live == the
ceiling) at 5.75 s. The closure fold then put V8's `Map maximum size exceeded` in `$fnIdOf` in its
place (w755: 19,173,963 distinct closures at 4.5 min — the pre-F2 handle cap), and F2 made the HANDLE
THE SITE (w756/w758), which removed that cap. TODAY, MEASURED 2026-12-08 on main `6f37062`: the emit
takes 134.8 s, the door runs ~5m40s into the self-hosted compile, and it dies with exit 3 on

    qbe-rt: midgc: out of memory: heap at its ceiling of 30 MB (initial 30 MB)

THE CLASS IS THE HEAP'S BUDGET — not the stack's (W3 moved it, and no `--stack-size` moves
`stackLimit`), not the bump arena's (W4), not the C heap's (the cheap-lifetime bullet below). A door
that stops on a sentence in `lane_wall_name`'s table is reported as a LANE WALL with the door's NAME
and its class (exit 3), never as a door that disagreed with its pin; a death that matches NO class on
that table is not a lane wall, and the loop keeps saying so. Which unit moves the ceiling is not this
doc's call: it names the class, not the fix.

THE `~100 s` CLAIM (w608-era: 3057 s native vs 100.3 s node, ledger #887) still holds for the EMIT and
is re-MEASURED 2026-12-08 on this tree: 134.8 s for the whole self-host manifest at w32 (9,344,546 B
artifact — the manifest grew with the closure fold, so the 2026-12-06 75.3-77.1 s is history) against
the native lane's 186.5–192.5 s on 2026-12-06. NO js DOOR REACHES A VERDICT: the door runs ~5m40s into
the self-hosted compile and dies on the GC heap's 30 MB ceiling (exit 3, (W6)), where the native door
takes 89.6–93.3 s to its verdict — so the native loop's 332.2 s (one change → a compiler → one door)
is still the number to beat, and the two loops are not comparable until the ceiling moves.

## Architecture

- `Main.elm` has one `backend` flag; the js arm calls `Mid.WasmModule.compileEntry`, which splits the
  program: front-end defuns → `Mid.Js.Emit`, the reached mid half (runtime + user `.mid`, via the
  QBE lane's own `loadUserMids`/`spliceSurface`) → `Mid.Wasm.Emit`. The emit port stays strings; the
  wasm rides as base64 in the artifact. `run.js` needed no change for the payload.
- **Boundary**: every reached mid defun is exported by key; JS calls `wasm.exports[key](...)` with
  values as i32 pointers into wasm linear memory, boxed/unboxed by wasm-exported `__box_*`/
  `__unbox_*` helpers. Wasm owns the heap (bump arena; the JS side does box→call→unbox→`__reset` per
  call, but `__reset` is a NO-OP since wave 2d: the arena is MONOTONE, because a callee can store a
  per-call box in an immortal runtime object, so **a box DOES outlive its call**). `__malloc` still
  advances the immortal C-heap floor, which is now write-only. The mid runtime's collector runs on
  this lane since the GC arc's U4 (`Rt.gcAlloc`/`Rt.collect` lower from their runtime.mid trees), so
  the pinned 64 MiB is a budget the collector manages rather than a ceiling that ends the program;
  `osier_out_of_memory` still makes an exhausted C heap one named line (exit 1), never corruption.
  A JS closure IS a tag-6 cell from creation and its body names its `$fnTab` handle (crossing is the
  identity: `__unbox_lambda` reads the handle back, `$unboxVal` returns the CELL WORD), and the
  synthesized `rt_callN` dispatchers' `fn < 0` branch forwards to the `__host_call` import, which
  re-enters JS (`$app`) and roots the resolved cell in slot 0 of that call's frame. The reverse
  direction (wasm closure called from JS) works through the function table + `call_indirect` (W8b).
- **Boot**: the wasm module's `__boot` calls the osier entry through the `__osier_entry` import,
  runs the effect loop (`Rt.hostRun`, seeded from W8e) when the entry is a Program (classified by the
  runtime's own `Rt.hostIsProgram`), and prints with the runtime's own `Rt.printValue` in wasm — no
  JS copies of runtime behavior remain (W6b deleted the last shim seats; the sweep was byte-identical
  before/after the deletion).
- **Exec seam** (W8f): `rawcall fork()` (a `RawCallExtern`) lowers to an `__osier_spawn(argc, argv)`
  import — node `child_process.spawn` with a real pid, pipes as unlinked temp files, `waitpid` via
  `/proc/<pid>/stat`, `poll` in 2 ms `Atomics.wait` slices; the child arm (`dup2`/`execvp`/`_exit`)
  is compiled but unreachable. Pipelines/subshells/redirects refuse by name at run time.
- **Heap policy** (W8d; the collector is REAL since the GC arc's U4 and the C heap has a LIFETIME
  since the cheap-lifetime unit): `Rt.gcAlloc`/`Rt.collect` lower from their `runtime.mid` trees into
  every artifact, so the mid heap is collected and `pinnedMaxPages` is a budget it manages. The
  **C heap** — the `__malloc` floor the `malloc`/`free` seats, the host's staging blocks, `argv` and
  a defun's raw cells come out of — is bounded by TWO lifetimes: a `RawAllocN` block (a
  loop-carried word local's auto-cell, `Stat`/`ReadBlk`/`Exec` struct locals) is carved from the
  defun's own **module frame** (above its scanned slots, addressed through the header's `live` word),
  and a runtime `malloc` is reclaimed by a **host-side exact-size free list** behind the `free`
  seat, so the read buffers and grown line/exec buffers the runtime frees are recycled instead of
  leaked. Nothing else is reclaimed, and that is enough: at the self-host door's 5.5 s death the
  ledger was 73.2% the scan loop's auto-cells, 21.9% runtime mallocs the runtime itself freed, 4.9%
  never-freed blocks. Memory max is pinned at 1024 pages (64 MiB = the native arm's `QBE_HEAP_MB`
  default; census peak of the effect rows was 8,128 B). Exhaustion is loud: `osier_out_of_memory`
  import → the seat's census line (`malloc`/`freed`/`reused`/`live`, count and bytes) plus one
  stderr line, exit 1 (the old dropped `memory.grow` result is now bounds-checked).
  `OSIER_JS_NOFREE=1` keeps the accounting and stops the reuse — the A/B switch that puts the old
  immortal heap back on the same artifact when a wrong answer needs attributing.
- **The C heap's lifetime, after the cheap-lifetime unit (MEASURED, w747)**: the seat's census at
  the door read `malloc 22/1,079,640 B freed 296/3,678,680 B reused 290/3,416,304 B live
  16/817,264 B` (298 of the runtime's malloc calls are answered by reuse), and THAT UNIT's door no
  longer died on the C heap: it died on the GC heap's own ceiling (`qbe-rt: midgc: out of memory`, at
  `__c_cursor() == 1,163,272` against a frame base of 16,853,112), which is the same CLASS as today's
  wall — the pre-F1/F2 closure-handle cap stood in between, and (W6) is the arc. MEASURED 2026-12-08:
  the door dies on `qbe-rt: midgc: out of memory: heap at its ceiling of 30 MB (initial 30 MB)`
  ~5m40s into the compile. The C heap is not what ends the door, and the census is how that is known.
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
one named stderr line + exit 1. The gate pins one `jsfallback` row per registered `jsrun` row (the arm re-runs the SAME artifact, so
the two cannot drift), plus — on the arm's first row — a liveness check that with the sidecar ABSENT
the artifact refuses loudly instead of silently taking the wasm path.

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
  all fixed in Osier-subset). ELM-INDEPENDENCE P-a WIRED THE DOOR: `selfhost/NativeMain.elm` now
  imports `Mid.WasmModule` and carries a `--js` arm, so the native compiler emits js artifacts
  itself. The seed grew 84,147,249 -> 95,649,796 B doing it, because the js/wasm half is now
  REACHABLE from `NativeMain.main`. P-b MADE THE DOOR GREEN (MEASURED, P-b): the w32 artifact
  `elmc --js` writes for `nested` is now 485,372 B against the node lane's 485,364, its wasm
  module VALIDATES, `node <artifact>` prints `7`, and `tools/wasm/w32-boundary-probe.js` passes
  25/25 on it — the probe's first run on an ELMC-BUILT artifact (it had only ever seen node-lane
  ones). 249 of the module's 250 function bodies are byte-identical to the node lane's; ONE
  differs by 4 bytes, and the difference is a NODE-lane defect, not a native one: the packed
  8-byte string chunks of the well-known symbols (`string`, `number`, `symbol`, `append`) are
  emitted by the node lane as e.g. `0xFFFFFFEE69727473` (the text's first four bytes, then
  garbage) where elmc emits `0x0000676E69727473` — the text, packed correctly.
  THE SEAT OF THE P-a RED, corrected: it was NOT `i32c`'s unsigned clamp. `Bin.s64`'s residue was
  `modBy 128 n`, which is FLOORED under elm/core (the node lane) and TRUNCATING under the selfhost
  Prelude (Prelude.elm:856-858, pinned by `s4w`), so the native lane emitted a raw negative "byte"
  for every negative constant and the base64 writer turned it into the wrong one. `Bin.lowBits`
  now shifts a negative residue into [0,128) with `//`/`modBy`/comparison only, and `i32c` uses the
  SAME signed encoder as `i64c` (it was `Bin.u32`: a constant in [64,128) was written as one byte
  whose 0x40 bit reads back NEGATIVE, and one >= 2^31 emitted an immediate whose SLEB decode is
  negative — 177 of the node lane's own function bodies were carrying such constants, which is why
  its artifact moves 316,311 -> 317,529 wasm bytes). `OSIER_WORD32_PROBE=1` is a NATIVE-lane
  instrument now (`selfhost/NativeMain.elm` reads it and writes `WasmModule.word32ProbeModule` as
  base64, run.js's own shape): one elmc invocation, no compile.


## Records

Memory chain: `handoff-jsbackend-ctx` → `handoff-jsbackend-plan` (REV 1–4) →
`handoff-jsbackend-plan-review` → `handoff-jsbackend-wasm-plan` → per-unit `handoff-jsbackend-*`
(U1–U4, W1–W8f, shard, v2w1) result nodes; the VAL-REMOVAL arc lives in `VAL-REMOVAL.md` (doc
store) + `handoff-jsbackend-wordport-plan` (REV 3, the J1–J7 plan) + `handoff-valremoval-*`
(MLTon's units). Key ledger rows: #524–#793 (the original arc), #828 (w32-first decision),
#929 (wave 1 landing), #992/#993 (the per-landing protocol), #952 (the wasm safepoint coupling),
#1007 (--js-only retired, superseded by the row filter), #1026 (TestMain integrity), #1029
(F12 review + the --only loss). Sweep oracle: the 180-row no-arg natrun set through the js/wasm
arm; final state 154 MATCH / 26 REFUSE / 0 DIVERGE (the 26 refusals are named: staging
type errors, exec-redirect plans; `StreamRef` left that list when its seat was ported). Lane docs of record: this file + `handoff-jsbackend-v2w1-ctx`
(wave 1's brief, the wave 2 material) + `handoff-jsbackend-v2w1-result` (wave 1's full record).

## Perf vs native (measured 2026-11-28, tools/bench/osier-bench-js.sh, median of 3, arms alternated, host load 2.09/32 cores — a shared box, so treat ratios as indicative)

| program | native ms | wasm ms | ratio | fallback ms | ratio | js artifact | wasm module | fallback sidecar |
|---|---|---|---|---|---|---|---|---|
| nestagg | 100 | 10507 | 105× | 35646 | 356× | 267,625 B | 154,558 B | 9,492,354 B |
| numloop | 9 | 1586 | 176× | 8065 | 896× | 260,761 B | 150,401 B | 9,256,809 B |

- Compile time is the js arm's win: 1.1–1.7 s vs 3.0–4.2 s for native qbe+cc per fixture (js total 5.1 s vs native 13.1 s over 4 fixtures); the wasm2js sidecar build costs 8–10 s per fixture.
- Runtime: the wasm arm is ~100–180× slower than native on compute-heavy fixtures (boundary box/call/unbox per prim plus the bump heap; plan R4's predicted cost, now measured). The fallback is another ~3.4× on top.
- `listbuild`/`mono_int` did NOT finish on the wasm arm within the 120 s probe timeout — reported as not-measured, not dropped; likely the 2000-frame depth guard or heap growth on those shapes (a finding, not hidden).
- Every measured arm agreed byte-for-byte with native (the runner fails the pair on disagreement).
