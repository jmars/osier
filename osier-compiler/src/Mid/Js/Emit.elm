module Mid.Js.Emit exposing (FloatFacts, FloatShape(..), WasmBridge, closureModelText, emitLit, emitProgram, emitProgramWasm, valueModelText)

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
--   * a FLOAT's integral rendering at the BOUNDARY: the runtime prints `2.0`,
--     and this backend prints `2` for a float whose static type the checker's
--     facts do not reach (see `FloatFacts` — an `LFloat` literal, a Float-typed
--     parameter and a Float-valued entry DO cross as tagFloat now, which is
--     todo #4a; a `let`-bound or computed one is the parked F1 class);
--   * `Loop`/`Break`/`Continue` and every `Unsafe` (raw) node — they belong to
--     the DSL/runtime lane, whose value model is the raw memory layout this
--     backend does not implement (the mid half of it is wasm's — see THE
--     RUNTIME IS WASM'S below);
--   * a destructuring `Let`'s failure path beyond the loud throw,
--     a prim `Mid.Rt.impls` does not name, a prim with neither a wasm seat nor a
--     JS seat (the "declared but not ported" rows of `primTable`), and a
--     non-0-arity entry.  (`StreamRef` LEFT this list when its seat was ported:
--     it is the native lowering, `value (symbol name)`, and a stream needs no
--     effect loop — see the arm below and `docs/js-backend.md` frontier (c).)
--
-- ======================== WHAT THE WASM MODULE OWNS NOW (W6) ========================
-- The owner's rule is "no JS copies of the runtime".  TWO of U2's transcriptions
-- are GONE, and the rest are BLOCKED at the wasm emitter (measured, below):
--
--   * THE PRINTER.  U2's `$printValue` (and `$pvWalk`/`$pvPush`/`$pvByte`) was a
--     rule-for-rule transcription of `Rt.printValue`/`pvV`/`numText`/
--     `floatText`.  W4 made it DEAD — the driver is `$wasmEx.__boot()`, which
--     calls the entry through the `__osier_entry` import and prints with the
--     RUNTIME's own `Rt.printValue` lowered from runtime.mid, whose `write` is
--     the host's `env.write` seat — and W6 deleted it.  No printing rule is
--     written in JavaScript any more.
--   * EQUALITY.  U2's `$eq`/`$bytesEq` (a transcription of `Rt.=`/`deepEq`) is
--     deleted and `=` is a SERVED seat: a `Case`'s `MTagEq`/`MLitEq` test and
--     `!=` are `$bnd("Rt.=", ..)` boundary calls, and `Mid.WasmModule`'s walk
--     seeds that seat for exactly that reason (`matchSeats`).
--
-- WHAT IS STILL HERE (W6b's census).  The owner's rule — "no JS copies of the
-- runtime" — now holds for the whole prim surface: W6b DELETED the JS
-- transcription behind every primTable row whose prim `Mid.WasmModule`'s
-- `servedPrims` serves (73 of the 74 in `Mid.Rt.impls`; `exec-plan` is refused
-- by name there, with its 23 imports listed).  What this file still emits is the
-- VALUE MODEL and the boundary mechanics, and neither is a runtime rule:
--
--   * the tagged-object constructors, accessors and encoder (`$NIL`/`$mkstr`/
--     `$sym`/`$con`/`$isTag`/`$fst`/`$snd`/`$idx`/`$enc`) — a JS half builds
--     its own literals and destructures its own binders with these, and the
--     RULES that read and write those values are the wasm module's;
--   * the closure idiom (`$app`/`$part`) — arity-tagged dispatch over the JS
--     half's own function values (`Mid.Ir` is already closure-converted, so
--     this is a dispatch helper, not a runtime defun's twin);
--   * `$die` (the runtime's named-error channel) and the boundary host
--     (`$bnd`, `$boxVal`/`$unboxVal`, `$fnTab`, `$wasmEnv`, the driver).
--
-- W6b'S DELETION, counted: 37 primTable rows over 41 emitted helpers.  The 35
-- seat functions behind those rows (`$cons` serves `cons` and `@p`; `$snd`'s
-- FUNCTION stays — see below) plus the 6 helpers only they reached (`$toI32`
-- for the bitwise family, `$strOf`/`$numTextBytes`/`$concatBytes` for `cn`,
-- `$keyEq` for `assoc`, `$vec` for `absvector`).  `$fst`/`$snd` keep their
-- functions: the `snd` PRIM row is deleted, but both names are the value
-- model's payload accessors, which `Step` reads emit on every binder — the
-- transcribed seat merely shared their name.
--
-- THE ONE CALLER THAT WAS NOT A PrimApp: a record FIELD PATTERN (`ValuePath`'s
-- `VField`) emitted `snd (assoc (sym field) rec)` as TEXT.  W6 left it on this
-- side because a record field can hold a CLOSURE (the effect host's `{init,
-- update, subscriptions}` is exactly that) and a closure could not cross BACK
-- from wasm — serving `assoc` then turned 7 sweep rows into `a closure cannot
-- cross back from wasm`.  W7d's closure handle (`__box_lambda`/`__unbox_lambda`
-- + `$fnTab`) removed that bound, so W6b routes it through the same `$bnd` pair
-- `buildRecordGet` emits for a `RecordGet`, and `Mid.WasmModule`'s walk seeds
-- the two seats from the alt/let BINDS (`valuePathSeats`) — the module is
-- emitted from the tree, and a `VField` lives in a bind, not in an `Exp`.
--
-- U2's note on `Rt.main` is kept because it is still the reason the boot is
-- wasm's: it is a word-ABI driver whose first acts are `rawsym("qbe_meta")` and
-- `aggcall rawsym("rt_callN")(...)`, backend artifacts `Mid.Qbe.Lower` GENERATES
-- (Lower.elm:19359, :1040/:3754), and whose reach manipulates the 40-byte `:val`
-- layout over a byte-addressed raw heap.  On the wasm side both are the module's
-- own data segment and dispatch (W4).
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
--   * a nested `App` spine is FLATTENED FIRST (`spine`, `Lower.spine`'s rule),
--     so a `Frontend.Lift`-lifted helper's self-call — the curried
--     `$app($app(go, [captures]), [own params])` the lift produces — is the
--     saturated self-call it always was natively; saturation is then judged on
--     the FLATTENED arg list, and the captures need no special case because
--     they are the lifted defun's ordinary leading parameters;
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
import Mid.RtLayout as RtLayout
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

W6: a row is `(arity, Rt key)` — the arity from `Mid.Rt.impls` — and a prim NOT
in this table falls back to its JS seat (`emitPrimShim`).  The table is the set
the wasm emitter can PROVE; `Mid.WasmModule.servedSeats` carries the measurement
of what is still missing and why.
-}
type alias WasmBridge =
    { b64 : String
    , exports : List String
    , seats : Dict String ( Int, String )
    , entry : String
    }


{-| THE BOUNDARY'S FLOAT FACTS (todo #4a): which values are a `Float` by the
CHECKER's word, so the boxing at the boundary can hand wasm a tag-12 cell
instead of guessing from the JS number.

THE GAP THIS CLOSES: Int and Float are ONE JS type, so `$boxVal` used to split
on `Number.isInteger` (the recorded F1 rule) and boxed an INTEGRAL float as an
Int — `2.0` crossed as tagNumber and the runtime's own printer answered "2"
where native answers "2.0".  The tag is not recoverable at run time; it is
recoverable at COMPILE time, from the same checker facts the QBE lane's
typed-literal rule (Gap-E E2) reads: an `LFloat` node is Float BY EMIT, and a
defun's parameters are typed by its checker SCHEME (`WasmModule.floatFacts`
builds `params` from the scheme's argument types, position by position).  The
flag rides `$bnd`'s third argument (`emitBndArgs`), so the boxing itself stays
inside `$bnd` — see that helper for why it cannot move to the call site.

  - `entry` — the entry defun's checker RESULT type is `Float`, so
    `$wasmEntry` boxes its value as tagFloat; since R1 it is the result's SHAPE
    (`FloatShape`), so a `main` whose result is a `List Float` carries the
    element tag down the whole list.  This is what fixes a `main` that
    COMPUTES a float (`main = 1.5 + 2.5`), where no literal survives.
  - `params` — defun key -> one SHAPE per parameter, read off the checker's
    type for that position.  A defun whose shape list does not match its
    parameter count contributes NOTHING (deny, never guess).

RESIDUAL GAP, stated rather than silent: a Float-typed SCALAR whose static type
this oracle cannot see — a `let`-bound float, a `case` alt, the result of a
float-returning `App` — still boxes by the `Number.isInteger` rule, so an
integral one still prints without the `.0`.  Those shapes are the parked F1
class (`Mid.WasmModule`'s note names them); no row measured here depends on
one, and the alternative — inferring types in the emitter — is the second
type checker this file refuses to be.  A CONTAINER's elements are no longer in
that class when the container's type is known (R1, `FloatShape`).
-}
type alias FloatFacts =
    { entry : FloatShape
    , params : Dict String (List FloatShape)
    }


{-| THE BOXING SHAPE OF A VALUE: what `$boxVal` needs to know to put the right
tag on a value AND on everything the value CONTAINS (todo R1 — w324's residual,
MEASURED: `main = [ 2.0, 1.5 ]` boxed its head as an Int because `$boxVal`'s
cons recursion had no flags, so an integral float inside any container lost its
`.0`).

  - `FScalar True` — this value is a `Float`; `FScalar False` — it is not one
    (and is boxed by the `Number.isInteger` rule, exactly as before).
  - `FCons head tail` — this value is a cons CHAIN (a list or a tuple — the two
    containers the js half builds out of `cons`), so its `t: 4` cell's two
    words are boxed with `head` and `tail`.
  - `FSelf` — "the same shape as the container that contains me".  A list is
    SELF-SIMILAR (`List Float` = a cons whose tail is a `List Float`), so a
    shape tree without this marker could only describe a list to a fixed depth
    — and a 10-element `[Float]` would then lose the tag on element 11.

The shapes are READ OFF THE CHECKER's type (`Mid.WasmModule.shapeOf`), never
inferred here; a type this file cannot describe (`TRecord` — see below, a type
variable, a function) is `FScalar False`, i.e. the F1 rule, which is what every
value got before this unit.

STILL OPEN, named: a RECORD's fields.  The js half builds a record as the
pre-(E) assoc chain (`buildRecord`), while the native lane is positional, so a
record value already diverges from native on its REPRESENTATION (`{ x = 3 }`
prints `[cons [cons x . 3] . []]` here and `[record 3]` natively, MEASURED) —
a shape for its fields would fix the `.0` on a value that is not otherwise
byte-identical, and it would have to GUESS the field order (the checker's row
is a `Dict`; the emitted chain is source order), so it is not attempted.
-}
type FloatShape
    = FScalar Bool
    | FCons FloatShape FloatShape
    | FSelf


{-| What every emitter here threads: the defun arities AND the boundary this
program is emitted against.  One record rather than a second parameter on
twenty functions.

W6: the bridge is NOT optional.  Every artifact this backend emits now carries
the wasm module (W4 made it the boot), so a program with no boundary has no
runtime at all — which is a named refusal (`emitProgram`), not a second lane.

`binderShapes` is the CURRENT defun's typed binders (`emitDefun` sets it from
`floats.params`) — a `Dict Int FloatShape`, not a set, because a binder id is
unique only within its defun and the SHAPE of a parameter (not just its
Float-ness) is what a nested box needs.  `wrappers` maps a WRAPPER defun key to
what kind of wrapper it is (`WrapperKind`), so a saturated call to one can be
emitted as the prim's own boundary call — and so `shapeOfExp` can see through
an identity.
-}
type alias Ctx =
    { defuns : Dict String Int
    , bridge : WasmBridge
    , floats : FloatFacts
    , binderShapes : Dict Int FloatShape
    , wrappers : Dict String WrapperKind
    , -- VAL-REMOVAL V2/J2: the VALUE LAYOUT this artifact models.  At
      -- `RtLayout.valLayout` (the 40-byte cell) nothing moves; at
      -- `RtLayout.word32Layout` the JS-side literal encoder reads the word's
      -- numbers instead of the cell's tags (see `shimValues`/`shimWord32`).
      layout : RtLayout.ValLayout
    , -- GC U3: THE CURRENT JS FUNCTION'S FRAME, as a binder id -> SLOT map.
      -- `emitDefun`/`emitLam` build it from `functionBinders` (that function's
      -- own binders, stopping at a nested `Lam`, which is a JS function and a
      -- frame of its own), and every site that BINDS one of those ids mirrors
      -- the value into its slot (`$fs`).  An id that is not here is not this
      -- frame's business: a captured binder of an enclosing function lives in
      -- THAT function's frame, which is still on the chain while it runs.
      slotOf : Dict Int Int
    , -- GC U4 RESIDUE (w741): THE TRANSIENT ARGUMENT SPILL, and why it is not
      -- the mirror.  A call site is an ARRAY LITERAL: `$bnd(k, [a0, a1])` builds
      -- the array by evaluating a0 and then a1, and a0's value lives in a JS
      -- ARRAY ELEMENT the marker cannot see while a1 runs — so a collect inside
      -- a1 frees the cell a0 names (MEASURED: `wasm2string`'s `"héllo"` literal
      -- cell, freed with `b1 = 6`, is exactly such an element).  Each argument
      -- is therefore mirrored into a slot of THIS function's frame at the moment
      -- it is produced, indexed by how many argument words the evaluation path
      -- already holds (`spillTop`) so a nested call's spill cannot overwrite its
      -- caller's.  `spillAt` is the first slot of that area (the frame's binder
      -- slots come first) and the frame reserves `spillSlots` of them.
      spillAt : Int
    , spillTop : Int
    , spillSlots : Int
    , -- CLOSURE-FOLD F2-PROPER: THE CAPTURED IDS OF THE `Lam` BEING EMITTED, as
      -- a binder id -> index into that Lam's capture list.  A Lam's code
      -- function is ENV-FREE — it holds no V8 environment, so a captured id has
      -- no JS binding to name — and every read of one is `$capGet($self, k)`,
      -- the capture taken out of the closure's own CELL at apply time ($self is
      -- the cell word `$app` hands the callee).  Empty in a defun: a defun's
      -- free names are module-level, not captures.
      capOf : Dict Int Int
    }


{-| What a wrapper defun is (see `wrapperKind`):

  - `DirectPrim prim` — the body IS the prim applied to the parameters in
    order (`str.curried`), so a saturated call to it is the prim's own
    boundary call.
  - `OneHopPrim prim` — the body is a saturated call to a `DirectPrim` wrapper
    with its own parameters in order (`Str.fromFloat`, whose body is
    `strPrim f`).  Also the prim applied to the arguments, one hop removed —
    inlined ONLY when every argument's shape is decidable (`wrapperCall`), so
    that the argument's own tag wins over the parameter's declared one: that is
    todo R2 (MEASURED: `Str.fromFloat (Basics.toFloat 4)` printed `4.0` where
    native prints `4`, because `toFloat`'s trusted body keeps the INT word
    while `fromFloat`'s parameter is declared `Float`).
  - `Identity` — the body is the parameter itself (`Prelude.basicsToFloat`),
    so the value returned IS the argument's value: its tag is the ARGUMENT's,
    which is what `shapeOfExp` reads through.
-}
type WrapperKind
    = DirectPrim String
    | OneHopPrim String
    | Identity


{-| THE JS-ONLY LANE IS GONE (W6).  U2 emitted a program with no wasm module and
printed it with a JS transcription of `Rt.printValue`; W4 moved the boot inside
the module and W6 deleted the transcription, so there is nothing left for this
backend to emit without one.  Kept as the entry point `Mid.JsModule` (the
retired JS-only driver, not in `Main.elm`'s import graph) calls, so that lane
fails BY NAME at compile time instead of being a latent reference to a deleted
function.
-}
emitProgram : List Defun -> String -> Result String String
emitProgram _ _ =
    Err
        ("js: this backend has no runtime of its own any more — the printer and every prim seat are the WASM module's "
            ++ "(W6 deleted U2's JS transcription), so a program is emitted through Mid.WasmModule's split, never without a bridge"
        )


{-| Emit ONE JavaScript program against its wasm module: the defuns `reach`
selected (in reachability order — determinism is the plan's risk (iv): nothing
here reads a `Dict`'s iteration order), the host block that instantiates the
module, then the driver line that boots it.  A served prim lowers to a boundary
call (`$bnd`).

The result is `Err` on the FIRST construct this slice cannot lower, and no text
is produced — a partial module would be the silent miscompile this package
refuses.
-}
emitProgramWasm : RtLayout.ValLayout -> WasmBridge -> FloatFacts -> List Defun -> String -> Result String String
emitProgramWasm layout bridge floats defuns entryKey =
    let
        arities =
            Dict.fromList (List.map (\d -> ( d.key, defunArity d )) defuns)

        ctx =
            { defuns = arities
            , bridge = bridge
            , floats = floats
            , binderShapes = Dict.empty
            , wrappers = wrapperTable bridge defuns
            , layout = layout
            , slotOf = Dict.empty
            , spillAt = 0
            , spillTop = 0
            , spillSlots = 0
            , capOf = Dict.empty
            }
    in
    case sequence (List.map (emitDefun ctx) defuns) of
        Err msg ->
            Err msg

        Ok bodies ->
            Result.map
                (\driver ->
                    stampLamSites
                        (ByteString.join "\n"
                            (List.concat [ header defuns entryKey, shim layout, wasmHost layout bridge floats.entry, bodies, [ driver, "" ] ])
                        )
                )
                (entryDriver ctx entryKey)


{-| The wrapper table: every defun that is a prim applied to its parameters, in
two passes so a ONE-HOP wrapper (`Str.fromFloat`) resolves against the direct
ones (`str.curried`) — one hop only, and a longer chain is simply not resolved
(deny, never guess).  Only a wrapper whose prim this compile's module actually
serves goes in.
-}
wrapperTable : WasmBridge -> List Defun -> Dict String WrapperKind
wrapperTable bridge defuns =
    let
        direct =
            Dict.fromList
                (List.filterMap
                    (\d ->
                        case wrapperKind d of
                            Just (DirectPrim prim) ->
                                if Dict.member prim bridge.seats then
                                    Just ( d.key, DirectPrim prim )

                                else
                                    Nothing

                            _ ->
                                Nothing
                    )
                    defuns
                )

        hop d =
            case wrapperKind d of
                Just (OneHopPrim target) ->
                    case Dict.get target direct of
                        Just (DirectPrim prim) ->
                            Just ( d.key, OneHopPrim prim )

                        _ ->
                            Nothing

                Just Identity ->
                    Just ( d.key, Identity )

                _ ->
                    Nothing
    in
    Dict.union direct (Dict.fromList (List.filterMap hop defuns))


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
        ++ ByteString.fromInt WasmEmit.stackLimit
        ++ "-frame wasm budget pinned by this program - rewrite the recursion as "
        ++ "tail-recursive (a saturated self-tail becomes a loop: node has no wasm "
        ++ "PTC) or raise the pinned bound at the top of this file"


{-| A trap out of the wasm half that is NOT a stack check: named as the engine's
own trap (with the pinned bound offered as the likely cause) rather than guessed
as one.
-}
wasmTrapDiagnostic : String
wasmTrapDiagnostic =
    "wasm: the boot trapped in wasm (" ++ ByteString.fromInt WasmEmit.stackLimit ++ "-frame pinned bound, or a trap this lane does not name): "


{-| A `RangeError` out of the wasm half: node reports an ENGINE stack overflow the
same way it reports the JS one (MEASURED at 96,000 nested wasm frames), so the
message names both budgets rather than claiming the JS one.
-}
engineStackDiagnostic : String
engineStackDiagnostic =
    "js/wasm: stack depth exceeded: the recursion exhausted node's stack (the "
        ++ ByteString.fromInt stackKib
        ++ " KiB JS budget THIS program pins, or the wasm stack, which node reports "
        ++ "with the same RangeError) - rewrite it tail-recursively (a saturated "
        ++ "self-tail becomes a loop) or raise the budget at the top of this file"


{-| W8e: THE EXEC PATH'S REFUSAL.  `fork`/`pipe`/`dup2`/`execvp`/`_exit` are
the host lane's process seats: `Rt.hostLeafExec` forks a child, dup2s the pipe
ends onto its stdio and execs the plan's argv.  A single wasm instance has no
second execution context, so hosting them faithfully is W8f's spawn seam (plan
§2 D(d)), not this unit's.  Each of those seats therefore REFUSES BY NAME when
the effect loop reaches it — which is exactly what `asyncorder`/`fastexec`
(the two EXEC rows) must see: a loud, named refusal, never a silent wrong
answer and never a stub that pretends to have forked.
-}
wasmExecDiagnostic : String
wasmExecDiagnostic =
    "wasm: the effect loop reached a seat this emitter does not host yet (W8f): "
        ++ "the forked child's own steps (dup2/execvp/_exit), the process/seek seats "
        ++ "(dup/kill/lseek) and a fork OUTSIDE the exec leaf (a pipeline, subshell "
        ++ "or redirect plan, which the synchronous prim runner forks with its own "
        ++ "dup2 wiring) need a real fork or a seekable fd, and one wasm instance "
        ++ "has neither; run this program natively (the QBE arm) to see its answer"


{-| The EFFECT-PROGRAM refusal (todo #4b), KEPT BUT NO LONGER REACHED: W8e made
`__boot` drive `Rt.hostRun` on a Program entry, so the seat is dead in every
artifact (see `Mid.Wasm.Emit`'s import list for why it is still declared).  It
stays until W8f, when the exec seam is the last thing that can refuse.
-}
wasmEffectDiagnostic : String
wasmEffectDiagnostic =
    "wasm: the entry returned a Program (an effect program) and this arm does not "
        ++ "run the effect loop yet: Rt.hostRun's closure is not lowered by the wasm "
        ++ "emitter (it needs struct sub-word loads/stores, closure application "
        ++ "through Rt.apply-at's code pointer, and the runtime's GC), so the boot "
        ++ "refuses instead of printing the Program — run this program natively "
        ++ "(the QBE arm) to see its answer"


{-| W8d: THE HEAP IS EXHAUSTED, and the failure is NAMED (plan §2b's loud-
exhaustion requirement, risk #3).  `__alloc`/`__malloc` call this import when
`memory.grow` answers -1, i.e. when the module's pinned maximum
(`Mid.Wasm.Emit.pinnedMaxPages`) is reached.  Nothing is reclaimed on this arm
(`Rt.collect` is a documented no-op), so the ceiling is a RUN budget rather than
a live-set bound, and the message says so: raising the pin is not a fix (a
non-collecting heap's requirement grows with the run), running the program on
the native arm is.
-}
wasmOutOfMemoryDiagnostic : String
wasmOutOfMemoryDiagnostic =
    "wasm: out of memory: the bump heap reached the "
        ++ ByteString.fromInt (WasmEmit.pinnedMaxPages * 64)
        ++ " KiB ceiling this program is compiled with (or one of the fixed "
        ++ "regions inside it: the C heap reaches the frame region's base).  THE "
        ++ "C HEAP HAS A LIFETIME on this arm: a `RawAllocN` block comes from the "
        ++ "defun's own module frame, and a `malloc` block is reclaimed by the "
        ++ "libc seats' exact-size free list when the runtime frees it — so this "
        ++ "line means the run's LIVE set outgrew the region, not that nothing "
        ++ "was ever reclaimed.  The mid heap's own ceiling is `Rt.collect`'s "
        ++ "(a separate, named line); run this program natively (the QBE arm) to "
        ++ "see its answer"


{-| The driver: the WASM module drives the boot.  There is no second driver —
W6 deleted U2's `$printValue` lane (see this module's header).

An entry that takes arguments refuses: argv staging lives in `Rt.main`
(`Rt.parseArgsGo`, `Rt.argvInstall`), which is not emitted as JS, so an arity-N
entry has no argument source here.
-}
entryDriver : Ctx -> String -> Result String String
entryDriver arities entryKey =
    entryDriverBoot arities entryKey


{-| W4's driver: the WASM module drives the boot.
-}
entryDriverBoot : Ctx -> String -> Result String String
entryDriverBoot arities entryKey =
    case Dict.get entryKey arities.defuns of
        Nothing ->
            Err ("js: unknown global referenced: " ++ entryKey)

        Just 0 ->
            Ok
                (ByteString.join "\n"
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
                                ++ ByteString.fromInt stackKib
                                ++ "', __filename].concat(process.argv.slice(2)),"
                          , "    { stdio: 'inherit', env: Object.assign({}, process.env, { OSIER_JS_STACK_DONE: '1', OSIER_NO_WASM: $hasWasm === 1 ? '0' : '1' }) });"
                          , "  process.exit($r.status === null ? 1 : $r.status);"
                          , "}"
                          ]
                        , [ "try {"
                          , "  $wasmEx.__boot();"
                          , "} catch ($e) {"
                          , "  // GC U2: a trapped run still reports what the collector saw last —"
                          , "  // under stress the trap is very often the poison being read."
                          , "  // (GC U4/PART A: the collector's own QBE_MIDGC_STATS lines are the census)"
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
                          -- GC U4/PART A: THE TWO U1/U2 DIAGNOSTICS ARE GONE FROM
                          -- THE EXIT PATH.  `$heapCheck` walked `[gcBase, cursor)`
                          -- as a block sequence, and the region's own tables now
                          -- sit between the base and the first block; `$gcCensus`
                          -- read the U2 stress collector's globals, and that
                          -- second collector is not emitted any more.  The real
                          -- collector's instruments replace both: `QBE_MIDGC_STATS`
                          -- (a line per collect, from inside wasm) and
                          -- `QBE_MIDGC_VERIFY` (the invariant walk).
                          , "// (the GC diagnostics are the collector's own — QBE_MIDGC_STATS/QBE_MIDGC_VERIFY)"
                          ]
                        ]
                    )
                )

        Just n ->
            Err
                ("js: the driver calls only a 0-arity entry; "
                    ++ entryKey
                    ++ " has arity "
                    ++ ByteString.fromInt n
                    ++ " so its arguments have no source in the emitted artifact (argv staging is Rt.main's, which this backend does not emit)"
                )


-- ============================ DEFUNS ============================


-- ==================== GC U3: THE JS-SIDE FRAME ====================
-- THE OTHER HALF OF THE TWO-SIDED ROOT DISCIPLINE.  The wasm collector walks a
-- chain of frames from the globals block's word 1 (`Mid.Wasm.Emit`'s
-- `stressCollectBody`, the native frame-chain head, runtime.mid's
-- `gcMarkRoots` shape: `{live@0, next@8, wm@16}` then `live` slots at +24).
-- THIS emitter is what fills that chain: one block per ACTIVE JS function, and
-- every value the frame holds is MIRRORED into its slot, so the collector —
-- which cannot see a JS local, a JS argument array or a JS stack — can see the
-- word.
--
-- WHY MIRROR ON ASSIGNMENT, NOT SPILL AT `$bnd`.  The plan (U3) says "spill at
-- every `$bnd`", which is O(in-scope binders) per boundary call and needs the
-- emitter to know the in-scope set at every call site (it has no environment:
-- ids are globally unique per defun and `Var id` is just `v<id>`).  Storing
-- the slot AT THE ASSIGNMENT is O(1) per binding, needs no scope threaded
-- through twenty functions, and is strictly stronger: the memory copy is
-- current from the moment a binder exists, so a collect at ANY point — a
-- `$bnd`'s boxing loop, an argument array being built, a callee's own
-- allocation — finds it.  A slot also keeps the value a binder USED to hold
-- (nothing clears a slot), which is exactly the conservative direction the
-- brief allows: it retains garbage and never frees a live word.
--
-- WHICH BINDERS.  `functionBinders` is every id the function's own JS scope
-- declares: its parameters plus every `Let`/`Case`/pattern binder in its body,
-- stopping at a nested `Lam` (a JS function with a frame of its own).  NOT
-- "the register allocator's live set" (the plan's precise option): this is the
-- conservative cut, STATED: an id whose value is already dead keeps its slot
-- warm, so precision (and the live-fraction this costs) is U4's.
--
-- WHAT THIS DOES NOT ROOT (measured, and reported by this unit): a JS closure's
-- captured words once the CREATING frame has returned, and a heap word that
-- lives only in a JS temporary that the emitter never names (a mid-expression
-- value, an argument array under construction — the boundary seats root their
-- own, `$bnd`/`$app`/`$mkvector`, and a nested call's earlier argument is U4's).


{-| Every binder this JS function declares: its parameters, then every binder
the body introduces in ITS OWN scope.  A nested `Lam` stops the walk — it is a
separate `function` and a separate frame.
-}
functionBinders : List Binder -> Exp -> List Int
functionBinders params body =
    List.map .id params ++ expBinders body


expBinders : Exp -> List Int
expBinders exp =
    case exp of
        Lit _ ->
            []

        Var _ ->
            []

        GRef _ ->
            []

        StreamRef _ ->
            []

        Lam _ ->
            []

        NoTail inner ->
            expBinders inner

        App app ->
            expBinders app.fn ++ List.concatMap expBinders app.args

        PrimApp app ->
            List.concatMap expBinders app.args

        Let block ->
            List.concatMap letBinderIds block.binders ++ expBinders block.body

        Case branch ->
            branch.scrutId.id
                :: expBinders branch.scrutinee
                ++ List.concatMap altIds branch.alts

        Con con ->
            List.concatMap expBinders con.args

        Tup es ->
            List.concatMap expBinders es

        RecordLit setters ->
            List.concatMap (\( _, e ) -> expBinders e) setters

        RecordGet rec _ ->
            expBinders rec

        RecordUpdate update ->
            expBinders update.base ++ List.concatMap (\( _, e ) -> expBinders e) update.updates

        ListLit es ->
            List.concatMap expBinders es

        If block ->
            expBinders block.cond ++ expBinders block.thenBranch ++ expBinders block.elseBranch

        ShortAnd block ->
            expBinders block.left ++ expBinders block.right

        ShortOr block ->
            expBinders block.left ++ expBinders block.right

        NotEqual block ->
            expBinders block.left ++ expBinders block.right

        -- The runtime lane's raw nodes are REFUSED by `emitExp` before they can
        -- reach here; a program that carried one has no artifact at all.
        Loop _ ->
            []

        Break ->
            []

        Continue ->
            []

        Unsafe _ ->
            []


letBinderIds : LetBinder -> List Int
letBinderIds binder =
    case binder of
        LetBind b ->
            b.binder.id :: expBinders b.value

        LetDestruct d ->
            (d.scrutId.id :: List.map (\( b, _ ) -> b.id) d.binds) ++ expBinders d.value


altIds : Alt -> List Int
altIds alt =
    List.map (\( b, _ ) -> b.id) alt.binds ++ expBinders alt.body


{-| GC U4 RESIDUE (w741): HOW MANY ARGUMENT WORDS ONE EVALUATION PATH CAN
HOLD AT ONCE.  `spillPressure e` is the deepest overflow of the transient spill
area while `e` is evaluated: a call's earlier arguments are already spilled when
its later ones are, so argument `i` starts at `i` words of pressure, and a
nested call inside it adds its own on top.  A `Lam` stops the walk — it is a JS
function with a frame (and a spill area) of its own.

This is the frame's spill reservation: the slots the emitter writes are
`spillAt + 0 .. spillAt + spillPressure - 1`, so nothing is reserved for a
function that never nests a call.
-}
spillPressure : Exp -> Int
spillPressure exp =
    case exp of
        Lam _ ->
            0

        App app ->
            let
                args =
                    argsPressure app.args
            in
            max (spillPressure app.fn)
                (if fnAllocates app.fn then
                    args + 1

                 else
                    args
                )

        PrimApp app ->
            argsPressure app.args

        Con con ->
            argsPressure con.args

        Tup es ->
            argsPressure es

        ListLit es ->
            argsPressure es

        RecordLit setters ->
            argsPressure (List.map Tuple.second setters)

        RecordGet rec _ ->
            spillPressure rec

        RecordUpdate update ->
            max (spillPressure update.base) (argsPressure (List.map Tuple.second update.updates))

        Let block ->
            List.foldl (\b acc -> max acc (letPressure b)) (spillPressure block.body) block.binders

        Case branch ->
            max (spillPressure branch.scrutinee)
                (List.foldl (\a acc -> max acc (altPressure a)) 0 branch.alts)

        If block ->
            max (spillPressure block.cond)
                (max (spillPressure block.thenBranch) (spillPressure block.elseBranch))

        ShortAnd block ->
            max (spillPressure block.left) (spillPressure block.right)

        ShortOr block ->
            max (spillPressure block.left) (spillPressure block.right)

        NotEqual block ->
            max (spillPressure block.left) (spillPressure block.right)

        NoTail inner ->
            spillPressure inner

        _ ->
            0


{-| The pressure of an argument LIST evaluated left to right: argument `i` is
emitted with `i` words already spilled, and ALL `n` of them are spilled by the
time the call runs — so the list costs `n` slots even when every argument is a
constant (MEASURED as the miss: `$app(tag, ["hello"])` reserved 0 slots while
spilling into slot 0, i.e. past `live`, so the walk never saw it). -}
argsPressure : List Exp -> Int
argsPressure args =
    max (List.length args)
        (List.indexedMap (\i a -> i + spillPressure a) args
            |> List.foldl max 0
        )


{-| Does evaluating this callee ALLOCATE a heap word it then holds in a JS
temporary?  A `Var` is already mirrored into its frame slot when it is bound, a
`GRef` is a module-level JS function (V8-rooted, nothing to mark) and a `Lit` is
an immediate — those three need no slot.  Everything else (a `Lam`, an inner
`$app`, a `$bnd`, a `Let`/`Case`/`If`) may leave a fresh closure CELL in a JS
temporary across the arguments' allocations, which is the one unnamed holder
the fold opens.
-}
fnAllocates : Exp -> Bool
fnAllocates exp =
    case exp of
        Var _ ->
            False

        GRef _ ->
            False

        Lit _ ->
            False

        _ ->
            True


letPressure : LetBinder -> Int
letPressure binder =
    case binder of
        LetBind b ->
            spillPressure b.value

        LetDestruct d ->
            max (spillPressure d.value) (matchesPressure d.matches)


altPressure : Alt -> Int
altPressure alt =
    max (spillPressure alt.body) (matchesPressure alt.matches)


{-| GC U5: the room a pattern's TESTS need.  `emitMatch` spills its two `$bnd`
arguments (the path, then the tag symbol or the literal) into the frame's spill
area, and the tests of one pattern run in sequence, so two slots is the whole
reservation.  Without this the spill would land past `live` — the miss w741
measured on `$app(tag, ["hello"])`, where the walk never sees the slot.
-}
matchesPressure : List Match -> Int
matchesPressure matches =
    if List.isEmpty matches then
        0

    else
        2


{-| `$rtArg(<slot>, X)` — the ARGUMENT SPILL: bind X's word into this
function's frame the moment it exists, and answer it unchanged, so the array
literal the call builds holds a word the walk can also see.  A no-op text on the
val arm, where the frame discipline does not exist.
-}
spillArg : Ctx -> Int -> String -> String
spillArg ctx i text =
    if RtLayout.isWord32Layout ctx.layout then
        -- `$rtArg(slot, w)` is `$rtSet(slot, w); return w` — a HOST function and
        -- NOT an inline `($rtSet(..), w)`, because this emitter builds its text
        -- as a tree: an inline comma expression mentions `w` twice, so every
        -- nesting level DOUBLES the text below it (MEASURED: `dictbasic`'s emit
        -- died `RangeError: Invalid string length`).  The argument's text
        -- appears exactly once here.
        "$rtArg("
            ++ ByteString.fromInt (ctx.spillAt + ctx.spillTop + i)
            ++ ", "
            ++ text
            ++ ")"

    else
        text


{-| The frame's binder -> slot map, and the slot count is the list's length.

THE PAIR IS `(id, slot)`, NOT `Tuple.pair`'s `(slot, id)` — and that direction
is the whole of GC U4c's recycled-slot defect.  `mirror` looks a binder UP by
its id (`Dict.get binder.id ctx.slotOf`) and expects a SLOT back, so the map
has to be keyed by id; `List.indexedMap Tuple.pair ids` keys it by POSITION, and
the two readings agree only for a defun whose binder ids are `0..n-1` in order.
A LIFTED LAMBDA's ids start where the enclosing defun left off (`1..6` for
`Dict_fromList`'s `g`), so the transposed map answered `id + 1` — the binder was
mirrored into the NEXT binder's slot, the last one fell off the map entirely
(`ABSENT`, so that binder was never mirrored at all), and a mirror at the last
id wrote PAST the frame into the following frame's header.

MEASURED (dictbasic's `$Dict_fromList` lambda, a temporary `/* MAP … */`
comment in `mirror`): `k=6`, map `0>1,1>2,2>3,3>4,4>5,5>6` — i.e. six slots
numbered 1..6 with slot 0 unused and slot 6 out of frame.  14 mirrors across
dictbasic's frames landed out of frame before this line changed.
-}
slotMap : List Int -> ( Dict Int Int, Int )
slotMap ids =
    ( Dict.fromList (List.indexedMap (\i id -> ( id, i )) ids), List.length ids )


{-| The frame's prologue: bump a block, publish it as the chain's head, and
mirror the parameters.  `$rtPush` (the word arm's `$frEnter`) writes `{live, next}` and the head itself; a
function with no binder still gets a block (24 bytes) so the chain is complete
at every depth.  Empty on any layout but the word arm, where every value IS a
word the collector can mark — the val arm's values are JS objects and its
collector is a different problem.
-}
framePrologue : Ctx -> List Binder -> Int -> String
framePrologue ctx params k =
    if RtLayout.isWord32Layout ctx.layout then
        "$rtPush("
            ++ ByteString.fromInt k
            ++ "); "
            ++ ByteString.join "" (List.map (mirror ctx) params)

    else
        ""


{-| The two halves of the `try`/`finally` that makes every exit path pop the
frame (a `return`, a throw — the self-tail's `continue` stays inside it and
KEEPS the frame, which is the point: it is the same activation).
-}
frameTryOpen : Ctx -> String
frameTryOpen ctx =
    if RtLayout.isWord32Layout ctx.layout then
        "try { "

    else
        ""


frameTryClose : Ctx -> String
frameTryClose ctx =
    if RtLayout.isWord32Layout ctx.layout then
        " } finally { $rtPop(); }"

    else
        ""


{-| `$rtSet(<slot>, <name>); ` — the mirror of one binder into its frame slot.
Empty when the id belongs to another function's frame (a captured binder), or
when the whole artifact is not on the word arm (the val arm has no frame
discipline: its values are JS objects, not words).
-}
mirror : Ctx -> Binder -> String
mirror ctx binder =
    if RtLayout.isWord32Layout ctx.layout then
        case Dict.get binder.id ctx.slotOf of
            Just k ->
                "$rtSet(" ++ ByteString.fromInt k ++ ", " ++ paramName binder ++ "); "

            Nothing ->
                ""

    else
        ""


{-| The same mirror, for a NAME the emitter just wrote (a `$t<i>` self-tail
temporary): `$rtSet(k, <text>); ` when the id is this frame's.
-}
mirrorText : Ctx -> Binder -> String -> String
mirrorText ctx binder text =
    if RtLayout.isWord32Layout ctx.layout then
        case Dict.get binder.id ctx.slotOf of
            Just k ->
                "$rtSet(" ++ ByteString.fromInt k ++ ", " ++ text ++ "); "

            Nothing ->
                ""

    else
        ""


emitDefun : Ctx -> Defun -> Result String String
emitDefun arities d =
    case d.value of
        Lam l ->
            -- EVERY defun body runs inside `while (true)`: the loop is what a
            -- saturated self-tail `continue`s (emitTail), so the wrap is
            -- unconditional and no "does it recurse" pass can drift from the
            -- emitter's own notion of a tail position.
            --
            -- GC U3: the body is also wrapped in a FRAME (`$rtPush` .. a
            -- `finally { $rtPop(); }`), so EVERY exit — a `return`, the
            -- self-tail loop's `continue` (which KEEPS the frame: it stays in
            -- the same activation), and a throw (the loud non-exhaustive
            -- cases) — leaves the chain exactly as it found it.
            let
                ( slotOf, k ) =
                    if RtLayout.isWord32Layout arities.layout then
                        slotMap (functionBinders l.params l.body)

                    else
                        ( Dict.empty, 0 )

                -- GC U4 RESIDUE (w741): the frame also carries the transient
                -- argument spill area (see `spillPressure`), so `$rtPush` gets
                -- the binder slots AND those.
                spill =
                    if RtLayout.isWord32Layout arities.layout then
                        spillPressure l.body

                    else
                        0

                ctx =
                    { arities
                        | binderShapes = floatParams arities d.key l.params
                        , slotOf = slotOf
                        , spillAt = k
                        , spillTop = 0
                        , spillSlots = spill
                        , capOf = Dict.empty
                    }
            in
            Result.map
                (\body ->
                    "function "
                        ++ jsName d.key
                        ++ "("
                        ++ ByteString.join ", " (List.map paramName l.params)
                        ++ ") {\n  "
                        ++ framePrologue ctx l.params (k + spill)
                        ++ "\n  "
                        ++ frameTryOpen ctx
                        ++ "while (true) {\n"
                        ++ body
                        ++ "\n  }"
                        ++ frameTryClose ctx
                        ++ "\n}\n"
                        ++ jsName d.key
                        ++ ".a = "
                        ++ ByteString.fromInt (List.length l.params)
                        ++ ";"
                )
                (emitTail ctx d.key l.params [] l.body)

        _ ->
            Err ("js: defun " ++ d.key ++ " is not a Lam")


{-| What a wrapper defun is: one that exists only to make a PRIM a first-class
value — `Lam ps -> PrimApp prim (Var p | p <- ps)`, the parameters in order,
nothing else.  `Mid.Module.wrapperDefuns` builds these from `Lower.Expr`'s prim
tables (`str.curried` is the one `Str.fromFloat` rides).

Two more shapes are wrappers of the same kind, and both are `Just` only when the
body is EXACTLY that shape — a permutation (`substring.curried`'s) or any other
expression is not a wrapper this emitter inlines, because inlining is only an
identity when the call's arguments ARE the body's arguments:

  - a saturated call to another wrapper, its own parameters in order
    (`Str.fromFloat f = strPrim f`, a TRUSTED body — `WrapperKind.OneHopPrim`);
  - the parameter itself (`Prelude.basicsToFloat n = n`, also trusted — the
    value returned IS the argument's, `WrapperKind.Identity`).
-}
wrapperKind : Defun -> Maybe WrapperKind
wrapperKind d =
    case d.value of
        Lam l ->
            case l.body of
                PrimApp { prim, args } ->
                    if inOrder l.params args then
                        Just (DirectPrim prim)

                    else
                        Nothing

                App { fn, args } ->
                    case fn of
                        GRef ref ->
                            if inOrder l.params args then
                                Just (OneHopPrim ref.key)

                            else
                                Nothing

                        _ ->
                            Nothing

                Var id ->
                    case l.params of
                        [ p ] ->
                            if p.id == id then
                                Just Identity

                            else
                                Nothing

                        _ ->
                            Nothing

                _ ->
                    Nothing

        _ ->
            Nothing


{-| Are these the defun's parameters, in order, exactly? -}
inOrder : List Binder -> List Exp -> Bool
inOrder params args =
    List.map varId args == List.map (\b -> Just b.id) params


varId : Exp -> Maybe Int
varId exp =
    case exp of
        Var id ->
            Just id

        NoTail inner ->
            varId inner

        _ ->
            Nothing


{-| A SATURATED call to a served wrapper, as the Rt key to call instead of the
wrapper.  The call IS the prim applied to these arguments, so emitting the
boundary call HERE is the same program — and it is the only place the arguments'
checker types are still in hand (`emitBndArgs`), which the wrapper's synthetic
parameters have no scheme for.  A partial application keeps the JS call.

A ONE-HOP wrapper (`Str.fromFloat`) is inlined only when EVERY argument's shape
is decidable: the un-inlined call boxes by the wrapper's declared parameter
types, which is the right answer for a genuine float and the wrong one for a
trusted `toFloat` (R2).  When a shape is unknown the JS call is kept, so
`fromFloat (1.5 + 0.5)` keeps the parameter's `Float` and still prints `2.0`.
-}
wrapperCall : Ctx -> { key : String, force : Bool } -> List Exp -> Maybe String
wrapperCall ctx ref args =
    if ref.force then
        Nothing

    else if Dict.get ref.key ctx.defuns /= Just (List.length args) then
        Nothing

    else
        case Dict.get ref.key ctx.wrappers of
            Just (DirectPrim prim) ->
                Maybe.map Tuple.second (Dict.get prim ctx.bridge.seats)

            Just (OneHopPrim prim) ->
                if List.all (\a -> shapeOfExp ctx a /= Nothing) args then
                    case Dict.get prim ctx.bridge.seats of
                        Just ( arity, seat ) ->
                            if arity == List.length args then
                                Just seat

                            else
                                Nothing

                        Nothing ->
                            Nothing

                else
                    Nothing

            _ ->
                Nothing


{-| The defun's typed binders: the checker's shapes for its parameters, zipped
with the parameters themselves.  A shape list that does not match the parameter
count is DENIED (an empty map) rather than truncated or padded — a mis-aligned
shape would box an Int as a Float, which is a silent wrong answer of exactly the
class this rule exists to remove.
-}
floatParams : Ctx -> String -> List Binder -> Dict Int FloatShape
floatParams ctx key params =
    case Dict.get key ctx.floats.params of
        Just shapes ->
            if List.length shapes == List.length params then
                Dict.fromList (List.map2 (\b shape -> ( b.id, shape )) params shapes)

            else
                Dict.empty

        Nothing ->
            Dict.empty


{-| The BOXING SHAPE of this expression's value, when the tree and the checker's
facts decide it, and `Nothing` when they do not (the recorded residual gap in
`FloatFacts`'s doc).  Decidable:

  - an `LFloat` literal — the QBE lane's typed-literal rule (Gap-E E2) already
    put the Float tag ON THE NODE, so no type lookup is needed; every other
    literal is not a Float;
  - a `Var` whose binder is a defun parameter (its shape is the scheme's);
  - `NoTail`, transparent here exactly as it is in `emitTail`;
  - a call to an IDENTITY defun (`Basics.toFloat n = n`) — the value returned
    is the argument's, so its shape is the argument's.  This is what makes
    `Str.fromFloat (Basics.toFloat 4)` box as the Int the native arm keeps.
-}
shapeOfExp : Ctx -> Exp -> Maybe FloatShape
shapeOfExp ctx exp =
    case exp of
        Lit (LFloat _) ->
            Just (FScalar True)

        Lit _ ->
            Just (FScalar False)

        Var id ->
            Dict.get id ctx.binderShapes

        NoTail inner ->
            shapeOfExp ctx inner

        App { fn, args } ->
            case ( fn, args ) of
                ( GRef ref, [ arg ] ) ->
                    case Dict.get ref.key ctx.wrappers of
                        Just Identity ->
                            shapeOfExp ctx arg

                        _ ->
                            Nothing

                _ ->
                    Nothing

        _ ->
            Nothing


{-| The shape a box site uses for an expression it cannot decide: the F1 rule's
"not a Float", which is what every value got before the shapes existed.
-}
shapeOrZero : Ctx -> Exp -> FloatShape
shapeOrZero ctx exp =
    Maybe.withDefault (FScalar False) (shapeOfExp ctx exp)


{-| A shape as the JavaScript literal `$boxVal` reads: `1`/`0` for a scalar (the
pre-R1 convention, so a scalar box is byte-identical to what it was), an object
for a cons chain, and `"s"` for `FSelf` — resolved by the cons arm against the
descriptor that CONTAINS it, which is what makes a list's tail carry the same
shape as the list without describing the list to a fixed depth.
-}
shapeText : FloatShape -> String
shapeText shape =
    case shape of
        FScalar True ->
            "1"

        FScalar False ->
            "0"

        FSelf ->
            "\"s\""

        FCons head tail ->
            "{c: [" ++ shapeText head ++ ", " ++ shapeText tail ++ "]}"


paramName : Binder -> String
paramName b =
    "v" ++ ByteString.fromInt b.id


{-| How a bound id is NAMED at this point in the emission.  A binder of the
current function is its JS local (`v<id>`); a CAPTURE of the current `Lam` has
no local to name — the code function is env-free (F2) — so it is read out of the
closure's own cell: `$capGet($self, k)`, k = the capture's index in that Lam's
capture list.  An id that is neither is a defect upstream (`captured` is exactly
`free vars minus own binders`), and it would be a ReferenceError at load rather
than a wrong answer, which is the louder of the two.
-}
varText : Ctx -> Int -> String
varText ctx id =
    case Dict.get id ctx.capOf of
        Just k ->
            "$capGet($self, " ++ ByteString.fromInt k ++ ")"

        Nothing ->
            "v" ++ ByteString.fromInt id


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
            let
                ( head, args ) =
                    spine app.fn app.args

                ordinary =
                    Result.map (\e -> "return " ++ e ++ ";") (emitExp arities exp)
            in
            case head of
                GRef ref ->
                    if (not ref.force) && ref.key == self && (List.length args == List.length params) then
                        emitSelfTail arities self params args

                    else
                        ordinary

                _ ->
                    ordinary

        If block ->
            Result.map3
                (\c t e ->
                    "if ($cond("
                        ++ c
                        ++ ")) { "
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
                        (\b -> ByteString.join "" lines ++ b)
                        (emitTail arities self params path block.body)

        Case branch ->
            emitTailCase arities self params path branch

        _ ->
            Result.map (\e -> "return " ++ e ++ ";") (emitExp arities exp)


{-| Flatten an `App` spine — `Mid.Qbe.Lower.spine`'s rule, verbatim: a nested
`App` is the raw tree's curried application (the Arity pass that flattens it is
not run), and `NoTail` is transparent.  Flattening is what makes a
`Frontend.Lift`-lifted local's self-call — `$app($app(go, [captures]), [own])`
in the tree — the SATURATED self-call it is: the captures are the defun's
leading parameters (`Frontend.Lift` threads them as ordinary params), so the
flattened arg count is the defun's arity.
-}
spine : Exp -> List Exp -> ( Exp, List Exp )
spine fn args =
    case fn of
        App app ->
            spine app.fn (app.args ++ args)

        NoTail inner ->
            spine inner args

        _ ->
            ( fn, args )


{-| The in-frame loop step: stage every argument into a temp FIRST (an argument
may read a parameter the previous assignment already overwrote), then blit the
temps into the parameter slots and `continue` — `lowerSelfTail`'s "stage args,
blit to the param slots, jump @body".

The length test is the CALLER's saturation guard, so this restates it: the blit
is a `List.map2`, which would silently truncate an over-applied spine into a
wrong frame.
-}
emitSelfTail : Ctx -> String -> List Binder -> List Exp -> Result String String
emitSelfTail arities self params args =
    if List.length args /= List.length params then
        Err
            ("js: internal — self-tail with "
                ++ ByteString.fromInt (List.length args)
                ++ " args for "
                ++ ByteString.fromInt (List.length params)
                ++ " params in "
                ++ self
            )

    else
        case sequence (List.indexedMap (\i a -> Result.map (Tuple.pair i) (emitExp arities a)) args) of
            Err msg ->
                Err msg

            Ok pairs ->
                Ok
                    ("{ "
                        ++ ByteString.join ""
                            (List.map
                                (\( i, a ) ->
                                    let
                                        t =
                                            "$t" ++ ByteString.fromInt i

                                        -- GC U3: a staged argument is a heap word
                                        -- held in a JS temporary while the NEXT
                                        -- argument's expression may allocate, so
                                        -- it is mirrored into its parameter's
                                        -- slot the moment it exists — the blit
                                        -- below only moves it into the local.
                                        slotMirror =
                                            case List.head (List.drop i params) of
                                                Just b ->
                                                    mirrorText arities b t

                                                Nothing ->
                                                    ""
                                    in
                                    "var " ++ t ++ " = " ++ a ++ "; " ++ slotMirror
                                )
                                pairs
                            )
                        ++ ByteString.join ""
                            (List.map2
                                (\b ( i, _ ) ->
                                    paramName b ++ " = $t" ++ ByteString.fromInt i ++ "; " ++ mirror arities b
                                )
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
                ++ mirror arities branch.scrutId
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
    Result.map (ByteString.join " ")
        (sequence (List.map (\( i, alt ) -> emitTailAlt arities scrutId self params (path ++ [ i ]) alt) alts))


emitTailAlt : Ctx -> Binder -> String -> List Binder -> List Int -> Alt -> Result String String
emitTailAlt arities scrutId self params labelPath alt =
    let
        label =
            "$c" ++ ByteString.join "_" (List.map ByteString.fromInt labelPath)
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
            emitLit arities.layout lit

        Var id ->
            Ok (varText arities id)

        GRef ref ->
            -- A `force`d GRef is a 0-arity THUNK: `Mid.FromAst.globalRefByKey`
            -- marks a global whose arity is 0 that way, and the value is the
            -- defun APPLIED (Qbe.Lower.lowerGRefValue: "0-arg thunk: apply it
            -- for its value").  An unforced one is the closure itself.
            if isMidExport arities ref.key then
                if ref.force then
                    Ok (bndCall ref.key "" "")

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
            case app.fn of
                -- A `GRef` applied at exactly its arity is a DIRECT JS
                -- call: no `$app` dispatch for a statically-known
                -- callee.  A forced 0-arity thunk with no args is its
                -- own force; anything else dispatches through `$app`
                -- ON THE UNFORCED NAME, so a thunk head is forced by
                -- `$app`'s `f.a === 0` arm and the spine args apply to
                -- the result (Qbe.Lower.lowerApp).
                GRef ref ->
                    case wrapperCall arities ref app.args of
                        Just key ->
                            Result.map (\( a, f ) -> bndCall key a f) (emitBndArgs arities app.args)

                        Nothing ->
                            if isMidExport arities ref.key then
                                Result.map (\( a, f ) -> bndCall ref.key a f) (emitBndArgs arities app.args)

                            else
                                Result.andThen
                                    (\argsText ->
                                        if (not ref.force) && Dict.get ref.key arities.defuns == Just (List.length app.args) then
                                            Ok (jsName ref.key ++ "(" ++ argsText ++ ")")

                                        else if ref.force && List.isEmpty app.args then
                                            Ok (jsName ref.key ++ "()")

                                        else if Dict.member ref.key arities.defuns then
                                            Ok ("$app(" ++ jsName ref.key ++ ", [" ++ argsText ++ "])")

                                        else
                                            Err ("js: unknown global referenced: " ++ ref.key)
                                    )
                                    (emitArgs arities app.args)

                _ ->
                    -- THE FN POSITION IS A ROOT SEAT UNDER THE FOLD (M1): the
                    -- callee may now be a CELL the expression just built (a
                    -- `Lam`, an inner `$app`, a `$bnd`) and the arguments
                    -- ALLOCATE, so an unspilled callee is a heap word in a JS
                    -- temporary across a collect — the lift spine
                    -- (`$app($app(go, [caps]), [own])`) is the door's hottest
                    -- such site.  `$rtArg` binds it into this function's frame
                    -- before the first argument is evaluated.
                    if RtLayout.isWord32Layout arities.layout && fnAllocates app.fn then
                        Result.map2
                            (\fnText argsText ->
                                "$app("
                                    ++ spillArg arities 0 fnText
                                    ++ ", ["
                                    ++ argsText
                                    ++ "])"
                            )
                            (emitExp arities app.fn)
                            (emitArgs { arities | spillTop = arities.spillTop + 1 } app.args)

                    else
                        Result.map2
                            (\fnText argsText -> "$app(" ++ fnText ++ ", [" ++ argsText ++ "])")
                            (emitExp arities app.fn)
                            (emitArgs arities app.args)

        PrimApp app ->
            emitPrim arities app.prim app.args

        Let block ->
            emitLet arities block.binders block.body

        If block ->
            Result.map3
                (\c t e ->
                    "(function() { if ($cond("
                        ++ c
                        ++ ")) { return "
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
                (\l r -> "$bool($cond(" ++ l ++ ") ? ($cond(" ++ r ++ ")) : false)")
                (emitExp arities block.left)
                (emitExp arities block.right)

        ShortOr block ->
            Result.map2
                (\l r -> "$bool($cond(" ++ l ++ ") ? true : ($cond(" ++ r ++ ")))")
                (emitExp arities block.left)
                (emitExp arities block.right)

        NotEqual block ->
            -- W6: `!=` is the RUNTIME's `=`, across the boundary (U2 compared
            -- with a JS transcription of Rt.=`'s deep-equality walk).
            --
            -- BOTH sides box by the RUNTIME's rule, deliberately not by the
            -- checker's: `Rt.=` compares tag 0 with tag 0 and tag 12 with tag 12,
            -- so the two sides must be tagged the SAME way to answer for equal
            -- numbers — which the untyped split does (`2.0` and `2.0` both box as
            -- Ints, `2.5` and `2.5` both as Floats).  Typing ONE side would make
            -- `2.0 == 2.0` false.
            Result.map2
                (\l r -> "$not($bnd(\"Rt.=\", [" ++ l ++ ", " ++ r ++ "]))")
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

        StreamRef { varName } ->
            -- THE NATIVE LOWERING, VERBATIM (`Mid.Qbe.Lower`'s StreamRef arm):
            -- the stream's NAME as a symbol Value, then the runtime's `value`
            -- prim over it, which reads the values table `Rt.boot` installs
            -- (*stinput*/*stoutput*/*sterror*).  It needs no effect loop: a
            -- stream is consumed by the fd prims (`read-byte`/`write-byte`),
            -- which are served seats, so a plain `main` reaches one — MEASURED
            -- (`readByte stdin` / `writeByte 33 stdout` in a `main : Int`).
            -- `value` is served too, so this is a boundary call; the reach walk
            -- (`Mid.WasmModule.edges`) seeds that seat for this construct.
            emitExp arities (PrimApp { prim = "value", args = [ Lit (LSymbol varName) ] })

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
    Result.map (ByteString.join ", ")
        (sequence
            (List.indexedMap
                (\i arg ->
                    Result.map (spillArg arities i)
                        (emitExp { arities | spillTop = arities.spillTop + i } arg)
                )
                args
            )
        )


{-| The argument list of a BOUNDARY CALL: the arguments themselves, plus one
SHAPE per argument (`shapeText`) — `1` when the checker types it `Float`, a cons
descriptor when it is a container whose elements have a decidable shape, and
`0` when nothing is known (the F1 rule).

THE BOXING STAYS IN `$bnd`: an argument's VALUE is a plain JS value, but a BOXED
one is a cell in the wasm arena, and `$bnd` is the one place that has every
argument's shape at once.  It also boxes them in one go, after every argument has
been evaluated and before the export is called, which is the order this lane's
rooting rule rests on.  (The original reason was stronger: every `$bnd` call used
to REWIND that arena on return, so a call site that boxed its own arguments would
have the first argument's cell freed by any LATER argument that called `$bnd`
(`Rt.+`'s own inner `Rt.+`, MEASURED: the loop index read back as 0).  The rewind
is a no-op now — the arena is monotone — but the single-boxing-site rule is what
keeps the order uniform.)  The shapes are the only thing the call site knows and
`$bnd` does not.

The shape list is returned as `""` when every argument is a plain `0`, so a call
that crosses no Float keeps the two-argument `$bnd` it always had.
-}
emitBndArgs : Ctx -> List Exp -> Result String ( String, String )
emitBndArgs ctx args =
    Result.map
        (\pairs ->
            let
                shapes =
                    List.map Tuple.second pairs
            in
            ( ByteString.join ", " (List.map Tuple.first pairs)
            , if List.all (\s -> s == "0") shapes then
                ""

              else
                ByteString.join ", " shapes
            )
        )
        (sequence
            (List.indexedMap
                (\i arg ->
                    Result.map
                        (\text -> ( spillArg ctx i text, shapeText (shapeOrZero ctx arg) ))
                        (emitExp { ctx | spillTop = ctx.spillTop + i } arg)
                )
                args
            )
        )


emitLam : Ctx -> Lambda -> Result String String
emitLam arities l =
    -- GC U3: a `Lam` is a JS `function`, so it is an ACTIVATION of its own and
    -- gets a frame of its own — its binders are the slots the enclosing
    -- function's walk stops at (`functionBinders` stops at a `Lam`).
    let
        ( slotOf, k ) =
            if RtLayout.isWord32Layout arities.layout then
                slotMap (functionBinders l.params l.body)

            else
                ( Dict.empty, 0 )

        spill =
            if RtLayout.isWord32Layout arities.layout then
                spillPressure l.body

            else
                0

        -- THE CELL'S CAPTURE LIST (M2 of the closure fold).  A JS closure's
        -- captured words live in V8's environment, which the marker cannot see,
        -- so a Parser built here and captured there was swept the moment the
        -- creating frame returned — MEASURED as the js self-host door's wall
        -- (`tools/js-selfhost.sh --only '^(nested)$'`, 1.2 s, `js: non-exhaustive
        -- let pattern` inside `ParserFast.offsetSourceAndThen`: the value the
        -- let destructures is a Parser whose TAG element had been reclaimed).
        -- These ids are what `$mkClosure` writes into the closure's SCANNED
        -- tag-6 cell, which is the closure's VALUE from creation: the cell is
        -- the root, so the collector — not a permanent JS-side registry — owns
        -- their lifetime (M2 deleted the permanent capture registry; a closure's
        -- captures ride its own cell and nothing else).
        --
        -- F2-PROPER: THIS LIST IS ALSO THE CODE'S ONLY DOOR TO THEM.  The code
        -- function below is env-free, so the ids are read back POSITIONALLY —
        -- `$capGet($self, k)` — which is why `$mkClosure` writes every capture
        -- at its own index (it no longer filters to heap words alone).
        captured =
            if RtLayout.isWord32Layout arities.layout then
                let
                    own =
                        functionBinders l.params l.body
                in
                distinct (expVars l.body)
                    |> List.filter (\id -> not (List.member id own))

            else
                []

        ctx =
            { arities
                | slotOf = slotOf
                , spillAt = k
                , spillTop = 0
                , spillSlots = spill
                , capOf = Dict.fromList (List.indexedMap (\i id -> ( id, i )) captured)
            }
    in
    Result.map
        (\body ->
            -- THE CODE FUNCTION IS ENV-FREE (F2-PROPER): its first parameter is
            -- `$self`, the closure's CELL WORD, and every captured id in the body
            -- is read out of that cell.  Nothing here closes over the enclosing
            -- function's scope, so a `$fnTab` entry retains no V8 environment —
            -- and the HANDLE is the SITE's (one per evaluation site), not this
            -- evaluation's, which is what makes `$fnTab` grow with sites instead
            -- of with evaluations.
            "(function() { var g = function($self"
                ++ (if List.isEmpty l.params then
                        ""

                    else
                        ", "
                   )
                ++ ByteString.join ", " (List.map paramName l.params)
                ++ ") { "
                ++ framePrologue ctx l.params (k + spill)
                ++ frameTryOpen ctx
                ++ "return "
                ++ body
                ++ ";"
                ++ frameTryClose ctx
                -- THE `$self` CONVENTION IS A PROPERTY OF THE CALLEE, not of
                -- "was a cell handed": a DEFUN's cell (`$boxVal`'s, site -1)
                -- resolves to a function that takes NO `$self` — its free names
                -- are module-level — and prepending one to it shifts every
                -- argument by a slot (MEASURED: the effect rows' `init` defun
                -- read the unit argument's position as the cell and died
                -- `js: non-exhaustive case`).  `$app` prepends on this mark
                -- alone, and only the two per-site code functions carry it.
                ++ " }; g.$lam = 1; g.a = "
                ++ ByteString.fromInt (List.length l.params)
                ++ "; return "
                ++ (if RtLayout.isWord32Layout arities.layout then
                        -- THE FOLD: the Lam's VALUE is the scanned cell
                        -- `$mkClosure` builds — the JS function is only the code
                        -- half (`$fnTab[handle]`).  The val arm keeps `g`
                        -- byte-identical: its values are JS objects and no
                        -- collector walks them.
                        --
                        -- THE THIRD ARGUMENT IS THE SITE (closure interning, F2):
                        -- every `$mkClosure` call carries a marker that
                        -- `stampLamSites` numbers, and the SITE is the handle —
                        -- one `$fnTab` entry per site, whatever a closure
                        -- captures.
                        "$mkClosure(g, " ++ capturedText arities captured ++ ", " ++ lamSiteMarker ++ ")"

                    else
                        "g"
                   )
                ++ "; })()"
        )
        (emitExp ctx l.body)


{-| The captured binders as a JS array literal — the capture list `$mkClosure`
writes into the closure's cell (`$mkClosure(g, [v3, v7], site)`).  Named through
the ENCLOSING context's `varText`: a capture of the lam being created is a local
here, but a capture of an ENCLOSING lam is itself a `$capGet` (the nested creation
runs inside the outer lam's env-free code).
-}
capturedText : Ctx -> List Int -> String
capturedText ctx ids =
    "[" ++ String.join ", " (List.map (varText ctx) ids) ++ "]"


{-| THE PLACEHOLDER EVERY `$mkClosure` CALL CARRIES ITS SITE IN, and
`stampLamSites` is what turns it into a number.

WHY A MARKER AND NOT AN EMITTER COUNTER: the emitter threads `Ctx` immutably
(a pure `Exp -> Result String String`), so there is nowhere to put "the next
site id", and a pre-pass that numbered the IR would have to emit every body
twice.  The module text is assembled ONCE, so one pass over it assigns the ids
in emission order — deterministic, because the defun list and every `List` the
emit walks are.

WHY IT IS EXACT: the ids only have to tell two SITES apart (the captured
values are the other half of the key, compared exactly at run time), so the
numbering needs the marker to occur exactly once per site and NOWHERE ELSE.
The marker starts with a raw `0x01`, and `jsStringChar` escapes every char
below 32 as `\u000X`, so no emitted string literal — hence no source text —
can produce one: a program whose own source contained this byte still emits
`\u0001` for it.  A marker that were somehow missed would be left in the
artifact as `0x01$lam`, which is not a JS expression, so a numbering bug is a
SyntaxError at load and never a silently shared closure.
-}
lamSiteMarker : String
lamSiteMarker =
    String.cons (Char.fromCode 1) "$lam"


{-| Number the marker occurrences 1..n, in the module text's own order.  The
number lands where the marker was, so `$mkClosure(g, [v3], <marker>)` becomes
`$mkClosure(g, [v3], 7)` and the handle's site key is 7.
-}
stampLamSites : String -> String
stampLamSites text =
    case String.split lamSiteMarker text of
        [] ->
            text

        first :: rest ->
            String.join "" (first :: List.indexedMap (\i seg -> String.fromInt (i + 1) ++ seg) rest)


{-| Every id this expression READS (`Var`), not the ones it binds.

A nested `Lam` is a separate code function with its own captures, so the OLD
rule stopped the walk there.  Under F2-PROPER that is not enough: the nested
lam's code is env-free too, so a free id it reads that is the OUTER lam's own
capture has to be a capture of the OUTER lam as well (the outer's code is what
builds the inner cell, and `$capGet($self, k)` is the only name it has).  The
walk therefore descends into a `Lam` and subtracts EVERYTHING that lam binds —
its parameters and its body's own binders — which is exactly `captured` for that
lam.  MEASURED as a load-time failure before this: `\a -> \b -> \c -> a` emitted
`[v<a>]` at the innermost creation, inside a function with no `v<a>` local
(`ReferenceError`, the emitter's own naming defect rather than a wrong answer).
-}
expVars : Exp -> List Int
expVars exp =
    case exp of
        Lit _ ->
            []

        Var id ->
            [ id ]

        GRef _ ->
            []

        StreamRef _ ->
            []

        Lam l ->
            let
                own =
                    functionBinders l.params l.body
            in
            List.filter (\id -> not (List.member id own)) (expVars l.body)

        NoTail inner ->
            expVars inner

        App app ->
            expVars app.fn ++ List.concatMap expVars app.args

        PrimApp app ->
            List.concatMap expVars app.args

        Let block ->
            List.concatMap letBinderVars block.binders ++ expVars block.body

        Case branch ->
            expVars branch.scrutinee ++ List.concatMap altVars branch.alts

        Con con ->
            List.concatMap expVars con.args

        Tup es ->
            List.concatMap expVars es

        RecordLit setters ->
            List.concatMap (\( _, e ) -> expVars e) setters

        RecordGet rec _ ->
            expVars rec

        RecordUpdate update ->
            expVars update.base ++ List.concatMap (\( _, e ) -> expVars e) update.updates

        ListLit es ->
            List.concatMap expVars es

        If block ->
            expVars block.cond ++ expVars block.thenBranch ++ expVars block.elseBranch

        ShortAnd block ->
            expVars block.left ++ expVars block.right

        ShortOr block ->
            expVars block.left ++ expVars block.right

        NotEqual block ->
            expVars block.left ++ expVars block.right

        Loop block ->
            expVars block.cond ++ expVars block.body

        Break ->
            []

        Continue ->
            []

        Unsafe _ ->
            []


letBinderVars : LetBinder -> List Int
letBinderVars binder =
    case binder of
        LetBind b ->
            expVars b.value

        LetDestruct d ->
            expVars d.value


altVars : Alt -> List Int
altVars alt =
    expVars alt.body


{-| Ids in first-seen order and without repeats: the registry text is emitted,
so the order has to be stable, and Elm core has no `List.distinct`.
-}
distinct : List Int -> List Int
distinct ids =
    List.reverse (Tuple.second (List.foldl dedupe ( Dict.empty, [] ) ids))


dedupe : Int -> ( Dict Int (), List Int ) -> ( Dict Int (), List Int )
dedupe id ( seen, acc ) =
    case Dict.get id seen of
        Just _ ->
            ( seen, acc )

        Nothing ->
            ( Dict.insert id () seen, id :: acc )


emitLet : Ctx -> List LetBinder -> Exp -> Result String String
emitLet arities binders body =
    case sequence (List.map (letLine arities) binders) of
        Err msg ->
            Err msg

        Ok lines ->
            Result.map
                (\b -> "(function() { " ++ ByteString.join "" lines ++ "return " ++ b ++ "; })()")
                (emitExp arities body)


letLine : Ctx -> LetBinder -> Result String String
letLine arities binder =
    case binder of
        LetBind b ->
            Result.map
                (\v -> "var " ++ paramName b.binder ++ " = " ++ v ++ "; " ++ mirror arities b.binder)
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
                ++ "; "
                ++ mirror arities d.scrutId
                ++ "if (!("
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
                ++ mirror arities branch.scrutId
                ++ altsText
                ++ "throw new Error('js: non-exhaustive case'); })()"
        )
        (emitExp arities branch.scrutinee)
        (emitAlts arities branch.scrutId (List.indexedMap Tuple.pair branch.alts))


emitAlts : Ctx -> Binder -> List ( Int, Alt ) -> Result String String
emitAlts arities scrutId alts =
    Result.map (ByteString.join " ")
        (sequence (List.map (emitAlt arities scrutId) alts))


emitAlt : Ctx -> Binder -> ( Int, Alt ) -> Result String String
emitAlt arities scrutId ( index, alt ) =
    let
        label =
            "$c" ++ ByteString.fromInt index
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
            ByteString.join ""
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
        Result.map (ByteString.join " && ") (sequence (List.map (emitMatch arities scrutId) matches))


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
            -- W6: the tag test is the runtime's `=` against the tag SYMBOL, the
            -- route `lowerEqMatch` takes (the pointer-inline `lowerPtrEqMatch` is
            -- a QBE optimisation with the same answer).  Untyped boxing, for the
            -- reason `NotEqual`'s comment gives: both sides must be tagged alike.
            -- J4b: THE TEST IS A VALUE, NOT A JS BOOLEAN.  `$bnd("Rt.=", ..)`
            -- answers a WORD (3 true / 4 false at w32) and EVERY non-zero JS
            -- number is truthy, so the guarded test's `!(...)` wrapped a
            -- constant-false and the alt was taken unconditionally (MEASURED:
            -- `case y of Empty -> ..; Box n -> ..` always took `Empty`).
            -- `$cond` decodes the word per value model; on the val arm it is
            -- `=== true`, i.e. the same test as before.
            --
            -- GC U5: BOTH ARGUMENTS GO THROUGH THE ARGUMENT SPILL (`spillArg`),
            -- the same seat `emitBndArgs` gives every other boundary call.  This
            -- arm builds its `$bnd` text by hand, so it was the ONE boundary call
            -- whose arguments were on the JS stack only — and the SECOND one
            -- allocates (`$sym` stages its bytes and boxes a cell), which is a
            -- collect.  MEASURED as the js self-host door's wall: the self-hosted
            -- compiler died here, in `ParserFast.offsetSourceAndThen`'s
            -- `let (Parser parse) = callback …`, reading a tag symbol the sweep
            -- had already reclaimed, and a `--only '^(nested)$'` run died at
            -- 1.2 s on `js: non-exhaustive let pattern` — a stale WORD surfacing
            -- as the let-pattern test, never a wrong let-pattern emit.
            Result.map
                (\p ->
                    "$cond($bnd(\"Rt.=\", ["
                        ++ spillArg arities 0 p
                        ++ ", "
                        ++ spillArg arities 1 ("$sym(" ++ jsString tag ++ ")")
                        ++ "]))"
                )
                (emitPath arities scrutId steps)

        MLitEq steps lit ->
            Result.map2
                (\litText p ->
                    "$cond($bnd(\"Rt.=\", ["
                        ++ spillArg arities 0 litText
                        ++ ", "
                        ++ spillArg arities 1 p
                        ++ "]))"
                )
                (emitLit arities.layout lit)
                (emitPath arities scrutId steps)


emitBinds : Ctx -> Binder -> List ( Binder, ValuePath ) -> Result String String
emitBinds arities scrutId binds =
    Result.map (ByteString.join "")
        (sequence
            (List.map
                (\( binder, path ) ->
                    Result.map
                        (\p -> "var " ++ paramName binder ++ " = " ++ p ++ "; " ++ mirror arities binder)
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
            -- `snd (assoc (sym field) rec)` — the SAME pair of calls
            -- `buildRecordGet` builds for a `RecordGet`, so both go through the
            -- SERVED seats (`$bnd`) rather than a second JS transcription.
            -- (W6 kept this one on the JS side; W7d's closure handle is what
            -- admits a record field that carries a closure.  The module's
            -- export for each key is seeded from the bind the pattern lives in
            -- — `Mid.WasmModule`'s `valuePathSeats`.)
            Result.map
                (\p ->
                    bndCall "Rt.snd"
                        (bndCall "Rt.assoc" ("$sym(" ++ jsString field ++ "), " ++ p) "")
                        ""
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
            "$idx(" ++ soFar ++ ", " ++ ByteString.fromInt j ++ ")"



-- ============================ THE DESUGARS ============================
-- Transcribed from `Mid.Qbe.Lower` (buildTuple/buildList/buildRecord/
-- buildRecordGet/buildRecordUpdate, Lower.elm:13727-13810) so both backends
-- build the same representation from the same tree — the Ir header's rule that
-- the representation is a LOWERING choice, made the same way twice.
--
-- W6 NOTE, CLOSED BY W7d/W6b: these five emit `cons`/`@p`/`emptylist`/
-- `assoc`/`snd` PrimApps, and `Mid.WasmModule`'s reach walks the ORIGINAL tree
-- — so when a served prim is called by a desugar, the module would be emitted
-- without the export (MEASURED on W6's first sweep: `js: wasm boundary: the
-- emitted module does not export Rt.emptylist`).  The walk now carries the
-- DESUGARED edges (`edges`' Tup/RecordLit/RecordGet/RecordUpdate/ListLit arms,
-- read out of these same functions) plus, for a record field PATTERN, the
-- `valuePathSeats` edge on the bind.  Every one of the five seats is served, so
-- every one of these five is a `$bnd` call today.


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
-- names the language has, each one's arity AND the Rt defun that implements it —
-- and it reaches this module as the bridge's `seats`.  W6: a prim is therefore
-- ALWAYS a boundary call; there is no JS seat behind it, so a prim with no seat
-- is refused AT EMIT TIME by name, never dispatched to a missing function at
-- run time.


{-| Is this key one the wasm module exports?  Such a key is NOT a JS defun, so
every reference to it is a boundary call.
-}
isMidExport : Ctx -> String -> Bool
isMidExport ctx key =
    List.member key ctx.bridge.exports


{-| A boundary call: `$bnd` boxes every argument, calls the export, unboxes the
result and calls `__reset` — a NO-OP at w32, where the arena is monotone (§2
D3's box-call-unbox-within-one-call rooting rule, with the rewind retired; see
Mid.Wasm.Emit's seat).  One host function, so the emitted text never repeats the
marshalling.

`shapesText` is the per-argument SHAPE list from `emitBndArgs`, emitted as a
third argument only when `emitBndArgs` decided at least one of them — a program
that crosses no shaped value keeps the two-argument call it always had.
-}
bndCall : String -> String -> String -> String
bndCall key argsText shapesText =
    "$bnd("
        ++ jsString key
        ++ ", ["
        ++ argsText
        ++ "]"
        ++ (if shapesText == "" then
                ""

            else
                ", [" ++ shapesText ++ "]"
           )
        ++ ")"


{-| A prim: a BOUNDARY CALL when this compile's wasm module serves its seat,
otherwise its JS seat (`emitPrimShim`) — W2's subset rule, which W6 could only
narrow, not close: see `servedSeats` in `Mid.WasmModule` for the measured reason
the remaining seats are still JS.  The arity is the runtime's either way, so a
wrong-arity tree reports arity rather than being mistaken for an unknown prim.
-}
emitPrim : Ctx -> String -> List Exp -> Result String String
emitPrim arities prim args =
    case servedSeat arities prim of
        Just ( arity, key ) ->
            if arity /= List.length args then
                Err
                    ("js: PrimApp '"
                        ++ prim
                        ++ "' takes "
                        ++ ByteString.fromInt arity
                        ++ " args, the tree has "
                        ++ ByteString.fromInt (List.length args)
                    )

            else
                Result.map (\( a, f ) -> bndCall key a f) (emitBndArgs arities args)

        Nothing ->
            emitPrimShim arities prim args


{-| A prim the wasm module serves: its arity (the runtime's, from the bridge's
seat table) and the mid key the boundary calls.
-}
servedSeat : Ctx -> String -> Maybe ( Int, String )
servedSeat ctx prim =
    Dict.get prim ctx.bridge.seats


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

        Just arity ->
            if arity /= List.length args then
                Err
                    ("js: PrimApp '"
                        ++ prim
                        ++ "' takes "
                        ++ ByteString.fromInt arity
                        ++ " args, the tree has "
                        ++ ByteString.fromInt (List.length args)
                    )

            else
                Err
                    ("js: the prim '"
                        ++ prim
                        ++ "' is declared by the runtime (Mid.Rt.impls) but is NOT served by this compile's wasm module "
                        ++ "(Mid.WasmModule.servedSeats) and has no JS seat any more (W6b deleted the last transcriptions)"
                    )


{-| The prims with NO route in this compile: `Mid.Rt.impls` declares them and
`Mid.WasmModule.servedPrims` does not serve them, so there is nothing to emit —
the row carries the runtime's arity so the refusal can name the SEAT rather than
the tree (W6b: this table used to also carry `(shim function, ported)`; every
ported row's prim is served now, `exec-plan` is the only row left, and its JS
seat is gone with the rest).
-}
primSeat : String -> Maybe Int
primSeat prim =
    Dict.get prim primTable


primTable : Dict String Int
primTable =
    Dict.fromList
        [ -- DECLARED, NOT SERVED: `exec-plan`'s closure needs a PROCESS-SPAWNING
          -- host (`fork`/`execvp`/`pipe`/`waitpid`/`dup`/`dup2`/`mkstemp`/
          -- `unlink`/`kill`/`lseek`/`_exit` plus `openat`/`read`/`close`/
          -- `chdir`/`getenv`/`getcwd`/`rt_glob_addr` — 23 imports in all, the
          -- full set in `Mid.WasmModule`'s note), so `servedPrims` refuses it BY
          -- NAME and a program that calls it is refused here, by name.
          ( "exec-plan", 1 )
        ]







-- ============================ LITERALS ============================
-- `LNumber` is the host-exact integer (`|n| <= 2^53`) and becomes a JS number.
-- `LNumberBig` is the VALIDATED canonical decimal digits of a literal OUTSIDE
-- that range — a JS double cannot hold it exactly, so this is F1's LOUD
-- refusal, never a silent rounding.  A string literal becomes its UTF-8 BYTES
-- (`$mkstr($enc(..))`), which is the byte-addressed text model.


emitLit : RtLayout.ValLayout -> Lit -> Result String String
emitLit layout lit =
    case lit of
        LNumber n ->
            if RtLayout.isWord32Layout layout then
                -- VAL-REMOVAL V2/J3, D7: at 4 bytes an Int literal is an i29
                -- fixnum word (n*8) when it fits, else ONE boxed i32 word.
                -- The 2^28 edge is `wordFixnumLimit`'s own (the record's, never
                -- a constant), and anything outside i32 is REFUSED BY NAME.
                if n >= 0 - (2 ^ 28) && n < 2 ^ 28 then
                    Ok (ByteString.fromInt (n * 8))

                else if n >= 0 - (2 ^ 31) && n < 2 ^ 31 then
                    -- THE BOXED INT (w32 P2b): outside the fixnum band the word
                    -- is the code-13 cell `$boxedInt` builds — one 4-byte body
                    -- word holding the raw i32.  It used to emit
                    -- `$wasmEx.__box_int(n)`, whose w32 body is the IDENTITY of
                    -- its argument ("the host builds the word"), so the raw
                    -- integer crossed as a value word and came back as the
                    -- fixnum n/8 (or as a heap pointer, a kind-0 trap).
                    Ok ("$boxedInt(" ++ ByteString.fromInt n ++ ")")

                else
                    Err
                        ("js: int literal "
                            ++ ByteString.fromInt n
                            ++ " does not fit the 4-byte word — at QBE_WORDWIDTH=32 an Int is an i29 fixnum or ONE boxed i32, so a literal outside [-2^31, 2^31) is refused by name (the val arm's 2^53 cap is unchanged)"
                        )

            else
                Ok (ByteString.fromInt n)

        LNumberBig digits ->
            Err
                (if RtLayout.isWord32Layout layout then
                    "js: int literal "
                        ++ digits
                        ++ " exceeds the 4-byte word's range — at QBE_WORDWIDTH=32 an Int is an i29 fixnum or ONE boxed i32, so a literal outside [-2^31, 2^31) is refused by name"

                 else
                    "js: int literal "
                        ++ digits
                        ++ " exceeds 2^53-1 (the val arm's Int is a JS double; the i64-wrap gap and BigInt are parked — plan F1)"
                )

        LFloat f ->
            Ok
                (if RtLayout.isWord32Layout layout then
                    -- J4b: a w32 Float IS a code-12 heap cell (its body unit 0
                    -- holds the f64's bits), not the JS number — see $flt.
                    "$flt(" ++ floatText f ++ ")"

                 else
                    floatText f
                )

        LString s ->
            Ok ("$mkstr($enc(" ++ jsString s ++ "))")

        LSymbol s ->
            Ok ("$sym(" ++ jsString s ++ ")")

        LBoolean b ->
            Ok
                (if RtLayout.isWord32Layout layout then
                    -- J4b: at w32 a boolean IS an immediate word
                    -- (`tagTrue`/`tagFalse`), so the JS half's value for it is
                    -- the WORD — the JS `true` would be a tag-1 heap-shaped
                    -- number and `$cond` would read it as "not true".
                    ByteString.fromInt
                        (if b then
                            layout.tagTrue

                         else
                            layout.tagFalse
                        )

                 else if b then
                    "true"

                 else
                    "false"
                )


{-| A JS number literal for a Float.  `String.fromFloat` is Elm's shortest
round-trip form, which is what `Rt.floatText` prints (`fShortest` + the `.0`
rule) — except that an INTEGRAL float loses its `.0` here, because Int and Float
are one JS type.  The `.0` is not this text's job: the boundary re-tags the
value from the checker's facts (`FloatFacts`), and `Rt.floatText` is what prints
it.
-}
floatText : Float -> String
floatText f =
    let
        shown =
            ByteString.fromFloat f

        -- SUBSET: `String.contains` is not in the surface's String rows, so a
        -- one-character needle is a membership test over the characters.
        has c =
            List.member c (ByteString.toList shown)
    in
    if has 'e' || has '.' then
        shown

    else
        shown ++ ".0"



-- ============================ NAMES ============================
-- A defun key is a dotted name ("ApplyTwice.main", "Rt.+", "+.curried"), so it
-- needs a JS identifier.  The mangling is INJECTIVE: [A-Za-z0-9] pass through,
-- `.` becomes `_`, and every other character becomes `_x<code>_`.


jsName : String -> String
jsName key =
    "$" ++ ByteString.join "" (List.map jsNameChar (ByteString.toList key))


jsNameChar : Char -> String
jsNameChar c =
    if Char.isAlphaNum c then
        ByteString.fromChar c

    else if c == '.' then
        "_"

    else
        "_x" ++ ByteString.fromInt (Char.toCode c) ++ "_"


jsString : String -> String
jsString s =
    "\"" ++ ByteString.join "" (List.map jsStringChar (ByteString.toList s)) ++ "\""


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
                ByteString.fromChar c


hex4 : Int -> String
hex4 n =
    ByteString.fromList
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
        ++ ByteString.fromInt (List.length defuns)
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
    , "// runtime is the WASM module's (W6): printing is its `__boot` -> the RUNTIME's"
    , "// own Rt.printValue lowered from runtime.mid, and every prim is a `$bnd`"
    , "// boundary call into the export for its Mid.Rt.impls key.  No JS copy of the"
    , "// runtime is in this file (see Mid.Js.Emit's header)."
    , ""
    ]



-- ============================ THE VALUE MODEL ============================
-- What the JS HALF needs for its own literals, binders and closures, inline in
-- the emitted file so `node out.js` is self-contained: the tagged objects of the
-- val arm, their accessors, the closure idiom and `$die`.  W6 deleted U2's
-- printer and equality, and W6b deleted the LAST per-prim transcription (every
-- prim `Mid.Rt.impls` declares but `exec-plan` is served by the wasm module, so
-- a prim is `$bnd` and printing is the module's `__boot`).  Nothing here decides
-- runtime behaviour; there are NO raw memory nodes (this backend has no
-- byte-addressed heap — the mid half's heap is the wasm module's linear memory).


shim : RtLayout.ValLayout -> List String
shim layout =
    if RtLayout.isWord32Layout layout then
        List.concat
            [ shimWord32 layout
            , shimClosures layout
            , liveDumpText layout
            , shimText
            ]

    else
        List.concat
            [ shimValues layout
            , shimClosures layout
            , shimText
            ]


{-| THE JS-SIDE VALUE-MODEL TEXT for one layout instance — the seam the V2/J2
row reads (R3): at the 8-byte word it is that cell's tag block; at
`word32Layout` it is the 4-byte word's (the lane that ships).
Exported so the row can assert CONTAINMENT of the record's numbers without
emitting a whole program at w32 (the program path is wave 2's).
-}
valueModelText : RtLayout.ValLayout -> String
valueModelText layout =
    ByteString.join "\n"
        (if RtLayout.isWord32Layout layout then
            shimWord32 layout

         else
            shimValues layout
        )


{-| THE JS-SIDE CLOSURE MODEL for one layout instance — the seam the fold's
Q4 row reads, `valueModelText`'s twin: the closure half of the shim
(`shimClosures`) plus the boundary's box/unbox arms (`boundaryBoxText`), which
is where `$boxVal`/`$unboxVal`/`$closureFn` live.  It is the text the row must
be able to assert on: under the fold a closure's VALUE is a scanned tag-6 cell
built at creation (`$mkClosure`), `$app` roots the cell it was HANDED in slot 0
and resolves it through `$closureFn`, the HANDLE is interned on the site id plus
the captured values (F2), and there is no capture registry — and the val arm
carries NONE of it (`return g`).  Exported for the same reason
`valueModelText` is: the row reads the emitted text without emitting a whole
program at w32.
-}
closureModelText : RtLayout.ValLayout -> String
closureModelText layout =
    ByteString.join "\n" (shimClosures layout ++ boundaryBoxText layout)


shimValues : RtLayout.ValLayout -> List String
shimValues layout =
    -- VAL-REMOVAL V2/J3: the tags are the INSTANCE's, not literals (at
    -- `valLayout` they ARE 5/1/2/10, so the text is byte-identical).
    [ "// ============ values (the val arm's tags over JS values) ============"
    , "// W6: this block is the VALUE MODEL, not runtime behaviour.  A JS half"
    , "// builds its own literals and destructures its own binders with these; every"
    , "// runtime RULE (arithmetic, equality, the text path, aggregates, predicates,"
    , "// the printer) is the wasm module's, reached by $bnd or by the boot."
    , "var $NIL = { t: " ++ ByteString.fromInt layout.tagNil ++ ", e: [] };"
    , "function $mkstr(b) { return { t: " ++ ByteString.fromInt layout.tagString ++ ", b: b }; }"
    , "function $sym(name) { return { t: " ++ ByteString.fromInt layout.tagSymbol ++ ", e: [name] }; }"
    , "function $con(tag, args) { return { t: " ++ ByteString.fromInt layout.tagVector ++ ", e: [$sym(tag)].concat(args) }; }"
    , "function $isTag(v, t) { return v !== null && typeof v === 'object' && v.t === t; }"
    , "// THE CONDITION TEST, one name per value model (J4b): this arm's boolean IS"
    , "// the JS boolean, the word arm's is an immediate word, so the four `if`/`&&`/"
    , "// `||` emission sites ask $cond and never restate the encoding."
    , "function $cond(v) { return v === true; }"
    , "function $not(v) { return !v; }"
    , "// `&&`/`||` ARE LAZY IN JS BUT A BINARY OPERATOR'S RESULT IS A VALUE: this"
    , "// arm's boolean IS the JS boolean, so the canonicalisation is the identity's"
    , "// twin — named, because the word arm's is an IMMEDIATE and the two emission"
    , "// sites ($bool(...) around the ternary) must not restate the encoding."
    , "// VAL-ARM ONLY, and therefore UNREACHABLE text in a live artifact: `shim`"
    , "// emits this block only when the layout is NOT word32, and run.js refuses"
    , "// `QBE_VALREP=val` by name since V3 (VAL-REMOVAL), so no run reaches it."
    , "// It is kept because `valueModelText` exposes this layout to the V2/J2 row"
    , "// and because the val arm is the model the word arm is a compression of."
    , "function $bool(b) { return b ? true : false; }"
    , "function $fst(v) { return v.e[0]; }"
    , "function $snd(v) { return v.e[1]; }"
    , "function $idx(v, i) { return v.e[i]; }"
    , "// Rt.die: the runtime's named-error channel — write stderr, exit 1."
    , "function $die(msg) { process.stderr.write(msg + String.fromCharCode(10)); process.exit(1); }"
    , ""
    ]


{-| THE 4-BYTE WORD'S JS VALUE MODEL (VAL-REMOVAL V2/J3).  A value is a 32-bit
word held EXACTLY in a JS number (no widening at the boundary — the native-host
l-pointer widening is U1c's, not this lane's):

    word & tagMask == 0   an i29 fixnum: the payload is word >> tagBits
    word & tagMask == 1   a heap body address: word & ~tagMask
    ...                   the instance's immediates (nil/true/false/error)

Every number below is the `word32Layout` field: `tagMask` (7), `tagBits` (3, so
`>> 3`), the boolean immediates (`tagTrue`/`tagFalse`), and the ONE boxed-int
word the host's `__box_int` makes (an i32).  NOTHING here runs yet: a PROGRAM at
w32 is refused in `Mid.WasmModule`, so this text is the ported SHAPE the wave-2
work lands against (R3 asserts these constants are the record's).
-}
shimWord32 : RtLayout.ValLayout -> List String
shimWord32 layout =
    [ "// ============ values (the 4-byte WORD over JS numbers) ============"
    , "// A value is ONE 32-bit word in a JS number: an i29 fixnum (word & "
        ++ ByteString.fromInt layout.tagMask
        ++ " == 0, payload = word >> "
        ++ ByteString.fromInt layout.tagBits
        ++ "), or a heap body address | "
        ++ ByteString.fromInt layout.tagMask
        ++ " (body = word & "
        ++ ByteString.fromInt (0 - (layout.tagMask + 1))
        ++ "), or an immediate (nil "
        ++ ByteString.fromInt layout.tagNil
        ++ ", true "
        ++ ByteString.fromInt layout.tagTrue
        ++ ", false "
        ++ ByteString.fromInt layout.tagFalse
        ++ ", error "
        ++ ByteString.fromInt layout.tagError
        ++ ")."
    , "var $TAGMASK = " ++ ByteString.fromInt layout.tagMask ++ ";"
    , "var $TAGBITS = " ++ ByteString.fromInt layout.tagBits ++ ";"
    , "var $NIL = " ++ ByteString.fromInt layout.tagNil ++ ";"
    , "function $isFixnum(w) { return (w & $TAGMASK) === 0; }"
    , "function $fixnum(w) { return w >> $TAGBITS; }"
    , "function $body(w) { return w & " ++ ByteString.fromInt (0 - (layout.tagMask + 1)) ++ "; }"
    , "function $mkfixnum(n) { return n * " ++ ByteString.fromInt (2 ^ layout.tagBits) ++ "; }"
    , "// A fixnum's box IS its word (`__box_int` is the identity at w32), so this is"
    , "// the SCALE and the i29 bound (RtLayout's fixnum range: the low "
        ++ ByteString.fromInt layout.tagBits
        ++ " bits are the tag)."
    , "// OUTSIDE IT an Int is the OTHER word encoding: a code-"
        ++ ByteString.fromInt RtLayout.tagBigInt
        ++ " cell whose body unit 0 is the raw i32 (RtLayout's AREA 4; the shape"
    , "// the boundary probe builds by hand and `__unbox_int` already reads).  The"
    , "// cell is built HERE because the host owns the arena: `__alloc` gives the"
    , "// block, the header is the runtime's own (`Rt.kindHdr`'s packing — the kind"
    , "// code at `heapKindShift`, the scan bit from `heapKindScanned`, class 0),"
    , "// the count word is 1 and the word is `body | heapPtrTag`."
    , "function $boxedInt(n) {"
    , "  if (n >= " ++ ByteString.fromInt (0 - (2 ^ (31 - layout.tagBits))) ++ " && n <= " ++ ByteString.fromInt ((2 ^ (31 - layout.tagBits)) - 1) ++ ") { return $mkfixnum(n); }"
    , "  // GC U1: THE MANAGED HEAP, not the raw one — a code-13 cell is a Value"
    , "  // the walk must step over, so `__allocK` takes it: it answers the BODY"
    , "  // and writes the header (class, kind, scan bit) itself."
    , "  var p = Number($wasmEx.__allocK(BigInt("
        ++ ByteString.fromInt
            ((if RtLayout.heapKindScanned RtLayout.tagBigInt then
                2

              else
                0
             )
                + RtLayout.tagBigInt * (2 ^ layout.heapKindShift)
            )
        ++ "), BigInt("
        ++ ByteString.fromInt layout.wordBytes
        ++ ")));"
    , "  $wasmMem().setInt32(p, n, true);"
    , "  return (p + " ++ ByteString.fromInt (RtLayout.heapPtrTag layout) ++ ") | 0;"
    , "}"
    , "// THE BOUNDARY'S STAGING: the module owns the heap, so a host-built block's"
    , "// words are written into the arena through `__alloc` and the module's own"
    , "// `__box_*` export does the rest (it writes the GC header and tags the word)."
    , "//"
    , "// EVERY WORD GOES THROUGH `$boxVal`, which is the IDENTITY for anything that"
    , "// is already a word and the tag-6 CLOSURE CELL for a JS function: a function"
    , "// handed to `$con` raw is `setInt32(addr, function)` — ECMAScript coerces it"
    , "// to NaN, the store writes 0, and the constructor's element reads back as"
    , "// NIL (MEASURED, the effect rows: `TaskAndThen`'s continuation arrived as 0"
    , "// and the loop died on 'apply of a non-function value')."
    , "// GC U3: THE PAYLOAD ARRAY OF A CONSTRUCTOR IS A JS-SIDE HOLDER the marker"
    , "// cannot see, so `$mkvector` roots it: every element is mirrored into this"
    , "// call's own frame (raw first, so a LATER element's boxing cannot poison an"
    , "// EARLIER one, then the boxed word), and the frame stays up through"
    , "// `__box_vector` — whose own allocation is the last chance to poison the"
    , "// staged words, which live in the C heap and are therefore OUTSIDE every"
    , "// walk (U1's S4)."
    , "// GC U5-TAIL: THE VECTOR STAGING SCRATCH.  `__box_vector` COPIES the element"
    , "// words into the block it allocates, so the array the caller fills is dead"
    , "// the moment the call returns — but it used to be a fresh `__alloc` per"
    , "// vector, i.e. 4*n bytes of the IMMORTAL C heap per Parser/cons/record this"
    , "// program ever builds.  MEASURED as the js self-host door's next wall"
    , "// (`--only '^(nested)$'`, 5.8 s): `__c_cursor` reached the frame region's"
    , "// base (`16853024` of a 16,777,304-byte C heap) and the run died in"
    , "// `osier_out_of_memory`.  ONE buffer, grown to the widest vector seen, is"
    , "// enough: nothing re-enters the host between the fill and the copy."
    , "var $vecScratch = 0;"
    , "var $vecScratchWords = 0;"
    , "function $vecStage(n) {"
    , "  var want = n === 0 ? 1 : n;"
    , "  if (want > $vecScratchWords) {"
    , "    $vecScratch = $wasmEx.__alloc(BigInt(4 * want));"
    , "    $vecScratchWords = want;"
    , "  }"
    , "  return $vecScratch;"
    , "}"
    , "function $mkvector(ws) {"
    , "  var n = ws.length;"
    , "  var ps = [];"
    , "  $rtPush(n);"
    , "  try {"
    , "    var i;"
    , "    for (i = 0; i < n; i = i + 1) { $rtSet(i, ws[i]); }"
    , "    for (i = 0; i < n; i = i + 1) {"
    , "      // `$boxVal` ALLOCATES (the tag-6 closure cell) and an allocation can"
    , "      // `memory.grow`, which DETACHES the view taken before the loop: the"
    , "      // next store is a TypeError on a detached buffer (MEASURED, the"
    , "      // self-hosted compiler at the js lane, compiling a 4-line fixture)."
    , "      // `$wasmMem` rebuilds the view only when the buffer moved."
    , "      ps.push(Number($boxVal(ws[i], 0)));"
    , "      $rtSet(i, ps[i]);"
    , "    }"
    , "    var arr = $vecStage(n);"
    , "    var mv = $wasmMem();"
    , "    for (i = 0; i < n; i = i + 1) { mv.setInt32(Number(arr) + 4 * i, ps[i], true); }"
    , "    return Number($wasmEx.__box_vector(BigInt(n), arr));"
    , "  } finally { $rtPop(); }"
    , "}"
    , "// The bytes are staged NUL-terminated: a word-arm symbol's unit 0 is read as a"
    , "// C string by the runtime, and the length rides unit 1."
    , "function $stageZ(bytes) {"
    , "  var b = new Uint8Array(bytes.length + 1);"
    , "  b.set(bytes);"
    , "  return $wasmStage(b);"
    , "}"
    , "// GC U5-TAIL: STAGED BYTES ARE INTERNED BY CONTENT.  A symbol or string"
    , "// LITERAL is re-evaluated at every execution of its site (`$sym(\"Parser\")`"
    , "// inside a combinator runs once per parse step), and every evaluation used to"
    , "// stage a fresh copy in the IMMORTAL C heap: MEASURED, the js self-host door"
    , "// exhausted the 16,777,304-byte C heap at 5.8 s.  The bytes are immutable"
    , "// (@w32 a string's payload is written once, by its builder), so one copy per"
    , "// distinct content is enough — the CELL is still built per call and is the"
    , "// collector's to reclaim."
    , "var $stageTab = {};"
    , "function $stageI(bytes) {"
    , "  var k = String.fromCharCode.apply(null, bytes);"
    , "  var p = $stageTab[k];"
    , "  if (p === undefined) { p = $stageZ(bytes); $stageTab[k] = p; }"
    , "  return p;"
    , "}"
    , "function $mkstr(b) { return Number($wasmEx.__box_string($stageI(b), BigInt(b.length))); }"
    , "function $sym(name) { var nb = new TextEncoder().encode(name); return Number($wasmEx.__box_symbol($stageI(nb), BigInt(nb.length))); }"
    , "function $con(tag, args) { return $mkvector([$sym(tag)].concat(args)); }"
    , "function $idx(v, i) { return Number($wasmEx.__vec_get(BigInt(v), BigInt(i))); }"
    , "// A FLOAT IS A code-12 CELL at this width (`mkflt`/`fload`), so a JS-side"
    , "// float cannot cross as a number: it is boxed through the module's own"
    , "// `__box_float` (the bits go in as the f64's i64 REINTERPRETATION, which is"
    , "// what every w32 float seat carries).  Emitted at the LITERAL site — a JS"
    , "// `3.5` handed to `$boxVal` is the TypeError this line removes."
    , "function $flt(x) {"
    , "  var d = new DataView(new ArrayBuffer(8));"
    , "  d.setFloat64(0, x, true);"
    , "  return Number($wasmEx.__box_float(d.getBigInt64(0, true)));"
    , "}"
    , "function $fst(v) { return $idx(v, 0); }"
    , "function $snd(v) { return $idx(v, 1); }"
    , "// THE WORD-ARM TAG TEST (`Mid.Qbe.Lower.wordTagIs`), and it is NOT the"
    , "// immediate compare it was: at w32 every heap constructor's tag is the ONE"
    , "// heap tag, so `isTag(v, 10)` (a vector) is the HEADER'S KIND CODE, read"
    , "// through the body address.  Kind 0 is refused BY NAME here - the JS half"
    , "// can say why, so it does (the in-wasm seat traps for want of a message)."
    , "// The immediate row is `RtLayout.wordTagShape`'s: number 0, true "
        ++ ByteString.fromInt (RtLayout.word32Layout.tagTrue)
        ++ ", false "
        ++ ByteString.fromInt (RtLayout.word32Layout.tagFalse)
        ++ ", nil "
        ++ ByteString.fromInt (RtLayout.word32Layout.tagNil)
        ++ ", error "
        ++ ByteString.fromInt (RtLayout.word32Layout.tagError)
        ++ "."
    , "function $kind(w) {"
    , "  var v = $wasmMem();"
    , "  return (v.getInt32($body(w) + " ++ ByteString.fromInt (RtLayout.heapHeaderOffset layout) ++ ", true) >>> "
        ++ ByteString.fromInt layout.heapKindShift
        ++ ") & "
        ++ ByteString.fromInt layout.heapKindMask
        ++ ";"
    , "}"
    , "function $isTag(w, t) {"
    , "  var k = w & $TAGMASK;"
    , "  if (k === " ++ ByteString.fromInt (RtLayout.heapPtrTag layout) ++ ") {"
    , "    var c = $kind(w);"
    , "    if (c === 0) { $die(\"js: word arm: a heap value word whose header KIND code is 0 - a val-arm header or uninitialised memory, not a word-arm object\"); }"
    , "    if (t === " ++ ByteString.fromInt RtLayout.tagNumber ++ ") { return c === " ++ ByteString.fromInt RtLayout.tagBigInt ++ "; }"
    , "    return c === t;"
    , "  }"
    , "  if (t === " ++ ByteString.fromInt RtLayout.tagNumber ++ ") { return k === " ++ ByteString.fromInt RtLayout.tagNumber ++ "; }"
    , "  if (t === " ++ ByteString.fromInt RtLayout.tagBoolean ++ ") { return k === " ++ ByteString.fromInt layout.tagTrue ++ " || k === " ++ ByteString.fromInt layout.tagFalse ++ "; }"
    , "  if (t === " ++ ByteString.fromInt RtLayout.tagNil ++ ") { return k === " ++ ByteString.fromInt layout.tagNil ++ "; }"
    , "  if (t === " ++ ByteString.fromInt RtLayout.tagError ++ ") { return k === " ++ ByteString.fromInt layout.tagError ++ "; }"
    , "  return false;"
    , "}"
    , "// THE CONDITION TEST at this width: TRUE is the `tagTrue` immediate, so the"
    , "// four emission sites ask $cond instead of comparing to the JS `true`."
    , "function $cond(w) { return (w & $TAGMASK) === " ++ ByteString.fromInt layout.tagTrue ++ "; }"
    , "// `&&`/`||`: the JS ternary decides LAZILY, but its answer must be a VALUE"
    , "// word — the two booleans are IMMEDIATES here (`mkbool`'s shape: true = the"
    , "// tagTrue tag, false = tagFalse), never the JS `true`/`false`.  MEASURED:"
    , "// without this, `if True || False then 1 else 3` answered 3 (the ternary's"
    , "// JS `true` reached $cond, and `true & 7` is 1, not the tag)."
    , "function $bool(b) { return b ? " ++ ByteString.fromInt layout.tagTrue ++ " : " ++ ByteString.fromInt layout.tagFalse ++ "; }"
    , "// `!` on a VALUE is the canonical OTHER immediate, not a JS boolean: the"
    , "// runtime's own `mkbool` writes `tagTrue + (w == 0)` and this is its"
    , "// complement (true -> false, false -> true)."
    , "function $not(w) { return $cond(w) ? " ++ ByteString.fromInt layout.tagFalse ++ " : " ++ ByteString.fromInt layout.tagTrue ++ "; }"
    , "// GC U2: a NAMED die under stress is very often the poison being read, so"
    , "// the census goes out beside the message (it prints nothing unarmed)."
    , "function $die(msg) { process.stderr.write(msg + String.fromCharCode(10)); process.exit(1); }"
    , ""
    ]


shimClosures : RtLayout.ValLayout -> List String
shimClosures layout =
    [ "// ============ closures: the elm-compiler crib's F/A idiom ============"
    , "// $app: apply a closure VALUE.  The arity rides on the function object"
    , "// (`.a`): saturated -> call, under-applied -> a partial closure whose arity"
    , "// is what is left, over-applied -> call, then apply the rest."
    , "//"
    , "// THE FOLD (M1): a closure's VALUE is the SCANNED tag-6 cell `$mkClosure`"
    , "// builds (`$fnTab[handle]` is only the code half), so `$app` is handed"
    , "// either a CELL WORD or a plain JS function (a module-level defun, or the"
    , "// `$fnTab` entry a cell resolves to).  Its ROOT SEAT is the cell it was"
    , "// HANDED — slot 0 of this call's frame — so the cell's captured words stay"
    , "// reachable while the callee runs and allocates; the arguments follow in"
    , "// slots 1..n.  A cell is rooted only when this call was handed one: since"
    , "// the intern (F2) a handle names MANY cells, so the cell a function object"
    , "// was once created with is not necessarily the live one, and a stale word"
    , "// fed to the marker is worse than no root at all.  What roots the captures"
    , "// in the function case is the cell the APPLIER holds (a wasm frame slot or"
    , "// the heap object wasm read it from) — and that cell's words are the same"
    , "// ones."
    , "//"
    , "// $mkClosure(g, caps, site): build that cell.  The captures are bound into a"
    , "// TEMPORARY frame across `__box_lambda`'s allocation, which is LOAD-BEARING"
    , "// and not belt-and-braces: frames mirror a function's OWN binders, so a"
    , "// nested Lam's free variable that is the OUTER Lam's capture is in no slot"
    , "// at the inner Lam's creation — the cell this builds is its only root."
    , "//"
    , "// THERE IS NO CAPTURE REGISTRY (M2).  The cell IS the closure's value, so"
    , "// its captures are reachable wherever the closure is: the collector decides"
    , "// their lifetime, not a permanent JS-side seat that can only retain.  At the"
    , "// js self-host door that registry held every parse step ever taken — 30.1 MB"
    , "// of live heap — and M2 deleted it, along with the off-switch that measured"
    , "// what it covered.  What the fold left was one HANDLE per EVALUATION, which"
    , "// is V8's 2^24 Map cap; F2's intern keyed the handle on the site PLUS the"
    , "// captured values, which passed that cap and died on V8's heap at ~3.9 GB"
    , "// (`fns=8,388,694`, 5.78M of them a `Lam` whose capture was a heap word — a"
    , "// new key per ADDRESS).  F2-PROPER is what this text now is: THE HANDLE IS"
    , "// THE SITE, full stop."
    ]
        ++ (if RtLayout.isWord32Layout layout then
                [ "var $cellCount = 0;"
                , "var $siteCount = 0;"
                , "// READ ONCE: the periodic census below runs on every closure creation,"
                , "// and a `process.env` read on that path is ~100 ns x 31M at the door."
                , "var $capDbg = process.env.OSIER_JS_CAPDBG === '1';"
                , "// THE LIVE-SET CENSUS'S SWITCH (LIVE-SET unit), read HERE and not in"
                , "// `liveDumpText`'s block: the exit hook below installs at LOAD time,"
                , "// before a later block's initializer would have run (MEASURED: with"
                , "// the var in the later block the hook saw `undefined` and no dump"
                , "// printed at all on a fixture whose heap never crosses a period)."
                , "var $liveDbg = process.env.OSIER_JS_LIVEDUMP === '1';"
                , "// ============ THE SITE HANDLE (closure-fold F2-PROPER) ============"
                , "// A closure's HANDLE keys on THE SITE ALONE — the number"
                , "// `stampLamSites` stamped into `$mkClosure`'s third argument — so"
                , "// `$fnTab` and `$fnIds` grow with the module's Lam sites (~2,942 at"
                , "// the js self-host door, plus the ONE `$part` site), whatever a"
                , "// closure captures and however many times it is evaluated.  That is"
                , "// the whole of F2-PROPER: the per-evaluation handle is what died on"
                , "// V8's 2^24 Map cap (w755: fns=19,173,963 = 2^24 x 8/7) and then on"
                , "// the V8 heap at ~3.9 GB (w756's intern: fns=8,388,694, lmiss 5.78M"
                , "// a new key per captured ADDRESS)."
                , "//"
                , "// THE ID COMES FROM `$fnIdOf` ONCE PER SITE, never re-derived: the"
                , "// id namespace is `$fnIdOf`'s own, so a site can never collide with a"
                , "// defun's handle, and the id === 6 (mod 8) skip that keeps every"
                , "// `handle + 1` cell word out of the runtime's reserved dead-body tag"
                , "// stays where it is (a site is a consumer of the allocator, not a"
                , "// second one).  The function object it registers is the FIRST"
                , "// evaluation's — and that is sound because the code function is"
                , "// ENV-FREE (F2, Mid.Js.Emit's `emitLam`): it reads its captures out of"
                , "// the cell it is handed, so any evaluation's function is the same code."
                , "var $siteIds = [];"
                , "function $siteHandle(site, g) {"
                , "  var $h = $siteIds[site];"
                , "  if ($h === undefined) {"
                , "    $h = Number($fnIdOf(g));"
                , "    $siteIds[site] = $h;"
                , "    $siteCount = $siteCount + 1;"
                , "  }"
                , "  return $h;"
                , "}"
                , "// ============ THE CELL'S CAPTURES, READ AT APPLY TIME ============"
                , "// The code function is env-free, so a captured id is `$capGet($self,"
                , "// k)`: capture k of the closure's own cell, `$self` being the cell word"
                , "// `$app` hands the callee (slot 0 of its frame, so it is rooted for the"
                , "// whole call).  The three reads below are the cell's four fixed body"
                , "// words plus the capture array `__box_lambda` sized."
                , "function $capGet($c, $i) { return $wasmMem().getInt32($body($c) + 4 * (4 + $i), true); }"
                , "function $capArity($c) { return $wasmMem().getInt32($body($c) + 4, true) >> 3; }"
                , "// THE CAPTURE COUNT, from the allocator's own count word (body - 4),"
                , "// which `__box_lambda` rewrites to `4 + cnt`: the `$part` code reads it"
                , "// to know how many applied arguments its cell carries, because ITS"
                , "// arity is per-instance while its code is per-site.  Body word 3 stays"
                , "// 0 (`Rt.applyPartGo` would read it as an env length) — the count is"
                , "// therefore taken from the header, never from the body."
                , "function $capCount($c) { return $wasmMem().getInt32($body($c) - 4, true) - 4; }"
                , "function $mkClosure(g, caps, site) {"
                , "  var $n = caps.length;"
                , "  var $handle = (site > 0) ? $siteHandle(site, g) : Number($fnIdOf(g));"
                , "  // THE RAW WORDS ARE MIRRORED FIRST: `capturedText` hands numbers (a"
                , "  // number IS its word at this width) and a JS function (a capture that"
                , "  // is a defun) which has yet to be turned into a cell — so every word"
                , "  // is in the frame BEFORE the first conversion can allocate."
                , "  if ($n > 0) {"
                , "    $rtPush($n);"
                , "    var $i;"
                , "    for ($i = 0; $i < $n; $i = $i + 1) { if (typeof caps[$i] === \"number\") { $rtSet($i, caps[$i] | 0); } }"
                , "  }"
                , "  // EVERY CAPTURE, AT ITS OWN INDEX.  F1/F2's heap-words-only"
                , "  // filter is GONE: `$capGet` is POSITIONAL, so filtering would"
                , "  // shift every capture after a dropped fixnum onto the wrong read.  A"
                , "  // fixnum word is a legal Value (tag 0) and costs four bytes; a JS"
                , "  // FUNCTION is converted to its own 0-capture cell (site -1: its"
                , "  // handle is per function object, and a cell word is what every reader"
                , "  // of a closure value accepts)."
                , "  var $cs = [];"
                , "  var $j;"
                , "  for ($j = 0; $j < $n; $j = $j + 1) {"
                , "    var $x = caps[$j];"
                , "    if (typeof $x === \"function\") { $x = $mkClosure($x, [], -1); }"
                , "    $cs.push(typeof $x === \"number\" ? ($x | 0) : 0);"
                , "    if ($n > 0) { $rtSet($j, $cs[$j]); }"
                , "  }"
                , "  var $cell = Number($wasmEx.__box_lambda(BigInt($handle), BigInt(typeof g.a === \"number\" ? g.a : 0), BigInt($n)));"
                , "  $cellCount = $cellCount + 1;"
                , "  if ($capDbg && ($cellCount & 1048575) === 0) { process.stderr.write($censusLine() + String.fromCharCode(10)); }"
                , "  if ($liveDbg && ($cellCount & 65535) === 0) { $liveDump('cells=' + $cellCount); }"
                , "  if ($n > 0) {"
                , "    // THE VIEW IS REFETCHED AFTER THE ALLOCATION: `__box_lambda` can"
                , "    // `memory.grow`, and a view taken before it is detached."
                , "    var $mv = $wasmMem();"
                , "    var $bd = $body($cell);"
                , "    for (var $k = 0; $k < $n; $k = $k + 1) { $mv.setInt32($bd + 4 * (4 + $k), $cs[$k] | 0, true); }"
                , "    $rtPop();"
                , "  }"
                , "  return $cell;"
                , "}"
                , "// THE FOLD'S INSTRUMENT (the registry's 65.9 MB per-registration"
                , "// line went with the registry), under `OSIER_JS_CAPDBG=1`: `fns=` is"
                , "// `$fnTab.length` — the V8-side growth of the handle table, one entry"
                , "// per SITE since F2-PROPER — `cells=` counts the cells `$mkClosure`"
                , "// built (still one per evaluation), and `sites=` the site handles"
                , "// actually allocated.  It is written on `exit` AND every 2^20 cells: a"
                , "// fatal V8 OOM aborts without firing `exit`, so a line-on-exit-only"
                , "// census is ABSENT exactly where the measurement is needed (MEASURED"
                , "// at the door, w755)."
                , "function $censusLine() { return 'fns=' + $fnTab.length + ' cells=' + $cellCount + ' sites=' + $siteCount; }"
                , "if ($capDbg) {"
                , "  process.on('exit', function () { process.stderr.write($censusLine() + String.fromCharCode(10)); });"
                , "}"
                , "// THE LIVE-SET CENSUS'S OWN EXIT SEAT (LIVE-SET unit): the midgc ceiling"
                , "// exits through `Rt.die` -> `rawcall exit(1)` -> the host's `exit` seat,"
                , "// so this dump IS the live set at the death.  Only installed when armed."
                , "// THE C HEAP'S OWN LIVE SET rides the same seat (`$cCensus`), because the"
                , "// rebalance this knob measures is a trade: 12 MiB out of `cHeapBytes` is"
                , "// 12 MiB for the GC ceiling, and the bargain's other side is the C heap's"
                , "// margin, which must be MEASURED at the same instant rather than assumed."
                , "if ($liveDbg) {"
                , "  process.on('exit', function () { $liveDump('exit'); process.stderr.write($cCensus() + String.fromCharCode(10)); });"
                , "}"
                ]

            else
                []
           )
        ++ [ "function $app(f, args) {"
    ]
        ++ (if RtLayout.isWord32Layout layout then
                [ "  // THE CELL, ROOTED FIRST: the word (not the function object) is what"
                , "  // this frame can make reachable, and it is what the callee reads its"
                , "  // captures out of.  A NUMBER is the cell the caller handed over (live:"
                , "  // it came from a mirrored variable, a spill slot or the heap object a"
                , "  // reader loaded it from); a FUNCTION is a defun (or a `$fnTab` entry,"
                , "  // which `$app` is never handed as a function), and `0` is the only"
                , "  // sound answer there — a defun captures nothing."
                , "  var $cell0 = (typeof f === \"function\") ? 0 : Number(f);"
                , "  var $n0 = args.length;"
                , "  $rtPush(1 + $n0);"
                , "  try {"
                , "    $rtSet(0, $cell0);"
                , "    var $i0;"
                , "    for ($i0 = 0; $i0 < $n0; $i0 = $i0 + 1) { $rtSet(1 + $i0, args[$i0]); }"
                ]

            else
                []
           )
        ++ (if RtLayout.isWord32Layout layout then
                -- THE FOLD (M1): a closure that came back out of wasm is the
                -- tag-6 CELL (a word), so the value must be RESOLVED to its code
                -- half before the arity check.  `$closureFn` answers the
                -- `$fnTab` entry for a closure cell, `undefined` for any other
                -- value (which then fails the check below with the old
                -- message), and keeps `$unboxVal`'s named die for a cell whose
                -- handle is not in the table.

                [ "  if (typeof f !== 'function') { var $cf = $closureFn(f); if ($cf !== undefined) { f = $cf; } }" ]

            else
                []
           )
        ++ [ "  if (typeof f !== 'function' || typeof f.a !== 'number') {"
    , "    throw new Error('js: applied a value that is not a closure');"
    , "  }"
           ]
        ++ (if RtLayout.isWord32Layout layout then
                -- F2-PROPER: THE ARITY COMES FROM THE CELL when this call was
                -- handed one.  A `$part`'s arity is per INSTANCE while its code
                -- function is per SITE, so `f.a` (the site's static arity) is the
                -- wrong answer there; the cell carries the truth (body word 1,
                -- written by `__box_lambda` from the arity its builder passed).
                -- The cell is also what the code reads its captures out of, so it
                -- goes in as `$self` — the callee's FIRST parameter.  A plain JS
                -- function (a defun) has no cell and no `$self`: its free names
                -- are module-level.
                [ "  var $ar = ($cell0 === 0) ? f.a : $capArity($cell0);"
                , "  // `$self` GOES TO A SITE'S CODE ONLY: the mark `emitLam`/`$part` set"
                , "  // on their code functions.  A defun's cell names a defun, and a defun"
                , "  // takes its first parameter from slot 0."
                , "  var $self1 = ($cell0 !== 0 && f.$lam === 1) ? $cell0 : 0;"
                , "  if ($n0 === $ar) {"
                , "    if ($self1 !== 0) { args.unshift($self1); }"
                , "    return f.apply(null, args);"
                , "  }"
                , "  if ($n0 < $ar) { return $part(f, args, $cell0, $ar); }"
                , "  return $app(f.apply(null, ($self1 === 0) ? args.slice(0, $ar) : [($self1)].concat(args.slice(0, $ar))), args.slice($ar));"
                ]

            else
                [ "  if (args.length === f.a) { return f.apply(null, args); }"
                , "  if (args.length < f.a) { return $part(f, args); }"
                , "  return $app(f.apply(null, args.slice(0, f.a)), args.slice(f.a));"
                ]
           )
        ++ (if RtLayout.isWord32Layout layout then
                [ "  } finally { $rtPop(); }" ]

            else
                []
           )
        ++ [ "}"
    ]
        ++ (if RtLayout.isWord32Layout layout then
                [ "function $part(f, args, $cellOuter, $ar0) {"
                , "  // THE PARTIAL'S CODE IS PER-SITE TOO (F2-PROPER), so it may not"
                , "  // close over `f`/`args`: capture 0 is the OUTER closure's identity"
                , "  // (`$cellOuter` — the cell THIS apply was handed, still live in slot 0"
                , "  // of the frame above — or, when the callee was a plain defun, its"
                , "  // handle SCALED BY 8: the fixnum encoding, tag 0, so it is a legal"
                , "  // word the walk ignores), and captures 1..n are the applied"
                , "  // arguments, counted from the cell's own allocator count word."
                , "  var g = function($self) {"
                , "    var $n = $capCount($self);"
                , "    var $w0 = $capGet($self, 0);"
                , "    var $as = [];"
                , "    var $i;"
                , "    for ($i = 1; $i < $n; $i = $i + 1) { $as.push($capGet($self, $i)); }"
                , "    var $more = Array.prototype.slice.call(arguments, 1);"
                , "    var $callee = (($w0 & $TAGMASK) === " ++ ByteString.fromInt (RtLayout.heapPtrTag layout) ++ ") ? $w0 : $fnTab[$w0 >> $TAGBITS];"
                , "    return $app($callee, $as.concat($more));"
                , "  };"
                , "  g.$lam = 1;"
                , "  g.a = $ar0 - args.length;"
                , "  return $mkClosure(g, [($cellOuter > 0 ? $cellOuter : (Number($fnIdOf(f)) * 8))].concat(args), " ++ lamSiteMarker ++ ");"
                , "}"
                ]

            else
                [ "function $part(f, args) {"
                , "  var g = function () {"
                , "    var more = Array.prototype.slice.call(arguments);"
                , "    return $app(f, args.concat(more));"
                , "  };"
                , "  g.a = f.a - args.length;"
                , "  return g;"
                , "}"
                ]
           )
        ++ [ ""
    ]







shimText : List String
shimText =
    [ "// ============ the text path: the ONE encoder left ============"
    , "// Rt.strOf/numText/cn/join/substring/charCode/repeat/intern are the wasm"
    , "// module's now (W6b); this is the encoder a JS literal needs — a string"
    , "// literal emits `$mkstr($enc(..))`, the byte-addressed text model."
    , "function $enc(s) { return new TextEncoder().encode(s); }"
    , ""
    ]


-- ============================ THE WASM HOST (W2) ============================
-- The generated JS half of the boundary: it decodes the embedded module,
-- instantiates it SYNCHRONOUSLY (the driver calls the entry at the top level,
-- so the async `instantiate` W1's probe host used would be too late), provides
-- the import seats, and marshals every value through the module's own
-- box/unbox exports.  `$bnd` is the ONE call the emitted tree makes.




{-| THE BOUNDARY'S BOX/UNBOX/BND TEXT, per layout instance (VAL-REMOVAL V2/J4).
At `word32Layout` a JS-side value IS the word, so this half is a conversion and
not a marshalling: `$boxVal`/`$unboxVal` are the word/`BigInt` pair the module's
i64 parameters need, and a heap-built value (string, symbol, cons, vector,
stream) is built by the module's own `__box_*` export, exactly as at the val arm.
-}
boundaryBoxText : RtLayout.ValLayout -> List String
boundaryBoxText layout =
    if RtLayout.isWord32Layout layout then
        [ "// ============ THE BOUNDARY AT w32 (VAL-REMOVAL V2/J4) ============"
        , "// A value on this side IS the word (`shimWord32`): boxing is the word's"
        , "// BigInt form for the module's i64 parameters (the module carries a word in"
        , "// an i64, this emitter's \"a cell pointer is an i64 holding an i32 address\"),"
        , "// and unboxing is its inverse.  Nothing crosses as a cell, so there is no"
        , "// tag to read here and no box arena to reset from this side.  The `__reset`"
        , "// call below stays for the export contract; at this width its body is `end`"
        , "// (the arena is MONOTONE — nothing the host allocates is reclaimed; see the"
        , "// seat in Mid.Wasm.Emit for why and for the 64 MiB ceiling it costs)."
        , "//"
        , "// A FUNCTION IS THE ONE VALUE THAT IS NOT ALREADY A WORD (W32 P3): it crosses"
        , "// as the runtime's own tag-6 closure cell, built by the module's"
        , "// `__box_lambda(handle, arity)` — `handle` is this function's id in `$fnTab`"
        , "// (so a cell that comes back names the SAME function) and the arity is `.a`"
        , "// (the field `$app` reads), which makes the cell always SATURATED on the"
        , "// wasm side.  Before this arm `$bnd` pushed `BigInt(function)` and the"
        , "// process died with a SyntaxError."
        , "// GC U6/M1: A CLOSURE'S CAPTURES RIDE ITS CELL, and under the fold the cell"
        , "// is built at CREATION (`$mkClosure`), not at the crossing: a capture list"
        , "// here only exists for a plain JS function (a module-level defun's, which"
        , "// has none), so the fold is `w.cap` when one was set.  Only HEAP words are"
        , "// folded (a fixnum needs no root, and a captured JS FUNCTION is not a word"
        , "// and has nothing to root)."
        , "function $boxVal(w, fl) {"
        , "  // M1: a NUMBER is the value already — a closure's value IS its cell — so"
        , "  // it crosses unchanged.  A FUNCTION gets a cell here (site -1: a defun's"
        , "  // handle is per function object, already stable, and its captures are"
        , "  // none), so there is no address cached on the function: the cell is"
        , "  // rooted by its uses only (see `$mkClosure`)."
        , "  if (typeof w === \"function\") { return BigInt($mkClosure(w, w.cap || [], -1)); }"
        , "  return BigInt(w);"
        , "}"
        , "function $closureFn(w) {"
        , "  // THE CELL'S CODE HALF: body word 2 is `handle + 1`, and `$fnTab` maps the"
        , "  // handle back to the JS function the cell was built for.  `undefined` for"
        , "  // any value that is not a closure cell, so the caller can keep its own"
        , "  // verdict; a cell whose handle is not in the table dies HERE, with the"
        , "  // sentence the boundary has always used (a runtime-built kind-6 closure's"
        , "  // body 2 is `caps + 1`, not a handle)."
        , "  var $x = Number(w);"
        , "  if (!$isTag($x, " ++ ByteString.fromInt RtLayout.tagLambda ++ ")) { return undefined; }"
        , "  var $h = Number($wasmEx.__unbox_lambda(BigInt($x)));"
        , "  var $f = $fnTab[$h];"
        , "  if (typeof $f !== \"function\") { $die(\"js: wasm boundary: a closure cell carries handle \" + $h + \", which is not in this host's table (a tag-6 cell built in wasm)\"); }"
        , "  return $f;"
        , "}"
        , "function $unboxVal(w) {"
        , "  // M1: the closure comes back as the SAME WORD that went in — the cell —"
        , "  // and `$app` resolves it to its code half on the apply.  The existence"
        , "  // check stays HERE, at the boundary, so a cell built by wasm that names no"
        , "  // host function still dies with the same sentence at the same moment"
        , "  // rather than silently later."
        , "  var x = Number(w);"
        , "  if ($isTag(x, " ++ ByteString.fromInt RtLayout.tagLambda ++ ")) { $closureFn(x); }"
        , "  return x;"
        , "}"
        , "function $bnd(key, args, floats) {"
        , "  var f = $wasmEx[key];"
        , "  if (typeof f !== \"function\") {"
        , "    $die(\"js: wasm boundary: the emitted module does not export \" + key);"
        , "  }"
        , "  var n = args.length;"
        , "  var ps = [];"
        , "  // GC U3: THE ARGUMENT ARRAY IS A JS-SIDE HOLDER the marker cannot see."
        , "  // Every argument is mirrored into this call's own frame BEFORE the first"
        , "  // allocation (boxing a FUNCTION builds a tag-6 cell), then replaced by the"
        , "  // BOXED word as each one is boxed, so an argument already boxed survives"
        , "  // the next one's allocation and an argument not yet boxed survives it too."
        , "  $rtPush(n);"
        , "  try {"
        , "    var i;"
        , "    for (i = 0; i < n; i = i + 1) { $rtSet(i, args[i]); }"
        , "    for (i = 0; i < n; i = i + 1) {"
        , "      ps.push($boxVal(args[i], floats === undefined ? 0 : floats[i]));"
        , "      $rtSet(i, Number(ps[i]));"
        , "    }"
        , "    var out = $unboxVal(f.apply(null, ps));"
        , "    $wasmEx.__reset();"
        , "    return out;"
        , "  } finally { $rtPop(); }"
        , "}"
        , ""
        ]

    else
        [
     "// BOXING: a JS-native osier value -> a :val cell in the wasm heap, through the"
    , "// module's OWN __box_* exports (the wasm side owns the heap)."
    , "// Int and Float are ONE JS type, so the tag cannot be read off the value:"
    , "// `fl` is the CHECKER's answer for this position, passed by the emit site"
    , "// that knows it (see `Mid.Js.Emit`'s FloatFacts / FloatShape):"
    , "//   `1` a Float, `0` not one (the recorded F1 rule: an INTEGRAL number boxes"
    , "// as an Int, so a float the oracle cannot see still prints without `.0`),"
    , "//   `{c: [h, t]}` a cons CHAIN whose head/tail carry those shapes, where the"
    , "// marker `\"s\"` means \"the same shape as the container that holds me\" (a"
    , "// list is self-similar, so its tail re-uses this descriptor),"
    , "//   `{e: s}` a vector whose elements all carry `s`."
    , "function $boxVal(v, fl) {"
    , "  if (v === true) { return $wasmEx.__box_bool(1n); }"
    , "  if (v === false) { return $wasmEx.__box_bool(0n); }"
    , "  if (typeof v === \"number\") {"
    , "    if (fl !== 1 && Number.isInteger(v) && Math.abs(v) <= 9007199254740992) { return $wasmEx.__box_int(BigInt(v)); }"
    , "    return $wasmEx.__box_float($wasmF64Bits(v));"
    , "  }"
    , "  if (typeof v === \"string\") { var sb = $enc(v); return $wasmEx.__box_string($wasmStage(sb), BigInt(sb.length)); }"
    , "  if (typeof v === \"function\") {"
    , "    // W7d/W8e: a closure crosses as the runtime's tag-6 cell — a descriptor"
    , "    // with the host marker where a code pointer goes, the ARITY (so"
    , "    // `Rt.apply-at` sees a saturated closure), and a HANDLE into the host"
    , "    // table above in the captures word.  The arity is the function's own"
    , "    // `.a` (the same field `$app` reads), so a cell that comes back names"
    , "    // the SAME function and an apply from wasm lands in `__host_call`."
    , "    return $wasmEx.__box_lambda($fnIdOf(v), BigInt(typeof v.a === \"number\" ? v.a : 0));"
    , "  }"
    , "  if (v === null || typeof v !== \"object\") { $die(\"js: wasm boundary: cannot box a \" + typeof v); }"
    , "  if (v.t === " ++ ByteString.fromInt layout.tagString ++ ") { return $wasmEx.__box_string($wasmStage(v.b), BigInt(v.b.length)); }"
    , "  if (v.t === " ++ ByteString.fromInt layout.tagSymbol ++ ") { var nb = $enc(v.e[0]); return $wasmEx.__box_symbol($wasmStage(nb), BigInt(nb.length)); }"
    , "  if (v.t === " ++ ByteString.fromInt layout.tagCons ++ ") {"
    , "    // R1: a cons CHAIN is boxed with its element shapes, not untyped.  The"
    , "    // head takes `h`; the tail takes `t` — and `t === \"s\"` is resolved"
    , "    // HERE, against the descriptor this cell was boxed with, which is what"
    , "    // carries a list's shape down its whole spine."
    , "    var fc = (fl !== null && typeof fl === \"object\" && fl.c !== undefined) ? fl.c : null;"
    , "    var fh = fc === null ? 0 : fc[0];"
    , "    var ft = fc === null ? 0 : (fc[1] === \"s\" ? fl : fc[1]);"
    , "    return $wasmEx.__box_cons($boxVal(v.e[0], fh), $boxVal(v.e[1], ft));"
    , "  }"
    , "  if (v.t === " ++ ByteString.fromInt layout.tagNil ++ ") { return $wasmEx.__box_nil(); }"
    , "  if (v.t === " ++ ByteString.fromInt layout.tagStream ++ ") {"
    , "    // W7c: a STREAM (`open`'s result, `readByte`'s argument).  Its payload"
    , "    // words are RAW (fd, flags), not pointers, so the cell carries the two"
    , "    // words and the host keeps the pair opaquely — no JS code inspects a"
    , "    // stream, because every stream prim is a served seat."
    , "    return $wasmEx.__box_stream(BigInt(v.e[0]), BigInt(v.e[1]));"
    , "  }"
    , "  if (v.t === " ++ ByteString.fromInt layout.tagVector ++ ") {"
    , "    var n = v.e.length;"
    , "    var ps = [];"
    , "    var fe = (fl !== null && typeof fl === \"object\" && fl.e !== undefined) ? fl.e : 0;"
    , "    for (var i = 0; i < n; i = i + 1) { ps.push($boxVal(v.e[i], fe)); }"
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
    , "  if (tag === " ++ ByteString.fromInt layout.tagNumber ++ ") { return Number($wasmEx.__unbox_int(p)); }"
    , "  if (tag === " ++ ByteString.fromInt layout.tagFloat ++ ") { return $wasmBitsF64($wasmEx.__unbox_float(p)); }"
    , "  if (tag === " ++ ByteString.fromInt layout.tagBoolean ++ ") { return Number($wasmEx.__unbox_bool(p)) !== 0; }"
    , "  if (tag === " ++ ByteString.fromInt layout.tagString ++ ") { return { t: " ++ ByteString.fromInt layout.tagString ++ ", b: $wasmRead($wasmEx.__unbox_data(p), $wasmEx.__unbox_len(p)) }; }"
    , "  if (tag === " ++ ByteString.fromInt layout.tagSymbol ++ ") {"
    , "    // W7c: A SYMBOL'S BODY IS A C STRING, NOT A (pointer, length) PAIR.  The"
    , "    // val arm's `Rt.intern` builds `mkval(2, cstrPointer)` — payload word 0"
    , "    // is the NUL-terminated name and word 1 is UNWRITTEN — so the length"
    , "    // this arm used to read was whatever the allocator left there (MEASURED:"
    , "    // `glob`'s result carries `intern \"string\"`/`intern \"cons\"` symbols,"
    , "    // and the old arm asked for a typed array of a garbage length).  The"
    , "    // name is walked to its NUL and decoded as UTF-8, which is the inverse"
    , "    // of `$boxVal`'s `$enc(v.e[0])`."
    , "    return { t: 2, e: [$cstr($wasmEx.__unbox_data(p))] };"
    , "  }"
    , "  if (tag === " ++ ByteString.fromInt layout.tagCons ++ ") { return { t: " ++ ByteString.fromInt layout.tagCons ++ ", e: [$unboxVal($wasmEx.__vec_get(p, 0n)), $unboxVal($wasmEx.__vec_get(p, 1n))] }; }"
    , "  if (tag === " ++ ByteString.fromInt layout.tagNil ++ ") { return $NIL; }"
    , "  if (tag === " ++ ByteString.fromInt layout.tagStream ++ ") {"
    , "    // W7c: the STREAM arm (see `$boxVal`'s).  Payload word 0 is the fd (or"
    , "    // the string-stream index) and word 1 the packed flags word the runtime"
    , "    // tests with `payload(stream, 1) > 1`.  BOTH are RAW words, so they are"
    , "    // read with the payload-word accessors — `__vec_get` is the VECTOR"
    , "    // accessor and treats payload word 0 as a body POINTER, which a stream's"
    , "    // fd is not (MEASURED: it answered the fd plus the stride)."
    , "    return { t: 11, e: [Number($wasmEx.__unbox_data(p)), Number($wasmEx.__unbox_len(p))] };"
    , "  }"
    , "  if (tag === " ++ ByteString.fromInt layout.tagVector ++ ") {"
    , "    var n = Number($wasmEx.__unbox_len(p));"
    , "    var out = [];"
    , "    for (var i = 0; i < n; i = i + 1) { out.push($unboxVal($wasmEx.__vec_get(p, BigInt(i)))); }"
    , "    return { t: 10, e: out };"
    , "  }"
    , "  if (tag === " ++ ByteString.fromInt layout.tagLambda ++ ") {"
    , "    // W7d: THE CLOSURE HANDLE.  The cell names a function this host put in"
    , "    // the table, so the value that comes back is that same function —"
    , "    // callable on this side (`$app`), and identical to the one that went"
    , "    // in.  An id the table does not have is a tag-6 cell nothing here"
    , "    // built, and it is named rather than passed off as a closure."
    , "    var hid = Number($wasmEx.__unbox_lambda(p));"
    , "    var hfn = $fnTab[hid];"
    , "    if (typeof hfn !== \"function\") { $die(\"js: wasm boundary: a closure cell carries handle \" + hid + \", which is not in this host's table (a tag-6 cell built in wasm)\"); }"
    , "    return hfn;"
    , "  }"
    , "  $die(\"js: wasm boundary: cannot unbox value tag \" + tag);"
    , "}"
    , "// THE BOUNDARY CALL: box every argument, call the export, unbox, reset."
    , "// The BOXING IS HERE, not at the call site, because this is the one place"
    , "// with the per-argument `floats` shapes.  The `__reset` below is a NO-OP at"
    , "// this width (the wasm arena is MONOTONE — see its seat in Mid.Wasm.Emit),"
    , "// so no box is reclaimed and a box the callee STORES outlives the call; the"
    , "// old \"a later argument's boxes would free an earlier one\" hazard is gone."
    , "// `floats` is the CHECKER's per-argument"
    , "// answer (`1` = Float, `{c: …}` = a cons chain's element shapes, `0`/absent"
    , "// = the F1 rule) and it is the only part of the tag this call cannot work"
    , "// out for itself."
    , "function $bnd(key, args, floats) {"
    , "  var f = $wasmEx[key];"
    , "  if (typeof f !== \"function\") {"
    , "    $die(\"js: wasm boundary: the emitted module does not export \" + key);"
    , "  }"
    , "  var ps = [];"
    , "  for (var i = 0; i < args.length; i = i + 1) { ps.push($boxVal(args[i], floats === undefined ? 0 : floats[i])); }"
    , "  var out = $unboxVal(f.apply(null, ps));"
    , "  $wasmEx.__reset();"
    , "  return out;"
    , "}"
        ]


{-| GC U2: `OSIER_JS_GC_STRESS=1` — THE STRESS COLLECTOR'S HOST HALF.

The collector itself runs in wasm (`Mid.Wasm.Emit`'s stress section): it marks
from the roots the lane HAS today, poisons every block it cannot reach, and
records what it saw in the module's own globals.  This seat does the two things
wasm cannot do for itself: ARM the lane before the module boots (the knob is the
host's, and the wasm side has no `getenv` to read it with) and PRINT the census
(the module has no printer that is always in reach — a fixture's artifact need
not import `write`).

WHY A CENSUS AND NOT A PASS/FAIL.  U2 has no root sets on either side of the
boundary (the wasm-side frames are the plan's U2 remainder, the JS-side spill is
U3), so under stress almost every live block is unreachable BY CONSTRUCTION.  The
line is the report the next unit needs: which block the collector poisoned first
`(first@kind)`, how many of the heap's blocks the roots reached, and how many
roots and frames the walk actually had.  `frames=0` is the load-bearing number —
this arm emits no frame blocks at all.
-}
gcStressText : List String
gcStressText =
    [ "// ============ GC U2: THE STRESS COLLECTOR'S CENSUS (OSIER_JS_GC_STRESS) ============"
    , "// `__gc_stress_stats(k)`: 0 map base, 1 blocks walked, 2 marked, 3 poisoned (the"
    , "// last collect), 4 words poisoned (last collect), 5 the first poisoned block,"
    , "// 6 that block's KIND code, 7 collects run, 8 roots offered, 9 frames walked,"
    , "// 10 blocks poisoned in total, 11 the armed flag."
    , "function $gcStats($k) {"
    , "  if (typeof $wasmEx.__gc_stress_stats !== \"function\") { return 0; }"
    , "  return Number($wasmEx.__gc_stress_stats(BigInt($k)));"
    , "}"
    , "function $gcCensus($where) {"
    , "  if (process.env.OSIER_JS_GC_STRESS !== '1' && process.env.OSIER_JS_GC_STRESS !== '2') { return; }"
    , "  // GC U3: MODE 2 is the DOOR's mode — the map is armed so every block start"
    , "  // is recorded, no allocation collects, and ONE collect runs here, at the"
    , "  // census.  That is the only affordable way to measure the live fraction of"
    , "  // a 1.5 M-block heap: a collect at every allocation (mode 1) is the"
    , "  // fixture-scale instrument U2 built."
    , "  if (process.env.OSIER_JS_GC_STRESS === '2' && typeof $wasmEx.__gc_stress_once === \"function\") { $wasmEx.__gc_stress_once(); }"
    , "  process.stderr.write(\"gc stress: \" + $where"
    , "    + \" collects=\" + $gcStats(7)"
    , "    + \" blocks=\" + $gcStats(1)"
    , "    + \" marked=\" + $gcStats(2)"
    , "    + \" poisoned=\" + $gcStats(3)"
    , "    + \" words=\" + $gcStats(4)"
    , "    + \" first=\" + $gcStats(5) + \"@kind\" + $gcStats(6)"
    , "    + \" roots=\" + $gcStats(8)"
    , "    + \" frames=\" + $gcStats(9)"
    , "    + \" total=\" + $gcStats(10)"
    , "    + \" map=\" + $gcStats(0)"
    , "    + String.fromCharCode(10));"
    , "}"
    , "// ARMING: before the module boots, so every block it allocates carries a"
    , "// block-start bit in the map.  A module that does not export the seat (the"
    , "// wasm2js sidecar of an older artifact) leaves the lane OFF rather than"
    , "// half-armed."
    , "if ((process.env.OSIER_JS_GC_STRESS === '1' || process.env.OSIER_JS_GC_STRESS === '2') && typeof $wasmEx.__gc_stress === \"function\") {"
    , "  $wasmEx.__gc_stress(process.env.OSIER_JS_GC_STRESS === '2' ? 2n : 1n);"
    , "}"
    ]


{-| GC U1: `OSIER_JS_HEAPCHECK=1` — THE WALK.  One linear pass over
`[gcBase, gcCursor)`: each block's header names its own CLASS, the class names
its BYTE SIZE, and the next block starts exactly there.  A walk that cannot
land on the cursor is the loud statement that an allocation site did not go
through `__allocK` (or wrote a header the allocator's ladder cannot name), and
it names the address it lost.

THE CLASS LADDER IS `Rt.gcAlloc`'s (`total = 2 + count` value words,
`(total + 7) >>> 3` below 4096 words, `512 + ((total - 1) >>> 12)` above) and
the byte size is the one `__allocK` allocates by: 8 value words a class below
the page ladder, 4096-word granules above it.  This seat and that body must
agree, which is why both spell the same two expressions and
`Mid.Wasm.Emit.allocKBody` is where the wasm side states them.

WHY STDERR: stdout is the PROGRAM's, pinned byte for byte by the gate's
goldens; a diagnostic that moved it would fail every `jsrun` row it was meant to
help.  Nothing prints unless the knob is set.

WHAT IT IS NOT, SAID PLAINLY: a CENSUS, not a reachable set.  U1 has no root
sets (the wasm-side frames are U2's, the JS-side frames U3's), so "reachable" is
a word this unit cannot earn: the walk reports every block the heap holds and
every byte between the region's base and its cursor.
-}
heapCheckText : RtLayout.ValLayout -> List String
heapCheckText layout =
    let
        wb =
            layout.wordBytes
    in
    [ "// ============ GC U1: THE HEAP WALK (OSIER_JS_HEAPCHECK) ============"
    , "function $heapCheck($where) {"
    , "  if (process.env.OSIER_JS_HEAPCHECK !== '1') { return; }"
    , "  var $base = Number($wasmEx.__gc_base());"
    , "  var $cur = Number($wasmEx.__gc_cursor());"
    , "  var $cbase = Number($wasmEx.__c_base());"
    , "  var $ccur = Number($wasmEx.__c_cursor());"
    , "  var $off = $base;"
    , "  var $blocks = 0;"
    , "  function $bad($why) {"
    , "    process.stderr.write(\"heap walk: \" + $why + \" at \" + $off + \" (block \" + $blocks"
    , "      + \", region [\" + $base + \",\" + $cur + \"))\" + String.fromCharCode(10));"
    , "    process.exit(1);"
    , "  }"
    , "  while ($off < $cur) {"
    , "    var $v = $wasmMem();"
    , "    var $hdr = $v.getInt32($off, true);"
    , "    var $cls = ($hdr >>> 2) & 4194303;"
    , "    if ($cls < 1) { $bad(\"class 0 (a header nothing wrote)\"); }"
    , "    var $size = $cls <= 512 ? $cls * "
        ++ ByteString.fromInt (8 * wb)
        ++ " : (4096 + ($cls - 512) * 4096) * "
        ++ ByteString.fromInt wb
        ++ ";"
    , "    if ($off + $size > $cur) { $bad(\"off by \" + ($off + $size - $cur)); }"
    , "    $off = $off + $size;"
    , "    $blocks = $blocks + 1;"
    , "  }"
    , "  process.stderr.write(\"heap: \" + $blocks + \" blocks \" + ($cur - $base) + \" bytes, walk OK\""
    , "    + \"; c-heap \" + ($ccur - $cbase) + \" bytes in [\" + $cbase + \",\" + $ccur + \")\""
    , "    + \"; gc region [\" + $base + \",\" + $cur + \") (\" + $where + \")\""
    , "    + String.fromCharCode(10));"
    , "}"
    ]


{-| LIVE-SET unit: `OSIER_JS_LIVEDUMP=1` — THE LIVE CENSUS, ON U1's WALK.

THE QUESTION IT ANSWERS.  The js self-host door's last six collects (w758,
QBE_MIDGC_STATS) show `mark=` climbing 82k -> 680k blocks while `freed=` falls
663k -> 66k at a CONSTANT `swept=`, i.e. a heap 95% LIVE at the death.  A live
set that big is either a genuine working-set burst (the emit side holds the
program it is building) or RETENTION (something holds dead cells).  `mark=`
alone cannot tell them apart: it is a COUNT.  This census is the COMPOSITION —
live blocks per object KIND (the header's bits 24..27, runtime-alloc.mid's
KIND-CONTRACT: 1 string, 2 symbol, 4 cons, 6 lambda, 8 prim, 9 error, 10
vector, 11 stream, 12 float, 13 bigint, 14 record) with their byte totals,
plus a bounded sample of retained bodies per kind.

WHERE IT LOOKS, AND WHY THAT IS THE LAST COLLECT'S VERDICT.  The LIVE/DEAD
question is the block map's (region slot 25, glob word 45): `Rt.gcSweep` sets a
freed block's granule byte to 2 and `Rt.gcAllocGo`'s pop sets it back to 1, so
`[heapStart, cursor)` walked with that byte reports EXACTLY the last sweep's
verdict — unlike the header mark bit, which the sweep CLEARS as it walks
(`vstore(cursorW, -2, flags - 1)`), so a quiescent heap has no marked block at
all.  The walk itself is U1's (`heapCheckText`'s ladder: header -> class ->
size -> next), and its bounds and the block map come from the emitter's OWN
published layout words (`Mid.Wasm.Emit`'s gc-layout segment, glob words 40+k at
`cells + 8 + 8k`), never from a second derivation in JavaScript.

WHEN IT RUNS (the seats are the closure census's): every 2^16 closure
evaluations, and on `exit` — which the midgc ceiling DOES reach, because
`Rt.die` exits through `rawcall exit(1)` and the host's `exit` seat is
`process.exit` (MEASURED at the door: w756's V8 OOM fires no `exit` event, but
w758's death does).  So the last dump of a door run is the live set AT THE
DEATH, and the periodic lines before it are the trajectory.

COST WHEN ARMED: one pass over the heap per seat (the door's heap is ~715k
blocks, ~30 ms in JS), and the sample lines are printed only once the heap is
at least half live — the state the question is about.  DISARMED (the default)
the seats are one string compare and nothing else, and nothing prints.
-}
liveDumpText : RtLayout.ValLayout -> List String
liveDumpText layout =
    let
        wb =
            ByteString.fromInt layout.wordBytes

        kindName k =
            case k of
                1 ->
                    "string"

                2 ->
                    "symbol"

                4 ->
                    "cons"

                6 ->
                    "lambda"

                8 ->
                    "prim"

                9 ->
                    "error"

                10 ->
                    "vector"

                11 ->
                    "stream"

                12 ->
                    "float"

                13 ->
                    "bigint"

                14 ->
                    "record"

                _ ->
                    "k" ++ ByteString.fromInt k

        kindNames =
            ByteString.join ","
                (List.map (\k -> jsString (kindName k)) (List.range 0 15))
    in
    [ "// ============ LIVE-SET: THE LIVE CENSUS ON U1's WALK (OSIER_JS_LIVEDUMP) ============"
    , "// ARMED ONCE (`$liveDbg`, read in `shimClosures`'s block so the exit hook"
    , "// below can see it at load time).  An unarmed run pays one compare per"
    , "// 2^16 closures and nothing else."
    , "var $liveKinds = [" ++ kindNames ++ "];"
    , "// A BOUNDED C STRING: at most 24 bytes, stopped by the NUL, non-printables"
    , "// as '?', and an address outside the memory answers the empty string.  The"
    , "// census reads WORDS IT DID NOT WRITE, so no unbounded walk is allowed here."
    , "function $liveStr($a) {"
    , "  var $v = $wasmMem();"
    , "  if (!($a > 0) || $a >= $v.byteLength) { return \"\"; }"
    , "  var $s = \"\";"
    , "  var $i;"
    , "  for ($i = 0; $i < 24; $i = $i + 1) {"
    , "    var $b = $v.getUint8($a + $i);"
    , "    if ($b === 0) { break; }"
    , "    $s = $s + ($b >= 32 && $b < 127 ? String.fromCharCode($b) : \"?\");"
    , "  }"
    , "  return $s;"
    , "}"
    , "// ONE RETAINED BODY, as the words that identify it per kind: a closure's"
    , "// [desc, arity<<3, handle+1, 0] (`Mid.Js.Emit`'s `$mkClosure` body), a"
    , "// record's names base (its LAST body word, `Rt.allocRecord`) and the first"
    , "// two field NAMES behind it, a string's/symbol's inline bytes."
    , "function $liveSample($off, $kind, $cnt, $g) {"
    , "  var $w = " ++ wb ++ ";"
    , "  var $t = 'k' + $kind + '(' + $liveKinds[$kind] + ') n=' + $cnt + ' w=[';"
    , "  var $i;"
    , "  for ($i = 0; $i < 4; $i = $i + 1) { $t = $t + ($i > 0 ? ' ' : '') + ($g.getInt32($off + $i * $w, true) >>> 0); }"
    , "  $t = $t + ']';"
    , "  if ($kind === 1 || $kind === 2) { $t = $t + ' s=\"' + $liveStr($g.getInt32($off, true)) + '\"'; }"
    , "  if ($kind === 6) { $t = $t + ' arity=' + ($g.getInt32($off + $w, true) >> 3) + ' handle=' + ($g.getInt32($off + 2 * $w, true) - 1); }"
    , "  if ($kind === 14 && $cnt >= 2) {"
    , "    var $nb = $g.getInt32($off + ($cnt - 1) * $w, true);"
    , "    $t = $t + ' names=\"' + $liveStr($g.getInt32($nb, true)) + ',' + $liveStr($g.getInt32($nb + $w, true)) + '\"';"
    , "  }"
    , "  return $t;"
    , "}"
    , "function $liveDump($where) {"
    , "  if (!$liveDbg) { return; }"
    , "  var $g = $wasmMem();"
    , "  var $w = " ++ wb ++ ";"
    , "  // THE EMITTER'S PUBLISHED LAYOUT (`Mid.Wasm.Emit`'s gc-layout segment at"
    , "  // glob word 40, 8-byte words, base `cells + 8`): 40 base, 41 heapStart,"
    , "  // 42 heapEnd, 43 capEnd, 44 classTab, 45 bmPtr."
    , "  var $cells = Number($hostCells()) + 8;"
    , "  var $region = Number($g.getBigInt64($cells + 8 * 40, true));"
    , "  var $base = Number($g.getBigInt64($cells + 8 * 41, true));"
    , "  var $capEnd = Number($g.getBigInt64($cells + 8 * 43, true));"
    , "  var $bm = Number($g.getBigInt64($cells + 8 * 45, true));"
    , "  // THE BUMP CURSOR: `Region` slot 3 (runtime.mid's layout table — the same"
    , "  // slot `Rt.gcSweep` reads as `region->cursor`).  THE STRUCT'S `word`"
    , "  // FIELDS ARE 8 BYTES AT EVERY VALUE WIDTH, not `layout.wordBytes`: MEASURED"
    , "  // on a w32 artifact, slot 0 reads 331941693251 (the MIDGC magic, which"
    , "  // cannot fit in four bytes), slot 2 reads glob word 41 and slot 3 reads the"
    , "  // sweep's own cursor.  A 4-byte read answers 0 here and the dump is empty,"
    , "  // which is how this stride was found."
    , "  var $cur = Number($g.getBigInt64($region + 8 * 3, true));"
    , "  // NO REGION, OR NO ALLOCATION YET: silent.  The driver's PARENT process (it"
    , "  // re-execs itself with `--stack-size`) instantiates the module and never"
    , "  // boots it, so its region word is published and its cursor is still 0 — a"
    , "  // dump there would be a line about a heap nothing has used."
    , "  if ($region === 0 || $cur === 0) { return; }"
    , "  var $n = [];"
    , "  var $b = [];"
    , "  var $smp = [];"
    , "  var $off = $base;"
    , "  var $blocks = 0;"
    , "  var $live = 0;"
    , "  var $liveB = 0;"
    , "  var $dead = 0;"
    , "  var $badAt = -1;"
    , "  if (!($base > 0) || !($cur >= $base) || !($cur <= $capEnd) || !($bm > 0)) {"
    , "    process.stderr.write('livedump: ' + $where + ' NO LAYOUT (region=' + $region + ' base=' + $base + ' cur=' + $cur + ' capEnd=' + $capEnd + ' bm=' + $bm + ')' + String.fromCharCode(10));"
    , "    return;"
    , "  }"
    , "  while ($off < $cur) {"
    , "    // THE HEADER IS THE TWO VALUE WORDS *BELOW* THE BODY (`Rt.gcAlloc`'s"
    , "    // `vstore(cursor, -2, hdrW)` / `vstore(cursor, -1, countW)`): flags at"
    , "    // `off - 2w`, the allocator's count at `off - w`."
    , "    var $hdr = $g.getInt32($off - 2 * $w, true);"
    , "    var $cls = ($hdr >>> 2) & 4194303;"
    , "    if ($cls < 1) { $badAt = $off; break; }"
    , "    var $size = $cls <= 512 ? $cls * 8 * $w : (4096 + ($cls - 512) * 4096) * $w;"
    , "    var $kind = ($hdr >>> 24) & 15;"
    , "    // THE BLOCK MAP'S GRANULE INDEX, spelled exactly as `Rt.gcAlloc` writes"
    , "    // it: `((off) >> 3) / VALBYTES`."
    , "    var $state = $g.getUint8($bm + Math.floor(Math.floor(($off - $base) / 8) / $w));"
    , "    $blocks = $blocks + 1;"
    , "    if ($state === 1) {"
    , "      $live = $live + 1;"
    , "      $liveB = $liveB + $size;"
    , "      $n[$kind] = ($n[$kind] || 0) + 1;"
    , "      $b[$kind] = ($b[$kind] || 0) + $size;"
    , "      if ($smp[$kind] === undefined) { $smp[$kind] = []; }"
    , "      if ($smp[$kind].length < 2) { $smp[$kind].push($liveSample($off, $kind, $g.getInt32($off - $w, true) >>> 0, $g)); }"
    , "    } else {"
    , "      $dead = $dead + 1;"
    , "    }"
    , "    $off = $off + $size;"
    , "  }"
    , "  var $hist = '';"
    , "  var $k;"
    , "  for ($k = 0; $k < 16; $k = $k + 1) {"
    , "    if ($n[$k] !== undefined && $n[$k] > 0) { $hist = $hist + ($hist === '' ? '' : ' ') + $liveKinds[$k] + '=' + $n[$k] + '/' + $b[$k] + 'B'; }"
    , "  }"
    , "  process.stderr.write('livedump: ' + $where"
    , "    + ' blocks=' + $blocks"
    , "    + ' heap=[' + $base + ',' + $cur + ') bytes=' + ($cur - $base)"
    , "    + ' live=' + $live + ' liveB=' + $liveB + ' dead=' + $dead"
    , "    + ' walkOK=' + (($off === $cur && $badAt < 0) ? 1 : 0)"
    , "    + ($badAt < 0 ? '' : ' BADHDR@' + $badAt)"
    , "    + ' hist: ' + $hist + String.fromCharCode(10));"
    , "  // THE BODIES, once the heap is at least half live — the state this census"
    , "  // exists for.  Two per kind, sixteen kinds at most.  (Captured on the walk,"
    , "  // printed only here, so the BIAS of the capture is independent of when the"
    , "  // printing would have been interesting.)"
    , "  if ($live * 2 >= $blocks) {"
    , "    for ($k = 0; $k < 16; $k = $k + 1) {"
    , "      if ($smp[$k] !== undefined) {"
    , "        var $j;"
    , "        for ($j = 0; $j < $smp[$k].length; $j = $j + 1) { process.stderr.write('livedump: sample ' + $smp[$k][$j] + String.fromCharCode(10)); }"
    , "      }"
    , "    }"
    , "  }"
    , "}"
    ]


{-| GC U3: THE JS-SIDE FRAME'S HOST HALF — the chain the wasm collector walks.

THE CONTRACT IS THE RUNTIME'S OWN (runtime.mid's `gcMarkRoots`, the shape
`Mid.Wasm.Emit`'s `stressCollectBody` reads at the globals block's word 1):
a frame block is `{live@0, next@8, wm@16}` and `live` VALUE SLOTS at +24, at
the RUNTIME's 8-byte stride (`wordWidth` — the glob block's own word, not the
4-byte value word; MEASURED by U2 and restated in the collector's comment).  So
this text writes 32-bit values at 8-byte strides and never assumes the two
strides agree.

THE REGION IS THE ONE U1 RESERVED for it (`frameBase` .. `+frameRegionBytes`,
read through `__fr_base`/`__fr_end`): a bump that is LIFO by construction
(`$rtPush` records the cursor it found, `$rtPop` puts it back), so the arena's
requirement is the PEAK DEPTH, not the call count — and a frame that would run
past the region's end is a NAMED die that says the depth and the slot count,
which is what a reader needs to size it.

WHAT THE MARKER DOES WITH IT: `scanWords` marks every one of the `live` slots as
a Value (mode 0 — tag 1 is a heap body, everything else names nothing).  A slot
therefore has to hold a WORD, and it always does at this width: a JS-side value
IS the word (`shimWord32`), and `$rtSet` coerces anything else to an Int32 —
`undefined` (a binder not yet assigned) to 0, which is a fixnum and names
nothing.  A write of a NON-number would be a garbage candidate that the
marker's granule/start-bit guards ignore, i.e. retention at worst, never a
wrong mark.
-}
frameText : RtLayout.ValLayout -> List String
frameText layout =
    if RtLayout.isWord32Layout layout then
        [ "// ============ GC U3: THE JS-SIDE FRAME (the other half of the roots) ============"
        , "// $rtPush(k): one block per ACTIVE JS function, chained from the globals"
        , "// block's word 1 (the native frame-chain head).  $rtSet(i, w): the mirror of"
        , "// one binder into its slot, written at every binding.  $rtPop(): the LIFO"
        , "// restore, on every exit of the function (a `finally`, so a throw pops too)."
        , "var $fr = 0;"
        , "var $frHead = 0;"
        , "var $frCur = 0;"
        , "var $frEnd = 0;"
        , "var $frSp = [];"
        , "var $frDepth = 0;"
        , "var $frBase = 0;"
        , "var $i32 = null;"
        , "var $i32Buf = null;"
        , "function $f32() {"
        , "  var b = $wasmEx.memory.buffer;"
        , "  if (b !== $i32Buf) { $i32Buf = b; $i32 = new Int32Array(b); }"
        , "  return $i32;"
        , "}"
        , "// THE HEAD'S ADDRESS: `rt_glob_addr() + 8`, i.e. the globals block's word 1"
        , "// (the block's words are 8 bytes each, whatever the value word is)."
        , "function $frHeadAt() { return Number($hostCells()) + 16; }"
        , "// GC U4/PART A: THE SLOT STRIDE IS THE VALUE WORD (4 bytes here).  The"
        , "// collector scans these slots with `gcScanValueArray`, which steps one"
        , "// VALUE word (`base + VALBYTES`) — the same stride the MODULE's frames"
        , "// write (`Mid.Wasm.Emit`'s `frameSlotStride`).  A host word stride would"
        , "// leave half of every frame as padding the walk reads as a Value and step"
        , "// past the halves that ARE values."
        , "function $rtSet($i, $w) { $f32()[($fr + 24 + ($i << 2)) >> 2] = $w; }"
        , "// GC U4 RESIDUE (w741): THE ARGUMENT SPILL, as a VALUE — `$rtSet` that"
        , "// answers the word, so a call site can name an argument ONCE and still"
        , "// bind it into the frame before the next argument's allocation runs."
        , "// (`($rtSet(i, w), w)` would say `w` twice, and a tree-shaped emitter"
        , "// duplicates its text once per nesting level.)"
        , "function $rtArg($i, $w) { $f32()[($fr + 24 + ($i << 2)) >> 2] = $w; return $w; }"
        , "function $rtPush($k) {"
        , "  if ($frEnd === 0) {"
        , "    $frBase = Number($wasmEx.__fr_base());"
        , "    $frEnd = Number($wasmEx.__fr_end());"
        , "    $frCur = $frBase;"
        , "  }"
        , "  var base = $frCur;"
        , "  var end = base + 24 + 4 * $k;"
        , "  if (end > $frEnd) {"
        , "    process.stderr.write(\"js: gc frame region exhausted: \""
        , "      + ($frEnd - $frBase) + \" bytes hold \" + $frDepth + \" frames and this one needs \""
        , "      + $k + \" slots (+24 B); size it from this line\" + String.fromCharCode(10));"
        , "    process.exit(1);"
        , "  }"
        , "  var v = $wasmMem();"
        , "  // GC U4/PART B: THE HEAD IS MEMORY, NOT A JS VARIABLE.  The MODULE's own"
        , "  // frames (Mid.Wasm.Emit's `framePushBytes`) push and pop the SAME chain"
        , "  // between this side's pushes, so a cached head here would drop their"
        , "  // frames out of the walk the first time a wasm defun called back in."
        , "  var head = v.getInt32($frHeadAt(), true);"
        , "  // THE HEADER IS A MACHINE WORD (8 BYTES) at both widths: the walker reads"
        , "  // it with `wload`, i.e. `RawWordLoad UnitMachine`.  Storing only the low"
        , "  // four bytes leaves the high half as whatever the previous frame's slot"
        , "  // wrote there, and the walker then scans `live` as `n | junk << 32` —"
        , "  // MEASURED as an unbounded `gcScanValueArray` recursion, not as a wrong"
        , "  // answer.  So each header word's zero high half is written explicitly."
        , "  v.setInt32(base, $k, true);"
        , "  v.setInt32(base + 4, 0, true);"
        , "  v.setInt32(base + 8, head, true);"
        , "  v.setInt32(base + 12, 0, true);"
        , "  v.setInt32($frHeadAt(), base, true);"
        , "  v.setInt32($frHeadAt() + 4, 0, true);"
        , "  // GC U4c: THE SLOTS ARE ZEROED AT PUSH, as the MODULE side already does"
        , "  // (`Mid.Wasm.Emit`'s `framePushBytes` emits one `frameSlotStore i 0` per"
        , "  // slot).  The region is LIFO — `$rtPop` restores `$frCur` — so a frame is"
        , "  // re-issued at the SAME address on the next activation, and a slot this"
        , "  // activation never writes (a binder in a branch that was not taken) would"
        , "  // otherwise still hold the PREVIOUS activation's word.  The walk scans"
        , "  // `live` slots, so that word is offered as a root: MEASURED, it is a"
        , "  // pointer to a block a later sweep freed, and `Rt.gcMarkPtr`'s FREED arm"
        , "  // dies on it (dictbasic's first VERIFY at collect 30 named a slot at"
        , "  // `fr_base + 516`; with the zeroing the same run reaches collect 298)."
        , "  // ZERO IS THE SAFE WORD: it is a fixnum, which `gcMarkValue` ignores."
        , "  for (var $z = 0; $z < $k; $z = $z + 1) { v.setInt32(base + 24 + 4 * $z, 0, true); }"
        , "  $frSp.push($fr, $frCur);"
        , "  $fr = base;"
        , "  $frCur = end;"
        , "  $frDepth = $frDepth + 1;"
        , "}"
        , "function $rtPop() {"
        , "  var next = $wasmMem().getInt32($fr + 8, true);"
        , "  $wasmMem().setInt32($frHeadAt(), next, true);"
        , "  $wasmMem().setInt32($frHeadAt() + 4, 0, true);"
        , "  $frCur = $frSp.pop();"
        , "  $fr = $frSp.pop();"
        , "  $frDepth = $frDepth - 1;"
        , "}"
        , ""
        ]

    else
        -- The val arm has no frame discipline (its values are JS objects, which
        -- no wasm marker can walk); the three names exist so the shared helpers
        -- below can call them without a second copy of themselves.
        [ "function $rtPush($k) { }"
        , "function $rtPop() { }"
        , "function $rtSet($i, $w) { }"
        , "function $rtArg($i, $w) { return $w; }"
        , ""
        ]


wasmHost : RtLayout.ValLayout -> WasmBridge -> FloatShape -> List String
wasmHost layout bridge entryShape =
    [ "// ==================== THE WASM HALF (plan §2 D3, W2) ===================="
    , "// The compiler emitted the WebAssembly module below (Mid.Wasm.Emit): the mid"
    , "// defuns this program reached across the JS<->wasm boundary, exported by key,"
    , "// plus the box/unbox helpers and the bump heap those calls marshal through."
    , "//"
    , "// THE ROOTING RULE (§2 D3, plan §8 Q4), AS IT NOW STANDS: box-call-unbox"
    , "// WITHIN ONE boundary call.  $bnd boxes every argument, calls the export,"
    , "// unboxes the result and calls `__reset` — which at this width is a NO-OP"
    , "// (the arena is MONOTONE: a box the callee stores in an immortal runtime"
    , "// object must survive the call, so nothing allocated through it is ever"
    , "// reclaimed).  No GC is needed on this side for the same reason: nothing is"
    , "// freed, so nothing can go stale (the Mid GC is W4's).  The cost, named: the"
    , "// arena grows to the 64 MiB ceiling and exhaustion is the loud"
    , "// `osier_out_of_memory` line, never a silent corruption."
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
    , "//"
    , "// W7c GREW THIS TABLE past the print path: the libm kernel, the file seats,"
    , "// cwd/env, the errno cell and the GLOBALS BLOCK's fixed address.  Each new"
    , "// entry is documented where it sits (the W7c block at the end of the table),"
    , "// and `Mid.WasmModule`'s seat list says which prim each one unblocks.  A"
    , "// module that does not reach a seat still does not declare it, so the table"
    , "// can hold more than any one artifact imports."
    , "// THE ENTRY CALLBACK (plan §2 D4): the wasm boot calls this to obtain the"
    , "// osier entry's value, boxed into the wasm heap.  The JS function it calls is"
    , "// the SPLIT's other half — the front-end defuns — so the osier program is"
    , "// still JS; what is wasm is the runtime (Rt.printValue and friends)."
    , "function $wasmEntry() { return $boxVal(" ++ jsName bridge.entry ++ "()" ++ (if entryShape == FScalar False then "" else ", " ++ shapeText entryShape) ++ "); }"
    , "// THE ARGV STAGE (the js lane's boot contract).  `__osier_argv` must answer"
    , "// the ADDRESS of a C `char**`, the shape `Rt.argvGo` walks: slot 2+j is"
    , "// argument j, read with `wload(base, 2 + j)` — and a raw word load is EIGHT"
    , "// bytes at every layout (`Mid.Wasm.Emit`'s unit address: `wload(glob, 8208)`"
    , "// is byte 65664 at the 4-byte word too, which is what `Rt.main`'s own"
    , "// `Rt.argvLowCopy` sizes its array at: `(nargs + 2) * 8`).  The strings are"
    , "// NUL-terminated UTF-8 bytes in the same linear memory.  The host's argv is"
    , "// `process.argv.slice(2)` — the driver re-execs itself with the caller's"
    , "// arguments, so the child sees the same list.  The array and the strings"
    , "// come from `__malloc` (the arena), which can `memory.grow` and detach a"
    , "// view: every store re-fetches it."
    , "var $argvStage = 0;"
    , "function $argvStageIt() {"
    , "  if ($argvStage !== 0) { return $argvStage; }"
    , "  var args = process.argv.slice(2);"
    , "  var n = args.length;"
    , "  var base = Number($wasmEx.__malloc(BigInt(8 * (n + 2))));"
    , "  var z = $wasmMem();"
    , "  z.setBigInt64(base, 0n, true);"
    , "  z.setBigInt64(base + 8, 0n, true);"
    , "  for (var i = 0; i < n; i = i + 1) {"
    , "    var bytes = Buffer.from(String(args[i]), \"utf8\");"
    , "    var p = Number($wasmEx.__malloc(BigInt(bytes.length + 1)));"
    , "    var w = $wasmMem();"
    , "    for (var k = 0; k < bytes.length; k = k + 1) { w.setUint8(p + k, bytes[k]); }"
    , "    w.setUint8(p + bytes.length, 0);"
    , "    var v = $wasmMem();"
    , "    v.setBigInt64(base + 8 * (i + 2), BigInt(p), true);"
    , "  }"
    , "  $argvStage = base;"
    , "  return base;"
    , "}"
    , "// THE C HEAP HAS A LIFETIME (the cheap-lifetime unit's B1): an EXACT-SIZE"
    , "// free list on the HOST side of the libc seats.  The runtime already frees"
    , "// what it mallocs natively (`Rt.read-file-as-string`'s 64 KiB tmp, the"
    , "// grown line/exec buffers), and on this lane every one of those mallocs"
    , "// comes through `env.malloc`, so the seat is where a free can mean"
    , "// something.  A block is keyed by the ALIGNED size `malloc` answered for"
    , "// it, so a later malloc of that size reuses it; the runtime's own pattern"
    , "// is malloc-a-size/free-it/malloc-the-SAME-size-later, so exact size is the"
    , "// whole of what it needs.  A pointer the seat never handed out (a"
    , "// `free(0)`, a `strdup` buffer, a double free) is not in `$cBlk`, and the"
    , "// free stays the no-op it always was."
    , "//"
    , "// `OSIER_JS_NOFREE=1` keeps the accounting and stops the REUSE: the A/B"
    , "// switch that puts the immortal heap back on the SAME artifact, which is"
    , "// what a wrong answer under this seat has to be attributed with."
    , "//"
    , "// The census (`$cCensus`, printed by `osier_out_of_memory`) rides the"
    , "// exhaustion line, so nothing a passing program emits moves."
    , "var $cFree = new Map();"
    , "var $cBlk = new Map();"
    , "var $cAllocN = 0, $cAllocB = 0, $cFreeN = 0, $cFreeB = 0, $cReuseN = 0, $cReuseB = 0;"
    , "var $cNoFree = (typeof process !== \"undefined\" && process.env && process.env.OSIER_JS_NOFREE === \"1\");"
    , "function $cSize(n) { var k = Number(n); return k < 8 ? 8 : k + ((8 - (k % 8)) % 8); }"
    , "function $cTake(n) {"
    , "  var k = $cSize(n);"
    , "  if (!$cNoFree) {"
    , "    var l = $cFree.get(k);"
    , "    if (l !== undefined && l.length > 0) {"
    , "      var q0 = l.pop();"
    , "      $cBlk.set(q0, k);"
    , "      $cReuseN = $cReuseN + 1; $cReuseB = $cReuseB + k;"
    , "      return BigInt(q0);"
    , "    }"
    , "  }"
    , "  var q = Number($wasmEx.__malloc(BigInt.asIntN(64, n)));"
    , "  $cBlk.set(q, k);"
    , "  $cAllocN = $cAllocN + 1; $cAllocB = $cAllocB + k;"
    , "  return BigInt(q);"
    , "}"
    , "function $cCensus() {"
    , "  var liveN = 0, liveB = 0;"
    , "  $cBlk.forEach(function (k) { liveN = liveN + 1; liveB = liveB + k; });"
    , "  return \"js: c heap census: malloc \" + $cAllocN + \"/\" + $cAllocB + \" B freed \" + $cFreeN + \"/\" + $cFreeB + \" B reused \" + $cReuseN + \"/\" + $cReuseB + \" B live \" + liveN + \"/\" + liveB + \" B\" + ($cNoFree ? \" (OSIER_JS_NOFREE=1: no reuse)\" : \"\");"
    , "}"
    , "var $wasmEnv = {"
    , "  __osier_entry: function () { return $wasmEntry(); },"
    , "  // THE HOST'S argc/argv (the boot contract): `Rt.main` reads these two off"
    , "  // libc; a wasm export cannot be handed them, so they are imports —"
    , "  // `__boot` passes them to `Rt.argvInstall` the way `Rt.main` passes its own."
    , "  __osier_argc: function () { return BigInt(process.argv.slice(2).length); },"
    , "  __osier_argv: function () { return BigInt($argvStageIt()); },"
    , "  // THE HOST-CLOSURE BRIDGE (plan §2 D3(iii), W8e): a JS function that has to"
    , "  // be APPLIED from inside wasm — the `Platform.program` update, every"
    , "  // continuation the front end built — crosses as a tag-6 cell whose"
    , "  // descriptor carries the negative `hostCodeMarker` (Mid.Wasm.Emit), so"
    , "  // `rt_callN` forwards the applied arguments HERE instead of"
    , "  // `call_indirect`ing a table slot that does not exist.  `handle` is the"
    , "  // closure's id in `$fnTab`, `argv` an array of `nargs` :val cells; the"
    , "  // answer is a boxed :val, because the caller is wasm code that expects one."
    , "  //"
    , "  // THE BLOCK HOLDS VALUE WORDS AT THE VALUE STRIDE (W32 P3, MEASURED): four"
    , "  // bytes each, so the read is `getInt32(argv + 4*i)`.  The block is a"
    , "  // WINDOW, never a copy, when the arm is `rt_call2r`'s (the caller's own"
    , "  // value-cell block) and an `__alloc`'d block of the same words when it is"
    , "  // `rt_callN`'s — both seats agree on the 4-byte word because that is what"
    , "  // `$unboxVal` wants.  The 8-byte form this read used to have was the val"
    , "  // ABI's cell-pointer convention read at the wrong stride: MEASURED, a"
    , "  // two-argument call answered `arg1<<32 | arg0` for argument 0."
    , "  // F2-PROPER: THE FIRST ARGUMENT IS THE CELL, not a handle.  A handle is"
    , "  // per SITE now, and the code function reads its captures out of the CELL it"
    , "  // is applied with — so the cell has to cross, and the one word the wasm"
    , "  // side has room for is its own descriptor's code word: `Mid.Wasm.Emit`'s"
    , "  // `__box_lambda` writes `0 - cell` there (still NEGATIVE, so both"
    , "  // dispatchers' `fn < 0` host test and the probe's sign pin are unchanged)"
    , "  // and `rt_callN`/`rt_call2r` forward that word here instead of the handle."
    , "  __host_call: function ($h, $nargs, $argv) {"
    , "    var $cell = 0 - Number($h);"
    , "    $closureFn($cell);"
    , "    var n = Number($nargs);"
    , "    var v = $wasmMem();"
    , "    var ps = [];"
    , "    for (var i = 0; i < n; i = i + 1) { ps.push($unboxVal(v.getInt32(Number($argv) + 4 * i, true))); }"
    , "    return $boxVal($app($cell, ps));"
    , "  },"
    , "  // THE EFFECT-PROGRAM REFUSAL (todo #4b): the boot calls this when the entry"
    , "  // answered Rt.hostIsProgram yes.  The effect loop is Rt.hostRun, which this"
    , "  // emitter does not lower, so printing the Program cell would be a silent"
    , "  // wrong answer where the native arm prints the program's real result."
    , "  __osier_no_effect_loop: function () {"
    , "    process.stderr.write(" ++ jsString wasmEffectDiagnostic ++ " + String.fromCharCode(10));"
    , "    process.exit(1); return 0n;"
    , "  },"
    , "  osier_stack_overflow: function () {"
    , "    process.stderr.write(" ++ jsString wasmStackDiagnostic ++ " + String.fromCharCode(10));"
    , "    process.exit(1); return 0n;"
    , "  },"
    , "  // W8d: THE EXHAUSTION SEAT.  `__alloc`/`__malloc` call it when"
    , "  // `memory.grow` answers -1, i.e. at the memory's pinned maximum; the host"
    , "  // prints ONE line and exits 1.  The emitted code puts an `unreachable`"
    , "  // after the call, so a host that answered instead of exiting would trap"
    , "  // rather than hand out a block that is not there."
    , "  osier_out_of_memory: function () {"
    , "    // THE CENSUS RIDES THE EXHAUSTION LINE (the cheap-lifetime unit's B1):"
    , "    // `malloc n/b … freed n/b … reused n/b … live n/b` is what says whether"
    , "    // the seat's free list engaged and what is still held when the C heap"
    , "    // died.  It prints only here, so no passing program's output moves."
    , "    process.stderr.write($cCensus() + String.fromCharCode(10));"
    , "    process.stderr.write(" ++ jsString wasmOutOfMemoryDiagnostic ++ " + String.fromCharCode(10));"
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
    , "  // SAME linear memory the mid heap uses, but from the IMMORTAL FLOOR"
    , "  // (`__malloc`, W7c): the arena used to be rewound by `__reset` after every"
    , "  // boundary call, so `malloc`'d blocks had to sit ABOVE a floor the rewind"
    , "  // spared — and the runtime's `malloc` is state that outlives a call (the"
    , "  // intern table, and the string-stream registry `open` fills and `read-byte`"
    , "  // reads).  Since the boundary `__reset` became a no-op the whole arena is"
    , "  // monotone, so the floor is write-only: nothing is reclaimed above it or"
    , "  // below it, and the split survives as the marker a host GC would reclaim to."
    , "  // `free` IS NOT A NO-OP ANY MORE (the cheap-lifetime unit's B1): it"
    , "  // returns a block the seat handed out to that size's exact-size free list,"
    , "  // which `malloc` pops before it bumps the floor, so the read buffers and"
    , "  // grown line/exec buffers the runtime frees ARE reclaimed.  A pointer the"
    , "  // seat never handed out stays ignored (the runtime's own `free(0)` and its"
    , "  // `strdup`/stage pointers), which is what keeps the seat fault-free."
    , "  //"
    , "  // NO BEFORE-THE-POINTER RESERVATION (the w686 reviewer question).  This"
    , "  // seat used to reserve 16 bytes and return `base + 16`, because `Rt.boot`'s"
    , "  // three stream cells wrote their 2-word header at `wstore(s, -2, ...)` /"
    , "  // `wstore(s, -1, ...)` — BEFORE the block, which relies on libc's chunk"
    , "  // header and which a bump arena does not have (MEASURED by w686: the"
    , "  // header landed on the last row of the values table and a `Rt.value` MISS"
    , "  // read it as a name pointer, `strlen` called with 184549380).  The SOURCE"
    , "  // now allocates each cell's header itself (`malloc(64 + HDRBYTES)`, the"
    , "  // body at `base + HDRBYTES`, runtime.mid's `Rt.boot`), so reserving it"
    , "  // here as well would leak 16 bytes per block on this lane for nothing."
    , "  malloc: function ($n) { return $cTake($n); },"
    , "  free: function ($p) {"
    , "    var p = Number($p);"
    , "    var k = $cBlk.get(p);"
    , "    if (k === undefined) { return 0n; }"
    , "    $cBlk.delete(p);"
    , "    $cFreeN = $cFreeN + 1; $cFreeB = $cFreeB + k;"
    , "    var l = $cFree.get(k);"
    , "    if (l === undefined) { l = []; $cFree.set(k, l); }"
    , "    l.push(p);"
    , "    return 0n;"
    , "  },"
    , "  // THE BULK SEATS (bulkmem).  runtime.mid declares `memcpy`/`memcmp`/"
    , "  // `strcmp`/`strcpy`/`strlen` as externs (its copy/compare seats call"
    , "  // them instead of hand-rolling the loop), so the wasm artifact imports"
    , "  // them here and the host implements each over the SAME linear memory"
    , "  // the mid heap lives in.  Overlap is not a concern the way it is in C:"
    , "  // `Uint8Array.set` with a view of the same buffer is SPECIFIED to copy"
    , "  // as if the source were taken first, so `memcpy` here is memmove-safe."
    , "  // Every result is a BigInt: the import ABI is i64 in, i64 out."
    , "  memcpy: function ($d, $s, $n) {"
    , "    var v = $wasmMem();"
    , "    var d = Number($d);"
    , "    var s = Number($s);"
    , "    var n = Number($n);"
    , "    if (n > 0) { new Uint8Array(v.buffer, d, n).set(new Uint8Array(v.buffer, s, n)); }"
    , "    return $d;"
    , "  },"
    , "  memcmp: function ($a, $b, $n) {"
    , "    var v = $wasmMem();"
    , "    var a = Number($a);"
    , "    var b = Number($b);"
    , "    var n = Number($n);"
    , "    for (var i = 0; i < n; i = i + 1) {"
    , "      var x = v.getUint8(a + i);"
    , "      var y = v.getUint8(b + i);"
    , "      if (x !== y) { return x < y ? -1n : 1n; }"
    , "    }"
    , "    return 0n;"
    , "  },"
    , "  strcmp: function ($a, $b) {"
    , "    var v = $wasmMem();"
    , "    var a = Number($a);"
    , "    var b = Number($b);"
    , "    var i = 0;"
    , "    while (true) {"
    , "      var x = v.getUint8(a + i);"
    , "      var y = v.getUint8(b + i);"
    , "      if (x !== y) { return x < y ? -1n : 1n; }"
    , "      if (x === 0) { return 0n; }"
    , "      i = i + 1;"
    , "    }"
    , "  },"
    , "  strcpy: function ($d, $s) {"
    , "    var v = $wasmMem();"
    , "    var d = Number($d);"
    , "    var s = Number($s);"
    , "    var i = 0;"
    , "    while (true) {"
    , "      var c = v.getUint8(s + i);"
    , "      v.setUint8(d + i, c);"
    , "      if (c === 0) { return $d; }"
    , "      i = i + 1;"
    , "    }"
    , "  },"
    , "  strlen: function ($p) {"
    , "    var v = $wasmMem();"
    , "    var p = Number($p);"
    , "    var i = 0;"
    , "    while (v.getUint8(p + i) !== 0) { i = i + 1; }"
    , "    return BigInt(i);"
    , "  },"
    , "  // THE FOUR-BYTE ARM'S LOW COPY SEAT (STRDUP-EXTERN).  runtime.mid declares"
    , "  // `strdup` so its three w32 argv-copy sites import it; this is the host half"
    , "  // — a C string staged in the linear memory, copied into the arena and"
    , "  // NUL-terminated, exactly what libc answers on the QBE lane.  The block"
    , "  // comes from `__malloc` (the arena's immortal floor, like the `malloc`"
    , "  // seat above), so it outlives the boundary call the way the runtime's copy"
    , "  // is documented to (the intern table and the string streams).  The walk is"
    , "  // read BEFORE the allocation and the view is re-fetched after it, because"
    , "  // `__malloc` can `memory.grow` and detach the buffer the walk was using."
    , "  strdup: function ($p) {"
    , "    var p = Number($p);"
    , "    var v = $wasmMem();"
    , "    var n = 0;"
    , "    while (v.getUint8(p + n) !== 0) { n = n + 1; }"
    , "    var d = Number($wasmEx.__malloc(BigInt(n + 1)));"
    , "    var w = $wasmMem();"
    , "    if (n > 0) { new Uint8Array(w.buffer, d, n).set(new Uint8Array(w.buffer, p, n)); }"
    , "    w.setUint8(d + n, 0);"
    , "    return BigInt(d);"
    , "  },"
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
    , "  },"
    , "  // ============ W7c: THE HOST'S TABLE GROWS PAST THE PRINT PATH ============"
    , "  // Everything below is a seat the runtime REACHES from a prim whose closure"
    , "  // used to be excluded for want of it (Mid.WasmModule's seat list names each"
    , "  // one).  The conventions are the table's existing ones: every parameter is"
    , "  // an i64 (a BigInt here), a pointer is an i64 holding an i32 address, a C"
    , "  // string is NUL-terminated bytes in linear memory, an f64 travels as its"
    , "  // BITS in an i64 (the runtime's float-word convention), and every"
    , "  // syscall-shaped seat writes the errno cell before it answers -1."
    , "  //"
    , "  // THE FIXED CELLS (the GC ABI's and libc's): `__errno_location` is the"
    , "  // reserved cell itself, `rt_glob_addr` is the GLOBALS BLOCK eight bytes"
    , "  // above it (Mid.Wasm.Emit reserves both below the arena — they must outlive"
    , "  // every boundary call by contract; the per-call rewind used to overwrite an"
    , "  // arena cell, and the reservation is what keeps a later arena policy from"
    , "  // moving them too)."
    , "  __errno_location: function () { return $hostCells(); },"
    , "  rt_glob_addr: function () { return $hostCells() + 8n; },"
    , "  // THE FLOAT KERNEL (libm).  node's Math IS the C library's double routine on"
    , "  // this box, which is why the runtime declares these `d -> d` externs and the"
    , "  // QBE lane links `-lm`: mirroring that means calling the same class of"
    , "  // routine, not a polynomial wearing its name.  `logBase` is composed in mid"
    , "  // code (`log n / log base`), so `log` is the only log seat."
    , "  sqrt: function ($x) { return $wasmF64Bits(Math.sqrt($wasmBitsF64($x))); },"
    , "  log: function ($x) { return $wasmF64Bits(Math.log($wasmBitsF64($x))); },"
    , "  sin: function ($x) { return $wasmF64Bits(Math.sin($wasmBitsF64($x))); },"
    , "  cos: function ($x) { return $wasmF64Bits(Math.cos($wasmBitsF64($x))); },"
    , "  tan: function ($x) { return $wasmF64Bits(Math.tan($wasmBitsF64($x))); },"
    , "  asin: function ($x) { return $wasmF64Bits(Math.asin($wasmBitsF64($x))); },"
    , "  acos: function ($x) { return $wasmF64Bits(Math.acos($wasmBitsF64($x))); },"
    , "  atan: function ($x) { return $wasmF64Bits(Math.atan($wasmBitsF64($x))); },"
    , "  atan2: function ($y, $x) { return $wasmF64Bits(Math.atan2($wasmBitsF64($y), $wasmBitsF64($x))); },"
    , "  floor: function ($x) { return $wasmF64Bits(Math.floor($wasmBitsF64($x))); },"
    , "  ceil: function ($x) { return $wasmF64Bits(Math.ceil($wasmBitsF64($x))); },"
    , "  // THE CWD AND THE ENVIRONMENT.  `getcwd` writes the cwd into the caller's"
    , "  // buffer and answers that buffer (0 + ERANGE if it does not fit); `getenv`"
    , "  // answers a pointer to a copy staged in the arena, which is stable for the"
    , "  // rest of THIS boundary call — the lifetime `Rt.getenv` uses it for (it"
    , "  // copies the bytes before it returns)."
    , "  getcwd: function ($buf, $size) {"
    , "    var b = $enc(process.cwd());"
    , "    if (b.length + 1 > Number($size)) { $errnoSet(34); return 0n; }"
    , "    var v = $wasmMem();"
    , "    var p = Number($buf);"
    , "    for (var i = 0; i < b.length; i = i + 1) { v.setUint8(p + i, b[i]); }"
    , "    v.setUint8(p + b.length, 0);"
    , "    return $buf;"
    , "  },"
    , "  chdir: function ($path) {"
    , "    try { process.chdir($cstr($path)); return 0n; }"
    , "    catch ($e) { return $errnoSet($errnoOf($e)); }"
    , "  },"
    , "  getenv: function ($name) {"
    , "    var k = $cstr($name);"
    , "    if (!Object.prototype.hasOwnProperty.call(process.env, k)) { return 0n; }"
    , "    return $stageCstr($enc(String(process.env[k])));"
    , "  },"
    , "  setenv: function ($name, $value, $overwrite) {"
    , "    var k = $cstr($name);"
    , "    if (Number($overwrite) !== 0 || !Object.prototype.hasOwnProperty.call(process.env, k)) {"
    , "      process.env[k] = $cstr($value);"
    , "    }"
    , "    return 0n;"
    , "  },"
    , "  // THE FILE SEATS.  `openat` passes the C flags STRAIGHT THROUGH: node's"
    , "  // numeric-flag form is the platform's own O_* bits, which are the bits the"
    , "  // runtime passes (0 read, 577 = O_WRONLY|O_CREAT|O_TRUNC, 1089 = the same"
    , "  // with O_APPEND, mode 438 = 0666), so nothing is re-derived here.  AT_FDCWD"
    , "  // (-100) is the only dirfd the runtime uses; any other is EINVAL rather than"
    , "  // a silent open in the wrong directory."
    , "  openat: function ($dirfd, $path, $flags, $mode) {"
    , "    if (Number($dirfd) !== -100) { return $errnoSet(22); }"
    , "    try {"
    , "      var p = $cstr($path);"
    , "      var fd = require('fs').openSync(p, Number($flags), Number($mode) & 511);"
    , "      // W8e: O_DIRECTORY (0x10000) is the effect loop's `Io.listDir`; the walk"
    , "      // that follows is getdents64/fstatat on THIS fd, so snapshot the names"
    , "      // (with their types) and the path here, at the one place that has both."
    , "      if ((Number($flags) & 65536) !== 0) {"
    , "        var ents = require('fs').readdirSync(p, { withFileTypes: true }).map(function (e) {"
    , "          var dt = 0;"
    , "          if (e.isDirectory()) { dt = 4; }"
    , "          else if (e.isFile()) { dt = 8; }"
    , "          else if (e.isSymbolicLink()) { dt = 10; }"
    , "          else if (e.isFIFO()) { dt = 1; }"
    , "          else if (e.isSocket()) { dt = 12; }"
    , "          else if (e.isCharacterDevice()) { dt = 2; }"
    , "          else if (e.isBlockDevice()) { dt = 6; }"
    , "          return { name: String(e.name), dtype: dt };"
    , "        });"
    , "        $dirFds[fd] = { path: p, entries: ents, i: 0 };"
    , "      }"
    , "      return BigInt(fd);"
    , "    } catch ($e) { return $errnoSet($errnoOf($e)); }"
    , "  },"
    , "  read: function ($fd, $buf, $count) {"
    , "    var n = Number($count);"
    , "    if (n < 0) { return $errnoSet(22); }"
    , "    // W8f: a PIPE fd (see $mkPipe) — the child's stdout/stderr.  Three"
    , "    // answers, and the runtime's drain depends on telling them apart: the"
    , "    // bytes available, EAGAIN (11) while the child is alive and has written"
    , "    // nothing, and 0 (EOF) once it has exited AND everything it wrote has"
    , "    // been handed over.  The read is POSITIONAL so it cannot disturb the"
    , "    // file offset the child's own writes advance."
    , "    var pi = $pipes[Number($fd)];"
    , "    if (pi !== undefined) {"
    , "      var avail = $pipeAvail(pi.tab);"
    , "      if (avail <= 0) { return $tabEof(pi.tab) ? 0n : $errnoSet(11); }"
    , "      var k = avail > n ? n : avail;"
    , "      var pb = Buffer.allocUnsafe(k);"
    , "      var got = 0;"
    , "      try { got = require('fs').readSync(pi.tab.fd, pb, 0, k, pi.tab.base); }"
    , "      catch ($e) { return $errnoSet($errnoOf($e)); }"
    , "      pi.tab.base = pi.tab.base + got;"
    , "      var pv = $wasmMem();"
    , "      var pp = Number($buf);"
    , "      for (var j = 0; j < got; j = j + 1) { pv.setUint8(pp + j, pb[j]); }"
    , "      return BigInt(got);"
    , "    }"
    , "    var b = Buffer.allocUnsafe(n === 0 ? 1 : n);"
    , "    var got2 = 0;"
    , "    try { got2 = require('fs').readSync(Number($fd), b, 0, n, null); }"
    , "    catch ($e) { return $errnoSet($errnoOf($e)); }"
    , "    var v = $wasmMem();"
    , "    var p = Number($buf);"
    , "    for (var i = 0; i < got2; i = i + 1) { v.setUint8(p + i, b[i]); }"
    , "    return BigInt(got2);"
    , "  },"
    , "  close: function ($fd) {"
    , "    // W8f: a pipe END is a handle in $pipes, not a node fd.  The file"
    , "    // behind it is closed when its LAST end is, which is the point the"
    , "    // runtime's own EOF handling (hostExOutEof/hostExErrEof) reaches."
    , "    var pn = Number($fd);"
    , "    var pc = $pipes[pn];"
    , "    if (pc !== undefined) {"
    , "      delete $pipes[pn];"
    , "      pc.tab.refs = pc.tab.refs - 1;"
    , "      if (pc.tab.refs <= 0) { try { require('fs').closeSync(pc.tab.fd); } catch ($e) { } }"
    , "      return 0n;"
    , "    }"
    , "    try { require('fs').closeSync(Number($fd)); delete $dirFds[Number($fd)]; return 0n; }"
    , "    catch ($e) { return $errnoSet($errnoOf($e)); }"
    , "  },"
    , "  // THE DIRECTORY SEATS (`glob`).  `opendir` answers 0 — not -1 — on failure,"
    , "  // which is what the runtime tests, so errno is written for the caller's"
    , "  // benefit and 0 is the answer.  A handle's dirent buffer is allocated ONCE,"
    , "  // at open, and rewritten by each `readdir`, so walking a 1024-entry"
    , "  // directory costs one 275-byte buffer rather than one per entry."
    , "  opendir: function ($path) {"
    , "    try {"
    , "      var names = require('fs').readdirSync($cstr($path));"
    , "      var buf = $wasmEx.__alloc(BigInt(275));"
    , "      $dirTab.push({ names: names, i: 0, buf: buf });"
    , "      return BigInt($dirTab.length);"
    , "    } catch ($e) { $errnoSet($errnoOf($e)); return 0n; }"
    , "  },"
    , "  readdir: function ($d) {"
    , "    var e = $dirTab[Number($d) - 1];"
    , "    if (e === undefined || e.i >= e.names.length) { return 0n; }"
    , "    var nm = $enc(String(e.names[e.i]));"
    , "    e.i = e.i + 1;"
    , "    var v = $wasmMem();"
    , "    var p = Number(e.buf);"
    , "    for (var i = 0; i < 19; i = i + 1) { v.setUint8(p + i, 0); }"
    , "    var cap = nm.length > 255 ? 255 : nm.length;"
    , "    for (var j = 0; j < cap; j = j + 1) { v.setUint8(p + 19 + j, nm[j]); }"
    , "    v.setUint8(p + 19 + cap, 0);"
    , "    return e.buf;"
    , "  },"
    , "  closedir: function ($d) {"
    , "    $dirTab[Number($d) - 1] = undefined;"
    , "    return 0n;"
    , "  },"
    , "  fnmatch: function ($pat, $name, $flags) {"
    , "    return $fnMatchAt($cstrBytes($pat), 0, $cstrBytes($name), 0) ? 0n : 1n;"
    , "  },"
    , "  // ============ W8e: THE EFFECT LOOP'S HOST-LANE SEATS ============"
    , "  // `__boot` now runs `Rt.hostRun` on a Program entry, so the host lane's"
    , "  // syscall-shaped seats are reached by REAL programs.  The conventions are"
    , "  // the table's own: i64 in, i64 out, a pointer is an i32 address in linear"
    , "  // memory, a syscall-shaped seat writes the errno cell before it answers -1."
    , "  //"
    , "  // THE MONOTONIC CLOCK (`Rt.hostNowMs` -> `clock_gettime(CLOCK_MONOTONIC,"
    , "  // &ts)`).  node's `hrtime.bigint()` IS that clock (nanoseconds, monotonic,"
    , "  // arbitrary epoch), which is all the runtime needs: every deadline it"
    , "  // compares is an absolute value read from THIS seat."
    , "  clock_gettime: function ($clk, $tp) {"
    , "    var ns = process.hrtime.bigint();"
    , "    var v = $wasmMem();"
    , "    var p = Number($tp);"
    , "    v.setBigInt64(p, ns / 1000000000n, true);"
    , "    v.setBigInt64(p + 8, ns % 1000000000n, true);"
    , "    return 0n;"
    , "  },"
    , "  // THE ZERO FILL.  `Rt.hostInit` memsets its 1.9 MB host blob, the stat leaf"
    , "  // memsets its 144-byte `struct Stat`, and the allocator memsets a vector's"
    , "  // body; all of it is linear memory, so this is a byte loop over a DataView."
    , "  memset: function ($p, $c, $n) {"
    , "    var v = $wasmMem();"
    , "    var p = Number($p);"
    , "    var n = Number($n);"
    , "    var c = Number($c) & 255;"
    , "    for (var i = 0; i < n; i = i + 1) { v.setUint8(p + i, c); }"
    , "    return $p;"
    , "  },"
    , "  // THE SLEEP (`Rt.hostRunLoop` -> `poll(NULL, 0, timeout)`): nfds 0 plus a"
    , "  // timeout IS a sleep, and it must BLOCK — the loop's next step is the"
    , "  // deadline check, so returning early would spin.  `Atomics.wait` is node's"
    , "  // synchronous sleep (it is allowed on the main thread here, MEASURED)."
    , "  //"
    , "  // W8f: nfds > 0 is the EXEC path's table — the child's two pipe read ends"
    , "  // and, when a readFile is in flight beside them, its real fd.  Readiness is"
    , "  // answered per entry and the WAIT is a bounded sleep loop, because the"
    , "  // child's progress can only be observed by ASKING the kernel (/proc and"
    , "  // the pipe files), never by a callback: node's event loop cannot run while"
    , "  // this wasm instance is executing.  A real fd (a regular file, a directory"
    , "  // snapshot) is always ready — a read on one cannot block."
    , "  poll: function ($fds, $nfds, $timeout) {"
    , "    var n = Number($nfds);"
    , "    var to = Number($timeout);"
    , "    if (n === 0) {"
    , "      if (to > 0) { Atomics.wait($sleepCell(), 0, 0, to); }"
    , "      return 0n;"
    , "    }"
    , "    var v = $wasmMem();"
    , "    var base = Number($fds);"
    , "    var deadline = to < 0 ? Infinity : Date.now() + to;"
    , "    while (true) {"
    , "      var ready = 0;"
    , "      for (var i = 0; i < n; i = i + 1) {"
    , "        var p = base + i * 8;"
    , "        var fd = v.getInt32(p, true);"
    , "        var rv = 0;"
    , "        var pi = $pipes[fd];"
    , "        if (pi === undefined) { rv = 1; }"
    , "        else if ($tabEof(pi.tab) || $pipeAvail(pi.tab) > 0) { rv = 1; }"
    , "        v.setInt16(p + 6, rv, true);"
    , "        if (rv !== 0) { ready = ready + 1; }"
    , "      }"
    , "      if (ready > 0 || Date.now() >= deadline) { return BigInt(ready); }"
    , "      Atomics.wait($sleepCell(), 0, 0, 2);"
    , "    }"
    , "  },"
    , "  // THE DIRECTORY WALK (`Rt.hostListDirDrain` -> `getdents64(fd, buf, 4096)`)."
    , "  // The fd came from THIS table's `openat` (O_DIRECTORY), which snapshotted"
    , "  // node's readdirSync for it, so the walk is a cursor over that snapshot"
    , "  // written out in `struct linux_dirent64` shape: ino 8, off 8, reclen u16,"
    , "  // dtype u8, then the NUL-terminated name, the record padded to 8.  The"
    , "  // runtime reads the stride from d_reclen and the name at byte 19, and"
    , "  // falls back to `fstatat` when d_type is DT_UNKNOWN (0) — so the d_type"
    , "  // here is the real one where node knows it and 0 where it does not."
    , "  getdents64: function ($fd, $buf, $count) {"
    , "    var h = $dirFds[Number($fd)];"
    , "    if (h === undefined) { return $errnoSet(9); }"
    , "    var v = $wasmMem();"
    , "    var base = Number($buf);"
    , "    var cap = Number($count);"
    , "    var off = 0;"
    , "    while (h.i < h.entries.length) {"
    , "      var nm = $enc(String(h.entries[h.i].name));"
    , "      var reclen = (19 + nm.length + 1 + 7) & ~7;"
    , "      if (off + reclen > cap) { break; }"
    , "      var p = base + off;"
    , "      v.setBigInt64(p, BigInt(h.i + 1), true);"
    , "      v.setBigInt64(p + 8, BigInt(h.i + 1), true);"
    , "      v.setUint16(p + 16, reclen, true);"
    , "      v.setUint8(p + 18, h.entries[h.i].dtype);"
    , "      for (var k = 0; k < nm.length; k = k + 1) { v.setUint8(p + 19 + k, nm[k]); }"
    , "      v.setUint8(p + 19 + nm.length, 0);"
    , "      for (var q = 19 + nm.length + 1; q < reclen; q = q + 1) { v.setUint8(p + q, 0); }"
    , "      off = off + reclen;"
    , "      h.i = h.i + 1;"
    , "    }"
    , "    return BigInt(off);"
    , "  },"
    , "  // THE STAT (`Rt.hostLeafStat` -> `fstatat(AT_FDCWD, path, &st, 0)`, and"
    , "  // `Rt.hostDirIsDir`'s DT_UNKNOWN fallback -> `fstatat(dirfd, name, &st,"
    , "  // AT_SYMLINK_NOFOLLOW)`).  The struct is the glibc x86-64 `struct Stat`"
    , "  // runtime.mid declares (144 bytes, 18 words), and the offsets are its"
    , "  // fields: mode @24, size @48, mtim @88/@96 — the three the runtime reads."
    , "  fstatat: function ($dirfd, $path, $buf, $flags) {"
    , "    var dfd = Number($dirfd);"
    , "    var name = $cstr($path);"
    , "    var full;"
    , "    if (dfd === -100) { full = name; }"
    , "    else {"
    , "      var h = $dirFds[dfd];"
    , "      if (h === undefined) { return $errnoSet(9); }"
    , "      full = h.path + \"/\" + name;"
    , "    }"
    , "    try {"
    , "      var st = ((Number($flags) & 256) !== 0)"
    , "        ? require('fs').lstatSync(full)"
    , "        : require('fs').statSync(full);"
    , "      var v = $wasmMem();"
    , "      var p = Number($buf);"
    , "      v.setBigInt64(p, BigInt.asIntN(64, BigInt(st.dev)), true);"
    , "      v.setBigInt64(p + 8, BigInt.asIntN(64, BigInt(st.ino)), true);"
    , "      v.setBigInt64(p + 16, BigInt(st.nlink), true);"
    , "      v.setUint32(p + 24, Number(st.mode) >>> 0, true);"
    , "      v.setUint32(p + 28, Number(st.uid) >>> 0, true);"
    , "      v.setUint32(p + 32, Number(st.gid) >>> 0, true);"
    , "      v.setInt32(p + 36, 0, true);"
    , "      v.setBigInt64(p + 40, BigInt.asIntN(64, BigInt(st.rdev)), true);"
    , "      v.setBigInt64(p + 48, BigInt(st.size), true);"
    , "      v.setBigInt64(p + 56, BigInt(st.blksize), true);"
    , "      v.setBigInt64(p + 64, BigInt(st.blocks), true);"
    , "      $statTimes(v, p + 72, st.atimeMs);"
    , "      $statTimes(v, p + 88, st.mtimeMs);"
    , "      $statTimes(v, p + 104, st.ctimeMs);"
    , "      return 0n;"
    , "    } catch ($e) { return $errnoSet($errnoOf($e)); }"
    , "  },"
    , "  // ============ W8f: THE CHILD SEATS ============"
    , "  // `__osier_spawn` is what `rawcall fork()` became (Mid.Wasm.Emit's fork"
    , "  // arm): the emitter emits no `fork` import at all, so this seat is the"
    , "  // ONLY way a child is ever created.  It answers a REAL pid, which is why"
    , "  // the runtime's `pid == 0` child arm never runs — the seats it would call"
    , "  // (`dup2`/`execvp`/`_exit`) therefore stay REFUSED BY NAME: reaching one"
    , "  // means the intercept was bypassed, and that must be loud."
    , "  __osier_spawn: function ($argc, $argv) { return $osierSpawn($argc, $argv); },"
    , "  // THE PIPE.  `pipe(pb)` writes two C `int`s — the read end and the write"
    , "  // end — into the caller's 8-byte `*HostPipe`.  The host allocates both"
    , "  // ends out of its own high range (a node fd is small, so the two spaces"
    , "  // cannot collide) and pairs them with the temp file the child will"
    , "  // inherit; the write end is only a name here, because the CHILD writes"
    , "  // through the fd it inherited, never through a seat."
    , "  pipe: function ($p) {"
    , "    var pr = $mkPipe();"
    , "    var v = $wasmMem();"
    , "    var p = Number($p);"
    , "    v.setInt32(p, pr.rd, true);"
    , "    v.setInt32(p + 4, pr.wr, true);"
    , "    return 0n;"
    , "  },"
    , "  // THE REAP.  `opts & 1` is WNOHANG: 0 means 'still running' and the pid"
    , "  // when it has exited, with the status written as the kernel writes it (FOUR"
    , "  // bytes — the runtime zeroes an 8-byte cell first and reads it back as a"
    , "  // word).  A pid this host never created is ECHILD (10), the kernel's own"
    , "  // answer to 'no children'.  Without WNOHANG the call BLOCKS, which is what"
    , "  // Rt.hostReapBlocking asks for once every pipe has EOF'd."
    , "  waitpid: function ($pid, $status, $opts) {"
    , "    var pid = Number($pid);"
    , "    var rec = $children[pid];"
    , "    if (rec === undefined) { return $errnoSet(10); }"
    , "    var st = $childStatus(rec);"
    , "    if (st === null && (Number($opts) & 1) === 0) {"
    , "      while (st === null) {"
    , "        Atomics.wait($sleepCell(), 0, 0, 2);"
    , "        st = $childStatus(rec);"
    , "      }"
    , "    }"
    , "    if (st === null) { return 0n; }"
    , "    $wasmMem().setInt32(Number($status), st, true);"
    , "    delete $children[pid];"
    , "    return $pid;"
    , "  },"
    , "  // THE CHILD ARM'S OWN STEPS, UNREACHABLE BY CONSTRUCTION (see"
    , "  // `__osier_spawn` above): dup2/execvp/_exit would run in a forked child,"
    , "  // and this host has none.  `dup`/`kill`/`lseek` are the process and seek"
    , "  // seats no served path reaches (the synchronous prim runner owns them, and"
    , "  // that runner is not in the effect loop's reach — MEASURED)."
    , "  dup2: function ($a, $b) { return $execRefuse(\"dup2\"); },"
    , "  execvp: function ($f, $a) { return $execRefuse(\"execvp\"); },"
    , "  _exit: function ($c) { return $execRefuse(\"_exit\"); },"
    , "  fcntl: function ($fd, $cmd, $arg) { return 0n; },"
    , "  // THE TEMP FILE (`Rt.mkTmpAt`/`Rt.openBodyTmpfile`, reached from the body-"
    , "  // write path): mkstemp's contract is 'rewrite the template's XXXXXX in"
    , "  // place and answer an open fd', so the suffix is generated here, the file"
    , "  // is created exclusively ('wx' = O_CREAT|O_EXCL, mode 0600) and the name"
    , "  // is written BACK into the caller's buffer — the runtime reads it from"
    , "  // there (`unlink` is then its cleanup)."
    , "  mkstemp: function ($tmpl) {"
    , "    var v = $wasmMem();"
    , "    var p = Number($tmpl);"
    , "    var s = $cstr($tmpl);"
    , "    var at = s.lastIndexOf(\"XXXXXX\");"
    , "    if (at < 0) { return $errnoSet(22); }"
    , "    var abc = \"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789\";"
    , "    for (var attempt = 0; attempt < 100; attempt = attempt + 1) {"
    , "      var sfx = \"\";"
    , "      for (var k = 0; k < 6; k = k + 1) { sfx = sfx + abc.charAt(Math.floor(Math.random() * abc.length)); }"
    , "      var name = s.slice(0, at) + sfx + s.slice(at + 6);"
    , "      try {"
    , "        var fd = require('fs').openSync(name, 'wx+', 384);"
    , "        for (var j = 0; j < name.length; j = j + 1) { v.setUint8(p + j, name.charCodeAt(j)); }"
    , "        v.setUint8(p + name.length, 0);"
    , "        return BigInt(fd);"
    , "      } catch ($e) {"
    , "        if (String($e && $e.code) !== 'EEXIST') { return $errnoSet($errnoOf($e)); }"
    , "      }"
    , "    }"
    , "    return $errnoSet(17);"
    , "  },"
    , "  unlink: function ($path) {"
    , "    try { require('fs').unlinkSync($cstr($path)); return 0n; }"
    , "    catch ($e) { return $errnoSet($errnoOf($e)); }"
    , "  },"
    , "  // THE REMAINING PROCESS/SEEK SEATS: `dup` (the builtin's in-process child),"
    , "  // `kill` (signalling a child — a TRUST-BOUNDARY seat this arm deliberately"
    , "  // does NOT host: a served program can start a child but never signal one it"
    , "  // did not start) and `lseek` (the body-write temp file's seek, which node's"
    , "  // fd API cannot express — it has no lseek).  None of the three is in the"
    , "  // effect loop's reach (MEASURED: the synchronous prim runner that owns"
    , "  // them is not reached from Rt.hostRun); reaching one is the named refusal."
    , "  dup: function ($fd) { return $execRefuse(\"dup\"); },"
    , "  kill: function ($pid, $sig) { return $execRefuse(\"kill\"); },"
    , "  lseek: function ($fd, $off, $whence) { return $execRefuse(\"lseek\"); }"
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
    , "[" ++ ByteString.join "," (List.map jsString bridge.exports) ++ "].forEach(function ($k) {"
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
    , "// ============ THE FIXED CELLS, THE C STRINGS, THE ERRNO RULE (W7c) ============"
    , "// THE ERRNO CELL: the compiler reserved a fixed 4-byte cell below the arena"
    , "// and exported its address as `__host_cells` (Mid.Wasm.Emit); the module"
    , "// reads errno through `byteload(__errno_location(), 0)`, i.e. the LOW BYTE of"
    , "// a little-endian C int, which is what `setInt32(.., true)` writes for every"
    , "// errno value below 256.  Every syscall-shaped seat below writes the cell"
    , "// BEFORE it answers -1, so a caller that tests the answer and then reads"
    , "// errno sees the error of ITS OWN call."
    , "var $cellsAt = null;"
    , "function $hostCells() {"
    , "  if ($cellsAt === null) { $cellsAt = $wasmEx.__host_cells(); }"
    , "  return $cellsAt;"
    , "}"
    , "function $errnoSet(code) {"
    , "  $wasmMem().setInt32(Number($hostCells()), code, true);"
    , "  return -1n;"
    , "}"
    , "// THE ERROR MAPPING is node's `code` -> the C errno value the runtime compares"
    , "// against (ENOENT == 2 is `Rt.open`'s string-stream arm, EINTR == 4 is"
    , "// `Rt.readFull`'s retry).  An unmapped code answers EIO rather than 0, so a"
    , "// caller can never mistake an error for success."
    , "function $errnoOf($e) {"
    , "  var $c = ($e && $e.code) ? String($e.code) : \"\";"
    , "  var $t = { ENOENT: 2, EINTR: 4, EIO: 5, EBADF: 9, EAGAIN: 11, EWOULDBLOCK: 11, EACCES: 13, EFAULT: 14, EEXIST: 17, ENOTDIR: 20, EISDIR: 21, EINVAL: 22, ENFILE: 23, EMFILE: 24, ENOSPC: 28, EPIPE: 32, ERANGE: 34 };"
    , "  return $t[$c] !== undefined ? $t[$c] : 5;"
    , "}"
    , "// A C STRING in wasm memory.  `$cstr` decodes its bytes as UTF-8 (what a path,"
    , "// an env value or a symbol name means); `$cstrBytes` keeps ONE CHAR PER BYTE,"
    , "// which is the form `fnmatch` needs because libc matches BYTES, not"
    , "// characters."
    , "function $cstr(ptr) {"
    , "  var v = $wasmMem();"
    , "  var i = Number(ptr);"
    , "  var n = 0;"
    , "  while (v.getUint8(i + n) !== 0) { n = n + 1; }"
    , "  return new TextDecoder().decode($wasmRead(ptr, n));"
    , "}"
    , "function $cstrBytes(ptr) {"
    , "  var v = $wasmMem();"
    , "  var i = Number(ptr);"
    , "  var s = \"\";"
    , "  while (true) { var b = v.getUint8(i); if (b === 0) { break; } s += String.fromCharCode(b); i = i + 1; }"
    , "  return s;"
    , "}"
    , "// THE MIRROR: bytes + NUL into an arena buffer, the pointer back (a host seat"
    , "// that must RETURN a C string, e.g. `getenv`)."
    , "function $stageCstr(bytes) {"
    , "  var p = $wasmEx.__alloc(BigInt(bytes.length + 1));"
    , "  var v = $wasmMem();"
    , "  for (var i = 0; i < bytes.length; i = i + 1) { v.setUint8(Number(p) + i, bytes[i]); }"
    , "  v.setUint8(Number(p) + bytes.length, 0);"
    , "  return p;"
    , "}"
    , "// THE DIRECTORY HANDLES (the `glob` seat): `opendir` snapshots the names (node's"
    , "// readdirSync) into a host table and answers a NONZERO handle; `readdir`"
    , "// writes ONE glibc-shaped `struct dirent` into the handle's own arena buffer"
    , "// (19 zero bytes of d_ino/d_off/d_reclen/d_type, then d_name, which is the"
    , "// `entW + 19` the runtime reads) and answers its address, or 0 at the end."
    , "var $dirTab = [];"
    , "// ============ W8e: THE EFFECT LOOP'S HOST-LANE HELPERS ============"
    , "// THE DIRECTORY FDs.  `openat` with O_DIRECTORY (0x10000) is the effect loop's"
    , "// `Io.listDir`: the runtime then walks it with `getdents64(fd, ...)` and asks"
    , "// `fstatat(fd, name, ...)` per entry, so the fd needs a PATH on this side."
    , "// The snapshot is taken at open (node's readdirSync with file types) and the"
    , "// cursor lives here, exactly as the `glob` seat's `$dirTab` handle does."
    , "var $dirFds = {};"
    , "// THE SLEEP CELL: `Atomics.wait` needs a shared integer cell to wait ON, and"
    , "// nothing ever notifies it — the timeout is the whole wait."
    , "var $sleepCellArr = null;"
    , "function $sleepCell() {"
    , "  if ($sleepCellArr === null) { $sleepCellArr = new Int32Array(new SharedArrayBuffer(4)); }"
    , "  return $sleepCellArr;"
    , "}"
    , "// THE EXEC SEATS' ONE REFUSAL (see wasmExecDiagnostic): one named line, exit 1."
    , "function $execRefuse(what) {"
    , "  process.stderr.write(" ++ jsString wasmExecDiagnostic ++ " + \" [seat: \" + what + \"]\" + String.fromCharCode(10));"
    , "  process.exit(1);"
    , "  return 0n;"
    , "}"
    , "// ============ W8f: THE EXEC SEAM — THE CHILD, THE PIPES, THE REAP ============"
    , "// ONE wasm instance cannot fork, so the runtime's child arm is COMPILED BUT"
    , "// UNREACHABLE: `fork` is lowered to `__osier_spawn`, which starts a real"
    , "// process here and answers its REAL pid, so `pid == 0` is never true and the"
    , "// PARENT path (close the write ends, poll the read ends, waitpid) is the one"
    , "// that runs.  `runtime.mid` is untouched: the intercept is the emitter's."
    , "//"
    , "// THE PIPES ARE FILES, and that is the load-bearing choice.  The runtime"
    , "// polls its read ends and reads them with `read(2)` expecting EAGAIN (11)"
    , "// while the child lives and 0 (EOF) once it is gone.  node has no"
    , "// synchronous pipe API and its EVENT LOOP CANNOT RUN while the wasm side is"
    , "// executing, so an async stream would never deliver a byte.  A file the"
    , "// child inherits as stdout/stderr IS readable synchronously, and the two"
    , "// states a read must tell apart come from the child's exit rather than from"
    , "// the file: bytes present -> those bytes, none and the child running ->"
    , "// EAGAIN, none and the child exited -> 0."
    , "//"
    , "// THE EXIT IS READ FROM /proc/<pid>/stat.  node fills `child.exitCode` from"
    , "// its event loop, which does not run here, so the state field (3) and"
    , "// exit_code (52) are read straight from the kernel: state 'Z' is a zombie"
    , "// (exited, not yet reaped — nothing here runs the loop, so node reaps"
    , "// nothing) and exit_code IS the wait status the runtime decodes, for a"
    , "// normal exit and for a signal death alike (see $childStatus)."
    , "var $children = {};"
    , "var $pipes = {};"
    , "var $pipeSeq = 1000000;"
    , "var $lastPipes = [];"
    , "var $pipeFiles = 0;"
    , "function $mkPipe() {"
    , "  var path = require('os').tmpdir() + \"/osier-pipe-\" + process.pid + \"-\" + ($pipeFiles++) ;"
    , "  var fd = require('fs').openSync(path, 'w+');"
    , "  try { require('fs').unlinkSync(path); } catch ($e) { }"
    , "  var tab = { fd: fd, base: 0, eof: false, refs: 2, pid: 0 };"
    , "  var rd = $pipeSeq;"
    , "  var wr = $pipeSeq + 1;"
    , "  $pipeSeq = $pipeSeq + 2;"
    , "  $pipes[rd] = { tab: tab, w: false };"
    , "  $pipes[wr] = { tab: tab, w: true };"
    , "  var pair = { rd: rd, wr: wr, tab: tab };"
    , "  $lastPipes.push(pair);"
    , "  return pair;"
    , "}"
    , "function $pipeAvail(tab) {"
    , "  try { return require('fs').fstatSync(tab.fd).size - tab.base; }"
    , "  catch ($e) { return 0; }"
    , "}"
    , "// IS THE WRITER GONE?  On a real pipe the kernel answers this by itself;"
    , "// here the writer is a child process, so the answer comes from the child's"
    , "// own exit — and it must be asked HERE, not only in waitpid: the runtime's"
    , "// loop polls its pipes BEFORE it reaps, so a poll that waited for a reap"
    , "// would wait for a call that only the reap can make possible."
    , "function $tabEof(tab) {"
    , "  if (tab.eof) { return true; }"
    , "  if (tab.pid !== 0 && $children[tab.pid] !== undefined) {"
    , "    if ($childStatus($children[tab.pid]) !== null) { tab.eof = true; }"
    , "  }"
    , "  return tab.eof;"
    , "}"
    , "// THE CHILD'S EXIT, or null while it is still running.  `rec.out`/`rec.err`"
    , "// are the two pipe tabs; EOF on both is what the runtime's `oflags & 7`"
    , "// completion predicate is waiting for, and the child's exit is the only"
    , "// thing that can close them."
    , "function $childStatus(rec) {"
    , "  if (rec.exited) { return rec.status; }"
    , "  var st = null;"
    , "  try { st = require('fs').readFileSync(\"/proc/\" + rec.pid + \"/stat\", \"utf8\"); }"
    , "  catch ($e) { st = null; }"
    , "  if (st === null) { return null; }"
    , "  var close = st.lastIndexOf(\")\");"
    , "  if (close < 0) { return null; }"
    , "  var f = st.slice(close + 2).split(\" \");"
    , "  if (f[0] !== \"Z\") { return null; }"
    , "  rec.exited = true;"
    , "  // THE FIELD IS ALREADY A WAIT STATUS: the kernel stores `(code & 0xff) << 8`"
    , "  // for a normal exit and the SIGNAL NUMBER for a signal death, which is the"
    , "  // same encoding waitpid hands the runtime (MEASURED: `sh -c 'exit 3'`"
    , "  // reads 768, and Rt.waitStatusCode turns that into 3)."
    , "  rec.status = Number(f[49]) & 65535;"
    , "  rec.out.eof = true;"
    , "  rec.err.eof = true;"
    , "  return rec.status;"
    , "}"
    , "// THE SPAWN.  argv is a C `char**` in linear memory (`Rt.hostSingleCommandArgv`"
    , "// leaves one NUL-terminated), and the two pipes are the pair the exec leaf"
    , "// made immediately before its fork — it makes them, forks and never yields,"
    , "// so the last two are its own.  A command that cannot start answers a"
    , "// SYNTHETIC pid whose child has already exited 127 with the runtime's own"
    , "// two stderr lines: a failed exec is a normal completion of the effect,"
    , "// never a fork failure (the native child arm's `_exit(127)`)."
    , "function $osierSpawn(argc, argv) {"
    , "  var v = $wasmMem();"
    , "  var n = Number(argc);"
    , "  var base = Number(argv);"
    , "  var words = [];"
    , "  for (var i = 0; i < n; i = i + 1) {"
    , "    var sp = v.getBigInt64(base + i * 8, true);"
    , "    if (sp === 0n) { break; }"
    , "    words.push($cstr(sp));"
    , "  }"
    , "  var np = $lastPipes.length;"
    , "  // NO COMMAND LINE means a fork OUTSIDE the exec leaf (the synchronous prim"
    , "  // runner's pipeline/subshell forks pass 0, 0): this arm does not serve"
    , "  // them, so it refuses BY NAME rather than starting something wrong."
    , "  if (words.length === 0) { return $execRefuse(\"__osier_spawn\"); }"
    , "  if (np < 2) { return -1n; }"
    , "  var outP = $lastPipes[np - 2];"
    , "  var errP = $lastPipes[np - 1];"
    , "  $lastPipes.splice(np - 2, 2);"
    , "  var child = null;"
    , "  try {"
    , "    child = require('child_process').spawn(words[0], words.slice(1), {"
    , "      stdio: ['ignore', outP.tab.fd, errP.tab.fd],"
    , "      cwd: process.cwd(),"
    , "      env: process.env"
    , "    });"
    , "  } catch ($e) { child = null; }"
    , "  if (child === null || child.pid === undefined) {"
    , "    var msg = Buffer.from(\"shensh: \" + words[0] + \": not found\" + String.fromCharCode(10), \"utf8\");"
    , "    try { require('fs').writeSync(errP.tab.fd, msg); } catch ($e) { }"
    , "    var sid = $pipeSeq;"
    , "    $pipeSeq = $pipeSeq + 1;"
    , "    $children[sid] = { pid: sid, out: outP.tab, err: errP.tab, exited: true, status: 127 << 8 };"
    , "    outP.tab.pid = sid;"
    , "    errP.tab.pid = sid;"
    , "    return BigInt(sid);"
    , "  }"
    , "  child.unref();"
    , "  $children[child.pid] = { pid: child.pid, out: outP.tab, err: errP.tab, exited: false, status: 0 };"
    , "  outP.tab.pid = child.pid;"
    , "  errP.tab.pid = child.pid;"
    , "  return BigInt(child.pid);"
    , "}"
    , "// ONE timespec field pair from node's milliseconds (sec @0, nsec @8)."
    , "function $statTimes(v, p, ms) {"
    , "  var sec = Math.floor(ms / 1000);"
    , "  var nsec = Math.round((ms - sec * 1000) * 1000000);"
    , "  v.setBigInt64(p, BigInt(sec), true);"
    , "  v.setBigInt64(p + 8, BigInt(nsec), true);"
    , "}"
    , "// THE fnmatch(3) SUBSET with flags == 0: `*` (any run, `/` included — no"
    , "// FNM_PATHNAME), `?`, a `[...]` bracket expression (`!`/`^` negates, `a-z`"
    , "// ranges, a leading `]` is a literal) and `\\` escaping the next byte.  The"
    , "// answer is fnmatch's: 0 on a match, FNM_NOMATCH (1) otherwise."
    , "function $fnClass(p, pi, ch) {"
    , "  var i = pi + 1;"
    , "  var neg = false;"
    , "  if (i < p.length && (p.charAt(i) === \"!\" || p.charAt(i) === \"^\")) { neg = true; i = i + 1; }"
    , "  var ok = false;"
    , "  var first = true;"
    , "  while (i < p.length) {"
    , "    var c = p.charAt(i);"
    , "    if (c === \"]\" && !first) { return { ok: neg ? !ok : ok, next: i + 1 }; }"
    , "    first = false;"
    , "    if (c === \"\\\\\" && i + 1 < p.length) { i = i + 1; c = p.charAt(i); }"
    , "    if (i + 2 < p.length && p.charAt(i + 1) === \"-\" && p.charAt(i + 2) !== \"]\") {"
    , "      var lo = c.charCodeAt(0);"
    , "      var hi = p.charAt(i + 2).charCodeAt(0);"
    , "      var cc = ch.charCodeAt(0);"
    , "      if (cc >= lo && cc <= hi) { ok = true; }"
    , "      i = i + 3;"
    , "    } else {"
    , "      if (ch === c) { ok = true; }"
    , "      i = i + 1;"
    , "    }"
    , "  }"
    , "  return null;"
    , "}"
    , "function $fnMatchAt(p, pi, s, si) {"
    , "  while (pi < p.length) {"
    , "    var c = p.charAt(pi);"
    , "    if (c === \"*\") {"
    , "      while (pi + 1 < p.length && p.charAt(pi + 1) === \"*\") { pi = pi + 1; }"
    , "      if (pi + 1 === p.length) { return true; }"
    , "      for (var k = si; k <= s.length; k = k + 1) { if ($fnMatchAt(p, pi + 1, s, k)) { return true; } }"
    , "      return false;"
    , "    }"
    , "    if (c === \"?\") {"
    , "      if (si >= s.length) { return false; }"
    , "      pi = pi + 1; si = si + 1;"
    , "    } else if (c === \"[\") {"
    , "      if (si >= s.length) { return false; }"
    , "      var r = $fnClass(p, pi, s.charAt(si));"
    , "      if (r === null) {"
    , "        if (s.charAt(si) !== \"[\") { return false; }"
    , "        pi = pi + 1; si = si + 1;"
    , "      } else {"
    , "        if (!r.ok) { return false; }"
    , "        pi = r.next; si = si + 1;"
    , "      }"
    , "    } else {"
    , "      if (c === \"\\\\\" && pi + 1 < p.length) { pi = pi + 1; c = p.charAt(pi); }"
    , "      if (si >= s.length || s.charAt(si) !== c) { return false; }"
    , "      pi = pi + 1; si = si + 1;"
    , "    }"
    , "  }"
    , "  return si === s.length;"
    , "}"
    , "// THE CLOSURE HANDLE TABLE (W7d, plan §2 D3(iii)).  A JS closure that crosses"
    , "// INTO wasm cannot travel as a JS value: the wasm side stores it in linear"
    , "// memory, where a tag-6 cell's payload word 0 is a HANDLE into this table."
    , "// The table is the host's, so a cell can be copied anywhere inside wasm (a"
    , "// cons, a vector, a record field) and still name the same function when it"
    , "// comes back out.  It is APPEND-ONLY and nothing ever removes a function: the"
    , "// boundary's `__reset` never touched this table (and is a no-op now — the"
    , "// arena is monotone), so a handle stays valid for the life of the run.  Ids"
    , "// are per-run and handed out in boxing order,"
    , "// so they are not part of the emitted bytes (nothing here is compile-time)."
    , "var $fnTab = [null];"
    , "var $fnIds = new Map();"
    , "function $fnIdOf(f) {"
    , "  var id = $fnIds.get(f);"
    , "  if (id === undefined) {"
    , "    id = $fnTab.length;"
    , "    // GC U6: A TAG-6 CELL'S BODY 2 IS `handle + 1` AND THE CELL IS SCANNED,"
    , "    // so an id ≡ 6 (mod 8) would put `111` — the runtime's reserved dead-body"
    , "    // tag — where the marker walks.  Skipping that residue keeps every"
    , "    // handle's tagged word a tag-1 (out-of-heap, ignored) or fixnum word."
    , "    if (id % 8 === 6) { id = id + 1; $fnTab.push(null); }"
    , "    $fnTab.push(f); $fnIds.set(f, id);"
    , "  }"
    , "  return BigInt(id);"
    , "}"
    ] ++ boundaryBoxText layout ++ frameText layout ++ [
      ""
    ]
