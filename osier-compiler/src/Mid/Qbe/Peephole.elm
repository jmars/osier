module Mid.Qbe.Peephole exposing (optimize, dropUnreachable)

-- Mid.Qbe.Peephole — local optimizations on the QBE IL, in Elm, BEFORE
-- printing (native-backend stage 1).  QBE optimizes aggressively after SSA
-- construction; these passes exist for the things QBE is NOT asked to see:
-- the slot-machine discipline the lowering emits.
--
--  1. BLIT FORWARDING (within a block, barrier-delimited): the lowering
--     writes every value into a frame slot and reads it back for the next
--     use, which costs a copy per hop.  A `blit S -> D, w` followed (no Call,
--     no Store in between) by a `blit D -> T, w'` with `w' <= w` can read S
--     directly: after `blit S -> D, w` the first `w` bytes at D ARE the first
--     `w` bytes at S, so a narrower copy out of D reads the same bytes.
--     Calls are barriers (a call result points into a frame block that is
--     REUSED by the next call, so forwarding a %rp source across a call would
--     read the wrong block); Stores are barriers (a literal materialization
--     writes into a slot through a derived pointer, which kills that slot's
--     forwarding).
--
--     THE WIDTH IS NOT ALWAYS 40.  `Blit src dst 40` was the val arm's stride;
--     on the WORD arm every blit is `8` (the word IS the value), so the
--     hard-coded 40 matched NOTHING on the shipping arm and this pass never
--     fired there (U1/P1).  The rewrite is width-aware: a source is forwarded
--     only when the copy reading it is no wider than the copy that filled it.
--
--  1b. STORE->LOAD FORWARDING (within a block, barrier-delimited, U1/P1): the
--     same slot discipline in the other direction.  `storel X, %sN` followed
--     (no Call, no Store in between) by `%r =l loadl %sN` makes the load a
--     RENAME: the slot provably holds X, so `%r` is X and the load goes away.
--     THE STORE STAYS (the slot still holds the value; Mid.Rt's validator R1
--     reads the slot, and the store is what makes the next read correct).
--     SOUNDNESS RESTS ON TWO SINGLE-ASSIGNMENT FACTS, both checked here:
--     a temporary MAY be assigned more than once in this IL (`%t18 =w shr`
--     then `%t18 =w and` is emitted), so the load's result must have exactly
--     ONE definition (this load) or the rename would rewrite a use of some
--     OTHER value; and the stored value must be a constant (a symbol/`Con`) or
--     a temp with exactly one definition, or the word the slot holds is not
--     the word that temp holds later.  Only `storel` + `=l loadl` (the 8-byte
--     word pair) is forwarded: a `storew` then a `loadw` differs by the sign
--     extension of the read, which a rename would drop silently.
--  2. JUMP-TO-NEXT elimination: `jmp @L` / `jnz ... @A @B` where the target
--     is the immediately following block becomes a fallthrough (QBE adds the
--     jump back if needed).
--  3. DEAD PURE DEFS: pure instructions (add/and/cmp/load/copy) whose result
--     temporary is never read are dropped, to fixpoint.
--  4. DEAD DEFUN ELIMINATION (U1/P2, WHOLE MODULE — `dropUnreachable`): the
--     lowering emits every runtime defun the seed table names, into every
--     artifact, whether or not that artifact can call it (Mid.Rt's reachability
--     is the hand table `rtDeps` closed from SEED ROOTS, never a walk of the
--     emitted bodies).  The emitted module is CLOSED — qbe rejects an
--     undefined symbol at parse — so a defun no reachable instruction and no
--     emitted data item names cannot be entered, and it is deleted.
--
-- Everything here must be SOUND WITHOUT KNOWING THE LOWERING — it reasons on
-- the printed-form semantics of the IL only.

