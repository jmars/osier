module Mid.WasmModule exposing (compileEntry, word32ProbeModule)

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
-- W2'S SEEDING RULE (this unit) replaces W1's refusal: walking the front-end
-- half from the entry, every edge that names a MID key seeds the wasm reach,
-- and the JS emitter lowers that edge to a BOUNDARY CALL (`Mid.Js.Emit`'s
-- `$bnd`).  The edges are:
--
--   * a `PrimApp` whose prim `Mid.Rt.impls` maps to a mid key — but ONLY when
--     that key is in `servedSeats` below, i.e. when this emitter can lower the
--     seat's body (plan §3 W2: "keep W1's loud per-constructor refusals for
--     everything beyond the chosen seats").  A prim outside the served set is
--     NOT a refusal: it keeps its `Mid.Js.Emit` shim, which is the W2 subset
--     rule and W6's deletion target;
--   * a `GRef` whose key is a mid defun, which becomes a boundary call (an
--     applied one; a bare reference would need a closure value across the
--     boundary and is refused loudly by `Mid.Js.Emit`).
--
-- A program that reaches NO seeded edge emits exactly what W1 emitted (the JS
-- text alone, byte-identical), which is what keeps the landed JS baselines
-- unmoved; a program that does reach one carries the module + the host.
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
-- ======================== WHAT W3 ADDS ========================
-- USER-WRITTEN `.mid` MODULES (plan §2 D5): the group's `groupMids` are loaded
-- through the QBE lane's own two-phase loader (`Mid.QbeModule.loadUserMids`),
-- their export schemes join the checker's env (so an Osier source may name a
-- mid key by qualified name), their defuns are spliced into the MID half by
-- the runtime's own `MidRt.spliceSurface`, and a front-end reference to such a
-- key seeds the wasm reach exactly as an Rt key does — `Mid.Js.Emit` lowers it
-- to the W2 boundary call.  A mid defun's `RawCall` to another defun of this
-- compile is a reach edge (`grefs`), so the callee lands in the module.
--
-- ======================== WHAT W3 DOES NOT DO ========================
-- `Rt.main`'s boot synthesis and printing inside wasm (W4), the wasm2js
-- fallback (W5), and the deletion of the JS-side runtime transcription (W6).

import Dict exposing (Dict)
import Elm.Syntax.File as File
import Elm.Syntax.Range exposing (Range)
import Mid.Audit as Audit
import Mid.Ir exposing (Defun, Exp(..), LetBinder(..), Match(..), RawUnit(..), TailTarget(..), UnsafeNode(..), ValuePath(..))
import Mid.Js.Emit as JsEmit
import Mid.Module as MidModule
import Mid.Qbe.Types as QbeTypes
import Mid.QbeModule as QbeModule
import Mid.Rt as MidRt
import Mid.RtLayout as RtLayout
import Mid.TaintCheck as TaintCheck
import Mid.Wasm.Bin as WasmBin
import Mid.Wasm.Emit as WasmEmit
import Set exposing (Set)
import Type.Check as Check
import Type.Env as Env exposing (Env)
import Type.Representation as Rep exposing (Type)


{-| The program plus the KEY SETS that say which half each defun belongs to.
`defuns` is the merged set the reaches walk (so a key that names nothing is
still a loud error); `frontKeys` is the audited front end's output and
`rtKeys` is `rt.programPair`'s two halves — the runtime's prim and GC seats.

`floatParams` / `floatResults` are todo #4a's BOUNDARY FLOAT FACTS, computed
from the checker's schemes (`floatFactsOf`): the BOXING SHAPE of each
parameter (`Mid.Js.Emit.FloatShape`) and of each defun's result.  The JS half
reads them where a value crosses into wasm (`Mid.Js.Emit`'s `FloatFacts`),
because the JS number type cannot carry the tag itself.  R1 (w324's residual)
is why they are SHAPES and not flags: a container's ELEMENTS need the tag too.
-}
type alias Program =
    { defuns : Dict String Defun
    , frontKeys : Set String
    , rtKeys : Set String
    , userKeys : Set String
    , floatParams : Dict String (List JsEmit.FloatShape)
    , floatResults : Dict String JsEmit.FloatShape
    }


{-| The MID half's key set: the runtime's two halves UNION the group's user
`.mid` defuns (W3).  An entry key, a seed and a mid-walk step are all tested
against this — `rtKeys` alone would refuse a user module's own key.
-}
midKeys : Program -> Set String
midKeys program =
    Set.union program.rtKeys program.userKeys


{-| Compile ONE group to the split artifact: JavaScript text for a front-end
entry, the base64-embedded wasm module + its host for a mid entry.

`typeCtlLit` is the front end's literal-flip switch, threaded here so this lane
lowers exactly the tree the QBE and JS lanes do for the same flags.

`moduleMb` is THE PROGRAM'S MEMORY BUDGET, in MiB — the host's
`OSIER_MODULE_MB` (`run.js`'s `qbeModuleMb`, the self-host artifact's
`Doors.moduleMb`), converted to the module's declared page count here and
handed to the emit (`Mid.Wasm.Emit.pinnedMaxPages`'s doc has the why).  64 is
the default and reproduces every existing artifact byte for byte.
-}
compileEntry : MidRt.Runtime -> Int -> Int -> List String -> List String -> List String -> String -> Bool -> Result String String
compileEntry rt wordWidth moduleMb corpusSources groupSources groupMids entryKey typeCtlLit =
    case layoutOf wordWidth of
        Err msg ->
            Err msg

        Ok layout ->
            compileEntryAt layout rt moduleMb corpusSources groupSources groupMids entryKey typeCtlLit


{-| MiB to 64 KiB pages: the ONE conversion, so a caller states the budget in
the unit the host knob is written in.
-}
modulePages : Int -> Int
modulePages mb =
    mb * 16


{-| THE VALUE-LAYOUT SELECTION (VAL-REMOVAL V2/J1/J2): the js/wasm lane's ONE
`RtLayout.ValLayout` instance.  `QBE_WORDWIDTH=32` is the 4-byte word
(`word32Layout`) and every other width is refused BY NAME here as well as in
`run.js`, so a caller that bypasses the CLI (a test, a script) cannot compile a
representation nobody asked for.

THE VAL ARM'S `not wordVal -> valLayout` BRANCH IS GONE (VAL-REMOVAL 0.4): it was
reachable only from a caller that bypassed the CLI, and the 40-byte cell it
answered with is not a representation any more (0.3 deleted its text).  The
js/wasm lane's own val-cell arms are 0.7's.
-}
layoutOf : Int -> Result String RtLayout.ValLayout
layoutOf wordWidth =
    if wordWidth == 32 then
        Ok RtLayout.word32Layout

    else
        Err ("wasm: the js lane has no "
                ++ ByteString.fromInt wordWidth
                ++ "-bit word — a 64-bit word does not fit a JS number (BigInt is parked, plan F1); set QBE_WORDWIDTH=32"
            )


{-| THE WIDTH-32 LAYOUT PROBE (V2/J2, R5): the word32 instance's module-level
emit-shape check.  It compiles and (the row asserts) `WebAssembly.validate`s;
its layout constants are the `word32Layout` fields the emitter read.
-}
word32ProbeModule : Result String WasmBin.Bytes
word32ProbeModule =
    WasmEmit.word32ProbeModule RtLayout.word32Layout


{-| THE WORD32 PROGRAM GATE IS OPEN (J4/J6).  The 4-byte word IS this lane's
value model — the boundary marshalling (`wordHelperFunc`'s word twins, proved by
`tools/wasm/w32-boundary-probe.js`), the boot printer, the JS host's word half
and the in-wasm seats (`wordTagIsBytes`/`wordPayloadBytes`/`wordField32Bytes`/
`wordMkValueBytes` and the arms that reach them) — so a w32 program compiles and
runs.  `compileEntryAt` therefore has no refusal branch: `isWord32Layout` is a
SELECTION check (`layoutOf` answers that one instance), not a gate.

THE LANE'S PROOF IS THE GATE'S ROW SET, not a frozen baseline (ledger #1249):
`tests/elm-fixtures/run-elm-gate.sh` compiles `jsrun`/`jsfallback` artifacts
through this door at `QBE_WORDWIDTH=32`, runs each under `node`, and requires
its stdout to equal the SAME `expected/<name>.txt` the native twin checks in
that same run.  THE FRONTIER — what w32 does not do yet — is named there beside
the lists, so an unregistered row says so instead of silently proving nothing:
the two closure marshalling seats (`__box_lambda`/`__unbox_lambda`) still TRAP
by design at this width, and the first end-to-end row is `nested`.
-}


compileEntryAt : RtLayout.ValLayout -> MidRt.Runtime -> Int -> List String -> List String -> List String -> String -> Bool -> Result String String
compileEntryAt layout rt moduleMb corpusSources groupSources groupMids entryKey typeCtlLit =
    -- W3: the group's user `.mid` modules are loaded FIRST, through the QBE
    -- lane's own two-phase loader (`Mid.QbeModule.loadUserMids`: parse all,
    -- then check+lower each against the runtime's exported keys UNION every
    -- user module's export) — the same door `Mid.QbeModule.compileGroup`
    -- opens, so a `.mid` the native lane accepts is accepted here and a
    -- refusal is the lane's own rendered message, not a second wording.
    case QbeModule.loadUserMids rt groupMids of
        Err msg ->
            Err msg

        Ok userModules ->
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
                                                                            userModules
                                                                            groupSources
                                                                            |> Result.andThen (\program -> emitSplit (modulePages moduleMb) layout rt.valParams program entryKey)
                                                                    )
                                                        )
                                            )
                                )
                    )


