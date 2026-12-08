#!/usr/bin/env node
// tools/wasm/w32-boundary-probe.js — THE w32 BOUNDARY-ABI PROBE (durable).
//
// WHAT IT PROVES.  That the marshalling surface of a width-32 artifact — the
// `__box_*` / `__unbox_*` exports Mid/Wasm/Emit.elm emits (wordHelperFunc, the
// w32 twins; landed with J4's boundary ABI, 8f9468f) — speaks the WORD arm's
// value model: a JS-side value IS a 4-byte word, an immediate is a tag in its
// low bits, a heap value is a tagged pointer to a block whose header carries the
// KIND code and the COUNT word, and a fixnum's payload is `word >> tagBits`.
// It instantiates the module the compiler emitted and calls those exports with
// hand-built words, reading the arena through a DataView.  The in-wasm
// value-model arms (RawTagIs/RawPayload/…) are exercised only as far as property
// 25's closure APPLY takes them.  NOTHING here needs the program gate: it
// consumes an already-built artifact, and
// since J4/J6 P1 the gate is OPEN — the gate's `jsrun` arm runs THIS file on its
// first row, so the marshalling ABI is a row (see tools/wasm/README.md).
//
// 25 PROPERTIES, each printing its own line — 8 immediates/fixnums, 4 cons, 3
// host-staged vector, 3 string, 2 float, 2 boxed-int, 4 closure (the boxed cell,
// its three read seats, and an apply FROM INSIDE wasm through both dispatchers).
// Property 22 used to be the fail-closed closure TRAP and flipped to the positive
// when js/wasm w32 P3 ported the two seats.  The point of the named lines is the
// MUTANT DELTA: the properties that
// go red name the byte the mutation moved, and no other property moves.  MEASURED
// on the pair of mutants this probe was built against (handoff-jswave2b-result):
// __box_vector's header count word + __unbox_int's two shape arms swapped ->
// exactly `__unbox_int(fixnum …)`, `vector unbox_len` and `reads the boxed i32`
// red, 19 green.
//
// THE SEVEN BYTECODE DEFECTS IT CAUGHT are documented at their seats in
// osier-compiler/src/Mid/Wasm/Emit.elm (and in tools/wasm/README.md).  Every one
// of them was a module that VALIDATED and then answered the wrong value — which
// is why this probe reads bodies out of memory rather than only round-tripping
// through the exports.
//
// Usage:
//   node tools/wasm/w32-boundary-probe.js <artifact.js>
//
// Exit: 0 all 22 pass · 1 a property failed (or the artifact is not probe-able,
//       and the line says which) · 2 usage.

const fs = require('fs');

const artPath = process.argv[2];
if (!artPath) {
  console.error('usage: node tools/wasm/w32-boundary-probe.js <artifact.js>');
  console.error('(an artifact built at QBE_WORDWIDTH=32 — see tools/wasm/README.md)');
  process.exit(2);
}
if (!fs.existsSync(artPath)) {
  console.error('PROBE FAIL: no such artifact: ' + artPath);
  process.exit(2);
}

const src = fs.readFileSync(artPath, 'utf8');
const m = src.match(/var \$wasmB64 = "([^"]+)"/);
if (!m) {
  console.error('PROBE FAIL: no $wasmB64 in ' + artPath +
    ' — is this an artifact the Mid->wasm backend emitted?');
  process.exit(1);
}
const bytes = Uint8Array.from(Buffer.from(m[1], 'base64'));
if (bytes.length < 4 || bytes[0] !== 0x00 || bytes[1] !== 0x61 || bytes[2] !== 0x73 || bytes[3] !== 0x6d) {
  console.error('PROBE FAIL: the $wasmB64 in ' + artPath + ' does not decode to a wasm module (no \\0asm magic)');
  process.exit(1);
}

