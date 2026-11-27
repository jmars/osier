// tools/m3-distill.mjs — THE M3 HOLE MODEL'S DATA (unit U3, step 1).
//
// What it produces: a JSONL file of `{ prompt, term, key }` training pairs, the
// sha256 of that file (the DATA HASH the trainer records in the .m3bin header,
// and the reason two trainers over one data file agree), and a report of the
// counts at every stage the pairs survive or die at.
//
// WHERE THE TWO HALVES COME FROM, and why it is done this way.
//
//   * THE PROMPT is the COMPILER'S OWN BYTES — `Type.HoleModel.prompt`'s
//     output, rendered by `Type.Infer.fillOne` and handed to the model runner as
//     part of the request. There is no reimplementation of `renderType`/
//     `Rep.pretty` in this file on purpose: a second renderer is a second
//     statement of the same fact and it can drift. The channel is
//     `M3_STUB_REQUESTS` (tools/m3-stub.mjs), the one place a tool can read what
//     the checker wrote, and it costs nothing extra because the two-phase
//     driver already collects the requests.
//   * THE TERM is the POOL'S OWN CODE: the body of the function the annotation
//     belongs to. This is the distillation teacher. It is NOT the bounded
//     search's answer: `Type.Infer.fillOne` keeps a synthesized term in the
//     rewrite table and nothing prints it, so the search's terms are not
//     observable from `tools/` — and this unit may not move `src/` or `run.js`.
//     The consequence is stated in docs/staging.md §M3: a pair is a pair only if
//     the compiler's OWN re-check accepts it, which the validation pass below
//     measures, and which is the same `recheckTerm` a model candidate goes
//     through.
//
// HOW A PAIR IS MADE, and why each stage is a MEASUREMENT:
//
//   1. HARVEST — scan the pool (MEASURED 153,554 Elm lines: src 131,740 +
//      tests/elm-fixtures 11,059 + .elm-cache 7,938 + examples 2,817) for
//      top-level `name : Type` annotations whose definition has ONE clause, and
//      take the body as the term. Candidates with a type VARIABLE in the
//      annotation are dropped here: a hole at a skolem is `Synth.RigidTarget`
//      and the search (and therefore the request) never happens.
//   2. PROBE — each candidate becomes a one-function module whose body is `_`,
//      in a LAYOUT THIS FILE FIXES, so the hole's (row, col, clause) — and
//      therefore the request KEY — is known before the compiler runs:
//      `key = "<row>:5@<name>"`.
//   3. DUMP (`--dump`) — compile every probe with the hatch ON and an EMPTY
//      answer. Every hole the bounded search REFUSES records a request, the
//      stub writes them all out, and this file joins them back to their probes
//      by key. That is where the prompts come from.
//      A probe whose hole the search SOLVED produces no request and is dropped
//      here — and that is not a loss to hide: the model is only ever consulted
//      on this exact refusal, so the pairs it can be judged on are precisely
//      the ones this stage keeps.
//   4. VALIDATE (`--validate`) — compile the same probes again with each probe's
//      own body supplied as the model's candidate. The re-check either accepts
//      it (the group builds, or fails LATER for an unrelated reason) or refuses
//      it (the refusal text names the candidate) — so every kept pair has been
//      through `Type.Infer.recheckTerm`, the same accept path a sampled
//      candidate takes. Nothing here is trusted because it came from the pool.
//
// THE TWO PASSES ARE TWO RUNS OF `run.js --batch` (one process per chunk, not
// one per probe: a single compile costs ~5.9 s, almost all of it the fixed
// startup + runtime.mid parse, so per-probe invocation is what makes this
// affordable at all).
//
//   node tools/m3-distill.mjs --out /tmp/m3-distill [--limit N] [--chunk N]
//
// Outputs, under `--out`:
//   probes/M3P<n>.elm        the probe modules (regenerable, never committed)
//   dump.jsonl               one request per line, as the compiler rendered it
//   pairs.jsonl              the kept pairs: {prompt, term, key, ...}
//   report.json              every count this file prints, plus the data hash
//
// NO GATE ROW DEPENDS ON THIS FILE (handoff-m3-plan R-i). It writes into a temp
// dir; nothing here is committed, and `*.m3bin`/`*.jsonl` are artifacts of a
// run rather than of the tree.

