module App exposing (handleIndex, handleUser, main)

-- ROUTERGEN U1 — THE HANDLERS AND THE APP, the program the generated router
-- dispatches into.
--
-- A handler is an ORDINARY Osier function whose request type is written as an
-- annotation HOLE (`_`).  M1's reporting channel closes that hole from the
-- function's own body — `req.id` demands `id`, and the rendered type comes from
-- the checker, not from this file — and reports the CLOSED RECORD as JSON
-- (`<out>.ssa.types.json`, and `$OSIER_STAGE_DIR/M1Types.elm` behind
-- `OSIER_TYPES_OUT=1`).  That report is what U2's generator reads, so the
-- request contract the router is generated against has exactly one producer:
-- the type checker.
--
--     "name": "App.handleUser", "type": "{id:Int}"
--
-- is the entry `handleUser` below produces (the record, NOT the function type —
-- the report is the hole, not the scheme).  `Routes.routes` says the same thing
-- in its own vocabulary (`Param "id" PInt`), and U2 refuses at stage 1 if the
-- two disagree.
--
-- WHY `handleIndex` HAS NO HOLE: it is the STATIC route's handler, so it has no
-- request record at all — and an empty one cannot be written, because a hole
-- whose body demands no field is refused (`an annotation hole `_` is not
-- determined by its definition's demands`, MEASURED).  It is an ordinary String
-- value, and the generated dispatch calls it with no argument.  A handler that
-- DID demand a field the route does not declare is the failure this shape makes
-- impossible to write by accident: stage 2 refuses the constructed record.
--
-- `main` runs the handlers on LITERAL records, which is the positive row's
-- whole point: the handlers typecheck and run with no generated code involved,
-- so a red `router_app` row is the handler's defect and never the generator's.

import Routes


handleIndex : String
handleIndex =
    "index"


handleUser : _ -> String
handleUser req =
    "user " ++ String.fromInt req.id


-- The last field is the route list's LENGTH, so the `router_app` row compiles
-- Routes.elm with the handlers and the DSL value is typechecked by the same
-- build that runs them (a route list that stopped being a `List Route` reds
-- here, not in the generator).
main : String
main =
    handleUser { id = 42 } ++ "|" ++ handleIndex ++ "|" ++ String.fromInt (List.length Routes.routes)
