#!/usr/bin/env node
'use strict';
// tools/test-runner/runner.js — THE ONE TEST RUNNER, P1: the MEASURED-INPUTS
// TRIPWIRE (handoff-test-runner-plan §B).  Rows, a content-keyed unit cache,
// the expectation kinds, per-row timing, deterministic ordering and `--jobs N`
// row processes came in the first slice; this slice makes the cache TRUSTWORTHY
// by keying it on what the compiler MEASUREDLY read instead of on what the
// rows file claimed.
//
//   node tools/test-runner/runner.js [--rows <file>] [--cache-dir <dir>]
//                                    [--jobs N] [--tier fast|full]
//                                    [--filter REGEX] [--list] [--no-timing]
//                                    [--trace-sample N]
//                                    [--corpus [--baseline <file>]]
//                                    [--self-conformance]
//
// A ROW is {id, engine, unit, expect[], tags[], doc?}.  A UNIT is
// {sources[], entry, width, flags{}} — the smallest thing the compiler
// compiles ONCE.  Rows sharing a unit share its artifact.
//
// THE KEY HAS TWO HALVES, because the second is only knowable AFTER a compile:
//   LOOKUP (L)  — computable up front: run.js's bytes, compiler.js's bytes,
//                 runtime.mid's bytes, the declared sources, the entry, the
//                 width, the flags and the QBE_*/OSIER_* knobs in force.
//                 L names the index entry at out/test-cache/units/<L>.json.
//   KEY         — L plus the MEASURED inputs: every file run.js actually read
//                 (hashed) and every path it probed (with the answer), taken
//                 from `run.js --trace-inputs`.  The artifact lives at
//                 out/test-cache/artifacts/<key>.ssa.
// An index entry is a HIT only when re-hashing its traced files today
// reproduces the key's own record: a moved file refuses the hit by name (the
// TRIPWIRE), a file set that no longer verifies is a MISS that recompiles, and
// a cached artifact whose bytes are not its key's bytes is a RED.
//
// THE UNDECLARED-INPUT CHECK (`--trace-sample N`, default 1): a trace is only
// as good as the mechanism that made it, so one HIT unit per run is re-traced
// from scratch and the two MEASURED sets are compared.  A path the fresh trace
// read and the stored one does not hold is an input the key never covered, and
// it is RED — never a silently tolerated stale hit.
//
// CORPUS MODE (`--corpus`, P4): rows are not read from a rows file but built
// from the COMMITTED baseline (tools/osier-corpus-baseline.ssa.sha256, one
// `<sha256>  <name>.ssa` line per gate group) — each line becomes one row whose
// unit is the gate's own manifest entry for that group
// (`ELM_GATE_MANIFEST_ONLY=1 tests/elm-fixtures/run-elm-gate.sh`), so the check
// is the SAME compile the gate performs and the artifact is the SAME cached
// one.  A hit is verified (not trusted): every input its compile measured is
// re-hashed, and the transcript says which of the two it was —
// `BYTE-IDENTICAL via cache, 13 inputs verified` versus
// `BYTE-IDENTICAL, recompiled`.  A mismatch is a FAIL on the sha256 row, and
// when the previous artifact is still in the cache the line also names the
// FIRST DIVERGENT BYTE.  `--update --reason "<why>"` is the only path that
// rewrites the baseline; the reason goes into `<baseline>.reasons`, NOT into
// the baseline's own bytes, because two committed readers
// (tools/osier-corpus-ssa.sh, tools/midcval/run-corpus.sh) parse that file as
// a pure hash list.
//
// EXPECTATION KINDS (the closed set this slice implements).  Each row's
// `expect` is a list, and a row PASSes iff every entry passes:
//   {"compileOk": true}                  not an `err …` payload
//   {"compileError": {"contains": "…"}}  an `err …` payload containing …
//   {"artifact": {"contains"|"notContains"|"countIs": {"text","n"}}}
//   {"sha256": "<hex>"}                  the artifact's exact bytes
//   {"run": {"args": […], "stdin": "…", "exit": N,
//            "stdout": "…", "stderr": "…"}}  build + execute the artifact
// The `run` kind appends the binary's argv[1] = the unit's entry key, exactly
// as the gate's natrun rows call `"$bin" "$qname" "$*"`.
//
// EXIT: 0 every selected row passed (and >=1 was selected); 1 a row failed, a
// cached artifact is not the bytes its key recorded, or the re-trace found an
// undeclared input; 2 usage/environment — a missing compiler build, QBE, cc, a
// missing declared key input, or a filter that selects nothing (a vacuous green
// is refused).  THE LINE BETWEEN THEM: **a row FAIL is exit 1, a driver failure
// is exit 2.**  So a `run` row whose unit the compiler REFUSED (no binary
// exists — qbe cannot assemble `err …` text) is a row FAIL, not a usage error.
//
// SELF-CONFORMANCE (`--self-conformance`): the runner replays
// tools/test-runner/conformance.rows.json COLD (a private cache dir, removed
// first, so the transcript carries MISS lines and no timings), hashes the
// `--no-timing` transcript and compares hash, lines and exit code against
// tools/test-runner/conformance.golden.json.  That golden is the port harness:
// the second self-host target must reproduce the bytes.  `--update --reason
// "…"` is the ONE door that re-records it, and the reason is appended to the
// golden's ledger file.

const fs = require('fs');
const path = require('path');
const os = require('os');
const crypto = require('crypto');
const { spawn } = require('child_process');

const ROOT = path.resolve(__dirname, '..', '..');
const COMPILER_DIR = path.join(ROOT, 'osier-compiler');
const RUN_JS = path.join(COMPILER_DIR, 'run.js');
const COMPILER_JS = path.join(COMPILER_DIR, 'compiler.js');
// THE RUNTIME'S PARTS (mid-c modules S3): one module `Rt` in several files,
// so EVERY part is a compiler input.  THE SAME LIST, IN THE SAME ORDER, as
// run.js's RUNTIME_PARTS and NativeMain.elm's runtimeParts (a shell row in
// tools/qbe/selfhost-refusals.sh compares those two).  A key that hashed part 1
// only would call two different runtimes the same compile.
const RUNTIME_PARTS = ['runtime.mid', 'runtime-literals.mid', 'runtime-registry.mid', 'runtime-boot.mid', 'runtime-alloc.mid', 'runtime-nursery.mid', 'runtime-float.mid', 'runtime-roots.mid', 'runtime-apply.mid', 'runtime-effect.mid'].map((n) => path.join(COMPILER_DIR, n));
const RUNTIME_MID = RUNTIME_PARTS[0];
const QBE = path.join(ROOT, 'vendor', 'qbe', 'qbe');
// CORPUS MODE: the gate OWNS the corpus's group list and the baseline is the
// committed hash list, so neither is restated here.
const GATE = path.join(ROOT, 'tests', 'elm-fixtures', 'run-elm-gate.sh');
const BASELINE = path.join(ROOT, 'tools', 'osier-corpus-baseline.ssa.sha256');

// SELF-CONFORMANCE: the recorded golden, its ledger file, and the ONE frozen
// invocation it is a statement about.  The cache dir is PRIVATE and is removed
// before every replay, because the transcript carries the cache lines: a warm
// directory would say HIT where the golden says MISS, and a cold replay is the
// only shape that is a function of the tree alone.
const CONF_GOLDEN = path.join(__dirname, 'conformance.golden.json');
const CONF_REASONS = CONF_GOLDEN + '.reasons';
const CONF_CACHE = path.join('out', 'test-conformance');
const CONF_ARGS = [
  '--rows', path.join('tools', 'test-runner', 'conformance.rows.json'),
  '--cache-dir', CONF_CACHE,
  '--no-timing',
  '--jobs', '2',
  '--trace-sample', '0',
];

const nowMs = () => Number(process.hrtime.bigint() / 1000000n);
const ms = (t0) => nowMs() - t0;

function sha256(buf) {
  return crypto.createHash('sha256').update(buf).digest('hex');
}
function sha256File(p) {
  return sha256(fs.readFileSync(p));
}
// The gate compares a fixture's printed value through "$(cat out)", i.e. with
// every trailing newline stripped; a `run` row's stdout/stderr use the same rule.
function rstripNewlines(s) {
  return String(s).replace(/\n+$/, '');
}

// The signal's number (os's own table), so a death by signal answers the
// 128+n the gate and qbe-check pin rather than a name.
function signum(sig) {
  const n = require('os').constants.signals[sig];
  return typeof n === 'number' ? n : 0;
}
function absRel(p) {
  return path.isAbsolute(p) ? p : path.join(ROOT, p);
}
function rel(p) {
  return path.relative(ROOT, p) || p;
}

// ---------------------------------------------------------------- cli ----