import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const ROOT = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const COMPILER = path.join(ROOT, 'osier-compiler');
const STUB = './m3-stub.mjs'; // relative to the repo root, as run.js wants it

// THE POOL (handoff-m3-plan §3 U3; the line counts are MEASURED on main d026d5f).
const POOL = [
  { dir: 'osier-compiler/src', bucket: 'src' },
  { dir: 'osier-compiler/selfhost', bucket: 'selfhost' },
  { dir: 'tests/elm-fixtures', bucket: 'fixtures' },
  { dir: 'examples', bucket: 'examples' },
  { dir: 'osier-compiler/.elm-cache', bucket: 'elm-cache' },
];

// THE HELD-OUT SET is excluded from the pool: these are the fixtures
// `tools/m3-bench.mjs` measures on, and a model that trained on its own
// benchmark would measure memorisation.
const HELD_OUT = [
  'hole_never', 'hole_quote', 'hole_rigid', 'hole_synth_adt', 'hole_synth_deep',
  'hole_synth_fun', 'hole_synth_record', 'hole_synth_value', 'hole_toodeep',
  'hole_unchecked', 'hole_undetermined',
  'm1_conflicting', 'm1_extra_field', 'm1_handler', 'm1_multifield', 'm1_nested',
  'm1_nonrow', 'm1_rigid', 'm1_stage', 'm1_twohole', 'm1_unchecked', 'm1_undetermined',
];

// M2's generated module, as text: the router's boilerplate (the `--stage` hook's
// output, pinned by the `router_emit_text` row). It is not a `.elm` file in the
// tree, so it is added by path and tagged, and its pairs are counted in their
// own bucket — boilerplate is what the model would be most useful for and this
// unit measures how little of it a 16-byte answer can carry.
const BOILERPLATE = 'tests/elm-fixtures/expected/router_emit.module.txt';

const MAX_TERM_BYTES = 16; // the runner's MAX_TOKENS: a longer term cannot be emitted

// ---------------------------------------------------------------------------
// harvest: top-level annotations with a one-clause definition
// ---------------------------------------------------------------------------

function walk(dir, out) {
  let entries;
  try {
    entries = fs.readdirSync(dir, { withFileTypes: true });
  } catch {
    return out;
  }
  entries.sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0));
  for (const e of entries) {
    const p = path.join(dir, e.name);
    if (e.isDirectory()) walk(p, out);
    else if (e.isFile() && e.name.endsWith('.elm')) out.push(p);
  }
  return out;
}

const isBlank = (line) => /^[ \t]*$/.test(line);
const indentOf = (line) => {
  let n = 0;
  while (n < line.length && (line[n] === ' ' || line[n] === '\t')) n++;
  return n;
};

