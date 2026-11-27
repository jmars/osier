// tools/m3-train.mjs — THE M3 HOLE MODEL'S TRAINER (unit U3, step 2).
//
// Zero dependencies, pure node, fp32 Adam then int8 POST-TRAINING QUANTIZATION,
// writing the `.m3bin` that `tools/m3-runner.mjs` loads. The runner is the
// format's SPEC (handoff-m3-u2-result): the magic, the 12-byte prefix, the
// header's field set, the tensor order and the per-tensor `scale` are all read
// off `tools/m3-runner.mjs` and reproduced here — the same `tensorSpec`, the
// same `params = 2·vocab·dim + layers·12·dim²` identity, and a `dataHash` that
// is the sha256 of the BLOB, because that is the field the loader VERIFIES.
//
// WHAT IT ADDS TO THE HEADER: `trainDataHash` (the sha256 of the pairs file the
// model was trained on) and `trainPairs`/`trainEpochs`/`trainTokens` beside the
// runner's own fields. Every one of them is a function of the run's INPUTS — the
// WALL-CLOCK time is deliberately NOT in the header (it lives in the `--report`
// file): a byte-identical model is the reproducibility claim, and a stopwatch in
// the header would make two identical runs differ at byte 1212 (MEASURED). The loader validates the header STRUCTURALLY (tensors
// contiguous, sizes summing to the blob) and ignores unknown fields, so the
// provenance travels without changing the format.
//
// THE FORWARD IT TRAINS IS THE RUNNER'S FORWARD, op for op: token embedding,
// then per layer pre-norm attention (Wqkv, Wo) and pre-norm MLP (W1, W2), then a
// final projection; RMSNorm is PARAMETERLESS, which is why the parameter count
// has no norm tensors. Training is fp32 (Float64Array) and the INT8 forward the
// runner runs is then SIMULATED exactly (`int8Loss` below: per-row symmetric
// activation quantization, int8×int8→int32 accumulation, one dequantization per
// output row) so the number reported after PTQ is the number the deployed
// forward produces, not a flattering fp32 estimate.
//
// DETERMINISM (plan R-d and U3's reproducibility proof): every random draw comes
// from `mulberry32`, seeded from the run's `--seed`; iteration order is an index
// loop over typed arrays; there is no `Math.random`, no clock, no `Set`/`Map`
// order in the math. Same data + same seed → the same bytes, which is what the
// `cmp` in the result node's reproducibility proof measures.
//
// THE ANSWER BUDGET IS THE RUNNER'S `MAX_TOKENS` (16 bytes) and it is not a
// choice this file makes: `generate` samples exactly that many tokens, and the
// runner has no end-of-sequence token, so a target shorter than 16 bytes must be
// PADDED — with spaces, which the parse-back (`Type.HoleModel.candidateModule`,
// `cand =` at four spaces) accepts. Every pair is therefore trained on
// `term + ' ' * (16 - len(term))`, and a pair whose term does not fit is not
// trained at all (it could never be emitted).
//
//   node tools/m3-train.mjs --pairs <pairs.jsonl> --out <model.m3bin>
//        [--dim 32] [--layers 2] [--ctx 128] [--epochs 8] [--batch 8]
//        [--lr 0.003] [--seed 0] [--eval 32] [--report <file.json>]

import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const MAGIC = 'M3BIN001';
const ARCH = 'toy-transformer-1';
const VOCAB = 256;
const MLP = 4;
const MAX_TOKENS = 16; // tools/m3-runner.mjs: the answer's token budget

// ---------------------------------------------------------------------------
// the PRNG (the runner's own: mulberry32 + mix32)
// ---------------------------------------------------------------------------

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

function mix32(a, b) {
  let h = (a ^ 0x9e3779b9) >>> 0;
  h = Math.imul(h ^ (b >>> 0), 0x85ebca6b) >>> 0;
  h = (h ^ (h >>> 13)) >>> 0;
  h = Math.imul(h, 0xc2b2ae35) >>> 0;
  return (h ^ (h >>> 16)) >>> 0;
}

// ---------------------------------------------------------------------------
// the tensor layout — tools/m3-runner.mjs's `tensorSpec`, verbatim in shape
// ---------------------------------------------------------------------------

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

export function makeModel(dim, layers, seed) {
  const spec = tensorSpec(dim, layers);
  const W = {};
  const G = {};
  const M = {};
  const V = {};
  spec.forEach(([name, rows, cols], i) => {
    const n = rows * cols;
    const rng = mulberry32(mix32(seed, i + 1));
    const w = new Float64Array(n);
    const inv = 1 / Math.sqrt(cols);
    for (let k = 0; k < n; k++) w[k] = (2 * rng() - 1) * inv;
    W[name] = { rows, cols, w };
    G[name] = new Float64Array(n);
    M[name] = new Float64Array(n);
    V[name] = new Float64Array(n);
  });
  return { dim, layers, spec, W, G, M, V };
}

// ---------------------------------------------------------------------------
// forward (with the cache the backward pass reads)
// ---------------------------------------------------------------------------

