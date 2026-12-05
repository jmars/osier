// convert-gate.js — the GATE'S REGISTRY, TRANSCRIBED INTO RUNNER ROWS.
//
//   node tools/test-runner/convert-gate.js            # rewrite gate.rows.json
//   node tools/test-runner/convert-gate.js --check    # exit 1 if it is stale
//   node tools/test-runner/convert-gate.js --tsv F    # read a dump instead of
//                                                     # running the gate
//   node tools/test-runner/convert-gate.js --stdout   # print, write nothing
//
// The gate stays the REGISTRATION SOURCE for its rows (its `add_check` calls in
// tests/elm-fixtures/run-elm-gate.sh); this script only reads what the gate
// itself dumps (`ELM_GATE_MATRIX=<path>`, the same TSV that renders MATRIX.md)
// and emits the runner's rows file. So a gate row is added exactly once, in the
// gate, and the runner's copy is REGENERATED rather than hand-edited — the same
// contract tools/gen-fixture-matrix.sh has with MATRIX.md.
//
// WHAT IT CAN AND CANNOT CARRY, and why the difference is printed rather than
// hidden: a runner row is {unit = sources+entry+width+flags, expect = the
// closed expectation set}. The TSV names ONE fixture per row (its basename) and
// the row's expected value; it does NOT carry the multi-source group, and it
// cannot express a row whose verdict comes from a bespoke shell driver (a
// `--stage` invocation, the js batch, an unexpanded `.mid` oracle). Every kind
// this script cannot express is listed by name with its count in the summary
// and in the generated file's `comment` — never silently dropped, and never
// emitted as a row that would pass vacuously.
//
// THE KIND MAP (gate kind -> runner expectation), one line per kind, with the
// gate's own comparison quoted so the transcription is checkable:
//
//   natrun/natrun2 (dispatch `nat*`, run/letrow/holerow/... helpers)
//     `got="$(... 2>&1)"` vs exp — stdout+stderr MERGED, exit NOT compared
//     -> {run:{args, stdout}}  (no exit: the gate does not look at rc)
//   natio (run_io/run_hostio) — same, stdin redirected from input/<file>
//     -> {run:{args, stdin:<that file's bytes>, stdout}}
//   natproc (intproc) — `st|out|err`, each stream compared separately
//     -> {run:{args, exit, stdout, stderr}}
//   natreject (elmerr/intreject/aliasreject), err (compile_error*)
//     `case "$got" in err*"$exp"*)` — the payload STARTS with `err ` and
//     contains exp  -> {compileError:{contains}}
//   ok (compile_clean) — the artifact is not an `err ` payload
//     -> {compileOk:true}
//   midrun/midrun32 — the value on the DEFAULT heap and under the churn arm
//     (QBE_HEAP_MB=16)  -> TWO run rows-worth of expectation in one row:
//     {run:{stdout}} + {run:{stdout, env:{QBE_HEAP_MB:"16"}}}; midrun32's unit
//     carries flags {QBE_WORDWIDTH:"32"}
//   midrefuse/midrefuse32 -> {compileError:{contains}} (+ the 32 flag)
//
// EVERY OTHER KIND IS NOT PORTED HERE, and the summary says which. The ones
// that need a shell driver of their own (stagehook/staged*/routerstab/linkstab/
// stagetypes/expandrow/m3*/jsrun/jsfallback), one that needs `ulimit` and a
// raised stack limit (natdepth), one whose stdin must be a SLOW PRODUCER pipe
// (natpipe), and one that compares two FILES (out_cmp, the runner's closed set
// has no file comparator yet).
'use strict';

const fs = require('fs');
const path = require('path');
const { spawnSync } = require('child_process');

const ROOT = path.resolve(__dirname, '..', '..');
const GATE = path.join(ROOT, 'tests', 'elm-fixtures', 'run-elm-gate.sh');
const OUT = path.join(__dirname, 'gate.rows.json');
const FIX = path.join(ROOT, 'tests', 'elm-fixtures');

