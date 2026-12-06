module Mid.Qbe.Defunc exposing (Counts, Output, run, zeroCounts)

-- Mid.Qbe.Defunc — the DEFUNCTIONALISER (defunctionalize v1, RULE A).
--
-- WHAT IT DOES.  A `let`-bound lambda used EXACTLY ONCE, as the head of a
-- SATURATED application, never becomes a closure at all: the lambda is lifted
-- to a top-level defun and the one call site becomes an ordinary DIRECT call to
-- it.  The closure allocation (`Rt.closure`, census kind 6) and the dynamic
-- dispatch (`Rt.apply`) both disappear AT THAT SITE; every other lambda keeps
-- the untouched runtime path.
--
-- RULE A, exactly (plan §3):
--
--   (a) the binder is a `LetBind` — a `Case` alt head is excluded, because
--       several alt paths would be several definitions;
--   (b) the defun holds EXACTLY ONE static `Var` use of that binder, it sits at
--       the defun's OWN nesting depth (never inside a nested `Lam`), and it is
--       the head of an `App` whose argument count equals the lambda's parameter
--       count (saturated);
--   (c) `params ++ captures` fits the language's own arity ceiling
--       (`RtLayout.maxArity` = 32, the `rt_callN` table bound) — otherwise the
--       site is left alone rather than lifted into a defun `Lower` refuses;
--   (d) the lifted defun is keyed `defunc$<defunKey>$<n>`, `n` the first index
--       whose key collides with NO program key and no `Rt.*` key; its
--       parameters are the lambda's own followed by one FRESH binder per
--       capture (allocated above the source defun's highest binder id), and
--       the captures are taken in ASCENDING source binder-id order — the order
--       `Lower.lowerClosure` captures in, so caller and callee agree on the
--       ABI.
--
-- THE ABI IS THE EXISTING ONE.  The callee gains the captures as ordinary
-- trailing parameters, so the caller stages them through `lowerApp`'s
-- `GRef`-head path (`lowerArgsToSlots` roots every argument in a frame slot
-- before any safepoint; the word arm passes words) and the callee stages them
-- through `lowerFunBody`'s ordinary parameter slots.  No new call shape, no new
-- slot class, and NOTHING in `runtime.mid` changes.  `QbeModule` recomputes the
-- arity table from this pass's OUTPUT program, so the lifted defuns get their
-- arity entry for free — and they have no `QbeTypes` entry, so `Lower`'s
-- representation decisions see them deny-by-default BOXED, which is sound.
--
-- DENY BY DEFAULT (the `Flatten.usesOK` precedent).  The use walk must be an
-- OVER-approximation or the rewrite is unsound, so it covers the FULL `Exp`
-- grammar (nested `Lam`, `Case`, `LetDestruct`, loops, records, …) and a shape
-- it cannot account for refuses the WHOLE defun:
--
--   * a defun holding an `Unsafe` (raw) node is skipped — a raw node's operands
--     are not walkable, so any count over one is an under-approximation;
--   * a defun in the reserved `Rt.*` namespace is skipped — that is the runtime
--     itself, and moving its code is not this pass's business;
--   * a use inside a nested `Lam` refuses the candidate: a fresh capture
--     parameter is bound only in the LIFTED defun, so it cannot be named at a
--     use a closure would have to capture it into.  (The lifted body is moved
--     verbatim and never re-walked, for the same reason: one rule, one level,
--     no fixpoint.)
--
-- WHY ONE PASS OVER THE TREE IS SOUND.  Binder ids are unique within a Defun,
-- so counting the `Var` uses of an id over the whole defun is exact.  The
-- rewrite removes exactly the one `Var` it rewrote and adds one `Var` per
-- capture AT THAT SAME call site — and a capture's own use is inside the lifted
-- `Lam`, i.e. at depth >= 1, so it was never a candidate itself.  A count taken
-- before the rewrite therefore cannot make a later candidate eligible.
--
-- TWO-GRAMMAR WALL: real elm AND Osier compile this file.  No `String.split`,
-- no `>>`, no `Debug.*`, no `remainderBy`; record updates take a NAMED base
-- (`{ block | … }`, never `{ s.c | … }`).

import Dict exposing (Dict)
import Mid.Ir exposing (Alt, Binder, Defun, Exp(..), LetBinder(..), Lambda)
import Mid.RtLayout as RtLayout
import Set exposing (Set)


-- ============================ WHAT THE PASS REPORTS ============================
-- Counters only: nothing here reaches the emitted bytes.  `QBE_NODEFUNC=0`
-- turns the pass OFF in `QbeModule`, which is what makes the knob-off arm
-- byte-identical to the base emission and the structural probes RED.


type alias Counts =
    { lamBinders : Int -- let-bound lambdas seen at all
    , rewritten : Int -- rule A applied
    , deniedMultiUse : Int -- more than one static use (or none)
    , deniedValueUse : Int -- one use, but not a saturated App head
    , deniedNested : Int -- the one use sits inside a nested Lam
    , deniedArity : Int -- params + captures > maxArity
    , skippedUnsafe : Int -- defun holds a raw node
    , skippedReserved : Int -- defun is in the Rt.* namespace
    }


zeroCounts : Counts
zeroCounts =
    { lamBinders = 0, rewritten = 0, deniedMultiUse = 0, deniedValueUse = 0, deniedNested = 0, deniedArity = 0, skippedUnsafe = 0, skippedReserved = 0 }


type alias Output =
    { program : List Defun
    , counts : Counts
    }


{-| One static use of a binder: HOW DEEP below the defun's own body it sits
(`0` = the body itself), and in WHAT SHAPE — `Just n` means "the head of an
`App` with `n` arguments", the only shape rule A can rewrite.
-}
type alias Use =
    { depth : Int
    , arity : Maybe Int
    }


{-| What a lifted site contributes at its call site: the new defun's key and the
capture ids to append to the argument list, in ascending id order.
-}
type alias Candidate =
    { newKey : String
    , capIds : List Int
    }


{-| The whole-program accumulator, and the per-defun one (`State`).  `keys` grows
as defuns are lifted so two lifted keys in ONE defun cannot collide either.
-}
type alias Pass =
    { keys : Set String
    , values : Dict String Exp -- rewritten bodies, by defun key
    , newDefuns : List Defun
    , counts : Counts
    }


type alias State =
    { key : String
    , keys : Set String
    , uses : Dict Int (List Use)
    , nextId : Int
    , nextN : Int
    , newDefuns : List Defun -- REVERSED: creation order is the reverse of this
    , counts : Counts
    }


run : List Defun -> Output
run program =
    let
        init : Pass
        init =
            { keys = Set.fromList (List.map .key program)
            , values = Dict.empty
            , newDefuns = []
            , counts = zeroCounts
            }

        fin =
            List.foldl defunStep init program
    in
    { program = List.map (rewriteDefun fin.values) program ++ List.reverse fin.newDefuns
    , counts = fin.counts
    }


{-| Put each defun's rewritten body back.  TOP-LEVEL and annotated, not a
`let`-bound helper: the Osier checker does not carry a `let` binding's
annotation into the parameter, so `d` infers as an open row with only `key`
known and `{ d | value = … }` is refused ("record does not have field value") —
MEASURED on this file at the selfhost emit.
-}
rewriteDefun : Dict String Exp -> Defun -> Defun
rewriteDefun values d =
    case Dict.get d.key values of
        Just newValue ->
            { d | value = newValue }

        Nothing ->
            d


defunStep : Defun -> Pass -> Pass
defunStep d pass =
    let
        counts =
            pass.counts
    in
    if ByteString.startsWith "Rt." d.key then
        { pass | counts = { counts | skippedReserved = counts.skippedReserved + 1 } }

    else
        case d.value of
            Lam lam ->
                -- DEPTH 0 IS THE DEFUN'S OWN BODY: the defun's value IS a Lam
                -- (the function), so the scan starts at `lam.body` — starting
                -- at the value would put every use one level down and deny
                -- everything as "nested".
                let
                    scan =
                        scanExp 0 lam.body (scanParams lam.params emptyScan)
                in
                if scan.unsafe then
                    { pass | counts = { counts | skippedUnsafe = counts.skippedUnsafe + 1 } }

                else
                    let
                        st =
                            { key = d.key
                            , keys = pass.keys
                            , uses = scan.uses
                            , nextId = scan.maxId + 1
                            , nextN = 0
                            , newDefuns = []
                            , counts = counts
                            }

                        ( body2, st2 ) =
                            rewrite st Dict.empty lam.body
                    in
                    { keys = st2.keys
                    , values = Dict.insert d.key (Lam { lam | body = body2 }) pass.values
                    , newDefuns = pass.newDefuns ++ List.reverse st2.newDefuns
                    , counts = st2.counts
                    }

            _ ->
                pass


-- ============================ THE SCAN ============================
-- ONE walk over the full grammar collecting the three things rule A needs:
-- every `Var` use (with its depth and shape), the highest binder id (the floor
-- the fresh capture parameters are allocated above) and whether the tree holds
-- an `Unsafe` node (which refuses the whole defun).  `App`'s HEAD is recorded
-- specially — it is the one place a rewrite can land.


type alias Scan =
    { uses : Dict Int (List Use)
    , maxId : Int
    , unsafe : Bool
    }


emptyScan : Scan
emptyScan =
    { uses = Dict.empty, maxId = 0, unsafe = False }


scanExp : Int -> Exp -> Scan -> Scan
scanExp depth exp acc =
    case exp of
        Lit _ ->
            acc

        Var id ->
            { acc | uses = noteUse id { depth = depth, arity = Nothing } acc.uses }

        GRef _ ->
            acc

        StreamRef _ ->
            acc

        Lam lam ->
            scanExp (depth + 1) lam.body (scanParams lam.params acc)

        NoTail inner ->
            scanExp depth inner acc

        App app ->
            let
                acc1 =
                    case app.fn of
                        Var id ->
                            { acc | uses = noteUse id { depth = depth, arity = Just (List.length app.args) } acc.uses }

                        other ->
                            scanExp depth other acc
            in
            List.foldl (scanExp depth) acc1 app.args

        PrimApp prim ->
            List.foldl (scanExp depth) acc prim.args

        Let block ->
            scanExp depth block.body
                (List.foldl (scanLetBinder depth) acc block.binders)

        Case branch ->
            let
                acc1 =
                    { acc | maxId = max acc.maxId branch.scrutId.id }

                acc2 =
                    List.foldl (scanAlt depth) acc1 branch.alts
            in
            scanExp depth branch.scrutinee acc2

        Con con ->
            List.foldl (scanExp depth) acc con.args

        Tup exps ->
            List.foldl (scanExp depth) acc exps

        RecordLit fields ->
            List.foldl (\( _, e ) accIn -> scanExp depth e accIn) acc fields

        RecordGet inner _ ->
            scanExp depth inner acc

        RecordUpdate update ->
            List.foldl (scanExp depth)
                (scanExp depth update.base acc)
                (List.map Tuple.second update.updates)

        ListLit exps ->
            List.foldl (scanExp depth) acc exps

        If block ->
            scanMany depth [ block.cond, block.thenBranch, block.elseBranch ] acc

        ShortAnd block ->
            scanMany depth [ block.left, block.right ] acc

        ShortOr block ->
            scanMany depth [ block.left, block.right ] acc

        NotEqual block ->
            scanMany depth [ block.left, block.right ] acc

        Loop block ->
            scanMany depth [ block.cond, block.body ] acc

        Break ->
            acc

        Continue ->
            acc

        Unsafe _ ->
            { acc | unsafe = True }


scanMany : Int -> List Exp -> Scan -> Scan
scanMany depth exps acc =
    List.foldl (scanExp depth) acc exps


scanParams : List Binder -> Scan -> Scan
scanParams params acc =
    List.foldl (\b accIn -> { accIn | maxId = max accIn.maxId b.id }) acc params


scanLetBinder : Int -> LetBinder -> Scan -> Scan
scanLetBinder depth binder acc =
    case binder of
        LetBind bind ->
            scanExp depth bind.value { acc | maxId = max acc.maxId bind.binder.id }

        LetDestruct destr ->
            scanExp depth
                destr.value
                (scanParams
                    (destr.scrutId :: List.map Tuple.first destr.binds)
                    acc
                )


scanAlt : Int -> Alt -> Scan -> Scan
scanAlt depth alt acc =
    scanExp depth alt.body (scanParams (List.map Tuple.first alt.binds) acc)


noteUse : Int -> Use -> Dict Int (List Use) -> Dict Int (List Use)
noteUse id use uses =
    Dict.update id
        (\maybe ->
            case maybe of
                Just prev ->
                    Just (use :: prev)

                Nothing ->
                    Just [ use ]
        )
        uses


-- ============================ THE REWRITE ============================
-- Rule A lands only at the defun's own depth: `Lam` is returned UNTOUCHED (its
-- body is never re-walked), because every candidate whose use sits below one is
-- already denied by the scan.