const USAGE = `usage: node tools/test-runner/runner.js [options]

  --rows <file>      the rows file (default: tools/test-runner/rows.json)
  --cache-dir <dir>  unit/artifact/build cache (default: out/test-cache)
  --jobs <n>         row/compile processes in parallel (default: ncpu/4, min 2)
  --tier fast|full   fast = rows tagged \`fast\`; full = every row (default)
  --filter <regex>   select rows by id (case-sensitive JS regex)
  --list             print the selected rows and exit (no compile, no run)
  --no-timing        omit the per-row ms from the transcript
  --trace-sample <n> re-trace n hit units per run to catch an undeclared
                     input (default 1; 0 disables — the sample costs one
                     compile, which is the point: it re-MEASURES).  In
                     --corpus mode the default is 0, so a warm check is
                     seconds; the lookup tripwire still re-hashes every input.
  --self-conformance replay tools/test-runner/conformance.rows.json cold and
                     compare its transcript with the recorded golden
  --corpus           check tools/osier-corpus-baseline.ssa.sha256 instead of
                     --rows: one row per baseline entry, unit taken from the
                     gate's manifest, verdict in the shell script's shape
  --corpus-width <n> the word width the corpus emits at (32 or 64, default 64):
                     the units compile under QBE_WORDWIDTH=<n>, the rows are
                     reported as corpus/w<n>/<file>, and the width is in the
                     unit key — so one cache can hold both widths without a
                     w32 compile ever being served for a w64 row (or back)
  --baseline <file>  the corpus baseline to check (default: the committed one)
  --update           rewrite the active mode's baseline (--corpus: the corpus
                     baseline; --self-conformance: the golden); needs --reason.
                     In --corpus mode a MISSING baseline is authored by it —
                     the door a second width's first freeze comes through
  --reason <text>    WHY the baseline moved — appended to its ledger file
                     (--update without it is exit 2; the 8da6fd7 discipline
                     made mechanical)
`;

function fatal(msg) {
  console.error('test-runner: ' + msg);
  process.exit(2);
}

// A CACHE RED: the cache itself is not what it says it is.  Distinct from
// `fatal` (a usage/environment error, exit 2) and from a FAIL row (exit 1 is
// shared): red means "a hit would have been a lie", which is never tolerated.
function red(msg) {
  console.error('test-runner: RED — ' + msg);
  process.exit(1);
}

function parseArgs(argv) {
  const o = {
    rows: path.join(__dirname, 'rows.json'),
    cacheDir: path.join(ROOT, 'out', 'test-cache'),
    jobs: Math.max(2, Math.floor(os.cpus().length / 4)),
    tier: 'full',
    filter: null,
    list: false,
    timing: true,
    traceSample: 1,
    traceSampleGiven: false,
    selfConformance: false,
    corpus: false,
    corpusWidth: 64,
    baseline: BASELINE,
    update: false,
    reason: null,
  };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    const val = () => {
      if (i + 1 >= argv.length) fatal(`${a} needs a value\n\n${USAGE}`);
      return argv[++i];
    };
    switch (a) {
      case '--rows': o.rows = absRel(val()); break;
      case '--cache-dir': o.cacheDir = absRel(val()); break;
      case '--jobs': o.jobs = Number(val()); break;
      case '--tier': o.tier = val(); break;
      case '--filter': o.filter = val(); break;
      case '--list': o.list = true; break;
      case '--no-timing': o.timing = false; break;
      case '--trace-sample': o.traceSample = Number(val()); o.traceSampleGiven = true; break;
      case '--self-conformance': o.selfConformance = true; break;
      case '--corpus': o.corpus = true; break;
      case '--corpus-width': o.corpusWidth = Number(val()); break;
      case '--baseline': o.baseline = absRel(val()); break;
      case '--update': o.update = true; break;
      case '--reason': o.reason = val(); break;
      case '-h': case '--help': process.stdout.write(USAGE); process.exit(0); break;
      default: fatal(`unknown option ${a}\n\n${USAGE}`);
    }
  }
  if (!['fast', 'full'].includes(o.tier)) fatal(`--tier ${o.tier} is not fast|full`);
  if (!Number.isInteger(o.jobs) || o.jobs < 1) fatal(`--jobs ${o.jobs} is not a positive integer`);
  if (!Number.isInteger(o.traceSample) || o.traceSample < 0) {
    fatal(`--trace-sample ${o.traceSample} is not a non-negative integer`);
  }
  // Both features of the union are live here: `--update` applies to whichever
  // baseline the ACTIVE mode records (the corpus baseline under --corpus, the
  // transcript golden under --self-conformance); the two modes are exclusive.
  if (o.corpus && o.selfConformance) {
    fatal('--corpus and --self-conformance check two different baselines: pick one');
  }
  if (![32, 64].includes(o.corpusWidth)) {
    fatal(`--corpus-width ${o.corpusWidth} is not a word width (expected 32 or 64)`);
  }
  // A warm corpus check must be seconds; the sample costs one compile and the
  // lookup tripwire already re-hashes every measured input on every hit.
  if (o.corpus && !o.traceSampleGiven) o.traceSample = 0;
  if (o.update && o.reason === null) {
    fatal('--update needs --reason <text>: a re-recorded baseline is a decision, and the reason is kept');
  }
  if (o.reason !== null && !o.update) fatal(`--reason without --update changes nothing (${JSON.stringify(o.reason)})`);
  if (o.update && !o.corpus && !o.selfConformance) {
    fatal('--update rewrites a recorded baseline, so it needs --corpus (the corpus baseline) or --self-conformance (the golden)');
  }
  return o;
}

// --------------------------------------------------------------- rows ----

function loadRows(file) {
  let raw;
  try {
    raw = fs.readFileSync(file, 'utf8');
  } catch (e) {
    fatal(`no rows file ${rel(file)} (${e.code})`);
  }
  let doc;
  try {
    doc = JSON.parse(raw);
  } catch (e) {
    fatal(`rows file ${rel(file)} is not JSON: ${e.message}`);
  }
  return checkedRows(rel(file), doc);
}

// The one validation both row sources go through: a rows file and the corpus
// rows built from the gate's manifest are the same shape once parsed.
function checkedRows(label, doc) {
  const units = doc.units || {};
  if (!Array.isArray(doc.rows) || doc.rows.length === 0) fatal(`${label} holds no rows`);
  const seen = new Set();
  for (const r of doc.rows) {
    for (const k of ['id', 'engine', 'unit', 'expect']) {
      if (r[k] === undefined) fatal(`row ${r.id || '?'} has no \`${k}\``);
    }
    if (seen.has(r.id)) fatal(`duplicate row id ${r.id} (a row's id is its identity)`);
    seen.add(r.id);
    if (r.engine !== 'artifact') {
      fatal(`row ${r.id}: engine ${JSON.stringify(r.engine)} is not in this slice (only \`artifact\`)`);
    }
    const u = typeof r.unit === 'string' ? units[r.unit] : r.unit;
    if (!u) fatal(`row ${r.id}: no unit ${JSON.stringify(r.unit)} in the file`);
    if (!Array.isArray(u.sources) || u.sources.length === 0) fatal(`unit of ${r.id} has no sources`);
    if (typeof u.entry !== 'string' || u.entry.lastIndexOf('.') <= 0) {
      fatal(`unit of ${r.id}: entry must be <Mod>.<fn> (got ${JSON.stringify(u.entry)})`);
    }
    r.unitSpec = u;
  }
  return doc;
}

function select(doc, opts) {
  const re = opts.filter === null ? null : new RegExp(opts.filter);
  return doc.rows
    .filter((r) => (opts.tier === 'full' ? true : (r.tags || []).includes('fast')))
    .filter((r) => re === null || re.test(r.id))
    .sort((a, b) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0));
}

// -------------------------------------------------------------- corpus ----

function lastLine(s) {
  const lines = String(s || '').trim().split('\n').filter(Boolean);
  return lines.length ? lines[lines.length - 1] : '';
}

// The committed baseline is a PURE HASH LIST — `<sha256>  <name>.ssa`, exactly
// what `sha256sum *.ssa` writes, one line per gate group — because two other
// committed tools parse it that way (tools/osier-corpus-ssa.sh's diff,
// tools/midcval/run-corpus.sh's count + diff).  `--update`'s reason therefore
// goes to `<baseline>.reasons` instead of a header in this file; a `#` line
// here is still skipped, so an annotated file would not go unread.
function readBaseline(file) {
  let raw;
  try {
    raw = fs.readFileSync(file, 'utf8');
  } catch (e) {
    // A SECOND WIDTH's FIRST FREEZE: --update authors the file it is given, so
    // a baseline that does not exist yet is an empty set of entries (every
    // group is then `extra`, which --update may bless) — never a refusal.  A
    // CHECK against a missing baseline is still exit 2: there is nothing to be
    // byte-identical to.
    if (e.code === 'ENOENT' && OPTS.update) {
      process.stdout.write(`corpus .ssa: authoring a NEW baseline at ${rel(file)} (--update)\n`);
      return [];
    }
    fatal(`no corpus baseline ${rel(file)} (${e.code})`);
  }
  const entries = [];
  for (const line of raw.split('\n')) {
    const t = line.trim();
    if (!t || t.startsWith('#')) continue;
    const m = /^([0-9a-f]{64})\s+(.+)$/.exec(t);
    if (!m) fatal(`${rel(file)} line is not \`<sha256>  <file>\`: ${JSON.stringify(t.slice(0, 80))}`);
    entries.push({ sha256: m[1], file: m[2], name: m[2].replace(/\.(csexp|ssa)$/, '') });
  }
  if (entries.length === 0) fatal(`${rel(file)} holds no baseline entries`);
  return entries;
}

