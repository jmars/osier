module Mid.JsModule exposing (compileEntry)

-- Mid.JsModule — the JS-backend driver: sources -> `Mid.Ir` -> JavaScript text
-- for ONE entry key (JS backend U1 spike; handoff-jsbackend).
--
-- It reuses the SAME front end the other two consumers do — `Mid.Module`'s
-- orchestration (parse, collect with the loud import checks, `Type.Check`,
-- merged globals), `Mid.FromAst` via `Mid.Module.compileUnitJoin`, the
-- unsafe-node audit, and the Mid-written runtime spliced by `Mid.Rt`'s
-- `programPair` — and replaces only the last step:
--
--     reachability from the entry key  ->  Mid.Js.Emit  ->  JavaScript text
--
-- This is `Mid.Interp`'s program construction with `Mid.QbeModule`'s output
-- contract: a `Dict String Defun` over the group's units PLUS the runtime, an
-- `Unsafe`-outside-`Rt.*` refusal (`Mid.Audit`), and the same taint check, so
-- the JS lane lowers the SAME program the interpreter runs and the QBE backend
-- emits.  OUTPUT CONTRACT: `Ok jsText` on success, `Err msg` on any failure —
-- an unsupported construct inside a REACHED defun is a LOUD compile error
-- (`Mid.Js.Emit`'s header lists them), never a silently-miscompiled module.
--
-- WHAT IS DELIBERATELY NOT HERE (recorded rather than faked):
--   * USER `.mid` MODULES: refused loudly.  The QBE lane's `.mid` seats
--     (`Mid.QbeModule.loadUserMids`/`userCollisions`, the extern table, the
--     RawCall/user-call edges) are a second surface the JS emitter cannot
--     lower yet, so a group that carries one fails by name instead of
--     quietly compiling without it.
--   * THE QBE OPTIMISATION PASSES (flatten/specialise/peephole): not run.
--     They are QBE-cost-model passes; the JS backend's claim is
--     CORRECTNESS over the raw tree, and `Mid.Ir` is type-ERASED, so skipping
--     them cannot change a program's meaning (only its speed) — the same
--     reason the ZINC tier's passes were not run for the native path.
--   * `Rt.main` / THE DRIVER'S META TABLE / `rt_callN` DISPATCHERS: the JS
--     driver calls the entry directly (see `Mid.Js.Emit.entryDriver`).
--     MEASURED in U2, not assumed: `Rt.main` is a word-ABI driver whose first
--     acts are `rawsym("qbe_meta")` (a static table `Mid.Qbe.Lower` GENERATES,
--     Lower.elm:19359) and `aggcall val rawsym("rt_callN")(...)` (dispatchers
--     Lower SYNTHESISES, Lower.elm:1040/3754), and every `Rt.*` value defun is
--     written against the 40-byte `:val` raw heap (the whole `UnsafeNode`
--     set).  Emitting that lane is a unit of its own; `Mid.Js.Emit`'s header
--     states the boundary and what this backend substitutes for the printer.
--     The interpreter made the same cut: "THE BOOT: `Rt.main` is NOT executed"
--     (Interp.elm's header).
--   * TAIL CALLS: not ported (plan §4, U3).
--   * The plan's F1 gap: Ints are JS doubles here, so the runtime's i64 wrap
--     diverges, an out-of-range Int literal is refused at emit time, and a
--     Float's integral rendering loses its `.0`.

import Dict exposing (Dict)
import Elm.Syntax.File as File
import Elm.Syntax.Range exposing (Range)
import Frontend.Lift as Lift
import Mid.Audit as Audit
import Mid.Ir exposing (Defun, Exp(..), LetBinder(..))
import Mid.Js.Emit as JsEmit
import Mid.Module as MidModule
import Mid.Qbe.Types as QbeTypes
import Mid.Rt as MidRt
import Mid.TaintCheck as TaintCheck
import Set exposing (Set)
import Type.Check as Check
import Type.Env as Env exposing (Env)
import Type.Infer as Infer
import Type.Representation exposing (Type)


{-| Compile ONE group to JavaScript text.

`typeCtlLit` is the front end's literal-flip switch (`QBE_NOTYPECTLIT=1`
turns it off), threaded here so the JS lane lowers exactly the tree the QBE
lane does for the same flags.
-}
compileEntry : MidRt.Runtime -> List String -> List String -> List String -> String -> Bool -> Result String String
compileEntry rt corpusSources groupSources groupMids entryKey typeCtlLit =
    if not (List.isEmpty groupMids) then
        Err "js backend: user .mid modules are not supported yet (U1 scope: plain Elm sources)"

    else
        MidModule.parseAll corpusSources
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
                                                                    groupDefuns rt
                                                                        builtins.env
                                                                        builtins.nodeTypes
                                                                        corpusUnits
                                                                        corpusGlobals
                                                                        entryKey
                                                                        typeCtlLit
                                                                        groupSources
                                                                )
                                                    )
                                        )
                            )
                )


