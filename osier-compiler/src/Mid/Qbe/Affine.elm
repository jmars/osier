module Mid.Qbe.Affine exposing (Counts, Output, ParamClass(..), run, zeroCounts)

-- Mid.Qbe.Affine — THE AFFINE SKELETON (affine arc U1): ANALYSIS ONLY.
--
-- WHAT THIS IS.  The plan's inferred-affinity pass, built as a MEASUREMENT
-- first: it walks the whole program once, builds the call graph, and reports
-- what it can prove about every parameter — and it RETURNS THE PROGRAM
-- UNCHANGED.  No rewrite exists in this unit, so the word arm's emitted bytes
-- cannot move (the pass's only output is its counters), and the val arm is
-- untouched by construction (`QbeModule` gates the whole call on
-- `flags.wordVal && flags.affine`).
--
-- WHY AN ANALYSIS FIRST (plan §5 U1).  U0's per-seat census corrected the
-- plan's own ranking by measurement: kind-10's 8.01G allocations are 96.57%
-- `Rt.con` (an ADT CONSTRUCTOR CELL, 71.33% of ALL allocations), not the
-- JsArray copy-ALWAYS pattern the plan ranked first (0.30%).  So the rule that
-- will matter is "a value rebuilt through a constructor cell each step", and
-- before writing it the arc needs the SHAPE of the population: how many
-- binders have exactly one static use, how many of those are cell stores, how
-- many parameters a callee only reads (or traverses then discards), and how
-- much is UNKNOWN because the analysis refuses to guess.  That is this file.
--
-- THE THREE ANSWERS.
--
--   (1) USE COUNTS, per defun, over the FULL `Exp` grammar.  A USE is any
--       `Var id` occurrence: a call argument, an `App` head, a case scrutinee,
--       a capture inside a nested `Lam`, a `LetDestruct` value, a cell store,
--       the return.  The walk is exhaustive over the constructors (Elm's own
--       exhaustiveness check is the "deny on any shape not positively
--       understood" rule: a shape this file cannot walk is a COMPILE ERROR,
--       never an under-count), and a defun holding an `Unsafe` (raw) node is
--       refused WHOLE — a raw node's operands are not walkable, so any count
--       over one would be an under-approximation, and an under-approximation
--       is exactly how a shared value gets called affine.
--
--   (2) CALLEE SUMMARIES, fixed-pointed SCC by SCC.  Tarjan over the `GRef`
--       `App` edges (post-Mono, so the call graph is final), then each SCC in
--       Tarjan's own emission order — a callee's SCC is emitted before any
--       caller's — iterated to a fixed point.  Per parameter the summary is
--       one of
--         * `ReadsOnly`           — every use only reads it;
--         * `TraversedDiscarded`  — reads it AND hands it to a callee that
--                                   traverses and then discards it (the shape
--                                   an in-place update is legal on);
--         * `RetainedUnknown`     — stored into a cell, returned, captured by
--                                   a closure, handed to a callee that may
--                                   retain it, or handed to a callee with no
--                                   summary at all.  THIS IS THE DEFAULT: an
--                                   unknown callee means shared, which is
--                                   today's behaviour, so the analysis can only
--                                   ever UNDER-claim affinity.
--       plus `resultAliases` — the parameter index the defun's RESULT is, if
--       the body is that parameter or a call whose callee's result aliases the
--       argument in that position.  A result-aliasing parameter is itself
--       retained (it escapes through the return).
--
--   (3) THE COUNTERS, as ONE `#` note line (see `noteLine`), which
--       `QbeModule` prepends through the same `noteOf`/`prependNote` seam the
--       `# mono:` line uses.  It is a MEASUREMENT hatch
--       (`QBE_AFFINECENSUS=1`, default OFF), exactly like `QBE_TYPECENSUS` and
--       `QBE_LOWCENSUS`: a diagnostic line prepended to EVERY artifact would
--       move the whole corpus baseline, and this unit's contract is that the
--       corpus does not move.  The pass itself is ON by default
--       (`QBE_NOAFFINE=0` turns it off, the rollback spelling `QBE_NODEFUNC`
--       uses) and always counts; only the REPORT is hatched.
--
-- THE BUDGET (the defunc lesson, ledger #648: four full-grammar walks cost
-- +2.72M allocations / +48 s on the self-compile).  This pass is ONE walk over
-- the grammar (the scan) plus an O(edges) Tarjan and a fixed point that reads
-- the USE TABLE, never the tree.  The counter pass is a `Dict` fold.  So: one
-- full-grammar walk, not two.
--
-- WHAT IT DOES NOT DO (plan §3, §9): no rewrite, no runtime.mid edit, no
-- surface types, no `Rt.*` defun analysed as a callee (their bodies are the
-- runtime; a call into one is `RetainedUnknown` by construction), no
-- stack-allocated representation, no corpus re-freeze.
--
-- TWO-GRAMMAR WALL: real elm AND Osier compile this file.  No `String.split`,
-- no `>>`, no `Debug.*`, no `remainderBy`; record updates take a NAMED base
-- (`{ scan | … }`, never `{ s.scan | … }`); comparisons of custom types are
-- spelled as `case`, not `==`.

import Dict exposing (Dict)
import Mid.Ir exposing (Alt, Binder, Defun, Exp(..), Lambda, LetBinder(..))
import Set exposing (Set)


-- ============================ WHAT A PARAMETER MAY BE ============================
-- The lattice, bottom to top: a read can become a traverse-and-discard (a use
-- into a callee that does that), and either can become retained.  `maxClass` is
-- the join; the fixed point only ever moves UP, which is what makes the
-- iteration terminate (the fuel in `iterate` is a belt, not the argument).


type ParamClass
    = ReadsOnly
    | TraversedDiscarded
    | RetainedUnknown


-- How one `Var` occurrence is consumed.  `UseArg` carries the callee key and
-- the 0-based argument position, so the summary of the callee decides the
-- class at the fixed point; every other class is decided HERE, without one.


type UseClass
    = UseRead
    | UseCell
    | UseReturned
    | UseEscape
    | UseArg String Int


{-| One static use: HOW DEEP below the defun's own body it sits (`0` = the body
itself, `>= 1` = inside a nested `Lam`, i.e. a CAPTURE) and in WHAT SHAPE.
-}
type alias Use =
    { depth : Int
    , cls : UseClass
    }


