// M0 bootstrap → M3 → batch: node wrapper for the osier-compiler.
//
// Single-fixture CLI:
//   QBE_ENTRY=<Mod>.<fn> node run.js <input1.elm> [input2.elm ...] <output.ssa>
// ALL inputs are compiled TOGETHER as one multi-module program (cross-module
// references resolve through the merged global table).  src/Prelude.elm is
// ALWAYS appended last — it is compiled by the compiler itself (plan §6/§8
// M3), so user modules get List/String/Basics conveniences without importing
// anything.  The source list travels to Main.elm as a JSON array string.
//
// Batch CLI (S8):
//   node run.js --batch <manifest.json>
// manifest = { "groups": [ { "sources": ["/abs/a.elm", ...], "output": "/abs/x.ssa", "entry": "Mod.fn" }, ... ] }
// The fixed corpus (Prelude + Runtime + the eight core-libs) is read ONCE and
// every group is compiled in this one process; Main.elm emits a JSON ARRAY of
// per-group strings (the QBE IL text, or "err <msg>" per group), which are
// written to each group's output file.  This pays for the corpus
// parse+typecheck+lower exactly once instead of once per fixture.  Each
// group's OWN `entry` names the defun the QBE backend roots reachability
// from (the single-fixture CLI's QBE_ENTRY, per group).
//
// P8 (osier-delete-zinc): this driver's OUTPUT is QBE, by default.  The
// ZINC-csexp output paths (MIDTIER=0 direct lowering and the MIDTIER=1
// middle-tier driver) are deleted with the interpreter; every compile emits
// QBE IL (.ssa) unless OSIER_BACKEND=js selects the JS backend below.
//
// Main.elm emits synchronously inside init, but Elm's kernel delivers port
// Cmd messages asynchronously (on the next tick), so we wait for the emit
// callback and exit once it fires.

'use strict';

const fs = require('fs');
const path = require('path');

// ==================== --trace-inputs: THE MEASURED-INPUTS TRIPWIRE =======
// (handoff-test-runner-plan §B / the P1 slice of the one test runner.)
//
//   node run.js --trace-inputs <trace.json> [the same args as any compile]
//
// writes, on exit, a JSON record of EVERY file this process READ or PROBED and
// every QBE_*/OSIER_* knob in the environment.  tools/test-runner/runner.js
// hashes exactly that set into a unit's cache key, so a cache hit can only be
// served for bytes the compile actually consumed.  An input the trace misses
// is an input the key cannot cover — which is the stale-artifact hole this
// closes (`run.js`'s fixed CORPUS and the ambient knobs were invisible to the
// key before it).
//
// WHY WRAPPING AND NOT A LIST: a hand-maintained list rots — a ninth core-lib
// or a new reader path is an input the key silently forgets, and nothing goes
// red.  These are the fs entry points THIS driver uses; anything it opens is
// recorded by construction, in the order the fs call is made.
//
// WHY HERE: the wrapping is installed before the module-load reads of CORPUS
// and runtime.mid below, because a trace that starts after them cannot see
// them.  (That is also why the flag is parsed and stripped by hand here rather
// than in main()'s argv loop.)
//
// PATHS are repo-relative when they resolve under the compiler's parent
// directory, so a cache stays valid across checkouts and worktrees; anything
// else (a seam's expanded copy under /tmp, /usr, ...) is absolute and is
// recorded as such.
//
// A PROBE is a statSys/existsSync, not a read: its ANSWER is an input too.  A
// `.mid` import that resolves to nothing today is recorded as absent, so a file
// appearing at that path later moves the key instead of being ignored.
const TRACE_ARG = (() => {
  for (let i = 2; i < process.argv.length; i++) {
    const a = process.argv[i];
    if (a === '--trace-inputs') return { i, n: 2, out: process.argv[i + 1] || '' };
    const m = /^--trace-inputs=(.*)$/.exec(a);
    if (m) return { i, n: 1, out: m[1] };
  }
  return null;
})();
const TRACE = TRACE_ARG ? { out: TRACE_ARG.out, reads: new Map(), probes: new Map(), skip: false } : null;
if (TRACE) {
  if (!TRACE.out) {
    console.error('run.js: --trace-inputs needs a file path');
    process.exit(2);
  }
  const traceRoot = path.resolve(__dirname, '..');
  const nameOf = (p) => {
    if (typeof p !== 'string') return null; // a file DESCRIPTOR, not a path
    const abs = path.resolve(p);
    if (abs === traceRoot) return '.';
    return abs.startsWith(traceRoot + path.sep) ? abs.slice(traceRoot.length + 1) : abs;
  };
  const traceCrypto = require('crypto');
  const noteRead = (p, buf) => {
    const n = nameOf(p);
    if (n === null || TRACE.reads.has(n)) return;
    const b = Buffer.isBuffer(buf) ? buf : Buffer.from(String(buf));
    TRACE.reads.set(n, {
      path: n,
      sha256: traceCrypto.createHash('sha256').update(b).digest('hex'),
      bytes: b.length,
    });
  };
  const noteProbe = (p, isFile) => {
    const n = nameOf(p);
    if (n === null || TRACE.probes.has(n)) return;
    TRACE.probes.set(n, { path: n, isFile });
  };
  const realReadFileSync = fs.readFileSync;
  fs.readFileSync = function (file, ...rest) {
    const buf = realReadFileSync.call(fs, file, ...rest);
    noteRead(file, buf);
    return buf;
  };
  const realStatSync = fs.statSync;
  fs.statSync = function (p, ...rest) {
    try {
      const st = realStatSync.call(fs, p, ...rest);
      noteProbe(p, st.isFile());
      return st;
    } catch (e) {
      noteProbe(p, false); // the ABSENCE is the answer, and the input
      throw e;
    }
  };
  const realExistsSync = fs.existsSync;
  fs.existsSync = function (p) {
    const r = realExistsSync.call(fs, p);
    noteProbe(p, r === true);
    return r;
  };
  // THE KNOB RULE, mirrored by the runner's knobsOf(): every QBE_*/OSIER_*
  // name the environment holds, plus RUN_STACK_KB.  A knob ABSENT is a knob at
  // its default, and every default lives in this file's byte hash (which is in
  // the key), so a changed default cannot hide behind an absent env entry.
  const KNOB_RE = /^(QBE_|OSIER_)|^RUN_STACK_KB$/;
  process.on('exit', () => {
    // A parent that re-execs for RUN_STACK_KB writes nothing: the CHILD
    // inherits the flag and writes the complete trace (the parent has seen
    // only the module-load corpus reads).
    if (TRACE.skip) return;
    const knobs = {};
    for (const k of Object.keys(process.env).filter((k) => KNOB_RE.test(k)).sort()) {
      knobs[k] = process.env[k];
    }
    const doc = {
      version: 1,
      driver: path.basename(__filename),
      reads: Array.from(TRACE.reads.values()).sort((a, b) => (a.path < b.path ? -1 : 1)),
      probes: Array.from(TRACE.probes.values()).sort((a, b) => (a.path < b.path ? -1 : 1)),
      knobs,
    };
    try {
      fs.writeFileSync(TRACE.out, JSON.stringify(doc, null, 2) + '\n');
      console.error(
        `run.js: traced ${doc.reads.length} file${doc.reads.length === 1 ? '' : 's'}, ` +
          `${doc.probes.length} probe${doc.probes.length === 1 ? '' : 's'}, ` +
          `${Object.keys(knobs).length} knob${Object.keys(knobs).length === 1 ? '' : 's'} -> ${TRACE.out}`
      );
    } catch (e) {
      console.error(`run.js: could not write the input trace ${TRACE.out}: ${e.message}`);
    }
  });
}

// The fixed corpus, in the order Main/run.js historically appended them:
// Prelude, Runtime, then the eight elm/core ports (Dict/Set/Maybe/Result/
// Tuple live in core-libs/ — NOT src/ — because elm's ambiguity check
// spans source-directories: a local src/Dict.elm collides with elm/core's
// Dict for every compiler module that imports it, breaking
// `elm make src/Main.elm`).  The UI-flavoured libs (Tea, Key, Draw, ...)
// were parked in fx-ui in osier split Phase 3 and are no longer part of the
// corpus.
const CORPUS = [
  fs.readFileSync(path.join(__dirname, 'src', 'Prelude.elm'), 'utf8'),
  fs.readFileSync(path.join(__dirname, 'src', 'Runtime.elm'), 'utf8'),
  ...[ 'Dict.elm', 'Set.elm', 'Maybe.elm', 'Result.elm',
       'Tuple.elm', 'JsArray.elm', 'Array.elm', 'Str.elm' ]
    .map((f) => fs.readFileSync(path.join(__dirname, 'core-libs', f), 'utf8')),
];

// M1: the runtime surface text — osier-compiler/runtime.mid, the moved home of
// Mid.RtSource's `source` blob.  Read ONCE at module load (via __dirname, like
// CORPUS — CWD-independent) and passed to Main as content; Main.elm loads it
// ONCE per process (the parse hoist that keeps the corpus wall ~16 s-class).
//
// THE RUNTIME IS A LIST OF PARTS (mid-c modules S3), one module `Rt` in ten
// files.  THIS LIST IS THE MODULE'S ORDER, and it is duplicated VERBATIM in
// selfhost/NativeMain.elm (`runtimeParts`): the two lanes must load the same
// files in the same order or their emits diverge (R1), and a TestMain row
// compares the two lists because no Elm type can.  Part 1 carries the module's
// front (`module Rt`, the export block, the declarations); the parts after it
// are headerless FRAGMENTS of the same module (the `apply-census.mid` idiom) —
// the union of the ten is the module text, one header first, which is why the
// others have none.  The cut is `tools/rt-split.py`'s table: the parts
// concatenated are the ONE text this lane used to read, byte for byte, so the
// emit cannot move (the corpus is the proof).
const RUNTIME_PARTS = ['runtime.mid', 'runtime-literals.mid', 'runtime-registry.mid', 'runtime-boot.mid', 'runtime-alloc.mid', 'runtime-nursery.mid', 'runtime-float.mid', 'runtime-roots.mid', 'runtime-apply.mid', 'runtime-effect.mid'];

const RUNTIME_PARTS_RAW = RUNTIME_PARTS.map((name) =>
  fs.readFileSync(path.join(__dirname, name), 'utf8')
);