// Where a fixture's BASENAME may live. The TSV carries `basename(CFIX)`, and a
// few rows live outside tests/elm-fixtures (examples/research/*, tools/qbe/
// fixtures) — so the resolver searches, and REFUSES an ambiguous name instead
// of guessing between two files with one identity.
const FIXTURE_ROOTS = [
  FIX,
  path.join(ROOT, 'tools', 'qbe', 'fixtures'),
  path.join(ROOT, 'examples', 'research'),
  path.join(ROOT, 'osier-compiler', 'core-libs'),
];

// THE HELPERS THIS SCRIPT PORTS, and the one thing the TSV cannot tell it: an
// EXTRA SOURCE that the gate's registration passes beside the fixture. Each
// entry was read off the helper's own `add_check` line in run-elm-gate.sh
// (quoted in the comment), not guessed.
const EXTRA_SOURCES = {
  // stagerow: `add_check natrun ... "" "stagerow" "$CDIR/core-libs/Staging.elm $FIX/$name.elm"`
  // (the desugar names `Staging.quote` and Staging is not in run.js's fixed corpus)
  stagerow: ['osier-compiler/core-libs/Staging.elm'],
  // stagereject: the same, for a row that must reach its REAL error
  stagereject: ['osier-compiler/core-libs/Staging.elm'],
};

// The helpers whose registration carries a LIST of user modules beside the
// fixture (`.mid` for the xmod rows, `.elm` for the aux-module rows). The TSV
// drops that list, so it is recovered from the FIXTURE'S OWN TEXT, resolved
// against its own directory: a module the fixture imports (`import VL`) or
// names by qualification (`Use.go`, `Shapes.Pt`) is in the group, and one it
// never mentions is not. Names come from each candidate file's `module X`
// header, not its filename (xmod-valslocal.mid declares `module VL`).
const IMPORT_RESOLVED = new Set([
  'runmid',
  'midrun',
  'midrun32',
  'midrefuse',
  'midrefuse32',
  'givenreject',
  'run2',
  'stagehooktwin',
  'stagedinterptwin',
  'aliasrun2',
]);

// kind -> how the gate's verdict is expressed. `run` kinds first, refusals
// after; a helper with no entry here is NOT PORTED and is counted by name.
const KIND_MAP = {
  natrun: { expect: 'run', args: true },
  natrun2: { expect: 'run', args: true },
  natio: { expect: 'run', args: true, stdinFile: true },
  natproc: { expect: 'proc' },
  natreject: { expect: 'refuse', entryMain: true },
  err: { expect: 'refuse', entryMain: true },
  ok: { expect: 'ok', entryMain: true },
  midrun: { expect: 'run', entryFn: true, churn: true, entryMain: false },
  midrun32: { expect: 'run', entryFn: true, churn: true, width: 32 },
  midrefuse: { expect: 'refuse', entryMain: true },
  midrefuse32: { expect: 'refuse', entryMain: true, width: 32 },
};

// The gate's `esc()` in the dump: backslash, tab and newline, in that order.
function unescapeField(s) {
  let out = '';
  for (let i = 0; i < s.length; i++) {
    if (s[i] !== '\\') {
      out += s[i];
      continue;
    }
    const n = s[++i];
    if (n === 'n') out += '\n';
    else if (n === 't') out += '\t';
    else if (n === '\\') out += '\\';
    else if (n === undefined) out += '\\';
    else out += n;
  }
  return out;
}

function dump() {
  const tmp = path.join(require('os').tmpdir(), `gate-matrix-${process.pid}.tsv`);
  const r = spawnSync(GATE, [], {
    cwd: ROOT,
    env: Object.assign({}, process.env, { ELM_GATE_MATRIX: tmp }),
    encoding: 'utf8',
    maxBuffer: 64 * 1024 * 1024,
    timeout: 600000,
  });
  if (r.status !== 0) {
    throw new Error(
      `the gate's matrix dump failed (exit ${r.status}): ${(r.stderr || r.stdout || '').trim().split('\n').pop()}`
    );
  }
  const text = fs.readFileSync(tmp, 'utf8');
  fs.unlinkSync(tmp);
  return text;
}