import Char
import Dict exposing (Dict)
import Mid.Qbe.Il as Il exposing (Module, Func, Block, Inst(..), Jump(..), Arg(..), Ty(..), AbiTy(..), BinOp(..), CmpOp(..), LoadOp(..), StoreTy(..), CallArg(..), TypeDef, DataDef, DataItem(..), descType, valType)
import Set exposing (Set)


optimize : Module -> Module
optimize m =
    { m | funcs = List.map optimizeFunc m.funcs }


optimizeFunc : Func -> Func
optimizeFunc f =
    let
        b1 =
            forwardBlits f.blocks []

        ( b2, subs ) =
            forwardLoads (defCounts b1) b1

        b3 =
            if Dict.isEmpty subs then
                b2

            else
                renameBlocks subs b2
    in
    { f
        | blocks =
            b3
                |> dropJumpToNext
                |> dropDeadDefs
    }



-- ============================ 1. BLIT FORWARDING ============================


forwardBlits : List Block -> List Block -> List Block
forwardBlits blocks acc =
    case blocks of
        [] ->
            List.reverse acc

        b :: rest ->
            let
                b1 =
                    { b | body = forwardBlock b.body Dict.empty }
            in
            forwardBlits rest (b1 :: acc)


-- slotTemp -> (the source it holds, how many bytes of that source it holds).
-- Only blits into a `%s<i>` temp are tracked; anything else is left untouched.
forwardBlock : List Il.Inst -> Dict String ( Il.Arg, Int ) -> List Il.Inst
forwardBlock insts sources =
    case insts of
        [] ->
            []

        Blit src dst w :: rest ->
            let
                forwardedSrc =
                    case src of
                        Il.Tmp t ->
                            case Dict.get t sources of
                                Just ( s, have ) ->
                                    if w <= have then
                                        s

                                    else
                                        src

                                Nothing ->
                                    src

                        _ ->
                            src
            in
            Blit forwardedSrc dst w :: forwardBlock rest (track dst forwardedSrc w Dict.empty)

        inst :: rest ->
            if isBarrier inst then
                inst :: forwardBlock rest Dict.empty

            else
                inst :: forwardBlock rest sources


-- A BLIT WRITES MEMORY, so it starts a fresh tracking set: it may write
-- through a DERIVED address (`%t = add %s5, 8; blit X, %t`) and no longer
-- describe what the slots it overlaps hold.  Its OWN destination is the one
-- entry it does establish.  MEASURED (this unit): keeping the earlier entries
-- across an intervening blit mis-forwarded a slot read in the `Array` path and
-- the native row SEGFAULTED (`arraybasic`); with this rule it prints 20799.
track : Il.Arg -> Il.Arg -> Int -> Dict String ( Il.Arg, Int ) -> Dict String ( Il.Arg, Int )
track dst src w _ =
    case dst of
        Il.Tmp t ->
            -- `isSlotName` alone is the test: it checks the `s` prefix AND the
            -- digits.  The pre-U1 spelling was `String.startsWith t "s"`, which
            -- asks whether the ONE-CHARACTER string "s" starts with t — False
            -- for every slot — so this tracking had never recorded anything and
            -- the pass could not fire at ANY width (MEASURED: fixing only the
            -- hard-coded 40 left it inert; this is the second half).
            if isSlotName t then
                Dict.singleton t ( src, w )

            else
                Dict.empty

        _ ->
            Dict.empty


isSlotName : String -> Bool
isSlotName t =
    case ByteString.toList t of
        's' :: rest ->
            rest /= [] && List.all Char.isDigit rest

        _ ->
            False


isBarrier : Il.Inst -> Bool
isBarrier inst =
    case inst of
        Call _ _ _ _ ->
            True

        TailCall _ _ _ ->
            True

        Store _ _ _ ->
            True

        _ ->
            False