// The gate OWNS the corpus's group list: its manifest-only mode builds the
// registry without compiling anything, so the corpus's units and the gate's
// own compile are the same groups by construction.  Deduped by NAME, first
// registration wins — the script's own rule (a name registered under several
// entries, defuncv's 12, emits different bytes per entry; the baseline pins the
// first).
function gatePlan() {
  requireInput(GATE, "the language gate (it owns the corpus's group list)");
  const r = require('child_process').spawnSync(GATE, [], {
    cwd: ROOT,
    env: Object.assign({}, process.env, { ELM_GATE_MANIFEST_ONLY: '1' }),
    encoding: 'utf8',
    maxBuffer: 64 * 1024 * 1024,
    timeout: 900000,
  });
  if (r.error) fatal(`the gate's manifest could not be built: ${r.error.message}`);
  if (r.status !== 0) {
    fatal(
      `the gate refused to build its manifest (exit ${r.status}${r.signal ? `, ${r.signal}` : ''}): ` +
        (lastLine(r.stderr) || lastLine(r.stdout) || 'no output')
    );
  }
  const manifest = lastLine(r.stdout);
  if (!manifest) fatal('the gate printed no manifest path in manifest-only mode');
  let doc;
  try {
    doc = JSON.parse(fs.readFileSync(manifest, 'utf8'));
  } catch (e) {
    fatal(`the gate's manifest ${manifest} is unreadable: ${e.message}`);
  }
  const plan = new Map();
  for (const g of doc.groups || []) {
    const name = path.basename(g.output).replace(/\.(csexp|ssa)$/, '');
    if (plan.has(name)) continue;
    plan.set(name, { sources: g.sources, entry: g.entry });
  }
  if (plan.size === 0) fatal("the gate's manifest holds no groups");
  // manifest-only mode leaves its scratch $OUT behind, holding the (absolute)
  // manifest paths the plan was just read from; nothing else is in it.
  try { fs.rmSync(path.dirname(manifest), { recursive: true, force: true }); } catch (e) { /* scratch */ }
  return plan;
}

// One row per baseline entry, one unit per row: the artifact the baseline's
// bytes came from is the artifact the gate's own compile would produce, and
// the unit cache is where both find it.
function corpusDoc() {
  const baseline = readBaseline(OPTS.baseline);
  const plan = gatePlan();
  const baseNames = new Set(baseline.map((b) => b.name));
  const missing = baseline.filter((b) => !plan.has(b.name)).map((b) => b.name);
  const extra = [...plan.keys()].filter((n) => !baseNames.has(n)).sort();
  // The artifact SET moved.  The old script reports this as DIFFERS after
  // emitting; the runner knows it before compiling, and only --update may add
  // or drop an entry (a missing group cannot be blessed at all).
  if (missing.length || (extra.length && !OPTS.update)) {
    process.stdout.write(
      `corpus .ssa: DIFFERS (${plan.size} groups in the gate's manifest vs ${baseline.length} baseline entries)\n`
    );
    if (missing.length) process.stdout.write(`    baseline entries with NO group: ${missing.join(', ')}\n`);
    if (extra.length) {
      process.stdout.write(`    groups with NO baseline entry: ${extra.join(', ')}\n`);
      process.stdout.write('  an added group is a baseline change: --corpus --update --reason "<why>"\n');
    }
    process.exit(1);
  }
  const units = {};
  const rows = [];
  const w = OPTS.corpusWidth;
  const unitOf = (name) => {
    const g = plan.get(name);
    units[name] = { sources: g.sources, entry: g.entry, width: w, flags: {} };
    return name;
  };
  for (const b of baseline) {
    rows.push({
      id: `corpus/w${w}/${b.file}`,
      engine: 'artifact',
      unit: unitOf(b.name),
      expect: [{ sha256: b.sha256 }],
      tags: ['corpus', `w${w}`, 'never-weaken'],
      doc: `the emitted .ssa of the \`${b.name}\` group at w${w} (gate manifest entry ${plan.get(b.name).entry})`,
    });
  }
  for (const n of extra) {
    rows.push({
      id: `corpus/w${w}/${n}.ssa`,
      engine: 'artifact',
      unit: unitOf(n),
      expect: [],
      tags: ['corpus', `w${w}`, 'never-weaken', 'new'],
      doc: `a gate group the baseline does not hold yet (--update adds it)`,
    });
  }
  const doc = checkedRows(`the gate's manifest (${plan.size} groups)`, { units, rows });
  doc.corpus = { baseline, plan, extra, file: OPTS.baseline };
  return doc;
}

function reasonsPath() {
  return OPTS.baseline + '.reasons';
}

// The baseline's own bytes, if a previous run's cache still holds them: a
// mismatch then names the FIRST DIVERGENT BYTE instead of only two hashes.
// (Artifacts are never deleted on a MISS, so the old one is still on disk.)
// The scan is over EVERY index, not this unit's: a moved source moves the
// LOOKUP id too, so the entry holding the baseline's bytes sits under a
// different lookup — the only stable key is (unit name, artifact sha256).
function previousArtifact(u, expectedSha) {
  const dir = path.join(OPTS.cacheDir, 'units');
  let files = [];
  try {
    files = fs.readdirSync(dir);
  } catch (e) {
    return null;
  }
  for (const f of files) {
    if (!f.endsWith('.json')) continue;
    let doc;
    try {
      doc = JSON.parse(fs.readFileSync(path.join(dir, f), 'utf8'));
    } catch (e) {
      continue;
    }
    for (const e of doc.entries || []) {
      if (e.unit !== u.name || e.artifact_sha256 !== expectedSha) continue;
      const p = path.join(OPTS.cacheDir, 'artifacts', e.key + '.ssa');
      if (fs.existsSync(p)) return p;
    }
  }
  return null;
}

function firstDivergence(aPath, bPath) {
  const a = fs.readFileSync(aPath);
  const b = fs.readFileSync(bPath);
  const n = Math.min(a.length, b.length);
  let i = 0;
  while (i < n && a[i] === b[i]) i++;
  if (i === n && a.length === b.length) return null;
  const ctx = (buf, at) => JSON.stringify(buf.slice(at, Math.min(at + 40, buf.length)).toString('utf8'));
  return (
    `first divergence at byte ${i} of ${a.length} (baseline) vs ${b.length} (now): ` +
    `baseline ${ctx(a, i)} … now ${ctx(b, i)}`
  );
}

// What a corpus PASS rests on: the completed transcript says, per artifact,
// whether the bytes came from a VERIFIED cache hit or a fresh compile.
function corpusBasis(u) {
  const n = u.trace.reads.length + u.trace.probes.length;
  const inputs = `${n} input${n === 1 ? '' : 's'}`;
  return u.hit
    ? `; BYTE-IDENTICAL via cache, ${inputs} verified`
    : `; BYTE-IDENTICAL, recompiled (${inputs} traced)`;
}

// A FAIL in corpus mode is the corpus's own question — did the bytes move? —
// so it names the FIRST divergent byte against the artifact the baseline's
// hash came from, when a previous run's cache still holds it.
function corpusDivergence(t) {
  const want = (t.row.expect || []).find((e) => e.sha256 !== undefined);
  if (!want) return '';
  const prev = previousArtifact(t.unit, want.sha256);
  if (!prev) return "; no cached artifact carrying the baseline's bytes is left to diff against";
  const d = firstDivergence(prev, t.unit.artifact);
  return d ? `; ${d}` : '';
}

