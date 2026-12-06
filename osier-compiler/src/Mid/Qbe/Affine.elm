module Mid.Qbe.Affine exposing (Counts, Output, ParamClass(..), run, zeroCounts)

-- Mid.Qbe.Affine — THE AFFINE PASS: analysis (U1) + RULE E-CTOR (U2).
--
-- U1 built the ANALYSIS and rewrote nothing.  U2 adds the first REWRITE, on the
-- seat U0's census measured: an ADT CONSTRUCTOR CELL (`Rt.con`, 7.74G allocs =
-- 71.3% of the self-compile's allocations) whose value is immediately taken
-- apart again by a `case` — built, tag-tested, and dropped without ever
-- escaping.  RULE E-CTOR binds the constructor's FIELD VALUES straight into the
-- pattern's binders and emits no cell at all.
--
-- THE IR SHAPE THE RULE MATCHES (measured, not guessed): the post-Mono `Ir`
-- never carries `App (GRef "Rt.con")`.  A constructor application is the `Con`
-- node (`Mid.Ir`'s `Con { tag, args }`), and `Rt.con` is what LOWER mints for it
-- (`Qbe.Lower.lowerCon`, "the Mid route: Con through the Mid defun
-- Rt.con (tag, argsPtr, n)").  So the ctor seat, at this pass's tier, is the
-- `Con` node; eliding it means the node never reaches `lowerCon` at all.
--
-- THE REWRITE, exactly:
--
--     let b = Con { tag, args } in … case (Var b) of
--         Other … -> …
--         tag p1 … pn -> body
--         _ -> …
--
-- becomes
--
--     … case-ELIDED: `body` with `let p1 = args[0] … let pn = args[n-1]`
--     spliced in front of it, and NO `case`, NO `Con`, NO cell.
--
-- The tag test is not even emitted: the tag is a LITERAL in the `Con` node and
-- the alt's test is `MTagEq [IdxStep 0] <symbol>`, which the runtime decides by
-- SYMBOL NAME — the same criterion the static check uses, so the alt the
-- rewrite selects is exactly the alt the emitted tests would have selected.
--
-- WHEN IT DOES NOT FIRE (each denial is the sound direction — the cell stays,
-- i.e. today's behaviour): more than one use of `b`; a use inside a nested
-- `Lam` (a capture: the closure can outlive the frame); a use that is anything
-- but a `case` scrutinee (a call argument, a cell store, a return — the value
-- escapes); an alt whose test this pass cannot decide (a nested pattern, a
-- literal test, a `let`-destructuring of the cell, a variable pattern binding
-- the cell itself); and a `Con` argument that is not a `Lit` or a `Var` (the
-- rewrite evaluates an argument only when the pattern binds it, so an argument
-- that could diverge or allocate must not become conditional).
--
-- GC / ROOTING: the elided cell never exists, so there is no new heap object
-- and no new store — the rewrite removes an allocation and introduces no
-- pointer that could cross a safepoint (ledger #350 R3).  Every `Var` the new
-- `let` binders read is already a rooted frame slot.  No `runtime.mid` edit, no
-- new raw prim, no representation change.

-- THE ANALYSIS HALF (affine arc U1), unchanged in U2 except where it says so.
--
-- WHAT IT IS.  The pass walks the whole program once, builds the call graph,
-- and reports what it can prove about every parameter.  In U1 it returned the
-- program unchanged; U2's rewrite (above) is the only thing that moves a byte,
-- and it moves them only where RULE E-CTOR's premise is proven.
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
--   (1) USE COUNTS, per defun, over the FULL `Exp` grammar AND the raw-node
--       grammar.  A USE is any `Var id` occurrence: a call argument, an `App`
--       head, a case scrutinee, a capture inside a nested `Lam`, a
--       `LetDestruct` value, a cell store, the return.  The walk is exhaustive
--       over the constructors (Elm's own exhaustiveness check is the "deny on
--       any shape not positively understood" rule: a shape this file cannot
--       walk is a COMPILE ERROR, never an under-count).  U1 refused a defun
--       WHOLE for holding an `Unsafe` (raw) node — 6006 of them on the
--       self-compile, 56% of the candidates — because it could not see a raw
--       node's operands; U2 walks them (`scanUnsafe`: every raw node's `Exp`
--       field is an `Exp`, so the walk is the same one, with the OPERAND'S
--       CONSUMPTION taken from the node's own contract — a load reads, a store
--       retains, a call into an unknown symbol retains).  A refusal that is
--       still needed is counted separately (`excludedNonLam`, a defun whose
--       value is not a `Lam` at all).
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
-- the USE TABLE, never the tree; U2's rewrite is a SECOND walk, and only over
-- the defuns that have a candidate (a defun with no `Con`-valued binder is
-- returned by identity, not rebuilt).  The counter pass is a `Dict` fold.
--
-- WHAT IT DOES NOT DO (plan §3, §9): no runtime.mid edit, no surface types, no
-- `Rt.*` defun analysed as a callee (their bodies are the runtime; a call into
-- one is `RetainedUnknown` by construction), no stack-allocated
-- representation, no in-place update yet (plan's V1 is U3's), no corpus
-- re-freeze.
--
-- THE THIRD HALF (U3): MEASURE BEFORE REWRITING, AGAIN.  U2's rule was correct
-- and fired ZERO times on the compiler's own source (ctorBuilds=22, elided=0):
-- the cells ESCAPE, so a LOCAL rule cannot reach them.  U3 therefore starts by
-- counting the two cross-function populations the plan ranks, on the real
-- program, before a line of rewrite is written:
--
--   * `retCased` — defuns whose RESULT is a constructor cell and whose EVERY
--     call site consumes that result as a `case` scrutinee or a projection.
--     That is RULE X-CTOR's left-hand side.  `retCasedAlias` is the subset the
--     cheap version of the rule covers: the body is a SATURATED call to a
--     constructor seat over its OWN parameters in order, i.e. the defun IS the
--     seat under another name — extending the seat table over those makes the
--     existing E-CTOR rewrite fire at the call site with no new transform.
--
--   * `spineSeats` — defuns with RULE C1's shape: the body takes a `case` on a
--     PARAMETER apart, its empty alt is a base value, and its cons alt is
--     `cons head (SELF rest …)` — the tail-recursive spine rebuild that
--     `Prelude.append` / `Prelude.take` / `Prelude.indexedMapGo` are written
--     as.  `spineSites` counts the call sites into those seats, split by WHY
--     the spine argument is dead there: `spineFresh` (a fresh aggregate built
--     at the call), `spineLet` (a local one-use binder), `spineParam` (the
--     caller's own parameter — needs whole-program ownership, which this pass
--     does NOT claim), `spineShared` (anything else: refused).
--
-- The measurement is the unit's decider: a rule that fires nowhere on the real
-- program is a rule the arc should not spend its risk budget on.
--
-- TWO-GRAMMAR WALL: real elm AND Osier compile this file.  No `String.split`,
-- no `>>`, no `Debug.*`, no `remainderBy`; record updates take a NAMED base
-- (`{ scan | … }`, never `{ s.scan | … }`); comparisons of custom types are
-- spelled as `case`, not `==`.

import Dict exposing (Dict)
import Mid.Ir exposing (Alt, Binder, Defun, Exp(..), Lambda, LetBinder(..), Lit(..), Match(..), RawUnit(..), Step(..), UnsafeNode(..), ValuePath(..))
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
    | UseScrutinee
    | UseProjection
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
-- ONE walk per defun.  `uses` is the whole point; `builds` remembers the
-- binders whose value is a CONSTRUCTOR CELL (the `Con` node — RULE E-CTOR's
-- left-hand side), keyed by binder id; `destruct` remembers the binders a
-- `LetDestruct`/`Case` alt introduced (several definition paths, so never a
-- candidate — plan §3(d)); and `edges` is the call graph's out-set.
--
-- U1 also had `unsafe : Bool`, a whole-defun refusal on a raw node.  U2 walks
-- the raw nodes instead (`scanUnsafe`), so the flag is gone.


type alias Scan =
    { uses : Dict Int (List Use)
    , builds : Dict Int Ctor
    , destruct : Set Int
    , edges : Set String
    , direct : Bool
    , params : List Int -- THIS defun's parameters, in order (U3: the spine arg test)
    , selfKey : String -- THIS defun's key (U3: `cons head (SELF rest …)`)
    , spines : Set Int -- parameters U3's RULE C1 shape was found on
    , calls : List CallSite -- every `GRef` call site, with how its RESULT is used
    , binds : Dict Int Exp -- every `let` binder's VALUE (U3: is the spine arg a fresh list?)
    , maxId : Int -- the highest binder id this defun uses (U3: the lifted body's fresh ids)
    }


{-| One static call: the callee's key, its arguments, and — the field RULE
X-CTOR needs — HOW THE RESULT IS CONSUMED at this site (`UseScrutinee` for a
`case`, `UseProjection` for a field/`snd` read, anything else means the result
escapes).
-}
type alias CallSite =
    { key : String
    , args : List Exp
    , ctx : UseClass
    , depth : Int
    }


{-| A CONSTRUCTOR SEAT: a defun whose whole body is a `Con` over its own
parameters — `Module.Box = \a1 -> Con { tag = "Box", args = [ Var a1 ] }`
(`Mid.Module.ctorDefun`).  Calling it builds the cell (`Qbe.Lower.lowerCon`
mints `Rt.con`), so a SATURATED `App (GRef key)` at a call site IS a
constructor-cell construction.  That is the shape this rule elides — measured,
not guessed: the post-Mono Ir carries no `Con` node outside these defuns, so a
rule that looked for one would fire nowhere (the U1 census's `ctorBuilds=0`).
-}
type alias CtorSeat =
    { tag : String
    , arity : Int
    }


{-| A constructor-cell construction: the `Con`'s tag and its argument
expressions, in source order.  `Rt.con`'s cell layout is `[tag, a1 … an]`, so
argument `j` is cell element `j + 1` — the index a pattern's `IdxStep` names.
-}
type alias Ctor =
    { tag : String
    , args : List Exp
    }


emptyScan : Scan
emptyScan =
    { uses = Dict.empty, builds = Dict.empty, destruct = Set.empty, edges = Set.empty, direct = False, params = [], selfKey = "", spines = Set.empty, calls = [], binds = Dict.empty, maxId = 0 }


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
    , ctorBuilds : Int -- binders whose VALUE is a constructor cell (E-CTOR's pool)
    , elided : Int -- E-CTOR rewrites performed: cells that never reach Lower
    , elidedDenied : Int -- E-CTOR candidates the rule refused (see the header)
    , shared : Int -- binders with two or more static uses
    , unknown : Int -- one-use binders whose one use is retaining/unknown
    , excludedNested : Int -- one-use binders whose use sits inside a nested `Lam`
    , excludedUnsafe : Int -- defuns refused: a raw node (no longer refused in U2)
    , excludedNonLam : Int -- defuns refused: the value is not a `Lam`
    , excludedDestruct : Int -- binders a `LetDestruct`/alt introduced
    , excludedReserved : Int -- defuns in the `Rt.*` namespace (not analysed)
    , edges : Int -- `GRef` `App` edges seen (before filtering to analysed nodes)
    , sccs : Int -- SCCs in the analysed call graph
    , retCased : Int -- U3/X-CTOR's pool: result is a cell, EVERY call site cases/projects it
    , retCasedAt : String -- …and the FIRST such defun's key, so the population is NAMED
    , retCasedAlias : Int -- …of those, the ones the SEAT TABLE can cover (body = saturated seat call over its own params)
    , spineSeats : Int -- U3/C1's pool: defuns with the `cons head (SELF rest …)` shape
    , spineSites : Int -- call sites into a spine seat
    , spineFresh : Int -- …whose spine argument is a FRESH aggregate built at the call
    , spineLocal : Int -- …whose spine argument is a local one-use binder
    , spineParam : Int -- …whose spine argument is the CALLER's own parameter (NOT claimed: needs whole-program ownership)
    , spineShared : Int -- …and anything else (refused)
    , elidedCons : Int -- C1 rewrites performed: fresh cells that never reach `Rt.cons`
    }


zeroCounts : Counts
zeroCounts =
    { defuns = 0, sites = 0, affineParams = 0, ctorCells = 0, ctorBuilds = 0, elided = 0, elidedDenied = 0, shared = 0, unknown = 0, excludedNested = 0, excludedUnsafe = 0, excludedNonLam = 0, excludedDestruct = 0, excludedReserved = 0, edges = 0, sccs = 0, retCased = 0, retCasedAt = "", retCasedAlias = 0, spineSeats = 0, spineSites = 0, spineFresh = 0, spineLocal = 0, spineParam = 0, spineShared = 0, elidedCons = 0 }


type alias Output =
    { program : List Defun -- THE REWRITTEN program: RULE E-CTOR's elisions only
    , counts : Counts
    , note : String -- "" when nothing was analysed; else the `affine: …` line
    }


-- ============================ THE PASS ============================


run : List Defun -> Output
run program =
    let
        -- THE CONSTRUCTOR SEATS come from the PROGRAM, first: a call site can
        -- only be recognised once its callee's shape is known.
        seats =
            ctorSeats program

        reserved =
            List.filter (\d -> ByteString.startsWith "Rt." d.key) program

        candidates =
            List.filter (\d -> not (ByteString.startsWith "Rt." d.key)) program

        pairs =
            List.filterMap (analyseDefun seats) candidates

        analysed =
            Dict.fromList pairs

        nonLam =
            List.length (List.filter (\d -> not (isLamDefun d)) candidates)

        graph =
            Dict.map (\_ a -> List.filter (\k -> Dict.member k analysed) (Set.toList a.scan.edges)) analysed

        tarjan =
            tarjanRun graph

        summaries =
            List.foldl (fixScc analysed) Dict.empty tarjan.sccs

        -- U3: WHICH SPINE SEATS FIRE.  A seat is lifted only when at least one
        -- call site proves its spine argument dead (`ArgFresh`/`ArgLocal`), so a
        -- program the rule has nothing to say about gets no lifted defun and no
        -- call-site change.
        spines =
            spineSeatMap analysed

        lifts =
            liftTable analysed spines

        -- THE REWRITE (U2 + U3).  One extra walk, and ONLY over a defun that
        -- has a candidate: every other defun comes back by identity, so the
        -- cost is proportional to the rules' populations, not to the program.
        rewritten =
            List.map (rewriteDefun seats analysed spines lifts) program

        -- THE LIFTED VARIANTS, built from the REWRITTEN defuns (so an E-CTOR
        -- elision inside a seat is carried into its lifted copy) and appended
        -- to the program, where `completeArities` gives them their dispatch
        -- entries for free.
        lifted =
            List.filterMap (liftDefun seats spines lifts analysed) (List.map Tuple.first rewritten)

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
                , excludedNonLam = nonLam
                , excludedReserved = List.length reserved
                , edges = Dict.foldl (\_ a n -> n + Set.size a.scan.edges) 0 analysed
                , sccs = List.length tarjan.sccs
                , elided = List.foldl (\p n -> n + (Tuple.second p).elided) 0 rewritten
                , elidedDenied = List.foldl (\p n -> n + (Tuple.second p).denied) 0 rewritten
                , elidedCons = List.foldl (\p n -> n + (Tuple.second p).elidedCons) 0 rewritten
            }

        -- U3: the two whole-program indexes the counters read — every call
        -- site grouped by callee (X-CTOR) and the spine seats (C1).
        env =
            { seats = seats
            , summaries = summaries
            , callers = callerIndex analysed
            , spines = spines
            }

        counts =
            countAll env analysed counts0
    in
    { program = List.map Tuple.first rewritten ++ lifted
    , counts = counts
    , note = noteLine counts
    }


{-| A defun is analysable when its value is a `Lam`.  The one remaining refusal
is counted (`excludedNonLam`) and means the same thing downstream: every
parameter of that defun is `RetainedUnknown`.
-}
analyseDefun : Dict String CtorSeat -> Defun -> Maybe ( String, Analysed )
analyseDefun seats d =
    case d.value of
        Lam lam ->
            Just ( d.key, { lam = lam, scan = scanDefun seats d.key lam } )

        _ ->
            Nothing


isLamDefun : Defun -> Bool
isLamDefun d =
    case d.value of
        Lam _ ->
            True

        _ ->
            False


{-| Every defun whose body IS a constructor cell over its own parameters — the
`Mid.Module.ctorDefun` shape, which is the ONLY producer of a `Con` node in a
program (`Mid.FromAst` never emits one).  The check is exact on purpose: an
argument list that is anything but the parameters in order (a monomorphised
copy, a partially applied wrapper) is not a seat this rule understands.
-}
ctorSeats : List Defun -> Dict String CtorSeat
ctorSeats program =
    List.foldl
        (\d acc ->
            case d.value of
                Lam lam ->
                    case lam.body of
                        Con con ->
                            if isCtorBody lam.params con then
                                Dict.insert d.key { tag = con.tag, arity = List.length lam.params } acc

                            else
                                acc

                        _ ->
                            acc

                _ ->
                    acc
        )
        Dict.empty
        program
        |> aliasSeats program


{-| RULE X-CTOR, THE CHEAP HALF (U3): a defun that IS a constructor seat under
another name — `\a1 … an -> Seat a1 … an`, a saturated call to a seat over its
OWN parameters in order — builds exactly the cell the seat builds, so a call to
it is a cell construction and E-CTOR may take it apart at the call site.  Adding
it to the seat table is the whole implementation: the existing rewrite then
fires there with no new transform and no new premise.  Chained aliases resolve
by iterating to a fixed point (a fuel bound, not an equality test: the table is
a `Dict` of records).
-}
aliasSeats : List Defun -> Dict String CtorSeat -> Dict String CtorSeat
aliasSeats program seats0 =
    aliasRound program seats0 8


aliasRound : List Defun -> Dict String CtorSeat -> Int -> Dict String CtorSeat
aliasRound program seats fuel =
    if fuel <= 0 then
        seats

    else
        let
            grown =
                List.foldl (aliasOf seats) seats program
        in
        if Dict.size grown == Dict.size seats then
            grown

        else
            aliasRound program grown (fuel - 1)


aliasOf : Dict String CtorSeat -> Defun -> Dict String CtorSeat -> Dict String CtorSeat
aliasOf seats d acc =
    if Dict.member d.key acc then
        acc

    else
        case d.value of
            Lam lam ->
                case lam.body of
                    App app ->
                        case app.fn of
                            GRef g ->
                                case Dict.get g.key seats of
                                    Just seat ->
                                        if List.length app.args == seat.arity && sameParams (List.map (\b -> b.id) lam.params) app.args then
                                            Dict.insert d.key seat acc

                                        else
                                            acc

                                    Nothing ->
                                        acc

                            _ ->
                                acc

                    _ ->
                        acc

            _ ->
                acc


isCtorBody : List Binder -> { tag : String, args : List Exp } -> Bool
isCtorBody params con =
    case paramIds params of
        Just ids ->
            case argIds con.args of
                Just a ->
                    ids == a

                Nothing ->
                    False

        Nothing ->
            False


paramIds : List Binder -> Maybe (List Int)
paramIds params =
    case params of
        [] ->
            Just []

        b :: rest ->
            Maybe.map (\ids -> b.id :: ids) (paramIds rest)


argIds : List Exp -> Maybe (List Int)
argIds args =
    case args of
        [] ->
            Just []

        e :: rest ->
            case e of
                Var id ->
                    Maybe.map (\ids -> id :: ids) (argIds rest)

                _ ->
                    Nothing


scanDefun : Dict String CtorSeat -> String -> Lambda -> Scan
scanDefun seats key lam =
    let
        -- THE DEFUN'S OWN IDENTITY goes into the accumulator, not down the call
        -- chain: `scanExp` already threads `Scan` everywhere, and the two facts
        -- U3's shape tests need (this defun's parameters, this defun's key) are
        -- per-DEFUN constants.
        base =
            emptyScan

        seed =
            { base
                | params = List.map (\b -> b.id) lam.params
                , selfKey = key
                , maxId = List.foldl (\b n -> max n b.id) 0 lam.params
            }
    in
    scanExp seats 0 UseReturned lam.body seed


{-| The constructor-cell construction at an expression, if it is one: a
SATURATED call to a constructor seat, or a `Con` node.  A partially applied
constructor builds a CLOSURE, not a cell, so it is not one of these.
-}
ctorOf : Dict String CtorSeat -> Exp -> Maybe Ctor
ctorOf seats exp =
    case exp of
        App app ->
            case app.fn of
                GRef g ->
                    case Dict.get g.key seats of
                        Just seat ->
                            if List.length app.args == seat.arity then
                                Just { tag = seat.tag, args = app.args }

                            else
                                Nothing

                        Nothing ->
                            Nothing

                _ ->
                    Nothing

        Con con ->
            Just { tag = con.tag, args = con.args }

        _ ->
            Nothing


-- ============================ THE WALK ============================
-- `cls` is the class a `Var` DIRECTLY in this position gets; a compound
-- expression passes its own contexts down.  Depth 0 is the defun's OWN BODY
-- (the defun's value is the `Lam`, so starting at the value would put every use
-- one level down — the defect defunc U1 measured and fixed).


scanExp : Dict String CtorSeat -> Int -> UseClass -> Exp -> Scan -> Scan
scanExp seats depth cls exp acc =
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
            scanExp seats (depth + 1) UseEscape lam.body
                (List.foldl (\b a -> { a | maxId = max a.maxId b.id }) acc lam.params)

        NoTail inner ->
            scanExp seats depth cls inner acc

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
                            scanExp seats depth UseEscape other acc
            in
            case app.fn of
                GRef g ->
                    -- THE CALL SITE IS RECORDED with the class its RESULT gets
                    -- in this position: RULE X-CTOR's whole premise is "every
                    -- call site takes the returned cell apart", so the class
                    -- has to travel with the site, not just the edge.
                    let
                        scanned =
                            scanArgs seats depth g.key acc1 app.args
                    in
                    { scanned
                        | calls = { key = g.key, args = app.args, ctx = cls, depth = depth } :: scanned.calls
                    }

                _ ->
                    -- an unknown callee may retain every argument
                    List.foldl (scanExp seats depth UseEscape) acc1 app.args

        PrimApp prim ->
            -- a primitive only READS its operands: heap mutation in this IR is
            -- spelled through `Unsafe` (which refuses the defun) or a `GRef`
            -- callee (whose summary decides).  The PROJECTORS are told apart
            -- (`snd`/`assoc` take a value apart without keeping it) because
            -- RULE X-CTOR's premise names "a `case` or a projection" as the
            -- only ways a returned cell may be consumed.
            let
                cls1 =
                    if prim.prim == "snd" || prim.prim == "assoc" then
                        UseProjection

                    else
                        UseRead
            in
            List.foldl (scanExp seats depth cls1) acc prim.args

        Let block ->
            scanExp seats depth cls block.body (List.foldl (scanLetBinder seats depth) acc block.binders)

        Case branch ->
            -- THE SCRUTINEE GETS ITS OWN CLASS: RULE E-CTOR needs to know that
            -- a binder's ONE use is the value a `case` takes apart (a read in
            -- every other respect, so it joins `UseRead` in `stepUse`).  The
            -- `direct` flag is shape (B)'s cheap pre-check: a `case` whose
            -- scrutinee is ITSELF a constructor call needs no use count, so the
            -- rewrite walk must run on this defun even with no candidate binder.
            --
            -- U3's RULE C1 SHAPE is recorded here too, from the same node: a
            -- `case` on one of THIS defun's own parameters whose alts are
            -- exactly `[] -> base` and `x :: xs -> cons head (SELF xs …)`.
            let
                seeded =
                    markDirect seats branch.scrutinee
                        { acc
                            | destruct = Set.insert branch.scrutId.id acc.destruct
                            , maxId = max acc.maxId branch.scrutId.id
                        }

                withSpine =
                    case branch.scrutinee of
                        Var id ->
                            if List.member id acc.params && consRebuild acc.selfKey acc.params id branch.alts then
                                { seeded | spines = Set.insert id seeded.spines }

                            else
                                seeded

                        _ ->
                            seeded
            in
            scanExp seats depth UseScrutinee branch.scrutinee
                (List.foldl (scanAlt seats depth cls) withSpine branch.alts)

        Con con ->
            List.foldl (scanExp seats depth UseCell) acc con.args

        Tup exps ->
            List.foldl (scanExp seats depth UseCell) acc exps

        RecordLit fields ->
            List.foldl (\( _, e ) a -> scanExp seats depth UseCell e a) acc fields

        RecordGet inner _ ->
            scanExp seats depth UseProjection inner acc

        RecordUpdate up ->
            List.foldl (scanExp seats depth UseCell)
                (scanExp seats depth UseRead up.base acc)
                (List.map Tuple.second up.updates)

        ListLit exps ->
            List.foldl (scanExp seats depth UseCell) acc exps

        If block ->
            scanExp seats depth UseRead block.cond
                (scanExp seats depth cls block.thenBranch (scanExp seats depth cls block.elseBranch acc))

        ShortAnd block ->
            scanExp seats depth UseRead block.left (scanExp seats depth UseRead block.right acc)

        ShortOr block ->
            scanExp seats depth UseRead block.left (scanExp seats depth UseRead block.right acc)

        NotEqual block ->
            scanExp seats depth UseRead block.left (scanExp seats depth UseRead block.right acc)

        Loop block ->
            scanExp seats depth UseRead block.cond (scanExp seats depth cls block.body acc)

        Break ->
            acc

        Continue ->
            acc

        Unsafe node ->
            scanUnsafe seats depth node acc


-- ============================ THE RAW NODES ============================
-- Every `UnsafeNode` constructor carries its operands as ordinary `Exp`s, so
-- the walk is the same one; what the node decides is how each operand is
-- CONSUMED, and the rule is the node's own contract (the doc comments in
-- `Mid.Ir` are the source):
--
--   * a LOAD or a predicate only READS (`RawTagOf`, `RawPayload`, `RawVecLoad`,
--     `RawVecLen`, `RawStrByte`, `RawBin`, `RawCmp`, the float family, …);
--   * a STORE puts the value into a heap or raw cell, so the value is RETAINED
--     (`RawVecStore` is the one that matters — it is the barrier store into a
--     scanned body; `RawByteStore`/`RawWordStore`/`RawMemStore` hold host words
--     and are retained for the same conservative reason);
--   * `RawMkValue`'s words ARE the new cell's payload, so they are RETAINED;
--   * a CALL into a symbol this pass knows nothing about may retain anything,
--     so its arguments ESCAPE (`RawCall` — an `Rt.*` defun, whose own body is
--     not this pass's business — plus `RawCallRaw`/`RawCallExtern`/
--     `RawCallAgg`/`RawTailCall`, all of which are C or unknown-code calls).
--
-- `WithRoots` is STRUCTURAL ROOTING, not a closure: its body runs in the SAME
-- frame, so the depth does not move (a depth bump would call every use inside
-- it a capture and deny the defun's whole population for nothing).
--
-- Anything this file cannot classify is a COMPILE ERROR: Elm's exhaustiveness
-- check is the "deny on any shape not positively understood" rule, which is
-- why the case has an arm per constructor and no catch-all.


scanUnsafe : Dict String CtorSeat -> Int -> UnsafeNode -> Scan -> Scan
scanUnsafe seats depth node acc =
    case node of
        RawCall call ->
            List.foldl (scanExp seats depth UseEscape) acc call.args

        RawCallRaw call ->
            List.foldl (scanExp seats depth UseEscape) acc call.args

        RawCallExtern call ->
            List.foldl (scanExp seats depth UseEscape) acc call.args

        RawCallAgg call ->
            List.foldl (scanExp seats depth UseEscape) acc (call.fn :: call.args)

        RawTailCall call ->
            List.foldl (scanExp seats depth UseEscape) acc call.args

        RawTagOf value ->
            scanExp seats depth UseRead value acc

        RawTagIs rec ->
            scanExp seats depth UseRead rec.value acc

        RawPayload rec ->
            scanExp seats depth UseRead rec.value acc

        RawPayload32 rec ->
            scanExp seats depth UseRead rec.value acc

        RawVecLen rec ->
            scanExp seats depth UseRead rec.value acc

        RawVecBody rec ->
            scanExp seats depth UseRead rec.value acc

        RawMkValue rec ->
            List.foldl (scanExp seats depth UseCell) acc rec.words

        RawMkNumAssert rec ->
            -- THE ASSERT (perf payload u1) is a RETENTION site for the same
            -- reason `RawMkValue` is: its word becomes the new cell's payload
            -- on the val arm (on the word arm it is the shifted fixnum, which
            -- retains nothing — the conservative answer costs a count, never a
            -- silently dropped reference).
            scanExp seats depth UseCell rec.word acc

        RawAllocVector e ->
            scanExp seats depth UseRead e acc

        RawAllocRaw e ->
            scanExp seats depth UseRead e acc

        RawVecLoad rec ->
            scanExp seats depth UseRead rec.vec (scanExp seats depth UseRead rec.index acc)

        RawVecAddr rec ->
            scanExp seats depth UseRead rec.vec (scanExp seats depth UseRead rec.index acc)

        RawVecStore rec ->
            scanExp seats depth UseRead rec.vec
                (scanExp seats depth UseRead rec.index (scanExp seats depth UseCell rec.value acc))

        RawStrByte rec ->
            scanExp seats depth UseRead rec.str (scanExp seats depth UseRead rec.index acc)

        RawByteLoad rec ->
            scanExp seats depth UseRead rec.ptr (scanExp seats depth UseRead rec.index acc)

        RawByteStore rec ->
            scanExp seats depth UseRead rec.ptr
                (scanExp seats depth UseRead rec.index (scanExp seats depth UseCell rec.value acc))

        RawWordLoad rec ->
            scanExp seats depth UseRead rec.ptr (scanExp seats depth UseRead rec.index acc)

        RawWordStore rec ->
            scanExp seats depth UseRead rec.ptr
                (scanExp seats depth UseRead rec.index (scanExp seats depth UseCell rec.value acc))

        RawMemLoad rec ->
            scanExp seats depth UseRead rec.ptr acc

        RawMemStore rec ->
            scanExp seats depth UseRead rec.ptr (scanExp seats depth UseCell rec.value acc)

        RawBin rec ->
            scanExp seats depth UseRead rec.a (scanExp seats depth UseRead rec.b acc)

        RawCmp rec ->
            scanExp seats depth UseRead rec.a (scanExp seats depth UseRead rec.b acc)

        RawFltBin rec ->
            scanExp seats depth UseRead rec.a (scanExp seats depth UseRead rec.b acc)

        RawFltCmp rec ->
            scanExp seats depth UseRead rec.a (scanExp seats depth UseRead rec.b acc)

        RawUn rec ->
            scanExp seats depth UseRead rec.v acc

        RawIToF e ->
            scanExp seats depth UseRead e acc

        RawLoadFlt e ->
            scanExp seats depth UseRead e acc

        WithRoots rec ->
            scanExp seats depth UseReturned rec.body acc

        RawDataAddr _ ->
            acc

        RawCStr _ ->
            acc

        RawSym _ ->
            acc

        RawAllocN _ ->
            acc


scanArgs : Dict String CtorSeat -> Int -> String -> Scan -> List Exp -> Scan
scanArgs seats depth key acc args =
    List.indexedMap (\i e -> ( i, e )) args
        |> List.foldl (\( i, e ) a -> scanExp seats depth (UseArg key i) e a) acc


-- ============================ RULE C1'S SHAPE (U3) ============================
-- The spine rebuild, matched EXACTLY on the Ir the surface writes it as:
--
--     f … p … =
--         case p of
--             []      -> base
--             x :: xs -> cons head (f … xs …)
--
-- Two alts, in any order; the cons alt's body is the `cons` PRIM with the
-- SELF call as its tail argument; every other argument of that self call is the
-- parameter in that position, and the spine position carries the cons alt's own
-- tail binder.  Anything else (a guard, a third alt, an extra call in between,
-- a different callee, a re-ordered argument list) is NOT this shape: the rule
-- refuses rather than generalises, because a wrong spine match is a wrong VALUE.


consRebuild : String -> List Int -> Int -> List Alt -> Bool
consRebuild selfKey params spineId alts =
    case alts of
        [ a1, a2 ] ->
            if emptyAlt a1 && consAltOk selfKey params spineId a2 then
                True

            else if emptyAlt a2 && consAltOk selfKey params spineId a1 then
                True

            else
                False

        _ ->
            False


emptyAlt : Alt -> Bool
emptyAlt alt =
    case alt.matches of
        [ MEmpty [] ] ->
            List.isEmpty alt.binds

        _ ->
            False


{-| The cons alt of RULE C1's shape: `MCons []`, exactly the two binds
`x -> [HdStep]` and `xs -> [TlStep]`, and a body that is
`cons <head> (SELF … xs …)`.
-}
consAltOk : String -> List Int -> Int -> Alt -> Bool
consAltOk selfKey params spineId alt =
    case alt.matches of
        [ MCons [] ] ->
            case ( bindAt [ HdStep ] alt.binds, bindAt [ TlStep ] alt.binds ) of
                ( Just _, Just tailId ) ->
                    case alt.body of
                        PrimApp prim ->
                            if prim.prim /= "cons" then
                                False

                            else
                                case prim.args of
                                    [ _, recCall ] ->
                                        selfCallOk selfKey params spineId tailId recCall

                                    _ ->
                                        False

                        _ ->
                            False

                _ ->
                    False

        _ ->
            False


bindAt : List Step -> List ( Binder, ValuePath ) -> Maybe Int
bindAt steps binds =
    case binds of
        [] ->
            Nothing

        ( b, path ) :: rest ->
            case path of
                VPath steps2 ->
                    if sameSteps steps steps2 then
                        Just b.id

                    else
                        bindAt steps rest

                VField _ _ ->
                    bindAt steps rest


sameSteps : List Step -> List Step -> Bool
sameSteps a b =
    case ( a, b ) of
        ( [], [] ) ->
            True

        ( HdStep :: ra, HdStep :: rb ) ->
            sameSteps ra rb

        ( TlStep :: ra, TlStep :: rb ) ->
            sameSteps ra rb

        ( FstStep :: ra, FstStep :: rb ) ->
            sameSteps ra rb

        ( SndStep :: ra, SndStep :: rb ) ->
            sameSteps ra rb

        ( IdxStep x :: ra, IdxStep y :: rb ) ->
            x == y && sameSteps ra rb

        _ ->
            False


{-| The recursive call: saturated, the same defun, and ITS SPINE ARGUMENT IS
THE CONS ALT'S OWN TAIL BINDER — the one thing that makes "the result is the
relinked spine of `rest`" true.

THE OTHER ARGUMENTS ARE NOT CONSTRAINED.  They cannot change WHICH list the
recursion walks, and the lifted body passes them through unchanged, so a
transformed one (`takeN (n - 1) rest`) is exactly as sound as a bare
thread-through (`myAppend rest ys`) — MEASURED: `Prelude.take` was refused as a
seat by the strict form and is a seat now.
-}
selfCallOk : String -> List Int -> Int -> Int -> Exp -> Bool
selfCallOk selfKey params spineId tailId recCall =
    case recCall of
        App app ->
            case app.fn of
                GRef g ->
                    if g.key /= selfKey then
                        False

                    else if List.length app.args /= List.length params then
                        False

                    else
                        case nth spineId app.args of
                            Just (Var aid) ->
                                aid == tailId

                            _ ->
                                False

                _ ->
                    False

        _ ->
            False


{-| Shape (B)'s pre-check: does this `case` take apart a constructor call
directly?  If so the rewrite walk must run on the defun even when it has no
candidate binder.
-}
markDirect : Dict String CtorSeat -> Exp -> Scan -> Scan
markDirect seats scrutinee acc =
    case ctorOf seats scrutinee of
        Just _ ->
            { acc | direct = True }

        Nothing ->
            acc


scanLetBinder : Dict String CtorSeat -> Int -> LetBinder -> Scan -> Scan
scanLetBinder seats depth binder acc =
    case binder of
        LetBind bind ->
            -- `let y = x` is a FRAME-SLOT copy, not a heap store, but it
            -- launders the value into another binder whose fate this pass does
            -- not follow: conservative, so `UseEscape` (counted in `unknown`).
            --
            -- RULE E-CTOR'S LEFT-HAND SIDE is recorded HERE: a binder whose
            -- value is a SATURATED call to a constructor seat is a constructor
            -- cell, and the use table decides whether it is a candidate
            -- (`uses == one scrutinee`).
            let
                acc1 =
                    scanExp seats depth UseEscape bind.value acc

                acc2 =
                    { acc1
                        | binds = Dict.insert bind.binder.id bind.value acc1.binds
                        , maxId = max acc1.maxId bind.binder.id
                    }
            in
            case ctorOf seats bind.value of
                Just ctor ->
                    { acc2 | builds = Dict.insert bind.binder.id ctor acc2.builds }

                Nothing ->
                    acc2

        LetDestruct destr ->
            scanExp seats depth UseRead destr.value
                (List.foldl addDestruct
                    { acc
                        | destruct = Set.insert destr.scrutId.id acc.destruct
                        , maxId = max acc.maxId destr.scrutId.id
                    }
                    (List.map Tuple.first destr.binds)
                )


scanAlt : Dict String CtorSeat -> Int -> UseClass -> Alt -> Scan -> Scan
scanAlt seats depth cls alt acc =
    scanExp seats depth cls alt.body (List.foldl addDestruct acc (List.map Tuple.first alt.binds))


addDestruct : Binder -> Scan -> Scan
addDestruct b acc =
    { acc | destruct = Set.insert b.id acc.destruct, maxId = max acc.maxId b.id }


noteUse : Int -> Use -> Scan -> Scan
noteUse id use acc =
    { acc | uses = Dict.update id (addTo use) acc.uses, maxId = max acc.maxId id }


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

            UseScrutinee ->
                acc

            UseProjection ->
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


{-| What the counters need from the whole program (U3): the seat table
(X-CTOR's alias test), the fixed-point summaries, every call site grouped by
CALLEE (X-CTOR reads a defun's callers) and the spine seats (C1's call sites).
-}
type alias CountEnv =
    { seats : Dict String CtorSeat
    , summaries : Dict String Summary
    , callers : Dict String (List CallSite)
    , spines : Dict String SpineSeat
    }


countAll : CountEnv -> Dict String Analysed -> Counts -> Counts
countAll env analysed counts0 =
    Dict.foldl (countDefun env) counts0 analysed


countDefun : CountEnv -> String -> Analysed -> Counts -> Counts
countDefun env key a counts0 =
    let
        summaries =
            env.summaries

        acc1 =
            List.foldl (countBinder summaries a.scan.destruct) counts0 (Dict.toList a.scan.uses)

        -- RULE E-CTOR'S POOL, counted from the SCAN: every binder whose value
        -- is a constructor cell.  (`elided`/`denied` come from the REWRITE,
        -- which is the only place that knows which candidate fired.)
        acc2 =
            { acc1 | ctorBuilds = acc1.ctorBuilds + Dict.size a.scan.builds }

        -- U3: X-CTOR's pool — this defun's RESULT is a cell and EVERY call site
        -- takes that cell apart.  `retCasedAlias` is the part of the pool the
        -- SEAT TABLE can cover with no new transform.
        acc3 =
            if resultIsCtorCell env.seats a then
                case Dict.get key env.callers of
                    Just sites ->
                        if everyCallCased sites then
                            { acc2
                                | retCased = acc2.retCased + 1
                                , retCasedAt =
                                    if acc2.retCasedAt == "" then
                                        key

                                    else
                                        acc2.retCasedAt
                                , retCasedAlias =
                                    acc2.retCasedAlias
                                        + (if isCtorAlias env.seats a then
                                            1

                                           else
                                            0
                                          )
                            }

                        else
                            acc2

                    Nothing ->
                        acc2

            else
                acc2

        -- U3: C1's call sites, counted from THIS defun's scan (the caller side).
        acc4 =
            List.foldl (countSpineSite env key a) acc3 a.scan.calls

        acc5 =
            if Dict.member key env.spines then
                { acc4 | spineSeats = acc4.spineSeats + 1 }

            else
                acc4
    in
    case Dict.get key summaries of
        Nothing ->
            acc5

        Just s ->
            { acc5 | affineParams = acc5.affineParams + countAffine s.params }


{-| A SPINE SEAT: the parameter index RULE C1's shape was found on, and the
defun's arity (the call site must be saturated for the shape to mean anything).
One spine parameter only — a defun with two is refused, because the lifted
variant is per-PARAMETER and this pass lifts one.
-}
type alias SpineSeat =
    { k : Int
    , arity : Int
    }


spineSeatMap : Dict String Analysed -> Dict String SpineSeat
spineSeatMap analysed =
    Dict.foldl
        (\key a acc ->
            case Set.toList a.scan.spines of
                [ k ] ->
                    -- ONE spine parameter, and it must be SINGLE-USE: the
                    -- rewrite mutates the spine, so any other read of it in the
                    -- same body could observe the mutation.
                    if singleUse a.scan k then
                        Dict.insert key { k = k, arity = List.length a.lam.params } acc

                    else
                        acc

                _ ->
                    acc
        )
        Dict.empty
        analysed


callerIndex : Dict String Analysed -> Dict String (List CallSite)
callerIndex analysed =
    Dict.foldl
        (\_ a acc -> List.foldl (\c d -> Dict.update c.key (addCall c) d) acc a.scan.calls)
        Dict.empty
        analysed


addCall : CallSite -> Maybe (List CallSite) -> Maybe (List CallSite)
addCall site maybe =
    case maybe of
        Just prev ->
            Just (site :: prev)

        Nothing ->
            Just [ site ]


{-| A defun whose RESULT is a constructor cell: its body IS the cell (a `Con`,
or a saturated call to a seat — the two shapes `ctorOf` names).
-}
resultIsCtorCell : Dict String CtorSeat -> Analysed -> Bool
resultIsCtorCell seats a =
    case ctorOf seats a.lam.body of
        Just _ ->
            True

        Nothing ->
            False


{-| EVERY call site consumes the returned cell in a `case` scrutinee or a
projection — the cross-function half of RULE E-CTOR's premise.
-}
everyCallCased : List CallSite -> Bool
everyCallCased sites =
    List.isEmpty sites
        || List.all (\site -> site.depth == 0 && consumesCell site.ctx) sites


consumesCell : UseClass -> Bool
consumesCell cls =
    case cls of
        UseScrutinee ->
            True

        UseProjection ->
            True

        _ ->
            False


{-| The defun IS a constructor seat under another name: its body is a SATURATED
call to a seat over its own parameters in order.  Extending the seat table over
these makes the existing E-CTOR rewrite fire at their call sites — no new
transform, no new premise.
-}
isCtorAlias : Dict String CtorSeat -> Analysed -> Bool
isCtorAlias seats a =
    case a.lam.body of
        App app ->
            case app.fn of
                GRef g ->
                    case Dict.get g.key seats of
                        Just seat ->
                            List.length app.args == seat.arity
                                && sameParams (List.map (\b -> b.id) a.lam.params) app.args

                        Nothing ->
                            False

                _ ->
                    False

        _ ->
            False


sameParams : List Int -> List Exp -> Bool
sameParams ids args =
    case ( ids, args ) of
        ( [], [] ) ->
            True

        ( id :: rest, arg :: argRest ) ->
            case arg of
                Var aid ->
                    aid == id && sameParams rest argRest

                _ ->
                    False

        _ ->
            False


{-| One call site into a spine seat, classified by WHY its spine argument is
dead there.  `ArgParam` is counted and NOT claimed: proving a caller's own
parameter dead needs whole-program ownership, which this pass does not assert.
-}
type ArgKind
    = ArgFresh
    | ArgLocal
    | ArgParam
    | ArgShared


countSpineSite : CountEnv -> String -> Analysed -> CallSite -> Counts -> Counts
countSpineSite env key caller site counts0 =
    if site.key == key then
        -- THE SEAT'S OWN RECURSIVE CALL is not a call site of the rule: the
        -- lifted variant handles it by construction (the tail of the spine is
        -- the spine), so counting it as a refused argument would read as a
        -- population the rule declined.
        counts0

    else
        countSpineSite1 env caller site counts0


countSpineSite1 : CountEnv -> Analysed -> CallSite -> Counts -> Counts
countSpineSite1 env caller site counts0 =
    case Dict.get site.key env.spines of
        Nothing ->
            counts0

        Just seat ->
            if List.length site.args /= seat.arity then
                counts0

            else
                case nth seat.k site.args of
                    Just arg ->
                        let
                            acc1 =
                                { counts0 | spineSites = counts0.spineSites + 1 }
                        in
                        case classifySpineArg caller arg of
                            ArgFresh ->
                                { acc1 | spineFresh = acc1.spineFresh + 1 }

                            ArgLocal ->
                                { acc1 | spineLocal = acc1.spineLocal + 1 }

                            ArgParam ->
                                { acc1 | spineParam = acc1.spineParam + 1 }

                            ArgShared ->
                                { acc1 | spineShared = acc1.spineShared + 1 }

                    Nothing ->
                        counts0


classifySpineArg : Analysed -> Exp -> ArgKind
classifySpineArg caller arg =
    classifySpineArgAt caller.scan.uses caller.scan.destruct caller.scan.params caller.scan.binds arg


{-| A binder with EXACTLY ONE static use, at the defun's own depth (a capture is
a second life for the value, so a depth >= 1 use is not a single use here).
-}
singleUse : Scan -> Int -> Bool
singleUse scan id =
    case Dict.get id scan.uses of
        Just [ use ] ->
            use.depth == 0

        _ ->
            False


{-| A LIST BUILT ENTIRELY HERE: a literal (whose desugar ends in `emptylist`), a
`cons` whose tail is one of these, or the empty list itself.  THE TAIL IS WHAT
MATTERS — the rewrite walks the WHOLE spine, so `1 :: shared` is NOT fresh: the
walk would relink the shared tail's cells.  A constructor cell, a tuple, a
record or a call result is not a fresh LIST and is refused.
-}
freshList : Exp -> Bool
freshList arg =
    case arg of
        ListLit _ ->
            True

        PrimApp prim ->
            if prim.prim == "emptylist" then
                True

            else if prim.prim /= "cons" then
                False

            else
                case prim.args of
                    [ _, tail ] ->
                        freshList tail

                    _ ->
                        False

        _ ->
            False


{-| A binder is an E-CTOR candidate when its value is a constructor cell AND its
ONE static use is a `case` scrutinee at the defun's own depth.  A second use, a
capture (depth >= 1) and any other shape is not a candidate — those keep the
cell, which is today's behaviour.  (`candidateMap` is the same predicate the
rewrite uses, so the count and the rewrite cannot drift apart.)
-}
countCandidates : Scan -> Int
countCandidates scan =
    Dict.size (candidateMap scan)


isScrutineeUse : UseClass -> Bool
isScrutineeUse cls =
    case cls of
        UseScrutinee ->
            True

        _ ->
            False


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

            UseScrutinee ->
                counts0

            UseProjection ->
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


-- ============================ RULE E-CTOR (THE REWRITE) ============================
-- One walk per defun, and only for a defun that HAS a candidate: the rewrite is
-- a pure Ir-to-Ir transform (no new binder, no new node shape, no new heap
-- object), so `Lower` needs no change and the val arm is untouched by
-- construction (`QbeModule` gates the call on `flags.wordVal && flags.affine`).
--
-- WHY A LET-BINDER AND NOT A SUBSTITUTION: the pattern's binders are spliced in
-- as `let p = arg` bindings, so the value flows through the SAME frame-slot
-- mechanism every other `let` uses.  Nothing is copied, nothing is re-ordered,
-- and no expression is duplicated (duplication is how a substitution pass
-- multiplies work and changes evaluation counts).


type alias Rw =
    { exp : Exp
    , used : Set Int
    , n : Int
    }


-- The identity answer: this node holds no candidate use.
noRw : Exp -> Rw
noRw exp =
    { exp = exp, used = Set.empty, n = 0 }


{-| What a rewrite walk needs: THIS defun's candidates (binder id → the cell it
builds) and the program's constructor seats (so a `case` directly on a
constructor call — no binder at all — is recognised too).
-}
type alias RwCtx =
    { cands : Dict Int Ctor
    , seats : Dict String CtorSeat
    , lifts : Dict String String -- U3/C1: callee key -> the lifted `affine$` key
    , spines : Dict String SpineSeat
    , uses : Dict Int (List Use) -- THE CALLER's use table (C1's argument test)
    , destruct : Set Int
    , params : List Int
    , binds : Dict Int Exp
    , spineLift : Maybe SpineLift -- set ONLY while building a lifted body
    , nextId : Int -- fresh binder ids for the lifted body
    }


