module WasmW1Probe exposing (main)

-- W1 PROBE (handoff-jsbackend-wasm-plan §3 W1) — the compiler emits a wasm
-- BINARY and node runs it.
--
-- THE ENTRY IS A MID KEY, NOT THIS MODULE'S.  The probe is compiled with
-- QBE_ENTRY=Rt.vecStorePlain, so the SPLIT puts that defun in the wasm half
-- and the front end's half has nothing to drive: the artifact is the emitted
-- wasm module plus its host block, and the host prints the pinned line around
-- its call of the export.  This module exists because run.js requires a source
-- list, and its presence is also the proof that the SAME front end (parse,
-- Type.Check, Mid.FromAst) runs on the way to the wasm trace.
--
-- THE GATE (the ONE command, verbatim):
--   cd osier-compiler &&
--   OSIER_BACKEND=js QBE_VALREP=val QBE_ENTRY=Rt.vecStorePlain \
--     node run.js ../tests/elm-fixtures/wasmw1probe.elm /tmp/w1-out.js &&
--   node /tmp/w1-out.js
--
-- THE PINNED LINE (tests/elm-fixtures/expected/wasmw1probe.txt):
--   wasm: Rt.vecStorePlain ret=0 elem=1104 words=11,22,33,44,55
-- where `ret` is the defun's own `return 0`, `1104` is its own `vec + i * 40`
-- (the host passes vec=1024, i=2), and the five words are the five it copied
-- from the source value the host staged at address 2048.  The words are
-- DISTINCT so a store at the wrong index, or one word copied five times,
-- cannot produce this line.

main : Int
main =
    0