// The verdict line — the LAST line of a corpus run, so a caller that pipes the
// shell script (tools/osier-numbers.sh takes `tail -1`) reads the same shape
// whether the check ran here or in bash.  --update rewrites the baseline from
// the artifacts just checked and records the reason, and that is the only path
// that touches the file.
function corpusVerdict(results, doc) {
  const hits = results.filter((t) => t.unit.hit).length;
  const misses = results.length - hits;
  const failed = results.filter((t) => !(t.res && t.res.ok)).length;
  const base = doc.corpus.baseline.length;
  const eq = failed === 0 && results.length === base;
  // The parenthetical is the shell script's own verdict shape — verbatim, down
  // to the closing paren — because tools/artifact-check.sh's S14 claim greps
  // it.  What this mode adds rides AFTER it.
  const counts = `${results.length} artifacts ${eq ? '=' : 'vs'} ${base} baseline entr${base === 1 ? 'y' : 'ies'}`;
  const basis = `${hits} via cache, ${misses} recompiled`;

  if (OPTS.update) {
    const cur = results
      .map((t) => ({ name: t.unit.name, sha: sha256File(t.unit.artifact) }))
      .sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0));
    const before = new Map(doc.corpus.baseline.map((b) => [b.name, b.sha256]));
    let moved = 0;
    let added = 0;
    for (const c of cur) {
      if (!before.has(c.name)) added += 1;
      else if (before.get(c.name) !== c.sha) moved += 1;
    }
    const removed = doc.corpus.baseline.filter((b) => !cur.some((c) => c.name === b.name)).length;
    fs.writeFileSync(OPTS.baseline, cur.map((c) => `${c.sha}  ${c.name}.ssa\n`).join(''));
    const stamp = new Date().toISOString().replace(/\.\d+Z$/, 'Z');
    fs.appendFileSync(
      reasonsPath(),
      `${stamp}\t${cur.length} artifacts, ${moved} moved, ${added} added, ${removed} removed\t${OPTS.reason}\n`
    );
    process.stdout.write(
      `corpus .ssa: UPDATED (${cur.length} artifacts; ${moved} moved, ${added} added, ${removed} removed; ` +
        `reason recorded in ${rel(reasonsPath())})\n`
    );
    return 0;
  }

  if (failed === 0) {
    process.stdout.write(`corpus .ssa: BYTE-IDENTICAL (${counts}) — ${basis}\n`);
    return 0;
  }
  process.stdout.write(`corpus .ssa: DIFFERS (${counts}) — ${basis}\n`);
  process.stdout.write(
    '  a moved hash is a bug or a deliberate change: if deliberate, re-bless it with\n' +
      `  --corpus --update --reason "<why>" (the reason is appended to ${rel(reasonsPath())})\n`
  );
  return 1;
}

// ------------------------------------------- the key: lookup + measured ----

function requireInput(p, what) {
  if (!fs.existsSync(p)) fatal(`cache key input missing: ${what} (${rel(p)})`);
  return p;
}

// THE KNOB RULE — the same regex run.js's trace applies to the environment
// (its KNOB_RE), so the declared half and the traced half agree on what "a
// knob" is.  QBE=1 (the "this is a QBE emit" marker) is deliberately not
// matched: it is constant and selects nothing.
const KNOB_RE = /^(QBE_|OSIER_)|^RUN_STACK_KB$/;

// The environment a unit's compile runs under — ONE function, used both for
// the spawn and for the knob half of the key, so the two cannot drift.
function compileEnv(spec) {
  const env = Object.assign({}, process.env, { QBE: '1', QBE_ENTRY: spec.entry });
  if (spec.width === 32) env.QBE_WORDWIDTH = '32';
  Object.assign(env, spec.flags || {});
  return env;
}

function knobsOf(env) {
  const o = {};
  for (const k of Object.keys(env).filter((k) => KNOB_RE.test(k)).sort()) o[k] = env[k];
  return o;
}

// THE LOOKUP ID (L): everything the key needs that is knowable WITHOUT
// compiling — the driver's bytes, the compiler build's bytes, runtime.mid's
// bytes, the unit's declared sources, the entry, the width, the flags and the
// knobs in force.  A missing input is a refusal (exit 2), never a silently
// narrower key.  L names the INDEX entry; it is not the artifact key, because
// the artifact key also holds the inputs the compile had to MEASURE.
function declaredKey(spec) {
  requireInput(RUN_JS, 'the compiler driver');
  requireInput(COMPILER_JS, 'the compiler build');
  for (const p of RUNTIME_PARTS) requireInput(p, 'the runtime surface (a part)');
  const h = crypto.createHash('sha256');
  h.update('test-runner/unit-key/v2\n');
  h.update('run.js ' + sha256File(RUN_JS) + '\n');
  h.update('compiler.js ' + sha256File(COMPILER_JS) + '\n');
  for (const p of RUNTIME_PARTS) h.update('runtime ' + rel(p) + ' ' + sha256File(p) + '\n');
  h.update('entry ' + spec.entry + '\n');
  h.update('width ' + (spec.width === undefined ? 64 : spec.width) + '\n');
  const flags = spec.flags || {};
  for (const f of Object.keys(flags).sort()) h.update(`flag ${f}=${flags[f]}\n`);
  h.update('sources ' + spec.sources.length + '\n');
  for (const s of spec.sources) {
    const p = requireInput(absRel(s), 'a unit source');
    h.update(`src ${rel(p)} ${sha256File(p)}\n`);
  }
  const knobs = knobsOf(compileEnv(spec));
  for (const k of Object.keys(knobs)) h.update(`knob ${k}=${knobs[k]}\n`);
  return h.digest('hex');
}

// THE UNIT KEY: L plus the trace's MEASURED set — every file the compile read
// (path + bytes) and every path it probed (path + the answer).  This is the
// artifact's name, so two states of the tree can never share one artifact.
function tracedKey(lookup, trace) {
  const h = crypto.createHash('sha256');
  h.update('test-runner/traced-key/v2\n');
  h.update('lookup ' + lookup + '\n');
  for (const r of trace.reads) h.update(`read ${r.path} ${r.sha256}\n`);
  for (const p of trace.probes) h.update(`probe ${p.path} ${p.isFile ? 'file' : 'absent'}\n`);
  return h.digest('hex');
}

// THE TRIPWIRE, at lookup time: re-hash every file an entry's trace recorded
// and re-ask every probe.  The first answer that MOVED names itself, so a MISS
// is never silent about why it could not be a hit — and a hit is a statement
// about the tree as it is NOW, not when the entry was written.
function verifyTrace(trace) {
  for (const r of trace.reads) {
    const p = absRel(r.path);
    if (!fs.existsSync(p)) return { ok: false, why: `traced input GONE: ${r.path}` };
    if (sha256File(p) !== r.sha256) return { ok: false, why: `traced input MOVED: ${r.path}` };
  }
  for (const pr of trace.probes) {
    let isFile = false;
    try {
      isFile = fs.statSync(absRel(pr.path)).isFile();
    } catch (e) {
      isFile = false;
    }
    if (isFile !== pr.isFile) {
      return {
        ok: false,
        why:
          `traced probe moved: ${pr.path} was ${pr.isFile ? 'a file' : 'absent'}, ` +
          `is now ${isFile ? 'a file' : 'absent'}`,
      };
    }
  }
  return { ok: true };
}

// The index: one JSON file per LOOKUP id holding every trace recorded for it
// (most recent first).  Two states of the tree (before and after a core-lib
// edit, say) are two entries, so flipping back re-hits the ORIGINAL artifact
// instead of recompiling it.
function indexPath(lookup) {
  return path.join(OPTS.cacheDir, 'units', lookup + '.json');
}

function readIndex(lookup) {
  const f = indexPath(lookup);
  if (!fs.existsSync(f)) return { version: 1, lookup, entries: [] };
  try {
    const doc = JSON.parse(fs.readFileSync(f, 'utf8'));
    if (!Array.isArray(doc.entries)) throw new Error('no `entries` array');
    return doc;
  } catch (e) {
    // The index is bookkeeping, not evidence: a damaged one costs a compile,
    // never a wrong answer.
    console.error(`test-runner: ignoring a damaged index ${rel(f)} (${e.message}) — recompiling`);
    return { version: 1, lookup, entries: [] };
  }
}

function writeIndex(lookup, unitName, entries) {
  const f = indexPath(lookup);
  fs.mkdirSync(path.dirname(f), { recursive: true });
  fs.writeFileSync(f, JSON.stringify({ version: 1, lookup, unit: unitName, entries }, null, 2) + '\n');
}

// The unit's distinct LOOKUP id, computed once even when several rows name it.
function unitTable(rows) {
  const byName = new Map();
  for (const r of rows) {
    const name = typeof r.unit === 'string' ? r.unit : r.unit.entry + '+' + (r.unit.sources || []).join(',');
    if (!byName.has(name)) {
      byName.set(name, { name, spec: r.unitSpec, rows: [] });
    }
    byName.get(name).rows.push(r);
  }
  for (const u of byName.values()) u.lookup = declaredKey(u.spec);
  return byName;
}

// --------------------------------------------------------------- exec ----

