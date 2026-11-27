// tools/m3-runner.mjs — THE M3 HOLE MODEL'S REAL RUNNER (unit U2).
//
// An ESM module, imported IN-PROCESS by osier-compiler/run.js behind the SAME
// `answer(requests, opts)` interface U1's stub answers (there is no subprocess
// and no network — plan §2 D-RUNNER). The driver's phase 1 has collected the
// requests a refused hole recorded; this answers them with the candidates a
// model SAMPLES.
//
// WHAT CHANGED FROM U1. `tools/m3-stub.mjs` is a fixed table: it proved the
// plumbing (two-phase driver, parse-back, re-check) without any model. This
// file is the model — a `.m3bin` weight file, an int8 forward pass, and top-k
// sampling from a SEEDED PRNG. `run.js` picks between them by the model path's
// extension (`.m3bin` = this runner, anything else = the stub), so every U1 row
// keeps pointing at the stub and keeps passing unchanged.
//
// ZERO DEPENDENCIES, PURE NODE, and that is a MEASURED constraint rather than a
// preference: the sandbox has node v26.13.1 and no numpy, no torch, no GPU, and
// the compile is offline, so GGUF/llama.cpp and ONNX are not runnable here
// (handoff-m3-plan §2 D-RUNNER). `node:fs` and `node:crypto` are built in.
//
// THE .m3bin FORMAT (the whole of it):
//
//   offset 0   8 bytes   the magic "M3BIN001"
//   offset 8   4 bytes   uint32 LE: the header's length in bytes
//   offset 12  N bytes   the header, UTF-8 JSON
//   12+N       M bytes   the weight blob: raw int8, row-major, one byte per
//                        parameter, read ONCE by `fs.readFileSync` and viewed
//                        as an `Int8Array` (no copy, no parse)
//
// The header names the architecture and every tensor's shape and offset, so the
// blob is interpretable without a second file:
//
//   { format, version, arch, vocab, dim, layers, heads, ctx, mlp, seed,
//     params, dataHash, tensors: [{ name, rows, cols, offset, scale }] }
//
// `dataHash` is the sha256 of the BLOB, and `readModel` verifies it: a truncated
// or swapped weight file is a loud refusal naming both hashes, never a model
// that quietly answers nonsense. The HEADER is not hashed — it is validated
// structurally instead (tensors contiguous and non-overlapping, their sizes
// summing to exactly the blob's length, `dim` divisible by `heads`), so a header
// can only re-interpret weights whose bytes are already pinned. `seed` records
// the seed `--init` used, so a weight file says where it came from (U3's trainer
// writes the same fields plus the training data's hash).
//
// THE ARCHITECTURE (`toy-transformer-1`): a decoder-only transformer with no
// biases and no learned norms — token embedding [vocab, dim], then per layer a
// pre-norm attention block (Wqkv [3·dim, dim], Wo [dim, dim]) and a pre-norm
// MLP (W1 [4·dim, dim], W2 [dim, 4·dim]), then a final projection
// [vocab, dim]. RMSNorm is parameterless, so the tensors above are the whole
// model: params = 2·vocab·dim + layers·12·dim². U3's trainer must match this
// forward exactly; that is why the shapes live in the header and not in this
// file's constants.
//
// INT8 IS THE COMPUTE, NOT A POSTSCRIPT. Every weight is an int8 and every
// activation row is quantized to int8 per row (symmetric, max-abs) before a
// matmul, so the inner loop is int8 × int8 → int32 and the dequantization
// happens ONCE per output row (`acc * rowScale * weightScale`). Accumulations
// are exact integers: the worst case is 127·127·cols and the widest `cols` here
// is 4·2048 = 8192, i.e. ~132M, far inside int32. Everything outside a matmul
// (RMSNorm, softmax, the residual adds) is IEEE double, in a fixed order.
//
// DETERMINISM IS THE POINT OF THE UNIT (plan R-d). There is no `Math.random`,
// no clock, no `Set`/`Map` iteration order, no locale-dependent formatting and
// no `Object.keys` order feeding the output: the sampler is `mulberry32`, seeded
// from `OSIER_HOLE_SEED` mixed with a hash of the request key, and every loop is
// an index loop over a typed array. The gate's `m3rdet` row compiles the same
// fixture twice with this runner and requires one sha256.
//
// THE SAMPLER'S ALPHABET IS PRINTABLE ASCII WITHOUT `,`, and both halves of that
// are deliberate:
//
//   * printable, because a candidate is SURFACE ELM SOURCE and `HoleModel.label`
//     (the string the extended refusal prints) is its whitespace collapsed to
//     one line — a raw byte outside ASCII would arrive as a mojibake or a
//     control character in a compiler diagnostic;
//   * without `,`, because the refusal lists proposals COMMA-SEPARATED
//     (`+ model: a, b, c`): a proposal able to emit `,` could forge a separator
//     and make the diagnostic lie about how many candidates were tried. The
//     gate's `m3k` row counts those separators, so this is also the property
//     that makes the count meaningful.
//
// The model is a byte-level one (vocab = 256), so the constraint is applied to
// the SAMPLED token set, not to the file format: `sampleToken` ranks only the
// allowed ids and takes the top `TOPK_TOKENS` of those.
//
// WHAT THIS FILE DOES NOT DO. It does not decide whether a candidate is any
// good: the checker parses it and re-checks it through the ordinary
// `inferExpr` + `unifyM` (`Type.Infer.recheckTerm`), so a sampled candidate can
// only be REFUSED (plan §5-i). It does not train anything (U3), and no gate row
// depends on a trained model (plan R-i): the gate's model is generated by
// `--init`, which is a DETERMINISTIC random-weight model, and the rows pin the
// loader, the sampler, the seed and determinism — never a fill.
//
//   node tools/m3-runner.mjs --init <out.m3bin> [--params N] [--seed S]
//   node tools/m3-runner.mjs --bench <model.m3bin> [--reps N]
//   node tools/m3-runner.mjs --info <model.m3bin>

