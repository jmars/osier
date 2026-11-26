module Wasm2Import exposing (main)

-- W2 boundary, THE IMPORT SEATS (§2 D3(ii)): Rt.getpid's body is ONE rawcall,
-- so serving it puts `getpid` in the module's import table and the generated
-- host supplies it over node (`process.pid`).  The value is a pid, so the
-- PRINTED answer is the deterministic predicate, not the number.

main =
    getpidPrim () > 0