{-| The one case a LIFTED body rewrites: the spine parameter and the key its own
recursive call must name.
-}
type alias SpineLift =
    { param : Int
    , key : String
    }


{-| What one defun's rewrite produced: `elided` counts EVERY cell removed
(shape A and shape B); `denied` counts the candidates that kept theirs.  The two
are counted apart because a shape-B elision consumes no binder and would
otherwise make `denied` negative.  `elidedCons` counts C1's spine rewrites at
this defun's call sites.
-}
type alias RwResult =
    { elided : Int
    , denied : Int
    , elidedCons : Int
    }


rewriteDefun : Dict String CtorSeat -> Dict String Analysed -> Dict String SpineSeat -> Dict String String -> Defun -> ( Defun, RwResult )
rewriteDefun seats analysed spines lifts d =
    case Dict.get d.key analysed of
        Nothing ->
            ( d, { elided = 0, denied = 0, elidedCons = 0 } )

        Just a ->
            let
                ctx =
                    { cands = candidateMap a.scan
                    , seats = seats
                    , lifts = lifts
                    , spines = spines
                    , uses = a.scan.uses
                    , destruct = a.scan.destruct
                    , params = a.scan.params
                    , binds = a.scan.binds
                    , spineLift = Nothing
                    , nextId = a.scan.maxId + 1
                    }
            in
            if Dict.size ctx.cands == 0 && not a.scan.direct && not (List.any (firesAt ctx) a.scan.calls) then
                -- NO CANDIDATE: the defun is returned BY IDENTITY, so the walk
                -- costs nothing on the (overwhelming) majority of defuns.
                ( d, { elided = 0, denied = 0, elidedCons = 0 } )

            else
                let
                    rw =
                        rwExp ctx a.lam.body
                in
                ( { d | value = Lam { params = a.lam.params, body = rw.exp } }
                , { elided = rw.n
                  , denied = Dict.size ctx.cands - Set.size rw.used
                  , elidedCons = countFiring ctx a.scan.calls
                  }
                )