{-| Everything that can write memory this pass cannot name: a call (the callee
writes through whatever slot ADDRESSES it was handed — `Rt.allocSym(l %s5, …)`
does exactly that), a store, and a BLIT (its destination is often a DERIVED
address, so it can write into any slot it overlaps).  A blit crossing a
forwarded load is not hypothetical: it is what SEGFAULTED the native
`arraybasic` row before this predicate existed.
-}
writesMemory : Il.Inst -> Bool
writesMemory inst =
    case inst of
        Blit _ _ _ ->
            True

        _ ->
            isBarrier inst



-- ============================ 1b. STORE->LOAD FORWARDING ============================


forwardLoads : Dict String Int -> List Block -> ( List Block, Dict String Il.Arg )
forwardLoads defs blocks =
    let
        ( revBlocks, subs ) =
            List.foldl
                (\b ( acc, accSubs ) ->
                    let
                        ( body, bSubs ) =
                            forwardBody defs b.body Dict.empty

                        subbed =
                            List.foldl (\( k, v ) d -> Dict.insert k v d)
                                accSubs
                                (Dict.toList bSubs)
                    in
                    ( { b | body = body } :: acc, subbed )
                )
                ( [], Dict.empty )
                blocks
    in
    ( List.reverse revBlocks, resolveSubs subs )


forwardBody : Dict String Int -> List Il.Inst -> Dict String Il.Arg -> ( List Il.Inst, Dict String Il.Arg )
forwardBody defs insts slots =
    case insts of
        [] ->
            ( [], Dict.empty )

        Load (Just r) Il.L Il.LoadL (Il.Tmp sN) :: rest ->
            case Dict.get sN slots of
                Just src ->
                    if isSingleDef defs r && isStable defs src then
                        let
                            ( body, subs ) =
                                forwardBody defs rest slots
                        in
                        ( body, Dict.insert r src subs )

                    else
                        keepRest defs insts slots

                Nothing ->
                    keepRest defs insts slots

        Store Il.StoreL v (Il.Tmp sN) :: rest ->
            if isSlotName sN && isStable defs v then
                let
                    ( body, subs ) =
                        forwardBody defs rest (Dict.singleton sN v)
                in
                ( Store Il.StoreL v (Il.Tmp sN) :: body, subs )

            else
                -- A store this pass cannot place — through a DERIVED address
                -- (`%t9 = add %s5, 8; storel 1, %t9`) or into a slot of a value
                -- it cannot name — may write over any slot it overlaps, so the
                -- tracking ends here rather than surviving an unknown write.
                let
                    ( body, subs ) =
                        forwardBody defs rest Dict.empty
                in
                ( Store Il.StoreL v (Il.Tmp sN) :: body, subs )

        inst :: rest ->
            if writesMemory inst then
                let
                    ( body, subs ) =
                        forwardBody defs rest Dict.empty
                in
                ( inst :: body, subs )

            else
                keepRest defs insts slots


keepRest : Dict String Int -> List Il.Inst -> Dict String Il.Arg -> ( List Il.Inst, Dict String Il.Arg )
keepRest defs insts slots =
    case insts of
        inst :: rest ->
            let
                ( body, subs ) =
                    forwardBody defs rest slots
            in
            ( inst :: body, subs )

        [] ->
            ( [], Dict.empty )


{-| A temp defined exactly ONCE in the function: its value at any use is the
value its one definition gave it, which is what makes a rename legal. -}
isSingleDef : Dict String Int -> String -> Bool
isSingleDef defs t =
    Dict.get t defs == Just 1


