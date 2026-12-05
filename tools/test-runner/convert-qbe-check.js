// convert-qbe-check.js — qbe-check's REGISTRATIONS, TRANSCRIBED INTO RUNNER ROWS.
//
//   node tools/test-runner/convert-qbe-check.js            # rewrite the rows file
//   node tools/test-runner/convert-qbe-check.js --check    # exit 1 if it is stale
//   node tools/test-runner/convert-qbe-check.js --stdout   # print, write nothing
//
// tools/qbe/qbe-check-legacy.sh (the frozen pre-shim script) stays the
// REGISTRATION SOURCE for the rows: its call sites (`run fib Fib.fib
// tests/elm-fixtures/fib.elm 10`) are the list, and this script READS them — it does not re-derive the fixture set by
// globbing, so a row that is not registered is not run. The transcription is
// mechanical because the call shapes are literal: a path, an `<Mod>.<fn>` entry
// and (for the .mid families) one or more user modules.
//
// WHAT A ROW BECOMES, helper by helper — each rule quotes the gate's own
// comparison so it can be checked against qbe-check-legacy.sh:
//
//   run / run_mid      golden stdout, `nat_out="$(... 2>&1)"` compared as a
//                      string, THEN the same binary re-run at QBE_HEAP_MB=16
//                      (CHURN_MB) unless the name ends in `-nochurn`
//                      -> {run:{args, stdout:<golden>}} (+ the churn arm as a
//                         second expectation carrying env {QBE_HEAP_MB:"16"})
//   run_midgc / run_midgc_io / run_midgc_nsi / run_mdgc
//                      the unit compiles with QBE_MIDGC=1 and runs at the churn
//                      heap only; _nsi also sets QBE_NOSTRINGINTERN=1 and mdgc
//                      pins a SIBLING row's golden
//   run_argv           the run under AOTRUN_ARGV=1 -> env on the expectation
//   run_err / run_err_mid
//                      the merged output must equal the golden AND the exit
//                      code must equal the pinned one, with an EXPLICIT command
//                      line (the driver's own argv, not the build entry)
//                      -> {run:{argv:[...], exit:<rc>, stdout:<golden>}}
//   run_midsref / run_midref / run_importref
//                      `grep -qF "$expect"` over an `err ` payload
//                      -> {compileError:{contains}}
//   run_midshape       run_mid + a structural pin on the emitted .ssa
//                      -> run expectations + {artifact:{contains}} for the
//                         required shape. THE LINE-AFTER RULE (the extension op
//                         that must / must not follow the call) IS NOT PORTED:
//                         the closed set has no "the next line" predicate, and
//                         that half is named in the summary rather than dropped
//                         silently.
//   run_midrt, run_midws, run_norefuse_mid
//                      NOT PORTED: they need a private CWD with a created input
//                      file, four rewritten `.mid` spellings on disk, and a
//                      "the driver did not refuse" assertion with no golden.
//
// THE TWO RUNNER EXTENSIONS THIS NEEDS, both additive to the expectation set:
// `{run:{env:{…}}}` (a runtime knob, so a churn arm is the same unit run twice)
// and `{run:{argv:[…]}}` (the EXACT argv, with no build entry prepended — the
// driver-error rows pin a command line whose first word is the program's own
// argument). Both are documented in the runner's README.
'use strict';

const fs = require('fs');
const path = require('path');

const ROOT = path.resolve(__dirname, '..', '..');
const SRC = path.join(ROOT, 'tools', 'qbe', 'qbe-check-legacy.sh');
const GOLDEN = path.join(ROOT, 'tools', 'qbe', 'golden');
const OUT = path.join(__dirname, 'qbe-check.rows.json');
const CHURN = '16'; // qbe-check.sh's CHURN_MB

const HELPERS = [
  'run_io',
  'run_midgc_nsi',
  'run_midgc_io',
  'run_norefuse_mid',
  'run_importref',
  'run_midgc',
  'run_mdgc',
  'run_midsref',
  'run_midshape',
  'run_midref',
  'run_err_mid',
  'run_midws',
  'run_midhost',
  'run_midrt',
  'run_argv',
  'run_err',
  'run_mid',
  'run',
];

