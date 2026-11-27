module Routes exposing (Lit, PInt, PStr, PType, Param, Route, Seg, routes)

-- NEGATIVE (ROUTERGEN U3, N2) — A WRONG HANDLER NAME MUST FAIL THE BUILD.
--
-- THE MODULE IS CALLED `Routes` ON PURPOSE (see router_badparam.elm): RouterGen
-- imports the route list by module name, so the fixture that stands in for it
-- has to answer to that name, and the file is named after the ROW.
--
-- The generated module's handler names are RAW TEXT, taken from the route list,
-- so no binder checks them: their licence is the stage-1 cross-check against
-- the checker's report (which covers the param'd routes' request records) PLUS
-- the stage-2 RE-CHECK, which is the only thing that turns a wrong name into a
-- build failure.  This route list IS that failure: `handleUserz` is spelled
-- wrong, and it is a STATIC route, so stage 1 has no record to compare it
-- against and passes; the generated `import App exposing (…, handleUserz)` and
-- its arm are then refused at stage 2 with `unknown name: handleUserz`.
--
-- If this row ever goes green, the stage-2 re-check is no longer the licence
-- for handler names and the generator's raw-name path should be re-litigated.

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
    , Route "user" [ Lit "user" ] "handleUserz"
    ]
