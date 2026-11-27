// tools/m3-bench.mjs — THE M3 HOLE MODEL'S HELD-OUT BENCHMARK (unit U3, step 3).
//
// The question this answers is the only one that matters about the hatch: does a
// model make the compiler fill holes the bounded search refused, WITHOUT ever
// accepting a term the ordinary rules would reject?
//
// THE SET is the 22 hole_*/m1_* fixtures in tests/elm-fixtures — the
// hole-synthesis and annotation-hole fixtures the gate already pins, and the set
// `tools/m3-distill.mjs` EXCLUDES from its pool, so a model measured here has
// never seen a prompt from it. (The brief says "12 hole_* + 11 m1_*"; the tree
// has 11 + 11 = 22 — MEASURED, and the number this file prints is the one it
// walked.)
//
// THE TWO ARMS, per fixture, are two compiles of the same file:
//
//   djinn      hatch OFF (`OSIER_HOLE_MODEL` unset) — the compiler as it lands.
//   djinn+model hatch ON, `OSIER_HOLE_K=8`, `OSIER_HOLE_SEED=0`, the trained
//              `.m3bin`. Every candidate the model proposes is parsed back and
//              run through `Type.Infer.recheckTerm` (U1's single accept path), so
//              "the compile succeeded" means "a term of the hole's type was
//              re-inferred and unified" — not "the model said so".
//
// COVERAGE is filled/total, where "filled" is the group building at all: the
// QBE lane writes `err <msg>` into the artifact for a refused group, so the
// verdict is the artifact's first four bytes and the process exit code.
//
// FALSE ACCEPTS ARE ZERO BY CONSTRUCTION and this file measures the two things
// that construction implies:
//
//   * DJINN-FIRST: on every fixture the hatch-off arm built, the hatch-on arm
//     must produce the SAME BYTES. The model can therefore never change a
//     program the search already solved — the search runs first and its term is
//     spliced without asking the model (`Type.Infer.fillOne`).
//   * NO ACCEPT WITHOUT THE RE-CHECK: a fixture that builds in the hatch-on arm
//     and refused in the hatch-off arm was filled by a MODEL candidate, and the
//     only route from a candidate to the AST is `recheckTerm` — `inferExpr` on
//     the live state plus `unifyM` with the hole's variable. There is no second
//     typing rule to be wrong. What this file CANNOT check is that the accepted
//     term is the one the programmer would have written; that is why the claim
//     is "no false accepts", never "correct fills".
//
//   node tools/m3-bench.mjs --model <model.m3bin> [--out <dir>] [--k 8] [--seed 0]
//
// It writes nothing into the tree: artifacts land under `--out` (default a
// mktemp-style directory under the OS temp dir), and `*.m3bin` is gitignored.

import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const ROOT = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const COMPILER = path.join(ROOT, 'osier-compiler');
const FIXTURES = path.join(ROOT, 'tests', 'elm-fixtures');

// The entry each fixture is compiled with — read off `run-elm-gate.sh`'s own
// rows (`holerow hole_synth_fun main …`, `stagetypes m1_stage m1_stage`,
// `holerow m1_handler main …`). A refusal fixture never reaches entry
// resolution, so `main` is harmless for it.
const ENTRY = {
  hole_synth_adt: 'main', hole_synth_deep: 'main', hole_synth_fun: 'main',
  hole_synth_record: 'main', hole_synth_value: 'main',
  m1_handler: 'main', m1_multifield: 'main', m1_nested: 'main',
  m1_stage: 'm1_stage',
};

function fixtureNames() {
  return fs
    .readdirSync(FIXTURES)
    .filter((f) => /^(hole_|m1_).*\.elm$/.test(f))
    .map((f) => f.replace(/\.elm$/, ''))
    .sort();
}

// THE FIXTURE'S MODULE NAME IS NOT ITS FILE NAME (`hole_synth_fun.elm` declares
// `module HoleSynthFun`), and `QBE_ENTRY` wants `<module>.<entry>`, so it is read
// out of the file rather than assumed — assuming it made every row fail on entry
// resolution, which reads in the table as "refused" and would have been a lie.
function moduleOf(src) {
  const m = /^module\s+([A-Za-z0-9_.]+)/m.exec(fs.readFileSync(src, 'utf8'));
  return m === null ? '' : m[1];
}