{-| Does this call site fire RULE C1?  The callee must be a spine seat, the call
saturated, and the spine argument a value this frame OWNS (a fresh list, or a
`let`-bound fresh list read exactly once).
-}
firesAt : RwCtx -> CallSite -> Bool
firesAt ctx site =
    if Dict.member site.key ctx.lifts then
        spineFires ctx.spines ctx.uses ctx.destruct ctx.params ctx.binds site

    else
        False


{-| The C1 call-site test, over the caller's scan fields directly — the ONE
predicate the lift table, the counter and the rewrite all read, so they cannot
drift apart.
-}
spineFires : Dict String SpineSeat -> Dict Int (List Use) -> Set Int -> List Int -> Dict Int Exp -> CallSite -> Bool
spineFires spines uses destruct params binds site =
    case Dict.get site.key spines of
        Just seat ->
            if List.length site.args /= seat.arity then
                False

            else
                case nth seat.k site.args of
                    Just arg ->
                        firingKind (classifySpineArgAt uses destruct params binds arg)

                    Nothing ->
                        False

        Nothing ->
            False


firingKind : ArgKind -> Bool
firingKind kind =
    case kind of
        ArgFresh ->
            True

        ArgLocal ->
            True

        _ ->
            False


countFiring : RwCtx -> List CallSite -> Int
countFiring ctx sites =
    List.length (List.filter (firesAt ctx) sites)


