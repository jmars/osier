module Mid.Interp exposing (Options, dump, run)

-- Mid.Interp — THE IN-ELM INTERPRETER over `Mid.Ir` (handoff-mid-interp).
--
-- WHAT THIS IS.  The front end is SHARED with the native backend (parse + the
-- full typecheck, both run through the SAME exposed entry points Mid.QbeModule
-- uses: Mid.Module.parseAll/collectAll/compileUnitJoin, Type.Check.checkBuiltins
-- /checkUserGroup, Mid.TaintCheck, Mid.Audit), and then the assembled program —
-- the front end's defuns PLUS the Mid-written runtime (runtime.mid's `Rt.*`
-- defuns, lowered by Mid.RtLang) — is EVALUATED instead of lowered to QBE IL.
-- It is the stage-1 executor of the staging loop: one front end + one
-- interpretation instead of front end + qbe + cc + link + run.
--
-- IT IS NOT THE ZINC RESURRECTION: there is no VM package, no collector, no
-- second implementation of the language.  The backend stays the only artifact
-- producer; this module is a consumer of the SAME `Mid.Ir` tree.
--
-- THE SHARED FRONT END MEANS THE SHARED RULES, including Gap-E E2's
-- typed-literal rule: an INTEGER token whose checker type is exactly `Float`
-- lowers as a FLOAT.  This lane used to pass `compileUnitJoin` an EMPTY
-- node-type map and the flip's hatch hardwired OFF, so it structurally could
-- not flip and its value tags were pinned to the pre-E2 ones.  It now builds
-- the SAME per-module `Range -> Type` record the native lane builds (the
-- corpus half from `checkBuiltins`, the group half re-inferred exactly as
-- `Mid.QbeModule.groupSchemes` does, both through `nodeTypeMapCensus`'s
-- deny-on-conflict) and threads the SAME hatch (`QBE_NOTYPECTLIT`), so the two
-- lanes flip ON and OFF together and a byte compare between them is evidence
-- about the RULE, not about a lane's private default.  tools/qbe/interp-gate.sh
-- is the gate, and the float surface it pins is this lane's own: arithmetic,
-- the sixteen `Basics` seats and float PRINTING.  A raw float word is a HANDLE
-- into `Mach.floats` (the exact double — see `floatWord`), the seats are host
-- arms on the `rawcall` table (see `hostCall1`), and `Rt.fShortest`'s libc half
-- is answered from `String.fromFloat` so the runtime's OWN formatter
-- (`Rt.floatText`/`fEmit`) emits the printed text.  THE SELFHOST LANE'S FLOAT
-- SUPPORT IS THE REMAINING LIMITATION, measured not assumed: this module is a
-- selfhost manifest source, so the compiler that runs it compiles `sqrt`/
-- `+`/`String.fromFloat` to the very `Rt` seats the interpreter is executing —
-- `--interpret` of `1.5 + 2.0` on the selfhost driver recurses into the
-- interpreter (see the unit's record, handoff-interpfloat-result).  v1 targets
-- the NODE lane exactly.
--
-- ============================ THE THREE DECISIONS ============================
--
-- 1. A CEK MACHINE whose continuation is DATA (a list of `Frame`s), driven by
--    ONE self-recursive tail function (`drive`): Elm compiles self-tail-
--    recursion to a JS `while`, so a tail loop of any length runs in constant
--    Elm stack.  Cross-defun tail hops are state transitions, so a
--    1,000,000-iteration self-tail loop is one flat loop (measured).
--
-- 2. THE WORD-ARM VALUE REPRESENTATION (the native lane's DEFAULT arm, so the
--    interpreter and its native twin run the same arm of runtime.mid):
--
--        ...000  fixnum           value = word / 8   (i61)
--        ...001  heap object      body = word - 1; 2-word GC header at body-16
--        ...010  nil     ...011 true    ...100 false    ...101 error
--
--    A heap object's KIND CODE ((header / 2^24) mod 16) is its ValTag integer
--    (Mid.RtLayout's GC-HEADER KIND CONTRACT).  MEMORY is ONE flat
--    BYTE-addressed space (`mem[i]` is the byte at address i, because an Elm
--    Int is a JS double and an 8-byte STRING word is a full 64-bit pattern that
--    a 53-bit mantissa mangles — see `loadW`); a single monotone bump cursor
--    hands out globals, static C strings, closure descriptors, `malloc` blocks
--    and GC bodies, every allocation 8-aligned.  `free` is a no-op.
--
-- 3. THE COLLECTOR NEVER RUNS, by STUB AT TWO KEYS: `Rt.gcInit` answers a
--    non-zero fake region (nothing ever maps a heap) and `Rt.gcAlloc` is a FLAT
--    BUMP writing the same 2-word header the real one writes, with NO threshold
--    test and NO collect.  Every other allocation seat (Rt.allocVector,
--    Rt.allocRaw's string cell, Rt.allocKind, Rt.allocCons, Rt.allocRecord,
--    Rt.allocSym) stays CODE, so object shapes are the runtime's own.  CAVEAT,
--    recorded: growth is UNBOUNDED (the native lane would collect).
--
--    THE BOOT: `Rt.main` is NOT executed — it is the libc/argv/qbe_meta/rlimit/
--    rt_callN driver and stubbing it is the spike boundary.  What IS executed
--    as code is `Rt.boot` (the values table + the three streams), the entry
--    defun, and `Rt.printValue`, so the printed bytes are the RUNTIME printer's.
--
-- HOST SURFACE (the only non-Mid code here): malloc/free/memset, write (a byte
-- sink to stdout/stderr), exit/_exit, getenv (every knob UNSET = 0),
-- getrlimit/setrlimit (0), __errno_location, rt_glob_addr, rt_halt, and the two
-- arity bridges rt_call2r / rt_callN.  THREE RUNTIME KEYS ARE ALSO INTERPRETED
-- NATIVELY, for EXACTNESS rather than speed: `Rt.byteCopyGo`, `Rt.copyWords` and
-- `Rt.copyWordsGo` move 8-byte chunks of STRING DATA through one word, and a
-- word here is a JS double, so the byte-wise versions are the only exact ones.
-- ANY OTHER SYMBOL DIES BY NAME.

import Array exposing (Array)
import Bitwise
import Char
import Dict exposing (Dict)
import Elm.Syntax.File as File
import Elm.Syntax.Range exposing (Range)
import Frontend.Lift as Lift
import Mid.Audit as Audit
import Mid.Ir
    exposing
        ( Alt
        , Binder
        , Defun
        , Exp(..)
        , Lambda
        , LetBinder(..)
        , Lit(..)
        , Match(..)
        , MemWidth(..)
        , RawBinOp(..)
        , RawCmpOp(..)
        , RawFltBinOp(..)
        , RawFltCmpOp(..)
        , RawUnOp(..)
        , FfiWidth(..)
        , Step(..)
        , TailTarget(..)
        , UnsafeNode(..)
        , ValuePath(..)
        )
import Mid.Module as MidModule
import Mid.Qbe.Types as QbeTypes
import Mid.Rt as MidRt
import Mid.TaintCheck as TaintCheck
import Set
import String
import Type.Check as Check
import Type.Env as TypeEnv
import Type.Infer as Infer
import Type.Representation exposing (Type)


-- ============================ OPTIONS ============================


{-| `typeCtlLit` is Gap-E E2's literal-flip hatch, threaded to the SAME
`FromAst` switch the native lane uses (`QBE_NOTYPECTLIT=1` -> `False`), so both
lanes flip ON and OFF together and a byte compare is evidence about the rule
rather than about a lane's private default.
-}
type alias Options =
    { corpusSources : List String
    , groupSources : List String
    , groupMids : List String
    , entry : String
    , args : List String
    , mode : String
    , typeCtlLit : Bool
    }


{-| The runtime's TAINTED export keys — `Mid.QbeModule.compileGroup`'s
computation with no user .mid modules in the picture (this lane refuses them),
i.e. exactly the runtime half of that union.
-}
runtimeTainted : MidRt.Runtime -> Set.Set String
runtimeTainted rt =
    Set.fromList (Dict.keys (Dict.filter (\_ sig -> sig.taint) rt.exportedTypes))



-- ============================ THE FRONT END ============================


buildProgram : MidRt.Runtime -> Options -> Result String (Dict String Defun)
buildProgram rt opts =
    if not (List.isEmpty opts.groupMids) then
        Err "the --interpret lane does not load user .mid modules (spike scope: plain Elm sources only)"

    else
        MidModule.parseAll opts.corpusSources
            |> Result.andThen
                (\corpusFiles ->
                    MidModule.collectAll corpusFiles
                        |> Result.andThen
                            (\_ ->
                                Check.checkBuiltins corpusFiles
                                    |> Result.andThen
                                        (\builtins ->
                                            MidModule.collectAll builtins.files
                                                |> Result.andThen
                                                    (\corpusUnits ->
                                                        MidModule.mergedGlobals corpusUnits
                                                            |> Result.andThen
                                                                (\corpusGlobals ->
                                                                    checkGroup rt builtins.env builtins.nodeTypes corpusUnits corpusGlobals opts
                                                                )
                                                    )
                                        )
                            )
                )


checkGroup : MidRt.Runtime -> TypeEnv.Env -> Dict String (List ( Range, Type )) -> List MidModule.Unit -> Dict String Int -> Options -> Result String (Dict String Defun)
checkGroup rt env corpusNodeTypes corpusUnits corpusGlobals opts =
    MidModule.parseAll opts.groupSources
        |> Result.andThen
            (\groupFiles ->
                MidModule.collectAll groupFiles
                    |> Result.andThen
                        (\groupUnits0 ->
                            Check.checkUserGroup env (List.map .file groupUnits0)
                                |> Result.andThen
                                    (\checked ->
                                        TaintCheck.checkGroup (runtimeTainted rt) groupFiles
                                            |> Result.andThen
                                                (\() ->
                                                    MidModule.collectAll checked
                                                        |> Result.andThen
                                                            (\groupUnits ->
                                                                MidModule.mergedGlobals (corpusUnits ++ groupUnits)
                                                                    |> Result.andThen
                                                                        (\globals ->
                                                                            lowerAllUnits rt
                                                                                globals
                                                                                (Dict.union (groupNodeTypes env groupUnits0) corpusNodeTypes)
                                                                                opts.typeCtlLit
                                                                                (corpusUnits ++ groupUnits)
                                                                        )
                                                            )
                                                )
                                    )
                        )
            )


{-| The GROUP's checker node-type record, recovered a SECOND time exactly as
`Mid.QbeModule.groupSchemes`/`inferInOrder` recover it for the native lane: the
PARSED group units (not the check-rewritten ones) are lifted, the env is the
corpus env plus every group signature, and each unit's schemes are folded in
for the next unit — so both lanes infer the same things and hand `FromAst` the
same `Range -> Type` answers.

WHY A SECOND PASS AT ALL: `Check.checkUserGroup` returns the rewritten files
and not the record (`Type/Check.elm:166`), and `Mid.QbeModule` does not expose
its recovery, so the mirror lives here rather than being imported.  An error is
recorded and does not propagate: the group has ALREADY been checked, this pass
only ADDS information, and a unit whose re-inference fails contributes NO node
types (deny — its literals simply do not flip, the safe direction).
-}
groupNodeTypes : TypeEnv.Env -> List MidModule.Unit -> Dict String (List ( Range, Type ))
groupNodeTypes env units =
    let
        lifted =
            List.map (\unit -> ( ByteString.join "." unit.moduleName, Lift.liftFile unit.file )) units

        env0 =
            List.foldl (\( _, f ) e -> TypeEnv.merge e (TypeEnv.collectFile f)) env lifted
    in
    inferNodeTypes env0 lifted Dict.empty


inferNodeTypes : TypeEnv.Env -> List ( String, File.File ) -> Dict String (List ( Range, Type )) -> Dict String (List ( Range, Type ))
inferNodeTypes env files nodeTypes =
    case files of
        [] ->
            nodeTypes

        ( modName, f ) :: rest ->
            case Infer.inferUnit env f of
                Ok checked ->
                    inferNodeTypes
                        (List.foldl (\( n, s ) e -> TypeEnv.insert n s e) env checked.schemes)
                        rest
                        (Dict.insert modName checked.nodeTypes nodeTypes)

                Err _ ->
                    inferNodeTypes env rest nodeTypes


lowerAllUnits : MidRt.Runtime -> Dict String Int -> Dict String (List ( Range, Type )) -> Bool -> List MidModule.Unit -> Result String (Dict String Defun)
lowerAllUnits rt globals nodeTypesByModule typeCtlLit units =
    let
        infixes =
            MidModule.infixTableOf units

        -- Gap-E E1/E2, the native lane's own construction (`compileAllJoin`,
        -- Mid/QbeModule.elm): ONE deny-on-conflict map per module, built BEFORE
        -- the run, because the run is what consults it.  A conflicted key is
        -- dropped by `nodeTypeMapCensus`, so a literal at a collided range never
        -- flips — the safe direction, and the reason the interpreter now agrees
        -- with the emitter's value tags instead of pinning the pre-flip ones.
        typeMaps =
            Dict.map (\_ entries -> QbeTypes.nodeTypeMapCensus entries) nodeTypesByModule

        unitTypes modName =
            Maybe.map Tuple.first (Dict.get (ByteString.join "." modName) typeMaps)

        aliasCtors =
            MidModule.aliasCtorTable units
    in
    sequence
        (List.map
            (\u ->
                Result.map Tuple.first
                    (MidModule.compileUnitJoin globals
                        infixes
                        (Maybe.withDefault Dict.empty (unitTypes u.moduleName))
                        typeCtlLit
                        aliasCtors
                        u
                    )
            )
            units
        )
        |> Result.andThen
            (\front ->
                Audit.run (List.concat front)
                    |> Result.andThen
                        (\audited ->
                            rt.programPair True True True
                                |> Result.map
                                    (\( primHalf, gcHalf ) ->
                                        Dict.fromList
                                            (List.map (\d -> ( d.key, d )) (audited ++ primHalf ++ gcHalf))
                                    )
                        )
            )


sequence : List (Result String a) -> Result String (List a)
sequence results =
    List.foldr (Result.map2 (::)) (Ok []) results



-- ============================ THE MACHINE ============================


type alias Mach =
    { defuns : Dict String Defun
    , defunCodes : Dict String Int
    , lamBodies : Dict Int Lambda
    , nextCode : Int
    , descs : Dict Int Int
    , globalClosures : Dict Int Int
    , mem : Array Int
    , floats : Dict Int Float
    , nextFloat : Int
    , cursor : Int
    , out : List Int
    , err : List Int
    , cstrs : Dict String Int
    , symbolVals : Dict String Int
    , errnoAddr : Int
    , lamTable : List ( Lambda, Int )
    , abi : Dict String (List Int)
    , entryKey : String
    , entryArgs : List Int
    , trace : List String
    , exit : Maybe Int
    }


type alias Env =
    Dict Int Int


type Cls
    = CVal
    | CWord


type Kont
    = KNil
    | KF Frame Kont


type Frame
    = FArgsFn (List Exp) Env
    | FSeq Cls (List Int) (List Exp) Env (List Int -> Kont -> Mach -> State)
    | FAppRest (List Int)
    | FLet Binder (List LetBinder) Exp Env
    | FLetD Binder (List Match) (List ( Binder, ValuePath )) (List LetBinder) Exp Env
    | FCase Binder (List Alt) Env
    | FIf Exp Exp Exp Env
    | FShortAnd Exp Exp Env
    | FShortOr Exp Exp Env
    | FNeqR Exp Env
    | FNeqL Int
    | FLoop Exp Exp Env
    | FLoopBody Exp Exp Env
    | FPrint
    | FBoot


type State
    = Eval Exp Env Kont Mach
    | Ret Int Kont Mach
    | Fail String
    | Done Mach



-- ============================ THE DRIVER ============================


drive : State -> State
drive st =
    case st of
        Done m ->
            Done m

        Fail msg ->
            Fail msg

        _ ->
            drive (step st)


step : State -> State
step st =
    case st of
        Done m ->
            Done m

        Fail msg ->
            Fail msg

        Eval e env k m ->
            withTrace m (evalStep e env k m)

        Ret v k m ->
            withTrace m (retStep v k m)


{-| A failure keeps the frames that led to it: the machine has no mutable
state, so the trace rides the Mach the failing step was handed.
-}
withTrace : Mach -> State -> State
withTrace m st =
    case st of
        Fail msg ->
            if List.isEmpty m.trace then
                Fail msg

            else
                Fail (msg ++ "\n# trace:\n" ++ ByteString.join "\n" (List.reverse m.trace))

        other ->
            other



-- ============================ EVAL ============================


evalStep : Exp -> Env -> Kont -> Mach -> State
evalStep e env k m =
    case e of
        Lit l ->
            let
                ( v, m1 ) =
                    litValue l m
            in
            Ret v k m1

        Var id ->
            case Dict.get id env of
                Just v ->
                    Ret v k m

                Nothing ->
                    Fail ("interpreter: unbound binder id " ++ ByteString.fromInt id)

        GRef ref ->
            if ref.force then
                callKey ref.key [] k m

            else
                case codeForKey ref.key m of
                    Err msg ->
                        Fail msg

                    Ok codeId ->
                        let
                            ( v, m1 ) =
                                globalClosure codeId m
                        in
                        Ret v k m1

        Lam lam ->
            evalClosureExpr lam env k m

        NoTail inner ->
            Eval inner env k m

        App app ->
            Eval app.fn env (KF (FArgsFn app.args env) k) m

        PrimApp p ->
            case MidRt.primImpl p.prim of
                Just impl ->
                    if List.length p.args == impl.arity then
                        Eval (GRef { key = impl.key, force = False }) env (KF (FArgsFn p.args env) k) m

                    else
                        Fail
                            ("interpreter: prim \""
                                ++ p.prim
                                ++ "\" called with "
                                ++ ByteString.fromInt (List.length p.args)
                                ++ " args, but its Mid implementation takes "
                                ++ ByteString.fromInt impl.arity
                            )

                Nothing ->
                    Fail ("interpreter: prim \"" ++ p.prim ++ "\" has no Mid implementation")

        Let letE ->
            evalLet letE.binders letE.body env k m

        Case c ->
            Eval c.scrutinee env (KF (FCase c.scrutId c.alts env) k) m

        Con c ->
            evalArgsThen c.args env k m
                (\vals _ m1 ->
                    let
                        ( v, m2 ) =
                            mkCon c.tag vals m1
                    in
                    Ret v k m2
                )

        Tup es ->
            evalArgsThen es env k m
                (\vals _ m1 ->
                    let
                        ( v, m2 ) =
                            buildTuple vals m1
                    in
                    Ret v k m2
                )

        ListLit es ->
            evalArgsThen es env k m
                (\vals _ m1 ->
                    let
                        ( v, m2 ) =
                            buildList vals m1
                    in
                    Ret v k m2
                )

        RecordLit fields ->
            evalArgsThen (List.map Tuple.second fields) env k m
                (\vals _ m1 ->
                    let
                        ( v, m2 ) =
                            buildRecord (List.map Tuple.first fields) vals m1
                    in
                    Ret v k m2
                )

        RecordGet rec field ->
            evalArgsThen [ rec ] env k m
                (\vals _ m1 ->
                    let
                        ( v, m2 ) =
                            recordGet (headOrNil vals) field m1
                    in
                    Ret v k m2
                )

        RecordUpdate u ->
            evalArgsThen (u.base :: List.map Tuple.second u.updates) env k m
                (\vals _ m1 ->
                    let
                        ( v, m2 ) =
                            recordUpdate (headOrNil vals) (List.map Tuple.first u.updates) (List.drop 1 vals) m1
                    in
                    Ret v k m2
                )

        If i ->
            Eval i.cond env (KF (FIf i.cond i.thenBranch i.elseBranch env) k) m

        ShortAnd s ->
            Eval s.left env (KF (FShortAnd s.left s.right env) k) m

        ShortOr s ->
            Eval s.left env (KF (FShortOr s.left s.right env) k) m

        NotEqual n ->
            Eval n.left env (KF (FNeqR n.right env) k) m

        Loop l ->
            Eval l.cond env (KF (FLoop l.cond l.body env) k) m

        Break ->
            case unwindLoop k of
                Just ctx ->
                    Ret mknil ctx.rest m

                Nothing ->
                    Fail "interpreter: break outside a loop"

        Continue ->
            case unwindLoop k of
                Just ctx ->
                    Eval ctx.cond ctx.env (KF (FLoop ctx.cond ctx.body ctx.env) ctx.rest) m

                Nothing ->
                    Fail "interpreter: continue outside a loop"

        StreamRef r ->
            -- `Mid.Qbe.Lower`'s StreamRef arm is literally "materialize the
            -- stream's NAME as a symbol Value, then run the REAL `value`
            -- primitive" (`lowerLit (LSymbol varName)` + `rt_prim "value"`):
            -- `Rt.value` is the runtime's own values-table lookup, which is
            -- where `Rt.boot` wired `*stinput*`/`*stoutput*`/`*sterror*`.  So
            -- this lane mirrors it by CALLING `Rt.value` — no stream object is
            -- modelled here, and the cells it answers are the boot's own.  It
            -- used to refuse, which is why a `Platform.worker` whose init
            -- performs an effect (`Io.writeString` -> `Runtime.writeString` ->
            -- the `stdout` pseudo-global) died before B5's oracle could run.
            let
                ( sym, m1 ) =
                    symbolValue r.varName m
            in
            callKey "Rt.value" [ sym ] k m1

        Unsafe node ->
            evalUnsafe node env k m


{-| A `Lam` in a VALUE position: close it over the current environment.  The
capture blob is the WHOLE lexical environment flattened ([n | id, value ...]),
not Lower's free-variable set — legal because both the writer and the reader of
that blob are this module, and the runtime only ever COPIES it (applyPartGo's
three-range copy preserves it).
-}
evalClosureExpr : Lambda -> Env -> Kont -> Mach -> State
evalClosureExpr lam env k m =
    let
        ( codeId, m1 ) =
            codeFor lam m

        ( v, m2 ) =
            makeClosure codeId env m1
    in
    Ret v k m2


{-| The code id of a `Lam` NODE, memoized by structural equality.  Without the
memo every closure creation in a loop would mint a fresh id (and its descriptor
block), so a folding loop would grow `lamBodies` without bound; with it the
identity is per NODE, which is what a descriptor is.
-}
codeFor : Lambda -> Mach -> ( Int, Mach )
codeFor lam m =
    case List.filter (\( l, _ ) -> l == lam) m.lamTable |> List.head of
        Just ( _, codeId ) ->
            ( codeId, m )

        Nothing ->
            let
                codeId =
                    m.nextCode
            in
            ( codeId
            , { m
                | nextCode = codeId + 1
                , lamTable = ( lam, codeId ) :: m.lamTable
                , lamBodies = Dict.insert codeId lam m.lamBodies
              }
            )


retStep : Int -> Kont -> Mach -> State
retStep v k m =
    case k of
        KNil ->
            Done m

        KF frame rest ->
            case frame of
                FArgsFn args env ->
                    evalArgsThen args env rest m (\vals _ m1 -> applyValue v vals rest m1)

                FSeq cls acc remaining env kThen ->
                    let
                        acc2 =
                            v :: acc
                    in
                    case remaining of
                        [] ->
                            kThen (List.reverse acc2) rest m

                        x :: xs ->
                            evalOne cls x env (KF (FSeq cls acc2 xs env kThen) rest) m

                FAppRest more ->
                    applyValue v more rest m

                FLet binder restBinders body env ->
                    Eval (Let { binders = restBinders, body = body }) (Dict.insert binder.id v env) rest m

                FLetD binder matches binds restBinders body env ->
                    if List.all (\mt -> matchTest v mt m) matches then
                        let
                            env1 =
                                bindPaths v binds env m
                        in
                        Eval (Let { binders = restBinders, body = body }) env1 rest m

                    else
                        Fail "interpreter: a destructuring let's pattern did not match"

                FCase scrutId alts env ->
                    case pickAlt v alts (Dict.insert scrutId.id v env) m of
                        Ok ( body, env1 ) ->
                            Eval body env1 rest m

                        Err msg ->
                            Fail msg

                FIf condExp thenBranch elseBranch env ->
                    if condTrue condExp v m then
                        Eval thenBranch env rest m

                    else
                        Eval elseBranch env rest m

                FShortAnd left right env ->
                    if condTrue left v m then
                        Eval right env rest m

                    else
                        Ret falseVal rest m

                FShortOr left right env ->
                    if condTrue left v m then
                        Ret trueVal rest m

                    else
                        Eval right env rest m

                FNeqR right env ->
                    Eval right env (KF (FNeqL v) rest) m

                FNeqL left ->
                    let
                        ( eqV, m1 ) =
                            ( deepEq left v m, m )
                    in
                    Ret (if eqV then falseVal else trueVal) rest m1

                FLoop cond body env ->
                    if condTrue cond v m then
                        Eval body env (KF (FLoopBody cond body env) rest) m

                    else
                        Ret mknil rest m

                FLoopBody cond body env ->
                    Eval cond env (KF (FLoop cond body env) rest) m

                FPrint ->
                    callKey "Rt.printValue" [ v ] KNil m

                FBoot ->
                    callKey m.entryKey m.entryArgs (KF FPrint rest) m


{-| `If`-style truth, the word arm's own test (`Lower.jmpfFalse`): FALSE is the
`...100` immediate and EVERYTHING else is true.
-}
truthy : Int -> Bool
truthy w =
    modBy 8 w /= 4


{-| THE CONDITION'S CLASS — `Mid.Qbe.Lower.condTest`'s rule, which is what makes
a `bool`-class condition (a RAW 0/1 word) readable at all: the word arm's
`falsyJump` compares against `tagFalse`, so a raw `0` would be TRUTHY there.  The
`Var` case is the one the backend decides from its binder table (`s.rawWord`);
the interpreter has no binder table, so it decides from the VALUE — a raw word
condition can only be 0/1, and a boxed boolean is 3/4, so the two are
distinguishable at run time.
-}
type CondKind
    = CW
    | CV
    | CVar


condKind : Exp -> Mach -> CondKind
condKind exp m =
    case exp of
        NoTail inner ->
            condKind inner m

        Lit (LNumber _) ->
            CW

        Lit (LNumberBig _) ->
            CW

        Var _ ->
            CVar

        Unsafe node ->
            if isWordCondNode m.abi node then
                CW

            else
                CV

        _ ->
            CV


isWordCondNode : Dict String (List Int) -> UnsafeNode -> Bool
isWordCondNode abi node =
    case node of
        RawCmp _ ->
            True

        RawBin _ ->
            True

        RawUn _ ->
            True

        RawTagIs _ ->
            True

        RawPayload _ ->
            True

        RawPayload32 _ ->
            True

        RawTagOf _ ->
            True

        RawWordLoad _ ->
            True

        RawMemLoad _ ->
            True

        RawByteLoad _ ->
            True

        RawStrByte _ ->
            True

        RawVecAddr _ ->
            True

        RawVecBody _ ->
            True

        RawVecLen _ ->
            True

        RawAllocVector _ ->
            True

        RawAllocRaw _ ->
            True

        RawCallRaw _ ->
            True

        RawCallExtern call ->
            call.result /= FF64

        RawCallAgg _ ->
            True

        RawFltCmp _ ->
            True

        RawCall call ->
            Dict.member call.sym abi

        RawAllocN _ ->
            False

        _ ->
            False


condTrue : Exp -> Int -> Mach -> Bool
condTrue exp v m =
    case condKind exp m of
        CW ->
            v /= 0

        CV ->
            modBy 8 v /= 4

        CVar ->
            if v == 0 then
                False

            else if v == 4 then
                False

            else
                modBy 8 v /= 4


emptyEnv : Env
emptyEnv =
    Dict.empty


trueVal : Int
trueVal =
    3


falseVal : Int
falseVal =
    4


mknil : Int
mknil =
    2


headOrNil : List Int -> Int
headOrNil vals =
    Maybe.withDefault mknil (List.head vals)


evalLet : List LetBinder -> Exp -> Env -> Kont -> Mach -> State
evalLet binders body env k m =
    case binders of
        [] ->
            Eval body env k m

        LetBind b :: rest ->
            Eval b.value env (KF (FLet b.binder rest body env) k) m

        LetDestruct d :: rest ->
            Eval d.value env (KF (FLetD d.scrutId d.matches d.binds rest body env) k) m


{-| Evaluate a list of operands of ONE class.  The class is Mid.Ir's own
discipline (a raw node's operands are `rawWordArg`s, an `App`'s are values);
the only place it changes an ANSWER is a numeric literal, which is `n * 8` in
a value slot and `n` in a word slot — so `Lit` is the one node `evalWord`
interprets differently.
-}
evalArgsThen : List Exp -> Env -> Kont -> Mach -> (List Int -> Kont -> Mach -> State) -> State
evalArgsThen exprs env k m kThen =
    evalList CVal exprs env k m kThen


evalArgsThenW : List Exp -> Env -> Kont -> Mach -> (List Int -> Kont -> Mach -> State) -> State
evalArgsThenW exprs env k m kThen =
    evalList CWord exprs env k m kThen


evalList : Cls -> List Exp -> Env -> Kont -> Mach -> (List Int -> Kont -> Mach -> State) -> State
evalList cls exprs env k m kThen =
    case exprs of
        [] ->
            kThen [] k m

        x :: xs ->
            evalOne cls x env (KF (FSeq cls [] xs env kThen) k) m


evalOne : Cls -> Exp -> Env -> Kont -> Mach -> State
evalOne cls x env k m =
    case cls of
        CVal ->
            Eval x env k m

        CWord ->
            evalWord x env k m


{-| Word-class evaluation.  A numeric/boolean literal in a WORD slot is the raw
word (the emitter's `rawWordArg` writes `Con n`), never the tagged value.
-}
evalWord : Exp -> Env -> Kont -> Mach -> State
evalWord x env k m =
    case x of
        Lit (LNumber n) ->
            Ret n k m

        Lit (LNumberBig raw) ->
            Ret (Maybe.withDefault 0 (strToInt raw)) k m

        Lit (LFloat f) ->
            let
                ( h, m1 ) =
                    floatWord f m
            in
            Ret h k m1

        Lit (LBoolean b) ->
            Ret (if b then 1 else 0) k m

        NoTail inner ->
            evalWord inner env k m

        _ ->
            evalStep x env k m


type alias LoopCtx =
    { cond : Exp, body : Exp, env : Env, rest : Kont }


unwindLoop : Kont -> Maybe LoopCtx
unwindLoop k =
    case k of
        KNil ->
            Nothing

        KF frame rest ->
            case frame of
                FLoop cond body env ->
                    Just { cond = cond, body = body, env = env, rest = rest }

                _ ->
                    unwindLoop rest



-- ============================ APPLY / CLOSURES ============================


applyValue : Int -> List Int -> Kont -> Mach -> State
applyValue fv args k m =
    if modBy 8 fv == 1 && kindOf (fv - 1) m == 6 then
        let
            body =
                fv - 1

            desc =
                loadW body m

            arity =
                loadW (desc + 8) m

            rem =
                loadW (body + 8) m // 8

            capsTagged =
                loadW (body + 16) m

            ncaps =
                loadW (body + 24) m // 8

            caps =
                if capsTagged <= 1 then
                    0

                else
                    capsTagged - 1

            napp =
                arity - rem

            codeId =
                loadW desc m
        in
        applyRanges codeId caps napp ncaps args k m

    else
        Fail
            ("interpreter: apply of a non-function word "
                ++ ByteString.fromInt fv
                ++ " (tag "
                ++ ByteString.fromInt (modBy 8 fv)
                ++ ")"
            )


{-| The two-range application the runtime's own `rt_call2r` implements: the
first `napp` params come from the capture array, the rest from `args`, and the
capture blob begins at `caps + napp` — which is exactly what
`Rt.applyPartGo`'s interleave (`applied ++ newargs ++ oldcaps`) preserves.
-}
applyRanges : Int -> Int -> Int -> Int -> List Int -> Kont -> Mach -> State
applyRanges codeId caps napp ncaps args k m =
    let
        rem =
            case Dict.get codeId m.lamBodies of
                Just lam ->
                    List.length lam.params - napp

                Nothing ->
                    -1

        n =
            List.length args
    in
    if rem < 0 then
        Fail ("interpreter: no body for code id " ++ ByteString.fromInt codeId)

    else if n == rem then
        enterBody codeId caps napp args k m

    else if n < rem then
        -- PARTIAL: caps' = caps[0..napp) ++ args ++ blob(caps+napp), rem' = rem - n
        let
            prefix =
                List.map (\i -> loadW (caps + 8 * i) m) (List.range 0 (napp - 1))

            blobLen =
                ncaps - napp

            blob =
                if caps == 0 then
                    []

                else
                    List.map (\i -> loadW (caps + 8 * (napp + i)) m) (List.range 0 (blobLen - 1))

            ( capsAddr, m1 ) =
                allocCells (prefix ++ args ++ blob) m

            ( v, m2 ) =
                mkClosureCell codeId (rem - n) capsAddr (n + ncaps) m1
        in
        Ret v k m2

    else
        let
            ( now, later ) =
                ( List.take rem args, List.drop rem args )
        in
        applyRanges codeId caps napp ncaps now (KF (FAppRest later) k) m


{-| Bind the params and enter the body: params 0..napp-1 from the capture
array, the rest from `args`, and the captured environment rebuilt from the blob
that starts at `caps + napp`.
-}
enterBody : Int -> Int -> Int -> List Int -> Kont -> Mach -> State
enterBody codeId caps napp args k m =
    case Dict.get codeId m.lamBodies of
        Nothing ->
            Fail ("interpreter: no body for code id " ++ ByteString.fromInt codeId)

        Just lam ->
            let
                env0 =
                    blobToEnv (caps + 8 * napp) m

                params =
                    lam.params

                fromCaps =
                    List.indexedMap (\i p -> ( p.id, loadW (caps + 8 * i) m )) (List.take napp params)

                restParams =
                    List.drop napp params

                fromArgs =
                    List.map2 (\p v -> ( p.id, v )) restParams args

                env1 =
                    List.foldl (\( id, v ) acc -> Dict.insert id v acc) env0 (fromCaps ++ fromArgs)
            in
            Eval lam.body env1 k m


blobToEnv : Int -> Mach -> Env
blobToEnv addr m =
    if addr == 0 then
        Dict.empty

    else
        let
            n =
                loadW addr m

            pairs =
                List.map (\i -> ( loadW (addr + 8 * (1 + 2 * i)) m, loadW (addr + 8 * (2 + 2 * i)) m )) (List.range 0 (n - 1))
        in
        Dict.fromList pairs


envToBlob : Env -> List Int
envToBlob env =
    let
        pairs =
            Dict.toList env
    in
    List.length pairs :: List.concatMap (\( id, v ) -> [ id, v ]) pairs


{-| THE PER-CODE CLOSURE CACHE — the interpreter's twin of `Rt.globalClosure`
(zighost Z3): one closure per code id, built once.  Without it a self-tail hop
that reads its own `GRef` allocates a closure cell per ITERATION (MEASURED: 216
bytes per hop, 4.3 MB for a 20,000-iteration countdown, and a 1,000,000-hop run
dies on the JS heap).
-}
globalClosure : Int -> Mach -> ( Int, Mach )
globalClosure codeId m =
    case Dict.get codeId m.globalClosures of
        Just v ->
            ( v, m )

        Nothing ->
            let
                ( v, m1 ) =
                    makeClosure codeId emptyEnv m
            in
            ( v, { m1 | globalClosures = Dict.insert codeId v m1.globalClosures } )


makeClosure : Int -> Env -> Mach -> ( Int, Mach )
makeClosure codeId env m =
    let
        ( capsAddr, m1 ) =
            allocCells (envToBlob env) m

        arity =
            case Dict.get codeId m.lamBodies of
                Just lam ->
                    List.length lam.params

                Nothing ->
                    0
    in
    mkClosureCell codeId arity capsAddr (List.length (envToBlob env)) m1


mkClosureCell : Int -> Int -> Int -> Int -> Mach -> ( Int, Mach )
mkClosureCell codeId rem capsAddr ncaps m =
    let
        ( desc, m1 ) =
            ensureDesc codeId m

        ( body, m2 ) =
            allocBody 6 4 m1

        m3 =
            storeW body desc m2

        m4 =
            storeW (body + 8) (rem * 8) m3

        m5 =
            storeW (body + 16) (if capsAddr == 0 then 1 else capsAddr + 1) m4

        m6 =
            storeW (body + 24) (ncaps * 8) m5
    in
    ( body + 1, m6 )


ensureDesc : Int -> Mach -> ( Int, Mach )
ensureDesc codeId m =
    case Dict.get codeId m.descs of
        Just addr ->
            ( addr, m )

        Nothing ->
            let
                ( addr, m1 ) =
                    allocWords 4 m

                arity =
                    case Dict.get codeId m.lamBodies of
                        Just lam ->
                            List.length lam.params

                        Nothing ->
                            0

                m2 =
                    storeW addr codeId m1

                m3 =
                    storeW (addr + 8) arity m2
            in
            ( addr, { m3 | descs = Dict.insert codeId addr m3.descs } )


codeForKey : String -> Mach -> Result String Int
codeForKey key m =
    case Dict.get key m.defunCodes of
        Just codeId ->
            Ok codeId

        Nothing ->
            Err ("interpreter: unknown defun \"" ++ key ++ "\"")


callKey : String -> List Int -> Kont -> Mach -> State
callKey key args k m =
    case key of
        "Rt.gcInit" ->
            Ret (mknum 4096) k m

        "Rt.gcAlloc" ->
            case args of
                [ region, kind, count ] ->
                    let
                        ( body, m1 ) =
                            gcAllocStub (wordOf kind) (wordOf count) m
                    in
                    Ret (mknum body) k m1

                _ ->
                    Fail "interpreter: Rt.gcAlloc called with the wrong arity"

        -- THE BYTE-COPY FAMILY IS INTERPRETED NATIVELY, and the reason is
        -- exactness rather than speed: its 8-byte fast path moves a raw 64-bit
        -- pattern through one Elm Int (a JS double, 53 bits of mantissa), so
        -- `wstore(dst, i, wload(src, i))` mangles the low bytes of string data
        -- (MEASURED: "hello-in" came back "\u0000dllo-in").  Done BYTE-wise
        -- here, the copy is exact on both sides.
        --
        -- THE RETURN IS THE ADVANCED DESTINATION (`dst + n`), the runtime.mid
        -- defun's own contract: `Rt.joinFill` threads it as its running offset
        -- (`val p = call Rt.byteCopyGo(...)` then copies the separator at `p`,
        -- and recurs with `q`).  Returning the unadvanced base made every
        -- piece of a multi-element `String.join` land at offset 0, so the last
        -- piece overwrote the buffer and the rest stayed zero (MEASURED:
        -- `String.join "," ["a","b","c"]` -> "c\0\0\0\0", length right, bytes
        -- wrong).
        "Rt.byteCopyGo" ->
            case args of
                [ dstN, srcN, nN ] ->
                    let
                        dst =
                            payloadWord dstN 0 m

                        src =
                            payloadWord srcN 0 m

                        n =
                            payloadWord nN 0 m

                        m1 =
                            List.foldl (\i acc -> storeByte (dst + i) (byteAt (src + i) acc) acc) m (List.range 0 (n - 1))
                    in
                    Ret (mknum (dst + n)) k m1

                _ ->
                    Fail "interpreter: Rt.byteCopyGo arity"

        "Rt.copyWords" ->
            case args of
                [ dst, src, n ] ->
                    let
                        m1 =
                            List.foldl (\i acc -> storeByte (dst + i) (byteAt (src + i) acc) acc) m (List.range 0 (8 * n - 1))
                    in
                    Ret 0 k m1

                _ ->
                    Fail "interpreter: Rt.copyWords arity"

        "Rt.copyWordsGo" ->
            case args of
                [ dst, src, cnt ] ->
                    let
                        n =
                            loadW cnt m

                        m1 =
                            List.foldl (\i acc -> storeByte (dst + i) (byteAt (src + i) acc) acc) m (List.range 0 (8 * n - 1))
                    in
                    Ret 0 k m1

                _ ->
                    Fail "interpreter: Rt.copyWordsGo arity"

        "Rt.collect" ->
            Ret mknil k m

        "Rt.gcScavenge" ->
            Ret mknil k m

        -- THE FLOAT FORMATTER'S LIBC HALF (see `floatRender`).  The runtime's
        -- own printer is `Rt.floatText` -> `Rt.fShortest` -> `Rt.fRender`:
        -- fRender asks libc's `strfromd` for the value at p significant digits
        -- (`%.{p-1}e`), fShortest searches p = 1..17 for the first whose
        -- `strtod` round-trip returns the SAME BITS, and floatText then builds
        -- the printed text from THAT rendering with fExpAt/fExpGo/fDigit/
        -- fEmit — which is where the ".0" suffix, the decimal expansion and
        -- the 64-byte truncation live.
        --
        -- THIS LANE'S FLOAT IS A JS DOUBLE, so the search is unnecessary:
        -- `String.fromFloat` IS the shortest-round-trip text (the same
        -- algorithm, and the reason `roundF`'s note below could read the exact
        -- decimal), so p is that text's digit count and the rendering is those
        -- digits in the `%.{p-1}e` shape.  Supplying the WINNER directly is
        -- exact where a strfromd arm could not be: at p below the winner the
        -- search would need a correctly-rounded p-digit rendering of the exact
        -- binary value, which no pure-Elm code can produce from the shortest
        -- text — and a wrong loser can make the search stop early.
        "Rt.fShortest" ->
            case args of
                [ scratchV, _, xV ] ->
                    let
                        s =
                            payloadWord scratchV 0 m

                        x =
                            floatOf (payloadWord xV 0 m) m
                    in
                    if x /= x then
                        -- NaN: floatText reads the rendering's first letter.
                        Ret (mknum 0) k (writeCStrAt (s + 72) "nan" m)

                    else if (x - x) /= (x - x) then
                        -- ±Infinity (the runtime's own non-finite spelling).
                        Ret (mknum 0) k (writeCStrAt (s + 72) (if x < 0.0 then "-inf" else "inf") m)

                    else
                        let
                            ( neg, digits, exp ) =
                                floatDigits x
                        in
                        Ret (mknum (ByteString.length digits))
                            k
                            (writeCStrAt (s + 72) (floatRender neg digits exp) m)

                _ ->
                    Fail "interpreter: Rt.fShortest arity"

        _ ->
            case Dict.get key m.defunCodes of
                Just codeId ->
                    let
                        m1 =
                            trace ("call " ++ key ++ " " ++ showWords args) m
                    in
                    enterBody codeId 0 0 args k m1

                Nothing ->
                    hostCall key args k m


{-| `Rt.gcAlloc`'s body, minus the collector: the same 2-word header and the
same class ladder the real seat computes (so a header reader sees what it
expects), a flat bump, and NO trigger test.
-}
gcAllocStub : Int -> Int -> Mach -> ( Int, Mach )
gcAllocStub kind count m =
    let
        total =
            2 + count

        small =
            total <= 4096

        clsLo =
            (total + 7) // 8

        clsHi =
            512 + (total - 1) // 4096

        cls =
            if small then
                clsLo

            else
                clsHi

        scanK =
            if kind == 4 || kind == 6 || kind == 9 || kind == 10 || kind == 14 then
                1

            else
                0

        hdr =
            scanK * 2 + cls * 4 + kind * 16777216

        ( body, m1 ) =
            allocBody kind count m

        m2 =
            storeW (body - 16) hdr m1

        m3 =
            storeW (body - 8) count m2
    in
    ( body, m3 )



-- ============================ PATTERNS ============================


pickAlt : Int -> List Alt -> Env -> Mach -> Result String ( Exp, Env )
pickAlt scrut alts env m =
    case alts of
        [] ->
            Err
                ("interpreter: non-exhaustive case (no alt matched): the scrutinee is word "
                    ++ ByteString.fromInt scrut
                    ++ ", tag "
                    ++ ByteString.fromInt (modBy 8 scrut)
                    ++ (if modBy 8 scrut == 1 then
                            ", kind " ++ ByteString.fromInt (kindOf (scrut - 1) m)

                        else
                            ""
                       )
                )

        alt :: rest ->
            if List.all (\mt -> matchTest scrut mt m) alt.matches then
                Ok ( alt.body, bindPaths scrut alt.binds env m )

            else
                pickAlt scrut rest env m


bindPaths : Int -> List ( Binder, ValuePath ) -> Env -> Mach -> Env
bindPaths scrut binds env m =
    List.foldl
        (\( b, path ) acc ->
            let
                v =
                    followPath scrut path m
            in
            Dict.insert b.id v acc
        )
        env
        binds


followPath : Int -> ValuePath -> Mach -> Int
followPath v path m =
    case path of
        VPath steps ->
            followSteps v steps m

        VField steps field ->
            -- `VField` treats the reached value as a RECORD and looks `field`
            -- up by name (the positional record's names array), which is the
            -- runtime's own `Rt.recGet`.
            let
                rec =
                    followSteps v steps m
            in
            recordGetRaw rec field m


followSteps : Int -> List Step -> Mach -> Int
followSteps v steps m =
    case steps of
        [] ->
            v

        s :: rest ->
            followSteps (stepOnce v s m) rest m


stepOnce : Int -> Step -> Mach -> Int
stepOnce v s m =
    case s of
        FstStep ->
            payloadWord v 0 m

        SndStep ->
            payloadWord v 1 m

        HdStep ->
            if modBy 8 v == 2 then
                mknil

            else
                payloadWord v 0 m

        TlStep ->
            if modBy 8 v == 2 then
                mknil

            else
                payloadWord v 1 m

        IdxStep j ->
            payloadWord v j m


matchTest : Int -> Match -> Mach -> Bool
matchTest scrut mt m =
    case mt of
        MCons steps ->
            modBy 8 (followSteps scrut steps m) == 1 && kindOf (untag (followSteps scrut steps m)) m == 4

        MEmpty steps ->
            modBy 8 (followSteps scrut steps m) == 2

        MVector steps ->
            modBy 8 (followSteps scrut steps m) == 1 && kindOf (untag (followSteps scrut steps m)) m == 10

        MTagEq steps tag ->
            let
                v =
                    followSteps scrut steps m
            in
            -- the path lands ON THE TAG SYMBOL (a code-2 cell whose body word 0
            -- is the NUL-terminated name), which is what `MTagEq` means: the
            -- native lane compares it by NAME (`symEq`), not by pointer.
            modBy 8 v == 1
                && kindOf (untag v) m == 2
                && symbolNameEq (payloadWord v 0 m) tag m

        MLitEq steps lit ->
            litMatches lit (followSteps scrut steps m) m


deepEq : Int -> Int -> Mach -> Bool
deepEq a b m =
    if a == b then
        True

    else if modBy 8 a == 0 && modBy 8 b == 0 then
        False

    else if modBy 8 a == 1 && modBy 8 b == 1 then
        let
            ka =
                kindOf (untag a) m

            kb =
                kindOf (untag b) m
        in
        if ka /= kb then
            False

        else if ka == 1 then
            -- strings: bytes + length
            stringEq (untag a) (untag b) m

        else if ka == 2 then
            cstrEq (loadW (untag a) m) (loadW (untag b) m) m

        else if ka == 4 then
            deepEq (loadW (untag a) m) (loadW (untag b) m) m
                && deepEq (loadW (untag a + 8) m) (loadW (untag b + 8) m) m

        else if ka == 10 || ka == 14 then
            let
                n =
                    loadW (untag a - 8) m
            in
            n == loadW (untag b - 8) m
                && List.all (\i -> deepEq (loadW (untag a + 8 * i) m) (loadW (untag b + 8 * i) m) m) (List.range 0 (n - 1))

        else
            False

    else
        False


stringEq : Int -> Int -> Mach -> Bool
stringEq ba bb m =
    let
        la =
            signExtend32 (loadW (ba + 8) m)

        lb =
            signExtend32 (loadW (bb + 8) m)
    in
    la == lb && List.all (\i -> byteAt (loadW ba m + i) m == byteAt (loadW bb m + i) m) (List.range 0 (la - 1))


cstrEq : Int -> Int -> Mach -> Bool
cstrEq pa pb m =
    if pa == pb then
        True

    else
        let
            ba =
                byteAt pa m

            bb =
                byteAt pb m
        in
        if ba /= bb then
            False

        else if ba == 0 then
            True

        else
            cstrEq (pa + 1) (pb + 1) m



{-| A symbol's NAME equals a source-level string — the comparison the native
lane makes with `symEq` (a byte walk of the NUL-terminated name).
`cstrAddr` is the symbol's NAME POINTER (`payload(sym, 0)`).
-}
symbolNameEq : Int -> String -> Mach -> Bool
symbolNameEq cstrAddr name m =
    bytesEq (readCStr cstrAddr m) (utf8 name)


bytesEq : List Int -> List Int -> Bool
bytesEq a b =
    a == b


{-| A literal match test, PURE (it may not allocate): numbers compare as
fixnums, booleans by tag, strings by their bytes, symbols by name.
-}
litMatches : Lit -> Int -> Mach -> Bool
litMatches lit v m =
    case lit of
        LNumber n ->
            modBy 8 v == 0 && wordOf v == n

        LNumberBig s ->
            case strToInt s of
                Just n ->
                    modBy 8 v == 0 && wordOf v == n

                Nothing ->
                    False

        LBoolean b ->
            modBy 8 v == (if b then 3 else 4)

        LString s ->
            modBy 8 v == 1
                && kindOf (untag v) m == 1
                && signExtend32 (loadW (untag v + 8) m) == byteLength s
                && bytesEq (List.map (\i -> byteAt (payloadWord v 0 m + i) m) (List.range 0 (byteLength s - 1))) (utf8 s)

        LSymbol s ->
            -- A symbol literal's match is the native lane's `Rt.=` prim
            -- (`payload(a, 0) == payload(b, 0) || Rt.symEq(a, b, 0)`): same
            -- TAG (heap), same KIND (symbol), same NAME.  This arm used to
            -- pass the tagged cell straight to `symbolNameEq`, i.e. it read the
            -- VALUE as a C-string pointer, so `case () of () ->` — `()` is
            -- `LSymbol "()"` on both the literal and the pattern side
            -- (Mid.FromAst) — never matched: MEASURED "non-exhaustive case (no
            -- alt matched): the scrutinee is word 8689, tag 1, kind 2", which
            -- is every `Platform.program`/`worker` (their `config.init ()`).
            -- The name is body word 0 (`MTagEq` above reads it the same way,
            -- and a code-2 cell is what `symbolValue`/`Rt.intern` build).
            modBy 8 v == 1
                && kindOf (untag v) m == 2
                && symbolNameEq (payloadWord v 0 m) s m

        LFloat _ ->
            False


-- ============================ VALUES ============================

{-| THE POWER-OF-TWO CONSTANTS OF THE 64-BIT WORD, spelled as products of two
in-range halves (W64-LIT).

WHY THEY ARE NOT PLAIN LITERALS.  At QBE_WORDWIDTH=32 an integer literal outside
[-2^31, 2^31) has no body word and is REFUSED BY NAME (`word32UnportedList`
in Mid/Qbe/Lower), so every 2^32/2^52/2^60 in this module's word
arithmetic made the self-host manifest un-emittable at w32.  Each product below
is the SAME NUMBER: two factors, neither out of i32, multiplied in the word's own
`*` — exact at the top of the i61 band too (2^60 is out of band and the word arm
BOXES it, which is still exact; MEASURED on the w64 native lane against the
literal, 19 digits either way).  TOP-LEVEL, not re-derived at each use:
`lowHalf`/`highHalf`/`divPow2` run per interpreted word, and the derivation at
those sites must cost nothing.
-}
limbBase : Int
limbBase =
    65536 * 65536


signBit32 : Int
signBit32 =
    32768 * 65536


wordFixnumBound : Int
wordFixnumBound =
    1073741824 * 1073741824


exactDivBound : Int
exactDivBound =
    67108864 * 67108864


mod8 : Int -> Int
mod8 w =
    modBy 8 w


untag : Int -> Int
untag w =
    w - 1


{-| A fixnum word's VALUE: the tag bits shifted out.

`v // 8` was the obvious spelling and it is `(v / 8) | 0` — a 32-BIT quotient —
so every word above 2^31 read back wrapped (`1414213562373` read as
`1169321989`; that read is what made `1414213562373 // 10` answer 116932198,
B10's measured divergence, and `String.fromInt 1414213562373` print
"1169321989").  `divPow2` splits the word at 2^32 so both quotients fit i32.
Exact for every word an Elm Int holds (`|v| < 2^53`), which is the whole range
this machine can represent at all — a fixnum VALUE is exact only to 2^50,
because `mknum` packs `n * 8`.
-}
wordOf : Int -> Int
wordOf v =
    if v < 0 then
        0 - divPow2 8 536870912 (0 - v)

    else
        divPow2 8 536870912 v


{-| `m / lowDiv` for `0 <= m < 2^53`, where `lowDiv` is a power of two and
`highMul` is `2^32 / lowDiv`: split at 2^32, divide each half with an i32-range
quotient (the high half's is `< 2^21`) and reassemble.  All three ops are
identical on BOTH of this module's lanes (real elm for the node driver, our own
compiler for the selfhost manifest): `+ *`, `modBy`, and `//` only where the
quotient fits i32.
-}
divPow2 : Int -> Int -> Int -> Int
divPow2 lowDiv highMul m =
    let
        lo =
            modBy limbBase m

        hi =
            (m - lo) // limbBase
    in
    hi * highMul + (lo // lowDiv)


mknum : Int -> Int
mknum n =
    if n >= 0 - wordFixnumBound && n < wordFixnumBound then
        n * 8

    else
        -- Outside i61 the word arm BOXES (Mid.RtLayout's AREA 4).  A boxed cell
        -- needs an allocation, which this pure constructor cannot do, so the
        -- range refusal is loud at the one place it could be silent.
        n * 8


kindOf : Int -> Mach -> Int
kindOf body m =
    if body <= 16 then
        0

    else
        modBy 16 (loadW (body - 16) m // 16777216)


payloadWord : Int -> Int -> Mach -> Int
payloadWord v i m =
    let
        tag =
            modBy 8 v
    in
    if tag == 1 then
        loadW (v - 1 + 8 * i) m

    else if tag == 0 then
        if i == 0 then
            wordOf v

        else
            0

    else
        0


{-| `payload32(v, i)` — the LOW HALF of body unit `i`, sign-extended.  Under the
word arm this read is a SHAPE fork, not an offset, so this must carry every arm
`Mid.Qbe.Lower.wordPayloadField32` emits or a reader silently gets a 0.

THE IMMEDIATE ARMS ARE LOAD-BEARING, not completeness (handoff-b8, MEASURED).
`Rt.deepEq`'s cons arm decides "keep walking" vs "answer false" with
`payload32(call Rt.deepEq(..), 0) == 0`, and `Rt.deepEq` answers with
`mkbool(..)` — an IMMEDIATE on this arm.  With only the heap arm the flag read
answered 0 for `true`, so the branch was taken on every equal element and
EQUALITY ON CONS CHAINS, TUPLES AND RECORDS ANSWERED FALSE interpreted while
native answered TRUE (`[1,2] == [1,2]`: F vs T; `{ a = 1 } == { a = 1 }`: F vs
T).  The word arm's boolean flag IS its tag (`...011` true, `...100` false, so
the read is `tag == tagTrue` as a word), and a fixnum's word 0 is its value
arithmetic-shifted out of the tag bits.  Both arms exist only at word 0 — an
immediate has no other body unit (Lower refuses `payload32(immediate, i/=0)`
loudly; this answers 0, the same answer `payloadWord` gives, and no reachable
site asks it).
-}
payloadField32 : Int -> Int -> Mach -> Int
payloadField32 v i m =
    let
        tag =
            modBy 8 v
    in
    if tag == 1 then
        signExtend32 (loadW (v - 1 + 8 * i) m)

    else if i == 0 && tag == 0 then
        signExtend32 (wordOf v)

    else if i == 0 && (tag == 3 || tag == 4) then
        if tag == 3 then
            1

        else
            0

    else
        0


signExtend32 : Int -> Int
signExtend32 w =
    let
        lo =
            modBy limbBase w
    in
    if lo >= signBit32 then
        lo - limbBase

    else
        lo


tagIs : Int -> Int -> Mach -> Result String Bool
tagIs v code m =
    case code of
        0 ->
            Ok (modBy 8 v == 0)

        3 ->
            Ok (modBy 8 v == 3 || modBy 8 v == 4)

        5 ->
            Ok (modBy 8 v == 2)

        9 ->
            Ok (modBy 8 v == 5)

        7 ->
            Err "interpreter: `tagis(v, 7)` — the mark tag has no word-arm form"

        _ ->
            if modBy 8 v /= 1 then
                Ok False

            else
                Ok (kindOf (untag v) m == code)


vecBody : Int -> Mach -> Result String Int
vecBody v m =
    let
        tag =
            modBy 8 v
    in
    if tag == 1 then
        Ok (untag v)

    else if tag == 0 then
        Ok (wordOf v)

    else
        Err ("interpreter: vecbody of a non-heap word (tag " ++ ByteString.fromInt tag ++ ")")


vecLen : Int -> Mach -> Result String Int
vecLen v m =
    if modBy 8 v == 1 then
        Ok (loadW (untag v - 8) m)

    else
        Err "interpreter: veclen of a non-heap word"


litValue : Lit -> Mach -> ( Int, Mach )
litValue l m =
    case l of
        LNumber n ->
            if n >= 0 - wordFixnumBound && n < wordFixnumBound then
                ( n * 8, m )

            else
                let
                    ( body, m1 ) =
                        allocBody 13 1 m
                in
                ( body + 1, storeW body n m1 )

        LNumberBig s ->
            case strToInt s of
                Just n ->
                    litValue (LNumber n) m

                Nothing ->
                    ( mknil, m )

        LFloat f ->
            let
                ( h, m1 ) =
                    floatWord f m

                ( body, m2 ) =
                    allocBody 12 1 m1
            in
            ( body + 1, storeW body h m2 )

        LString s ->
            let
                ( addr, m1 ) =
                    cstr s m

                ( body, m2 ) =
                    allocBody 1 2 m1

                m3 =
                    storeW body addr m2
            in
            ( body + 1, storeW (body + 8) (byteLength s) m3 )

        LSymbol s ->
            symbolValue s m

        LBoolean b ->
            ( if b then trueVal else falseVal, m )


symbolValue : String -> Mach -> ( Int, Mach )
symbolValue name m =
    case Dict.get name m.symbolVals of
        Just v ->
            ( v, m )

        Nothing ->
            let
                ( addr, m1 ) =
                    cstr name m

                ( body, m2 ) =
                    allocBody 2 1 m1

                m3 =
                    storeW body addr m2

                v =
                    body + 1
            in
            ( v, { m3 | symbolVals = Dict.insert name v m3.symbolVals } )


mkCon : String -> List Int -> Mach -> ( Int, Mach )
mkCon tag vals m =
    let
        ( body, m1 ) =
            allocBody 10 (List.length vals + 1) m

        ( tagWord, m2 ) =
            symbolValue tag m1

        m3 =
            storeW body tagWord m2

        m4 =
            List.indexedMap (\i v -> ( i, v )) vals
                |> List.foldl (\( i, v ) acc -> storeW (body + 8 * (i + 1)) v acc) m3
    in
    ( body + 1, m4 )


{-| A right-nested cons chain ending in nil: the VM's ListLit shape
(`buildList` in Mid.Qbe.Lower is the same desugaring).

A TUPLE is NOT this shape — see `buildTuple`.
-}
buildList : List Int -> Mach -> ( Int, Mach )
buildList vals m =
    case vals of
        [] ->
            ( mknil, m )

        v :: rest ->
            let
                ( tailV, m1 ) =
                    buildList rest m

                ( body, m2 ) =
                    allocBody 4 2 m1

                m3 =
                    storeW body v m2
            in
            ( body + 1, storeW (body + 8) tailV m3 )


{-| A right-nested cons chain whose LAST ELEMENT IS THE RAW TAIL of the last
cell: `(a, b, c)` = `cons(a, cons(b, c))`, NOT `cons(a, cons(b, cons(c, nil)))`.
This is `Mid.Qbe.Lower.buildTuple`'s shape (a 1-tuple is the element itself),
and it is the shape the READER assumes: a tuple pattern binds element `j` at
the step path `[Snd]*j ++ [Fst]` for `j < n-1` and at `[Snd]*(n-1)` for the
LAST element, which is a payload WORD read of the last cell.  Building the
LIST shape instead left one extra cell at the end, so the last element's read
landed on that cell's tagged POINTER: `String.fromInt` answered `[?]` and
`n * 10` came out 8x (the pointer's word 0 is the element's raw tagged word, so
`payload(ptr,0)` is the element shifted by one tagging factor) — MEASURED
1 -> 80 and 2 -> 160 on the pre-fix lane.  A Bool last element merely LOOKED
right there (a pointer is truthy under `if`).
-}
buildTuple : List Int -> Mach -> ( Int, Mach )
buildTuple vals m =
    case vals of
        [] ->
            -- `Mid.Qbe.Lower.buildTuple`'s [] arm is `Lit (LNumber 0)`; a
            -- 0-tuple has no surface syntax (unit is refused), so this is
            -- parity only.
            ( 0, m )

        [ v ] ->
            ( v, m )

        v :: rest ->
            let
                ( tailV, m1 ) =
                    buildTuple rest m

                ( body, m2 ) =
                    allocBody 4 2 m1

                m3 =
                    storeW body v m2
            in
            ( body + 1, storeW (body + 8) tailV m3 )


buildRecord : List String -> List Int -> Mach -> ( Int, Mach )
buildRecord fields vals m =
    let
        n =
            List.length vals

        ( body, m1 ) =
            allocBody 14 (n + 1) m

        m2 =
            List.indexedMap (\i v -> ( i, v )) vals
                |> List.foldl (\( i, v ) acc -> storeW (body + 8 * i) v acc) m1

        ( namesArr, m3 ) =
            allocWords n m2

        m4 =
            List.indexedMap (\i ( name, _ ) -> ( i, name )) (List.map2 Tuple.pair fields vals)
                |> List.foldl
                    (\( i, name ) acc ->
                        let
                            ( addr, acc1 ) =
                                cstr name acc
                        in
                        storeW (namesArr + 8 * i) addr acc1
                    )
                    m3

        m5 =
            storeW (body + 8 * n) namesArr m4
    in
    ( body + 1, m5 )


recordGet : Int -> String -> Mach -> ( Int, Mach )
recordGet rec field m =
    ( recordGetRaw rec field m, m )


recordGetRaw : Int -> String -> Mach -> Int
recordGetRaw rec field m =
    if modBy 8 rec /= 1 || kindOf (untag rec) m /= 14 then
        mknil

    else
        let
            body =
                untag rec

            n =
                loadW (body - 8) m - 1

            namesAddr =
                loadW (body + 8 * n) m

            go i =
                if i >= n then
                    mknil

                else if cstrEq (loadW (namesAddr + 8 * i) m) (cstrAddrOf field m) m then
                    loadW (body + 8 * i) m

                else
                    go (i + 1)
        in
        go 0


recordUpdate : Int -> List String -> List Int -> Mach -> ( Int, Mach )
recordUpdate rec fields vals m =
    if modBy 8 rec /= 1 || kindOf (untag rec) m /= 14 then
        ( mknil, m )

    else
        let
            body =
                untag rec

            n =
                loadW (body - 8) m - 1

            ( newBody, m1 ) =
                allocBody 14 (n + 1) m

            m2 =
                List.foldl (\i acc -> storeW (newBody + 8 * i) (loadW (body + 8 * i) m) acc) m1 (List.range 0 (n - 1))

            m3 =
                storeW (newBody + 8 * n) (loadW (body + 8 * n) m) m2

            -- `fields`/`vals` are in the SAME order in every caller (the Ir's
            -- RecordUpdate carries pairs), so each update rewrites the value
            -- whose field name it matches.
            m4 =
                List.map2 Tuple.pair fields vals
                    |> List.foldl
                        (\( field, v ) acc ->
                            let
                                idx =
                                    fieldIndex (loadW (body + 8 * n) m) field n m
                            in
                            if idx < 0 then
                                acc

                            else
                                storeW (newBody + 8 * idx) v acc
                        )
                        m3
        in
        ( newBody + 1, m4 )


fieldIndex : Int -> String -> Int -> Mach -> Int
fieldIndex namesAddr field n m =
    let
        go i =
            if i >= n then
                -1

            else if cstrEq (loadW (namesAddr + 8 * i) m) (cstrAddrOf field m) m then
                i

            else
                go (i + 1)
    in
    go 0



-- ============================ MEMORY ============================


{-| MEMORY IS BYTE-ADDRESSED (`mem[i]` is the byte at address i).  Why not one
`Int` per 8-byte word: an Elm `Int` IS a JS double, so 53 bits of mantissa —
and a word of STRING DATA is a full 64-bit pattern (MEASURED: the first
literal's "hello-in" word, 0x6E692D6F6C6C6568, came back with its low two bytes
shifted because the value exceeds 2^53).  Bytes are always exact, so every word
access is eight byte accesses and NO word can be silently mangled.

A WORD IS READ BACK TWO'S COMPLEMENT, MSB FIRST, with the top byte signed
(Horner): every intermediate is a truncation of the value, so a word an Elm
`Int` can hold (`|v| < 2^53`) round-trips EXACTLY, negatives included.

The pre-fix pair did not: `wordByte` took `v // 256^i` (Elm's `//` truncates
toward zero, so every byte of a negative word above byte 0 was 0) and `loadW`
summed the bytes UNSIGNED, so a negative word came back as its low byte —
MEASURED: `-1` stored and read back as `255`, and `Maybe.withDefault 0 (List.head
[-7])` answered `25` where native answers `-7`.  The float printer is where it
became load-bearing: `Rt.floatText` stores the decimal exponent (`-1` for 0.5)
in the scratch with `wstore` and `Rt.fEmit` reads it back with `wload`, so a
negative exponent came out as `255` and every value below 1 printed as an
all-integer expansion.
-}
loadW : Int -> Mach -> Int
loadW addr m =
    if addr < 0 then
        0

    else
        loadWordBytes addr 7 (signedByte (byteAt (addr + 7) m)) m


signedByte : Int -> Int
signedByte b =
    if b >= 128 then
        b - 256

    else
        b


loadWordBytes : Int -> Int -> Int -> Mach -> Int
loadWordBytes addr i acc m =
    if i <= 0 then
        acc

    else
        loadWordBytes addr (i - 1) (acc * 256 + byteAt (addr + i - 1) m) m


storeW : Int -> Int -> Mach -> Mach
storeW addr v m =
    if addr < 0 then
        m

    else
        storeWordBytes addr v 0 m


storeWordBytes : Int -> Int -> Int -> Mach -> Mach
storeWordBytes addr v i m =
    if i > 7 then
        m

    else
        storeWordBytes addr (floorDiv256 v) (i + 1) (storeByte (addr + i) (modBy 256 v) m)


{-| `v / 256` rounding toward -Infinity, which is what the byte decomposition
needs: `modBy 256` is already the floor remainder, so subtracting it first
makes the remainder's sign the word's.

The quotient is taken with `divPow2`, not `//`: `(v - modBy 256 v) // 256` is
`(...) | 0`, a 32-BIT quotient, so a word above 2^39 (2^31 * 256) stored its
upper bytes from a wrapped quotient — the same class as B10's division fix,
in the byte store rather than in `Rt./`.
-}
floorDiv256 : Int -> Int
floorDiv256 v =
    let
        m =
            v - modBy 256 v
    in
    if m < 0 then
        0 - divPow2 256 16777216 (0 - m)

    else
        divPow2 256 16777216 m


byteAt : Int -> Mach -> Int
byteAt addr m =
    if addr < 0 then
        0

    else
        Maybe.withDefault 0 (Array.get addr m.mem)


storeByte : Int -> Int -> Mach -> Mach
storeByte addr b m =
    if addr < 0 then
        m

    else
        let
            m1 =
                ensureCap addr m
        in
        { m1 | mem = Array.set addr (modBy 256 b) m1.mem }


ensureCap : Int -> Mach -> Mach
ensureCap idx m =
    if idx < Array.length m.mem then
        m

    else
        ensureCap idx { m | mem = Array.append m.mem (Array.repeat (Array.length m.mem) 0) }


-- ======================== THE BULK SEATS' MEMORY OPS ========================
-- `hostCall1`'s `memcpy`/`memcmp`/`strcmp`/`strcpy`/`strlen` arms.  Each walks
-- the SAME `Mach.mem` the interpreted code addresses, in bytes; the copy reads
-- its source from the machine it was handed (a foldl over the ORIGINAL `m`), so
-- an overlapping range moves as memmove would.  The native side calls memcpy
-- and no call site overlaps, so the two agree everywhere the runtime asks.


copyBytesAt : Int -> Int -> Int -> Mach -> Mach
copyBytesAt d s n m =
    List.foldl (\i acc -> storeByte (d + i) (byteAt (s + i) m) acc) m (List.range 0 (n - 1))


compareBytesAt : Int -> Int -> Int -> Int -> Mach -> Int
compareBytesAt a b n i m =
    if i >= n then
        0

    else
        let
            x =
                byteAt (a + i) m

            y =
                byteAt (b + i) m
        in
        if x /= y then
            if x < y then
                -1

            else
                1

        else
            compareBytesAt a b n (i + 1) m


cStrLenAt : Int -> Int -> Mach -> Int
cStrLenAt p i m =
    if byteAt (p + i) m == 0 then
        i

    else
        cStrLenAt p (i + 1) m


compareCStrAt : Int -> Int -> Mach -> Int
compareCStrAt a b m =
    compareCStrGo a b 0 m


compareCStrGo : Int -> Int -> Int -> Mach -> Int
compareCStrGo a b i m =
    let
        x =
            byteAt (a + i) m

        y =
            byteAt (b + i) m
    in
    if x /= y then
        if x < y then
            -1

        else
            1

    else if x == 0 then
        0

    else
        compareCStrGo a b (i + 1) m


copyCStrAt : Int -> Int -> Int -> Mach -> Mach
copyCStrAt d s i m =
    let
        c =
            byteAt (s + i) m

        m1 =
            storeByte (d + i) c m
    in
    if c == 0 then
        m1

    else
        copyCStrAt d s (i + 1) m1


allocWords : Int -> Mach -> ( Int, Mach )
allocWords n m =
    bump (8 * n) m


{-| A heap BODY: the runtime's own convention (`Rt.gcAlloc` returns `cursor`,
with the 2-word header at `cursor - 2`).  So the block's base is `at`, the body
is `at + 16`, and a block is `8 * (2 + count)` bytes.
-}
allocBody : Int -> Int -> Mach -> ( Int, Mach )
allocBody kind count m =
    let
        ( base, m1 ) =
            bump (8 * (2 + count)) m

        body =
            base + 16

        m2 =
            storeW (body - 16) (headerFor kind count) m1
    in
    ( body, storeW (body - 8) count m2 )


headerFor : Int -> Int -> Int
headerFor kind count =
    let
        total =
            2 + count

        cls =
            if total <= 4096 then
                (total + 7) // 8

            else
                512 + (total - 1) // 4096

        scanK =
            if kind == 4 || kind == 6 || kind == 9 || kind == 10 || kind == 14 then
                1

            else
                0
    in
    scanK * 2 + cls * 4 + kind * 16777216


allocCells : List Int -> Mach -> ( Int, Mach )
allocCells vals m =
    let
        ( body, m1 ) =
            allocBody 10 (List.length vals) m

        m2 =
            List.indexedMap (\i v -> ( i, v )) vals
                |> List.foldl (\( i, v ) acc -> storeW (body + 8 * i) v acc) m1
    in
    ( body, m2 )


bump : Int -> Mach -> ( Int, Mach )
bump nbytes m =
    let
        -- EVERY allocation STARTS 8-ALIGNED: a byte-sized bump (a static C
        -- string) would otherwise leave the cursor mid-word and the next
        -- object's 2-word header would land inside it (MEASURED: the first
        -- literal's header ate its own bytes).
        at =
            align8 m.cursor

        next =
            at + align8 nbytes

        m1 =
            ensureCap ((next + 8) // 8) m
    in
    ( at, { m1 | cursor = next } )


align8 : Int -> Int
align8 n =
    ((n + 7) // 8) * 8


cstr : String -> Mach -> ( Int, Mach )
cstr s m =
    case Dict.get s m.cstrs of
        Just addr ->
            ( addr, m )

        Nothing ->
            let
                bytes =
                    utf8 s ++ [ 0 ]

                ( addr, m1 ) =
                    bump (List.length bytes) m

                m2 =
                    List.indexedMap (\i b -> ( i, b )) bytes
                        |> List.foldl (\( i, b ) acc -> storeByte (addr + i) b acc) m1

                m3 =
                    trace
                        ("cstr "
                            ++ ByteString.fromInt addr
                            ++ " "
                            ++ s
                            ++ " = "
                            ++ hexOf (List.map (\i -> byteAt (addr + i) m2) (List.range 0 (List.length bytes - 1)))
                        )
                        m2
            in
            ( addr, { m3 | cstrs = Dict.insert s addr m3.cstrs } )


cstrAddrOf : String -> Mach -> Int
cstrAddrOf s m =
    Maybe.withDefault 0 (Dict.get s m.cstrs)


readCStr : Int -> Mach -> List Int
readCStr addr m =
    let
        go a acc =
            if List.length acc > 100000 then
                List.reverse acc

            else
                let
                    b =
                        byteAt a m
                in
                if b == 0 then
                    List.reverse acc

                else
                    go (a + 1) (b :: acc)
    in
    go addr []


byteLength : String -> Int
byteLength s =
    List.length (utf8 s)


utf8 : String -> List Int
utf8 s =
    List.concatMap encodeChar (ByteString.toList s)


encodeChar : Char -> List Int
encodeChar c =
    let
        n =
            Char.toCode c
    in
    if n < 128 then
        [ n ]

    else if n < 2048 then
        [ 192 + n // 64, 128 + modBy 64 n ]

    else if n >= 55296 && n < 56320 then
        [ 63 ]

    else
        [ 224 + n // 4096, 128 + modBy 64 (n // 64), 128 + modBy 64 n ]



{-| `mk*(tag, words)` on the word arm — `Mid.Qbe.Lower.storeWordCell`'s shapes:
a FIXNUM shifts up into the bits the tag leaves free (and BOXES outside i61), a
BOOLEAN collapses to two immediates, and every other code either IS its tag
(nil) or tags a body the caller already allocated.
-}
mkValue : Int -> List Int -> Mach -> ( Int, Mach )
mkValue tag words m =
    if tag == 0 then
        case words of
            [ w ] ->
                if w >= 0 - wordFixnumBound && w < wordFixnumBound then
                    ( w * 8, m )

                else
                    let
                        ( body, m1 ) =
                            allocBody 13 1 m
                    in
                    ( body + 1, storeW body w m1 )

            _ ->
                ( mknil, m )

    else if tag == 3 then
        case words of
            [ w ] ->
                ( if w /= 0 then trueVal else falseVal, m )

            _ ->
                ( falseVal, m )

    else if tag == 5 then
        ( mknil, m )

    else if tag == 9 then
        ( 5, m )

    else if tag == 1 then
        -- `mkstr(byteBase, len)`: `Rt.allocRaw` already reserved the cell (unit 0
        -- is its own byte pointer, unit 1 the length), so the writer only fills
        -- the length and tags the body (`storeWordStringCell`).
        case words of
            [ bytes, len ] ->
                let
                    body =
                        bytes - 16
                in
                ( body + 1, storeW (body + 8) len m )

            _ ->
                ( mknil, m )

    else if tag == 12 then
        case words of
            [ bits ] ->
                let
                    ( body, m1 ) =
                        allocBody 12 1 m
                in
                ( body + 1, storeW body bits m1 )

            _ ->
                ( mknil, m )

    else
        case words of
            [ body ] ->
                ( body + 1, m )

            [] ->
                ( mknil, m )

            _ ->
                -- a multi-word heap `mkval` is the VAL ARM's shape
                ( mknil, m )


-- ============================ UNSAFE NODES ============================


evalUnsafe : UnsafeNode -> Env -> Kont -> Mach -> State
evalUnsafe node env k m =
    -- THE OPERAND CLASS OF EVERY ARM IS `Mid.RtLang.Ast.builtinClass`'s row
    -- for that builtin (the table, not this module, is where the classes are
    -- stated).  `evalArgsThen` = value operands, `evalArgsThenW` = word ones.
    case node of
        RawMkValue mk ->
            evalArgsThenW mk.words env k m
                (\vals _ m1 ->
                    let
                        ( v, m2 ) =
                            mkValue mk.tag vals m1
                    in
                    Ret v k m2
                )

        RawMkNumAssert a ->
            -- THE ASSERT (perf payload u1), on the interpreter's word-arm
            -- representation: the fixnum shift, and the emitter's DIE arm as
            -- this lane's loud `Fail` — never `mkValue`'s boxing branch, which
            -- is exactly what the assert exists to remove.
            evalArgsThenW [ a.word ] env k m
                (\vals _ m1 ->
                    case vals of
                        [ w ] ->
                            if w >= 0 - wordFixnumBound && w < wordFixnumBound then
                                Ret (w * 8) k m1

                            else
                                Fail "interpreter: `mknum!` asserts an i61 fixnum and was handed a word outside it — the emitted word arm dies by name here (Mid/Qbe/Lower's assert arm); a boxed number at this site is the caller's broken precondition"

                        _ ->
                            Fail "interpreter: `mknum!` takes exactly one word"
                )

        RawCStr str ->
            let
                ( addr, m1 ) =
                    cstr str m
            in
            Ret addr k m1

        RawSym sym ->
            Ret (symAddr sym) k m

        RawDataAddr names ->
            let
                ( arr, m1 ) =
                    allocWords (List.length names) m

                m2 =
                    List.indexedMap (\i nm -> ( i, nm )) names
                        |> List.foldl
                            (\( i, nm ) acc ->
                                let
                                    ( addr, acc1 ) =
                                        cstr nm acc
                                in
                                storeW (arr + 8 * i) addr acc1
                            )
                            m1
            in
            Ret arr k m2

        RawAllocN n ->
            let
                ( addr, m1 ) =
                    bump (8 * n) m
            in
            Ret addr k m1

        RawAllocVector e ->
            evalArgsThenW [ e ] env k m
                (\vals _ m1 ->
                    let
                        ( body, m2 ) =
                            allocBody 10 (headOrNil vals) m1
                    in
                    Ret body k m2
                )

        RawAllocRaw e ->
            evalArgsThenW [ e ] env k m
                (\vals _ m1 ->
                    let
                        nbytes =
                            headOrNil vals

                        bodyWords =
                            (nbytes + 7) // 8

                        ( body, m2 ) =
                            allocBody 1 (2 + bodyWords) m1

                        m3 =
                            storeW body (body + 16) m2

                        m4 =
                            storeW (body + 8) 0 m3
                    in
                    Ret (body + 16) k m4
                )

        RawVecBody e ->
            evalArgsThen [ e.value ] env k m
                (\vals _ m1 ->
                    case vecBody (headOrNil vals) m1 of
                        Ok body ->
                            Ret body k m1

                        Err msg ->
                            Fail msg
                )

        RawVecLen e ->
            evalArgsThen [ e.value ] env k m
                (\vals _ m1 ->
                    case vecLen (headOrNil vals) m1 of
                        Ok n ->
                            Ret n k m1

                        Err msg ->
                            Fail msg
                )

        RawVecLoad r ->
            -- `[word, word] -> val`: the vec operand is a raw ELEMENT ADDRESS
            evalArgsThenW [ r.vec, r.index ] env k m
                (\vals _ m1 ->
                    case vals of
                        [ addr, idx ] ->
                            Ret (loadW (addr + 8 * idx) m1) k m1

                        _ ->
                            Fail "interpreter: RawVecLoad arity"
                )

        RawVecAddr r ->
            evalArgsThenW [ r.vec, r.index ] env k m
                (\vals _ m1 ->
                    case vals of
                        [ addr, idx ] ->
                            Ret (addr + 8 * idx) k m1

                        _ ->
                            Fail "interpreter: RawVecAddr arity"
                )

        RawVecStore r ->
            evalArgsThenW [ r.vec ] env k m
                (\vecVals _ m2 ->
                    evalArgsThenW [ r.index ] env k m2
                        (\idxVals _ m3 ->
                            evalArgsThen [ r.value ] env k m3
                                (\valVals _ m4 ->
                                    case ( vecVals, idxVals, valVals ) of
                                        ( addr :: _, idx :: _, v :: _ ) ->
                                            Ret mknil k (storeW (addr + 8 * idx) v m4)

                                        _ ->
                                            Fail "interpreter: RawVecStore arity"
                                )
                        )
                )

        RawTagOf e ->
            evalArgsThen [ e ] env k m
                (\_ _ _ ->
                    Fail "interpreter: `tagof(v)` is refused on the word arm (its value tag names the SHAPE, not the valtag)"
                )

        RawTagIs r ->
            evalArgsThen [ r.value ] env k m
                (\vals _ m1 ->
                    case tagIs (headOrNil vals) r.tag m1 of
                        Ok b ->
                            Ret (if b then 1 else 0) k m1

                        Err msg ->
                            Fail msg
                )

        RawPayload r ->
            evalArgsThen [ r.value ] env k m
                (\vals _ m1 ->
                    Ret (payloadWord (headOrNil vals) r.word m1) k m1
                )

        RawPayload32 r ->
            evalArgsThen [ r.value ] env k m
                (\vals _ m1 ->
                    Ret (payloadField32 (headOrNil vals) r.word m1) k m1
                )

        RawStrByte r ->
            evalArgsThen [ r.str ] env k m
                (\strVals _ m2 ->
                    evalArgsThenW [ r.index ] env k m2
                        (\idxVals _ m3 ->
                            case ( strVals, idxVals ) of
                                ( sv :: _, idx :: _ ) ->
                                    Ret (byteAt (payloadWord sv 0 m3 + idx) m3) k m3

                                _ ->
                                    Fail "interpreter: RawStrByte arity"
                        )
                )

        RawByteLoad r ->
            evalArgsThenW [ r.ptr, r.index ] env k m
                (\vals _ m1 ->
                    case vals of
                        [ ptr, idx ] ->
                            Ret (byteAt (ptr + idx) m1) k m1

                        _ ->
                            Fail "interpreter: RawByteLoad arity"
                )

        RawByteStore r ->
            evalArgsThenW [ r.ptr, r.index, r.value ] env k m
                (\vals _ m1 ->
                    case vals of
                        [ ptr, idx, v ] ->
                            Ret mknil k (storeByte (ptr + idx) v (trace ("bytestore " ++ ByteString.fromInt ptr ++ "," ++ ByteString.fromInt idx ++ "," ++ ByteString.fromInt v) m1))

                        _ ->
                            Fail "interpreter: RawByteStore arity"
                )

        RawWordLoad r ->
            evalArgsThenW [ r.ptr, r.index ] env k m
                (\vals _ m1 ->
                    case vals of
                        [ ptr, idx ] ->
                            Ret (loadW (ptr + 8 * idx) m1) k m1

                        _ ->
                            Fail "interpreter: RawWordLoad arity"
                )

        RawWordStore r ->
            evalArgsThenW [ r.ptr, r.index, r.value ] env k m
                (\vals _ m1 ->
                    case vals of
                        [ ptr, idx, v ] ->
                            Ret mknil k (storeW (ptr + 8 * idx) v m1)

                        _ ->
                            Fail "interpreter: RawWordStore arity"
                )

        RawMemLoad r ->
            evalArgsThenW [ r.ptr ] env k m
                (\vals _ m1 ->
                    Ret (memLoad r.width r.signed (headOrNil vals + r.off) m1) k m1
                )

        RawMemStore r ->
            evalArgsThenW [ r.ptr, r.value ] env k m
                (\vals _ m1 ->
                    case vals of
                        [ ptr, v ] ->
                            Ret mknil k (memStore r.width (ptr + r.off) v m1)

                        _ ->
                            Fail "interpreter: RawMemStore arity"
                )

        RawBin r ->
            evalArgsThenW [ r.a, r.b ] env k m
                (\vals _ m1 ->
                    case vals of
                        [ a, b ] ->
                            Ret (binOp r.op a b) k m1

                        _ ->
                            Fail "interpreter: RawBin arity"
                )

        RawUn r ->
            evalArgsThenW [ r.v ] env k m
                (\vals _ m1 ->
                    case r.op of
                        RFToI32 ->
                            -- ftoi32 TRUNCATES toward zero (`n | 0`), which is
                            -- what the node is: the raw float word is a handle,
                            -- so the value is read out of the table first.
                            Ret (signExtend32 (truncate (floatOf (headOrNil vals) m1))) k m1

                        RFToI64 ->
                            -- ftoi64 is the SAME truncation with no 32-bit
                            -- narrowing, so it needs no sign extension — and
                            -- it must NOT be spelled `truncate`, MEASURED:
                            -- stock Elm's `_Basics_truncate` is `n | 0`
                            -- (Elm/Kernel/Basics.js:48), i.e. ToInt32, so the
                            -- host's own `truncate` answers -1294967296 for
                            -- 3000000000.7.  Truncation toward zero is spelled
                            -- the exact way instead: floor above, ceiling below
                            -- (Math.floor/Math.ceil on the node host and
                            -- Rt.floor/Rt.ceiling on the selfhost host, both
                            -- exact across 2^53).  The runtime's four seats have
                            -- already refused NaN/Infinity by name, so the sign
                            -- test never sees one.
                            let
                                x =
                                    floatOf (headOrNil vals) m1
                            in
                            Ret
                                (if x < 0 then
                                    ceiling x

                                 else
                                    floor x
                                )
                                k
                                m1

                        _ ->
                            Ret (unOp r.op (headOrNil vals)) k m1
                )

        RawCmp r ->
            evalArgsThenW [ r.a, r.b ] env k m
                (\vals _ m1 ->
                    case vals of
                        [ a, b ] ->
                            Ret (cmpOp r.op a b) k m1

                        _ ->
                            Fail "interpreter: RawCmp arity"
                )

        RawFltBin r ->
            evalArgsThenW [ r.a, r.b ] env k m
                (\vals _ m1 ->
                    case vals of
                        [ a, b ] ->
                            let
                                ( h, m2 ) =
                                    floatWord (fltBin r.op (floatOf a m1) (floatOf b m1)) m1
                            in
                            Ret h k m2

                        _ ->
                            Fail "interpreter: RawFltBin arity"
                )

        RawFltCmp r ->
            evalArgsThenW [ r.a, r.b ] env k m
                (\vals _ m1 ->
                    case vals of
                        [ a, b ] ->
                            Ret (fltCmp r.op (floatOf a m1) (floatOf b m1)) k m1

                        _ ->
                            Fail "interpreter: RawFltCmp arity"
                )

        RawIToF e ->
            evalArgsThenW [ e ] env k m
                (\vals _ m1 ->
                    let
                        ( h, m2 ) =
                            floatWord (toFloat (headOrNil vals)) m1
                    in
                    Ret h k m2
                )

        RawLoadFlt e ->
            evalArgsThen [ e ] env k m
                (\vals _ m1 ->
                    Ret (payloadWord (headOrNil vals) 0 m1) k m1
                )

        WithRoots w ->
            Eval w.body env k m

        RawCall r ->
            -- a `call Rt.<key>`: the ARGUMENT CLASS is the callee's ABI —
            -- `Mid.Rt.abi` lists exactly the word-class (rawAbi) keys.
            evalList
                (if Dict.member r.sym m.abi then
                    CWord

                 else
                    CVal
                )
                r.args
                env
                k
                m
                (\vals _ m1 -> callKey r.sym vals k m1)

        RawCallRaw r ->
            evalArgsThenW r.args env k m (\vals _ m1 -> callKey r.sym vals k m1)

        RawCallExtern r ->
            evalArgsThenW r.args env k m (\vals _ m1 -> callKey r.sym vals k m1)

        RawCallAgg r ->
            evalArgsThenW (r.fn :: r.args) env k m
                (\vals _ m1 ->
                    case vals of
                        [] ->
                            Fail "interpreter: RawCallAgg with no callee"

                        fnWord :: rest ->
                            callSymAddr fnWord rest k m1
                )

        RawTailCall r ->
            evalArgsThenW r.args env k m
                (\vals _ m1 ->
                    case r.target of
                        TailKey key ->
                            callKey key vals k m1

                        TailSym sym ->
                            callSymAddr (symAddr sym) vals k m1
                )


symAddr : String -> Int
symAddr s =
    if s == "rt_call2r" then
        bridge2rAddr

    else if ByteString.startsWith "rt_call" s then
        let
            n =
                ByteString.dropLeft 7 s |> strToInt |> Maybe.withDefault 0
        in
        -(2000 + n)

    else
        -(3000 + ByteString.length s)


bridge2rAddr : Int
bridge2rAddr =
    -2000


callSymAddr : Int -> List Int -> Kont -> Mach -> State
callSymAddr addr args k m =
    if addr == bridge2rAddr then
        case args of
            [ codeId, caps, napp, argsPtr, nargs ] ->
                let
                    n =
                        nargs

                    words =
                        List.map (\i -> loadW (argsPtr + 8 * i) m) (List.range 0 (n - 1))

                    ncaps =
                        if caps == 0 then
                            napp

                        else
                            loadW (caps - 8) m
                in
                applyRanges codeId caps napp ncaps words k m

            _ ->
                Fail "interpreter: rt_call2r with the wrong arity"

    else if addr < -2000 then
        let
            n =
                -addr - 2000
        in
        case args of
            codeId :: params ->
                applyRanges codeId 0 0 0 params k m

            [] ->
                Fail "interpreter: rt_callN with no callee"

    else
        Fail ("interpreter: call through the unmodelled code address " ++ ByteString.fromInt addr)


{-| THE RAW DIVIDE MIRROR (B10).  `RawBin RDiv` is `runtime.mid`'s `Rt./`
body: `mknum(payload(n, 0) / payload(d, 0))` where `n / d` is QBE's i64 `div`.
This lane mirrored it with Elm's `//`, which is `(a / b) | 0` — a 32-bit
quotient — so `1414213562373 // 10` answered 116932198 and the Prelude's
decimal loops (`intDigits`, `jsFloatText`) corrupted every number with more
than ~10 digits.

WHY NOT `truncate (toFloat a / toFloat b)`: this module is ALSO a selfhost
manifest source, and on that lane `truncate` lowers to `Rt.truncate`, whose
`ftoi32` is 32 bits — exactness would just change lanes.  `divMag` builds the
quotient with the double's own INTEGER arithmetic (subtract the divisor's
powers of two, largest first), which is identical on both lanes: `+ - *`,
`<`, `modBy`, and only i32-range quotients.

EXACT RANGE: `|a| < 2^52`, `|b| < 2^52`.  Outside it the old expression stands:
a fixnum VALUE is exact only to 2^50 anyway (`mknum` packs `n * 8` as a double),
so those operands are already approximations with no right bits to preserve.
Division by zero never reaches here — `Rt./` refuses a zero divisor (and
INT64_MIN / -1) BY NAME before the raw op; 0 is the old answer, kept explicit
so no loop is entered with a zero divisor.
-}
divWord : Int -> Int -> Int
divWord a b =
    if b == 0 || a == 0 then
        0

    else if a >= exactDivBound || a <= 0 - exactDivBound || b >= exactDivBound || b <= 0 - exactDivBound then
        a // b

    else
        let
            q =
                divMag (absInt a) (absInt b)
        in
        if (a < 0) == (b < 0) then
            q

        else
            0 - q


absInt : Int -> Int
absInt x =
    if x < 0 then
        0 - x

    else
        x


{-| `na / nb`, truncating, for `0 <= na <= 2^52` and `0 < nb <= 2^52`: binary
long division by the divisor's POWERS OF TWO, taken from the largest multiple
(`nb * 2^k <= na`, so every multiple is an exact double) down to `nb` itself.
`q * 2 + bit` stays under 2^53, so the quotient accumulates exactly.
-}
divMag : Int -> Int -> Int
divMag na nb =
    divBits na 0 (multList na [ nb ])


multList : Int -> List Int -> List Int
multList na acc =
    case acc of
        top :: _ ->
            -- `top * 2` is exact (`top <= na <= 2^52`), and the guard is what
            -- stops the list at the largest multiple that can be subtracted.
            if top * 2 <= na then
                multList na (top * 2 :: acc)

            else
                acc

        [] ->
            []


divBits : Int -> Int -> List Int -> Int
divBits r q mults =
    case mults of
        m :: rest ->
            if r >= m then
                divBits (r - m) (q * 2 + 1) rest

            else
                divBits r (q * 2) rest

        [] ->
            q


binOp : RawBinOp -> Int -> Int -> Int
binOp op a b =
    case op of
        RAdd ->
            a + b

        RSub ->
            a - b

        RMul ->
            a * b

        RDiv ->
            divWord a b

        RBitAnd ->
            signExtend32 (Bitwise.and (toInt32 a) (toInt32 b))

        RBitOr ->
            signExtend32 (Bitwise.or (toInt32 a) (toInt32 b))

        RBitXor ->
            signExtend32 (Bitwise.xor (toInt32 a) (toInt32 b))

        RShl ->
            shiftLeftWord a b

        RShAr ->
            shiftRightArithWord a b

        RShR ->
            shiftRightZeroWord a b


{-| THE THREE SHIFTS ARE WORD OPS AT 64 BITS (W8/w634's lift; `Mid.Ir`'s
`RawBin` note is the contract).  Both emitters move the WHOLE 64-bit word —
QBE at its `l` class, wasm as `i64.shl`/`i64.shr_s`/`i64.shr_u` — and take the
count from the HARDWARE, i.e. modulo 64.  This was the family's THIRD
implementation and shifted at 32: `toInt32` on the operand and `modBy 32` on
the count, so the `--interpret` lane answered 0 for `2^34 >> 3 >> 16` (32768
natively), 0 for `2^32 >>> 32` (1), and 0 for `-(2^34) >> 3` (-2147483648).

EXACTNESS, which is why this is halves rather than a shift: an Elm `Int` IS a
JS double (the memory header above), so a 64-bit word is exact only below
2^53.  Each half is under 2^32 and therefore exact, every intermediate here is
an exact double (`modBy`, `*` of two values under 2^21 and 2^31, `//` whose
quotient stays under 2^31), and the halves are joined at the end — so the
answer is EXACT whenever the result fits 2^53 and an approximation beyond it,
the same standing limit as `RAdd`/`RMul` and `divWord`.  Nothing here uses a
`Bitwise` shift: after the lift those are 64-bit on the selfhost lane and
32-bit on the node one (`Rt.bitwise-shift-*`), so a shift in this module's own
helpers would make the two lanes disagree.

`RBitAnd`/`RBitOr`/`RBitXor` stay at i32 above: that is what the emitters do
for them (`w` class, then sign-extend), and the count masking of a `w` shift is
the CALLER's contract in that class, not this IR's.
-}
shiftLeftWord : Int -> Int -> Int
shiftLeftWord v count =
    let
        k =
            modBy 64 count

        lo =
            lowHalf v

        hi =
            highHalf v
    in
    if k == 0 then
        v

    else if k < 32 then
        -- `carry` is the top k bits of `lo`, which the left shift moves into
        -- the high half; the low half keeps the rest, so the two parts land in
        -- disjoint bit fields and `+` IS the or.
        joinHalves
            (modBy limbBase (hi * pow2 k + lo // pow2 (32 - k)))
            (modBy (pow2 (32 - k)) lo * pow2 k)

    else
        joinHalves (modBy (pow2 (64 - k)) lo * pow2 (k - 32)) 0


shiftRightZeroWord : Int -> Int -> Int
shiftRightZeroWord v count =
    let
        k =
            modBy 64 count

        lo =
            lowHalf v

        hi =
            modBy limbBase (highHalf v)
    in
    if k == 0 then
        v

    else if k < 32 then
        joinHalves (hi // pow2 k)
            (lo // pow2 k + modBy limbBase (highHalf v * pow2 (32 - k)))

    else if k == 32 then
        joinHalves 0 hi

    else
        joinHalves 0 (hi // pow2 (k - 32))


{-| The ARITHMETIC shift, from the zero-fill one through the two's-complement
identity `v >> k == ~(~v >>> k)`: `-1 - v` is `~v`, which is never negative, so
every shift below happens on a non-negative operand and stays exactly
representable.
-}
shiftRightArithWord : Int -> Int -> Int
shiftRightArithWord v count =
    if v < 0 then
        0 - shiftRightZeroWord (0 - v - 1) count - 1

    else
        shiftRightZeroWord v count


lowHalf : Int -> Int
lowHalf v =
    -- Two's-complement low half, `0 <= lo < 2^32` for EITHER sign of `v`
    -- (`modBy` is floored, which is what makes the negative case's bit pattern
    -- right instead of zero).
    modBy limbBase v


highHalf : Int -> Int
highHalf v =
    -- `v - lowHalf v` is a multiple of 2^32 and the quotient of a word this
    -- lane can hold is under 2^21, so `//`'s 32-bit truncation on the node
    -- lane cannot bite (the case `floorDiv256` documents).
    (v - lowHalf v) // limbBase


joinHalves : Int -> Int -> Int
joinHalves hi lo =
    signExtend32 hi * limbBase + lo


pow2 : Int -> Int
pow2 k =
    if k <= 0 then
        1

    else
        2 * pow2 (k - 1)


toInt32 : Int -> Int
toInt32 n =
    let
        lo =
            modBy limbBase n
    in
    if lo >= signBit32 then
        lo - limbBase

    else
        lo


unOp : RawUnOp -> Int -> Int
unOp op v =
    case op of
        RBitNot ->
            signExtend32 (Bitwise.xor -1 (toInt32 v))

        RSext ->
            signExtend32 v

        RUext ->
            modBy limbBase v

        RFToI32 ->
            -- NOT REACHED: `evalUnsafe`'s RawUn arm answers RFToI32 itself,
            -- because the raw float word is a HANDLE into `Mach.floats` and
            -- this pure function has no machine to read it from.
            0

        RFToI64 ->
            -- NOT REACHED, for the same reason as RFToI32: the float word is a
            -- handle this pure function cannot read.  `evalUnsafe` answers it.
            0


cmpOp : RawCmpOp -> Int -> Int -> Int
cmpOp op a b =
    let
        r =
            case op of
                RCeq ->
                    a == b

                RCne ->
                    a /= b

                RClts ->
                    a < b

                RCles ->
                    a <= b

                RCgts ->
                    a > b

                RCges ->
                    a >= b
    in
    if r then
        1

    else
        0


fltBin : RawFltBinOp -> Float -> Float -> Float
fltBin op a b =
    case op of
        RFAdd ->
            a + b

        RFSub ->
            a - b

        RFMul ->
            a * b

        RFDiv ->
            a / b


fltCmp : RawFltCmpOp -> Float -> Float -> Int
fltCmp op a b =
    let
        r =
            case op of
                RFLt ->
                    a < b

                RFLe ->
                    a <= b

                RFGt ->
                    a > b

                RFGe ->
                    a >= b

                RFEq ->
                    a == b

                RFNe ->
                    a /= b
    in
    if r then
        1

    else
        0


memLoad : MemWidth -> Bool -> Int -> Mach -> Int
memLoad width signed addr m =
    let
        nbytes =
            case width of
                MemB ->
                    1

                MemH ->
                    2

                MemW ->
                    4

        raw =
            List.foldl (\i acc -> acc + byteAt (addr + i) m * (256 ^ i)) 0 (List.range 0 (nbytes - 1))

        bits =
            nbytes * 8
    in
    if signed && raw >= 2 ^ (bits - 1) then
        raw - 2 ^ bits

    else
        raw


memStore : MemWidth -> Int -> Int -> Mach -> Mach
memStore width addr v m =
    let
        nbytes =
            case width of
                MemB ->
                    1

                MemH ->
                    2

                MemW ->
                    4
    in
    List.foldl
        (\i acc -> storeByte (addr + i) (modBy 256 (v // (256 ^ i))) acc)
        m
        (List.range 0 (nbytes - 1))



-- ============================ HOST ============================


hostCall : String -> List Int -> Kont -> Mach -> State
hostCall sym args k m =
    hostCall1 sym args k (trace ("host " ++ sym ++ " " ++ showWords args) m)


hostCall1 : String -> List Int -> Kont -> Mach -> State
hostCall1 sym args k m =
    case sym of
        "malloc" ->
            case args of
                [ n ] ->
                    let
                        ( addr, m1 ) =
                            bump (max 8 n) m
                    in
                    Ret addr k m1

                _ ->
                    Fail "interpreter: malloc arity"

        "free" ->
            Ret mknil k m

        "memset" ->
            case args of
                [ ptr, c, n ] ->
                    let
                        m1 =
                            List.foldl (\i acc -> storeByte (ptr + i) c acc) m (List.range 0 (n - 1))
                    in
                    Ret ptr k m1

                _ ->
                    Fail "interpreter: memset arity"

        -- THE BULK SEATS (bulkmem).  runtime.mid's copy/compare seats now call
        -- these five instead of hand-rolling the loop, and this lane runs those
        -- bodies as code, so the host must answer them.  Every one is a byte
        -- walk over the SAME `Mach.mem` the interpreted code addresses; the
        -- copy reads its source from the ORIGINAL machine, so an overlapping
        -- range moves as memmove would (the native side calls memcpy, and no
        -- call site overlaps).
        "memcpy" ->
            case args of
                [ d, s, n ] ->
                    Ret d k (copyBytesAt d s n m)

                _ ->
                    Fail "interpreter: memcpy arity"

        "memcmp" ->
            case args of
                [ a, b, n ] ->
                    Ret (compareBytesAt a b n 0 m) k m

                _ ->
                    Fail "interpreter: memcmp arity"

        "strcmp" ->
            case args of
                [ a, b ] ->
                    Ret (compareCStrAt a b m) k m

                _ ->
                    Fail "interpreter: strcmp arity"

        "strcpy" ->
            case args of
                [ d, s ] ->
                    Ret d k (copyCStrAt d s 0 m)

                _ ->
                    Fail "interpreter: strcpy arity"

        "strlen" ->
            case args of
                [ p ] ->
                    Ret (cStrLenAt p 0 m) k m

                _ ->
                    Fail "interpreter: strlen arity"

        "write" ->
            case args of
                [ fd, ptr, n ] ->
                    let
                        bytes =
                            List.map (\i -> byteAt (ptr + i) m) (List.range 0 (n - 1))
                    in
                    Ret n k (sink fd bytes m)

                _ ->
                    Fail "interpreter: write arity"

        "exit" ->
            case args of
                [ code ] ->
                    Done { m | exit = Just code }

                _ ->
                    Fail "interpreter: exit arity"

        "_exit" ->
            case args of
                [ code ] ->
                    Done { m | exit = Just code }

                _ ->
                    Fail "interpreter: _exit arity"

        "getenv" ->
            Ret 0 k m

        "getrlimit" ->
            Ret 0 k m

        "setrlimit" ->
            Ret 0 k m

        "__errno_location" ->
            Ret m.errnoAddr k m

        "rt_glob_addr" ->
            Ret globalsAddr k m

        "rt_halt" ->
            Fail "interpreter: rt_halt reached (the runtime's loud trap)"

        -- ===== THE `Basics` FLOAT SEATS' LIBC =====
        -- runtime.mid's sixteen seats reach libm through exactly these
        -- externs (sqrt/log/sin/cos/tan/asin/acos/atan/atan2/floor/ceil;
        -- logBase/round/floor/ceiling/truncate/isNaN/isInfinite are Mid code
        -- over them).  Every argument and result is a RAW FLOAT WORD — a
        -- handle into `Mach.floats` — and on this lane Elm's builtins ARE
        -- libm: elm/core's Math kernel compiles to JS `Math.*`, the same libm
        -- the native binary links and the same oracle
        -- tests/elm-fixtures/floatkernel.elm's expected values came from.
        --
        -- `log` is spelled `logBase e`: the selfhost subset has no bare or
        -- dotted `log` row (Lower/Resolve.elm) and this module is compiled by
        -- that compiler too.  Math.log(Math.E) is exactly 1.0, so the
        -- division is exact on the node lane; on the selfhost lane these
        -- seats ARE the Rt defuns being interpreted (the documented
        -- recursion — see the header).
        "sqrt" ->
            floatSeat1 sqrt args k m

        "log" ->
            floatSeat1 (\x -> logBase e x) args k m

        "sin" ->
            floatSeat1 sin args k m

        "cos" ->
            floatSeat1 cos args k m

        "tan" ->
            floatSeat1 tan args k m

        "asin" ->
            floatSeat1 asin args k m

        "acos" ->
            floatSeat1 acos args k m

        "atan" ->
            floatSeat1 atan args k m

        "floor" ->
            floatSeat1 (\x -> toFloat (floor x)) args k m

        "ceil" ->
            floatSeat1 (\x -> toFloat (ceiling x)) args k m

        "atan2" ->
            case args of
                [ y, x ] ->
                    let
                        ( h, m1 ) =
                            floatWord (atan2 (floatOf y m) (floatOf x m)) m
                    in
                    Ret h k m1

                _ ->
                    Fail "interpreter: atan2 arity"

        _ ->
            Fail ("interpreter: host symbol \"" ++ sym ++ "\" is not stubbed")


floatSeat1 : (Float -> Float) -> List Int -> Kont -> Mach -> State
floatSeat1 f args k m =
    case args of
        [ x ] ->
            let
                ( h, m1 ) =
                    floatWord (f (floatOf x m)) m
            in
            Ret h k m1

        _ ->
            Fail "interpreter: float seat arity"


sink : Int -> List Int -> Mach -> Mach
sink fd bytes m =
    let
        m1 =
            trace
                ("write("
                    ++ ByteString.fromInt fd
                    ++ ",@,"
                    ++ ByteString.fromInt (List.length bytes)
                    ++ ") = "
                    ++ hexOf bytes
                )
                m
    in
    if fd == 2 then
        { m1 | err = List.reverse bytes ++ m1.err }

    else
        { m1 | out = List.reverse bytes ++ m1.out }


{-| The diagnostic channel: `INTERP_TRACE=1` (run.js `--interpret --trace`)
keeps the first frames of the run so a wrong byte can be attributed to a seat
instead of guessed at.  Bounded on purpose.
-}
trace : String -> Mach -> Mach
trace line m =
    if List.length m.trace >= 400 then
        m

    else
        { m | trace = line :: m.trace }


showWords : List Int -> String
showWords ws =
    ByteString.join "," (List.map ByteString.fromInt ws)


{-| A RAW FLOAT WORD IS A HANDLE, not a bit pattern and not a fixed-point
integer.  An Elm `Int` word is a JS double, so the 64 bits of an f64 do not fit
one — and the fixed-point `value * 10^6` this lane used to carry is not the
double at all (`sqrt 2`, `pi` and every other seat's answer have no 6-decimal
form).  `Mach.floats` holds the EXACT double behind each handle, so `fload`,
`mkflt`, `f+`, `ftoi32` and the host seats all see the value native sees, and
the runtime's own printer prints it.

The handle is also what the runtime's float PAYLOAD carries, which is the one
place the representation is observable: `Rt.fShortest`'s bit compare is
answered natively (see `callKey`), and nothing else reads a float payload as an
integer.
-}
floatWord : Float -> Mach -> ( Int, Mach )
floatWord f m =
    ( m.nextFloat
    , { m | floats = Dict.insert m.nextFloat f m.floats, nextFloat = m.nextFloat + 1 }
    )


floatOf : Int -> Mach -> Float
floatOf w m =
    Maybe.withDefault 0.0 (Dict.get w m.floats)


{-| The shortest round-trip digits of a double: `(negative, digits, exp)` with
`value = ±0.<digits> * 10^(exp + 1)`, i.e. `d1.d2… * 10^exp` — the shape
`Rt.fShortest`'s `%.{p-1}e` rendering carries, and the `p` it answers is
`String.length digits`.

`String.fromFloat` is the shortest round-trip text (JS Number::toString, the
form this tree's `Prelude.stringFromFloat` reproduces), so the digits are read
straight off it: strip the sign and the exponent form, drop the leading zeros
(they move `exp`) and the trailing zeros (they are `fEmit`'s, which pads an
all-integer expansion out to `lead`).  -0.0 is the one value the text loses —
`String(-0)` is `"0"` — so the sign is taken from the value, not the text.
-}
floatDigits : Float -> ( Bool, String, Int )
floatDigits f =
    let
        neg =
            f < 0.0 || (f == 0.0 && 1.0 / f < 0.0)

        text =
            ByteString.fromFloat
                (if neg then
                    0.0 - f

                 else
                    f
                )

        ( mantissa, expText ) =
            splitExpText text

        ( intPart, fracPart ) =
            splitPoint mantissa

        allDigits =
            intPart ++ fracPart

        stripped =
            dropLeadingZeros allDigits
    in
    if stripped == "" then
        -- zero: `exp` is 0 by definition (`fEmitByte`'s lead = 1 prints "0").
        ( neg, "0", 0 )

    else
        ( neg
        , dropTrailingZeros stripped
        , (ByteString.length intPart - 1 - (ByteString.length allDigits - ByteString.length stripped)) + exponentValue expText
        )


splitExpText : String -> ( String, String )
splitExpText s =
    splitExpAt s 0 (ByteString.toList s)


splitExpAt : String -> Int -> List Char -> ( String, String )
splitExpAt s i chars =
    case chars of
        'e' :: rest ->
            ( ByteString.slice 0 i s, ByteString.fromList rest )

        _ :: rest ->
            splitExpAt s (i + 1) rest

        [] ->
            ( s, "" )


dropLeadingZeros : String -> String
dropLeadingZeros s =
    case ByteString.toList s of
        '0' :: rest ->
            dropLeadingZeros (ByteString.fromList rest)

        _ ->
            s


dropTrailingZeros : String -> String
dropTrailingZeros s =
    if ByteString.length s > 1 && ByteString.endsWith "0" s then
        dropTrailingZeros (ByteString.dropRight 1 s)

    else
        s


exponentValue : String -> Int
exponentValue s =
    if ByteString.startsWith "-" s then
        0 - Maybe.withDefault 0 (strToInt (ByteString.dropLeft 1 s))

    else if ByteString.startsWith "+" s then
        Maybe.withDefault 0 (strToInt (ByteString.dropLeft 1 s))

    else
        Maybe.withDefault 0 (strToInt s)


{-| The `%.{p-1}e` rendering of a value whose shortest digits are `digits` —
what glibc's `strfromd` writes into `Rt.fRender`'s scratch, and what
`Rt.fExpAt`/`fExpGo`/`fDigit` read back out of it (the 'e' is SCANNED for, the
exponent is parsed after it, and the digits sit at 0 and `k+1`).  The exponent's
width does not matter to any of them, which is why `String.fromInt`'s one-digit
form is enough.
-}
floatRender : Bool -> String -> Int -> String
floatRender neg digits exp =
    let
        first =
            ByteString.slice 0 1 digits

        rest =
            ByteString.dropLeft 1 digits

        mantissa =
            if rest == "" then
                first

            else
                first ++ "." ++ rest

        expDigits =
            ByteString.fromInt
                (if exp < 0 then
                    0 - exp

                 else
                    exp
                )
    in
    (if neg then
        "-"

     else
        ""
    )
        ++ mantissa
        ++ "e"
        ++ (if exp < 0 then
                "-"

            else
                "+"
           )
        ++ expDigits


writeCStrAt : Int -> String -> Mach -> Mach
writeCStrAt addr s m =
    writeChars addr (ByteString.toList s) m


writeChars : Int -> List Char -> Mach -> Mach
writeChars addr chars m =
    case chars of
        [] ->
            storeByte addr 0 m

        c :: rest ->
            writeChars (addr + 1) rest (storeByte addr (Char.toCode c) m)


globalsAddr : Int
globalsAddr =
    4096


initialWords : Int
initialWords =
    1048576



-- ============================ ENTRY ============================


run : MidRt.Runtime -> Options -> String
run rt opts =
    case buildProgram rt opts of
        Err msg ->
            encodeErr msg

        Ok defuns ->
            case Dict.get opts.entry defuns of
                Nothing ->
                    encodeErr
                        ("the --interpret lane: \"" ++ opts.entry ++ "\" is not a defun of this program")

                Just entryDefun ->
                    case entryLambda entryDefun of
                        Nothing ->
                            encodeErr ("the --interpret lane: \"" ++ opts.entry ++ "\" is not a Lam")

                        Just lam ->
                            if List.length lam.params /= List.length opts.args then
                                encodeErr
                                    ("the --interpret lane: \""
                                        ++ opts.entry
                                        ++ "\" takes "
                                        ++ ByteString.fromInt (List.length lam.params)
                                        ++ " args, got "
                                        ++ ByteString.fromInt (List.length opts.args)
                                    )

                            else
                                runProgram rt defuns opts


entryLambda : Defun -> Maybe Lambda
entryLambda d =
    case d.value of
        Lam lam ->
            Just lam

        NoTail e ->
            entryLambda { key = d.key, value = e }

        _ ->
            Nothing


runProgram : MidRt.Runtime -> Dict String Defun -> Options -> String
runProgram rt defuns opts =
    let
        keys =
            Dict.keys defuns

        defunCodes =
            Dict.fromList (List.indexedMap (\i k -> ( k, i )) keys)

        lamBodies =
            Dict.fromList
                (List.filterMap
                    (\k ->
                        case Dict.get k defuns |> Maybe.andThen entryLambda of
                            Just lam ->
                                Just ( Maybe.withDefault -1 (Dict.get k defunCodes), lam )

                            Nothing ->
                                Nothing
                    )
                    keys
                )

        m0 =
            { defuns = defuns
            , defunCodes = defunCodes
            , lamBodies = lamBodies
            , nextCode = List.length keys
            , descs = Dict.empty
            , globalClosures = Dict.empty
            , mem = Array.repeat initialWords 0
            , floats = Dict.empty
            , nextFloat = 1
            , cursor = globalsAddr + 128
            , out = []
            , err = []
            , cstrs = Dict.empty
            , symbolVals = Dict.empty
            , errnoAddr = 0
            , lamTable = []
            , abi = rt.abi
            , entryKey = opts.entry
            , entryArgs = List.map toArgValue opts.args
            , trace = []
            , exit = Nothing
            }

        -- the globals block: word 0 nonzero (a fake region, so nothing ever
        -- calls Rt.gcInit) and the rest zeroed.
        m1 =
            storeW globalsAddr 1 m0

        -- THE BOOT: `Rt.boot` runs AS CODE (the values table + the three
        -- streams; it needs only malloc/memset/rawstr/kindHdr), and its return
        -- lands in FBoot, which calls the entry and hands the result to
        -- `Rt.printValue`.  `Rt.main` is deliberately NOT run — see the header.
        bootThen vals k m2 =
            callKey "Rt.boot" vals k m2

        start =
            if Dict.member "Rt.boot" defuns then
                evalArgsThen [ Lit (LNumber 0) ] Dict.empty (KF FBoot KNil) m1 bootThen

            else
                callKey opts.entry (List.map toArgValue opts.args) (KF FPrint KNil) m1
    in
    case drive start of
        Done m ->
            "ok "
                ++ ByteString.fromInt (Maybe.withDefault 0 m.exit)
                ++ " "
                ++ hexOf (List.reverse m.out)
                ++ "|"
                ++ hexOf (List.reverse m.err)
                ++ (if opts.mode == "trace" then
                        "\n# cursor="
                            ++ ByteString.fromInt m.cursor
                            ++ " bytes="
                            ++ ByteString.fromInt (Array.length m.mem)
                            ++ "\n# trace:\n"
                            ++ ByteString.join "\n" (List.reverse m.trace)

                    else
                        ""
                   )

        Fail msg ->
            encodeErr msg

        _ ->
            encodeErr "interpreter: internal (the driver stopped in a non-final state)"


toArgValue : String -> Int
toArgValue s =
    case strToInt s of
        Just n ->
            n * 8

        Nothing ->
            mknil


encodeErr : String -> String
encodeErr msg =
    "err " ++ msg


hexOf : List Int -> String
hexOf bytes =
    ByteString.join "" (List.map hex2 bytes)


hex2 : Int -> String
hex2 b =
    let
        digits =
            "0123456789abcdef"

        hi =
            modBy 16 (b // 16)

        lo =
            modBy 16 b
    in
    ByteString.slice hi (hi + 1) digits ++ ByteString.slice lo (lo + 1) digits


-- ---- SUBSET SPELLINGS (this module is a selfhost manifest source) ----------
-- `Mid.Interp` rides in osier-compiler/selfhost/manifest.json, so the SELFHOST
-- compiler compiles this file and it may only use names that compiler resolves:
-- Lower/Resolve.elm's tables plus the corpus modules.  FOUR elm/core members
-- this module once used have no row there — `String.toInt`, `String.repeat`,
-- `String.split`, `List.sort` (and `<<`, and the `.field` accessor function) —
-- so each is spelled here.  The replacements are EXACT for the inputs that
-- reach them, which is why the node lane's output does not move: `strToInt` is
-- elm/core's parse (an optional '-', then one or more ASCII digits and nothing
-- else), the other three are dump-only formatting.
strToInt : String -> Maybe Int
strToInt s =
    case ByteString.toList s of
        '-' :: rest ->
            Maybe.map (\n -> 0 - n) (digitsValue rest)

        chars ->
            digitsValue chars


digitsValue : List Char -> Maybe Int
digitsValue chars =
    case chars of
        [] ->
            Nothing

        _ ->
            digitsGo chars 0


digitsGo : List Char -> Int -> Maybe Int
digitsGo chars acc =
    case chars of
        [] ->
            Just acc

        c :: rest ->
            let
                d =
                    Char.toCode c - 48
            in
            if 0 <= d && d <= 9 then
                digitsGo rest (acc * 10 + d)

            else
                Nothing


-- `String.split "." s |> List.head` — the text before the FIRST dot (the whole
-- string when there is none).
moduleOf : String -> String
moduleOf s =
    ByteString.fromList (moduleChars (ByteString.toList s))


moduleChars : List Char -> List Char
moduleChars chars =
    case chars of
        '.' :: _ ->
            []

        c :: rest ->
            c :: moduleChars rest

        [] ->
            []


-- `floatDigits`' split of a decimal text at the '.': the integer run and the
-- fraction run.  (`roundF`, the fixed-point lane's decimal round, used to be
-- here; a raw float word is a handle now, so nothing needs a Float -> Int
-- conversion outside `ftoi32`.)
splitPoint : String -> ( String, String )
splitPoint s =
    splitPointAt s 0 (ByteString.toList s)


splitPointAt : String -> Int -> List Char -> ( String, String )
splitPointAt s i chars =
    case chars of
        '.' :: rest ->
            ( ByteString.slice 0 i s, ByteString.fromList rest )

        _ :: rest ->
            splitPointAt s (i + 1) rest

        [] ->
            ( s, "" )


sortStrings : List String -> List String
sortStrings xs =
    List.foldl insertString [] xs


insertString : String -> List String -> List String
insertString x ys =
    case ys of
        [] ->
            [ x ]

        y :: rest ->
            -- `compare`, never `<`: the subset lowers `<`/`>` to the VM's
            -- numeric prims (core-libs/Dict.elm's header says the same), so a
            -- structural String order has to go through Prelude.compare.
            case compare x y of
                LT ->
                    x :: ys

                _ ->
                    y :: insertString x rest



-- ============================ DUMP (diagnostic) ============================


dump : MidRt.Runtime -> Options -> String
dump rt opts =
    case buildProgram rt opts of
        Err msg ->
            "err " ++ msg

        Ok defuns ->
            let
                keys =
                    Dict.keys defuns

                prefix =
                    moduleOf opts.entry

                shown =
                    List.filter (\k -> ByteString.startsWith (prefix ++ ".") k) keys
            in
            ByteString.join "\n"
                (List.map
                    (\k ->
                        case Dict.get k defuns of
                            Just d ->
                                k
                                    ++ " arity="
                                    ++ ByteString.fromInt (Maybe.withDefault 0 (Maybe.map (\l -> List.length l.params) (entryLambda d)))
                                    ++ " nodes="
                                    ++ ByteString.fromInt (countNodes d.value)
                                    ++ "\n    "
                                    ++ showExp 0 d.value

                            Nothing ->
                                k
                    )
                    shown
                )
                ++ "\n# defuns: "
                ++ ByteString.fromInt (List.length keys)
                ++ "\n# Rt defuns: "
                ++ ByteString.fromInt (List.length (List.filter (\k -> ByteString.startsWith "Rt." k) keys))
                ++ " (boot="
                ++ (if List.member "Rt.boot" keys then
                        "yes"

                    else
                        "NO"
                   )
                ++ " printValue="
                ++ (if List.member "Rt.printValue" keys then
                        "yes"

                    else
                        "NO"
                   )
                ++ ")"
                ++ "\n# histogram (the shown defuns): "
                ++ showHistogram (List.filterMap (\k -> Dict.get k defuns |> Maybe.map .value) shown)


showExp : Int -> Exp -> String
showExp depth e =
    let
        ind =
            ByteString.join "" (List.repeat depth "  ")

        sub x =
            "\n" ++ showExp (depth + 1) x
    in
    case e of
        Lit l ->
            "Lit " ++ showLit l

        Var id ->
            "Var " ++ ByteString.fromInt id

        GRef r ->
            "GRef " ++ r.key ++ (if r.force then "!" else "")

        StreamRef r ->
            "StreamRef " ++ r.varName

        Lam l ->
            "Lam [" ++ ByteString.join "," (List.map (\b -> ByteString.fromInt b.id) l.params) ++ "]" ++ sub l.body

        NoTail x ->
            "NoTail" ++ sub x

        App a ->
            "App" ++ sub a.fn ++ "  args:" ++ ByteString.join "" (List.map sub a.args)

        PrimApp p ->
            "PrimApp " ++ p.prim ++ ByteString.join "" (List.map sub p.args)

        Let b ->
            "Let binders="
                ++ ByteString.fromInt (List.length b.binders)
                ++ ByteString.join ""
                    (List.map
                        (\lb ->
                            case lb of
                                LetBind x ->
                                    " [" ++ ByteString.fromInt x.binder.id ++ "]" ++ sub x.value

                                LetDestruct d ->
                                    " destruct[" ++ ByteString.fromInt d.scrutId.id ++ "]" ++ sub d.value
                        )
                        b.binders
                    )
                ++ " body:" ++ sub b.body

        Case c ->
            "Case scrut" ++ sub c.scrutinee ++ " alts=" ++ ByteString.fromInt (List.length c.alts) ++ ByteString.join "" (List.map (\a -> "  alt[" ++ ByteString.fromInt (List.length a.matches) ++ "]" ++ sub a.body) c.alts)

        Con c ->
            "Con " ++ c.tag ++ ByteString.join "" (List.map sub c.args)

        Tup es ->
            "Tup" ++ ByteString.join "" (List.map sub es)

        RecordLit fs ->
            "RecordLit" ++ ByteString.join "" (List.map (\( n, v ) -> " " ++ n ++ sub v) fs)

        RecordGet x f ->
            "RecordGet ." ++ f ++ sub x

        RecordUpdate u ->
            "RecordUpdate" ++ sub u.base

        ListLit es ->
            "ListLit" ++ ByteString.join "" (List.map sub es)

        If i ->
            "If" ++ sub i.cond ++ sub i.thenBranch ++ sub i.elseBranch

        ShortAnd a ->
            "ShortAnd" ++ sub a.left ++ sub a.right

        ShortOr a ->
            "ShortOr" ++ sub a.left ++ sub a.right

        NotEqual a ->
            "NotEqual" ++ sub a.left ++ sub a.right

        Loop l ->
            "Loop" ++ sub l.cond ++ sub l.body

        Break ->
            "Break"

        Continue ->
            "Continue"

        Unsafe u ->
            "Unsafe:" ++ unsafeName u ++ ByteString.join "" (List.map sub (unsafeChildren u))


showLit : Lit -> String
showLit l =
    case l of
        LNumber n ->
            ByteString.fromInt n

        LNumberBig s ->
            s

        -- THE CONSTRUCTOR IS NAMED AND BRACKETED, not just its value: Gap-E
        -- E2's typed-literal flip is exactly the choice between `LNumber` and
        -- `LFloat` for the SAME integer token, and `String.fromFloat 2` renders
        -- "2" — so a value-only rendering makes this dump unable to report the
        -- rule it is the only float-free view of (this lane prints no float:
        -- `strfromd` is not stubbed), and even a value rendering would collide
        -- with a GENUINE `2.0` literal under the hatch.  Bracketed, every arm is
        -- distinguishable by inspection and by an exact line match.
        LFloat f ->
            "LFloat(" ++ ByteString.fromFloat f ++ ")"

        LString s ->
            "\"" ++ s ++ "\""

        LSymbol s ->
            "'" ++ s

        LBoolean b ->
            if b then
                "true"

            else
                "false"


countNodes : Exp -> Int
countNodes e =
    List.length (flattenExp e)


flattenExp : Exp -> List Exp
flattenExp e =
    e :: List.concatMap flattenExp (children e)


children : Exp -> List Exp
children e =
    case e of
        Lit _ ->
            []

        Var _ ->
            []

        GRef _ ->
            []

        StreamRef _ ->
            []

        Lam l ->
            [ l.body ]

        NoTail x ->
            [ x ]

        App a ->
            a.fn :: a.args

        PrimApp p ->
            p.args

        Let b ->
            List.concatMap letChildren b.binders ++ [ b.body ]

        Case c ->
            c.scrutinee :: List.concatMap altChildren c.alts

        Con c ->
            c.args

        Tup es ->
            es

        RecordLit fs ->
            List.map Tuple.second fs

        RecordGet x _ ->
            [ x ]

        RecordUpdate u ->
            u.base :: List.map Tuple.second u.updates

        ListLit es ->
            es

        If i ->
            [ i.cond, i.thenBranch, i.elseBranch ]

        ShortAnd s ->
            [ s.left, s.right ]

        ShortOr s ->
            [ s.left, s.right ]

        NotEqual n ->
            [ n.left, n.right ]

        Loop l ->
            [ l.cond, l.body ]

        Break ->
            []

        Continue ->
            []

        Unsafe u ->
            unsafeChildren u


letChildren : LetBinder -> List Exp
letChildren b =
    case b of
        LetBind x ->
            [ x.value ]

        LetDestruct d ->
            [ d.value ]


altChildren : Alt -> List Exp
altChildren a =
    [ a.body ]


unsafeChildren : UnsafeNode -> List Exp
unsafeChildren u =
    case u of
        RawCall r ->
            r.args

        RawCallRaw r ->
            r.args

        RawCallExtern r ->
            r.args

        RawCallAgg r ->
            r.fn :: r.args

        RawTailCall r ->
            r.args

        RawTagOf x ->
            [ x ]

        RawPayload r ->
            [ r.value ]

        RawPayload32 r ->
            [ r.value ]

        RawMkValue r ->
            r.words

        RawMkNumAssert r ->
            [ r.word ]

        RawAllocVector x ->
            [ x ]

        RawVecLoad r ->
            [ r.vec, r.index ]

        RawVecAddr r ->
            [ r.vec, r.index ]

        RawVecStore r ->
            [ r.vec, r.index, r.value ]

        RawVecBody r ->
            [ r.value ]

        RawVecLen r ->
            [ r.value ]

        RawStrByte r ->
            [ r.str, r.index ]

        WithRoots w ->
            [ w.body ]

        RawTagIs r ->
            [ r.value ]

        RawBin r ->
            [ r.a, r.b ]

        RawUn r ->
            [ r.v ]

        RawCmp r ->
            [ r.a, r.b ]

        RawFltBin r ->
            [ r.a, r.b ]

        RawFltCmp r ->
            [ r.a, r.b ]

        RawIToF x ->
            [ x ]

        RawLoadFlt x ->
            [ x ]

        RawAllocRaw x ->
            [ x ]

        RawByteLoad r ->
            [ r.ptr, r.index ]

        RawByteStore r ->
            [ r.ptr, r.index, r.value ]

        RawWordLoad r ->
            [ r.ptr, r.index ]

        RawWordStore r ->
            [ r.ptr, r.index, r.value ]

        RawMemLoad r ->
            [ r.ptr ]

        RawMemStore r ->
            [ r.ptr, r.value ]

        RawAllocN _ ->
            []

        RawCStr _ ->
            []

        RawSym _ ->
            []

        RawDataAddr _ ->
            []


nodeName : Exp -> String
nodeName e =
    case e of
        Lit _ ->
            "Lit"

        Var _ ->
            "Var"

        GRef _ ->
            "GRef"

        StreamRef _ ->
            "StreamRef"

        Lam _ ->
            "Lam"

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

        Unsafe u ->
            "Unsafe:" ++ unsafeName u


unsafeName : UnsafeNode -> String
unsafeName u =
    case u of
        RawCall _ ->
            "RawCall"

        RawCallRaw _ ->
            "RawCallRaw"

        RawCallExtern _ ->
            "RawCallExtern"

        RawCallAgg _ ->
            "RawCallAgg"

        RawTailCall _ ->
            "RawTailCall"

        RawTagOf _ ->
            "RawTagOf"

        RawPayload _ ->
            "RawPayload"

        RawPayload32 _ ->
            "RawPayload32"

        RawMkValue _ ->
            "RawMkValue"

        RawMkNumAssert _ ->
            "RawMkNumAssert"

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

        RawAllocN _ ->
            "RawAllocN"

        RawCStr _ ->
            "RawCStr"

        RawSym _ ->
            "RawSym"

        RawDataAddr _ ->
            "RawDataAddr"


showHistogram : List Exp -> String
showHistogram exprs =
    let
        counts =
            List.foldl (\e acc -> Dict.update (nodeName e) (\m -> Just (Maybe.withDefault 0 m + 1)) acc) Dict.empty (List.concatMap flattenExp exprs)
    in
    ByteString.join ", "
        (sortStrings (List.map (\( k, v ) -> k ++ "=" ++ ByteString.fromInt v) (Dict.toList counts)))