function rmsnorm(dst, src, n) {
  let sum = 0;
  for (let i = 0; i < n; i++) sum += src[i] * src[i];
  const r = Math.sqrt(sum / n + 1e-6);
  for (let i = 0; i < n; i++) dst[i] = src[i] / r;
  return r;
}

function matvec(dst, t, x) {
  const { rows, cols, w } = t;
  for (let r = 0; r < rows; r++) {
    const base = r * cols;
    let acc = 0;
    for (let c = 0; c < cols; c++) acc += w[base + c] * x[c];
    dst[r] = acc;
  }
}

// forward(m, tokens): every activation the backward pass needs, per position and
// per layer, plus the logits at every position.
export function forward(m, tokens) {
  const D = m.dim;
  const L = m.layers;
  const nh = Math.max(1, Math.round(D / 64));
  const dh = D / nh;
  const N = tokens.length;
  const headScale = 1 / Math.sqrt(dh);
  const cache = { N, D, L, nh, dh, headScale, xin: [], y: [], qkv: [], att: [], xmid: [], y2: [], h1: [], xout: [], probs: [], logits: [] };
  for (let l = 0; l < L; l++) {
    cache.xin.push([]);
    cache.y.push([]);
    cache.qkv.push([]);
    cache.att.push([]);
    cache.xmid.push([]);
    cache.y2.push([]);
    cache.h1.push([]);
    cache.xout.push([]);
    cache.probs.push([]);
  }
  const K = [];
  const Vv = [];
  for (let l = 0; l < L; l++) {
    K.push(new Float64Array(N * D));
    Vv.push(new Float64Array(N * D));
  }
  let x = new Float64Array(D);
  for (let p = 0; p < N; p++) {
    const emb = m.W.emb.w;
    for (let i = 0; i < D; i++) x[i] = emb[tokens[p] * D + i];
    for (let l = 0; l < L; l++) {
      const xin = Float64Array.from(x);
      cache.xin[l].push(xin);
      const y = new Float64Array(D);
      rmsnorm(y, x, D);
      cache.y[l].push(y);
      const qkv = new Float64Array(3 * D);
      matvec(qkv, m.W[`l${l}.wqkv`], y);
      cache.qkv[l].push(qkv);
      for (let i = 0; i < D; i++) {
        K[l][p * D + i] = qkv[D + i];
        Vv[l][p * D + i] = qkv[2 * D + i];
      }
      const att = new Float64Array(D);
      const probs = [];
      for (let h = 0; h < nh; h++) {
        const off = h * dh;
        const sc = new Float64Array(p + 1);
        let maxS = -Infinity;
        for (let j = 0; j <= p; j++) {
          let dot = 0;
          for (let i = 0; i < dh; i++) dot += qkv[off + i] * K[l][j * D + off + i];
          sc[j] = dot * headScale;
          if (sc[j] > maxS) maxS = sc[j];
        }
        let sum = 0;
        for (let j = 0; j <= p; j++) {
          sc[j] = Math.exp(sc[j] - maxS);
          sum += sc[j];
        }
        for (let j = 0; j <= p; j++) sc[j] /= sum;
        probs.push(sc);
        for (let j = 0; j <= p; j++) {
          const wj = sc[j];
          for (let i = 0; i < dh; i++) att[off + i] += wj * Vv[l][j * D + off + i];
        }
      }
      cache.att[l].push(att);
      cache.probs[l].push(probs);
      const h2 = new Float64Array(D);
      matvec(h2, m.W[`l${l}.wo`], att);
      const xmid = new Float64Array(D);
      for (let i = 0; i < D; i++) xmid[i] = x[i] + h2[i];
      cache.xmid[l].push(xmid);
      const y2 = new Float64Array(D);
      rmsnorm(y2, xmid, D);
      cache.y2[l].push(y2);
      const h1 = new Float64Array(MLP * D);
      matvec(h1, m.W[`l${l}.w1`], y2);
      for (let i = 0; i < MLP * D; i++) if (h1[i] < 0) h1[i] = 0;
      cache.h1[l].push(h1);
      const h2b = new Float64Array(D);
      matvec(h2b, m.W[`l${l}.w2`], h1);
      x = new Float64Array(D);
      for (let i = 0; i < D; i++) x[i] = xmid[i] + h2b[i];
      cache.xout[l].push(x);
    }
    const yf = new Float64Array(D);
    rmsnorm(yf, x, D);
    const logits = new Float64Array(VOCAB);
    matvec(logits, m.W.out, yf);
    cache.logits.push(logits);
    cache.yf = cache.yf || [];
    cache.yf.push(yf);
    cache.xfinal = cache.xfinal || [];
    // A COPY, not the reference: `x` is the array the NEXT position's embedding
    // write reuses (for the last layer), so pushing it would make every cached
    // residual alias its successor's input — which is exactly the off-by-one the
    // finite-difference gradient check caught (position p's residual holding
    // position p+1's embedding).
    cache.xfinal.push(Float64Array.from(x));
  }
  return cache;
}

// ---------------------------------------------------------------------------
// backward: dL/dW for every tensor, from the loss at the masked positions
// ---------------------------------------------------------------------------