{-| The group half, mirroring `Mid.QbeModule.compileGroup`'s front end and
`Mid.Interp.checkGroup`'s (the same steps in the same order): parse, collect,
`Check.checkUserGroup`, the taint check over the group's PRE-CHECK files, then
merged globals over corpus+group, the units lowered, the unsafe-node audit, and
the runtime spliced in.
-}
groupDefuns :
    MidRt.Runtime
    -> Env
    -> Dict String (List ( Range, Type ))
    -> List MidModule.Unit
    -> Dict String Int
    -> String
    -> Bool
    -> List String
    -> Result String String
groupDefuns rt env corpusNodeTypes corpusUnits corpusGlobals entryKey typeCtlLit groupSources =
    MidModule.parseAll groupSources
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
                                                                            lowerUnits rt
                                                                                globals
                                                                                (Dict.union (groupNodeTypes env groupUnits0) corpusNodeTypes)
                                                                                typeCtlLit
                                                                                (corpusUnits ++ groupUnits)
                                                                                |> Result.andThen
                                                                                    (\defuns ->
                                                                                        reach defuns entryKey []
                                                                                            |> Result.map List.reverse
                                                                                            |> Result.andThen
                                                                                                (\keys ->
                                                                                                    JsEmit.emitProgram (List.filterMap (\k -> Dict.get k defuns) keys) entryKey
                                                                                                )
                                                                                    )
                                                                        )
                                                            )
                                                )
                                    )
                        )
                )


{-| The runtime's TAINTED export keys — `Mid.QbeModule.compileGroup`'s
computation with no user `.mid` modules in the picture (this lane refuses
them), i.e. exactly the runtime half of that union.
-}
runtimeTainted : MidRt.Runtime -> Set String
runtimeTainted rt =
    Set.fromList (Dict.keys (Dict.filter (\_ sig -> sig.taint) rt.exportedTypes))


