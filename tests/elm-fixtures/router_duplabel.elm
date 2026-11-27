module Routes exposing (Lit, PInt, PStr, PType, Param, Route, Seg, routes)

-- NEGATIVE (ROUTERGEN U3, N5) — A DUPLICATE ROUTE LABEL MUST FAIL THE BUILD.
--
-- THE MODULE IS CALLED `Routes` ON PURPOSE (see router_badparam.elm): RouterGen
-- imports the route list by module name, so the fixture that stands in for it
-- has to answer to that name, and the file is named after the ROW.
--
-- Two routes carrying the SAME label `user` produce two record fields of that
-- name, because the generated table's field name IS the route's label (the A7b
-- tie).  The generator has no duplicate check of its own — it renders what the
-- route list says — so the refusal has to come from stage 2, where the
-- generated module is re-parsed and re-typechecked like any source: the table
-- literal `{ user = …, user = … }` reaches the checker's duplicate-field door
-- (ledger #550) and is refused by name.
--
-- If this row ever goes green, a route list with two same-labelled routes
-- generates a table whose second field silently shadows the first, and the
-- router's label view is wrong for one of the two routes.

type Seg
    = Lit String
    | Param String PType


type PType
    = PInt
    | PStr


type Route
    = Route String (List Seg) String


routes : List Route
routes =
    [ Route "index" [ Lit "index" ] "handleIndex"
    , Route "user" [ Lit "user", Param "id" PInt ] "handleUser"
    , Route "user" [ Lit "all" ] "handleIndex"
    ]