function runProcess(cmd, args, opts) {
  return new Promise((resolve) => {
    const child = spawn(cmd, args, Object.assign({ stdio: ['ignore', 'pipe', 'pipe'] }, opts));
    let stdout = '';
    let stderr = '';
    child.stdout.on('data', (d) => (stdout += d));
    child.stderr.on('data', (d) => (stderr += d));
    child.on('error', (e) => resolve({ status: -1, stdout, stderr: stderr + e.message }));
    child.on('close', (status, signal) => resolve({ status, signal, stdout, stderr }));
  });
}

function runWorker(job) {
  return new Promise((resolve) => {
    const child = spawn(process.execPath, [__filename, '--worker'], {
      stdio: ['pipe', 'pipe', 'pipe'],
    });
    let stdout = '';
    let stderr = '';
    child.stdout.on('data', (d) => (stdout += d));
    child.stderr.on('data', (d) => (stderr += d));
    child.on('error', (e) => resolve({ ok: false, message: 'worker spawn: ' + e.message }));
    child.on('close', (status) => {
      const line = stdout.trim().split('\n').pop() || '';
      try {
        resolve(JSON.parse(line));
      } catch (e) {
        resolve({
          ok: false,
          message:
            `worker exited ${status} without a verdict (${stderr.trim().slice(0, 400) || 'no stderr'})`,
        });
      }
    });
    child.stdin.end(JSON.stringify(job));
  });
}

// One promise pool; `jobs` bounds CONCURRENT CHILDREN (units compile and rows
// run through the same bound, one knob, the gate's rule: ncpu/4 min 2).
async function pool(items, jobs, fn) {
  const results = new Array(items.length);
  let next = 0;
  async function lane() {
    for (;;) {
      const i = next++;
      if (i >= items.length) return;
      results[i] = await fn(items[i], i);
    }
  }
  await Promise.all(Array.from({ length: Math.min(jobs, items.length) }, lane));
  return results;
}

// -------------------------------------------------------- unit compile ----

// run.js's own diagnostics, minus the trace summary it prints on exit (which
// would otherwise be the "first" line of every failure).
function firstStderrLine(stderr) {
  const lines = String(stderr)
    .split('\n')
    .map((l) => l.trim())
    .filter((l) => l && !l.startsWith('run.js: traced '));
  return lines[0] || 'no stderr';
}


// Compile ONE unit with the existing single-fixture CLI, WITH the trace on:
//   QBE_ENTRY=<Mod>.<fn> node run.js --trace-inputs <t.json> <src…> <out>.ssa
// (run.js reads the fixed corpus once per process; a MISS therefore costs a
// whole-corpus check+lower — MEASURED ~50–70 s on this tree).  The artifact
// lands under the key computed FROM the trace, so two units can never write
// one path and a state of the tree can never be served another's bytes.
//
// LOOKUP, in order:
//   (1) read the index for this unit's LOOKUP id;
//   (2) for each recorded trace, oldest-first is irrelevant — the first that
//       VERIFIES against the tree as it is now is the hit (verifyTrace), and
//       the entry it verifies is exactly the state the artifact was built in;
//   (3) if any trace failed to verify, the MISS names it (the tripwire's
//       evidence), so a stale hit is not only refused but REPORTED;
//   (4) a verified trace whose artifact is gone or empty is a MISS;
//   (5) a verified trace whose artifact's bytes are not the bytes its entry
//       recorded is a RED: the cache is lying, and recompiling would hide it.
async function compileUnit(u) {
  const dir = path.join(OPTS.cacheDir, 'artifacts');
  const traceDir = path.join(OPTS.cacheDir, 'traces');
  fs.mkdirSync(dir, { recursive: true });
  fs.mkdirSync(traceDir, { recursive: true });
  const t0 = nowMs();
  const index = readIndex(u.lookup);
  let refused = null;
  for (const e of index.entries) {
    if (!Array.isArray(e.reads) || !Array.isArray(e.probes) || typeof e.key !== 'string') {
      refused = refused || 'an index entry is not in this runner\'s format';
      continue;
    }
    const v = verifyTrace(e);
    if (!v.ok) {
      refused = refused || v.why;
      continue;
    }
    const art = path.join(dir, e.key + '.ssa');
    if (!fs.existsSync(art) || fs.statSync(art).size === 0) {
      refused = refused || `the artifact for ${e.key.slice(0, 8)} is missing or empty`;
      continue;
    }
    const got = sha256File(art);
    if (got !== e.artifact_sha256) {
      red(
        `cache entry ${e.key.slice(0, 8)} (unit ${u.name}): ${rel(art)} is not the bytes its key recorded ` +
          `(sha256 ${got}, recorded ${e.artifact_sha256}) — a corrupt cache entry would be served as a ` +
          `hit, so it is refused. Delete ${rel(art)} to recompile it.`
      );
    }
    return { hit: true, key: e.key, artifact: art, entry: e, refused, ms: ms(t0) };
  }

  const tracePath = path.join(traceDir, `${u.lookup.slice(0, 16)}-${process.pid}-${Date.now()}.json`);
  const tmp = path.join(dir, `.tmp-${process.pid}-${Math.floor(Math.random() * 1e9)}.ssa`);
  const c = await compileTraced(u, tmp, tracePath);
  const cleanup = () => {
    for (const p of [tmp, tracePath]) {
      try { fs.unlinkSync(p); } catch (e) { /* already gone */ }
    }
  };
  if (c.status !== 0) {
    cleanup();
    return {
      hit: false,
      error:
        `unit ${u.name}: run.js exited ${c.status} — a NONZERO exit is the driver failing, ` +
        `not a compile refusal (which exits 0 with an \`err …\` payload): ` +
        firstStderrLine(c.stderr),
      ms: ms(t0),
    };
  }
  if (!fs.existsSync(tmp) || fs.statSync(tmp).size === 0) {
    cleanup();
    return { hit: false, error: `unit ${u.name}: run.js exited 0 but wrote NO artifact`, ms: ms(t0) };
  }
  let trace;
  try {
    trace = JSON.parse(fs.readFileSync(tracePath, 'utf8'));
  } catch (e) {
    cleanup();
    red(
      `unit ${u.name}: run.js --trace-inputs wrote no readable trace at ${rel(tracePath)} (${e.message}) — ` +
        `the measured-inputs tripwire CANNOT key this unit, so no artifact may be cached for it.`
    );
  }
  const key = tracedKey(u.lookup, trace);
  const art = path.join(dir, key + '.ssa');
  fs.renameSync(tmp, art);
  try { fs.unlinkSync(tracePath); } catch (e) { /* already gone */ }
  const took = ms(t0);
  const entry = {
    key,
    unit: u.name,
    entry_key: u.spec.entry,
    width: u.spec.width === undefined ? 64 : u.spec.width,
    flags: u.spec.flags || {},
    sources: u.spec.sources.map((s) => ({ path: s, sha256: sha256File(absRel(s)) })),
    compiler_sha256: sha256File(COMPILER_JS),
    runtime_sha256: sha256File(RUNTIME_MID),
    runtime_parts_sha256: RUNTIME_PARTS.map((p) => ({ path: rel(p), sha256: sha256File(p) })),
    // THE MEASURED SET, stored WITH the entry: the key's own evidence, and
    // what the next lookup re-verifies.
    reads: trace.reads,
    probes: trace.probes,
    knobs: trace.knobs || {},
    artifact_sha256: sha256File(art),
    artifact_bytes: fs.statSync(art).size,
    compiled_ms: took,
  };
  writeIndex(u.lookup, u.name, [entry].concat(index.entries.filter((e) => e.key !== key)));
  return { hit: false, key, artifact: art, entry, refused, ms: took };
}

// ONE traced compile.  Returns the process verdict; the trace file is the
// caller's to read (and is written by run.js on exit, i.e. even when the
// compile refuses: a refusal artifact is cached like any other).
async function compileTraced(u, outPath, tracePath) {
  const t0 = nowMs();
  const r = await runProcess(
    process.execPath,
    [RUN_JS, '--trace-inputs', tracePath].concat(u.spec.sources.map(absRel), [outPath]),
    { cwd: COMPILER_DIR, env: compileEnv(u.spec) }
  );
  return { status: r.status, stderr: r.stderr, ms: ms(t0) };
}

