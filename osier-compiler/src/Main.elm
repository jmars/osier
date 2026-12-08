port module Main exposing (main)

-- M1b -> M3 -> batch: orchestrate the Elm -> QBE-IL compiler pipeline.
--
-- Receives ALL sources via flags:
--   {corpusSourcesJson} — a JSON array of the FIXED corpus module sources
--     (Prelude + Runtime + the eight core-libs), parsed+typechecked+lowered
--     ONCE per process.
--   {groupsJson}        — a JSON array of JSON arrays: one source list per
--     fixture group (1-2 user modules each).
--   {entriesJson}       — a JSON array of strings, one ENTRY DEFUN KEY per
--     group ("<Mod>.<fn>"): the QBE backend roots reachability at the
--     group's own entry, so a batch can lower every group in one process.
--   {qbeFlatten}/{qbeRep}/{...}/{qbeMono}/{qbeWordWidth} — the
--     QBE backend's A/B switches (see run.js).  `qbeWordWidth` is
--     `QBE_WORDWIDTH=32|64`
--     (default 64, VAL-REMOVAL V1/U1a): the word arm's WIDTH, mapped to its
--     instance by `Mid.QbeModule.layoutOf` (32 is refused by the lowering
--     until U1b/U1c).
--   {qbeWordArmProbe} — `QBE_WORDARM_PROBE=<name>` (perf VR3b3): emit ONE
--     word-arm BEHAVIOUR PROBE (`Mid.Qbe.WordArmProbe`) instead of compiling
--     the groups.  This is the CLI route `tools/qbe/word-arm-probe.sh` uses to
--     produce a module it can ASSEMBLE AND RUN — the only oracle that sees the
--     word arm at all, because every real program stops at the runtime
--     (AREA 6).  Empty = the ordinary compile path.
--
-- P8 (osier-delete-zinc): this driver's OUTPUT is QBE, by default.  The
-- ZINC-csexp output paths (the direct AST lowerer `Lower.Module` and the
-- middle-tier driver `Mid.ToZinc.compileBatch` behind the MIDTIER switch) are
-- deleted; every compile lowers through `Mid.QbeModule.compileEntry` and emits
-- QBE IL text (.ssa) per group, or "err <msg>".
--
-- {reportTypes} — `OSIER_TYPES_OUT=1` (M1 U3): the emit payload becomes
-- `{bundles, types}` instead of the bare per-group array, where `types[i]` is
-- group i's CLOSED-ANNOTATION-HOLE report as JSON TEXT (the `<output>.types.json`
-- sidecar run.js writes, rendered by `HoleReport`). DEFAULT OFF, and the OFF
-- path is byte-identical to the pre-flag driver: the corpus and the gate run
-- with it off. The `--interpret` and word-arm-probe lanes keep their own
-- payload shapes (they are diagnostics, not compile groups).
--
-- {backend} — `OSIER_BACKEND` (handoff-jsbackend U1): "js" routes the SAME
-- front end's tree through `Mid.WasmModule.compileEntry` and emits the
-- osier/mid SPLIT's artifact instead — JavaScript for the front end's half,
-- a compiler-emitted WASM BINARY (base64-embedded in that same text) for the
-- reached mid half (handoff-jsbackend-wasm-plan §2 D1/D2, W1); anything else
-- (the default, "qbe") is the path above, byte-untouched.  One record FIELD
-- rather than a positional flag: the record is what keeps this list under the
-- language's 16-parameter ceiling (see `toQbeFlags`).
--
-- Lower.Module.compileBatch / Mid.ToZinc.compileBatch used to turn the flags
-- into ONE bundle text per group (the corpus bundle entries reused across
-- groups); the corpus is still paid for once inside QbeModule, so compiling
-- all N fixtures in this single process costs ~1 corpus pass instead of N.
-- Emits over the `emit` port a single JSON ARRAY of per-group strings; run.js
-- writes each element to its group's output file.