rewrite : State -> Dict Int Candidate -> Exp -> ( Exp, State )
rewrite st cands exp =
    case exp of
        Lit _ ->
            ( exp, st )

        Var _ ->
            ( exp, st )

        GRef _ ->
            ( exp, st )

        StreamRef _ ->
            ( exp, st )

        Lam _ ->
            ( exp, st )

        NoTail inner ->
            mapFirst NoTail (rewrite st cands inner)

        App app ->
            let
                ( args2, st1 ) =
                    rewriteList st cands app.args
            in
            case app.fn of
                Var id ->
                    case Dict.get id cands of
                        Just cand ->
                            -- RULE A's call site: the direct call, captures
                            -- appended in the callee's parameter order.
                            ( App
                                { fn = GRef { key = cand.newKey, force = False }
                                , args = args2 ++ List.map Var cand.capIds
                                }
                            , st1
                            )

                        Nothing ->
                            ( App { fn = app.fn, args = args2 }, st1 )

                other ->
                    mapFirst (\fn2 -> App { fn = fn2, args = args2 }) (rewrite st1 cands other)

        PrimApp prim ->
            mapFirst (\args2 -> PrimApp { prim | args = args2 }) (rewriteList st cands prim.args)

        Let block ->
            let
                ( cands2, st1 ) =
                    List.foldl (\b ( cs, s ) -> addCandidate s cs b) ( cands, st ) block.binders

                ( binders2, st2 ) =
                    List.foldl (\b ( acc, s ) -> rewriteLetBinder s cands2 b acc) ( [], st1 ) block.binders
            in
            mapFirst (\body2 -> Let { block | binders = binders2, body = body2 }) (rewrite st2 cands2 block.body)

        Case branch ->
            let
                ( alts2, st2 ) =
                    List.foldl
                        (\alt ( acc, s ) ->
                            mapFirst (\body2 -> acc ++ [ { alt | body = body2 } ]) (rewrite s cands alt.body)
                        )
                        ( [], st )
                        branch.alts
            in
            mapFirst (\scrutinee2 -> Case { branch | scrutinee = scrutinee2, alts = alts2 })
                (rewrite st2 cands branch.scrutinee)

        Con con ->
            mapFirst (\args2 -> Con { con | args = args2 }) (rewriteList st cands con.args)

        Tup exps ->
            mapFirst Tup (rewriteList st cands exps)

        RecordLit fields ->
            mapFirst RecordLit (rewriteFields st cands fields)

        RecordGet inner field ->
            mapFirst (\inner2 -> RecordGet inner2 field) (rewrite st cands inner)

        RecordUpdate update ->
            let
                ( updates2, st1 ) =
                    rewriteFields st cands update.updates
            in
            mapFirst (\base2 -> RecordUpdate { update | base = base2, updates = updates2 })
                (rewrite st1 cands update.base)

        ListLit exps ->
            mapFirst ListLit (rewriteList st cands exps)

        If block ->
            let
                ( thenElse, st1 ) =
                    rewriteList st cands [ block.thenBranch, block.elseBranch ]
            in
            case thenElse of
                [ then2, else2 ] ->
                    mapFirst (\cond2 -> If { block | cond = cond2, thenBranch = then2, elseBranch = else2 })
                        (rewrite st1 cands block.cond)

                _ ->
                    ( exp, st1 )

        ShortAnd block ->
            mapShort st cands exp [ block.left, block.right ]
                (\left2 right2 -> ShortAnd { block | left = left2, right = right2 })

        ShortOr block ->
            mapShort st cands exp [ block.left, block.right ]
                (\left2 right2 -> ShortOr { block | left = left2, right = right2 })

        NotEqual block ->
            mapShort st cands exp [ block.left, block.right ]
                (\left2 right2 -> NotEqual { block | left = left2, right = right2 })

        Loop block ->
            let
                ( body2, st1 ) =
                    rewrite st cands block.body
            in
            mapFirst (\cond2 -> Loop { block | cond = cond2, body = body2 }) (rewrite st1 cands block.cond)

        Break ->
            ( exp, st )

        Continue ->
            ( exp, st )

        Unsafe _ ->
            ( exp, st )