// QBE_MIDHOST IS RETIRED (O4): the Mid host is the ONLY host — the
// compile-time splice, the run-time getenv switch, and Rt.main's Zig arm are
// deleted with src/effectloop.zig.  The host defuns in runtime.mid are now
// unconditionally present (an unreached Mid defun is pruned anyway).
// QBE_MIDGC IS RETIRED (zighost Z0): the Mid collector is the ONLY collector.
// There is no branch, no default and no flag left to select another one —
// Lower's allocation seats, the vec-store seam, the Con/closure routes and the
// globals-block injection are unconditional, and the Zig escape route's own
// seats (rt_string, rt_con, rt_make_closure, rt_vec_alloc, rt_vec_store,
// rt_raw_alloc) are no longer emitted by anything.  The value is still READ,
// once, to die LOUDLY: a stale script that sets QBE_MIDGC=0 must not silently
// measure a different route than it names (the QBE_MIDDRIVER precedent above).
if (process.env.QBE_MIDGC === '0') {
  console.error('run.js: QBE_MIDGC=0 is no longer supported — the Zig collector is deleted (zighost Z0); the Mid collector is the only one. Nothing selects a collector any more.');
  process.exit(2);
}
const QBE_MIDGC_YOUNG = process.env.QBE_MIDGC_YOUNG !== '0';
// QBE_NOCSE is THE CONTRACTION LADDER'S HEIGHT (see Mid.Qbe.Lower's `cseLevel`):
// the highest rung this build ships, one number for every rung.  1 = C1's hoist
// (the allocation site's region load and six address adds hoisted into the
// defun prologue) and THE DEFAULT.  2 = C1 + C2's site cap — the rung C2
// measured and did NOT ship (handoff-c2-cap-result: -28.95% seed bytes for
// +24.4% int7 wall), so raising this number is the human's call, not a
// default.  0 = nothing, i.e. the PRE-C1 bytes.  Each level is the attribution
// window for the rung before it, and C4's local CSE would take level 3.
const QBE_NOCSE_RAW = process.env.QBE_NOCSE;
if (QBE_NOCSE_RAW !== undefined && !['', '0', '1', '2'].includes(QBE_NOCSE_RAW)) {
  console.error(`run.js: QBE_NOCSE='${QBE_NOCSE_RAW}' is not a contraction level (expected 0, 1 or 2)`);
  process.exit(2);
}
const QBE_NOCSE = QBE_NOCSE_RAW === undefined || QBE_NOCSE_RAW === '' ? 1 : Number(QBE_NOCSE_RAW);
// (O4) the QBE_MIDGC-ONLY SPLICE IS RETIRED: its one region — Rt.main's
// run-time refusal of QBE_MIDHOST=0 — went with the QBE_MIDHOST hatch.  The
// collector hatch that shared its name is gone too (Z0, above); only the
// nursery's QBE_MIDGC_YOUNG splice remains.
const MIDGC_YOUNG_BEGIN = '// >>> QBE_MIDGC_YOUNG-ONLY';
const MIDGC_YOUNG_END = '// <<< QBE_MIDGC_YOUNG-ONLY';

// (O4) ONE region kind remains (QBE_MIDGC_YOUNG-ONLY, the nursery hatch).
// The counters still make an unbalanced marker a LOUD compile refusal.
//
// A DROPPED LINE LEAVES ITS ROW BEHIND (u12).  When `keep` is false the region
// is DROPPED, and the splice used to emit NOTHING for it — so every later line
// shifted up and a rejection rendered from this text named a row that does not
// exist in the file (MEASURED: a break at file row 3029 rendered as 2973, 56
// off — the same failure class as a caret pointing at the wrong site, which is
// what this arc removes).  So a dropped line emits an EMPTY line instead: every
// kept line stays byte-identical, every row AND column of the file is
// preserved, and the region's tokens are still absent (a blank line is
// whitespace — the parser skips it, and the corpus baseline hashes emitted
// `.ssa`, not this text).  `keep = true` is untouched, byte for byte.  The
// mirror of this rule lives in `Rt.spliceArm` (the per-compile width splice,
// the other seat that drops runtime lines).
//
// PER PART (S3): each part is spliced on its own, so a region may not span a
// cut (it would be unterminated in one part and "ended without a begin" in the
// next — both refusals, now naming the FILE).  `began` comes back to the caller
// because "no region in ANY part" is a different failure from "unbalanced":
// a parts list that names the wrong file would otherwise compile a runtime
// with no nursery and say nothing.
function spliceMidRegion(text, begin, end, label, keep, name) {
  const out = [];
  let inside = false;
  let began = 0;
  let ended = 0;
  for (const line of text.split('\n')) {
    const t = line.replace(/^\s+/, '');
    if (!inside && t.startsWith(begin)) {
      inside = true;
      began += 1;
      out.push(keep ? line : '');
      continue;
    }
    if (inside && t.startsWith(end)) {
      inside = false;
      ended += 1;
      out.push(keep ? line : '');
      continue;
    }
    if (inside) {
      out.push(keep ? line : '');
      continue;
    }
    out.push(line);
  }
  if (inside || began !== ended) {
    console.error(`run.js: ${name}: the ${label} regions are unbalanced (${began} begin, ${ended} end, unterminated=${inside}) — refusing to compile a half-spliced runtime`);
    process.exit(2);
  }
  return { text: out.join('\n'), began };
}

// (The young splice is the only one left; order no longer load-bearing.)
const RUNTIME_PARTS_YOUNG = RUNTIME_PARTS_RAW.map((text, i) =>
  spliceMidRegion(text, MIDGC_YOUNG_BEGIN, MIDGC_YOUNG_END, 'QBE_MIDGC_YOUNG', QBE_MIDGC_YOUNG, RUNTIME_PARTS[i])
);
const YOUNG_REGIONS = RUNTIME_PARTS_YOUNG.reduce((n, p) => n + p.began, 0);
if (YOUNG_REGIONS === 0) {
  console.error(`run.js: no ${MIDGC_YOUNG_BEGIN} region in ANY runtime part (${RUNTIME_PARTS.join(', ')}) — the parts list names the wrong files, or the nursery region was deleted; refusing to compile a runtime with no nursery`);
  process.exit(2);
}

// QBE_NOMKASSERT=1 — THE ASSERT-SPELLING ROLLBACK HATCH (perf payload u1).
// `mknum!(w)` is runtime.mid's ASSERTED fixnum: on the word arm it emits
// `shl tagBits` + the round trip + a named die and NEVER `Rt.boxInt`, which is
// what lets a defun holding only asserts leave `allocating` and lose its
// registered frame.  The hatch returns the text to the pre-unit spelling, so
// the whole change is bisectable at RUN TIME on the node lane: the substitution
// is the ONLY edit `git revert` of runtime.mid would make, so knob-OFF is
// byte-identical to the base emit by construction (MEASURED: the word-arm .ssa
// of a fixture is identical to the base tree's).  (Before VAL-REMOVAL V3 the
// val arm lowered `mknum!` exactly as `mknum`, so the hatch moved nothing there;
// that arm is deleted.)
// (The native driver, selfhost/NativeMain.elm, reads the same files: its
// rollback is the same one-line substitution, not a second switch.)
const QBE_NOMKASSERT = process.env.QBE_NOMKASSERT === '1';
const RUNTIME_PARTS_TEXT = RUNTIME_PARTS_YOUNG.map((p) =>
  QBE_NOMKASSERT ? p.text.split('mknum!(').join('mknum(') : p.text
);

// QBE_APPLY_CENSUS=1 — THE APPLY-SITE CENSUS (apply-dispatch U0).  The knob's
// carrier is the RUNTIME TEXT: apply-census.mid is a FRAGMENT appended to the
// runtime's LAST part (same module `Rt`), so the parsed program either defines
// `Rt.censApplySite` or it does not — `Mid.Rt.loadArmParts` reads that absence
// as `Runtime.applyCensus = False` (the structural witness, the same shape as
// `hosted`'s `Rt.hostRun` test; a `String.contains` on the text is not
// available to the selfhost lane).  With the knob off NOTHING of the fragment
// is parsed, so the emit cannot move — the E1 bar, and `--emit-check` is the
// proof.  With it on, Mid.Qbe.Lower emits one tick per generic apply site and
// seeds the fragment's four defuns.
const QBE_APPLY_CENSUS = process.env.QBE_APPLY_CENSUS === '1';
const RUNTIME_PARTS_FINAL = QBE_APPLY_CENSUS
  ? RUNTIME_PARTS_TEXT.map((text, i) =>
      i === RUNTIME_PARTS_TEXT.length - 1
        ? text + '\n' + fs.readFileSync(path.join(__dirname, 'apply-census.mid'), 'utf8')
        : text
    )
  : RUNTIME_PARTS_TEXT;

// THE PARTS, as Main's flags carry them: name (the banner's path AND the
// error's locator) and text (post-splice, post-rollback).
const RUNTIME_PARTS_JSON = JSON.stringify(
  RUNTIME_PARTS.map((name, i) => ({ name, text: RUNTIME_PARTS_FINAL[i] }))
);

// M3: extension classification — a source whose path ends `.mid` is a mid-c
// module (compiled by Mid.RtLang and merged as a per-group input), NOT an
// Osier/Elm source.  Classified HERE at the reader (it sees paths; the Elm
// core sees only text).  The RUNTIME's parts are NOT among these — they are
// the shipped default, read once at module load above and passed as
// runtimePartsJson (a `.mid` in the group list is a USER module).
function isMidPath(p) {
  return p.endsWith('.mid');
}

// M4: READER-SIDE `import` RESOLUTION.  An Osier source may declare
// `import X` (the ordinary Elm import); the reader resolves it to a `.mid`
// FILE relative to the IMPORTING FILE: `X` -> `<dir-of-file>/X.mid`.  The
// reader owns paths (the Elm core sees only text), so this lives here in
// run.js and mirrors exactly in selfhost/NativeMain.elm (the two drivers
// must resolve the same group the same way, or their emits diverge).
//
// RESOLUTION RULE (existence-based — the ONLY rule sound for the selfhost
// group, whose sources import modules like `Foo.Bar`/`Html.Attributes` that
// are neither Elm files nor `.mid` files): an `import X` is a MID import iff
// `<dir>/X.mid` exists.  Otherwise it is an ordinary Elm import, untouched.
// LOUD cases (each surfaces as `err <msg>` in the group's output):
//   * the resolved `.mid`'s `module Name` header DISAGREES with the import
//     name — a loud reject here (the file exists at the resolved path, so the
//     import unambiguously meant a mid);
//   * the resolved `.mid` fails to parse/check/lower — loud, in the core.
// HONEST FLOOR: a missing `.mid` for an `import X` is NOT distinguishable from
// a dead/unused Elm import (the selfhost case above), so it falls through to
// the Elm path and a referenced-but-missing key fails loudly at the USE site
// ("unknown name: X.f").  The reader scans `import` lines at column 0 only
// (top-level Elm declarations are never indented).

// The TOKEN RULE below is MIRRORED EXACTLY in selfhost/NativeMain.elm
// (`keywordName` / `isSepWs` / `upperName` / `isNameChar`): both readers must
// see the same `import` lines, or the two lanes resolve different `.mid` sets.
// The separator class is `[ \r]` and NOT `\s` because that is the CORE's
// whitespace: ParserFast's whitespace skipper takes exactly space, `\n` and
// `\r` (ParserFast.elm:2852-2866), so `import\tX` is not the language — the
// core rejects it "parse failed" in both lanes (MEASURED).  `\s` would also
// match a tab, a form feed or a `\u00a0` INSIDE a comment or a string literal
// at column 0, resolving a `.mid` the native lane would not see.  A line scan,
// so `\n` can never occur inside `line`.