function rmsnormBack(dx, dy, x, r, n) {
  let s = 0;
  for (let i = 0; i < n; i++) s += dy[i] * x[i];
  const c = s / (n * r * r * r);
  for (let i = 0; i < n; i++) dx[i] += dy[i] / r - c * x[i];
}

export function backward(m, cache, tokens, lossAt, dlogitsAt) {
  const { D, L, nh, dh, headScale, N } = cache;
  // dx[p] = dL/d(residual stream at the LAST layer's output, position p)
  const dx = [];
  for (let p = 0; p < N; p++) dx.push(new Float64Array(D));

  // the head
  for (const p of lossAt) {
    const dlog = dlogitsAt(p);
    const yf = cache.yf[p];
    const out = m.G.out;
    for (let v = 0; v < VOCAB; v++) {
      const dv = dlog[v];
      if (dv === 0) continue;
      const base = v * D;
      for (let i = 0; i < D; i++) out[base + i] += dv * yf[i];
    }
    const dyf = new Float64Array(D);
    for (let v = 0; v < VOCAB; v++) {
      const dv = dlog[v];
      if (dv === 0) continue;
      const base = v * D;
      for (let i = 0; i < D; i++) dyf[i] += m.W.out.w[base + i] * dv;
    }
    // rmsnorm(x_final) -> x_final
    const xf = cache.xfinal[p];
    let sum = 0;
    for (let i = 0; i < D; i++) sum += xf[i] * xf[i];
    const r = Math.sqrt(sum / D + 1e-6);
    rmsnormBack(dx[p], dyf, xf, r, D);
  }

  for (let l = L - 1; l >= 0; l--) {
    const K = new Float64Array(N * D);
    const Vv = new Float64Array(N * D);
    for (let p = 0; p < N; p++) {
      const qkv = cache.qkv[l][p];
      for (let i = 0; i < D; i++) {
        K[p * D + i] = qkv[D + i];
        Vv[p * D + i] = qkv[2 * D + i];
      }
    }
    const dqkv = [];
    for (let p = 0; p < N; p++) dqkv.push(new Float64Array(3 * D));
    const datt = [];
    const dxmid = [];
    for (let p = 0; p < N; p++) {
      datt.push(new Float64Array(D));
      dxmid.push(new Float64Array(D));
    }

    // positions in REVERSE: attention at p reads K/V of j <= p
    for (let p = N - 1; p >= 0; p--) {
      // ---- the MLP block at p: xout = xmid + W2·relu(W1·y2)
      const dxo = dx[p];
      const h1 = cache.h1[l][p];
      const y2 = cache.y2[l][p];
      const g2 = m.G[`l${l}.w2`];
      for (let r = 0; r < D; r++) {
        const dv = dxo[r];
        if (dv === 0) continue;
        const base = r * MLP * D;
        for (let c = 0; c < MLP * D; c++) g2[base + c] += dv * h1[c];
      }
      const dh1 = new Float64Array(MLP * D);
      for (let r = 0; r < D; r++) {
        const dv = dxo[r];
        if (dv === 0) continue;
        const base = r * MLP * D;
        for (let c = 0; c < MLP * D; c++) dh1[c] += m.W[`l${l}.w2`].w[base + c] * dv;
      }
      for (let i = 0; i < MLP * D; i++) if (h1[i] <= 0) dh1[i] = 0;
      const g1 = m.G[`l${l}.w1`];
      for (let r = 0; r < MLP * D; r++) {
        const dv = dh1[r];
        if (dv === 0) continue;
        const base = r * D;
        for (let c = 0; c < D; c++) g1[base + c] += dv * y2[c];
      }
      const dy2 = new Float64Array(D);
      for (let r = 0; r < MLP * D; r++) {
        const dv = dh1[r];
        if (dv === 0) continue;
        const base = r * D;
        for (let c = 0; c < D; c++) dy2[c] += m.W[`l${l}.w1`].w[base + c] * dv;
      }
      const xm = cache.xmid[l][p];
      let s2 = 0;
      for (let i = 0; i < D; i++) s2 += xm[i] * xm[i];
      const r2 = Math.sqrt(s2 / D + 1e-6);
      for (let i = 0; i < D; i++) dxmid[p][i] += dxo[i]; // the residual
      rmsnormBack(dxmid[p], dy2, xm, r2, D);

      // ---- the attention block at p: xmid = x + Wo·att
      const att = cache.att[l][p];
      const go = m.G[`l${l}.wo`];
      for (let r = 0; r < D; r++) {
        const dv = dxmid[p][r];
        if (dv === 0) continue;
        const base = r * D;
        for (let c = 0; c < D; c++) go[base + c] += dv * att[c];
      }
      for (let r = 0; r < D; r++) {
        const dv = dxmid[p][r];
        if (dv === 0) continue;
        const base = r * D;
        for (let c = 0; c < D; c++) datt[p][c] += m.W[`l${l}.wo`].w[base + c] * dv;
      }
      const qkv = cache.qkv[l][p];
      for (let h = 0; h < nh; h++) {
        const off = h * dh;
        const probs = cache.probs[l][p][h];
        const dw = new Float64Array(p + 1);
        for (let j = 0; j <= p; j++) {
          let s = 0;
          for (let i = 0; i < dh; i++) s += datt[p][off + i] * Vv[j * D + off + i];
          dw[j] = s;
          const wj = probs[j];
          for (let i = 0; i < dh; i++) dqkv[j][2 * D + off + i] += wj * datt[p][off + i];
        }
        let dot = 0;
        for (let j = 0; j <= p; j++) dot += probs[j] * dw[j];
        for (let j = 0; j <= p; j++) {
          const ds = probs[j] * (dw[j] - dot) * headScale;
          for (let i = 0; i < dh; i++) {
            dqkv[p][off + i] += ds * K[j * D + off + i];
            dqkv[j][D + off + i] += ds * qkv[off + i];
          }
        }
      }
    }

    // now every dqkv_j is complete for this layer: push it into y_j and x_j
    const gqkv = m.G[`l${l}.wqkv`];
    for (let p = 0; p < N; p++) {
      const y = cache.y[l][p];
      const d = dqkv[p];
      for (let r = 0; r < 3 * D; r++) {
        const dv = d[r];
        if (dv === 0) continue;
        const base = r * D;
        for (let c = 0; c < D; c++) gqkv[base + c] += dv * y[c];
      }
      const dy = new Float64Array(D);
      for (let r = 0; r < 3 * D; r++) {
        const dv = d[r];
        if (dv === 0) continue;
        const base = r * D;
        for (let c = 0; c < D; c++) dy[c] += m.W[`l${l}.wqkv`].w[base + c] * dv;
      }
      const xin = cache.xin[l][p];
      let s = 0;
      for (let i = 0; i < D; i++) s += xin[i] * xin[i];
      const r = Math.sqrt(s / D + 1e-6);
      // xmid = x + Wo·att, so dL/dx = dL/dxmid — an ASSIGNMENT, not an
      // accumulation: dxmid already carries dx[p] (it took the xout = xmid + …
      // residual above), and adding it again doubles the residual path. The
      // rmsnorm path (y = rmsnorm(x) into the attention block) adds on top.
      for (let i = 0; i < D; i++) dx[p][i] = dxmid[p][i];
      rmsnormBack(dx[p], dy, xin, r, D);
    }
  }

  // the embedding
  const gemb = m.G.emb;
  for (let p = 0; p < N; p++) {
    const base = tokens[p] * D;
    for (let i = 0; i < D; i++) gemb[base + i] += dx[p][i];
  }
}

