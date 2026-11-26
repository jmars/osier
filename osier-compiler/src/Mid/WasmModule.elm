module Mid.WasmModule exposing (compileEntry)

-- Mid.WasmModule — the osier/mid SPLIT's driver: sources -> `Mid.Ir` -> the
-- program's two halves, the front end's to JavaScript (`Mid.Js.Emit`) and the
-- mid defuns to a compiler-emitted WASM BINARY (`Mid.Wasm.Emit`), with the
-- binary embedded in the JS artifact as base64 (W1 of the wasm plan:
-- handoff-jsbackend-wasm-plan §2 D1/D2, §3 W1).
--
-- IT REUSES THE SAME FRONT END THE OTHER THREE CONSUMERS DO — `Mid.Module`'s
-- orchestration (parse, collect with the loud import checks, `Type.Check`,
-- merged globals), `Mid.FromAst` via `Mid.Module.compileUnitJoin`, the
-- unsafe-node audit, and the Mid-written runtime spliced by
-- `Mid.Rt.programPair` — exactly as `Mid.JsModule.compileEntry` does (this
-- file's front-end half is that function COPIED, for the reason
-- `Mid.JsModule` itself records for its copy of `Mid.Interp.lowerAllUnits`:
-- neither module exposes a pipeline that would let a second caller stop after
-- the program is built).
--
-- ======================== THE SPLIT (plan §2 D2) ========================
-- The program has two disjoint halves and this driver runs ONE reachability
-- walk per half, both over the same total defun set:
--
--     front-end defuns  (FromAst's output, audited)  -> Mid.Js.Emit (JS)
--     mid defuns        (rt.programPair's two halves) -> Mid.Wasm.Emit (wasm)
--
-- W1'S TWO ROOTS ARE INDEPENDENT, and that is the seam W2 widens: the entry
-- key is looked up in ONE half, and that half is what this compile emits.
--
--   * a FRONT-END entry -> the JS text, BYTE-IDENTICAL to `Mid.JsModule`'s
--     output for the same program (checked: same defun list, same order, same
--     entry key) — so W1 moves no existing JS artifact;
--   * a MID entry -> the wasm module + the host block, and no JS text at all
--     (the front end has nothing to drive).
--
-- W2 replaces the lookup with the general seeding rule: a front-end defun's
-- `GRef`/`PrimApp` edge that names a mid key SEEDS the wasm reach, and the JS
-- emitter lowers that edge to a boundary call.  W1 refuses that edge LOUDLY
-- and by name (see `reach`) rather than silently emitting a JS call into a
-- defun this compile put in wasm.
--
-- ======================== THE ARTIFACT (plan §2 D1) ========================
-- `Main.elm`'s emit port is `String -> Cmd msg` carrying a JSON list of
-- per-group STRINGS, so a binary cannot cross it as bytes.  It crosses as
-- BASE64 inside the group's own JS text: one self-contained artifact, no port
-- change, and `run.js` needs NO change (a longer string is still a string —
-- MEASURED: run.js was not edited in this unit).  The host below decodes with
-- `atob`, VALIDATES with `WebAssembly.validate` (a module that does not
-- validate is a loud compile-side failure at run time, never a trap deep in a
-- call), instantiates with `WebAssembly.instantiate` and calls the export.
--
-- ======================== WHAT W1 DOES NOT DO ========================
-- The JS<->wasm BOUNDARY for osier values (box/unbox; W2), user `.mid` modules
-- (W3, refused below by the same name `Mid.JsModule` uses), `Rt.main`'s boot
-- synthesis and printing inside wasm (W4), the wasm2js fallback (W5), and the
-- deletion of the JS-side runtime transcription (W6).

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
import Mid.RtLayout as RtLayout
import Mid.TaintCheck as TaintCheck
import Mid.Wasm.Bin as WasmBin
import Mid.Wasm.Emit as WasmEmit
import Set exposing (Set)
import Type.Check as Check
import Type.Env as Env exposing (Env)
import Type.Infer as Infer
import Type.Representation exposing (Type)


{-| The program plus the KEY SETS that say which half each defun belongs to.
`defuns` is the merged set the reaches walk (so a key that names nothing is
still a loud error); `frontKeys` is the audited front end's output and
`rtKeys` is `rt.programPair`'s two halves — the runtime's prim and GC seats.
-}
type alias Program =
    { defuns : Dict String Defun
    , frontKeys : Set String
    , rtKeys : Set String
    }


{-| Compile ONE group to the split artifact: JavaScript text for a front-end
entry, the base64-embedded wasm module + its host for a mid entry.

`typeCtlLit` is the front end's literal-flip switch, threaded here so this lane
lowers exactly the tree the QBE and JS lanes do for the same flags.
-}
compileEntry : MidRt.Runtime -> List String -> List String -> List String -> String -> Bool -> Result String String
compileEntry rt corpusSources groupSources groupMids entryKey typeCtlLit =
    if not (List.isEmpty groupMids) then
        Err "js backend: user .mid modules are not supported yet (W1 scope: plain Elm sources; W3 lowers them)"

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
                                                                    groupProgram rt
                                                                        builtins.env
                                                                        builtins.nodeTypes
                                                                        corpusUnits
                                                                        corpusGlobals
                                                                        typeCtlLit
                                                                        groupSources
                                                                        |> Result.andThen (\program -> emitSplit program entryKey)
                                                                )
                                                    )
                                        )
                            )
                )