-- ============================ THE SCAN ============================
-- ONE walk per defun.  `uses` is the whole point; `destruct` remembers the
-- binders a `LetDestruct`/`Case` alt introduced (several definition paths, so
-- never a candidate — plan §3(d)); `edges` is the call graph's out-set; and
-- `unsafe` refuses the defun (see the header).


type alias Scan =
    { uses : Dict Int (List Use)
    , destruct : Set Int
    , edges : Set String
    , unsafe : Bool
    }


emptyScan : Scan
emptyScan =
    { uses = Dict.empty, destruct = Set.empty, edges = Set.empty, unsafe = False }


type alias Analysed =
    { lam : Lambda
    , scan : Scan
    }


type alias Summary =
    { params : List ParamClass
    , resultAliases : Maybe Int
    }


emptySummary : Summary
emptySummary =
    { params = [], resultAliases = Nothing }


-- ============================ WHAT THE PASS REPORTS ============================
-- Counters only: nothing here reaches the emitted bytes unless the census hatch
-- is on, and even then only as a `#` comment.


type alias Counts =
    { defuns : Int -- defuns analysed (not `Rt.*`, not refused)
    , sites : Int -- binders with EXACTLY ONE static use — the candidate pool
    , affineParams : Int -- parameters proven NOT retained at the fixed point
    , ctorCells : Int -- the `sites` whose one use is a fresh-cell store (U0's seat)
    , shared : Int -- binders with two or more static uses
    , unknown : Int -- one-use binders whose one use is retaining/unknown
    , excludedNested : Int -- one-use binders whose use sits inside a nested `Lam`
    , excludedUnsafe : Int -- defuns refused: a raw node (or a non-`Lam` value)
    , excludedDestruct : Int -- binders a `LetDestruct`/alt introduced
    , excludedReserved : Int -- defuns in the `Rt.*` namespace (not analysed)
    , edges : Int -- `GRef` `App` edges seen (before filtering to analysed nodes)
    , sccs : Int -- SCCs in the analysed call graph
    }


zeroCounts : Counts
zeroCounts =
    { defuns = 0, sites = 0, affineParams = 0, ctorCells = 0, shared = 0, unknown = 0, excludedNested = 0, excludedUnsafe = 0, excludedDestruct = 0, excludedReserved = 0, edges = 0, sccs = 0 }


type alias Output =
    { program : List Defun -- THE INPUT, UNCHANGED: U1 rewrites nothing
    , counts : Counts
    , note : String -- "" when nothing was analysed; else the `affine: …` line
    }


-- ============================ THE PASS ============================


run : List Defun -> Output
run program =
    let
        reserved =
            List.filter (\d -> String.startsWith "Rt." d.key) program

        candidates =
            List.filter (\d -> not (String.startsWith "Rt." d.key)) program

        pairs =
            List.filterMap analyseDefun candidates

        analysed =
            Dict.fromList pairs

        refused =
            List.length candidates - Dict.size analysed

        graph =
            Dict.map (\_ a -> List.filter (\k -> Dict.member k analysed) (Set.toList a.scan.edges)) analysed

        tarjan =
            tarjanRun graph

        summaries =
            List.foldl (fixScc analysed) Dict.empty tarjan.sccs

        -- THE RECORD UPDATE'S BASE MUST BE A LOCAL: the Osier front end
        -- refuses `{ zeroCounts | … }` on a top-level value ("record update
        -- base must be a local variable") — MEASURED by
        -- `tools/qbe-bootstrap.sh --emit-check`, which is the only oracle that
        -- sees this wall.  One local binding, then the update.
        base =
            zeroCounts

        counts0 =
            { base
                | defuns = Dict.size analysed
                , excludedUnsafe = refused
                , excludedReserved = List.length reserved
                , edges = Dict.foldl (\_ a n -> n + Set.size a.scan.edges) 0 analysed
                , sccs = List.length tarjan.sccs
            }

        counts =
            countAll analysed summaries counts0
    in
    { program = program
    , counts = counts
    , note = noteLine counts
    }


{-| A defun is analysable when its value is a `Lam` and its body holds no raw
node.  Both refusals are counted, and both mean the same thing downstream: every
parameter of that defun is `RetainedUnknown`.
-}
analyseDefun : Defun -> Maybe ( String, Analysed )
analyseDefun d =
    case d.value of
        Lam lam ->
            let
                scan =
                    scanDefun lam
            in
            if scan.unsafe then
                Nothing

            else
                Just ( d.key, { lam = lam, scan = scan } )

        _ ->
            Nothing


scanDefun : Lambda -> Scan
scanDefun lam =
    scanExp 0 UseReturned lam.body emptyScan


-- ============================ THE WALK ============================
-- `cls` is the class a `Var` DIRECTLY in this position gets; a compound
-- expression passes its own contexts down.  Depth 0 is the defun's OWN BODY
-- (the defun's value is the `Lam`, so starting at the value would put every use
-- one level down — the defect defunc U1 measured and fixed).


scanExp : Int -> UseClass -> Exp -> Scan -> Scan
scanExp depth cls exp acc =
    case exp of
        Lit _ ->
            acc

        Var id ->
            noteUse id { depth = depth, cls = cls } acc

        GRef _ ->
            acc

        StreamRef _ ->
            acc

        Lam lam ->
            -- A nested lambda's body is a CAPTURE site: depth >= 1, and the
            -- class says the closure holds whatever is named there.
            scanExp (depth + 1) UseEscape lam.body acc

        NoTail inner ->
            scanExp depth cls inner acc

        App app ->
            let
                acc1 =
                    case app.fn of
                        GRef g ->
                            { acc | edges = Set.insert g.key acc.edges }

                        Var id ->
                            -- the function VALUE escapes into a call
                            noteUse id { depth = depth, cls = UseEscape } acc

                        other ->
                            scanExp depth UseEscape other acc
            in
            case app.fn of
                GRef g ->
                    scanArgs depth g.key acc1 app.args

                _ ->
                    -- an unknown callee may retain every argument
                    List.foldl (scanExp depth UseEscape) acc1 app.args

        PrimApp prim ->
            -- a primitive only READS its operands: heap mutation in this IR is
            -- spelled through `Unsafe` (which refuses the defun) or a `GRef`
            -- callee (whose summary decides)
            List.foldl (scanExp depth UseRead) acc prim.args

        Let block ->
            scanExp depth cls block.body (List.foldl (scanLetBinder depth) acc block.binders)

        Case branch ->
            scanExp depth UseRead branch.scrutinee
                (List.foldl (scanAlt depth cls)
                    { acc | destruct = Set.insert branch.scrutId.id acc.destruct }
                    branch.alts
                )

        Con con ->
            List.foldl (scanExp depth UseCell) acc con.args

        Tup exps ->
            List.foldl (scanExp depth UseCell) acc exps

        RecordLit fields ->
            List.foldl (\( _, e ) a -> scanExp depth UseCell e a) acc fields

        RecordGet inner _ ->
            scanExp depth UseRead inner acc

        RecordUpdate up ->
            List.foldl (scanExp depth UseCell)
                (scanExp depth UseRead up.base acc)
                (List.map Tuple.second up.updates)

        ListLit exps ->
            List.foldl (scanExp depth UseCell) acc exps

        If block ->
            scanExp depth UseRead block.cond
                (scanExp depth cls block.thenBranch (scanExp depth cls block.elseBranch acc))

        ShortAnd block ->
            scanExp depth UseRead block.left (scanExp depth UseRead block.right acc)

        ShortOr block ->
            scanExp depth UseRead block.left (scanExp depth UseRead block.right acc)

        NotEqual block ->
            scanExp depth UseRead block.left (scanExp depth UseRead block.right acc)

        Loop block ->
            scanExp depth UseRead block.cond (scanExp depth cls block.body acc)

        Break ->
            acc

        Continue ->
            acc

        Unsafe _ ->
            { acc | unsafe = True }


scanArgs : Int -> String -> Scan -> List Exp -> Scan
scanArgs depth key acc args =
    List.indexedMap (\i e -> ( i, e )) args
        |> List.foldl (\( i, e ) a -> scanExp depth (UseArg key i) e a) acc


scanLetBinder : Int -> LetBinder -> Scan -> Scan
scanLetBinder depth binder acc =
    case binder of
        LetBind bind ->
            -- `let y = x` is a FRAME-SLOT copy, not a heap store, but it
            -- launders the value into another binder whose fate this pass does
            -- not follow: conservative, so `UseEscape` (counted in `unknown`).
            scanExp depth UseEscape bind.value acc

        LetDestruct destr ->
            scanExp depth UseRead destr.value
                (List.foldl addDestruct
                    { acc | destruct = Set.insert destr.scrutId.id acc.destruct }
                    (List.map Tuple.first destr.binds)
                )


scanAlt : Int -> UseClass -> Alt -> Scan -> Scan
scanAlt depth cls alt acc =
    scanExp depth cls alt.body (List.foldl addDestruct acc (List.map Tuple.first alt.binds))


addDestruct : Binder -> Scan -> Scan
addDestruct b acc =
    { acc | destruct = Set.insert b.id acc.destruct }


noteUse : Int -> Use -> Scan -> Scan
noteUse id use acc =
    { acc | uses = Dict.update id (addTo use) acc.uses }


addTo : Use -> Maybe (List Use) -> Maybe (List Use)
addTo use maybe =
    case maybe of
        Just prev ->
            Just (use :: prev)

        Nothing ->
            Just [ use ]


-- ============================ THE CALL GRAPH (TARJAN) ============================
-- The SCCs come out in Tarjan's emission order: a CALLEE's SCC is emitted
-- before any SCC that reaches it, so one left-to-right fold over `sccs`
-- resolves every summary it depends on.  `sccs` is accumulated REVERSED (a
-- cons, not an append) and flipped once in `tarjanRun`.


type alias Tarjan =
    { next : Int
    , indices : Dict String Int
    , low : Dict String Int
    , onStack : Set String
    , stack : List String
    , sccs : List (List String)
    }


emptyTarjan : Tarjan
emptyTarjan =
    { next = 0, indices = Dict.empty, low = Dict.empty, onStack = Set.empty, stack = [], sccs = [] }


tarjanRun : Dict String (List String) -> Tarjan
tarjanRun graph =
    let
        fin =
            List.foldl (visitRoot graph) emptyTarjan (List.map Tuple.first (Dict.toList graph))
    in
    { fin | sccs = List.reverse fin.sccs }


visitRoot : Dict String (List String) -> String -> Tarjan -> Tarjan
visitRoot graph key t =
    if Dict.member key t.indices then
        t

    else
        strongconnect graph key t


strongconnect : Dict String (List String) -> String -> Tarjan -> Tarjan
strongconnect graph v t0 =
    let
        t1 =
            { next = t0.next + 1
            , indices = Dict.insert v t0.next t0.indices
            , low = Dict.insert v t0.next t0.low
            , onStack = Set.insert v t0.onStack
            , stack = v :: t0.stack
            , sccs = t0.sccs
            }

        succs =
            case Dict.get v graph of
                Just ws ->
                    ws

                Nothing ->
                    []
    in
    closeIfRoot v (List.foldl (visitSucc graph v) t1 succs)


visitSucc : Dict String (List String) -> String -> String -> Tarjan -> Tarjan
visitSucc graph v w t =
    if Dict.member w t.indices then
        if Set.member w t.onStack then
            -- a back edge: v's lowlink can only drop to w's INDEX
            { t | low = Dict.insert v (min (lowOf v t) (indexOf w t)) t.low }

        else
            t

    else
        -- THE RECURSION'S STATE IS THE BASE, not `t`: `strongconnect` pushes w,
        -- may pop w's SCC and closes over the stack, so a `{ t | low = … }`
        -- here would DISCARD all of that and every mutual recursion would come
        -- out as two components — MEASURED in isolation on
        -- `{ping -> pong, pong -> ping}`: `{ t | … }` gave `[ping];[pong]`, the
        -- state-threading form gives one SCC.  (The recursive call may pop w's
        -- SCC, in which case `low w` is `index w` > `index v`, so relaxing with
        -- it is a no-op — what the textbook algorithm relies on.)
        let
            t2 =
                strongconnect graph w t
        in
        { t2 | low = Dict.insert v (min (lowOf v t2) (lowOf w t2)) t2.low }


closeIfRoot : String -> Tarjan -> Tarjan
closeIfRoot v t =
    if lowOf v t == indexOf v t then
        let
            ( members, rest ) =
                popUntil v t.stack []
        in
        { t
            | stack = rest
            , onStack = List.foldl (\m s -> Set.remove m s) t.onStack members
            , sccs = members :: t.sccs
        }

    else
        t


popUntil : String -> List String -> List String -> ( List String, List String )
popUntil v stack acc =
    case stack of
        [] ->
            ( List.reverse acc, [] )

        x :: rest ->
            if x == v then
                ( List.reverse (x :: acc), rest )

            else
                popUntil v rest (x :: acc)


indexOf : String -> Tarjan -> Int
indexOf key t =
    case Dict.get key t.indices of
        Just n ->
            n

        Nothing ->
            -1


lowOf : String -> Tarjan -> Int
lowOf key t =
    case Dict.get key t.low of
        Just n ->
            n

        Nothing ->
            -1


-- ============================ THE FIXED POINT ============================
-- Per SCC, in emission order (callees first).  The iteration is BOUNDED rather
-- than compared: the lattice is three tall and `resultAliases` two, so
-- `2 * |params in the SCC| + 4` rounds is already more than the longest chain,
-- and a bound cannot loop on a pathological graph the way an equality test on
-- records could (this file is also Osier, which has no `==` on records).


fixScc : Dict String Analysed -> List String -> Dict String Summary -> Dict String Summary
fixScc analysed keys summaries =
    -- SEED THE SCC OPTIMISTICALLY, at the BOTTOM of the lattice.  A member that
    -- is not in `summaries` yet would otherwise resolve to `RetainedUnknown`
    -- (the unknown-callee default), and because the iteration only ever RAISES,
    -- a mutually recursive group could never come back down — MEASURED: the
    -- `ping`/`pong` probe (each only passing its parameter on) reported
    -- `affineParams=0` before this seed and `2` after it.
    let
        seeded =
            List.foldl (\k acc -> Dict.insert k (optimistic analysed k) acc) summaries keys
    in
    iterate analysed keys (2 * List.length keys + 4) seeded


optimistic : Dict String Analysed -> String -> Summary
optimistic analysed key =
    case Dict.get key analysed of
        Nothing ->
            emptySummary

        Just a ->
            { params = List.map (\_ -> ReadsOnly) a.lam.params, resultAliases = Nothing }


iterate : Dict String Analysed -> List String -> Int -> Dict String Summary -> Dict String Summary
iterate analysed keys fuel summaries =
    if fuel <= 0 then
        summaries

    else
        List.foldl (\k acc -> Dict.insert k (recompute analysed acc k) acc) summaries keys
            |> iterate analysed keys (fuel - 1)


recompute : Dict String Analysed -> Dict String Summary -> String -> Summary
recompute analysed summaries key =
    case Dict.get key analysed of
        Nothing ->
            emptySummary

        Just a ->
            let
                ra =
                    bodyAliases summaries a.lam.params a.lam.body
            in
            { params = applyResult ra (List.map (\b -> classifyParam summaries a.scan b.id) a.lam.params)
            , resultAliases = ra
            }


{-| The parameter index the RESULT is: the body is that parameter, or a call
whose callee's result aliases its argument in that position.
-}
bodyAliases : Dict String Summary -> List Binder -> Exp -> Maybe Int
bodyAliases summaries params exp =
    case exp of
        Var id ->
            paramIndex id params

        NoTail inner ->
            bodyAliases summaries params inner

        App app ->
            case app.fn of
                GRef g ->
                    case Dict.get g.key summaries of
                        Just s ->
                            case s.resultAliases of
                                Just i ->
                                    argParamAt i app.args params

                                Nothing ->
                                    Nothing

                        Nothing ->
                            Nothing

                _ ->
                    Nothing

        _ ->
            Nothing


argParamAt : Int -> List Exp -> List Binder -> Maybe Int
argParamAt i args params =
    case nth i args of
        Just (Var id) ->
            paramIndex id params

        _ ->
            Nothing


nth : Int -> List a -> Maybe a
nth i xs =
    case xs of
        [] ->
            Nothing

        x :: rest ->
            if i <= 0 then
                Just x

            else
                nth (i - 1) rest


paramIndex : Int -> List Binder -> Maybe Int
paramIndex id params =
    let
        hits =
            List.filter (\( _, bid ) -> bid == id) (List.indexedMap (\i b -> ( i, b.id )) params)
    in
    case hits of
        ( i, _ ) :: _ ->
            Just i

        [] ->
            Nothing


{-| One parameter's class: the join of its uses.  An UNUSED parameter is
`ReadsOnly` — it reads nothing and retains nothing.
-}
classifyParam : Dict String Summary -> Scan -> Int -> ParamClass
classifyParam summaries scan id =
    case Dict.get id scan.uses of
        Nothing ->
            ReadsOnly

        Just uses ->
            List.foldl (stepUse summaries) ReadsOnly uses


stepUse : Dict String Summary -> Use -> ParamClass -> ParamClass
stepUse summaries use acc =
    if use.depth > 0 then
        RetainedUnknown

    else
        case use.cls of
            UseRead ->
                acc

            UseCell ->
                RetainedUnknown

            UseReturned ->
                RetainedUnknown

            UseEscape ->
                RetainedUnknown

            UseArg key i ->
                case Dict.get key summaries of
                    Nothing ->
                        RetainedUnknown

                    Just s ->
                        maxClass acc (paramAt i s.params)


paramAt : Int -> List ParamClass -> ParamClass
paramAt i classes =
    case classes of
        [] ->
            RetainedUnknown

        c :: rest ->
            if i <= 0 then
                c

            else
                paramAt (i - 1) rest


maxClass : ParamClass -> ParamClass -> ParamClass
maxClass a b =
    case a of
        RetainedUnknown ->
            RetainedUnknown

        TraversedDiscarded ->
            case b of
                RetainedUnknown ->
                    RetainedUnknown

                _ ->
                    TraversedDiscarded

        ReadsOnly ->
            b


applyResult : Maybe Int -> List ParamClass -> List ParamClass
applyResult ra classes =
    case ra of
        Nothing ->
            classes

        Just p ->
            List.indexedMap (\i c -> if i == p then RetainedUnknown else c) classes


-- ============================ THE COUNTERS ============================
-- One `Dict` fold over the use tables — NOT a second walk of the tree.


countAll : Dict String Analysed -> Dict String Summary -> Counts -> Counts
countAll analysed summaries counts0 =
    Dict.foldl (countDefun summaries) counts0 analysed


countDefun : Dict String Summary -> String -> Analysed -> Counts -> Counts
countDefun summaries key a counts0 =
    let
        acc1 =
            List.foldl (countBinder summaries a.scan.destruct) counts0 (Dict.toList a.scan.uses)
    in
    case Dict.get key summaries of
        Nothing ->
            acc1

        Just s ->
            { acc1 | affineParams = acc1.affineParams + countAffine s.params }


countAffine : List ParamClass -> Int
countAffine classes =
    List.foldl
        (\c n ->
            case c of
                RetainedUnknown ->
                    n

                _ ->
                    n + 1
        )
        0
        classes


countBinder : Dict String Summary -> Set Int -> ( Int, List Use ) -> Counts -> Counts
countBinder summaries destruct pair counts0 =
    let
        id =
            Tuple.first pair

        uses =
            Tuple.second pair
    in
    if Set.member id destruct then
        { counts0 | excludedDestruct = counts0.excludedDestruct + 1 }

    else if List.length uses > 1 then
        { counts0 | shared = counts0.shared + 1 }

    else
        case uses of
            [] ->
                counts0

            use :: _ ->
                countSingleUse summaries use { counts0 | sites = counts0.sites + 1 }


{-| The single-use pool, partitioned: a nested capture, a fresh-cell store
(U0's seat), a non-retaining read/argument, or an unknown.  `sites` already
counted it; these say WHICH kind it is.
-}
countSingleUse : Dict String Summary -> Use -> Counts -> Counts
countSingleUse summaries use counts0 =
    if use.depth > 0 then
        { counts0 | excludedNested = counts0.excludedNested + 1 }

    else
        case use.cls of
            UseRead ->
                counts0

            UseCell ->
                { counts0 | ctorCells = counts0.ctorCells + 1 }

            UseReturned ->
                { counts0 | unknown = counts0.unknown + 1 }

            UseEscape ->
                { counts0 | unknown = counts0.unknown + 1 }

            UseArg key i ->
                case Dict.get key summaries of
                    Nothing ->
                        { counts0 | unknown = counts0.unknown + 1 }

                    Just s ->
                        case paramAt i s.params of
                            RetainedUnknown ->
                                { counts0 | unknown = counts0.unknown + 1 }

                            _ ->
                                counts0


-- ============================ THE NOTE LINE ============================
-- ONE line: `QbeModule.prependNote` prefixes a single `# `, so a newline here
-- would emit an unprefixed line and qbe would reject the module.  Empty when
-- nothing was analysed, so a hatch-on emit of an empty program stays identical.


noteLine : Counts -> String
noteLine c =
    if c.defuns == 0 then
        ""

    else
        String.join " "
            [ "affine:"
            , "defuns=" ++ String.fromInt c.defuns
            , "sites=" ++ String.fromInt c.sites
            , "affineParams=" ++ String.fromInt c.affineParams
            , "ctorCells=" ++ String.fromInt c.ctorCells
            , "shared=" ++ String.fromInt c.shared
            , "unknown=" ++ String.fromInt c.unknown
            , "excluded="
                ++ "nested:"
                ++ String.fromInt c.excludedNested
                ++ ",unsafe:"
                ++ String.fromInt c.excludedUnsafe
                ++ ",destruct:"
                ++ String.fromInt c.excludedDestruct
                ++ ",reserved:"
                ++ String.fromInt c.excludedReserved
            , "edges=" ++ String.fromInt c.edges
            , "sccs=" ++ String.fromInt c.sccs
            ]