// ---------------------------------------------------------------------------
// the int8 forward the RUNNER runs — the same math, quantized
// ---------------------------------------------------------------------------

// quantizeTensor(w, rows, cols): per-tensor symmetric int8, the scheme the
// runner's header records (`scale`, one byte per weight).
export function quantizeTensor(w, rows, cols) {
  let maxAbs = 0;
  for (let i = 0; i < w.length; i++) {
    const a = Math.abs(w[i]);
    if (a > maxAbs) maxAbs = a;
  }
  const scale = maxAbs > 0 ? maxAbs / 127 : 1;
  const codes = new Int8Array(w.length);
  for (let i = 0; i < w.length; i++) {
    let q = Math.round(w[i] / scale);
    if (q > 127) q = 127;
    else if (q < -127) q = -127;
    codes[i] = q;
  }
  // rows/cols travel with the codes because `int8Matvec` needs the shape: the
  // int8 blob is a flat byte array and only the header knows how to read it.
  return { codes, scale, rows, cols };
}

// int8Matvec: tools/m3-runner.mjs's `matmul`, byte for byte in behaviour —
// per-row symmetric activation quantization, exact int32 accumulation, one
// dequantization per output row.
function int8Matvec(dst, t, x, qx, cols) {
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
  for (let r = 0; r < t.rows; r++) {
    const base = r * cols;
    let acc = 0;
    for (let c = 0; c < cols; c++) acc += t.codes[base + c] * qx[c];
    dst[r] = acc * scale;
  }
}