{-| THE SPLIT ITSELF: which half owns the entry, that half's reach from it, and
the emission.  See the header for the W2 seam this is shaped around.
-}
emitSplit : Program -> String -> Result String String
emitSplit program entryKey =
    if Set.member entryKey program.frontKeys then
        reach program program.frontKeys entryKey []
            |> Result.map List.reverse
            |> Result.andThen
                (\keys ->
                    JsEmit.emitProgram
                        (List.filterMap (\k -> Dict.get k program.defuns) keys)
                        entryKey
                )

    else if Set.member entryKey program.rtKeys then
        reach program program.rtKeys entryKey []
            |> Result.map List.reverse
            |> Result.andThen (emitWasm program entryKey)

    else
        Err ("wasm: unknown global referenced: " ++ entryKey)


{-| The wasm half: the reached mid defuns as a module (exported by key) and the
host block that instantiates it and calls the entry's export.
-}
emitWasm : Program -> String -> List String -> Result String String
emitWasm program entryKey keys =
    case Dict.get entryKey program.defuns of
        Nothing ->
            Err ("wasm: unknown global referenced: " ++ entryKey)

        Just defun ->
            let
                arity =
                    defunArity defun
            in
            if arity /= List.length probeArgs then
                Err
                    ("wasm: W1's host stages exactly "
                        ++ String.fromInt (List.length probeArgs)
                        ++ " word arguments (the chosen seat's input); "
                        ++ entryKey
                        ++ " has arity "
                        ++ String.fromInt arity
                        ++ " — the general argument marshalling is W2"
                    )

            else
                WasmEmit.emitModule program.defuns keys
                    |> Result.map (\bytes -> hostText (WasmBin.base64 bytes) entryKey)


defunArity : Defun -> Int
defunArity defun =
    case defun.value of
        Lam lambda ->
            List.length lambda.params

        _ ->
            0