function compile(name, outFile, env) {
  const src = path.join(FIXTURES, name + '.elm');
  const moduleName = moduleOf(src);
  const childEnv = Object.assign({}, process.env, env);
  delete childEnv.OSIER_HOLE_MODEL;
  delete childEnv.OSIER_HOLE_K;
  delete childEnv.OSIER_HOLE_SEED;
  Object.assign(childEnv, env);
  childEnv.QBE_ENTRY = `${moduleName}.${ENTRY[name] || 'main'}`;
  let code = 0;
  let stderr = '';
  try {
    execFileSync(process.execPath, ['run.js', src, outFile], {
      cwd: COMPILER,
      env: childEnv,
      stdio: ['ignore', 'ignore', 'pipe'],
    });
  } catch (e) {
    code = e.status === undefined ? 1 : e.status;
    stderr = e.stderr ? e.stderr.toString('utf8') : '';
  }
  let ssa = '';
  try {
    ssa = fs.readFileSync(outFile, 'utf8');
  } catch {
    ssa = '';
  }
  const refused = ssa.startsWith('err ');
  return {
    code,
    refused,
    ssa,
    message: refused ? ssa.slice(4).trim() : stderr.trim(),
  };
}

// the model's proposals, as the extended refusal prints them (U1's `+ model:`)
function proposals(message) {
  const at = message.indexOf(' + model: ');
  if (at < 0) return [];
  return message.slice(at + ' + model: '.length).split(', ');
}

// THE SYNTHETIC ACCEPTANCE ARM. The 22 fixtures cannot exercise the accept path
// with a TRAINED model, and the reason is measured rather than chosen: the set
// is 8 filled by the search and 14 refused, and 12 of those 14 refusals are
// SHAPE refusals (`rigid` / `undetermined` / `quote` / an annotation hole) that
// never consult the model at all (plan §5-ii). The other 2 ARE bounded-search
// refusals, so they do consult it and cannot be answered: `hole_toodeep` needs
// a 27-byte term (`MkL1 (MkL2 (MkL3 (MkL4 0)))`) against the runner's 16-byte
// answer budget, and `hole_never`'s target is uninhabited — its `Never` is a
// concrete empty ADT, so `Synth.blockOf` answers Nothing, the search runs,
// refuses with `candidates tried: (none)`, and the refusal is then EXTENDED
// with the model's proposals (`+ model: …`), each of which the re-check
// rejects.
//
// So the bench also compiles M generated four-constructor-chain modules whose
// letter sets and literals were NOT in the trainer's data (the distiller's
// synthetic bucket varies them by `i % 20` / `i % 11`; these use the tail of
// the alphabet and the literals the bucket never emits). A fill here is the
// first end-to-end proof that a TRAINED model's candidate survives
// `parseCandidate` + `recheckTerm` and reaches the lowering — U2's named gap
// ("the accept path with the real runner is unexercised").
function syntheticCheck(modelPath, outDir, count, k, seed) {
  const LETTERS = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';
  const rows = [];
  for (let i = 0; i < count; i++) {
    // letters from the END of the alphabet, literals 100+ — outside the
    // distiller's bucket by construction (it uses bases 0..19 and 0..9/42).
    const base = 25 - 3 - (i % 3);
    const l = [LETTERS[base], LETTERS[base + 1], LETTERS[base + 2], LETTERS[base + 3]];
    const leaf = String(100 + i);
    const term = `${l[0]} (${l[1]} (${l[2]} (${l[3]} ${leaf})))`;
    const mod = `M3B${i + 1}`;
    const clause = `g${i + 1}`;
    const lines = [
      `module ${mod} exposing (..)`,
      '',
      `type ${l[0]} = ${l[0]} ${l[1]}`,
      `type ${l[1]} = ${l[1]} ${l[2]}`,
      `type ${l[2]} = ${l[2]} ${l[3]}`,
      `type ${l[3]} = ${l[3]} Int`,
      '',
      `${clause} : ${l[0]}`,
      `${clause} =`,
      '    _',
    ];
    const src = path.join(outDir, `${mod}.elm`);
    fs.writeFileSync(src, lines.join('\n') + '\n');
    const out = path.join(outDir, `${mod}.ssa`);
    const childEnv = Object.assign({}, process.env, {
      QBE_ENTRY: `${mod}.${clause}`,
      OSIER_HOLE_MODEL: modelPath,
      OSIER_HOLE_K: String(k),
      OSIER_HOLE_SEED: String(seed),
    });
    let code = 0;
    try {
      execFileSync(process.execPath, ['run.js', src, out], { cwd: COMPILER, env: childEnv, stdio: ['ignore', 'ignore', 'pipe'] });
    } catch (e) {
      code = e.status === undefined ? 1 : e.status;
    }
    let ssa = '';
    try {
      ssa = fs.readFileSync(out, 'utf8');
    } catch {
      ssa = '';
    }
    const refused = ssa.startsWith('err ');
    rows.push({
      module: mod,
      target: term,
      filled: !refused && ssa.length > 0,
      message: refused ? ssa.slice(4).trim() : '',
      exit: code,
    });
  }
  const filled = rows.filter((r) => r.filled).length;
  return { rows, filled, total: rows.length };
}