// int8Loss(model, examples): the cross-entropy the DEPLOYED forward would see,
// and how many of the examples it reproduces exactly. This is the honest
// post-PTQ number (the fp32 loss is the optimistic one).
export function int8Eval(q, dim, layers, examples, wantGreedy) {
  const nh = Math.max(1, Math.round(dim / 64));
  const dh = dim / nh;
  const headScale = 1 / Math.sqrt(dh);
  const qx = new Int8Array(Math.max(MLP * dim, dim));
  let loss = 0;
  let positions = 0;
  let exact = 0;
  for (const ex of examples) {
    const tokens = ex.tokens;
    const N = tokens.length;
    const K = [];
    const Vv = [];
    for (let l = 0; l < layers; l++) {
      K.push(new Float64Array(N * dim));
      Vv.push(new Float64Array(N * dim));
    }
    let x = new Float64Array(dim);
    let matched = wantGreedy;
    for (let p = 0; p < N; p++) {
      for (let i = 0; i < dim; i++) x[i] = q.emb.codes[tokens[p] * dim + i] * q.emb.scale;
      for (let l = 0; l < layers; l++) {
        const y = new Float64Array(dim);
        rmsnorm(y, x, dim);
        const qkv = new Float64Array(3 * dim);
        int8Matvec(qkv, q[`l${l}.wqkv`], y, qx, dim);
        for (let i = 0; i < dim; i++) {
          K[l][p * dim + i] = qkv[dim + i];
          Vv[l][p * dim + i] = qkv[2 * dim + i];
        }
        const att = new Float64Array(dim);
        for (let h = 0; h < nh; h++) {
          const off = h * dh;
          const sc = new Float64Array(p + 1);
          let maxS = -Infinity;
          for (let j = 0; j <= p; j++) {
            let dot = 0;
            for (let i = 0; i < dh; i++) dot += qkv[off + i] * K[l][j * dim + off + i];
            sc[j] = dot * headScale;
            if (sc[j] > maxS) maxS = sc[j];
          }
          let sum = 0;
          for (let j = 0; j <= p; j++) {
            sc[j] = Math.exp(sc[j] - maxS);
            sum += sc[j];
          }
          for (let j = 0; j <= p; j++) {
            const wj = sc[j] / sum;
            for (let i = 0; i < dh; i++) att[off + i] += wj * Vv[l][j * dim + off + i];
          }
        }
        const h2 = new Float64Array(dim);
        int8Matvec(h2, q[`l${l}.wo`], att, qx, dim);
        const xmid = new Float64Array(dim);
        for (let i = 0; i < dim; i++) xmid[i] = x[i] + h2[i];
        const y2 = new Float64Array(dim);
        rmsnorm(y2, xmid, dim);
        const h1 = new Float64Array(MLP * dim);
        int8Matvec(h1, q[`l${l}.w1`], y2, qx, dim);
        for (let i = 0; i < MLP * dim; i++) if (h1[i] < 0) h1[i] = 0;
        const h2b = new Float64Array(dim);
        int8Matvec(h2b, q[`l${l}.w2`], h1, qx, MLP * dim);
        x = new Float64Array(dim);
        for (let i = 0; i < dim; i++) x[i] = xmid[i] + h2b[i];
      }
      const yf = new Float64Array(dim);
      rmsnorm(yf, x, dim);
      const logits = new Float64Array(VOCAB);
      int8Matvec(logits, q.out, yf, qx, dim);
      if (p >= ex.promptLen - 1 && p + 1 < N) {
        const target = tokens[p + 1];
        let maxL = -Infinity;
        for (let v = 0; v < VOCAB; v++) if (logits[v] > maxL) maxL = logits[v];
        let sum = 0;
        for (let v = 0; v < VOCAB; v++) sum += Math.exp(logits[v] - maxL);
        loss += -(logits[target] - maxL - Math.log(sum));
        positions++;
        if (wantGreedy) {
          let best = 0;
          for (let v = 1; v < VOCAB; v++) if (logits[v] > logits[best]) best = v;
          if (best !== target) matched = false;
        }
      }
    }
    if (wantGreedy && matched) exact++;
  }
  return { loss: positions ? loss / positions : 0, positions, exact };
}

// ---------------------------------------------------------------------------
// the data
// ---------------------------------------------------------------------------

function loadPairs(file, ctx) {
  const text = fs.readFileSync(file, 'utf8');
  const lines = text.split('\n').filter((l) => l.trim() !== '');
  const all = [];
  const kept = [];
  const dropped = { badJson: 0, longTerm: 0, promptTooLong: 0 };
  for (const line of lines) {
    let pair;
    try {
      pair = JSON.parse(line);
    } catch {
      dropped.badJson++;
      continue;
    }
    all.push(pair);
    const termBytes = Buffer.from(pair.term, 'utf8');
    if (termBytes.length > MAX_TOKENS) {
      dropped.longTerm++;
      continue;
    }
    const promptBytes = Buffer.from(pair.prompt, 'utf8');
    // THE TAIL, exactly like `generate`: the runner keeps the LAST `ctx - room`
    // bytes of the prompt. A pair whose prompt does NOT fit is DROPPED rather
    // than truncated: the first line of the prompt is the hole's TYPE and the
    // tail is the in-scope list, so a truncated prompt is a prompt with its
    // question removed — training on it teaches noise. (MEASURED: the pool's one
    // natural pair has a 2,811-byte prompt, 25x this model's context.)
    const keep = Math.min(promptBytes.length, ctx - MAX_TOKENS);
    if (promptBytes.length > keep) {
      dropped.promptTooLong++;
      continue;
    }
    const promptTail = promptBytes.subarray(promptBytes.length - keep);
    const target = new Uint8Array(MAX_TOKENS);
    for (let i = 0; i < MAX_TOKENS; i++) target[i] = i < termBytes.length ? termBytes[i] : 0x20;
    const tokens = new Uint8Array(promptTail.length + MAX_TOKENS);
    tokens.set(promptTail, 0);
    tokens.set(target, promptTail.length);
    // The FULL prompt is kept beside the tokens: `runnerEval` hands it back to
    // the runner, which truncates it the same way `generate` does, so the bytes
    // the deployment sees and the bytes training saw cannot drift.
    kept.push({
      key: pair.key,
      prompt: pair.prompt,
      tokens,
      promptLen: promptTail.length,
      term: pair.term,
      truncated: promptBytes.length > keep,
    });
  }
  return { all, kept, dropped };
}