{-| The same test as `classifySpineArg`, over the caller's scan fields directly,
so the REWRITE and the COUNTER cannot drift apart.
-}
classifySpineArgAt : Dict Int (List Use) -> Set Int -> List Int -> Dict Int Exp -> Exp -> ArgKind
classifySpineArgAt uses destruct params binds arg =
    case arg of
        Var id ->
            if Set.member id destruct then
                ArgShared

            else
                case Dict.get id uses of
                    Just [ use ] ->
                        if use.depth /= 0 then
                            ArgShared

                        else if List.member id params then
                            ArgParam

                        else
                            case Dict.get id binds of
                                Just value ->
                                    if freshList value then
                                        ArgLocal

                                    else
                                        ArgShared

                                Nothing ->
                                    ArgShared

                    _ ->
                        ArgShared

        _ ->
            if freshList arg then
                ArgFresh

            else
                ArgShared


candidateMap : Scan -> Dict Int Ctor
candidateMap scan =
    Dict.filter (\id _ -> isCandidate scan id) scan.builds


isCandidate : Scan -> Int -> Bool
isCandidate scan id =
    case Dict.get id scan.uses of
        Just [ use ] ->
            use.depth == 0 && isScrutineeUse use.cls

        _ ->
            False


rwExp : RwCtx -> Exp -> Rw
rwExp ctx exp =
    case exp of
        Lit _ ->
            noRw exp

        Var _ ->
            noRw exp

        GRef _ ->
            noRw exp

        StreamRef _ ->
            noRw exp

        Break ->
            noRw exp

        Continue ->
            noRw exp

        -- NOT DESCENDED, ON PURPOSE.  A raw node is the runtime's own seat, and
        -- a `case` inside one is not a shape this rule has been argued over;
        -- returning the node unchanged can only MISS an elision (the binder it
        -- would have consumed is not in `used`, so it keeps its cell), never
        -- break one.  The scan still counts the uses inside it.
        Unsafe _ ->
            noRw exp

        Lam lam ->
            let
                inner =
                    rwExp ctx lam.body
            in
            { exp = Lam { params = lam.params, body = inner.exp }, used = inner.used, n = inner.n }

        NoTail inner ->
            let
                r =
                    rwExp ctx inner
            in
            { exp = NoTail r.exp, used = r.used, n = r.n }

        App app ->
            let
                fnR =
                    rwExp ctx app.fn

                argsR =
                    rwExps ctx app.args

                key =
                    calleeKey app.fn

                site =
                    { key = key, args = app.args, ctx = UseRead, depth = 0 }

                -- RULE C1 AT THE CALL SITE: the argument list is unchanged —
                -- only the CALLEE changes, to the lifted variant that relinks
                -- the spine instead of copying it.
                fn2 =
                    if key /= "" && firesAt ctx site then
                        case Dict.get key ctx.lifts of
                            Just lifted ->
                                GRef { key = lifted, force = gRefForce app.fn }

                            Nothing ->
                                fnR.exp

                    else
                        fnR.exp
            in
            { exp = App { fn = fn2, args = argsR.exp }, used = Set.union fnR.used argsR.used, n = fnR.n + argsR.n }

        PrimApp prim ->
            let
                argsR =
                    rwExps ctx prim.args
            in
            { exp = PrimApp { prim = prim.prim, args = argsR.exp }, used = argsR.used, n = argsR.n }

        Let block ->
            let
                bindersR =
                    rwLetBinders ctx block.binders

                bodyR =
                    rwExp ctx block.body

                used =
                    Set.union bindersR.used bodyR.used

                kept =
                    List.filter (\b -> not (binderElided used b)) bindersR.binders
            in
            if List.isEmpty kept then
                { exp = bodyR.exp, used = used, n = bindersR.n + bodyR.n }

            else
                { exp = Let { binders = kept, body = bodyR.exp }, used = used, n = bindersR.n + bodyR.n }

        Case branch ->
            -- RULE C1'S LIFTED BODY (U3) is built with THIS walk: the one
            -- `case` on the spine parameter becomes the in-place relink, and
            -- everything else is copied unchanged.
            case ctx.spineLift of
                Just lift ->
                    case spineCaseRewrite ctx lift branch of
                        Just rewritten ->
                            { exp = rewritten, used = Set.empty, n = 0 }

                        Nothing ->
                            rwCase ctx branch

                Nothing ->
                    rwCaseEctor ctx branch

        Con con ->
            let
                argsR =
                    rwExps ctx con.args
            in
            { exp = Con { tag = con.tag, args = argsR.exp }, used = argsR.used, n = argsR.n }

        Tup es ->
            let
                r =
                    rwExps ctx es
            in
            { exp = Tup r.exp, used = r.used, n = r.n }

        RecordLit fields ->
            let
                r =
                    rwFields ctx fields
            in
            { exp = RecordLit r.exp, used = r.used, n = r.n }

        RecordGet inner field ->
            let
                r =
                    rwExp ctx inner
            in
            { exp = RecordGet r.exp field, used = r.used, n = r.n }

        RecordUpdate up ->
            let
                baseR =
                    rwExp ctx up.base

                updatesR =
                    rwFields ctx up.updates
            in
            { exp = RecordUpdate { base = baseR.exp, updates = updatesR.exp }
            , used = Set.union baseR.used updatesR.used
            , n = baseR.n + updatesR.n
            }

        ListLit es ->
            let
                r =
                    rwExps ctx es
            in
            { exp = ListLit r.exp, used = r.used, n = r.n }

        If block ->
            let
                condR =
                    rwExp ctx block.cond

                thenR =
                    rwExp ctx block.thenBranch

                elseR =
                    rwExp ctx block.elseBranch
            in
            { exp = If { cond = condR.exp, thenBranch = thenR.exp, elseBranch = elseR.exp, falseLabel = block.falseLabel, endLabel = block.endLabel }
            , used = Set.union condR.used (Set.union thenR.used elseR.used)
            , n = condR.n + thenR.n + elseR.n
            }

        ShortAnd block ->
            rwShort (\l r -> ShortAnd { left = l, right = r, falseLabel = block.falseLabel, endLabel = block.endLabel }) ctx block.left block.right

        ShortOr block ->
            rwShort (\l r -> ShortOr { left = l, right = r, falseLabel = block.falseLabel, endLabel = block.endLabel }) ctx block.left block.right

        NotEqual block ->
            rwShort (\l r -> NotEqual { left = l, right = r, falseLabel = block.falseLabel, endLabel = block.endLabel }) ctx block.left block.right

        Loop block ->
            let
                condR =
                    rwExp ctx block.cond

                bodyR =
                    rwExp ctx block.body
            in
            { exp = Loop { cond = condR.exp, body = bodyR.exp }, used = Set.union condR.used bodyR.used, n = condR.n + bodyR.n }