import crypto from 'node:crypto';
import fs from 'node:fs';
import { pathToFileURL } from 'node:url';

const MAGIC = 'M3BIN001';
const ARCH = 'toy-transformer-1';
const VOCAB = 256;
const CTX = 64;
const MLP = 4;
const HEAD_DIM = 64;
const MAX_TOKENS = 16;
const TOPK_TOKENS = 8;
const MAX_LAYERS = 32;
const DIMS = [32, 48, 64, 96, 128, 192, 256, 384, 512, 768, 1024, 1536, 2048];

// THE SAMPLED TOKEN SET: printable ASCII minus `,` (see the header comment).
const ALPHABET = [];
for (let b = 0x20; b <= 0x7e; b++) if (b !== 0x2c) ALPHABET.push(b);

// ---------------------------------------------------------------------------
// the seeded PRNG (mulberry32) and the two hashes that feed it
// ---------------------------------------------------------------------------

// mulberry32: 32-bit state, one multiply-xorshift round per draw. Chosen
// because it is eight lines, has no table, and is identical on every platform
// (all operations are `Math.imul`/`>>>`, i.e. exact 32-bit integers).
function mulberry32(seed) {
  let a = seed >>> 0;
  return function next() {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

// mix32(a, b): fold two 32-bit words into one, so `--seed S` and a request key
// give each hole its own stream. Pure integer arithmetic.
function mix32(a, b) {
  let h = (a ^ 0x9e3779b9) >>> 0;
  h = Math.imul(h ^ (b >>> 0), 0x85ebca6b) >>> 0;
  h = (h ^ (h >>> 13)) >>> 0;
  h = Math.imul(h, 0xc2b2ae35) >>> 0;
  return (h ^ (h >>> 16)) >>> 0;
}

// fnv1a: a request key is a string, the PRNG wants a word.
function fnv1a(text) {
  let h = 0x811c9dc5;
  for (let i = 0; i < text.length; i++) {
    h ^= text.charCodeAt(i) & 0xff;
    h = Math.imul(h, 0x01000193) >>> 0;
  }
  return h >>> 0;
}

// ---------------------------------------------------------------------------
// the model file: writing it (--init) and reading it (the loader)
// ---------------------------------------------------------------------------

// pickDims(target): the (dim, layers) pair whose parameter count is CLOSEST to
// the requested budget, over a fixed candidate list and with a fixed tie-break
// (fewer layers, then the earlier dim). Deterministic by construction: the same
// `--params` always yields the same architecture, so the same `--seed` always
// yields the same bytes.
function pickDims(target) {
  let best = null;
  for (const d of DIMS) {
    const perLayer = 12 * d * d;
    const io = 2 * VOCAB * d;
    let layers = Math.round((target - io) / perLayer);
    if (layers < 1) layers = 1;
    if (layers > MAX_LAYERS) layers = MAX_LAYERS;
    const params = io + layers * perLayer;
    const diff = Math.abs(params - target);
    if (best === null || diff < best.diff || (diff === best.diff && layers < best.layers)) {
      best = { dim: d, layers, params, diff };
    }
  }
  return best;
}

function tensorSpec(dim, layers) {
  const spec = [['emb', VOCAB, dim]];
  for (let l = 0; l < layers; l++) {
    spec.push([`l${l}.wqkv`, 3 * dim, dim]);
    spec.push([`l${l}.wo`, dim, dim]);
    spec.push([`l${l}.w1`, MLP * dim, dim]);
    spec.push([`l${l}.w2`, dim, MLP * dim]);
  }
  spec.push(['out', VOCAB, dim]);
  return spec;
}

// initModel(paramsTarget, seed, outPath): write a DETERMINISTIC random-weight
// model. Each tensor gets its own `mulberry32(mix32(seed, tensorIndex))` stream
// and a uniform draw in [-127, 127], with the per-tensor scale
// `1 / (127 * sqrt(fanIn))` — so a weight is `U(-1, 1) / sqrt(fanIn)`, the
// standard initialization, expressed exactly as int8.
//
// WHY A RANDOM MODEL IS ENOUGH (plan R-i): a gate row may never depend on a
// trained artifact, and no trained artifact exists yet (U3 trains). What the
// gate CAN pin with random weights is everything this unit is: the file loads,
// the sha256 matches, the forward runs, the sampler is seeded, k is bounded and
// two runs are byte-identical. What it cannot pin is a FILL — an untrained
// model's candidate does not type — and the result node says so out loud.
export function initModel(paramsTarget, seed, outPath) {
  const dims = pickDims(paramsTarget);
  const dim = dims.dim;
  const layers = dims.layers;
  const heads = Math.max(1, Math.round(dim / HEAD_DIM));
  if (dim % heads !== 0) throw new Error(`m3-runner: dim ${dim} is not divisible by ${heads} heads`);

  const spec = tensorSpec(dim, layers);
  const tensors = [];
  let total = 0;
  for (const [name, rows, cols] of spec) {
    tensors.push({ name, rows, cols, offset: total, scale: 1 / (127 * Math.sqrt(cols)) });
    total += rows * cols;
  }

  const blob = new Int8Array(total);
  for (let ti = 0; ti < tensors.length; ti++) {
    const t = tensors[ti];
    const rng = mulberry32(mix32(seed, ti + 1));
    const n = t.rows * t.cols;
    for (let i = 0; i < n; i++) blob[t.offset + i] = Math.round((2 * rng() - 1) * 127);
  }
  const blobBytes = Buffer.from(blob.buffer, blob.byteOffset, blob.length);

  const header = {
    format: 'm3bin',
    version: 1,
    arch: ARCH,
    vocab: VOCAB,
    dim,
    layers,
    heads,
    ctx: CTX,
    mlp: MLP,
    seed,
    params: total,
    dataHash: crypto.createHash('sha256').update(blobBytes).digest('hex'),
    tensors,
  };
  const headerBytes = Buffer.from(JSON.stringify(header), 'utf8');
  const prefix = Buffer.alloc(12);
  prefix.write(MAGIC, 0, 'latin1');
  prefix.writeUInt32LE(headerBytes.length, 8);
  fs.writeFileSync(outPath, Buffer.concat([prefix, headerBytes, blobBytes]));
  return { path: outPath, header, bytes: 12 + headerBytes.length + total };
}

// readModel(file): the loader. ONE read, ONE sha256 over the blob, and an
// `Int8Array` VIEW of the file buffer — the weights are never copied, which is
// what keeps a 100 MB model's load a disk read rather than a 100 MB copy.
export function readModel(file) {
  const buf = fs.readFileSync(file);
  if (buf.length < 12) {
    throw new Error(`${file}: ${buf.length} bytes is too short for an .m3bin (12-byte prefix)`);
  }
  const magic = buf.toString('latin1', 0, 8);
  if (magic !== MAGIC) {
    throw new Error(`${file}: not an .m3bin (magic '${magic}', expected '${MAGIC}')`);
  }
  const headerLen = buf.readUInt32LE(8);
  const blobStart = 12 + headerLen;
  if (blobStart > buf.length) {
    throw new Error(`${file}: header length ${headerLen} runs past the end of the file (${buf.length} bytes)`);
  }
  let header;
  try {
    header = JSON.parse(buf.toString('utf8', 12, blobStart));
  } catch (e) {
    throw new Error(`${file}: header is not JSON (${e && e.message ? e.message : e})`);
  }
  if (header.format !== 'm3bin' || header.version !== 1) {
    throw new Error(`${file}: format '${header.format}' version ${header.version} is not m3bin v1`);
  }
  if (header.arch !== ARCH) {
    throw new Error(`${file}: arch '${header.arch}' is not '${ARCH}' (this runner implements one forward)`);
  }
  if (!(header.dim > 0) || !(header.layers > 0) || !(header.heads > 0) || header.dim % header.heads !== 0) {
    throw new Error(`${file}: bad dims (dim ${header.dim}, layers ${header.layers}, heads ${header.heads})`);
  }
  const blobBytes = buf.length - blobStart;
  const weights = new Int8Array(buf.buffer, buf.byteOffset + blobStart, blobBytes);
  const hash = crypto.createHash('sha256').update(buf.subarray(blobStart)).digest('hex');
  if (hash !== header.dataHash) {
    throw new Error(
      `${file}: the weight blob does not match the header's dataHash ` +
      `(header ${header.dataHash}, blob ${hash}) — the file is truncated or was swapped`
    );
  }
  const T = {};
  let end = 0;
  for (const t of header.tensors) {
    if (t.offset !== end) throw new Error(`${file}: tensor '${t.name}' is at ${t.offset}, expected ${end} (tensors must be contiguous)`);
    end = t.offset + t.rows * t.cols;
    T[t.name] = { rows: t.rows, cols: t.cols, offset: t.offset, scale: t.scale, weights };
  }
  if (end !== blobBytes) {
    throw new Error(`${file}: the tensors account for ${end} bytes, the blob holds ${blobBytes}`);
  }
  return { file, header, weights, T };
}

// ---------------------------------------------------------------------------
// the forward pass
// ---------------------------------------------------------------------------

// rmsnorm(dst, src, n): the parameterless norm this architecture uses. The
// epsilon keeps an all-zero row (a padding position, or a dead activation) from
// dividing by zero, which would put a NaN into the logits and make the sampler's
// ordering implementation-defined.
function rmsnorm(dst, src, n) {
  let sum = 0;
  for (let i = 0; i < n; i++) sum += src[i] * src[i];
  const rms = Math.sqrt(sum / n + 1e-6);
  for (let i = 0; i < n; i++) dst[i] = src[i] / rms;
}

// matmul(dst, t, x, qx, cols): THE INT8 GEMM. `x` is quantized to int8 per row
// into the caller's scratch (`qx`), then every output row accumulates
// int8 × int8 into an exact integer and dequantizes once.
function matmul(dst, t, x, qx, cols) {
  if (t.cols !== cols) {
    throw new Error(`m3-runner: tensor '${t.name}' wants ${t.cols} columns, the activation has ${cols}`);
  }
  let maxAbs = 0;
  for (let i = 0; i < cols; i++) {
    const a = Math.abs(x[i]);
    if (a > maxAbs) maxAbs = a;
  }
  const rowScale = maxAbs > 0 ? maxAbs / 127 : 1;
  const inv = 1 / rowScale;
  for (let i = 0; i < cols; i++) {
    let q = Math.round(x[i] * inv);
    if (q > 127) q = 127;
    else if (q < -127) q = -127;
    qx[i] = q;
  }
  const scale = rowScale * t.scale;
  const W = t.weights;
  for (let r = 0; r < t.rows; r++) {
    const base = t.offset + r * cols;
    let acc = 0;
    for (let c = 0; c < cols; c++) acc += W[base + c] * qx[c];
    dst[r] = acc * scale;
  }
}

// A SESSION holds one sequence's state: the KV cache (per layer, per position)
// and the scratch the layers reuse. Generation appends one position per token,
// so a candidate costs one forward pass per token — not a re-run of its prefix
// (plan R-e: this is what keeps a 100M-parameter model's cost linear in the
// number of tokens rather than quadratic).
function newSession(m) {
  const h = m.header;
  const D = h.dim;
  const L = h.layers;
  const C = h.ctx;
  return {
    m,
    pos: 0,
    k: new Float64Array(L * C * D),
    v: new Float64Array(L * C * D),
    x: new Float64Array(D),
    y: new Float64Array(D),
    qkv: new Float64Array(3 * D),
    att: new Float64Array(D),
    h1: new Float64Array(MLP * D),
    h2: new Float64Array(D),
    qx: new Int8Array(MLP * D > D ? MLP * D : D),
    scores: new Float64Array(C),
    logits: new Float64Array(VOCAB),
  };
}

// step(s, token): ONE forward pass at one position — the unit the timing
// measurement reports. Everything it reads is the model's weights and the
// session's own state.
function step(s, token) {
  const m = s.m;
  const h = m.header;
  const D = h.dim;
  const L = h.layers;
  const nh = h.heads;
  const dh = D / nh;
  const C = h.ctx;
  const p = s.pos;
  if (p >= C) throw new Error(`m3-runner: the sequence is longer than the model's ctx ${C}`);

  const emb = m.T.emb;
  for (let i = 0; i < D; i++) s.x[i] = emb.weights[emb.offset + token * D + i] * emb.scale;

  const headScale = 1 / Math.sqrt(dh);
  for (let l = 0; l < L; l++) {
    rmsnorm(s.y, s.x, D);
    matmul(s.qkv, m.T[`l${l}.wqkv`], s.y, s.qx, D);

    const kvBase = (l * C + p) * D;
    for (let i = 0; i < D; i++) {
      s.k[kvBase + i] = s.qkv[D + i];
      s.v[kvBase + i] = s.qkv[2 * D + i];
    }

    for (let hd = 0; hd < nh; hd++) {
      const off = hd * dh;
      let maxS = -Infinity;
      for (let j = 0; j <= p; j++) {
        const kb = (l * C + j) * D + off;
        let dot = 0;
        for (let i = 0; i < dh; i++) dot += s.qkv[off + i] * s.k[kb + i];
        const sc = dot * headScale;
        s.scores[j] = sc;
        if (sc > maxS) maxS = sc;
      }
      let sum = 0;
      for (let j = 0; j <= p; j++) {
        const e = Math.exp(s.scores[j] - maxS);
        s.scores[j] = e;
        sum += e;
      }
      for (let i = 0; i < dh; i++) s.att[off + i] = 0;
      for (let j = 0; j <= p; j++) {
        const w = s.scores[j] / sum;
        const vb = (l * C + j) * D + off;
        for (let i = 0; i < dh; i++) s.att[off + i] += w * s.v[vb + i];
      }
    }

    matmul(s.h2, m.T[`l${l}.wo`], s.att, s.qx, D);
    for (let i = 0; i < D; i++) s.x[i] += s.h2[i];

    rmsnorm(s.y, s.x, D);
    matmul(s.h1, m.T[`l${l}.w1`], s.y, s.qx, D);
    for (let i = 0; i < MLP * D; i++) if (s.h1[i] < 0) s.h1[i] = 0;
    matmul(s.h2, m.T[`l${l}.w2`], s.h1, s.qx, MLP * D);
    for (let i = 0; i < D; i++) s.x[i] += s.h2[i];
  }

  rmsnorm(s.y, s.x, D);
  matmul(s.logits, m.T.out, s.y, s.qx, D);
  for (let i = 0; i < VOCAB; i++) {
    if (!Number.isFinite(s.logits[i])) {
      throw new Error(`m3-runner: logit ${i} is not finite (${s.logits[i]}) — refusing to sample from a broken forward`);
    }
  }
  s.pos = p + 1;
}

// sampleToken(logits, rng): TOP-K BY LOGIT, then one draw. The candidates are
// the `TOPK_TOKENS` highest-scoring ids of the sampled alphabet, ranked with a
// tie-break on the byte value (so two equal logits can never be ordered by
// anything but the id), and the draw walks their softmax CDF with the seeded
// stream. No `Math.random` anywhere in this file.
function sampleToken(logits, rng) {
  const ranked = ALPHABET.slice().sort((a, b) => (logits[b] - logits[a]) || (a - b)).slice(0, TOPK_TOKENS);
  let maxL = -Infinity;
  for (const t of ranked) if (logits[t] > maxL) maxL = logits[t];
  let sum = 0;
  const w = new Array(ranked.length);
  for (let i = 0; i < ranked.length; i++) {
    const e = Math.exp(logits[ranked[i]] - maxL);
    w[i] = e;
    sum += e;
  }
  let u = rng() * sum;
  for (let i = 0; i < ranked.length; i++) {
    u -= w[i];
    if (u <= 0) return ranked[i];
  }
  return ranked[ranked.length - 1];
}

// generate(m, prompt, rng, maxTokens): feed the prompt's last `ctx - 1` bytes,
// then sample up to `maxTokens` tokens. The candidate is the sampled text; the
// model never sees a grammar, which is exactly why every candidate is
// re-checked by the checker rather than trusted.
export function generate(m, prompt, rng, maxTokens) {
  const h = m.header;
  // ROOM FOR THE ANSWER: the prompt is truncated to leave `room` positions in
  // the context, because a prompt that filled the context would leave the
  // sampler exactly one token (MEASURED, U2: the in-scope list makes a real
  // prompt longer than this model's 64-byte context, and a one-byte candidate
  // is a candidate the model never got to write).
  const room = Math.max(1, Math.min(maxTokens, h.ctx - 1));
  const s = newSession(m);
  const keep = Math.min(prompt.length, h.ctx - room);
  const start = prompt.length - keep;
  for (let i = start; i < prompt.length; i++) step(s, prompt[i]);
  const out = [];
  while (out.length < room && s.pos < h.ctx) {
    const token = sampleToken(s.logits, rng);
    out.push(token);
    if (out.length >= room || s.pos + 1 >= h.ctx) break;
    step(s, token);
  }
  return Buffer.from(out).toString('latin1');
}

// ---------------------------------------------------------------------------
// the interface run.js calls
// ---------------------------------------------------------------------------

// answer(requests, opts) -> { [requestKey]: [surfaceElmCandidate, ...] }
//
//   requests  { key, clause, row, col, prompt } — the phase-1 request objects
//   opts      { k, seed, model } — OSIER_HOLE_K / OSIER_HOLE_SEED /
//             OSIER_HOLE_MODEL (the .m3bin path)
//
// One PRNG stream PER REQUEST, seeded `mix32(seed, fnv1a(key))`: a hole's
// candidates do not depend on how many other holes were asked before it, so
// adding a second refused hole to a program cannot change the first one's
// proposals. `k <= 0` proposes nothing for any hole and the driver then writes
// the phase-1 refusal — the same answer as "the model had nothing".
//
// A THROW HERE IS MEANINGFUL: run.js catches it, writes the phase-1 refusals and
// exits nonzero (a missing or corrupt model file is a loud failure, never a
// silent empty answer). The `m3bad` gate row is that path.
export function answer(requests, opts) {
  const o = opts || {};
  const modelPath = o.model;
  if (typeof modelPath !== 'string' || modelPath === '') {
    throw new Error('m3-runner: no model path (OSIER_HOLE_MODEL must name an .m3bin)');
  }
  const k = typeof o.k === 'number' ? o.k : 8;
  const seed = typeof o.seed === 'number' ? o.seed : 0;
  if (k <= 0) return {};
  const m = readModel(modelPath);
  const out = {};
  for (const request of requests) {
    const rng = mulberry32(mix32(seed, fnv1a(String(request.key || ''))));
    const prompt = Buffer.from(String(request.prompt || ''), 'utf8');
    const candidates = [];
    for (let i = 0; i < k; i++) candidates.push(generate(m, prompt, rng, MAX_TOKENS));
    out[request.key] = candidates;
  }
  return out;
}

// ---------------------------------------------------------------------------
// the CLI (--init / --bench / --info) — never reached by run.js
// ---------------------------------------------------------------------------

function usage(stream) {
  stream.write(
    'usage: node tools/m3-runner.mjs --init <out.m3bin> [--params N] [--seed S]\n' +
    '       node tools/m3-runner.mjs --bench <model.m3bin> [--reps N]\n' +
    '       node tools/m3-runner.mjs --info <model.m3bin>\n'
  );
}

function numArg(argv, flag, dflt) {
  const at = argv.indexOf(flag);
  if (at < 0) return dflt;
  const raw = argv[at + 1];
  if (raw === undefined || !/^[0-9]+$/.test(raw)) {
    throw new Error(`${flag} wants a non-negative integer, got '${raw === undefined ? '' : raw}'`);
  }
  return parseInt(raw, 10);
}

function main(argv) {
  const args = argv.slice(2);
  if (args.length === 0) {
    usage(process.stderr);
    return 2;
  }
  const mode = args[0];
  try {
    if (mode === '--init') {
      const outPath = args[1];
      if (outPath === undefined || outPath.startsWith('--')) throw new Error('--init wants an output path');
      const params = numArg(args, '--params', 100000000);
      const seed = numArg(args, '--seed', 0);
      const made = initModel(params, seed, outPath);
      const h = made.header;
      process.stdout.write(
        `m3init: wrote ${outPath} (${made.bytes} B) params=${h.params} dim=${h.dim} layers=${h.layers} ` +
        `heads=${h.heads} seed=${h.seed} dataHash=${h.dataHash}\n`
      );
      return 0;
    }
    if (mode === '--info') {
      const file = args[1];
      if (file === undefined) throw new Error('--info wants a model path');
      const m = readModel(file);
      const h = m.header;
      process.stdout.write(
        `m3info: ${file} arch=${h.arch} params=${h.params} dim=${h.dim} layers=${h.layers} ` +
        `heads=${h.heads} ctx=${h.ctx} seed=${h.seed} dataHash=${h.dataHash}\n`
      );
      return 0;
    }
    if (mode === '--bench') {
      const file = args[1];
      if (file === undefined) throw new Error('--bench wants a model path');
      const reps = Math.max(1, numArg(args, '--reps', 3));
      const t0 = process.hrtime.bigint();
      const m = readModel(file);
      const t1 = process.hrtime.bigint();
      const s = newSession(m);
      step(s, 0x20);
      const t2 = process.hrtime.bigint();
      for (let i = 0; i < reps; i++) step(s, 0x20);
      const t3 = process.hrtime.bigint();
      const ms = (v) => (Number(v) / 1e6).toFixed(1);
      process.stdout.write(
        `m3bench: params=${m.header.params} dim=${m.header.dim} layers=${m.header.layers} ` +
        `heads=${m.header.heads} blob=${m.weights.length}B load=${ms(t1 - t0)}ms ` +
        `forward=${(Number(t3 - t2) / 1e6 / reps).toFixed(1)}ms reps=${reps} ` +
        `(first=${ms(t2 - t1)}ms)\n`
      );
      return 0;
    }
    usage(process.stderr);
    return 2;
  } catch (e) {
    process.stderr.write(`m3-runner: ${e && e.message ? e.message : e}\n`);
    return 1;
  }
}

if (process.argv[1] !== undefined && import.meta.url === pathToFileURL(process.argv[1]).href) {
  process.exitCode = main(process.argv);
}