// ---------------------------------------------------------------------------
// main
// ---------------------------------------------------------------------------

// --gradcheck: THE TRAINER'S OWN FINITE-DIFFERENCE TEST of the backward pass.
//
// A transformer's backward is where a training run silently goes wrong (the loss
// still falls, on the wrong gradient). This mode builds a tiny model, computes
// the analytic gradient of the masked cross-entropy with `backward`, and compares
// it to a central difference of the loss over sampled weights in every tensor
// class — embedding, the last layer's MLP, the FIRST layer's MLP/attention/output
// projection — so a bug in the residual or the cross-position attention path
// (the two places it went wrong while this file was written) shows up as a
// relative error near 1 instead of a plausible-looking loss curve.
function gradcheck(dim, layers, seed, sample) {
  const m = makeModel(dim, layers, seed);
  const tokens = Uint8Array.from([1, 2, 3, 4, 5, 6, 7, 8]);
  const lossAt = [4, 5, 6];
  const lossOf = () => {
    const c = forward(m, tokens);
    let loss = 0;
    for (const p of lossAt) {
      const lg = c.logits[p];
      let mx = -Infinity;
      for (let v = 0; v < VOCAB; v++) if (lg[v] > mx) mx = lg[v];
      let s = 0;
      for (let v = 0; v < VOCAB; v++) s += Math.exp(lg[v] - mx);
      loss += -(lg[tokens[p + 1]] - mx - Math.log(s));
    }
    return { loss, c };
  };
  const { c } = lossOf();
  for (const k of Object.keys(m.G)) m.G[k].fill(0);
  const grads = new Map();
  for (const p of lossAt) {
    const lg = c.logits[p];
    let mx = -Infinity;
    for (let v = 0; v < VOCAB; v++) if (lg[v] > mx) mx = lg[v];
    const pr = new Float64Array(VOCAB);
    let s = 0;
    for (let v = 0; v < VOCAB; v++) {
      pr[v] = Math.exp(lg[v] - mx);
      s += pr[v];
    }
    for (let v = 0; v < VOCAB; v++) pr[v] /= s;
    pr[tokens[p + 1]] -= 1;
    grads.set(p, pr);
  }
  backward(m, c, tokens, lossAt, (p) => grads.get(p));
  const eps = 1e-6;
  const names = ['emb', `l${layers - 1}.w1`, 'l0.w1', 'l0.wqkv', 'l0.wo', 'out'];
  const rows = [];
  let worst = 0;
  for (const name of names) {
    const w = m.W[name].w;
    const g = m.G[name];
    const idxs = [];
    // sample USED embedding rows as well as a spread over the tensor
    if (name === 'emb') for (const tok of tokens) idxs.push(tok * dim, tok * dim + dim - 1);
    for (let k = 0; k < sample; k++) idxs.push(Math.floor((k * w.length) / sample));
    let worstHere = 0;
    let num = 0;
    let ana = 0;
    for (const idx of idxs) {
      const sv = w[idx];
      w[idx] = sv + eps;
      const lp = lossOf().loss;
      w[idx] = sv - eps;
      const lm = lossOf().loss;
      w[idx] = sv;
      const n = (lp - lm) / (2 * eps);
      const a = g[idx];
      const rel = Math.abs(n - a) / Math.max(1e-12, Math.abs(n) + Math.abs(a));
      if (rel > worstHere) {
        worstHere = rel;
        num = n;
        ana = a;
      }
    }
    if (worstHere > worst) worst = worstHere;
    rows.push({ tensor: name, worstRelative: worstHere, numeric: num, analytic: ana });
  }
  return { dim, layers, seed, eps, sample, worst, rows };
}

