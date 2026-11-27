module Routes exposing (Lit, PInt, PStr, PType, Param, Route, Seg, routes)

-- NEGATIVE (ROUTERGEN U3, N4) — A ROUTE'S PARAM TYPE MUST AGREE WITH THE
-- REPORTED REQUEST RECORD.
--
-- THE MODULE IS CALLED `Routes` ON PURPOSE, and that is why this file is not
-- named after it: RouterGen imports the route list BY MODULE NAME
-- (`import Routes exposing (…, routes)`), so a fixture that stands in for the
-- real route list has to answer to that name.  The file is named after the ROW
-- that compiles it.
--
-- The route below says `Param "id" PStr`; the handler's annotation hole in
-- App.elm demands `req.id` and closes to `{id:Int}` (the report the same
-- invocation writes).  The two disagree, and RouterGen must refuse at STAGE 1
-- rather than emit a dispatch that passes the segment to `handleUser` as a
-- String — the generated `{ id = id }` would then be refused at stage 2 by a
-- unify error, which is a worse message for the same mistake.
--
-- The refusal is a String-returning generator's ANSWER, not a message the hook
-- can carry (see the RouterGen header): the text has no `module <Name>` header,
-- so the driver stops at stage 1 with its own fixed sentence and writes no
-- generated module.  `router_badparam` pins exactly that sentence.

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
    , Route "user" [ Lit "user", Param "id" PStr ] "handleUser"
    ]