mapFirst : (a -> b) -> ( a, State ) -> ( b, State )
mapFirst f ( x, st ) =
    ( f x, st )


{-| The two-operand short-circuit family: both operands rewritten, the node
rebuilt from `whole` (which already carries its labels). -}
mapShort : State -> Dict Int Candidate -> Exp -> List Exp -> (Exp -> Exp -> Exp) -> ( Exp, State )
mapShort st cands whole operands build =
    let
        ( pair, st1 ) =
            rewriteList st cands operands
    in
    case pair of
        [ left2, right2 ] ->
            ( build left2 right2, st1 )

        _ ->
            ( whole, st1 )


rewriteList : State -> Dict Int Candidate -> List Exp -> ( List Exp, State )
rewriteList st cands exps =
    List.foldl
        (\e ( acc, s ) -> mapFirst (\e2 -> acc ++ [ e2 ]) (rewrite s cands e))
        ( [], st )
        exps


rewriteFields : State -> Dict Int Candidate -> List ( String, Exp ) -> ( List ( String, Exp ), State )
rewriteFields st cands fields =
    List.foldl
        (\( name, e ) ( acc, s ) ->
            mapFirst (\e2 -> acc ++ [ ( name, e2 ) ]) (rewrite s cands e)
        )
        ( [], st )
        fields


