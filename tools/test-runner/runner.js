#!/usr/bin/env node
'use strict';
// tools/test-runner/runner.js — the FIRST SLICE of the one test runner
// (handoff-test-runner-plan §A/§B): rows, a content-keyed unit cache, four
// expectation kinds, per-row timing, deterministic ordering and `--jobs N`
// row processes.  ADDITIVE: nothing in osier-compiler/src, run.js,
// test-run.js, runtime.mid or the gate is touched; it drives the EXISTING
// `node run.js` CLI and the vendored QBE backend.
//
//   node tools/test-runner/runner.js [--rows <file>] [--cache-dir <dir>]
//                                    [--jobs N] [--tier fast|full]
//                                    [--filter REGEX] [--list] [--no-timing]
//
// A ROW is {id, engine, unit, expect[], tags[], doc?}.  A UNIT is
// {sources[], entry, width, flags{}} — the smallest thing the compiler
// compiles ONCE.  Rows sharing a unit share its artifact; the artifact is
// cached by a sha256 over EVERY INPUT the compile depends on (see unitKey).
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
// EXIT: 0 every selected row passed (and >=1 was selected); 1 a row failed;
// 2 usage/environment — a missing compiler build, QBE, cc, a missing cache-key
// input, or a filter that selects nothing (a vacuous green is refused).

const fs = require('fs');
const path = require('path');
const os = require('os');
const crypto = require('crypto');
const { spawn } = require('child_process');