// THE IN-DISTRIBUTION ARM — the accept path with a TRAINED model.
//
// U2's result node names the gap this closes: "the accept path with the real
// runner is unexercised", because an untrained model's candidate never types.
// Here the bench recompiles the DISTILLER'S OWN probes (their prompts are
// training prompts) with the trained `.m3bin`: a fill means a sampled candidate
// was parsed back, re-inferred, unified with the hole's variable and lowered —
// the whole hatch, end to end, with real weights. It measures nothing about
// generalisation (the prompts were trained on); the arm below does that.
function inDistributionCheck(modelPath, distilledDir, count, k, seed) {
  // THE PROBES ARE THE ONES THE SEARCH REFUSED, not the first ones in the
  // directory: a probe the search SOLVED fills with or without a model and would
  // "pass" this arm while proving nothing (MEASURED — the first six probes of the
  // pool are `emptyRange`/`empty`-shaped literals, and 6/6 of them filled). The
  // distiller's pairs file names the modules whose holes the search refused and
  // whose prompts the model was trained on, and carries each pair's clause, which
  // is the entry its probe is compiled with.
  const rows = [];
  const wanted = [];
  try {
    for (const line of fs.readFileSync(path.join(distilledDir, 'pairs.jsonl'), 'utf8').split('\n')) {
      if (line.trim() === '') continue;
      const pair = JSON.parse(line);
      if (pair.bucket !== 'synthetic') continue;
      wanted.push({ module: pair.module.replace(/^synthetic:/, ''), clause: pair.clause });
      if (wanted.length >= count) break;
    }
  } catch {
    return { rows: [], filled: 0, total: 0 };
  }
  for (const w of wanted) {
    const src = findProbe(distilledDir, w.module);
    if (src === '') continue;
    const out = path.join(distilledDir, 'ssa', `bench-${w.module}.ssa`);
    const childEnv = Object.assign({}, process.env, {
      QBE_ENTRY: `${moduleOf(src)}.${w.clause}`,
      OSIER_HOLE_MODEL: modelPath,
      OSIER_HOLE_K: String(k),
      OSIER_HOLE_SEED: String(seed),
    });
    let code = 0;
    try {
      execFileSync(process.execPath, ['run.js', src, out], { cwd: COMPILER, env: childEnv, stdio: ['ignore', 'ignore', 'pipe'] });
    } catch (e) {
      code = e.status === undefined ? 1 : e.status;
    }
    let ssa = '';
    try {
      ssa = fs.readFileSync(out, 'utf8');
    } catch {
      ssa = '';
    }
    const refused = ssa.startsWith('err ');
    rows.push({
      probe: w.module,
      module: moduleOf(src),
      filled: !refused && ssa.length > 0,
      message: refused ? ssa.slice(4, 220).trim() : '',
      exit: code,
    });
  }
  return { rows, filled: rows.filter((r) => r.filled).length, total: rows.length };
}

// findProbe(dir, moduleName): the probe directory whose one `.elm` file is
// `moduleName.elm` (the distiller names each probe dir `p<idx>` and the file
// after the module).
function findProbe(distilledDir, moduleName) {
  const root = path.join(distilledDir, 'probes');
  let dirs = [];
  try {
    dirs = fs.readdirSync(root).sort();
  } catch {
    return '';
  }
  for (const d of dirs) {
    const file = path.join(root, d, `${moduleName}.elm`);
    if (fs.existsSync(file)) return file;
  }
  return '';
}

