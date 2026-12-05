# tools/wasm — the wasm lane's instruments

Two files, two jobs:

- `w32-boundary-probe.js` — **the w32 boundary-ABI probe**: instantiate a
  width-32 artifact's embedded wasm module and exercise its `__box_*` /
  `__unbox_*` exports directly (the marshalling surface `Mid/Wasm/Emit.elm`'s
  `wordHelperFunc` emits, landed with J4's boundary ABI in `8f9468f`). This is
  the file below.
- `wasm-fallback.sh` — the wasm2js no-WebAssembly sidecar. Its own header is the
  spec (the two i64 conventions, the mangled export keys and the check against
  wasm2js's own table, the `--dealign` requirement); `docs/js-backend.md` §The
  wasm2js fallback is the summary. Not this file.

## The w32 boundary probe

```
node tools/wasm/w32-boundary-probe.js <artifact.js>
```

`<artifact.js>` is a whole artifact (the generated host) built at
`QBE_WORDWIDTH=32` — the probe reads `var $wasmB64 = "…"` out of it, decodes the
module, stubs every import with the signature from the module's OWN type section
(so no stub has to be maintained), instantiates it, and calls the exports. It
needs no network, no compiler, and **no gate flip**: it consumes an artifact that
already exists. Producing one is the next section.

Exit: `0` all 22 properties pass · `1` a property failed, the artifact is not
probe-able, or the module does not export a needed name (the line names which
names are missing, because "no J4 boundary ABI" and "val-layout artifact" have
different remedies) · `2` usage / no such file.

**The 22 properties**, each on its own `ok`/`FAIL … (got …)` line:

| group | properties |
|---|---|
| immediates + fixnum (8) | `__unbox_tag(0)=0`, `__unbox_tag(3)=3`, `__box_int` is the identity of the word, `__box_bool(1)=tagTrue 3`, `__box_bool(0)=tagFalse 4`, `__box_nil=tagNil 2`, `__unbox_int(fixnum 56)=7`, `__unbox_bool(3)=1 and (4)=0` |
| cons (4) | the word is a tagged heap pointer (`w & 7 = 1`), header kind code 4, header scan bit 1, body words 16 and 24 back through `__vec_get` |
| host-staged vector (3) | header kind 10, `__unbox_len = 3` (the header's COUNT word, not a body unit), element 2 copied through |
| string (3) | body unit 0 = the staged byte pointer, body unit 1 = the byte length, header kind 1 / scan 0 |
| float (2) | f64 bits round trip 1.5, header kind 12 / scan 0 |
| boxed int, code 13 (2) | a code-13 box reads as a heap word, and `__unbox_int` returns its raw i32 (not `>> 3`) |
| fail-closed closure (1) | `__unbox_lambda` TRAPS — see "The fail-closed closure traps" |

**THE MUTANT DELTA IS THE POINT OF THE NAMED LINES.** The probe was built by the
unit that landed the ABI (`handoff-jswave2b-result`), and its discrimination was
measured on two mutations of the emitter in one build: (A) `__box_vector` stops
writing the header count word, (B) `__unbox_int`'s two shape arms swapped. Result:
exactly three lines go red and 19 stay green — `__unbox_int(fixnum 56) = 7 (got 0)`,
`vector unbox_len = 3 (got 0)`, `__unbox_int reads the boxed i32 (not >> 3) (got
9148)`. A property that moved under an unrelated mutation would be noise, and a
bytecode defect that no property catches is the reason this file exists at all.

MEASURED 2026-12-02 with THIS file, both artifacts rebuilt from current main
(`a4392e8`): `PROBE PASS 22/22` on a clean build (module sha256 `91e5449b…`), and
`PROBE FAIL 3/22` — the same three lines, 19 green — on a FRESH build of those two
mutations (module sha256 `acc23977…`; A is the deletion of
`Emit.elm:2137`'s `store32 (countWord 2) …`, B is the swap of `ifShape`'s two arms
at `:2181-2183`). Both mutations were reverted and the tree re-verified afterwards,
so the durable copy reproduces the pass AND the named delta from a source tree this
unit can point at, not only from the scratch artifacts the unit that built it left
behind.

`handoff-jswave2b-result`'s own measurement of the same pair (on the 121-line
scratch probe) answered the same three lines and the same `19 of 22`, and its
count of "22" is of DISTINCT properties: two `ok` calls in the original file were
the two branches of the closure-trap assertion, which this file folds into one
property so that the summary line and the property count agree.

**25 PROPERTIES SINCE THE CLOSURE PORT (js/wasm w32 P3).** Property 22 flipped from
the fail-closed trap to the positive (`__box_lambda` builds the runtime's tag-6
closure cell) and 23-25 pin what the port had to MEASURE first: the cell's
`[desc, arity<<3, handle+1, cnt<<3]` body, the desc's NEGATIVE host marker at +0
with the arity at +8, and an apply FROM INSIDE wasm reaching `__host_call` with
(handle, nargs, the argument VALUE WORDS at the 4-byte stride) through BOTH
dispatchers (`Rt.apply-at`'s `rt_callN` and `Rt.applyGo`'s two-range `rt_call2r`).
The summary line, the header above and the gate's grep move together — the count is
spelled in three places, so a probe edit that touches one is a false red.

**What it does NOT prove.** It calls the module's exports directly, so it says nothing
about the generated host's own `$boxVal`/`$unboxVal` twins; and it does not run the
in-wasm value-model arms (`RawTagIs`, `RawPayload`, `RawMkValue`, `RawVec*`, the
cond class). Those are the GATE ROWS' business, except the closure apply property 25 reaches —
and since J4/J6 P1 the program
gate is OPEN, so the whole path (front end → wasm → boot → print) is a row:
`tests/elm-fixtures/run-elm-gate.sh --only '^nested$'` runs `nested` through the
native twin, the js artifact and the wasm2js sidecar. The probe is the ABI's
instrument beside those rows, not a substitute for them.

## Producing a probe-able artifact

There is nothing to neutralise any more: `word32ProgramRefusal` is deleted
(`osier-compiler/src/Mid/WasmModule.elm`, J4/J6 P1) and `layoutOf` is a selection
check, so ANY w32 compile answers an artifact. The boundary exports are emitted
whether or not the program calls across the boundary:

```
cd osier-compiler
OSIER_BACKEND=js QBE_WORDWIDTH=32 QBE_ENTRY=Nested.main \
  node run.js ../tests/elm-fixtures/nested.elm /tmp/nested32.js
cd .. && node tools/wasm/w32-boundary-probe.js /tmp/nested32.js
```

→ `PROBE PASS 25/25`, rc 0 (MEASURED on the P3 tree; it answered 22/22 on the
J4/J6 P1 tree, before the closure port added 23-25 and flipped 22).

`run.js` REFUSES the other spellings by name, and that is the as-built state, not a
missing knob: `QBE_VALREP=val` (VAL-REMOVAL V3 deleted the val arm) and any
`QBE_WORDWIDTH` other than 32 (the js side's BigInt question is parked, plan F1).

**THE GATE RUNS THIS PROBE ITSELF** — the `jsrun` arm's FIRST registered row
(`JS_FIRST`) probes its own artifact and requires the exact summary line, so the
marshalling ABI is a gate row rather than a hand step. The property COUNT is spelled
in three places — this file, the probe's own header and that gate line — so adding a
property moves all three in one unit, and a stale count reads as a gate FAIL, never as
a quieter green.

## The seven bytecode defects the probe caught

Every one was a module that VALIDATED cleanly (or failed with a wasm validation
error) and then answered a wrong value — which is precisely what no other check in
this tree can see. Recorded in `handoff-jswave2b-result`; the emitter carries a
comment at each seat, and the probe property that goes red if it regresses is the
right-hand column.

| # | symptom | seat (`osier-compiler/src/Mid/Wasm/Emit.elm`) | now caught by |
|---|---|---|---|
| 1 | `invalid local index: 2` in `__box_float` — a helper of arity 1 has its first local at index **1**, not 2 (the `cell` helpers are arity 2 and were right) | `:2088-2105` (the local comment is at `:2089`) | the float round trip |
| 2 | `function body must end with "end"` — the two closure traps were `[0x00]`, `unreachable` without `0x0B` | `:2148-2152` | `__unbox_lambda traps` |
| 3 | `invalid local index: 1` in `__vec_get` — it was lowered through a shim that hardcodes arity 1, but it takes (vec, i) | `:2154-2165` | cons/vector body words |
| 4 | `i64.load[0] expected type i32` — `__unbox_float` widened the untagged address with `extend_i32_u` and THEN `i64.load`ed; the load wants the i32 address (the widening belongs only where `load64` wraps an i64) | `:2186-2190` | the float round trip |
| 5 | **every heap box read back kind 1** — the header's kind code is the VALTAG INTEGER (the module-level `RtLayout` constants: cons 4, vector 10, float 12, stream 11, string 1, symbol 2), NOT the instance's tag FIELD, whose low 3 bits are all `heapPtrTag` at `word32Layout`; `l.tagCons` would write "code 1" for every object and no reader could tell cons from vector from string | `:1985-1993` (the doc) and `:2018-2019` (`hdr`) | cons/vector/string/float header kinds |
| 6 | a NEGATIVE i32 immediate written with `i32c` (`Bin.u32`) encodes garbage — the kind read's `-8` and the count read's `-4` have to be `i32s` (signed LEB); MEASURED as a vector length answering element 1 (48) instead of 3 | `:2027`, `:2048`, `:2211` | `vector unbox_len` |
| 7 | **a word-arm vector's length is the header's COUNT word**, not a body unit: `wordVecLen` reads `body + heapHeaderOffset + wordBytes` (= body − 4), which `gcAlloc` writes at `cursor - 1`; body unit 1 is ELEMENT 1. `__box_vector` must write it and `__unbox_len` must fork on the header kind (vector/record → the count word, string → body unit 1) | `:2035-2042` (`countWord`), `:2136-2137`, `:2195-2215` | `vector unbox_len` + `string body unit 1` |

The general lesson the probe encodes: a marshalling surface is checked by reading
the BODIES it wrote, not only by round-tripping through the same exports — a
symmetrical mistake (a store and its load both off by one word) round-trips
perfectly.

## The fail-closed closure traps

`__box_lambda` and `__unbox_lambda` are `unreachable` at w32
(`Emit.elm:2148-2152`, documented at `:2000-2004`), and that is deliberate:

- a w32 closure body is `[code, arity-as-a-fixnum, captures…]` with the arity a
  `count * 2^tagBits` fixnum and the host marker's polarity checked by
  `rt_callN` — a shape this unit did not decide;
- the val arm's `__unbox_lambda` reads payload word 2 of a {tag,payload} cell
  that does not exist at w32, so porting it by copy would read whatever word
  happens to sit there (a silent wrong number);
- a trap is a loud `WebAssembly.RuntimeError`, so a w32 program that boxes a JS
  closure dies at the seat instead of computing on garbage.

The probe asserts the trap (`__unbox_lambda traps`) and treats ANY returned value
as the failure. **Do not "fix" the trap by reading payload 2**; the seat is
portable only after the closure body layout is decided (J4's remaining work).

## Records

- `handoff-jswave2b-result` (memory) — the unit that landed the w32 boundary ABI
  (`8f9468f`), measured the seven defects and the mutant delta, and kept the
  original 121-line probe in `/workspace/.cnc/tmp-w564/run/probe.js` — the
  scratch path this file makes durable.
- `handoff-w32probe-result` (memory) — the unit that moved it here and ran the
  doc's steps end to end.
- `docs/js-backend.md` — the lane's design and limits; `handoff-jsbackend-wordport-plan`
  (REV 3) — the J1–J7 plan this seat belongs to.