const ROOT = path.resolve(__dirname, '..', '..');
const COMPILER_DIR = path.join(ROOT, 'osier-compiler');
const RUN_JS = path.join(COMPILER_DIR, 'run.js');
const COMPILER_JS = path.join(COMPILER_DIR, 'compiler.js');
const RUNTIME_MID = path.join(COMPILER_DIR, 'runtime.mid');
const QBE = path.join(ROOT, 'vendor', 'qbe', 'qbe');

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
`;

function fatal(msg) {
  console.error('test-runner: ' + msg);
  process.exit(2);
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
      case '-h': case '--help': process.stdout.write(USAGE); process.exit(0); break;
      default: fatal(`unknown option ${a}\n\n${USAGE}`);
    }
  }
  if (!['fast', 'full'].includes(o.tier)) fatal(`--tier ${o.tier} is not fast|full`);
  if (!Number.isInteger(o.jobs) || o.jobs < 1) fatal(`--jobs ${o.jobs} is not a positive integer`);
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
  const units = doc.units || {};
  if (!Array.isArray(doc.rows) || doc.rows.length === 0) fatal(`${rel(file)} holds no rows`);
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

// ----------------------------------------------------------- unit key ----

// The key is a sha256 over EVERY input this slice's compile depends on:
// each source's bytes (in order, with the path they were read from), the
// entry, the width, every flag, compiler.js's bytes and runtime.mid's bytes.
// A missing input is refusal, never a silently narrower key.
//
// NOT IN THIS KEY (P1's job, named in the README rather than left implicit):
// the fixed corpus run.js appends to every compile — src/Prelude.elm,
// src/Runtime.elm and core-libs/*.elm — and any QBE_*/OSIER_* knob the
// caller puts in the environment.  Those are the plan's `--trace-inputs`
// tripwire; until it lands, editing a core-lib does not move this key.
function requireInput(p, what) {
  if (!fs.existsSync(p)) fatal(`cache key input missing: ${what} (${rel(p)})`);
  return p;
}

function unitKey(u) {
  requireInput(COMPILER_JS, 'the compiler build');
  requireInput(RUNTIME_MID, 'the runtime surface');
  const h = crypto.createHash('sha256');
  h.update('test-runner/unit-key/v1\n');
  h.update('compiler.js ' + sha256File(COMPILER_JS) + '\n');
  h.update('runtime.mid ' + sha256File(RUNTIME_MID) + '\n');
  h.update('entry ' + u.entry + '\n');
  h.update('width ' + (u.width === undefined ? 64 : u.width) + '\n');
  const flags = u.flags || {};
  for (const f of Object.keys(flags).sort()) h.update(`flag ${f}=${flags[f]}\n`);
  h.update('sources ' + u.sources.length + '\n');
  for (const s of u.sources) {
    const p = requireInput(absRel(s), 'a unit source');
    h.update(`src ${rel(p)} ${sha256File(p)}\n`);
  }
  return h.digest('hex');
}

// The unit's distinct key, computed once even when several rows name it.
function unitTable(rows) {
  const byName = new Map();
  for (const r of rows) {
    const name = typeof r.unit === 'string' ? r.unit : r.unit.entry + '+' + (r.unit.sources || []).join(',');
    if (!byName.has(name)) {
      byName.set(name, { name, spec: r.unitSpec, rows: [] });
    }
    byName.get(name).rows.push(r);
  }
  for (const u of byName.values()) u.key = unitKey(u.spec);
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

// Compile ONE unit with the existing single-fixture CLI:
//   QBE_ENTRY=<Mod>.<fn> node run.js <src…> <out>.ssa
// (run.js reads the fixed corpus once per process; a MISS therefore costs a
// whole-corpus check+lower — MEASURED ~32–52 s on this tree).  The artifact
// lands under its KEY, so two units can never write one path, and the meta
// file is written last: an artifact without meta is a MISS next run.
async function compileUnit(u) {
  const dir = path.join(OPTS.cacheDir, 'artifacts');
  fs.mkdirSync(dir, { recursive: true });
  const out = path.join(dir, u.key + '.ssa');
  const meta = path.join(dir, u.key + '.json');
  const t0 = nowMs();
  if (fs.existsSync(out) && fs.existsSync(meta)) {
    if (fs.statSync(out).size > 0) {
      const m = JSON.parse(fs.readFileSync(meta, 'utf8'));
      return { hit: true, artifact: out, meta: m, ms: ms(t0) };
    }
    // An empty artifact is a broken cache entry, never a hit: a compile that
    // wrote nothing must be re-run, not served.
    fs.unlinkSync(out);
  }
  const tmp = path.join(dir, `.tmp-${process.pid}-${Math.floor(Math.random() * 1e9)}.ssa`);
  const env = Object.assign({}, process.env, { QBE: '1', QBE_ENTRY: u.spec.entry });
  if (u.spec.width === 32) env.QBE_WORDWIDTH = '32';
  Object.assign(env, u.spec.flags || {});
  const r = await runProcess(process.execPath, [RUN_JS].concat(u.spec.sources.map(absRel), [tmp]), {
    cwd: COMPILER_DIR,
    env,
  });
  if (r.status !== 0) {
    try { fs.unlinkSync(tmp); } catch (e) { /* nothing to remove */ }
    return {
      hit: false,
      error:
        `unit ${u.name}: run.js exited ${r.status} — a NONZERO exit is the driver failing, ` +
        `not a compile refusal (which exits 0 with an \`err …\` payload): ` +
        (r.stderr.trim().split('\n')[0] || 'no stderr'),
      ms: ms(t0),
    };
  }
  if (!fs.existsSync(tmp) || fs.statSync(tmp).size === 0) {
    try { fs.unlinkSync(tmp); } catch (e) { /* nothing to remove */ }
    return { hit: false, error: `unit ${u.name}: run.js exited 0 but wrote NO artifact`, ms: ms(t0) };
  }
  fs.renameSync(tmp, out);
  const took = ms(t0);
  fs.writeFileSync(
    meta,
    JSON.stringify(
      {
        key: u.key,
        unit: u.name,
        entry: u.spec.entry,
        width: u.spec.width === undefined ? 64 : u.spec.width,
        flags: u.spec.flags || {},
        sources: u.spec.sources.map((s) => ({ path: s, sha256: sha256File(absRel(s)) })),
        compiler_sha256: sha256File(COMPILER_JS),
        runtime_sha256: sha256File(RUNTIME_MID),
        artifact_bytes: fs.statSync(out).size,
        compiled_ms: took,
      },
      null,
      2
    ) + '\n'
  );
  return { hit: false, artifact: out, ms: took };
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

