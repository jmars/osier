module Mid.Wasm.Emit exposing (emitModule)

-- Mid.Wasm.Emit — `Mid.Ir` -> a WebAssembly BINARY module (W1 of the wasm
-- plan: handoff-jsbackend-wasm-plan §2 D6/D7, §3 W1).
--
-- THIS IS A THIRD CONSUMER OF THE SAME TREE (`Mid.Interp` runs it,
-- `Mid.QbeModule` emits QBE IL, `Mid.Js.Emit` emits JavaScript), and it
-- replaces nothing above the IR: the front end, the audit and the runtime
-- splice are `Mid.WasmModule`'s, exactly as they are `Mid.JsModule`'s.
--
-- ======================== WHAT W1 PORTS, AND WHY SO LITTLE ========================
-- The plan's rule for this unit is "port ONLY the constructs ONE chosen small
-- pure Rt defun needs, and refuse every other constructor LOUDLY by name".
-- The chosen seat is `Rt.vecStorePlain` (runtime.mid:6586, the VAL-ARM region
-- — the 40-byte value seam `Mid.Qbe.Lower` calls for every record-literal
-- store and every surface `vecstore`):
--
--     defun Rt.vecStorePlain(vec : word, i : word, val : word) -> word {
--       word e = vec + i * 40;
--       wstore(e, 0, wload(val, 0));  ...  wstore(e, 4, wload(val, 4));
--       return 0;
--     }
--
-- WHY THAT SEAT: it is DETERMINISTIC (arithmetic over its own arguments plus
-- word stores at addresses it computes — no allocation, no GC, no host call,
-- no clock/pid: the plan rules `Rt.getpid` out by name), it is a seat the
-- native lane genuinely emits (not a toy), and its whole tree is this unit's
-- construct set.  MEASURED, not assumed: `node run.js --interpret --dump
-- Rt.vecStorePlain` prints the tree, and the val-arm source text above is the
-- arm the JS/wasm lanes load.
--
-- THE PORTED SET (everything else is a named refusal, the Qbe.Lower header
-- discipline):
--   * `Lit (LNumber n)` — an i64 constant (signed LEB128);
--   * `Var id` — `local.get`; binder ids are mapped to wasm local indices by
--     this module (params first, then every `Let` binder in tree order);
--   * `NoTail` — TRANSPARENT, exactly as `Mid.Qbe.Lower.lowerTail` strips it
--     (Lower.elm:3056): it pins an EMISSION POSITION, not a value;
--   * `Let` with `LetBind` binders — a wasm local per binder, `local.set` in
--     the tree's sequential order (Elm `let`s are sequential, so the order is
--     the semantics);
--   * `If` — a wasm `if` with the i64 result type.  THE CONDITION IS A WORD
--     here (the raw lane's 0/1 word), so it is normalised with
--     `i64.const 0; i64.ne` — nonzero is true, the raw-word convention;
--   * `Unsafe (RawBin RAdd|RMul)` — `i64.add` / `i64.mul`;
--   * `Unsafe (RawWordLoad ptr index)` — `i64.load` at `ptr + 8*index`
--     (the IR's WORD-index contract, not a byte index), align 3, offset 0;
--   * `Unsafe (RawWordStore ptr index value)` — `i64.store` at the same
--     address.  A store produces NO value, so the dead word its `Let` binder
--     is bound to is written as `i64.const 0` — stated here so the binder is
--     never a silent hole in the stack discipline.
--
-- ======================== THE ABI (W1's slice of §2 D3) ========================
-- Every emitted function is `(param i64 ...) -> (result i64)` and every value
-- on the wasm side is a WORD.  Linear memory is the byte-addressed heap the
-- raw nodes assume, and a wasm address is an i32, so a computed word address
-- is narrowed with `i32.wrap_i64` at the load/store — the ONE place the two
-- widths meet.  A `:val` (the 40-byte tagged value) is NOT a word and is NOT
-- ported: crossing one is W2's boundary (box/unbox), and a defun whose body
-- builds one is refused by name rather than mis-lowered.
--
-- MEMORY (plan §8 Q5, decided by measurement here, not by taste): ONE page
-- (64 KiB) minimum, NO maximum (so `memory.grow` stays available to the
-- boot's heap — §2 D7).  The W1 module needs a few KiB; the number is pinned
-- as a constant so a later unit changes it in one place.
--
-- ======================== DETERMINISM (plan §6 R8) ========================
-- The emitted bytes are a function of the defun list the CALLER passes, in
-- the caller's order: nothing here reads a `Dict`'s iteration order, and the
-- only maps consulted (binder id -> local index) are written by this module's
-- own traversal.  Two compiles of one program therefore emit BYTE-IDENTICAL
-- modules, which is the unit's determinism gate.
--
-- WHAT IS DELIBERATELY NOT HERE: imports (W2's host seats), the data section
-- (W4's `qbe_meta` analog), calls between defuns (`GRef` — the chosen seat
-- calls nothing), closures/lambdas, `Case`, the aggregate builders
-- (`Con`/`Tup`/`RecordLit`/...), `Loop`/`Break`/`Continue`, floats and the
-- rest of the raw node set.  Each is a NAMED refusal below, never a silent
-- omission.

import Dict exposing (Dict)
import Mid.Ir exposing (Defun, Exp(..), LetBinder(..), Lit(..), RawBinOp(..), UnsafeNode(..))
import Mid.Wasm.Bin as Bin exposing (Bytes)


-- ============================ THE MODULE ============================


{-| Emit ONE module: the defuns named by `keys`, in that order, each exported
under its `Mid.Ir` key (so the generated JS calls `wasm.exports[key]`), plus
the linear memory under the name `memory`.

`Err` on the FIRST construct this slice cannot lower, and then no bytes at all
— a partial module would be the silent miscompile this package refuses.
-}
emitModule : Dict String Defun -> List String -> Result String Bytes
emitModule defuns keys =
    case sequence (List.map (lookup defuns) keys) of
        Err msg ->
            Err msg

        Ok picked ->
            case sequence (List.map emitFunc picked) of
                Err msg ->
                    Err msg

                Ok funcs ->
                    let
                        arities =
                            distinct (List.map Tuple.first funcs)

                        types =
                            List.map funcType arities

                        typeIndex arity =
                            indexOf arity arities

                        exportEntries =
                            memoryExport :: List.indexedMap funcExport picked

                        codeEntries =
                            List.map (\( _, body ) -> Bin.u32 (List.length body) ++ body) funcs
                    in
                    Ok
                        (Bin.moduleBytes
                            [ Bin.section 1 (Bin.vec types)
                            , Bin.section 3 (Bin.vec (List.map (\a -> Bin.u32 (typeIndex a)) (List.map Tuple.first funcs)))
                            , Bin.section 5 (Bin.vec [ [ 0x00 ] ++ Bin.u32 memoryPages ])
                            , Bin.section 7 (Bin.vec exportEntries)
                            , Bin.section 10 (Bin.vec codeEntries)
                            ]
                        )


{-| ONE page, no maximum — see the header's MEMORY note.
-}
memoryPages : Int
memoryPages =
    1


lookup : Dict String Defun -> String -> Result String Defun
lookup defuns key =
    case Dict.get key defuns of
        Just defun ->
            Ok defun

        Nothing ->
            Err ("wasm: unknown global referenced: " ++ key)


{-| The export entry for one function: its name (the `Mid.Ir` key), kind 0
(a function) and its index.
-}
funcExport : Int -> Defun -> Bytes
funcExport index defun =
    Bin.utf8 defun.key ++ [ 0x00 ] ++ Bin.u32 index


memoryExport : Bytes
memoryExport =
    Bin.utf8 "memory" ++ [ 0x02 ] ++ Bin.u32 0


{-| A function type: 0x60, then the parameter types, then the result types.
Every parameter is i64 and the result is i64 (the header's ABI).
-}
funcType : Int -> Bytes
funcType arity =
    [ 0x60 ] ++ Bin.vec (List.repeat arity [ 0x7E ]) ++ Bin.vec [ [ 0x7E ] ]


-- ============================ ONE FUNCTION ============================


type alias St =
    { next : Int
    , index : Dict Int Int
    }


{-| One defun -> its arity and its CODE BODY (the local declarations, the
expression, and the closing `end`; the enclosing code entry's length prefix is
the caller's).
-}
emitFunc : Defun -> Result String ( Int, Bytes )
emitFunc defun =
    case defun.value of
        Lam lambda ->
            let
                arity =
                    List.length lambda.params

                st0 =
                    { next = arity
                    , index = Dict.fromList (List.indexedMap (\i b -> ( b.id, i )) lambda.params)
                    }
            in
            emitExp st0 lambda.body
                |> Result.map
                    (\( bodyBytes, st1 ) ->
                        let
                            locals =
                                st1.next - arity
                        in
                        ( arity
                        , localDecls locals ++ bodyBytes ++ [ 0x0B ]
                        )
                    )

        _ ->
            Err ("wasm: defun " ++ defun.key ++ " is not a Lam (every program defun is one — Mid.Ir's header)")


{-| The local declarations: ONE group of `count` i64 locals, or nothing when
the defun has no `Let`.  A zero-count group is legal wasm but is not emitted.
-}
localDecls : Int -> Bytes
localDecls count =
    if count <= 0 then
        []

    else
        Bin.vec [ Bin.u32 count ++ [ 0x7E ] ]


-- ============================ EXPRESSIONS ============================
-- Every emission returns the bytes AND the local-allocation state it left
-- behind: a `Let` binder takes the next local index, and the body that follows
-- it must see that index.  (Wasm locals are function-scoped, so the state is
-- threaded, not scoped — the tree's lexical order is what makes the two agree.)


emitExp : St -> Exp -> Result String ( Bytes, St )
emitExp st exp =
    case exp of
        Lit (LNumber n) ->
            Ok ( [ 0x42 ] ++ Bin.s64 n, st )

        Lit lit ->
            refuse ("the literal " ++ litLabel lit ++ " (W1 lowers word literals only — a val-class literal is W2's boundary)")

        Var id ->
            case Dict.get id st.index of
                Just i ->
                    Ok ( [ 0x20 ] ++ Bin.u32 i, st )

                Nothing ->
                    Err
                        ("wasm: unbound binder id "
                            ++ String.fromInt id
                            ++ " (a Var with no local — a tree this emitter did not build)"
                        )

        NoTail inner ->
            -- Transparent, exactly as lowerTail strips it (Lower.elm:3056).
            emitExp st inner

        Let block ->
            emitLet st block.binders block.body

        If block ->
            emitExp st block.cond
                |> Result.andThen
                    (\( condBytes, st1 ) ->
                        emitExp st1 block.thenBranch
                            |> Result.andThen
                                (\( thenBytes, st2 ) ->
                                    emitExp st2 block.elseBranch
                                        |> Result.map
                                            (\( elseBytes, st3 ) ->
                                                ( condBytes
                                                    ++ wordTruth
                                                    ++ [ 0x04, 0x7E ]
                                                    ++ thenBytes
                                                    ++ [ 0x05 ]
                                                    ++ elseBytes
                                                    ++ [ 0x0B ]
                                                , st3
                                                )
                                            )
                                )
                    )

        Unsafe node ->
            emitUnsafe st node

        other ->
            refuse (expLabel other)


{-| A word condition -> the i32 an `if` wants: `i64.const 0; i64.ne`.
-}
wordTruth : Bytes
wordTruth =
    [ 0x42, 0x00, 0x52 ]


emitLet : St -> List LetBinder -> Exp -> Result String ( Bytes, St )
emitLet st binders body =
    case binders of
        [] ->
            emitExp st body

        binder :: rest ->
            case binder of
                LetDestruct _ ->
                    refuse "a destructuring Let (LetDestruct) — its failure path is a Case, which W1 does not lower"

                LetBind bind ->
                    emitExp st bind.value
                        |> Result.andThen
                            (\( valueBytes, st1 ) ->
                                let
                                    idx =
                                        st1.next

                                    st2 =
                                        { st1 | next = idx + 1, index = Dict.insert bind.binder.id idx st1.index }
                                in
                                emitLet st2 rest body
                                    |> Result.map
                                        (\( bodyBytes, st3 ) ->
                                            ( valueBytes ++ [ 0x21 ] ++ Bin.u32 idx ++ bodyBytes, st3 )
                                        )
                            )


-- ============================ RAW NODES ============================


emitUnsafe : St -> UnsafeNode -> Result String ( Bytes, St )
emitUnsafe st node =
    case node of
        RawBin { op, a, b } ->
            case rawBinOpcode op of
                Just opcode ->
                    emitExp st a
                        |> Result.andThen
                            (\( aBytes, st1 ) ->
                                emitExp st1 b
                                    |> Result.map (\( bBytes, st2 ) -> ( aBytes ++ bBytes ++ [ opcode ], st2 ))
                            )

                Nothing ->
                    refuse ("the RawBin op " ++ rawBinLabel op ++ " (W1 lowers RAdd and RMul — the two the chosen seat needs)")

        RawWordLoad { ptr, index } ->
            emitExp st ptr
                |> Result.andThen
                    (\( ptrBytes, st1 ) ->
                        emitExp st1 index
                            |> Result.map
                                (\( indexBytes, st2 ) ->
                                    ( wordAddr ptrBytes indexBytes ++ [ 0x29, 0x03, 0x00 ], st2 )
                                )
                    )

        RawWordStore { ptr, index, value } ->
            emitExp st ptr
                |> Result.andThen
                    (\( ptrBytes, st1 ) ->
                        emitExp st1 index
                            |> Result.andThen
                                (\( indexBytes, st2 ) ->
                                    emitExp st2 value
                                        |> Result.map
                                            (\( valueBytes, st3 ) ->
                                                ( wordAddr ptrBytes indexBytes
                                                    ++ valueBytes
                                                    ++ [ 0x37, 0x03, 0x00 ]
                                                    ++ deadWord
                                                , st3
                                                )
                                            )
                                )
                    )

        other ->
            refuse ("the raw node " ++ unsafeLabel other)


{-| The address of word `index` of the buffer at `ptr`: `ptr + 8*index`, then
narrowed to the i32 a wasm memory operand is.  The index is a WORD index (the
`RawWordLoad`/`RawWordStore` contract), which is why the stride is 8.
-}
wordAddr : Bytes -> Bytes -> Bytes
wordAddr ptrBytes indexBytes =
    ptrBytes
        ++ indexBytes
        ++ [ 0x42, 0x08, 0x7E, 0x7C, 0xA7 ]


{-| A store's dead word: the `Let` binder a store is bound to holds nothing,
so the stack gets a zero rather than a hole.
-}
deadWord : Bytes
deadWord =
    [ 0x42, 0x00 ]


rawBinOpcode : RawBinOp -> Maybe Int
rawBinOpcode op =
    case op of
        RAdd ->
            Just 0x7C

        RMul ->
            Just 0x7E

        _ ->
            Nothing


rawBinLabel : RawBinOp -> String
rawBinLabel op =
    case op of
        RAdd ->
            "RAdd"

        RSub ->
            "RSub"

        RMul ->
            "RMul"

        RDiv ->
            "RDiv"

        RBitAnd ->
            "RBitAnd"

        RBitOr ->
            "RBitOr"

        RBitXor ->
            "RBitXor"

        RShl ->
            "RShl"

        RShAr ->
            "RShAr"

        RShR ->
            "RShR"


-- ============================ NAMES FOR REFUSALS ============================
-- Every constructor this slice does not lower is refused BY NAME — the same
-- discipline `Mid.Qbe.Lower`'s header states, and the reason a missed arm is a
-- compile error rather than a silent gap: these matches are exhaustive, so a
-- constructor added to `Mid.Ir` fails the build here.


expLabel : Exp -> String
expLabel exp =
    case exp of
        Lit lit ->
            "the literal " ++ litLabel lit

        Var _ ->
            "Var"

        GRef ref ->
            "GRef " ++ ref.key ++ " (a call between defuns — W1 emits a defun that calls nothing)"

        StreamRef _ ->
            "StreamRef"

        Lam _ ->
            "Lam (a nested closure)"

        NoTail _ ->
            "NoTail"

        App _ ->
            "App"

        PrimApp _ ->
            "PrimApp"

        Let _ ->
            "Let"

        Case _ ->
            "Case"

        Con _ ->
            "Con"

        Tup _ ->
            "Tup"

        RecordLit _ ->
            "RecordLit"

        RecordGet _ _ ->
            "RecordGet"

        RecordUpdate _ ->
            "RecordUpdate"

        ListLit _ ->
            "ListLit"

        If _ ->
            "If"

        ShortAnd _ ->
            "ShortAnd"

        ShortOr _ ->
            "ShortOr"

        NotEqual _ ->
            "NotEqual"

        Loop _ ->
            "Loop"

        Break ->
            "Break"

        Continue ->
            "Continue"

        Unsafe _ ->
            "Unsafe"


litLabel : Lit -> String
litLabel lit =
    case lit of
        LNumber _ ->
            "LNumber"

        LNumberBig _ ->
            "LNumberBig (an i64 literal outside 2^53 — the host-exact digits need a big-int path)"

        LFloat _ ->
            "LFloat"

        LString _ ->
            "LString"

        LSymbol _ ->
            "LSymbol"

        LBoolean _ ->
            "LBoolean"


unsafeLabel : UnsafeNode -> String
unsafeLabel node =
    case node of
        RawCall _ ->
            "RawCall"

        RawTagOf _ ->
            "RawTagOf"

        RawPayload _ ->
            "RawPayload"

        RawMkValue _ ->
            "RawMkValue"

        RawAllocVector _ ->
            "RawAllocVector"

        RawVecLoad _ ->
            "RawVecLoad"

        RawVecAddr _ ->
            "RawVecAddr"

        RawVecStore _ ->
            "RawVecStore"

        RawVecBody _ ->
            "RawVecBody"

        RawVecLen _ ->
            "RawVecLen"

        RawStrByte _ ->
            "RawStrByte"

        WithRoots _ ->
            "WithRoots"

        RawPayload32 _ ->
            "RawPayload32"

        RawTagIs _ ->
            "RawTagIs"

        RawBin _ ->
            "RawBin"

        RawUn _ ->
            "RawUn"

        RawCmp _ ->
            "RawCmp"

        RawFltBin _ ->
            "RawFltBin"

        RawFltCmp _ ->
            "RawFltCmp"

        RawIToF _ ->
            "RawIToF"

        RawLoadFlt _ ->
            "RawLoadFlt"

        RawAllocRaw _ ->
            "RawAllocRaw"

        RawByteLoad _ ->
            "RawByteLoad"

        RawByteStore _ ->
            "RawByteStore"

        RawWordLoad _ ->
            "RawWordLoad"

        RawWordStore _ ->
            "RawWordStore"

        RawMemLoad _ ->
            "RawMemLoad"

        RawMemStore _ ->
            "RawMemStore"

        RawCallRaw _ ->
            "RawCallRaw"

        RawCallExtern _ ->
            "RawCallExtern"

        RawCallAgg _ ->
            "RawCallAgg"

        RawDataAddr _ ->
            "RawDataAddr"

        RawCStr _ ->
            "RawCStr"

        RawSym _ ->
            "RawSym"

        RawAllocN _ ->
            "RawAllocN"

        RawTailCall _ ->
            "RawTailCall"


refuse : String -> Result String a
refuse what =
    Err
        ("wasm: "
            ++ what
            ++ " is not ported by the W1 emitter (Mid.Wasm.Emit's header lists the ported set: word literals, binders, let, if, and the RawBin RAdd/RMul + RawWordLoad/RawWordStore raw nodes)"
        )


-- ============================ SMALL HELPERS ============================


distinct : List Int -> List Int
distinct items =
    List.foldl
        (\x acc ->
            if List.member x acc then
                acc

            else
                acc ++ [ x ]
        )
        []
        items


indexOf : Int -> List Int -> Int
indexOf wanted items =
    let
        go i rest =
            case rest of
                [] ->
                    0

                x :: more ->
                    if x == wanted then
                        i

                    else
                        go (i + 1) more
    in
    go 0 items


sequence : List (Result String a) -> Result String (List a)
sequence results =
    List.foldr (Result.map2 (::)) (Ok []) results