// The module names in an Elm source's `import X` lines, in order.
function importNames(src) {
  const names = [];
  for (const line of src.split('\n')) {
    const m = /^import[ \r]+([A-Z][A-Za-z0-9_.]*)/.exec(line);
    if (m) names.push(m[1]);
  }
  return names;
}

// ASCII whitespace — the set `midTrim` strips in the native lane.  It is
// `String.trim` restricted to ASCII on purpose: the exotic members of JS `\s`
// (`\u00a0`, `\u2028`, ...) are NOT stripped in either lane, so a `.mid`
// padded with them stays headerless in BOTH (the core rejects such a file
// loudly anyway — it skips only space/`\n`/`\r`).
const ASCII_WS = /[\t\n\v\f\r ]/;
function midTrim(s) {
  let a = 0;
  let b = s.length;
  while (a < b && ASCII_WS.test(s[a])) a++;
  while (b > a && ASCII_WS.test(s[b - 1])) b--;
  return s.slice(a, b);
}

// The `module X` header name of a `.mid` file, skipping `//`/blank lines.  A
// line is skipped after TRIMMING (so a CRLF's `\r`, a blank first line and an
// indented comment are all skipped — the same reading the native lane's
// `firstModuleName` applies, and the one the core's own `.mid` header parser
// has: it skips whitespace and comments before the `module` line,
// RtLang/Parse.elm:1217).  '' when the first non-comment non-blank line is not
// a `module` line (a headerless .mid — the core rejects it loudly; the reader
// only flags a MISMATCH, never a missing header).
function midModuleName(text) {
  for (const line of text.split('\n')) {
    const t = midTrim(line);
    if (t === '' || t.startsWith('//')) continue;
    const m = /^module[ \r]+([A-Z][A-Za-z0-9_.]*)/.exec(t);
    return m ? m[1] : '';
  }
  return '';
}

function pathDir(p) {
  const i = p.lastIndexOf('/');
  return i < 0 ? '' : p.slice(0, i);
}

// A REGULAR-FILE probe.  `fs.existsSync` is true for directories, fifos and
// sockets too; the native lane's existence check is `Io.stat isFile`, so this
// MIRRORS it: a directory named `X.mid` must fall through as "not a .mid"
// (an Elm import), never EISDIR-crash or hang the gate.
function isRegularFile(p) {
  try {
    return fs.statSync(p).isFile();
  } catch (e) {
    return false;
  }
}

// Resolve a group's `.mid` IMPORTS: for each Elm source path+text, scan its
// `import X` lines and read `<dir>/X.mid` when it exists (deduped by resolved
// path, first-import order).  Returns the mid texts and a loud error list
// (the first mismatch error wins).
function resolveMidImports(elmPathTexts) {
  const mids = [];
  const seen = new Set();
  const errors = [];
  for (const { path, text } of elmPathTexts) {
    const dir = pathDir(path);
    for (const name of importNames(text)) {
      const midPath = dir === '' ? name + '.mid' : dir + '/' + name + '.mid';
      // Regular-file probe, MIRRORING the native lane's `Io.stat isFile`.  A
      // bare `existsSync` is true for directories/fifos/sockets too, so a
      // directory named `X.mid` would EISDIR-crash here (uncaught) and a fifo
      // would hang — neither is an `err` refusal.
      if (!isRegularFile(midPath)) continue; // an Elm import, untouched
      if (seen.has(midPath)) continue;
      seen.add(midPath);
      const midText = fs.readFileSync(midPath, 'utf8');
      const headerName = midModuleName(midText);
      if (headerName !== '' && headerName !== name) {
        errors.push(
          `import ${name}: ${midPath} declares module ${headerName} ` +
          `(a .mid's module header must match the import name)`
        );
      } else {
        mids.push(midText);
      }
    }
  }
  return { mids, errors };
}

// Read one group's sources (paths) into the {sources, mids} text shape
// compileGroups consumes, resolving `.mid` imports reader-side.  A resolution
// error becomes { ok: false, msg } — the caller writes `err <msg>` to the
// group's output and skips it.
function prepareGroup({ elmPaths, midPaths, output, entry }) {
  const elmPathTexts = elmPaths.map((p) => ({ path: p, text: fs.readFileSync(p, 'utf8') }));
  const { mids, errors } = resolveMidImports(elmPathTexts);
  if (errors.length > 0) {
    return { ok: false, msg: errors[0], output, entry };
  }
  const explicitMids = midPaths.map((p) => fs.readFileSync(p, 'utf8'));
  return {
    ok: true,
    sources: elmPathTexts.map((t) => t.text),
    mids: mids.concat(explicitMids),
    output,
    entry,
  };
}

// ==================== THE `--stage` LANE's reader-side helpers ============
// (handoff H4).  Everything here is path/text work, which is why it lives in
// the driver: the Elm core sees only text, and the fact --stage needs before it
// can call the core is about a FILE (where the text goes).

// The interpreter prints a String RESULT FRAMED: `"` text `"` then a newline,
// with the interior NOT escaped (MEASURED — a generated module containing
// `"hello"` comes back with its quotes raw).  So the frame is stripped
// POSITIONALLY, on BYTES: never a JSON parse, which would re-encode the text,
// and never a regex, which would eat a quote the text legitimately ends with.
// Answers null when the buffer is not framed, i.e. the entry did not answer a
// String — a refusal the caller names, not a silent empty module.
function unframeString(buf) {
  const n = buf.length;
  if (n < 3 || buf[0] !== 0x22 || buf[n - 2] !== 0x22 || buf[n - 1] !== 0x0a) return null;
  return buf.slice(1, n - 2);
}

// The module name the EMITTED text declares — the name it is written under in
// the staging dir.  '' when the text has no `module <Name>` header, which is a
// refusal: the text is not a module.
function generatedModuleName(text) {
  const m = /^module[ \t]+([A-Za-z0-9_.]+)/m.exec(text.toString('utf8'));
  return m ? m[1] : '';
}