{-| THE ELISION ITSELF: the taken alt's body, with its pattern binders spliced in
front as `let p = arg` bindings — and no `case`, no cell, no tag test.  The
binders are the pattern's OWN binders, so no fresh id is minted (ids are unique
within a defun, and the cell's binder and the case's scrutinee binder simply
stop being used).
-}
spliceAlt : RwCtx -> List LetBinder -> Exp -> Set Int -> Rw
spliceAlt ctx binds altBody used =
    let
        inner =
            rwExp ctx altBody
    in
    { exp =
        if List.isEmpty binds then
            inner.exp

        else
            Let { binders = binds, body = inner.exp }
    , used = Set.union used inner.used
    , n = inner.n + 1
    }


rwShort : (Exp -> Exp -> Exp) -> RwCtx -> Exp -> Exp -> Rw
rwShort build ctx left right =
    let
        leftR =
            rwExp ctx left

        rightR =
            rwExp ctx right
    in
    { exp = build leftR.exp rightR.exp, used = Set.union leftR.used rightR.used, n = leftR.n + rightR.n }


rwExps : RwCtx -> List Exp -> { exp : List Exp, used : Set Int, n : Int }
rwExps ctx es =
    case es of
        [] ->
            { exp = [], used = Set.empty, n = 0 }

        e :: rest ->
            let
                head =
                    rwExp ctx e

                tailR =
                    rwExps ctx rest
            in
            { exp = head.exp :: tailR.exp, used = Set.union head.used tailR.used, n = head.n + tailR.n }