-- ============================ THE HOST (plan §2 D1) ============================
-- W1's host is deliberately the smallest thing that proves the emitted bytes
-- RUN: it stages the probe's arguments into the module's own linear memory,
-- calls the export, reads the words back out of that memory, and prints ONE
-- line.  Every number below is a pinned input, not a measurement of the host.
--
-- THE READ-BACK IS THE PROOF, not decoration: the defun computes the element
-- address INSIDE wasm (`vec + i*40` — the val arm's stride), so the host's
-- mirror arithmetic (also `vec + i*40`) is where a wrong stride in the emitter
-- shows up as a read of zeros instead of the words that were copied.


{-| The source value's address — its five words are stamped here by the host.
-}
probeSrc : Int
probeSrc =
    2048


{-| The source value's words: five DISTINCT numbers, so a store that lands at
the wrong word index (or copies one word five times) cannot print this line.
-}
probeWords : List Int
probeWords =
    [ 11, 22, 33, 44, 55 ]


{-| The destination vector's base and the element index.  `probeIndex` is not
0 or 1 so the multiplication in the defun is observable.
-}
probeVec : Int
probeVec =
    1024


probeIndex : Int
probeIndex =
    2


{-| The word arguments the host passes, in the defun's parameter order
`(vec, i, val)`.
-}
probeArgs : List Int
probeArgs =
    [ probeVec, probeIndex, probeSrc ]


{-| The element address the defun is expected to store at — the mirror of its
own `vec + i*valSizeBytes`.
-}
probeElem : Int
probeElem =
    probeVec + probeIndex * RtLayout.valSizeBytes


hostText : String -> String -> String
hostText b64 entryKey =
    let
        keyJs =
            jsStr entryKey

        newlineJs =
            " + String.fromCharCode(10)"
    in
    String.join "\n"
        [ "// ==================== THE WASM HALF (plan §2 D1, W1) ===================="
        , "// The compiler emitted the WebAssembly BINARY below: Mid.Wasm.Emit lowered"
        , "// the ONE reached mid defun (" ++ entryKey ++ ") and Mid.Wasm.Bin wrote"
        , "// the module.  It rides inside this file as base64 because the emit port"
        , "// is a list of strings, so run.js needed no change."
        , "//"
        , "// W1: the host stages the probe's arguments in the module's own linear"
        , "// memory, calls the export and reads the result back out.  From W4 on this"
        , "// block becomes the program's boot (Rt.main's analog) and printing moves"
        , "// INSIDE wasm; the JS printer is a stage-1 transcription until then."
        , "var $wasmB64 = " ++ jsStr b64 ++ ";"
        , "var $wasmBytes = Uint8Array.from(atob($wasmB64), function ($c) { return $c.charCodeAt(0); });"
        , "if (!WebAssembly.validate($wasmBytes)) {"
        , "  process.stderr.write(\"wasm: the compiler-emitted module does not validate\"" ++ newlineJs ++ ");"
        , "  process.exit(1);"
        , "}"
        , "WebAssembly.instantiate($wasmBytes).then(function ($r) {"
        , "  var $e = $r.instance.exports;"
        , "  if (typeof $e[" ++ keyJs ++ "] !== \"function\") {"
        , "    process.stderr.write(\"wasm: the emitted module does not export " ++ entryKey ++ "\"" ++ newlineJs ++ ");"
        , "    process.exit(1);"
        , "  }"
        , "  var $m = new DataView($e.memory.buffer);"
        , "  var $src = " ++ String.fromInt probeSrc ++ ";"
        , "  var $words = [" ++ String.join ", " (List.map String.fromInt probeWords) ++ "];"
        , "  var $k;"
        , "  for ($k = 0; $k < " ++ String.fromInt (List.length probeWords) ++ "; $k++) {"
        , "    $m.setBigInt64($src + 8 * $k, BigInt($words[$k]), true);"
        , "  }"
        , "  var $ret = $e[" ++ keyJs ++ "](" ++ String.join ", " (List.map (\n -> String.fromInt n ++ "n") probeArgs) ++ ");"
        , "  var $at = " ++ String.fromInt probeElem ++ ";"
        , "  var $got = [];"
        , "  for ($k = 0; $k < " ++ String.fromInt (List.length probeWords) ++ "; $k++) {"
        , "    $got.push(String($m.getBigInt64($at + 8 * $k, true)));"
        , "  }"
        , "  process.stdout.write(\"wasm: " ++ entryKey ++ " ret=\" + String($ret) + \" elem=\" + $at + \" words=\" + $got.join(\",\")" ++ newlineJs ++ ");"
        , "}).catch(function ($err) {"
        , "  process.stderr.write(\"wasm: \" + String($err)" ++ newlineJs ++ ");"
        , "  process.exit(1);"
        , "});"
        ]


{-| A JS string literal.  The base64 alphabet and a dotted defun key need no
escapes, but the escaping is written out rather than assumed away.
-}
jsStr : String -> String
jsStr s =
    "\"" ++ String.concat (List.map jsStrChar (String.toList s)) ++ "\""


jsStrChar : Char -> String
jsStrChar c =
    case c of
        '"' ->
            "\\\""

        '\\' ->
            "\\\\"

        '\n' ->
            "\\n"

        '\u{000D}' ->
            "\\r"

        _ ->
            String.fromChar c


-- ============================ THE FRONT END ============================
-- Copied from Mid.JsModule (see this module's header).  The steps, in order:
-- parse the corpus, collect it (the loud import checks), check the builtins,
-- check the group against them, the taint check, merged globals over
-- corpus+group, the units lowered with the checker's per-node types, the
-- unsafe-node audit, and the runtime spliced in beside them.


groupProgram :
    MidRt.Runtime
    -> Env
    -> Dict String (List ( Range, Type ))
    -> List MidModule.Unit
    -> Dict String Int
    -> Bool
    -> List String
    -> Result String Program
groupProgram rt env corpusNodeTypes corpusUnits corpusGlobals typeCtlLit groupSources =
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
                                                                        )
                                                            )
                                                )
                                    )
                        )
            )


