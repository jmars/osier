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

export const TABLE = {
  // hole_toodeep.elm: `pick =` / `    _`, clause `pick`.
  '38:5@pick': ['MkL1 (MkL2 (MkL3 (MkL4 0)))'],
  // m3_refuse.elm: the same shape in its own module, answered with a term of
  // the WRONG TYPE on purpose.
  '45:5@pick': ['0'],
};

export function answer(requests, opts) {
  const out = {};
  for (const request of requests) {
    const candidates = TABLE[request.key];
    if (candidates === undefined) continue;
    const k = opts && typeof opts.k === 'number' ? opts.k : candidates.length;
    if (k <= 0) continue;
    out[request.key] = candidates.slice(0, k);
  }
  return out;
}