// QBE_NOFLATTEN=1 DISABLES the defun-local aggregate flattening pass.  It
// exists so the pass can be A/B'd on the SAME source: the structural gate in
// tools/qbe/qbe-check.sh compiles both ways and requires the aggregate prims
// to be GONE in one build and PRESENT in the other, and the selfhost
// wall-clock measurement needs the same switch.  Default ON.
const QBE_FLATTEN = process.env.QBE_NOFLATTEN !== '1';
// QBE_NOREP=1 DISABLES the S4/M1 representation pass (unboxed Int locals +
// Native i64 arithmetic on proven-Int operands in a monotype defun).  Same
// purpose as QBE_NOFLATTEN: it exists so the pass can be A/B'd on the SAME
// source — the structural gate compiles both ways and the counters must move
// with the clock.  Default ON.
const QBE_REP = process.env.QBE_NOREP !== '1';
// QBE_NOPRIMDIRECT=1 DISABLES pass A (the DIRECT per-prim call entries:
// `call $rt_prim_<name>(...)` instead of the name-dispatched generic
// `rt_prim`).  Same purpose as QBE_NOFLATTEN/QBE_NOREP: it exists so the pass
// can be A/B'd on the SAME source — the structural gate compiles both ways
// and the direct call sites must be PRESENT in one build and ABSENT in the
// other, while the programs still print what they printed.  Default ON.
const QBE_PRIMDIRECT = process.env.QBE_NOPRIMDIRECT !== '1';
// QBE_NOLEAF=1 DISABLES perf P5 (frame-free surface leaf defuns: a defun whose
// every GC-safepoint call site has an EMPTY live-frame-slot map takes no pooled
// frame at all — no frame-enter, no frame-leave, no rootPush/rootPopTo).  Same
// purpose as QBE_NOFLATTEN/QBE_NOREP: it exists so the classification can be
// A/B'd on the SAME source, and the structural gate compiles both ways.
// Default ON.
const QBE_LEAFFREE = process.env.QBE_NOLEAF !== '1';
// QBE_NOFASTPAYLOAD=1 DISABLES perf payload U2 (the payload-shape hints: a
// payload read whose operand is PROVABLY a fixnum / a number emits `sar`, or a
// two-branch shape, instead of the tag ladder and its refusal).  Same purpose as
// QBE_NOLEAF/QBE_NOREP: the hints are A/B'd on the SAME source, and OFF is the
// base tree's word-arm emit BYTE FOR BYTE — that identity is what makes the
// unit revertible without a revert.  Default ON.
const QBE_FASTPAYLOAD = process.env.QBE_NOFASTPAYLOAD !== '1';
// QBE_NOMIDRT=1 DISABLES the Mid-written runtime injection (osier-consspike):
// the Rt.* defuns are withheld from the compile entirely, so no used-prim
// seed fires and the emitted .ssa is byte-identical to the pre-Rt baseline.
// It exists so the injection can be A/B'd on the SAME source — the corpus
// attribution proof, and the structural gate's off arm.  Default ON (inject).
// POST-FLIP (osier-flip) this arm is EMIT-ONLY: the Mid route is now the
// default, so a withheld Rt program makes midPrimRoute fall back to the Zig
// route for every prim whose Zig handler the flip DELETED — the emitted .ssa
// references rt_prim_* symbols rt.o no longer defines and cannot LINK.  That
// is deliberate and loud (a missing symbol at ld), never a silent wrong
// answer; the hatch survives for emit-level attribution.
const QBE_MIDRT = process.env.QBE_NOMIDRT !== '1';
// THE FLIP (osier-flip, step 6): the Mid route IS the default — every prim
// with a Mid implementation (Mid.Rt.impls, the 36 differentially-proven
// defuns) is CALLED as its Rt.* defun, not through rt.o's Zig entry; this is
// the route the whole-gate rehearsal proved byte-identical (154/0 under the
// old QBE_MIDCONS=1 hatch).  The old Zig route stays selectable for a bisect
// with QBE_MIDZIG=1 — an EMIT-level hatch on this tree, because the flip
// deleted the flipped prims' Zig handlers: a QBE_MIDZIG=1 build's .ssa
// references rt_prim_* symbols that no longer exist and fails at LINK time,
// loudly.  The pre-flip opt-in name QBE_MIDCONS is RETIRED (scripts that set
// it now get the default, which is what they asked for).  Requires the
// injection (QBE_NOMIDRT=1 removes the defun and the route falls back to
// Zig rather than calling an absent function).
const QBE_MIDCONS = process.env.QBE_MIDZIG !== '1';
// QBE_NORTLEAN=1 DISABLES the Rt lean ABI (osier-midabi): every Rt.* defun
// goes back to the generic closure-ABI shape — :val BY-VALUE args, an 80-byte
// :ret return, rt_bounce at every call site, and rt_frame_enter machinery on
// every callee — which is the pre-midabi (fat) emission.  It exists for the
// same purpose as QBE_NOFLATTEN/QBE_NOREP: A/B the ABI on the SAME source —
// it is the corpus attribution hatch for the lean re-freeze (hatch ON
// reproduces the pre-midabi committed baseline byte-for-byte).  Default OFF
// (the lean ABI is the point of the flip's recovery).
const QBE_RTLEAN = process.env.QBE_NORTLEAN !== '1';
// QBE_NOMONO=1 DISABLES the S5/M2 specialiser (Mid/Qbe/Monomorphise.elm):
// no polymorphic defun is cloned at its call sites' instantiations, so the
// emitted .ssa is the pre-S5 emission on the SAME source.  Same purpose as
// QBE_NOFLATTEN/QBE_NOREP: it exists so the pass can be A/B'd on one source —
// the corpus attribution hatch (QBE_NOMONO=1 must reproduce the pre-S5
// committed baseline byte-for-byte), and the structural gate's off arm.
// Default ON.
const QBE_MONO = process.env.QBE_NOMONO !== '1';
// QBE_NODEFUNC=0 DISABLES the DEFUNCTIONALISER (Mid/Qbe/Defunc.elm, rule A): a
// `let`-bound lambda used exactly once as the head of a saturated application
// keeps its closure and its `rt_apply` dispatch instead of becoming a direct
// call to a lifted `defunc$…` defun.  Same purpose as QBE_NOMONO: it exists so
// the pass can be A/B'd on the SAME source — knob off must reproduce the base
// emission byte for byte, which is what makes the structural probes
// fail-able.  It is the ROLLBACK hatch, so the DEFAULT IS ON and the spelling
// is `=0` (a truthy-style `=1` would have inverted it).  WORD ARM ONLY: the
// pass is gated on `wordVal` too, and the word arm is the only arm (V3 deleted
// the val one).  Default ON.
const QBE_DEFUNC = process.env.QBE_NODEFUNC !== '0';
// QBE_NOAFFINE=0 DISABLES the AFFINE ANALYSIS (Mid/Qbe/Affine.elm, arc U1):
// the per-defun use-count walk, the call graph's Tarjan SCCs and the per-param
// callee summaries are not computed at all.  It is the ROLLBACK hatch, so the
// DEFAULT IS ON and the spelling is `=0` (mirroring QBE_NODEFUNC).  U1 rewrites
// NOTHING — the pass returns the program it was handed — so both arms emit the
// same bytes today; the flag exists because U2/U3's rewrites hang off it.
// WORD ARM ONLY: gated on `wordVal` too, and the word arm is the only arm (V3
// deleted the val one).
const QBE_AFFINE = process.env.QBE_NOAFFINE !== '0';
// QBE_NODEADFN=1 DISABLES THE DEAD DEFUN ELIMINATION (U1/P2,
// Mid/Qbe/Peephole.dropUnreachable): the reachability walk that deletes the
// runtime defuns an artifact cannot enter.  The pass is SOUND BY CONSTRUCTION
// (the emitted module is closed — qbe refuses an undefined symbol), so the
// hatch exists for attribution, not for correctness: knob-on minus knob-off is
// exactly the set of deleted functions.  Spelling `=1` (a `NO*` name means
// "turn off"), DEFAULT ON.  WORD ARM ONLY: gated on `wordVal` too, and V3
// deleted the val arm.
const QBE_DEADFN = process.env.QBE_NODEADFN !== '1';
// QBE_NOCLONEMERGE=1 DISABLES THE MONO-CLONE DEDUP (U2/P3,
// Mid.QbeModule.dedupeClones): two clones of ONE source defun with the same
// emitted body (same source key, via the first `_x24` of the mangled name) are
// merged after lowering — the group's member with the SHORTEST NAME is kept
// (the plan's first-in-module-order rule GROWS the seed by +4.8 MB, MEASURED)
// and every call target and `$desc` data item is rewritten to it.  Sound by
// construction: the kept body IS the deleted one (compared as a canonicalized
// whole function), and a group also requires equal param ABIs and equal `$desc`
// arity words (the closure's call arity).  Spelling `=1` (a `NO*` name means
// "turn off"), DEFAULT ON.
// Knob-off reproduces the pre-P3 emit byte for byte, so this is the rollback
// hatch AND the attribution oracle.  WORD ARM ONLY, gated on `wordVal` too.
const QBE_CLONEMERGE = process.env.QBE_NOCLONEMERGE !== '1';
// QBE_AFFINECENSUS=1 REPORTS the affine analysis's counters (the single-use
// binder pool and how it partitions into fresh-cell stores / reads / unknown,
// the parameters proven not-retained, the SCC and edge counts, and the
// per-class exclusions) as ONE `# affine: k=v …` comment line prepended to
// each emitted .ssa.  It is a MEASUREMENT hatch exactly like QBE_TYPECENSUS /
// QBE_LOWCENSUS: the pass always counts, but OFF (the default, and the corpus
// gate's state) prepends nothing, so the baseline is byte-identical and this
// analysis-only unit moves no artifact.
const QBE_AFFINECENSUS = process.env.QBE_AFFINECENSUS === '1';
// THE VALUE REPRESENTATION (perf VR3b/VR3d): the WORD arm is the ONLY arm —
// ONE tagged word per value instead of the 40-byte {tag, payload} struct
// (Mid.RtLayout.wordLayout; the tag lives in the low 3 bits, body strides
// shrink, the 2-word GC header does not move).
//
// VAL-REMOVAL V3 DELETED THE VAL ARM and VAL-REMOVAL 0.8 deleted the KNOB: the
// representation is not a switch any more, so `QBE_VALREP` is REFUSED for EVERY
// value (`=val` and `=word` alike).  It stays PARSED only so a stale invocation
// gets a sentence naming what happened instead of silently compiling the word
// arm and printing a headline about a representation nobody chose — and because
// the refusal IS the absence pin: it is the one place "there is no val arm" is
// observable once `RtLayout.valLayout` and the splice's arm parameter are gone.
// A refusal is exit 2 and nothing is compiled.
//
// THE CHOKE POINT IS UNCHANGED IN KIND (VR3b1): a construct the word arm
// cannot lower still stops at Mid.Qbe.Lower's wordArmUnsupported with a loud
// error NAMING it, rather than emitting half-word code — a half-flipped emit
// LINKS CLEANLY and then reads another representation's bytes at the wrong
// offset, so the arm must fail, never half-work.  As of VR3d the corpus
// reaches no such construct (census: 125 both / 34 same-error / 0 blocked);
// the seat stays because the next ported construct is what will reach it.
const QBE_VALREP_RAW = process.env.QBE_VALREP;
// THE DELETED ARM KEEPS ITS OWN SENTENCE (it is the absence pin, and `val` is
// what a reader of an old script will type); every other value — including the
// `word` that used to be the way forward — gets the KNOB-IS-GONE one.
if (QBE_VALREP_RAW !== undefined) {
  if (QBE_VALREP_RAW === 'val') {
    console.error(
      "run.js: QBE_VALREP=val is DELETED (VAL-REMOVAL V3) - the 40-byte {tag,payload} value cell " +
      "is gone; the word is the only value representation and it is not a choice: QBE_WORDWIDTH=64|32"
    );
  } else {
    console.error(
      `run.js: QBE_VALREP='${QBE_VALREP_RAW}' is gone along with the val arm (VAL-REMOVAL 0.8) - ` +
      "the value representation is not a switch any more; unset QBE_VALREP and set QBE_WORDWIDTH=64|32"
    );
  }
  process.exit(2);
}
// OSIER_BACKEND=js selects THE JS BACKEND (handoff-jsbackend U1): the same
// front end, `Mid.JsModule`/`Mid.Js.Emit` instead of `Mid.QbeModule`, so the
// group's output file holds JavaScript text rather than QBE IL.  Unset (or
// "qbe") is the QBE arm, and this switch does not touch its path.
const OSIER_BACKEND = process.env.OSIER_BACKEND || 'qbe';
if (!['qbe', 'js'].includes(OSIER_BACKEND)) {
  console.error(`run.js: OSIER_BACKEND='${OSIER_BACKEND}' is not a backend (expected 'qbe' or 'js')`);
  process.exit(2);
}
// THE JS BACKEND IS WORD@32 AND NOTHING ELSE, and it says so BEFORE any compile
// work (plan F1/F6; VAL-REMOVAL V2/J1).  Until V3 the arm was named explicitly
// because `val` was the shipping js path; that arm is DELETED, so the only arm
// left is the word, and the one thing that still has to be said is the WIDTH —
// a 64-bit word does not fit a JS double (BigInt is parked, plan F1).  The
// width guard is below, where QBE_WORDWIDTH is known.
// QBE_WORDWIDTH=32|64 — THE WORD ARM'S WORD WIDTH (VAL-REMOVAL V1/U1a).  The
// word representation is ONE tagged word per value; 64 is the shipping width
// (`Mid.RtLayout.wordLayout`, QBE `l`) and 32 selects the narrower instance
// (`word32Layout`, QBE `w`) that the js/wasm lane will port onto.  UNSET IS 64,
// and the default must not move a byte: the instance is chosen at the ONE
// selection site (`Mid.QbeModule.layoutOf`), and `wordLayout` is unchanged by
// the knob existing.
//
// AN UNKNOWN VALUE IS REFUSED, never resolved to 64 (the QBE_VALREP precedent
// above): a typo must not measure the other width and print a headline about
// the one that was asked for.
const QBE_WORDWIDTH_RAW = process.env.QBE_WORDWIDTH;
if (QBE_WORDWIDTH_RAW !== undefined && !['32', '64'].includes(QBE_WORDWIDTH_RAW)) {
  console.error(`run.js: QBE_WORDWIDTH='${QBE_WORDWIDTH_RAW}' is not a word width (expected '32' or '64')`);
  process.exit(2);
}
const QBE_WORDWIDTH = QBE_WORDWIDTH_RAW === undefined ? 64 : parseInt(QBE_WORDWIDTH_RAW, 10);
// OSIER_MODULE_MB=<n> — THE js/wasm ARTIFACT'S MEMORY BUDGET, in MiB
// (`Mid.Wasm.Emit.pinnedMaxPages`'s doc has the why: the default 64 MiB / 1024
// pages is the same budget the native arm's heap is written against, and a
// PROGRAM that IS a compiler — the self-host door — legitimately needs more).
// UNSET IS 64, so every artifact the gates and the corpus emit is byte-
// identical to before the knob existed.  It reaches the emit as PAGES
// (`Mid.WasmModule.compileEntry`'s moduleMb argument), and the emit's own
// `checkHeapLayout` refuses a ceiling past the word arm's fixnum limit
// (2^28 = 256 MiB), so the bound is stated where the layout is checked.
// AN UNKNOWN VALUE IS REFUSED, never resolved to 64 (the QBE_WORDWIDTH rule
// above): a typo must not measure the default budget and print a headline
// about the one that was asked for.
const OSIER_MODULE_MB_RAW = process.env.OSIER_MODULE_MB;
if (OSIER_MODULE_MB_RAW !== undefined &&
    !(/^[0-9]+$/.test(OSIER_MODULE_MB_RAW) && parseInt(OSIER_MODULE_MB_RAW, 10) > 0)) {
  console.error(`run.js: OSIER_MODULE_MB='${OSIER_MODULE_MB_RAW}' is not a memory budget in MiB (expected a positive integer)`);
  process.exit(2);
}
const OSIER_MODULE_MB = OSIER_MODULE_MB_RAW === undefined ? 64 : parseInt(OSIER_MODULE_MB_RAW, 10);
// THE COMBINATIONS THAT HAVE NO MEANING ARE REFUSED BY NAME, not ignored.
// After V3 there is exactly ONE arm, so the only pairing left to refuse is the
// js backend's width: it models the 4-byte word and has no 64-bit instance (a
// 64-bit word does not fit a JS double).  The two arms-together refusals this
// block used to carry (`js + val + 32`, `val + 32`) are gone with the val arm.
if (OSIER_BACKEND === 'js' && QBE_WORDWIDTH === 64) {
  console.error(
    'run.js: OSIER_BACKEND=js has no 64-bit word — a 64-bit word does not fit a JS number; ' +
    'BigInt is parked (plan F1). Set QBE_WORDWIDTH=32 for the js word model'
  );
  process.exit(2);
}
// QBE_NOCONSARR=1 RESTORES the pre-(A) two-word cons representation (cons as
// two interior pointers into a 2-element array, the old fused-pair shape).
// It is the corpus attribution hatch for (A): QBE_NOCONSARR=1 must reproduce
// the 00cc7da corpus byte-for-byte.  Default OFF (cons is ONE pointer).
const QBE_CONSARR = process.env.QBE_NOCONSARR !== '1';
// QBE_NOREC=1 RESTORES the pre-(E) assoc-chain record representation: every
// record build/get/update site emits the old cons/@p/emptylist/assoc/snd
// chain route.  It is the corpus attribution hatch for (E): QBE_NOREC=1 +
// QBE_NOCONSARR=1 must reproduce the 00cc7da corpus byte-for-byte.  Default
// OFF (records are positional).
const QBE_REC = process.env.QBE_NOREC !== '1';
// QBE_NOEQPTRFAST=1 DISABLES the `Rt.=` name-pointer fast path (stage 3,
// zigretire): the symbol/symbol and symbol/prim equality arms fall back to the
// pure byte walk (`Rt.symEq`) with no pointer-identity short-circuit.  It is
// the corpus attribution hatch for that change — QBE_NOEQPTRFAST=1 must
// reproduce the pre-change corpus byte-for-byte.  Default OFF (fast path ON).
const QBE_EQPTRFAST = process.env.QBE_NOEQPTRFAST !== '1';
// QBE_NOTYPESPEC=1 DISABLES the binder-map type specialization (unit B): the
// MTagEq payload-pointer inline, the Int binder-map operands, and the record
// field-type operands all fall back to the pre-change emission.  It is the
// corpus attribution hatch for that unit — QBE_NOTYPESPEC=1 must reproduce the
// pre-change corpus byte-for-byte.  Default OFF (type specialization ON).
const QBE_TYPESPEC = process.env.QBE_NOTYPESPEC !== '1';
// QBE_TYPECENSUS=1 REPORTS Gap-E E1's join census (how many expression nodes
// the checker's record answered, how the integer-literal sites split by
// checker type, and the deny-on-conflict count) as ONE `#` comment line
// prepended to each emitted .ssa.  It is a MEASUREMENT hatch, not an emission
// switch: OFF (the default, and the corpus gate's state) prepends nothing, so
// the baseline is byte-identical; ON changes only that comment line.
const QBE_TYPECENSUS = process.env.QBE_TYPECENSUS === '1';
// QBE_LOWCENSUS=1 REPORTS the LOWERING's own counters — how every record read
// splits between the positional route and each assoc-route denial reason, how
// the `+ - *` and comparison sites at the WORD arm's runtime route split by
// operand type fact (and what the untyped operands are shaped like), and every
// `Rt.boxInt` the emitter writes by provenance — as ONE `# lowcensus: k=v …`
// comment line prepended to each emitted .ssa.  It is a MEASUREMENT hatch like
// QBE_TYPECENSUS: the counters are always counted and NOTHING reads one, so
// OFF (the default, and the corpus gate's state) prepends nothing and the
// baseline is byte-identical; ON changes only that comment line.
const QBE_LOWCENSUS = process.env.QBE_LOWCENSUS === '1';
// OSIER_TYPES_OUT=1 opens M1 U3's REPORTING CHANNEL: Main.elm's emit payload
// becomes `{bundles, types}` (one types entry per group, the group's closed
// annotation holes as JSON TEXT), and this driver writes each group's
// `<output>.types.json` beside its output — plus, in the `--stage` lane,
// `$OSIER_STAGE_DIR/M1Types.elm` (`typesJson : String`) so a stage-1 generator
// can read the inferred types as text.  DEFAULT OFF, and OFF is byte-identical:
// the payload stays the bare array, no sidecar is written, and the corpus and
// the gate run with it off (the corpus gate is the OFF-path oracle).
const OSIER_TYPES_OUT = process.env.OSIER_TYPES_OUT === '1';
// M3 U1 — THE HOLE MODEL HATCH. `OSIER_HOLE_MODEL=<path>` turns it ON: when a
// hole's bounded Djinn-style search REFUSES (the one named refusal, never the
// shape refusals), the group's compile records a REQUEST and this driver runs
// the compile a SECOND time with the model's candidates supplied — the
// two-phase driver below. `OSIER_HOLE_K` (default 8) bounds how many
// candidates one hole is handed, and `OSIER_HOLE_SEED` (default 0) is the
// sampler's seed. UNKNOWN OR EMPTY = OFF, and OFF is one invocation with the
// payload unchanged, so the corpus and the gate (which never set any of the
// three) are byte-identical: `rg OSIER_HOLE tools/ tests/elm-fixtures` is the
// measurement that no script sets them.
//
// A BAD VALUE IS A LOUD REFUSAL, not a silent default: a K that parses as
// nothing would otherwise mean "some number" and the run would pin a bound
// nobody chose (the QBE_VALREP precedent).
//
// WHAT THE PATH NAMES (M3 U2): a `.m3bin` WEIGHT FILE gets the real runner
// (`tools/m3-runner.mjs`: loader, int8 forward, seeded top-k sampling); any
// other path gets U1's fixed-table stub (`tools/m3-stub.mjs`). Both answer the
// same `answer(requests, opts)` interface, so the two-phase driver below does
// not know which one it called — and the pre-U2 rows, which point at the stub,
// are unchanged.
const OSIER_HOLE_MODEL = process.env.OSIER_HOLE_MODEL || '';
function holeIntEnv(name, dflt, min) {
  const raw = process.env[name];
  if (raw === undefined || raw === '') return dflt;
  if (!/^[0-9]+$/.test(raw) || parseInt(raw, 10) < min) {
    console.error(`run.js: ${name}='${raw}' is not an integer >= ${min}`);
    process.exit(2);
  }
  return parseInt(raw, 10);
}
const OSIER_HOLE_K = holeIntEnv('OSIER_HOLE_K', 8, 0);
const OSIER_HOLE_SEED = holeIntEnv('OSIER_HOLE_SEED', 0, 0);
const QBE_TYPECTLIT = process.env.QBE_NOTYPECTLIT !== '1';
// splice ABOVE is what consumes it — see the flag's own comment there.
// QBE_MIDDRIVER is GONE (stage 6 B4, "the shrink"): the Zig arm that flag
// selected (rt_die/rt_halt/rt_frame_*/rt_apply/rt_bounce/rt_tail_known/
// rt_prim/`main` in tools/qbe/rt.zig) is DELETED, so the flag no longer
// selects anything.  A stale script that still sets QBE_MIDDRIVER=0 must die
// LOUDLY rather than silently getting the Mid route — the attribution window
// closed at B4.  QBE_MIDDRIVER=1 (or its absence) is the only route and is
// accepted silently.
if (process.env.QBE_MIDDRIVER === '0') {
  console.error('run.js: QBE_MIDDRIVER=0 is no longer supported — the Zig arm is gone; the attribution window closed at B4. The Mid driver is the only route.');
  process.exit(2);
}
// THE MIDGC GUARD, data-driven (zigretire stage 5 PART 3 — the lesson: a
// guard that names ONE incompatible flag is not a guard; this arc paid for
// that twice).  Since zighost Z0 the Mid collector is the ONLY collector, so
// every flag its seats DEPEND on must be present ALWAYS — there is no route
// left on which withholding one is sound.  MIDGC_DEPENDS_ON is the COMPLETE
// enumeration of those flags:
// each entry names the env that turns the dependency OFF, what the dependency
// is, and why the combination is a SILENT wrong answer (never a loud link
// error, which is why a by-hand `if` per flag keeps leaking holes).
//
// DEPENDENCIES (complete, 2026-10-12; QBE_MIDHOST entry RETIRED at O4):
//   1. the LEAN ABI — the Mid routes (lowerCon / lowerClosure /
//      midGcAllocSeat / lowerRecordLitPos / lowerRecordUpdateClosed)
//      hard-code the lean call shape (3 pointer args + a count word, direct
//      :val return).  With QBE_NORTLEAN=1 the Rt callees lower FAT, so the
//      mix links and then reads the wrong registers.  (stage-5 review finding 5)
//   2. the MID RUNTIME — QBE_NOMIDRT=1 withholds the Rt program, so the
//      q_Rt_* seats the collector and routes call are never emitted: no
//      q_Rt_x2eallocVector export, the weak extern resolves to 0, and
//      applyGo's partial arm silently reverts to the Zig allocator — a
//      cross-heap edge that SEGVs with no diagnostic.  (stage-5 PART 2 review)
//
// NOTE the entry is the only one whose incompatible value is '0', not '1' (the
// dependent flag is ON by default now), hence the per-entry `val`.
//
// The tools/qbe/qbe-check.sh "midgc-guard" row greps THIS list and re-runs
// run.js with each `off` flag, asserting exit 2.  WHAT THAT ROW ACTUALLY PINS
// (and does not pin — corrected 2026-10-12, stage-5 PART 3 review):
//   * it pins DELETION: the row asserts the list is non-empty, so a refactor
//     that deletes the enumeration fails there, not silently;
//   * it pins LIST<->LOOP CONSISTENCY: list and loop are the same variable, so
//     the check cannot drift from the guard;
//   * it CANNOT see an OMITTED flag — a dependency added to the code without a
//     list entry compiles on, and the row re-tests only what it NAMES.
// COMPLETENESS of the enumeration is therefore a REVIEW obligation, not a
// mechanical one — and the string hole that motivated this correction shows
// the structural limit: QBE_NOSTRINGINTERN is read in rt.zig main, not run.js,
// so NO list here could enumerate it.  That hole is closed STRUCTURALLY
// (string literals are emitted as static data — rt_string is not called at
// all), pinned by probe-midgc-string.sh's zero-rt_string-emission
// assert, not by this guard.
const MIDGC_DEPENDS_ON = [
  { off: 'QBE_NORTLEAN', dep: 'the lean ABI', why: 'the Mid routes hard-code the lean call shape (3 pointer args + a count word, direct :val return), which mixes with the FAT QBE_NORTLEAN callees into a link-and-read-the-wrong-registers' },
  { off: 'QBE_NOMIDRT', dep: 'the Mid runtime', why: 'withholding the Rt program removes the q_Rt_* seats the collector and routes call, so the partial-application path silently reverts to the Zig allocator (a cross-heap edge that SEGVs)' },
];
for (const d of MIDGC_DEPENDS_ON) {
  if (process.env[d.off] === (d.val || '1')) {
    console.error(`run.js: the Mid collector requires ${d.dep} (${d.off}=${d.val || '1'} is incompatible — ${d.why})`);
    process.exit(2);
  }
}
// QBE_ENTRY: the defun key the QBE backend roots reachability from
// ("<Mod>.<fn>").  REQUIRED in the single-fixture CLI; the batch mode reads
// one entry PER GROUP from the manifest instead.
const QBE_ENTRY = process.env.QBE_ENTRY || '';