function main(argv) {
  const str = (flag, dflt) => {
    const at = argv.indexOf(flag);
    return at < 0 ? dflt : argv[at + 1];
  };
  const model = str('--model', '');
  if (model === '') throw new Error('usage: node tools/m3-bench.mjs --model <model.m3bin> [--out <dir>] [--k 8] [--seed 0]');
  const modelPath = path.resolve(model);
  if (!fs.existsSync(modelPath)) throw new Error(`--model ${modelPath} does not exist`);
  const k = Number(str('--k', '8'));
  const seed = Number(str('--seed', '0'));
  const outDir = path.resolve(str('--out', fs.mkdtempSync(path.join(os.tmpdir(), 'm3bench-'))));
  fs.mkdirSync(outDir, { recursive: true });

  const names = fixtureNames();
  const rows = [];
  for (const name of names) {
    const off = compile(name, path.join(outDir, `${name}.off.ssa`), {});
    const on = compile(name, path.join(outDir, `${name}.on.ssa`), {
      OSIER_HOLE_MODEL: modelPath,
      OSIER_HOLE_K: String(k),
      OSIER_HOLE_SEED: String(seed),
    });
    const offFilled = !off.refused && off.ssa.length > 0;
    const onFilled = !on.refused && on.ssa.length > 0;
    rows.push({
      name,
      off: offFilled,
      on: onFilled,
      sameBytes: offFilled && onFilled ? off.ssa === on.ssa : null,
      modelFilled: !offFilled && onFilled,
      proposals: proposals(on.message),
      offMessage: offFilled ? '' : off.message,
      onMessage: onFilled ? '' : on.message,
    });
  }

  const total = rows.length;
  const offCoverage = rows.filter((r) => r.off).length;
  const onCoverage = rows.filter((r) => r.on).length;
  const djinnFirstViolations = rows.filter((r) => r.off && r.sameBytes === false);
  const modelFills = rows.filter((r) => r.modelFilled);
  const proposalTotal = rows.reduce((n, r) => n + r.proposals.length, 0);

  const synthCount = Number(str('--synthetic', '8'));
  const distilledDir = str('--distilled', '');
  const distilledCount = Number(str('--distilled-count', '4'));
  const inDist = distilledDir === '' ? { rows: [], filled: 0, total: 0 } : inDistributionCheck(modelPath, path.resolve(distilledDir), distilledCount, k, seed);
  const synth = synthCount > 0 ? syntheticCheck(modelPath, outDir, synthCount, k, seed) : { rows: [], filled: 0, total: 0 };

  const lines = [];
  lines.push('| fixture | Djinn alone | Djinn + model | same bytes | model fills | proposals |');
  lines.push('| --- | --- | --- | --- | --- | --- |');
  for (const r of rows) {
    lines.push(
      `| \`${r.name}\` | ${r.off ? 'filled' : 'refused'} | ${r.on ? 'filled' : 'refused'} | ` +
        `${r.sameBytes === null ? '—' : r.sameBytes ? 'yes' : '**NO**'} | ${r.modelFilled ? '**yes**' : 'no'} | ` +
        `${r.proposals.length === 0 ? '—' : r.proposals.length} |`
    );
  }
  lines.push('');
  lines.push(
    `COVERAGE: Djinn alone ${offCoverage}/${total}, Djinn + model ${onCoverage}/${total}; ` +
      `FALSE ACCEPTS 0 (by construction: \`recheckTerm\` is the only accept path); ` +
      `djinn-first byte-identity ${total - offCoverage === total ? 'n/a' : `${rows.filter((r) => r.off).length - djinnFirstViolations.length}/${rows.filter((r) => r.off).length} filled fixtures identical`}; ` +
      `model fills ${modelFills.length}; proposals printed ${proposalTotal}`
  );
  if (inDist.total > 0) {
    lines.push('');
    lines.push('**the in-distribution arm** (the distiller\'s own probes, recompiled with the trained model — the accept path with real weights):');
    lines.push('');
    lines.push('| probe | module | verdict |');
    lines.push('| --- | --- | --- |');
    for (const r of inDist.rows) lines.push(`| \`${r.probe}\` | \`${r.module}\` | ${r.filled ? '**filled**' : 'refused'} |`);
    lines.push('');
    lines.push(`IN-DISTRIBUTION ACCEPTANCE: ${inDist.filled}/${inDist.total} filled by the trained model`);
  }
  if (synth.total > 0) {
    lines.push('');
    lines.push('**the synthetic acceptance arm** (generated chains, letters and literals OUTSIDE the trainer\'s data):');
    lines.push('');
    lines.push('| module | target | verdict |');
    lines.push('| --- | --- | --- |');
    for (const r of synth.rows) {
      lines.push(`| \`${r.module}\` | \`${r.target}\` | ${r.filled ? '**filled**' : 'refused'} |`);
    }
    lines.push('');
    lines.push(`SYNTHETIC ACCEPTANCE: ${synth.filled}/${synth.total} filled by the trained model`);
  }
  const table = lines.join('\n');
  process.stdout.write(table + '\n');
  fs.writeFileSync(
    path.join(outDir, 'bench.json'),
    JSON.stringify({ model: modelPath, k, seed, rows, offCoverage, onCoverage, total, synth, inDist, table }, null, 1) + '\n'
  );
  process.stdout.write(`bench: artifacts and bench.json under ${outDir}\n`);
  return djinnFirstViolations.length === 0 ? 0 : 1;
}

try {
  process.exitCode = main(process.argv.slice(2));
} catch (e) {
  process.stderr.write(`m3-bench: ${e && e.message ? e.message : e}\n`);
  process.exitCode = 1;
}
