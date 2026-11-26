module LinksDsl exposing (Alt, Desc, DInt, DLit, DStr, IntAlt, StrAlt, alts, apply, eval, link, linksHand, show)

-- LINKS-VIA-STAGING U1 — THE ROUTE GRAMMAR AS A VALUE.
--
-- trout's route table gives a handler a `Links` record: one field per route,
-- each field a function from the route's payload to the route's URL.  That
-- record is BOILERPLATE — every field repeats the route's path text and the
-- payload's rendering — and this directory GENERATES it (LinksGen.emit) from
-- the route list below instead of typing it out.
--
-- `Desc a` is the route grammar, indexed by the payload a route yields (the
-- trout kernel probe's shape: a path SEGMENT with a label, an Int leaf and a
-- String leaf; the leaves carry the sample payload, as Handler.elm's do).
-- `Alt r` is the route list's element: the route's label, its payload
-- description at a CONCRETE index, and the continuation that projects the
-- payload into the handler's answer.
--
-- WHY THE PAYLOAD INDEX IS CONCRETE PER BRANCH, not one `Desc a` walked
-- generically: a staged walk whose result context mentions a rigid payload
-- type is refused (the rigid-a wall, `tests/elm-fixtures/links_rigid`).  An Alt
-- branch hands the walker a CONCRETE `Desc Int` or `Desc String`, which is the
-- shape LinksGen's per-branch helpers are written at — and it is the trout
-- kernel probe's own shape (Alt existentials).
--
-- WHAT IS *NOT* GENERATED, said plainly: the payload evaluator (`eval`), the
-- handler direction (`show` + `apply`, the rank-2 pair from
-- examples/research/rank2-handler), and the generic URL builder (`link`) are
-- hand-written once and stay generic.  The generator emits the RECORD.

import Staging


type Desc a
    = DLit : Label l -> Desc a -> Desc a
    | DInt : Int -> Desc Int
    | DStr : String -> Desc String


type Alt r
    = IntAlt : Label l -> Desc Int -> (Int -> r) -> Alt r
    | StrAlt : Label l -> Desc String -> (String -> r) -> Alt r


-- THE ROUTE LIST — the value LinksGen walks at compile time.  `/user/` and
-- `/search/q/` are the two paths; the handler answers a line per route.
alts : List (Alt String)
alts =
    [ IntAlt (Label "user") (DLit (Label "user") (DInt 42)) (\n -> String.fromInt n)
    , StrAlt (Label "search") (DLit (Label "search") (DLit (Label "q") (DStr "cat"))) (\s -> s)
    ]


-- THE PAYLOAD EVALUATOR: a rank-1 `type a.` function whose branches discharge
-- their own index (the rank2-handler example's `eval`, with the literal in the
-- leaf's constructor rather than in a branch answer — a `DInt -> 0` arm over a
-- rigid `a` is the flex-literal wall, `cannot unify number with a`).
eval : type a. Desc a -> a
eval d =
    case d of
        DLit _ rest ->
            eval rest

        DInt n ->
            n

        DStr s ->
            s


-- THE HANDLER DIRECTION: the route grammar as text, so a rank-2 caller can
-- render every alternative at its own payload index.
show : type a. Desc a -> String
show d =
    case d of
        DLit lbl rest ->
            "/" ++ labelName lbl ++ show rest

        DInt n ->
            "/" ++ String.fromInt n

        DStr s ->
            "/" ++ s


-- THE HANDLER COMBINATOR, the rank-2 shape examples/research/rank2-handler
-- pins: `renderAt` (never `render` — the w226 discipline) is used at `Desc Int`
-- in the `IntAlt` branch and at `Desc String` in the `StrAlt` branch.
apply : (type a. Desc a -> String) -> List (Alt String) -> String
apply renderAt alts0 =
    case alts0 of
        [] ->
            ""

        IntAlt route desc k :: rest ->
            labelName route ++ "=" ++ renderAt desc ++ "=>" ++ k (eval desc) ++ ";" ++ apply renderAt rest

        StrAlt route desc k :: rest ->
            labelName route ++ "=" ++ renderAt desc ++ "=>" ++ k (eval desc) ++ ";" ++ apply renderAt rest


-- THE GENERIC URL BUILDER — the generic dual the generated record is measured
-- against field by field.  It is hand-written ONCE: walk the description,
-- concatenate the path segments, append the payload's text.  The generated
-- record is the same walk done at compile time, with the segments baked in.
--
-- THE PAYLOAD ARRIVES ALREADY RENDERED, and that is a MEASURED consequence, not
-- a style choice: the generic `Desc a -> a -> String` spelling is REFUSED.
-- A signature's type variable is rigid, so the `DStr` branch cannot use its
-- `v : a` at `String` — `err type error at 20:13: type variable a is rigid
-- (from the signature) and cannot be unified with String` (measured on this
-- tree; the same shape `eval` gets away with in the ANSWER position does not
-- carry over to a parameter).  So the caller renders its own payload —
-- `String.fromInt 42` / the String itself — and the desc supplies the path.
link : type a. Desc a -> String -> String
link d payload =
    case d of
        DLit lbl rest ->
            "/" ++ labelName lbl ++ link rest payload

        DInt _ ->
            "/" ++ payload

        DStr _ ->
            "/" ++ payload


-- THE HAND-WRITTEN TWIN: the record a programmer writes by hand, which is the
-- boilerplate the generator removes.  `LinksOracle` compares the generated
-- record's fields against these, field by field.
linksHand : { user : Int -> String, search : String -> String }
linksHand =
    { user = (\n -> "/user/" ++ String.fromInt n)
    , search = (\s -> "/search/q/" ++ s)
    }
