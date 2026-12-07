module Mid.QbeModule exposing (Emitted, Flags, GroupSchemes, compileEntry, compileEntryIl, compileEntryReport, compileEntryReportHatch, dedupeClones, exportScheme, groupSchemes, injectUserSchemes, layoutOf, loadUserMids, userArities, userCollisions, userSurface)

-- Mid.QbeModule — the NATIVE-backend driver: sources -> Mid.Ir -> QBE IL
-- text (.ssa) for ONE entry key (native-backend stage 1; handoff-qbe-lower).
--
-- It reuses Mid.Module's orchestration EXACTLY (parse, collect with the loud
-- import-shadowing/ambiguity checks, Type.Check, merged global arities,
-- Mid.FromAst) — exposed from that module for this purpose — and replaces
-- only the final step: instead of Mid.ToZinc/csexp it runs
--
--     reachability from the entry key  ->  Mid.Qbe.Lower  ->  peephole
--         ->  Mid.Qbe.Print
--
-- The middle tier's SIMPLIFY PASSES ARE DELIBERATELY NOT RUN: they were
-- tuned to the ZINC closure-VM cost model, and this slice measures the RAW
-- native path before any pass work is re-targeted.
--
-- OUTPUT CONTRACT: `Ok ssaText` on success; `Err msg` on any failure — an
-- unsupported construct inside a REACHED defun is a LOUD compile error, so
-- the native path can never silently miscompile (excluded constructs are
-- listed in Mid.Qbe.Lower's header).
--
-- THE TYPE SEAT (monomorphisation S1/M0a): this driver also fills
-- `Mid.Qbe.Types` — the side table holding the CHECKER's type for every defun
-- key — a seat an unboxing pass (S4) and a specialiser (S5) will read. S1
-- CONSUMES NOTHING: `lowerAll` builds the table and no pass reads it, so the
-- emitted `.ssa` must be BYTE-IDENTICAL to the pre-change compiler's (the
-- oracle, since nothing about a live compilation may move).
--
-- WHERE THE SCHEMES COME FROM — ZERO-TOUCH, and the cost is MEASURED, not
-- hidden. The corpus half is FREE: `Check.checkBuiltins` already RETURNS the
-- environment holding every builtin unit's schemes (`Check.checkBuiltins`,
-- Type/Check.elm:80-91)... and this module already receives it (the `env`
-- threaded to `compileGroup`) and previously ignored it. The GROUP half is
-- not free: `Check.checkUserGroup` (Type/Check.elm:101) checks the group and
-- RETURNS ONLY the rewritten files — its schemes are merged into a local env
-- and dropped. `Type.Infer` exposes exactly `inferUnit`/`CheckedUnit`
-- (Type/Infer.elm:1), so the group's schemes are recoverable only by
-- RE-RUNNING inference over the group's own files — which is what
-- `groupSchemes` below does, mirroring `checkUserGroup`'s pipeline exactly
-- (Lift each file, merge ALL group signatures up front, then `inferUnit` per
-- unit, folding each unit's schemes into the env for the next).
--   * COST, MEASURED (this tree, n=9 interleaved HEAD/with-the-seat, whole
--     compile including the corpus): the re-inference runs over the GROUP's
--     files ONLY — the corpus is NOT re-parsed, re-collected or re-checked,
--     its env is reused whole — so the added work is one `inferUnit` per group
--     file, proportional to the GROUP, not to the program. On the QBE path a
--     group is 1-2 SMALL modules (`tools/qbe/qbe-check.sh` drives every
--     fixture as a one-file group). Medians: `QBE=1 QBE_ENTRY=Fib.fib` on
--     tests/elm-fixtures/fib.elm 419ms -> 411ms; `QBE_ENTRY=ArrayBasic.main`
--     on the biggest QBE-compilable fixture, tests/elm-fixtures/arraybasic.elm
--     (209 lines -> 528KB of .ssa) 7523ms -> 7537ms (+0.19%), against a
--     ~200ms run-to-run spread. I.e. the added work is BELOW the instrument's
--     resolution on every group this path drives today; that is the honest
--     reading of these numbers, and the deltas above are not claims of a
--     speedup. The one group where it would NOT be free is the 58-source
--     selfhost group (a full second inference of the group's own sources;
--     MEASUREMENT: not run — no QBE oracle drives that group, and the plan
--     records its .ssa generation as ~25 min). That cost is the price of the
--     ZERO-TOUCH, seed-free variant: the alternative (`Check.checkUserGroupEnv`
--     returning its final env) removes it but edits a 58-source seed file,
--     which is the user's S3 decision, not this step's.
--   * FAILURE POLICY: the re-inference CANNOT fail a build. `checkUserGroup`
--     has already decided the group's fate; if this second pass errors (a
--     multi-file group whose CLI order is not a topological order, so an
--     earlier unit calls a later unit's UNSIGNATURED function — `topoUser` is
--     private to Type.Check and is not duplicated here), the error is
--     RECORDED in `Qbe.Types.Table.notes` and the compile proceeds. The table
--     is then INCOMPLETE, never WRONG: a missing scheme is a missing entry,
--     and an unexposed name makes inference ERROR rather than invent a type.
--   * NO `Type/*` FILE IS TOUCHED, so no seed re-freeze (every Mid/* file is
--     absent from the 58-source selfhost manifest).

import Dict exposing (Dict)
import Elm.Syntax.File as File
import Elm.Syntax.Range exposing (Range)
import Frontend.Lift as Lift
import Mid.Audit as Audit
import Mid.FromAst as FromAst
import Mid.Ir exposing (Defun)
import Mid.Module as MidModule
import Mid.Qbe.Affine as QbeAffine
import Mid.Qbe.Defunc as QbeDefunc
import Mid.Qbe.Flatten as QbeFlatten
import Mid.Qbe.Il as QbeIl
import Mid.Qbe.Lower as QbeLower
import Mid.Qbe.Monomorphise as QbeMono
import Mid.Qbe.Peephole as QbePeephole
import Mid.Qbe.Print as QbePrint
import Mid.Qbe.Types as QbeTypes
import Mid.Rt as MidRt
import Mid.RtLayout as RtLayout
import Mid.RtLang.Ast as RtAst
import Mid.RtLang.Error as MidErr
import Mid.TaintCheck as TaintCheck
import Set exposing (Set)
import Type.Check as Check
import Type.Env as Env exposing (Env, Scheme)
import Type.Error as Error
import Type.HoleModel as HoleModel exposing (HoleHatch, HoleRequest)
import Type.Infer as Infer
import Type.Representation as Rep exposing (Flex(..), Kind(..), Type(..), VarId)


{-| What one compile produces: the specialiser's one-line report (empty when
the pass decided nothing) and the post-peephole `Mid.Qbe.Il.Module`. The `.ssa`
path prints it (`compileEntry`); the `--obj` path encodes it (Mid.Qbe.Encode).
-}
type alias Emitted =
    { note : String
    , il : QbeIl.Module
    }


{-| THE FLAG VECTOR — ONE PACKED VALUE, and the packing is load-bearing, not
taste (VR3b1 fix).

This driver used to take its A/B switches as a POSITIONAL BOOL VECTOR: seven
leading `Bool`s plus the nested-tuple tail the tree grew for exactly this
reason (`( ( Bool, ( Bool, ( Bool, ( Bool, ( Bool, Bool ) ) ) ) ), Bool )` — the
tuple existed because Elm's tuples stop at three and the parameter list was
already at the language's own ceiling).  VR3b1 added one more switch (the
word-arm knob) and pushed `lowerAll`/`compileGroup` to SEVENTEEN parameters —
past `RtLayout.maxArity` = 32, the `rt_callN` dispatch-table bound this
language enforces on every defun.  The stock compiler still built: the failure
only appears when the compiler compiles ITSELF, as

    err qbe: defun Mid.QbeModule.lowerAll has arity > 32 (rt_callN table limit)

because `selfhost/NativeMain.elm` — the other caller of `compileEntry` — is in
the self-host manifest but NOT in Elm's build graph, so `elm make` never
type-checks it and every Elm-side gate is blind to the whole class.  Two rules
came out of that, and this record is the first of them:

  * the flags travel as ONE value, so the parameter list has room and a new
    switch costs a FIELD, never a positional slot;
  * `tools/qbe-bootstrap.sh --status` (or a direct manifest emit) is part of
    the gate for any change to compiler sources — it is the only oracle that
    compiles the compiler with itself.

The DEFAULTS live in `run.js` (the node driver) and, hand-copied, in
`selfhost/NativeMain.elm` (the native one); the two must agree or the seed the
bootstrap builds stops re-emitting itself.
-}
type alias Flags =
    { flatten : Bool -- QBE_NOFLATTEN=1 -> False
    , rep : Bool -- QBE_NOREP=1 -> False (S4's Int/float unboxing)
    , primDirect : Bool -- QBE_NOPRIMDIRECT=1 -> False (the direct per-prim entries)
    , midRt : Bool -- QBE_NOMIDRT=1 -> False (withhold the Mid runtime injection)
    , midCons : Bool -- QBE_MIDZIG=1 -> False (the flipped prim route)
    , rtLean : Bool -- QBE_NORTLEAN=1 -> False (the Rt lean ABI)
    , mono : Bool -- QBE_NOMONO=1 -> False (the S5/M2 specialiser)
    , defunc : Bool -- QBE_NODEFUNC=0 -> False (defunctionalize v1, rule A: a one-use saturated let-lambda becomes a direct call; WORD ARM ONLY — see Mid/Qbe/Defunc.elm)
    , affine : Bool -- QBE_NOAFFINE=0 -> False (the affine/use-count ANALYSIS, U1: it rewrites NOTHING, it reports; WORD ARM ONLY — see Mid/Qbe/Affine.elm)
    , deadFn : Bool -- QBE_NODEADFN=1 -> False (U1/P2's DEAD DEFUN ELIMINATION at the IL, Mid/Qbe/Peephole.dropUnreachable; the rollback hatch, so the default is ON and the spelling is `=1`). SCOPE (w542 F1): the knob rolls back P2 ONLY — P1's forwarding (Peephole) and the const fold (Lower.constScaledAddr) are UNCONDITIONAL; the P1 rollback oracle is the 12 u1Rows + the corpus attribution script, not this flag
    , cloneMerge : Bool -- QBE_NOCLONEMERGE=1 -> False (U2/P3's MONO-CLONE DEDUP at the IL, dedupeClones below; the rollback hatch, default ON, spelling `=1`). Knob-OFF reproduces the pre-P3 emit BYTE FOR BYTE (the pass is the only thing the flag gates), so it is also the A/B attribution oracle
    , affineCensus : Bool -- QBE_AFFINECENSUS=1 -> True (prepend the pass's ONE `# affine: …` counter line; a MEASUREMENT hatch like typeCensus/lowCensus, off by default so the emitted bytes cannot move)
    , wordWidth : Int -- QBE_WORDWIDTH=32|64 (default 64): the WORD ARM's word width (VAL-REMOVAL V1/U1a). 64 selects `wordLayout` (QBE `l`), 32 selects `word32Layout` (QBE `w`, U1a: refused loudly by Lower until U1b/U1c). It does not apply to the val arm (`QBE_VALREP=val` + 32 is refused by the driver) and an unknown value is refused by `layoutOf` below, never resolved to 64.
    , consArr : Bool -- QBE_NOCONSARR=1 -> False (the pre-(A) 2-word cons)
    , rec : Bool -- QBE_NOREC=1 -> False (the pre-(E) assoc-chain records)
    , typeSpec : Bool -- QBE_NOTYPESPEC=1 -> False (unit B's binder-map specialization)
    , midGc : Bool -- RETIRED as a COLLECTOR switch at zighost Z0 (the Mid collector is the only one) but still READ: it gates whether the gc half of the DSL program is spliced into the Rt program (see rtProgramR). Always True from both drivers.
    , cseLevel : Int -- QBE_NOCSE: THE CONTRACTION FAMILY's attribution LEVEL. 0 (unset) = every rung ON, the shipping state. 1 = C1's hoist AND C2's cap off = the pre-C1 bytes. 2 = C2's cap off only = C1's bytes. It travels in `Mid.Qbe.Lower`'s 9th POSITIONAL slot, which the RETIRED collector switch (zighost Z0) left empty: that parameter list is at the language's own argument ceiling (`RtLayout.maxArity`, 32), so a live switch took the dead bit rather than a 17th parameter
    , midGcYoung : Bool -- QBE_MIDGC_YOUNG=0 -> False (the nursery)
    , leafFree : Bool -- QBE_NOLEAF=1 -> False (P5's frame-free surface leaves)
    , fastPayload : Bool -- QBE_NOFASTPAYLOAD=1 -> False (perf payload u2's payload-shape hints: OFF is the base tree's word-arm emit byte for byte)
    , eqPtrFast : Bool -- QBE_NOEQPTRFAST=1 -> False (the `Rt.=` pointer fast path)
    , typeCensus : Bool -- QBE_TYPECENSUS=1 -> True (report the Gap-E E1 join census as a `#` note line; a MEASUREMENT hatch, off by default so the emitted bytes cannot move)
    , typeCtlLit : Bool -- QBE_NOTYPECTLIT=1 -> False (Gap-E E2's literal flip: OFF reproduces the pre-E2 corpus byte-for-byte)
    , lowCensus : Bool -- QBE_LOWCENSUS=1 -> True (report the lowering's record-read / arith / comparison / boxInt counters as ONE `# lowcensus:` note line; a MEASUREMENT hatch like typeCensus, off by default so the emitted bytes cannot move)
    , holeModel : String -- OSIER_HOLE_MODEL=<path>, "" = OFF (M3 U1: the hole model hatch. Non-empty turns it ON; the checker never opens the path — the DRIVER does, and its candidates come back in `holeCandidates`)
    , holeK : Int -- OSIER_HOLE_K (default 8): how many candidates one hole may be handed
    , holeSeed : Int -- OSIER_HOLE_SEED (default 0): CARRIED for the driver's sampler; the checker (a pure function) never reads it
    , holeCandidates : Dict String (List String) -- the answer phase 1's requests were given, keyed by `HoleModel.requestKey`; EMPTY on phase 1
    }


{-| THE ONE PLACE the knob selects the layout INSTANCE (VR3b1; widened by
VAL-REMOVAL V1/U1a).

`QBE_WORDWIDTH` picks the WORD ARM'S WIDTH: 64 -> `wordLayout` (`l`), 32 ->
`word32Layout` (`w`).  A `Result` rather than an instance because a width the
drivers refuse must be refused HERE too — `selfhost/NativeMain.elm` builds the
flag record directly and never passes through `run.js`, so a silent default in
this function would be reachable from the native driver with no loud line
anywhere.  An unknown width is NEVER resolved to 64 (the `QBE_VALREP`
precedent).

VAL-REMOVAL 0.4 DELETED THE FLAG.  It read `QBE_VALREP=word` and its `False` had
been a by-name refusal since V3 (no driver could ask for the 40-byte cell); with
the cell gone from `runtime.mid` (0.3) the flag had one value left, so it is not
a field any more and `layoutOf` has no arm to refuse — the WIDTH check below is
the whole of it.
-}
layoutOf : Flags -> Result String RtLayout.ValLayout
layoutOf flags =
    if flags.wordWidth /= 32 && flags.wordWidth /= 64 then
        Err ("qbe: QBE_WORDWIDTH=" ++ ByteString.fromInt flags.wordWidth ++ " is not a word width (expected 32 or 64)")

    else if flags.wordWidth == 32 then
        Ok RtLayout.word32Layout

    else
        Ok RtLayout.wordLayout


compileEntry : MidRt.Runtime -> List String -> List String -> List String -> String -> Flags -> Result String String
compileEntry rt corpusSources groupSources groupMids entryKey flags =
    Result.map .ssa (compileEntryReport rt corpusSources groupSources groupMids entryKey flags)


{-| M1 U3 — THE REPORTING CHANNEL's entry: the same compile as `compileEntry`,
plus the group's CLOSED ANNOTATION HOLES (`CheckedUnit.inferredHoles` from the
same re-inference that fills the type seat — see the header's THE TYPE SEAT):
one `(qualified name, the `_` node's own range, the closed record)` per hole,
in declaration order, unit order first. It is EMPTY for every program without
an annotation hole, i.e. for every corpus artifact, and computing it costs
nothing beyond the re-inference this driver already runs.

The `.ssa` is byte-identical to `compileEntry`'s — the report is read OFF the
compile, never threaded into it — so a caller that ignores `holes` cannot move
an emitted byte (the OFF-path byte-identity the corpus gate pins).
-}
compileEntryReport : MidRt.Runtime -> List String -> List String -> List String -> String -> Flags -> Result String { ssa : String, holes : List ( String, Range, Type ) }
compileEntryReport rt corpusSources groupSources groupMids entryKey flags =
    Result.map
        (\( emitted, holes ) -> { ssa = prependNote emitted.note (QbePrint.print emitted.il), holes = holes })
        (compileEmitted rt corpusSources groupSources groupMids entryKey flags)


{-| M3 U1 — THE HATCH PATH'S ENTRY: the same compile as `compileEntryReport`,
plus the hole REQUESTS the check collected before it refused, and NEVER a
`Result` — a refused group hands back the same `"err <msg>"` text `Main`'s
`Err` arm would write, so the OFF path and this path agree byte for byte about
what a refused group's artifact is (plan §5-vi: the driver writes a whole
artifact or none, never a half-filled one).

The requests are EMPTY unless the hatch is on and a hole's bounded search
refused with no candidate supplied for it (`Type.Infer.modelSeat`). With the
hatch off this entry is not called at all.
-}
compileEntryReportHatch : MidRt.Runtime -> List String -> List String -> List String -> String -> Flags -> { ssa : String, holes : List ( String, Range, Type ), requests : List HoleRequest }
compileEntryReportHatch rt corpusSources groupSources groupMids entryKey flags =
    let
        ( result, requests ) =
            compileEmittedWith rt corpusSources groupSources groupMids entryKey flags
    in
    case result of
        Err msg ->
            { ssa = "err " ++ msg, holes = [], requests = requests }

        Ok ( emitted, holes ) ->
            { ssa = prependNote emitted.note (QbePrint.print emitted.il), holes = holes, requests = requests }


{-| The SAME compile, handing back the post-peephole `Mid.Qbe.Il.Module`
instead of its printed text — the `--obj` arm's entry (Mid.Qbe.Encode consumes
the ADT, so there is no second representation of the program). The `.ssa` path
is `compileEntry`, which prints exactly this module, so the two outputs cannot
disagree about what was compiled.
-}
compileEntryIl : MidRt.Runtime -> List String -> List String -> List String -> String -> Flags -> Result String Emitted
compileEntryIl rt corpusSources groupSources groupMids entryKey flags =
    Result.map Tuple.first (compileEmitted rt corpusSources groupSources groupMids entryKey flags)


{-| Parse + check the corpus and the group, then lower — the one pipeline both
public entries share. The group's hole report rides the result: `compileGroup`
computes it while filling the type seat, so no second pass is paid for it.

M3 U1: this is the pair form, because the hatch's REQUESTS have to survive a
refused group (a `Result` cannot carry them). `compileEmitted` is the same
function with the second component dropped for every pre-M3 caller.
-}
compileEmitted : MidRt.Runtime -> List String -> List String -> List String -> String -> Flags -> Result String ( Emitted, List ( String, Range, Type ) )
compileEmitted rt corpusSources groupSources groupMids entryKey flags =
    Tuple.first (compileEmittedWith rt corpusSources groupSources groupMids entryKey flags)


compileEmittedWith : MidRt.Runtime -> List String -> List String -> List String -> String -> Flags -> ( Result String ( Emitted, List ( String, Range, Type ) ), List HoleRequest )
compileEmittedWith rt corpusSources groupSources groupMids entryKey flags =
    case MidModule.parseAll corpusSources of
        Err msg ->
            ( Err msg, [] )

        Ok corpusFiles ->
            case MidModule.collectAll corpusFiles of
                Err msg ->
                    ( Err msg, [] )

                Ok _ ->
                    case Check.checkBuiltins corpusFiles of
                        Err msg ->
                            ( Err msg, [] )

                        Ok { env, files, nodeTypes, refinedVars } ->
                            case MidModule.collectAll files of
                                Err msg ->
                                    ( Err msg, [] )

                                Ok corpusUnits ->
                                    case MidModule.mergedGlobals corpusUnits of
                                        Err msg ->
                                            ( Err msg, [] )

                                        Ok corpusGlobals ->
                                            compileGroup rt env nodeTypes refinedVars corpusUnits corpusGlobals ( groupSources, groupMids ) entryKey flags


compileGroup :
    MidRt.Runtime
    -> Env
    -> Dict String (List ( Range, Type ))
    -> Dict String (List Int)
    -> List MidModule.Unit
    -> Dict String Int
    -> ( List String, List String )
    -> String
    -> Flags
    -> ( Result String ( Emitted, List ( String, Range, Type ) ), List HoleRequest )
compileGroup rt env corpusNodeTypes corpusRefinedVars corpusUnits corpusGlobals ( groupSources, groupMids ) entryKey flags =
    -- M3: load the group's user .mid modules FIRST — their exported keys'
    -- schemes join the env BEFORE the Elm sources are checked (an Elm source
    -- may reference a mid key by qualified name).  A .mid that fails to
    -- parse/check/lower, or that trips a collision rule, fails the GROUP.
    case loadUserMids rt groupMids of
        Err msg ->
            ( Err msg, [] )

        Ok userModules ->
            let
                envWithMids =
                    injectUserSchemes env userModules

                -- CONTRACT 4 (M4-enforce U1): the !taint export keys a result
                -- may not escape from — the user .mid exports UNION the
                -- runtime's exported types, filtered to `taint`.  The pass
                -- itself runs below, after the checker succeeds, over the
                -- ORIGINAL PRE-LIFT files (Lift would turn the owner's
                -- let + self-recursive case into a TAINTED snapshot argument).
                taintedKeys =
                    Set.fromList
                        (List.filterMap
                            (\e ->
                                if e.sig.taint then
                                    Just e.key

                                else
                                    Nothing
                            )
                            (List.concatMap .exports userModules)
                            ++ Dict.keys (Dict.filter (\_ sig -> sig.taint) rt.exportedTypes)
                        )
            in
            case MidModule.parseAll groupSources of
                Err msg ->
                    ( Err msg, [] )

                Ok groupFiles ->
                    case MidModule.collectAll groupFiles of
                        Err msg ->
                            ( Err msg, [] )

                        Ok groupUnits0 ->
                            let
                                -- M3 U1: the hatch's group check, in the PAIR
                                -- form — a refused hole's requests must survive
                                -- the refusal, and the tail below runs only when
                                -- the check passed.
                                ( checkedOutcome, requests ) =
                                    Check.checkUserGroupHatch (hatchOf flags) envWithMids (List.map .file groupUnits0)
                            in
                            ( checkedOutcome
                                |> Result.andThen
                                    (\checkedGroupFiles ->
                                        TaintCheck.checkGroup taintedKeys groupFiles
                                            |> Result.andThen
                                                (\() ->
                                                    MidModule.collectAll checkedGroupFiles
                                                        |> Result.andThen
                                                            (\groupUnits ->
                                                                case MidModule.mergedGlobals (corpusUnits ++ groupUnits) of
                                                                    Err msg ->
                                                                        Err msg

                                                                    Ok globals0 ->
                                                                        case userCollisions globals0 userModules of
                                                                            Err msg ->
                                                                                Err msg

                                                                            Ok () ->
                                                                                let
                                                                                    globals =
                                                                                        Dict.union (userArities userModules) globals0

                                                                                    groupTypes =
                                                                                        groupSchemes envWithMids groupUnits0

                                                                                    nodeTypesByModule =
                                                                                        Dict.union groupTypes.nodeTypes corpusNodeTypes

                                                                                    refinedVarsByModule =
                                                                                        Dict.union groupTypes.refinedVars corpusRefinedVars
                                                                                in
                                                                                Result.map
                                                                                    (\emitted -> ( emitted, groupTypes.holes ))
                                                                                    (lowerAll rt flags globals nodeTypesByModule groupTypes refinedVarsByModule (corpusUnits ++ groupUnits)
                                                                                        { surf = userSurface userModules
                                                                                        , abi = userAbi userModules
                                                                                        , floatRet = userFloatRet userModules
                                                                                        , valParams = userValParams userModules
                                                                                        , structRef = userStructRef userModules
                                                                                        , structParam = userStructParam userModules
                                                                                        , structUnrooted = userStructUnrooted userModules
                                                                                        , structParamRoots = userStructParamRoots userModules
                                                                                        }
                                                                                        entryKey
                                                                                    )
                                                            )
                                                )
                                    )
                            , requests
                            )


{-| The hatch's state, derived ONCE from the flag vector (the defaults live in
`run.js`; `selfhost/NativeMain.elm` states the OFF twin). `collect` is never set
here: a collecting pass is `Type.Infer.inferUnitCollectHoles`' alone.
-}
hatchOf : Flags -> HoleHatch
hatchOf flags =
    { on = flags.holeModel /= ""
    , collect = False
    , k = flags.holeK
    , seed = flags.holeSeed
    , candidates = flags.holeCandidates
    }


-- ============================ M3: user .mid modules ============================


{-| Load the group's user `.mid` modules in TWO phases: parse ALL first (the
namespace rule + name/exports), so the cross-module extern table — the
runtime's EXPORTED keys (`rt.exportedTypes`, the privacy boundary: unexported
runtime defuns are module-private) UNION every user module's export — exists
before any check+lower runs.  At the CHECKER (J2) a user module may therefore
`call` any of those keys.

WHAT THE EMIT LEVEL DOES WITH THEM (M3fix-4 + M3-rtcall, MEASURED):

  * a `call` to another USER module's exported defun is emitted — mid-c `call`
    lowers to RawCall (LowerToIr) naming that defun's key, and Lower's RawCall
    arm accepts a key by MEMBERSHIP IN THE SET THIS COMPILE EMITS (it no longer
    tests a `Rt.`-name SHAPE), in the callee's own ABI (a user defun is
    RtGeneric, never lean) and with the callee made REACHABLE by RawCall's
    call-graph edge.  The `user-mid` row runs exactly this, end to end.
  * a `call Rt.<exported>` is ALSO emitted — the SAME RawCall edge, but naming
    an Rt key: grefsOf reports a RawCall to any program defun (Rt keys
    included), so `reach` pulls the exported Rt callee AND its body's Rt->Rt
    closure into the emitted set (computed from the ACTUAL user-mid call
    graph, the same edges Mid.Rt.rtDeps declares by hand), and the call uses
    the callee's OWN ABI (an Rt key + rtLean => lean).  The `user-mid-rtcall`
    row runs exactly this, end to end.

An unknown key — one that names no defun of the program — stays a loud Err
(`run_midref`'s `midcallmissing` row pins it).

THE REFUSALS THIS FUNCTION CAN RETURN ARE THE LANE'S, NOT ITS OWN: both doors
it calls (`MidRt.parseUserModule`, `MidRt.checkLowerUserModule`) hand back an
already-RENDERED `MidcError` payload — banner, `<HeaderName>.mid` in the path
slot, snippet, `Hint:`, `-- <tag>` footer (`Mid.Rt.elm`'s render seats) — so
there is no message to re-house here, only to propagate, and `Result String`
stays this function's contract for exactly that reason.

NAMED GAP (recorded, not fixed): a `.mid` whose header DISAGREES with the name
it is imported under is refused in `run.js` (`resolveMidImports`, run.js:246-256
— "import X: <path> declares module Y (a .mid's module header must match the
import name)"), i.e. in JS, before any Elm code sees the group. That refusal
CANNOT reach this renderer without a `run.js` change, and this arc does not
make one: what crosses into Elm is the mid TEXTS (`midsJson`, run.js:484) while
the PATHS stay behind, so the Elm side holds neither a file name nor a position
to render. It stays a one-line JS message — and it is the same naming family
the `NS` tag covers below.
-}
loadUserMids : MidRt.Runtime -> List String -> Result String (List MidRt.UserModule)
loadUserMids rt sources =
    case sequence (List.map MidRt.parseUserModule sources) of
        Err msg ->
            Err msg

        Ok parsed ->
            -- THE TYPE-IMPORT PASS (handoff-midc-xmod-types P2) runs BEFORE any
            -- module is checked or lowered, and it is where a `.mid` whose
            -- `struct`/`enum` another module may name gets that declaration
            -- INJECTED into its own `decls` under the qualified name — so the
            -- checker, the lowerer, and the five QBE rooting tables all read the
            -- effective declarations with no further plumbing.
            --
            -- THE RUNTIME IS A MEMBER OF THIS GROUP (mid-c modules S2): it is
            -- prepended as an ordinary parsed module named `Rt`, so the
            -- structs `runtime.mid` claims with `export type Rt.<S>` are
            -- exports of a member — `*Rt.Region` in a user `.mid` resolves, a
            -- private runtime struct refuses `which module Rt does not export`
            -- (and not "no module 'Rt' is in this compile"), and a user module
            -- named `Rt` collides instead of shadowing.
            case resolveTypeImports (runtimeTypeModule rt :: parsed) of
                Err msg ->
                    Err msg

                Ok resolved ->
                    -- THE RUNTIME IS A MEMBER FOR THE RESOLUTION, NOT FOR THE
                    -- CHECK: `resolveTypeImports` preserves the list's order, so
                    -- the runtime is the head and `List.drop 1` is exactly the
                    -- user modules, each carrying its injected declarations.
                    -- The runtime is checked on its OWN lane (`Runtime.surf`) —
                    -- under this lane's `strictValCond = True` its
                    -- `if (<val binder>)` conditions would be refused.
                    let
                        users =
                            List.map (withRuntimeExterns rt.decls) (List.drop 1 resolved)

                        userExterns =
                            Dict.fromList
                                (List.concatMap
                                    (\m -> List.map (\e -> ( e.key, e.sig )) m.exports)
                                    users
                                )

                        externs =
                            Dict.union userExterns rt.exportedTypes
                    in
                    sequence (List.map (MidRt.checkLowerUserModuleAt rt.wordWidth externs) users)


{-| THE RUNTIME'S C SYMBOLS ARE THE GROUP'S (S4c): every `extern` declaration
`runtime.mid` carries is added to each user module's `decls` — unless the module
declares that symbol itself, in which case the module's OWN declaration wins and
nothing is added (J3's "the declaration wins", and R-06 would refuse a second
one).

WHY `decls` AND NOT A GROUP TABLE.  The checker's `ffi` table AND the lowerer's
`externSig` are both `Check.ffiTable module_.decls` — one input, two readers, so
a call site cannot be type-checked against one signature and emitted with
another (cffi U2's one-table property).  A second, group-level extern table
consulted by the checker alone would be exactly that skew.  This is the same
mechanism the type resolver uses (`augmentModule`): the injected DECLARATION
rides the module, and every consumer derives from it.

THE EFFECT AT A SITE is what the unit is for: `rawcall sqrt(x)` in a user `.mid`
used to refuse `rawcall symbol 'sqrt' is in no signature table` (J3 — the symbol
is a runtime extern, not a `rawcallArity` row, and R-08 forbids it being both),
so a module had to restate the C prototype to call a symbol the runtime had
already declared.  Now the runtime's declaration is reachable from the group,
with its WIDTHS — an `f64` parameter is still an `f64` parameter, so the checker
and the emitter see the one signature the runtime declared.
-}
withRuntimeExterns : List RtAst.Decl -> MidRt.ParsedUserModule -> MidRt.ParsedUserModule
withRuntimeExterns runtimeDecls m =
    let
        externName : RtAst.Decl -> Maybe String
        externName d =
            case d of
                RtAst.ExternDecl e ->
                    Just e.name

                _ ->
                    Nothing

        declared =
            List.filterMap externName m.decls

        fresh =
            List.filterMap
                (\d ->
                    case externName d of
                        Just n ->
                            if List.member n declared then
                                Nothing

                            else
                                Just d

                        Nothing ->
                            Nothing
                )
                runtimeDecls
    in
    { m | decls = m.decls ++ fresh }


-- ==================== cross-module TYPE imports (resolver) ====================


{-| One exported type of the group: the header name of the module that DECLARES
it, its bare name, and the exporter's own declaration (never a copy of the
layout — the injected decl IS this record, renamed and re-qualified).
-}
type alias TypeExport =
    { owner : String
    , bare : String
    , decl : RtAst.Decl
    , source : String
    }


{-| THE RUNTIME AS A GROUP MEMBER — the parsed shape `resolveTypeImports` needs,
built from an already-loaded `Runtime` (mid-c modules S2).

Why the runtime must be a MEMBER rather than an extra row in the export list:
`closureOfName` answers "no module '<owner>' is in this compile" from the parsed
LIST, and an exported runtime struct's fields are spelled BARE in runtime.mid —
so each one resolves to the owner `Rt`, and without a member named `Rt` every
declaration that names a sibling would refuse for a module the compile plainly
has. A member also gives the export line its ordinary validation
(`moduleTypeExports`: the prefix must be this module, the name must be declared
in this file) and gives the J11 message split its row (`Rt` present, so "does
not export" is distinguishable from "no such module").

`exports` is the runtime's export BLOCK, carried for honesty: the resolver reads
`typeExports`, not keys. `ast` has no reader here — `decls` is what every
judgment walks — and a `Runtime` that loaded at all had a parse that succeeded
(`loadArmParts` returns `Err` otherwise), so the `Result` is only unwrapped to fill
the field.
-}
runtimeTypeModule : MidRt.Runtime -> MidRt.ParsedUserModule
runtimeTypeModule rt =
    { name = MidRt.runtimeModuleName
    , exports = rt.header.exports
    , typeExports = rt.typeExports
    , typeModules = Dict.empty
    , decls = rt.decls
    , ast = Result.withDefault [] rt.parsedSource
    , source = ""
    }


{-| THE RESOLVER (plan §B3/§B4): validate the group's `export type` lines,
then inject every OTHER module's exported struct/enum declaration into each
module's `decls`, renamed to `<Owner>.<Bare>` with its field types re-qualified
into the exporter's namespace.

WHY INJECTION AND NOT A CARRIED LAYOUT: every consumer of a declaration (the
checker's struct table, `fieldOffset`/`sizeofStruct`, `abiTable` and the four
rooting tables) is a PURE function of `Module.decls`, so a declaration that
arrives IN `decls` is read by all of them with no second copy to skew.  The
importer still never holds the exporter's layout: it holds the exporter's
DECLARATION, and the numbers are re-derived by the same functions from the same
input, which is what "read, not recompute" has to mean in one process.

THE RUNTIME IS ONE OF THE MEMBERS (`loadUserMids` prepends
`runtimeTypeModule`), so its `export type Rt.<S>` lines are validated and
injected by exactly this walk; the caller strips it from the head before the
user lane checks anything.

THE JUDGMENTS, in order (each fail-closed, each rendered in the lane's own
shape so the message names the file a reader can fix):

  1. a DECLARATION name may not be dotted — a struct is declared bare and
     qualified by its module header (`NS`);
  2. an `export type <M>.<N>` must name THIS module (the prefix is the header
     name) and a declaration of THIS file;
  3. two modules may not export one name;
  4. the EXPORT CLOSURE: every type an exported struct names — by pointer or by
     value, at any depth — must itself be exported by its OWNER, so an importer
     never sees a half-importable type (the S8 rule; the error sits in the
     owner's file, where the fix is);
  5. an exported SIGNATURE may only spell a type the module EXPORTS (§S2/R10) —
     the closure rule's signature twin, so a private layout cannot cross through
     an `export` line either.
-}
resolveTypeImports : List MidRt.ParsedUserModule -> Result String (List MidRt.ParsedUserModule)
resolveTypeImports parsed =
    case firstDottedDecl parsed of
        Just ( m, name ) ->
            Err
                (typeImportError m "NS"
                    ("declaration name '" ++ name ++ "' is dotted")
                    "a declaration is named BARE and qualified by its module header — write `struct S` and let `export type <Module>.S` name it to the group"
                )

        Nothing ->
            case groupTypeExports parsed of
                Err msg ->
                    Err msg

                Ok exports ->
                    case firstDuplicateTypeExport exports of
                        Just msg ->
                            Err msg

                        Nothing ->
                            case closureError parsed exports of
                                Just msg ->
                                    Err msg

                                Nothing ->
                                    case signatureTypeError parsed of
                                        Just msg ->
                                            Err msg

                                        Nothing ->
                                            let
                                                typeModules =
                                                    groupTypeModules parsed exports
                                            in
                                            Ok (List.map (augmentModule typeModules exports) parsed)


-- ---------- (1) a dotted DECLARATION name ----------


firstDottedDecl : List MidRt.ParsedUserModule -> Maybe ( MidRt.ParsedUserModule, String )
firstDottedDecl parsed =
    case parsed of
        [] ->
            Nothing

        m :: rest ->
            case firstDottedDeclIn m.decls of
                Just name ->
                    Just ( m, name )

                Nothing ->
                    firstDottedDecl rest


firstDottedDeclIn : List RtAst.Decl -> Maybe String
firstDottedDeclIn decls =
    case decls of
        [] ->
            Nothing

        d :: rest ->
            case declName d of
                Just name ->
                    if isDotted name then
                        Just name

                    else
                        firstDottedDeclIn rest

                Nothing ->
                    firstDottedDeclIn rest


-- ---------- (2) ownership + "declared here" ----------


groupTypeExports : List MidRt.ParsedUserModule -> Result String (List TypeExport)
groupTypeExports parsed =
    case parsed of
        [] ->
            Ok []

        m :: rest ->
            case moduleTypeExports m m.typeExports of
                Err msg ->
                    Err msg

                Ok here ->
                    Result.map (\later -> here ++ later) (groupTypeExports rest)


moduleTypeExports : MidRt.ParsedUserModule -> List String -> Result String (List TypeExport)
moduleTypeExports m names =
    case names of
        [] ->
            Ok []

        t :: rest ->
            case splitQualified t of
                Nothing ->
                    Err
                        (typeImportError m "EXPORT"
                            ("exported type '" ++ t ++ "' is not qualified by a module name")
                            "write `export type <Module>.<Name>`"
                        )

                Just ( owner, bare ) ->
                    if owner /= m.name then
                        Err
                            (typeImportError m "EXPORT"
                                ("exported type '" ++ t ++ "' names module '" ++ owner ++ "', but this module is '" ++ m.name ++ "'")
                                ("a module exports only its own declarations — write `export type " ++ m.name ++ "." ++ bare ++ "`, or move the declaration to module " ++ owner)
                            )

                    else
                        case findDecl bare m.decls of
                            Nothing ->
                                Err
                                    (typeImportError m "EXPORT"
                                        ("exported type '" ++ t ++ "' names no struct or enum declared in module " ++ m.name)
                                        ("add `struct " ++ bare ++ "` (or `enum " ++ bare ++ "`) to this module, or drop the export line")
                                    )

                            Just d ->
                                Result.map ((::)
                                    { owner = m.name
                                    , bare = bare
                                    , decl = d
                                    , source = m.source
                                    }
                                )
                                    (moduleTypeExports m rest)


findDecl : String -> List RtAst.Decl -> Maybe RtAst.Decl
findDecl name decls =
    case decls of
        [] ->
            Nothing

        d :: rest ->
            if declName d == Just name then
                Just d

            else
                findDecl name rest


declName : RtAst.Decl -> Maybe String
declName d =
    case d of
        RtAst.StructDecl sd ->
            Just sd.name

        RtAst.EnumDecl ed ->
            Just ed.name

        RtAst.ExternDecl _ ->
            Nothing


-- ---------- (3) one name, one exporter ----------


firstDuplicateTypeExport : List TypeExport -> Maybe String
firstDuplicateTypeExport exports =
    case exports of
        [] ->
            Nothing

        e :: rest ->
            if List.any (\o -> o.owner == e.owner && o.bare == e.bare) rest then
                Just
                    (typeImportErrorOf e "NS"
                        ("type '" ++ e.owner ++ "." ++ e.bare ++ "' is exported by two modules")
                        "one name, one exporter — a `.mid` declares only its own types, so two modules exporting one name are two files claiming one module header"
                    )

            else
                firstDuplicateTypeExport rest


-- ---------- (4) the export closure ----------


closureError : List MidRt.ParsedUserModule -> List TypeExport -> Maybe String
closureError parsed exports =
    closureWalk parsed exports exports


closureWalk : List MidRt.ParsedUserModule -> List TypeExport -> List TypeExport -> Maybe String
closureWalk parsed exports rest =
    case rest of
        [] ->
            Nothing

        e :: more ->
            case firstUnclosed parsed exports e e.decl of
                Just msg ->
                    Just msg

                Nothing ->
                    closureWalk parsed exports more


firstUnclosed : List MidRt.ParsedUserModule -> List TypeExport -> TypeExport -> RtAst.Decl -> Maybe String
firstUnclosed parsed exports e decl =
    firstClosed parsed exports e (declTypeNames decl)


firstClosed : List MidRt.ParsedUserModule -> List TypeExport -> TypeExport -> List String -> Maybe String
firstClosed parsed exports e names =
    case names of
        [] ->
            Nothing

        name :: rest ->
            case closureOfName parsed exports e name of
                Just msg ->
                    Just msg

                Nothing ->
                    firstClosed parsed exports e rest


closureOfName : List MidRt.ParsedUserModule -> List TypeExport -> TypeExport -> String -> Maybe String
closureOfName parsed exports e name =
    let
        ( owner, bare ) =
            case splitQualified name of
                Just parts ->
                    parts

                Nothing ->
                    ( e.owner, name )
    in
    if not (List.any (\m -> m.name == owner) parsed) then
        Just
            (typeImportErrorOf e "EXPORT"
                ("type '" ++ e.owner ++ "." ++ e.bare ++ "' names '" ++ owner ++ "." ++ bare ++ "', and no module '" ++ owner ++ "' is in this compile")
                ("a cross-module type name must name a module of this group by its HEADER name — check the spelling, or bring module " ++ owner ++ " into the group")
            )

    else if not (List.any (\o -> o.owner == owner && o.bare == bare) exports) then
        Just
            (typeImportErrorOf e "EXPORT"
                ("type '" ++ e.owner ++ "." ++ e.bare ++ "' names '" ++ owner ++ "." ++ bare ++ "', which module " ++ owner ++ " does not export")
                ("a type crosses a module only when its owner exports it — add `export type " ++ owner ++ "." ++ bare ++ "` to module " ++ owner ++ ", or replace the field with a pointer to a type it does export")
            )

    else
        Nothing


declTypeNames : RtAst.Decl -> List String
declTypeNames d =
    case d of
        RtAst.StructDecl sd ->
            List.concatMap memberTypeNames sd.members

        _ ->
            []


memberTypeNames : RtAst.StructMember -> List String
memberTypeNames member =
    case member of
        RtAst.MField f ->
            typeNames f.ty

        RtAst.MUnion fields ->
            List.concatMap (\f -> typeNames f.ty) fields


typeNames : RtAst.Type -> List String
typeNames ty =
    case ty of
        RtAst.TStruct name ->
            [ name ]

        RtAst.TPtr (RtAst.PStruct name) ->
            [ name ]

        RtAst.TArray elem _ ->
            typeNames elem

        _ ->
            []


-- ---------- (5) an exported SIGNATURE may only name exported types ----------


{-| §S2/R10: an `export` line's `OPtr` must name a type the SAME module
EXPORTS — otherwise a private layout crosses by signature, which is the
declaration-side closure rule's back door.  A pointer to ANOTHER module
(`*Foo.S` from Bar) is `Check.checkExportsMidc`'s refusal (it compares the
export's projected types against the defun's own), so this walk only judges the
names in the module's OWN namespace.
-}
signatureTypeError : List MidRt.ParsedUserModule -> Maybe String
signatureTypeError parsed =
    case parsed of
        [] ->
            Nothing

        m :: rest ->
            case firstSignatureError m m.exports of
                Just msg ->
                    Just msg

                Nothing ->
                    signatureTypeError rest


firstSignatureError : MidRt.ParsedUserModule -> List RtAst.Export -> Maybe String
firstSignatureError m exports =
    case exports of
        [] ->
            Nothing

        e :: rest ->
            case firstPrivateSignatureName m e e.sig.ty of
                Just bad ->
                    Just
                        (typeImportError m "EXPORT"
                            ("key '" ++ e.key ++ "' is exported with `*" ++ bad ++ "`, but module " ++ m.name ++ " does not export that type")
                            ("a signature may only spell a type the module EXPORTS — add `export type " ++ bad ++ "` to " ++ m.name ++ ", or keep the type out of the export's arrow")
                        )

                Nothing ->
                    firstSignatureError m rest


firstPrivateSignatureName : MidRt.ParsedUserModule -> RtAst.Export -> RtAst.OTy -> Maybe String
firstPrivateSignatureName m e ty =
    firstOf
        (List.filterMap
            (\name ->
                case splitQualified name of
                    Just ( owner, bare ) ->
                        if owner == m.name && not (List.member bare (bareNames m.typeExports)) then
                            Just name

                        else
                            Nothing

                    Nothing ->
                        Nothing
            )
            (otyPtrNames ty)
        )


bareNames : List String -> List String
bareNames names =
    List.filterMap
        (\name ->
            case splitQualified name of
                Just ( _, bare ) ->
                    Just bare

                Nothing ->
                    Just name
        )
        names


otyPtrNames : RtAst.OTy -> List String
otyPtrNames ty =
    case ty of
        RtAst.OPtr name ->
            [ name ]

        RtAst.OArrow a b ->
            otyPtrNames a ++ otyPtrNames b

        RtAst.OCon _ args ->
            List.concatMap otyPtrNames args

        RtAst.OForall _ t ->
            otyPtrNames t

        RtAst.OExists _ t ->
            otyPtrNames t

        _ ->
            []


firstOf : List String -> Maybe String
firstOf xs =
    case xs of
        [] ->
            Nothing

        x :: _ ->
            Just x


-- ---------- the injection ----------


{-| Every module's `decls` become `own ++ injected`: every OTHER module's
exported declaration, renamed `<Owner>.<Bare>` and with its field types
re-qualified into the exporter's namespace (see `renameType`).  A module never
re-imports its OWN exports — they are already bare in its own table.
-}
augmentModule : Dict String (List String) -> List TypeExport -> MidRt.ParsedUserModule -> MidRt.ParsedUserModule
augmentModule typeModules exports m =
    let
        injected =
            List.concatMap
                (\e ->
                    if e.owner == m.name then
                        []

                    else
                        [ renameDecl m.name e.owner e.bare e.decl ]
                )
                exports
    in
    { m | decls = m.decls ++ injected, typeModules = typeModules }


{-| The group's type-export table (module name -> its exported bare names), over
EVERY module of the group — a module that exports nothing is present with an
empty list, so the checker can tell "this module is here and keeps the type
private" from "no such module" (the J11 message split).
-}
groupTypeModules : List MidRt.ParsedUserModule -> List TypeExport -> Dict String (List String)
groupTypeModules parsed exports =
    List.foldl
        (\m acc ->
            Dict.insert m.name
                (List.filterMap
                    (\e ->
                        if e.owner == m.name then
                            Just e.bare

                        else
                            Nothing
                    )
                    exports
                )
                acc
        )
        Dict.empty
        parsed


{-| Rename an exported declaration for the IMPORTER: the name becomes
`<Owner>.<Bare>` and every field type is re-qualified by `renameType`.
-}
renameDecl : String -> String -> String -> RtAst.Decl -> RtAst.Decl
renameDecl importer owner bare d =
    case d of
        RtAst.StructDecl sd ->
            RtAst.StructDecl
                { name = owner ++ "." ++ bare
                , members = List.map (renameMember importer owner) sd.members
                }

        RtAst.EnumDecl ed ->
            RtAst.EnumDecl { name = owner ++ "." ++ bare, entries = ed.entries }

        RtAst.ExternDecl _ ->
            d


renameMember : String -> String -> RtAst.StructMember -> RtAst.StructMember
renameMember importer owner member =
    case member of
        RtAst.MField f ->
            RtAst.MField (renameField importer owner f)

        RtAst.MUnion fields ->
            RtAst.MUnion (List.map (renameField importer owner) fields)


renameField : String -> String -> RtAst.Field -> RtAst.Field
renameField importer owner f =
    { f | ty = renameType importer owner f.ty }


{-| THE VIEW-DEPENDENT RENAME (plan §B3, risk R1), total over every type
position an imported declaration can carry:

  * a BARE name `T` is the EXPORTER's own — it becomes `<Owner>.T` (including
    the exporter's self-reference `next : *T`);
  * a name already dotted with the IMPORTER's module (`<Importer>.T`) is the
    importer's own spelling of a type the exporter saw through it — it becomes
    bare `T`, which is how the importer names its own declarations;
  * any other dotted name (`<Third>.T`) is already qualified for the importer
    and is left alone (the closure rule guarantees `Third` exports it).

A missed position is loud in one direction only: an un-renamed bare `T` fails
J11 in the importer UNLESS the importer declares its own `T` — which is exactly
the silent case the `xmod-shadow` row exists for.
-}
renameType : String -> String -> RtAst.Type -> RtAst.Type
renameType importer owner ty =
    case ty of
        RtAst.TStruct name ->
            RtAst.TStruct (renameTypeName importer owner name)

        RtAst.TPtr (RtAst.PStruct name) ->
            RtAst.TPtr (RtAst.PStruct (renameTypeName importer owner name))

        RtAst.TArray elem n ->
            RtAst.TArray (renameType importer owner elem) n

        _ ->
            ty


renameTypeName : String -> String -> String -> String
renameTypeName importer owner name =
    if ByteString.startsWith (importer ++ ".") name then
        ByteString.slice (ByteString.length importer + 1) (ByteString.length name) name

    else if isDotted name then
        name

    else
        owner ++ "." ++ name


-- ---------- small shared readers ----------


{-| `Mod.Name` split at its FIRST `.` (`Nothing` for a bare name).  Hand-rolled
by `String.slice` walking, NOT `String.split`: this module rides in
osier-compiler/selfhost/manifest.json and `String.split` is OUT of the self-host
subset (the same measured constraint `cloneSource` above records — the only
oracle that sees it is `tools/qbe-bootstrap.sh --emit-check`).
-}
splitQualified : String -> Maybe ( String, String )
splitQualified name =
    splitQualifiedFrom 0 name


splitQualifiedFrom : Int -> String -> Maybe ( String, String )
splitQualifiedFrom i name =
    if i >= ByteString.length name then
        Nothing

    else if ByteString.slice i (i + 1) name == "." then
        Just ( ByteString.slice 0 i name, ByteString.slice (i + 1) (ByteString.length name) name )

    else
        splitQualifiedFrom (i + 1) name


isDotted : String -> Bool
isDotted name =
    case splitQualified name of
        Just _ ->
            True

        Nothing ->
            False


{-| A type-import refusal rendered in the USER LANE's shape (banner, file,
rule, `Hint:`, `-- <tag>` footer) — the same `MidErr.render` seam
`Mid.Rt.parseUserModule` and `userCollisions` use, so a reader of any of the
three reads one message shape.  The path is the OWNER's `.mid` (the file a
reader can open); `span = Nothing` is honest here — a header line has no span in
this AST.
-}
typeImportError : MidRt.ParsedUserModule -> String -> String -> String -> String
typeImportError m tag rule hint =
    MidErr.render
        { source = m.source, path = m.name ++ ".mid" }
        { tag = tag
        , title = MidErr.titleFor tag
        , rule = rule
        , hint = Just hint
        , key = Nothing
        , span = Nothing
        }


typeImportErrorOf : TypeExport -> String -> String -> String -> String
typeImportErrorOf e tag rule hint =
    MidErr.render
        { source = e.source, path = e.owner ++ ".mid" }
        { tag = tag
        , title = MidErr.titleFor tag
        , rule = rule
        , hint = Just hint
        , key = Nothing
        , span = Nothing
        }


{-| The M3 COLLISION RULES, defined against the EXPORT BLOCK's namespace (the
module NAME from the header qualifies every key — see `Mid.Rt.parseUserModule`).
A loud reject for each, because a silent merge here is a silent miscompile:

  * (a) a user key in the `Rt.*` namespace — the RESERVED compiler-internal
    runtime namespace.  This covers BOTH a user defun keyed `Rt.foo` and a
    user module NAMED `Rt` (its keys are all `Rt.*`).
  * (c) a user key colliding with a DSL/list position — SUBSUMED by (a): every
    DSL seat (`primDefuns`/`helperDefuns`/`gcProgram`) and every runtime
    surface key is spelled `Rt.*`, so rejecting a user `Rt.*` key prevents the
    splice's REPLACE arm from ever swapping a runtime/DSL defun for a user one.
  * (b) a user key defined by TWO user modules (or an Elm source — the bonus
    arm: `globals` is the merged Elm global table, so a `.mid` and an `.elm`
    module that both claim one key is caught here too).

`Ok ()` = no collision; the caller then splices the user surface over `[]`
(an ADD, never a REPLACE).

THE MESSAGES ARE `NS` `MidcError`s (the NAMING-PROBLEM family `Mid.Rt.elm`'s
own `namespaceError` sits in) RENDERED, banner to footer — `MidErr.render`,
not `MidErr.oneLine` (U16).  It used to be the one-liner, and that was a
measured DEFECT, not a preference: the SAME tag renders a full banner + rule +
hint in both `Mid.Rt` lanes (`Rt.elm:875`/`:880`), so a user whose `.mid`
claimed a reserved key read `NS: key 'Rt.foo' is in the reserved Rt.*
namespace` — the actionable half of the message (`rename the module or the
defun`) dropped by `oneLine`, which carries key/tag/rule only
(`Error.elm:320-327`).  One tag, one family, one shape.

THE PATH IS THE COLLIDING KEY'S OWN `.mid` (`keyPath`), which is the file a
reader can act on; the banner is the only place it appears, and it is what
`Mid.Rt`'s user lane already names (`<HeaderName>.mid`).  `ctx.source` is
`""` because the record is SPANLESS by construction (see `collision`), and
`render`'s `span = Nothing` path never reads the source — it drops the whole
snippet block (banner, blank, rule, [blank, hint], footer) and a test pins
that degradation.  So nothing here can print a gutter over text it does not
have, and no `.mid` text has to be threaded in to render an honest message.

The `err ` prefix is the DRIVER's (`Main.elm:94`, `run.js:561`), not this
payload's: the payload still starts with the banner, so `head -c 4` and the
`grep -q` consumers in `tools/qbe/` read the same framing they always did.

`key = Nothing` is still the right value (see `collision`): `render` never
prints `key` at all, and the RULE names the colliding key, so the message is
self-contained in both forms.

TAG, and why NOT `EXPORT`: all three refusals are about a KEY that may not be
used in that namespace, and the reader's move is a rename — `titleFor "EXPORT"`
is `BAD SIGNATURE`, which would mis-describe a collision the moment this seat
is ever rendered multi-line, while `titleFor "NS"` is `NAMING PROBLEM` and is
the tag `Mid.Rt.elm` already gives the module-name/qualification refusal.

WHY THE REASONS ARE IN THIS COMMENT AND NOT IN THE MESSAGES: each string used
to weld three things — the site (the key), the rule, and the rationale (why a
silent merge would be a miscompile). The rule and the fix are what a reader can
act on; the rationale is for whoever maintains the rules, so it lives above,
beside the judgment that enforces it.
-}
userCollisions : Dict String Int -> List MidRt.UserModule -> Result String ()
userCollisions globals modules =
    let
        keys =
            List.concatMap (\m -> List.map .key m.defuns) modules

        globalsSet =
            Set.fromList (Dict.keys globals)
    in
    case firstMatch (\k -> ByteString.startsWith "Rt." k) keys of
        Just k ->
            -- (a) The reserved namespace holds the compiler's own runtime
            -- (`rt_`/`q_Rt_` lowering symbols) AND every DSL seat
            -- (`primDefuns`/`helperDefuns`/`gcProgram`), so a user key there
            -- would let the splice's REPLACE arm swap an own-runtime defun for
            -- a user one. Renaming is the only fix, hence the hint.
            Err
                (MidErr.render
                    { source = "", path = keyPath modules k }
                    (collision
                        ("key '"
                            ++ k
                            ++ "' is in the reserved Rt.* namespace"
                        )
                        "rename the module or the defun"
                    )
                )

        Nothing ->
            case firstDuplicate keys of
                Just k ->
                    -- (b) A .mid key is namespaced by its module name, so two
                    -- modules may only claim one key by both being that module
                    -- — which is one defun too many, not a merge.
                    Err
                        (MidErr.render
                            { source = "", path = keyPath modules k }
                            (collision
                                ("key '"
                                    ++ k
                                    ++ "' is defined by two modules"
                                )
                                "a .mid key is namespaced by its module name — drop one of the two definitions"
                            )
                        )

                Nothing ->
                    case firstMatch (\k -> Set.member k globalsSet) keys of
                        Just k ->
                            -- (c) The bonus arm: `globals` is the merged Elm
                            -- global table, so a .mid and a .elm module that
                            -- both claim one key is caught here too (the
                            -- splice would ADD a second defun under one name).
                            Err
                                (MidErr.render
                                    { source = "", path = keyPath modules k }
                                    (collision
                                        ("key '"
                                            ++ k
                                            ++ "' collides with an Elm global — a .elm module already defines it"
                                        )
                                        "rename the .mid module or the Elm defun"
                                    )
                                )

                        Nothing ->
                            Ok ()


{-| The `.mid` the colliding key came from — the path the banner names.

A key is namespaced by its module name (`Mid.Rt.parseUserModule` refuses an
unqualified one), so exactly one module declares it in every case this seat
reaches, INCLUDING rule (b): two modules claiming one key can only be two
files both declaring `module A`, and `A.mid` is then the honest name for the
file to look at (the rule says "two modules" in words).

The `[]` arm is UNREACHABLE by construction — `keys` is built from these very
modules — and is kept total rather than partial: a banner with a group name
beats a banner with an empty path slot.
-}
keyPath : List MidRt.UserModule -> String -> String
keyPath modules k =
    case List.filter (\m -> List.any (\d -> d.key == k) m.defuns) modules of
        m :: _ ->
            m.name ++ ".mid"

        [] ->
            "the .mid group"


{-| ONE collision refusal: the `MidcError` this boundary builds, in ONE place,
the way `Mid.RtLang.Check`'s `reject`/`rejectDefun`/`bare` constructors decide
the record's shape for the judgment walk. `span = Nothing` is not a stub — this
seat has no position to offer (see `userCollisions`), and the record's
`Nothing` path is the one the renderer documents for exactly this case.

`key = Nothing` IS THE RIGHT VALUE HERE, argued rather than assumed: `key` is
the DEFUN the error is IN — the locator a reader uses in a file holding
hundreds of defuns — and a collision is not in a defun, it is about a key's
right to exist at all. So the RULE names the colliding key instead, which keeps
the message self-contained in the form it ships: `render` never prints `key`
(banner, rule, snippet, hint, footer), so a rule saying "this key ..." would
dangle there, and the one-line `oneLine` form prefixes `key` when it is set —
no longer this seat's payload (U16 renders), but the record is shared with the
seats that still read it. MEASURED with `key = Just k` (set first, from the
brief's "key where in hand"): the payload read
`err Rt.foo: NS: key 'Rt.foo' is in the reserved Rt.* namespace` — the key
twice. This is also the shape `Mid.Rt.elm`'s sibling `NS` seat already takes
(`namespaceError`, Rt.elm:1014-1027: rule names the key, `key = Nothing`), and
the reversal is this record's `key = Just <the key the rule names>` plus the
`collision` parameter that would then carry it.

The tag is fixed here because all three rules are the same family: a key in a
namespace it may not use. A future refusal of a DIFFERENT family at this
boundary takes its own tag rather than bending this one.
-}
collision : String -> String -> MidErr.MidcError
collision rule hint =
    { tag = "NS"
    , title = MidErr.titleFor "NS"
    , rule = rule
    , hint = Just hint
    , key = Nothing
    , span = Nothing
    }


{-| Inject the user modules' exported keys as Osier-side SCHEMES into the
checker env, so an Elm source can reference a mid key by qualified name
(`UserMid.answer`) and typecheck.  The scheme is the M3 PLACEHOLDER for M4's
real declared-type mapping (`exportScheme`): it honours the ARITY and the
`float`/known-scalar atoms, and reads `val`/unknown atoms as fresh polymorphic
variables (the conservative `Val a`).
-}
injectUserSchemes : Env -> List MidRt.UserModule -> Env
injectUserSchemes env modules =
    List.foldl
        (\m acc ->
            List.foldl (\e a -> Env.insert e.key (exportScheme e.sig) a) acc m.exports
        )
        env
        modules


{-| M4 — the Osier-side scheme for an export (the declared Osier types of the
M2 export block, mapped to the checker's type language).  This is where an
Osier call into an imported `.mid` defun is checked against the DECLARED types
(plan.md §2.5, the representation-pinned class mapping):

  * `val`  -> a FRESH polymorphic variable — the boxed `Val a` (§2.5: any
    boxed value; boxed scalars are NOT unboxed at the boundary).
  * `float` -> `Float` (boxed, ABI-pinned).
  * `word` -> the RIGID opaque type `Word` (a `TCon "Word" []` no Osier value
    inhabits) — §2.5's "an opaque Word (locally abstract)".  ENFORCED WITHOUT
    Phase-7 by two existing unifier facts, MEASURED: a concrete non-`Word`
    argument is a LOUD `CannotUnify` (name mismatch), and an unannotated
    literal (`5 : number`) is a LOUD `FlexConflict` — `bindVar`'s
    `propagate FNumber` rejects any non-Int/Float binding (Type.Unify.elm).  A
    `word`-typed export is therefore uncallable from a concrete Osier program,
    which is the sound reading of "opaque": no Osier value CAN be a raw word.
    THE ONE HONEST LEAK: a POLYMORPHIC Osier function passing its `a`-typed
    argument to a `word` export binds `a := Word` (an FNone var propagates
    trivially) — the classic phantom-escapes-through-polymorphism case, closed
    only by the Phase-7 locally-abstract machinery.
  * a type variable / quantifier / unknown `OCon` (`Ref s`) -> the M2
    conservative `:val` default (`Val a`) — WHERE THE PAYLOAD MAPPING STOPS:
    the quantifier/region semantics are Phase-7's, not mapped here.

The body is the declared arrow shape (`params -> result`, the M2-fix
quantifier unwrap via `splitArrow`), so an Osier reference checks at the right
ARITY (a saturated call to a `val -> val -> val` export checks as `a -> b ->
c`; too MANY args is a LOUD unify failure when it forces a non-function
result).  `quantifiers` are the fresh variables, in order; `word`'s rigid
`TCon` contributes none.
-}
exportScheme : RtAst.ExportSig -> Scheme
exportScheme sig =
    let
        ( params, result ) =
            RtAst.splitArrow sig.ty

        ( paramTys, n ) =
            mapTypes params 0

        ( resultTy, _ ) =
            otyToElm result n

        body =
            List.foldr Rep.TFun resultTy paramTys
    in
    { quantifiers = collectTypeVars body, body = body, bound = [] }


mapTypes : List RtAst.OTy -> Int -> ( List Type, Int )
mapTypes tys n =
    case tys of
        [] ->
            ( [], n )

        t :: rest ->
            let
                ( tt, n1 ) =
                    otyToElm t n

                ( restTys, n2 ) =
                    mapTypes rest n1
            in
            ( tt :: restTys, n2 )


otyToElm : RtAst.OTy -> Int -> ( Type, Int )
otyToElm ty n =
    case ty of
        RtAst.OVal ->
            ( freshVal n, n + 1 )

        RtAst.OFloat ->
            ( Rep.tFloat, n )

        RtAst.OWord ->
            ( Rep.TCon "Word" [], n )

        RtAst.OVar _ ->
            ( freshVal n, n + 1 )

        RtAst.OCon name args ->
            case scalarCon name args of
                Just t ->
                    ( t, n )

                Nothing ->
                    ( freshVal n, n + 1 )

        RtAst.OArrow a b ->
            let
                ( ta, n1 ) =
                    otyToElm a n

                ( tb, n2 ) =
                    otyToElm b n1
            in
            ( Rep.TFun ta tb, n2 )

        -- handoff-midc-xmod-types B6: `*Mod.S` is OPAQUE to Osier exactly as
        -- `word` is — the import boundary classifies registers, and a struct
        -- pointer is an `l` word.  Mapping it to the rigid `Word` is what makes
        -- it uncallable from concrete Osier code by the same two unifier facts
        -- `word` already relies on (and callable only through polymorphism's
        -- known leak), which is the honest state of the boundary, not a
        -- weakening for this atom.
        RtAst.OPtr _ ->
            ( Rep.TCon "Word" [], n )

        RtAst.OForall _ t ->
            otyToElm t n

        RtAst.OExists _ t ->
            otyToElm t n


freshVal : Int -> Type
freshVal n =
    Rep.TVar (Rep.var n Rep.KType Rep.FNone)


scalarCon : String -> List RtAst.OTy -> Maybe Type
scalarCon name args =
    case ( name, args ) of
        ( "Int", [] ) ->
            Just Rep.tInt

        ( "Float", [] ) ->
            Just Rep.tFloat

        ( "String", [] ) ->
            Just Rep.tString

        ( "Bool", [] ) ->
            Just Rep.tBool

        ( "Char", [] ) ->
            Just Rep.tChar

        ( "Word", [] ) ->
            -- M4: `Word` (uppercase, the §2.5 opaque-word spelling) is the SAME
            -- rigid opaque type as the lowercase `word` atom — a TCon no Osier
            -- value inhabits (see exportScheme's doc for the enforcement).
            Just (Rep.TCon "Word" [])

        _ ->
            Nothing


{-| The free type variables of a type, in first-appearance order.  The M3
placeholder scheme builds each `val`/unknown atom as a UNIQUE fresh variable,
so no dedup is needed — but `TFun`/`TCon` recursion keeps the order the
quantifiers must be listed in.
-}
collectTypeVars : Type -> List VarId
collectTypeVars t =
    case t of
        Rep.TVar v ->
            [ v ]

        Rep.TFun a b ->
            collectTypeVars a ++ collectTypeVars b

        Rep.TCon _ args ->
            List.concatMap collectTypeVars args

        Rep.TApp head args ->
            -- A stuck application's HEAD is a free variable like any other
            -- (the same reason `Rep.collectVars` counts it), and a resolved one
            -- has already been reduced by `Rep.zonk`.
            collectTypeVars head ++ List.concatMap collectTypeVars args

        Rep.TTuple ts ->
            List.concatMap collectTypeVars ts

        Rep.TRecord row ->
            List.concatMap (\( _, ft ) -> collectTypeVars ft) row.fields

        Rep.TLabel _ ->
            []

        Rep.TForall qs body ->
            -- A binder's ids are BOUND in its body, so they are not free
            -- variables of the type (the same skip `Env.collect` makes).
            List.filter (\v -> not (List.any (\q -> q.id == v.id) qs)) (collectTypeVars body)


{-| The group's user defun keys -> arity, for the merged globals table
(`FromAst.resolveGlobal` reads it; `Lower.completeArities` re-derives the
same arity from the defun's Lam).
-}
userArities : List MidRt.UserModule -> Dict String Int
userArities modules =
    Dict.fromList
        (List.concatMap
            (\m -> List.map (\d -> ( d.key, lamArity d )) m.defuns)
            modules
        )


{-| The merged user surface dict (key -> lowered Defun), the input to the
SAME splice the runtime surface goes through (`spliceSurface`, T25's ADD arm).
-}
userSurface : List MidRt.UserModule -> Dict String Defun
userSurface modules =
    Dict.fromList
        (List.concatMap
            (\m -> List.map (\d -> ( d.key, d )) m.defuns)
            modules
        )


lamArity : Defun -> Int
lamArity d =
    case d.value of
        Mid.Ir.Lam l ->
            List.length l.params

        _ ->
            0


firstMatch : (String -> Bool) -> List String -> Maybe String
firstMatch pred keys =
    case keys of
        [] ->
            Nothing

        k :: rest ->
            if pred k then
                Just k

            else
                firstMatch pred rest


firstDuplicate : List String -> Maybe String
firstDuplicate keys =
    firstDupHelp Set.empty keys


firstDupHelp : Set String -> List String -> Maybe String
firstDupHelp seen keys =
    case keys of
        [] ->
            Nothing

        k :: rest ->
            if Set.member k seen then
                Just k

            else
                firstDupHelp (Set.insert k seen) rest


{-| The group's schemes plus what the RECOVERY pass could not infer, plus the
group's node-type record (S2/M0b). This is `Qbe.Types`' input, not its output:
the table itself is built in `lowerAll`, where the program's defun keys are
known.
-}
type alias GroupSchemes =
    { schemes : List ( String, Scheme )
    , failures : List String
    , nodeTypes : Dict String (List ( Range, Type ))
    , refinedVars : Dict String (List Int)
    , holes : List ( String, Range, Type )
    }


{-| The GROUP's defun schemes and node types, recovered a SECOND time (see the
header's THE TYPE SEAT section for the cost and the failure policy). `units`
are the group's units as PARSED — they are LIFTED here exactly as
`Check.checkUserGroup` lifts them, so the scheme keys name the same (lifted)
functions the program will contain. The result also carries the corpus half:
`env0` is the group-checking environment, i.e. the corpus env plus every group
signature. The node-type record is keyed by MODULE NAME because a `Range` is
unique only within one file — the join resolves a binder against its OWN
unit's record.
-}
groupSchemes : Env -> List MidModule.Unit -> GroupSchemes
groupSchemes env units =
    let
        lifted =
            List.map (\unit -> ( ByteString.join "." unit.moduleName, Lift.liftFile unit.file )) units

        env0 =
            List.foldl (\( _, f ) e -> Env.merge e (Env.collectFile f)) env lifted
    in
    inferInOrder env0 lifted (QbeTypes.envSchemes env0) [] Dict.empty Dict.empty []


{-| `Check.checkInOrder`'s loop, for the schemes and node types only: infer
each unit against the env accumulated so far, folding its schemes in for the
next unit. An error is recorded and does not propagate (the group has already
been checked by `Check.checkUserGroup`, and this pass only ADDS information).
A unit whose re-inference fails contributes NO node types either (deny: a
defun of that unit keeps `BindersAbsent`).
-}
inferInOrder : Env -> List ( String, File.File ) -> List ( String, Scheme ) -> List String -> Dict String (List ( Range, Type )) -> Dict String (List Int) -> List ( String, Range, Type ) -> GroupSchemes
inferInOrder env files schemes failures nodeTypes refinedVars holes =
    case files of
        [] ->
            { schemes = schemes, failures = failures, nodeTypes = nodeTypes, refinedVars = refinedVars, holes = holes }

        ( modName, f ) :: rest ->
            case Infer.inferUnit env f of
                Ok checked ->
                    inferInOrder
                        (List.foldl (\( n, s ) e -> Env.insert n s e) env checked.schemes)
                        rest
                        (schemes ++ checked.schemes)
                        failures
                        (Dict.insert modName checked.nodeTypes nodeTypes)
                        (Dict.insert modName checked.refinedVars refinedVars)
                        (holes ++ checked.inferredHoles)

                Err err ->
                    inferInOrder env rest schemes (failures ++ [ Error.render err ]) nodeTypes refinedVars holes


{-| B6: the group's user modules' word-ABI tables, merged.  A key defined by
two user modules is already a loud reject (`userCollisions`), so the union is
collision-free.
-}
userAbi : List MidRt.UserModule -> Dict String (List Int)
userAbi modules =
    List.foldl Dict.union Dict.empty (List.map .abi modules)


{-| This unit, the same merge for the FLOAT-RESULT set: the group's user
modules' `floatRet` keys, merged.  A key is qualified by its own module's name
and `userCollisions` already refuses two modules claiming one key, so the union
is collision-free for the same reason `userAbi`'s is.
-}
userFloatRet : List MidRt.UserModule -> Set String
userFloatRet modules =
    List.foldl Set.union Set.empty (List.map .floatRet modules)


{-| EMITTER6 F1: the same merge for the DECLARED PARAMETER CLASSES — the table
the pointer-read refuse keys on (a `:val` argument slot may hold a reference, a
scalar one cannot).  Union-safe for the same reason `userAbi`'s is.
-}
userValParams : List MidRt.UserModule -> Dict String (List Bool)
userValParams modules =
    List.foldl Dict.union Dict.empty (List.map .valParams modules)


{-| (mid-c F2b) the same merge for the STRUCT-FIELD-CLASS table.

NOT a plain `Dict.union`, and the difference is the point: the keys here are
STRUCT TYPE NAMES, which are FILE-SCOPED (a `struct S` in one `.mid` module is
not another module's `S`), while `userAbi`'s keys are module-qualified defun
keys.  Two modules may therefore declare one struct name with different fields,
and a left-biased union would answer for whichever module came first.  The fold
ORs instead: a name any module's declaration says MAY hold a reference stays
`True`, so a name collision can only ever ADD a refusal, never silently drop
one.  MEASURED: the corpus (170 groups) has no group with two same-named struct
declarations, so this branch is a safety net, not a live collision.
-}
userStructRef : List MidRt.UserModule -> Dict String Bool
userStructRef modules =
    List.foldl (\m acc -> MidRt.structRefMerge acc m.structRef) Dict.empty modules


{-| (mid-c F2b) the per-defun STRUCT-PARAMETER table's merge.  These keys ARE
module-qualified defun keys (`userCollisions` already refuses two modules
claiming one), so the plain union `userAbi` uses is collision-free for exactly
the same reason.
-}
userStructParam : List MidRt.UserModule -> Dict String (List String)
userStructParam modules =
    List.foldl Dict.union Dict.empty (List.map .structParam modules)


{-| (mid-c G2) the UNROOTABLE-REFERENCE table's merge — the `userStructRef`
rule one table over: OR, so a name collision can only ADD a refusal.
-}
userStructUnrooted : List MidRt.UserModule -> Dict String Bool
userStructUnrooted modules =
    List.foldl (\m acc -> MidRt.structUnrootedMerge acc m.structUnrooted) Dict.empty modules


{-| (mid-c G2) the per-defun PARAM ROOT table's merge — the `userStructParam`
rule (module-qualified keys, so the plain union is collision-free).
-}
userStructParamRoots : List MidRt.UserModule -> Dict String (List (List Int))
userStructParamRoots modules =
    List.foldl Dict.union Dict.empty (List.map .structParamRoots modules)


lowerAll :
    MidRt.Runtime
    -> Flags
    -> Dict String Int
    -> Dict String (List ( Range, Type ))
    -> GroupSchemes
    -> Dict String (List Int)
    -> List MidModule.Unit
    -> { surf : Dict String Defun
       , abi : Dict String (List Int)
       , floatRet : Set String
       , valParams : Dict String (List Bool)
       , structRef : Dict String Bool
       , structParam : Dict String (List String)
       , structUnrooted : Dict String Bool
       , structParamRoots : Dict String (List (List Int))
       }
    -> String
    -> Result String Emitted
lowerAll rt flags globals nodeTypesByModule groupTypes refinedVarsByModule units userTables entryKey =
    reserveRtName units
        |> Result.andThen (\_ -> compileAllJoin globals units nodeTypesByModule refinedVarsByModule flags.typeCtlLit)
        -- The unsafe-node audit (osier-rawnodes): runs over the ELM PROGRAM
        -- only — the front end's (FromAst) output, born in `compileAllJoin`.
        -- It fails loudly if an `Unsafe` node appears outside the Rt.*
        -- namespace THERE (i.e. if the front end ever emits one), and passes
        -- the program through unchanged — byte identity of the emitted .ssa is
        -- this seat's inertness proof.  The `.mid` surface is NOT audited by
        -- it: the runtime's Rt.* defuns AND the group's user .mid defuns join
        -- AFTER this pass (rtProgram/userProgram below) and are the SANCTIONED
        -- unsafe lane — they carry Unsafe nodes (RawMkValue/RawCall/...) by
        -- design, gated instead by Mid.RtLang.Check's J1 class checks and J3
        -- rawcall signature table (see Mid.Audit's header for the span).
        |> Result.andThen
            (\joined0 ->
                Result.map (\p -> { joined0 | program = p }) (Audit.run joined0.program)
            )
        |> Result.andThen
            (\joined ->
                let
                    program =
                        joined.program

                    binderPerDefun =
                        joined.binderPerDefun

                    refinedPerDefun =
                        joined.refinedPerDefun
                in
                -- THE Rt INJECTION (osier-consspike): the Mid-written runtime
                -- joins HERE — after the audit (which would pass it trivially:
                -- every Rt key is legal) and after Flatten (whose rewriter
                -- rightly rejects raw nodes; Rt code is already final), but
                -- BEFORE Lower, where the used-prim census seeds the injected
                -- defuns into reachability.  QBE_NOMIDRT=1 withholds the whole
                -- program: no Rt defun exists, no seed fires, and the emitted
                -- .ssa is byte-identical to the pre-Rt baseline (the corpus
                -- attribution proof).
                let
                    rtProgramR =
                        if flags.midRt then
                            -- M1: the surface pipeline (runtime.mid ->
                            -- Parse -> Check -> LowerToIr) is RESULT-VALUED:
                            -- a bad surface text failed the compile at the
                            -- once-per-process `Mid.Rt.load` in Main — so the
                            -- record here is always a parse-success, and a
                            -- check/lower failure still fails through the
                            -- existing Err plumbing.  T18: `programPair`
                            -- splices over the WHOLE DSL program (prim ++
                            -- helper ++ gc) and splits the halves, so the gc
                            -- half appended under midGc is the SPLICED half
                            -- (surface-migrated collector defuns at their
                            -- gcProgram positions), not the raw DSL list —
                            -- appending `RtGc.gcProgram` here again would
                            -- duplicate every collector defun (the DSL entry
                            -- is a tripwire seat once migrated) and emit the
                            -- tripwire's `Rt.*.surface-seat` RawCall.
                            Result.map
                                (\( primHalf, gcHalf ) ->
                                    primHalf
                                        ++ (if flags.midGc then
                                                gcHalf

                                            else
                                                []
                                           )
                                )
                                (rt.programPair flags.consArr flags.rec flags.eqPtrFast)

                        else
                            Ok []

                    -- M3: the group's USER .mid defuns join through the SAME
                    -- splice as the runtime's own surface (T25's ADD arm — a
                    -- user key has no DSL position, so `spliceSurface` appends
                    -- every defun, ascending by key).  Reusing the splice keeps
                    -- ONE merge path; the collision check in compileGroup has
                    -- already rejected any user key that would REPLACE a DSL/
                    -- runtime seat, so the ADDs here are collision-free.
                    userProgramR =
                        MidRt.spliceSurface userTables.surf []
                in
                Result.map2 (\rtProgram userProgram -> ( rtProgram, userProgram )) rtProgramR userProgramR
                    |> Result.andThen
                        (\( rtProgram, userProgram ) ->
                            let
                                -- THE TYPE TABLE (monomorphisation S1 + S2). Built HERE
                                -- because `program` fixes the table's domain — the defun
                                -- keys the passes below actually see. S1: the defun-granular
                                -- half (schemes). S2: the per-BINDER half — every defun of a
                                -- CHECKED unit gets `Binders <binderId -> Type>` from the
                                -- FromAst binder join against the checker's node-type
                                -- record (see Mid.Qbe.Types's header for the totality and
                                -- deny-by-default doctrine); defuns of unchecked units keep
                                -- `BindersAbsent`. STILL READ BY NOTHING: S5's specialiser
                                -- is the consumer, and the byte-identity oracle below is
                                -- the proof this step changes no emitted output.
                                typeTable =
                                    List.foldl QbeTypes.note
                                        (QbeTypes.fromSchemes (Set.fromList (List.map .key (program ++ rtProgram ++ userProgram))) groupTypes.schemes
                                            |> QbeTypes.withBinders binderPerDefun
                                        )
                                        groupTypes.failures
                            in
                            (if flags.flatten then
                                QbeFlatten.run program

                             else
                                Ok program
                            )
                                |> Result.andThen
                                    (\flatProgram ->
                                        let
                                            emitProgram =
                                                flatProgram ++ rtProgram ++ userProgram

                                            arities =
                                                completeArities globals (program ++ rtProgram ++ userProgram)
                                        in
                                        (if flags.mono then
                                            -- S5/M2: the specialiser runs LAST (on the
                                            -- flattened program the emitter will see) and
                                            -- hands down a program with the clones
                                            -- appended plus a type table carrying one
                                            -- MONOTYPE entry per clone.
                                            QbeMono.run typeTable refinedPerDefun arities emitProgram entryKey

                                         else
                                            -- QBE_NOMONO=1: the pre-S5 emission, byte for
                                            -- byte — no clone exists, no table entry is
                                            -- added, and no pass decision is reported.
                                            Ok { program = emitProgram, table = typeTable, note = "" }
                                        )
                                            |> Result.andThen
                                                (\specialised ->
                                                    -- DEFUNCTIONALIZE v1 (U1): the pass runs
                                                    -- BETWEEN the specialiser and the emitter —
                                                    -- post-Mono, pre-Lower.  Post-Mono means it
                                                    -- creates no clone candidate (Mono has
                                                    -- finished, `cloneCap` is never consulted),
                                                    -- and pre-Lower means the arity table below is
                                                    -- recomputed from ITS output, so a lifted
                                                    -- `defunc$…` defun gets its dispatch entry for
                                                    -- free.  (It used to be gated on `wordVal`
                                                    -- as well; that flag is gone with the val
                                                    -- arm — VAL-REMOVAL 0.4.)
                                                    let
                                                        defunced =
                                                            if flags.defunc then
                                                                QbeDefunc.run specialised.program

                                                            else
                                                                { program = specialised.program, counts = QbeDefunc.zeroCounts }

                                                        -- THE AFFINE ANALYSIS (U1): the pass runs
                                                        -- immediately AFTER the defunctionaliser and
                                                        -- BEFORE the emitter, the same seat, and it
                                                        -- RETURNS THE PROGRAM UNCHANGED — it only
                                                        -- counts (see Mid/Qbe/Affine.elm).  Its
                                                        -- own knob is the only gate since the arm
                                                        -- flag went (VAL-REMOVAL 0.4).
                                                        -- `QBE_NOAFFINE=0` skips it (the rollback
                                                        -- hatch); `QBE_AFFINECENSUS=1` is what makes
                                                        -- its one `# affine:` line visible.
                                                        affined =
                                                            if flags.affine then
                                                                QbeAffine.run defunced.program

                                                            else
                                                                { program = defunced.program, counts = QbeAffine.zeroCounts, note = "" }
                                                    in
                                                    -- B6: the ABI class table is the RUNTIME's
                                                    -- (signature-derived, merged with
                                                    -- Mid.Rt.rawAbi) UNION every group user
                                                    -- module's — so a user defun whose declared
                                                    -- signature is all word-class lowers with
                                                    -- the word ABI.  A user key can never
                                                    -- collide with a runtime one (the
                                                    -- `Rt.*` namespace is reserved), so the
                                                    -- union's order cannot matter.
                                                    case layoutOf flags of
                                                        Err msg ->
                                                            Err msg

                                                        Ok layout ->
                                                            QbeLower.lowerWithCensus
                                                                -- VR3b1: THE ONE PLACE the knob
                                                                -- selects the layout INSTANCE.  VAL-REMOVAL U1a:
                                                                -- `QBE_WORDWIDTH` picks the WORD instance's width, and
                                                                -- Lower refuses the w32 one loudly until U1b/U1c.
                                                                layout
                                                                { rt
                                                                    | abi = Dict.union rt.abi userTables.abi
                                                                    , floatRet = Set.union rt.floatRet userTables.floatRet
                                                                    , valParams = Dict.union rt.valParams userTables.valParams
                                                                    , structRef = MidRt.structRefMerge rt.structRef userTables.structRef
                                                                    , structParam = Dict.union rt.structParam userTables.structParam
                                                                    , structUnrooted = MidRt.structUnrootedMerge rt.structUnrooted userTables.structUnrooted
                                                                    , structParamRoots = Dict.union rt.structParamRoots userTables.structParamRoots
                                                                }
                                                                flags.rep
                                                                flags.primDirect
                                                                flags.midCons
                                                                flags.rtLean
                                                                flags.consArr
                                                                flags.rec
                                                                flags.typeSpec
                                                                flags.cseLevel
                                                                flags.midGcYoung
                                                                { leafFree = flags.leafFree
                                                                , fastPayload = flags.fastPayload
                                                                }
                                                                specialised.table
                                                                (completeArities globals affined.program)
                                                                affined.program
                                                                entryKey
                                                                |> Result.map
                                                                    (\( il, lowCensus ) ->
                                                                        { note = noteOf flags joined.census (QbeLower.censusSummary lowCensus) specialised.note affined.note (QbeLower.applySiteLines lowCensus)
                                                                        , il = thenMergeClones flags (thenDropDeadDefuns flags (QbePeephole.optimize il))
                                                                        }
                                                                    )
                                                )
                                )
                        )
            )


{-| U1/P2: THE DEAD DEFUNS GO, LAST, ON THE PRINTED-FORM IL.  The seat is
after the peephole because both earlier passes can only REMOVE references (a
forwarded blit's source, a renamed load's temp), never add one, so nothing a
reachability walk reads is stale.  It used to be gated on `wordVal` too (the
pass reasons on word-arm IL only); that flag is gone with the arm
(VAL-REMOVAL 0.4), so `deadFn` is the whole gate.
-}
thenDropDeadDefuns : Flags -> QbeIl.Module -> QbeIl.Module
thenDropDeadDefuns flags il =
    if flags.deadFn then
        QbePeephole.dropUnreachable il

    else
        il


{-| U2/P3: THE MONO CLONES GO, LAST, ON THE PRINTED-FORM IL — after the dead
defuns, so the group scan walks only functions something can still enter (a
clone reachable from nothing cannot be a representative).
`cloneMerge` is the rollback hatch (mirroring `deadFn`); the `wordVal` conjunct
it used to carry went with the arm (VAL-REMOVAL 0.4).
-}
thenMergeClones : Flags -> QbeIl.Module -> QbeIl.Module
thenMergeClones flags il =
    if flags.cloneMerge then
        dedupeClones il

    else
        il


-- ==================== U2/P3: MONO-CLONE DEDUP ====================
-- TWO CLONES OF ONE SOURCE DEFUN LOWER TO TWO FUNCTIONS WITH THE SAME BODY.
-- The specialiser makes one clone per monotype its call sites demand
-- (`Monomorphise.decide`: `cloneKey = callee "++" "$" "++" pretty`), and Lower
-- mangles that key into the QBE name — so a clone's name is `q_` ++ the mangle
-- of `<callee>$<monotype>`, whose FIRST `_x24` is exactly the clone separator.
-- The bodies are the same source code at different type instantiations; on the
-- word arm the narrowing types are erased, so the emitted bodies are the same
-- text modulo the fresh names Lower hands out (temps and labels).  Merging them
-- keeps ONE body and redirects every reference at it — the call sites and the
-- `$desc` data items alike.
--
-- SAME-SOURCE-KEY ONLY, and the two exclusions are BY NAME, not by trusting
-- the key cut: a lambda's name is `cloN_…` (no `q_` prefix) and a lifted
-- `defunc$…` defun's key cuts at `defunc` (its first `_x24`), so both would
-- otherwise group with DEFUNCT SIBLINGS whose bodies happen to be identical.
-- That would be a semantic change: `==` on closures is reference equality, so
-- two distinct lambdas must stay two functions.  They are excluded here and
-- cost the 1.8 MB the plan leaves on the table by rule (§2 P3, §4(6)).
--
-- THE GROUP HAS NO "CLONE ONLY" CONDITION, because the base is the same
-- source defun: a clone's key is `<base key>$<monotype>`, so the base's own
-- name IS the cut.  MEASURED on the corpus (`cmporder`: `CmpOrder.show` plus
-- its Int and Float clones lower to three identical bodies) — excluding the
-- base would keep one clone as the representative and save one body fewer.
--
-- A GROUP REQUIRES MORE THAN AN EQUAL BODY (plan §5 R5): the kept clone
-- receives nothing from the descriptor that used to point at the deleted one —
-- its `(arity, ncaps)` words are the closure's CALL ARITY and are read by
-- `rt_callN` — so a group also needs equal `$desc` arity words.  The param ABI
-- types, the return type and the env flag are compared by the canonical body
-- below (a function's whole shape, not a re-derived summary of it: a
-- hand-written field list is how a new `Il.Inst` constructor gets missed).
--
-- THE CANONICAL BODY is the function with its fresh names replaced by rank
-- (`%t17` and `%s3` are local to one function, so any BIJECTION over them
-- preserves the body exactly, and two bodies that compare equal under one are
-- equal up to a renaming).  Every temporary the function DEFINES is in the
-- rename set as well as every one it reads, so no raw name survives to be
-- matched against a canonical one by accident.


{-| The comparable identity of one clone: its source key, its canonical body,
and the `(arity, ncaps)` words of every `$desc` that names it.  A group is
exactly a set of candidates whose three fields are equal.
-}
type alias CloneKey =
    { source : String
    , body : QbeIl.Func
    , descs : List ( Int, Int )
    }


dedupeClones : QbeIl.Module -> QbeIl.Module
dedupeClones m =
    let
        descs =
            cloneDescs m.funcs m.datas

        candidates =
            List.filter isMergeableClone m.funcs

        keys =
            Dict.fromList (List.map (\f -> ( f.name, cloneKey descs f )) candidates)

        keyOf f =
            Dict.get f.name keys

        -- groups, each in MODULE ORDER, in the order its first member appeared
        groups =
            List.foldl
                (\f acc ->
                    let
                        k =
                            keyOf f
                    in
                    if List.any (\( gk, _ ) -> gk == k) acc then
                        List.map
                            (\( gk, mem ) ->
                                if gk == k then
                                    ( gk, mem ++ [ f ] )

                                else
                                    ( gk, mem )
                            )
                            acc

                    else
                        acc ++ [ ( k, [ f ] ) ]
                )
                []
                candidates

        -- THE REPRESENTATIVE IS THE SHORTEST NAME (ties: module order).  The
        -- plan says "keep the FIRST in module order"; MEASURED on the selfhost,
        -- that rule GROWS the emit by +4.8 MB (85,849,223 -> 90,648,542 B)
        -- while deleting the same 185 functions, because P2 has already
        -- dropped the base of most groups, so the first survivor is a clone
        -- whose mangled monotype name runs 200-600 characters and every base
        -- name a call site carried (15-21) is replaced by one of those.  The
        -- bodies of a group are equal by construction, so ANY member is a
        -- valid representative and the shortest one is the cheapest.
        rename =
            List.foldl
                (\mem acc ->
                    case mem of
                        [] ->
                            acc

                        first :: _ ->
                            let
                                rep =
                                    List.foldl
                                        (\f best ->
                                            if ByteString.length f.name < ByteString.length best.name then
                                                f

                                            else
                                                best
                                        )
                                        first
                                        mem
                            in
                            List.foldl
                                (\f a ->
                                    if f.name == rep.name then
                                        a

                                    else
                                        Dict.insert f.name rep.name a
                                )
                                acc
                                mem
                )
                Dict.empty
                (List.map Tuple.second groups)
    in
    if Dict.isEmpty rename then
        m

    else
        { m
            | funcs =
                m.funcs
                    |> List.filter (\f -> not (Dict.member f.name rename))
                    |> List.map (\f -> { f | blocks = List.map (renameSymbols rename) f.blocks })
            , datas = List.map (\d -> { d | items = List.map (renameDataItem rename) d.items }) m.datas
        }


{-| A candidate: not exported (an exported symbol is never deleted and is never
used as a representative either — the runtime links some by name), a
`q_`-prefixed name (a lambda is not), and not a lifted `defunc$` defun.  A
BASE defun is a candidate: a clone's key is `<base key>$<monotype>`, so the
base's own name IS the group's source key (the plan's cut), and a group of one
base plus N clones with the same body is the same sound merge — and the base
is usually the group's SHORTEST name, so it usually is the representative.
-}
isMergeableClone : QbeIl.Func -> Bool
isMergeableClone f =
    not f.export_
        && ByteString.startsWith "q_" f.name
        && not (ByteString.startsWith "q_defunc_x24" f.name)


{-| The source key: the name up to its FIRST `_x24` — the plan's cut, and
nothing else.  HAND-ROLLED: `String.split` is NOT in the selfhost subset
(`Mid/Interp`'s SUBSET SPELLINGS note), and this file rides in
osier-compiler/selfhost/manifest.json — MEASURED: written with `String.split`
it passed `build.sh`, TestMain and every fixture gate and then refused the
self-host emit with `unknown name: String.split`, which is the one oracle that
sees it (`tools/qbe-bootstrap.sh --emit-check`).
-}
cloneSource : String -> String
cloneSource name =
    ByteString.fromList (cloneChars (ByteString.toList name))


cloneChars : List Char -> List Char
cloneChars chars =
    case chars of
        '_' :: 'x' :: '2' :: '4' :: _ ->
            []

        c :: rest ->
            c :: cloneChars rest

        [] ->
            []


cloneKey : Dict String (List ( Int, Int )) -> QbeIl.Func -> CloneKey
cloneKey descs f =
    { source = cloneSource f.name
    , body = canonicalClone f
    , descs = Maybe.withDefault [] (Dict.get f.name descs)
    }


{-| Every `(arity, ncaps)` pair a data item spells at a function symbol: the
`$desc` shape is `l $code, w <arity>, w <ncaps>` (Lower's `globalDescs` and
`lowerClosure`), so the two words that FOLLOW a `DRef` to a function are its
descriptor's arity words.  A `DRef` with no such tail is not a descriptor.
-}
cloneDescs : List QbeIl.Func -> List QbeIl.DataDef -> Dict String (List ( Int, Int ))
cloneDescs funcs datas =
    let
        names =
            Set.fromList (List.map .name funcs)

        add ( n, w ) acc =
            Dict.update n (\existing -> Just (Maybe.withDefault [] existing ++ [ w ])) acc
    in
    List.foldl
        (\d acc -> List.foldl add acc (descPairs names d.items))
        Dict.empty
        datas


descPairs : Set String -> List QbeIl.DataItem -> List ( String, ( Int, Int ) )
descPairs names items =
    case items of
        QbeIl.DRef n :: QbeIl.DWord a :: QbeIl.DWord b :: rest ->
            if Set.member n names then
                ( n, ( a, b ) ) :: descPairs names rest

            else
                descPairs names (QbeIl.DWord a :: QbeIl.DWord b :: rest)

        _ :: rest ->
            descPairs names rest

        [] ->
            []


canonicalClone : QbeIl.Func -> QbeIl.Func
canonicalClone f =
    let
        tempMap =
            Dict.fromList
                (List.indexedMap (\i n -> ( n, "~" ++ ByteString.fromInt i )) (Set.toList (funcTemps f)))

        labelMap =
            Dict.fromList (List.indexedMap (\i b -> ( b.label, "@~" ++ ByteString.fromInt i )) f.blocks)

        sub name =
            Maybe.withDefault name (Dict.get name tempMap)

        arg a =
            case a of
                QbeIl.Tmp t ->
                    QbeIl.Tmp (sub t)

                _ ->
                    a

        lbl l =
            Maybe.withDefault l (Dict.get l labelMap)

        block b =
            { label = lbl b.label
            , body = List.map (\i -> mapArgs arg (mapDefs sub i)) b.body
            , jump = mapJumpLabels lbl (mapJumpArgs arg b.jump)
            }
    in
    { f
        | name = ""
        , export_ = False
        , params = List.map (\( n, t ) -> ( sub n, t )) f.params
        , blocks = List.map block f.blocks
    }


{-| Every temporary the function NAMES — the parameters first, then each
instruction's defined temp and its operands, block by block — as a SET (rank
order, not appearance order: any fixed bijection decides the same equality).
-}
funcTemps : QbeIl.Func -> Set String
funcTemps f =
    let
        add name acc =
            case name of
                Nothing ->
                    acc

                Just n ->
                    Set.insert n acc

        addArg a acc =
            case a of
                QbeIl.Tmp t ->
                    Set.insert t acc

                _ ->
                    acc

        addInst i acc =
            List.foldl addArg
                (List.foldl add acc (instDefs i))
                (instArgs i)

        block b acc =
            case b.jump of
                QbeIl.Jnz c _ _ ->
                    addArg c acc

                QbeIl.Ret (Just a) ->
                    addArg a acc

                _ ->
                    acc
    in
    List.foldl
        (\b acc -> block b (List.foldl addInst acc b.body))
        (List.foldl (\( n, _ ) acc -> Set.insert n acc) Set.empty f.params)
        f.blocks


instDefs : QbeIl.Inst -> List (Maybe String)
instDefs i =
    case i of
        QbeIl.Bin r _ _ _ _ ->
            [ r ]

        QbeIl.Cmp r _ _ _ _ ->
            [ r ]

        QbeIl.Load r _ _ _ ->
            [ r ]

        QbeIl.Call r _ _ _ ->
            [ r ]

        QbeIl.Unary r _ _ _ ->
            [ r ]

        QbeIl.Alloc r _ ->
            [ Just r ]

        QbeIl.Store _ _ _ ->
            []

        QbeIl.Blit _ _ _ ->
            []

        QbeIl.TailCall _ _ _ ->
            []

        QbeIl.Cmt _ ->
            []


instArgs : QbeIl.Inst -> List QbeIl.Arg
instArgs i =
    case i of
        QbeIl.Bin _ _ _ a b ->
            [ a, b ]

        QbeIl.Cmp _ _ _ a b ->
            [ a, b ]

        QbeIl.Load _ _ _ a ->
            [ a ]

        QbeIl.Store _ v a ->
            [ v, a ]

        QbeIl.Blit s d _ ->
            [ s, d ]

        QbeIl.Call _ _ tgt args ->
            tgt :: List.concatMap callArgArgs args

        QbeIl.TailCall _ tgt args ->
            tgt :: List.concatMap callArgArgs args

        QbeIl.Unary _ _ _ a ->
            [ a ]

        QbeIl.Alloc _ _ ->
            []

        QbeIl.Cmt _ ->
            []


callArgArgs : QbeIl.CallArg -> List QbeIl.Arg
callArgArgs c =
    case c of
        QbeIl.ArgVal _ a ->
            [ a ]

        QbeIl.ArgEnv a ->
            [ a ]

        QbeIl.ArgEllipsis ->
            []


-- THE WALKS BELOW ARE TOTAL OVER THE IL ON PURPOSE (no wildcard on an
-- instruction, a jump or a call argument): a new `Il.Inst` constructor is a
-- COMPILE ERROR here rather than a field the dedupe silently compares raw.


mapArgs : (QbeIl.Arg -> QbeIl.Arg) -> QbeIl.Inst -> QbeIl.Inst
mapArgs g i =
    let
        ca c =
            case c of
                QbeIl.ArgVal t a ->
                    QbeIl.ArgVal t (g a)

                QbeIl.ArgEnv a ->
                    QbeIl.ArgEnv (g a)

                QbeIl.ArgEllipsis ->
                    QbeIl.ArgEllipsis
    in
    case i of
        QbeIl.Bin r t op a b ->
            QbeIl.Bin r t op (g a) (g b)

        QbeIl.Cmp r t op a b ->
            QbeIl.Cmp r t op (g a) (g b)

        QbeIl.Load r t op a ->
            QbeIl.Load r t op (g a)

        QbeIl.Store st v a ->
            QbeIl.Store st (g v) (g a)

        QbeIl.Blit s d n ->
            QbeIl.Blit (g s) (g d) n

        QbeIl.Call r t tgt args ->
            QbeIl.Call r t (g tgt) (List.map ca args)

        QbeIl.TailCall t tgt args ->
            QbeIl.TailCall t (g tgt) (List.map ca args)

        QbeIl.Unary r t op a ->
            QbeIl.Unary r t op (g a)

        QbeIl.Alloc r n ->
            QbeIl.Alloc r n

        QbeIl.Cmt s ->
            QbeIl.Cmt s


mapDefs : (String -> String) -> QbeIl.Inst -> QbeIl.Inst
mapDefs g i =
    case i of
        QbeIl.Bin r t op a b ->
            QbeIl.Bin (Maybe.map g r) t op a b

        QbeIl.Cmp r t op a b ->
            QbeIl.Cmp (Maybe.map g r) t op a b

        QbeIl.Load r t op a ->
            QbeIl.Load (Maybe.map g r) t op a

        QbeIl.Call r t tgt args ->
            QbeIl.Call (Maybe.map g r) t tgt args

        QbeIl.Unary r t op a ->
            QbeIl.Unary (Maybe.map g r) t op a

        QbeIl.Alloc r n ->
            QbeIl.Alloc (g r) n

        QbeIl.Store st v a ->
            QbeIl.Store st v a

        QbeIl.Blit s d n ->
            QbeIl.Blit s d n

        QbeIl.TailCall t tgt args ->
            QbeIl.TailCall t tgt args

        QbeIl.Cmt s ->
            QbeIl.Cmt s


mapJumpArgs : (QbeIl.Arg -> QbeIl.Arg) -> QbeIl.Jump -> QbeIl.Jump
mapJumpArgs g j =
    case j of
        QbeIl.Jnz c a b ->
            QbeIl.Jnz (g c) a b

        QbeIl.Ret (Just a) ->
            QbeIl.Ret (Just (g a))

        QbeIl.Jmp _ ->
            j

        QbeIl.Ret Nothing ->
            j

        QbeIl.Hlt ->
            j

        QbeIl.Fallthrough ->
            j


mapJumpLabels : (String -> String) -> QbeIl.Jump -> QbeIl.Jump
mapJumpLabels g j =
    case j of
        QbeIl.Jmp l ->
            QbeIl.Jmp (g l)

        QbeIl.Jnz c a b ->
            QbeIl.Jnz c (g a) (g b)

        QbeIl.Ret _ ->
            j

        QbeIl.Hlt ->
            j

        QbeIl.Fallthrough ->
            j


-- `mapArgs` and `mapDefs` are composed at their call sites; the two are
-- independent fields of one instruction, so the order cannot matter.


{-| THE REWRITE: every symbol an instruction or a jump names, in every operand
position — a `Call`/`TailCall` target is one of them, so the target rewrite is
not a separate rule.  Only names in `ren` (the deleted clones) move.
-}
renameSymbols : Dict String String -> QbeIl.Block -> QbeIl.Block
renameSymbols ren b =
    { b
        | body = List.map (mapArgs (renameSymbol ren)) b.body
        , jump = mapJumpArgs (renameSymbol ren) b.jump
    }


renameSymbol : Dict String String -> QbeIl.Arg -> QbeIl.Arg
renameSymbol ren a =
    case a of
        QbeIl.Sym n ->
            QbeIl.Sym (Maybe.withDefault n (Dict.get n ren))

        _ ->
            a


renameDataItem : Dict String String -> QbeIl.DataItem -> QbeIl.DataItem
renameDataItem ren item =
    case item of
        QbeIl.DRef n ->
            QbeIl.DRef (Maybe.withDefault n (Dict.get n ren))

        _ ->
            item


{-| The emitted note: the specialiser's report, plus — under `QBE_TYPECENSUS=1`
ONLY — Gap-E E1's join census, plus — under `QBE_LOWCENSUS=1` ONLY — the
lowering's own counters, plus — under `QBE_AFFINECENSUS=1` ONLY — the affine
analysis's counters (U1: the pass itself is ON by default but its REPORT is a
measurement hatch, because a diagnostic line prepended to every artifact would
move the whole corpus baseline and U1's contract is that it does not move). All
are `#` comments, and all are EMPTY by default, so the corpus baseline is
byte-identical with the hatches off. It is ONE line even when all four are
present: `prependNote` prefixes a single `# `, so a newline inside the note
would emit an unprefixed line and qbe would reject it. The `lowcensus:` payload
is the FIRST field, so a reader of a `# lowcensus: …` line can cut at the first
`join:`/`mono:` boundary.

THE APPLY-SITE CENSUS (apply-dispatch U0) is the ONE note that is MULTI-LINE:
its static half is one `applysite: <id> <shape> <n> <tail> <callee> <defun>` row
PER SITE (Mid.Qbe.Lower.applySiteLines, `Dict.keys` order), so every row after
the first carries its own `# `. `<callee>` is `-` where the callee is not
statically named and the DEFUN is the LAST column because a monomorphised
clone's key embeds its type signature and so contains spaces (the reader takes
the first token as the id and the last one as the defun). It is EMPTY on a
compile without the census — no flag
gates it, because the site list is empty exactly when the census never ran —
which is what keeps a default artifact byte-identical.
-}
noteOf : Flags -> String -> String -> String -> String -> List String -> String
noteOf flags census lowCensus mono affineNote applySites =
    let
        base =
            ByteString.join " "
                (List.filter (\part -> part /= "")
                    [ if flags.lowCensus then
                        lowCensus

                      else
                        ""
                    , if flags.typeCensus then
                        census

                      else
                        ""
                    , mono
                    , if flags.affineCensus then
                        affineNote

                      else
                        ""
                    ]
                )

        rows =
            List.map (\row -> "applysite: " ++ row) applySites
    in
    if List.isEmpty rows then
        base

    else if base == "" then
        ByteString.join "\n# " rows

    else
        base ++ "\n# " ++ ByteString.join "\n# " rows


{-| The specialiser's ONE-LINE report, prepended to the emitted `.ssa` when
the pass decided anything at all. It is a `#` comment (the vendored qbe's
lexer skips it to end of line, VERIFIED by running `qbe -o` on a copy of a
mono_int `.ssa` with a prepended comment: exit 0), and an EMPTY note prepends
NOTHING — which is what keeps a fixture the pass does not touch BYTE-IDENTICAL
on and off, the property the corpus attribution and the gate's inertness row
both rest on.
-}
prependNote : String -> String -> String
prependNote note ssa =
    if note == "" then
        ssa

    else
        "# " ++ note ++ "\n" ++ ssa


-- THE `Rt` MODULE NAME IS RESERVED for the compiler-internal runtime
-- (osier-rawnodes' residual hole, closed by the namespace's first real
-- occupant in osier-consspike): a surface module actually named `Rt` would
-- emit defun keys under the same `Rt.` prefix Mid.Audit whitelists, so its
-- (safe, front-end-produced) trees would never be audited.  One seat, every
-- compile, corpus and group alike.
reserveRtName : List MidModule.Unit -> Result String ()
reserveRtName units =
    case List.filter (\u -> u.moduleName == [ "Rt" ]) units of
        [] ->
            Ok ()

        offenders ->
            let
                first =
                    case offenders of
                        u :: _ ->
                            ByteString.join "." u.moduleName

                        [] ->
                            "?"
            in
            Err
                ("qbe: the module name Rt is reserved for the compiler-internal runtime (Mid.Audit whitelists the Rt.* key namespace); rename module "
                    ++ first
                )


-- The arity table `mergedGlobals` covers user functions + ctors ONLY; the
-- curried prim wrappers (cn.curried, c-strlen.curried, ...) that
-- Mid.Module.compileUnit appends to every unit's Program are ordinary Lam
-- defuns but NOT in that table.  The QBE lowering's direct-call dispatch
-- (Lower.lowerApp) reads the static arity from it, so a `String.append`/`++`
-- use would fail with "no arity for global cn.curried".  Complete the table
-- from the program itself: every defun is a Lam whose arity is its param
-- count, so this covers functions, ctors AND wrappers without touching the
-- shared mergedGlobals the ZINC path also reads.
completeArities : Dict String Int -> List Defun -> Dict String Int
completeArities globals program =
    List.foldl
        (\defun acc ->
            case defun.value of
                Mid.Ir.Lam lambda ->
                    Dict.insert defun.key (List.length lambda.params) acc

                _ ->
                    acc
        )
        globals
        program


{-| What `compileAllJoin` hands the rest of the pipeline: the front end's
program, the two per-defun side tables, and Gap-E E1's join census text
(`FromAst.censusSummary`, `""` when the run consulted nothing).
-}
type alias Joined =
    { program : List Defun
    , binderPerDefun : Dict String (Dict Int Type)
    , refinedPerDefun : Dict String (List Int)
    , census : String
    }


{-| S2/M0b: `compileAll` plus the binder join. Every unit compiles through
`Mid.Module.compileUnitJoin` (same defuns, same order — `compileUnit` IS that
function with the join dropped), and each defun's `binderId -> Range` join is
resolved against ITS OWN unit's node-type record (keyed by module name: a
Range is unique only within one file), through `Qbe.Types`'s deny-on-conflict
policy. A defun of a unit with NO record (trusted body, failed re-inference)
gets no entry in `binderPerDefun` and therefore keeps `BindersAbsent`.
-}
compileAllJoin :
    Dict String Int
    -> List MidModule.Unit
    -> Dict String (List ( Range, Type ))
    -> Dict String (List Int)
    -> Bool
    -> Result String Joined
compileAllJoin globals units nodeTypesByModule refinedVarsByModule typeCtlLit =
    let
        -- Gap-E E1: the unit's checker record as the map the FromAst run
        -- consults, built ONCE per unit and BEFORE the run (the run is what
        -- reads it). The conflict count rides along: a conflicted key is
        -- already dropped by `nodeTypeMapCensus`, so the join can never read
        -- one — the census REPORTS the drop instead of guessing at it.
        typeMaps =
            Dict.map (\_ entries -> QbeTypes.nodeTypeMapCensus entries) nodeTypesByModule

        unitTypes modName =
            Maybe.map Tuple.first (Dict.get (ByteString.join "." modName) typeMaps)

        -- The record-alias constructor table: built ONCE for the program and
        -- handed to every unit (an imported alias must resolve in the
        -- importing unit's pattern compiler).
        aliasCtors =
            MidModule.aliasCtorTable units

        unitConflicts modName =
            Maybe.map Tuple.second (Dict.get (ByteString.join "." modName) typeMaps)
    in
    sequence
        (List.map
            (\u ->
                Result.map (\( ds, rs ) -> ( u.moduleName, ds, rs ))
                    (MidModule.compileUnitJoin globals
                        (MidModule.infixTableOf units)
                        (Maybe.withDefault Dict.empty (unitTypes u.moduleName))
                        typeCtlLit
                        aliasCtors
                        u
                    )
            )
            units
        )
        |> Result.map
            (\triples ->
                { program = List.concatMap (\( _, ds, _ ) -> ds) triples
                , binderPerDefun =
                    List.foldl
                        (\( modName, defuns, recorded ) acc ->
                            List.foldl
                                (\d a ->
                                    Dict.insert d.key
                                        (QbeTypes.joinBinders
                                            (Maybe.map .ranges (Dict.get d.key recorded) |> Maybe.withDefault Dict.empty)
                                            (Maybe.withDefault Dict.empty (unitTypes modName))
                                        )
                                        a
                                )
                                acc
                                defuns
                        )
                        Dict.empty
                        triples
                , refinedPerDefun =
                    List.foldl
                        (\( modName, defuns, _ ) acc ->
                            -- S5/M2 clause (c): the unit's refined-variable set,
                            -- RESOLVED TO DEFUN KEYS here because this is the one
                            -- place the module name is structural (the pass keys
                            -- everything by defun and must never re-derive a unit
                            -- name by splitting a string). A unit with no record
                            -- contributes nothing, which is the deny-by-default
                            -- answer — `refinedVars` is a LIST and the empty list
                            -- for a unit that WAS checked also contributes
                            -- nothing, because both mean "no variable here is
                            -- refinement-touched".
                            let
                                unitVars =
                                    Maybe.withDefault [] (Dict.get (ByteString.join "." modName) refinedVarsByModule)
                            in
                            if List.isEmpty unitVars then
                                acc

                            else
                                List.foldl (\d a -> Dict.insert d.key unitVars a) acc defuns
                        )
                        Dict.empty
                        triples
                , census = joinCensus triples unitConflicts
                }
            )


{-| Gap-E E1's per-program census: every defun's `FromAst.Recorded.census`
summed, plus the per-unit deny-on-conflict count the map build dropped. Empty
text when nothing was consulted, so an off hatch prepends nothing.
-}
joinCensus : List ( List String, List Defun, Dict String FromAst.Recorded ) -> (List String -> Maybe Int) -> String
joinCensus triples unitConflicts =
    let
        fold ( modName, defuns, recorded ) ( c, dropped ) =
            ( List.foldl
                (\d a ->
                    FromAst.addCensus
                        (Maybe.map .census (Dict.get d.key recorded) |> Maybe.withDefault FromAst.emptyCensus)
                        a
                )
                c
                defuns
            , dropped + (unitConflicts modName |> Maybe.withDefault 0)
            )

        ( total, conflicts ) =
            List.foldl fold ( FromAst.emptyCensus, 0 ) triples
    in
    FromAst.censusSummary total conflicts


sequence : List (Result String a) -> Result String (List a)
sequence results =
    List.foldr (Result.map2 (::)) (Ok []) results


maybeToList : Maybe a -> List a
maybeToList m =
    case m of
        Just x ->
            [ x ]

        Nothing ->
            []