async function main(argv) {
  const str = (flag, dflt) => {
    const at = argv.indexOf(flag);
    return at < 0 ? dflt : argv[at + 1];
  };
  const num = (flag, dflt) => {
    const at = argv.indexOf(flag);
    if (at < 0) return dflt;
    const v = Number(argv[at + 1]);
    if (!Number.isFinite(v) || v <= 0) throw new Error(`${flag} wants a positive number`);
    return v;
  };
  if (argv.includes('--gradcheck')) {
    const out = [];
    for (const [d, l] of [[8, 1], [8, 2], [16, 3]]) out.push(gradcheck(d, l, 3, 12));
    for (const r of out) {
      process.stdout.write(
        `gradcheck: dim ${r.dim} layers ${r.layers} worst relative error ${r.worst.toExponential(2)}` +
          ` (${r.rows.map((x) => `${x.tensor} ${x.worstRelative.toExponential(1)}`).join(', ')})\n`
      );
    }
    const worst = Math.max(...out.map((r) => r.worst));
    process.stdout.write(`gradcheck: worst over all ${worst.toExponential(2)} (a correct backward is < 1e-4)\n`);
    return worst < 1e-4 ? 0 : 1;
  }
  const pairsFile = str('--pairs', '');
  const outFile = str('--out', '');
  if (pairsFile === '' || outFile === '') {
    throw new Error('usage: node tools/m3-train.mjs --pairs <pairs.jsonl> --out <model.m3bin> [--dim N] [--layers N] [--ctx N] [--epochs N]');
  }
  const dim = num('--dim', 32);
  const layers = num('--layers', 2);
  const ctx = num('--ctx', 128);
  const epochs = num('--epochs', 8);
  const batch = num('--batch', 8);
  const lr = num('--lr', 0.003);
  // A SEED OF ZERO IS A SEED, not an absence: `--seed` takes a non-NEGATIVE
  // integer (the runner's `OSIER_HOLE_SEED` default is 0, and the unit's
  // reproducibility proof fixes it there).
  const seedAt = argv.indexOf('--seed');
  const seed = seedAt < 0 ? 0 : Number(argv[seedAt + 1]);
  if (!Number.isInteger(seed) || seed < 0) throw new Error('--seed wants a non-negative integer');
  const evalCount = num('--eval', 32);
  const reportFile = str('--report', '');
  if (dim % Math.max(1, Math.round(dim / 64)) !== 0) throw new Error(`--dim ${dim} is not divisible by its head count`);

  const dataHash = crypto.createHash('sha256').update(fs.readFileSync(pairsFile)).digest('hex');
  const { all, kept, dropped } = loadPairs(pairsFile, ctx);
  if (kept.length === 0) {
    throw new Error(
      `no trainable pairs in ${pairsFile} (${all.length} read: ${JSON.stringify(dropped)}); ` +
        'a pair needs a term of at most 16 bytes — see docs/staging.md §M3'
    );
  }
  process.stdout.write(
    `train: pairs ${kept.length} of ${all.length} (dropped ${JSON.stringify(dropped)}), ` +
      `dataHash ${dataHash}, dim ${dim} layers ${layers} ctx ${ctx} seed ${seed}\n`
  );

  const model = makeModel(dim, layers, seed);
  const params = model.spec.reduce((n, [, r, c]) => n + r * c, 0);
  const tokensPerEpoch = kept.reduce((n, ex) => n + ex.tokens.length, 0);

  const b1 = 0.9;
  const b2 = 0.999;
  const eps = 1e-8;
  let step = 0;
  const order = mulberry32(mix32(seed, 0x51ed));
  const t0 = process.hrtime.bigint();
  const history = [];

  for (let epoch = 0; epoch < epochs; epoch++) {
    // a deterministic shuffle: Fisher-Yates driven by the seeded stream
    const idx = kept.map((_, i) => i);
    for (let i = idx.length - 1; i > 0; i--) {
      const j = Math.floor(order() * (i + 1));
      const tmp = idx[i];
      idx[i] = idx[j];
      idx[j] = tmp;
    }
    let epochLoss = 0;
    let seen = 0;
    for (let start = 0; start < idx.length; start += batch) {
      const chunk = idx.slice(start, start + batch);
      for (const name of Object.keys(model.G)) model.G[name].fill(0);
      let batchLoss = 0;
      let count = 0;
      for (const k of chunk) {
        const ex = kept[k];
        const cache = forward(model, ex.tokens);
        const lossAt = [];
        for (let p = ex.promptLen - 1; p + 1 < ex.tokens.length; p++) lossAt.push(p);
        const grads = new Map();
        for (const p of lossAt) {
          const logits = cache.logits[p];
          let maxL = -Infinity;
          for (let v = 0; v < VOCAB; v++) if (logits[v] > maxL) maxL = logits[v];
          const probs = new Float64Array(VOCAB);
          let sum = 0;
          for (let v = 0; v < VOCAB; v++) {
            probs[v] = Math.exp(logits[v] - maxL);
            sum += probs[v];
          }
          const target = ex.tokens[p + 1];
          batchLoss += -(logits[target] - maxL - Math.log(sum));
          count++;
          for (let v = 0; v < VOCAB; v++) probs[v] /= sum;
          probs[target] -= 1;
          grads.set(p, probs);
        }
        backward(model, cache, ex.tokens, lossAt, (p) => grads.get(p));
      }
      epochLoss += batchLoss;
      seen += count;
      // Adam, over the batch's mean gradient
      step++;
      const bc1 = 1 - Math.pow(b1, step);
      const bc2 = 1 - Math.pow(b2, step);
      const scaleGrad = 1 / chunk.length;
      for (const name of Object.keys(model.W)) {
        const w = model.W[name].w;
        const g = model.G[name];
        const m = model.M[name];
        const v = model.V[name];
        for (let i = 0; i < w.length; i++) {
          const gi = g[i] * scaleGrad;
          m[i] = b1 * m[i] + (1 - b1) * gi;
          v[i] = b2 * v[i] + (1 - b2) * gi * gi;
          w[i] -= (lr * (m[i] / bc1)) / (Math.sqrt(v[i] / bc2) + eps);
        }
      }
    }
    const mean = seen ? epochLoss / seen : 0;
    history.push(mean);
    process.stdout.write(`train: epoch ${epoch + 1}/${epochs} loss ${mean.toFixed(4)} (${seen} positions)\n`);
  }
  const trainSeconds = Number(process.hrtime.bigint() - t0) / 1e9;

  // ---- int8 PTQ
  const q = {};
  for (const [name, rows, cols] of model.spec) q[name] = quantizeTensor(model.W[name].w, rows, cols);

  // ---- write the .m3bin (tools/m3-runner.mjs's format, byte for byte)
  const tensors = [];
  let total = 0;
  const blobParts = [];
  for (const [name, rows, cols] of model.spec) {
    tensors.push({ name, rows, cols, offset: total, scale: q[name].scale });
    total += rows * cols;
    blobParts.push(Buffer.from(q[name].codes.buffer, q[name].codes.byteOffset, q[name].codes.length));
  }
  const blob = Buffer.concat(blobParts);
  if (blob.length !== total) throw new Error(`blob ${blob.length} != ${total}`);
  const header = {
    format: 'm3bin',
    version: 1,
    arch: ARCH,
    vocab: VOCAB,
    dim,
    layers,
    heads: Math.max(1, Math.round(dim / 64)),
    ctx,
    mlp: MLP,
    seed,
    params: total,
    dataHash: crypto.createHash('sha256').update(blob).digest('hex'),
    tensors,
    // U3's provenance, ignored by the loader and read by a human
    trainDataHash: dataHash,
    trainPairs: kept.length,
    trainEpochs: epochs,
    trainTokens: tokensPerEpoch,
    trainer: 'tools/m3-train.mjs',
  };
  const headerBytes = Buffer.from(JSON.stringify(header), 'utf8');
  const prefix = Buffer.alloc(12);
  prefix.write(MAGIC, 0, 'latin1');
  prefix.writeUInt32LE(headerBytes.length, 8);
  fs.writeFileSync(outFile, Buffer.concat([prefix, headerBytes, blob]));

  // ---- the honest numbers: fp32 loss, int8 loss, int8 greedy exact-match
  const evalSet = kept.slice(0, Math.min(kept.length, evalCount));
  const int8 = int8Eval(q, dim, layers, evalSet, true);
  const runner = await runnerEval(outFile, kept, evalSet, 0);
  const report = {
    runner,
    pairs: kept.length,
    pairsRead: all.length,
    dropped,
    dataHash,
    modelBytes: fs.statSync(outFile).size,
    blobBytes: blob.length,
    params: total,
    dim,
    layers,
    heads: header.heads,
    ctx,
    seed,
    epochs,
    batch,
    lr,
    tokensPerEpoch,
    trainSeconds: Number(trainSeconds.toFixed(2)),
    tokensPerSecond: Number((tokensPerEpoch * epochs) / trainSeconds),
    lossHistory: history,
    finalLoss: history[history.length - 1],
    int8,
    evalPairs: evalSet.length,
  };
  if (reportFile !== '') fs.writeFileSync(reportFile, JSON.stringify(report, null, 1) + '\n');
  process.stdout.write(
    `train: wrote ${outFile} (${report.modelBytes} B) params=${total} dim=${dim} layers=${layers} ` +
      `int8Loss=${int8.loss.toFixed(4)} greedyExact=${int8.exact}/${evalSet.length} ` +
      `runnerExact@8=${runner.exact}/${runner.pairs} (${runner.seconds}s) ` +
      `wall=${report.trainSeconds}s dataHash=${dataHash} modelHash=${header.dataHash}\n`
  );
  return 0;
}