{-| A stored word that stays the same word wherever it is read: a literal, or
a symbol's address, or a temp with exactly one definition. -}
isStable : Dict String Int -> Il.Arg -> Bool
isStable defs arg =
    case arg of
        Il.Con _ ->
            True

        Il.Sym _ ->
            True

        Il.Tmp t ->
            isSingleDef defs t


defCounts : List Block -> Dict String Int
defCounts blocks =
    List.foldl
        (\b acc -> List.foldl countDef acc b.body)
        Dict.empty
        blocks


countDef : Il.Inst -> Dict String Int -> Dict String Int
countDef inst acc =
    case definedTmp inst of
        Just t ->
            Dict.update t (\n -> Just (Maybe.withDefault 0 n + 1)) acc

        Nothing ->
            acc


definedTmp : Il.Inst -> Maybe String
definedTmp inst =
    case inst of
        Bin (Just r) _ _ _ _ ->
            Just r

        Cmp (Just r) _ _ _ _ ->
            Just r

        Load (Just r) _ _ _ ->
            Just r

        Unary (Just r) _ _ _ ->
            Just r

        Call (Just r) _ _ _ ->
            Just r

        Alloc r _ ->
            Just r

        _ ->
            Nothing


{-| A rename may feed another rename (`%t2` forwarded to `%t1`, which was
itself a forwarded load), and the load that defined `%t2` is gone, so the
substitution has to be applied to its own values. -}
resolveSubs : Dict String Il.Arg -> Dict String Il.Arg
resolveSubs subs =
    Dict.map (\_ a -> followSubs 0 subs a) subs


followSubs : Int -> Dict String Il.Arg -> Il.Arg -> Il.Arg
followSubs depth subs arg =
    if depth > 8 then
        arg

    else
        case arg of
            Il.Tmp t ->
                case Dict.get t subs of
                    Just a ->
                        followSubs (depth + 1) subs a

                    Nothing ->
                        arg

            _ ->
                arg


renameBlocks : Dict String Il.Arg -> List Block -> List Block
renameBlocks subs blocks =
    List.map
        (\b ->
            { b
                | body = List.map (renameInst subs) b.body
                , jump = renameJump subs b.jump
            }
        )
        blocks


renameInst : Dict String Il.Arg -> Il.Inst -> Il.Inst
renameInst subs inst =
    let
        r =
            renameArg subs
    in
    case inst of
        Bin d ty op a b ->
            Bin d ty op (r a) (r b)

        Cmp d ty op a b ->
            Cmp d ty op (r a) (r b)

        Load d ty op a ->
            Load d ty op (r a)

        Store ty v addr ->
            Store ty (r v) (r addr)

        Blit src dst w ->
            Blit (r src) (r dst) w

        Call d abi target args ->
            Call d abi (r target) (List.map (renameCallArg subs) args)

        TailCall abi target args ->
            TailCall abi (r target) (List.map (renameCallArg subs) args)

        Unary d ty op a ->
            Unary d ty op (r a)

        Alloc d n ->
            Alloc d n

        Cmt c ->
            Cmt c


renameJump : Dict String Il.Arg -> Jump -> Jump
renameJump subs jump =
    case jump of
        Jnz c a b ->
            Jnz (renameArg subs c) a b

        Ret (Just a) ->
            Ret (Just (renameArg subs a))

        _ ->
            jump


renameCallArg : Dict String Il.Arg -> CallArg -> CallArg
renameCallArg subs ca =
    case ca of
        ArgVal abi a ->
            ArgVal abi (renameArg subs a)

        ArgEnv a ->
            ArgEnv (renameArg subs a)

        ArgEllipsis ->
            ArgEllipsis


renameArg : Dict String Il.Arg -> Il.Arg -> Il.Arg
renameArg subs arg =
    case arg of
        Il.Tmp t ->
            Dict.get t subs |> Maybe.withDefault arg

        _ ->
            arg



-- ============================ 2. JUMP-TO-NEXT ============================
-- Only the plain unconditional case: `jmp @L` where @L is the NEXT block
-- becomes Fallthrough (the printer then emits no jump, which QBE reads as a
-- fallthrough).  jnz targets are left alone — QBE handles them.


dropJumpToNext : List Block -> List Block
dropJumpToNext blocks =
    List.map2
        (\b next ->
            case ( b.jump, Maybe.map .label next ) of
                ( Jmp target, Just l ) ->
                    if target == l then
                        { b | jump = Fallthrough }

                    else
                        b

                _ ->
                    b
        )
        blocks
        (List.map Just (List.drop 1 blocks) ++ [ Nothing ])


-- ============================ 3. DEAD PURE DEFS ============================


dropDeadDefs : List Block -> List Block
dropDeadDefs blocks =
    let
        used =
            List.foldl (\b acc -> usedInBlock b acc) Set.empty blocks

        step bs =
            List.map
                (\b -> { b | body = List.filter (keepInst used) b.body })
                bs

        filtered =
            step blocks
    in
    if List.sum (List.map (\b -> List.length b.body) filtered)
        == List.sum (List.map (\b -> List.length b.body) blocks)
    then
        blocks

    else
        dropDeadDefs filtered


keepInst : Set String -> Il.Inst -> Bool
keepInst used inst =
    case defTmp inst of
        Just t ->
            Set.member t used || not (isPure inst)

        Nothing ->
            True


defTmp : Il.Inst -> Maybe String
defTmp inst =
    case inst of
        Bin (Just r) _ _ _ _ ->
            Just r

        Cmp (Just r) _ _ _ _ ->
            Just r

        Load (Just r) _ _ _ ->
            Just r

        Call (Just r) _ _ _ ->
            Just r

        Alloc r _ ->
            Just r

        _ ->
            Nothing


isPure : Il.Inst -> Bool
isPure inst =
    case inst of
        Bin _ _ _ _ _ ->
            True

        Cmp _ _ _ _ _ ->
            True

        Load _ _ _ _ ->
            True

        Unary _ _ _ _ ->
            True

        Alloc _ _ ->
            True

        _ ->
            False


usedInBlock : Block -> Set String -> Set String
usedInBlock b acc =
    let
        condTmps =
            case b.jump of
                Jnz c _ _ ->
                    argTmps c

                Ret (Just a) ->
                    argTmps a

                _ ->
                    Set.empty
    in
    Set.union condTmps (List.foldl (\i a -> Set.union (readsTmps i) a) acc b.body)


readsTmps : Il.Inst -> Set String
readsTmps inst =
    case inst of
        Bin _ _ _ a b ->
            Set.union (argTmps a) (argTmps b)

        Cmp _ _ _ a b ->
            Set.union (argTmps a) (argTmps b)

        Load _ _ _ a ->
            argTmps a

        Unary _ _ _ a ->
            argTmps a

        Store _ v addr ->
            Set.union (argTmps v) (argTmps addr)

        Blit src dst _ ->
            Set.union (argTmps src) (argTmps dst)

        TailCall _ target args ->
            List.foldl
                (\ca acc ->
                    case ca of
                        ArgVal _ a ->
                            Set.union acc (argTmps a)

                        ArgEnv a ->
                            Set.union acc (argTmps a)

                        ArgEllipsis ->
                            acc
                )
                (argTmps target)
                args

        Call _ _ target args ->
            List.foldl
                (\ca acc ->
                    case ca of
                        ArgVal _ a ->
                            Set.union acc (argTmps a)

                        ArgEnv a ->
                            Set.union acc (argTmps a)

                        -- (cffi U4) the `...` marker is a POSITION, not a
                        -- value: no operand, no temporary.
                        ArgEllipsis ->
                            acc
                )
                (argTmps target)
                args

        Alloc _ _ ->
            Set.empty

        Cmt _ ->
            Set.empty


argTmps : Il.Arg -> Set String
argTmps arg =
    case arg of
        Il.Tmp t ->
            Set.singleton t

        _ ->
            Set.empty



-- ============================ 4. DEAD DEFUNS ============================
-- THE EMITTED MODULE IS CLOSED: qbe rejects a `$name` it was never given a
-- definition for, so the reference set below is complete BY CONSTRUCTION and a
-- function no root reaches cannot be entered.  THE DATA ROOTS ARE NOT
-- OPTIONAL: a closure body's code is named ONLY from its `$desc` data item
-- (`l $body`), and that descriptor is what `Rt.closure` stores in the cell, so
-- a defun reachable only through data is REACHABLE.  Missing that edge deletes
-- every closure body in the program (loud — qbe's undefined-symbol refusal is
-- the one failure here that cannot be silent).
--
-- Every emitted data item is live (nothing deletes data), so "a function any
-- data item names" is the data->data fixed point without walking it.


dropUnreachable : Module -> Module
dropUnreachable m =
    let
        names =
            Set.fromList (List.map .name m.funcs)

        roots =
            List.foldl
                (\f acc ->
                    if f.export_ || f.name == "main" then
                        Set.insert f.name acc

                    else
                        acc
                )
                (dataFuncRefs names m.datas)
                m.funcs

        edges =
            List.foldl (\f acc -> Dict.insert f.name (funcRefs names f) acc) Dict.empty m.funcs

        live =
            reach edges (Set.toList roots) roots
    in
    { m | funcs = List.filter (\f -> Set.member f.name live) m.funcs }


dataFuncRefs : Set String -> List DataDef -> Set String
dataFuncRefs names datas =
    List.foldl
        (\d acc ->
            List.foldl
                (\item a ->
                    case item of
                        DRef n ->
                            if Set.member n names then
                                Set.insert n a

                            else
                                a

                        _ ->
                            a
                )
                acc
                d.items
        )
        Set.empty
        datas


funcRefs : Set String -> Func -> Set String
funcRefs names f =
    List.foldl
        (\b acc ->
            Set.union acc
                (Set.union
                    (List.foldl (\i a -> Set.union (instSyms i) a) Set.empty b.body)
                    (jumpSyms b.jump)
                )
        )
        Set.empty
        f.blocks
        |> Set.filter (\n -> Set.member n names)


instSyms : Il.Inst -> Set String
instSyms inst =
    let
        s a =
            argSym a
    in
    case inst of
        Bin _ _ _ a b ->
            Set.union (s a) (s b)

        Cmp _ _ _ a b ->
            Set.union (s a) (s b)

        Load _ _ _ a ->
            s a

        Store _ v addr ->
            Set.union (s v) (s addr)

        Blit src dst _ ->
            Set.union (s src) (s dst)

        Call _ _ target args ->
            List.foldl
                (\ca acc ->
                    case ca of
                        ArgVal _ a ->
                            Set.union acc (s a)

                        ArgEnv a ->
                            Set.union acc (s a)

                        ArgEllipsis ->
                            acc
                )
                (s target)
                args

        TailCall _ target args ->
            List.foldl
                (\ca acc ->
                    case ca of
                        ArgVal _ a ->
                            Set.union acc (s a)

                        ArgEnv a ->
                            Set.union acc (s a)

                        ArgEllipsis ->
                            acc
                )
                (s target)
                args

        Unary _ _ _ a ->
            s a

        Alloc _ _ ->
            Set.empty

        Cmt _ ->
            Set.empty


jumpSyms : Jump -> Set String
jumpSyms jump =
    case jump of
        Jnz c _ _ ->
            argSym c

        Ret (Just a) ->
            argSym a

        _ ->
            Set.empty


argSym : Il.Arg -> Set String
argSym arg =
    case arg of
        Il.Sym n ->
            Set.singleton n

        _ ->
            Set.empty


reach : Dict String (Set String) -> List String -> Set String -> Set String
reach edges frontier live =
    case frontier of
        [] ->
            live

        n :: rest ->
            let
                next =
                    Dict.get n edges
                        |> Maybe.withDefault Set.empty
                        |> Set.toList
                        |> List.filter (\t -> not (Set.member t live))
            in
            reach edges (next ++ rest) (Set.union live (Set.fromList next))