// V8's stack limit CANNOT be raised once node has started, and the QBE
// backend's lowering runs non-tail-recursive passes (Peephole.forwardBlock)
// over per-block instruction lists.  The gate fixtures and the whole-compiler
// emit (rooted at NativeMain.main) stay comfortably inside the default, but a
// compile that roots reachability at an arbitrary deep defun (the per-file
// groups of tools/selfhost-audit.sh — e.g. Elm.Parser.Declarations.declaration,
// one enormous parser-combinator expression) can exceed it.  RUN_STACK_KB=<kb>
// re-executes this driver once with --stack-size=<kb> so such callers keep
// using the ordinary entry points.  Unset => no re-exec, no behaviour change.
// (This is the same mechanism the retired MIDTIER_STACK knob provided.)
if (process.env.RUN_STACK_KB && !process.env.RUN_STACK_KB_DONE) {
  // The flag stays in argv for the child (it passes process.argv.slice(1)),
  // and this process writes no trace: the child sees every read this one does.
  if (TRACE) TRACE.skip = true;
  const res = require('child_process').spawnSync(
    process.execPath,
    ['--stack-size=' + process.env.RUN_STACK_KB].concat(process.argv.slice(1)),
    { stdio: 'inherit', env: Object.assign({}, process.env, { RUN_STACK_KB_DONE: '1' }) }
  );
  process.exit(res.status === null ? 1 : res.status);
}