rwFields : RwCtx -> List ( String, Exp ) -> { exp : List ( String, Exp ), used : Set Int, n : Int }
rwFields ctx fields =
    case fields of
        [] ->
            { exp = [], used = Set.empty, n = 0 }

        ( name, e ) :: rest ->
            let
                head =
                    rwExp ctx e

                tailR =
                    rwFields ctx rest
            in
            { exp = ( name, head.exp ) :: tailR.exp, used = Set.union head.used tailR.used, n = head.n + tailR.n }


rwLetBinders : RwCtx -> List LetBinder -> { binders : List LetBinder, used : Set Int, n : Int }
rwLetBinders ctx binders =
    case binders of
        [] ->
            { binders = [], used = Set.empty, n = 0 }

        binder :: rest ->
            let
                tailR =
                    rwLetBinders ctx rest

                head =
                    rwLetBinder ctx binder
            in
            { binders = head.exp :: tailR.binders
            , used = Set.union head.used tailR.used
            , n = head.n + tailR.n
            }


rwLetBinder : RwCtx -> LetBinder -> { exp : LetBinder, used : Set Int, n : Int }
rwLetBinder ctx binder =
    case binder of
        LetBind bind ->
            let
                r =
                    rwExp ctx bind.value
            in
            { exp = LetBind { binder = bind.binder, value = r.exp }, used = r.used, n = r.n }

        LetDestruct destr ->
            let
                r =
                    rwExp ctx destr.value
            in
            { exp = LetDestruct { scrutId = destr.scrutId, value = r.exp, matches = destr.matches, binds = destr.binds, badLabel = destr.badLabel, okLabel = destr.okLabel }
            , used = r.used
            , n = r.n
            }