// Shell words: single quotes (literal), double quotes (literal here — the
// registrations use them only to protect `*`, `'` and spaces), and bare words.
function words(line) {
  const out = [];
  let cur = null;
  for (let i = 0; i < line.length; i++) {
    const c = line[i];
    if (c === "'") {
      const j = line.indexOf("'", i + 1);
      if (j < 0) throw new Error(`unbalanced ' in: ${line}`);
      cur = (cur === null ? '' : cur) + line.slice(i + 1, j);
      i = j;
    } else if (c === '"') {
      const j = line.indexOf('"', i + 1);
      if (j < 0) throw new Error(`unbalanced " in: ${line}`);
      cur = (cur === null ? '' : cur) + line.slice(i + 1, j);
      i = j;
    } else if (/\s/.test(c)) {
      if (cur !== null) {
        out.push(cur);
        cur = null;
      }
    } else {
      cur = (cur === null ? '' : cur) + c;
    }
  }
  if (cur !== null) out.push(cur);
  return out;
}

function golden(name) {
  const p = path.join(GOLDEN, name + '.txt');
  if (!fs.existsSync(p)) return null;
  return fs.readFileSync(p, 'utf8').replace(/\n+$/, '');
}

function parse() {
  const text = fs.readFileSync(SRC, 'utf8');
  const lines = text.split('\n');
  const regs = [];
  // A registration may carry a leading `VAR=value` (a compile knob: the width,
  // or a hatch), and the two loops at the float/norep families register their
  // rows from a `for e in …; do … done` body — so both are expanded here, or
  // 50 registered rows would be silently absent from the transcription.
  let loop = null; // { v, words }
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i].trim();
    if (!line || line.startsWith('#')) continue;
    const mFor = /^for\s+(\w+)\s+in\s+([^;]*);?\s*do$/.exec(line);
    if (mFor) {
      loop = { v: mFor[1], words: words(mFor[2]) };
      continue;
    }
    if (line === 'done' && loop) {
      loop = null;
      continue;
    }
    // Only a line that IS a registration is parsed — an env prefix must be
    // followed by a helper from the map, or `ROOT="$(dirname …)"` and every
    // other assignment in this file would be read as one.
    const env = {};
    const lead = /^(?:[A-Z_][A-Z_0-9]*=\S+\s+)*/.exec(line)[0];
    for (const kv of lead.trim().split(/\s+/).filter(Boolean)) {
      const eq = kv.indexOf('=');
      env[kv.slice(0, eq)] = kv.slice(eq + 1);
    }
    const rest = line.slice(lead.length);
    if (!HELPERS.some((h) => rest.startsWith(h + ' '))) continue;
    const w = words(rest);
    if (w.length === 0 || !HELPERS.includes(w[0])) continue;
    if (line.endsWith('\\')) {
      throw new Error(`qbe-check-legacy.sh:${i + 1}: a registration continues on the next line — the converter must be taught that shape`);
    }
    const variants = loop === null ? [null] : loop.words;
    for (const sub of variants) {
      const expand = (x) => (sub === null ? x : x.split('$' + loop.v).join(sub));
      // A HELPER'S OWN BODY calls `run_mid "$@"`: an unexpanded `$` left after
      // the loop substitution means this line is a shell template, not a
      // registration.
      if (w.slice(1).map(expand).some((x) => x.includes('$'))) continue;
      regs.push({ line: i + 1, helper: w[0], args: w.slice(1).map(expand), env: Object.assign({}, env) });
    }
  }
  return regs;
}