// THE DEPLOYMENT MEASURE, through the runner itself: write the model, load it
// back with `tools/m3-runner.mjs`'s own loader and sampler, and count how many
// of the eval pairs it reproduces EXACTLY with k = 8 (the gate's `OSIER_HOLE_K`
// default and the unit's benchmark setting). Reading it back is also the proof
// that the bytes this file wrote are the bytes the runner can parse — a
// format drift would throw here rather than in a compile.
async function runnerEval(modelFile, kept, evalSet, seed) {
  const { answer } = await import(path.join(path.dirname(path.dirname(fileURLToPath(import.meta.url))), 'tools', 'm3-runner.mjs'));
  const requests = evalSet.map((ex) => ({ key: ex.key, clause: '', row: 0, col: 0, prompt: ex.prompt }));
  const t0 = process.hrtime.bigint();
  const got = answer(requests, { k: 8, seed, model: modelFile });
  const seconds = Number(process.hrtime.bigint() - t0) / 1e9;
  let exact = 0;
  let padded = 0;
  for (const ex of evalSet) {
    const list = got[ex.key] || [];
    if (list.some((c) => c.trimEnd() === ex.term)) exact++;
    if (list.some((c) => c.trimEnd() !== '' && c.trim() === c.trim())) padded++;
  }
  return { pairs: evalSet.length, k: 8, exact, nonEmpty: padded, seconds: Number(seconds.toFixed(2)) };
}

main(process.argv.slice(2))
  .then((code) => {
    process.exitCode = code;
  })
  .catch((e) => {
    process.stderr.write(`m3-train: ${e && e.message ? e.message : e}\n`);
    process.exitCode = 1;
  });