binderElided : Set Int -> LetBinder -> Bool
binderElided used binder =
    case binder of
        LetBind bind ->
            Set.member bind.binder.id used

        LetDestruct _ ->
            False


{-| RULE E-CTOR's two shapes, one rule.  (B) the scrutinee IS a constructor call
— `case (Box x) of …` — needs no use count at all: the cell is built for this
`case` and nothing else.  (A) the scrutinee is a binder whose value is one and
whose ONLY use is this scrutinee.
-}
rwCaseEctor : RwCtx -> { scrutinee : Exp, scrutId : Binder, alts : List Alt, endLabel : String } -> Rw
rwCaseEctor ctx branch =
    case ctorOf ctx.seats branch.scrutinee of
        Just ctor ->
            case selectAlt ctor branch.alts of
                Just ( binds, altBody ) ->
                    spliceAlt ctx binds altBody Set.empty

                Nothing ->
                    rwCase ctx branch

        Nothing ->
            case branch.scrutinee of
                Var id ->
                    case Dict.get id ctx.cands of
                        Just ctor ->
                            case selectAlt ctor branch.alts of
                                Just ( binds, altBody ) ->
                                    spliceAlt ctx binds altBody (Set.singleton id)

                                Nothing ->
                                    rwCase ctx branch

                        Nothing ->
                            rwCase ctx branch

                _ ->
                    rwCase ctx branch