function readTsv(text) {
  const lines = text.split('\n').filter((l) => l.length > 0);
  const head = lines.shift();
  if (head !== 'helper\tname\tentry\tkind\texpected\targs\tstdin\tfixture') {
    throw new Error(`the gate's TSV header moved: ${JSON.stringify(head)}`);
  }
  return lines.map((l) => {
    const c = l.split('\t');
    if (c.length !== 8) throw new Error(`a TSV row is not 8 columns: ${JSON.stringify(l.slice(0, 120))}`);
    return {
      helper: unescapeField(c[0]),
      name: unescapeField(c[1]),
      fn: unescapeField(c[2]),
      kind: unescapeField(c[3]),
      expected: unescapeField(c[4]),
      args: unescapeField(c[5]),
      stdin: unescapeField(c[6]),
      fixture: unescapeField(c[7]),
    };
  });
}

// The fixture's own `module X exposing (..)` header — the gate derives the
// entry's module the same way (`module_name`), so the two cannot disagree.
function moduleName(file) {
  const text = fs.readFileSync(file, 'utf8');
  const m = /^module\s+([A-Z][\w.]*)/m.exec(text);
  if (!m) throw new Error(`${path.relative(ROOT, file)} has no \`module\` header`);
  return m[1];
}

function resolveFixture(basename) {
  const hits = [];
  const walk = (dir, depth) => {
    let ents;
    try {
      ents = fs.readdirSync(dir, { withFileTypes: true });
    } catch (e) {
      return;
    }
    for (const e of ents) {
      const p = path.join(dir, e.name);
      if (e.isFile() && e.name === basename) hits.push(p);
      else if (e.isDirectory() && depth > 0 && !e.name.startsWith('.')) walk(p, depth - 1);
    }
  };
  for (const r of FIXTURE_ROOTS) walk(r, 2);
  if (hits.length === 0) return null;
  if (hits.length > 1) {
    // tests/elm-fixtures wins (the gate's $FIX); otherwise the name is
    // ambiguous and the row must be looked at by hand, not guessed.
    const preferred = hits.filter((h) => path.dirname(h) === FIX);
    if (preferred.length === 1) return preferred[0];
    throw new Error(`fixture ${basename} is ambiguous: ${hits.map((h) => path.relative(ROOT, h)).join(', ')}`);
  }
  return hits[0];
}

// The modules a fixture's text NAMES, resolved to sibling files of the same
// directory by each file's `module X` HEADER (not its filename: xmod-valslocal
// .mid declares `module VL`, and the fixture imports `VL`). COMMENTS ARE
// STRIPPED FIRST — a commented example (`the same spelling as UserMid.answer`)
// is not a source — and the closure is TRANSITIVE, because a group's module
// often names its neighbour only in a `.mid` the fixture pulled in (xmod-use
// names `Shapes.Pt` inside xmod-use.mid, not in the .elm). A corpus module
// (Prelude, Runtime, the core-libs) resolves to nothing here and is not a
// source: run.js supplies those itself.
function stripComments(text) {
  return text
    .replace(/\{-[\s\S]*?-\}/g, ' ')
    .split('\n')
    .map((l) => l.replace(/--.*$/, ''))
    .join('\n');
}

function resolveImports(file) {
  const dir = path.dirname(file);
  const byModule = new Map();
  let names = [];
  try {
    names = fs.readdirSync(dir).filter((n) => n.endsWith('.mid') || n.endsWith('.elm'));
  } catch (e) {
    return [];
  }
  for (const n of names.sort()) {
    const cand = path.join(dir, n);
    if (path.resolve(cand) === path.resolve(file)) continue;
    let body;
    try {
      body = fs.readFileSync(cand, 'utf8');
    } catch (e) {
      continue;
    }
    const m = /^module\s+([A-Z][\w.]*)/m.exec(body);
    if (m) {
      // TWO FILES MAY DECLARE ONE MODULE (xmod-dup1/dup2 are exactly that, and
      // the refusal is the row), so a module name maps to a LIST.
      if (!byModule.has(m[1])) byModule.set(m[1], []);
      byModule.get(m[1]).push(cand);
    }
  }
  const out = [];
  const seen = new Set();
  const queue = [file];
  while (queue.length) {
    const cur = queue.shift();
    let text;
    try {
      text = stripComments(fs.readFileSync(cur, 'utf8'));
    } catch (e) {
      continue;
    }
    for (const [mod, cands] of byModule) {
      const named =
        new RegExp(`^import\\s+${mod}\\b`, 'm').test(text) ||
        new RegExp(`(^|[^\\w.])${mod}\\.[A-Za-z_]`, 'm').test(text);
      if (!named) continue;
      for (const cand of cands) {
        if (seen.has(cand)) continue;
        seen.add(cand);
        out.push(cand);
        queue.push(cand);
      }
    }
  }
  return out;
}

