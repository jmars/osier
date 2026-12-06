module Mid.Audit exposing (run)

-- Mid.Audit — the UNSAFE-NODE AUDIT (handoff osier-midruntime-plan TRACK 2
-- step 3 / handoff osier-rawnodes): the load-bearing seat of the invariant
-- "the FRONT END never emits an unsafe node".
--
-- THE RULE, AND ITS SPAN: an `Mid.Ir.Unsafe` node is LEGAL only inside a defun
-- whose key is in the reserved `Rt.*` namespace — and this pass is applied to
-- the ELM PROGRAM ONLY, i.e. the front end's (FromAst) output.  Any `Unsafe`
-- node under any other key there is a LOUD compile error naming the key and
-- the node.
--
-- WHAT THIS PASS DELIBERATELY DOES NOT AUDIT: the `.mid` surface.  Since M3 the
-- program is assembled as `flatProgram ++ rtProgram ++ userProgram`
-- (Mid.QbeModule.lowerAll) — the runtime's `Rt.*` defuns AND the group's user
-- `.mid` defuns join AFTER this pass, and they carry `Unsafe` nodes
-- (RawMkValue/RawCall/...) BY DESIGN: the whole point of the `.mid` surface is
-- the raw lane (mknum/payload/rawcall/aggcall).  That lane is SANCTIONED and
-- gated by Mid.RtLang.Check — J1's builtin/operand class checks and J3's
-- rawcall signature table (a rawcall symbol must be in the table and its
-- arg/class shape must match) — not by this pass.  So the honest statement is:
-- Mid.Audit audits the FRONT END; Mid.RtLang.Check audits the `.mid` surface;
-- the two share a namespace discipline (the `Rt.*` prefix) but not a pass.
--
-- WHY THIS SHAPE AND NOT A TYPE-LEVEL WALL: measured out on elm 0.19.2 (see
-- Mid.Ir's UNSAFE NODES header for the three probes) — a second home for the
-- payload type is an import cycle, a re-export is a BAD EXPORT, and private
-- constructors plus builder functions wall DESTRUCTION only, not
-- construction.  So the property is enforced at COMPILER RUNTIME, on every
-- compile: this pass is wired into `Mid.QbeModule.lowerAll` immediately after
-- the ELM program is born (before the Rt/user injection, Flatten and Lower),
-- which means every QBE compile fails loudly rather than silently
-- miscompiling a front-end tree that should not exist.
--
-- The threat model is a FROMAST BUG (surface code cannot even NAME an `Rt.*`
-- defun — it is not a corpus unit — so name resolution already blocks the
-- direct route); this pass is the net under that bug class.  Its must-fail
-- fixture lives in `src/TestMain.elm` (a violating program is not producible
-- from surface code by construction, so the fixture builds one directly at
-- the Mid level, exactly as a FromAst bug would leave it).
--
-- RESIDUAL HOLE, recorded rather than hidden: the namespace test is a STRING
-- PREFIX.  A surface module actually named `Rt` would emit keys under the same
-- prefix and slip past this audit; closing that (reserving the `Rt` module
-- name where the collect-time ambiguity checks live) is step 4's business,
-- when the namespace's first real occupant lands.
--
-- COST: one tree walk over the program per compile, before Flatten (the
-- smallest tree it will ever be).  It CONSTRUCTS NOTHING: `run` returns the
-- program unchanged on Ok, so a green audit is byte-identity-preserving —
-- this step's whole oracle.

import Mid.Ir exposing (Defun, Exp(..), FfiWidth(..), LetBinder(..), MemWidth(..), Program, RawUnit(..), TailTarget(..), UnsafeNode(..))


run : Program -> Result String Program
run program =
    auditDefuns program


auditDefuns : Program -> Result String Program
auditDefuns program =
    case program of
        [] ->
            Ok []

        defun :: rest ->
            auditDefun defun
                |> Result.andThen (\() -> auditDefuns rest)
                |> Result.map (\checked -> defun :: checked)


auditDefun : Defun -> Result String ()
auditDefun defun =
    if isRuntimeKey defun.key then
        Ok ()

    else
        case auditExp defun.value of
            Ok () ->
                Ok ()

            Err node ->
                Err
                    ("qbe: unsafe node ("
                        ++ node
                        ++ ") reached key "
                        ++ defun.key
                        ++ " — unsafe nodes are legal only inside Rt.* runtime defuns (front end must never emit one; Mid.Audit)"
                    )


isRuntimeKey : String -> Bool
isRuntimeKey key =
    ByteString.startsWith "Rt." key


auditExp : Exp -> Result String ()
auditExp exp =
    case exp of
        Lit _ ->
            Ok ()

        Var _ ->
            Ok ()

        GRef _ ->
            Ok ()

        StreamRef _ ->
            Ok ()

        Lam lambda ->
            auditExp lambda.body

        NoTail inner ->
            auditExp inner

        App app ->
            auditExp app.fn
                |> Result.andThen (\_ -> auditExps app.args)

        PrimApp app ->
            auditExps app.args

        Let block ->
            letValues block.binders
                |> auditExps
                |> Result.andThen (\_ -> auditExp block.body)

        Case branch ->
            auditExp branch.scrutinee
                |> Result.andThen (\_ -> auditExps (List.map .body branch.alts))

        Con con ->
            auditExps con.args

        Tup es ->
            auditExps es

        RecordLit setters ->
            auditExps (List.map Tuple.second setters)

        RecordGet rec _ ->
            auditExp rec

        RecordUpdate update ->
            auditExp update.base
                |> Result.andThen (\_ -> auditExps (List.map Tuple.second update.updates))

        ListLit es ->
            auditExps es

        If block ->
            auditExps [ block.cond, block.thenBranch, block.elseBranch ]

        ShortAnd block ->
            auditExps [ block.left, block.right ]

        ShortOr block ->
            auditExps [ block.left, block.right ]

        NotEqual block ->
            auditExps [ block.left, block.right ]

        Loop block ->
            -- (B4) the loop family is surface-lowered code, never an Unsafe
            -- node: it is audited like any other tree structure.
            auditExps [ block.cond, block.body ]

        Break ->
            Ok ()

        Continue ->
            Ok ()

        Unsafe node ->
            Err (describe node)


auditExps : List Exp -> Result String ()
auditExps exps =
    case exps of
        [] ->
            Ok ()

        e :: rest ->
            auditExp e
                |> Result.andThen (\_ -> auditExps rest)


letValues : List LetBinder -> List Exp
letValues binders =
    List.concatMap
        (\b ->
            case b of
                LetBind bind ->
                    [ bind.value ]

                LetDestruct d ->
                    [ d.value ]
        )
        binders


describe : UnsafeNode -> String
describe node =
    case node of
        RawCall call ->
            "raw call " ++ call.sym

        RawTagOf _ ->
            "rawTagOf"

        RawPayload _ ->
            "rawPayload"

        RawMkValue _ ->
            "rawMkValue"

        RawMkNumAssert _ ->
            "rawMkNumAssert (the checked i61 fixnum)"

        RawAllocVector _ ->
            "rawAllocVector"

        RawVecLoad _ ->
            "rawVecLoad"

        RawVecAddr _ ->
            "rawVecAddr (element address)"

        RawVecBody _ ->
            "rawVecBody (element base)"

        RawVecLen _ ->
            "rawVecLen (element count)"

        RawVecStore _ ->
            "rawVecStore (write-barrier contract)"

        RawStrByte _ ->
            "rawStrByte"

        WithRoots _ ->
            "withRoots"

        RawPayload32 _ ->
            "rawPayload32 (i32 payload field read)"

        RawTagIs _ ->
            "rawTagIs"

        RawBin _ ->
            "rawBin"

        RawUn _ ->
            "rawUn"

        RawCmp _ ->
            "rawCmp"

        RawFltBin _ ->
            "rawFltBin"

        RawFltCmp _ ->
            "rawFltCmp"

        RawIToF _ ->
            "rawIToF"

        RawLoadFlt _ ->
            "rawLoadFlt"

        RawAllocRaw _ ->
            "rawAllocRaw (GC safepoint)"

        RawByteLoad _ ->
            "rawByteLoad"

        RawByteStore _ ->
            "rawByteStore"

        RawWordLoad _ ->
            "rawWordLoad"

        RawWordStore _ ->
            "rawWordStore"

        -- cffi U6: the width and the sign ARE the description — an audit/.ssa
        -- reader must be able to tell `u16` from `i16` without the struct
        -- declaration (the same reason RawCallExtern names its widths).
        RawMemLoad m ->
            "rawMemLoad " ++ memWidthName m.width ++ (if m.signed then " signed" else " unsigned") ++ " +" ++ ByteString.fromInt m.off

        RawMemStore m ->
            "rawMemStore " ++ memWidthName m.width ++ " +" ++ ByteString.fromInt m.off

        RawCallRaw call ->
            "raw call word seat " ++ call.sym

        RawCallExtern call ->
            -- cffi U2: the description NAMES the declared widths, because a
            -- .ssa/audit reader must be able to tell a typed C call from the
            -- all-word seat without re-reading the declaration.  cffi U4:
            -- the `...` goes where the EMITTER puts it — after the fixed
            -- arguments — so the description cannot disagree with the call
            -- it describes.
            "raw call C extern "
                ++ call.sym
                ++ " ("
                ++ ByteString.join "," (ffiArgNames call.varargs call.fixedArgs call.argWidths)
                ++ ") -> "
                ++ ffiWidthName call.result

        RawCallAgg call ->
            "raw call aggregate " ++ call.shape

        RawTailCall tc ->
            "raw TAIL call "
                ++ tc.shape
                ++ " -> "
                ++ (case tc.target of
                        TailKey key ->
                            key

                        TailSym sym ->
                            "rawsym(\"" ++ sym ++ "\")"
                   )

        RawDataAddr _ ->
            "rawDataAddr (static data address)"

        RawCStr _ ->
            "rawCStr (static C-string address)"

        RawAllocN _ ->
            "raw stack alloc"

        RawSym _ ->
            "rawSym (function symbol address)"


{-| (cffi U4) The declared argument widths with the `...` marker INSIDE the
list, at the position the emitter puts it (after `fixedArgs` entries).  A
variadic declaration with no extra arguments still shows its marker — that is
the case where the marker is most load-bearing (the callee's `va_start` reads
`%al` regardless).
-}
ffiArgNames : Bool -> Int -> List FfiWidth -> List String
ffiArgNames varargs fixedArgs widths =
    if varargs then
        List.take fixedArgs (List.map ffiWidthName widths)
            ++ ("..." :: List.drop fixedArgs (List.map ffiWidthName widths))

    else
        List.map ffiWidthName widths


{-| (cffi U2) the WIDTH as the audit prints it — the declaration's own
spelling where it matters (`i32` vs `u32` is the whole width fix), the
lumped class name where it cannot be recovered (`i64`/`u64`/`ptr` are one
`l` class in the IR, and the node is not the place to remember which).
-}
ffiWidthName : FfiWidth -> String
ffiWidthName w =
    case w of
        FW32S ->
            "i32"

        FW32U ->
            "u32"

        FW64 ->
            "i64"

        FF64 ->
            "f64"

        FVoid ->
            "void"


{-| (cffi U6) a memory width as the audit prints it — the byte count's usual
spelling (`1B`/`2B`/`4B`), not a signedness (that is the load's own flag,
printed beside it: the two are independent, and printing them separately is
what makes `i16` and `u16` distinguishable in a .ssa/audit dump).
-}
memWidthName : MemWidth -> String
memWidthName w =
    case w of
        MemB ->
            "1B"

        MemH ->
            "2B"

        MemW ->
            "4B"