// --- minimal wasm type/import reader (so every stub has the right signature) ---
function uleb(b, i) { let r = 0, s = 0, x; do { x = b[i++]; r += (x & 0x7f) << s; s += 7; } while (x & 0x80); return [r, i]; }
const types = [];
const imports = [];
let i = 8;
while (i < bytes.length) {
  const id = bytes[i++]; let size; [size, i] = uleb(bytes, i); const end = i + size;
  if (id === 1) {
    let n; [n, i] = uleb(bytes, i);
    for (let k = 0; k < n; k++) {
      i++; let p, r; [p, i] = uleb(bytes, i); i += p; [r, i] = uleb(bytes, i);
      const res = []; for (let j = 0; j < r; j++) res.push(bytes[i++]);
      types.push(res);
    }
  } else if (id === 2) {
    let n; [n, i] = uleb(bytes, i);
    for (let k = 0; k < n; k++) {
      let l; [l, i] = uleb(bytes, i); const mod = Buffer.from(bytes.slice(i, i + l)).toString(); i += l;
      [l, i] = uleb(bytes, i); const name = Buffer.from(bytes.slice(i, i + l)).toString(); i += l;
      const kind = bytes[i++];
      if (kind === 0) { let t; [t, i] = uleb(bytes, i); imports.push([mod, name, t]); }
      else if (kind === 1) { i++; i++; let lim = bytes[i++]; if (lim === 1) { let x; [x, i] = uleb(bytes, i); [x, i] = uleb(bytes, i); } else { let x; [x, i] = uleb(bytes, i); } imports.push([mod, name, -1]); }
      else if (kind === 2) { let lim = bytes[i++]; if (lim === 1) { let x; [x, i] = uleb(bytes, i); [x, i] = uleb(bytes, i); } else { let x; [x, i] = uleb(bytes, i); } imports.push([mod, name, -2]); }
      else { imports.push([mod, name, -3]); }
    }
  }
  i = end;
}
const env = {};
// PROPERTY 25's INSTRUMENT: every `__host_call` the module makes is recorded
// (handle, nargs, and the argv words read at the value stride) instead of being
// served, so a closure applied INSIDE wasm can be checked at the boundary seat
// the port added.
const hostCalls = [];
for (const [mod, name, t] of imports) {
  if (!env[mod]) env[mod] = {};
  const res = t >= 0 ? types[t] : [];
  env[mod][name] = function () {
    if (name === '__host_call') {
      const a = Array.prototype.slice.call(arguments).map(Number);
      const dv = new DataView(inst.exports.memory.buffer);
      const words = [];
      for (let k = 0; k < a[1]; k++) { words.push(dv.getInt32(a[2] + 4 * k, true)); }
      hostCalls.push({ handle: a[0], nargs: a[1], argv: a[2], words: words });
      return 24n; // a fixnum 3 — a legal value word for the caller's unbox
    }
    if (res.length === 0) { return undefined; }
    const r = res[0];
    return r === 0x7F ? 0 : r === 0x7E ? 0n : 0;
  };
}

let inst;
// GC U4/PART A: THE ALLOCATOR READS THE MODULE'S OWN GLOBALS BLOCK.  Before this
// unit the js lane's `Rt.gcInit` published the literal marker 1 and nothing read
// a region, so this seat answering 0 was harmless; the collector now installs
// its Region from the layout words the emitter publishes in that block
// (`Mid.Wasm.Emit.gcLayoutFor`), so the seat must answer the REAL address — the
// fixed cell block's globals half, which the module exports as `__host_cells`.
// The import object is read AT INSTANTIATION, so the override goes in before it
// (a replacement after the fact is invisible to the instance — MEASURED).
for (const [mod, name] of imports) {
  if (name === 'rt_glob_addr') {
    env[mod][name] = function () { return inst.exports.__host_cells() + 8n; };
  }
}
try {
  inst = new WebAssembly.Instance(new WebAssembly.Module(bytes), env);
} catch (e) {
  console.error('PROBE FAIL: the module did not instantiate: ' + (e && e.message));
  process.exit(1);
}
const E = inst.exports;

// A missing export is NAMED, not a TypeError three properties later: a val-layout
// artifact carries the same names but answers val cells, while a module from
// before J4's boundary ABI lacks the word helpers entirely — and the remedy is
// different in each case, so the line has to say which exports are missing.
const NEEDED = ['memory', '__alloc', '__box_int', '__box_bool', '__box_nil', '__box_cons',
  '__box_vector', '__box_string', '__box_float', '__vec_get', '__unbox_tag', '__unbox_int',
  '__unbox_bool', '__unbox_len', '__unbox_data', '__unbox_float', '__unbox_lambda',
  '__box_lambda', 'Rt.apply-at'];