// The trace flag has done its job (the wrappers are installed and the re-exec
// case is the child's): strip it so every argument parser below — usage(),
// --stage, --interpret, --batch and the single-fixture lane — sees exactly the
// compile it was handed.
if (TRACE_ARG) process.argv.splice(TRACE_ARG.i, TRACE_ARG.n);

const { Elm } = require('./compiler.js');

// THE `--interpret` LANE (handoff-mid-interp): the SAME front end, one
// INTERPRETER instead of the emitter (Mid/Interp.elm).  The lane does not write
// an .ssa and never runs qbe/cc: it evaluates the Mid.Ir program and prints
// what the program printed.  The payload crosses the port as
//   "ok <exitCode> <stdout hex>|<stderr hex>"   or   "err <message>"
// so the program's BYTES survive exactly (a JSON string would re-encode them).
//
// `onResult` turns the lane into a FUNCTION: the emit callback hands the
// program's BYTES back to the caller (stdout/stderr as Buffers, the exit code)
// instead of writing them out and exiting.  The `--stage` lane needs exactly
// that — the generator's stdout IS the text of the next module — so it is the
// same lane and the same flag object, with the framing decision left to the
// caller.  `onError` does the same for the core's `err ` refusal.
function runInterpret({ sources, mids, entry, args, mode, onResult, onError }) {
  const app = Elm.Main.init({
    flags: {
      corpusSourcesJson: JSON.stringify(CORPUS),
      groupsJson: JSON.stringify([sources]),
      midsJson: JSON.stringify([mids]),
      entriesJson: JSON.stringify([entry]),
      runtimePartsJson: RUNTIME_PARTS_JSON,
      qbeFlatten: QBE_FLATTEN,
      qbeRep: QBE_REP,
      qbePrimDirect: QBE_PRIMDIRECT,
      qbeMidRt: QBE_MIDRT,
      qbeMidCons: QBE_MIDCONS,
      qbeRtLean: QBE_RTLEAN,
      qbeMono: QBE_MONO,
      qbeDefunc: QBE_DEFUNC,
      qbeAffine: QBE_AFFINE,
      qbeDeadFn: QBE_DEADFN,
      qbeCloneMerge: QBE_CLONEMERGE,
      qbeAffineCensus: QBE_AFFINECENSUS,
      qbeConsArr: QBE_CONSARR,
      qbeRec: QBE_REC,
      qbeEqPtrFast: QBE_EQPTRFAST,
      qbeTypeSpec: QBE_TYPESPEC,
      qbeTypeCensus: QBE_TYPECENSUS,
      qbeLowCensus: QBE_LOWCENSUS,
      qbeTypeCtlLit: QBE_TYPECTLIT,
      qbeMidGcYoung: QBE_MIDGC_YOUNG,
      qbeCseLevel: QBE_NOCSE,
      qbeLeafFree: QBE_LEAFFREE,
      qbeFastPayload: QBE_FASTPAYLOAD,
      // THE HOST INTERPRETER IS THE 64-BIT WORD (VAL-REMOVAL O3): it evaluates Mid on
      // this machine and emits nothing, so the width knob has no reader here.  Stated as
      // 64 rather than threaded, so the flag record says what the lane does.
      qbeWordWidth: 64,
      // ...and the memory budget has no reader here either (this lane emits
      // nothing).  Stated as the default, for the same reason.
      qbeModuleMb: 64,
      qbeWordArmProbe: '',
      word32Probe: process.env.OSIER_WORD32_PROBE === '1',
      interpretEntry: entry,
      interpretMode: mode,
      interpretArgsJson: JSON.stringify(args),
      backend: OSIER_BACKEND,
      // The reporting channel is a COMPILE-GROUP lane (see compileGroups): the
      // interpreter answers a result string, so `types` has no meaning here.
      reportTypes: false,
      // M3's hatch is a COMPILE-GROUP lane too (the two-phase driver is
      // `compileGroups`'): the interpreter never records a request, so these are
      // the OFF values. They MUST be present — an Elm flag record with a missing
      // field crashes at init, which is a stage-lane failure with no diagnostic.
      holeModel: '',
      holeK: OSIER_HOLE_K,
      holeSeed: OSIER_HOLE_SEED,
      holeCandidatesJson: '',
    },
  });

  app.ports.emit.subscribe((msg) => {
    let out;
    try {
      out = JSON.parse(msg)[0];
    } catch (e) {
      console.error('run.js: bad interpret payload (not JSON)');
      process.exit(1);
    }
    if (typeof out !== 'string') {
      console.error('run.js: bad interpret payload (not a string)');
      process.exit(1);
    }
    if (out.startsWith('err ')) {
      if (onError) {
        onError(out.slice(4));
        return;
      }
      console.error(out.slice(4));
      process.exit(1);
    }
    if (mode === 'dump') {
      process.stdout.write(out);
      process.exit(0);
    }
    const m = /^ok (-?\d+) ([0-9a-f]*)\|([0-9a-f]*)([\s\S]*)$/.exec(out);
    if (!m) {
      console.error('run.js: bad interpret result: ' + out.slice(0, 200));
      process.exit(1);
    }
    const stdout = Buffer.from(m[2], 'hex');
    const stderr = Buffer.from(m[3], 'hex');
    if (onResult) {
      onResult({ stdout, stderr, code: parseInt(m[1], 10), tail: m[4] });
      return;
    }
    if (stdout.length > 0) process.stdout.write(stdout);
    if (stderr.length > 0) process.stderr.write(stderr);
    if (m[4]) process.stderr.write(m[4]);
    process.exit(parseInt(m[1], 10));
  });

  setTimeout(() => {
    console.error('run.js: timed out waiting for the interpret emit port');
    process.exit(1);
  }, 600000);
}