rewriteLetBinder : State -> Dict Int Candidate -> LetBinder -> List LetBinder -> ( List LetBinder, State )
rewriteLetBinder st cands binder acc =
    case binder of
        LetBind bind ->
            if isCandidate bind.binder.id cands then
                -- The lifted lambda has no remaining use: the binder leaves the
                -- block, and with it the closure allocation.
                ( acc, st )

            else
                mapFirst (\value2 -> acc ++ [ LetBind { bind | value = value2 } ])
                    (rewrite st cands bind.value)

        LetDestruct destr ->
            mapFirst (\value2 -> acc ++ [ LetDestruct { destr | value = value2 } ])
                (rewrite st cands destr.value)


isCandidate : Int -> Dict Int Candidate -> Bool
isCandidate id cands =
    case Dict.get id cands of
        Just _ ->
            True

        Nothing ->
            False


-- ============================ RULE A ============================


addCandidate : State -> Dict Int Candidate -> LetBinder -> ( Dict Int Candidate, State )
addCandidate st cands binder =
    case binder of
        LetBind bind ->
            case bind.value of
                Lam lam ->
                    let
                        counts =
                            st.counts
                    in
                    decide st
                        { counts | lamBinders = counts.lamBinders + 1 }
                        cands
                        bind.binder.id
                        lam

                _ ->
                    ( cands, st )

        LetDestruct _ ->
            ( cands, st )