import Dict
import HoleReport
import Json.Decode as JD
import Json.Encode as JE
import Mid.Interp as Interp
import Mid.Qbe.Lower as QbeLower
import Mid.Qbe.Print as QbePrint
import Mid.Qbe.Types as QbeTypes
import Mid.Qbe.WordArmProbe as WordArmProbe
import Mid.QbeModule as QbeModule
import Mid.Rt as MidRt
import Mid.RtLayout as RtLayout
import Mid.Wasm.Bin as WasmBin
import Mid.WasmModule as WasmModule
import Platform
import Type.HoleModel as HoleModel


port emit : String -> Cmd msg


type alias Flags =
    { corpusSourcesJson : String
    , groupsJson : String
    , midsJson : String
    , entriesJson : String
    , runtimePartsJson : String
    , qbeFlatten : Bool
    , qbeRep : Bool
    , qbePrimDirect : Bool
    , qbeMidRt : Bool
    , qbeMidCons : Bool
    , qbeRtLean : Bool
    , qbeMono : Bool
    , qbeDefunc : Bool
    , qbeAffine : Bool
    , qbeDeadFn : Bool
    , qbeCloneMerge : Bool
    , qbeAffineCensus : Bool
    , qbeConsArr : Bool
    , qbeRec : Bool
    , qbeEqPtrFast : Bool
    , qbeTypeCensus : Bool
    , qbeLowCensus : Bool
    , qbeTypeCtlLit : Bool
    , qbeTypeSpec : Bool
    , qbeMidGcYoung : Bool
    , qbeCseLevel : Int
    , qbeLeafFree : Bool
    , qbeFastPayload : Bool
    , qbeWordWidth : Int
    , -- THE js/wasm ARTIFACT'S MEMORY BUDGET, in MiB (the host's
      -- OSIER_MODULE_MB, read by run.js; 64 = the emitter's pinnedMaxPages).
      -- It reaches the emit as pages: Mid.WasmModule.compileEntry.
      qbeModuleMb : Int
    , qbeWordArmProbe : String
    , -- VAL-REMOVAL V2/J2's LAYOUT PROBE: emit the width-32 probe module (base64
      -- in the group's slot) instead of compiling a program.  `word32ProbeModule`
      -- — see `Mid.WasmModule`; the row that consumes it asserts the layout and
      -- `WebAssembly.validate`.
      word32Probe : Bool
    , interpretEntry : String
    , interpretMode : String
    , interpretArgsJson : String
    , backend : String
    , reportTypes : Bool
    , holeModel : String
    , holeK : Int
    , holeSeed : Int
    , holeCandidatesJson : String
    }


type Msg
    = Noop


main : Program Flags () Msg
main =
    Platform.worker
        { init = init
        , update = \_ model -> ( model, Cmd.none )
        , subscriptions = \_ -> Sub.none
        }


init : Flags -> ( (), Cmd Msg )
init flags =
    ( (), emit (compileAll flags) )


{-| THE RUNTIME'S PARTS, decoded and loaded — the ONE door both compile paths
go through (the `.ssa`/emit lane and the interpreter).

`flags.runtimePartsJson` is a JSON array of `{ name, text }` in the module's
PART ORDER: the driver read the files (it owns paths; the core sees only text)
and hands over the text AFTER its own splices, so this is the same text the
driver's `Rt` source meant.  `MidRt.loadArmParts` splices each part for the
width, parses it, unions them, and names the part a rejection is in.

A malformed payload is `err internal: …` rather than an empty part list: an
empty list is refused by the loader by name, but a payload that does not decode
is a DRIVER bug and says so.
-}
loadRuntime : Flags -> Result String MidRt.Runtime
loadRuntime flags =
    case JD.decodeString (JD.list runtimePartDecoder) flags.runtimePartsJson of
        Err _ ->
            Err "internal: bad runtimePartsJson (expected [{ name, text }])"

        Ok parts ->
            MidRt.loadArmParts flags.qbeWordWidth parts


runtimePartDecoder : JD.Decoder MidRt.RuntimePart
runtimePartDecoder =
    JD.map2 (\n t -> { name = n, text = t })
        (JD.field "name" JD.string)
        (JD.field "text" JD.string)