// THE UNDECLARED-INPUT CHECK (the brief's (3)): re-trace a HIT unit from
// scratch and compare the two MEASURED sets.  A trace that has stopped
// recording (a read moved off the wrapped fs entry points, a reader in another
// process) leaves every stored entry verifying, so the cache would serve an
// artifact for bytes it never covered.  A path in the fresh set and not the
// stored one is exactly that, and it is RED.
async function reTraceSample(u) {
  const dir = path.join(OPTS.cacheDir, 'artifacts');
  const traceDir = path.join(OPTS.cacheDir, 'traces');
  fs.mkdirSync(traceDir, { recursive: true });
  const tracePath = path.join(traceDir, `sample-${u.lookup.slice(0, 16)}-${process.pid}-${Date.now()}.json`);
  const tmp = path.join(dir, `.sample-${process.pid}-${Math.floor(Math.random() * 1e9)}.ssa`);
  const c = await compileTraced(u, tmp, tracePath);
  const cleanupTmp = () => {
    for (const p of [tmp, tracePath]) {
      try { fs.unlinkSync(p); } catch (e) { /* already gone */ }
    }
  };
  if (c.status !== 0 || !fs.existsSync(tmp) || fs.statSync(tmp).size === 0) {
    cleanupTmp();
    return {
      unit: u.name,
      ms: c.ms,
      red:
        `re-tracing unit ${u.name} FAILED (run.js exited ${c.status}: ` +
        `${firstStderrLine(c.stderr)}) — the tripwire cannot re-measure`,
    };
  }
  let fresh;
  try {
    fresh = JSON.parse(fs.readFileSync(tracePath, 'utf8'));
  } catch (e) {
    cleanupTmp();
    return { unit: u.name, ms: c.ms, red: `re-tracing unit ${u.name} wrote no readable trace (${e.message})` };
  }
  const artSha = sha256File(tmp);
  cleanupTmp();
  const stored = u.trace;
  const storedReads = new Set(stored.reads.map((r) => r.path));
  const freshReads = new Set(fresh.reads.map((r) => r.path));
  const freshOnly = [...freshReads].filter((p) => !storedReads.has(p));
  const storedOnly = [...storedReads].filter((p) => !freshReads.has(p));
  const storedProbes = new Map(stored.probes.map((p) => [p.path, p.isFile]));
  const probeMoves = fresh.probes.filter((p) => storedProbes.get(p.path) !== p.isFile);
  // The KNOBS the child saw: a divergence here means the runner's knob rule
  // and run.js's disagree, so a knob could sit outside the key unnoticed.
  const knobDrift = Object.keys(Object.assign({}, stored.knobs || {}, fresh.knobs || {})).filter(
    (k) => (stored.knobs || {})[k] !== (fresh.knobs || {})[k]
  );
  if (freshOnly.length || storedOnly.length || probeMoves.length || knobDrift.length) {
    return {
      unit: u.name,
      ms: c.ms,
      red:
        `UNDECLARED INPUT — re-tracing unit ${u.name} measured a different set than the trace its cache ` +
        `entry holds` +
        (freshOnly.length ? `; read but not in the key: ${freshOnly.join(', ')}` : '') +
        (storedOnly.length ? `; in the key but no longer read: ${storedOnly.join(', ')}` : '') +
        (probeMoves.length ? `; probe answers moved: ${probeMoves.map((p) => p.path).join(', ')}` : '') +
        (knobDrift.length ? `; knobs disagree between the two traces: ${knobDrift.join(', ')}` : '') +
        `. The trace mechanism missed an input; fix run.js's wrapping before trusting a hit.`,
    };
  }
  if (artSha !== u.artifactSha) {
    return {
      unit: u.name,
      ms: c.ms,
      red:
        `unit ${u.name}: the SAME key compiled to different bytes on a re-trace ` +
        `(sha256 ${artSha} vs the cached ${u.artifactSha}) — the key is not a function of the emit, ` +
        `or the compiler is not deterministic; no hit for this unit is sound until that is resolved.`,
    };
  }
  return {
    unit: u.name,
    ms: c.ms,
    ok: `same ${fresh.reads.length} file${fresh.reads.length === 1 ? '' : 's'}, ` +
      `${fresh.probes.length} probe${fresh.probes.length === 1 ? '' : 's'}; artifact byte-identical`,
  };
}

// --------------------------------------------------------- native build ----

// The build is cached on (artifact key, artifact bytes, the QBE binary, cc),
// so a run row's second invocation links nothing.  The binary's path is the
// build key; its meta records what went into it.
function ccVersion() {
  const r = require('child_process').spawnSync('cc', ['--version'], { encoding: 'utf8' });
  if (r.status !== 0) return null;
  return (r.stdout.split('\n')[0] || '').trim();
}

async function buildUnit(u, artifact, ccVer) {
  const dir = path.join(OPTS.cacheDir, 'bins');
  fs.mkdirSync(dir, { recursive: true });
  const key = sha256(
    ['test-runner/build/v1', u.key, sha256File(artifact), sha256File(QBE), ccVer].join('\n')
  );
  const bin = path.join(dir, key);
  const meta = bin + '.json';
  const t0 = nowMs();
  if (fs.existsSync(bin) && fs.existsSync(meta)) return { hit: true, bin, ms: ms(t0) };
  const s = bin + '.s';
  const q = await runProcess(QBE, [artifact], { stdio: ['ignore', 'pipe', 'pipe'] });
  if (q.status !== 0) {
    return { error: `unit ${u.name}: qbe exited ${q.status}: ${q.stderr.trim().slice(0, 400)}`, ms: ms(t0) };
  }
  fs.writeFileSync(s, q.stdout);
  const pie = u.spec.width === 32 ? ['-no-pie'] : [];
  const c = await runProcess('cc', [s, ...pie, '-o', bin, '-lc', '-lm'], {});
  try { fs.unlinkSync(s); } catch (e) { /* the .s is scratch */ }
  if (c.status !== 0) {
    return { error: `unit ${u.name}: cc exited ${c.status}: ${c.stderr.trim().slice(0, 400)}`, ms: ms(t0) };
  }
  const took = ms(t0);
  fs.writeFileSync(
    meta,
    JSON.stringify({ key, unit: u.name, artifact_sha256: sha256File(artifact), qbe_sha256: sha256File(QBE), cc: ccVer, built_ms: took }, null, 2) + '\n'
  );
  return { hit: false, bin, ms: took };
}

// ------------------------------------------------------- row evaluation ----

function artifactText(job) {
  return fs.readFileSync(job.artifact, 'utf8');
}

// A unit the compiler REFUSED: run.js writes `err <class> at <pos>: <message>`
// and exits 0 — a refusal is a RESULT, not a driver failure.  Returns the first
// line, or null when the artifact is a real emit.
function refusalHead(artifact) {
  try {
    const head = fs.readFileSync(artifact, 'utf8').split('\n')[0];
    return head.startsWith('err ') ? head : null;
  } catch (e) {
    return null;
  }
}

function evalExpect(job, e) {
  const artifact = job.artifact;
  if (Object.prototype.hasOwnProperty.call(e, 'compileOk')) {
    const head = artifactText(job);
    if (head.startsWith('err ')) return { ok: false, message: `compileOk: the compiler refused: ${head.trim()}` };
    return { ok: true };
  }
  if (e.compileError !== undefined) {
    const want = e.compileError.contains;
    // The WHOLE payload, not its first line: the gate's own refusal arms read
    // the file (`case "$got" in err*"$exp"*`) and an `err …` payload may span
    // lines. The harness rule (`it must BE a refusal`) stays.
    const text = artifactText(job);
    if (!text.startsWith('err ')) return { ok: false, message: `compileError: expected an \`err …\` payload, got a clean artifact` };
    if (!text.includes(want)) return { ok: false, message: `compileError: expected the refusal to contain ${JSON.stringify(want)}, got ${JSON.stringify(text.trim().slice(0, 300))}` };
    return { ok: true };
  }
  if (e.artifact !== undefined) {
    const text = artifactText(job);
    const a = e.artifact;
    if (a.contains !== undefined && !text.includes(a.contains)) {
      return { ok: false, message: `artifact: expected the emitted text to contain ${JSON.stringify(a.contains)}` };
    }
    if (a.notContains !== undefined && text.includes(a.notContains)) {
      return { ok: false, message: `artifact: the emitted text must NOT contain ${JSON.stringify(a.notContains)}` };
    }
    if (a.countIs !== undefined) {
      const n = text.split(a.countIs.text).length - 1;
      if (n !== a.countIs.n) {
        return { ok: false, message: `artifact: expected ${a.countIs.n} × ${JSON.stringify(a.countIs.text)}, got ${n}` };
      }
    }
    return { ok: true };
  }
  if (e.sha256 !== undefined) {
    const got = sha256File(artifact);
    if (got !== e.sha256) return { ok: false, message: `sha256: expected ${e.sha256}, got ${got}` };
    return { ok: true };
  }
  if (e.run !== undefined) {
    const b = e.run;
    // `argv` is the EXACT command line (a driver-error row pins argv[1] itself,
    // or no argv at all); without it the unit's entry is argv[1], which is what
    // every `natrun` row in the gate does.
    const argv = b.argv !== undefined ? b.argv : [job.entry].concat(b.args || []);
    const r = require('child_process').spawnSync(job.bin, argv, {
      input: b.stdin === undefined ? '' : b.stdin,
      encoding: 'utf8',
      timeout: 120000,
      // `env` lets ONE unit carry a churn arm (QBE_HEAP_MB=16) without a second
      // unit: the heap is a RUNTIME knob, not an emit input, so recompiling for
      // it would be a wasted compile. The compile's own knobs stay on the unit.
      env: b.env ? Object.assign({}, process.env, b.env) : process.env,
    });
    if (r.error) return { ok: false, message: `run: the binary did not run: ${r.error.message}` };
    // A death by signal answers 128+signum, which is the convention every arm
    // in this tree pins (the gate's process rows, qbe-check, waitStatusCode):
    // a `//0` row is green on exit 136, not on the string "SIGFPE".
    const status = r.signal ? 128 + signum(r.signal) : r.status;
    if (b.exit !== undefined && status !== b.exit) {
      return {
        ok: false,
        message:
          `run: expected exit ${b.exit}, got ${status}` +
          (r.signal ? ` (died by signal ${r.signal})` : '') +
          ` (stderr ${JSON.stringify(rstripNewlines(r.stderr || '').slice(0, 300))})`,
      };
    }
    if (r.signal && b.exit === undefined) {
      return { ok: false, message: `run: the binary died by signal ${r.signal} (stdout ${JSON.stringify(rstripNewlines(r.stdout || ''))})` };
    }
    if (b.merged) {
      // MERGED: the source scripts capture `$(... 2>&1)` and compare ONE
      // string, so a driver-error row's message is in the golden whichever
      // stream it chose. The two pipes are concatenated; a row that writes
      // BOTH streams interleaved would need the order, and none does.
      const got = rstripNewlines((r.stdout || '') + (r.stderr || ''));
      if (got !== b.stdout) return { ok: false, message: `run: expected merged stdout+stderr ${JSON.stringify(b.stdout)}, got ${JSON.stringify(got)}` };
      return { ok: true };
    }
    if (b.stdout !== undefined) {
      const got = rstripNewlines(r.stdout || '');
      if (got !== b.stdout) return { ok: false, message: `run: expected stdout ${JSON.stringify(b.stdout)}, got ${JSON.stringify(got)}` };
    }
    if (b.stderr !== undefined) {
      const got = rstripNewlines(r.stderr || '');
      if (got !== b.stderr) return { ok: false, message: `run: expected stderr ${JSON.stringify(b.stderr)}, got ${JSON.stringify(got)}` };
    }
    return { ok: true };
  }
  return { ok: false, message: `expectation ${JSON.stringify(e)} is not in the closed set` };
}