decide : State -> Counts -> Dict Int Candidate -> Int -> Lambda -> ( Dict Int Candidate, State )
decide st counts cands binderId lam =
    case Dict.get binderId st.uses of
        Just uses ->
            case ( List.length uses, List.head uses ) of
                ( 1, Just use ) ->
                    if use.depth /= 0 then
                        denyNested st counts cands

                    else
                        case use.arity of
                            Just n ->
                                if n == List.length lam.params then
                                    lift st counts cands binderId lam

                                else
                                    denyValue st counts cands

                            Nothing ->
                                denyValue st counts cands

                _ ->
                    denyMulti st counts cands

        Nothing ->
            -- A lambda value nothing reads: there is no call site to rewrite.
            denyValue st counts cands


denyMulti : State -> Counts -> Dict Int Candidate -> ( Dict Int Candidate, State )
denyMulti st counts cands =
    ( cands, { st | counts = { counts | deniedMultiUse = counts.deniedMultiUse + 1 } } )


denyValue : State -> Counts -> Dict Int Candidate -> ( Dict Int Candidate, State )
denyValue st counts cands =
    ( cands, { st | counts = { counts | deniedValueUse = counts.deniedValueUse + 1 } } )


denyNested : State -> Counts -> Dict Int Candidate -> ( Dict Int Candidate, State )
denyNested st counts cands =
    ( cands, { st | counts = { counts | deniedNested = counts.deniedNested + 1 } } )


denyArity : State -> Counts -> Dict Int Candidate -> ( Dict Int Candidate, State )
denyArity st counts cands =
    ( cands, { st | counts = { counts | deniedArity = counts.deniedArity + 1 } } )


