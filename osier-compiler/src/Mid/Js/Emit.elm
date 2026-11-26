module Mid.Js.Emit exposing (WasmBridge, emitProgram, emitProgramWasm)

-- Mid.Js.Emit — `Mid.Ir` -> JavaScript text (JS backend, U2:
-- handoff-jsbackend-u2).
--
-- THIS IS A SECOND CONSUMER OF THE SAME TREE, exactly what `Mid.Ir`'s header
-- anticipates.  It replaces `Mid.Qbe.Lower` + `Mid.Qbe.Print`, nothing above
-- them: parse/check/FromAst orchestration stays shared, so both backends
-- compile the SAME program (`Mid.JsModule`).
--
-- ======================== WHAT TRANSFERS FROM THE CRIB ========================
-- `osier-compiler/compiler.js` is the Elm compiler's own Haskell->JS output
-- (the plan's §1 crib): an ARITY-TAGGED closure (a JS function value carrying
-- its arity in `.a`, dispatched by `$app`/`$part`), and plain `function`/`var`
-- bodies with no manual scope or root bookkeeping.  WHAT DOES NOT TRANSFER is
-- lambda lifting / closure conversion: `Mid.Ir` is ALREADY closure-converted
-- (one defun per lambda, unique Int binder ids, n-ary `App` with saturation
-- visible), so a `Lam` becomes a JS function and a `Var` becomes `v<id>`.
--
-- ======================== THE VALUE MODEL (val arm) ========================
-- Heap values are tagged JS objects `{ t: <valtag>, ... }`, one arm per
-- runtime tag this backend can build — the val arm's tags, read from
-- `Mid.RtLayout` and `runtime.mid`'s `Rt.pvV`:
--
--     domain                     JS shape                    valtag
--     Int, Float                 a JS number                 0 / 12
--     String                     { t: 1, b: Uint8Array }     1  (UTF-8 BYTES)
--     Symbol                     { t: 2, e: [name] }         2
--     Bool                       a JS boolean                3
--     list cell                  { t: 4, e: [car, cdr] }     4
--     nil                        { t: 5, e: [] }             5
--     ADT / vector               { t: 10, e: [tag, args..] } 10
--     closure                    a JS function with `.a`     6
--
-- STRINGS ARE BYTE ARRAYS, deliberately: the Mid runtime's text path is
-- BYTE-addressed UTF-8 (`runtime.mid:1397+`), so `String.length` is a BYTE
-- count and a non-ASCII literal is its UTF-8 bytes.  A JS string (UTF-16) would
-- answer 5 for `String.length "héllo"` where the runtime answers 6 — the
-- `strings` fixture pins exactly that, so the byte array is what makes the
-- fixture's expected pin reachable instead of excluded (plan review F7).
--
-- REPRESENTATION OF THE COMPOUND CONSTRUCTS is COPIED, not invented: `Tup`,
-- `ListLit`, `RecordLit`, `RecordGet` and `RecordUpdate` desugar to the SAME
-- `cons`/`@p`/`emptylist`/`assoc`/`snd` sequences `Mid.Qbe.Lower` builds
-- (`buildTuple`/`buildList`/`buildRecord`/`buildRecordGet`/`buildRecordUpdate`
-- below are transcribed from Lower.elm:13727-13810), so a tuple is a cons
-- spine terminated by the number 0 and a record is an assoc list of
-- `(sym field, value)` pairs — the QBE_NOREC=1 route, which the note at
-- Lower.elm:13812 states is representation-equivalent to the positional one.
-- `Con` is the runtime's own `Rt.con` shape: a vector whose element 0 is the
-- constructor's tag SYMBOL and whose elements 1..n are the arguments
-- (runtime.mid:8241), which is what makes `MTagEq`'s `IdxStep 0` read the tag
-- and `Mid.FromAst`'s `IdxStep (j+1)` read argument j.
--
-- ======================== WHAT REFUSES LOUDLY ========================
--   * the WORD arm (refused earlier, in run.js: i61 does not fit a double);
--   * `LNumberBig` (an Int literal outside 2^53) and the runtime's i64 WRAP —
--     both are the plan review's F1 gap, parked for a BigInt unit;
--   * a FLOAT's integral rendering: the runtime prints `2.0`, this backend
--     prints `2` (Int and Float are both JS numbers, so the val arm's two tags
--     are indistinguishable here).  RECORDED divergence, not fixed;
--   * `Loop`/`Break`/`Continue` and every `Unsafe` (raw) node — they belong to
--     the DSL/runtime lane, whose value model is the raw memory layout this
--     backend does not implement (see THE RUNTIME INJECTION note below);
--   * `StreamRef`, a destructuring `Let`'s failure path beyond the loud throw,
--     a prim name not in `Mid.Rt.impls` (the prim table is the gate), a prim
--     whose seat this shim does not port, and a non-0-arity entry.
--
-- ======================== THE RUNTIME INJECTION (U2's brief) ========================
-- MEASURED, and recorded rather than faked: `Rt.main` and the `Rt.*` defuns it
-- reaches are NOT emitted here.  `Rt.main` is a word-ABI driver
-- (`runtime.mid:9291`) whose first acts are `rawsym("qbe_meta")` (a static
-- table `Mid.Qbe.Lower` GENERATES, Lower.elm:19359) and `aggcall val
-- rawsym("rt_callN")(...)` (dispatchers `Mid.Qbe.Lower` SYNTHESISES,
-- Lower.elm:1040/3754) — backend artifacts, not runtime.mid code — and every
-- `Rt.*` value defun it reaches manipulates the 40-byte `:val` layout over a
-- byte-addressed raw heap (`payload`/`mknum`/`bytestore`, the whole
-- `UnsafeNode` set).  So driving `Rt.main` would require implementing the val
-- arm's raw memory model and the QBE driver's generated tables first; that is
-- a unit of its own, not an addition to this one.  WHAT THIS BACKEND DOES
-- INSTEAD: `$printValue` below TRANSCRIBES `Rt.pvV`/`Rt.numText`/`Rt.floatText`
-- rule for rule (number digits, a string in quotes with its RAW bytes, a
-- symbol unquoted, `[cons CAR . CDR]`, `[]`, `[vector N]`, a lambda refused by
-- name, exactly as runtime.mid:2180-2290 walks them), so the prints are the
-- runtime's own printing RULES over this representation.  The per-fixture
-- diffs against `expected/*.txt` are what proves the transcription.
--
-- ======================== TAIL CALLS (U3, plan §4 / crux 1) ========================
-- A SATURATED SELF-CALL IN TAIL POSITION becomes an in-frame `while` loop that
-- rewrites the parameter bindings and `continue`s — the elm-crib idiom
-- (`compiler.js`'s while loops) and the same in-frame loop `Mid.Qbe.Lower`
-- emits for its self-tail (`lowerApp`: stage the args, blit them into the param
-- slots, jump the body).  Every defun body is therefore emitted inside
-- `while (true)`, and `emitTail` is the ONE place that knows where a tail
-- position is.  Its rules MIRROR `lowerTail` (Lower.elm:4402) exactly:
--
--   * a `Let` body, both `If` arms and every `Case` alt inherit the position;
--   * `NoTail` is TRANSPARENT — `lowerTail` strips it, so a NoTail'd tail App
--     IS a tail call in the native lane (Lower.elm:3056) and is a loop here;
--   * a `Lam` body is a NEW function (`Qbe.Lower`'s paramFacts sets self to ""
--     for a closure body), so a tail call to the enclosing defun from INSIDE a
--     lambda is a cross-tail, not a loop;
--   * an UNDER-/OVER-applied self-call is not saturated, so it keeps the `$app`
--     route (`callFacts`: only `nargs == arity` is a tail call).  An
--     under-application RETURNS a partial closure; an over-application needs
--     the call's result to continue — neither is a tail call in either lane.
--
-- CROSS-DEFUN tail calls (and non-tail recursion) stay ordinary JS calls: V8
-- has no proper tail calls, so they grow the stack.  The emitted program owns a
-- BUDGET for that growth and ONE named diagnostic at its boundary (see
-- `entryDriver`), which is natdepth's shape (docs/qbe-backend.md): a loud
-- failure at the real resource boundary, never a silent wrong answer.
--
-- MEASURED on this host (node v26.13.1, default flags, plain recursive probe):
-- 10453 frames before V8's catchable RangeError (7378 at 3 args, 4478 through
-- `$app`).  `--stack-size` ladder, same probe: 2048 KiB -> 20125 frames, 4096
-- -> 40290, 8192 -> 80620, 16384 -> SIGSEGV (139).  So the pinned budget is
-- 8192 KiB — the largest measured-safe rung, 4x the 20000-frame non-tail
-- fixture a 1 MiB default stack cannot run.

import Dict exposing (Dict)
import Mid.Wasm.Emit as WasmEmit
import Mid.Ir exposing (Alt, Binder, Defun, Exp(..), Lambda, LetBinder(..), Lit(..), Match(..), Step(..), ValuePath(..))


-- ============================ ENTRY ============================


{-| THE JS<->WASM BOUNDARY (W2, handoff-jsbackend-w2-ctx): the wasm module the
compiler emitted for this program, the mid keys it exports, and the prims it
serves.  Passed IN by `Mid.WasmModule` (this module does not compute it — the
split and its reach are the driver's), so `Mid.Js.Emit` stays a pure tree ->
text function.

`exports` is EVERY mid key the module carries — an Rt seat reached through a
served prim AND (W3) a user `.mid` module's defun the front end names — so the
membership test below is the one rule that decides "boundary call", whichever
half of the mid side the key lives in.
-}
type alias WasmBridge =
    { b64 : String
    , exports : List String
    , seats : Dict String String
    , entry : String
    }


{-| What every emitter here threads: the defun arities AND (when this program
has a boundary) the bridge.  One record rather than a second parameter on
twenty functions.
-}
type alias Ctx =
    { defuns : Dict String Int
    , bridge : Maybe WasmBridge
    }


{-| Emit ONE JavaScript program: the defuns `reach` selected (in reachability
order — determinism is the plan's risk (iv): nothing here reads a `Dict`'s
iteration order), then the driver line that calls the entry and prints its
result through the runtime's printing rules.

The result is `Err` on the FIRST construct this slice cannot lower, and no text
is produced — a partial module would be the silent miscompile this package
refuses.
-}
emitProgram : List Defun -> String -> Result String String
emitProgram defuns entryKey =
    emitProgramWith Nothing defuns entryKey


{-| The same program with the JS<->wasm boundary attached: a served prim lowers
to a boundary call (`$bnd`) instead of its JS shim, and the emitted artifact
carries the wasm module + the host that marshals across it.  (W2's served set
is a SUBSET of the prim table; every other prim keeps its shim until W6 deletes
the transcription.)
-}
emitProgramWasm : WasmBridge -> List Defun -> String -> Result String String
emitProgramWasm bridge defuns entryKey =
    emitProgramWith (Just bridge) defuns entryKey


emitProgramWith : Maybe WasmBridge -> List Defun -> String -> Result String String
emitProgramWith bridge defuns entryKey =
    let
        ctx =
            { defuns =
                Dict.fromList (List.map (\d -> ( d.key, defunArity d )) defuns)
            , bridge = bridge
            }

        host =
            case bridge of
                Just b ->
                    wasmHost b

                Nothing ->
                    []
    in
    case sequence (List.map (emitDefun ctx) defuns) of
        Err msg ->
            Err msg

        Ok bodies ->
            Result.map
                (\driver ->
                    String.join "\n"
                        (List.concat [ header defuns entryKey, shim, host, bodies, [ driver, "" ] ])
                )
                (entryDriver ctx entryKey)


defunArity : Defun -> Int
defunArity d =
    case d.value of
        Lam l ->
            List.length l.params

        _ ->
            0


{-| THE PINNED V8 STACK BUDGET, in KiB — ONE number, MEASURED (the ladder is in
the module header): the default ~1 MiB stack runs 10453 plain frames and dies
before the 20000-frame non-tail fixture can finish; 8192 KiB runs 80620 plain
frames and 16384 KiB SIGSEGVs on this host, so 8192 is the largest
measured-safe rung.  The emitted program re-execs itself once with it (run.js's
RUN_STACK_KB mechanism), and the diagnostic below names it.
-}
stackKib : Int
stackKib =
    8192


{-| THE ONE DIAGNOSTIC for the stack boundary — natdepth's shape: a named
failure at the real resource boundary, never a silent wrong answer.  Deliberately
distinct from the native arm's "native stack depth exceeded" and the
interpreter's "call stack depth exceeded" so no arm's grep can match another
backend's message.
-}
wasmStackDiagnostic : String
wasmStackDiagnostic =
    "wasm: stack depth exceeded: a non-tail call ran past the "
        ++ String.fromInt WasmEmit.stackLimit
        ++ "-frame wasm budget pinned by this program - rewrite the recursion as "
        ++ "tail-recursive (a saturated self-tail becomes a loop: node has no wasm "
        ++ "PTC) or raise the pinned bound at the top of this file"


{-| A trap out of the wasm half that is NOT a stack check: named as the engine's
own trap (with the pinned bound offered as the likely cause) rather than guessed
as one.
-}
wasmTrapDiagnostic : String
wasmTrapDiagnostic =
    "wasm: the boot trapped in wasm (" ++ String.fromInt WasmEmit.stackLimit ++ "-frame pinned bound, or a trap this lane does not name): "


{-| A `RangeError` out of the wasm half: node reports an ENGINE stack overflow the
same way it reports the JS one (MEASURED at 96,000 nested wasm frames), so the
message names both budgets rather than claiming the JS one.
-}
engineStackDiagnostic : String
engineStackDiagnostic =
    "js/wasm: stack depth exceeded: the recursion exhausted node's stack (the "
        ++ String.fromInt stackKib
        ++ " KiB JS budget THIS program pins, or the wasm stack, which node reports "
        ++ "with the same RangeError) - rewrite it tail-recursively (a saturated "
        ++ "self-tail becomes a loop) or raise the budget at the top of this file"


stackDiagnostic : String
stackDiagnostic =
    "js: stack depth exceeded: the entry's recursion exhausted the "
        ++ String.fromInt stackKib
        ++ " KiB JS stack budget pinned by this program - rewrite the recursion as "
        ++ "tail-recursive (a saturated self-tail becomes a while loop) or raise the "
        ++ "budget at the top of this file"


{-| The driver: call the entry (arity 0) and print its value through
`$printValue` — the transcription of `Rt.printValue` (runtime.mid:2274), which
writes the walk's bytes to stdout and then one newline.

An entry that takes arguments refuses: argv staging lives in `Rt.main`
(`Rt.parseArgsGo`, `Rt.argvInstall`), which this backend does not emit, so an
arity-N entry has no argument source here.
-}
entryDriver : Ctx -> String -> Result String String
entryDriver arities entryKey =
    case arities.bridge of
        Just _ ->
            entryDriverBoot arities entryKey

        Nothing ->
            entryDriverJs arities entryKey


{-| W4's driver: the WASM module drives the boot.
-}
entryDriverBoot : Ctx -> String -> Result String String
entryDriverBoot arities entryKey =
    case Dict.get entryKey arities.defuns of
        Nothing ->
            Err ("js: unknown global referenced: " ++ entryKey)

        Just 0 ->
            Ok
                (String.join "\n"
                    (List.concat
                        [ [ "// THE BOOT (W4): the WASM module drives the run.  Its `__boot` export"
                          , "// calls the entry through the __osier_entry import (the JS half below"
                          , "// evaluates the osier entry and boxes the value), then prints it with"
                          , "// the RUNTIME's own Rt.printValue — lowered from runtime.mid into wasm,"
                          , "// whose write is the env.write import.  No JS copy of the printer is"
                          , "// on this path."
                          ]
                        , [ "if (process.env.OSIER_JS_STACK_DONE !== '1') {"
                          , "  var $r = require('child_process').spawnSync(process.execPath,"
                          , "    ['--stack-size="
                                ++ String.fromInt stackKib
                                ++ "', __filename].concat(process.argv.slice(2)),"
                          , "    { stdio: 'inherit', env: Object.assign({}, process.env, { OSIER_JS_STACK_DONE: '1', OSIER_NO_WASM: $hasWasm === 1 ? '0' : '1' }) });"
                          , "  process.exit($r.status === null ? 1 : $r.status);"
                          , "}"
                          ]
                        , [ "try {"
                          , "  $wasmEx.__boot();"
                          , "} catch ($e) {"
                          , "  // The wasm path traps with WebAssembly.RuntimeError; the sidecar path"
                          , "  // throws a plain Error, so the class test is guarded (W5)."
                          , "  if (typeof WebAssembly === 'object' && WebAssembly !== null && $e instanceof WebAssembly.RuntimeError) {"
                          , "    process.stderr.write("
                                ++ jsString wasmTrapDiagnostic
                                ++ " + String($e) + String.fromCharCode(10));"
                          , "    process.exit(1);"
                          , "  }"
                          , "  if ($e instanceof RangeError && /call stack/i.test(String($e && $e.message))) {"
                          , "    process.stderr.write("
                                ++ jsString engineStackDiagnostic
                                ++ " + String.fromCharCode(10));"
                          , "    process.exit(1);"
                          , "  }"
                          , "  throw $e;"
                          , "}"
                          ]
                        ]
                    )
                )

        Just n ->
            Err
                ("js: the driver calls only a 0-arity entry; "
                    ++ entryKey
                    ++ " has arity "
                    ++ String.fromInt n
                    ++ " so its arguments have no source in the emitted artifact (argv staging is Rt.main's, which this backend does not emit)"
                )


{-| THE OLD DRIVER, kept for the no-bridge lane (`emitProgram`, the mid-entry host
of W1): call the entry and print through the transcribed `$printValue`.

The wasm-bridge driver above replaces this on every front-end artifact (W4).
-}
entryDriverJs : Ctx -> String -> Result String String
entryDriverJs arities entryKey =
    case Dict.get entryKey arities.defuns of
        Nothing ->
            Err ("js: unknown global referenced: " ++ entryKey)

        Just 0 ->
            Ok
                (String.join "\n"
                    [ "// THE STACK BUDGET (U3): V8's stack cannot be raised once node has"
                    , "// started, and a cross-defun tail call (or any non-tail recursion)"
                    , "// grows it.  MEASURED here: the default stack runs 10453 plain frames"
                    , "// (7378 at 3 args, 4478 through $app); the --stack-size ladder is"
                    , "// 2048 KiB -> 20125 frames, 4096 -> 40290, 8192 -> 80620, 16384 ->"
                    , "// SIGSEGV (139), so 8192 KiB is the pinned budget.  The program"
                    , "// re-execs itself ONCE with it (run.js's RUN_STACK_KB mechanism),"
                    , "// then runs the entry behind ONE named diagnostic: V8's refusal is a"
                    , "// catchable RangeError, so the boundary names itself instead of"
                    , "// leaking a bare trace (natdepth's shape, docs/qbe-backend.md)."
                    , "if (process.env.OSIER_JS_STACK_DONE !== '1') {"
                    , "  var $r = require('child_process').spawnSync(process.execPath,"
                    , "    ['--stack-size="
                        ++ String.fromInt stackKib
                        ++ "', __filename].concat(process.argv.slice(2)),"
                    , "    { stdio: 'inherit', env: Object.assign({}, process.env, { OSIER_JS_STACK_DONE: '1' }) });"
                    , "  process.exit($r.status === null ? 1 : $r.status);"
                    , "}"
                    , "try {"
                    , "  $printValue(" ++ jsName entryKey ++ "());"
                    , "} catch ($e) {"
                    , "  if ($e instanceof RangeError && /call stack/i.test(String($e && $e.message))) {"
                    , "    process.stderr.write(" ++ jsString stackDiagnostic ++ " + String.fromCharCode(10));"
                    , "    process.exit(1);"
                    , "  }"
                    , "  throw $e;"
                    , "}"
                    ]
                )

        Just n ->
            Err
                ("js: the driver calls only a 0-arity entry; "
                    ++ entryKey
                    ++ " has arity "
                    ++ String.fromInt n
                    ++ " (Rt.main's argv staging is not emitted — see this module's header)"
                )



-- ============================ DEFUNS ============================


emitDefun : Ctx -> Defun -> Result String String
emitDefun arities d =
    case d.value of
        Lam l ->
            -- EVERY defun body runs inside `while (true)`: the loop is what a
            -- saturated self-tail `continue`s (emitTail), so the wrap is
            -- unconditional and no "does it recurse" pass can drift from the
            -- emitter's own notion of a tail position.
            Result.map
                (\body ->
                    "function "
                        ++ jsName d.key
                        ++ "("
                        ++ String.join ", " (List.map paramName l.params)
                        ++ ") {\n  while (true) {\n"
                        ++ body
                        ++ "\n  }\n}\n"
                        ++ jsName d.key
                        ++ ".a = "
                        ++ String.fromInt (List.length l.params)
                        ++ ";"
                )
                (emitTail arities d.key l.params [] l.body)

        _ ->
            Err ("js: defun " ++ d.key ++ " is not a Lam")


paramName : Binder -> String
paramName b =
    "v" ++ String.fromInt b.id


-- ============================ TAIL POSITION ============================
-- The statement form: every path ENDS in `return <value>;` or, for a saturated
-- self-tail, rewrites the parameters and `continue`s the defun's loop.  See the
-- module header for the rules this mirrors (Mid.Qbe.Lower.lowerTail).
--
-- `path` is the nesting path of the enclosing `Case` alt, and it is what makes
-- the alt labels unique: nested labelled blocks cannot share a label in JS, and
-- a nested case IS emitted as labelled blocks here (it used to be an IIFE, which
-- a `continue` cannot cross).


emitTail : Ctx -> String -> List Binder -> List Int -> Exp -> Result String String
emitTail arities self params path exp =
    case exp of
        NoTail inner ->
            -- Transparent, exactly as lowerTail strips it (Lower.elm:3056).
            emitTail arities self params path inner

        App app ->
            case selfTail app.fn app.args self (List.length params) of
                Just args ->
                    emitSelfTail arities params args

                Nothing ->
                    Result.map (\e -> "return " ++ e ++ ";") (emitExp arities exp)

        If block ->
            Result.map3
                (\c t e ->
                    "if (("
                        ++ c
                        ++ ") === true) { "
                        ++ t
                        ++ " } else { "
                        ++ e
                        ++ " }"
                )
                (emitExp arities block.cond)
                (emitTail arities self params path block.thenBranch)
                (emitTail arities self params path block.elseBranch)

        Let block ->
            case sequence (List.map (letLine arities) block.binders) of
                Err msg ->
                    Err msg

                Ok lines ->
                    Result.map
                        (\b -> String.join "" lines ++ b)
                        (emitTail arities self params path block.body)

        Case branch ->
            emitTailCase arities self params path branch

        _ ->
            Result.map (\e -> "return " ++ e ++ ";") (emitExp arities exp)


{-| Is this `App` a SATURATED self-call (the one shape that becomes a loop)?
The test is `Mid.Qbe.Lower.callFacts`'s: a `GRef` head that is not a 0-arity
force, whose arg count is exactly the defun's arity.  Anything else — a
lambda-headed app, a forced thunk, under/over-application — is a value
expression and keeps the ordinary call.
-}
selfTail : Exp -> List Exp -> String -> Int -> Maybe (List Exp)
selfTail fn args self arity =
    case fn of
        GRef ref ->
            if (not ref.force) && ref.key == self && List.length args == arity then
                Just args

            else
                Nothing

        _ ->
            Nothing


{-| The in-frame loop step: stage every argument into a temp FIRST (an argument
may read a parameter the previous assignment already overwrote), then blit the
temps into the parameter slots and `continue` — `lowerSelfTail`'s "stage args,
blit to the param slots, jump @body".
-}
emitSelfTail : Ctx -> List Binder -> List Exp -> Result String String
emitSelfTail arities params args =
    case sequence (List.indexedMap (\i a -> Result.map (Tuple.pair i) (emitExp arities a)) args) of
        Err msg ->
            Err msg

        Ok pairs ->
            Ok
                ("{ "
                    ++ String.concat
                        (List.map
                            (\( i, a ) -> "var $t" ++ String.fromInt i ++ " = " ++ a ++ "; ")
                            pairs
                        )
                    ++ String.concat
                        (List.map2
                            (\b ( i, _ ) -> paramName b ++ " = $t" ++ String.fromInt i ++ "; ")
                            params
                            pairs
                        )
                    ++ "continue; }"
                )


emitTailCase :
    Ctx
    -> String
    -> List Binder
    -> List Int
    ->
        { scrutinee : Exp
        , scrutId : Binder
        , alts : List Alt
        , endLabel : String
        }
    -> Result String String
emitTailCase arities self params path branch =
    Result.map2
        (\scrutText altsText ->
            "var "
                ++ paramName branch.scrutId
                ++ " = "
                ++ scrutText
                ++ "; "
                ++ altsText
                ++ "throw new Error('js: non-exhaustive case'); "
        )
        (emitExp arities branch.scrutinee)
        (emitTailAlts arities branch.scrutId self params path (List.indexedMap Tuple.pair branch.alts))


emitTailAlts :
    Ctx
    -> Binder
    -> String
    -> List Binder
    -> List Int
    -> List ( Int, Alt )
    -> Result String String
emitTailAlts arities scrutId self params path alts =
    Result.map (String.join " ")
        (sequence (List.map (\( i, alt ) -> emitTailAlt arities scrutId self params (path ++ [ i ]) alt) alts))


emitTailAlt : Ctx -> Binder -> String -> List Binder -> List Int -> Alt -> Result String String
emitTailAlt arities scrutId self params labelPath alt =
    let
        label =
            "$c" ++ String.join "_" (List.map String.fromInt labelPath)
    in
    Result.map3
        (\tests binds body -> label ++ ": { " ++ tests ++ binds ++ body ++ " }")
        (emitGuardedTests arities scrutId alt.matches label)
        (emitBinds arities scrutId alt.binds)
        (emitTail arities self params labelPath alt.body)



-- ============================ EXPRESSIONS ============================
-- Every expression is emitted as a JS EXPRESSION.  Control flow that needs
-- STATEMENTS (`If`, `Let`, `Case`) becomes an immediately invoked function
-- expression here, so a VALUE position never has to know where the enclosing
-- function's tail is; the tail positions are `emitTail`'s alone.  `NoTail` is
-- transparent (lowerTail strips it), and a `Lam` emits its own body through the
-- VALUE path — a lambda body is its own function, whose self key is "" (see the
-- module header).


emitExp : Ctx -> Exp -> Result String String
emitExp arities exp =
    case exp of
        Lit lit ->
            emitLit lit

        Var id ->
            Ok ("v" ++ String.fromInt id)

        GRef ref ->
            -- A `force`d GRef is a 0-arity THUNK: `Mid.FromAst.globalRefByKey`
            -- marks a global whose arity is 0 that way, and the value is the
            -- defun APPLIED (Qbe.Lower.lowerGRefValue: "0-arg thunk: apply it
            -- for its value").  An unforced one is the closure itself.
            if isMidExport arities ref.key then
                if ref.force then
                    Ok (bndCall ref.key "")

                else
                    Err
                        ("js: the mid defun "
                            ++ ref.key
                            ++ " is a wasm export; a BARE reference would need a closure value across the boundary (W2 crosses calls and values, not closures — plan §2 D3(iii) is W4)"
                        )

            else if Dict.member ref.key arities.defuns then
                if ref.force then
                    Ok (jsName ref.key ++ "()")

                else
                    Ok (jsName ref.key)

            else
                Err ("js: unknown global referenced: " ++ ref.key)

        Lam l ->
            emitLam arities l

        NoTail inner ->
            emitExp arities inner

        App app ->
            case emitArgs arities app.args of
                Err msg ->
                    Err msg

                Ok argsText ->
                    case app.fn of
                        -- A `GRef` applied at exactly its arity is a DIRECT JS
                        -- call: no `$app` dispatch for a statically-known
                        -- callee.  A forced 0-arity thunk with no args is its
                        -- own force; anything else dispatches through `$app`
                        -- ON THE UNFORCED NAME, so a thunk head is forced by
                        -- `$app`'s `f.a === 0` arm and the spine args apply to
                        -- the result (Qbe.Lower.lowerApp).
                        GRef ref ->
                            if isMidExport arities ref.key then
                                Ok (bndCall ref.key argsText)

                            else if (not ref.force) && Dict.get ref.key arities.defuns == Just (List.length app.args) then
                                Ok (jsName ref.key ++ "(" ++ argsText ++ ")")

                            else if ref.force && List.isEmpty app.args then
                                Ok (jsName ref.key ++ "()")

                            else if Dict.member ref.key arities.defuns then
                                Ok ("$app(" ++ jsName ref.key ++ ", [" ++ argsText ++ "])")

                            else
                                Err ("js: unknown global referenced: " ++ ref.key)

                        _ ->
                            Result.map
                                (\fnText -> "$app(" ++ fnText ++ ", [" ++ argsText ++ "])")
                                (emitExp arities app.fn)

        PrimApp app ->
            emitPrim arities app.prim app.args

        Let block ->
            emitLet arities block.binders block.body

        If block ->
            Result.map3
                (\c t e ->
                    "(function() { if (("
                        ++ c
                        ++ ") === true) { return "
                        ++ t
                        ++ "; } else { return "
                        ++ e
                        ++ "; } })()"
                )
                (emitExp arities block.cond)
                (emitExp arities block.thenBranch)
                (emitExp arities block.elseBranch)

        ShortAnd block ->
            Result.map2
                (\l r -> "((" ++ l ++ ") === true ? ((" ++ r ++ ") === true) : false)")
                (emitExp arities block.left)
                (emitExp arities block.right)

        ShortOr block ->
            Result.map2
                (\l r -> "((" ++ l ++ ") === true ? true : ((" ++ r ++ ") === true))")
                (emitExp arities block.left)
                (emitExp arities block.right)

        NotEqual block ->
            Result.map2
                (\l r -> "(!$eq(" ++ l ++ ", " ++ r ++ "))")
                (emitExp arities block.left)
                (emitExp arities block.right)

        -- `Case`/`Con`/`Tup`/`Record*`/`ListLit` — U2's construct set.
        Case branch ->
            emitCase arities branch

        Con con ->
            Result.map
                (\argsText ->
                    "$con(" ++ jsString con.tag ++ ", [" ++ argsText ++ "])"
                )
                (emitArgs arities con.args)

        Tup es ->
            emitExp arities (buildTuple es)

        ListLit es ->
            emitExp arities (buildList es)

        RecordLit setters ->
            emitExp arities (buildRecord setters)

        RecordGet rec name ->
            emitExp arities (buildRecordGet rec name)

        RecordUpdate update ->
            emitExp arities (buildRecordUpdate update)

        other ->
            Err
                ("js: "
                    ++ expName other
                    ++ " is not ported to the JS backend (U2 ports the surface construct set: "
                    ++ "Lit/Var/GRef/Lam/App/PrimApp/Let/Case/Con/Tup/Record*/ListLit/"
                    ++ "If/ShortAnd/ShortOr/NotEqual; Loop/Break/Continue and the Unsafe "
                    ++ "raw nodes belong to the runtime lane — see this module's header)"
                )


emitArgs : Ctx -> List Exp -> Result String String
emitArgs arities args =
    Result.map (String.join ", ") (sequence (List.map (emitExp arities) args))


emitLam : Ctx -> Lambda -> Result String String
emitLam arities l =
    Result.map
        (\body ->
            "(function() { var g = function("
                ++ String.join ", " (List.map paramName l.params)
                ++ ") { return "
                ++ body
                ++ "; }; g.a = "
                ++ String.fromInt (List.length l.params)
                ++ "; return g; })()"
        )
        (emitExp arities l.body)


emitLet : Ctx -> List LetBinder -> Exp -> Result String String
emitLet arities binders body =
    case sequence (List.map (letLine arities) binders) of
        Err msg ->
            Err msg

        Ok lines ->
            Result.map
                (\b -> "(function() { " ++ String.join "" lines ++ "return " ++ b ++ "; })()")
                (emitExp arities body)


letLine : Ctx -> LetBinder -> Result String String
letLine arities binder =
    case binder of
        LetBind b ->
            Result.map
                (\v -> "var " ++ paramName b.binder ++ " = " ++ v ++ "; ")
                (emitExp arities b.value)

        LetDestruct d ->
            -- `Mid.Qbe.Lower.lowerLetDestruct`'s shape: the value into the
            -- scrutinee binder, the ordered tests (any failure is the loud
            -- non-exhaustive throw), then the pattern binds, then the body.
            emitLetDestruct arities d



{-| A destructuring `let`, as STATEMENTS in the enclosing IIFE: the value into
the scrutinee binder, the ordered tests (any failure is the loud non-exhaustive
throw), then the pattern binds.  Sequential, so a later `let` binder sees these
binders — Elm 0.19 `let`s are sequential.
-}
emitLetDestruct :
    Ctx
    ->
        { scrutId : Binder
        , value : Exp
        , matches : List Match
        , binds : List ( Binder, ValuePath )
        , badLabel : String
        , okLabel : String
        }
    -> Result String String
emitLetDestruct arities d =
    Result.map3
        (\valueText testText bindText ->
            "var "
                ++ paramName d.scrutId
                ++ " = "
                ++ valueText
                ++ "; if (!("
                ++ testText
                ++ ")) { throw new Error('js: non-exhaustive let pattern'); } "
                ++ bindText
        )
        (emitExp arities d.value)
        (emitTests arities d.scrutId d.matches)
        (emitBinds arities d.scrutId d.binds)



-- ============================ CASE ============================
-- `Mid.Qbe.Lower.lowerAlts`'s control flow, in JS: the scrutinee is bound, then
-- each alt is a LABELLED BLOCK — its ordered tests each `break` to the block's
-- exit on failure (so alt n+1 is the next block), a passing alt emits its
-- binds and returns its body, and falling off the last block is the runtime's
-- loud `non-exhaustive case`.
--
-- The labels are `$c0, $c1, ...`, unique WITHIN the emitted IIFE and
-- deterministic (index order), which is what the plan's risk (iv) needs: no
-- name from the tree, no Dict order.


emitCase : Ctx -> { scrutinee : Exp, scrutId : Binder, alts : List Alt, endLabel : String } -> Result String String
emitCase arities branch =
    Result.map2
        (\scrutText altsText ->
            "(function() { var "
                ++ paramName branch.scrutId
                ++ " = "
                ++ scrutText
                ++ "; "
                ++ altsText
                ++ "throw new Error('js: non-exhaustive case'); })()"
        )
        (emitExp arities branch.scrutinee)
        (emitAlts arities branch.scrutId (List.indexedMap Tuple.pair branch.alts))


emitAlts : Ctx -> Binder -> List ( Int, Alt ) -> Result String String
emitAlts arities scrutId alts =
    Result.map (String.join " ")
        (sequence (List.map (emitAlt arities scrutId) alts))


emitAlt : Ctx -> Binder -> ( Int, Alt ) -> Result String String
emitAlt arities scrutId ( index, alt ) =
    let
        label =
            "$c" ++ String.fromInt index
    in
    Result.map3
        (\tests binds body ->
            label
                ++ ": { "
                ++ tests
                ++ binds
                ++ "return "
                ++ body
                ++ "; }"
        )
        (emitGuardedTests arities scrutId alt.matches label)
        (emitBinds arities scrutId alt.binds)
        (emitExp arities alt.body)


{-| Each test in source order, each `break`-ing out of `label` on failure.  The
path expression sits INSIDE its own `if`, so a failed earlier test means a later
path is never read (its shape is not known to be the right one).
-}
emitGuardedTests : Ctx -> Binder -> List Match -> String -> Result String String
emitGuardedTests arities scrutId matches label =
    Result.map
        (\tests ->
            String.concat
                (List.map (\t -> "if (!(" ++ t ++ ")) { break " ++ label ++ "; } ") tests)
        )
        (sequence (List.map (emitMatch arities scrutId) matches))


emitTests : Ctx -> Binder -> List Match -> Result String String
emitTests arities scrutId matches =
    if List.isEmpty matches then
        -- No test at all (a nested tuple/record pattern whose bindings are
        -- pure path chases) is unfailingly TRUE, not an empty `()`.
        Ok "true"

    else
        Result.map (String.join " && ") (sequence (List.map (emitMatch arities scrutId) matches))


{-| One `Match`, as a JS boolean EXPRESSION — `Mid.Qbe.Lower.lowerMatch`:

  * `MCons`/`MEmpty`/`MVector` — the valtag test (`lowerTagMatch`), on the value
    reached by the match's steps;
  * `MTagEq` — the runtime's `=` against the tag SYMBOL (lowerMatch's
    `lowerEqMatch` route; the pointer-inline `lowerPtrEqMatch` is a QBE
    optimisation with the same answer, and this representation has no pointer);
  * `MLitEq` — the runtime's `=` against the literal.
-}
emitMatch : Ctx -> Binder -> Match -> Result String String
emitMatch arities scrutId match =
    case match of
        MCons steps ->
            Result.map (\p -> "$isTag(" ++ p ++ ", 4)") (emitPath arities scrutId steps)

        MEmpty steps ->
            Result.map (\p -> "$isTag(" ++ p ++ ", 5)") (emitPath arities scrutId steps)

        MVector steps ->
            Result.map (\p -> "$isTag(" ++ p ++ ", 10)") (emitPath arities scrutId steps)

        MTagEq steps tag ->
            Result.map
                (\p -> "$eq(" ++ p ++ ", $sym(" ++ jsString tag ++ "))")
                (emitPath arities scrutId steps)

        MLitEq steps lit ->
            Result.map2
                (\litText p -> "$eq(" ++ litText ++ ", " ++ p ++ ")")
                (emitLit lit)
                (emitPath arities scrutId steps)


emitBinds : Ctx -> Binder -> List ( Binder, ValuePath ) -> Result String String
emitBinds arities scrutId binds =
    Result.map (String.concat)
        (sequence
            (List.map
                (\( binder, path ) ->
                    Result.map
                        (\p -> "var " ++ paramName binder ++ " = " ++ p ++ "; ")
                        (emitValuePath arities scrutId path)
                )
                binds
            )
        )


emitValuePath : Ctx -> Binder -> ValuePath -> Result String String
emitValuePath arities scrutId path =
    case path of
        VPath steps ->
            emitPath arities scrutId steps

        VField steps field ->
            -- `Mid.Qbe.Lower.lowerPath`'s VField arm, on the assoc-chain route:
            -- `snd (assoc (sym field) rec)`.
            Result.map
                (\p ->
                    "$snd($assoc($sym("
                        ++ jsString field
                        ++ "), "
                        ++ p
                        ++ "))"
                )
                (emitPath arities scrutId steps)


{-| `readSteps`: a chain of alloc-free chases from the scrutinee binder.  Each
step is the val arm's payload read (`Mid.Qbe.Lower.lowerStep`/`chaseField`):
`FstStep`/`HdStep` are payload word 0, `SndStep` (with the runtime's consArr
flag, which `Mid.JsModule` passes TRUE) and `TlStep` are payload word 1, and
`IdxStep j` is element j of the vector body.
-}
emitPath : Ctx -> Binder -> List Step -> Result String String
emitPath _ scrutId steps =
    Ok (List.foldl stepText (paramName scrutId) steps)


stepText : Step -> String -> String
stepText step soFar =
    case step of
        FstStep ->
            "$fst(" ++ soFar ++ ")"

        SndStep ->
            "$snd(" ++ soFar ++ ")"

        HdStep ->
            "$fst(" ++ soFar ++ ")"

        TlStep ->
            "$snd(" ++ soFar ++ ")"

        IdxStep j ->
            "$idx(" ++ soFar ++ ", " ++ String.fromInt j ++ ")"



-- ============================ THE DESUGARS ============================
-- Transcribed from `Mid.Qbe.Lower` (buildTuple/buildList/buildRecord/
-- buildRecordGet/buildRecordUpdate, Lower.elm:13727-13810) so both backends
-- build the same representation from the same tree — the Ir header's rule that
-- the representation is a LOWERING choice, made the same way twice.


buildTuple : List Exp -> Exp
buildTuple es =
    case es of
        x :: xs ->
            if List.isEmpty xs then
                x

            else
                PrimApp { prim = "cons", args = [ x, buildTuple xs ] }

        [] ->
            Lit (LNumber 0)


buildList : List Exp -> Exp
buildList es =
    case es of
        x :: xs ->
            PrimApp { prim = "cons", args = [ x, buildList xs ] }

        [] ->
            PrimApp { prim = "emptylist", args = [ Lit (LNumber 0) ] }


buildRecord : List ( String, Exp ) -> Exp
buildRecord setters =
    case setters of
        ( field, value ) :: rest ->
            PrimApp
                { prim = "cons"
                , args =
                    [ PrimApp { prim = "@p", args = [ Lit (LSymbol field), value ] }
                    , buildRecord rest
                    ]
                }

        [] ->
            PrimApp { prim = "emptylist", args = [ Lit (LNumber 0) ] }


buildRecordGet : Exp -> String -> Exp
buildRecordGet rec field =
    PrimApp
        { prim = "snd"
        , args = [ PrimApp { prim = "assoc", args = [ Lit (LSymbol field), rec ] } ]
        }


buildRecordUpdate : { base : Exp, updates : List ( String, Exp ) } -> Exp
buildRecordUpdate update =
    List.foldl
        (\( field, value ) acc ->
            PrimApp
                { prim = "cons"
                , args = [ PrimApp { prim = "@p", args = [ Lit (LSymbol field), value ] }, acc ]
                }
        )
        update.base
        update.updates



-- ============================ PRIMS ============================
-- The prim table is `Mid.Rt.impls` (Rt.elm:1251) — the single list of the prim
-- names the language has and each one's arity — so a prim this backend does not
-- implement is refused AT EMIT TIME by name, never dispatched to a missing
-- shim function at run time.


{-| Is this key one the wasm module exports?  Such a key is NOT a JS defun, so
every reference to it is a boundary call.
-}
isMidExport : Ctx -> String -> Bool
isMidExport ctx key =
    case ctx.bridge of
        Nothing ->
            False

        Just b ->
            List.member key b.exports


{-| A boundary call: the host boxes every argument, calls the export, unboxes
the result and resets the box arena (§2 D3's box-call-unbox-within-one-call
rooting rule).  One host function, so the emitted text never repeats the
marshalling.
-}
bndCall : String -> String -> String
bndCall key argsText =
    "$bnd(" ++ jsString key ++ ", [" ++ argsText ++ "])"


emitPrim : Ctx -> String -> List Exp -> Result String String
emitPrim arities prim args =
    case servedSeat arities prim of
        Just ( arity, key ) ->
            if arity /= List.length args then
                Err
                    ("js: PrimApp '"
                        ++ prim
                        ++ "' takes "
                        ++ String.fromInt arity
                        ++ " args, the tree has "
                        ++ String.fromInt (List.length args)
                    )

            else
                Result.map (\argsText -> bndCall key argsText) (emitArgs arities args)

        Nothing ->
            emitPrimShim arities prim args


{-| A prim the wasm module serves: its arity (from the prim table) and the mid
key the boundary calls.  A prim whose seat the runtime declares but whose Rt
defun this compile did not put in the module is NOT served — it keeps its JS
shim, which is the W2 subset rule (W6 deletes the shim when the served set is
complete).
-}
servedSeat : Ctx -> String -> Maybe ( Int, String )
servedSeat ctx prim =
    case ctx.bridge of
        Nothing ->
            Nothing

        Just b ->
            case Dict.get prim b.seats of
                Nothing ->
                    Nothing

                Just key ->
                    case Dict.get prim primTable of
                        Just ( arity, _, _ ) ->
                            Just ( arity, key )

                        Nothing ->
                            Just ( 0, key )


emitPrimShim : Ctx -> String -> List Exp -> Result String String
emitPrimShim arities prim args =
    case primSeat prim of
        Nothing ->
            Err
                ("js: PrimApp '"
                    ++ prim
                    ++ "' is not a prim the runtime declares (Mid.Rt.impls) — "
                    ++ "a mis-named prim is a front-end bug, refused rather than guessed"
                )

        Just ( arity, fn, ported ) ->
            if arity /= List.length args then
                Err
                    ("js: PrimApp '"
                        ++ prim
                        ++ "' takes "
                        ++ String.fromInt arity
                        ++ " args, the tree has "
                        ++ String.fromInt (List.length args)
                    )

            else if not ported then
                Err
                    ("js: the prim '"
                        ++ prim
                        ++ "' is declared by the runtime (Mid.Rt.impls) but its JS seat is not ported yet "
                        ++ "(U2 ports the value core: arithmetic/comparison/cons/vector/record/string seats)"
                    )

            else
                Result.map
                    (\argsText -> "(" ++ fn ++ "(" ++ argsText ++ "))")
                    (emitArgs arities args)


{-| `(arity, shim function, ported)` for every prim `Mid.Rt.impls` names.  An
unported row keeps its ARITY, so a wrong-arity tree still reports arity rather
than being mistaken for an unknown name.
-}
primSeat : String -> Maybe ( Int, String, Bool )
primSeat prim =
    Dict.get prim primTable


primTable : Dict String ( Int, String, Bool )
primTable =
    Dict.fromList
        [ ( "cons", ( 2, "$cons", True ) )
        , ( "@p", ( 2, "$cons", True ) )
        , ( "emptylist", ( 1, "$emptylist", True ) )
        , ( "=", ( 2, "$eq", True ) )
        , ( "+", ( 2, "$add", True ) )
        , ( "-", ( 2, "$sub", True ) )
        , ( "*", ( 2, "$mul", True ) )
        , ( "/", ( 2, "$idiv", True ) )
        , ( "pow", ( 2, "$pow", True ) )
        , ( "f/", ( 2, "$fdiv", True ) )
        , ( "<", ( 2, "$lt", True ) )
        , ( "<=", ( 2, "$le", True ) )
        , ( ">", ( 2, "$gt", True ) )
        , ( ">=", ( 2, "$ge", True ) )
        , ( "bitwise-and", ( 2, "$bitAnd", True ) )
        , ( "bitwise-or", ( 2, "$bitOr", True ) )
        , ( "bitwise-xor", ( 2, "$bitXor", True ) )
        , ( "bitwise-not", ( 1, "$bitNot", True ) )
        , ( "bitwise-shift-left", ( 2, "$bitShl", True ) )
        , ( "bitwise-shift-right", ( 2, "$bitShr", True ) )
        , ( "bitwise-shift-right-zf", ( 2, "$bitShrZf", True ) )
        , ( "number?", ( 1, "$numberP", True ) )
        , ( "string?", ( 1, "$stringP", True ) )
        , ( "cons?", ( 1, "$consP", True ) )
        , ( "empty?", ( 1, "$emptyP", True ) )
        , ( "c-strlen", ( 1, "$clen", True ) )
        , ( "char-code", ( 2, "$charCode", True ) )
        , ( "substring", ( 3, "$substring", True ) )
        , ( "cn", ( 2, "$cn", True ) )
        , ( "repeat", ( 2, "$repeat", True ) )
        , ( "joinPrim", ( 2, "$join", True ) )
        , ( "absvector", ( 1, "$absvector", True ) )
        , ( "address->", ( 3, "$vecStore", True ) )
        , ( "<-address", ( 2, "$vecLoad", True ) )
        , ( "assoc", ( 2, "$assoc", True ) )
        , ( "snd", ( 1, "$snd", True ) )
        , ( "intern", ( 1, "$intern", True ) )
        , ( "str", ( 1, "$str", True ) )

        -- DECLARED BUT NOT PORTED (the arity is still the runtime's, so the
        -- refusal is about the SEAT and not about the tree):
        , ( "shen.str->bytes", ( 1, "?", False ) )
        , ( "shen.bytes->string", ( 1, "?", False ) )
        , ( "recGet", ( 2, "?", False ) )
        , ( "recUpd", ( 3, "?", False ) )
        , ( "recInsert", ( 3, "?", False ) )
        , ( "recToChain", ( 1, "?", False ) )
        , ( "write-byte", ( 2, "?", False ) )
        , ( "read-byte", ( 1, "?", False ) )
        , ( "open", ( 2, "?", False ) )
        , ( "close", ( 1, "?", False ) )
        , ( "value", ( 1, "?", False ) )
        , ( "strToFloat", ( 1, "?", False ) )
        , ( "sqrt", ( 1, "?", False ) )
        , ( "log", ( 1, "?", False ) )
        , ( "logBase", ( 2, "?", False ) )
        , ( "sin", ( 1, "?", False ) )
        , ( "cos", ( 1, "?", False ) )
        , ( "tan", ( 1, "?", False ) )
        , ( "asin", ( 1, "?", False ) )
        , ( "acos", ( 1, "?", False ) )
        , ( "atan", ( 1, "?", False ) )
        , ( "atan2", ( 2, "?", False ) )
        , ( "round", ( 1, "?", False ) )
        , ( "floor", ( 1, "?", False ) )
        , ( "ceiling", ( 1, "?", False ) )
        , ( "truncate", ( 1, "?", False ) )
        , ( "isNaN", ( 1, "?", False ) )
        , ( "isInfinite", ( 1, "?", False ) )
        , ( "getpid", ( 1, "?", False ) )
        , ( "getcwd", ( 1, "?", False ) )
        , ( "cd", ( 1, "?", False ) )
        , ( "getenv", ( 1, "?", False ) )
        , ( "setenv", ( 2, "?", False ) )
        , ( "glob", ( 1, "?", False ) )
        , ( "exec-plan", ( 1, "?", False ) )
        , ( "read-file-as-string", ( 1, "?", False ) )
        ]



-- ============================ LITERALS ============================
-- `LNumber` is the host-exact integer (`|n| <= 2^53`) and becomes a JS number.
-- `LNumberBig` is the VALIDATED canonical decimal digits of a literal OUTSIDE
-- that range — a JS double cannot hold it exactly, so this is F1's LOUD
-- refusal, never a silent rounding.  A string literal becomes its UTF-8 BYTES
-- (`$mkstr($enc(..))`), which is the byte-addressed text model.


emitLit : Lit -> Result String String
emitLit lit =
    case lit of
        LNumber n ->
            Ok (String.fromInt n)

        LNumberBig digits ->
            Err
                ("js: int literal "
                    ++ digits
                    ++ " exceeds 2^53-1 (the val arm's Int is a JS double; the i64-wrap gap and BigInt are parked — plan F1)"
                )

        LFloat f ->
            Ok (floatText f)

        LString s ->
            Ok ("$mkstr($enc(" ++ jsString s ++ "))")

        LSymbol s ->
            Ok ("$sym(" ++ jsString s ++ ")")

        LBoolean b ->
            Ok
                (if b then
                    "true"

                 else
                    "false"
                )


{-| A JS number literal for a Float.  `String.fromFloat` is Elm's shortest
round-trip form, which is what `Rt.floatText` prints (`fShortest` + the `.0`
rule) — except that an INTEGRAL float loses its `.0` here, because Int and Float
are one JS type: F1's recorded float-printing divergence.
-}
floatText : Float -> String
floatText f =
    let
        shown =
            String.fromFloat f
    in
    if String.contains "e" shown || String.contains "." shown then
        shown

    else
        shown ++ ".0"



-- ============================ NAMES ============================
-- A defun key is a dotted name ("ApplyTwice.main", "Rt.+", "+.curried"), so it
-- needs a JS identifier.  The mangling is INJECTIVE: [A-Za-z0-9] pass through,
-- `.` becomes `_`, and every other character becomes `_x<code>_`.


jsName : String -> String
jsName key =
    "$" ++ String.concat (List.map jsNameChar (String.toList key))


jsNameChar : Char -> String
jsNameChar c =
    if Char.isAlphaNum c then
        String.fromChar c

    else if c == '.' then
        "_"

    else
        "_x" ++ String.fromInt (Char.toCode c) ++ "_"


jsString : String -> String
jsString s =
    "\"" ++ String.concat (List.map jsStringChar (String.toList s)) ++ "\""


jsStringChar : Char -> String
jsStringChar c =
    case c of
        '"' ->
            "\\\""

        '\\' ->
            "\\\\"

        '\n' ->
            "\\n"

        '\r' ->
            "\\r"

        '\t' ->
            "\\t"

        _ ->
            if Char.toCode c < 32 then
                "\\u" ++ hex4 (Char.toCode c)

            else
                String.fromChar c


hex4 : Int -> String
hex4 n =
    String.fromList
        [ hexDigit (n // 4096)
        , hexDigit (modBy 4096 n // 256)
        , hexDigit (modBy 256 n // 16)
        , hexDigit (modBy 16 n)
        ]


hexDigit : Int -> Char
hexDigit n =
    if n < 10 then
        Char.fromCode (48 + n)

    else
        Char.fromCode (87 + n)



-- ============================ UNPORTED CONSTRUCT NAMES ============================
-- One name per constructor, so a refusal says WHICH construct it met.  The
-- exhaustive `case` is the point: a new `Mid.Ir` constructor fails the build
-- here until a unit decides what it means for the JS backend.


expName : Exp -> String
expName exp =
    case exp of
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

        Con con ->
            "Con " ++ con.tag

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
            "an Unsafe (raw) node"



-- ============================ SEQUENCE ============================


sequence : List (Result String a) -> Result String (List a)
sequence results =
    List.foldr (Result.map2 (::)) (Ok []) results



-- ============================ THE HEADER ============================
-- Deterministic text: the entry key, the defun count, and the decisions a
-- reader of the emitted file needs.  No timestamp, no Dict iteration order
-- (the plan's risk (iv)).


header : List Defun -> String -> List String
header defuns entryKey =
    [ "// Generated by the Osier JS backend (Mid.Js.Emit, U2) — DO NOT EDIT."
    , "// entry: "
        ++ entryKey
        ++ " · "
        ++ String.fromInt (List.length defuns)
        ++ " defuns reached from it"
    , "//"
    , "// Value model (the val arm's tags over JS values): Int and Float are JS"
    , "// numbers (an Int outside 2^53 is refused at EMIT time; the runtime's i64"
    , "// WRAP and a float's integral `2.0` rendering are recorded gaps — BigInt"
    , "// and the float tag are later units).  String is {t:1, b:<UTF-8 bytes>} —"
    , "// BYTE-addressed, so String.length is a byte count.  Symbol is {t:2, e:[name]};"
    , "// Bool is a JS boolean; a list cell is {t:4, e:[car,cdr]}, nil {t:5}, an"
    , "// ADT/vector {t:10, e:[tagSym, args..]}.  Closures are arity-tagged JS"
    , "// functions (`.a`) applied by $app.  A saturated self-tail is an in-frame"
    , "// `while` loop; a cross-tail stays a call under the pinned 8192 KiB stack"
    , "// budget with ONE named diagnostic at the boundary (see the driver).  The"
    , "// printer ($printValue) is a transcription of Rt.pvV; Rt.main is not emitted"
    , "// (see Mid.Js.Emit's header)."
    , ""
    ]



-- ============================ THE HOST SHIM ============================
-- Everything a value op, a prim seat or the printer needs from the host, inline
-- in the emitted file so `node out.js` is self-contained.  There are NO raw
-- memory nodes here: this backend has no byte-addressed heap, so no
-- `malloc`/`wload`/`payload` seat exists to host (see THE RUNTIME INJECTION in
-- this module's header).  Every function is named after the runtime defun whose
-- behaviour it TRANSCRIBES, so a divergence is checkable against runtime.mid.


shim : List String
shim =
    List.concat
        [ shimValues
        , shimClosures
        , shimNumbers
        , shimEquality
        , shimText
        , shimAggregates
        , shimPredicates
        , shimPrinter
        ]


shimValues : List String
shimValues =
    [ "// ============ values (the val arm's tags over JS values) ============"
    , "var $NIL = { t: 5, e: [] };"
    , "function $mkstr(b) { return { t: 1, b: b }; }"
    , "function $sym(name) { return { t: 2, e: [name] }; }"
    , "function $cons(car, cdr) { return { t: 4, e: [car, cdr] }; }"
    , "function $vec(elems) { return { t: 10, e: elems }; }"
    , "function $con(tag, args) { return { t: 10, e: [$sym(tag)].concat(args) }; }"
    , "function $emptylist(dummy) { return $NIL; }"
    , "function $isTag(v, t) { return v !== null && typeof v === 'object' && v.t === t; }"
    , "function $fst(v) { return v.e[0]; }"
    , "function $snd(v) { return v.e[1]; }"
    , "function $idx(v, i) { return v.e[i]; }"
    , "// Rt.die: the runtime's named-error channel — write stderr, exit 1."
    , "function $die(msg) { process.stderr.write(msg + String.fromCharCode(10)); process.exit(1); }"
    , ""
    ]


shimClosures : List String
shimClosures =
    [ "// ============ closures: the elm-compiler crib's F/A idiom ============"
    , "// $app: apply a closure VALUE.  The arity rides on the function object"
    , "// (`.a`): saturated -> call, under-applied -> a partial closure whose arity"
    , "// is what is left, over-applied -> call, then apply the rest."
    , "function $app(f, args) {"
    , "  if (typeof f !== 'function' || typeof f.a !== 'number') {"
    , "    throw new Error('js: applied a value that is not a closure');"
    , "  }"
    , "  if (args.length === f.a) { return f.apply(null, args); }"
    , "  if (args.length < f.a) { return $part(f, args); }"
    , "  return $app(f.apply(null, args.slice(0, f.a)), args.slice(f.a));"
    , "}"
    , "function $part(f, args) {"
    , "  var g = function () {"
    , "    var more = Array.prototype.slice.call(arguments);"
    , "    return $app(f, args.concat(more));"
    , "  };"
    , "  g.a = f.a - args.length;"
    , "  return g;"
    , "}"
    , ""
    ]


shimNumbers : List String
shimNumbers =
    [ "// ============ arithmetic (Rt.+ - * / pow f/ < <= > >=) ============"
    , "// Ints are JS doubles here: exact to 2^53, and the runtime's i64 WRAP is a"
    , "// recorded gap (plan F1).  The comparisons are the runtime's own: a non-"
    , "// number operand answers false (Rt.<'s else arm) rather than a JS coercion."
    , "function $add(a, b) { return a + b; }"
    , "function $sub(a, b) { return a - b; }"
    , "function $mul(a, b) { return a * b; }"
    , "function $fdiv(a, b) { return a / b; }"
    , "// Rt./ — the integer divide, whose two i64 corners halt BY NAME (L3-U2)."
    , "function $idiv(a, b) {"
    , "  if (b === 0) { $die('qbe-rt: division by zero: `// 0` has no i64 value'); }"
    , "  if (b === -1 && a === -9007199254740992) {"
    , "    $die('qbe-rt: division overflow: `INT64_MIN // -1` is 2^63, which is not an i64');"
    , "  }"
    , "  return Math.trunc(a / b);"
    , "}"
    , "// Rt.pow/Rt.powGo — exponentiation by squaring; a negative exponent halts"
    , "// by name, and `0 ^ 0` is 1 (the accumulator's start)."
    , "function $pow(b, e) {"
    , "  if (e < 0) { $die('qbe-rt: negative exponent: `^` requires an exponent >= 0'); }"
    , "  var acc = 1;"
    , "  var base = b;"
    , "  var n = e;"
    , "  while (n > 0) {"
    , "    if (n % 2 === 1) { acc = acc * base; }"
    , "    base = base * base;"
    , "    n = Math.floor(n / 2);"
    , "  }"
    , "  return acc;"
    , "}"
    , "function $lt(a, b) { return (typeof a === 'number' && typeof b === 'number') ? a < b : false; }"
    , "function $le(a, b) { return (typeof a === 'number' && typeof b === 'number') ? a <= b : false; }"
    , "function $gt(a, b) { return (typeof a === 'number' && typeof b === 'number') ? a > b : false; }"
    , "function $ge(a, b) { return (typeof a === 'number' && typeof b === 'number') ? a >= b : false; }"
    , "// The Bitwise family is i32 (Rt.bitwise-*), so each seat is a JS 32-bit op."
    , "function $toI32(v) { return (v | 0); }"
    , "function $bitAnd(a, b) { return $toI32(a) & $toI32(b); }"
    , "function $bitOr(a, b) { return $toI32(a) | $toI32(b); }"
    , "function $bitXor(a, b) { return $toI32(a) ^ $toI32(b); }"
    , "function $bitNot(a) { return ~$toI32(a); }"
    , "function $bitShl(c, v) { return $toI32(v) << ($toI32(c) & 31); }"
    , "function $bitShr(c, v) { return $toI32(v) >> ($toI32(c) & 31); }"
    , "function $bitShrZf(c, v) { return $toI32(v) >>> ($toI32(c) & 31); }"
    , ""
    ]


shimEquality : List String
shimEquality =
    [ "// ============ = (Rt.= + Rt.deepEq) ============"
    , "// The runtime's arms: numbers/floats by value, strings by BYTE equality,"
    , "// symbols by name, booleans, cons/vector/record by a depth-first walk, nil"
    , "// only with nil, everything else false.  (Rt.='s symbol/symbol arm is a"
    , "// pointer OR a name walk; here the name is the identity.)"
    , "function $eq(a, b) {"
    , "  if (a === b) { return true; }"
    , "  if (typeof a === 'number' || typeof b === 'number') { return false; }"
    , "  if (typeof a === 'boolean' || typeof b === 'boolean') { return false; }"
    , "  if (typeof a !== 'object' || typeof b !== 'object') { return false; }"
    , "  if (a === null || b === null) { return false; }"
    , "  if (a.t !== b.t) { return false; }"
    , "  if (a.t === 1) { return $bytesEq(a.b, b.b); }"
    , "  if (a.t === 2) { return a.e[0] === b.e[0]; }"
    , "  if (a.t === 5) { return true; }"
    , "  if (a.t === 4 || a.t === 10) {"
    , "    if (a.e.length !== b.e.length) { return false; }"
    , "    for (var i = 0; i < a.e.length; i = i + 1) {"
    , "      if (!$eq(a.e[i], b.e[i])) { return false; }"
    , "    }"
    , "    return true;"
    , "  }"
    , "  return false;"
    , "}"
    , "function $bytesEq(a, b) {"
    , "  if (a.length !== b.length) { return false; }"
    , "  for (var i = 0; i < a.length; i = i + 1) {"
    , "    if (a[i] !== b[i]) { return false; }"
    , "  }"
    , "  return true;"
    , "}"
    , ""
    ]


shimText : List String
shimText =
    [ "// ============ the text path: BYTE-addressed UTF-8 ============"
    , "// Rt.strOf: string -> itself, number -> Rt.numText, symbol -> its name's"
    , "// bytes (Rt.symToStr), boolean -> true/false, nil -> [], else [?].  (The"
    , "// runtime answers [?] for a FLOAT too: strOf has no float arm.)"
    , "function $enc(s) { return new TextEncoder().encode(s); }"
    , "function $numTextBytes(n) {"
    , "  if (n !== n) { return $enc('NaN'); }"
    , "  if (n === Infinity) { return $enc('Infinity'); }"
    , "  if (n === -Infinity) { return $enc('-Infinity'); }"
    , "  return $enc(String(n));"
    , "}"
    , "function $strOf(x) {"
    , "  if ($isTag(x, 1)) { return x.b; }"
    , "  if (typeof x === 'number') { return $numTextBytes(x); }"
    , "  if ($isTag(x, 2)) { return $enc(x.e[0]); }"
    , "  if (typeof x === 'boolean') { return $enc(x ? 'true' : 'false'); }"
    , "  if ($isTag(x, 5)) { return $enc('[]'); }"
    , "  return $enc('[?]');"
    , "}"
    , "function $concatBytes(a, b) {"
    , "  var out = new Uint8Array(a.length + b.length);"
    , "  out.set(a, 0);"
    , "  out.set(b, a.length);"
    , "  return out;"
    , "}"
    , "// Rt.cn = cn2(strOf a, strOf b)."
    , "function $cn(a, b) { return $mkstr($concatBytes($strOf(a), $strOf(b))); }"
    , "// Rt.c-strlen: the BYTE length of a string."
    , "function $clen(s) { return s.b.length; }"
    , "// Rt.substring: (start, len) clamped to the byte range, like the runtime."
    , "function $substring(s, st, ln) {"
    , "  var n = s.b.length;"
    , "  var st0 = st < 0 ? 0 : (st > n ? n : st);"
    , "  var ln0 = ln < 0 ? 0 : ((st0 + ln) > n ? (n - st0) : ln);"
    , "  return $mkstr(s.b.slice(st0, st0 + ln0));"
    , "}"
    , "// Rt.char-code: byte i, or -1 outside the byte range."
    , "function $charCode(s, i) {"
    , "  if (i >= 0 && i < s.b.length) { return s.b[i]; }"
    , "  return -1;"
    , "}"
    , "// Rt.repeat: cnt copies by doubling (repGo)."
    , "function $repeat(cnt, s) {"
    , "  if (!(cnt > 0) || s.b.length === 0) { return $mkstr($enc('')); }"
    , "  var acc = $enc('');"
    , "  var cur = s.b;"
    , "  var n = cnt;"
    , "  while (n > 0) {"
    , "    if (n % 2 === 1) { acc = $concatBytes(acc, cur); }"
    , "    cur = $concatBytes(cur, cur);"
    , "    n = Math.floor(n / 2);"
    , "  }"
    , "  return $mkstr(acc);"
    , "}"
    , "// Rt.join: ONE length walk, ONE buffer, ONE copy per piece (the separator"
    , "// only BETWEEN pieces) — the same O(total) shape as Rt.joinLen/joinFill."
    , "function $join(sep, strs) {"
    , "  var total = 0;"
    , "  var first = true;"
    , "  var l = strs;"
    , "  while ($isTag(l, 4)) {"
    , "    var piece = l.e[0];"
    , "    if (!first) { total = total + sep.b.length; }"
    , "    total = total + $strOf(piece).length;"
    , "    first = false;"
    , "    l = l.e[1];"
    , "  }"
    , "  if (!$isTag(l, 5)) { $die('qbe-rt: join: not a list'); }"
    , "  var out = new Uint8Array(total);"
    , "  var at = 0;"
    , "  first = true;"
    , "  l = strs;"
    , "  while ($isTag(l, 4)) {"
    , "    var p = $strOf(l.e[0]);"
    , "    if (!first) { out.set(sep.b, at); at = at + sep.b.length; }"
    , "    out.set(p, at);"
    , "    at = at + p.length;"
    , "    first = false;"
    , "    l = l.e[1];"
    , "  }"
    , "  return $mkstr(out);"
    , "}"
    , "// Rt.intern: a string -> the SYMBOL of its name (the runtime's table makes"
    , "// one canonical cell; the name text is this representation's identity)."
    , "function $intern(s) {"
    , "  if ($isTag(s, 2)) { return s; }"
    , "  if ($isTag(s, 1)) { return $sym(new TextDecoder().decode(s.b)); }"
    , "  $die('qbe-rt: intern: not a string');"
    , "}"
    , "// Rt.str: a FLOAT -> floatText, a number -> numText, else the named halt."
    , "function $str(x) {"
    , "  if (typeof x === 'number') { return $mkstr($numTextBytes(x)); }"
    , "  $die('qbe-rt: halt (a Mid prim reached its halt arm)');"
    , "}"
    , ""
    ]


shimAggregates : List String
shimAggregates =
    [ "// ============ aggregates (Rt.con / assoc / snd / vectors) ============"
    , "// Rt.assocGo: the first (field . value) pair whose car NAME-equals the key,"
    , "// nil on a miss, the named halt on a non-list."
    , "function $assoc(k, l) {"
    , "  var cur = l;"
    , "  while (true) {"
    , "    if ($isTag(cur, 4)) {"
    , "      var pair = cur.e[0];"
    , "      if ($isTag(pair, 4) && $eq(k, $fst(pair))) { return pair; }"
    , "      cur = $snd(cur);"
    , "    } else if ($isTag(cur, 5)) {"
    , "      return $NIL;"
    , "    } else {"
    , "      $die('qbe-rt: halt (rt_halt: assoc over a non-list)');"
    , "    }"
    , "  }"
    , "}"
    , "// Rt.absvector: the runtime's `allocvec` ZERO-FILLS the body (gc allocArray"
    , "// zero-fills, and core-libs/JsArray.elm:27 depends on it: \"a fresh vector"
    , "// reads as all-zeros\"), and a zeroed val-arm cell's tag is 0 — the number"
    , "// 0.  So the JS twin is `fill(0)`, never a sparse array of `undefined`."
    , "function $absvector(cnt) { return $vec(new Array(cnt).fill(0)); }"
    , "function $vecStore(vec, i, x) { vec.e[i] = x; return vec; }"
    , "function $vecLoad(vec, i) { return vec.e[i]; }"
    , ""
    ]


shimPredicates : List String
shimPredicates =
    [ "// ============ the structural predicates (Rt.number?/string?/cons?/empty?) ============"
    , "function $numberP(a) { return typeof a === 'number'; }"
    , "function $stringP(a) { return $isTag(a, 1); }"
    , "function $consP(a) { return $isTag(a, 4); }"
    , "function $emptyP(a) { return $isTag(a, 5); }"
    , ""
    ]


shimPrinter : List String
shimPrinter =
    [ "// ============ the printer: Rt.printValue / pvV, rule for rule ============"
    , "// The walk appends BYTES into one growable buffer and writes it in one go,"
    , "// then one newline — Rt.printValue's shape (runtime.mid:2274).  A string is"
    , "// quoted with its RAW bytes (pvV's tag-1 arm does not escape), a symbol is"
    , "// its name unquoted, a cons is `[cons CAR . CDR]`, nil is `[]`, a vector is"
    , "// `[vector N]`, a lambda is refused BY NAME (printing an address could not"
    , "// be pinned), and an unknown tag is the runtime's named halt."
    , "function $pvPush(out, bytes) {"
    , "  for (var i = 0; i < bytes.length; i = i + 1) { out.push(bytes[i]); }"
    , "}"
    , "function $pvByte(out, byte) { out.push(byte); }"
    , "function $pvWalk(out, v) {"
    , "  if (typeof v === 'number') { $pvPush(out, $numTextBytes(v)); return; }"
    , "  if (typeof v === 'boolean') { $pvPush(out, $enc(v ? 'true' : 'false')); return; }"
    , "  if (typeof v === 'function') {"
    , "    $die('qbe-rt: printValue: a lambda prints as code/env ADDRESSES, refused by name (no golden can pin an address)');"
    , "  }"
    , "  if (v === null || typeof v !== 'object') { $die('qbe-rt: printValue: unknown value tag'); }"
    , "  if (v.t === 1) { $pvByte(out, 34); $pvPush(out, v.b); $pvByte(out, 34); return; }"
    , "  if (v.t === 2) { $pvPush(out, $enc(v.e[0])); return; }"
    , "  if (v.t === 5) { $pvPush(out, $enc('[]')); return; }"
    , "  if (v.t === 4) {"
    , "    $pvPush(out, $enc('[cons '));"
    , "    $pvWalk(out, v.e[0]);"
    , "    $pvPush(out, $enc(' . '));"
    , "    $pvWalk(out, v.e[1]);"
    , "    $pvPush(out, $enc(']'));"
    , "    return;"
    , "  }"
    , "  if (v.t === 10) {"
    , "    $pvPush(out, $enc('[vector '));"
    , "    $pvPush(out, $numTextBytes(v.e.length));"
    , "    $pvPush(out, $enc(']'));"
    , "    return;"
    , "  }"
    , "  $die('qbe-rt: printValue: unknown value tag');"
    , "}"
    , "function $printValue(v) {"
    , "  var out = [];"
    , "  $pvWalk(out, v);"
    , "  out.push(10);"
    , "  process.stdout.write(Buffer.from(out));"
    , "}"
    , ""
    ]


-- ============================ THE WASM HOST (W2) ============================
-- The generated JS half of the boundary: it decodes the embedded module,
-- instantiates it SYNCHRONOUSLY (the driver calls the entry at the top level,
-- so the async `instantiate` W1's probe host used would be too late), provides
-- the import seats, and marshals every value through the module's own
-- box/unbox exports.  `$bnd` is the ONE call the emitted tree makes.


wasmHost : WasmBridge -> List String
wasmHost bridge =
    [ "// ==================== THE WASM HALF (plan §2 D3, W2) ===================="
    , "// The compiler emitted the WebAssembly module below (Mid.Wasm.Emit): the mid"
    , "// defuns this program reached across the JS<->wasm boundary, exported by key,"
    , "// plus the box/unbox helpers and the bump heap those calls marshal through."
    , "//"
    , "// THE ROOTING RULE (§2 D3, plan §8 Q4): box-call-unbox WITHIN ONE boundary"
    , "// call.  $bnd boxes every argument, calls the export, unboxes the result and"
    , "// resets the arena, so no boxed value is ever live across two calls and no GC"
    , "// is needed on this side (the Mid GC is W4's)."
    , "var $wasmB64 = " ++ jsString bridge.b64 ++ ";"
    , "// THE FEATURE-DETECT (W5, plan §2 D8): decided ONCE, here, before anything is"
    , "// decoded.  WebAssembly present -> the module below, byte-for-byte as W4 ran"
    , "// it.  Absent -> the wasm2js FALLBACK SIDECAR beside this artifact"
    , "// (tools/wasm/wasm-fallback.sh: <artifact>.fallback.js, same export names)."
    , "// Neither -> ONE named line on stderr and exit 1: a half-served program is"
    , "// never run silently."
    , "//"
    , "// OSIER_NO_WASM carries the PARENT's verdict into the driver's re-exec: the"
    , "// child is a fresh node process and cannot see a caller's globalThis.WebAssembly"
    , "// override, so without this the fallback path would be unobservable (the child"
    , "// would quietly take the wasm path and prove nothing)."
    , "var $hasWasm = (typeof WebAssembly === \"object\" && WebAssembly !== null && typeof WebAssembly.instantiate === \"function\") ? 1 : 0;"
    , "if (process.env.OSIER_NO_WASM === \"1\") { $hasWasm = 0; }"
    , "var $wasmBytes = null;"
    , "if ($hasWasm === 1) {"
    , "  $wasmBytes = Uint8Array.from(atob($wasmB64), function ($c) { return $c.charCodeAt(0); });"
    , "  if (!WebAssembly.validate($wasmBytes)) {"
    , "    process.stderr.write(\"wasm: the compiler-emitted module does not validate\" + String.fromCharCode(10));"
    , "    process.exit(1);"
    , "  }"
    , "}"
    , "// THE SIDECAR'S CONTRACT (tools/wasm/wasm-fallback.sh states it in full): the"
    , "// module's export names, `memory` with a real ArrayBuffer `.buffer`, and"
    , "// EITHER a factory `function (imports) { return exports }` (the wasm2js"
    , "// `asmFunc(asmLibrary)` shape) or the exports object itself."
    , "function $wasmNoFallbackDiagnostic($side) {"
    , "  return \"wasm: this engine has no WebAssembly and no wasm2js fallback sidecar (\" + $side + \"): generate it with tools/wasm/wasm-fallback.sh on this artifact (binaryen's wasm2js; the Containerfile installs it) - refusing to run a half-served program\";"
    , "}"
    , "function $wasmFallback() {"
    , "  var $p = require('path');"
    , "  var $side = $p.join($p.dirname(__filename), $p.basename(__filename, '.js') + '.fallback.js');"
    , "  var $m = null;"
    , "  try { $m = require($side); } catch ($e) { $m = null; }"
    , "  if ($m !== null && $m !== undefined) {"
    , "    if ($m.default !== undefined) { $m = $m.default; }"
    , "    if (typeof $m === 'function') {"
    , "      try { $m = $m({ env: $wasmEnv }); } catch ($e2) { $m = null; }"
    , "    }"
    , "  }"
    , "  if ($m === null || $m === undefined || typeof $m.__boot !== 'function' || $m.memory === undefined) {"
    , "    process.stderr.write($wasmNoFallbackDiagnostic($side) + String.fromCharCode(10));"
    , "    process.exit(1);"
    , "  }"
    , "  return $m;"
    , "}"
    , "// THE IMPORT SEATS (§2 D3(ii)): the rawcall seats are wasm IMPORTS this host"
    , "// provides over node.  Only the seats whose behaviour is unambiguous are here;"
    , "// a module that calls a seat this table lacks fails to INSTANTIATE and the"
    , "// catch below names it, so a missing seat is a loud link error, never a stub."
    , "// THE ENTRY CALLBACK (plan §2 D4): the wasm boot calls this to obtain the"
    , "// osier entry's value, boxed into the wasm heap.  The JS function it calls is"
    , "// the SPLIT's other half — the front-end defuns — so the osier program is"
    , "// still JS; what is wasm is the runtime (Rt.printValue and friends)."
    , "function $wasmEntry() { return $boxVal(" ++ jsName bridge.entry ++ "()); }"
    , "var $wasmEnv = {"
    , "  __osier_entry: function () { return $wasmEntry(); },"
    , "  osier_stack_overflow: function () {"
    , "    process.stderr.write(" ++ jsString wasmStackDiagnostic ++ " + String.fromCharCode(10));"
    , "    process.exit(1); return 0n;"
    , "  },"
    , "  getpid: function () { return BigInt(process.pid); },"
    , "  write: function ($fd, $ptr, $len) {"
    , "    var $b = $wasmRead($ptr, $len);"
    , "    require('fs').writeSync(Number($fd), Buffer.from($b));"
    , "    return BigInt($b.length);"
    , "  },"
    , "  exit: function ($code) { process.exit(Number($code)); return 0n; },"
    , "  rt_halt: function () { process.exit(1); return 0n; },"
    , "  // THE LIBC SEATS the reached runtime calls.  `malloc`/`free` come out of the"
    , "  // SAME linear memory the mid heap uses (`__alloc`, a bump pointer), so a"
    , "  // buffer malloc'd here is byte-addressable by mid code and reachable by"
    , "  // `env.write`; free is a no-op because nothing in the print path's lifetime"
    , "  // returns memory (the arena is reset at boot, not during a print)."
    , "  malloc: function ($n) { return $wasmEx.__alloc(BigInt.asIntN(64, $n)); },"
    , "  free: function ($p) { return 0n; },"
    , "  // `strtod`/`strfromd` are LIBC, not runtime behaviour: the runtime's own"
    , "  // Rt.fShortest searches p upward, rendering with strfromd and reading back"
    , "  // with strtod until the round trip closes.  Both are hosted over the same"
    , "  // linear memory, and the rendering is glibc's shape (`d.dddde±XX`)."
    , "  strtod: function ($p, $end) {"
    , "    var sv = $wasmMem();"
    , "    var s0 = \"\";"
    , "    var i0 = Number($p);"
    , "    while (true) { var c = sv.getUint8(i0); if (c === 0) { break; } s0 += String.fromCharCode(c); i0 = i0 + 1; }"
    , "    var d = Number(s0);"
    , "    if (s0.indexOf('n') >= 0 || s0.indexOf('N') >= 0) { d = NaN; }"
    , "    return $wasmF64Bits(d);"
    , "  },"
    , "  strfromd: function ($dst, $size, $fmt, $bits) {"
    , "    var fv = $wasmMem();"
    , "    var fp = Number($fmt);"
    , "    var prec = 0;"
    , "    var seenDot = false;"
    , "    var fi = fp + 1;"
    , "    while (true) {"
    , "      var fc = fv.getUint8(fi);"
    , "      if (fc === 0) { break; }"
    , "      if (seenDot && fc >= 48 && fc <= 57) { prec = prec * 10 + (fc - 48); }"
    , "      if (fc === 46) { seenDot = true; }"
    , "      fi = fi + 1;"
    , "    }"
    , "    var x = $wasmBitsF64($bits);"
    , "    var text;"
    , "    var negZero = (x === 0 && 1 / x < 0);"
    , "    if (x !== x) { text = \"nan\"; }"
    , "    else if (x === Infinity) { text = \"inf\"; }"
    , "    else if (x === -Infinity) { text = \"-inf\"; }"
    , "    else {"
    , "      var neg = (x < 0 || negZero) ? '-' : '';"
    , "      var mant = Math.abs(x).toExponential(prec);"
    , "      var eAt = mant.indexOf('e');"
    , "      var m = mant.slice(0, eAt);"
    , "      var ex = mant.slice(eAt + 1);"
    , "      var esign = ex.charAt(0) === '-' ? '-' : '+';"
    , "      var edig = ex.charAt(0) === '-' || ex.charAt(0) === '+' ? ex.slice(1) : ex;"
    , "      if (edig.length < 2) { edig = '0' + edig; }"
    , "      text = neg + m + 'e' + esign + edig;"
    , "    }"
    , "    var cap = Number($size) - 1;"
    , "    if (text.length < cap) { cap = text.length; }"
    , "    var dv = $wasmMem();"
    , "    var dp = Number($dst);"
    , "    for (var j = 0; j < cap; j = j + 1) { dv.setUint8(dp + j, text.charCodeAt(j)); }"
    , "    dv.setUint8(dp + cap, 0);"
    , "    return BigInt(cap);"
    , "  }"
    , "};"
    , "var $wasmEx;"
    , "if ($hasWasm === 1) {"
    , "  try {"
    , "    $wasmEx = new WebAssembly.Instance(new WebAssembly.Module($wasmBytes), { env: $wasmEnv }).exports;"
    , "  } catch ($e) {"
    , "    process.stderr.write(\"wasm: instantiate failed (a missing or mistyped import seat is named here): \" + String($e) + String.fromCharCode(10));"
    , "    process.exit(1);"
    , "  }"
    , "} else {"
    , "  // THE NO-WASM PATH (W5): the sidecar, or ONE named line and exit 1."
    , "  $wasmEx = $wasmFallback();"
    , "}"
    , "[" ++ String.join "," (List.map jsString bridge.exports) ++ "].forEach(function ($k) {"
    , "  if (typeof $wasmEx[$k] !== \"function\") {"
    , "    process.stderr.write(\"wasm: the emitted module does not export \" + $k + String.fromCharCode(10));"
    , "    process.exit(1);"
    , "  }"
    , "});"
    , "// MEMORY ACCESS: the arena GROWS, so the view is rebuilt when the buffer moves."
    , "var $wasmBuf = null;"
    , "var $wasmView = null;"
    , "function $wasmMem() {"
    , "  var b = $wasmEx.memory.buffer;"
    , "  if (b !== $wasmBuf) { $wasmBuf = b; $wasmView = new DataView(b); }"
    , "  return $wasmView;"
    , "}"
    , "function $wasmRead(ptr, len) {"
    , "  var v = $wasmMem();"
    , "  var n = Number(len);"
    , "  var out = new Uint8Array(n);"
    , "  for (var i = 0; i < n; i = i + 1) { out[i] = v.getUint8(Number(ptr) + i); }"
    , "  return out;"
    , "}"
    , "function $wasmStage(bytes) {"
    , "  var n = bytes.length === 0 ? 1 : bytes.length;"
    , "  var p = $wasmEx.__alloc(BigInt(n));"
    , "  var v = $wasmMem();"
    , "  for (var i = 0; i < bytes.length; i = i + 1) { v.setUint8(Number(p) + i, bytes[i]); }"
    , "  return p;"
    , "}"
    , "function $wasmF64Bits(x) {"
    , "  var d = new DataView(new ArrayBuffer(8));"
    , "  d.setFloat64(0, x, true);"
    , "  return d.getBigInt64(0, true);"
    , "}"
    , "function $wasmBitsF64(bits) {"
    , "  var d = new DataView(new ArrayBuffer(8));"
    , "  d.setBigInt64(0, BigInt.asIntN(64, bits), true);"
    , "  return d.getFloat64(0, true);"
    , "}"
    , "// BOXING: a JS-native osier value -> a :val cell in the wasm heap, through the"
    , "// module's OWN __box_* exports (the wasm side owns the heap)."
    , "// Int and Float are ONE JS type (the recorded F1 gap), so an INTEGRAL number"
    , "// boxes as an Int.  The served predicates answer the same for both (number?"
    , "// tests tags 0 AND 12), and a float keeps its tag at the boundary when it is"
    , "// non-integral or when it is a vector element (see the fixtures)."
    , "function $boxVal(v) {"
    , "  if (v === true) { return $wasmEx.__box_bool(1n); }"
    , "  if (v === false) { return $wasmEx.__box_bool(0n); }"
    , "  if (typeof v === \"number\") {"
    , "    if (Number.isInteger(v) && Math.abs(v) <= 9007199254740992) { return $wasmEx.__box_int(BigInt(v)); }"
    , "    return $wasmEx.__box_float($wasmF64Bits(v));"
    , "  }"
    , "  if (typeof v === \"string\") { var sb = $enc(v); return $wasmEx.__box_string($wasmStage(sb), BigInt(sb.length)); }"
    , "  if (typeof v === \"function\") {"
    , "    // A closure crosses as the runtime's LAMBDA cell (tag 6, no code"
    , "    // pointer).  It is inert in wasm — this emitter cannot call a value — and"
    , "    // the printer names it with the runtime's own message, exactly as the"
    , "    // native arm's `Rt.pvV` does for a lambda result."
    , "    return $wasmEx.__box_lambda();"
    , "  }"
    , "  if (v === null || typeof v !== \"object\") { $die(\"js: wasm boundary: cannot box a \" + typeof v); }"
    , "  if (v.t === 1) { return $wasmEx.__box_string($wasmStage(v.b), BigInt(v.b.length)); }"
    , "  if (v.t === 2) { var nb = $enc(v.e[0]); return $wasmEx.__box_symbol($wasmStage(nb), BigInt(nb.length)); }"
    , "  if (v.t === 4) { return $wasmEx.__box_cons($boxVal(v.e[0]), $boxVal(v.e[1])); }"
    , "  if (v.t === 5) { return $wasmEx.__box_nil(); }"
    , "  if (v.t === 10) {"
    , "    var n = v.e.length;"
    , "    var ps = [];"
    , "    for (var i = 0; i < n; i = i + 1) { ps.push($boxVal(v.e[i])); }"
    , "    var arr = $wasmEx.__alloc(BigInt(8 * (n === 0 ? 1 : n)));"
    , "    var mv = $wasmMem();"
    , "    for (var j = 0; j < n; j = j + 1) { mv.setBigInt64(Number(arr) + 8 * j, ps[j], true); }"
    , "    return $wasmEx.__box_vector(BigInt(n), arr);"
    , "  }"
    , "  $die(\"js: wasm boundary: cannot box value tag \" + v.t);"
    , "}"
    , "// UNBOXING: a :val cell -> the JS-native osier value, dispatched on its TAG."
    , "function $unboxVal(p) {"
    , "  var tag = Number($wasmEx.__unbox_tag(p));"
    , "  if (tag === 0) { return Number($wasmEx.__unbox_int(p)); }"
    , "  if (tag === 12) { return $wasmBitsF64($wasmEx.__unbox_float(p)); }"
    , "  if (tag === 3) { return Number($wasmEx.__unbox_bool(p)) !== 0; }"
    , "  if (tag === 1) { return { t: 1, b: $wasmRead($wasmEx.__unbox_data(p), $wasmEx.__unbox_len(p)) }; }"
    , "  if (tag === 2) { return { t: 2, e: [new TextDecoder().decode($wasmRead($wasmEx.__unbox_data(p), $wasmEx.__unbox_len(p)))] }; }"
    , "  if (tag === 4) { return { t: 4, e: [$unboxVal($wasmEx.__vec_get(p, 0n)), $unboxVal($wasmEx.__vec_get(p, 1n))] }; }"
    , "  if (tag === 5) { return $NIL; }"
    , "  if (tag === 10) {"
    , "    var n = Number($wasmEx.__unbox_len(p));"
    , "    var out = [];"
    , "    for (var i = 0; i < n; i = i + 1) { out.push($unboxVal($wasmEx.__vec_get(p, BigInt(i)))); }"
    , "    return { t: 10, e: out };"
    , "  }"
    , "  if (tag === 6) { $die(\"js: wasm boundary: a closure cannot cross back from wasm (it has no JS function behind it)\"); }"
    , "  $die(\"js: wasm boundary: cannot unbox value tag \" + tag);"
    , "}"
    , "// THE BOUNDARY CALL: box every argument, call the export, unbox, reset."
    , "function $bnd(key, args) {"
    , "  var f = $wasmEx[key];"
    , "  if (typeof f !== \"function\") {"
    , "    $die(\"js: wasm boundary: the emitted module does not export \" + key);"
    , "  }"
    , "  var ps = [];"
    , "  for (var i = 0; i < args.length; i = i + 1) { ps.push($boxVal(args[i])); }"
    , "  var out = $unboxVal(f.apply(null, ps));"
    , "  $wasmEx.__reset();"
    , "  return out;"
    , "}"
    , ""
    ]