{-| The runtime's TAINTED export keys — `Mid.QbeModule.compileGroup`'s
computation with no user `.mid` modules in the picture.
-}
runtimeTainted : MidRt.Runtime -> Set String
runtimeTainted rt =
    Set.fromList (Dict.keys (Dict.filter (\_ sig -> sig.taint) rt.exportedTypes))


{-| From units to the SPLIT program: one `compileUnitJoin` per unit with the
group's own infix table and the checker's per-node types, the unsafe-node audit
over the ELM PROGRAM (the `.mid`/runtime side is the sanctioned unsafe lane),
then the runtime's two halves at the val-arm representation flags (`Mid.Js.Emit`'s
value model is the val arm's — `QBE_VALREP=val`).
-}
lowerUnits :
    MidRt.Runtime
    -> Dict String Int
    -> Dict String (List ( Range, Type ))
    -> Bool
    -> List MidModule.Unit
    -> Result String Program
lowerUnits rt globals nodeTypesByModule typeCtlLit units =
    let
        infixes =
            MidModule.infixTableOf units

        typeMaps =
            Dict.map (\_ entries -> QbeTypes.nodeTypeMapCensus entries) nodeTypesByModule

        unitTypes modName =
            Maybe.map Tuple.first (Dict.get (String.join "." modName) typeMaps)
    in
    sequence
        (List.map
            (\u ->
                Result.map Tuple.first
                    (MidModule.compileUnitJoin globals
                        infixes
                        (Maybe.withDefault Dict.empty (unitTypes u.moduleName))
                        typeCtlLit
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
                                        { defuns =
                                            Dict.fromList
                                                (List.map (\d -> ( d.key, d )) (audited ++ primHalf ++ gcHalf))
                                        , frontKeys = Set.fromList (List.map .key audited)
                                        , rtKeys = Set.fromList (List.map .key (primHalf ++ gcHalf))
                                        }
                                    )
                        )
            )


{-| The GROUP's checker node types, recovered a SECOND time exactly as
`Mid.Interp.groupNodeTypes` does (which itself mirrors
`Mid.QbeModule.groupSchemes`): the PARSED group units are lifted, the env is the
corpus env plus every group signature, and each unit's schemes are folded in
for the next.  A failure here is recorded as "no node types for this unit" (a
literal simply does not flip) and never propagates.
-}
groupNodeTypes : Env -> List MidModule.Unit -> Dict String (List ( Range, Type ))
groupNodeTypes env units =
    let
        lifted =
            List.map (\unit -> ( String.join "." unit.moduleName, Lift.liftFile unit.file )) units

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
-- The SAME walk `Mid.Qbe.Lower.reach` runs and `Mid.JsModule.reach` copied, over
-- the same defun set — plus the ONE thing the split needs: the reach is
-- confined to the half it walks.  A key outside the stored set is the W2 seam
-- and says so by name; a key that names nothing at all is a dangling GRef.


reach : Program -> Set String -> String -> List String -> Result String (List String)
reach program allowed key seen =
    if List.member key seen then
        Ok seen

    else
        case Dict.get key program.defuns of
            Nothing ->
                Err ("wasm: unknown global referenced: " ++ key)

            Just defun ->
                if Set.member key allowed then
                    List.foldl
                        (\k acc -> Result.andThen (\s -> reach program allowed k s) acc)
                        (Ok (key :: seen))
                        (grefs defun.value)

                else
                    Err
                        ("wasm: "
                            ++ key
                            ++ " is a mid defun reached from the front-end half — the JS<->wasm boundary (boxing a value across a call) is W2, not ported"
                        )


{-| `Mid.Qbe.Lower.grefsOf`, constructor for constructor, copied from
`Mid.JsModule`.

THE `Unsafe` ARM GRefs NOTHING, and it is sound HERE for the same reason: the
wasm emitter refuses every raw node it does not port LOUDLY, so a program whose
reachable set contains one produces NO module.  A unit that ports a raw node
must extend this arm to that node's operands at the same time.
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