compileAll : Flags -> String
compileAll flags =
    if flags.interpretEntry /= "" then
        -- THE `--interpret` LANE (handoff-mid-interp): the SAME front end, one
        -- interpreter instead of the emitter.  The runtime is loaded for the
        -- WORD arm unconditionally — the interpreter's value representation IS
        -- the word arm (Mid.Interp's header), and it is the native lane's
        -- default arm, so both lanes run the same `runtime.mid` regions.
        case loadRuntime flags of
            Err msg ->
                encodeStrings [ "err " ++ msg ]

            Ok rt ->
                case JD.decodeString (JD.list JD.string) flags.interpretArgsJson of
                    Err _ ->
                        encodeStrings [ "err internal: bad interpretArgsJson" ]

                    Ok args ->
                        let
                            opts =
                                { corpusSources =
                                    Result.withDefault [] (JD.decodeString (JD.list JD.string) flags.corpusSourcesJson)
                                , groupSources =
                                    Result.withDefault [] (JD.decodeString (JD.list (JD.list JD.string)) flags.groupsJson)
                                        |> List.concat
                                , groupMids =
                                    Result.withDefault [] (JD.decodeString (JD.list (JD.list JD.string)) flags.midsJson)
                                        |> List.concat
                                , entry = flags.interpretEntry
                                , args = args
                                , mode = flags.interpretMode
                                , typeCtlLit = flags.qbeTypeCtlLit
                                }
                        in
                        encodeStrings
                            [ if flags.interpretMode == "dump" then
                                Interp.dump rt opts

                              else
                                Interp.run rt opts
                            ]

    else
        compileAllEmit flags


compileAllEmit : Flags -> String
compileAllEmit flags =
    -- M1 U3: the emit payload is the bare per-group array — the shape run.js
    -- and every caller read — UNLESS `OSIER_TYPES_OUT=1` asked for the
    -- reporting channel, in which case it is `{bundles, types}` with one types
    -- entry per group (the group's `<output>.types.json` TEXT, rendered by
    -- `HoleReport` here so the sidecar's bytes have one producer). The OFF path
    -- is byte-untouched: the corpus and the gate run with it off.
    --
    -- M3 U1: with the hole hatch ON (`OSIER_HOLE_MODEL` set) the payload is
    -- also an OBJECT, because the requests phase 2 needs must travel beside the
    -- bundles — `{bundles, types, requests}`, `requests[i]` a JSON ARRAY of
    -- request objects per group. run.js already accepts both shapes, and it
    -- writes the `.types.json` sidecar on `OSIER_TYPES_OUT` alone, so the two
    -- hatches stay independent.
    let
        ( bundles, types, requests ) =
            compileAllReport flags

        object =
            JE.object
                ([ ( "bundles", JE.list JE.string bundles )
                 , ( "types", JE.list JE.string types )
                 ]
                    ++ (if flags.holeModel /= "" then
                            [ ( "requests", JE.list (JE.list encodeHoleRequest) requests ) ]

                        else
                            []
                       )
                )
    in
    if flags.reportTypes || flags.holeModel /= "" then
        JE.encode 0 object

    else
        encodeStrings bundles


{-| ONE hole request as JSON (M3 U1). The encoder lives HERE and not in
`Type.HoleModel` for the subset reason: `Json.Encode` is not in the selfhost
corpus (`selfhost/NativeMain.elm` states the corpus has no Json), and
`Type.HoleModel` is a selfhost source.
-}
encodeHoleRequest : HoleModel.HoleRequest -> JE.Value
encodeHoleRequest request =
    JE.object
        [ ( "key", JE.string request.key )
        , ( "clause", JE.string request.clause )
        , ( "row", JE.int request.range.start.row )
        , ( "col", JE.int request.range.start.column )
        , ( "prompt", JE.string request.prompt )
        ]


{-| The per-group payload BEFORE encoding: `( bundles, types, requests )`, all
three indexed by group. `types` is ALWAYS one entry per bundle (`"[]"` for a
group that refused, so the two lists cannot fall out of step); `requests` is one
list per group, EMPTY unless the hatch is on and the group's hole search refused
with no candidate supplied.
-}
compileAllReport : Flags -> ( List String, List String, List (List HoleModel.HoleRequest) )
compileAllReport flags =
    -- M1: the runtime surface text is parsed ONCE per process, here — the
    -- hoist that keeps the corpus wall ~16 s-class (the O(n^2) re-parse wall
    -- returns if this becomes per-compileEntry-call).  A runtime.mid that does
    -- not parse fails EVERY group loudly — never a silently-reduced runtime.
    -- (perf VR3c; VAL-REMOVAL 0.4) the WIDTH splice: `Mid.Rt.loadArm` selects
    -- the runtime text's width regions.  The representation-arm argument is gone
    -- with the val arm; `QBE_WORDWIDTH=32|64` is the only axis left.
    case loadRuntime flags of
        Err msg ->
            ( [ "err " ++ msg ], [], [] )

        Ok rt ->
          if flags.word32Probe then
            ( [ case WasmModule.word32ProbeModule of
                    Ok bytes ->
                        WasmBin.base64 bytes

                    Err msg ->
                        "err " ++ msg
              ]
            , []
            , []
            )

          else if flags.qbeWordArmProbe /= "" then
            ( [ probeModule rt flags.qbeWordArmProbe ], [], [] )

          else
            case
                ( ( JD.decodeString (JD.list JD.string) flags.corpusSourcesJson
                  , JD.decodeString (JD.list (JD.list JD.string)) flags.groupsJson
                  , JD.decodeString (JD.list (JD.list JD.string)) flags.midsJson
                  )
                , JD.decodeString (JD.list JD.string) flags.entriesJson
                )
            of
                ( ( Ok corpusSources, Ok groups, Ok mids ), Ok entries ) ->
                    if List.length groups /= List.length entries || List.length groups /= List.length mids then
                        ( [ "err internal: groups/entries/mids length mismatch" ], [], [] )

                    else
                        let
                            perGroup =
                                List.map3
                                    (\groupSources groupMids entry ->
                                        if flags.backend == "js" then
                                            -- THE JS BACKEND (handoff-jsbackend U1),
                                            -- now the osier/mid SPLIT's driver
                                            -- (W1): the SAME front end, the front
                                            -- end's half through `Mid.Js.Emit` and
                                            -- the mid half through `Mid.Wasm.Emit`
                                            -- as an embedded wasm binary.  The QBE
                                            -- arm below is byte-untouched, and the
                                            -- JS half reports no holes (it is the
                                            -- Wasm driver's entry, not the
                                            -- checker's).
                                            case WasmModule.compileEntry rt flags.qbeWordWidth flags.qbeModuleMb corpusSources groupSources groupMids entry flags.qbeTypeCtlLit of
                                                Ok js ->
                                                    ( js, "[]", [] )

                                                Err msg ->
                                                    ( "err " ++ msg, "[]", [] )

                                        else if flags.holeModel /= "" then
                                            -- M3 U1: the hatch's entry answers a
                                            -- report that cannot fail (a refused
                                            -- group's ssa IS "err <msg>"), so the
                                            -- group's requests survive its own
                                            -- refusal — which is the whole point
                                            -- of phase 1.
                                            let
                                                report =
                                                    QbeModule.compileEntryReportHatch rt corpusSources groupSources groupMids entry (toQbeFlags flags)
                                            in
                                            ( report.ssa, HoleReport.json report.holes, report.requests )

                                        else
                                            case QbeModule.compileEntryReport rt corpusSources groupSources groupMids entry (toQbeFlags flags) of
                                                Ok report ->
                                                    ( report.ssa, HoleReport.json report.holes, [] )

                                                Err msg ->
                                                    ( "err " ++ msg, "[]", [] )
                                    )
                                    groups
                                    mids
                                    entries
                        in
                        ( List.map (\( ssa, _, _ ) -> ssa) perGroup
                        , List.map (\( _, types, _ ) -> types) perGroup
                        , List.map (\( _, _, requests ) -> requests) perGroup
                        )

                _ ->
                    ( [ "err internal: bad flags" ], [], [] )


{-| THE PORT FLAGS -> the backend's PACKED FLAG VECTOR.  This is the ONE
translation site for the node driver (VR3b1: the vector is a record because the
positional form crossed the language's own 16-parameter ceiling — see
`Mid.QbeModule.Flags`).  `cseLevel` is THE CONTRACTION FAMILY's attribution level: it rides the
slot the RETIRED collector switch (zighost Z0) left, because `Mid.Qbe.Lower`'s
parameter list is at the language's own argument ceiling (32) and one more
would be `err qbe: defun ... has arity > 32` when the compiler compiles
itself.
-}
toQbeFlags : Flags -> QbeModule.Flags
toQbeFlags flags =
    { flatten = flags.qbeFlatten
    , rep = flags.qbeRep
    , primDirect = flags.qbePrimDirect
    , midRt = flags.qbeMidRt
    , midCons = flags.qbeMidCons
    , rtLean = flags.qbeRtLean
    , mono = flags.qbeMono
    , defunc = flags.qbeDefunc
    , affine = flags.qbeAffine
    , deadFn = flags.qbeDeadFn
    , cloneMerge = flags.qbeCloneMerge
    , affineCensus = flags.qbeAffineCensus
    , wordWidth = flags.qbeWordWidth
    , consArr = flags.qbeConsArr
    , rec = flags.qbeRec
    , typeSpec = flags.qbeTypeSpec
    , midGc = True
    , cseLevel = flags.qbeCseLevel
    , midGcYoung = flags.qbeMidGcYoung
    , leafFree = flags.qbeLeafFree
    , fastPayload = flags.qbeFastPayload
    , eqPtrFast = flags.qbeEqPtrFast
    , typeCensus = flags.qbeTypeCensus
    , lowCensus = flags.qbeLowCensus
    , typeCtlLit = flags.qbeTypeCtlLit
    , holeModel = flags.holeModel
    , holeK = flags.holeK
    , holeSeed = flags.holeSeed
    , holeCandidates =
        -- The driver's answer, decoded here: JSON DECODING IS NOT AVAILABLE to
        -- a selfhost source (see `encodeHoleRequest`), and Main is not one.
        Result.withDefault Dict.empty
            (JD.decodeString (JD.dict (JD.list JD.string)) flags.holeCandidatesJson)
    }


{-| `QBE_WORDARM_PROBE=<name>`: emit ONE behaviour probe's module under the WORD
arm, for `tools/qbe/word-arm-probe.sh` to assemble and RUN.  The probe's defun
comes from `Mid.Qbe.WordArmProbe` (the SAME definitions TestMain pins), and the
lowering is the ordinary `Mid.Qbe.Lower.lowerWith` call with the word instance —
so what runs is exactly what the emitter produces, not a hand-written module.
-}
probeModule : MidRt.Runtime -> String -> String
probeModule rt wanted =
    case List.filter (\m -> WordArmProbe.name m == wanted) WordArmProbe.modules of
        m :: _ ->
            let
                ds =
                    WordArmProbe.defuns m

                d =
                    WordArmProbe.defun m
            in
            case
                QbeLower.lowerWith RtLayout.wordLayout
                    rt
                    False
                    False
                    False
                    True
                    True
                    True
                    True
                    0
                    False
                    { leafFree = True, fastPayload = True }
                    QbeTypes.empty
                    (Dict.fromList (List.map (\x -> ( x.key, WordArmProbe.arity x )) ds))
                    ds
                    d.key
            of
                Ok mod ->
                    QbePrint.print mod

                Err msg ->
                    "err " ++ msg

        [] ->
            "err QBE_WORDARM_PROBE="
                ++ wanted
                ++ " is not a probe (known: "
                ++ ByteString.join ", " (List.map WordArmProbe.name WordArmProbe.modules)
                ++ ")"


encodeStrings : List String -> String
encodeStrings strings =
    JE.encode 0 (JE.list JE.string strings)
