module Mid.Wasm.Emit exposing (emitBoundaryModule, emitModule)

-- Mid.Wasm.Emit — `Mid.Ir` -> a WebAssembly BINARY module (W1 of the wasm
-- plan: handoff-jsbackend-wasm-plan §2 D6/D7, §3 W1; the JS<->wasm BOUNDARY is
-- W2, handoff-jsbackend-w2-ctx).
--
-- THIS IS A THIRD CONSUMER OF THE SAME TREE (`Mid.Interp` runs it,
-- `Mid.QbeModule` emits QBE IL, `Mid.Js.Emit` emits JavaScript), and it
-- replaces nothing above the IR: the front end, the audit and the runtime
-- splice are `Mid.WasmModule`'s, exactly as they are `Mid.JsModule`'s.
--
-- ======================== TWO MODES ========================
-- `emitModule` is W1's mode: the reached mid defuns as a module, every function
-- `(i64..) -> i64`, no helpers, no heap — the shape `Rt.vecStorePlain` needed
-- and the shape a host that stages raw WORDS drives.
--
-- `emitBoundaryModule` is W2's: the same defuns PLUS the marshalling surface
-- the generated JS host calls (§2 D3) —
--
--     __box_int(i64) -> i64          __unbox_int(i64) -> i64
--     __box_bool(i64) -> i64         __unbox_bool(i64) -> i64
--     __box_float(i64 bits) -> i64   __unbox_float(i64 bits) -> i64
--     __box_nil() -> i64             __unbox_tag(i64) -> i64
--     __box_string(i64 ptr, i64 len) -> i64    __unbox_data(i64) -> i64
--     __box_symbol(i64 ptr, i64 len) -> i64    __unbox_len(i64) -> i64
--     __box_cons(i64 car, i64 cdr) -> i64      __vec_get(i64 v, i64 i) -> i64
--     __box_vector(i64 n, i64 args) -> i64
--     __reset()
--
-- plus a BUMP HEAP (`__alloc`, a mutable i64 global, `memory.grow`) and the
-- rawcall seats as wasm IMPORTS (`env.getpid` etc.) that the JS host provides
-- over node (§2 D3(ii)).
--
-- ======================== THE ABI (W2's slice of §2 D3) ========================
-- A `:val` (the 40-byte tagged value, `Mid.RtLayout.valLayout`) lives in wasm
-- linear memory.  A boundary value crosses as an i64 POINTER to that cell —
-- NOT as the QBE val arm's by-value 40-byte blit.  The two agree observationally
-- for this unit's served set because every served seat only READS its arguments
-- and the host copies (boxes) every value it passes in, so no aliasing of a
-- caller's storage is observable; making the by-value convention byte-exact is
-- W4's business (plan §3 W4), not a silent claim here.
--
-- THE CELL (valLayout): tag i32 at offset 0, payload word i at
-- `payloadBase + wordBytes*i` (8 + 8i), size `valSizeBytes` (40).  A string's
-- payload word 0 is its UTF-8 byte pointer and word 1 its BYTE length; a
-- symbol's word 0 is a NUL-terminated name; a cons's word 0 is the pair array
-- (element 0 = car, element 1 = cdr, elements 40 bytes apart).
--
-- ======================== THE PORTED SET ========================
-- W1 ported word literals, binders, `let`, `if` and RawBin RAdd/RMul +
-- RawWordLoad/Store (one small Rt defun's needs).  W2 ADDS exactly the nodes
-- the boundary's served seats need — each one a named constructor here, and
-- every other constructor still refused BY NAME (the matches are exhaustive,
-- so a new `Mid.Ir` constructor fails the build):
--
--   * `If` — the condition is a BOOLEAN `:val` (the val arm's `If` tests
--     `tag==3 && payload==0`; MEASURED in the val-arm .ssa of Rt.number?),
--     not W1's bare word;
--   * `ShortOr` — the val arm's `||` over boolean values, normalising to a
--     canonical boxed true/false;
--   * `Unsafe (RawTagIs v t)` — `i32.load(v+0) == t` as an i64 word 0/1;
--   * `Unsafe (RawPayload v w)` / `RawPayload32 v w` — the i64 / sign-extended
--     i32 payload word at `v + payloadBase + wordBytes*w`;
--   * `Unsafe (RawMkValue tag words)` — `__alloc(40)` + the tag + the payload
--     words (the heap cell every mknum/mkbool builds);
--   * `Unsafe (RawVecBody v)` — the element base (payload word 0);
--   * `Unsafe (RawVecLoad {vec,index})` — the element ADDRESS, 40-byte stride
--     (the value is that cell; the host unboxes it);
--   * `Unsafe (RawCallRaw {sym,args})` — a call to a declared wasm IMPORT.
--   * `Unsafe (RawCall {sym,args})` [W3] — a call to a PROGRAM defun of this
--     compile (a user `.mid` module's `call`, or `call Rt.<exported>`): a
--     direct wasm `call` by the callee's function index, plus the reach edge
--     `Mid.WasmModule.grefs` takes from the same node;
--   * `Unsafe (RawCmp {op,a,b})` [W3] — the mid lane's raw word comparison; all
--     six ops are one signed i64 instruction plus the 0/1 widening;
--   * `RawBin RSub` [W3] — the second arithmetic op (unary minus is `0 - w`).
--
-- ======================== THE HEAP (plan §5 item 1, R7) ========================
-- THE ROOTING RULE IS ENFORCED BY CONSTRUCTION HERE, not by the runtime's GC:
-- the wasm side owns a BUMP ALLOCATOR over linear memory, and the generated
-- host calls `__reset` after EVERY boundary call, so a boxed value never
-- outlives the call that made it (§2 D3's box-call-unbox-within-one-call
-- convention, plan §8 Q4).  No collection runs, so a pointer cannot go stale
-- inside a call, and nothing is left to go stale across one.  The Mid GC is
-- W4's (it is mid code and lands in wasm natively there).
--
-- ======================== DETERMINISM (plan §6 R8) ========================
-- The emitted bytes are a function of the defun list the CALLER passes, in
-- the caller's order, plus the import list in first-encounter tree order
-- (deduplicated, never sorted by a Dict walk): nothing here reads a `Dict`'s
-- iteration order.  Two compiles of one program emit BYTE-IDENTICAL modules.
--
-- WHAT IS DELIBERATELY NOT HERE: the data section (W4's `qbe_meta` analog),
-- calls between defuns (`GRef`/`RawCall`), closures/lambdas, `Case`, the
-- aggregate builders (`Con`/`Tup`/`RecordLit`/...), `Loop`/`Break`/`Continue`,
-- the float-word nodes and the rest of the raw node set.  Each is a NAMED
-- refusal below.

import Dict exposing (Dict)
import Mid.Ir exposing (Defun, Exp(..), LetBinder(..), Lit(..), RawBinOp(..), RawCmpOp(..), RawFltBinOp(..), RawFltCmpOp(..), UnsafeNode(..))
import Mid.RtLayout as RtLayout
import Mid.Wasm.Bin as Bin exposing (Bytes)


-- ============================ THE MODULE ============================


{-| W1's mode: the defuns named by `keys`, in that order, each exported under
its `Mid.Ir` key, plus the linear memory under the name `memory`.
-}
emitModule : Dict String Defun -> List String -> Result String Bytes
emitModule =
    emitWith False


{-| W2's mode: the same module plus the boundary's box/unbox helpers, its bump
heap and its rawcall imports.  See this module's header.
-}
emitBoundaryModule : Dict String Defun -> List String -> Result String Bytes
emitBoundaryModule =
    emitWith True


emitWith : Bool -> Dict String Defun -> List String -> Result String Bytes
emitWith boundary defuns keys =
    case sequence (List.map (lookup defuns) keys) of
        Err msg ->
            Err msg

        Ok picked ->
            let
                imports =
                    if boundary then
                        collectImports picked

                    else
                        []
            in
            case checkImports imports of
                Err msg ->
                    Err msg

                Ok () ->
                    let
                        importCount =
                            List.length imports

                        helperNames =
                            if boundary then
                                boundaryHelpers

                            else
                                []

                        fx =
                            { alloc =
                                if boundary then
                                    Just importCount

                                else
                                    Nothing
                            , helpers =
                                Dict.fromList
                                    (List.indexedMap
                                        (\i n -> ( n, importCount + i ))
                                        helperNames
                                    )
                            , imports =
                                Dict.fromList
                                    (List.indexedMap (\i ( sym, _ ) -> ( sym, i )) imports)
                            , funcs =
                                -- W3: the PROGRAM defuns' function indices, so a
                                -- mid defun's `RawCall` to another defun of this
                                -- compile is a direct wasm `call` (both halves are
                                -- in ONE module — that is the split's point).
                                Dict.fromList
                                    (List.indexedMap
                                        (\i d -> ( d.key, importCount + List.length helperNames + i ))
                                        picked
                                    )
                            }
                    in
                    case sequence (List.map (helperFunc fx) helperNames) of
                        Err msg ->
                            Err msg

                        Ok helpers ->
                            case sequence (List.map (emitFunc fx) picked) of
                                Err msg ->
                                    Err msg

                                Ok funcs ->
                                    Ok
                                        (assemble boundary
                                            imports
                                            helpers
                                            funcs
                                            picked
                                        )


type alias Helper =
    { name : String
    , arity : Int
    , results : Int
    , body : Bytes
    }


assemble :
    Bool
    -> List ( String, Int )
    -> List Helper
    -> List ( Int, Bytes )
    -> List Defun
    -> Bytes
assemble boundary imports helpers funcs picked =
    let
        typeKey params results =
            params * 2 + results

        helperKeys =
            List.map (\h -> typeKey h.arity h.results) helpers

        funcKeys =
            List.map (\( a, _ ) -> typeKey a 1) funcs

        allKeys =
            helperKeys ++ funcKeys

        -- imports' types must be in the table too (an import entry names one),
        -- but they are NOT function-section entries.
        keys =
            distinct (List.map (\( _, a ) -> typeKey a 1) imports ++ allKeys)

        types =
            List.map
                (\k ->
                    let
                        results =
                            modBy 2 k

                        params =
                            k // 2
                    in
                    funcType params results
                )
                keys

        typeIndex k =
            indexOf k keys

        importCount =
            List.length imports

        helperCount =
            List.length helpers

        importEntries =
            List.map
                (\( sym, arity ) ->
                    Bin.utf8 "env" ++ Bin.utf8 sym ++ [ 0x00 ] ++ Bin.u32 (typeIndex (typeKey arity 1))
                )
                imports

        helperExports =
            List.indexedMap
                (\i h -> Bin.utf8 h.name ++ [ 0x00 ] ++ Bin.u32 (importCount + i))
                helpers

        funcExports =
            List.indexedMap
                (\i defun ->
                    Bin.utf8 defun.key ++ [ 0x00 ] ++ Bin.u32 (importCount + helperCount + i)
                )
                picked

        helperCodes =
            List.map (\h -> Bin.u32 (List.length h.body) ++ h.body) helpers

        funcCodes =
            List.map (\( _, body ) -> Bin.u32 (List.length body) ++ body) funcs

        globalSection =
            if boundary then
                [ Bin.section 6
                    (Bin.vec
                        [ [ 0x7E, 0x01 ] ++ i64c arenaBase ++ [ 0x0B ] ]
                    )
                ]

            else
                []

        importSection =
            if List.isEmpty imports then
                []

            else
                [ Bin.section 2 (Bin.vec importEntries) ]
    in
    Bin.moduleBytes
        (List.concat
            [ [ Bin.section 1 (Bin.vec types) ]
            , importSection
            , [ Bin.section 3
                    (Bin.vec (List.map (\k -> Bin.u32 (typeIndex k)) allKeys))
              ]
            , [ Bin.section 5 (Bin.vec [ [ 0x00 ] ++ Bin.u32 memoryPages ]) ]
            , globalSection
            , [ Bin.section 7
                    (Bin.vec (memoryExport :: (helperExports ++ funcExports)))
              ]
            , [ Bin.section 10 (Bin.vec (helperCodes ++ funcCodes)) ]
            ]
        )


{-| ONE memory: the minimum page count.  With no maximum, `memory.grow` stays
available to the boundary heap (§2 D7, §8 Q5).
-}
memoryPages : Int
memoryPages =
    1


{-| The bump heap starts here — above the host's staging area (the generated
host stages string bytes and pointer arrays in the first KiB) and inside the
minimum page (64 KiB), so a small boundary call never grows memory.
-}
arenaBase : Int
arenaBase =
    4096


memoryExport : Bytes
memoryExport =
    Bin.utf8 "memory" ++ [ 0x02 ] ++ Bin.u32 0


{-| A function type: 0x60, then the parameter types, then the result types.
Every parameter is i64; the result is i64 for every function except `__reset`
(arity 0, no result), which is the ONE void seat in the boundary surface.
-}
funcType : Int -> Int -> Bytes
funcType arity results =
    [ 0x60 ]
        ++ Bin.vec (List.repeat arity [ 0x7E ])
        ++ Bin.vec (List.repeat results [ 0x7E ])


lookup : Dict String Defun -> String -> Result String Defun
lookup defuns key =
    case Dict.get key defuns of
        Just defun ->
            Ok defun

        Nothing ->
            Err ("wasm: unknown global referenced: " ++ key)


-- ============================ IMPORTS ============================
-- §2 D3(ii): the rawcall seats are wasm IMPORTS the generated JS host provides
-- over node.  The list is built from the CALLS a module actually makes (first
-- encounter in tree order, deduplicated), so a module that calls nothing
-- imports nothing — an unused import would be a seat the host must supply for
-- no reason, and a missing one is a link error.


{-| `(symbol, arity)` for every `RawCallRaw` in the picked defuns.  A symbol
reached at two DIFFERENT arities is refused by `importArityOk` (one import has
one type).
-}
collectImports : List Defun -> List ( String, Int )
collectImports defuns =
    dedupePairs (List.concatMap (\d -> collectIn d.value) defuns)


dedupePairs : List ( String, Int ) -> List ( String, Int )
dedupePairs pairs =
    dedupePairsGo [] pairs


dedupePairsGo : List String -> List ( String, Int ) -> List ( String, Int )
dedupePairsGo seen pairs =
    case pairs of
        [] ->
            []

        ( s, a ) :: rest ->
            if List.member s seen then
                dedupePairsGo seen rest

            else
                ( s, a ) :: dedupePairsGo (s :: seen) rest


collectIn : Exp -> List ( String, Int )
collectIn exp =
    case exp of
        Lit _ ->
            []

        Var _ ->
            []

        GRef _ ->
            []

        StreamRef _ ->
            []

        Lam l ->
            collectIn l.body

        NoTail inner ->
            collectIn inner

        App app ->
            collectIn app.fn ++ List.concatMap collectIn app.args

        PrimApp app ->
            List.concatMap collectIn app.args

        Let block ->
            List.concatMap collectIn (letValues block.binders) ++ collectIn block.body

        Case branch ->
            collectIn branch.scrutinee
                ++ List.concatMap (\a -> collectIn a.body) branch.alts

        Con con ->
            List.concatMap collectIn con.args

        Tup es ->
            List.concatMap collectIn es

        RecordLit setters ->
            List.concatMap (\p -> collectIn (Tuple.second p)) setters

        RecordGet rec _ ->
            collectIn rec

        RecordUpdate update ->
            collectIn update.base
                ++ List.concatMap (\p -> collectIn (Tuple.second p)) update.updates

        ListLit es ->
            List.concatMap collectIn es

        If block ->
            collectIn block.cond ++ collectIn block.thenBranch ++ collectIn block.elseBranch

        ShortAnd block ->
            collectIn block.left ++ collectIn block.right

        ShortOr block ->
            collectIn block.left ++ collectIn block.right

        NotEqual block ->
            collectIn block.left ++ collectIn block.right

        Loop block ->
            collectIn block.cond ++ collectIn block.body

        Break ->
            []

        Continue ->
            []

        Unsafe node ->
            collectUnsafe node


collectUnsafe : UnsafeNode -> List ( String, Int )
collectUnsafe node =
    case node of
        RawCallRaw { sym, args } ->
            ( sym, List.length args ) :: List.concatMap collectIn args

        RawCall r ->
            List.concatMap collectIn r.args

        RawCmp r ->
            collectIn r.a ++ collectIn r.b

        RawMkValue mk ->
            List.concatMap collectIn mk.words

        RawTagIs r ->
            collectIn r.value

        RawPayload r ->
            collectIn r.value

        RawPayload32 r ->
            collectIn r.value

        RawVecBody body ->
            collectIn body.value

        RawVecLoad r ->
            collectIn r.vec ++ collectIn r.index

        RawBin r ->
            collectIn r.a ++ collectIn r.b

        RawWordLoad r ->
            collectIn r.ptr ++ collectIn r.index

        RawWordStore r ->
            collectIn r.ptr ++ collectIn r.index ++ collectIn r.value

        _ ->
            []


{-| Every import must have ONE arity: two call sites at different arities for
one symbol would need two types and one import table row cannot carry both.
The check is a named refusal rather than a silently-picked arity.
-}
checkImports : List ( String, Int ) -> Result String ()
checkImports pairs =
    case pairs of
        [] ->
            Ok ()

        ( sym, _ ) :: rest ->
            let
                arities =
                    distinct (List.map Tuple.second (List.filter (\( s, _ ) -> s == sym) pairs))
            in
            if List.length arities <= 1 then
                checkImports rest

            else
                Err
                    ("wasm: the import "
                        ++ sym
                        ++ " is called at two different arities "
                        ++ String.join "/" (List.map String.fromInt arities)
                        ++ " — one wasm import has one type"
                    )


-- ============================ THE BOUNDARY HELPERS ============================
-- Hand-written wasm, one function per entry of `boundaryHelpers`, in that
-- order: `__alloc` first (every other helper calls it) and the exported
-- marshalling surface after.  All parameters and results are i64; a cell
-- pointer is an i64 holding an i32 address.
--
-- WHY THEY ARE NOT `Mid.Ir` TREES: they are the ABI itself — the boundary's
-- caller-side convention — not program code.  A tree would have to name
-- `RawAllocN`, `RawMemStore` and the payload widths anyway, and would then be
-- indistinguishable from a defun the program could reach.  The names all begin
-- with `__` and no `Mid.Ir` key can (`Rt.*` and source module keys).


boundaryHelpers : List String
boundaryHelpers =
    [ "__alloc"
    , "__box_int"
    , "__box_bool"
    , "__box_float"
    , "__box_nil"
    , "__box_string"
    , "__box_symbol"
    , "__box_cons"
    , "__box_vector"
    , "__vec_get"
    , "__unbox_tag"
    , "__unbox_int"
    , "__unbox_float"
    , "__unbox_bool"
    , "__unbox_data"
    , "__unbox_len"
    , "__reset"
    ]


{-| One helper: its name, parameter count, result count and CODE BODY (local
declarations, code, end).
-}
helperFunc : Fx -> String -> Result String Helper
helperFunc fx name =
    let
        allocCall =
            case fx.alloc of
                Just i ->
                    Ok (callIdx i)

                Nothing ->
                    Err "wasm: the boundary helpers need the heap (this module was emitted without it)"
    in
    case name of
        "__alloc" ->
            allocCall
                |> Result.map
                    (\_ ->
                        { name = name
                        , arity = 1
                        , results = 1
                        , body = localGroups [ 2 ] ++ allocBody ++ [ 0x0B ]
                        }
                    )

        "__box_int" ->
            allocCall
                |> Result.map (\a -> { name = name, arity = 1, results = 1, body = localGroups [ 1 ] ++ boxCell a 1 0 [ lget 0 ] ++ [ 0x0B ] })

        "__box_bool" ->
            allocCall
                |> Result.map (\a -> { name = name, arity = 1, results = 1, body = localGroups [ 1 ] ++ boxCell a 1 3 [ lget 0 ] ++ [ 0x0B ] })

        "__box_float" ->
            allocCall
                |> Result.map (\a -> { name = name, arity = 1, results = 1, body = localGroups [ 1 ] ++ boxCell a 1 12 [ lget 0 ] ++ [ 0x0B ] })

        "__box_nil" ->
            allocCall
                |> Result.map (\a -> { name = name, arity = 0, results = 1, body = localGroups [ 1 ] ++ boxCell a 0 5 [] ++ [ 0x0B ] })

        "__box_string" ->
            allocCall
                |> Result.map (\a -> { name = name, arity = 2, results = 1, body = localGroups [ 2 ] ++ boxText a 1 ++ [ 0x0B ] })

        "__box_symbol" ->
            allocCall
                |> Result.map (\a -> { name = name, arity = 2, results = 1, body = localGroups [ 2 ] ++ boxText a 2 ++ [ 0x0B ] })

        "__box_cons" ->
            allocCall
                |> Result.map (\a -> { name = name, arity = 2, results = 1, body = localGroups [ 2 ] ++ boxCons a ++ [ 0x0B ] })

        "__box_vector" ->
            allocCall
                |> Result.map (\a -> { name = name, arity = 2, results = 1, body = localGroups [ 3 ] ++ boxVector a ++ [ 0x0B ] })

        "__vec_get" ->
            Ok { name = name, arity = 2, results = 1, body = localGroups [] ++ elemAddr (load64 (off (lget 0) payloadBase)) (lget 1) ++ [ 0x0B ] }

        "__unbox_tag" ->
            Ok { name = name, arity = 1, results = 1, body = localGroups [] ++ load32 (lget 0) ++ [ 0xAD, 0x0B ] }

        "__unbox_int" ->
            Ok { name = name, arity = 1, results = 1, body = localGroups [] ++ load64 (off (lget 0) payloadBase) ++ [ 0x0B ] }

        "__unbox_float" ->
            Ok { name = name, arity = 1, results = 1, body = localGroups [] ++ load64 (off (lget 0) payloadBase) ++ [ 0x0B ] }

        "__unbox_bool" ->
            Ok { name = name, arity = 1, results = 1, body = localGroups [] ++ load64 (off (lget 0) payloadBase) ++ [ 0x0B ] }

        "__unbox_data" ->
            Ok { name = name, arity = 1, results = 1, body = localGroups [] ++ load64 (off (lget 0) payloadBase) ++ [ 0x0B ] }

        "__unbox_len" ->
            Ok { name = name, arity = 1, results = 1, body = localGroups [] ++ load64 (off (lget 0) (payloadBase + wordWidth)) ++ [ 0x0B ] }

        _ ->
            Ok { name = name, arity = 0, results = 0, body = localGroups [] ++ i64c arenaBase ++ gset 0 ++ [ 0x0B ] }


{-| `__alloc(n)`: align n up to 8, take the bump pointer, grow memory by whole
pages if the block would not fit, advance the pointer, return the OLD one.

Locals: 1 = p, 2 = end.
-}
allocBody : Bytes
allocBody =
    List.concat
        [ [ 0x23 ] ++ Bin.u32 0 ++ lset 1
        , lget 0
        , i64c 7
        , [ 0x7C, 0x42 ]
        , Bin.s64 -8
        , [ 0x83, 0x20 ]
        , Bin.u32 1
        , [ 0x7C, 0x21 ]
        , Bin.u32 2
        , lget 2
        , memBytes
        , [ 0x56, 0x04, 0x40 ]
        , lget 2
        , memBytes
        , [ 0x7D ]
        , i64c 65535
        , [ 0x7C ]
        , i64c 65536
        , [ 0x80, 0xA7, 0x40, 0x00, 0x1A, 0x0B ]
        , lget 2
        , gset 0
        , lget 1
        ]


{-| `memory.size` as the i64 byte count of the memory.
-}
memBytes : Bytes
memBytes =
    [ 0x3F, 0x00, 0xAD ] ++ i64c 65536 ++ [ 0x7E ]


{-| A cell write shared by the scalar boxes: allocate 40 bytes into local 1,
write the tag and the payload words, return the cell.
-}
boxCell : Bytes -> Int -> Int -> List Bytes -> Bytes
boxCell allocCall cell tag payloadWords =
    List.concat
        [ i64c valSize
        , allocCall
        , lset cell
        , store32 (lget cell) (i32c tag)
        ]
        ++ List.concat
            (List.indexedMap
                (\i w -> store64 (off (lget cell) (payloadBase + wordWidth * i)) w)
                payloadWords
            )
        ++ lget cell


{-| `__box_string` / `__box_symbol`: copy the host's staging bytes into an
arena buffer, NUL-terminate it, and build the cell (tag 1 = string, 2 =
symbol).  Locals: 2 = buf, 3 = cell.
-}
boxText : Bytes -> Int -> Bytes
boxText allocCall tag =
    List.concat
        [ lget 1
        , i64c 1
        , [ 0x7C ]
        , allocCall
        , lset 2
        , w32 (lget 2)
        , w32 (lget 0)
        , w32 (lget 1)
        , [ 0xFC, 0x0A, 0x00, 0x00 ]
        , store8 ([ 0x20 ] ++ Bin.u32 2 ++ lget 1 ++ [ 0x7C ]) (i32c 0)
        , i64c valSize
        , allocCall
        , lset 3
        , store32 (lget 3) (i32c tag)
        , store64 (off (lget 3) payloadBase) (lget 2)
        , store64 (off (lget 3) (payloadBase + wordWidth)) (lget 1)
        , lget 3
        ]


{-| `__box_cons(car, cdr)`: a pair array of two 40-byte cells, then the cons
cell whose payload words are the two element ADDRESSES.  Locals: 2 = pair,
3 = cell.
-}
boxCons : Bytes -> Bytes
boxCons allocCall =
    List.concat
        [ i64c (2 * valSize)
        , allocCall
        , lset 2
        , w32 (lget 2)
        , w32 (lget 0)
        , i32c valSize
        , [ 0xFC, 0x0A, 0x00, 0x00 ]
        , w32 (off (lget 2) valSize)
        , w32 (lget 1)
        , i32c valSize
        , [ 0xFC, 0x0A, 0x00, 0x00 ]
        , i64c valSize
        , allocCall
        , lset 3
        , store32 (lget 3) (i32c 4)
        , store64 (off (lget 3) payloadBase) (lget 2)
        , store64 (off (lget 3) (payloadBase + wordWidth)) (off (lget 2) valSize)
        , lget 3
        ]


{-| `__box_vector(n, args)`: the runtime's vector shape from n boxed element
cells — element 0 is the ADT's tag SYMBOL for a constructor value and just the
first element for a plain vector, because the runtime makes no distinction
(`Rt.con` builds the same {tag, args..} array `absvector` builds).  `args` is a
host-staged array of n pointers, allocated through `__alloc` too, so it is
inside the same reset window.

Locals: 2 = i, 3 = body, 4 = cell.
-}
boxVector : Bytes -> Bytes
boxVector allocCall =
    List.concat
        [ lget 0
        , i64c valSize
        , [ 0x7E ]
        , allocCall
        , lset 3
        , i64c 0
        , lset 2
        , [ 0x02, 0x40, 0x03, 0x40 ]
        , lget 2
        , lget 0
        , [ 0x5A, 0x0D, 0x01 ]
        , w32 (elemAddr (lget 3) (lget 2))
        , w32 (load64 (dynOff (lget 1) (lget 2)))
        , i32c valSize
        , [ 0xFC, 0x0A, 0x00, 0x00 ]
        , lget 2
        , i64c 1
        , [ 0x7C ]
        , lset 2
        , [ 0x0C, 0x00, 0x0B, 0x0B ]
        , i64c valSize
        , allocCall
        , lset 4
        , store32 (lget 4) (i32c 10)
        , store64 (off (lget 4) payloadBase) (lget 3)
        , store64 (off (lget 4) (payloadBase + wordWidth)) (lget 0)
        , lget 4
        ]


{-| The element ADDRESS of a vector/cons body: `base + 40*i`.
-}
elemAddr : Bytes -> Bytes -> Bytes
elemAddr base i =
    base ++ i ++ i64c valSize ++ [ 0x7E, 0x7C ]


{-| `address + word-index * 8` for a raw pointer array.
-}
dynOff : Bytes -> Bytes -> Bytes
dynOff base i =
    base ++ i ++ i64c wordWidth ++ [ 0x7E, 0x7C ]


-- ============================ ONE FUNCTION ============================


type alias Fx =
    { alloc : Maybe Int
    , helpers : Dict String Int
    , imports : Dict String Int
    , funcs : Dict String Int
    }


type alias St =
    { next : Int
    , index : Dict Int Int
    , fx : Fx
    }


{-| One defun -> its arity and its CODE BODY (the local declarations, the
expression, and the closing `end`; the enclosing code entry's length prefix is
the caller's).
-}
emitFunc : Fx -> Defun -> Result String ( Int, Bytes )
emitFunc fx defun =
    case defun.value of
        Lam lambda ->
            let
                arity =
                    List.length lambda.params

                st0 =
                    { next = arity
                    , index = Dict.fromList (List.indexedMap (\i b -> ( b.id, i )) lambda.params)
                    , fx = fx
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
                        , localGroups
                            (if locals <= 0 then
                                []

                             else
                                [ locals ]
                            )
                            ++ bodyBytes
                            ++ [ 0x0B ]
                        )
                    )

        _ ->
            Err ("wasm: defun " ++ defun.key ++ " is not a Lam (every program defun is one — Mid.Ir's header)")


{-| Local declarations: one group of `n` i64 locals per entry (every local in
this emitter is i64).
-}
localGroups : List Int -> Bytes
localGroups groups =
    Bin.vec (List.map (\n -> Bin.u32 n ++ [ 0x7E ]) groups)


-- ============================ EXPRESSIONS ============================


emitExp : St -> Exp -> Result String ( Bytes, St )
emitExp st exp =
    case exp of
        Lit (LNumber n) ->
            Ok ( i64c n, st )

        Lit lit ->
            refuse ("the literal " ++ litLabel lit ++ " (this emitter lowers word literals only)")

        Var id ->
            case Dict.get id st.index of
                Just i ->
                    Ok ( lget i, st )

                Nothing ->
                    Err
                        ("wasm: unbound binder id "
                            ++ String.fromInt id
                            ++ " (a Var with no local — a tree this emitter did not build)"
                        )

        NoTail inner ->
            emitExp st inner

        Let block ->
            emitLet st block.binders block.body

        If block ->
            emitIf st block

        ShortOr block ->
            emitShortOr st block

        Unsafe node ->
            emitUnsafe st node

        other ->
            refuse (expLabel other)


{-| `if` over a CONDITION this emitter can classify.  There are two classes in
the mid tree and `Mid.Ir` does not annotate them, so the classification is
STRUCTURAL and anything it cannot decide is refused by name rather than guessed:

  * a BOXED BOOLEAN — `RawMkValue` at the layout's boolean tag, the val arm's
    `mkbool(..)` sugar — is tested `tag==3 && payload==0` (MEASURED in
    Rt.number?'s val-arm .ssa);
  * a RAW WORD TEST — `RawCmp` / `RawTagIs`, both of which answer a 0/1 word —
    is tested against zero.

A condition that is neither (a `Var`, a call result, …) MIGHT be either class:
`Mid.Ir` erases the distinction, so lowering one as the other would be a silent
miscompile.  It is a loud refusal (the plan's §5 item 3 rule: loud is
acceptable, silent is not).
-}
emitIf : St -> { cond : Exp, thenBranch : Exp, elseBranch : Exp, falseLabel : String, endLabel : String } -> Result String ( Bytes, St )
emitIf st block =
    let
        slot =
            st.next
    in
    case condClass block.cond of
        CondUnknown ->
            refuse "a condition whose class this emitter cannot tell (a boxed boolean vs a raw word test — Mid.Ir erases the difference, so the tree has to say it structurally)"

        CondBoxedBool ->
            emitExp st block.cond
                |> Result.andThen
                    (\( condBytes, st1 ) ->
                        emitExp { st1 | next = slot + 1 } block.thenBranch
                            |> Result.andThen
                                (\( thenBytes, st2 ) ->
                                    emitExp st2 block.elseBranch
                                        |> Result.map
                                            (\( elseBytes, st3 ) ->
                                                ( condBytes
                                                    ++ lset slot
                                                    ++ isFalse slot
                                                    ++ ifShape elseBytes thenBytes
                                                , st3
                                                )
                                            )
                                )
                    )

        CondWordTest ->
            emitExp st block.cond
                |> Result.andThen
                    (\( condBytes, st1 ) ->
                        emitExp { st1 | next = slot + 1 } block.thenBranch
                            |> Result.andThen
                                (\( thenBytes, st2 ) ->
                                    emitExp st2 block.elseBranch
                                        |> Result.map
                                            (\( elseBytes, st3 ) ->
                                                -- `i64.eqz` -> an i32 "is the test
                                                -- false", the same shape the boxed
                                                -- arm feeds the `if`.
                                                ( condBytes ++ [ 0x50 ] ++ ifShape elseBytes thenBytes
                                                , st3
                                                )
                                            )
                                )
                    )


{-| The `if` block both arm shapes share: `(if (false?) then <source-else>
else <source-then>)`, an i64 result.
-}
ifShape : Bytes -> Bytes -> Bytes
ifShape elseBytes thenBytes =
    [ 0x04, 0x7E ] ++ elseBytes ++ [ 0x05 ] ++ thenBytes ++ [ 0x0B ]


type CondClass
    = CondBoxedBool
    | CondWordTest
    | CondUnknown


condClass : Exp -> CondClass
condClass exp =
    case exp of
        Unsafe (RawMkValue mk) ->
            if mk.tag == RtLayout.valLayout.tagBoolean then
                CondBoxedBool

            else
                CondUnknown

        Unsafe (RawCmp _) ->
            CondWordTest

        Unsafe (RawTagIs _) ->
            CondWordTest

        _ ->
            CondUnknown


{-| `left || right` over boolean values: if `left` is false, evaluate `right`
and answer a CANONICAL boxed true/false (the QBE val arm's @orf/@ort shape).
-}
emitShortOr : St -> { left : Exp, right : Exp, falseLabel : String, endLabel : String } -> Result String ( Bytes, St )
emitShortOr st block =
    let
        lslot =
            st.next

        rslot =
            st.next + 1
    in
    emitExp { st | next = lslot + 1 } block.left
        |> Result.andThen
            (\( lBytes, st1 ) ->
                emitExp { st1 | next = rslot + 1 } block.right
                    |> Result.map
                        (\( rBytes, st2 ) ->
                            ( lBytes
                                ++ lset lslot
                                ++ isFalse lslot
                                ++ [ 0x04, 0x7E ]
                                ++ rBytes
                                ++ lset rslot
                                ++ isFalse rslot
                                ++ [ 0x04, 0x7E ]
                                ++ boxBool st.fx 0
                                ++ [ 0x05 ]
                                ++ boxBool st.fx 1
                                ++ [ 0x0B ]
                                ++ [ 0x05 ]
                                ++ boxBool st.fx 1
                                ++ [ 0x0B ]
                            , st2
                            )
                        )
            )


{-| `tag==3 && payload==0` on the value the local points at — the val arm's
"is this false" test, as an i32 0/1.
-}
isFalse : Int -> Bytes
isFalse slot =
    load32 (lget slot)
        ++ i32c 3
        ++ [ 0x46 ]
        ++ load32 (off (lget slot) payloadBase)
        ++ i32c 0
        ++ [ 0x46, 0x71 ]


boxBool : Fx -> Int -> Bytes
boxBool fx k =
    case Dict.get "__box_bool" fx.helpers of
        Just i ->
            i64c k ++ callIdx i

        Nothing ->
            []


emitLet : St -> List LetBinder -> Exp -> Result String ( Bytes, St )
emitLet st binders body =
    case binders of
        [] ->
            emitExp st body

        binder :: rest ->
            case binder of
                LetDestruct _ ->
                    refuse "a destructuring Let (LetDestruct) — its failure path is a Case, which this emitter does not lower"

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
        RawBin r ->
            case rawBinOpcode r.op of
                Just opcode ->
                    emitExp st r.a
                        |> Result.andThen
                            (\( aBytes, st1 ) ->
                                emitExp st1 r.b
                                    |> Result.map (\( bBytes, st2 ) -> ( aBytes ++ bBytes ++ [ opcode ], st2 ))
                            )

                Nothing ->
                    refuse ("the RawBin op " ++ rawBinLabel r.op ++ " (RAdd and RMul are the ported pair)")

        RawWordLoad r ->
            emitExp st r.ptr
                |> Result.andThen
                    (\( ptrBytes, st1 ) ->
                        emitExp st1 r.index
                            |> Result.map
                                (\( indexBytes, st2 ) ->
                                    ( wordAddr ptrBytes indexBytes ++ [ 0x29, 0x03, 0x00 ], st2 )
                                )
                    )

        RawWordStore r ->
            emitExp st r.ptr
                |> Result.andThen
                    (\( ptrBytes, st1 ) ->
                        emitExp st1 r.index
                            |> Result.andThen
                                (\( indexBytes, st2 ) ->
                                    emitExp st2 r.value
                                        |> Result.map
                                            (\( valueBytes, st3 ) ->
                                                ( wordAddr ptrBytes indexBytes
                                                    ++ valueBytes
                                                    ++ [ 0x37, 0x03, 0x00 ]
                                                    ++ i64c 0
                                                , st3
                                                )
                                            )
                                )
                    )

        RawTagIs r ->
            emitExp st r.value
                |> Result.map
                    (\( valueBytes, st1 ) ->
                        ( load32 valueBytes
                            ++ i32c r.tag
                            ++ [ 0x46, 0xAD ]
                        , st1
                        )
                    )

        RawPayload r ->
            emitExp st r.value
                |> Result.map
                    (\( valueBytes, st1 ) ->
                        ( load64 (off valueBytes (payloadBase + wordWidth * r.word)), st1 )
                    )

        RawPayload32 r ->
            emitExp st r.value
                |> Result.map
                    (\( valueBytes, st1 ) ->
                        ( load32 (off valueBytes (payloadBase + wordWidth * r.word)) ++ [ 0xAC ]
                        , st1
                        )
                    )

        RawMkValue mk ->
            case st.fx.alloc of
                Nothing ->
                    refuse "RawMkValue (the heap cell a value is built in — the boundary heap is W2's)"

                Just allocIdx ->
                    emitExps st mk.words
                        |> Result.map
                            (\( wordBytes, st1 ) ->
                                let
                                    cell =
                                        st1.next

                                    st2 =
                                        { st1 | next = cell + 1 }
                                in
                                ( i64c valSize
                                    ++ callIdx allocIdx
                                    ++ lset cell
                                    ++ store32 (lget cell) (i32c mk.tag)
                                    ++ List.concat
                                        (List.indexedMap
                                            (\i w ->
                                                store64 (off (lget cell) (payloadBase + wordWidth * i)) w
                                            )
                                            wordBytes
                                        )
                                    ++ lget cell
                                , st2
                                )
                            )

        RawVecBody r ->
            emitExp st r.value
                |> Result.map
                    (\( valueBytes, st1 ) ->
                        ( load64 (off valueBytes payloadBase), st1 )
                    )

        RawVecLoad r ->
            emitExp st r.vec
                |> Result.andThen
                    (\( vecBytes, st1 ) ->
                        emitExp st1 r.index
                            |> Result.map
                                (\( indexBytes, st2 ) ->
                                    ( elemAddr vecBytes indexBytes, st2 )
                                )
                    )

        RawCallRaw r ->
            case Dict.get r.sym st.fx.imports of
                Nothing ->
                    refuse ("the rawcall seat " ++ r.sym ++ " (no wasm import was declared for it)")

                Just idx ->
                    emitExps st r.args
                        |> Result.map
                            (\( argBytes, st1 ) ->
                                ( List.concat argBytes ++ callIdx idx, st1 )
                            )

        -- W3: a mid defun's `call X` (mid-c's `call`, a bare cross-module call,
        -- or `call Rt.<exported>`) is a call to a PROGRAM defun — an
        -- INTRA-module wasm call by key, not a boundary import.  The reach
        -- already put the callee in this module (`Mid.WasmModule.grefs`), so a
        -- key with no function index here is a dangling reference and is
        -- refused by name.
        RawCall r ->
            case Dict.get r.sym st.fx.funcs of
                Nothing ->
                    refuse
                        ("the call to "
                            ++ r.sym
                            ++ " (not a defun of the emitted module — the reach and the RawCall edge disagree)"
                        )

                Just idx ->
                    emitExps st r.args
                        |> Result.map
                            (\( argBytes, st1 ) ->
                                ( List.concat argBytes ++ callIdx idx, st1 )
                            )

        RawCmp r ->
            emitExp st r.a
                |> Result.andThen
                    (\( aBytes, st1 ) ->
                        emitExp st1 r.b
                            |> Result.map
                                (\( bBytes, st2 ) ->
                                    -- the opcode answers an i32 0/1; the node's
                                    -- value is a WORD, so it is widened back.
                                    ( aBytes ++ bBytes ++ [ rawCmpOpcode r.op, 0xAD ], st2 )
                                )
                    )

        -- W3: THE FLOAT WORD.  A "float word" in the mid lane is an i64 holding
        -- an f64's BITS (the val arm's `mkflt` stores exactly that in the cell's
        -- payload), so the arithmetic is reinterpret -> f64 op -> reinterpret
        -- back and nothing about the value layout changes.
        RawIToF e ->
            emitExp st e
                |> Result.map
                    (\( bytes, st1 ) ->
                        ( bytes ++ [ 0xB9, 0xBD ], st1 )
                    )

        RawFltBin r ->
            emitExp st r.a
                |> Result.andThen
                    (\( aBytes, st1 ) ->
                        emitExp st1 r.b
                            |> Result.map
                                (\( bBytes, st2 ) ->
                                    ( aBytes
                                        ++ [ 0xBF ]
                                        ++ bBytes
                                        ++ [ 0xBF ]
                                        ++ [ rawFltBinOpcode r.op, 0xBD ]
                                    , st2
                                    )
                                )
                    )

        RawFltCmp r ->
            emitExp st r.a
                |> Result.andThen
                    (\( aBytes, st1 ) ->
                        emitExp st1 r.b
                            |> Result.map
                                (\( bBytes, st2 ) ->
                                    ( aBytes
                                        ++ [ 0xBF ]
                                        ++ bBytes
                                        ++ [ 0xBF ]
                                        ++ [ rawFltCmpOpcode r.op, 0xAD ]
                                    , st2
                                    )
                                )
                    )

        RawLoadFlt e ->
            emitExp st e
                |> Result.map
                    (\( bytes, st1 ) ->
                        ( w32 bytes ++ [ 0x2B, 0x03, 0x00 ], st1 )
                    )

        other ->
            refuse ("the raw node " ++ unsafeLabel other)


{-| Emit a list of expressions in order, threading the local state.
-}
emitExps : St -> List Exp -> Result String ( List Bytes, St )
emitExps st exps =
    case exps of
        [] ->
            Ok ( [], st )

        e :: rest ->
            emitExp st e
                |> Result.andThen
                    (\( bytes, st1 ) ->
                        emitExps st1 rest
                            |> Result.map
                                (\( more, st2 ) -> ( bytes :: more, st2 ))
                    )


{-| The address of word `index`: `ptr + 8*index`, narrowed to the i32 a wasm
memory operand is.  The index is a WORD index.
-}
wordAddr : Bytes -> Bytes -> Bytes
wordAddr ptrBytes indexBytes =
    ptrBytes
        ++ indexBytes
        ++ [ 0x42 ]
        ++ Bin.s64 wordWidth
        ++ [ 0x7E, 0x7C, 0xA7 ]


rawBinOpcode : RawBinOp -> Maybe Int
rawBinOpcode op =
    case op of
        RAdd ->
            Just 0x7C

        RSub ->
            Just 0x7D

        RMul ->
            Just 0x7E

        _ ->
            Nothing


{-| The SIGNED i64 comparison opcodes.  Every `RawCmpOp` is ported: a comparison
is one instruction and a word's class is already the emitter's only word class,
so unlike the arithmetic family there is no shape it cannot carry.  The result
is the raw word 0/1 (`i64.extend_i32`), which is what the mid lane's own
`c == 1` produces and what `emitIf`'s word test consumes.
-}
rawCmpOpcode : RawCmpOp -> Int
rawCmpOpcode op =
    case op of
        RCeq ->
            0x51

        RCne ->
            0x52

        RClts ->
            0x53

        RCgts ->
            0x55

        RCles ->
            0x57

        RCges ->
            0x59


rawFltBinOpcode : RawFltBinOp -> Int
rawFltBinOpcode op =
    case op of
        RFAdd ->
            0xA0

        RFSub ->
            0xA1

        RFMul ->
            0xA2

        RFDiv ->
            0xA3


rawFltCmpOpcode : RawFltCmpOp -> Int
rawFltCmpOpcode op =
    case op of
        RFEq ->
            0x61

        RFNe ->
            0x62

        RFLt ->
            0x63

        RFGt ->
            0x64

        RFLe ->
            0x65

        RFGe ->
            0x66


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


-- ============================ BYTE HELPERS ============================


valSize : Int
valSize =
    RtLayout.valLayout.valSizeBytes


payloadBase : Int
payloadBase =
    RtLayout.valLayout.payloadBase


wordWidth : Int
wordWidth =
    RtLayout.valLayout.wordBytes


i64c : Int -> Bytes
i64c n =
    0x42 :: Bin.s64 n


i32c : Int -> Bytes
i32c n =
    0x41 :: Bin.u32 n


lget : Int -> Bytes
lget i =
    0x20 :: Bin.u32 i


lset : Int -> Bytes
lset i =
    0x21 :: Bin.u32 i


gset : Int -> Bytes
gset i =
    0x24 :: Bin.u32 i


callIdx : Int -> Bytes
callIdx i =
    0x10 :: Bin.u32 i


w32 : Bytes -> Bytes
w32 addr =
    addr ++ [ 0xA7 ]


load32 : Bytes -> Bytes
load32 addr =
    w32 addr ++ [ 0x28, 0x02, 0x00 ]


load64 : Bytes -> Bytes
load64 addr =
    w32 addr ++ [ 0x29, 0x03, 0x00 ]


store32 : Bytes -> Bytes -> Bytes
store32 addr value =
    w32 addr ++ value ++ [ 0x36, 0x02, 0x00 ]


store64 : Bytes -> Bytes -> Bytes
store64 addr value =
    w32 addr ++ value ++ [ 0x37, 0x03, 0x00 ]


store8 : Bytes -> Bytes -> Bytes
store8 addr value =
    w32 addr ++ value ++ [ 0x3A, 0x00, 0x00 ]


{-| `address + k` as an i64 expression.
-}
off : Bytes -> Int -> Bytes
off addr k =
    addr ++ i64c k ++ [ 0x7C ]


-- ============================ NAMES FOR REFUSALS ============================
-- Every constructor this slice does not lower is refused BY NAME.  These
-- matches are exhaustive, so a constructor added to `Mid.Ir` fails the build.


expLabel : Exp -> String
expLabel exp =
    case exp of
        Lit lit ->
            "the literal " ++ litLabel lit

        Var _ ->
            "Var"

        GRef ref ->
            "GRef " ++ ref.key ++ " (a call between defuns — W4)"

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
            "LNumberBig (an i64 literal outside 2^53)"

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


letValues : List LetBinder -> List Exp
letValues binders =
    List.map
        (\b ->
            case b of
                LetBind x ->
                    x.value

                LetDestruct x ->
                    x.value
        )
        binders


refuse : String -> Result String a
refuse what =
    Err
        ("wasm: "
            ++ what
            ++ " is not ported by this emitter (Mid.Wasm.Emit's header lists the ported set: word literals, binders, let, a classifiable if, ShortOr, the RawBin RAdd/RSub/RMul + RawCmp + RawWordLoad/RawWordStore + RawTagIs + RawPayload/RawPayload32 + RawMkValue + RawVecBody/RawVecLoad + RawCall (program defun) + RawCallRaw(rawcall import) raw nodes, and the boundary box/unbox helpers)"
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