function rel(p) {
  return path.relative(ROOT, p);
}

function build(rows) {
  const units = {};
  // A UNIT IS ITS SOURCES+ENTRY+WIDTH+FLAGS, so two rows that name the same
  // compile share one artifact however their names differ (fib and fib20 in
  // qbe-check are one unit; sub's two gate rows are one; defuncv's entries are
  // not).
  const bySpec = new Map();
  const specSig = (u) => JSON.stringify([u.sources, u.entry, u.width, u.flags]);
  const outRows = [];
  const ported = new Map();
  const skipped = new Map();
  const usedIds = new Set();

  for (const r of rows) {
    const map = KIND_MAP[r.kind];
    if (!map) {
      const key = `${r.kind} (${r.helper})`;
      skipped.set(key, (skipped.get(key) || 0) + 1);
      continue;
    }
    if (r.helper === 'jsrun' || r.helper === 'jsfallback') {
      const key = `${r.kind} (${r.helper})`;
      skipped.set(key, (skipped.get(key) || 0) + 1);
      continue;
    }
    const fixPath = resolveFixture(r.fixture);
    if (!fixPath) {
      const key = `fixture not found: ${r.fixture}`;
      skipped.set(key, (skipped.get(key) || 0) + 1);
      continue;
    }
    const mod = moduleName(fixPath);
    const extra = (EXTRA_SOURCES[r.helper] || []).map((p) => path.join(ROOT, p));
    const imported = IMPORT_RESOLVED.has(r.helper) ? resolveImports(fixPath) : [];
    const sources = [...new Set([...extra, ...imported])].concat([fixPath]).map(rel);
    const fn = map.entryMain ? 'main' : r.fn;
    if (!fn) {
      skipped.set(`${r.kind} with no entry function`, (skipped.get(`${r.kind} with no entry function`) || 0) + 1);
      continue;
    }
    const spec = { sources, entry: `${mod}.${fn}`, width: map.width || 64, flags: {} };
    // The unit is the SOURCES+ENTRY: a row name registered twice with the same
    // spec shares one unit (sub's two `run` rows over the SAME entry), and one
    // whose entry differs (defuncv's many entries, `hole_rigid` from two
    // helpers) gets a distinct key.
    const sameSpec = (a, b) =>
      a.entry === b.entry &&
      a.width === b.width &&
      JSON.stringify(a.sources) === JSON.stringify(b.sources) &&
      JSON.stringify(a.flags) === JSON.stringify(b.flags);
    let name = bySpec.get(specSig(spec));
    if (!name) {
      name = r.name;
      if (!units[name]) units[name] = spec;
      else if (!sameSpec(units[name], spec)) {
        name = `${r.name}@${spec.entry}`;
        if (!units[name]) units[name] = spec;
        else if (!sameSpec(units[name], spec)) {
          throw new Error(`two different units want the name ${name}`);
        }
      }
      bySpec.set(specSig(spec), name);
    }
    const args = r.args ? r.args.split(/\s+/).filter(Boolean) : [];
    let expect;
    if (map.expect === 'run') {
      expect = [{ run: { args, stdout: r.expected, merged: true } }];
      if (map.stdinFile) {
        const sf = path.join(FIX, 'input', r.stdin);
        if (!fs.existsSync(sf)) {
          throw new Error(`row ${r.name}: stdin file ${rel(sf)} does not exist`);
        }
        expect[0].run.stdin = fs.readFileSync(sf, 'utf8');
      }
      if (map.churn) {
        expect.push({ run: { args, stdout: r.expected, merged: true, env: { QBE_HEAP_MB: '16' } } });
      }
    } else if (map.expect === 'proc') {
      const [st, so, se] = r.expected.split('|');
      if (st === undefined || so === undefined || se === undefined) {
        throw new Error(`row ${r.name}: the process expectation is not \`status|stdout|stderr\``);
      }
      expect = [{ run: { args, exit: Number(st), stdout: so, stderr: se } }];
    } else if (map.expect === 'refuse') {
      expect = [{ compileError: { contains: r.expected } }];
    } else if (map.expect === 'ok') {
      expect = [{ compileOk: true }];
    }
    // A stable id: the gate's helper and row name, disambiguated when one name
    // is registered twice (the second gets its entry, which is what differs).
    let id = `gate/${r.helper}/${r.name}`;
    if (usedIds.has(id)) {
      id = `gate/${r.helper}/${r.name}@${spec.entry}`;
      let n = 2;
      while (usedIds.has(id)) id = `gate/${r.helper}/${r.name}@${spec.entry}.${n++}`;
    }
    usedIds.add(id);
    outRows.push({
      id,
      engine: 'artifact',
      unit: name,
      expect,
      tags: ['gate', r.kind, map.expect === 'run' || map.expect === 'proc' ? 'full' : 'fast'],
      doc: `${r.helper} ${r.name} (gate kind ${r.kind}): entry ${spec.entry} from ${rel(fixPath)}`,
    });
    ported.set(r.kind, (ported.get(r.kind) || 0) + 1);
  }
  return { units, rows: outRows, ported, skipped };
}