{-| THE SERVED SEATS: the prims whose `Mid.Rt` seats this compile lowers INTO
WASM and calls across the boundary.  Each row names the prim, and its `(arity,
Rt key)` comes from `Mid.Rt.impls` — the runtime's one prim table — so a row can
never disagree with the runtime about either.

THE SET IS THE PROVEN SET, and that is the W6 finding, MEASURED rather than
assumed.  W6's goal was the WHOLE table (U2's JS seat per prim deleted); the
measurement says the wasm emitter cannot lower most of it, because its raw-node
coverage is the PRINTER's closure (W4), not the prim surface.  Serving all 84
rows and re-running the 148-row parity sweep moved 43 of the 108 matching rows
(measured, in this worktree: 71 MATCH / 75 REFUSE), each refusal naming the node
that stops it:

  * `RawVecStore` (59 rows) — `Rt.vecStorePlain`'s write barrier;
  * `WithRoots` (30) — the GC rooting discipline;
  * `RawUn RFToI32` (6) — wasm's trunc TRAPS where the native lane's sentinel
    does not, a semantic decision;
  * a condition whose class the emitter cannot tell (13);
  * then, past those, `rt_glob_addr` (the GC's globals, 7 rows) and a closure
    crossing BACK from wasm (6 rows) — the GC ABI, not a lowering detail.

So W6 serves the seats it can PROVE with the language gate's own sweep — the W2
seven plus `=`, which the JS half's own `Case` tests and `!=` call (`matchSeats`
below), so that `Rt.=`'s JS transcription is deleted and every equality the
emitted program performs is the runtime's own — and every other prim keeps its
U2 JS seat until the emitter covers its closure.  `assoc` was in this set and was
TAKEN BACK OUT on measurement: its result is a record PAIR, a record field can
hold a closure, and a closure could not cross back from wasm, so serving it
turned 7 sweep rows into `a closure cannot cross back from wasm`.  The subset is
a NAMED, measured blocker on `handoff-jsbackend-w6-result`, not a silent choice.

W7d puts `assoc`, `snd`, `cons` and `@p` back on the list: the closure HANDLE in
the boundary ABI (`Mid.Wasm.Emit`'s `__box_lambda`/`__unbox_lambda`,
`Mid.Js.Emit`'s `$fnTab`) is what that blocker was waiting for, so a record PAIR
or a list can now carry a closure out of wasm and still name the same JS
function.
-}
servedSeats : Dict String ( Int, String )
servedSeats =
    List.filterMap
        (\prim ->
            Maybe.map (\impl -> ( prim, ( impl.arity, impl.key ) )) (MidRt.primImpl prim)
        )
        servedPrims
        |> Dict.fromList


{-| W7a's seat list, extended and re-probed by W7b.  For every prim
below the seat probe was run: reach from the seat's `Mid.Rt.impls` key over
the mid half, `emitBoundaryModule` over that closure, and the closure's IMPORT
set collected.  A seat is here only if BOTH answers are clean —

  1. the closure LOWERS (no node the emitter refuses), and
  2. the closure's rawcall/extern seats are all in the host's `env` table.

A seat that fails either one is NOT here, because serving it would turn a
program that merely USES that prim into a link-time or compile-time failure
where it has a working JS seat today.

WHY (2) IS A REAL BOUND AND NOT CAUTION: `Mid.Js.Emit`'s `$wasmEnv` used to
implement exactly `__osier_entry`, `osier_stack_overflow`, `getpid`, `write`,
`exit`, `rt_halt`, `malloc`, `free`, `strtod`, `strfromd`.  A served seat whose
closure rawcalls anything else instantiates to `LinkError: … function import
requires a callable` — MEASURED on the first cut of this list (`open` ->
`openat`, `intern`/`value` -> `rt_glob_addr`).  W7c is the unit that GREW that
table (libm, `openat`/`read`/`close`/`__errno_location`, `chdir`/`getcwd`/
`getenv`/`setenv`, `rt_glob_addr`, and the directory seats `opendir`/`readdir`/
`closedir`/`fnmatch`), so the second class below is now empty.

THE EXCLUDED SEATS, by the answer that excluded them (W7b's re-probe re-ran
this for all 74 prims AFTER the emitter gained its `WithRoots` arm: every one of
them now LOWERS, so the "does not lower" class is empty):

  * a closure crossing BACK out of wasm — CLOSED BY W7d, and kept here as the
    record of what the closure HANDLE was for: `$boxVal` used to box a JS
    closure as an inert tag-6 `__box_lambda()` cell, so a value that CARRIED one
    and was built on the wasm side died in `$unboxVal`'s tag-6 arm.  That is
    what took `assoc`/`snd` off this list in W6 and `cons`/`@p` in W7b (serving
    the latter turned four previously-matching sweep rows hard-failed:
    arraybasic, arraystress, dictbasic, setops).  Those four seats are served
    now;
  * an import the host does not provide — CLOSED BY W7c for every seat but one.
    W7b's list was `open`/`read-file-as-string` (`openat`/`read`/`close`/
    `__errno_location`), `read-byte`/`close` (`read`/`close`/`rt_glob_addr`),
    `intern`/`value` (`rt_glob_addr` — the GC ABI), `cd` (`chdir`),
    `getcwd`/`getenv`/`setenv` (their own names), `glob` (`opendir`/`readdir`/
    `closedir`/`fnmatch`/`rt_glob_addr`), the whole float kernel
    `sqrt`/`log`/`logBase`/`sin`/`cos`/`tan`/`asin`/`acos`/`atan`/`atan2`/
    `round`/`floor`/`ceiling` (libm: `sqrt`, `log`, `sin`, … `floor`, `ceil`),
    and `exec-plan`.  All of them are on the list above.  `exec-plan` was the
    LAST one: its import set is a PROCESS-SPAWNING host (`fork`/`execvp`/`pipe`/
    `waitpid`/`dup`/`dup2`/`mkstemp`/`unlink`/`kill`/`lseek`/`_exit`, 23 seats
    in all), and W8f built that host — `fork` is INTERCEPTED into
    `__osier_spawn` and every other seat is in `$wasmEnv` — so the rule that
    kept it off the list no longer binds.  Its entry in the list records the
    measured verdicts (`handoff-js-selfhost-result` obs 44: twelve LINK, three
    print their pins, the pipeline/redirect ones refuse at a NAMED run-time
    seat).

