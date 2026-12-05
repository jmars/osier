module W32Clos exposing (main)

-- W32 P3: A CLOSURE THAT CROSSES THE BOUNDARY AND COMES BACK.
--
-- The list below is built by the WASM side (`$bnd("Rt.cons", ...)`), so both
-- lambdas cross INTO wasm as values; `List.head` then reads one back OUT of an
-- `Rt.cons` body and the JS half applies it.
--
-- MEASURED BEFORE THE PORT, on a pre-fix worktree cut at the parent of this
-- unit (the js half of the pair): the compile succeeded (rc 0) and the run died
-- with empty stdout, rc 1,
--     SyntaxError: Cannot convert function(v0) { return $bnd("Rt.*", [v0, 16]); }
--         to a BigInt
-- at `$W32Clos_fs` -> `$bnd` (`BigInt` of a JS closure) — the named die the w32
-- frontier described.  AFTER the two closure seats + the host-apply arm: `42`,
-- which is what the native w64 twin prints for the same source.
--
-- WHAT IT PINS: `__box_lambda`'s cell shape (the runtime's four closure words
-- with the host marker where a code pointer goes), the handle's round trip
-- through `__unbox_lambda`, and the word -> function conversion `$app` makes on
-- the read-back side.  WHAT IT DOES NOT REACH: an apply performed INSIDE wasm
-- (this lane's front end applies a closure on the JS side); that path is
-- `rt_call2r`'s host arm and `tools/wasm/w32-boundary-probe.js`'s property 25 is
-- what exercises it.
fs =
    [ \n -> n + 1, \n -> n * 2 ]


main =
    case List.head fs of
        Just f ->
            f 41

        Nothing ->
            0