// `Rt.apply-at` is in NEEDED because property 25 APPLIES a boxed closure from
// inside wasm: every boundary module carries the applier family (the dispatchers
// and `Rt.apply*` are part of its fixed surface), so a module that lacks it is
// not one this probe can describe.
const missing = NEEDED.filter((n) => E[n] === undefined);
if (missing.length > 0) {
  console.error('PROBE FAIL: the module does not export ' + missing.join(', ') +
    ' — is this an artifact built at QBE_WORDWIDTH=32 from a tree that carries J4\'s boundary ABI?');
  process.exit(1);
}

const mem = new DataView(E.memory.buffer);

let fails = 0;
function ok(cond, what, got) {
  if (cond) { console.log('ok   ' + what); }
  else { fails++; console.log('FAIL ' + what + '  (got ' + got + ')'); }
}
const W = (v) => BigInt(v);
const num = (v) => Number(v);

// --- the immediates and the fixnum (8) ---
ok(num(E.__unbox_tag(W(0))) === 0, '__unbox_tag(fixnum 0) = 0', num(E.__unbox_tag(W(0))));
ok(num(E.__unbox_tag(W(3))) === 3, '__unbox_tag(true 3) = 3', num(E.__unbox_tag(W(3))));
ok(num(E.__box_int(W(56))) === 56, '__box_int is the identity of the word', num(E.__box_int(W(56))));
ok(num(E.__box_bool(W(1))) === 3, '__box_bool(1) = tagTrue 3', num(E.__box_bool(W(1))));
ok(num(E.__box_bool(W(0))) === 4, '__box_bool(0) = tagFalse 4', num(E.__box_bool(W(0))));
ok(num(E.__box_nil()) === 2, '__box_nil = tagNil 2', num(E.__box_nil()));
ok(num(E.__unbox_int(W(56))) === 7, '__unbox_int(fixnum 56) = 7', num(E.__unbox_int(W(56))));
ok(num(E.__unbox_bool(W(3))) === 1 && num(E.__unbox_bool(W(4))) === 0, '__unbox_bool(3)=1, (4)=0', num(E.__unbox_bool(W(3))) + '/' + num(E.__unbox_bool(W(4))));

// --- a cons: header kind 4, scan bit 1, two Value body words (4) ---
const cons = num(E.__box_cons(W(16), W(24)));
const consBody = (cons - 1) | 0;
const consHdr = mem.getInt32(consBody - 8, true);
ok((cons & 7) === 1, 'cons word is a tagged heap pointer (w & 7 = 1)', cons & 7);
ok(((consHdr >>> 24) & 15) === 4, 'cons header kind code = 4 (tagCons)', (consHdr >>> 24) & 15);
ok(((consHdr >>> 1) & 1) === 1, 'cons header scan bit = 1 (a Value body)', (consHdr >>> 1) & 1);
ok(num(E.__vec_get(W(cons), W(0))) === 16 && num(E.__vec_get(W(cons), W(1))) === 24, 'cons body words = 16, 24', num(E.__vec_get(W(cons), W(0))) + ',' + num(E.__vec_get(W(cons), W(1))));

// --- a vector staged by the host (the $stageWords contract) (3) ---
const vptr = Number(E.__alloc(W(12)));
mem.setInt32(vptr, 40, true); mem.setInt32(vptr + 4, 48, true); mem.setInt32(vptr + 8, 56, true);
const vec = num(E.__box_vector(W(3), W(vptr)));
const vecHdr = mem.getInt32(((vec - 1) | 0) - 8, true);
ok(((vecHdr >>> 24) & 15) === 10, 'vector header kind code = 10', (vecHdr >>> 24) & 15);
ok(num(E.__unbox_len(W(vec))) === 3, 'vector unbox_len = 3', num(E.__unbox_len(W(vec))));
ok(num(E.__vec_get(W(vec), W(2))) === 56, 'vector element 2 copied through = 56', num(E.__vec_get(W(vec), W(2))));

// --- a string: [byte pointer, length], bytes staged NUL-terminated (3) ---
const sptr = Number(E.__alloc(W(4)));
mem.setUint8(sptr, 97); mem.setUint8(sptr + 1, 98); mem.setUint8(sptr + 2, 0); mem.setUint8(sptr + 3, 0);
const str = num(E.__box_string(W(sptr), W(2)));
ok(num(E.__unbox_data(W(str))) === sptr, 'string body unit 0 = the staged byte pointer', num(E.__unbox_data(W(str))));
ok(num(E.__unbox_len(W(str))) === 2, 'string body unit 1 = the length 2', num(E.__unbox_len(W(str))));
const strHdr = mem.getInt32(((str - 1) | 0) - 8, true);
ok(((strHdr >>> 24) & 15) === 1 && ((strHdr >>> 1) & 1) === 0, 'string header kind 1, scan 0', ((strHdr >>> 24) & 15) + '/' + ((strHdr >>> 1) & 1));