// The ported-row builder: one registration in, one row (or a named skip) out.
function buildRow(reg) {
  const a = reg.args;
  const name = a[0];
  let entry;
  let fixture;
  let mids = [];
  let expect = [];
  let flags = {};
  let width = 64;
  for (const [k, v] of Object.entries(reg.env || {})) {
    if (k === 'QBE_WORDWIDTH') width = Number(v);
    else flags[k] = v;
  }
  let skip = null;

  const gold = (n, what) => {
    const g = golden(n);
    if (g === null) throw new Error(`qbe-check-legacy.sh:${reg.line}: no golden at tools/qbe/golden/${n}.txt (${what})`);
    return g;
  };

  switch (reg.helper) {
    case 'run': {
      entry = a[1];
      fixture = a[2];
      const runArgs = a.slice(3);
      const out = gold(name, 'run');
      expect = [{ run: { args: runArgs, stdout: out, merged: true } }];
      if (!name.endsWith('-nochurn')) {
        expect.push({ run: { args: runArgs, stdout: out, merged: true, env: { QBE_HEAP_MB: CHURN } } });
      }
      break;
    }
    case 'run_mid': {
      entry = a[1];
      fixture = a[2];
      mids = a.slice(3);
      const out = gold(name, 'run_mid');
      expect = [{ run: { args: [], stdout: out, merged: true } }];
      if (!name.endsWith('-nochurn')) {
        expect.push({ run: { args: [], stdout: out, merged: true, env: { QBE_HEAP_MB: CHURN } } });
      }
      break;
    }
    case 'run_midshape': {
      entry = a[1];
      fixture = a[2];
      mids = [a[3]];
      const must = a[4];
      const out = gold(name, 'run_midshape');
      expect = [{ run: { args: [], stdout: out, merged: true } }, { artifact: { contains: must } }];
      if (!name.endsWith('-nochurn')) {
        expect.push({ run: { args: [], stdout: out, merged: true, env: { QBE_HEAP_MB: CHURN } } });
      }
      break;
    }
    case 'run_midgc':
    case 'run_midgc_io': {
      entry = a[1];
      fixture = a[2];
      const runArgs = reg.helper === 'run_midgc' ? a.slice(3) : [];
      flags = { QBE_MIDGC: '1' };
      const env = { QBE_HEAP_MB: CHURN };
      if (reg.helper === 'run_midgc_io') env.MIDGC_IO_IN = path.join(ROOT, 'tools/qbe/fixtures/input/midgc-io.txt');
      expect = [{ run: { args: runArgs, stdout: gold(name, reg.helper), merged: true, env } }];
      break;
    }
    case 'run_midgc_nsi': {
      entry = a[1];
      fixture = a[2];
      flags = { QBE_MIDGC: '1' };
      expect = [
        {
          run: {
            args: a.slice(3),
            stdout: gold(name, 'run_midgc_nsi'),
            merged: true,
            env: { QBE_HEAP_MB: CHURN, QBE_NOSTRINGINTERN: '1' },
          },
        },
      ];
      break;
    }
    case 'run_mdgc': {
      // run_mdgc <name> <golden-row-name> <entry> <fixture>
      const goldenName = a[1];
      entry = a[2];
      fixture = a[3];
      flags = { QBE_MIDGC: '1' };
      expect = [
        {
          run: {
            args: a.slice(4),
            stdout: gold(goldenName, `run_mdgc -> the ${goldenName} row's golden`),
            merged: true,
            env: { QBE_HEAP_MB: CHURN },
          },
        },
      ];
      break;
    }
    case 'run_argv': {
      entry = a[1];
      fixture = a[2];
      expect = [{ run: { args: a.slice(3), stdout: gold(name, 'run_argv'), merged: true, env: { AOTRUN_ARGV: '1' } } }];
      break;
    }
    case 'run_err':
    case 'run_err_mid': {
      entry = a[1];
      fixture = a[2];
      if (reg.helper === 'run_err_mid') {
        mids = [a[3]];
        if (Number.isNaN(Number(a[4]))) throw new Error(`qbe-check-legacy.sh:${reg.line}: run_err_mid's exit code is not a number`);
        expect = [{ run: { argv: a.slice(5), exit: Number(a[4]), stdout: gold(name, reg.helper), merged: true } }];
      } else {
        if (Number.isNaN(Number(a[3]))) throw new Error(`qbe-check-legacy.sh:${reg.line}: run_err's exit code is not a number`);
        expect = [{ run: { argv: a.slice(4), exit: Number(a[3]), stdout: gold(name, reg.helper), merged: true } }];
      }
      break;
    }
    case 'run_midsref': {
      entry = a[1];
      fixture = a[2];
      const want = a[3];
      const rest = a.slice(4);
      const sep = rest.indexOf('--');
      mids = sep < 0 ? rest : rest.slice(0, sep);
      expect = [{ compileError: { contains: want } }];
      break;
    }
    case 'run_midref': {
      entry = a[1];
      fixture = a[2];
      mids = [a[3]];
      expect = [{ compileError: { contains: a[4] } }];
      break;
    }
    case 'run_importref': {
      entry = a[1];
      fixture = a[2];
      expect = [{ compileError: { contains: a[3] } }];
      break;
    }
    case 'run_midrt':
      skip = 'needs a private CWD with a created input file (rare: 1 row)';
      break;
    case 'run_midws':
      skip = 'rewrites the .mid in four spellings on disk and compares bytes (2 rows)';
      break;
    case 'run_norefuse_mid':
      skip = 'asserts "the driver did not refuse" with no golden — the closed set has no not-contains for a run (1 row)';
      break;
    case 'run_io':
      skip =
        'needs QBE_IO_IN/QBE_IO_OUT in the run environment AND a byte-compare of the file it wrote ' +
        '(the closed set has no file comparator), 3 rows';
      break;
    case 'run_midhost':
      skip = 'a bare run_mid under a retired knob (0 rows registered)';
      break;
    default:
      skip = `helper ${reg.helper} is not in the map`;
  }

  if (skip) return { skip, name, helper: reg.helper };
  const sources = [fixture].concat(mids);
  for (const s of sources) {
    if (!fs.existsSync(path.join(ROOT, s))) throw new Error(`qbe-check-legacy.sh:${reg.line}: no source ${s}`);
  }
  return {
    row: {
      id: `qbe-check/${reg.helper}/${name}`,
      engine: 'artifact',
      unit: name,
      expect,
      tags: ['qbe-check', reg.helper, expect.some((e) => e.run) ? 'full' : 'fast'],
      doc: `qbe-check-legacy.sh:${reg.line} ${reg.helper} ${name}: entry ${entry}`,
    },
    spec: { sources, entry, width, flags },
    name,
    helper: reg.helper,
    line: reg.line,
  };
}

