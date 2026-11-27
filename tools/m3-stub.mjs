// tools/m3-stub.mjs — THE M3 HOLE MODEL'S STUB (unit U1's runner).
//
// An ESM module, imported IN-PROCESS by osier-compiler/run.js (there is no
// subprocess and no network — plan §2 D-RUNNER): the driver's phase 1 has
// collected the requests a refused hole recorded, and this answers them.
//
// WHAT IT IS. A FIXED TABLE, keyed by the request key
// (`"<row>:<col>@<clause>"`, `Type/HoleModel.elm`'s `requestKey`) — nothing
// here looks at the prompt, at a clock, at a random number or at the
// environment. U1's job is the PLUMBING: a candidate that fills a hole the
// bounded search refused proves the two-phase driver, the parse-back and the
// re-check end to end, and byte-identical determinism for free. U2 replaces
// this file with `tools/m3-runner.mjs` behind the SAME interface.
//
// THE INTERFACE (what U2 must keep):
//
//   answer(requests, opts) -> { [requestKey]: [surfaceElmCandidate, ...] }
//
//   requests  the phase-1 request objects: { key, clause, row, col, prompt }
//   opts      { k, seed, model } — OSIER_HOLE_K / OSIER_HOLE_SEED /
//             OSIER_HOLE_MODEL, unread by the stub and stated here so the U2
//             runner's contract is visible from the U1 side
//
// A key with NO entry answers NOTHING for that hole (the driver then writes the
// phase-1 refusal, which is the honest answer), and an empty object means "the
// model added nothing", so the driver skips the second compile entirely.
//
// THE TABLE'S TWO ENTRIES ARE THE GATE'S TWO HATCH-ON ROWS, and both are
// deliberately NOT what the search would answer:
//
//   * tests/elm-fixtures/hole_toodeep.elm — `MkL1 (MkL2 (MkL3 (MkL4 0)))` is
//     FOUR constructors deep, past the search's D=3 bound, so the model's
//     candidate is the only way this hole ever fills. The row then runs the
//     program natively: `0`.
//   * tests/elm-fixtures/m3_refuse.elm — `0` at a type that is not an Int, so
//     the re-check refuses it and the refusal must list it (` + model: 0`).
//
// KEEP THE KEYS IN STEP WITH THE FIXTURES. A key is a POSITION, so moving a
// fixture's `_` (or renaming its clause) makes its entry a miss — which is a
// silent "the model had nothing" rather than a loud failure. `m3_det` and the
// TestMain request-key rows are what make that visible.

import fs from 'node:fs';

export const TABLE = {
  // hole_toodeep.elm: `pick =` / `    _`, clause `pick`.
  '38:5@pick': ['MkL1 (MkL2 (MkL3 (MkL4 0)))'],
  // m3_refuse.elm: the same shape in its own module, answered with a term of
  // the WRONG TYPE on purpose.
  '45:5@pick': ['0'],
};

// M3 U3 — THE DISTILLER'S TWO HOOKS. Both are ENV-GATED and OFF by default, so
// every U1/U2 row answers from `TABLE` exactly as before (`rg M3_STUB tools/`
// finds this file and `tools/m3-distill.mjs`, nothing else):
//
//   M3_STUB_REQUESTS=<file.json>    WRITE the request list this call was handed
//                                   (key, clause, row, col, prompt).  It is the
//                                   only channel by which a tool can read the
//                                   compiler's OWN prompt bytes: `Type.Infer.
//                                   fillOne` renders the prompt, `Main.elm`
//                                   encodes it, `run.js` hands it here, and
//                                   nothing prints it.
//   M3_STUB_CANDIDATES=<file.json>  ANSWER from `{ "<key>": ["<term>", ...] }`
//                                   instead of `TABLE`.  A key the file lacks
//                                   answers nothing, exactly as `TABLE` does,
//                                   so a miss is a refusal and never a guess.
//
// They exist because the distiller needs both directions of the same seam and
// neither `src/` nor `run.js` may move (handoff-m3-u3-ctx's RULES): the model
// seat, the two-phase driver and this interface are U1/U2's, untouched.
function writeRequests(file, requests) {
  // SYNCHRONOUS, like everything else on this path: the driver reads `answer`'s
  // return value in the same tick, so the dump has to be complete before it.
  fs.writeFileSync(file, JSON.stringify({ requests }, null, 1) + '\n');
}

let TABLE_OVERRIDE = null;

function candidateTable() {
  if (TABLE_OVERRIDE !== null) return TABLE_OVERRIDE;
  const file = process.env.M3_STUB_CANDIDATES || '';
  if (file === '') {
    TABLE_OVERRIDE = TABLE;
    return TABLE_OVERRIDE;
  }
  const parsed = JSON.parse(fs.readFileSync(file, 'utf8'));
  if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) {
    throw new Error(`M3_STUB_CANDIDATES=${file} is not a {"<key>": ["<term>"]} object`);
  }
  TABLE_OVERRIDE = parsed;
  return TABLE_OVERRIDE;
}

export function answer(requests, opts) {
  const dump = process.env.M3_STUB_REQUESTS || '';
  if (dump !== '') writeRequests(dump, requests);
  const table = candidateTable();
  const out = {};
  for (const request of requests) {
    const candidates = table[request.key];
    if (candidates === undefined) continue;
    const k = opts && typeof opts.k === 'number' ? opts.k : candidates.length;
    if (k <= 0) continue;
    out[request.key] = candidates.slice(0, k);
  }
  return out;
}