// --- a float: the f64's 8 bytes at body unit 0 (2) ---
const fbits = (() => { const d = new DataView(new ArrayBuffer(8)); d.setFloat64(0, 1.5, true); return d.getBigInt64(0, true); })();
const flt = num(E.__box_float(fbits));
const back = E.__unbox_float(W(flt));
const backD = (() => { const d = new DataView(new ArrayBuffer(8)); d.setBigInt64(0, BigInt.asIntN(64, back), true); return d.getFloat64(0, true); })();
const fltHdr = mem.getInt32(((flt - 1) | 0) - 8, true);
ok(backD === 1.5, '__box_float/unbox_float round trip = 1.5', backD);
ok(((fltHdr >>> 24) & 15) === 12 && ((fltHdr >>> 1) & 1) === 0, 'float header kind 12, scan 0', ((fltHdr >>> 24) & 15) + '/' + ((fltHdr >>> 1) & 1));

// --- a BOXED int (code 13): the second fixnum encoding, built here by hand (2) ---
const bptr = Number(E.__alloc(W(12)));
mem.setInt32(bptr, 6 + (13 << 24), true);
mem.setInt32(bptr + 8, 123456789, true);
const boxed = ((bptr + 8) | 0) + 1;
ok(num(E.__unbox_tag(W(boxed))) === 1, 'a code-13 box is a heap word', num(E.__unbox_tag(W(boxed))));
ok(num(E.__unbox_int(W(boxed))) === 123456789, '__unbox_int reads the boxed i32 (not >> 3)', num(E.__unbox_int(W(boxed))));

// --- THE CLOSURE SEATS (P3): boxed, read back, and APPLIED from inside wasm (4) ---
// Property 22 USED TO BE THE TRAP (the fail-closed `unreachable` both seats had
// before the port); it is now the positive, and 23-25 pin the three read seats
// the port had to MEASURE before writing a body:
//   * the cell's four body words are the runtime's own closure shape
//     (`Rt.closure`): [desc, arity<<tagBits, handle+1, cnt<<tagBits];
//   * the desc's word 0 is the NEGATIVE code word both dispatchers test
//     (`rt_callN` and the two-range `rt_call2r`) and desc+8 is the arity;
//   * a cell built by `__box_lambda` really is applied inside wasm — the
//     artifact's own `Rt.apply-at` and `Rt.applyGo` (the two dispatchers) reach
//     `__host_call` with the CELL, the argument count and the VALUE WORDS.
//
// CLOSURE-FOLD F2-PROPER MOVED TWO PINS HERE, and the moves are the point:
//   (1) `HANDLE` is a SITE, not an evaluation's id — the host resolves a
//       closure's code from its handle ONCE per site and reads the captures out
//       of the CELL it is applied with, so the cell is what must cross;
//   (2) desc word 0 is `0 - cell` (a cell address is positive and 8-aligned, so
//       the word stays negative and both dispatchers' `fn < 0` test is
//       unchanged), and `__host_call`'s first argument is that word decoded back
//       to the cell.  `cellOf` below is the host's decoder, and the assertion is
//       that what arrives IS this artifact's own cell — not merely that some
//       number arrived.
const HANDLE = 7;
const ARITY = 2;
const cellOf = (h) => 0 - Number(h);
// GC U6: the third argument is the number of FOLDED capture words (0 here —
// the capture array is exercised by the fixtures' stress pins, not this probe).
const lam = num(E.__box_lambda(W(HANDLE), W(ARITY), W(0)));
const lamBody = (lam - 1) | 0;
const lamHdr = mem.getInt32(lamBody - 8, true);
// GC U6: THE HEADER SAYS **SCANNED**, AND THE WALKED WORD COUNT IS 4 + cnt.
// The cell carries the closure's captured heap words FOLDED into its body, so a
// live cell roots them (w741 cleared this scan bit because the body was a raw
// descriptor; every walked word is a legal Value now — the descriptor address
// and both counts are fixnums, the handle is `handle + 1` with `$fnIdOf`
// skipping every id ≡ 6 (mod 8), and the captures are tagged pointers).  The
// allocator still sizes the class from the full byte size (4 + cnt cell words
// PLUS the 24-byte descriptor), and `__box_lambda` rewrites the count word to
// `4 + cnt` so the walk reads exactly the words that are Values: body =
// [desc, arity<<3, handle+1, 0 | capture words… | marker, arity, cache].
ok((lam & 7) === 1 && ((lamHdr >>> 24) & 15) === 6 && ((lamHdr >>> 1) & 1) === 1 && mem.getInt32(lamBody - 4, true) === 4,
  '__box_lambda builds a tag-6 heap word (SCANNED header, count 4 = the four cell words; captures would follow)',
  'w&7=' + (lam & 7) + ' kind=' + ((lamHdr >>> 24) & 15) + ' scan=' + ((lamHdr >>> 1) & 1) + ' count=' + mem.getInt32(lamBody - 4, true));