Those two classes are the W7b boundary, and each one is a host-side or GC-side
gap, not an emitter gap — the emitter lowers every seat above.  W7b CLOSED the
third class: `WithRoots` used to stop `cons`, `@p`, `shen.str->bytes`,
`recToChain`, `glob` and `exec-plan`, and it is now the documented no-op the QBE
lane makes it (`Mid.Wasm.Emit`'s arm), which is what puts the first four on the
list above; `glob`/`exec-plan` stayed off it on their imports alone, and W7c's
host table is what puts `glob` on, W8f's exec seam what puts `exec-plan` on.

A FOURTH BOUND, MEASURED AFTER THE LIST ABOVE WAS FIXED, and NOT one this list
can answer: the wasm2js FALLBACK path (`OSIER_NO_WASM=1`, tools/wasm/
wasm-fallback.sh) HANGS on programs that reach some of the newly served seats —
`arraybasic` (absvector/address->) and `Str.padLeft`/`Str.width` (char-code)
hang, and `String.toFloat` (strToFloat) prints differently than the wasm path.
The wasm path itself is correct (the 153-row sweep is byte-identical to its
baseline) and the fallback is `handoff-jsbackend-w5b-result`/U4b's path, so the
defect is recorded on `handoff-jsbackend-w7a-result` rather than papered over by
un-serving the seats: a served seat that the fallback cannot run is a finding
for the fallback's owner, not a reason to keep a JS copy of the runtime.
(W7d RE-MEASURED the first of those on a container that has binaryen: arraybasic
is 3-way IDENTICAL — wasm, sidecar, WebAssembly-undefined — at 20799, so the
arraybasic half of this bound no longer reproduces; the `Str.*` and
`String.toFloat` halves were not re-run.)
-}
servedPrims : List String
servedPrims =
    [ -- the W2 seven plus `=` (the JS half's own Case tests and != call it)
      "number?"
    , "string?"
    , "cons?"
    , "empty?"
    , "c-strlen"
    , "<-address"
    , "getpid"
    , "="
    -- the arithmetic / comparison / bitwise families (W7a: the bitwise half
    -- needed the i32 RawBin arms, `pow` needed RBitAnd)
    , "+"
    , "-"
    , "*"
    , "/"
    , "pow"
    , "f/"
    , "<"
    , "<="
    , ">"
    , ">="
    , "bitwise-and"
    , "bitwise-or"
    , "bitwise-xor"
    , "bitwise-not"
    , "bitwise-shift-left"
    , "bitwise-shift-right"
    , "bitwise-shift-right-zf"
    -- string and vector readers / builders
    , "char-code"
    , "substring"
    -- DUAL STRING: the code-point seats (runtime.mid).  They are ordinary
    -- runtime defuns, so the wasm module can serve them exactly like the
    -- byte seats above; without the rows every js/wasm program that calls
    -- String.length/slice/... is refused "not served by this compile's
    -- wasm module".
    , "cp-length"
    , "cp-index"
    , "cp-slice"
    , "cn"
    , "repeat"
    , "joinPrim"
    , "shen.bytes->string"
    , "absvector"
    , "address->"
    -- the record builders (recGet/recUpd/recInsert; assoc/snd stay JS, above)
    , "recGet"
    , "recUpd"
    , "recInsert"
    -- the empty list: the only DESUGAR seat that qualifies (`buildList`'s and
    -- `buildRecord`'s tail), and the reason `desugarSeatEdges` exists
    , "emptylist"
    -- W7b: the two seats the WithRoots no-op unblocks whose RESULTS cannot carry
    -- a closure.  Their closures need only imports the host HAS (MEASURED, per
    -- seat, by the W7b re-probe: recToChain -> write,exit,strfromd,strtod,
    -- malloc,free; shen.str->bytes adds rt_halt) — which is why the emitter's
    -- WithRoots arm was the whole of their blocker.
    , "recToChain"
    , "shen.str->bytes"
    -- W7d: THE CLOSURE-CARRYING SEATS, which W6 and W7b both had to leave on the
    -- JS half.  `cons`/`@p` are the pair builders (so they carry whatever the
    -- program puts in a list, a tuple or a record field — closures included) and
    -- `assoc`/`snd` are the record desugars' readers (`buildRecordGet`, and the
    -- record PAIR a `RecordLit` builds).  Serving them was blocked by the
    -- BOUNDARY, not the emitter: a JS closure boxed as an inert tag-6 cell made
    -- every wasm-built list/record that carried one die in the host's tag-6
    -- unbox arm.  The closure HANDLE (`__box_lambda`/`__unbox_lambda` +
    -- `Mid.Js.Emit`'s `$fnTab`) removes that bound.  Both rules above are
    -- MEASURED on this tree: the seats LOWER (a program reaching all four emits,
    -- so no node of their closures is refused) and every import the module then
    -- declares is a host seat — read back from the emitted module with
    -- `wasm2wat`, the import section of a program that reaches `cons`/`@p`/
    -- `assoc`/`snd` is exactly `__osier_entry osier_stack_overflow getpid* write
    -- exit rt_halt malloc free strtod strfromd`, all of them `$wasmEnv` keys
    -- (`getpid` is not reached here, hence the star), so the module instantiates
    -- instead of failing at link time.  END TO END: the four sweep rows W7b broke
    -- (arraybasic/arraystress/dictbasic/setops) are MATCH again, and a /tmp probe
    -- carries closures through all four seats and APPLIES them after
    -- (`handoff-jsbackend-w7d-result` obs 2-4).
    , "cons"
    , "@p"
    , "assoc"
    , "snd"
    -- the float/number conversions and the I/O seats whose imports the host has
    , "str"
    , "strToFloat"
    , "truncate"
    , "isNaN"
    , "isInfinite"
    , "write-byte"
    -- ============ W7c: THE HOST ENV TABLE'S NEW SEATS ============
    -- Every seat below was excluded in W7b for ONE reason: its closure calls an
    -- import `Mid.Js.Emit`'s `$wasmEnv` did not implement.  W7c implemented them
    -- (libm, `openat`/`read`/`close`/`__errno_location`, `chdir`/`getcwd`/
    -- `getenv`/`setenv`, `rt_glob_addr` and the directory pair), so the rule that
    -- put them off the list now admits them.  The per-seat import sets are
    -- MEASURED (the W7a/W7b probe, re-run on this tree: reach from the seat's key,
    -- `emitBoundaryModule` over the closure, collect the imports) and each group
    -- below names what its closure asked for.
    --
    -- THE FLOAT KERNEL: `sqrt` (and the rest of the ten `d -> d` seats) import
    -- exactly `sqrt`/`log`/`sin`/`cos`/`tan`/`asin`/`acos`/`atan`/`atan2`;
    -- `logBase` imports `log` alone (it is composed in mid code); `round`/
    -- `floor`/`ceiling` import `floor`/`ceil` plus `write`/`exit` (their NaN/
    -- Infinity arm halts through `Rt.die`).  `isNaN`/`isInfinite` were already
    -- served — they are IEEE arithmetic, not libm.
    , "sqrt"
    , "log"
    , "logBase"
    , "sin"
    , "cos"
    , "tan"
    , "asin"
    , "acos"
    , "atan"
    , "atan2"
    , "round"
    , "floor"
    , "ceiling"
    -- THE CWD AND THE ENVIRONMENT: `getcwd` -> `getcwd`, `cd` -> `chdir`,
    -- `getenv`/`setenv` -> themselves.  All four are the C seats over node's
    -- `process.cwd`/`process.chdir`/`process.env`.
    , "getcwd"
    , "cd"
    , "getenv"
    , "setenv"
    -- FILE I/O: `open` -> `openat` + `__errno_location` + `rt_glob_addr` (its
    -- ENOENT arm registers the path as a STRING stream, which is the runtime's
    -- own registry at GLOBALS words 14/15); `read-byte` -> `read` +
    -- `__errno_location` + `rt_glob_addr`; `close` -> `close` + `rt_glob_addr`
    -- (the string-stream arm); `read-file-as-string` -> `openat` + `read` +
    -- `close` + `__errno_location`.  This is the seat group that also proves the
    -- errno cell: `Rt.open` decides "missing file" by
    -- `byteload(__errno_location(),0) == 2`, and `Rt.readFull` retries on 4.
    , "open"
    , "read-byte"
    , "close"
    , "read-file-as-string"
    -- THE GC ABI'S FIXED CELLS: `intern` and `value` import `rt_glob_addr` (the
    -- intern table hangs off GLOBALS words 8208..8210) plus `malloc`/`free`,
    -- which the host already had.  The compiler reserves that block below the
    -- arena (`Mid.Wasm.Emit`'s `__host_cells`), zero at boot, which is the state
    -- both seats expect.
    , "intern"
    , "value"
    -- GLOB OVER node's fs: `glob` -> `opendir` + `readdir` + `closedir` +
    -- `fnmatch` + `rt_glob_addr` + `malloc`/`free`/`rt_halt`.  The directory
    -- seats answer glibc shapes — a nonzero handle, a `struct dirent` whose
    -- `d_name` is at +19 (the offset the runtime reads), fnmatch's 0/1 — and the
    -- matcher is the flags==0 POSIX subset (`*`, `?`, `[...]`, `\`).
    , "glob"
    -- THE EFFECT HOST'S PROCESS SEAT: `exec-plan` — the worker driver's prim,
    -- so it is what every `Platform.worker` program reaches.  It was the LAST
    -- seat off this list and it came off on the SAME rule as every group above,
    -- not by relaxing it: its closure's 23 imports are ALL host seats now.
    -- `fork` is not an import at all any more (`Mid.Wasm.Emit` INTERCEPTS it
    -- into `__osier_spawn`, so the child is a real process the host reaps), and
    -- the rest are W8f's exec seam in `Mid.Js.Emit`'s `$wasmEnv`: `pipe` (a
    -- temp file the child inherits, the ends named in the caller's 8-byte
    -- `*HostPipe`), `waitpid` (the parent's poll loop, the status word read from
    -- `/proc/<pid>/stat`), `mkstemp`/`unlink` (the body-write temp file),
    -- `dup2`/`execvp`/`_exit` (the forked child's own steps — REFUSED BY NAME,
    -- because the intercept means they never run; reaching one is a bug and
    -- must be loud), `dup`/`kill`/`lseek` (the process/seek seats no served path
    -- reaches), plus the W7c file/cwd/env group (`openat`/`read`/`close`/
    -- `chdir`/`getenv`/`getcwd`/`rt_glob_addr`).  MEASURED, all twelve
    -- `Platform.worker` fixtures LINK; the three whose plan the seam hosts
    -- exactly (taskpure, taskseq, execenv) print their native pins byte for
    -- byte, and the pipeline/redirect ones refuse at the host's NAMED run-time
    -- seat instead of at compile time (docs/js-backend.md frontier (c)).
    , "exec-plan"
    ]


{-| THE SPLIT ITSELF: which half owns the entry, that half's reach from it, and
the emission.
-}
emitSplit : Int -> RtLayout.ValLayout -> Dict String (List Bool) -> Program -> String -> Result String String
emitSplit pages layout valParams program entryKey =
    if Set.member entryKey program.frontKeys then
        emitFront pages layout valParams program entryKey

    else if Set.member entryKey (midKeys program) then
        reach program (midKeys program) entryKey []
            |> Result.map List.reverse
            |> Result.andThen (emitWasm pages layout valParams program entryKey)

    else
        Err ("wasm: unknown global referenced: " ++ entryKey)


{-| THE FRONT-END ENTRY: the front half's reach, the wasm seeds its edges name,
and the emission.

W4: the artifact ALWAYS carries a wasm module now, because the wasm module drives
the boot (plan §2 D4, option A) — `Rt.printValue` and the defuns it reaches are
seeded here, so the print of the entry's value is the RUNTIME's own printer
lowered to wasm, not the JS transcription.  The edges the front end names are
seeded after it, so a program that also calls a mid defun gets one module with
both.
-}
emitFront : Int -> RtLayout.ValLayout -> Dict String (List Bool) -> Program -> String -> Result String String
emitFront pages layout valParams program entryKey =
    case reachFront program entryKey [] [] of
        Err msg ->
            Err msg

        Ok ( keys, seeds ) ->
            let
                frontDefuns =
                    List.filterMap (\k -> Dict.get k program.defuns) (List.reverse keys)
            in
            reachSeeds program (List.reverse (bootSeeds ++ seeds)) []
                |> Result.andThen
                    (\reached ->
                        let
                            ordered =
                                List.reverse reached
                        in
                        WasmEmit.emitBoundaryModuleAtWithPages pages layout valParams MidRt.rawAbi program.defuns ordered
                            |> Result.andThen
                                (\bytes ->
                                    JsEmit.emitProgramWasm
                                        layout
                                        { b64 = WasmBin.base64 bytes
                                        , exports = "__boot" :: ordered
                                        , seats = servedSeats
                                        , entry = entryKey
                                        , modulePages = pages
                                        }
                                        { entry =
                                            Maybe.withDefault (JsEmit.FScalar False)
                                                (Dict.get entryKey program.floatResults)
                                        , params = program.floatParams
                                        }
                                        frontDefuns
                                        entryKey
                                )
                    )


{-| THE BOOT'S SEEDS: the runtime's printer, which the wasm-side boot calls after
it has the entry's value from the `__osier_entry` import.  Its own reach is the
printer's closure (pvV/pvRec/pvS/pvZ/pvN/pvByte/pvNeed + numText/digitCount/
numFill + floatText/fShortest/fRender/fExpAt/fExpGo/fDigit/fEmitByte/fEmit +
cStrLenGo/byteCopyGo/copyWords/copyWordsGo + die) — MEASURED, 24 defuns, and no
allocator: the only allocations on the print path are `allocraw` (a node the
emitter maps to the bump heap) and the libc `malloc`/`free` the buffer state
block uses, which are host seats.

`Rt.hostIsProgram` is the SECOND seed (todo #4b): `Rt.main` asks it before it
decides whether to drive the effect loop, and the wasm boot asks the same
predicate with the same defun, so this arm can never disagree with the native
one about what a Program is.  Its closure is three defuns (hostIsProgram +
cStrEq + cStrEqGo) and NO import — MEASURED — so seeding it costs every
artifact three functions and nothing else.

W8e ADDS `Rt.hostRun` — THE EFFECT LOOP ITSELF — and that is the unit's whole
point: `__boot` now takes the same branch `Rt.main` takes (Program ->
`Rt.hostRun(entry, modelslot)`, then print the model), so a `Platform.program`
runs inside wasm instead of being refused.  The reach it brings is the host
lane: MEASURED 180 defuns over this tree's runtime.mid (the loop, the Cek
core, the effect leaves, the exec plan, the appliers, the heap policy), and it
LOWERS — the only node the emitter still lacked was `RawAllocN` (the frame
block behind `Stat st;`/`HostTs t;` and the auto-cells of loop-carried word
locals), ported in `Mid.Wasm.Emit` for this unit.  The walk stops at the three
`synthesizedKeys` (`Rt.gcAlloc`/`Rt.collect`/`Rt.gcInit`), so the region
collector's own half of the runtime — and its `mmap` — never enters an
artifact.

THE COST IS PAID BY EVERY ARTIFACT, not only effect ones: the seeds are
unconditional, so a plain program's module carries the host lane too (the
alternative — deciding at compile time — would move sweep verdicts, which the
plan's W8e forbids).  `rtl1.elm`'s artifact is the size measurement in the
result node.

W8c ADDS the CLOSURE APPLIERS — `Rt.apply` and `Rt.hostCall` — so that a closure
VALUE works inside wasm without waiting for W8e's `Rt.hostRun`.  What they reach
is the whole apply family: `Rt.hostCall` -> `Rt.apply-at` -> `Rt.callArity` ->
the `rt_callN` dispatchers (the table, W8b), and `Rt.apply-at`'s PARTIAL arm ->
`Rt.applyPartGo` -> `allocvec`/`Rt.allocKind`/`Rt.copyWords`/`Rt.rootPushPtr`,
plus `Rt.apply` -> `Rt.applyGo` (the captures-built cell).  MEASURED: the whole
chain LOWERS with no refusal (no `Lam`/`GRef`/under-applied `App` appears in the
runtime's reach — a closure cell there is built by `Rt.closure`/`Rt.applyPartGo`
out of `mkval`/`wstore`, which this emitter already lowers), and it costs a
front-end artifact +7,606 B on `rtl1.elm` (56,841 -> 64,447 B, both MEASURED at
this cut: the base figure from a pristine 532009b tree, the fixed one from this
branch).  The cost is why the seeds are here rather than in a probe: the day a
servable seat applies a closure the chain is already emitted, and the day W8e
seeds `Rt.hostRun` it is the same chain.

W8d ADDS THE HEAP POLICY'S TWO DOORS — `Rt.gcAlloc` and `Rt.collect` — which
are also two of the defuns whose BODIES `Mid.Wasm.Emit` replaces
(`Mid.Wasm.Emit.synthesizedKeys`): the bump allocation and the documented
collecting no-op.  They are seeded for the same reason the appliers are, plus
one of their own: with the bodies replaced, the only way to compile them at all
is the seed, and the seed is also what makes them addressable from a probe
(exported by key, exactly as every picked defun is).  The walk STOPS at them
(`reach`), because their trees name the region collector, which this emitter
does not port.  W8e adds the THIRD key to that list, `Rt.gcInit` — the region
allocator's init, which the host lane reaches (`Rt.allocCons` -> `gcInit`) and
whose real body mmaps hundreds of MiB — for the same reason and with the same
stop.
-}
bootSeeds : List String
bootSeeds =
    [ "Rt.printValue"
    , "Rt.hostIsProgram"
    , "Rt.apply"
    , "Rt.hostCall"
    , "Rt.gcAlloc"
    , "Rt.collect"
    -- GC U4/PART A: THE JS LANE'S REGION SEAT.  `Rt.gcInit` is still one of
    -- `WasmEmit.synthesizedKeys`, and what replaces it is a call thunk to this
    -- defun (its body installs the Region the emitter's own layout reserved).
    -- A synthesized defun contributes no call edges, so nothing else can put
    -- this key in the module: it is seeded exactly like the two that used to
    -- be synthesized whole.
    , "Rt.gcInitJs"
    , "Rt.hostRun"
    -- THE BOOT CONTRACT'S TWO RUNTIME SEATS.  `Rt.main`'s prologue is
    -- `Rt.boot(mknil)` then `Rt.argvInstall(mode, nargs, argv)`; `__boot` now
    -- calls both, so they must be in the module even though no program defun
    -- names them (they are the DRIVER's calls, and this lane's driver is the
    -- boot).  Seeding them costs every artifact the two closures — `Rt.boot`'s
    -- valSlot/valFreeGo/kindHdr, and `Rt.argvInstall`'s arg-entry/cons chain
    -- (valEntry, valScanGo, argvGo, argvPush, cStrLenGo, cStrCopyGo, cons) — and
    -- nothing else: no allocator, no region collector (`Rt.argvLowCopy`, the
    -- w32 C-heap copy, is `Rt.main`'s and is not reached from here).  MEASURED
    -- on a plain `"ok"` program: 227 -> 237 exported defuns (+10: Rt.boot,
    -- Rt.valSlot, Rt.valFreeGo, Rt.valEntry, Rt.valScanGo, Rt.kindHdr,
    -- Rt.rootPushValue, Rt.argvInstall, Rt.argvGo, Rt.argvPush) and
    -- 499,702 -> 516,870 B of artifact (+17,168 B, 3.4%), nothing removed.
    , "Rt.boot"
    , "Rt.argvInstall"
    ]


{-| The wasm half: the reached mid defuns as a module (exported by key) and the
host block that instantiates it and calls the entry's export.
-}
emitWasm : Int -> RtLayout.ValLayout -> Dict String (List Bool) -> Program -> String -> List String -> Result String String
emitWasm pages layout valParams program entryKey keys =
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
                        ++ ByteString.fromInt (List.length probeArgs)
                        ++ " word arguments (the chosen seat's input); "
                        ++ entryKey
                        ++ " has arity "
                        ++ ByteString.fromInt arity
                        ++ " — the general argument marshalling is W2"
                    )

            else
                WasmEmit.emitModuleAtWithPages pages layout valParams MidRt.rawAbi program.defuns keys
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
    ByteString.join "\n"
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
        , "  var $src = " ++ ByteString.fromInt probeSrc ++ ";"
        , "  var $words = [" ++ ByteString.join ", " (List.map ByteString.fromInt probeWords) ++ "];"
        , "  var $k;"
        , "  for ($k = 0; $k < " ++ ByteString.fromInt (List.length probeWords) ++ "; $k++) {"
        , "    $m.setBigInt64($src + 8 * $k, BigInt($words[$k]), true);"
        , "  }"
        , "  var $ret = $e[" ++ keyJs ++ "](" ++ ByteString.join ", " (List.map (\n -> ByteString.fromInt n ++ "n") probeArgs) ++ ");"
        , "  var $at = " ++ ByteString.fromInt probeElem ++ ";"
        , "  var $got = [];"
        , "  for ($k = 0; $k < " ++ ByteString.fromInt (List.length probeWords) ++ "; $k++) {"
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
    "\"" ++ ByteString.join "" (List.map jsStrChar (ByteString.toList s)) ++ "\""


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
            ByteString.fromChar c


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
    -> List MidRt.UserModule
    -> List String
    -> Result String Program
groupProgram rt env corpusNodeTypes corpusUnits corpusGlobals typeCtlLit userModules groupSources =
    let
        -- W3: the user `.mid` exports' schemes join the checker's env BEFORE
        -- the Elm sources are checked, so an Osier module may name a mid key
        -- by qualified name — the same `injectUserSchemes` the native lane
        -- runs (M4's declared-type check; `word` stays the opaque `Word`).
        envWithMids =
            QbeModule.injectUserSchemes env userModules

        -- CONTRACT 4: `!taint` export keys, the user exports UNION the
        -- runtime's — with no user modules this IS `runtimeTainted`.
        taintedKeys =
            Set.union
                (Set.fromList
                    (List.filterMap
                        (\e -> if e.sig.taint then Just e.key else Nothing)
                        (List.concatMap .exports userModules)
                    )
                )
                (runtimeTainted rt)
    in
    MidModule.parseAll groupSources
        |> Result.andThen
            (\groupFiles ->
                MidModule.collectAll groupFiles
                    |> Result.andThen
                        (\groupUnits0 ->
                            Check.checkUserGroup envWithMids (List.map .file groupUnits0)
                                |> Result.andThen
                                    (\checked ->
                                        TaintCheck.checkGroup taintedKeys groupFiles
                                            |> Result.andThen
                                                (\() ->
                                                    MidModule.collectAll checked
                                                        |> Result.andThen
                                                            (\groupUnits ->
                                                                MidModule.mergedGlobals (corpusUnits ++ groupUnits)
                                                                    |> Result.andThen
                                                                        (\globals0 ->
                                                                            case QbeModule.userCollisions globals0 userModules of
                                                                                Err msg ->
                                                                                    Err msg

                                                                                Ok () ->
                                                                                    let
                                                                                        -- THE GROUP'S CHECKER FACTS, recovered ONCE:
                                                                                        -- node types (Gap-E's literal flip reads
                                                                                        -- them) AND the defun schemes the boundary
                                                                                        -- float facts are built from.  This is
                                                                                        -- `Mid.QbeModule.groupSchemes`, the native
                                                                                        -- lane's own recovery — one inference pass,
                                                                                        -- not two copies of it.
                                                                                        groupTypes =
                                                                                            QbeModule.groupSchemes envWithMids groupUnits0
                                                                                    in
                                                                                    lowerUnits rt
                                                                                        (Dict.union (QbeModule.userArities userModules) globals0)
                                                                                        (Dict.union groupTypes.nodeTypes corpusNodeTypes)
                                                                                        (floatFactsOf envWithMids groupTypes.schemes (Dict.keys globals0))
                                                                                        typeCtlLit
                                                                                        userModules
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
then the runtime's two halves (`programPair True True True` — the splice's only
arm parameter is the WIDTH now, and this lane's value model is the 4-byte word).
-}
lowerUnits :
    MidRt.Runtime
    -> Dict String Int
    -> Dict String (List ( Range, Type ))
    -> { params : Dict String (List JsEmit.FloatShape), results : Dict String JsEmit.FloatShape }
    -> Bool
    -> List MidRt.UserModule
    -> List MidModule.Unit
    -> Result String Program
lowerUnits rt globals nodeTypesByModule floatFacts typeCtlLit userModules units =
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
                            Result.map2
                                (\halves userProgram ->
                                    let
                                        ( primHalf, gcHalf ) =
                                            halves
                                    in
                                    { defuns =
                                        Dict.fromList
                                            (List.map (\d -> ( d.key, d ))
                                                (audited ++ primHalf ++ gcHalf ++ userProgram)
                                            )
                                    , frontKeys = Set.fromList (List.map .key audited)
                                    , rtKeys = Set.fromList (List.map .key (primHalf ++ gcHalf))
                                    , userKeys = Set.fromList (List.map .key userProgram)
                                    , floatParams = floatFacts.params
                                    , floatResults = floatFacts.results
                                    }
                                )
                                (rt.programPair True True True)
                                -- W3: the group's user `.mid` defuns join through
                                -- the SAME splice the runtime's own surface uses
                                -- (`spliceSurface`'s ADD arm, ascending by key) —
                                -- one merge path, and with no user modules this is
                                -- `Ok []`, so the split is W2's byte for byte.
                                (MidRt.spliceSurface (QbeModule.userSurface userModules) [])
                        )
            )


{-| THE BOUNDARY FLOAT FACTS (todo #4a, shapes since R1): for every defun key
the program can name, the BOXING SHAPE of each PARAMETER (by position) and of
the RESULT.

WHERE THEY COME FROM, and why this is the same seat the native lane reads: the
checker's SCHEME for the defun.  `Mid.Qbe.Types` carries exactly these schemes
for the QBE lane; the group half is recovered by `Mid.QbeModule.groupSchemes`
and the corpus half is already in `env` (`Check.checkBuiltins`'s environment,
which holds every builtin unit's signatures).  Group first, corpus second: a
group defun shadows nothing the corpus defines (`userCollisions` already refused
a collision).

WHY THE SCHEME AND NOT THE BINDER JOIN: a defun whose body the checker SKIPS
(`Type.Builtins.trustedBodies`, e.g. `Str.fromFloat`, whose body rides the `str`
prim under a lie) records no binder types at all, so the binder join has nothing
for its parameter — while its SIGNATURE is exactly the fact needed.  The scheme
also needs no `Range`, which the Mid tree has already dropped by this point.

DENY BY DEFAULT: a key with no scheme (a synthetic defun, an instantiated
wrapper, an untested unit) simply gets no entry, and a type `shapeOf` cannot
describe is `FScalar False` — the F1 rule.  Nothing here guesses.
-}
floatFactsOf : Env -> List ( String, Env.Scheme ) -> List String -> { params : Dict String (List JsEmit.FloatShape), results : Dict String JsEmit.FloatShape }
floatFactsOf env groupSchemes keys =
    let
        groupDict =
            Dict.fromList groupSchemes

        schemeFor key =
            case Dict.get key groupDict of
                Just scheme ->
                    Just scheme

                Nothing ->
                    Env.lookupValue key env

        one key =
            case Maybe.map .body (schemeFor key) of
                Just body ->
                    Just ( key, argShapes body, shapeOf body )

                Nothing ->
                    Nothing

        rows =
            List.filterMap one keys
    in
    { params = Dict.fromList (List.map (\( key, shapes, _ ) -> ( key, shapes )) rows)
    , results = Dict.fromList (List.map (\( key, _, shape ) -> ( key, shape )) rows)
    }


{-| The checker's `Float`, spelled as the checker spells it — the same
comparison `Mid.Qbe.Lower.typeOfBinder` makes against `TCon "Int" []`.
-}
floatType : Type
floatType =
    Rep.TCon "Float" []


{-| The BOXING SHAPE of a value of this type — `Mid.Js.Emit.FloatShape`, read
off the checker's type rather than inferred (the emitter refuses to be a second
type checker; this is a reading of a fact it was handed).

  - `Float` is a float scalar; anything else is not, so it keeps the F1 rule;
  - `List a` is a cons chain whose head is an `a` and whose TAIL IS THE SAME
    LIST — spelled `FCons (shapeOf a) FSelf`, the self marker that keeps a
    10-element list from being described only to a fixed depth;
  - a tuple is a cons chain of its parts (`buildTuple`).

A record is deliberately NOT described: the js half builds one as the pre-(E)
assoc chain while the native lane is positional, so the value already differs
from native on its representation (`Mid.Js.Emit.FloatShape`'s note has the
measurement), and a positional field shape would have to guess the field order.
A user ADT (`Con`, boxed as a tag-plus-fields vector) is not described either:
the scheme gives the type's parameters, not the constructor's field types.
-}
shapeOf : Type -> JsEmit.FloatShape
shapeOf t =
    case t of
        Rep.TCon "List" [ a ] ->
            JsEmit.FCons (shapeOf a) JsEmit.FSelf

        Rep.TTuple parts ->
            List.foldr (\p acc -> JsEmit.FCons (shapeOf p) acc) JsEmit.FSelf parts

        _ ->
            JsEmit.FScalar (t == floatType)


{-| One shape per PARAMETER of a defun's type.  A non-function type (a 0-arity
defun's result) has no parameters, so the list is empty — which
`Mid.Js.Emit.floatParams` accepts only for a defun with no parameters.
-}
argShapes : Type -> List JsEmit.FloatShape
argShapes t =
    case t of
        Rep.TFun arg rest ->
            shapeOf arg :: argShapes rest

        _ ->
            []


-- ============================ REACHABILITY ============================
-- The SAME walk `Mid.Qbe.Lower.reach` runs and `Mid.JsModule.reach` copied, over
-- the same defun set, plus W2's two rules: the front walk CLASSIFIES each edge
-- (front key -> recurse, mid key -> seed), and the mid walk is confined to the
-- mid half.  A key in neither half is a dangling reference and says so.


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
                    if List.member key WasmEmit.synthesizedKeys then
                        -- W8d: a defun whose BODY `Mid.Wasm.Emit` REPLACES
                        -- contributes no call edges — its emitted body calls
                        -- only the boundary's bump heap, so walking its tree
                        -- would seed the runtime half the replacement exists to
                        -- avoid (the region collector, whose `RawMkNumAssert`
                        -- nodes this emitter does not port).  MEASURED: without
                        -- this stop, seeding `Rt.gcAlloc` refuses by name.
                        Ok (key :: seen)

                    else
                        List.foldl
                            (\k acc -> Result.andThen (\s -> reach program allowed k s) acc)
                            (Ok (key :: seen))
                            (grefs program.defuns defun.value)

                else
                    Err ("wasm: " ++ key ++ " is not a mid defun of this compile (the seed walk is confined to rt.programPair's two halves and the group's user .mid modules)")


{-| The FRONT half's walk: it collects the front-end keys it visits AND the mid
seeds their edges name (this module's header).  A key in NEITHER half is a
dangling reference.
-}
reachFront : Program -> String -> List String -> List String -> Result String ( List String, List String )
reachFront program key seen seeds =
    if List.member key seen then
        Ok ( seen, seeds )

    else
        case Dict.get key program.defuns of
            Nothing ->
                Err ("wasm: unknown global referenced: " ++ key)

            Just defun ->
                List.foldl
                    (\edge acc ->
                        Result.andThen (\state -> walkEdge program edge state) acc
                    )
                    (Ok ( key :: seen, seeds ))
                    (edges defun.value)


{-| ONE front-end edge: a front key recurses, a mid key becomes a seed, and a
prim the served set names seeds the prim's Rt key.
-}
walkEdge : Program -> ( String, Maybe String ) -> ( List String, List String ) -> Result String ( List String, List String )
walkEdge program ( key, primKey ) state =
    case primKey of
        Just midKey ->
            if Set.member midKey (midKeys program) then
                Ok ( Tuple.first state, addSeed midKey (Tuple.second state) )

            else
                Err
                    ("wasm: the served seat "
                        ++ key
                        ++ " names "
                        ++ midKey
                        ++ ", which is not a mid defun this compile has (Mid.Rt.impls and rt.programPair disagree)"
                    )

        Nothing ->
            if Set.member key program.frontKeys then
                reachFront program key (Tuple.first state) (Tuple.second state)

            else if Set.member key (midKeys program) then
                -- W3: a user `.mid` key is a mid defun exactly as an Rt key is
                -- — the front end's reference to it becomes a boundary call
                -- (`Mid.Js.Emit`'s `$bnd`) and seeds the wasm reach here.
                Ok ( Tuple.first state, addSeed key (Tuple.second state) )

            else
                Err ("wasm: unknown global referenced: " ++ key)


addSeed : String -> List String -> List String
addSeed key seeds =
    if List.member key seeds then
        seeds

    else
        key :: seeds


{-| The seeded mid walk: one reach per seed, merged in seed order.
-}
reachSeeds : Program -> List String -> List String -> Result String (List String)
reachSeeds program seeds seen =
    case seeds of
        [] ->
            Ok seen

        seed :: rest ->
            reach program (midKeys program) seed seen
                |> Result.andThen (\next -> reachSeeds program rest next)


{-| Every edge of a front-end defun, in tree order: a `GRef` key (with no prim)
or a `PrimApp` whose prim the served set serves (with its Rt key).  A prim the
served set does not name contributes NO edge — it keeps its JS seat.

W6 adds the edge the JS half's OWN constructs call across the boundary
(`matchSeats` below): a `Case` test and `!=` are the runtime's `=`.  They are not
`PrimApp`s in the tree, so without this the module would not export the seat the
emitted text calls — a loud run-time failure (`$bnd` names the missing export),
never a silent one, but the walk is what makes the boundary complete.  (Same
reason, same shape: if a future unit serves a seat that a JS HELPER calls, that
helper's construct needs its edge here too — the walk is the only thing that
seeds the module.)
-}
edges : Exp -> List ( String, Maybe String )
edges exp =
    case exp of
        Lit _ ->
            []

        Var _ ->
            []

        GRef ref ->
            [ ( ref.key, Nothing ) ]

        StreamRef _ ->
            -- A `StreamRef` IS a call (the native lowering, and `Mid.Js.Emit`'s
            -- arm, read it as `value (symbol name)`).  Without this edge nothing
            -- seeds `Rt.value`, and the emitted boundary call would name a seat
            -- this compile did not emit.
            case servedKey "value" of
                Just key ->
                    [ ( "value", Just key ) ]

                Nothing ->
                    []

        Lam lambda ->
            edges lambda.body

        NoTail inner ->
            edges inner

        App app ->
            edges app.fn ++ List.concatMap edges app.args

        PrimApp app ->
            case servedKey app.prim of
                Just key ->
                    ( app.prim, Just key ) :: List.concatMap edges app.args

                Nothing ->
                    List.concatMap edges app.args

        Let block ->
            List.concatMap letBinderEdges block.binders ++ edges block.body

        Case branch ->
            edges branch.scrutinee
                ++ List.concatMap altEdges branch.alts

        Con con ->
            List.concatMap edges con.args

        -- W7a: the DESUGAR edges.  `Mid.Js.Emit` lowers these five constructs
        -- through its `buildTuple`/`buildList`/`buildRecord`/`buildRecordGet`/
        -- `buildRecordUpdate` transcriptions, which emit `cons`/`@p`/
        -- `emptylist`/`assoc`/`snd` PrimApps that are NOT in the tree this walk
        -- sees — so the day one of those prims is a served seat, the emitted
        -- text asks the module for an export the walk never seeded (MEASURED at
        -- W6: `js: wasm boundary: the emitted module does not export
        -- Rt.emptylist`).  The lists below are the same five functions read
        -- backwards: which seats each desugar WILL call, in the same
        -- non-empty/empty cases.
        Tup es ->
            List.concatMap edges es
                ++ (if List.length es >= 2 then
                        seatEdges [ "cons" ]

                    else
                        []
                   )

        RecordLit setters ->
            List.concatMap (\p -> edges (Tuple.second p)) setters
                ++ (if List.isEmpty setters then
                        seatEdges [ "emptylist" ]

                    else
                        seatEdges [ "cons", "@p", "emptylist" ]
                   )

        RecordGet rec _ ->
            edges rec ++ seatEdges [ "snd", "assoc" ]

        RecordUpdate update ->
            edges update.base
                ++ List.concatMap (\p -> edges (Tuple.second p)) update.updates
                ++ (if List.isEmpty update.updates then
                        []

                    else
                        seatEdges [ "cons", "@p" ]
                   )

        ListLit es ->
            List.concatMap edges es
                ++ seatEdges
                    (if List.isEmpty es then
                        [ "emptylist" ]

                     else
                        [ "cons", "emptylist" ]
                    )

        If block ->
            edges block.cond ++ edges block.thenBranch ++ edges block.elseBranch

        ShortAnd block ->
            edges block.left ++ edges block.right

        ShortOr block ->
            edges block.left ++ edges block.right

        NotEqual block ->
            eqSeat ++ edges block.left ++ edges block.right

        Loop block ->
            edges block.cond ++ edges block.body

        Break ->
            []

        Continue ->
            []

        Unsafe _ ->
            []


{-| One `let` binder: its value's edges, plus the seat edges of a DESTRUCTURING
binder's tests (`matches`) and of its BINDS.  A `VField` bind is the record
lookup `snd (assoc (sym field) rec)` — emitted as a boundary call since W6b — so
it needs the same two seats a `RecordGet` seeds.  (`VPath` is a pure payload
chase on this side and adds nothing.)
-}
letBinderEdges : LetBinder -> List ( String, Maybe String )
letBinderEdges binder =
    case binder of
        LetBind x ->
            edges x.value

        LetDestruct x ->
            edges x.value
                ++ List.concatMap matchSeats x.matches
                ++ valuePathSeats (List.map Tuple.second x.binds)


{-| One `case` alt: its tests, its pattern BINDS' seats, then its body.
-}
altEdges : Mid.Ir.Alt -> List ( String, Maybe String )
altEdges alt =
    List.concatMap matchSeats alt.matches
        ++ valuePathSeats (List.map Tuple.second alt.binds)
        ++ edges alt.body


{-| A pattern BINDING's seats: `VField` is a record field read, which is
`Rt.assoc` + `Rt.snd` across the boundary (`Mid.Js.Emit.emitValuePath`).  It is
not a `PrimApp` and not an `Exp`, so the walk would never see it — and the
emitted `$bnd` then names an export the module does not carry (the failure
`$bnd` reports by name).  Same rule as `matchSeats`: the module is emitted from
the JS half's OWN constructs, read backwards.
-}
valuePathSeats : List ValuePath -> List ( String, Maybe String )
valuePathSeats paths =
    if List.any isFieldPath paths then
        seatEdges [ "snd", "assoc" ]

    else
        []


isFieldPath : ValuePath -> Bool
isFieldPath path =
    case path of
        VField _ _ ->
            True

        VPath _ ->
            False


{-| A pattern test's seat: `MTagEq`/`MLitEq` are the runtime's `=`
(`Mid.Js.Emit.emitMatch`).  The tag tests are the representation's own
discriminants and call nothing.
-}
matchSeats : Match -> List ( String, Maybe String )
matchSeats match =
    case match of
        MTagEq _ _ ->
            eqSeat

        MLitEq _ _ ->
            eqSeat

        MCons _ ->
            []

        MEmpty _ ->
            []

        MVector _ ->
            []


eqSeat : List ( String, Maybe String )
eqSeat =
    [ ( "=", Just "Rt.=" ) ]


servedKey : String -> Maybe String
servedKey prim =
    Maybe.map Tuple.second (Dict.get prim servedSeats)


{-| The edge a SERVED prim's seat contributes; an unserved prim contributes
none (it keeps its `Mid.Js.Emit` shim, which needs no wasm export).
-}
seatEdges : List String -> List ( String, Maybe String )
seatEdges prims =
    List.filterMap
        (\prim ->
            Maybe.map (\key -> ( prim, Just key )) (servedKey prim)
        )
        prims


{-| `Mid.Qbe.Lower.grefsOf`, constructor for constructor, copied from
`Mid.JsModule` — with W3's one difference: the `Unsafe` family is walked the way
the NATIVE lane walks it (`Mid.Qbe.Lower.rawCallEdges`), because a mid defun's
`RawCall` names a PROGRAM defun and that is a reach edge exactly as `GRef` is.

WHY THE OPERANDS TOO (the native lane's M-GREF-OPERAND lesson): a call can be an
OPERAND of another raw node — `payload(call A.f(k), 0)` is
`RawPayload { value = RawCall .. }` — so an arm that reported only the node's
OWN edge would miss every callee in an operand position and the module would be
emitted without it.  Every operand is therefore walked, and a call's own args
with it.

A call to a key that names NO defun of this program stays invisible here, so the
emitter's `RawCall` arm (not reachability) is what names it — the native lane's
rule.

W8c's ONE DIVERGENCE FROM THE NATIVE COPY: a `RawSym` naming a defun of this
program IS an edge here (see `rawCallEdges`), because this lane puts a closure
body's KEY in the function table and nothing else reaches it.  The QBE copy does
not take that edge; the two walks are separate, and the QBE side is recorded on
the W8c result rather than changed.
-}
grefs : Dict String Defun -> Exp -> List String
grefs defuns exp =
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
            grefs defuns lambda.body

        NoTail inner ->
            grefs defuns inner

        App app ->
            grefs defuns app.fn ++ List.concatMap (grefs defuns) app.args

        PrimApp app ->
            List.concatMap (grefs defuns) app.args

        Let block ->
            List.concatMap (grefs defuns) (letValues block.binders) ++ grefs defuns block.body

        Case branch ->
            grefs defuns branch.scrutinee
                ++ List.concatMap (\a -> grefs defuns a.body) branch.alts

        Con con ->
            List.concatMap (grefs defuns) con.args

        Tup es ->
            List.concatMap (grefs defuns) es

        RecordLit setters ->
            List.concatMap (\p -> grefs defuns (Tuple.second p)) setters

        RecordGet rec _ ->
            grefs defuns rec

        RecordUpdate update ->
            grefs defuns update.base
                ++ List.concatMap (\p -> grefs defuns (Tuple.second p)) update.updates

        ListLit es ->
            List.concatMap (grefs defuns) es

        If block ->
            grefs defuns block.cond ++ grefs defuns block.thenBranch ++ grefs defuns block.elseBranch

        ShortAnd block ->
            grefs defuns block.left ++ grefs defuns block.right

        ShortOr block ->
            grefs defuns block.left ++ grefs defuns block.right

        NotEqual block ->
            grefs defuns block.left ++ grefs defuns block.right

        Loop block ->
            grefs defuns block.cond ++ grefs defuns block.body

        Break ->
            []

        Continue ->
            []

        Unsafe node ->
            rawCallEdges defuns node


{-| ONE raw node's call edges: its OWN edge when it is a call to a defun of this
program, plus the edges of every operand (a copy of
`Mid.Qbe.Lower.rawCallEdges`/`rawOperands`, constructor for constructor — the
exhaustiveness check is what keeps the two from drifting).
-}
rawCallEdges : Dict String Defun -> UnsafeNode -> List String
rawCallEdges defuns node =
    (case node of
        RawCall call ->
            if Dict.member call.sym defuns then
                [ call.sym ]

            else
                []

        RawTailCall tc ->
            case tc.target of
                TailKey key ->
                    if Dict.member key defuns then
                        [ key ]

                    else
                        []

                TailSym _ ->
                    []

        -- W8c: a `rawsym` naming a defun of this program is a reach edge, and
        -- it is the ONLY edge a CLOSURE BODY has.  A closure is built by
        -- naming its body — `wstore(body, 0, rawsym("M.f"))` — and never by
        -- calling it, so without this edge `f` is not in the module and the
        -- emitter's `RawSym` arm refuses it by name ("not in this module's
        -- function table") before any closure value can exist.  The W8b probe
        -- worked around exactly this by calling each body directly; it no
        -- longer has to.
        --
        -- THE KEY IS THE `Mid` KEY (`M.f`), NOT THE QBE LANE'S MANGLED LABEL
        -- (`q_M_x2ef`): the table is keyed by `Mid` key (W8b's
        -- `Mid.Wasm.Emit.RawSym` resolves against `fx.table`, which holds the
        -- reached defuns' keys and the synthesized `rt_callN`/`rt_call2r`
        -- dispatchers).  A mangled spelling is therefore NOT a key here and is
        -- refused by name rather than guessed — the W8b result's finding (B)
        -- settled in the direction the table already keys.
        --
        -- `Mid.Qbe.Lower.rawCallEdges` does NOT take this edge (it answers `[]`
        -- for every node it does not name), so a QBE-lane closure body still
        -- has to be reached some other way.  That is a QBE-side finding
        -- recorded on this unit's result, not a change here: this module's walk
        -- is `Mid.WasmModule`'s own copy and the two lanes are separate.
        RawSym sym ->
            if Dict.member sym defuns then
                [ sym ]

            else
                []

        _ ->
            []
    )
        ++ List.concatMap (grefs defuns) (rawOperands node)


rawOperands : UnsafeNode -> List Exp
rawOperands node =
    case node of
        RawCall call ->
            call.args

        RawTagOf e ->
            [ e ]

        RawPayload r ->
            [ r.value ]

        RawMkValue r ->
            r.words

        RawMkNumAssert r ->
            [ r.word ]

        RawAllocVector e ->
            [ e ]

        RawVecLoad r ->
            [ r.vec, r.index ]

        RawVecAddr r ->
            [ r.vec, r.index ]

        RawVecBody r ->
            [ r.value ]

        RawVecLen r ->
            [ r.value ]

        RawVecStore r ->
            [ r.vec, r.index, r.value ]

        RawStrByte r ->
            [ r.str, r.index ]

        WithRoots r ->
            [ r.body ]

        RawPayload32 r ->
            [ r.value ]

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

        RawIToF e ->
            [ e ]

        RawLoadFlt e ->
            [ e ]

        RawAllocRaw e ->
            [ e ]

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

        RawCallRaw call ->
            call.args

        RawTailCall tc ->
            tc.args

        RawCallExtern call ->
            call.args

        RawCallAgg call ->
            call.fn :: call.args

        RawDataAddr _ ->
            []

        RawCStr _ ->
            []

        RawSym _ ->
            []

        RawAllocN _ ->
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