lift : State -> Counts -> Dict Int Candidate -> Int -> Lambda -> ( Dict Int Candidate, State )
lift st counts cands binderId lam =
    case freeVars lam of
        Err _ ->
            denyValue st counts cands

        Ok capSet ->
            let
                capIds =
                    Set.toList capSet
            in
            if List.length lam.params + List.length capIds > RtLayout.maxArity then
                denyArity st counts cands

            else
                let
                    ( freshIds, nextId2 ) =
                        allocIds (List.length capIds) st.nextId

                    ( newKey, nextN2 ) =
                        freshKey st.key st.nextN st.keys

                    params2 =
                        lam.params
                            ++ List.indexedMap
                                (\i freshId -> { id = freshId, name = "cap" ++ ByteString.fromInt i })
                                freshIds

                    newDefun =
                        { key = newKey
                        , value =
                            Lam
                                { params = params2
                                , body = substExp (Dict.fromList (List.map2 Tuple.pair capIds freshIds)) lam.body
                                }
                        }
                in
                ( Dict.insert binderId { newKey = newKey, capIds = capIds } cands
                , { st
                    | nextId = nextId2
                    , nextN = nextN2
                    , keys = Set.insert newKey st.keys
                    , newDefuns = newDefun :: st.newDefuns
                    , counts = { counts | rewritten = counts.rewritten + 1 }
                  }
                )


allocIds : Int -> Int -> ( List Int, Int )
allocIds n start =
    ( List.range start (start + n - 1), start + n )


{-| `defunc$<defunKey>$<n>`, first `n` that collides with nothing.  The `Rt.`
test is a belt: a key spelled `defunc$…` can never be in the reserved
namespace, but the check is stated here rather than assumed.
-}
freshKey : String -> Int -> Set String -> ( String, Int )
freshKey defunKey n keys =
    let
        key =
            "defunc$" ++ defunKey ++ "$" ++ ByteString.fromInt n
    in
    if Set.member key keys || ByteString.startsWith "Rt." key then
        freshKey defunKey (n + 1) keys

    else
        ( key, n + 1 )


-- ============================ CAPTURES ============================
-- The free binder ids of a lambda, its params and everything bound inside it
-- excluded.  Ids are unique per Defun, so there is no shadowing to model.  An
-- `Unsafe` node is a LOUD refusal (the `Lower.fvExp` precedent) — a raw body's
-- operands cannot be walked, so a capture set computed over one would be an
-- under-approximation, which is a silent miscompile.  In practice the scan has
-- already refused such a defun.


freeVars : Lambda -> Result String (Set Int)
freeVars lam =
    fvExp lam.body
        |> Result.map (\s -> Set.diff s (Set.fromList (List.map .id lam.params)))


fvExp : Exp -> Result String (Set Int)
fvExp exp =
    case exp of
        Lit _ ->
            Ok Set.empty

        Var id ->
            Ok (Set.singleton id)

        GRef _ ->
            Ok Set.empty

        StreamRef _ ->
            Ok Set.empty

        Lam lam ->
            freeVars lam

        NoTail inner ->
            fvExp inner

        App app ->
            setsUnion (fvExp app.fn :: List.map fvExp app.args)

        PrimApp prim ->
            setsUnion (List.map fvExp prim.args)

        Let block ->
            let
                bound =
                    Set.fromList
                        (List.concatMap
                            (\binder ->
                                case binder of
                                    LetBind bind ->
                                        [ bind.binder.id ]

                                    LetDestruct destr ->
                                        destr.scrutId.id :: List.map (\( b, _ ) -> b.id) destr.binds
                            )
                            block.binders
                        )

                inner =
                    Result.map2 Set.union
                        (setsUnion (List.map fvExp (letValues block.binders)))
                        (fvExp block.body)
            in
            Result.map (\s -> Set.diff s bound) inner

        Case branch ->
            Result.map
                (\s ->
                    Set.diff s
                        (Set.fromList
                            (branch.scrutId.id
                                :: List.concatMap (\alt -> List.map (\( b, _ ) -> b.id) alt.binds) branch.alts
                            )
                        )
                )
                (setsUnion (fvExp branch.scrutinee :: List.map (\alt -> fvExp alt.body) branch.alts))

        Con con ->
            setsUnion (List.map fvExp con.args)

        Tup exps ->
            setsUnion (List.map fvExp exps)

        RecordLit fields ->
            setsUnion (List.map (\( _, e ) -> fvExp e) fields)

        RecordGet inner _ ->
            fvExp inner

        RecordUpdate update ->
            setsUnion (fvExp update.base :: List.map (\( _, e ) -> fvExp e) update.updates)

        ListLit exps ->
            setsUnion (List.map fvExp exps)

        If block ->
            setsUnion (List.map fvExp [ block.cond, block.thenBranch, block.elseBranch ])

        ShortAnd block ->
            setsUnion (List.map fvExp [ block.left, block.right ])

        ShortOr block ->
            setsUnion (List.map fvExp [ block.left, block.right ])

        NotEqual block ->
            setsUnion (List.map fvExp [ block.left, block.right ])

        Loop block ->
            setsUnion (List.map fvExp [ block.cond, block.body ])

        Break ->
            Ok Set.empty

        Continue ->
            Ok Set.empty

        Unsafe _ ->
            Err "qbe: defunc over an unsafe node — a raw body's operands are not walkable (Rt defuns are skipped by construction; osier-rawnodes)"