// Compile `groups` (array of { sources: [String], output: String, entry:
// String }) in ONE process.  Each group's QBE IL text (or "err <msg>") lands
// in its output file.
//
// `opts.typesModule` (M1 U3, the `--stage` lane only): when OSIER_TYPES_OUT=1,
// ALSO write `opts.typesModule` = `module M1Types exposing (typesJson)` with
// the group's hole report as a String literal, so the stage-1 generator's
// generated module can read the inferred types as TEXT (`typesJson`) instead of
// a second out-of-band channel.
function compileGroups(groups, opts) {
  opts = opts || {};
  // THE M3 TWO-PHASE DRIVER (handoff-m3-plan §3 1e). With the hatch OFF (the
  // default, and the corpus's and the gate's state) `phase` is 0 and this
  // function is exactly the single invocation it always was. With it ON:
  //
  //   phase 1 — compile with the hatch, no candidates: every group whose hole
  //             search refused answers its `requests`. NOTHING is written yet
  //             (plan §5-vi): a refused group's artifact is the named refusal,
  //             and writing it before the model has answered would leave a
  //             stale "err ..." beside a hole phase 2 is about to fill.;
  //   phase 2 — ONE batched call to the model's runner, then a second compile
  //             of the SAME sources with `holeCandidatesJson` set, and only
  //             THAT invocation's outputs are written.
  //
  // When phase 1 collects no request (no refused hole) the outputs it produced
  // ARE the answer, so they are written and no second invocation runs — the
  // "hatch on, nothing to ask" case costs one compile, exactly like the hatch
  // off. A runner that throws falls back to the phase-1 outputs and exits
  // nonzero: the artifact on disk stays the named refusal (never half filled),
  // and the failure is louder than a compile that simply had no help.
  const hatchOn = OSIER_HOLE_MODEL !== '';
  const phase = opts.holePhase === undefined ? (hatchOn ? 1 : 0) : opts.holePhase;
  const candidatesJson = opts.holeCandidatesJson || '';
  const app = Elm.Main.init({
    flags: {
      corpusSourcesJson: JSON.stringify(CORPUS),
      groupsJson: JSON.stringify(groups.map((g) => g.sources)),
      midsJson: JSON.stringify(groups.map((g) => g.mids)),
      entriesJson: JSON.stringify(groups.map((g) => g.entry)),
      runtimePartsJson: RUNTIME_PARTS_JSON,
      qbeFlatten: QBE_FLATTEN,
      qbeRep: QBE_REP,
      qbePrimDirect: QBE_PRIMDIRECT,
      qbeMidRt: QBE_MIDRT,
      qbeMidCons: QBE_MIDCONS,
      qbeRtLean: QBE_RTLEAN,
      qbeMono: QBE_MONO,
      qbeDefunc: QBE_DEFUNC,
      qbeAffine: QBE_AFFINE,
      qbeDeadFn: QBE_DEADFN,
      qbeCloneMerge: QBE_CLONEMERGE,
      qbeAffineCensus: QBE_AFFINECENSUS,
      qbeConsArr: QBE_CONSARR,
      qbeRec: QBE_REC,
      qbeEqPtrFast: QBE_EQPTRFAST,
      qbeTypeSpec: QBE_TYPESPEC,
      qbeTypeCensus: QBE_TYPECENSUS,
      qbeLowCensus: QBE_LOWCENSUS,
      qbeTypeCtlLit: QBE_TYPECTLIT,
      qbeMidGcYoung: QBE_MIDGC_YOUNG,
      qbeCseLevel: QBE_NOCSE,
      qbeLeafFree: QBE_LEAFFREE,
      qbeFastPayload: QBE_FASTPAYLOAD,
      qbeWordWidth: QBE_WORDWIDTH,
      qbeModuleMb: OSIER_MODULE_MB,
      qbeWordArmProbe: process.env.QBE_WORDARM_PROBE || '',
      word32Probe: process.env.OSIER_WORD32_PROBE === '1',
      interpretEntry: '',
      interpretMode: '',
      interpretArgsJson: '[]',
      backend: OSIER_BACKEND,
      reportTypes: OSIER_TYPES_OUT,
      holeModel: OSIER_HOLE_MODEL,
      holeK: OSIER_HOLE_K,
      holeSeed: OSIER_HOLE_SEED,
      holeCandidatesJson: candidatesJson,
    },
  });

  app.ports.emit.subscribe((msg) => {
    let payload;
    try {
      payload = JSON.parse(msg);
    } catch (e) {
      console.error('run.js: bad emit payload (not JSON)');
      process.exit(1);
    }
    // TWO PAYLOAD SHAPES, and the flag decides which Main sends: the bare
    // per-group ARRAY (the historical shape, and the OFF path's bytes) or
    // `{bundles, types}` when OSIER_TYPES_OUT=1 — and `{bundles, types,
    // requests}` when the hole hatch is on (M3 U1). Accepting all three here
    // keeps a stale compiler.js from being a mystery: an array simply carries
    // neither channel.
    const bundles = Array.isArray(payload) ? payload : payload && payload.bundles;
    const types = (Array.isArray(payload) || !payload || !Array.isArray(payload.types)) ? [] : payload.types;
    const requests = (Array.isArray(payload) || !payload || !Array.isArray(payload.requests)) ? [] : payload.requests;
    if (!Array.isArray(bundles) || bundles.length !== groups.length) {
      console.error(
        `run.js: expected ${groups.length} outputs, got ` +
        `${Array.isArray(bundles) ? bundles.length : 'non-array'}`
      );
      process.exit(1);
    }
    const writeAll = () => {
      for (let i = 0; i < groups.length; i++) {
        // THE JS BACKEND'S REFUSAL IS A PROCESS FAILURE, never an artifact: a
        // `.js` output file holding "err <msg>" would be a broken program that
        // `node out.js` reports as a SyntaxError, far from the compiler error
        // that caused it.  The QBE lane keeps writing its own error text into the
        // .ssa (the corpus artifacts and the compile_error rows are read that
        // way), so this branch is the JS arm only.
        if (OSIER_BACKEND === 'js' && typeof bundles[i] === 'string' && bundles[i].startsWith('err ')) {
          console.error(bundles[i].slice(4));
          process.exit(1);
        }
        fs.writeFileSync(groups[i].output, bundles[i]);
        // M1 U3: the group's closed annotation holes, beside its output. The
        // TEXT is Main's (`HoleReport.json`) — this driver writes the bytes it
        // was handed, so the sidecar and the in-process report cannot render a
        // type two ways. A group that refused carries `"[]"`: no hole was
        // reported, which is the honest answer, not a missing file.
        if (OSIER_TYPES_OUT) {
          fs.writeFileSync(groups[i].output + '.types.json', (types[i] === undefined ? '[]' : types[i]) + '\n');
        }
      }
      if (OSIER_TYPES_OUT && opts.typesModule) {
        const all = types.length === 0 ? '[]' : types[0];
        fs.writeFileSync(opts.typesModule, m1TypesModule(all));
      }
    };
    if (phase === 1) {
      const collected = [];
      for (let i = 0; i < groups.length; i++) {
        for (const request of (requests[i] || [])) collected.push(request);
      }
      if (collected.length === 0) {
        writeAll();
        process.exit(0);
      }
      let answer;
      try {
        // The runner is imported HERE, not at the top: with the hatch off this
        // module is never loaded at all, so a broken runner cannot move an OFF
        // run's bytes or its exit code.
        //
        // WHICH RUNNER (M3 U2): the model file's EXTENSION decides. `.m3bin` is
        // a weight file and only `tools/m3-runner.mjs` can read one, so it gets
        // the real loader/sampler; anything else is U1's fixed-table stub, which
        // is what every pre-U2 row points at (`OSIER_HOLE_MODEL=tools/m3-stub.mjs`)
        // — so the extension, not the filename, is the switch and those rows keep
        // passing untouched.
        const runnerFile = /\.m3bin$/i.test(OSIER_HOLE_MODEL) ? 'm3-runner.mjs' : 'm3-stub.mjs';
        const runner = require(path.join(__dirname, '..', 'tools', runnerFile));
        answer = runner.answer(collected, { k: OSIER_HOLE_K, seed: OSIER_HOLE_SEED, model: OSIER_HOLE_MODEL });
        if (answer === null || typeof answer !== 'object' || Array.isArray(answer)) {
          throw new Error('the runner did not answer an object');
        }
      } catch (e) {
        // PHASE-1 BEHAVIOR, loudly: the refusal artifacts are written, the
        // exit is nonzero, and nothing half-filled is left on disk.
        console.error(`run.js: the hole model runner failed (${e && e.message ? e.message : e}); writing the phase-1 refusals`);
        writeAll();
        process.exit(1);
      }
      if (Object.keys(answer).length === 0) {
        // The model has nothing for any request: no second compile is needed,
        // and phase 1's outputs are the whole answer.
        writeAll();
        process.exit(0);
      }
      compileGroups(groups, Object.assign({}, opts, {
        holePhase: 2,
        holeCandidatesJson: JSON.stringify(answer),
      }));
      return;
    }
    writeAll();
    process.exit(0);
  });

  // Safety net: if Main.elm never emits, don't hang forever.  Generous for
  // the batch mode (all fixtures in one process).
  setTimeout(() => {
    console.error('run.js: timed out waiting for emit port');
    process.exit(1);
  }, 120000);
}

// M1 U3 — `$OSIER_STAGE_DIR/M1Types.elm`: the `--stage` lane's types module.
// The report is embedded as an Elm STRING LITERAL through `JSON.stringify`,
// whose escaping (`"`, `\`, newlines, control characters) is exactly what an
// Elm string literal accepts, so the JSON text the stage-1 generator reads
// back is byte-identical to the sidecar's.
function m1TypesModule(jsonText) {
  return (
    'module M1Types exposing (typesJson)\n' +
    '\n' +
    '-- GENERATED by run.js (OSIER_TYPES_OUT=1, M1 U3) — the checker\'s own\n' +
    '-- closed-annotation-hole report for the group this invocation compiled,\n' +
    '-- as JSON text. Do not edit.\n' +
    '\n' +
    '\n' +
    'typesJson : String\n' +
    'typesJson =\n' +
    '    ' + JSON.stringify(jsonText) + '\n'
  );
}

function usage() {
  console.error(
    'usage: QBE_ENTRY=<Mod>.<fn> node run.js <input1.elm> [input2.elm ...] <output.ssa>\n' +
    '       OSIER_BACKEND=js QBE_WORDWIDTH=32 QBE_ENTRY=<Mod>.<fn> node run.js <input1.elm> [input2.elm ...] <output.js>\n' +
    '       QBE_ENTRY=<Mod>.<fn> node run.js --stage <Gen>.<entry> <gen1.elm> [gen2.elm ...] -- <input1.elm> [input2.elm ...] <output.ssa>\n' +
    '       node run.js --interpret [--dump|--trace] <Entry.key> <src1.elm> [src2.elm ...] [-- args...]\n' +
    '       node run.js --batch <manifest.json> [--jobs N] [--shard i/n]\n' +
    '       node run.js --trace-inputs <trace.json> [any of the above]'
  );
  process.exit(2);
}

// ==================== the sharded batch (--jobs / --shard) ====================
// `--jobs N` (OPT-IN, default 1) compiles one batch manifest across N node
// processes: the process that is handed `--jobs N` becomes the PARENT, spawns
// N children `node run.js --batch <manifest> --shard i/n`, waits for all of
// them, and aggregates their per-group verdicts IN MANIFEST ORDER.  Default 1
// is the pre-sharding single-process path, unchanged byte for byte — every
// other `--batch` caller (the fixture gate before this knob existed,
// tools/selfhost-audit.sh, tools/qbe/qbe-check.sh, tools/qbe-bootstrap.sh,
// tools/qbe/qbe-selfhost.sh, tools/qbe/stage-spike.sh) passes no `--jobs`.
//
// N IS CAPPED at the caller's `--jobs` and at the number of distinct output
// paths, so the batch never runs more processes than it was asked for and
// never spawns a shard with no work.  The cap is the load discipline: the
// gate's default --jobs is a host-wide SHARE (nproc/4, min 2), because four
// lanes may each run a gate at once.
function parseShard(spec) {
  const m = /^(\d+)\/(\d+)$/.exec(spec || '');
  const i = m ? parseInt(m[1], 10) : -1;
  const n = m ? parseInt(m[2], 10) : 0;
  if (!m || n < 1 || i < 0 || i >= n) {
    console.error(`run.js: --shard needs i/n with 0 <= i < n (got '${spec || ''}')`);
    process.exit(2);
  }
  return { i, n };
}

// The group INDICES shard `i` of `n` owns: round-robin over the FIRST
// occurrence of each OUTPUT path.  Keyed by output rather than by raw index
// for two reasons: (1) a manifest may register one output twice (the gate's
// sub.ssa is registered twice, identical group) and two children writing one
// path concurrently is a race with no upside; (2) the manifest carries no size
// information and the gate registers groups in DECLARATION order, so
// similar-sized rows cluster — a contiguous slice can put every large group in
// one shard, while round-robin spreads them.
function shardGroups(groups, i, n) {
  const slot = new Map();
  const keep = [];
  for (let k = 0; k < groups.length; k++) {
    const out = groups[k].output;
    if (!slot.has(out)) slot.set(out, slot.size);
    if (slot.get(out) % n === i) keep.push(k);
  }
  return keep;
}