-- ============================ RULE C1 (THE REWRITE) ============================
-- The lifted body's ONE rewrite: inside `f … p …`, the `case p of …` becomes
--
--     case p of
--         []      -> base
--         x :: xs ->
--             let v = head                        -- only when head ≠ x
--                 r = f$LIFT … xs …               -- the SAME self call, lifted
--                 s1 = vecstore(vecbody p, 1, r)  -- relink the cdr to the rest
--                 s2 = vecstore(vecbody p, 0, v)  -- and the head, in place
--             in p
--
-- WHY IT IS RIGHT: the recursion returns either `xs` itself (the tail cell,
-- relinked in place — so storing it back is a no-op store) or `base` (when `xs`
-- is empty — so the store is exactly the relink the copying body would have
-- made).  The result is the SAME list the copying body returned, built out of
-- p's own cells.  The stores go through the runtime's ONE barrier seam
-- (`RawVecStore` -> `Rt.vecStoreYoung`/`Plain`, Lower's seat), so the young-arm
-- write barrier fires; every value stored is a FRAME SLOT (`Var`), so no
-- allocation can move p between the body read and the store (the re-read rule,
-- runtime.mid:8468); and the object mutated is an ordinary scanned code-4 cell,
-- never a raw word.
--
-- WHY `head` IS EVALUATED FIRST, INTO `v`: the original `cons head (SELF …)`
-- evaluates head before the recursive call, and the rewrite keeps that order.
-- Storing `Var v` rather than the expression is what keeps the vecbody read and
-- the store adjacent with no allocating call between them.
--
-- WHAT IT REFUSES: a case that is not on the spine parameter, an alt set that is
-- not exactly `[]` + `x :: xs`, a cons alt whose body is not `cons head (SELF
-- … xs …)`, and a defun whose spine parameter has any other use.  Every refusal
-- leaves the copying body in place — today's behaviour.


spineCaseRewrite : RwCtx -> SpineLift -> { scrutinee : Exp, scrutId : Binder, alts : List Alt, endLabel : String } -> Maybe Exp
spineCaseRewrite ctx lift branch =
    case branch.scrutinee of
        Var id ->
            if id /= lift.param then
                Nothing

            else
                case oneConsOneEmpty branch.alts of
                    Just consA ->
                        Maybe.map
                            (\newBody ->
                                Case
                                    { scrutinee = branch.scrutinee
                                    , scrutId = branch.scrutId
                                    , alts = List.map (\a -> if isConsAlt a then { a | body = newBody } else a) branch.alts
                                    , endLabel = branch.endLabel
                                    }
                            )
                            (inPlaceBody ctx lift consA)

                    Nothing ->
                        Nothing

        _ ->
            Nothing


oneConsOneEmpty : List Alt -> Maybe Alt
oneConsOneEmpty alts =
    case alts of
        [ a1, a2 ] ->
            if emptyAlt a1 && isConsAlt a2 then
                Just a2

            else if emptyAlt a2 && isConsAlt a1 then
                Just a1

            else
                Nothing

        _ ->
            Nothing


isConsAlt : Alt -> Bool
isConsAlt alt =
    case alt.matches of
        [ MCons [] ] ->
            True

        _ ->
            False


inPlaceBody : RwCtx -> SpineLift -> Alt -> Maybe Exp
inPlaceBody ctx lift alt =
    case ( bindAt [ HdStep ] alt.binds, bindAt [ TlStep ] alt.binds ) of
        ( Just headId, Just _ ) ->
            case alt.body of
                PrimApp prim ->
                    if prim.prim /= "cons" then
                        Nothing

                    else
                        case prim.args of
                            [ head, recCall ] ->
                                case recCall of
                                    App app ->
                                        case app.fn of
                                            GRef g ->
                                                Just (relink ctx lift headId head (App { fn = GRef { key = lift.key, force = g.force }, args = app.args }))

                                            _ ->
                                                Nothing

                                    _ ->
                                        Nothing

                            _ ->
                                Nothing

                _ ->
                    Nothing

        _ ->
            Nothing


relink : RwCtx -> SpineLift -> Int -> Exp -> Exp -> Exp
relink ctx lift headId head recCall =
    let
        pId =
            lift.param

        headIsPattern =
            case head of
                Var hid ->
                    hid == headId

                _ ->
                    False

        vB =
            ctx.nextId

        rB =
            ctx.nextId + 1

        s1B =
            ctx.nextId + 2

        s2B =
            ctx.nextId + 3

        body =
            Unsafe (RawVecBody { value = Var pId })

        vBind =
            LetBind { binder = { id = vB, name = "affv" }, value = head }

        rBind =
            LetBind { binder = { id = rB, name = "affr" }, value = recCall }

        cdrBind =
            LetBind
                { binder = { id = s1B, name = "affcdr" }
                , value = Unsafe (RawVecStore { vec = body, index = Lit (LNumber 1), value = Var rB })
                }

        hdBind =
            LetBind
                { binder = { id = s2B, name = "affhd" }
                , value = Unsafe (RawVecStore { vec = body, index = Lit (LNumber 0), value = Var vB })
                }

        binders =
            (if headIsPattern then
                []

             else
                [ vBind ]
            )
                ++ [ rBind, cdrBind ]
                ++ (if headIsPattern then
                        []

                    else
                        [ hdBind ]
                   )
    in
    Let { binders = binders, body = Var pId }


calleeKey : Exp -> String
calleeKey exp =
    case exp of
        GRef g ->
            g.key

        _ ->
            ""


gRefForce : Exp -> Bool
gRefForce exp =
    case exp of
        GRef g ->
            g.force

        _ ->
            False


{-| A case whose scrutinee is NOT a candidate: descend into every part and keep
it.  (`Case`'s record is rebuilt field by field because Elm has no way to update
a record through a pattern binding.)
-}
rwCase : RwCtx -> { scrutinee : Exp, scrutId : Binder, alts : List Alt, endLabel : String } -> Rw
rwCase ctx branch =
    let
        scrR =
            rwExp ctx branch.scrutinee

        altsR =
            rwAlts ctx branch.alts
    in
    { exp = Case { scrutinee = scrR.exp, scrutId = branch.scrutId, alts = altsR.exp, endLabel = branch.endLabel }
    , used = Set.union scrR.used altsR.used
    , n = scrR.n + altsR.n
    }


rwAlts : RwCtx -> List Alt -> { exp : List Alt, used : Set Int, n : Int }
rwAlts ctx alts =
    case alts of
        [] ->
            { exp = [], used = Set.empty, n = 0 }

        alt :: rest ->
            let
                bodyR =
                    rwExp ctx alt.body

                tailR =
                    rwAlts ctx rest
            in
            { exp =
                { kind = alt.kind
                , matches = alt.matches
                , binds = alt.binds
                , body = bodyR.exp
                , nextLabel = alt.nextLabel
                }
                    :: tailR.exp
            , used = Set.union bodyR.used tailR.used
            , n = bodyR.n + tailR.n
            }


-- ============================ WHICH ALT IS TAKEN ============================
-- The constructor is KNOWN, so the alt is decidable statically — and the
-- decision uses exactly the criterion the emitted tests use (a symbol's NAME),
-- so the alt selected here is the alt the runtime would have selected.
--
-- Three outcomes per alt:
--
--   * `Match` — this alt is taken: a wildcard `_` (no tests, no binds), or a
--     bare-constructor pattern (`[MVector [], MTagEq [IdxStep 0] tag]`) whose
--     tag IS the constructor's, with every bind at a top-level element
--     (`VPath [IdxStep k]`, k >= 1) reading a `Lit`/`Var` argument;
--   * `NoMatch` — a bare-constructor pattern whose tag is a DIFFERENT name:
--     provably not taken, so keep looking;
--   * `Unknown` — anything else (a nested pattern, a literal test, a variable
--     pattern that binds the cell itself, an argument this rule cannot
--     re-evaluate).  The WHOLE rewrite is refused: guessing an alt is how a
--     rewrite changes a program's value.


type AltDecision
    = AltMatch (List LetBinder)
    | AltNoMatch
    | AltUnknown


selectAlt : Ctor -> List Alt -> Maybe ( List LetBinder, Exp )
selectAlt ctor alts =
    if not (List.all isSimpleArg ctor.args) then
        -- AN ARGUMENT THE PATTERN DOES NOT BIND IS DROPPED, not moved: only a
        -- BOUND field becomes a `let`, so an unbound one would stop being
        -- evaluated at all.  `case Box (loop x) of Box _ -> 7` must not answer
        -- 7, so EVERY argument has to be a frame copy (a `Lit`/`Var`) before
        -- this case can be taken apart statically — `bindsFor` only checks the
        -- arguments a pattern binds, which is why the check is here and not
        -- there.  MEASURED (w304): without this guard the rule elided that
        -- program and it returned 7 where the base emit diverges.
        Nothing

    else
        case alts of
            [] ->
                -- No alt matches a KNOWN constructor: the case is non-exhaustive for
                -- this value, and today's program would raise at the case.  Leave it
                -- alone — the error path is the runtime's to report, not this pass's
                -- to remove.
                Nothing

            alt :: rest ->
                case classifyAlt ctor alt of
                    AltMatch binds ->
                        Just ( binds, alt.body )

                    AltNoMatch ->
                        selectAlt ctor rest

                    AltUnknown ->
                        Nothing


classifyAlt : Ctor -> Alt -> AltDecision
classifyAlt ctor alt =
    if List.isEmpty alt.matches then
        if List.isEmpty alt.binds then
            AltMatch []

        else
            -- a VARIABLE pattern (`case e of v -> …`): `v` is the cell itself,
            -- which is exactly the value this rule wants to stop building.
            AltUnknown

    else
        case alt.matches of
            [ MVector [], MTagEq [ IdxStep 0 ] tag ] ->
                if tag /= ctor.tag then
                    AltNoMatch

                else
                    case bindsFor ctor alt.binds of
                        Just binds ->
                            AltMatch binds

                        Nothing ->
                            AltUnknown

            _ ->
                AltUnknown


bindsFor : Ctor -> List ( Binder, ValuePath ) -> Maybe (List LetBinder)
bindsFor ctor binds =
    case binds of
        [] ->
            Just []

        ( b, path ) :: rest ->
            case path of
                VPath [ IdxStep k ] ->
                    if k < 1 then
                        Nothing

                    else
                        case nth (k - 1) ctor.args of
                            Just arg ->
                                if isSimpleArg arg then
                                    Maybe.map (\bs -> LetBind { binder = b, value = arg } :: bs) (bindsFor ctor rest)

                                else
                                    Nothing

                            Nothing ->
                                Nothing

                _ ->
                    Nothing


{-| The arguments the rewrite may move into the taken alt's block.  A literal or
a variable is a frame copy: it cannot diverge, cannot allocate and cannot run
an effect, so evaluating it only when the pattern binds it is unobservable.
Anything else — a call, a `case`, an aggregate — is refused, because the
original program evaluates it unconditionally and the rewrite would not.
-}
isSimpleArg : Exp -> Bool
isSimpleArg arg =
    case arg of
        Lit _ ->
            True

        Var _ ->
            True

        _ ->
            False


-- ============================ THE LIFT TABLE ============================


liftName : String -> String
liftName key =
    "affine$" ++ key ++ "$1"


{-| The seats that fire at least once, and the key their lifted variant takes.
A seat with no firing call site is NOT lifted: the program keeps today's code.
-}
liftTable : Dict String Analysed -> Dict String SpineSeat -> Dict String String
liftTable analysed spines =
    Dict.foldl
        (\_ a acc ->
            List.foldl
                (\site d ->
                    if spineFires spines a.scan.uses a.scan.destruct a.scan.params a.scan.binds site then
                        Dict.insert site.key (liftName site.key) d

                    else
                        d
                )
                acc
                a.scan.calls
        )
        Dict.empty
        analysed


{-| The lifted variant: the SAME parameters, the SAME body, and the one `case` on
the spine parameter rewritten to relink in place.  Built from the defun the
E-CTOR rewrite already produced, so an elision inside the seat is carried over.
-}
liftDefun : Dict String CtorSeat -> Dict String SpineSeat -> Dict String String -> Dict String Analysed -> Defun -> Maybe Defun
liftDefun seats spines lifts analysed d =
    case ( Dict.get d.key lifts, Dict.get d.key spines, Dict.get d.key analysed ) of
        ( Just liftedKey, Just seat, Just a ) ->
            case ( d.value, nth seat.k a.lam.params ) of
                ( Lam lam, Just pBinder ) ->
                    let
                        ctx =
                            { cands = Dict.empty
                            , seats = seats
                            , lifts = Dict.empty
                            , spines = Dict.empty
                            , uses = Dict.empty
                            , destruct = Set.empty
                            , params = []
                            , binds = Dict.empty
                            , spineLift = Just { param = pBinder.id, key = liftedKey }
                            , nextId = a.scan.maxId + 1
                            }

                        rw =
                            rwExp ctx lam.body
                    in
                    Just { key = liftedKey, value = Lam { params = lam.params, body = rw.exp } }

                _ ->
                    Nothing

        _ ->
            Nothing


-- ============================ THE NOTE LINE ============================
-- ONE line: `QbeModule.prependNote` prefixes a single `# `, so a newline here
-- would emit an unprefixed line and qbe would reject the module.  Empty when
-- nothing was analysed, so a hatch-on emit of an empty program stays identical.


noteLine : Counts -> String
noteLine c =
    if c.defuns == 0 then
        ""

    else
        ByteString.join " "
            [ "affine:"
            , "defuns=" ++ ByteString.fromInt c.defuns
            , "sites=" ++ ByteString.fromInt c.sites
            , "affineParams=" ++ ByteString.fromInt c.affineParams
            , "ctorCells=" ++ ByteString.fromInt c.ctorCells
            , "ctorBuilds=" ++ ByteString.fromInt c.ctorBuilds
            , "elided=" ++ ByteString.fromInt c.elided
            , "denied=" ++ ByteString.fromInt c.elidedDenied
            , "shared=" ++ ByteString.fromInt c.shared
            , "unknown=" ++ ByteString.fromInt c.unknown
            , "excluded="
                ++ "nested:"
                ++ ByteString.fromInt c.excludedNested
                ++ ",unsafe:"
                ++ ByteString.fromInt c.excludedUnsafe
                ++ ",nonlam:"
                ++ ByteString.fromInt c.excludedNonLam
                ++ ",destruct:"
                ++ ByteString.fromInt c.excludedDestruct
                ++ ",reserved:"
                ++ ByteString.fromInt c.excludedReserved
            , "edges=" ++ ByteString.fromInt c.edges
            , "sccs=" ++ ByteString.fromInt c.sccs
            , "retCased=" ++ ByteString.fromInt c.retCased
            , "retCasedAt=" ++ (if c.retCasedAt == "" then "-" else c.retCasedAt)
            , "retCasedAlias=" ++ ByteString.fromInt c.retCasedAlias
            , "spineSeats=" ++ ByteString.fromInt c.spineSeats
            , "spineSites=" ++ ByteString.fromInt c.spineSites
            , "spineArgs="
                ++ "fresh:"
                ++ ByteString.fromInt c.spineFresh
                ++ ",local:"
                ++ ByteString.fromInt c.spineLocal
                ++ ",param:"
                ++ ByteString.fromInt c.spineParam
                ++ ",shared:"
                ++ ByteString.fromInt c.spineShared
            , "elidedCons=" ++ ByteString.fromInt c.elidedCons
            ]
