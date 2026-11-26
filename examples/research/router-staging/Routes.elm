module Routes exposing (Lit, PInt, PStr, PType, Param, Route, Seg, routes)

-- ROUTERGEN U1 — THE ROUTE LIST AS A VALUE.
--
-- The trout route table is boilerplate: every route repeats its path segments,
-- its parameter names and its parameter types, and the dispatch that reads them
-- is one case arm per route.  This directory GENERATES that dispatch
-- (RouterGen.emit, U2) from the route list below instead of typing it out — the
-- LinksGen pattern one level up: there the generated value was a record of URL
-- builders, here it is the router itself.
--
-- THE GRAMMAR IS PLAIN DATA, deliberately.  `Seg` is one path segment — a
-- literal (`Lit "user"`) or a typed parameter (`Param "id" PInt`); `PType` is
-- the two parameter types v1 admits; `Route` is the route's LABEL, its segment
-- list and its HANDLER NAME.  A route's path params are the ONLY source of its
-- handler's request-record fields, so the list below IS the request contract:
--
--     Route "user" [ Lit "user", Param "id" PInt ] "handleUser"
--
-- says `handleUser` receives `{ id : Int }` and nothing else.  U2's generator
-- checks that against the checker's own report (M1's `<out>.ssa.types.json`,
-- the handler's closed annotation hole) before it writes a line of text, and
-- stage 2 re-checks the generated construction against the handler's scheme.
--
-- WHY THE LABEL IS A PLAIN STRING AND NOT A `Label` TERM: the label tie the
-- generated table rests on (the A7b discipline) is realized at the CONSUMER —
-- the generated `table` record's field is named by this label and the consumer
-- reads it as `getField (Label "user") table …` — so the DSL value itself stays
-- a String.  A `Label` term here would buy nothing the consumer does not
-- already spend, and it would make the route list unreadable.
--
-- PARKED (not in v1): query parameters, an HTTP method matrix, body decoding,
-- wildcard/trailing segments.  Static segments plus typed path params are what
-- the dispatch prototype needs.
--
-- `routes` is the value the generator walks at stage 1: ONE static-only route
-- (`index`, every segment a literal) and ONE route with a single `Param "id"
-- PInt`, which is the smallest pair that exercises both branches of the
-- generator's per-segment walk.
--
-- THE STATIC ROUTE'S HANDLER IS A VALUE, NOT A RECORD FUNCTION (a MEASURED
-- consequence, not a style choice): a handler's request type is inferred from
-- its annotation hole, and a hole whose body demands no field is REFUSED —
-- `err type error: an annotation hole `_` is not determined by its definition's
-- demands`.  A static route has no params, so its request record would be the
-- EMPTY record and no hole could close over it; `handleIndex` is therefore an
-- ordinary `String` value and the generated dispatch calls it with no argument.


type Seg
    = Lit String
    | Param String PType


type PType
    = PInt
    | PStr


type Route
    = Route String (List Seg) String


-- THE ROUTE LIST — the value the generator walks at compile time.  The labels
-- are the route names the generated table is keyed by; the handler names are
-- the functions the generated dispatch calls, verbatim.
routes : List Route
routes =
    [ Route "index" [ Lit "index" ] "handleIndex"
    , Route "user" [ Lit "user", Param "id" PInt ] "handleUser"
    ]