function workerMain() {
  const chunks = [];
  process.stdin.on('data', (d) => chunks.push(d));
  process.stdin.on('end', () => {
    let job;
    try {
      job = JSON.parse(Buffer.concat(chunks).toString('utf8'));
    } catch (e) {
      process.stdout.write(JSON.stringify({ ok: false, message: 'worker: bad job JSON: ' + e.message }) + '\n');
      return;
    }
    const failures = [];
    for (const e of job.expects) {
      let r;
      try {
        r = evalExpect(job, e);
      } catch (err) {
        r = { ok: false, message: `evaluation threw: ${err.message}` };
      }
      if (!r.ok) failures.push(r.message);
    }
    process.stdout.write(JSON.stringify({ ok: failures.length === 0, failures }) + '\n');
  });
}

// -------------------------------------------------- self-conformance ----

// THE PORT HARNESS.  Replay the frozen invocation COLD, hash the `--no-timing`
// transcript, and compare it — hash, lines and EXIT CODE — with the recorded
// golden.  The exit code is part of the contract (a row FAIL is 1, a driver
// failure is 2), so a golden records it and a replay that reproduces the text
// but not the code is RED.
async function selfConformance() {
  requireInput(RUN_JS, 'the compiler driver');
  requireInput(COMPILER_JS, 'the compiler build (run osier-compiler/build.sh)');
  for (const p of RUNTIME_PARTS) requireInput(p, 'the runtime surface (a part)');

  let golden = null;
  if (fs.existsSync(CONF_GOLDEN)) {
    try {
      golden = JSON.parse(fs.readFileSync(CONF_GOLDEN, 'utf8'));
    } catch (e) {
      fatal(`${rel(CONF_GOLDEN)} is not JSON: ${e.message}`);
    }
    if (typeof golden.sha256 !== 'string' || !Array.isArray(golden.lines) || !Number.isInteger(golden.exit)) {
      fatal(`${rel(CONF_GOLDEN)} is not a recorded golden (sha256 + lines + exit)`);
    }
  } else if (!OPTS.update) {
    fatal(
      `no recorded golden at ${rel(CONF_GOLDEN)} — record one: ` +
        `node tools/test-runner/runner.js --self-conformance --update --reason "<why>"`
    );
  }

  // COLD, every time: the transcript carries the cache lines, and a warm
  // directory would say HIT where the golden says MISS.
  fs.rmSync(absRel(CONF_CACHE), { recursive: true, force: true });
  const t0 = nowMs();
  const r = await runProcess(process.execPath, [__filename].concat(CONF_ARGS), { cwd: ROOT });
  const transcript = r.stdout;
  const hash = sha256(Buffer.from(transcript, 'utf8'));
  const took = OPTS.timing ? ` (${ms(t0)} ms)` : '';
  process.stdout.write(`conformance: runner.js ${CONF_ARGS.join(' ')}${took}\n`);
  process.stdout.write(`conformance: replay exit=${r.status} sha256=${hash}\n`);
  if (r.status !== 0 && r.status !== 1) {
    fatal(
      `the replayed runner exited ${r.status} (0/1 are verdict exits; 2 is a refusal): ` +
        `${(r.stderr || '').trim().split('\n').pop() || 'no stderr'}`
    );
  }

  const recorded = new Date().toISOString().replace(/\.\d+Z$/, 'Z');
  if (OPTS.update) {
    const doc = {
      comment:
        'THE PORT-CONFORMANCE GOLDEN (tools/test-runner/README.md, "The contract"). ' +
        'A recorded cold --no-timing transcript of the SELF-CONFORMANCE rows, its sha256 and its exit code. ' +
        'Re-record only with --self-conformance --update --reason "…": the reason is appended to ' +
        path.basename(CONF_REASONS) + '.',
      invocation: ['node', 'tools/test-runner/runner.js'].concat(CONF_ARGS),
      recorded,
      exit: r.status,
      sha256: hash,
      lines: transcript.split('\n'),
    };
    fs.writeFileSync(CONF_GOLDEN, JSON.stringify(doc, null, 2) + '\n');
    fs.appendFileSync(
      CONF_REASONS,
      `${recorded}\t${doc.lines.length} transcript lines, exit ${r.status}\t${OPTS.reason}\n`
    );
    process.stdout.write(
      `conformance: RECORDED ${rel(CONF_GOLDEN)} — ${doc.lines.length} lines, exit ${r.status}, sha256 ${hash}\n` +
        `conformance: reason appended to ${rel(CONF_REASONS)}\n`
    );
    return;
  }

  if (hash === golden.sha256 && r.status === golden.exit) {
    process.stdout.write(
      `conformance: MATCHES ${rel(CONF_GOLDEN)} — the same ${golden.lines.length} transcript lines ` +
        `and exit ${golden.exit}, recorded ${golden.recorded}\n`
    );
    return;
  }
  // Name the FIRST divergence, the way the corpus check names the first
  // divergent byte: a hash alone would say "something moved", not what.
  const was = golden.lines.join('\n').split('\n');
  const now = transcript.split('\n');
  let i = 0;
  while (i < was.length && i < now.length && was[i] === now[i]) i++;
  const line = i < Math.max(was.length, now.length)
    ? `line ${i + 1} of ${now.length}:\n  golden: ${i < was.length ? was[i] : '(the golden has no more lines)'}\n  now:    ${i < now.length ? now[i] : '(the replay ended here)'}`
    : 'the same lines in a different order';
  red(
    `the transcript is not the recorded golden ${rel(CONF_GOLDEN)} — ${line}` +
      (r.status !== golden.exit ? `; exit code: golden ${golden.exit}, now ${r.status}` : '') +
      `. Re-record it only if the change is intended: --self-conformance --update --reason "<why>".`
  );
}

// ---------------------------------------------------------------- main ----

let OPTS = null;