{-| From units to the program: one `compileUnitJoin` per unit with the group's
own infix table and the checker's per-node types, the unsafe-node audit over
the ELM PROGRAM (the `.mid`/runtime side is the sanctioned unsafe lane — the
same split `Mid.QbeModule.lowerAll` documents), then the runtime's two halves
(`rt.programPair`, spliced at the modern representation flags the way
`Mid.Interp.lowerAllUnits` does — the JS emitter's value model is the val
arm's, so the val-arm splice is the one that must be built).

This is `Mid.Interp.lowerAllUnits` with a `Dict` instead of a list, copied
rather than imported for the reason that module records: the mirror exists
because neither `Mid.Module` nor `Mid.QbeModule` exposes a pipeline that stops
here.
-}
lowerUnits :
    MidRt.Runtime
    -> Dict String Int
    -> Dict String (List ( Range, Type ))
    -> Bool
    -> List MidModule.Unit
    -> Result String (Dict String Defun)
lowerUnits rt globals nodeTypesByModule typeCtlLit units =
    let
        infixes =
            MidModule.infixTableOf units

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


{-| The GROUP's checker node types, recovered a SECOND time exactly as
`Mid.Interp.groupNodeTypes` does (which itself mirrors
`Mid.QbeModule.groupSchemes`): the PARSED group units are lifted, the env is the
corpus env plus every group signature, and each unit's schemes are folded in
for the next — so all three consumers hand `FromAst` the same
`Range -> Type` answers.  `Check.checkUserGroup` returns only the rewritten
files, and the group has ALREADY been checked, so a failure here is recorded as
"no node types for this unit" (the safe direction: a literal simply does not
flip) and never propagates.
-}
groupNodeTypes : Env -> List MidModule.Unit -> Dict String (List ( Range, Type ))
groupNodeTypes env units =
    let
        lifted =
            List.map (\unit -> ( ByteString.join "." unit.moduleName, Lift.liftFile unit.file )) units

        env0 =
            List.foldl (\( _, f ) e -> Env.merge e (Env.collectFile f)) env lifted
    in
    inferNodeTypes env0 lifted Dict.empty


inferNodeTypes : Env -> List ( String, File.File ) -> Dict String (List ( Range, Type )) -> Dict String (List ( Range, Type ))
inferNodeTypes env files nodeTypes =
    case files of
        [] ->
            nodeTypes

        ( modName, f ) :: rest ->
            case Infer.inferUnit env f of
                Ok checked ->
                    inferNodeTypes
                        (List.foldl (\( n, s ) e -> Env.insert n s e) env checked.schemes)
                        rest
                        (Dict.insert modName checked.nodeTypes nodeTypes)

                Err _ ->
                    inferNodeTypes env rest nodeTypes



-- ============================ REACHABILITY ============================
-- The SAME walk `Mid.Qbe.Lower.reach` runs (Qbe/Lower.elm:2682), over the same
-- defun set, so the JS backend reaches the same keys the QBE backend emits.  A
-- key that names nothing is a loud error (a GRef to a defun that is not in the
-- program), never a dangling JS identifier.


reach : Dict String Defun -> String -> List String -> Result String (List String)
reach defuns key seen =
    if List.member key seen then
        Ok seen

    else
        case Dict.get key defuns of
            Nothing ->
                Err ("js: unknown global referenced: " ++ key)

            Just defun ->
                List.foldl
                    (\k acc -> Result.andThen (\s -> reach defuns k s) acc)
                    (Ok (key :: seen))
                    (grefs defun.value)


{-| `Mid.Qbe.Lower.grefsOf`, constructor for constructor.

THE `Unsafe` ARM GRefs NOTHING, and that is sound HERE, not a shortcut:
`Mid.Js.Emit` refuses every raw node loudly, so a program whose reachable set
contains one produces NO text — no silent miscompile can hide behind a missing
edge.  A unit that ports a raw node must extend this arm to that node's
operands at the same time (the seat `Mid.Qbe.Lower.rawCallEdges` holds for the
QBE lane); until then the refusal is the contract.
-}
grefs : Exp -> List String
grefs exp =
    case exp of
        Lit _ ->
            []

        Var _ ->
            []

        GRef ref ->
            [ ref.key ]

        StreamRef _ ->
            []

        Lam lambda ->
            grefs lambda.body

        NoTail inner ->
            grefs inner

        App app ->
            grefs app.fn ++ List.concatMap grefs app.args

        PrimApp app ->
            List.concatMap grefs app.args

        Let block ->
            List.concatMap grefs (letValues block.binders) ++ grefs block.body

        Case branch ->
            grefs branch.scrutinee
                ++ List.concatMap (\a -> grefs a.body) branch.alts

        Con con ->
            List.concatMap grefs con.args

        Tup es ->
            List.concatMap grefs es

        RecordLit setters ->
            List.concatMap (\p -> grefs (Tuple.second p)) setters

        RecordGet rec _ ->
            grefs rec

        RecordUpdate update ->
            grefs update.base
                ++ List.concatMap (\p -> grefs (Tuple.second p)) update.updates

        ListLit es ->
            List.concatMap grefs es

        If block ->
            grefs block.cond ++ grefs block.thenBranch ++ grefs block.elseBranch

        ShortAnd block ->
            grefs block.left ++ grefs block.right

        ShortOr block ->
            grefs block.left ++ grefs block.right

        NotEqual block ->
            grefs block.left ++ grefs block.right

        Loop block ->
            grefs block.cond ++ grefs block.body

        Break ->
            []

        Continue ->
            []

        Unsafe _ ->
            []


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


sequence : List (Result String a) -> Result String (List a)
sequence results =
    List.foldr (Result.map2 (::)) (Ok []) results