function evalExpect(job, e) {
  const artifact = job.artifact;
  if (Object.prototype.hasOwnProperty.call(e, 'compileOk')) {
    const head = artifactText(job);
    if (head.startsWith('err ')) return { ok: false, message: `compileOk: the compiler refused: ${head.trim()}` };
    return { ok: true };
  }
  if (e.compileError !== undefined) {
    const want = e.compileError.contains;
    const head = artifactText(job);
    if (!head.startsWith('err ')) return { ok: false, message: `compileError: expected an \`err …\` payload, got a clean artifact` };
    if (!head.includes(want)) return { ok: false, message: `compileError: expected the refusal to contain ${JSON.stringify(want)}, got ${JSON.stringify(head.trim().slice(0, 300))}` };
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
    const r = require('child_process').spawnSync(job.bin, [job.entry].concat(b.args || []), {
      input: b.stdin === undefined ? '' : b.stdin,
      encoding: 'utf8',
      timeout: 120000,
    });
    if (r.error) return { ok: false, message: `run: the binary did not run: ${r.error.message}` };
    if (r.signal) return { ok: false, message: `run: the binary died by signal ${r.signal} (stdout ${JSON.stringify(rstripNewlines(r.stdout || ''))})` };
    if (b.exit !== undefined && r.status !== b.exit) {
      return { ok: false, message: `run: expected exit ${b.exit}, got ${r.status} (stderr ${JSON.stringify(rstripNewlines(r.stderr || '').slice(0, 300))})` };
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

// ---------------------------------------------------------------- main ----

let OPTS = null;

async function main() {
  if (process.argv[2] === '--worker') return workerMain();
  OPTS = parseArgs(process.argv.slice(2));

  requireInput(RUN_JS, 'the compiler driver');
  requireInput(COMPILER_JS, 'the compiler build (run osier-compiler/build.sh)');
  requireInput(RUNTIME_MID, 'the runtime surface');

  const doc = loadRows(OPTS.rows);
  const rows = select(doc, OPTS);
  if (rows.length === 0) {
    fatal(`no row selected (tier=${OPTS.tier}${OPTS.filter ? `, filter=${OPTS.filter}` : ''}) — a vacuous green is refused`);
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
  process.stdout.write(
    `rows: ${rel(OPTS.rows)}  tier=${OPTS.tier}  jobs=${OPTS.jobs}  rows=${rows.length}  units=${units.size}\n`
  );

  // (1) one compile per distinct unit, bounded by --jobs
  const unitList = Array.from(units.values()).sort((a, b) => (a.name < b.name ? -1 : 1));
  const compiles = await pool(unitList, OPTS.jobs, (u) => compileUnit(u));
  const unitLines = [];
  let cacheHits = 0;
  for (let i = 0; i < unitList.length; i++) {
    const u = unitList[i];
    const c = compiles[i];
    if (c.error) fatal(c.error);
    u.artifact = c.artifact;
    const key8 = u.key.slice(0, 8);
    if (c.hit) {
      cacheHits += 1;
      const saved = c.meta && c.meta.compiled_ms !== undefined ? `${c.meta.compiled_ms} ms` : '?';
      const took = OPTS.timing ? `lookup ${c.ms} ms; ` : '';
      unitLines.push(`cache: unit ${u.name} HIT ${key8} (${took}the artifact was compiled earlier in ${saved})`);
    } else {
      const took = OPTS.timing ? ` (compiled in ${c.ms} ms)` : '';
      unitLines.push(`cache: unit ${u.name} MISS ${key8}${took}`);
    }
  }
  unitLines.sort();
  for (const l of unitLines) process.stdout.write(l + '\n');

  // (2) one native build per unit that has a `run` row
  const buildLines = [];
  let buildHits = 0;
  let buildMisses = 0;
  for (const u of unitList) {
    const wantsRun = u.rows.some((r) => (r.expect || []).some((e) => e.run !== undefined));
    if (!wantsRun) continue;
    const b = await buildUnit(u, u.artifact, ccVer);
    if (b.error) fatal(b.error);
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
      process.stdout.write(`PASS ${t.row.id}${took}\n`);
    } else {
      fail += 1;
      const why = t.res && t.res.failures && t.res.failures.length
        ? t.res.failures.join('; ')
        : (t.res && t.res.message) || 'no verdict';
      process.stdout.write(`FAIL ${t.row.id}${took}: ${why}\n`);
    }
    timing.push([t.row.id, String(t.ms), t.unit.name, t.res && t.res.ok ? 'PASS' : 'FAIL'].join('\t'));
  }
  const wall = ms(wall0);
  process.stdout.write(
    `PASS=${pass} FAIL=${fail} cache=${cacheHits}/${unitList.length} units, ` +
      `${buildHits} hit + ${buildMisses} miss of ${buildHits + buildMisses} builds ` +
      `${OPTS.timing ? `wall=${(wall / 1000).toFixed(1)}s ` : ''}jobs=${OPTS.jobs} tier=${OPTS.tier}\n`
  );
  const tsv = path.join(OPTS.cacheDir, 'timings.tsv');
  fs.mkdirSync(OPTS.cacheDir, { recursive: true });
  fs.writeFileSync(tsv, 'id\tms\tunit\tverdict\n' + timing.join('\n') + '\n');
  process.stdout.write(`timings: ${rel(tsv)}\n`);
  process.exit(fail === 0 ? 0 : 1);
}

main().catch((e) => {
  console.error('test-runner: ' + (e && e.stack ? e.stack : e));
  process.exit(2);
});