// The PARENT of a sharded batch.  Each child writes its OWN groups' artifacts
// to the same output dir (disjoint by construction), so there is no merge step
// beyond waiting.  Children inherit stdout/stderr — the batch prints nothing on
// success, and a child's crash diagnostic should reach the caller the way it
// does today — and the RUN_STACK_KB re-exec marker is dropped from their
// environment so a child of an already-re-exec'd parent still applies the
// stack size itself.
function runShards(manifestPath, groups, jobs) {
  const n = Math.min(jobs, new Set(groups.map((g) => g.output)).size);
  if (n < 1) process.exit(0); // an empty manifest has nothing to shard
  const owner = new Array(groups.length).fill(-1);
  for (let i = 0; i < n; i++) {
    for (const k of shardGroups(groups, i, n)) owner[k] = i;
  }
  const childEnv = Object.assign({}, process.env);
  delete childEnv.RUN_STACK_KB_DONE;
  const shards = [];
  for (let i = 0; i < n; i++) {
    const child = require('child_process').spawn(
      process.execPath,
      [__filename, '--batch', manifestPath, '--shard', `${i}/${n}`],
      { stdio: ['ignore', 'inherit', 'inherit'], env: childEnv }
    );
    shards.push({ i, child, code: null });
  }
  let pending = n;
  const settle = (s, code) => {
    if (s.code !== null) return;
    s.code = code;
    if (--pending > 0) return;
    // Report in MANIFEST order, like the gate's row pool: the summary must not
    // depend on which child finished first.
    const byShard = new Map(shards.map((x) => [x.i, x.code]));
    let failed = false;
    console.error(`run.js: batch --jobs ${jobs}: ${groups.length} groups in ${n} shard${n === 1 ? '' : 's'}`);
    for (let k = 0; k < groups.length; k++) {
      const code = byShard.get(owner[k]);
      if (code === 0) {
        console.error(`run.js: batch ${groups[k].output}: ok`);
      } else {
        failed = true;
        console.error(`run.js: batch ${groups[k].output}: FAILED (shard ${owner[k]}/${n} exited ${code})`);
      }
    }
    process.exit(failed ? 1 : 0);
  };
  for (const s of shards) {
    s.child.on('error', (e) => {
      console.error(`run.js: batch shard ${s.i}/${n} could not start: ${e.message}`);
      settle(s, 1);
    });
    s.child.on('close', (code) => settle(s, code === null ? 1 : code));
  }
}

function main() {
  const argv = process.argv.slice(2);

  // QBE_WORDARM_PROBE=<name> (perf VR3b3): emit ONE word-arm BEHAVIOUR PROBE
  // instead of compiling a program.  No sources, no entry — the probe's defun
  // comes from Mid.Qbe.WordArmProbe, so what this writes is exactly what the
  // emitter produces for that defun under QBE_VALREP=word, which
  // tools/qbe/word-arm-probe.sh then assembles, links and RUNS.  This is the
  // only route to a word-arm module that can execute: every real program stops
  // at the runtime (AREA 6), because the runtime is always injected.
  if (process.env.QBE_WORDARM_PROBE) {
    if (argv.length !== 1) usage();
    compileGroups([{ sources: [], mids: [], output: argv[0], entry: '' }]);
    return;
  }

  if (argv[0] === '--stage') {
    // THE COMPILE-TIME STAGING HOOK (handoff H4).  One invocation does
    // generator -> text -> module -> compile:
    //
    //   QBE_ENTRY=<Mod>.<fn> node run.js --stage <Gen>.<entry> <gen-src…> \
    //       -- <src…> <out.ssa>
    //
    // (1) STAGE 1 interprets `<Gen>.<entry>` over the sources BEFORE the `--`
    //     with the SAME lane the `--interpret` arm uses (runInterpret — no
    //     emit, no qbe, no cc) and takes its RESULT as the text of a module.
    // (2) The text's `module <Name> …` header names it; the text is written as
    //     `<Name>.elm` in the staging dir ($OSIER_STAGE_DIR, default
    //     `<out.ssa>.stage`) so the artifact that was compiled can be read.
    // (3) The generated module is PREPENDED to the sources AFTER the `--` and
    //     compiled in THIS invocation, so the text is re-parsed and
    //     re-typechecked like any source.  That re-check IS v1's soundness
    //     discipline (no Code type, no store carried across the boundary): a
    //     generated module that does not typecheck fails LOUDLY with the
    //     checker's own words.
    //
    // WHY TWO SOURCE LISTS AND NOT ONE (MEASURED, not a preference): stage 1
    // typechecks its WHOLE source set before it runs anything, so a single list
    // that also carries the stage-2 program is refused at the program's own
    // reference to the generated name (`type error at 16:21: unknown name:
    // classify`) — the hook could never be used for the case it exists for.
    // The `--` split is the spike's proven shape: stage 1 = the generator's
    // program, stage 2 = the program that consumes the text.
    //
    // Every failure that prevents a program answers in the ordinary `err <msg>`
    // payload the compile-error path uses (and exits 0), so a caller that reads
    // the output file — the gate's rows, qbe-mk, the corpus script — sees one
    // convention and not two.
    const rest = argv.slice(1);
    const dashdash = rest.indexOf('--');
    const genEntry = rest[0] || '';
    const genSrcs = dashdash < 0 ? [] : rest.slice(1, dashdash);
    const tail = dashdash < 0 ? [] : rest.slice(dashdash + 1);
    if (dashdash <= 0 || genSrcs.length === 0 || tail.length < 2 ||
        !QBE_ENTRY || genEntry.lastIndexOf('.') <= 0) {
      usage();
    }
    const output = tail[tail.length - 1];
    const stage2Srcs = tail.slice(0, -1);
    const stageFail = (msg) => {
      fs.writeFileSync(output, 'err ' + msg);
      process.exit(0);
    };
    const gen = prepareGroup({
      elmPaths: genSrcs.filter((p) => !isMidPath(p)),
      midPaths: genSrcs.filter((p) => isMidPath(p)),
      output: '',
      entry: genEntry,
    });
    if (!gen.ok) stageFail(gen.msg);
    const stageDir = process.env.OSIER_STAGE_DIR || output + '.stage';
    runInterpret({
      sources: gen.sources,
      mids: gen.mids,
      entry: genEntry,
      args: [],
      mode: 'run',
      onError: (msg) => stageFail(`--stage: stage 1 refused: ${msg}`),
      onResult: ({ stdout, stderr, code }) => {
        if (code !== 0) {
          stageFail(
            `--stage: the generator ${genEntry} exited ${code}: ` +
            stderr.toString('utf8').trim()
          );
        }
        const text = unframeString(stdout);
        if (text === null) {
          stageFail(
            `--stage: the generator ${genEntry} did not answer a String, so ` +
            `there is no module text (its result was framed ` +
            `${JSON.stringify(stdout.slice(0, 40).toString('utf8'))}…)`
          );
        }
        const genName = generatedModuleName(text);
        if (!genName) {
          stageFail(
            `--stage: the text ${genEntry} emitted declares no \`module <Name>\` ` +
            `header, so it cannot be written as a module`
          );
        }
        fs.mkdirSync(stageDir, { recursive: true });
        const staged = path.join(stageDir, genName + '.elm');
        fs.writeFileSync(staged, text);
        const prepared = prepareGroup({
          elmPaths: [staged].concat(stage2Srcs.filter((p) => !isMidPath(p))),
          midPaths: stage2Srcs.filter((p) => isMidPath(p)),
          output,
          entry: QBE_ENTRY,
        });
        if (!prepared.ok) stageFail(prepared.msg);
        compileGroups(
          [{ sources: prepared.sources, mids: prepared.mids, output, entry: QBE_ENTRY }],
          // M1 U3: with OSIER_TYPES_OUT=1 the stage dir also gets M1Types.elm
          // (`typesJson : String`) beside the generated module, so a stage-1
          // generator's next step reads the inferred types as text.
          { typesModule: path.join(stageDir, 'M1Types.elm') }
        );
      },
    });
    return;
  }

  if (argv[0] === '--interpret') {
    // node run.js --interpret [--dump] <Entry.key> <src1.elm> [src2.elm ...] [-- args...]
    let rest = argv.slice(1);
    let mode = 'run';
    if (rest[0] === '--dump') {
      mode = 'dump';
      rest = rest.slice(1);
    } else if (rest[0] === '--trace') {
      mode = 'trace';
      rest = rest.slice(1);
    }
    const dashdash = rest.indexOf('--');
    const progs = dashdash < 0 ? rest : rest.slice(0, dashdash);
    const args = dashdash < 0 ? [] : rest.slice(dashdash + 1);
    if (progs.length < 2) {
      console.error('usage: node run.js --interpret [--dump] <Entry.key> <src1.elm> [src2.elm ...] [-- args...]');
      process.exit(2);
    }
    const entry = progs[0];
    const prepared = prepareGroup({
      elmPaths: progs.slice(1).filter((p) => !isMidPath(p)),
      midPaths: progs.slice(1).filter((p) => isMidPath(p)),
      output: '',
      entry,
    });
    if (!prepared.ok) {
      console.error('run.js: ' + prepared.msg);
      process.exit(1);
    }
    runInterpret({ sources: prepared.sources, mids: prepared.mids, entry, args, mode });
    return;
  }

  if (argv[0] === '--batch') {
    // --batch <manifest.json> [--jobs N] [--shard i/n]  (see runShards)
    let manifestPath = '';
    let jobs = 1;
    let shard = null;
    let m;
    for (let i = 1; i < argv.length; i++) {
      const a = argv[i];
      if (a === '--jobs' || a === '-j') {
        jobs = parseInt(argv[++i], 10);
      } else if ((m = /^--jobs=(\d+)$/.exec(a))) {
        jobs = parseInt(m[1], 10);
      } else if (a === '--shard') {
        shard = parseShard(argv[++i]);
      } else if ((m = /^--shard=(.+)$/.exec(a))) {
        shard = parseShard(m[1]);
      } else if (a.charAt(0) === '-' || manifestPath) {
        usage();
      } else {
        manifestPath = a;
      }
    }
    if (!manifestPath || !Number.isInteger(jobs) || jobs < 1) usage();
    const manifest = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));
    const groups = manifest.groups;
    for (const g of groups) {
      if (!g.entry) {
        console.error(`run.js: batch group missing "entry" for output ${g.output}`);
        process.exit(2);
      }
    }
    if (!shard && jobs > 1) {
      if (TRACE) {
        console.error(
          'run.js: --trace-inputs cannot trace a --jobs batch — every shard is its own process, ' +
            'so this one would record only the manifest. Trace one group per process.'
        );
        TRACE.skip = true; // a refused invocation leaves no half-trace behind
        process.exit(2);
      }
      runShards(manifestPath, groups, jobs);
      return;
    }
    const mine = shard ? shardGroups(groups, shard.i, shard.n) : groups.map((_, i) => i);
    const rawGroups = mine.map((k) => ({
      elmPaths: groups[k].sources.filter((p) => !isMidPath(p)),
      midPaths: groups[k].sources.filter((p) => isMidPath(p)),
      output: groups[k].output,
      entry: groups[k].entry || '',
    }));
    const prepared = rawGroups.map(prepareGroup);
    for (const g of prepared) {
      if (!g.ok) fs.writeFileSync(g.output, 'err ' + g.msg);
    }
    const ok = prepared.filter((g) => g.ok);
    if (ok.length === 0) process.exit(0);
    compileGroups(
      ok.map((g) => ({ sources: g.sources, mids: g.mids, output: g.output, entry: g.entry }))
    );
    return;
  }

  if (argv.length < 2) usage();
  if (!QBE_ENTRY) usage();
  const output = argv[argv.length - 1];
  const inputs = argv.slice(0, -1);
  const prepared = prepareGroup({
    elmPaths: inputs.filter((p) => !isMidPath(p)),
    midPaths: inputs.filter((p) => isMidPath(p)),
    output,
    entry: QBE_ENTRY,
  });
  if (!prepared.ok) {
    fs.writeFileSync(output, 'err ' + prepared.msg);
    process.exit(0);
  }
  compileGroups([
    { sources: prepared.sources, mids: prepared.mids, output, entry: QBE_ENTRY },
  ]);
}

main();
