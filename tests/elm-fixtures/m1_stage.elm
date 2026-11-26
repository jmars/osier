module M1Stage exposing (main)

-- M1 U3 — THE `--stage` LANE'S TYPES MODULE, end to end.
--
-- The stage-2 program carries an annotation hole (`handle : _ -> String`), so
-- the group the hook compiles has a CLOSED hole to report. With
-- `OSIER_TYPES_OUT=1` the driver writes, beside the generated module,
--
--     $OSIER_STAGE_DIR/M1Types.elm   — `module M1Types exposing (typesJson)`,
--                                      `typesJson : String`
--
-- and beside the output, `<out>.ssa.types.json`. Both carry the SAME JSON text
-- (the module embeds it as a String literal), and the gate's `stagetypes` row
-- pins both against `expected/m1_stage.*` byte for byte.
--
-- The report is `M1Stage.handle @24:10 = {user:String, role:String}`: the two
-- demanded fields in demand order, the row closed. WOULD FAIL: a sidecar
-- written without the hole (an empty `[]`), a report rendered from the SCHEME
-- rather than the hole (the entry would read `{user:String, role:String} ->
-- String`), a field order taken from a Dict walk, and an M1Types.elm whose
-- string literal is not the sidecar's own text (a second renderer drifting).


handle : _ -> String
handle req =
    req.user ++ req.role


main : String
main =
    handle { user = "u", role = "r" }