function main() {
  const argv = process.argv.slice(2);
  let tsvFile = null;
  let check = false;
  let stdout = false;
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--tsv') tsvFile = argv[++i];
    else if (a === '--check') check = true;
    else if (a === '--stdout') stdout = true;
    else {
      console.error(`usage: node tools/test-runner/convert-gate.js [--tsv <file>] [--check] [--stdout]`);
      process.exit(2);
    }
  }

  let text;
  try {
    text = tsvFile ? fs.readFileSync(tsvFile, 'utf8') : dump();
    const rows = readTsv(text);
    const built = build(rows);
    const ported = [...built.ported.entries()].sort((a, b) => b[1] - a[1] || (a[0] < b[0] ? -1 : 1));
    const skipped = [...built.skipped.entries()].sort((a, b) => b[1] - a[1] || (a[0] < b[0] ? -1 : 1));
    const portedCount = ported.reduce((n, [, c]) => n + c, 0);
    const skippedCount = skipped.reduce((n, [, c]) => n + c, 0);

    const doc = {
      comment:
        `GENERATED by tools/test-runner/convert-gate.js from the gate's own registry ` +
        `(ELM_GATE_MATRIX dump) — do not hand-edit; rerun the converter. ${portedCount} of ` +
        `${portedCount + skippedCount} registered checks are expressed as runner rows; the rest ` +
        `need a bespoke shell driver and stay in the gate (see \`skipped\` below and the ` +
        `converter's header for the kind map).`,
      gate: {
        registered: portedCount + skippedCount,
        ported: portedCount,
        portedByKind: Object.fromEntries(ported),
        notPorted: Object.fromEntries(skipped),
      },
      units: built.units,
      rows: built.rows,
    };
    const json = JSON.stringify(doc, null, 2) + '\n';

    const summary =
      `convert-gate: ${portedCount} rows over ${Object.keys(built.units).length} units ` +
      `(of ${portedCount + skippedCount} registered checks)\n` +
      ported.map(([k, c]) => `  ported   ${String(c).padStart(3)}  ${k}\n`).join('') +
      skipped.map(([k, c]) => `  NOT      ${String(c).padStart(3)}  ${k}\n`).join('');

    if (stdout) {
      process.stdout.write(json);
      process.stderr.write(summary);
      return;
    }
    if (check) {
      const cur = fs.existsSync(OUT) ? fs.readFileSync(OUT, 'utf8') : null;
      if (cur !== json) {
        process.stderr.write(summary);
        console.error(
          `convert-gate: STALE — ${rel(OUT)} is not what the gate's registry generates now; ` +
            `rerun: node tools/test-runner/convert-gate.js`
        );
        process.exit(1);
      }
      process.stdout.write(`convert-gate: OK — ${rel(OUT)} matches the gate's registry (${portedCount} rows)\n`);
      return;
    }
    fs.writeFileSync(OUT, json);
    process.stdout.write(summary);
    process.stdout.write(`convert-gate: wrote ${rel(OUT)}\n`);
  } catch (e) {
    console.error('convert-gate: ' + e.message);
    process.exit(2);
  }
}

main();