const lamDesc = mem.getInt32(lamBody, true);
const lamArity = mem.getInt32(lamBody + 4, true);
const lamCaps = mem.getInt32(lamBody + 8, true);
ok(lamArity === ARITY * 8 && lamCaps === HANDLE + 1 && mem.getInt32(lamBody + 12, true) === 0,
  'the body is [desc, arity<<3, handle+1, 0]',
  'arity=' + lamArity + ' caps=' + lamCaps + ' cnt=' + mem.getInt32(lamBody + 12, true));

ok(mem.getBigInt64(lamDesc, true) < 0n && Number(mem.getBigInt64(lamDesc + 8, true)) === ARITY && cellOf(mem.getBigInt64(lamDesc, true)) === lam,
  'the desc carries the NEGATIVE code word `0 - cell` at +0 and the arity at +8',
  'marker=' + mem.getBigInt64(lamDesc, true) + ' cell=' + cellOf(mem.getBigInt64(lamDesc, true)) + ' lam=' + lam + ' arity=' + mem.getBigInt64(lamDesc + 8, true));

// THE APPLY, through BOTH dispatchers.  `Rt.apply-at` is the value-ABI applier
// (its saturated arm calls `rt_callN`); `Rt.applyGo` is the same apply with the
// state the runtime itself builds and takes the TWO-RANGE `rt_call2r`, which is
// the arm this port ADDED — before it, the negative marker went straight into
// `call_indirect` as a table index (MEASURED: "table index is out of bounds").
const lamArgs = num(E.__alloc(W(8)));
mem.setInt32(lamArgs, 16, true);
mem.setInt32(lamArgs + 4, 24, true);
let atOk = false, goOk = false, got = [];
try {
  hostCalls.length = 0;
  E['Rt.apply-at'](W(lam), W(lamArgs * 8), W(ARITY * 8));
  const c = hostCalls[0];
  atOk = hostCalls.length === 1 && cellOf(c.handle) === lam && c.nargs === ARITY &&
    c.words.length === 2 && c.words[0] === 16 && c.words[1] === 24;
  got.push('apply-at:' + JSON.stringify(hostCalls.map((h) => [h.handle, cellOf(h.handle), h.nargs, h.words])));
} catch (e) { got.push('apply-at THREW ' + (e && e.message)); }
try {
  hostCalls.length = 0;
  // the ApplyState the runtime fills (four `word` fields = 8 bytes each)
  const st = num(E.__malloc(W(32)));
  mem.setBigInt64(st, BigInt(lamArgs), true);
  mem.setBigInt64(st + 8, BigInt(ARITY), true);
  mem.setBigInt64(st + 16, BigInt(ARITY), true);
  mem.setBigInt64(st + 24, 0n, true);
  E['Rt.applyGo'](W(st * 8), W(lam));
  const c = hostCalls[0];
  goOk = hostCalls.length === 1 && cellOf(c.handle) === lam && c.nargs === ARITY &&
    c.words.length === 2 && c.words[0] === 16 && c.words[1] === 24;
  got.push('applyGo:' + JSON.stringify(hostCalls.map((h) => [h.handle, cellOf(h.handle), h.nargs, h.words])));
} catch (e) { got.push('applyGo THREW ' + (e && e.message)); }
ok(atOk && goOk,
  'a boxed closure applied inside wasm reaches __host_call with (the CELL decoded from `0 - cell`, nargs, value words)',
  got.join(' '));

console.log(fails === 0 ? 'PROBE PASS 25/25' : 'PROBE FAIL ' + fails + '/25');
process.exit(fails === 0 ? 0 : 1);