async function main() {
  if (process.argv[2] === '--worker') return workerMain();
  OPTS = parseArgs(process.argv.slice(2));
  if (OPTS.selfConformance) return selfConformance();

  requireInput(RUN_JS, 'the compiler driver');
  requireInput(COMPILER_JS, 'the compiler build (run osier-compiler/build.sh)');
  for (const p of RUNTIME_PARTS) requireInput(p, 'the runtime surface (a part)');

  const doc = OPTS.corpus ? corpusDoc() : loadRows(OPTS.rows);
  const rows = select(doc, OPTS);
  if (rows.length === 0) {
    fatal(`no row selected (tier=${OPTS.tier}${OPTS.filter ? `, filter=${OPTS.filter}` : ''}) — a vacuous green is refused`);
  }
  if (OPTS.update && rows.length !== doc.rows.length) {
    fatal('--update rewrites the WHOLE baseline: it refuses a --filter/--tier that would truncate it');
  }
  const units = unitTable(rows);

  if (OPTS.list) {
    for (const r of rows) {
      const name = typeof r.unit === 'string' ? r.unit : r.unitSpec.entry;
      process.stdout.write(`${r.id}\t${r.engine}\t${name}\t${(r.tags || []).join(',')}\n`);
    }
    process.stdout.write(`rows=${rows.length} units=${units.size} tier=${OPTS.tier}\n`);
    return;
  }

  const needsRun = rows.some((r) => (r.expect || []).some((e) => e.run !== undefined));
  let ccVer = null;
  if (needsRun) {
    requireInput(QBE, 'the vendored QBE backend (run tools/qbe-build.sh)');
    ccVer = ccVersion();
    if (ccVer === null) fatal('no working `cc` (needed to build a `run` row\'s binary)');
  }

  const wall0 = nowMs();
  // The corpus is not a rows file, and the transcript says which source it is.
  const source = OPTS.corpus ? `corpus ${rel(OPTS.baseline)}` : rel(OPTS.rows);
  process.stdout.write(
    `rows: ${source}  tier=${OPTS.tier}  jobs=${OPTS.jobs}  rows=${rows.length}  units=${units.size}\n`
  );

  // (1) one compile per distinct unit, bounded by --jobs.  A HIT is a hit only
  // because every input the compile MEASURED still hashes the same today.
  const unitList = Array.from(units.values()).sort((a, b) => (a.name < b.name ? -1 : 1));
  const compiles = await pool(unitList, OPTS.jobs, (u) => compileUnit(u));
  const unitLines = [];
  let cacheHits = 0;
  for (let i = 0; i < unitList.length; i++) {
    const u = unitList[i];
    const c = compiles[i];
    if (c.error) fatal(c.error);
    u.artifact = c.artifact;
    u.key = c.key;
    u.trace = c.entry;
    u.artifactSha = c.entry.artifact_sha256;
    u.hit = c.hit;
    const key8 = c.key.slice(0, 8);
    const counted =
      `${c.entry.reads.length} file${c.entry.reads.length === 1 ? '' : 's'} + ` +
      `${c.entry.probes.length} probe${c.entry.probes.length === 1 ? '' : 's'}`;
    const refused = c.refused ? `refused a hit: ${c.refused}; ` : '';
    if (c.hit) {
      cacheHits += 1;
      const took = OPTS.timing ? `lookup ${c.ms} ms; ` : '';
      const earlier = OPTS.timing ? `; compiled earlier in ${c.entry.compiled_ms} ms` : '';
      unitLines.push(
        `cache: unit ${u.name} HIT ${key8} (${took}${refused}${counted} verified${earlier})`
      );
    } else {
      const took = OPTS.timing ? `; compiled in ${c.ms} ms` : '';
      unitLines.push(`cache: unit ${u.name} MISS ${key8} (${refused}traced ${counted}${took})`);
    }
  }
  unitLines.sort();
  for (const l of unitLines) process.stdout.write(l + '\n');

  // (1b) THE UNDECLARED-INPUT SAMPLE: up to --trace-sample HIT units are
  // re-traced from scratch below, concurrently with the builds and rows (it
  // costs one compile — that is the point: it re-MEASURES).
  const sampleUnits = OPTS.traceSample > 0 ? unitList.filter((u) => u.hit).slice(0, OPTS.traceSample) : [];
  const samplePromise = Promise.all(sampleUnits.map((u) => reTraceSample(u)));

  // (2) one native build per unit that has a `run` row
  const buildLines = [];
  let buildHits = 0;
  let buildMisses = 0;
  for (const u of unitList) {
    const wantsRun = u.rows.some((r) => (r.expect || []).some((e) => e.run !== undefined));
    if (!wantsRun) continue;
    const b = await buildUnit(u, u.artifact, ccVer);
    if (b.error) {
      // A `run` row over a REFUSAL artifact: qbe cannot assemble `err …` text,
      // so there is no binary — but that is the ROW's fact, not the runner's
      // environment, so the rows below FAIL (exit 1) instead of this dying
      // `fatal` (exit 2).  A build failure on a real emit is still a driver
      // failure and still exits 2.
      const refusal = refusalHead(u.artifact);
      if (refusal === null) fatal(b.error);
      u.buildError = `run: the compiler REFUSED this unit, so there is no binary to run: ${refusal.slice(0, 300)}`;
      buildLines.push(`build: unit ${u.name} SKIP (compiler refusal — a run row FAILs)`);
      continue;
    }
    u.bin = b.bin;
    if (b.hit) buildHits += 1;
    else buildMisses += 1;
    buildLines.push(`build: unit ${u.name} ${b.hit ? 'HIT' : 'MISS'}${OPTS.timing ? ` (${b.ms} ms)` : ''}`);
  }
  buildLines.sort();
  for (const l of buildLines) process.stdout.write(l + '\n');

  // (3) every row in its own PROCESS, --jobs at a time
  const jobs = rows.map((r) => {
    const u = units.get(typeof r.unit === 'string' ? r.unit : r.unitSpec.entry + '+' + (r.unit.sources || []).join(','));
    return { row: r, unit: u };
  });
  const results = await pool(jobs, OPTS.jobs, async (j) => {
    const t0 = nowMs();
    // A `run` expectation over a unit that has no binary (a compiled refusal)
    // is a row FAIL carrying the refusal's own words — never a usage error.
    if (j.unit.buildError && (j.row.expect || []).some((e) => e.run !== undefined)) {
      return { row: j.row, unit: j.unit, res: { ok: false, failures: [j.unit.buildError] }, ms: ms(t0) };
    }
    const r = await runWorker({
      id: j.row.id,
      artifact: j.unit.artifact,
      bin: j.unit.bin || null,
      entry: j.unit.spec.entry,
      expects: j.row.expect,
    });
    return { row: j.row, unit: j.unit, res: r, ms: ms(t0) };
  });

  // (4) the transcript, in ID order, whatever order the children finished in
  let pass = 0;
  let fail = 0;
  const timing = [];
  for (const t of results) {
    const took = OPTS.timing ? ` (${t.ms} ms, unit ${t.unit.name})` : '';
    if (t.res && t.res.ok) {
      pass += 1;
      const basis = OPTS.corpus ? corpusBasis(t.unit) : '';
      process.stdout.write(`PASS ${t.row.id}${took}${basis}\n`);
    } else {
      fail += 1;
      let why = t.res && t.res.failures && t.res.failures.length
        ? t.res.failures.join('; ')
        : (t.res && t.res.message) || 'no verdict';
      if (OPTS.corpus) why += corpusDivergence(t);
      process.stdout.write(`FAIL ${t.row.id}${took}: ${why}\n`);
    }
    timing.push([t.row.id, String(t.ms), t.unit.name, t.res && t.res.ok ? 'PASS' : 'FAIL'].join('\t'));
  }
  // (5) the sample's verdict — an undeclared input is a RED whatever the rows
  // said, because it means the cache key is not covering the compile
  let sampleRed = null;
  if (sampleUnits.length) {
    for (const s of await samplePromise) {
      const took = OPTS.timing ? ` (${s.ms} ms)` : '';
      if (s.red) {
        sampleRed = s.red;
        process.stdout.write(`trace-sample: unit ${s.unit} RED${took}: ${s.red}\n`);
      } else {
        process.stdout.write(`trace-sample: unit ${s.unit} re-traced${took} — ${s.ok}\n`);
      }
    }
  }
  const wall = ms(wall0);
  process.stdout.write(
    `PASS=${pass} FAIL=${fail} cache=${cacheHits}/${unitList.length} units, ` +
      `${buildHits} hit + ${buildMisses} miss of ${buildHits + buildMisses} builds ` +
      `${OPTS.timing ? `wall=${(wall / 1000).toFixed(1)}s ` : ''}jobs=${OPTS.jobs} tier=${OPTS.tier} ` +
      `sample=${sampleUnits.length}\n`
  );
  const tsv = path.join(OPTS.cacheDir, 'timings.tsv');
  fs.mkdirSync(OPTS.cacheDir, { recursive: true });
  fs.writeFileSync(tsv, 'id\tms\tunit\tverdict\n' + timing.join('\n') + '\n');
  process.stdout.write(`timings: ${rel(tsv)}\n`);
  if (OPTS.corpus) {
    // a cache that would lie is never blessed
    if (sampleRed !== null) process.exit(1);
    process.exit(corpusVerdict(results, doc));
  }
  process.exit(fail === 0 && sampleRed === null ? 0 : 1);
}

main().catch((e) => {
  console.error('test-runner: ' + (e && e.stack ? e.stack : e));
  process.exit(2);
});