function main() {
  const argv = process.argv.slice(2);
  let check = false;
  let stdout = false;
  for (const a of argv) {
    if (a === '--check') check = true;
    else if (a === '--stdout') stdout = true;
    else {
      console.error('usage: node tools/test-runner/convert-qbe-check.js [--check] [--stdout]');
      process.exit(2);
    }
  }
  try {
    const regs = parse();
    const units = {};
    const bySpec = new Map(); // a unit is its SOURCES+ENTRY+FLAGS: one compile
    const sig = (s2) => JSON.stringify([s2.sources, s2.entry, s2.width, s2.flags]);
    const rows = [];
    const skipped = [];
    const ids = new Set();
    for (const reg of regs) {
      const r = buildRow(reg);
      if (r.skip) {
        skipped.push(`${r.name} (${r.helper}): ${r.skip}`);
        continue;
      }
      if (ids.has(r.row.id)) throw new Error(`two registrations produce the row id ${r.row.id}`);
      ids.add(r.row.id);
      const spec = r.spec;
      // The unit is SOURCES+ENTRY+FLAGS. One name registered twice with the
      // same spec shares a unit; one whose flags differ (midgc-str is both a
      // `run_midgc` and a plain `run` row) is a DIFFERENT compile and gets a
      // distinct key.
      const sameSpec = (a, b) =>
        a.entry === b.entry &&
        JSON.stringify(a.sources) === JSON.stringify(b.sources) &&
        JSON.stringify(a.flags) === JSON.stringify(b.flags);
      let unitName = bySpec.get(sig(spec));
      if (!unitName) {
        unitName = r.name;
        if (!units[unitName]) units[unitName] = spec;
        else if (!sameSpec(units[unitName], spec)) {
          unitName = `${r.name}@${Object.keys(spec.flags).map((k) => `${k}=${spec.flags[k]}`).join(',') || 'default'}`;
          if (!units[unitName]) units[unitName] = spec;
          else if (!sameSpec(units[unitName], spec)) throw new Error(`two different units want the name ${unitName}`);
        }
        bySpec.set(sig(spec), unitName);
      }
      r.row.unit = unitName;
      rows.push(r.row);
    }
    const doc = {
      comment:
        `GENERATED by tools/test-runner/convert-qbe-check.js from tools/qbe/qbe-check-legacy.sh's own ` +
        `registration call sites — do not hand-edit; rerun the converter. ${rows.length} rows over ` +
        `${Object.keys(units).length} units; ${skipped.length} registration(s) NOT ported (see notPorted).`,
      qbeCheck: {
        registered: regs.length,
        ported: rows.length,
        notPorted: skipped,
      },
      units,
      rows,
    };
    const json = JSON.stringify(doc, null, 2) + '\n';
    const summary =
      `convert-qbe-check: ${rows.length} rows over ${Object.keys(units).length} units ` +
      `(of ${regs.length} registrations)\n` +
      (skipped.length ? skipped.map((s) => `  NOT  ${s}\n`).join('') : '');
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
          `convert-qbe-check: STALE — ${path.relative(ROOT, OUT)} is not what qbe-check-legacy.sh registers now; ` +
            `rerun: node tools/test-runner/convert-qbe-check.js`
        );
        process.exit(1);
      }
      process.stdout.write(`convert-qbe-check: OK — ${path.relative(ROOT, OUT)} matches qbe-check-legacy.sh (${rows.length} rows)\n`);
      return;
    }
    fs.writeFileSync(OUT, json);
    process.stdout.write(summary);
    process.stdout.write(`convert-qbe-check: wrote ${path.relative(ROOT, OUT)}\n`);
  } catch (e) {
    console.error('convert-qbe-check: ' + e.message);
    process.exit(2);
  }
}

main();