setsUnion : List (Result String (Set Int)) -> Result String (Set Int)
setsUnion results =
    List.foldl (\r acc -> Result.map2 Set.union acc r) (Ok Set.empty) results


letValues : List LetBinder -> List Exp
letValues binders =
    List.map
        (\binder ->
            case binder of
                LetBind bind ->
                    bind.value

                LetDestruct destr ->
                    destr.value
        )
        binders


-- ============================ SUBSTITUTION ============================
-- Rewrite every capture id in the lifted body to its fresh parameter id.  A
-- full structural walk: a missed constructor would leave an id bound nowhere,
-- which `Lower` refuses loudly — but covering the grammar is what makes that
-- unreachable rather than merely loud.


substExp : Dict Int Int -> Exp -> Exp
substExp subst exp =
    case exp of
        Lit _ ->
            exp

        Var id ->
            case Dict.get id subst of
                Just fresh ->
                    Var fresh

                Nothing ->
                    exp

        GRef _ ->
            exp

        StreamRef _ ->
            exp

        Lam lam ->
            Lam { lam | body = substExp subst lam.body }

        NoTail inner ->
            NoTail (substExp subst inner)

        App app ->
            App { fn = substExp subst app.fn, args = List.map (substExp subst) app.args }

        PrimApp prim ->
            PrimApp { prim | args = List.map (substExp subst) prim.args }

        Let block ->
            Let { binders = List.map (substLetBinder subst) block.binders, body = substExp subst block.body }

        Case branch ->
            Case
                { branch
                    | scrutinee = substExp subst branch.scrutinee
                    , alts = List.map (\alt -> { alt | body = substExp subst alt.body }) branch.alts
                }

        Con con ->
            Con { con | args = List.map (substExp subst) con.args }

        Tup exps ->
            Tup (List.map (substExp subst) exps)

        RecordLit fields ->
            RecordLit (List.map (\( name, e ) -> ( name, substExp subst e )) fields)

        RecordGet inner field ->
            RecordGet (substExp subst inner) field

        RecordUpdate update ->
            RecordUpdate
                { update
                    | base = substExp subst update.base
                    , updates = List.map (\( name, e ) -> ( name, substExp subst e )) update.updates
                }

        ListLit exps ->
            ListLit (List.map (substExp subst) exps)

        If block ->
            If
                { block
                    | cond = substExp subst block.cond
                    , thenBranch = substExp subst block.thenBranch
                    , elseBranch = substExp subst block.elseBranch
                }

        ShortAnd block ->
            ShortAnd { block | left = substExp subst block.left, right = substExp subst block.right }

        ShortOr block ->
            ShortOr { block | left = substExp subst block.left, right = substExp subst block.right }

        NotEqual block ->
            NotEqual { block | left = substExp subst block.left, right = substExp subst block.right }

        Loop block ->
            Loop { block | cond = substExp subst block.cond, body = substExp subst block.body }

        Break ->
            exp

        Continue ->
            exp

        Unsafe _ ->
            exp


substLetBinder : Dict Int Int -> LetBinder -> LetBinder
substLetBinder subst binder =
    case binder of
        LetBind bind ->
            LetBind { bind | value = substExp subst bind.value }

        LetDestruct destr ->
            LetDestruct { destr | value = substExp subst destr.value }