// parseDecls(text): the file's annotations and definitions, textually. Elm's own
// parser is not available to a node tool, and the compiler re-checks every pair
// it is given, so a textual read plus the validation pass is enough — a body this
// reads wrongly simply fails the re-check and is dropped.
function parseDecls(text) {
  const lines = text.split('\n');
  const annotations = new Map();
  const defs = new Map();
  const moduleName = (/^module\s+([A-Za-z0-9_.]+)/m.exec(text) || [])[1] || '';
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    if (indentOf(line) !== 0 || line === '') continue;
    const ann = /^([a-z][A-Za-z0-9_']*)[ \t]*:[ \t]*([\s\S]*)$/.exec(line);
    if (ann) {
      let typeText = ann[2].trim();
      let j = i + 1;
      while (j < lines.length && !isBlank(lines[j]) && indentOf(lines[j]) > 0) {
        typeText += ' ' + lines[j].trim();
        j++;
      }
      if (!annotations.has(ann[1])) annotations.set(ann[1], typeText.replace(/[ \t]+/g, ' '));
      continue;
    }
    const def = /^([a-z][A-Za-z0-9_']*)([ \t][^=]*)?=/.exec(line);
    if (!def) continue;
    const name = def[1];
    const lhs = (def[2] || '').trim();
    const eq = line.indexOf('=', 1);
    let body = line.slice(eq + 1).trim();
    let j = i + 1;
    while (j < lines.length && indentOf(lines[j]) > 0) {
      body += ' ' + lines[j].trim();
      j++;
    }
    body = body.replace(/\s+/g, ' ').trim();
    if (!defs.has(name)) defs.set(name, []);
    defs.get(name).push({ lhs, body, startLine: i, endLine: j - 1 });
  }
  return { moduleName, annotations, defs };
}

// hasTypeVariable(typeText): a lowercase-initial token that is neither a
// qualified name's tail (`Module.thing`) nor a record field label (`x :`) is an
// Elm TYPE VARIABLE — and a hole at a rigid target is refused by SHAPE
// (`Synth.blockOf`), before any search and therefore before any request.
function hasTypeVariable(typeText) {
  const words = typeText.split(/[^A-Za-z0-9_'.]+/);
  for (let i = 0; i < words.length; i++) {
    const w = words[i];
    if (!/^[a-z]/.test(w)) continue;
    const before = i > 0 ? words[i - 1] : '';
    if (before.endsWith('.')) continue;
    const after = typeText.slice(typeText.indexOf(w) + w.length).trimStart();
    if (after.startsWith(':')) continue; // a record field label
    return true;
  }
  return false;
}

// SELF-CONTAINED: the group a probe is compiled in is ONE file plus the
// compiler's own CORPUS (Prelude, Runtime and the eight core libs — run.js:44),
// so a module that imports anything else cannot be compiled on its own and its
// pairs are not harvestable this way. MEASURED over the pool: 320 of 450 modules
// qualify, 280 of them under tests/elm-fixtures.
const CORPUS_MODULES = new Set([
  'Dict', 'Set', 'Maybe', 'Result', 'Tuple', 'JsArray', 'Array', 'Str',
  'Basics', 'Prelude', 'Runtime', 'List', 'String', 'Char', 'Debug',
]);

function selfContained(text) {
  for (const m of text.matchAll(/^import\s+([A-Za-z0-9_.]+)/gm)) {
    if (!CORPUS_MODULES.has(m[1].split('.')[0])) return false;
  }
  return true;
}

function harvest(files) {
  const candidates = [];
  const dropped = {
    notSelfContained: 0, multiClause: 0, noDefinition: 0, typeVariable: 0, longTerm: 0, emptyTerm: 0, holeBody: 0,
  };
  for (const { file, bucket } of files) {
    let text;
    try {
      text = fs.readFileSync(file, 'utf8');
    } catch {
      continue;
    }
    if (bucket !== 'boilerplate' && !selfContained(text)) {
      dropped.notSelfContained++;
      continue;
    }
    const { moduleName, annotations, defs } = parseDecls(text);
    if (moduleName === '') continue;
    const lines = text.split('\n');
    for (const [name, typeText] of annotations) {
      const bodies = defs.get(name);
      if (!bodies || bodies.length === 0) {
        dropped.noDefinition++;
        continue;
      }
      if (bodies.length > 1) {
        dropped.multiClause++;
        continue;
      }
      if (typeText === '' || hasTypeVariable(typeText)) {
        dropped.typeVariable++;
        continue;
      }
      const { lhs, body, startLine, endLine } = bodies[0];
      if (body === '') {
        dropped.emptyTerm++;
        continue;
      }
      // A BODY THAT IS ITSELF A HOLE IS NOT A TERM: `pick = _` (m3_refuse.elm,
      // the quote fixtures) would otherwise distil the answer `_`, which parses
      // back to a hole and teaches the model to spell the thing it must replace.
      if (/(^|[^A-Za-z0-9_'])_([^A-Za-z0-9_']|$)/.test(body)) {
        dropped.holeBody++;
        continue;
      }
      if (Buffer.byteLength(body, 'utf8') > MAX_TERM_BYTES) {
        dropped.longTerm++;
        continue;
      }
      candidates.push({
        name,
        moduleName,
        params: lhs,
        typeText,
        term: body,
        bucket,
        file: path.relative(ROOT, file),
        line: startLine + 1,
        startLine,
        endLine,
        lines,
      });
    }
  }
  return { candidates, dropped };
}

// ---------------------------------------------------------------------------
// the synthetic bucket: the shape the search REFUSES, generated
// ---------------------------------------------------------------------------

// WHY THIS EXISTS, measured: the pool's own short functions are almost all
// LITERALS (`valSizeBytes : Int = 8`, `tagNil : Int = 0`), and the search's atom
// defaults solve those at depth 0 — so a probe built from them yields no request
// at all (MEASURED: 1 request in 279 pool probes, and it is `emptySubst`'s
// `Dict.empty`, whose prompt is 2,528 bytes of in-scope list). The hole shape the
// model is actually FOR — a constructor chain deeper than `Synth.depthLimit`
// (D=3), i.e. `hole_toodeep`'s shape — does not occur in the pool at all.
//
// So the distiller GENERATES it: a four-constructor chain with single-letter
// constructors (so the term fits the runner's 16-byte answer budget) and a leaf
// literal, varied by letter set and literal. Every prompt is still the
// compiler's own (`Type.HoleModel.prompt` through the request dump) and every
// term is still validated by the compiler's own re-check, so a synthetic pair is
// as trustworthy as a natural one — it is only the SHAPE that is generated, and
// the pairs say so in their `bucket`.
function syntheticCandidates(n) {
  const LETTERS = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';
  const out = [];
  for (let i = 0; i < n; i++) {
    const base = i % 20;
    const l = [LETTERS[base], LETTERS[base + 1], LETTERS[base + 2], LETTERS[base + 3]];
    const leaf = i % 11 === 10 ? '42' : String(i % 10);
    const term = `${l[0]} (${l[1]} (${l[2]} (${l[3]} ${leaf})))`;
    if (Buffer.byteLength(term, 'utf8') > MAX_TERM_BYTES) continue;
    const mod = `M3S${i + 1}`;
    const clause = `f${i + 1}`;
    const helper = `h${i + 1}`;
    const lines = [
      `module ${mod} exposing (..)`,
      '',
      `type ${l[0]} = ${l[0]} ${l[1]}`,
      `type ${l[1]} = ${l[1]} ${l[2]}`,
      `type ${l[2]} = ${l[2]} ${l[3]}`,
      `type ${l[3]} = ${l[3]} Int`,
      '',
      `${helper} : Int`,
      `${helper} =`,
      '    3',
      '',
      `${clause} : ${l[0]}`,
      `${clause} =`,
      '    _',
    ];
    out.push({
      name: clause,
      moduleName: mod,
      params: '',
      typeText: l[0],
      term,
      bucket: 'synthetic',
      file: `synthetic:${mod}`,
      line: lines.indexOf(`${clause} =`) + 1,
      startLine: lines.indexOf(`${clause} =`),
      endLine: lines.indexOf(`${clause} =`) + 1,
      lines,
    });
  }
  return out;
}

// ---------------------------------------------------------------------------
// probes: the module itself, with ONE body replaced by a hole
// ---------------------------------------------------------------------------

// A PROBE IS THE WHOLE MODULE with one clause's body replaced by `_`, and every
// word of that is deliberate:
//
//   * the MODULE NAME is the original's, because `Rep.pretty` qualifies a local
//     type with it — a probe renamed `M3P1` would render the hole's type as
//     `M3P1.File`, which is not a prompt this compiler ever produces;
//   * the OTHER DECLARATIONS stay, because the prompt's in-scope list is the
//     clause's real scope (`Type.Infer.holeValues`): the params AND the unit's
//     top-levels, and because the body under test must resolve the helpers it
//     calls, or the re-check refuses it for the wrong reason;
//   * the hole lands on the line after the `=`, at column 5, so the request key
//     (`"<row>:5@<clause>"`) is known before the compiler runs and the two
//     passes can be joined without a second channel.
function probeText(candidate) {
  const { lines, name, params, startLine, endLine, moduleName } = candidate;
  const replaced = [`${name}${params === '' ? '' : ' ' + params} =`, '    _'];
  const text = lines.slice(0, startLine).concat(replaced, lines.slice(endLine + 1)).join('\n');
  return { moduleName, row: startLine + 2, text };
}

// ---------------------------------------------------------------------------
// the two compile passes
// ---------------------------------------------------------------------------

function runBatch(chunkDir, probeList, env, tag) {
  const manifest = path.join(chunkDir, `manifest-${tag}.json`);
  fs.writeFileSync(
    manifest,
    JSON.stringify({
      groups: probeList.map((p) => ({ sources: [p.path], output: p.ssa, entry: `${p.mod}.${p.clause}` })),
    })
  );
  // The caller's env is inherited, then OVERLAID — the two stub hooks are the
  // only M3 variables this tool sets, and the hatch's model is always the stub
  // (the runner would want a `.m3bin`, and the distiller has no model to give it).
  const childEnv = Object.assign({}, process.env, env, {
    OSIER_HOLE_MODEL: path.join(ROOT, 'tools', 'm3-stub.mjs'),
  });
  execFileSync(process.execPath, ['run.js', '--batch', manifest], {
    cwd: COMPILER,
    env: childEnv,
    stdio: ['ignore', 'ignore', 'pipe'],
  });
  return probeList;
}

function ssaOf(file) {
  try {
    return fs.readFileSync(file, 'utf8');
  } catch {
    return 'err (no artifact)';
  }
}

// A group's verdict, from its artifact: the QBE lane writes `err <msg>` for a
// refused group. The hole's own refusal is the one that NAMES THE CANDIDATES
// (`+ model: …`), because `Type.Infer.tryModelCandidates` lists every proposal
// it rejected — so "the re-check refused the pair" and "something else went
// wrong later" are distinguishable without a second channel.
function verdict(ssa) {
  if (!ssa.startsWith('err ')) return { kind: 'built', msg: '' };
  const msg = ssa.slice(4).trim();
  if (/cannot synthesize a term of type/.test(msg) && /\+ model:/.test(msg)) {
    return { kind: 'recheck-refused', msg };
  }
  if (/cannot synthesize a term/.test(msg)) return { kind: 'search-refused', msg };
  return { kind: 'later-error', msg };
}

// ---------------------------------------------------------------------------
// main
// ---------------------------------------------------------------------------

function bytes(text) {
  return Buffer.byteLength(text, 'utf8');
}

function main(argv) {
  const arg = (flag, dflt) => {
    const at = argv.indexOf(flag);
    if (at < 0) return dflt;
    const v = argv[at + 1];
    if (v === undefined || !/^[0-9]+$/.test(v)) throw new Error(`${flag} wants a non-negative integer`);
    return parseInt(v, 10);
  };
  const outAt = argv.indexOf('--out');
  if (outAt < 0 || argv[outAt + 1] === undefined) {
    throw new Error('usage: node tools/m3-distill.mjs --out <dir> [--limit N] [--chunk N]');
  }
  const outDir = path.resolve(argv[outAt + 1]);
  const limit = arg('--limit', 0);
  const chunkSize = Math.max(1, arg('--chunk', 24));
  const synthetic = arg('--synthetic', 0);
  const poolOn = !argv.includes('--no-pool');
  fs.mkdirSync(path.join(outDir, 'probes'), { recursive: true });
  fs.mkdirSync(path.join(outDir, 'ssa'), { recursive: true });

  // 1. HARVEST
  const files = [];
  for (const { dir, bucket } of POOL) {
    const abs = path.join(ROOT, dir);
    for (const f of walk(abs, [])) {
      const base = path.basename(f, '.elm');
      if (bucket === 'fixtures' && HELD_OUT.includes(base)) continue;
      files.push({ file: f, bucket });
    }
  }
  files.push({ file: path.join(ROOT, BOILERPLATE), bucket: 'boilerplate' });
  const harvested = poolOn ? harvest(files) : { candidates: [], dropped: {} };
  const { candidates, dropped } = harvested;
  const natural = limit > 0 ? candidates.slice(0, limit) : candidates;
  const chosen = natural.concat(syntheticCandidates(synthetic));
  process.stdout.write(
    `distill: pool ${files.length} modules, candidates ${candidates.length}` +
      ` (dropped: ${JSON.stringify(dropped)}), probing ${natural.length} natural + ` +
      `${chosen.length - natural.length} synthetic = ${chosen.length}\n`
  );

  // 2. PROBE
  const probes = chosen.map((candidate, i) => {
    const idx = i + 1;
    const p = probeText(candidate);
    const dir = path.join(outDir, 'probes', `p${idx}`);
    fs.mkdirSync(dir, { recursive: true });
    const file = path.join(dir, `${p.moduleName}.elm`);
    fs.writeFileSync(file, p.text);
    return {
      idx,
      mod: p.moduleName,
      row: p.row,
      col: 5,
      clause: candidate.name,
      key: `${p.row}:5@${candidate.name}`,
      path: file,
      ssa: path.join(outDir, 'ssa', `p${idx}.ssa`),
      candidate,
    };
  });

  // 3. DUMP — the compiler's prompts
  const dumpFile = path.join(outDir, 'dump.jsonl');
  fs.writeFileSync(dumpFile, '');
  const byKey = new Map();
  for (const p of probes) {
    if (byKey.has(p.key)) byKey.get(p.key).collided = true;
    else byKey.set(p.key, p);
  }
  const prompts = new Map();
  const dumpCounts = { built: 0, searchRefused: 0, laterError: 0, noArtifact: 0 };
  for (let start = 0; start < probes.length; start += chunkSize) {
    const chunk = probes.slice(start, start + chunkSize);
    const requestsFile = path.join(outDir, `requests-${start}.json`);
    runBatch(outDir, chunk, { M3_STUB_REQUESTS: requestsFile }, 'dump');
    if (fs.existsSync(requestsFile)) {
      const dump = JSON.parse(fs.readFileSync(requestsFile, 'utf8'));
      for (const request of dump.requests || []) {
        prompts.set(request.key, request.prompt);
        const p = byKey.get(request.key);
        fs.appendFileSync(
          dumpFile,
          JSON.stringify({
            key: request.key,
            clause: request.clause,
            row: request.row,
            col: request.col,
            prompt: request.prompt,
            probe: p ? p.mod : null,
            module: p ? p.candidate.file : null,
            bucket: p ? p.candidate.bucket : null,
          }) + '\n'
        );
      }
    }
    for (const p of chunk) {
      const ssa = ssaOf(p.ssa);
      if (ssa === 'err (no artifact)') dumpCounts.noArtifact++;
      else dumpCounts[verdict(ssa).kind === 'built' ? 'built' : verdict(ssa).kind === 'search-refused' ? 'searchRefused' : 'laterError']++;
    }
  }
  process.stdout.write(
    `distill: dump pass — ${prompts.size} prompts (probe verdicts ${JSON.stringify(dumpCounts)})\n`
  );

  // 4. VALIDATE — the compiler's own re-check on the pool's own body
  const table = {};
  for (const [key, prompt] of prompts) {
    const p = byKey.get(key);
    if (!p || p.collided) continue;
    table[key] = [p.candidate.term];
  }
  const tableFile = path.join(outDir, 'candidates.json');
  fs.writeFileSync(tableFile, JSON.stringify(table, null, 1) + '\n');
  const validate = { built: 0, recheckRefused: 0, laterError: 0, missing: 0 };
  for (let start = 0; start < probes.length; start += chunkSize) {
    const chunk = probes.slice(start, start + chunkSize).filter((p) => table[p.key] !== undefined);
    if (chunk.length === 0) continue;
    for (const p of chunk) try { fs.unlinkSync(p.ssa); } catch { /* fresh verdict or none */ }
    runBatch(outDir, chunk, { M3_STUB_CANDIDATES: tableFile }, 'validate');
    for (const p of chunk) {
      const ssa = ssaOf(p.ssa);
      if (ssa === 'err (no artifact)') {
        validate.missing++;
        continue;
      }
      const v = verdict(ssa);
      if (v.kind === 'built' || v.kind === 'later-error') validate.built++;
      else validate.recheckRefused++;
    }
  }
  process.stdout.write(`distill: validate pass — ${JSON.stringify(validate)}\n`);

  // 5. THE PAIRS
  const pairs = [];
  for (const [key, prompt] of prompts) {
    const p = byKey.get(key);
    if (!p || p.collided) continue;
    const ssa = ssaOf(p.ssa);
    const v = verdict(ssa);
    if (!(v.kind === 'built' || v.kind === 'later-error')) continue;
    pairs.push({
      key,
      prompt,
      term: p.candidate.term,
      clause: p.candidate.name,
      type: p.candidate.typeText,
      params: p.candidate.params,
      bucket: p.candidate.bucket,
      module: p.candidate.file,
      line: p.candidate.line,
      promptBytes: bytes(prompt),
      termBytes: bytes(p.candidate.term),
    });
  }
  pairs.sort((a, b) => (a.key < b.key ? -1 : a.key > b.key ? 1 : 0));
  const pairsFile = path.join(outDir, 'pairs.jsonl');
  fs.writeFileSync(pairsFile, pairs.map((p) => JSON.stringify(p)).join('\n') + (pairs.length ? '\n' : ''));
  const dataHash = crypto.createHash('sha256').update(fs.readFileSync(pairsFile)).digest('hex');

  const byBucket = {};
  for (const p of pairs) byBucket[p.bucket] = (byBucket[p.bucket] || 0) + 1;
  const promptLens = pairs.map((p) => p.promptBytes).sort((a, b) => a - b);
  const report = {
    poolModules: files.length,
    candidates: candidates.length,
    dropped,
    probed: probes.length,
    prompts: prompts.size,
    dumpCounts,
    validate,
    pairs: pairs.length,
    pairsByBucket: byBucket,
    promptBytes: {
      min: promptLens[0] === undefined ? 0 : promptLens[0],
      median: promptLens.length ? promptLens[Math.floor(promptLens.length / 2)] : 0,
      max: promptLens.length ? promptLens[promptLens.length - 1] : 0,
    },
    dataHash,
    pairsFile,
  };
  fs.writeFileSync(path.join(outDir, 'report.json'), JSON.stringify(report, null, 1) + '\n');
  process.stdout.write(
    `distill: ${pairs.length} pairs by bucket ${JSON.stringify(byBucket)}; ` +
      `prompt bytes min/median/max ${report.promptBytes.min}/${report.promptBytes.median}/${report.promptBytes.max}; ` +
      `dataHash ${dataHash}\n`
  );
  return 0;
}

try {
  process.exitCode = main(process.argv.slice(2));
} catch (e) {
  process.stderr.write(`m3-distill: ${e && e.message ? e.message : e}\n`);
  process.exitCode = 1;
}
