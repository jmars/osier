module Mid.Qbe.Lower exposing (Census, SlotUnit, bsAll, bsFromList, bsHighestPlus1, bsPopcount, censusSummary, colorUnits, emptyCensus, libcNoCollect, lowerWith, lowerWithCensus, regionSlots, slotUnits, wordArmDefunRefusals, wordArmLayout, wordArmUnported, word32UnportedList, wordSurfaceUnported, wordSurfaceUnportedWith)

-- Mid.Qbe.Lower — Mid.Ir -> Qbe.Il (native-backend stage 1; handoff-qbe-lower).
--
-- WHAT THIS SLICE LOWERS (everything else FAILS LOUDLY with a message naming
-- the construct — never a silent miscompile):
--   supported: Lit (all five), Var, App with a GRef head (saturated = direct
--     call; a saturated self-call in tail position = an in-frame loop; under/
--     over-application goes through rt_apply, exactly the VM's partial
--     semantics), GRef as a value (runtime closure), GRef force (0-arg thunk
--     = direct call), Let (plain LetBind only), If, 2-ary integer PrimApp
--     (`+ - * < <= > >= =` inline on the VM's exact semantics with an
--     rt_prim fallback for the float-promotion / non-numeric paths — ON THE VAL
--     ARM; under the word arm those prims route to the runtime unconditionally,
--     perf word-arm-arith), and
--     inner Lam (closures with captures — the env representation crux).
--   stage 2 adds: Case (incl. inside a closure body), Con (ADT construction
--     as the VM's vector[tag, args]), the match steps MCons/MEmpty/MVector/
--     MTagEq/MLitEq with the ordered AltKind tests, and LetDestruct.
--   Tup (a cons chain) is lowered as the MINIMAL route to a real
--     destructuring-let fixture: this compiler's parser only accepts
--     irrefutable let-patterns (tuple/record/unit — a constructor pattern
--     `let Some v = o` is "err parse failed"), record is out of scope, and a
--     tuple pattern needs a Tup expression to construct.  It is NOT full
--     tuple coverage — it exists so LetDestruct has a binding-bearing shape.
--   stage 3 adds: RecordLit/RecordGet/RecordUpdate and ListLit (desugared to
--     the VM's own cons/@p/emptylist/assoc/snd prim sequences via rt_prim, so
--     representation parity is by construction), ShortAnd/ShortOr/NotEqual
--     (the VM's jmpf semantics), and non-ASCII string/symbol literals (UTF-8
--     encoded, byte-length correct).
--   stage 4 adds: StreamRef (stdin/stdout/stderr) — lowered EXACTLY like
--     Mid.ToZinc does (Symbol <varName> + Prim "value"), so the emitted code
--     reads the SAME value-table slot the VM reads; arity is now 0..maxArity
--     (16, raised from 8 — the rt_callN dispatch table and the runtime's
--     value buffers are the only bounds).  The effect loop itself is HOSTED
--     by tools/qbe/rt.zig (mirroring tools/aot/run.zig), not lowered here.
--   stage 5 adds: record FIELD PATTERNS (VField) — the only remaining
--     unsupported construct.  A field pattern is snd (assoc (sym field) rec)
--     exactly like RecordGet, reached via the same Step machinery; see
--     lowerPath.
--
-- ============================== THE CONTRACTS ==============================
--
-- CALLING CONVENTION (ABI-verified against the vendored qbe; see
-- docs/qbe-backend.md).  On the SHIPPING (value) arm a Value is the 40-byte
-- aggregate `:val`; QBE passes :val params as POINTERS and returns them
-- through sret, exactly like a C struct by value.  A function of arity N with
-- K captures compiles to
--
--     function :val $q_<mangled> [(env %env),] l %a0 .. l %a{N-1}
--
-- — each `%a_i` is an `l` POINTER to the caller's staging slot (VR1), and the
-- body RETURNS the finished `:val` (40 B).  It does NOT return `:ret`: U3a
-- flipped the class and U3b deleted the `.tail` request, its builders and the
-- bounce loop that chased them, so nothing on this arm returns anything but
-- the value.  (`env` only when K > 0 — QBE passes it in a register invisible
-- to C; the generated rt_callN dispatchers pass env to env-less top-level
-- defuns too, which just ignore it).
--
-- THE WORD ARM RETURNS THE SAME CLASS, only narrower: `:val` at 8 bytes,
-- which the amd64 ABI returns in a register.  AREA 6 measured the one
-- remaining objection (see `closureRetClass`) and deleted `:ret` with its
-- kind word, so a defun's result area is ONE slot on both arms.
--
-- GC ROOTING (crux 2): every local lives in a RUNTIME-POOLED frame block
-- from `rt_frame_enter(nslots) -> *Value`, registered as ONE
-- ROOT_VALUE_ARRAY for the whole body, popped by rt_frame_leave().  The
-- frame ADDRESS is an opaque call result, so QBE cannot promote a slot's
-- store/load pair into a callee-saved register (MEASURED on the vendored
-- qbe: a non-escaping stack slot's store+reload ARE deleted across a call;
-- the pooled-frame loop shape keeps them — evidence in the handoff node and
-- docs/qbe-backend.md).  Slot 0 = the result value, 1..N params,
-- N+1..N+K captures, then expression temporaries.  A per-function GLOBAL
-- frame would also defeat promotion but CANNOT nest under recursion (a
-- callee would zero its caller's frame) — hence the pool.
--
-- CLOSURES (env representation crux): a first-class function is the VM's own
-- `.lambda` Value with `code` = a static Desc (the GC passes non-heap
-- pointers through unchanged — collect.zig gcMove — so a static descriptor
-- is never moved or scanned), `code_len` = REMAINING arity (partials are
-- plain Values), `env` = [applied args ++ captures] in one GC array.
-- rt_apply splits env at saturation: n_applied = desc.arity - code_len.
-- Creation sites copy captures into CONTIGUOUS frame slots and call
-- rt_make_closure(desc, capBase, K) — rt re-reads them AFTER its internal
-- allocations (the caller's rooted frame slots were GC-rewritten in place).
--
-- TAIL CALLS (crux 1): the vendored qbe DOES have a tail call, but its own
-- il.txt does not document it (the CALL BNF has no tail form; `tail` appears
-- there only in "width less than a word").  The IMPLEMENTATION has it —
-- parse.c's `tcall`/`Otcall` and amd64/emit.c's teardown+jmp — and Q1b uses
-- it.  So:
--   * a saturated App to the SAME defun in tail position = an IN-FRAME LOOP:
--     args into temp slots, blit temps into the param slots, `jmp @body`.
--     This stays the hot path — generality must not cost it.
--   * every other tail position (cross-defun call, rt_apply, thunk force) is
--     a REAL `tcall` (Q1b) after Rt.stage-tail/Rt.frame-leave; over the
--     four-register tcall budget (and in every non-tail position) the site is
--     an ordinary `call` that returns the finished value.  U3b DELETED the
--     `.tail` request, its builders (rt_tail_known / rt_apply_tail) and the
--     runtime bounce loop that chased them: no site builds one and none is
--     chased.
--
-- NO SSA: temporaries are assigned freely; QBE builds SSA itself.

-- (Exp's Con variant is deliberately NOT exposed: Mid.Qbe.Il.Arg also has a
-- Il.Con (the integer-constant argument), and Elm cannot qualify constructors
-- in patterns — exposing only one of the two keeps the pattern arms clean.)
import IntegerLiteral
import Mid.Ir exposing (Alt, Binder, Defun, Exp(..), FfiWidth(..), Lambda, LetBinder(..), Lit(..), Match(..), MemWidth(..), RawUnit(..), RawBinOp(..), RawCmpOp(..), RawFltBinOp(..), RawFltCmpOp(..), RawUnOp(..), Step(..), TailTarget(..), UnsafeNode(..), ValuePath(..))
import Mid.Rt as MidRt
import Mid.RtGc as RtGc
import Mid.RtLayout as RtLayout
import Dict exposing (Dict)
import Mid.Qbe.Il as Il exposing (Module, Func, Block, Inst(..), Jump(..), Ty(..), AbiTy(..), BinOp(..), CmpOp(..), UnaryOp(..), LoadOp(..), StoreTy(..), CallArg(..), TypeDef, DataDef, DataItem(..))
import Mid.Qbe.Liveness as Liveness
import Mid.Qbe.Print as Print
import Set exposing (Set)
-- `andThen` is EXPOSED because the `let*` desugar emits it BARE; the explicit
-- `Result.andThen` call sites below keep the qualification and still resolve.
import Result exposing (andThen)
import Mid.Qbe.Types as QbeTypes
import Type.Representation as Rep
import Char.Extra exposing (utf8ByteLength)
import Array exposing (Array)
import Bitwise


-- THE LAYOUT IS DEFINED ONCE, IN Mid.RtLayout (handoff-osier-zigretire-plan
-- STAGE 2), and since VR3a it is read as a RECORD INSTANCE threaded in the
-- state: `S.layout`, seeded from `RtLayout.valLayout` at the entry point and
-- carried into every closure body's fresh state.  Nothing here names a layout
-- CONSTANT any more — `s.layout.valSizeBytes`/`s.layout.tagNil`/... are the
-- fields of the instance this compile was started with, which is what makes
-- a second instance (VR3b's word arm) a change at the SEED rather than at the
-- ~150 emit sites.
--
-- SIZEOF(:ret) IS NOT READ HERE ANY MORE (U3b), AND SINCE AREA 6 THE TYPE IS
-- GONE ENTIRELY.  The `:ret` aggregate was the bounce-loop result — two pooled
-- frame slots (slot 0 the finished value, slot 1 the `.tail` discriminator +
-- payload) — and its size was read as `RtLayout.retSizeBytes <instance>` at the
-- @ret blit.  U3b deleted that blit, the builder and the class; AREA 6 deleted
-- the word arm's last use of the type itself (see `closureRetClass`).


-- P5/mid-c F12: the CALL TARGETS a call may name without being a GC safepoint.
--
-- THE ARGUMENT, and it is the same one entry at a time: the ONLY collector is
-- Mid's, and it runs only inside Mid's allocation seats (`runtime.allocating`);
-- a C-library function is opaque code that never calls back into Mid and never
-- touches the Mid heap, so it cannot trigger a collection and no slot can go
-- stale across it.  The set below is the WHOLE of that class the runtime names:
--
--   * runtime.mid's `extern` block, 44 entries (runtime.mid:108-252) — every
--     signature takes i32/i64/f64/ptr only, so NONE takes a callback
--     (a `qsort`/`atexit`-class extern would be the one entry that breaks the
--     argument, and there is none);
--   * the 8 libc symbols the runtime ALSO rawcalls without a declaration
--     (`malloc`/`free`/`mmap` are the C/OS heap — never the Mid heap — and
--     `write`/`exit`/`clock_gettime`/`strdup`/`getpid` call back nowhere;
--     Mid registers no `atexit` hook, so `exit` runs no Mid code);
--   * `rt_glob_addr` — NOT a libc extern: the generated 0-arg accessor whose
--     body is `ret (Il.Sym "rt_glob_data")` (globBlockFunc below).  RawCallRaw
--     emits the symbol VERBATIM, so the IL call is `Il.Sym "rt_glob_addr"`,
--     never a `q_`-mangled key — and that is the exact form `allocCapable`
--     matches.  This one line is what took the six lean allocation seats (and
--     the census/host seats) back to `PAlloc`.
--
-- DENY BY DEFAULT still holds for everything else: a `q_*` symbol is resolved
-- against Mid.Rt.allocating (the Mid seats are safepoints whether or not they
-- hold anything), an indirect call is unknown, and a cffi extern not named
-- here is a safepoint.  MEASURED (mid-c F12, corpus over both arms): of the
-- 17 word-arm keys with a non-empty across set, 13 were `rt_glob_addr`/
-- `memset`/`write` sites and only 4 (Rt.main, Rt.apply, Rt.applyTailGo,
-- Rt.cStrEq) are real `Rt.boxInt` sites — those four keep their frames.
libcNoCollect : Set String
libcNoCollect =
    Set.fromList
        -- runtime.mid's `extern` block (44).  Grouped as the block is.
        [ "__errno_location"
        , "openat"
        , "waitpid"
        , "readdir"
        , "opendir"
        , "closedir"
        , "close"
        , "dup"
        , "dup2"
        , "pipe"
        , "unlink"
        , "mkstemp"
        , "fnmatch"
        , "chdir"
        , "getcwd"
        , "getenv"
        , "setenv"
        , "kill"
        , "execvp"
        , "fork"
        , "read"
        , "lseek"
        , "memset"
        , "poll"
        , "getrlimit"
        , "setrlimit"
        , "fcntl"
        , "_exit"
        , "getdents64"
        , "fstatat"
        , "strtod"
        , "strtoll"
        , "strfromd"
        , "sqrt"
        , "log"
        , "sin"
        , "cos"
        , "tan"
        , "asin"
        , "acos"
        , "atan"
        , "atan2"
        , "floor"
        , "ceil"
        -- the undeclared libc rawcalls (8): the C/OS heap and the host leaves.
        , "free"
        , "malloc"
        , "write"
        , "exit"
        , "clock_gettime"
        , "mmap"
        , "strdup"
        , "getpid"
        -- the generated Mid GLOBALS-BLOCK accessor (not an extern; verbatim).
        , "rt_glob_addr"
        ]



-- ============================ STATE ============================
-- One state record threads everything: block emission, temp/label/slot
-- supplies, the binder->slot scope, and module-level accumulation (extra
-- closure functions, data definitions).  Closures lower with a FRESH state
-- seeded from the enclosing one (datas/counters continue; blocks restart).


type alias S =
    { blocks : List Block -- completed blocks, REVERSED
    , curLabel : String
    , curBody : List Il.Inst -- REVERSED
    , tmp : Int
    , lbl : Int
    , slot : Int -- next frame slot to allocate
    , c : Cold
    }


{-| The part of the state a PER-INSTRUCTION step never touches.

It is ONE field of `S` so that `{ s | curBody = inst :: s.curBody }` —
the update `emit`/`freshTmp`/`closeBlock`/`startBlock` make for every
instruction of every defun — copies SEVEN properties instead of 46.  Every
field here is written rarely (a closure merge, a fresh data name, a census
bump, a switch seeded once at entry), so its nested update pays the flat
cost where that work is and never per instruction.
-}
type alias Cold =
    { layout : RtLayout.ValLayout -- VR3a: the Value layout instance this compile emits FOR (seeded from RtLayout.valLayout, carried into every closure body's fresh state); NOTHING in this module may name a layout constant directly
    , binderSlots : Dict Int Int -- binder id -> frame slot
    , rawInt : Dict Int Il.Arg -- binder id -> the RAW `l` operand holding it (S4)
    , rawFloat : Dict Int Il.Arg -- binder id -> the RAW `d` operand holding it (S4f)
    , rawWord : Dict Int Il.Arg -- binder id -> raw word temp (Rt raw nodes; see lowerRawArg)
    , paramPayload : Dict Int ( Il.Arg, Int ) -- F7: binder id -> (the ADDRESS of the parameter's boxed Value, the payload's byte offset), for a WORD-CLASS parameter of a VALUE-ABI defun — a raw use reads the payload AT THE USE (see rawWordArg's Var arm; the map is built by lowerFunBody's `wordParamReads`)
    , intBinders : Set Int -- binder ids whose value IS an Int (S4; boxed or raw)
    , table : Dict String QbeTypes.Entry -- the S1 side table (S4 reads it)
    , rep : Bool -- S4's pass switch (QBE_NOREP=1 -> False)
    , primDirect : Bool -- A's switch (QBE_NOPRIMDIRECT=1 -> False)
    , midCons : Bool -- the Mid-cons route switch (QBE_MIDCONS=1 -> True)
    , rtLean : Bool -- the Rt LEAN ABI switch (osier-midabi; QBE_NORTLEAN=1 -> False)
    , rec : Bool -- E's switch (QBE_NOREC=1 -> False = the assoc-chain route)
    , consArr : Bool -- (A)'s switch (QBE_NOCONSARR=1 -> False = the 2-word cons)
    , typeSpec : Bool -- Unit B's switch (QBE_NOTYPESPEC=1 -> False = no binder-map type specialization)
    , midGcYoung : Bool -- GC NURSERY unit's hatch (QBE_MIDGC_YOUNG=1 -> the nursery's barrier seat + seeding)
    , cseLevel : Int -- THE CONTRACTION LADDER's HEIGHT (QBE_NOCSE): the highest rung this build ships. 1 = C1's hoist, THE SHIPPING LEVEL; 2 = C1 + C2's site cap (measured NO-GO: +24.4% int7 for -19.2 MB, handoff-c2-cap-result); 0 = nothing (the pre-C1 bytes). It rides the slot the RETIRED collector switch left (zighost Z0), because this parameter list is at the language's own 16-argument ceiling
    , allocHoist : Maybe AllocHoist -- C1: this DEFUN's hoisted region/address temps, materialized at its first inline site (reset at every defun start)
    , funcs : List PendingFunc -- extra (closure) funcs, REVERSED
    , datas : List DataDef -- REVERSED
    , dataKeys : Dict String String -- content key -> data name (dedup)
    , dataN : Int
    , cloN : Int -- closure-name supply
    , binderN : Int -- E's synthetic-binder supply (negative ids; see freshBinder)
    , arities : Dict String Int
    , defuns : Dict String Defun
    , seeded : Set.Set String
    , defunKey : String -- the SELF-TAIL key ("" for closures — lowerApp's self-call check)
    , binderKey : String -- the BINDER-MAP key (the enclosing defun's key for closures, whose params' types live in ITS binder map)
    , qname : String
    , abi : Dict String (List Int) -- B6: the WORD-ABI class table (key -> per-param word widths); MEMBERSHIP is the ABI class
    , valParams : Dict String (List Bool) -- EMITTER6 F1: each key's DECLARED parameter classes (`True` = the `:val` class — a possible heap reference); the pointer-read refuse reads it, and a key ABSENT here is all-`:val` (the conservative default)
    , structRef : Dict String Bool -- F2b: each STRUCT TYPE's field class (`True` = its storage may hold a reference — Mid.Rt.structRefTable); read only by the entry-copy refuse, which cannot ask `valParams` (that answers for the whole struct)
    , structParam : Dict String (List String) -- F2b: the STRUCT TYPE NAMES among each key's parameters (Mid.Rt.structParamTable) — the Mid.Ir binder carries no type, so the refuse cannot see them any other way
    , structParamRoots : Dict String (List (List Int)) -- G2: each key's per-parameter rootable val-class FIELD WORD indices (Mid.Rt.structParamRoots) — what the prologue registers after the entry copy
    , structUnrooted : Dict String Bool -- G2: each STRUCT TYPE that may hold a reference the root table does NOT list (a union block, a rejected layout); the entry-copy refuse keys on it
    , bodyRootPush : Bool -- mid-c scan-map: THIS body pushed a kind-1 registry root (`Rt.rootPushValue`) from a surface struct LOCAL's declaration, so `withPrologue` must snapshot the registry depth and the exit splice must pop it.  Set by the RawCall arm below, per defun, and NEVER for an `Rt.*` body (runtime.mid keeps its hand-rooted shapes)
    , floatRet : Set String -- THIS UNIT: the defuns whose DECLARED result is a raw `float` (Rt.floatRetTable) — the result is a `d` register on the word tail, so it is NOT a word and NOT an aggregate; read by `rawAbiRetSigClass` and the two float/word argument classifiers
    , floatRetSlot : Maybe Int -- THIS UNIT: the ONE frame slot a `-> float` defun's tail writes its `d` into, and `@ret` loads back out.  The word tail has no phi, so a two-branch tail If joins its branches HERE instead (both store, both `jmp @ret`); a flat tail stores too, so the two shapes have ONE return path.  `Nothing` for every defun that does not return a float — those emit exactly as before
    , wordRetSlot : Maybe Int -- THIS UNIT: the same protocol for a WORD result, and reserved only when the tail CAN produce a two-ret join (`wordTailJoinsTwoRets`), so no defun that compiles today gains one — the corpus's byte identity is the proof of that estimator.  `Nothing` for every other defun, which emits exactly as before
    , loops : List LoopFrame -- (B4) the ENCLOSING loops, innermost first: what a Break/Continue leaf resolves against
    , ptrRead : Set String -- VR1: the defuns that READ their params through the incoming `l` pointer (no entry blit); see ptrReadKeys
    , paramPtr : Dict Int Il.Arg -- VR1: binder id -> the incoming `l` pointer holding that param (ptrRead defuns only)
    , noCollect : Set String -- P5: the CALL SYMBOLS whose execution cannot reach a GC safepoint (Mid.Rt.allocating's complement + the non-collecting libc entries); a call to anything else is a safepoint
    -- A FRAME-FREE SEAT CALLER IS "CANNOT COLLECT", SO THIS SET CANNOT DECIDE A
    -- FRAME ALONE: a seat that is not in `runtime.allocating` lands here, and a
    -- SURFACE defun calling it would then be classified frame-free around an
    -- allocating call — dropping its roots silently, under a collection.  What
    -- saves it is the OTHER conjunct of P5's predicate, `Liveness.escapesOf`
    -- counting a call that passes a FRAME ADDRESS (a lean seat call passes
    -- slot addresses: `call $q_Rt_x2eallocRecord(l %s5, l %s5, l %s5, w 1)`).
    -- That is a dependency between two files and one ABI property, and it is
    -- pinned by TestMain's row "A SURFACE DEFUN'S FRAME RESTS ON A NAMED
    -- CONJUNCT" (it classifies the emitted record probe three ways, including
    -- the stripped-operand world where the frame IS dropped).  If the lean ABI
    -- ever stops passing slot addresses, that row is the only thing that will
    -- say so.
    , leafFree : Bool -- P5's A/B switch (QBE_NOLEAF=1 -> False = every surface defun keeps its pooled frame, i.e. the pre-P5 shape)
    , shape : ShapeEnv -- perf payload u2: the payload-shape facts (see THE PAYLOAD-SHAPE FACT).  Module-wide halves seeded once, the two binder sets re-seeded per defun; `fastPayload` is QBE_NOFASTPAYLOAD's reader and the ONLY thing that turns the hint off
    , tailEmit : Bool -- Q1b: may this defun emit a real `tcall`?  TRUE only for an RtGeneric (closure-ABI) body, which is exactly the condition the backend's C4 re-checks — C4 demands the CALLEE's return class EQUAL the enclosing body's, and `closureRetClass` is the one statement of that class (`:val` on both arms)
    , pooledFrame : Bool -- (U1) does this defun hold a ROOTED frame (proKind PFrame)?  A DSL `tailcall` must see the block's own frame EXIT before it, and the two arms spell that exit differently (perf U-N2): the val arm's pooled block goes back to the pool and the CALLEE's frame-enter may pop and memset the very same block, so a tcall that skipped the leave would orphan (leak) the caller's frame per hop; the word arm's native block must be UNLINKED or the chain keeps pointing at a dead stack frame the collector then walks.  A PAlloc block (frame-free lean, rawAbi) dies with the C frame and needs no exit.
    , census : Census -- QBE_LOWCENSUS: the measurement counters (see THE LOWCENSUS INSTRUMENT below).  Bumped at the four lowering seats and READ only by `censusSummary` (which QbeModule emits under the flag), so no lowering decision can consult one and the hatch-OFF emit is byte-identical — the E1 bar
    }


{-| THE ONE WAY A COLD FIELD IS WRITTEN.

The direct spelling would be `{ s | c = { s.c | f = v } }`, and the tree
refuses it twice over: `tools/elm-expand.js` (the seam every elm-make site
goes through) parses a record update whose base must be a NAME, so a field
access there answers "expecting |"; and OSIER`S OWN CHECKER (which compiles
this file) cannot type a record update through a lambda-bound parameter —
the same wall the `unitBase`/`setUnitBase` accessors below exist for.  A
named setter with a signature pins the record type, so every cold write is
one of these.
-}


setFreshData : String -> String -> DataDef -> S -> S
setFreshData key name dat s =
    let
        c0 =
            s.c
    in
    { s
        | c =
            { c0
                | dataN = c0.dataN + 1
                , dataKeys = Dict.insert key name c0.dataKeys
                , datas = dat :: c0.datas
            }
    }


setRawIntBinder : Int -> Il.Arg -> S -> S
setRawIntBinder id raw s =
    let
        c0 =
            s.c
    in
    { s
        | c =
            { c0
                | rawInt = Dict.insert id raw c0.rawInt
                , intBinders = Set.insert id c0.intBinders
            }
    }


setBinderN : Int -> S -> S
setBinderN v s =
    let
        c0 =
            s.c
    in
    { s | c = { c0 | binderN = v } }


setBodyRootPush : Bool -> S -> S
setBodyRootPush v s =
    let
        c0 =
            s.c
    in
    { s | c = { c0 | bodyRootPush = v } }


setFloatRetSlot : Maybe Int -> S -> S
setFloatRetSlot v s =
    let
        c0 =
            s.c
    in
    { s | c = { c0 | floatRetSlot = v } }


setWordRetSlot : Maybe Int -> S -> S
setWordRetSlot v s =
    let
        c0 =
            s.c
    in
    { s | c = { c0 | wordRetSlot = v } }


setCensus : Census -> S -> S
setCensus v s =
    let
        c0 =
            s.c
    in
    { s | c = { c0 | census = v } }


setAllocHoist : Maybe AllocHoist -> S -> S
setAllocHoist v s =
    let
        c0 =
            s.c
    in
    { s | c = { c0 | allocHoist = v } }


setRawInt : Dict Int Il.Arg -> S -> S
setRawInt v s =
    let
        c0 =
            s.c
    in
    { s | c = { c0 | rawInt = v } }


setRawFloat : Dict Int Il.Arg -> S -> S
setRawFloat v s =
    let
        c0 =
            s.c
    in
    { s | c = { c0 | rawFloat = v } }


setRawWord : Dict Int Il.Arg -> S -> S
setRawWord v s =
    let
        c0 =
            s.c
    in
    { s | c = { c0 | rawWord = v } }


setBinderSlots : Dict Int Int -> S -> S
setBinderSlots v s =
    let
        c0 =
            s.c
    in
    { s | c = { c0 | binderSlots = v } }


setLoops : List LoopFrame -> S -> S
setLoops v s =
    let
        c0 =
            s.c
    in
    { s | c = { c0 | loops = v } }


{-| (B4) one enclosing loop's two block labels, as the `Loop` emission built
them.  `top` is the loop's ENTRY block — the condition test — so `continue`
re-evaluates the condition (and a `for`'s step has already been emitted into
the body before the leaf), and `exit` is the block after the loop.
-}
type alias LoopFrame =
    { top : String
    , exit : String
    }

-- ========================= THE LOWCENSUS INSTRUMENT =========================
-- `QBE_LOWCENSUS=1` prepends ONE `# lowcensus: k=v k=v …` line to the emitted
-- .ssa (`QbeModule.noteOf`, gated on the flag; the same seat `# mono:` and
-- `# join:` use).  The counters are bumped at the seats that decide a
-- representation FROM A STATIC TYPE FACT — `lowerRecordGet`'s positional read,
-- the proven-type fast paths and the word-arm fallthrough of `lowerArith` /
-- `lowerCompare` / `lowerNumEq` — plus every `Rt.boxInt` the emitter writes.
--
-- THIS IS A MEASUREMENT, NOT A SWITCH.  Nothing reads a counter: no branch,
-- no arity, no seed consults one, so the hatch-OFF emit is byte-identical (the
-- E1 bar, and `tools/osier-corpus-ssa.sh`'s 159/159 is the proof).  Counting
-- is unconditional so that ON cannot move a decision; the flag only decides
-- whether the SUMMARY reaches the note.
--
-- A `Dict String Int` and not a record of eighty fields: the note's ORDER is
-- `censusKeys` (a fixed list, so the line is stable and a reader can diff two
-- runs), the per-defun accumulation is the ordinary `S` threading (one state
-- flows through every defun, so no summing pass exists to get wrong), and the
-- keys ARE the reported names — a key is never renamed silently.
type alias Census =
    Dict String Int


emptyCensus : Census
emptyCensus =
    Dict.empty


bump : String -> Census -> Census
bump key c =
    Dict.update key (\m -> Just (1 + Maybe.withDefault 0 m)) c


{-| THE NOTE'S FIELD ORDER — the one place it is stated.  Denominators first
(`*_total`), then the split, then the shape histograms, so a reader can always
answer "out of how many?" without hunting.  A counter that never fires is
printed as 0 rather than omitted: a missing field and a zero are different
facts, and only the zero is a measurement.
-}
censusKeys : List String
censusKeys =
    [ "recget_total"
    , "arith_total"
    , "cmp_total"
    , "recget_pos"
    , "recget_pos_duplabel"
    , "recget_assoc"
    , "rg_norec"
    , "rg_nonvar"
    , "rg_nonvar_app"
    , "rg_nonvar_recget"
    , "rg_nonvar_case"
    , "rg_nonvar_let"
    , "rg_nonvar_if"
    , "rg_nonvar_primapp"
    , "rg_nonvar_lit"
    , "rg_nonvar_other"
    , "rg_nodefun"
    , "rg_absent"
    , "rg_notmap"
    , "rg_notrec"
    , "rg_opentail"
    , "rg_nofield"
    , "arith_route_word"
    , "arith_fast_int"
    , "arith_fast_int_w"
    , "arith_fast_float"
    , "arith_plus"
    , "arith_minus"
    , "arith_mul"
    , "arith_both_int"
    , "arith_both_float"
    , "arith_one_typed"
    , "arith_none_typed"
    , "arith_shape_lit"
    , "arith_shape_varint"
    , "arith_shape_varfloat"
    , "arith_shape_varother"
    , "arith_shape_varunknown"
    , "arith_shape_app"
    , "arith_shape_other"
    , "cmp_route_word"
    , "cmp_fast_int_w"
    , "cmp_eq_total"
    , "cmp_eq_both_int"
    , "cmp_eq_both_float"
    , "cmp_eq_one_typed"
    , "cmp_eq_none_typed"
    , "cmp_ne_total"
    , "cmp_ne_both_int"
    , "cmp_ne_both_float"
    , "cmp_ne_one_typed"
    , "cmp_ne_none_typed"
    , "cmp_lt_total"
    , "cmp_lt_both_int"
    , "cmp_lt_both_float"
    , "cmp_lt_one_typed"
    , "cmp_lt_none_typed"
    , "cmp_le_total"
    , "cmp_le_both_int"
    , "cmp_le_both_float"
    , "cmp_le_one_typed"
    , "cmp_le_none_typed"
    , "cmp_gt_total"
    , "cmp_gt_both_int"
    , "cmp_gt_both_float"
    , "cmp_gt_one_typed"
    , "cmp_gt_none_typed"
    , "cmp_ge_total"
    , "cmp_ge_both_int"
    , "cmp_ge_both_float"
    , "cmp_ge_one_typed"
    , "cmp_ge_none_typed"
    , "cmp_shape_lit"
    , "cmp_shape_varint"
    , "cmp_shape_varfloat"
    , "cmp_shape_varother"
    , "cmp_shape_varunknown"
    , "cmp_shape_app"
    , "cmp_shape_other"
    , "boxint_total"
    , "boxint_const"
    , "boxint_dyn"
    , "boxint_argstage"
    , "boxint_biglit"
    ]


{-| The note's payload, WITHOUT the leading `# ` (`QbeModule.prependNote` adds
that).  Always non-empty: a program with no measured site prints every field
as 0, which is a measurement — "the population is empty" — not an absent one.
-}
censusSummary : Census -> String
censusSummary c =
    "lowcensus: "
        ++ String.join " "
            (List.map
                (\k -> k ++ "=" ++ String.fromInt (Maybe.withDefault 0 (Dict.get k c)))
                censusKeys
            )


{-| ONE OPERAND'S SHAPE, for the histograms.  `varint`/`varfloat` mean the
binder's checker type SAYS Int/Float — the fact that exists even where the
word arm refuses to use it (`isIntExp`/`isFloatExp` are `not (wordArm s)`), so
these two buckets are the CEILING for "a type fact the arm could convert".
`varother` is a binder with a type that is neither; `varunknown` is a binder
with no type fact at all (a synthetic binder, a failed re-inference, a unit
whose checker record was dropped).  Read through `typeOfBinder`, i.e. the
SAME seat `isIntKnown` reads.
-}
opShape : S -> Exp -> String
opShape s exp =
    case exp of
        Lit _ ->
            "lit"

        Var id ->
            case typeOfBinder s id of
                Just (Rep.TCon "Int" []) ->
                    "varint"

                Just (Rep.TCon "Float" []) ->
                    "varfloat"

                Just _ ->
                    "varother"

                Nothing ->
                    if Set.member id s.c.intBinders then
                        "varint"

                    else if Dict.member id s.c.rawFloat then
                        "varfloat"

                    else
                        "varunknown"

        App _ ->
            "app"

        _ ->
            "other"


{-| Classify ONE two-operand site: the pair COLLAPSE (`both_int` / `both_float`
/ `one_typed` / `none_typed`, by the UNGATED type facts `isIntKnown` /
`isFloatKnown`) and — when `shapeTag` is non-empty — one bump per operand into
the shape histogram.  `tag` names the operator class, so the caller's own key
prefix is the only thing that varies.
-}
censusPair : S -> String -> String -> List Exp -> Census -> Census
censusPair s tag shapeTag args c =
    let
        a =
            first args

        b =
            second args

        ai =
            isIntKnown s a

        bi =
            isIntKnown s b

        af =
            isFloatKnown s a

        bf =
            isFloatKnown s b

        c1 =
            if ai && bi then
                bump (tag ++ "_both_int") c

            else if af && bf then
                bump (tag ++ "_both_float") c

            else if (ai || af) /= (bi || bf) then
                bump (tag ++ "_one_typed") c

            else
                bump (tag ++ "_none_typed") c

        shape k acc =
            if shapeTag == "" then
                acc

            else
                bump (shapeTag ++ "_" ++ k) acc
    in
    shape (opShape s b) (shape (opShape s a) c1)


{-| A generated function plus the prologue facts only known completely after
the body walk (frame size), plus driver facts (static arity, captures).
-}
type alias PendingFunc =
    { func : Func
    , nslots : Int
    , nparams : Int
    , ncaps : Int
    , slotPrefix : Int -- FM-2: the RESERVED PREFIX width — result + params + captures, i.e. the value the fresh-slot counter STARTED at (`s0.slot`).  The coalescer may not renumber a slot below it, because the prologue's param/capture copies are emitted from ABI indices after the pass runs.  A FIELD, not a re-derivation: the U3b drift class (the counter moved and a hand-written `slotTmp (i + 2)` did not).
    , pro : Pro
    , rawAbi : Bool -- RtRawWord (stage 6 U2): the prologue skips the param blits — the params live in `l` registers, not frame slots
    , paramWords : Bool -- AREA 6: the incoming `l` registers ARE the VALUE WORDS (the word arm's RtGeneric ABI), so the prologue STORES each one into its slot instead of blitting from it as a pointer
    , ptrRead : Bool -- VR1: the prologue skips the param blits — the body reads them through the incoming `l` pointer
    , paramWidths : List Int -- B6: this defun's per-parameter word widths (a struct VALUE parameter is its layout size; the entry copy spills that many words)
    , structParamRoots : List (List Int) -- G2: this defun's per-parameter rootable val-class FIELD WORD indices (Mid.Rt.structParamRoots); empty for every defun that takes no val-carrying struct by value
    , bodyRootPush : Bool -- mid-c scan-map: this body pushed a kind-1 root from a struct LOCAL's declaration (Cold.bodyRootPush after the body walk), so the prologue snapshots the registry depth even with no param pushes and the exit splice pops it
    , entryKey : Maybe String -- Just key for top-level defuns (meta table)
    , allocHoist : Maybe AllocHoist -- C1: the prologue instructions this defun's sites share (Nothing = no inline site, so no cost)
    , preFrame : Maybe PreFrame -- handoff-rt2b-preframe: this body IS a comparison-family fixnum guard (see `preFrameShape`), so `withPrologue` can put a frameless entry in front of it.  Nothing on every other defun.
    , wideRetSlot : Maybe Int -- SLOT LAYOUT (w32): the word/float result cell whose store is WIDER than one value slot, so it occupies the two slots `k`/`k+1` (`k` is this field).  Nothing on the 8-byte arm, where a slot IS a machine word (`wideRetCell`)
    }


{-| How the function's frame base `%f` materializes (osier-midabi).  `PFrame`
is the ROOTED block — NATIVE on the word arm since perf U-N2 (an `alloc8`
block in this defun's own machine frame, `24 + 8*nslots` bytes, linked into the
frame chain that globals word 1 heads: the collector walks it, so it needs no
registry entry and no pool), and still the POOLED, ZEROED block from
`rt_frame_enter` on the val arm (the frozen differential oracle) — the generic
closure ABI, and every body whose live-ACROSS set is non-empty (mid-c F3: the
same key the frame-free refuse reads).  `PAlloc` is the
lean frame-FREE arm: a plain `alloc8` scratch block (a COMPILE-TIME QBE frame
slot — vendor/qbe amd64/isel.c turns a constant-size alloc8 into Onop plus a
slot assignment), unzeroed and unregistered as a root, which is sound exactly
because the classification proved no slot is live ACROSS a safepoint in this
body (`allAcrossEmpty`; mid-c F3 — the weaker "no safepoint is reachable" is
`PLeaf`'s).
`PLeaf` is the SAME frame-free shape for a SURFACE defun (perf P5): it adds
the one thing a surface defun needs that a lean one does not — slot 0 (the
result) is read by the RETURN path WITHOUT a tag test, which the pooled frame
supplied by being memset at enter, so a PLeaf prologue materializes that word
with one 8-byte store (see leafTailZero in withPrologue).  ONE store on BOTH
arms: the word arm's second one (slot 1's `:ret` kind word) went with `:ret`.
-}
type Pro
    = PFrame
    | PAlloc
    | PLeaf


{-| The Rt defun calling convention (stage 6 U2 extends the two lean arms
with the raw-word one).  `RtGeneric` is the generic closure ABI (`:val`
params, `:ret` result, rt_frame_enter — the whole Rt program under
QBE_NORTLEAN=1); `RtLeanRooted`/`RtLeanFree` are the lean ABI (osier-midabi,
3 pointer params + count, direct `:val` return) with a pooled ROOTED frame
or a frame-FREE `alloc8` scratch block; `RtRawWord` is the raw-word ABI
(plan obs-4): one `l` param per defun param, an `l` result, frame-FREE —
the shape the stage-6 driver/ABI defuns (Rt.die/Rt.halt, the frame pair,
the apply family, Rt.main) lower with.
-}
type RtAbi
    = RtGeneric
    | RtLeanRooted
    | RtLeanFree
    | RtRawWord


{-| The rawAbi RESULT class per key (stage 6 A1): Rt.die/Rt.halt return an
`l` word (the message pointer / the dead halt binder — both never read), and
Rt.main returns the exit CODE as a `w` word — what crt0 reads back from
`int main(argc, argv)`.  The ARITY is backend-neutral and lives in
Mid.Rt.rawAbiArity; the CLASS is a QBE fact, so it lives here beside the
convention's lowering.
-}
rawAbiRetClass : String -> AbiTy
rawAbiRetClass key =
    if key == "Rt.main" then
        Base W

    else if key == "Rt.apply" then
        -- stage 6 B1: Rt.apply returns the 40-byte `:val` (applyGo's
        -- `.done` value) through sret, exactly the rt_apply seat's C ABI.
        Agg "val"

    else if key == "Rt.apply-tail" then
        -- U3a: `:val` (40 B).  It used to be the 80-byte `:ret` because its
        -- body handed a `.tail` request upward for Rt.bounce to chase.  It now
        -- `tcall`s Rt.applyTailGo, which returns the finished Value — and
        -- abi1's C4 demands the tcall's class EQUAL the enclosing body's, so
        -- the two flips are one fact.  U3b then deleted the `.tail` family
        -- outright (Rt.tail-known/Rt.bounce/Rt.bounceGo) — see the note below
        -- where the `Rt.tail-known` case used to be.
        Agg "val"

    else if key == "Rt.applyTailGo" then
        -- U3a: the generic-apply TAIL LOOP.  A `:val` result (the finished
        -- value, or the partially-applied closure) through sret, and — the
        -- part that matters — WORD-class parameters, because it is the target
        -- of `Rt.apply-tail`'s `tcall` and J16 refuses a val parameter on a
        -- TailDefun.  Declared rawAbi for exactly that reason (Mid.Rt.rawAbi),
        -- the same override shape Rt.globalClosure has: an all-word parameter
        -- list with an aggregate result.
        Agg "val"

    -- U3b: the `Rt.tail-known` case (`Agg "ret"`, the 80-byte `.tail`
    -- request) is GONE with the defun.  NO rawAbi key returns `:ret` any
    -- more, so this function's aggregate answer is always `:val` — the
    -- `Agg "ret"` arm of lowerFunBody's @ret block below went with it, and
    -- with it the last reader of the `.tail` offsets in Mid.RtLayout.

    else if key == "Rt.boxInt" then
        -- AREA 4 (perf word-arm-area4): the boxed-integer seat returns the
        -- tagged Value (a code-13 heap pointer) through sret, so the emitter
        -- stores the loaded word straight into the destination slot.  Its one
        -- word param is the raw i64 that did not fit the fixnum.
        Agg "val"

    else if key == "Rt.globalClosure" then
        -- ZIGHOST Z3: the closure-cache seat returns the 40-byte lambda
        -- Value through sret, exactly the deleted Zig seat's C ABI
        -- (rt_global_closure -> Value).  Its ONE word param is the static
        -- descriptor's address.  AGG-returning rawAbi defuns lower their BODY
        -- through the value path (lowerTail), which is what lets this one
        -- keep a one-sided `return` guard on the cache hit.
        Agg "val"

    else
        Base L


{-| stage 6 B1: is a rawAbi defun's RESULT an aggregate (sret) rather than a
word?  Aggregate-returning rawAbi defuns lower their BODY through the value
path (`lowerTail` — so they may end in an If/recur, which the word tail
rejects) and hand slot 0 to the @ret block; word-returning ones keep the
`lowerTailWord` path.
-}
rawAbiRetIsAgg : String -> Bool
rawAbiRetIsAgg key =
    case rawAbiRetClass key of
        Agg _ ->
            True

        Base _ ->
            False


{-| Q1b: the static arity budget for a `tcall`.  Our ABI spends rdi on the
hidden sret pointer (a closure body's result is an aggregate — the 40-byte
`:val` on the value arm, which is inmem, so the pointer is a real argument
register) and rax on `env` when the callee is a closure; the remaining integer
argument registers are rsi, rdx, rcx, r8, r9 — five.  The design's census
(MEASURED over the 4,786 static tail-call sites of the self-emit AT 81ae3fb,
where every one of them was an `Rt.tail-known` request) is 1→2113, 2→1759,
3→505, 4→169, 5→198, 6→24, ... so a budget of 4 covers 95.0% of them, and the
240 arity-5+ sites keep a correct non-tail lowering — a STATIC, compile-time
choice between two correct lowerings, never a fallback of an emitted tcall.
U3a did not change the POPULATION: the same 240 sites take the ordinary call.
What changed is the under-budget ones — they `tcall` the callee directly
instead of asking Rt.tail-known to build a `.tail` request for it.  (Five would
also fit a direct call, which passes no count word; the budget is held at the
design's number so the census above stays the claim it was measured as.)
-}
maxTailCallArgs : Int
maxTailCallArgs =
    4


{-| The rawAbi ARITY agreement check (stage 6 A1): Mid.Rt.rawAbiArity is the
ONE place the raw-word defuns' param counts are declared.  Checked against
the defun's ACTUAL params at lowerDefun AND against the generated call
sites' actual word counts — a mismatch (a param added in U3-U5 without
touching the record, or a hand-wired call site left under-applied) is a
compile Err, never the silent register-class miscompile the record exists to
kill (the SEGV class the U2 review's nice-to-have 5 named).
-}


rawAbiArityAgree : String -> Int -> Result String ()
rawAbiArityAgree key actual =
    case Dict.get key MidRt.rawAbiArity of
        Just arity ->
            if arity == actual then
                Ok ()

            else
                Err
                    ("qbe: rawAbi arity mismatch for "
                        ++ key
                        ++ " — Mid.Rt.rawAbiArity says "
                        ++ String.fromInt arity
                        ++ " but this defun/call site has "
                        ++ String.fromInt actual
                        ++ " (a param added without updating the record, or a generated call site under-applying)"
                    )

        Nothing ->
            Err ("qbe: rawAbi key " ++ key ++ " has no Mid.Rt.rawAbiArity entry — the record must cover every rawAbi key")


emit : Il.Inst -> S -> S
emit inst s =
    { s | curBody = inst :: s.curBody }


freshTmp : S -> ( String, S )
freshTmp s =
    ( "t" ++ String.fromInt s.tmp, { s | tmp = s.tmp + 1 } )


freshLbl : String -> S -> ( String, S )
freshLbl word s =
    ( word ++ "_" ++ String.fromInt s.lbl, { s | lbl = s.lbl + 1 } )


freshSlot : S -> ( Int, S )
freshSlot s =
    ( s.slot, { s | slot = s.slot + 1 } )


slotTmp : Int -> String
slotTmp i =
    "s" ++ String.fromInt i


-- E's synthetic binder supply: a NEGATIVE id (FromAst issues positive ids from
-- a per-defun counter, so negatives can never collide) for the transient
-- binders Lower's record lowering builds (the record subexpression is bound
-- once and read through the tag test and its branches).
freshBinder : S -> ( Binder, S )
freshBinder s =
    ( { id = -1 - s.c.binderN, name = "rec" ++ String.fromInt s.c.binderN }
    , (setBinderN (s.c.binderN + 1 ) s)
    )


freshBinders : Int -> S -> ( List Binder, S )
freshBinders n s =
    if n <= 0 then
        ( [], s )

    else
        let
            ( b, s1 ) =
                freshBinder s

            ( rest, s2 ) =
                freshBinders (n - 1) s1
        in
        ( b :: rest, s2 )


closeBlock : Jump -> S -> S
closeBlock jump s =
    { s
        | blocks = { label = s.curLabel, body = List.reverse s.curBody, jump = jump } :: s.blocks
        , curBody = []
    }


startBlock : String -> S -> S
startBlock label s =
    { s | curLabel = label, curBody = [] }


jumpTo : String -> S -> S
jumpTo label s =
    closeBlock (Jmp label) s


{-| Merge a closure body-walk's results into the caller's state: the closure's
own pending func and its datas/key supplies come from the body walk, every
other field carries over from the caller.  A NAMED function (not a lambda) so
the update base is an ANNOTATED closed `S`: the checker cannot discharge a
second setter from a fresh lambda-bound base.
-}
mergeClosureResult : PendingFunc -> S -> S -> S
mergeClosureResult pending sInner s5 =
    let
        c0 =
            s5.c

        ci =
            sInner.c
    in
    { s5
        | c =
            { c0
                | funcs = pending :: List.foldl (::) c0.funcs ci.funcs
                , census = ci.census
                , datas = ci.datas
                , dataKeys = ci.dataKeys
                , dataN = ci.dataN
                , cloN = ci.cloN
            }
    }


-- Deduplicated static data: same content -> same symbol.
freshData : String -> (String -> DataDef) -> S -> ( String, S )
freshData key mk s =
    case Dict.get key s.c.dataKeys of
        Just name ->
            ( name, s )

        Nothing ->
            let
                name =
                    "d" ++ String.fromInt s.c.dataN
            in
            ( name
            , (setFreshData key name (mk name) s)
            )



-- ============================ ENTRY ============================
-- lower arityTable program entryKey: reachability from entryKey over GRef
-- edges, one QBE function per reachable defun (+ closure functions, + Desc/
-- string/symbol/float/prim-name data), the rt_callN dispatchers, the global
-- Descs, and the driver's meta table.


-- Order-preserving dedupe (the concatenated seed lists can overlap when two
-- hatches share a helper — emitting a defun twice is a duplicate QBE symbol,
-- a class this unit hit once before Rt.closure grew its own 0-based fill).
unique : List String -> List String
unique xs =
    List.foldl
        (\x ( seen, acc ) ->
            if Set.member x seen then
                ( seen, acc )

            else
                ( Set.insert x seen, acc ++ [ x ] )
        )
        ( Set.empty, [] )
        xs
        |> Tuple.second


{-| THE WORD ARM'S LOUD GATE, per construct (VR3b1 introduced it as ONE choke
point before the reachability walk; VR3b2 turned it into a per-construct gate
so the arm can port AREA BY AREA without ever emitting a half-word module).

`QBE_VALREP=word` does NOT make the word representation work.  The arm exists
so the representation is a knob with a LOUD off-switch rather than a
half-flipped emitter: a half-word emit LINKS CLEANLY and then reads another
representation's bytes at the wrong offset — the exact failure Mid.RtLayout's
header exists to prevent.  So every construct the word arm cannot lower YET
fails here, by name, and because every emit site returns `Result`, one failure
means NO IL AT ALL (there is no path that emits some word-arm code and some
val-arm code).

`what` NAMES THE CONSTRUCT AND ITS WORKLIST AREA.  The full worklist is beside
`RtLayout.wordLayout`; the running ported/un-ported table is in
`handoff-perf-vr3b2-result`.
-}
wordArmUnsupported : String -> String
wordArmUnsupported what =
    "qbe: QBE_VALREP=word is NOT IMPLEMENTED (perf VR3b2): the emitter cannot lower "
        ++ what
        ++ " — the word arm stops at its un-ported constructs instead of emitting half-word code (nothing was emitted). The worklist is beside `wordLayout` in Mid/RtLayout.elm; the ported/un-ported table is in handoff-perf-vr3b2-result."


{-| THE WIDTH'S OWN WORDS for AREA 4's messages: what its fixnum is called, how
its fit test is described, and the pointer bound it is safe below (VAL-REMOVAL
V1/U1c D5).

At 8 bytes these are the strings the arm has always emitted — a `Die`/refusal
message is a DATA ITEM, so this keeps the corpus byte-identical — and at 4 bytes
they name the i29 bound and the BOUND TEST, because a message that still says
"round-trip through the tag bits" while the code compares bounds is the kind of
overclaim this repo keeps paying for.
-}
fixnumWords : RtLayout.ValLayout -> { tag : String, check : String, ptr : String }
fixnumWords layout =
    if valueTyOf layout == W then
        { tag = "i29", check = "fit the i29 fixnum bound", ptr = "2^28" }

    else
        { tag = "i61", check = "round-trip through the tag bits", ptr = "2^47" }


{-| THE 4-BYTE WORD'S BOXED INTEGER IS ONE `w` (VAL-REMOVAL V1/U1c D7), so the
only compile-time constant this width cannot box is one that is not an i32.  It
refuses by name rather than truncating — the same loud-off-switch discipline as
the word arm's own choke point.
-}
word32IntRefusal : String -> String
word32IntRefusal what =
    "qbe: QBE_WORDWIDTH=32 cannot lower " ++ what ++ ": a 4-byte Value word's boxed integer is ONE i32 word, so a constant outside i32 has no body to live in. Nothing was emitted."


{-| Is this emit running for the 8-byte tagged-word instance?  ONE predicate,
read by every per-construct gate, so a gate cannot disagree with the arm it is
guarding.
-}
wordArm : S -> Bool
wordArm s =
    wordArmLayout s.c.layout


{-| THE WORD FAMILY, NOT ONE INSTANCE (VAL-REMOVAL V1/U1a).  This used to be
`s.c.layout == RtLayout.wordLayout`, which was the whole family while there were
TWO instances.  With a THIRD — `word32Layout`, the same representation one word
narrower — record equality answers False for it and every per-construct gate
would flip to the VAL path on a word-family layout: the silent-wrong the plan
named as this unit's likeliest defect.  So the predicate is the two fields that
DEFINE the family — the tag names the kind (`heapTagIsKind`) and a body unit is
ONE word (`valuePayloadWords` 0) — and both width instances answer True
(the third, the 40-byte `valLayout`, is deleted: VAL-REMOVAL 0.6).
-}
wordArmLayout : RtLayout.ValLayout -> Bool
wordArmLayout layout =
    layout.heapTagIsKind && layout.valuePayloadWords == 0


-- ==================== THE VALUE WORD'S WIDTH (VAL-REMOVAL V1/U1b) ====================
-- ONE statement of "how wide is a Value word in the IL", read by every
-- spelling that used to hardcode `l`.  The ARM is no longer the question:
-- `wordLayout` and `word32Layout` are the SAME representation one word apart,
-- so the type letter, the load, the store and the call class all follow
-- `wordBytes` (8 -> `l`/loadl/storel, 4 -> `w`/loadw/storew) and nothing else.
--
-- WHAT DOES NOT FOLLOW IT.  An ADDRESS is a machine pointer, not a Value: a
-- slot's address, the frame pointer, a body address and the header address
-- stay `l` at both widths (a 4-byte Value word HOLDS a 32-bit heap address,
-- but the register it is added to is 64-bit).  So `Bin ... L Add` on an
-- address is untouched, and only the sites that carry a VALUE word read the
-- functions below.

{-| The QBE type of a VALUE WORD on this instance: `l` at 8 bytes, `w` at 4. -}
valueTyOf : RtLayout.ValLayout -> Ty
valueTyOf layout =
    if layout.wordBytes == 4 then
        W

    else
        L


{-| The load that reads a VALUE WORD (`loadl`/`loadw`). -}
valueLoadOf : RtLayout.ValLayout -> LoadOp
valueLoadOf layout =
    if layout.wordBytes == 4 then
        LoadW

    else
        LoadL


{-| The store that writes a VALUE WORD (`storel`/`storew`). -}
valueStoreOf : RtLayout.ValLayout -> StoreTy
valueStoreOf layout =
    if layout.wordBytes == 4 then
        StoreW

    else
        StoreL


{-| The ABI CLASS of a value word (a parameter, a call argument, a result). -}
valueClassOf : RtLayout.ValLayout -> AbiTy
valueClassOf layout =
    Base (valueTyOf layout)


{-| A value-word binary op: `%t =<ty> op a, b`. -}
emitValueBin : String -> BinOp -> Il.Arg -> Il.Arg -> S -> S
emitValueBin t op a b s =
    emit (Bin (Just t) (valueTyOf s.c.layout) op a b) s


{-| A value-word comparison: the OPERAND type selects `ceql`/`ceqw`. -}
emitValueCmp : String -> CmpOp -> Il.Arg -> Il.Arg -> S -> S
emitValueCmp t op a b s =
    emit (Cmp (Just t) (valueTyOf s.c.layout) op a b) s


{-| A value-word LOAD from an address, into temp `t`. -}
emitValueLoad : String -> Il.Arg -> S -> S
emitValueLoad t addr s =
    emit (Load (Just t) (valueTyOf s.c.layout) (valueLoadOf s.c.layout) addr) s


{-| A value-word STORE to an address. -}
emitValueStore : Il.Arg -> Il.Arg -> S -> S
emitValueStore v addr s =
    emit (Store (valueStoreOf s.c.layout) v addr) s


{-| A VALUE-UNIT STORE INTO A COMPUTED ADDRESS (VAL-REMOVAL V1/U1c-2a) — the
written form of a payload word or a header word.

At 8 bytes it is `storel` and byte-identical to the `emitValueStore` it
replaces.  At 4 bytes a `storew`'s VALUE operand must be a `w` temp (MEASURED:
qbe answers "invalid type for second operand in storew" for an `l` value), so
the value is narrowed with `and -1` — the same idiom `emitValueExtend` uses to
re-enter the value word, exact because QBE's subtyping reads an `l` operand's
low 32 bits.  A literal needs no narrowing: a `w` slot takes an `Il.Con`
directly.
-}
storeUnit : Il.Arg -> Il.Arg -> S -> S
storeUnit v addr s =
    if valueTyOf s.c.layout == W then
        case v of
            Il.Con _ ->
                emit (Store StoreW v addr) s

            _ ->
                let
                    ( nT, s1 ) =
                        freshTmp s
                in
                s1
                    |> emit (Bin (Just nT) W And v (Il.Con -1))
                    |> emit (Store StoreW (Il.Tmp nT) addr)

    else
        emit (Store StoreL v addr) s


{-| WIDEN a 32-bit computation into a VALUE WORD — the `sar`/`and`/`extsw` and
`cmp`/`extsw` idioms that re-enter a word from an i32 temp.

At 8 bytes the word is 64 bits, so the temp is SIGN- or ZERO-extended into it
(`extsw`/`extuw`).  At 4 bytes the word IS 32 bits, so the extension would be
the identity — and it is emitted AS one (`and %t, -1` at `w`) rather than
dropped, because the destination temp must EXIST: every caller goes on to name
it, and a temp that w32 never defines is an undefined operand qbe rejects (or,
worse, a stale one).  One `and` with an all-ones mask is the cheapest way to
keep the shape and the names, and it is where a reader sees the width
difference.
-}
emitValueExtend : String -> Il.Arg -> S -> S
emitValueExtend t arg s =
    if valueTyOf s.c.layout == W then
        emit (Bin (Just t) W And arg (Il.Con -1)) s

    else
        emit (Unary (Just t) L Extsw arg) s


{-| `emitValueExtend` as ONE list element, for the list-shaped emitters
(`preFrameGuard`/`preFrameFast` build `List Inst` directly). -}
widenInst : RtLayout.ValLayout -> String -> String -> Inst
widenInst layout t src =
    if valueTyOf layout == W then
        Bin (Just t) W And (Il.Tmp src) (Il.Con -1)

    else
        Unary (Just t) L Extsw (Il.Tmp src)


{-| WIDEN a VALUE-width temp into the `l` register a raw word lives in — the
second of the two extensions, and NOT `emitValueExtend` (that one re-enters the
value word and stays `w` at 4 bytes; this one leaves it).

At 8 bytes the value word IS `l`, so this is the IDENTITY *and names the same
temp* — which is what keeps every w64 emit byte-identical to its pre-U1c
spelling: the call sites read as "compute the payload word, hand it on" and the
8-byte arm hands on the very temp it just made.  At 4 bytes it emits
`%t =l extsw %v`: the payload's own sign (an i29 fixnum or an i32 box is
SIGNED), and for an untagged heap address — always below 2^28 under D4 — the
sign bit is 0, so this is exact for addresses too.  `wordBodyOf` spells the
address case `extuw` explicitly (the polarity D3 states); this helper is the
ladder family's.
-}
emitWordExtend : String -> String -> S -> ( String, S )
emitWordExtend t src s =
    if valueTyOf s.c.layout == W then
        ( t, emit (Unary (Just t) L Extsw (Il.Tmp src)) s )

    else
        ( src, s )


{-| `emitWordExtend` WHEN THE CALLER WANTS THE WIDENED NAME AND NOT A NAME OF
ITS OWN: at 8 bytes the identity (the same name, no instruction, NO temp
consumed — so the w64 emit is unchanged); at 4 bytes a FRESH temp, because a
widen that re-defined its own source are illegal — QBE types a temp per name
and MEASURED `%t =l extsw %t` in a body that had already defined `%t` as `w`
(`invalid type for first operand`).
-}
widenToL : String -> S -> ( String, S )
widenToL src s =
    if valueTyOf s.c.layout == W then
        let
            ( t, s1 ) =
                freshTmp s
        in
        ( t, emit (Unary (Just t) L Extsw (Il.Tmp src)) s1 )

    else
        ( src, s )


{-| U3b — THE RESULT AREA'S WIDTH IN SLOTS, the ONE statement of it.  A
defun's frame reserves the result first: ONE slot, on BOTH arms.  (It was TWO
on the word arm while that arm's frozen `:ret` put a kind word in slot 1;
AREA 6 deleted `:ret` — see `closureRetClass` — so slot 1 has no owner on
either arm.)  Everything that numbers a slot reads this — the fresh-slot
counter, the param and capture binder slots, the prologue's param/capture
blits and the self-tail param blits — so the arms cannot drift one slot apart.
(They DID drift once: U3b changed the counter and left `slotTmp (i + 2)` in the
blits, and qbe caught it as `invalid type for second operand %s2 in blit0` —
an UNDEFINED slot, because the frame was one slot shorter than the body
believed.)
-}
resultSlotBase : RtLayout.ValLayout -> Int
resultSlotBase _ =
    1


{-| U3a — the CLOSURE ABI's return class, in ONE place: `lowerFunBody`'s ret
type, `directCall`'s `tcall` annotation, and `directCall`'s ordinary-call
result class all read it, so the three cannot disagree (a disagreement is a
C4 err() at assembly or, worse, a wrong-width blit).

IT IS `:val` ON THE VALUE ARM and `l` ON THE WORD ARM (FM-1, perf framemech).

The value arm's `:val` is the 40-byte aggregate: `ret %s0` means "the ADDRESS
of the block in slot 0" and an aggregate return goes through sret.

The word arm's was `:val` too — 8 bytes, AREA 6's flip — until FM-1: VR3a
MEASURED (Il.elm:78-87, probe agg8.ssa) that an 8-byte aggregate return is
REGISTER class, i.e. qbe already hands the word back in rax, so the aggregate
spelling bought nothing and cost the forced memory materialization of EVERY
call result (the caller's `%t =:val call` temp is the ADDRESS of a block qbe
just spilled; the copy into the destination slot is then a 3-op spill pair).
Spelled `l` the result temp IS the word: the copy is one `storel`, and the
callee must hand over the word in slot 0 rather than slot 0's address (see
`closeRetValue`).  The MACHINE ABI does not move (rax either way), which is what
makes the flip safe for the C/host side (hostshims, harnesses, crt0); what
must move together is every call site AND its callee, and a half-flip is
rejected loudly by qbe at assembly.
-}
closureRetClass : S -> AbiTy
closureRetClass s =
    valueRetClassOf s.c.layout


{-| FM-1 — THE ONE STATEMENT of the value-returning class per arm, for the
callers that hold a LAYOUT and no `S` (the synthesized `rt_callN`/`rt_call2r`
bridges, whose `ret` and inner call must name the same class the closure bodies
they forward to will be emitted with).
-}
valueRetClassOf : RtLayout.ValLayout -> AbiTy
valueRetClassOf layout =
    if wordArmLayout layout then
        -- THE WORD, AT THIS INSTANCE'S WIDTH (VAL-REMOVAL V1/U1b): `l` on the
        -- 8-byte word, `w` on the 4-byte one.  A width-blind `l` here would
        -- make every closure body return 8 bytes into a 4-byte word.
        valueClassOf layout

    else
        Agg "val"


{-| FM-1 — a DSL `tailcall`'s declared SHAPE as a QBE class on this arm.  The
shape `val` is the Value result (arm-dependent, like every other value class);
any other shape is spelled as its own aggregate, so a future shape cannot
silently ride the value arm's answer.
-}
tailShapeClass : S -> String -> AbiTy
tailShapeClass s shape =
    if shape == "val" then
        closureRetClass s

    else
        Agg shape


{-| FM-1 — THE RESULT CLASS OF A `rawAbi` DEFUN ON THE ARM BEING EMITTED.

`rawAbiRetClass` stays the ARM-INDEPENDENT statement of which keys return a
VALUE at all — it is the BODY-PATH decision (`rawAbiRetIsAgg`: a value-shaped
body lowers through `lowerTail` and hands slot 0 to sret), so it must not move
with the arm.  This is the class the SIGNATURE spells and the call sites
annotate.
-}
rawAbiRetSigClass : S -> String -> AbiTy
rawAbiRetSigClass s key =
    if rawAbiRetIsAgg key then
        closureRetClass s

    else if Set.member key s.c.floatRet then
        -- THIS UNIT: a `-> float` defun with word-class parameters is C's
        -- `double f(long)` — word-ABI parameters and a `d` result.  This is
        -- the ONE place the class is spelled: the SIGNATURE (`retTy`) and the
        -- CALL SITE (`rawWordArg`'s RawCall arm) both read this function, so
        -- the two cannot drift into two spellings of `d`.
        Base D

    else if key == "Rt.main" then
        -- Rt.main's result is the EXIT CODE — a C `int`, `w` at both widths,
        -- which is why `rawAbiRetClass` states it and this function keeps it.
        rawAbiRetClass key

    else
        -- EVERY other word-returning rawAbi defun returns a MACHINE word —
        -- `Rt.frameBlock` returns a malloc'd block ADDRESS, `Rt.copyWords` a
        -- byte count — so the spelling is `rawAbiRetClass`'s own (`Base L`),
        -- NOT the value word's.  VAL-REMOVAL V1/U1c D1: U1b's value-word route
        -- here made a 4-byte word out of a C address.
        rawAbiRetClass key


{-| FM-1 — the WORD a VALUE-classed call returned, as an operand.  On the word
arm the call's result temp IS the word.  On the value arm the temp is an
ADDRESSABLE 40-byte aggregate, so the word is LOADED out of it (the MEASURED
trap the seat comments record: an aggregate temp used directly in an integer
op takes its own ADDRESS).
-}
callResultWord : S -> String -> ( Il.Arg, S )
callResultWord s tmp =
    if wordArm s then
        ( Il.Tmp tmp, s )

    else
        let
            ( v, s1 ) =
                freshTmp s
        in
        ( Il.Tmp v, emit (Load (Just v) (valueTyOf s.c.layout) (valueLoadOf s.c.layout) (Il.Tmp tmp)) s1 )


{-| FM-1 — store a call's RESULT into slot `dest`.  The value arm copies the
40-byte aggregate the aggregate temp addresses; the word arm stores the ONE
word it is: one instruction, and a copy qbe's own optimizer can see and forward
(the blit it replaces was 2 machine ops with a hidden spill pair in front).
-}
storeCallResult : S -> String -> Int -> S -> S
storeCallResult s tmp dest =
    if wordArm s then
        emit (Store (valueStoreOf s.c.layout) (Il.Tmp tmp) (Il.Tmp (slotTmp dest)))

    else
        emit (Blit (Il.Tmp tmp) (Il.Tmp (slotTmp dest)) s.c.layout.valSizeBytes)


{-| FM-1 — CLOSE the open `@ret` block of a VALUE-returning defun.

The word arm's signature is `l`, so `ret` must hand over the WORD in slot 0; a
bare `ret %s0` would return slot 0's ADDRESS — it assembles and silently returns
a stack pointer, which is exactly the class of bug this helper exists to make
unrepresentable.  The value arm's aggregate return IS "the address of the block
in slot 0", which is slot 0's address as it stands.
-}
closeRetValue : S -> S
closeRetValue s =
    if wordArm s then
        let
            ( t, s1 ) =
                freshTmp s
        in
        emit (Load (Just t) (valueTyOf s.c.layout) (valueLoadOf s.c.layout) (Il.Tmp (slotTmp 0))) s1
            |> closeBlock (Ret (Just (Il.Tmp t)))

    else
        closeBlock (Ret (Just (Il.Tmp (slotTmp 0)))) s


{-| THE PER-DEFUN PRE-WALK CLASSIFIER (perf VR3b2) — which Mid.Ir constructs
the word arm can emit TODAY.

WHY A WHITELIST AND NOT PER-SITE GATES ALONE.  The value-materialising sites
are gated individually (and that is where the ports land, area by area), but a
gate at each of ~60 sites is only as complete as the enumeration behind it, and
a MISSED site is a mixed-representation emit — the one failure this arc exists
to prevent.  This classifier is the belt to that braces: under the word arm a
defun whose body contains ANY construct outside the ported set is refused
BEFORE its body walk starts, so a missed site cannot be reached.  The two must
agree, and the direction of the risk is chosen: a construct listed here is
claimed PORTED and is pinned in TestMain; a construct not listed stays loud
even if its emit site happens to work.

WHAT IS PORTED (perf VR3b2, area 1 — the frame slot stride):
  * the prologue/epilogue: the `alloc8 (valSizeBytes * nslots)` block, the slot
    address table, the param and capture blits, slot 0/1's materialisation;
  * a VALUE COPY (`Var`, `let x = y`, `NoTail` around either) — one `blit` of
    `valSizeBytes`.
NOTHING ELSE.  In particular a LITERAL is a tag WRITE (area 2) and is refused
here by name, so the arm's admitted language is exactly what has been ported.

IT RETURNS EVERY BLOCKER, NOT THE FIRST (perf word-arm-frontier review, item 1).
The walk used to short-circuit on its first refusal, which made the per-defun
answer FIRST-ONLY: a defun carrying a constructor-tag pattern AND a float
literal reported one of them, and a census built from that answer promises a
group that a port of the reported class cannot move.  MEASURED inside the
frontier census itself — its BEFORE table promised 15 movable groups for
`Con`+`MTagEq` and 14 moved, the 15th reappearing as float-blocked only once the
first class stopped refusing.  So the walk collects a LIST and every consumer
reads all of it; `wordArmUnported` below is the first-element view kept for the
classifier's own unit rows.
-}
wordArmUnportedList : Exp -> List String
wordArmUnportedList exp =
    case exp of
        Var _ ->
            []

        App _ ->
            -- AREA 6 (THE CALL ABI), ported: the arguments cross as WORDS on
            -- this arm (`argOperands`) and the callee stores them into its
            -- slots; the result is the same `:val` class at 8 bytes.  The
            -- per-site emit is `lowerApp`, which classifies the head (a known
            -- defun, a thunk, or a first-class value through Rt.apply) and
            -- refuses anything it cannot express by name.
            --
            -- THE ARGUMENTS ARE NOT WALKED, AND THAT IS A KNOWN GAP WITH A
            -- MEASURED COST (perf word-arm-floats).  A raw node reached ONLY as
            -- a call argument is invisible to this classifier, so its refusal
            -- comes from the emit site and — when the site has no `defunKey`
            -- in scope — does NOT NAME THE DEFUN: the float census's
            -- `<emit site, unnamed>` rows for `strunit` and `cmporder` were
            -- exactly that, and they were reachable only through the float
            -- literal that this unit ports (the port makes them emit, so they
            -- are no longer unnamed rows).
            --
            -- WALKING `app.args` HERE WAS TRIED IN THIS UNIT AND REVERTED, with
            -- the reason measured: it turns 5 corpus groups out of BOTH and
            -- into WORD-BLOCKED, because `StreamRef` reaches this walk and the
            -- classifier has NO ARM FOR IT — it falls through to the catch-all
            -- below, whose text ("a stream reference — it materialises a symbol
            -- Value") is a SEVENTH stale blanket refusal.  The site
            -- (`lowerVal`'s StreamRef arm) is `lowerLit (LSymbol v)` +
            -- `rtPrimSlots "value"`, i.e. the symbol cell R1 ported and
            -- `Rt.value`, whose WORD splice is live enough that perf
            -- word-arm-letdestr had to seed `Rt.symToStr` for it.  So the entry
            -- looks stale — but the 14 groups it blocks
            -- (`Runtime.readLineGo`/`Runtime.writeString`: execbig execchain
            -- execenv execglob execmal execnofile execpipe execsubchain ioecho
            -- iofile readfile taskattempt taskpure taskseq) have NEVER BEEN RUN
            -- on the word arm, and admitting a construct on emit-only evidence
            -- is the mistake the let-destructuring unit paid for.  Enabling
            -- this walk therefore OWES a StreamRef decision plus those 14 runs
            -- in the same commit, and that is its own unit.
            []

        NoTail inner ->
            wordArmUnportedList inner

        Let block ->
            -- ============ AREA 2/3: A `let` DESTRUCTURING PATTERN ============
            -- PORTED (perf word-arm-letdestr), and it is the FIFTH class in a
            -- row whose refusal was STALE rather than a representation gap —
            -- the same shape `Con`, `MTagEq` and the arithmetic family had.
            --
            -- THE CRUX THE CENSUS NAMED, ANSWERED: does the existing-binder
            -- path have a word-arm fork, or is it the pattern matcher's own
            -- `lowerBind`/`lowerPath`?  IT IS THE MATCHER'S PATH, and there is
            -- no fork to write.  `lowerLetDestruct` is the `Case` matcher's
            -- emission with a different control-flow epilogue:
            --   * the scrutinee is `lowerVal` (arm-forked at every site),
            --   * the TESTS are `lowerMatchTests` — the SAME `lowerMatch` a
            --     `Case` alt runs, i.e. `lowerTagMatch` -> `wordTagIs` for
            --     MCons/MEmpty/MVector and the forked tag-equality for MTagEq,
            --   * the BINDS are `lowerBinds` -> `lowerBind` -> `lowerPath` ->
            --     `readSteps` -> `fieldBase`/`chaseField`/`chaseCdr`/`lowerHdTl`
            --     — the one chase family `fieldBase`'s doc calls "the ONE
            --     statement of the difference between the arms",
            --   * the non-exhaustive arm is `Rt.die` through the raw-word ABI.
            -- So every layout decision this construct needs was already made
            -- for `Case`, which is why porting it is an admission here rather
            -- than an emitter change.  (MEASURED, not inferred: the 26 corpus
            -- groups in tools/qbe/WORD-ARM-FRONTIER.md compile on both arms and
            -- tools/qbe/word-arm-diff/letdestr.elm runs byte-identically on
            -- both.)
            --
            -- WHAT IT STILL REFUSES: everything the three walks refuse.  The
            -- scrutinee, each match's literal and each binder's PATH are
            -- classified by the same helpers the `Case` arm uses, so an
            -- un-ported construct anywhere inside a destructuring still refuses
            -- by name — "the pattern is ported" can never be read as "anything
            -- it binds is".
            let
                fromBinder b =
                    case b of
                        LetBind bind ->
                            wordArmUnportedList bind.value

                        LetDestruct d ->
                            wordArmUnportedList d.value
                                ++ wordArmUnportedMatches d.matches
                                ++ wordArmUnportedBinds d.binds
            in
            List.concatMap fromBinder block.binders ++ wordArmUnportedList block.body

        Lit (LNumber _) ->
            -- AREA 2, THE FIXNUM IMMEDIATE.  `lowerLitWord` owns the i61 range
            -- decision — a literal past the printer's exact zone is rebuilt from
            -- limbs rather than refused (perf word-arm-area4) — so there is one
            -- place that decides, not two.
            []

        Lit (LNumberBig _) ->
            -- Same seat as `LNumber`: an immediate number needs no heap object
            -- here, and `lowerLitWord` owns the (area-4) decision about one it
            -- cannot inline.  Under the VALUE arm `lowerLitVal` emits it.
            []

        Lit (LBoolean _) ->
            []

        Lit (LString _) ->
            -- AREA 3, THE STRING CELL (perf VR3b3 area A/D).  A word-arm string
            -- is one heap block with a RAW body: the byte pointer in body unit
            -- 0 and the length in body unit `lenFieldWord`.  TWO writers own
            -- the shape — `storeWordStringCell` for a runtime `mkstr` (the cell
            -- `Rt.allocRaw` already allocated and the caller filled) and
            -- `storeWordStringLiteral` for a literal (a two-unit cell pointing
            -- at static bytes) — so this classifier only says the construct is
            -- ported.
            []

        RecordLit fields ->
            -- ============ THE SURFACE LANE: A RECORD LITERAL ============
            -- PORTED (perf word-arm-records R2).  A word-arm record is ONE
            -- code-14 block, `[data_0 .. data_{n-1} | namesBase]`, and the
            -- emission is `lowerRecordLitPos`'s own word fork — so this arm
            -- classifies the CONSTRUCT the emitter will see: every field VALUE.
            -- The two desugar routes behind it (duplicate labels, and
            -- `QBE_NOREC=1`) build a cons/`@p` chain whose symbol cars are the
            -- symbol cells R1 ported, so classifying the values covers all
            -- three routes; a field whose value is un-ported still refuses.
            wordArmUnportedRecordFields fields

        RecordGet rec _ ->
            -- ============ THE SURFACE LANE: A RECORD FIELD READ ============
            -- PORTED (perf word-arm-records R3).  `lowerRecordGet` binds the
            -- record, then tag-tests it (`boxTagIs` with the VALTAG constants):
            -- tag 14 -> the POSITIONAL `data[rank]` read (one `RawVecLoad` off
            -- `RawVecBody`, both of which absorb the arm — NAMES LAST is what
            -- makes that read need no fork) or the `Rt.recGet` NAME WALK, whose
            -- word splice reads the names base from the record's LAST body word
            -- and bounds by `veclen - 1`; tag 4 -> the assoc/snd chain (the
            -- QBE_NOREC/host route, already ported).  The field NAME is not an
            -- expression — it becomes a `symbol` literal (R1) — so the record
            -- is the only subexpression to classify.
            wordArmUnportedList rec

        RecordUpdate update ->
            -- ============ THE SURFACE LANE: A RECORD UPDATE ============
            -- PORTED FOR A CLOSED ROW (perf word-arm-records R4).  The closed
            -- form (`lowerRecordUpdateClosed`) is the one-block BUILD again —
            -- `Rt.allocRecord(n)` so the names word is inside the block, the
            -- data stores through the plain seat, ONE raw names store at index
            -- `n`, the tagged body through the cell writer — and its tag test
            -- and its field COPY go through `recordTagBranch`/`fieldBase` +
            -- `elemAddr` rather than the val arm's `slot + 8` payload
            -- indirection and `* valSizeBytes` stride (both wrong differently
            -- on a one-word slot).
            --
            -- WHAT THIS ARM DOES NOT REACH: the WALK form (a non-closed base,
            -- `recordUpdateWalkExp` -> `applyUpdates` -> `Rt.recInsert`) still
            -- refuses BY NAME at the Rt gate, because the runtime's update
            -- twins are not written yet.  So this arm classifies the construct
            -- the emitter will see and the refusal for the other route names
            -- the defun, not the construct.
            wordArmUnportedList update.base ++ wordArmUnportedRecordFields update.updates

        Lit (LSymbol _) ->
            -- AREA 3, THE SYMBOL CELL (perf word-arm-records R1).  A word-arm
            -- symbol is one code-2 heap block whose body is ONE raw word (the
            -- NUL-terminated name pointer) — the shape `Rt.intern` already
            -- builds.  `storeWordCell` owns the shape, so this classifier only
            -- says the construct is ported.
            []

        Lit (LFloat _) ->
            -- ============ AREA 5: A FLOAT LITERAL ============
            -- PORTED (perf word-arm-floats), and it is the SIXTH class in a row
            -- whose refusal described a path that already worked.  The refusal
            -- said "the word arm heap-boxes a float as a `[hdr | f64]` cell,
            -- WHICH DOES NOT EXIST YET" — and the cell does exist:
            -- `storeWordFloatCell` (below) has built it since perf
            -- word-arm-area3rt, for the runtime's `mkflt` lane, allocating
            -- through `Rt.allocFloat`.  The literal is the same cell with a
            -- different PRODUCER of the double (a `flt:` static data item
            -- instead of an expression), so this arm is an ADMISSION and the
            -- emitter work is `lowerLitWord`'s LFloat arm routing through that
            -- writer.
            --
            -- THE FRESH DEFECT THE ADMISSION EXPOSED IS NOT HERE, it is in
            -- `RawLoadFlt` (`fload`): the site every float READER goes through
            -- (`Rt.+`, `Rt.<`, `Rt.asF`, `Rt.fRender`) and which carried a
            -- standing "when area 5 lands, fork this in the same unit"
            -- instruction.  It is forked in this unit; see that site.
            []

        ShortAnd block ->
            wordArmUnportedList block.left ++ wordArmUnportedList block.right

        ShortOr block ->
            wordArmUnportedList block.left ++ wordArmUnportedList block.right

        NotEqual block ->
            -- AREA 2, THE `/=` OPERATOR (perf word-arm-arith).  It is PORTED by
            -- the same classification that ported `=`: `lowerNotEqual`
            -- delegates to `lowerNumEq` and then negates the tagged Boolean
            -- through `jmpfFalse` (both arm-clean), and under the word arm
            -- `lowerNumEq` takes the `rtPrimSlots "="` route into `Rt.=`, whose
            -- word splices ARE the ported arm.  The WORKLIST said this was NOT
            -- ported and gave the right reason at the time — "porting it means
            -- porting that inline, i.e. area 2/4" — and this is that port.
            wordArmUnportedList block.left ++ wordArmUnportedList block.right

        If block ->
            -- AREA 2, THE BOOLEAN TAG TEST (perf VR3b2).  The condition is a
            -- Value test whose lowering is `readTag` + a compare; the two
            -- BRANCHES are ordinary sub-expressions and are classified here,
            -- so an If only emits when everything inside it does.
            wordArmUnportedList block.cond
                ++ wordArmUnportedList block.thenBranch
                ++ wordArmUnportedList block.elseBranch

        Loop block ->
            -- AREA 2, THE LOOP.  Its condition is the SAME falsy test `lowerIf`
            -- uses (`falsyJump` — one statement of the arm's tag question), its
            -- body is an ordinary sub-expression and the back edge re-enters
            -- the condition block.  No phi, so nothing about the arm changes
            -- the shape.  `break`/`continue` are LEAVES that only close a block
            -- and jump to a label the frame already owns — no value crosses, so
            -- the arm cannot see them.
            wordArmUnportedList block.cond ++ wordArmUnportedList block.body

        Break ->
            []

        Continue ->
            []

        Unsafe node ->
            -- AREA 3 (PAYLOAD ACCESS), the RAW-NODE half (perf VR3b3 areas
            -- B/C).  A raw node is a WORD producer, and the word arm now emits
            -- the ones whose shape it has ported: the payload reads
            -- (`RawPayload`/`RawPayload32`), the tag read (`RawTagOf`), the tag
            -- test (`RawTagIs`) and the two allocator seats
            -- (`RawAllocVector`/`RawAllocRaw`).  Everything else stays LOUD —
            -- in particular every CALL node (area 6/7: the argument staging is
            -- the ABI) and every arithmetic node (area 4).
            case node of
                RawPayload _ ->
                    []

                RawPayload32 _ ->
                    []

                RawTagIs _ ->
                    []

                RawAllocVector _ ->
                    []

                RawAllocRaw _ ->
                    []

                RawStrByte _ ->
                    []

                RawMkValue _ ->
                    -- The `mk*` WRITE path (area A).  The classifier admits the
                    -- NODE; whether the CODE is writable is `wordCellRefusal`'s
                    -- single statement, checked on the Result path
                    -- (`storeValueWords`) so a heap code whose layout is not
                    -- settled refuses at COMPILE time, and its nested word
                    -- expressions still go through `rawWordArg`, which refuses
                    -- anything un-ported.  So the belt still holds: this arm
                    -- cannot let half-word code through.
                    []

                RawMkNumAssert _ ->
                    -- THE ASSERT (perf payload u1) writes the fixnum inline on
                    -- the word arm (`storeWordCell`'s ONE fixnum arm, which
                    -- this walker already excuses) and `mknum`'s cell on the
                    -- val arm, so its word is the whole of it.
                    []

                -- THE RAW-WORD FAMILY: ARM-INDEPENDENT BY CONSTRUCTION.
                -- A raw word is 8 bytes in BOTH arms and these nodes carry no
                -- `val` at all, so their emit sites never consult the layout
                -- (MEASURED by reading each: `wordAddr` is `ptr + 8*index`
                -- hardcoded, the byte/mem/C-call widths come from the FFI
                -- declaration, and the static-data nodes are addresses).  They
                -- are the runtime's own plumbing - VR3c's twinned strides live
                -- in the runtime TEXT, not in these nodes - so refusing them
                -- would report a lane boundary instead of a construct.
                RawWordLoad _ ->
                    []

                RawWordStore _ ->
                    []

                RawByteLoad _ ->
                    []

                RawByteStore _ ->
                    []

                RawMemLoad _ ->
                    []

                RawMemStore _ ->
                    []

                RawCallRaw _ ->
                    []

                RawCallExtern _ ->
                    []

                RawCStr _ ->
                    []

                RawSym _ ->
                    []

                RawDataAddr _ ->
                    []

                WithRoots _ ->
                    []

                RawBin _ ->
                    []

                RawCmp _ ->
                    []

                RawUn _ ->
                    []

                -- ================= AREA 6: THE CALL ABI =================
                -- Every node below was refused here until this unit, and each
                -- is admitted only because its EMIT SITE now handles the word
                -- arm.  The mapping, one line each, so a later reader can
                -- check the claim against the site:
                --
                --   RawCall       `lowerRawCall` — args through `argOperands`
                --                 (address on the val arm, WORD here), result
                --                 `closureRetClass` + a valSizeBytes blit.
                --   RawCallAgg    `lowerRawCallAgg` — unchanged: an aggregate
                --                 result is a materialized block either way and
                --                 `:val` is 8 bytes, so the blit width is the
                --                 layout's.  Only shape "val" is legal (U3b).
                --   RawAllocN     `Alloc t (8 * words)` — a raw STACK block,
                --                 arm-independent by construction.
                --   RawTailCall   `lowerRawTailCall` — the DSL's `tcall`; its
                --                 argument rule is `rawWordArg`, and its C4
                --                 class check reads `closureRetClass`, so a
                --                 word-arm tcall is checked exactly like the
                --                 val arm's.
                --   RawVecLoad    the val arm's `blit e, dest, valSizeBytes`
                --                 IS the word-arm read: `elemAddr` already
                --                 strides by the layout, so at 8 bytes it
                --                 copies the one word.
                --   RawVecStore   unchanged: the runtime's ONE barrier seat
                --                 twins the stride (VR3c twinned BOTH seams),
                --                 and the third word is the address of the
                --                 value's slot on both arms.
                RawCall _ ->
                    []

                RawCallAgg _ ->
                    []

                RawAllocN _ ->
                    []

                RawTailCall _ ->
                    []

                RawVecLoad _ ->
                    []

                RawVecStore _ ->
                    []

                -- AREA 3 (PAYLOAD ACCESS), the ELEMENT-BASE half (perf
                -- word-arm-area3rt).  `vecbody` is the base every `vecload`/
                -- `vecstore`/`vecaddr` wants, and it is admitted because its
                -- two arms are the same arithmetic the val arm already emitted
                -- (see `RawVecBody`'s emit site).  `RawVecAddr` was refused by
                -- the `_` fallback below, not by its own emit site, so it is
                -- named here too — its arm is unchanged (it is `elemAddr`).
                RawVecBody _ ->
                    []

                RawVecLen _ ->
                    []

                RawVecAddr _ ->
                    []

                -- ================= AREA 5: FLOATS (this unit) =================
                -- The four FLOAT-WORD nodes, admitted on the SAME ground AREA
                -- 6's nodes are: the emit site handles the arm.  The mapping,
                -- one line each:
                --
                --   RawFltBin    `rawWordArg`'s arm — two `d` operands, one
                --                `d` result (`add d`/`sub d`/`mul d`/`div d`).
                --   RawFltCmp    the same arm — two `d` operands, one `w` 0/1.
                --   RawIToF      the same arm — `l` in, `d` out (`swtof`).
                --   RawLoadFlt   the same arm, and it IS the AREA 5 site: a
                --                `d` load off a raw address.
                --
                -- Consequence, stated because it is the risk this admission
                -- takes: a float node in a WORD position now reaches the emit
                -- site and fails at QBE's own type check instead of here.  It
                -- is loud either way, and the alternative — a defun-keyed fork
                -- of this walker — is a second classifier to keep in step with
                -- `lowerTailWord`.
                RawFltBin _ ->
                    []

                RawFltCmp _ ->
                    []

                RawIToF _ ->
                    []

                RawLoadFlt _ ->
                    []

                _ ->
                    [ wordArea (wordAreaName exp) (wordAreaWhat exp) ]

        PrimApp app ->
            -- ============ THE SURFACE LANE: PRIM APPLICATIONS ============
            -- A `PrimApp` is not ONE construct on this arm, so it is not
            -- classified as one (perf word-arm-surface).  The AGGREGATE prims
            -- — `cons`, `@p`, `emptylist`, `assoc`, `snd` and every other prim
            -- with a Mid implementation — lower through `lowerArgsToSlots` ->
            -- `rtPrimSlots`, whose emission is ARM-INDEPENDENT by construction:
            -- the staged args are ROOTED frame slots, the callee is a
            -- `:val`-returning Rt defun reached by the lean ABI (pointer args
            -- in, one `valSizeBytes` blit out), and the only width it reads is
            -- the layout's.  That is the same ground `App` is admitted on
            -- (AREA 6) — the construct is ported because its EMIT SITE handles
            -- the arm, not because it looked harmless.
            --
            -- The ARITHMETIC prims do NOT take that route on the VAL arm:
            -- `lowerArith`/`lowerCompare`/`lowerNumEq` read the tag WORD and
            -- the payload at `+8`, i.e. the 40-byte representation, in their
            -- inline arms.  UNDER THE WORD ARM THOSE ARMS ARE SKIPPED
            -- (perf word-arm-arith): each of the three forks on `wordArm` and
            -- takes this same `rtPrimSlots` route, whose runtime defuns reach
            -- their operands through the layout-derived accessors.  So they
            -- are NOT refused here any more; only the float-only `f/` is (see
            -- `wordArmPrimUnported`), plus any prim with no Mid impl.
            wordArmPrimUnported app.prim ++ wordArmUnportedArgs app.args

        GRef _ ->
            -- ============ CLOSURES (perf word-arm-closures) ============
            -- A `GRef` in a VALUE position is `lowerGRefValue`, and its whole
            -- emission is one call to `Rt.globalClosure(desc)` whose argument
            -- is the descriptor's ADDRESS as a raw `l` word and whose result
            -- is the module's `:val` class.  Both are arm-independent, and the
            -- runtime half is now genuinely EXECUTED: the seat's word twin
            -- builds a 2-word header plus a 4-word body at `mkval(6, body)`,
            -- caches the BODY at `desc + 16`, and rebuilds the Value on the
            -- cache hit.  That cell is C-heap — outside [heapStart, cursor) —
            -- so the collector's range tests treat it as "not mine" and it is
            -- never moved; the tagging is the same `...001` every heap object
            -- carries.  The FORCED shape is a plain direct call, i.e. AREA 6's
            -- own path.
            []

        Lam lambda ->
            -- An INNER lambda is `lowerClosure`: contiguous capture staging in
            -- ROOTED frame slots (the slot stride is the instance's), the
            -- closure's own QBE function through `lowerFunBody ... RtGeneric`
            -- (whose prologue blits params and captures at `valSizeBytes`
            -- strides), and one `Rt.closure(desc, capBase, K)` call.  What the
            -- three boxed arguments carry is a RAW POINTER (`desc`, `capBase`)
            -- or a count, and a raw pointer crossing as a number IS the
            -- established `mknum(ptr)` wrap — the runtime reads it back with
            -- `payload(·, 0)`, which is `sar 3` on this arm, the exact inverse
            -- of `storeWordCell`'s `shl 3`.
            --
            -- The recursion is over the BODY, for the reason every other
            -- compound construct recurses: the closure's body is lowered into
            -- the same module, so a construct this arm cannot express must be
            -- named HERE rather than discovered at its emit.
            wordArmUnportedList lambda.body

        Con con ->
            -- ============ THE SURFACE LANE: A CONSTRUCTOR APPLICATION ============
            -- PORTED (perf word-arm-frontier).  This was a blanket refusal whose
            -- STATED REASON had gone stale, and the measurement is what found it:
            -- the entry said "under the word arm a heap object is one tagged
            -- pointer, not a tag word plus payload words", which is true and is
            -- not a reason — every part of `lowerCon` had already been ported by
            -- an earlier unit, on routes that are named at the site:
            --   * the TAG is `lowerLit (LSymbol tag)`, i.e. the code-2 symbol
            --     cell `storeWordSymbolLiteral` writes (R1) — the same shape
            --     `Rt.intern` builds, allocated through `Rt.allocSym`;
            --   * the ARGUMENTS are `lowerArgsToSlots` (ROOTED frame slots) staged
            --     contiguous by `stageSlots`, and the two boxed arguments are
            --     `storeValueCell tagNumber`, whose word-arm arm is `shl 3` —
            --     i.e. exactly the `mknum(ptr)` wrap the closure ABI already
            --     uses for `desc`/`capBase`, and `Rt.con`'s word twin reads them
            --     back with `payload(·, 0)` = `sar 3`;
            --   * the ALLOCATION is `Rt.con`'s, whose word splice was written in
            --     perf word-arm-area3rt (ONE code-10 block of `cnt + 1` body
            --     words, `vecstore(body, 0, tag)` then `Rt.conFill` from the
            --     staged block).
            -- So the classifier does what it does for every other compound
            -- construct: it recurses into the ARGUMENTS, so a constructor
            -- carrying an un-ported value still refuses here rather than at its
            -- emit.
            --
            -- MEASURED, not inferred (perf word-arm-frontier): `Circle 7` /
            -- `Square 3 4` / a nested `Wrap (Square 3 4)` / a `String` payload /
            -- a `Tree` built by 6000 inserts all compile, assemble, link and run
            -- BYTE-IDENTICALLY on both arms, and
            -- `tools/qbe/word-arm-gcchurn/con.elm` holds 6000 of them reachable
            -- across 18 scavenges at QBE_HEAP_MB=1 (6000/6000/0 on both arms).
            wordArmUnportedArgs con.args

        ListLit es ->
            -- ============ THE SURFACE LANE: A LIST LITERAL ============
            -- `lowerListLit` is `lowerVal (buildList es)` — a list literal has
            -- NO emission of its own, it desugars to a right-nested
            -- `cons`/`emptylist` chain and those route through `rtPrimSlots`
            -- into the runtime's own `Rt.cons`/`Rt.emptylist` (which ARE
            -- twinned for this arm, perf word-arm-area3rt).  So the honest
            -- classification is the one over the form the emitter will
            -- actually see: classify the DESUGAR, not the sugar.  Classifying
            -- `ListLit` as an opaque heap-object construction would refuse a
            -- construct whose whole emission is a call this arm already
            -- makes.
            wordArmUnportedList (buildList es)

        Tup es ->
            -- ============ THE SURFACE LANE: A TUPLE ============
            -- Same shape as `ListLit`: `lowerTup` is `lowerVal (buildTuple es)`
            -- — a tuple has no emission of its own either.  `buildTuple` is a
            -- right-nested `cons` chain terminated by the fixnum 0 (NOT by
            -- `emptylist`: Mid's tuple encoding is a cons spine whose tail is
            -- the number 0, which is what `Tup []` and the last element both
            -- are), so every part of it is already arm-clean.  Classify the
            -- desugar, for the reason stated at `ListLit`.
            wordArmUnportedList (buildTuple es)

        Case branch ->
            -- ============ THE SURFACE LANE: A CASE ============
            -- Every alternative is a tag test plus payload chases, and BOTH
            -- halves are ported: `lowerTagMatch` goes through `wordTagIs`
            -- (a word-tag compare for an IMMEDIATE valtag such as nil, a
            -- GC-header KIND read for a heap one such as cons/vector — never a
            -- bare tag compare, which would match every heap object), and the
            -- chase family goes through `fieldBase` (payload word 0 IS the
            -- element on this arm, so the base is its address).
            --
            -- What is NOT ported refuses here rather than at the emit:
            --   * a CONSTRUCTOR-TAG match (`MTagEq`) materialises the tag as a
            --     `symbol` literal, which is AREA 5's heap cell;
            --   * a RECORD field bind (`VField`) is the refused record family —
            --     its layout (the second parallel names array) is a design
            --     question, not a stride.
            wordArmUnportedList branch.scrutinee ++ wordArmUnportedAlts branch.alts

        _ ->
            [ wordArea (wordAreaName exp) (wordAreaWhat exp) ]


{-| The FIRST blocker in walk order, or `Nothing`.  The classifier's unit rows
read this view; every PLANNING consumer reads `wordArmUnportedList`, because a
first-only answer is what made the census over-promise (see the docstring above).
-}
wordArmUnported : Exp -> Maybe String
wordArmUnported exp =
    List.head (wordArmUnportedList exp)


{-| Every alternative of a `Case`: its matches, its pattern binds and its body.
-}
wordArmUnportedAlts : List Alt -> List String
wordArmUnportedAlts alts =
    List.concatMap
        (\alt ->
            wordArmUnportedMatches alt.matches
                ++ wordArmUnportedBinds alt.binds
                ++ wordArmUnportedList alt.body
        )
        alts


wordArmUnportedMatches : List Match -> List String
wordArmUnportedMatches matches =
    List.concatMap
        (\m ->
            case m of
                MTagEq _ _ ->
                    -- ============ THE SURFACE LANE: A TAG TEST ============
                    -- PORTED (perf word-arm-frontier).  The stated reason was
                    -- "the tag is materialised as a `symbol` literal, and under
                    -- the word arm a symbol is a heap object behind one tagged
                    -- pointer (AREA 5)" — the FIRST half of which is true and was
                    -- already ported by R1 (`LSymbol` is admitted by this very
                    -- classifier, `storeWordSymbolLiteral` writes the code-2
                    -- cell), and the second half of which is a description, not a
                    -- blocker.  What actually remained was the TAG-EQUALITY half,
                    -- and `lowerMatch` now forks it: on this arm the test is the
                    -- runtime's `=` (`lowerEqMatch`), not the pointer inline.
                    []

                MLitEq _ lit ->
                    wordArmUnportedList (Lit lit)

                _ ->
                    []
        )
        matches


wordArmUnportedBinds : List ( Binder, ValuePath ) -> List String
wordArmUnportedBinds binds =
    List.concatMap
        (\( _, path ) ->
            case path of
                VField _ _ ->
                    -- ============ A RECORD FIELD PATTERN ============
                    -- PORTED (perf word-arm-records R3).  It has no emission of
                    -- its own: `lowerPath`'s `VField` arm binds the record into
                    -- a ROOTED slot and then calls `recordAccessBody` — the
                    -- SAME tag test + positional/walk read a `.field` read uses
                    -- (`RecordGet`, below).  So this bind needs exactly what the
                    -- read needed and nothing more, and its STEPS are pointer
                    -- chases (`readSteps`), which are `VPath`'s own machinery.
                    []

                VPath _ ->
                    []
        )
        binds


{-| Every field VALUE of a record literal, left to right — the same recursion
the other compound constructs use.  The field NAMES are not expressions: they
become the static names array (`RawDataAddr`), whose word arm R1 forked.
-}
wordArmUnportedRecordFields : List ( String, Exp ) -> List String
wordArmUnportedRecordFields fields =
    List.concatMap (\( _, v ) -> wordArmUnportedList v) fields


{-| Every argument of a prim application, left to right — the same recursion
the other compound constructs use, so a nested refusal is named rather than
swallowed.
-}
wordArmUnportedArgs : List Exp -> List String
wordArmUnportedArgs args =
    List.concatMap wordArmUnportedList args


{-| THE PRIMS WHOSE EMIT SITE IS NOT ARM-CLEAN, refused by name.

THE ARITHMETIC CLASS LEFT THIS LIST (perf word-arm-arith), and it left as ONE
classification rather than a site sweep: `lowerPrimApp`'s inline fast paths are
a VAL-ARM SHAPE (they read the tag word at `slot + 0` and the payload at
`slot + 8`), and under the word arm the whole family takes the ordinary
`rtPrimSlots` route instead — the same route the AGGREGATE prims are admitted
on, where the runtime's own `Rt.+`/`Rt.-`/`Rt.*`/`Rt./`/`Rt.<`/`Rt.=` reach
their operands through the layout-derived accessors (`payload`, `payload32`,
`mknum`, `tagis`).  So `+ - * < <= > >= =` are no longer listed here and are no
longer refused.

NOTHING REMAINS: `f/` LEFT THIS LIST (perf word-arm-floats), and it left the
same way the arithmetic family did — the refusal described a path that no longer
existed.  Its text said "its inline arm emits the heap-boxed float cell, which
does not exist under the word arm (and `Rt.f/` is float-only, so routing it to
the runtime would build the same cell)" — and BOTH halves are now false: the
cell exists (`storeWordFloatCell`), and `Rt.f/` is exactly `mkflt(fload(asF a)
f/ fload(asF b))`, i.e. the two writers this unit ported.  So `f/` needs no
emitter change at all: `lowerPrimApp`'s inline branch is already denied on this
arm by `isFloatExp` (which is `s.c.rep && not (wordArm s) && ..`, the ONE place
the arm is read for the raw-float pass), so the prim falls through to the
ordinary `rtPrimSlots` route into `Rt.f/`.  MEASURED: `floatdiv` (7.0 / 2.0) and
`floatpartial` (`((/) 7.0) 2.0`, whose refusal named the generated `/.curried`
defun) both emit, link and print `3.5` on both arms, byte-identically.

THE LIST BELOW IS THEREFORE EMPTY, and that is stated rather than left to be
inferred: it protects NOTHING today.  It stays because it is the seat the NEXT
inline, representation-shaped prim must be listed in on the day it is written —
a memberless belt is a reminder, not a guarantee.

A prim NOT listed here and carrying a Mid implementation takes the plain
`rtPrimSlots` route, which is arm-clean (see the `PrimApp` case above).  A prim
with NO Mid implementation has no arm-clean route at all on this tree
(`rtPrimSlotsZig` emits `rt_prim_*` symbols the runtime no longer defines), so
it refuses here rather than at the linker.
-}
wordArmPrimUnported : String -> List String
wordArmPrimUnported prim =
    if List.member prim wordArmInlinePrims then
        [ wordArea "AREA 5 (FLOATS)" ("the primitive `" ++ prim ++ "` — its inline arm emits the heap-boxed float cell, which does not exist under the word arm (and `Rt.f/` is float-only, so routing it to the runtime would build the same cell)") ]

    else if MidRt.primImpl prim == Nothing then
        [ wordArea "AREA 4 (ARITHMETIC)" ("the primitive `" ++ prim ++ "` — it has no Mid implementation, so it has no arm-clean route (the Zig fallback would emit rt_prim_* symbols the runtime no longer defines)") ]

    else
        []


{-| The prims `lowerPrimApp` gives an inline, representation-shaped arm to AND
that the word arm must therefore not reach.

EMPTY, AND DELIBERATELY SO.  `+ - * < <= > >= =` left it at perf
word-arm-arith, in the same commit that made `lowerPrimApp` skip their inline
arms under the word arm, because the list and the fork are two halves of one
decision and a list entry without the fork is a refusal of a construct the arm
now gets RIGHT.  `f/` — the last member — left it at perf word-arm-floats, when
the float cell it was refused for landed.  So an entry here is only ever added
together with the arm fork that makes the inline arm unreachable.
-}
wordArmInlinePrims : List String
wordArmInlinePrims =
    []


{-| THE TAG OF THE VALUE WHOSE ADDRESS IS `base`, into the `w` temp `t`
(perf VR3b2, area 2).

val arm: the tag is a whole WORD at offset 0 of the Value.
word arm: the tag is the value word's LOW BITS (`tagMask`), so the word is
loaded and masked.  `%t =w and %l, 7` is legal QBE (an `l` value in a `w` context is
its low 32 bits) and the vendored qbe lowers it to `andl $7, %eax` — MEASURED.

This is the ONE place a tag is read, so "a tag test is `and`+compare" is a fact
about the emitter rather than a convention each site re-implements.
-}
readTag : String -> Il.Arg -> S -> S
readTag t base s =
    if wordArm s then
        let
            ( v, s1 ) =
                freshTmp s
        in
        s1
            |> emit (Load (Just v) (valueTyOf s.c.layout) (valueLoadOf s.c.layout) base)
            |> emit (Bin (Just t) W And (Il.Tmp v) (Il.Con s.c.layout.tagMask))

    else
        emit (Load (Just t) W LoadW base) s


wordArea : String -> String -> String
wordArea area what =
    area ++ " — " ++ what


{-| Drop repeated lines, keeping the first occurrence's position.  A key can be
reached twice (the same defun under two keys), and a refusal that names the same
construct twice reads as two blockers.  O(n^2) on a list of tens — the walk that
produced it is far more expensive.
-}
dedupStrings : List String -> List String
dedupStrings xs =
    List.reverse
        (List.foldl
            (\x acc ->
                if List.member x acc then
                    acc

                else
                    x :: acc
            )
            []
            xs
        )


-- ============ WHAT A 4-BYTE WORD CANNOT LOWER YET (VAL-REMOVAL V1/U1c-1) ============
{-| THE WIDTH'S OWN ADMISSION LIST — the width dimension of the arm's classifier.

`wordArmUnportedList` above answers "is this construct ported on the WORD ARM?".
This one answers the question the 4-byte word raises on top of it: "is it ported
on the 4-BYTE word?".

U1c-1 admitted `Unsafe` only: the WIDTH MODEL, reachable from a probe.  U1c-2a
ADMITS THE NON-COLLECTOR HEAP PATH — every construct whose objects the runtime's
allocation seats build, read and fill with the value unit — because the runtime
now has the value-unit pair (`vload`/`vstore`) and the width text (VALBYTES /
HDRBYTES) those seats need: `App`, `PrimApp`, `Con`, `Tup`, `ListLit`,
`RecordLit`/`Get`/`Update`, `LString`, `LSymbol`, `Lam`, `GRef`, `LetDestruct`,
`Case`, `Loop`, `Break`/`Continue`.

WHAT STILL REFUSES, and it is exactly three classes:

  * `Lit (LFloat _)` — an 8-byte payload does not fit a 4-byte body unit; the
    2+2 float cell is U1c-3 (plan D8).
  * a numeric literal outside i32 — the 4-byte word's boxed integer IS an i32
    (plan D7), so the box has no body for it.  [2^28, 2^31) is ADMITTED: it
    lowers through the box, not through the i29 fixnum.
  * `StreamRef` / `LSymbol`'s cell shape — a symbol cell and the stream registry
    are U1c-3 (plan O5); the runtime's stream seats keep the 8-byte word.

THE POLARITY IS THE SAME AS `wordArmUnportedList`'S: a construct listed here as
un-ported refuses even if its emit site happens to work, so a missed spelling
site cannot be reached.  Every refusal names the construct and points at U1c.
-}
word32UnportedList : Exp -> List String
word32UnportedList exp =
    case exp of
        Var _ ->
            []

        NoTail inner ->
            word32UnportedList inner

        Lit (LNumber n) ->
            -- (U1c-2a D7) THE BOUND IS i32, NOT i29: [2^28, 2^31) is a legal
            -- boxed integer now (Rt.boxInt boxes an i32), so only a literal
            -- with no 32-bit body at all refuses.
            if n < -2147483648 || n >= 2147483648 then
                [ "the literal " ++ String.fromInt n ++ " (outside i32: a 4-byte word's boxed integer is an i32)" ]

            else
                []

        Lit (LNumberBig digits) ->
            -- an LNumberBig is a literal outside 2^53 (Mid.Ir), so it is
            -- outside i32 as well — no width of the box can hold it.
            [ "the literal " ++ digits ++ " (outside i32: a 4-byte word's boxed integer is an i32, and this literal is outside 2^53)" ]

        Lit (LBoolean _) ->
            []

        Let block ->
            List.concatMap
                (\b ->
                    case b of
                        LetBind bind ->
                            word32UnportedList bind.value

                        LetDestruct _ ->
                            -- ADMITTED at 4 bytes (U1c-2a): the tag/field
                            -- reads go through the ONE materialization seat
                            -- (wordBodyOf's untag-then-extuw), which is what
                            -- the 32-bit heap address needed.
                            []
                )
                block.binders
                ++ word32UnportedList block.body

        If block ->
            word32UnportedList block.cond ++ word32UnportedList block.thenBranch ++ word32UnportedList block.elseBranch

        ShortAnd block ->
            word32UnportedList block.left ++ word32UnportedList block.right

        ShortOr block ->
            word32UnportedList block.left ++ word32UnportedList block.right

        NotEqual block ->
            word32UnportedList block.left ++ word32UnportedList block.right

        App _ ->
            -- ADMITTED (U1c-2a): the closure ABI, the descriptor read and the
            -- rt_callN bridge all follow the instance's width.
            []

        PrimApp _ ->
            -- ADMITTED (U1c-2a): the prim seats' boxes and payload reads are
            -- the value unit's (`Rt.boxInt` boxes an i32, the ladder reads it
            -- signed).
            []

        Case _ ->
            []

        Con _ ->
            []

        Tup _ ->
            []

        RecordLit _ ->
            []

        RecordGet _ _ ->
            []

        RecordUpdate _ ->
            []

        ListLit _ ->
            []

        Lit (LString _) ->
            -- ADMITTED (U1c-2a): a string cell is `Rt.allocRaw`'s inline byte
            -- cell, and its two body units are written through the value unit
            -- (`storeWordStringCell` -> `storeWordBodyWord` -> the layout's
            -- body-unit offset).
            []

        Lit (LSymbol _) ->
            -- REFUSED: a symbol cell's body shape is U1c-3's (the runtime's
            -- interned-name seats are still 8-byte-word).
            [ "a SYMBOL literal (U1c-3: a symbol cell's body shape is not width-ported yet)" ]

        Lit (LFloat _) ->
            [ "a FLOAT literal (an 8-byte payload does not fit a 4-byte body unit)" ]

        Lam _ ->
            []

        GRef _ ->
            []

        StreamRef _ ->
            [ "a STREAM reference (U1c-3: the stream registry's cells are still 8-byte-word)" ]

        Loop _ ->
            []

        Break ->
            []

        Continue ->
            []

        Unsafe _ ->
            -- ADMITTED at 4 bytes (U1c-1): the raw seats are the width model's
            -- own surface, and they are the ONE way a probe reaches it without a
            -- heap construct.  `Unsafe` in a real program's reachable set is
            -- still bounded by the heap constructs it is written beside.
            []


{-| `word32UnportedList` over a key list, prefixed with the defun's name — the
width twin of `wordSurfaceUnported`. -}
word32Unported : Dict String Defun -> List String -> List String
word32Unported defuns keys =
    List.concatMap
        (\k ->
            case Dict.get k defuns of
                Nothing ->
                    []

                Just defun ->
                    case defun.value of
                        Lam lambda ->
                            List.map (\what -> k ++ ": " ++ what) (word32UnportedList lambda.body)

                        _ ->
                            []
        )
        keys


{-| The same classifier over the whole reachable SURFACE, returning EVERY
un-ported construct (one `defun: AREA ..` line each), not just the first.
Rt keys are not walked here — they are refused by the area-7 gate below, which
states a stronger fact.

WHY THE WHOLE LIST AND NOT THE FIRST (perf word-arm-frontier, MEASURED).  The
first-only form is not merely terse, it is MISLEADING as a planning instrument:
it reports the refusal that comes first in `surfaceKeys` order, so a program
carrying BOTH a constructor-tag pattern and a constructor application is counted
as blocked by the pattern.  MEASURED over the 159 corpus groups: the
first-refusal table named 26 groups `MTagEq`-blocked and 14 `Con`-blocked, while
the source of all 26 shows `Ok`/`Err`/`Just` APPLIED — porting `MTagEq` alone
would have moved none of them.  A ranking can only be built from the set.

NOTHING IS RELAXED: a non-empty list refuses before any IL is produced, exactly
as a `Just` did.  The order is preserved (surface key order, then walk order
within a defun), so the first line is still the construct the port is actually
about — and EVERY construct is listed, per defun as well as per group (perf
word-arm-frontier review, item 1: the per-defun answer used to be first-only,
which is what let the census promise a group the named class could not move).
-}
wordSurfaceUnported : Dict String Defun -> List String -> List String
wordSurfaceUnported defuns keys =
    wordSurfaceUnportedWith wordArmDefunRefusals defuns keys


{-| THE SAME WALK WITH THE REFUSAL LIST AS A PARAMETER (perf word-arm-corpusrun,
the review's SHOULD-FIX 2).  It exists because the LIST is now EMPTY, and a pin
that calls `wordSurfaceUnported` with the shipped list cannot test the audit-list
branch at all: its "planted entry" assertion was implied by the emptiness of the
very list the branch consults, so DELETING the branch left the row green while
two comments claimed the row proved it.  A TAUTOLOGY IS NOT A TEST.  Threading
the list through lets the row plant an entry in a list the production path never
sees, which is the only shape that can observe the branch.
-}
wordSurfaceUnportedWith : List ( String, String ) -> Dict String Defun -> List String -> List String
wordSurfaceUnportedWith refusals defuns keys =
    List.concatMap (wordSurfaceUnportedOne refusals defuns) keys


wordSurfaceUnportedOne : List ( String, String ) -> Dict String Defun -> String -> List String
wordSurfaceUnportedOne refusals defuns k =
    if isRtKey k then
        -- An Rt key reached as the ENTRY (a TestMain probe into the runtime) is
        -- not a surface defun: it is refused wholesale by the area-7 gate, which
        -- states a stronger fact than "this node is un-ported".
        []

    else if List.any (\( rk, _ ) -> rk == k) refusals then
        -- THE AUDIT LIST IS CONSULTED FOR THE SURFACE TOO (perf
        -- word-arm-letdestr): a core-lib defun whose every construct is ADMITTED
        -- can still be wrong on this arm, and the refusal has to name it.  The
        -- list is EMPTY since perf word-arm-hostpath (its last entry,
        -- `Runtime.program`, is ported) — the arm remains live, and TestMain
        -- proves it by planting an entry through `wordSurfaceUnportedWith`, which
        -- is why this branch takes the list as a PARAMETER rather than reading
        -- the constant.
        List.map (\why -> k ++ ": " ++ why) (List.filterMap (\( rk, why ) -> if rk == k then Just why else Nothing) refusals)

    else
        case Dict.get k defuns of
            Nothing ->
                []

            Just defun ->
                case defun.value of
                    Lam lambda ->
                        List.map (\what -> k ++ ": " ++ what) (wordArmUnportedList lambda.body)

                    _ ->
                        [ k ++ ": a defun with a non-Lambda value (corrupt Mid tree)" ]


{-| THE DEFUNS THAT REFUSE BY NAME UNDER THE WORD ARM EVEN THOUGH EVERY
CONSTRUCT INSIDE THEM IS ADMITTED, with the reason — Rt defuns AND core-lib
surface defuns (`wordSurfaceUnportedOne` consults this list too, since perf
word-arm-letdestr).

WHY THIS LIST EXISTS AT ALL: the classifier is per-CONSTRUCT, so it cannot state
"this whole defun is wrong for a reason that is not a construct".

WHY A LIST AND NOT A SITE REFUSAL.  A site refusal only fires where a construct is
un-ported; these defuns contain NO refusing construct — every element access in
them is right-kind after `vecbody` — yet they are still wrong on the word arm
because they reach a SECOND array whose placement the arm has not decided. The
record family is exactly that: `payload(rec, 2)` is the field-NAMES array, and a
word-arm record body is a flat run of `count` Values, so where the names live
(after the data? in a second block? interleaved?) is a LAYOUT, not a stride. A
read that is merely unreachable today is what the polarity forbids shipping, so
these refuse LOUDLY until the record-layout unit lands.

THE AUDIT THAT PRODUCED IT (not recall): every `payload(x, <n>)` / `reclen(..)`
site in the word-spliced text with a non-zero word index, grouped by defun —
`grep -nE "payload\([a-zA-Z0-9_]+, [1-9]\)"` on the spliced text. The names-side
reads are runtime.mid's recGetGo/recUpdFind/recAppendFind/recAppendNamesGo/
recToChainGo (plus recUpd/recAppend, which BUILD the record), and the compiler
side has one more (`recordAccessBody`, guarded separately). Nothing else in the
runtime reads a non-zero payload word of a heap object: the closure's field 2 and
the stream's word 1 are BODY units, which is the same number on both arms.

TEN ENTRIES, NOT TWELVE (perf word-arm-records R3): `Rt.recGet`/`Rt.recGetGo`
LEFT the list in the commit that ported the READ.  Each now carries a
`QBE_WORDVAL-ONLY` splice that reads the names base from the record's LAST body
word and bounds by `veclen - 1` (the layout's own length reader), so the reason
above — a layout not decided — is no longer true OF THEM; the CHAIN half
(`recToChain`/`recToChainGo`) was the last holdout, and it is now twinned too
(perf word-arm-records R4): its car is a genuine Value position, so the word
twin MATERIALIZES a symbol cell per element and walks the SAME one-block
layout.  The list is now EMPTY — every `Rt.rec*` defun the record family owns
is ported to the word arm.
-}
wordArmDefunRefusals : List ( String, String )
wordArmDefunRefusals =
    []


-- THE LIST IS EMPTY, AND THAT IS THE MEASURED STATE (perf word-arm-hostpath).
--
-- Its LAST entry was `Runtime.program` — THE HOST PROGRAM PATH, 7 corpus groups,
-- the only class left in the census.  It was the first entry that was not a
-- construct: every node inside `Runtime.program` was already admitted, and the
-- defun was wrong for a reason the per-construct classifier cannot see, namely
-- that the HOST EVENT LOOP it feeds kept its state in ONE malloc'd blob laid out
-- with the val arm's 40-byte Value stride.
--
-- THAT IS NOW TWINNED, and the reason is worth recording because it was NOT the
-- literal the old text named.  The stride's origin is `struct Host`'s
-- `slots : val[33031]` — the ONE `val` field in the whole runtime — and
-- `Mid.RtLang.Check` sizes a `val` field at 40 bytes under any knob, so twinning
-- `Rt.hostInit`'s malloc alone would have sized the blob SMALLER than the field
-- offsets the checker writes into it.  The word arm's `struct Host` therefore
-- carries `slots : word[33031]` (spliced), and the blob, the five scratch cells,
-- the eval `base` slots, `Rt.apply-at`'s argument slice and `Rt.callArity`'s
-- `rt_callN` pitch all moved with it: 54 stride lines in three defun families
-- (see `tools/qbe/WORD-ARM-FRONTIER.md`'s STEP-0 table — the circulating counts
-- of 32, 29 and "about 30" were all undercounts of the same family, and none of
-- them included `Rt.callArity`).
--
-- THE LIST ITSELF STAYS.  An empty list is the honest value, not a dead seat: it
-- is the only mechanism the classifier has for "this whole defun is wrong for a
-- reason that is not a construct", and deleting it would delete the next such
-- reason's home.  TestMain pins BOTH directions — the list is empty, AND a
-- defun-level refusal placed in it still refuses by name through
-- `wordSurfaceUnported`/`wordRtUnported` — so the seat is proven live rather
-- than merely present.


{-| THE Rt SURFACE, CLASSIFIED BY THE SAME PRE-WALK WHITELIST (perf VR3b3).

VR3b2 refused any program that reached `runtime.mid` WHOLESALE, and the reason
it gave was true then: the runtime's stride-carrying defuns assumed 40-byte
values.  VR3c twinned those strides, so that reason is now stale, and a blanket
refusal cannot say WHERE a word-arm program actually stops — it reports the lane
boundary instead of the construct, which is exactly what the next unit does not
need.

So the Rt set is walked with the SAME `wordArmUnported` classifier the surface
gets, and the first Rt defun carrying an un-ported construct is named.  NOTHING
IS RELAXED: a word-arm emit still cannot happen unless EVERY reachable Rt defun
is fully ported, and an un-ported construct still refuses by name, before any IL
is produced.  What changes is only the PRECISION of the refusal: it now names
the defun and the construct (`Rt.main: AREA 6 (THE CALL ABI)`) instead of the
whole namespace.
-}
wordRtUnported : Dict String Defun -> List String -> List String
wordRtUnported defuns keys =
    List.concatMap (wordRtUnportedOne defuns) keys


wordRtUnportedOne : Dict String Defun -> String -> List String
wordRtUnportedOne defuns k =
    if isRtKey k then
        case List.filter (\( rk, _ ) -> rk == k) wordArmDefunRefusals of
            ( _, why ) :: _ ->
                [ k ++ ": " ++ why ]

            [] ->
                wordRtUnportedBody defuns k

    else
        wordRtUnportedBody defuns k


wordRtUnportedBody : Dict String Defun -> String -> List String
wordRtUnportedBody defuns k =
    case Dict.get k defuns of
        Nothing ->
            []

        Just defun ->
            case defun.value of
                Lam lambda ->
                    List.map (\what -> k ++ ": " ++ what) (wordArmUnportedList lambda.body)

                _ ->
                    [ k ++ ": a defun with a non-Lambda value (corrupt Mid tree)" ]


wordAreaName : Exp -> String
wordAreaName exp =
    case exp of
        App _ ->
            "AREA 6 (THE CALL ABI)"

        PrimApp _ ->
            "AREA 4 (ARITHMETIC)"

        Case _ ->
            "AREA 2 (TAG TESTS)"

        If _ ->
            "AREA 2 (TAG TESTS)"

        ShortAnd _ ->
            "AREA 2 (TAG TESTS)"

        ShortOr _ ->
            "AREA 2 (TAG TESTS)"

        NotEqual _ ->
            "AREA 2 (TAG TESTS)"

        Con _ ->
            "AREA 3 (HEAP-OBJECT CONSTRUCTION)"

        Tup _ ->
            "AREA 3 (HEAP-OBJECT CONSTRUCTION)"

        RecordLit _ ->
            "AREA 3 (HEAP-OBJECT CONSTRUCTION)"

        RecordGet _ _ ->
            "AREA 3 (PAYLOAD ACCESS)"

        RecordUpdate _ ->
            "AREA 3 (HEAP-OBJECT CONSTRUCTION)"

        ListLit _ ->
            "AREA 3 (HEAP-OBJECT CONSTRUCTION)"

        StreamRef _ ->
            "AREA 3 (HEAP-OBJECT CONSTRUCTION)"

        Loop _ ->
            "AREA 2 (TAG TESTS)"

        Break ->
            "AREA 2 (TAG TESTS)"

        Continue ->
            "AREA 2 (TAG TESTS)"

        Unsafe node ->
            rawNodeArea node

        _ ->
            "AN UNPORTED CONSTRUCT"


{-| WHICH WORKLIST AREA A REFUSED RAW NODE BELONGS TO.  `rawNodeName` says what
it is; this says which port it waits on, so the refusal is a worklist entry and
not a shrug.  The admitted families (payload, tag, alloc seats, vec, byte, the
raw WORD family, static data, C calls) never reach this.
-}
rawNodeArea : UnsafeNode -> String
rawNodeArea node =
    case node of
        RawCall _ ->
            "AREA 6 (THE CALL ABI)"

        RawCallAgg _ ->
            "AREA 6 (THE CALL ABI)"

        RawAllocN _ ->
            "AREA 6 (THE CALL ABI)"

        RawTailCall _ ->
            "AREA 6 (THE CALL ABI)"

        RawFltBin _ ->
            "AREA 5 (FLOATS)"

        RawFltCmp _ ->
            "AREA 5 (FLOATS)"

        RawIToF _ ->
            "AREA 5 (FLOATS)"

        RawLoadFlt _ ->
            "AREA 5 (FLOATS)"

        _ ->
            "AREA 3 (PAYLOAD ACCESS)"


wordAreaWhat : Exp -> String
wordAreaWhat exp =
    case exp of
        App _ ->
            "a call — its argument staging, `:ret` aggregate and .tail metadata are not ported"

        PrimApp _ ->
            -- Effectively unreachable now that the arithmetic class is ported:
            -- `wordArmPrimUnported` names the prim and its own area, and every
            -- other PrimApp takes the `rtPrimSlots` route.  Kept truthful
            -- anyway, because a refusal that lies about its cause is worse than
            -- none.
            "a primitive application — a prim with no Mid implementation, or the float-only `f/` (see `wordArmPrimUnported`, which names it)"

        Case _ ->
            "a case — every alternative is a tag test, and under the word arm a tag test is `and`+compare (immediates) or a header-kind read (heap objects)"

        If _ ->
            "an if — the condition is a tag test on the boolean value"

        ShortAnd _ ->
            "`&&` — a tag test on the boolean value"

        ShortOr _ ->
            "`||` — a tag test on the boolean value"

        NotEqual _ ->
            "`/=` — a tag test plus a payload compare"

        Con _ ->
            "a constructor application — under the word arm a heap object is one tagged pointer, not a tag word plus payload words"

        Tup _ ->
            "a tuple — a heap object under the word arm"

        RecordLit _ ->
            "a record literal — a heap object under the word arm"

        RecordGet _ _ ->
            "a record field read — a payload access"

        RecordUpdate _ ->
            "a record update — a heap object plus payload accesses"

        ListLit _ ->
            "a list literal — a cons chain of heap objects"

        StreamRef _ ->
            "a stream reference — it materialises a symbol Value"

        Loop _ ->
            "a loop — its condition is a tag test"

        Break ->
            "`break` inside a loop"

        Continue ->
            "`continue` inside a loop"

        Unsafe node ->
            "the raw node `" ++ rawNodeName node ++ "`"

        _ ->
            "a construct the word arm has not ported"


{-| THE EMISSION SWITCHES this defun's lowering reads that are NOT layout or
ABI facts, packed into ONE parameter because the list is at the language's own
16-argument ceiling (`RtLayout.maxArity`, the VR3b1 lesson: a 17th parameter is
`err qbe: defun ... has arity > 16` the moment the compiler compiles itself).
A new switch costs a FIELD here, never a positional slot.

  * `leafFree` — P5's A/B switch (`QBE_NOLEAF=1`).
  * `fastPayload` — perf payload u2's rollback (`QBE_NOFASTPAYLOAD=1`): every
    payload read is `PAny`, which is the base tree's emit byte for byte.
-}
type alias Switches =
    { leafFree : Bool
    , fastPayload : Bool
    }


{-| The SAME lowering, FOR A GIVEN LAYOUT INSTANCE (VR3b1).  The instance is
selected at the SEED (here) and not at the ~150 emit sites: that is exactly
what VR3a's `S.layout` threading was for.  The knob plumbing is
`QBE_NOLEAF`/`QBE_NOMONO`'s, copied — run.js reads the env, Main's flags carry
it, `Mid.QbeModule` hands it down, and the instance lands in `S.layout` at
`s0`.

VR3b1 refused the word arm HERE, in one place, before the reachability walk.
VR3b2 turned that into a PER-CONSTRUCT gate so the arm can be ported area by
area: the arm now walks the same path and refuses the first construct it has
not ported (`wordArmUnported` per defun — the whitelist — plus the Rt-surface
gate in `lowerArm`), so the loud error NAMES the construct that
stopped it instead of always naming area 1.  The invariant is unchanged: one
refusal means NO IL AT ALL.
-}
lowerWith : RtLayout.ValLayout -> MidRt.Runtime -> Bool -> Bool -> Bool -> Bool -> Bool -> Bool -> Bool -> Int -> Bool -> Switches -> QbeTypes.Table -> Dict String Int -> List Defun -> String -> Result String Il.Module
lowerWith layout runtime rep primDirect midCons rtLean consArr rec typeSpec cseLevel midGcYoung switches table arityTable program entryKey =
    Result.map Tuple.first
        (lowerWithCensus layout runtime rep primDirect midCons rtLean consArr rec typeSpec cseLevel midGcYoung switches table arityTable program entryKey)


{-| `lowerWith` plus the run's `QBE_LOWCENSUS` counters (`Census`, empty at
`emptyCensus` and accumulated across EVERY defun this compile lowers — the
one `S` threads through them, so there is no separate summing pass).  The
module is `lowerWith`'s, byte for byte: the counters are written, never read.
-}
lowerWithCensus : RtLayout.ValLayout -> MidRt.Runtime -> Bool -> Bool -> Bool -> Bool -> Bool -> Bool -> Bool -> Int -> Bool -> Switches -> QbeTypes.Table -> Dict String Int -> List Defun -> String -> Result String ( Il.Module, Census )
lowerWithCensus layout runtime rep primDirect midCons rtLean consArr rec typeSpec cseLevel midGcYoung switches table arityTable program entryKey =
    lowerArm layout runtime rep primDirect midCons rtLean consArr rec typeSpec cseLevel midGcYoung switches table arityTable program entryKey


{-| The val arm's body.  Its 9th positional slot is THE CONTRACTION FAMILY's
attribution LEVEL (`cseLevel`, `QBE_NOCSE`), which it inherited from the
RETIRED collector switch (zighost Z0): the Mid collector is the only
collector, so that bit had no reader left and the slot was dead weight in a
parameter list already at the language's own 16-argument ceiling
(`RtLayout.maxArity`, the VR3b1 lesson — a 17th parameter is `err qbe: defun
... has arity > 16` only when the compiler compiles ITSELF).  The level is the
LADDER HEIGHT, so the shipping state is a NUMBER a caller spells rather than a
bit it negates: `1` is C1's hoist (`0` is the pre-C1 bytes, and a level N emit
is the attribution window for the rung before it).
-}
lowerArm : RtLayout.ValLayout -> MidRt.Runtime -> Bool -> Bool -> Bool -> Bool -> Bool -> Bool -> Bool -> Int -> Bool -> Switches -> QbeTypes.Table -> Dict String Int -> List Defun -> String -> Result String ( Il.Module, Census )
lowerArm layout runtime rep primDirect midCons rtLean consArr rec typeSpec cseLevel midGcYoung switches table arityTable program entryKey =
    let
        defuns =
            Dict.fromList (List.map (\d -> ( d.key, d )) program)
    in
    case reach defuns entryKey [] of
        Err msg ->
            Err msg

        Ok surfaceKeys ->
            -- USED-PRIM SEEDING (osier-consspike): the Rt program (if any was
            -- injected) joins the reachable set ONLY through the prims the
            -- REACHED surface defuns actually call — the census mirrors this
            -- lowering's own desugars (a ListLit is a cons chain, a record
            -- literal/update is cons + @p), so a program that never conses
            -- carries no cons machinery and its .ssa is byte-identical to the
            -- pre-Rt baseline.  Rt keys cannot arrive any other way: surface
            -- code cannot GRef them, and grefsOf deliberately ignores Unsafe
            -- nodes (Mid.Rt.seeds owns the Rt->Rt closure instead).
            let
                usedPrims =
                    List.foldl
                        (\key acc ->
                            case Dict.get key defuns of
                                Just defun ->
                                    Set.union acc (calledPrims rec defun.value)

                                Nothing ->
                                    acc
                        )
                        Set.empty
                        surfaceKeys

                rtKeys =
                    -- ONE `unique` OVER THE WHOLE CONCATENATION (stage 6 U2
                    -- fix): each of the three halves is deduped WITHIN itself,
                    -- but they OVERLAP across the boundary — the prim half
                    -- (MidRt.seeds over the surface's called prims) already
                    -- carries Rt.cStrLenGo, which is also in the
                    -- driverSeeds/gcSeeds closure (Rt.die -> Rt.cStrLenGo),
                    -- and gcSeeds carries Rt.die, which driverSeeds carries
                    -- too.  The emission fold below lowers ONE defun per key
                    -- with no seen-set, so a repeat is two definitions of the
                    -- same q_Rt_* symbol and qbe rejects the .ssa (MEASURED:
                    -- QBE_MIDDRIVER=1 alone already duplicated
                    -- q_Rt_x2ecStrLenGo; the Mid collector's seeding added
                    -- q_Rt_x2edie).  The plan declares MIDGC x MIDDRIVER a VALID combination,
                    -- so the cross-boundary repeat is the defect, not the
                    -- combination.  With both hatches off this is a no-op
                    -- (MidRt.seeds is already unique), so the DEFAULT route's
                    -- bytes do not move.
                    if List.any (\d -> isRtKey d.key) program then
                        unique
                            (List.filter (\k -> not (List.member k surfaceKeys)) (MidRt.seeds usedPrims)
                                ++ List.filter (\k -> not (List.member k surfaceKeys)) (unique (MidRt.gcSeeds ++ MidRt.conSeeds ++ MidRt.closureSeeds ++ MidRt.lowerSeatSeeds))
                                -- THE WORD-ARM-ONLY SEATS (perf word-arm-area3rt):
                                -- seeded ONLY on the word arm.  MOST of the keys
                                -- exist in runtime.mid only inside a QBE_WORDVAL-ONLY
                                -- region, and the checker resolves a seeded key
                                -- against the spliced text and REFUSES an unknown
                                -- global (MEASURED: `unknown global Rt.kindHdr` the
                                -- moment the seat was seeded through a shared defun's
                                -- edge on the val arm).  NOT ALL OF THEM, though
                                -- (perf word-arm-letdestr): `Rt.symToStr` is an
                                -- always-present defun whose only caller is the WORD
                                -- arm's `Rt.value` splice, so it is seeded here for
                                -- the arm, not for its region — see
                                -- `Mid.Rt.wordArmSeeds`' "SECOND KIND" paragraph.
                                ++ (if layout.heapTagIsKind then
                                        List.filter (\k -> not (List.member k surfaceKeys)) (unique MidRt.wordArmSeeds)

                                    else
                                        []
                                   )
                                -- THE 4-BYTE WORD'S SEED (VAL-REMOVAL V1/U1c-2a):
                                -- `Rt.copyVals` exists only in the 4-byte runtime
                                -- text, and its callers are SHARED defuns, so no
                                -- `rtDeps` row may name it (that edge is followed
                                -- at 8 bytes too and would be "unknown global").
                                -- A root, exactly like `wordArmSeeds` one axis over.
                                ++ (if layout.wordBytes == 4 then
                                        List.filter (\k -> not (List.member k surfaceKeys)) (unique MidRt.word32Seeds)

                                    else
                                        []
                                   )
                                -- THE NURSERY SEEDS (GC NURSERY unit): the young
                                -- defuns exist in the surface only when run.js
                                -- kept the QBE_MIDGC_YOUNG-ONLY regions, so they
                                -- are seeded ONLY in a young build — a young-OFF
                                -- build must not name them (an absent key
                                -- here is "unknown global", loud, which is why
                                -- no ALWAYS-PRESENT rtDeps row may list one).
                                ++ (if midGcYoung then
                                        List.filter (\k -> not (List.member k surfaceKeys)) (unique MidRt.youngGcSeeds)

                                    else
                                        []
                                   )
                                -- (mid-c G2) THE STRUCT-PARAM ROOT SEATS.  A
                                -- root push is a LOWER-GENERATED call site
                                -- (with no RawCall node for a GRef walk and no
                                -- prim to seed it), so its two defuns are seed
                                -- ROOTS — GATED on a reached defun actually
                                -- having one, because seeding them
                                -- unconditionally would add both to every
                                -- artifact and move the corpus for a program
                                -- that takes no struct parameter at all.
                                ++ (if List.any (defunHasStructRoots runtime.structParamRoots) surfaceKeys then
                                        List.filter (\k -> not (List.member k surfaceKeys)) (unique MidRt.structRootSeeds)

                                    else
                                        []
                                   )
                                ++ List.filter (\k -> not (List.member k surfaceKeys)) (unique MidRt.driverSeeds)
                                -- THE QBE_MIDHOST GATE (stage 7A): the Mid effect
                                -- host joins ONLY when the surface text carries the
                                -- host arm — i.e. when run.js kept the marked region
                                -- (Rt.midHostMarker witnesses it).  Since stage 7 O2
                                -- that is the DEFAULT route (the host IS seeded, and
                                -- the corpus re-freeze was declared with the flip);
                                -- the unseeded route is the QBE_MIDHOST=0 escape
                                -- hatch, still byte-identical to the pre-7A tree.
                                ++ (if runtime.hosted then
                                        List.filter (\k -> not (List.member k surfaceKeys)) (unique MidRt.hostSeeds)

                                    else
                                        []
                                   )
                            )

                    else
                        []

                keys =
                    surfaceKeys ++ rtKeys

                -- P5: THE NON-COLLECTING CALL TARGETS.  A call may be skipped
                -- as a GC safepoint only when its target is PROVABLY unable to
                -- reach one: an Rt defun OUTSIDE `runtime.allocating` (the
                -- existing fixed point over the Rt program's own call graph,
                -- so this is the SAME classification the lean ABI's frame
                -- decision already trusts), plus the libc entries the emitter
                -- names that cannot run a collect (`free` is a C-heap release;
                -- `malloc` is not a GC seat and cannot move the Mid heap).
                -- Everything else — a surface defun, an indirect call, an
                -- extern — is a safepoint.  Denying by default is what makes
                -- the predicate conservative.
                --
                -- THE ALLOCATION SEATS ARE THE ONE EXCEPTION, AND IT IS NOT AN
                -- OVERSIGHT (mid-c EMITTER6, door 1).  `runtime.allocating`
                -- answers "does this defun hold a value across its OWN
                -- safepoint", which is the FRAME question; `Mid.Rt`'s own
                -- growth rule says so ("a defun that CALLS an allocation seat
                -- can collect, so it must join; the seats THEMSELVES must
                -- not"), and the seats are out of the set for exactly that
                -- reason.  Deriving the SAFEPOINT set from it inherits the
                -- exception, and a seat call DOES reach a safepoint (every
                -- seat funnels into `Rt.gcAlloc`, whose trigger, scavenge and
                -- grow paths all collect) — so a call to a seat is a
                -- safepoint whether or not the seat holds anything itself.
                -- MEASURED on the VAL arm before this line: `q_Rt_x2eallocRaw`
                -- is in `keys` (a surface `allocraw(n)` lowers to it,
                -- `midGcAllocSeat`), the val arm's `allocating` does not carry
                -- the seats, so the symbol landed in `noCollect`, a PAlloc
                -- defun holding a `val` across `allocraw(n)` was NOT refused,
                -- and the binary read the poisoned body after the scavenge
                -- (`tools/qbe/fixtures/user-mid-seatroot.mid`).  The WORD arm
                -- already carried the seats in `allocating` (the AREA 4
                -- `mknum` boxing move), so subtracting them here is a no-op
                -- there and the corpus stays byte-identical.
                seatKeys =
                    Set.fromList MidRt.allocationSeats

                noCollect =
                    Set.union
                        (Set.fromList
                            (List.filterMap
                                (\k ->
                                    if isRtKey k && not (Set.member k runtime.allocating) && not (Set.member k seatKeys) then
                                        Just ("q_" ++ mangle k)

                                    else
                                        Nothing
                                )
                                keys
                            )
                        )
                        libcNoCollect

                s0 =
                    { blocks = []
                    , curLabel = "start"
                    , curBody = []
                    , tmp = 0
                    , lbl = 0
                    , slot = 0
                    , c =
                        { layout = layout
                        , census = emptyCensus
                        , binderSlots = Dict.empty
                        , rawInt = Dict.empty
                        , rawFloat = Dict.empty
                        , rawWord = Dict.empty
                        , paramPayload = Dict.empty
                        , intBinders = Set.empty
                        , table = table.defuns
                        , rep = rep
                        , primDirect = primDirect
                        , midCons = midCons
                        , rtLean = rtLean
                        , rec = rec
                        , consArr = consArr
                        , typeSpec = typeSpec
                        , midGcYoung = midGcYoung
                        , cseLevel = cseLevel
                        , allocHoist = Nothing
                        , funcs = []
                        , datas = []
                        , dataKeys = Dict.empty
                        , dataN = 0
                        , cloN = 0
                        , binderN = 0
                        , arities = arityTable
                        , defuns = defuns
                        , seeded = Set.fromList keys
                        , defunKey = ""
                        , binderKey = ""
                        , qname = ""
                        , abi = runtime.abi
                        , valParams = runtime.valParams
                        , structRef = runtime.structRef
                        , structParam = runtime.structParam
                        , structParamRoots = runtime.structParamRoots
                        , structUnrooted = runtime.structUnrooted
                        , bodyRootPush = False
                        , floatRet = runtime.floatRet
                        , floatRetSlot = Nothing
                        , wordRetSlot = Nothing
                        , loops = []
                        , ptrRead = ptrReadKeys defuns arityTable
                        , paramPtr = Dict.empty
                        , noCollect = noCollect
                        , leafFree = switches.leafFree
                        , shape = shapeEnv switches.fastPayload defuns arityTable runtime.abi entryKey
                         -- Q1b: the MODULE-level seed.  False here and set per
                          -- defun by lowerFunBody: only an RtGeneric body may emit
                          -- a tcall, and nothing outside a defun body lowers an App.
                          , tailEmit = False

                        -- U1: likewise module-level — no defun is being lowered, so
                        -- there is no frame for a `tailcall` guard to look at.
                        , pooledFrame = False
                        }
                    }

                -- THE MIDGC REFUSAL ARMS ARE GONE (stage 7 O2).  Two arms
                -- stood here, and they existed for ONE reason: while the ZIG
                -- effect host (src/effectloop.zig) was the host, every host leaf
                -- built its result in the ZIG nursery (values.valString /
                -- valCons) and handed it to compiled code through host_apply, so
                -- a Mid object could reference memory the Zig scavenge reclaims
                -- — the reproduced cross-heap hole (churn a host-IO program's
                -- 4-arg MUTUAL tail recursion on the Mid heap: content equality
                -- printed 0 while String.length printed 150).  Arm 1 was a CENSUS
                -- (`usedPrims ∩ nurseryHostPrims`: refuse when a used prim's Zig
                -- handler built a nursery value); arm 2 was the SEAM (refuse any
                -- program reaching Runtime.program / Runtime.worker, because a
                -- Platform.program never reaches runTask and so has an EMPTY
                -- census while the Zig loop still drove it).
                --
                -- O2 makes the MID host the DEFAULT and it allocates through the
                -- Mid seats (Rt.cons -> allocvec -> Rt.allocVector),
                -- so the hole closes BY CONSTRUCTION on the default route: there
                -- is no Zig nursery on the path any more.  The refusals therefore
                -- die in the SAME COMMIT as the flip — a refusal is a statement
                -- about what is legal, and one left standing would have the tree
                -- lying about a hole that no longer exists.
                --
                -- WHAT REPLACED THEM: the pairing that IS still unsound — a Mid
                -- heap driven by the ZIG host (the `QBE_MIDHOST=0` opt-out) — is
                -- refused LOUDLY in run.js's MIDGC_DEPENDS_ON, where the hole's
                -- condition is exactly expressible (WHICH HOST) instead of being
                -- approximated by a prim census that had to enumerate handlers.
                -- The census could only ever be as complete as its list (it was
                -- wrong twice, on `intern` and on `str`); the host choice cannot
                -- be wrong about which host runs.
                --
                -- NOT COVERED BY EITHER (before or after): this says nothing
                -- about whether every Mid-IMPLEMENTED prim is Mid-sound — that is
                -- the corrected-criterion audit (plan.md §2.2), whose pure-program
                -- half is pinned by the probe-midgc-* suite (19 scripts, run from
                -- the repo root).  THE EXAMPLE THIS SENTENCE USED TO NAME IS GONE:
                -- the transient `.tail` array (and `probe-midgc-tail.sh`, which
                -- pinned it) belonged to the `.tail` staging that U3a/U3b deleted —
                -- the apply chain now stages into ONE malloc'd block
                -- (`Rt.stage-apply`), freed on every exit of `Rt.applyTailGo`.
                -- THE Rt SURFACE GATE (perf VR3b2, worklist entry 7).  Every
                -- Rt.* defun is `runtime.mid` text written against the 40-byte
                -- layout — gcAlloc's `2 + count + 4*count*kind`, apply's
                -- `args + rem*40`, gcScav/copyWordsGo, the values table, argv,
                -- the printer — and VR3b2's write scope EXCLUDES runtime.mid
                -- (VR3c owns it, single-writer).  Lowering one of them under
                -- the word arm would emit a runtime whose own arithmetic reads
                -- 8-byte values at 40-byte strides.  So a word-arm program
                -- whose emitted set contains ANY Rt key is refused HERE,
                -- before a defun is lowered.
                --
                -- MEASURED consequence, stated so nobody mistakes the arm's
                -- reach: EVERY program compiled by run.js carries runtime.mid,
                -- and `MidRt.gcSeeds`/`conSeeds`/`closureSeeds` join the
                -- emitted set whenever the program carries any Rt defun at
                -- all — so under the word arm every real program stops HERE
                -- and only a runtime-free module (a TestMain probe, or a
                -- surface-only Mid program) can be emitted.  That is the
                -- honest state of the flip: area 7 is VR3c's, and until it
                -- lands the word arm cannot produce a runnable program.
                lowerKeys st0 =
                    List.foldl
                        (\key acc ->
                            acc
                                |> Result.andThen
                                    (\st ->
                                        case Dict.get key defuns of
                                            Nothing ->
                                                Err ("qbe: unknown global " ++ key)

                                            Just defun ->
                                                lowerDefun runtime defun st
                                    )
                        )
                        (Ok st0)
                        keys
                        |> Result.map (\sFinal -> ( finishModule sFinal keys, sFinal.c.census ))

                lowerAllKeys =
                    lowerKeys s0

                -- THE Rt SET, SAME CLASSIFIER (perf VR3b3): per-defun, so the
                -- refusal names the DEFUN and the CONSTRUCT the arm stops at.
                -- Loudness is unchanged — an un-ported construct anywhere in
                -- the reachable Rt set still refuses before any IL is produced.
                rtUnported =
                    if List.any isRtKey keys then
                        wordRtUnported defuns keys

                    else
                        []
            in
            -- ORDER MATTERS FOR THE ERROR, NOT FOR SAFETY.  The SURFACE
            -- constructs come first so a real program's refusal names the
            -- construct the port is actually about (area 2's tag write, area 4's
            -- arithmetic) instead of the blanket runtime gate; both refuse
            -- before any defun is lowered, so no IL is emitted.  BOTH SETS are
            -- reported (perf word-arm-frontier): the ranking a planning unit
            -- needs is over the SET of blockers, and the surface-only form hid
            -- every Rt blocker behind the first surface one.
            if wordArmLayout layout then
                -- THE WIDTH GATE (VAL-REMOVAL V1/U1b): at 4 bytes a construct the
                -- width cannot lower refuses BEFORE any IL, exactly like the
                -- arm's own un-ported set, and over the SAME reachable key set —
                -- so the refusal names the construct the program actually needs
                -- (the runtime's own text included, which is where a 4-byte
                -- compile of anything real stops until U1c makes it width-aware).
                let
                    widthRefusals =
                        if valueTyOf layout == W then
                            List.map (\what -> "QBE_WORDWIDTH=32 cannot lower " ++ what) (word32Unported defuns keys)

                        else
                            []
                in
                case dedupStrings (wordSurfaceUnported defuns surfaceKeys ++ rtUnported) of
                    _ :: _ ->
                        Err (wordArmUnsupported (String.join "; " (dedupStrings (wordSurfaceUnported defuns surfaceKeys ++ rtUnported))))

                    [] ->
                        case dedupStrings widthRefusals of
                            [] ->
                                lowerAllKeys

                            whats ->
                                Err (String.join "; " whats)

            else
                lowerAllKeys



-- ============================ REACHABILITY ============================


reach : Dict String Defun -> String -> List String -> Result String (List String)
reach defuns key seen =
    if List.member key seen then
        Ok seen

    else
        case Dict.get key defuns of
            Nothing ->
                Err ("qbe: unknown global referenced: " ++ key)

            Just defun ->
                List.foldl
                    (\k acc -> Result.andThen (\s -> reach defuns k s) acc)
                    (Ok (key :: seen))
                    (grefsOf defuns defun.value)


grefsOf : Dict String Defun -> Exp -> List String
grefsOf defuns exp =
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
            grefsOf defuns lambda.body

        NoTail inner ->
            grefsOf defuns inner

        App app ->
            grefsOf defuns app.fn ++ List.concatMap (grefsOf defuns) app.args

        PrimApp app ->
            List.concatMap (grefsOf defuns) app.args

        Let block ->
            List.concatMap (grefsOf defuns) (letValues block.binders)
                ++ grefsOf defuns block.body

        Case branch ->
            grefsOf defuns branch.scrutinee
                ++ List.concatMap (\a -> grefsOf defuns a.body) branch.alts

        Con con ->
            List.concatMap (grefsOf defuns) con.args

        Tup es ->
            List.concatMap (grefsOf defuns) es

        RecordLit setters ->
            List.concatMap (\p -> grefsOf defuns (Tuple.second p)) setters

        RecordGet rec _ ->
            grefsOf defuns rec

        RecordUpdate update ->
            grefsOf defuns update.base
                ++ List.concatMap (\p -> grefsOf defuns (Tuple.second p)) update.updates

        ListLit es ->
            List.concatMap (grefsOf defuns) es

        If block ->
            grefsOf defuns block.cond ++ grefsOf defuns block.thenBranch ++ grefsOf defuns block.elseBranch

        ShortAnd block ->
            grefsOf defuns block.left ++ grefsOf defuns block.right

        ShortOr block ->
            grefsOf defuns block.left ++ grefsOf defuns block.right

        NotEqual block ->
            grefsOf defuns block.left ++ grefsOf defuns block.right

        -- (B4) a loop calls whatever its cond and body call; the leaves call
        -- nothing.
        Loop block ->
            grefsOf defuns block.cond ++ grefsOf defuns block.body

        Break ->
            []

        Continue ->
            []

        -- Unsafe (osier-rawnodes / osier-consspike): a raw node GRefs NOTHING
        -- except a RawCall, which is a real call edge — see below.  The
        -- USED-PRIM seeding (Mid.Rt.seeds -> rtDeps) remains how an Rt defun
        -- reached through a PRIM becomes reachable: a prim call is a PrimApp,
        -- not a RawCall, so this walk cannot see the Rt key it names; the
        -- prim->Rt closure is declared in Mid.Rt.rtDeps instead (the seeding
        -- in `lower`).
        --
        -- M3fix-4 + M3-rtcall: a RawCall to ANY PROGRAM defun is a real call
        -- edge — M3 lets a user .mid `call` another user module's exported
        -- defun (non-Rt) AND an EXPORTED runtime key (Rt.*), both of which
        -- lower to RawCall naming that defun's key and emit the `q_<key>`
        -- call.  Without the edge here the callee is never REACHED, so it is
        -- never emitted and the link fails (MEASURED on the first cut of each
        -- fix, predicate-only: `undefined reference to q_CrossB_x2eg`, and for
        -- the Rt direction `undefined reference to q_Rt_read-file-as-string`).
        -- Reported ONLY when the key already names a defun of this program: a
        -- key that names nothing stays invisible here so the RawCall arm's own
        -- reject — not a reachability "unknown global" — is the error that
        -- names a call to nothing.
        --
        -- HONEST SPAN: this also makes `reach` traverse an Rt->Rt RawCall
        -- edge when the walk is ALREADY inside an Rt defun (the collector's
        -- mark/sweep loops, the deepEq helpers).  That is exactly the call
        -- graph Mid.Rt.rtDeps declares by hand, so the two closures agree (a
        -- TestMain row pins every RawCall target is a program key AND in
        -- rtDeps); for a DEFAULT route (Elm surface only) the walk never
        -- ENTERS an Rt defun — surface code reaches Rt keys only through
        -- prims, never through GRef/RawCall — so the corpus .ssa stays
        -- byte-identical.  Mid.Rt.seeds/rtDeps remain the used-prim seeding
        -- path (the prim->Rt closure), orthogonal to this edge.
        --
        -- M-GREF-OPERAND (handoff-midlang-grefs): the edge above is NOT the
        -- whole story, because a RawCall can be an OPERAND of another raw
        -- node — `payload(call A.f(k), 0)` lowers to
        -- `RawWordLoad { ptr = RawCall .., index = Lit 0 , unit = UnitMachine}` — and the first
        -- cut of this arm returned the RawCall's own edge WITHOUT visiting
        -- the node's other operands, so the callee was never reached, never
        -- emitted, and the link failed (`undefined reference to
        -- q_Wgref_x2ehelper`; MEASURED, minimal two-defun repro).  The arm
        -- therefore walks every operand of the node (rawOperands) as well,
        -- which is what makes the census total: a call is a call edge
        -- wherever it sits.  A RawCall's own ARGS are walked too, so a call
        -- nested in a call's argument list is reached.
        Unsafe node ->
            rawCallEdges defuns node


{-| The call edges of ONE raw node: the node's OWN edge (a `RawCall` names its
callee) plus the edges of every expression OPERAND it holds, in the same
account of "the children of a raw node" as `Mid.Qbe.Monomorphise.unsafeChildren`
(the traversal's one source).  Two places hold that list because Lower cannot
import Monomorphise's (its `exposing` list is `Output, run`) — Elm's
exhaustiveness check is what keeps them from drifting: a new `UnsafeNode`
constructor fails the build HERE until it is given its operands.

Reported only for a key that already names a defun of this program, so a call
to nothing stays the RawCall arm's own reject, exactly as before.
-}
rawCallEdges : Dict String Defun -> UnsafeNode -> List String
rawCallEdges defuns node =
    (case node of
        RawCall call ->
            if Dict.member call.sym defuns then
                [ call.sym ]

            else
                []

        -- U1: a `tailcall` to a defun of this program is the same edge a
        -- `rawcall` to it is (and the same one `rtDeps` declares for the Rt
        -- lane); an extern target names no defun here.
        RawTailCall tc ->
            case tc.target of
                TailKey key ->
                    if Dict.member key defuns then
                        [ key ]

                    else
                        []

                TailSym _ ->
                    []

        _ ->
            []
    )
        ++ List.concatMap (grefsOf defuns) (rawOperands node)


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

        -- cffi U6: width-typed memory — the offset is node data, so the
        -- operands are the pointer (and the value for a store).
        RawMemLoad r ->
            [ r.ptr ]

        RawMemStore r ->
            [ r.ptr, r.value ]

        RawCallRaw call ->
            call.args

        RawTailCall tc ->
            tc.args

        -- cffi U2 — the typed C boundary's operands are its args, in order
        -- (the widths are NODE DATA, not expressions).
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


-- ============================ VR1 — POINTER PARAMS ============================
-- A Value parameter crosses as an `l` POINTER to the caller's 40-byte slot
-- (the ABI's ONE change).  What that pointer points at is what decides whether
-- the callee may read through it LAZILY — i.e. after its own safepoints —
-- instead of blitting it into its own rooted frame at entry:
--
--   * a DIRECT call site passes `slotTmp` of an arg it just lowered into a
--     FRESH ROOTED frame slot of the caller, and the caller's frame stays live
--     for the whole callee — so the collector rewrites the Value IN PLACE and
--     the pointer stays valid at every safepoint the callee reaches.
--   * a CLOSURE call (rt_apply -> rt_call2r) and a TAIL call (Rt.stage-tail ->
--     the callee) pass pointers into GC ARRAYS (`buf`, the closure
--     env, the apply args) — the MOVING collector relocates those, so a lazy
--     read is a stale pointer.  Both paths are sound today only because the
--     callee copies out at entry, before its first safepoint.
--   * a SELF-TAIL (the in-frame loop) REBINDS slots 2+i for the next
--     iteration, so a param read through `%a<i>` would never see the rebind.
--   * the driver's ENTRY call is NOT one of those: Rt.main stages the entry
--     args in `abuf`, a malloc'd block registered with rootPushValueArray, so
--     it is rooted AND immovable — a lazy read through it is sound.
--
-- So a defun may read through its pointers iff EVERY reference to it is a
-- direct non-tail call (or the entry table) and it has no self-tail.  The set
-- is computed here, before lowering, by walking every body with the same
-- tail-position rule lowerTail applies — and it is read in ONE place
-- (lowerFunBody's prologue); a defun outside the set keeps today's entry blit
-- and is CORRECT on every path, so a missed fact costs the copies, never
-- soundness.  The one direction that would be unsound — a defun IN the set
-- reached by a closure or a tail call — is what the walker's conservative
-- arms (an unknown arity, a forced GRef, an `Unsafe` operand) exclude.
type alias ParamFacts =
    { closure : Set String -- GRef'd in a non-direct-call position (closure Value)
    , tailed : Set String -- target of a cross-defun TAIL call
    , selfTail : Set String -- has an in-frame self-tail loop
    }


noParamFacts : ParamFacts
noParamFacts =
    { closure = Set.empty, tailed = Set.empty, selfTail = Set.empty }


ptrReadKeys : Dict String Defun -> Dict String Int -> Set String
ptrReadKeys defuns arities =
    let
        facts =
            allParamFacts defuns arities
    in
    Set.filter
        (\k ->
            not (Set.member k facts.closure)
                && not (Set.member k facts.tailed)
                && not (Set.member k facts.selfTail)
        )
        (Set.fromList (Dict.keys defuns))


allParamFacts : Dict String Defun -> Dict String Int -> ParamFacts
allParamFacts defuns arities =
    List.foldl
        (\d acc ->
            case d.value of
                Lam lambda ->
                    paramFacts arities d.key True lambda.body acc

                _ ->
                    acc
        )
        noParamFacts
        (Dict.values defuns)


-- The tail-position flag mirrors lowerTail: a Let body and both If arms and
-- every Case alt inherit the enclosing position, a Lam body is ALWAYS a tail
-- position (it is lowered as its own function, whose @ret it reaches), NoTail
-- is transparent (lowerTail strips it — so a NoTail'd tail App IS emitted as a
-- tail call today), and everything else is a value position.
paramFacts : Dict String Int -> String -> Bool -> Exp -> ParamFacts -> ParamFacts
paramFacts arities self tailPos exp acc =
    let
        value =
            paramFacts arities self False

        values es st =
            List.foldl (\e a -> value e a) st es
    in
    case exp of
        Lit _ ->
            acc

        Var _ ->
            acc

        StreamRef _ ->
            acc

        Break ->
            acc

        Continue ->
            acc

        GRef ref ->
            closureRef ref.key acc

        Lam lambda ->
            -- a closure body: its own function, no self key (lowerFunBody's
            -- defunKey is "" for a closure — so a saturated tail call to the
            -- ENCLOSING defun there is a cross-defun tail call, not a loop).
            paramFacts arities "" True lambda.body acc

        NoTail inner ->
            paramFacts arities self tailPos inner acc

        App app ->
            let
                ( head, args ) =
                    spine exp

                accArgs =
                    values args acc
            in
            case head of
                GRef ref ->
                    callFacts arities self tailPos ref (List.length args) accArgs

                _ ->
                    value head accArgs

        PrimApp app ->
            values app.args acc

        Let block ->
            paramFacts arities self tailPos block.body (values (letValues block.binders) acc)

        Case branch ->
            List.foldl
                (\a st -> paramFacts arities self tailPos a.body st)
                (value branch.scrutinee acc)
                branch.alts

        Con con ->
            values con.args acc

        Tup es ->
            values es acc

        RecordLit setters ->
            values (List.map Tuple.second setters) acc

        RecordGet rec _ ->
            value rec acc

        RecordUpdate update ->
            values (update.base :: List.map Tuple.second update.updates) acc

        ListLit es ->
            values es acc

        If block ->
            paramFacts arities self tailPos block.thenBranch
                (paramFacts arities self tailPos block.elseBranch (value block.cond acc))

        ShortAnd block ->
            values [ block.left, block.right ] acc

        ShortOr block ->
            values [ block.left, block.right ] acc

        NotEqual block ->
            values [ block.left, block.right ] acc

        Loop block ->
            values [ block.cond, block.body ] acc

        Unsafe node ->
            let
                accSelf =
                    case node of
                        RawCall call ->
                            if tailPos && call.sym == self then
                                { acc | selfTail = Set.insert self acc.selfTail }

                            else
                                acc

                        _ ->
                            acc
            in
            values (rawOperands node) accSelf


-- One saturated-App head.  `force` heads call the defun with ZERO args (a
-- thunk force), so no pointer crosses — they constrain nothing.
callFacts : Dict String Int -> String -> Bool -> { key : String, force : Bool } -> Int -> ParamFacts -> ParamFacts
callFacts arities self tailPos ref nargs acc =
    if ref.force then
        acc

    else
        case Dict.get ref.key arities of
            Nothing ->
                -- lowerApp rejects this ("no arity for global"); count it as a
                -- closure so the analysis can never be the looser side.
                closureRef ref.key acc

            Just n ->
                if nargs /= n then
                    -- under-/over-applied: lowerGRefValue materializes a closure
                    closureRef ref.key acc

                else if not tailPos then
                    acc

                else if ref.key == self then
                    { acc | selfTail = Set.insert self acc.selfTail }

                else
                    { acc | tailed = Set.insert ref.key acc.tailed }


closureRef : String -> ParamFacts -> ParamFacts
closureRef key acc =
    { acc | closure = Set.insert key acc.closure }


-- The reserved runtime namespace (Mid.Audit tests the same prefix; a surface
-- module named Rt is rejected at collect time by Mid.QbeModule).
isRtKey : String -> Bool
isRtKey key =
    String.startsWith "Rt." key


-- ================= THE PAYLOAD-SHAPE FACT (perf payload u2) =================
--
-- THE UNIT'S WHOLE RISK IS A WRONG HINT, AND A WRONG HINT IS A SILENT WRONG
-- PAYLOAD READ.  So the hint is not a guess about a VALUE, it is a proof about
-- the value's PRODUCER, and the proof is CLOSED-WORLD: it is computed once,
-- over every defun of the program about to be lowered, and a producer this
-- walk cannot read DENIES the hint instead of passing it.  The proof is only
-- as wide as the walk — a producer reached in a form the walk does not admit
-- (a closure value, a call through a code pointer, a taken symbol, a non-`val`
-- ABI signature, the manifest's own entry) lands in `denied`, and a defun
-- nobody calls is not proven at all.
--
-- THREE CLASSES, strongest first:
--
--   * `PFixnum` — the operand is provably an i61 FIXNUM WORD.  `mknum!(w)` is
--     the runtime's OWN assertion that `w` fits (perf payload u1: the word arm
--     shifts, round-trips and DIES by name when it does not), so reading such a
--     word is `sar tagBits` and NOTHING else — no tag test, no branch, no
--     refusal, because a fixnum is the only shape that answers.  A literal
--     inside ±2^60 is the same fact at compile time.
--   * `PNum` — the operand is provably a NUMBER: a fixnum, a code-13 boxed
--     integer (a `mknum` whose word overflowed i61), or nil.  The read is
--     fixnum -> `sar`, heap -> the body word, anything else -> 0: the `mknil`
--     arm of a conditional VALUE, and no refusal, because none of those three
--     shapes has anything to refuse.
--   * `PAny` — everything else: the ladder, refusal arm intact.
--
-- THE INTERPROCEDURAL HALF is the parameter fact, and it is what makes the
-- ALLOCATION PATH move at all: `Rt.gcAlloc`'s body reads `payload(kind, 0)` and
-- `payload(count, 0)` of its PARAMETERS, and every word-arm call site passes
-- `mknum!(..)` (perf payload u1 respelled them).  A parameter position is
-- proven only when EVERY reference to that defun in the program is a SATURATED
-- DIRECT CALL whose argument at that position is proven; the site list is the
-- closed world, and TestMain's producer-enumeration row reads it so a new
-- non-assert call site is visible rather than silently unsound.


{-| WHAT THE HINT PROVES about a payload read's operand.  See the block above. -}
type PayloadHint
    = PFixnum
    | PNum
    | PAny


{-| The facts the hint reads.  Module-wide halves are computed once (the module
seed) and carried through `Cold`; the two binder sets are per DEFUN and are
re-seeded in `lowerFunBody`. -}
type alias ShapeEnv =
    { fastPayload : Bool -- QBE_NOFASTPAYLOAD=1 -> False: every read is PAny (the byte-identical rollback)
    , numResults : Set String -- the defuns whose result is ALWAYS a number (nil included)
    , fixParams : Dict String (Set Int) -- defun key -> the param INDICES proven fixnum
    , numParams : Dict String (Set Int) -- defun key -> the param INDICES proven a number
    , fixBinders : Set Int -- THIS defun's binder ids proven fixnum
    , numBinders : Set Int -- THIS defun's binder ids proven a number
    }


{-| A literal the word arm holds as a fixnum word: ±2^60, the boundary
`storeWordCellWith` boxes outside of (`RtLayout.wordFixnumLimit`). -}
fixnumLiteral : Int -> Bool
fixnumLiteral n =
    n > 0 - RtLayout.wordFixnumLimit && n < RtLayout.wordFixnumLimit


{-| A producer that is provably a NUMBER: `mknum!`, a plain `mknum` (which may
have boxed), `mknil`, an in-range literal, a proven binder, or a call to a
defun whose every return is one of those. -}
numShaped : Set String -> Set Int -> Exp -> Bool
numShaped numResults known e =
    case e of
        Unsafe (RawMkNumAssert _) ->
            True

        Unsafe (RawMkValue mk) ->
            mk.tag == RtLayout.tagNumber || mk.tag == RtLayout.tagNil

        Lit (LNumber n) ->
            fixnumLiteral n

        Var id ->
            Set.member id known

        Unsafe (RawCall call) ->
            Set.member call.sym numResults

        _ ->
            False


{-| A producer that is provably a FIXNUM WORD — `mknum!`'s claim, or the same
fact known at compile time. -}
fixnumShaped : Set Int -> Exp -> Bool
fixnumShaped known e =
    case e of
        Unsafe (RawMkNumAssert _) ->
            True

        Lit (LNumber n) ->
            fixnumLiteral n

        Var id ->
            Set.member id known

        _ ->
            False


{-| ONE defun body, read for the three things the proof needs: every `let`
binder with its producer (in source order), every SATURATED DIRECT call, and
every OTHER reference to a defun key — the last is what denies. -}
type alias BodyScan =
    { binds : List ( Int, Exp )
    , calls : List ( String, List Exp )
    , refs : List String
    , syms : List String
    }


emptyScan : BodyScan
emptyScan =
    scanOf [] [] [] []


{-| A full record LITERAL per shape.  Spelled out rather than as a record
UPDATE of `emptyScan`: OSIER'S OWN CHECKER (which compiles this file) refuses an
update whose base is not a LOCAL — "record update base must be a local variable"
— and the emit-check found it here at the first run. -}
scanOf : List ( Int, Exp ) -> List ( String, List Exp ) -> List String -> List String -> BodyScan
scanOf binds calls refs syms =
    { binds = binds, calls = calls, refs = refs, syms = syms }


mergeScan : BodyScan -> BodyScan -> BodyScan
mergeScan a b =
    { binds = a.binds ++ b.binds
    , calls = a.calls ++ b.calls
    , refs = a.refs ++ b.refs
    , syms = a.syms ++ b.syms
    }


scanBody : Dict String Int -> Exp -> BodyScan
scanBody arities exp =
    let
        value e =
            scanBody arities e

        values es =
            List.foldl (\e acc -> mergeScan acc (value e)) emptyScan es

        bindersOf bs =
            List.foldl
                (\b acc ->
                    case b of
                        LetBind lb ->
                            mergeScan (mergeScan acc (value lb.value))
                                (scanOf [ ( lb.binder.id, lb.value ) ] [] [] [])

                        LetDestruct ld ->
                            mergeScan acc (value ld.value)
                )
                emptyScan
                bs

        unsafeScan node =
            let
                own =
                    case node of
                        RawCall call ->
                            if Dict.get call.sym arities == Just (List.length call.args) then
                                scanOf [] [ ( call.sym, call.args ) ] [] []

                            else
                                scanOf [] [] [ call.sym ] []

                        RawCallRaw call ->
                            scanOf [] [] [ call.sym ] []

                        RawCallExtern call ->
                            scanOf [] [] [ call.sym ] []

                        RawTailCall tc ->
                            case tc.target of
                                TailKey k ->
                                    if Dict.get k arities == Just (List.length tc.args) then
                                        scanOf [] [ ( k, tc.args ) ] [] []

                                    else
                                        scanOf [] [] [ k ] []

                                TailSym s ->
                                    scanOf [] [] [ s ] []

                        RawCallAgg call ->
                            case call.fn of
                                GRef ref ->
                                    scanOf [] [] [ ref.key ] []

                                _ ->
                                    emptyScan

                        RawSym s ->
                            scanOf [] [] [] [ s ]

                        _ ->
                            emptyScan
            in
            mergeScan own (values (rawOperands node))
    in
    case exp of
        Lit _ ->
            emptyScan

        Var _ ->
            emptyScan

        StreamRef _ ->
            emptyScan

        Break ->
            emptyScan

        Continue ->
            emptyScan

        GRef ref ->
            scanOf [] [] [ ref.key ] []

        Lam lambda ->
            scanBody arities lambda.body

        NoTail inner ->
            value inner

        App app ->
            let
                ( head, args ) =
                    spine exp
            in
            case head of
                GRef ref ->
                    let
                        argsScan =
                            values args
                    in
                    if ref.force || Dict.get ref.key arities /= Just (List.length args) then
                        mergeScan argsScan (scanOf [] [] [ ref.key ] [])

                    else
                        mergeScan argsScan (scanOf [] [ ( ref.key, args ) ] [] [])

                _ ->
                    mergeScan (value head) (values args)

        PrimApp app ->
            values app.args

        Let block ->
            mergeScan (bindersOf block.binders) (value block.body)

        Case branch ->
            mergeScan (value branch.scrutinee)
                (List.foldl (\a acc -> mergeScan acc (value a.body)) emptyScan branch.alts)

        Con con ->
            values con.args

        Tup es ->
            values es

        RecordLit setters ->
            values (List.map Tuple.second setters)

        RecordGet rec _ ->
            value rec

        RecordUpdate update ->
            values (update.base :: List.map Tuple.second update.updates)

        ListLit es ->
            values es

        If block ->
            values [ block.cond, block.thenBranch, block.elseBranch ]

        ShortAnd block ->
            values [ block.left, block.right ]

        ShortOr block ->
            values [ block.left, block.right ]

        NotEqual block ->
            values [ block.left, block.right ]

        Loop block ->
            values [ block.cond, block.body ]

        Unsafe node ->
            unsafeScan node


{-| THE BINDER CLASSES of one body, from its `let` binders alone.  LEFT TO
RIGHT, and that is the whole closure: this language's `let` is SEQUENTIAL (a
later binder sees an earlier one), so one fold sees every alias chain.  The
seed carries the params already proven. -}
binderClasses : Set Int -> Set Int -> Set String -> BodyScan -> { fix : Set Int, num : Set Int }
binderClasses seedFix seedNum numResults scan =
    List.foldl
        (\( id, v ) acc ->
            if fixnumShaped acc.fix v then
                { fix = Set.insert id acc.fix, num = Set.insert id acc.num }

            else if numShaped numResults acc.num v then
                { fix = acc.fix, num = Set.insert id acc.num }

            else
                acc
        )
        { fix = seedFix, num = seedNum }
        scan.binds


{-| Every defun whose RESULT is always a number (nil included).  A fixpoint,
because a defun's tail can be a call to another defun. -}
numResultKeys : List ( String, Lambda ) -> Set String
numResultKeys lams =
    let
        iterate known =
            let
                next =
                    List.foldl
                        (\( k, lambda ) acc ->
                            if Set.member k acc then
                                acc

                            else if tailNum known lambda.body then
                                Set.insert k acc

                            else
                                acc
                        )
                        known
                        lams
            in
            if next == known then
                known

            else
                iterate next
    in
    iterate Set.empty


tailNum : Set String -> Exp -> Bool
tailNum known e =
    case e of
        NoTail inner ->
            tailNum known inner

        Let block ->
            tailNum known block.body

        If block ->
            tailNum known block.thenBranch && tailNum known block.elseBranch

        Lit (LNumber n) ->
            fixnumLiteral n

        Unsafe node ->
            case node of
                RawMkNumAssert _ ->
                    True

                RawMkValue mk ->
                    mk.tag == RtLayout.tagNumber || mk.tag == RtLayout.tagNil

                RawCall call ->
                    Set.member call.sym known

                _ ->
                    False

        _ ->
            False


{-| The binder ids a lambda's proven parameter INDICES name. -}
provenIds : Lambda -> Set Int -> Set Int
provenIds lambda positions =
    Set.fromList
        (List.filterMap
            (\( i, p ) ->
                if Set.member i positions then
                    Just p.id

                else
                    Nothing
            )
            (List.indexedMap Tuple.pair lambda.params)
        )


{-| ONE call site's argument at position `i`, read in the CALLER's context:
a proven binder, a proven caller param, or a producer the class admits
outright. -}
siteArgOk :
    ({ fix : Set Int, num : Set Int } -> Set Int)
    -> (Set Int -> Exp -> Bool)
    -> Set String
    -> Dict String Int
    -> Dict String (Set Int)
    -> String
    -> Lambda
    -> Int
    -> List Exp
    -> Bool
siteArgOk sel shaped numResults arities proven caller lambda i args =
    case List.head (List.drop i args) of
        Nothing ->
            False

        Just a ->
            let
                callerPositions =
                    Maybe.withDefault Set.empty (Dict.get caller proven)

                classes =
                    binderClasses (provenIds lambda callerPositions) (provenIds lambda callerPositions)
                        numResults
                        (scanBody arities lambda.body)

                known =
                    sel classes
            in
            if shaped known a then
                True

            else
                case a of
                    Var id ->
                        case Dict.get id (Dict.fromList (List.indexedMap (\j p -> ( p.id, j )) lambda.params)) of
                            Just j ->
                                Set.member j callerPositions

                            Nothing ->
                                False

                    _ ->
                        False


{-| THE PARAMETER FIXPOINT.  `sites` is keyed by CALLEE and holds
`(caller, args)` per call, so "every call site passes a proven argument at
position i" is one `List.all`.  Positions are only ever ADDED, so the iteration
is monotone and terminates. -}
paramPositions :
    List ( String, Lambda )
    -> Dict String Int
    -> Set String
    -> Set String
    -> Dict String (List ( String, List Exp ))
    -> { fix : Dict String (Set Int), num : Dict String (Set Int) }
paramPositions lams arities numResults denied sites =
    let
        lamMap =
            Dict.fromList lams

        step proven sel shaped =
            Dict.foldl
                (\key siteList acc ->
                    if Set.member key denied then
                        acc

                    else
                        case Dict.get key arities of
                            Nothing ->
                                acc

                            Just n ->
                                let
                                    good =
                                        List.filter
                                            (\i ->
                                                List.all
                                                    (\( caller, args ) ->
                                                        case Dict.get caller lamMap of
                                                            Just lambda ->
                                                                siteArgOk sel shaped numResults arities acc caller lambda i args

                                                            Nothing ->
                                                                False
                                                    )
                                                    siteList
                                            )
                                            (List.range 0 (n - 1))
                                in
                                Dict.insert key
                                    (Set.union (Set.fromList good)
                                        (Maybe.withDefault Set.empty (Dict.get key acc))
                                    )
                                    acc
                )
                proven
                sites

        fixpoint proven sel shaped =
            let
                next =
                    step proven sel shaped
            in
            if next == proven then
                proven

            else
                fixpoint next sel shaped
    in
    { fix = fixpoint Dict.empty .fix fixnumShaped
    , num = fixpoint Dict.empty .num (numShaped numResults)
    }


{-| THE MODULE-WIDE FACTS, computed once at the module seed. -}
shapeEnv : Bool -> Dict String Defun -> Dict String Int -> Dict String (List Int) -> String -> ShapeEnv
shapeEnv fastPayload defuns arities abi entryKey =
    let
        lams =
            List.filterMap
                (\( k, d ) ->
                    case d.value of
                        Lam lambda ->
                            Just ( k, lambda )

                        _ ->
                            Nothing
                )
                (Dict.toList defuns)

        numResults =
            numResultKeys lams

        scans =
            List.map (\( k, lambda ) -> ( k, scanBody arities lambda.body )) lams

        sites =
            List.foldl
                (\( k, scan ) acc ->
                    List.foldl
                        (\( c, args ) a ->
                            Dict.update c (\old -> Just (( k, args ) :: Maybe.withDefault [] old)) a
                        )
                        acc
                        scan.calls
                )
                Dict.empty
                scans

        syms =
            List.concatMap (\( _, scan ) -> scan.syms) scans

        denied =
            Set.fromList
                (List.filterMap
                    (\( k, scan ) ->
                        if List.any (\s -> s == "q_" ++ mangle k) syms then
                            Just k

                        else
                            Nothing
                    )
                    scans
                    ++ [ entryKey ]
                    ++ Dict.keys abi
                    ++ List.filterMap
                        (\r ->
                            if Dict.member r arities then
                                Just r

                            else
                                Nothing
                        )
                        (List.concatMap (\( _, scan ) -> scan.refs) scans)
                )

        positions =
            paramPositions lams arities numResults denied sites
    in
    { fastPayload = fastPayload
    , numResults = numResults
    , fixParams = positions.fix
    , numParams = positions.num
    , fixBinders = Set.empty
    , numBinders = Set.empty
    }


{-| THE HINT at a payload site.  `PAny` whenever the closed-world fact above
cannot read the operand, and `PAny` EVERYWHERE under `QBE_NOFASTPAYLOAD` (the
rollback: the word-arm emit is then byte-identical to the base tree's). -}
payloadHint : Exp -> S -> PayloadHint
payloadHint value s =
    if not s.c.shape.fastPayload then
        PAny

    else
        case value of
            Var id ->
                if Set.member id s.c.shape.fixBinders then
                    PFixnum

                else if Set.member id s.c.shape.numBinders then
                    PNum

                else
                    PAny

            Unsafe (RawMkNumAssert _) ->
                PFixnum

            Lit (LNumber n) ->
                if fixnumLiteral n then
                    PFixnum

                else
                    PAny

            If block ->
                if numShaped s.c.shape.numResults s.c.shape.numBinders block.thenBranch && numShaped s.c.shape.numResults s.c.shape.numBinders block.elseBranch then
                    PNum

                else
                    PAny

            _ ->
                PAny


{-| The per-defun re-seed as a full record LITERAL (see `scanOf`'s note: Osier's
checker refuses an update whose base is a lambda-bound parameter). -}
shapeEnvOf : ShapeEnv -> Set Int -> Set Int -> ShapeEnv
shapeEnvOf env fixBinders numBinders =
    { fastPayload = env.fastPayload
    , numResults = env.numResults
    , fixParams = env.fixParams
    , numParams = env.numParams
    , fixBinders = fixBinders
    , numBinders = numBinders
    }


{-| THE PER-DEFUN RE-SEED of the shape facts: this body's `let` binders,
plus the params planted for it — and NOTHING for a closure body, whose params
are applied through `rt_apply` with values nobody here can read (its `key` is
still the ENCLOSING defun's, whose proven positions are a different id space). -}
shapeFor : Dict String Int -> ShapeEnv -> Bool -> Lambda -> String -> ShapeEnv
shapeFor arities env entry lambda key =
    if not env.fastPayload then
        shapeEnvOf env Set.empty Set.empty

    else
        let
            provenFor dict =
                if entry then
                    Maybe.withDefault Set.empty (Dict.get key dict)

                else
                    Set.empty

            classes =
                binderClasses (provenIds lambda (provenFor env.fixParams))
                    (provenIds lambda (provenFor env.numParams))
                    env.numResults
                    (scanBody arities lambda.body)
        in
        shapeEnvOf env classes.fix classes.num


{-| The prim names a defun's lowering will CALL — the used-prim census the Rt
seeding reads.  This is the ONE place a desugar must be declared, and the
seats below are wired so it cannot drift:

  * every CONSTRUCT arm walks the SAME builder function `lowerVal` calls
    (buildTuple / buildRecord / buildRecordGet / buildRecordUpdate /
    buildList), so "what the census sees" IS "what the lowering emits" — not
    a restatement of it;
  * the two arms with no builder (alt/binder PATHS, and the match TESTS) run
    through `pathPrims` / `matchPrims`, one function per seat;
  * anything the census still misses is caught at the call site by
    `midPrimRoute`'s SEED GUARD, which fails the COMPILE naming the prim
    instead of emitting a call to a defun this compile will not emit.

The step-5 review (handoff osier-midrt-review) is why: the restated lists
were wrong in SIX of the seven seats — a tuple seeded `@p` and missed `cons`,
a record literal missed `emptylist`, a record get missed `assoc`+`snd`, and
BOTH pattern seats (case alt binds, let-destructure binds) missed `assoc`+
`snd` while BOTH match seats (MTagEq/MLitEq -> lowerEqMatch) missed `=`.
Each one built a binary that failed to LINK on an undefined `q_Rt_*`.
-}
calledPrims : Bool -> Exp -> Set.Set String
calledPrims rec exp =
    let
        go : Exp -> Set.Set String
        go e =
            case e of
                Lit _ ->
                    Set.empty

                Var _ ->
                    Set.empty

                GRef _ ->
                    Set.empty

                StreamRef { varName } ->
                    -- Materializing a stream's NAME and calling the `value` prim on
                    -- it (lowerVal's StreamRef arm) IS a prim call — the census must
                    -- mirror it (step 5's hand-off #2: this function mirrors every
                    -- desugar that calls a prim).  `value` has no Mid impl today, so
                    -- this seeds nothing yet — but a future Mid `value` port must
                    -- not find its desugar missing here.
                    Set.insert "value" (go (Lit (LString varName)))

                Lam lambda ->
                    go lambda.body

                NoTail inner ->
                    go inner

                App app ->
                    List.foldl (\arg acc -> Set.union acc (go arg)) (go app.fn) app.args

                PrimApp app ->
                    List.foldl (\arg acc -> Set.union acc (go arg)) (Set.singleton app.prim) app.args

                Let block ->
                    List.foldl
                        (\val acc -> Set.union acc (go val))
                        (List.foldl
                            (\b acc -> Set.union acc (letBinderPrims rec b))
                            (go block.body)
                            block.binders
                        )
                        (letValues block.binders)

                Case branch ->
                    List.foldl
                        (\a acc -> Set.union acc (altPrims rec a))
                        (go branch.scrutinee)
                        branch.alts

                Con con ->
                    List.foldl (\arg acc -> Set.union acc (go arg)) Set.empty con.args

                Tup es ->
                    -- (a, b) lowers through lowerTup -> buildTuple, which is a CONS
                    -- chain (`@p` is NOT what a surface tuple compiles to).
                    go (buildTuple es)

                RecordLit setters ->
                    if rec then
                        if hasDuplicateLabels setters then
                            -- scoped labels: the lowering takes the CHAIN route
                            -- (buildRecord); the census must mirror it.
                            go (buildRecord setters)

                        else
                            -- positional build: the VALUES' prims only; {}
                            -- keeps the emptylist route.
                            List.foldl
                                (\p acc -> Set.union acc (go (Tuple.second p)))
                                (if List.isEmpty (recordFields setters) then
                                    Set.singleton "emptylist"

                                 else
                                    Set.empty
                                )
                                setters

                    else
                        go (buildRecord setters)

                RecordGet recExpr field ->
                    if rec then
                        -- tag test: walk (recGet) + chain (snd/assoc).  recGet
                        -- is seeded even where the positional arm fires (a
                        -- closed row still carries the walk as the defensive
                        -- else) — over-seeding dead code, never a missing seed.
                        Set.union (Set.fromList [ "snd", "assoc", "recGet" ]) (go recExpr)

                    else
                        go (buildRecordGet recExpr field)

                RecordUpdate update ->
                    if rec then
                        -- tag test: walk (recInsert, the insert-or-update) +
                        -- chain (cons/@p prepend — the host-built fallback;
                        -- not assoc/snd, which is the READ route).  recInsert
                        -- is seeded even where the positional arm fires
                        -- (defensive else) — over-seeding, never a miss.
                        Set.union
                            (Set.fromList [ "cons", "@p", "recInsert" ])
                            (Set.union
                                (go update.base)
                                (List.foldl (\p acc -> Set.union acc (go (Tuple.second p))) Set.empty update.updates)
                            )

                    else
                        go (buildRecordUpdate update)

                ListLit es ->
                    -- [a, b] = cons a (cons b (emptylist)) (buildList).
                    go (buildList es)

                If block ->
                    List.foldl (\sub acc -> Set.union acc (go sub))
                        Set.empty
                        [ block.cond, block.thenBranch, block.elseBranch ]

                ShortAnd block ->
                    Set.union (go block.left) (go block.right)

                ShortOr block ->
                    Set.union (go block.left) (go block.right)

                NotEqual block ->
                    -- `lowerNotEqual` is `lowerNumEq` + a negated Boolean, and
                    -- `lowerNumEq`'s GENERIC tail calls `rtPrimSlots "="` —
                    -- which is the tail every operand pair takes except two
                    -- proven Ints (or two proven Floats).  So `=` must be
                    -- seeded here or the call site has no `Rt.=` to link
                    -- against.  MEASURED (perf word-arm-arith): without this
                    -- arm `if "a" /= "b" then ..` REFUSED TO COMPILE on the
                    -- VAL arm too, with the seed guard's own message — a
                    -- latent census miss this unit's `=` port surfaced, not a
                    -- word-arm problem.  Over-seeding the proven-Int case (where
                    -- the fast path emits no call) is the convention this
                    -- function already states at RecordGet.
                    Set.union (Set.singleton "=") (Set.union (go block.left) (go block.right))

                Loop block ->
                    Set.union (go block.cond) (go block.body)

                Break ->
                    Set.empty

                Continue ->
                    Set.empty

                Unsafe _ ->
                    Set.empty
    in
    go exp


{-| The prims one case alt stages ON TOP of its body: its pattern TESTS
(lowerMatchTests -> lowerMatch: MTagEq/MLitEq run the REAL `=` via
lowerEqMatch) and its pattern BINDS (lowerBinds -> lowerPath: a VField bind
runs assoc then snd — or recGet under E).  The census walked only `alt.body`
until the step-5 review; both seats were missing.
-}
altPrims : Bool -> Alt -> Set.Set String
altPrims rec alt =
    Set.union (calledPrims rec alt.body)
        (Set.union (matchPrims alt.matches) (pathPrims rec (List.map Tuple.second alt.binds)))


{-| Same two seats for a `let` destructure (lowerLetDestruct calls the same
lowerMatchTests / lowerBinds).
-}
letBinderPrims : Bool -> LetBinder -> Set.Set String
letBinderPrims rec b =
    case b of
        LetBind _ ->
            Set.empty

        LetDestruct d ->
            Set.union (matchPrims d.matches) (pathPrims rec (List.map Tuple.second d.binds))


{-| lowerMatch's own prim calls: the tag tests (MCons/MEmpty/MVector) are
inline loads, but MTagEq and MLitEq run the `=` prim (Lower.elm's lowerEqMatch).
-}
matchPrims : List Match -> Set.Set String
matchPrims matches =
    List.foldl
        (\m acc ->
            case m of
                MTagEq _ _ ->
                    Set.insert "=" acc

                MLitEq _ _ ->
                    Set.insert "=" acc

                MCons _ ->
                    acc

                MEmpty _ ->
                    acc

                MVector _ ->
                    acc
        )
        Set.empty
        matches


{-| lowerPath's prim calls: VPath is a pure pointer chase; VField is
`snd (assoc (sym field) rec)` — or `recGet` under E (the tag-14 walk).
-}
pathPrims : Bool -> List ValuePath -> Set.Set String
pathPrims rec paths =
    List.foldl
        (\p acc ->
            case p of
                VPath _ ->
                    acc

                VField _ _ ->
                    if rec then
                        Set.insert "recGet" (Set.insert "snd" (Set.insert "assoc" acc))

                    else
                        Set.insert "snd" (Set.insert "assoc" acc)
        )
        Set.empty
        paths


letValues : List LetBinder -> List Exp
letValues binders =
    List.filterMap
        (\b ->
            case b of
                LetBind bind ->
                    Just bind.value

                LetDestruct d ->
                    Just d.value
        )
        binders



-- ============================ DEFUN LOWERING ============================


lowerDefun : MidRt.Runtime -> Defun -> S -> Result String S
lowerDefun runtime defun sOuter =
    case defun.value of
        Lam lambda ->
            let
                qname =
                    "q_" ++ mangle defun.key

                -- THE Rt ABI (osier-midabi + stage 6 U2 raw-word): every
                -- Rt.* defun lowers with one of four conventions — the
                -- raw-word ABI for MidRt.rawAbi keys (Rt.die/Rt.halt here,
                -- the driver/ABI family in U3-U5); otherwise the lean ABI
                -- (3 pointer params + count, direct :val return) with a
                -- frame ONLY when the body can reach a GC safepoint
                -- (rt.allocating, the classification that owns the fact —
                -- threaded from the once-per-process Mid.Rt.load record,
                -- M1); otherwise the generic closure ABI (surface defuns,
                -- and the whole Rt program when QBE_NORTLEAN=1 restores the
                -- fat shape for a bisect).
                rt =
                    -- B6: the WORD ABI is now derived from the SIGNATURE
                    -- (`Mid.Rt.abiTable` — a key is in the table iff its
                    -- declared params and result are all word-class, OR it is
                    -- a declared Mid.Rt.rawAbi key, which the table merges as
                    -- an OVERRIDE).  Membership REPLACES the old
                    -- `Set.member defun.key MidRt.rawAbi` test, so the nine
                    -- all-word runtime keys classify byte-identically and the
                    -- four aggregate-return ones stay word-ABI by the merge.
                    if Dict.member defun.key runtime.abi then
                        RtRawWord

                    else if sOuter.c.rtLean && isRtKey defun.key then
                        if Set.member defun.key runtime.allocating then
                            RtLeanRooted

                        else
                            RtLeanFree

                    else
                        RtGeneric
            in
            if List.length lambda.params > sOuter.c.layout.maxArity then
                Err ("qbe: defun " ++ defun.key ++ " has arity > " ++ String.fromInt sOuter.c.layout.maxArity ++ " (rt_callN table limit)")

            else if wordArm sOuter then
                -- perf VR3b2: the per-defun belt to the per-site braces — see
                -- `wordArmUnported`.  A defun containing a construct the arm
                -- has not ported is refused BEFORE its body walk, so a site
                -- missing its own gate cannot be reached.
                case wordArmUnported lambda.body of
                    Just what ->
                        Err (wordArmUnsupported what)

                    Nothing ->
                        lowerFunBody True defun.key qname lambda [] rt sOuter
                            |> Result.map
                                (\( pending, sInner ) ->
                                    mergeClosureResult pending sInner sOuter

                                )

            else
                lowerFunBody True defun.key qname lambda [] rt sOuter
                    |> Result.map
                        (\( pending, sInner ) ->
                            mergeClosureResult pending sInner sOuter

                        )

        _ ->
            Err ("qbe: defun " ++ defun.key ++ " has a non-Lambda value (corrupt Mid tree)")



-- ============================ FUNCTION BODY ============================
-- Frame layout: slot 0 is the RESULT, then params, then captures, then temps.
-- U3b deleted the second result slot: slot 1 used to hold the `.tail` metadata
-- (kind/f/e/args/arity — the second half of the 80-byte `:ret` return), so a
-- frame's result area was `slotBase = 2`.  On the VALUE arm the result is
-- `:val` — one slot — so `slotBase` is 1 and every later slot moves down one.
-- It stays 2 on the WORD arm, whose frozen `:ret` return shape still has a
-- kind word (AREA 6; see `closureRetClass`).
-- Blocks: @start (prologue; jump @body), @body (loop head for self-tail),
-- ... interior ..., @ret (rt_frame_leave; ret %s0 — returns slot 0).
--
-- THE Rt LEAN ARM (osier-midabi): when `rt` is Just _ the SAME slot layout
-- addresses off a DIFFERENT base (the function's signature, return type and
-- @ret block all switch — see lowerFunBody's body): the generic-ABI
-- machinery (slot defs, param blits, Var reads, dest slot 0) is reused
-- verbatim, which is what keeps the lean callee a small delta rather than a
-- second lowering.


{-| THE FRAME-FREE ROOT REFUSE (mid-c correctness, unit B).

A defun that takes the `PAlloc` shape — `proKind` is `PAlloc`, i.e. the lean and
the raw-word ABIs — gets a plain `alloc8` scratch block that is NEVER linked
into the root chain and NEVER scanned (see `Pro`'s note and the emit site's
`PAlloc`/`PFrame` split).  That is sound exactly while no slot is live across a
safepoint, which is what the LINEAR tier (`Liveness.frameFree`) answers and why
a defun that cannot allocate at all becomes `PLeaf`.

A defun that CAN allocate therefore keeps the frame-free shape only if its
per-safepoint live sets are EMPTY: any slot live across an allocating call is a
copy the collector will not update — a stale pointer after a moving collection,
silently, and only when a collection happens to run.

SO THE CHECK IS ON THE LIVE SET, never on "the defun allocates": an
allocation-capable defun whose slots are all dead at every safepoint (`Rt.halt`,
the `Rt.boxInt`-shaped seats) stays frame-free and its emit is unchanged.  The
`PFrame` classes are untouched — they carry the per-safepoint maps already.

The oracle is `Liveness.analyze` — the SAME module and the SAME options record
the frame decision above reads, so the two tiers cannot drift.  The predicate is
`allAcrossEmpty` (a slot live ACROSS the call, i.e. live-in ∩ live-out), NOT
`allSitesEmpty` (live-in): live-in includes the call's OWN argument slots, which
the lean ABIs stage in the frame and pass by address, so keying on it refuses
`Rt.die` on `mknum(msg)`/`mknum(0)` — slots the call consumes — and moves the
whole corpus.  MEASURED, both ways, on the corpus (see `Site`'s note).
`allAcrossEmpty` is False for a `NotComputed` analysis BY CONSTRUCTION (a
fixpoint that did not converge must not read as "nothing survives the call"), so
a failed analysis refuses too.

`retBytes` is the RESULT AREA's width, and it is 0 when the result does not live
in slot 0: a rawAbi word (or `d`) result is returned in a register / the
float-ret slot, so `@ret` never reads slot 0 and folding slot 0 into the edge
into `@ret` would make it live everywhere the body never defines it — i.e.
every safepoint in every such defun, which is a refuse of the whole class
instead of the hazard.

THE RUNTIME'S OWN PALLOC DEFUNS: ROOTED, NOT REFUSED (mid-c F3).  The `Rt.*`
namespace keeps its exemption from the REFUSAL — a runtime seat is the runtime
lane's code, and a `.mid`-surface error message about it would be the wrong
lane's — but it is NOT exempt from the FRAME CLASS any more.  The same
`allAcrossEmpty` answer that refuses a surface defun returns `PFrame` for an Rt
key, so a runtime defun with a slot live across a safepoint owns a rooted,
scanned frame and the hazard class is closed at the root instead of being
documented as a known wrong answer.

MEASURED (F3, over the whole corpus, one probe per emitted group): 17 Rt
keys had a non-empty across set — `Rt.main` (slots 66/67 across the
`Rt.boxInt` that stages the next `argvInstall` argument, and 124 across the
one after it: the sites the Fix-B note names at slots 55/56 before this
revision's slot renumbering), `Rt.applyTailGo` (slot 3, the closure `f`,
across `Rt.boxInt`), `Rt.apply`, `Rt.cStrEq`, the six lean allocation seats,
the census seats, and `Rt.gcGrow`/`gcClearClasses`/`gcNumOut`/`hostDirIsDir`.
`Rt.address->` is NOT among them: its body has no allocation-capable call at
all (`Computed []` — it escapes its own slot addresses and nothing else), so
it has no safepoint to be live across.

MID-C F12 CLOSED THE OVER-APPROXIMATION F3 RECORDED.  Thirteen of the 17 were
`rt_glob_addr`/`memset`/`write` sites — calls that cannot collect — because the
P5 `noCollect` set held `free` only.  `libcNoCollect` now holds the whole
classified non-collecting class (runtime.mid's 44 externs, the 8 libc symbols
the runtime rawcalls without a declaration, and the generated `rt_glob_addr`
accessor), so the across-set census is MEASURED (same probe, same 196 groups,
both arms) at 4 word-arm keys / 0 val-arm keys: the six lean seats, the census
seats, `gcGrow`/`gcClearClasses`/`gcNumOut`/`hostDirIsDir` are FRAME-FREE
again, and the four that keep a rooted frame are exactly the ones whose site
is the REAL seat `Rt.boxInt` (`Rt.main`, `Rt.apply`, `Rt.applyTailGo`,
`Rt.cStrEq`).  The soundness argument and its one failure mode are stated at
`libcNoCollect`; it is the reason the `.mid`-surface refuse moved for no
fixture (every refusal row's safepoint is a real seat call).

A defun whose `PFrame` comes from THIS analysis becomes framed only after its
body was lowered, so it cannot have spelled the `tailcall` exit the DSL demands
of a framed body (that guard reads the STATIC class — `pooledFrame`).
`rootTailCallSites` inserts the exit at every `tailcall` of exactly those
bodies.  MEASURED: `Rt.applyTailGo` (two tcalls) is the only one today;
`Rt.apply-tail`, whose tcalls are the same shape, has an EMPTY across set and
keeps its frame-free protocol.
-}
pallocSlotRefusal :
    { key : String
    , proKind : Pro
    , leaf : Bool
    , retInSlot0 : Bool
    , ptrReadCallees : Set String
    , valParams : Dict String (List Bool)
    , structRef : Dict String Bool
    , structParam : Dict String (List String)
    , structUnrooted : Dict String Bool
    }
    -> S
    -> Result String Pro
pallocSlotRefusal opts s =
    if opts.leaf || opts.proKind /= PAlloc then
        Ok opts.proKind

    else
        let
            analysis =
                Liveness.analyze
                    { retBytes =
                        if opts.retInSlot0 then
                            s.c.layout.valSizeBytes

                        else
                            0
                    , nslots = s.slot
                    , noCollect = s.c.noCollect
                    , layout = s.c.layout
                    }
                    (List.reverse s.blocks)

            -- THE ONE ANSWER THE CLASS AND THE REFUSE BOTH READ (F3): a defun
            -- with a slot live ACROSS a safepoint must own a rooted frame, so
            -- this is the frame-class key as well as the refusal's.  `NotComputed`
            -- is "not empty" here (`allAcrossEmpty` is False for it), so a
            -- failed analysis roots the frame: fail closed.
            acrossEmpty =
                Liveness.allAcrossEmpty analysis
        in
        if isRtKey opts.key then
            -- THE RUNTIME'S OWN SEAT (F3): the analysis's answer is the CLASS,
            -- not a refusal — `PFrame` when something is live across a
            -- safepoint, `PAlloc` (unchanged) when nothing is.
            Ok
                (if acrossEmpty then
                    opts.proKind

                 else
                    PFrame
                )

        else
            let
                staged =
                    Liveness.ptrReadStaged { callees = opts.ptrReadCallees, valParams = opts.valParams } analysis
            in
            -- F2b FIRST: the entry copy exists before the body runs, so it is the
            -- earlier cause when a defun trips both rules; the slot rules below
            -- are about what the body does with its OWN slots.
            case structCopyRefusal opts analysis of
                Just msg ->
                    Err msg

                Nothing ->
                    if not acrossEmpty then
                        Err (pallocSlotMessage opts.key analysis)

                    else if not (List.isEmpty staged) then
                        Err (pallocStagedMessage s opts.key staged)

                    else
                        Ok opts.proKind


{-| (mid-c F2b, NARROWED BY G2) THE STRUCT-PARAM ENTRY-COPY REFUSE.

A `.mid` defun that takes a struct parameter BY VALUE lowers with the WORD ABI
(Check's J11 admits a struct parameter only in an all-word signature, and
`abiTable` derives the ABI from the signature), so `proKind` is `PAlloc` — and
`structParamCopies` copies the incoming struct into an `alloc8` block.  That
block is (i) OUTSIDE the frame's rooted slot range and (ii) INVISIBLE to
`Liveness.analyze`, whose `slotOf` resolves only `f + k` addresses.  So no
safepoint in the callee can be shown to be safe for it: any REFERENCE the copy
holds is a stale pointer after the first collection, silently.

G2 ANSWERED THE ORDINARY SHAPE, SO THE RULE IS NOW THE FALLBACK.  The prologue
REGISTERS every `val`-class field word of the copy as a kind-1 registry root
(`Rt.rootPushValue`, Mid.Rt.structParamRoots) after the copy and pops the depth
back at every exit (`Rt.rootPopTo`), so a struct whose reference words are
ORDINARY FIELDS needs no refuse at all: the frame-free block stays unscanned
and its reference words move with the value those roots name.  What is left
here is the shape that rooting cannot cover — a reference inside a UNION BLOCK
(one word shared by members of different classes, so the word can hold a RAW
`word` at run time and registering it would make the walker read that raw word
as a heap pointer: the F13 poison class one level down), or a struct whose
layout the checker rejects.  `structUnrooted` is that table, computed beside
the word table from the SAME `Check.structFields` layout.

MEASURED (w380, both arms, the shipping DEFAULT heap; `tools/qbe/qbe-mk.sh`):
`struct S { v : val; n : word; }`, callee `val junk = call churn(mknum(300000));
return payload(s.v, 0);` — the binary answers 0 at the default and 16 MB heaps
(`midgc: scavenge s=1 copied=64 bodies=1`) and 1 at 2048 MB on the SAME source.
Controls: a word-only struct prints 3 everywhere, a fixnum in the `val` field 41
everywhere, and the SAME `val`-carrying struct with NO allocating call 1
everywhere — so the conjunct this rule needs is exactly "may hold a reference"
AND "can reach a safepoint".

THE TWO CONJUNCTS, and why neither alone will do:
  * `structRef` says the struct's FIELDS may hold a reference (from the `.mid`
    AST's `StructDecl`s, Mid.Rt.structRefTable).  Without it every struct
    parameter would refuse, reddening the measured-SAFE word-only hand-off
    (`B6 STRUCT PARAM` rows, `Wsum.add`).
  * `allocSiteExists` says the body can reach a GC safepoint at all.  Without
    it a churn-free callee — measured CORRECT — would be refused.
The caller's frame class is NOT part of the key: MEASURED, a ROOTED (val-ABI)
caller still reads 0, because the stale copy is the CALLEE's.

SCOPE: `.mid` surface only (the `isRtKey` early return in `pallocSlotRefusal`),
the same lane the two slot rules cover.  Both ARMS are covered — unlike the
door-2 pointer-read rule, `proKind` is `PAlloc` on the word arm too and the
hazard reproduces there — so this check is arm-blind by construction.

F13 — WHY THE COPY CANNOT SIMPLY MOVE INTO THE FRAME'S SLOTS (MEASURED, w482,
the design this rule's successor has to answer).  The plan was: reserve `width`
slots per struct parameter, copy the words into them, bind the binder to the
slot address `%s<slot>` (so `Liveness.analyze` sees the range and roots the
defun), and let the rooted frame's scan keep the copy fresh.  Every piece of
that works — the emit is `%f =l alloc8 104` + `add %f, 24` + the chain link +
`storel %cv0_k, %s<1+k>` + `storel 9, %lp` (a live bump covering the copy), the
defun is `PFrame`, and `slotOf` resolves `add %s<slot>, %t0` because `uses` for
`Bin` unions both operands — and the reproducer still DIES, because the SCAN is
the wrong shape:

  * A `.mid` struct's storage is a MIXED block, not a Value array.  `struct
    S { v : val; n : word; }` is 6 words (`Check.sizeofStruct`): a `val` field
    is 5 words inline (word 0 is the arm's Value word, words 1..4 are padding —
    `Wsum.mid`'s own header says "a `val` field is 5") and `n` is at byte 40 as
    a RAW word (`o.n = 7` emits `storel 7`).
  * The word arm's frame walk scans EVERY slot in the live prefix as a Value
    (`Rt.gcScavRoots`: `gcScavValueArray(f + 24, wload(f, 0))`), and
    `Rt.gcScavValue` decides by the low three bits: `tag == 1` is a heap word
    (relocated and re-tagged), `tag == 7` is the FORWARDED-YOUNG POISON
    sentinel, everything else is an immediate.
  * MEASURED, same source, same binary shape, ONE constant different:
    `o.n = 7` → `qbe-rt: midgc: scavenge read a POISONED (forwarded young)
    body` (rc 1) at `QBE_HEAP_MB=16`; `o.n = 1`, `= 0` and `= 8` → `1` (the
    correct answer) at the same heap.  So a raw `word` field in a scanned slot
    is read as a Value, and 7 is literally the poison sentinel.

RETIRED — DO NOT RE-TRY THE SLOT COPY (mid-c scan-map).  A PER-WORD scan map
(the frame's `{live, next, wm}` header has none, and `live` is a contiguous
prefix, so a raw word between two Value words cannot be skipped) WAS the copy-in-
slots design's prerequisite, and both write surfaces that needed the job done
now do it WITHOUT one: G2 registers a struct PARAMETER copy's val-class words
individually, and mid-c's scan-map unit does the same for a struct LOCAL at its
declaration (with the block zeroed first, so a push never registers garbage).
Both were evaluated against the alternatives — a frame-header bitmap, a
per-alloca class map as a new registry kind — and declined for the write surface
they cost, not deferred; the per-word map buys nothing the individual roots do
not.  MEASURED while choosing the root
KIND: the plan named `Rt.rootPushPtr` (kind 0), whose walker passes the slot's
word to `Rt.gcScavPtr` as a RAW pointer and whose own note calls it "a one-word
pointer variable".  A `.mid` `val` field's word is a TAGGED value word (a heap
pointer rides as `addr+1`, a fixnum as its value), and `gcScavPtr` reads a
block header at `ptr-16` — a tagged pointer is one byte off that read and a
fixnum is below the young range.  So the field words are registered as kind 1
(`Rt.rootPushValue`, "slot is a Value"), whose scavenge arm is exactly
`gcScavValue`: tag 1 relocates in place, tag 7 is the loud poison die, anything
else is an immediate.  That is the same read the frame walk would do on a word
arm slot, one word at a time, and it is arm-correct by construction (each arm's
`gcScavValue` owns its own value layout).
-}
structCopyRefusal :
    { r | key : String, structRef : Dict String Bool, structParam : Dict String (List String), structUnrooted : Dict String Bool }
    -> Liveness.Analysis
    -> Maybe String
structCopyRefusal opts analysis =
    let
        refs =
            List.filter
                (\name ->
                    Maybe.withDefault False (Dict.get name opts.structRef)
                        && Maybe.withDefault True (Dict.get name opts.structUnrooted)
                )
                (Maybe.withDefault [] (Dict.get opts.key opts.structParam))
    in
    case refs of
        name :: _ ->
            if allocSiteExists analysis then
                Just (structCopyMessage opts.key name)

            else
                Nothing

        [] ->
            Nothing


{-| (mid-c G2) does this defun take a struct parameter with a rootable val-class
field word?  Read by the SEED decision above, from the same table the prologue
registers from, so "a push is emitted" and "the pushers are seeded" are one
answer.
-}
defunHasStructRoots : Dict String (List (List Int)) -> String -> Bool
defunHasStructRoots roots key =
    List.any (\ws -> not (List.isEmpty ws)) (Maybe.withDefault [] (Dict.get key roots))


{-| "This body can reach a GC safepoint", read off the analysis
`pallocSlotRefusal` has ALREADY run — no second pass over the body.

`Liveness.analyze` returns `Computed []` exactly when its `anyAllocSite` was
false (the lazy half of `analyze`), so a non-empty site list is the affirmative
answer.  A NOT-COMPUTED analysis (the fixpoint did not converge) fails closed:
it can only ADD a refusal, and the two slot rules below already refuse it
through `allAcrossEmpty`.
-}
allocSiteExists : Liveness.Analysis -> Bool
allocSiteExists analysis =
    case analysis.sites of
        Liveness.Computed sites ->
            not (List.isEmpty sites)

        Liveness.NotComputed _ ->
            True


structCopyMessage : String -> String -> String
structCopyMessage key structName =
    "qbe: defun '"
        ++ key
        ++ "' takes struct '"
        ++ structName
        ++ "' whose reference field cannot be rooted, while the defun is frame-free and allocating — its entry copy is never scanned"
        ++ ", so a reference field in it is stale after the first collection.  The field sits in a `union` block (or behind a layout the checker rejects), so its word is shared with members of other classes and cannot be registered as a value root.  Hint: pass the reference as its own `val` parameter (the caller stages it in a rooted slot), or give the struct an ordinary `val` field instead of a union member (see structCopyRefusal's G2 and F13 notes)"


{-| THE SAME REFUSE, FOR THE SECOND KEY (mid-c EMITTER6, door 2): the call's
OWN argument slots, staged for a callee that reads them through this frame.

This is a SEPARATE message rather than a widening of `pallocSlotMessage`
because the two causes have different remedies: an across-slot wants the value
in a rooted frame or re-read after the call, while a staged argument wants a
callee that BLITS at entry (i.e. one outside the ptrRead set) or a caller whose
own frame is rooted.  `ptrReadStaged`'s note is the analysis half.

THE NAMED SLOTS ARE THE HAZARD SLOTS, not the site's whole live-in set: only an
argument at a `:val`-class parameter position can be a reference the callee
reads lazily (mid-c EMITTER6 fix round F1), so a scalar argument's slot is
named by neither the rule nor this message.
-}
pallocStagedMessage : S -> String -> List ( Liveness.Site, Set Int ) -> String
pallocStagedMessage s key sites =
    let
        siteText =
            String.join ", "
                (List.map
                    (\( site, slots ) ->
                        "slot "
                            ++ String.join "/" (List.map String.fromInt (Set.toList slots))
                            ++ " staged for the call to '"
                            ++ calleeKey s (Maybe.withDefault "" site.callee)
                            ++ "' at "
                            ++ site.block
                            ++ ":"
                            ++ String.fromInt site.pc
                    )
                    sites
                )
    in
    "qbe: frame-free (PAlloc) defun '"
        ++ key
        ++ "' passes a value staged in its UNSCANNED frame to a pointer-reading callee — "
        ++ siteText
        ++ ".  Hint: that callee reads its arguments through the caller's slot instead of blitting them into its own rooted frame, so the slot must be rooted: pass the value to a defun that is not pointer-reading, or move the call into a rooted (`val`-ABI) defun"


calleeKey : S -> String -> String
calleeKey s sym =
    case List.filter (\d -> "q_" ++ mangle d.key == sym) (Dict.values s.c.defuns) of
        d :: _ ->
            d.key

        [] ->
            sym


pallocSlotMessage : String -> Liveness.Analysis -> String
pallocSlotMessage key analysis =
    let
        liveText =
            case analysis.sites of
                Liveness.Computed sites ->
                    String.join ", "
                        (List.map
                            (\site ->
                                "slot "
                                    ++ String.join "/" (List.map String.fromInt (Set.toList site.across))
                                    ++ " live at "
                                    ++ site.block
                                    ++ ":"
                                    ++ String.fromInt site.pc
                            )
                            (List.filter (\site -> not (Set.isEmpty site.across)) sites)
                        )

                Liveness.NotComputed why ->
                    "the live set could not be computed (" ++ why ++ ")"
    in
    "qbe: frame-free (PAlloc) defun '"
        ++ key
        ++ "' holds a live reference across an allocating call — "
        ++ liveText
        ++ ".  Hint: a frame-free defun cannot hold a reference across an allocation: move the reference into a rooted (`val`-ABI) defun, or re-read it after the call"


lowerFunBody : Bool -> String -> String -> Lambda -> List Int -> RtAbi -> S -> Result String ( PendingFunc, S )
lowerFunBody entry key qname lambda captures rt sOuter =
    let
        nparams =
            List.length lambda.params

        ncaps =
            List.length captures

        -- B6: this defun's per-parameter word widths.  Only the word ABI
        -- consumes them (a value-ABI parameter is always one 40-byte slot);
        -- a key absent from the table takes the all-1s default so the shape
        -- below is total.
        widths =
            case Dict.get key sOuter.c.abi of
                Just ws ->
                    ws

                Nothing ->
                    List.repeat nparams 1

        -- The register a parameter's first word arrives in: the running sum of
        -- the widths before it (a struct VALUE parameter occupies `width`
        -- consecutive `l` registers).
        bases =
            paramBases widths

        -- The lean ABI's hard bound: 3 pointer params is the whole register
        -- argument budget A's direct entries standardized on (rt.zig
        -- direct_arity), and a count-less arity-0 call cannot be spelled in
        -- the C ABI.  Both are compile-time facts about the Rt program, so
        -- they fail the COMPILE naming the defun — never the linker.
        rtArityErr =
            if nparams < 1 || nparams > maxDirectArity then
                Err
                    ("qbe: Rt defun "
                        ++ key
                        ++ " has arity "
                        ++ String.fromInt nparams
                        ++ " — the lean ABI passes 1.."
                        ++ String.fromInt maxDirectArity
                        ++ " pointer args (A's direct_arity bound; extend the ABI before adding such a defun)"
                    )

            else
                Ok ()

        rtCapsErr =
            if ncaps /= 0 then
                Err ("qbe: Rt defun " ++ key ++ " captures " ++ String.fromInt ncaps ++ " binders — the lean ABI has no env param (an Rt defun is never a closure)")

            else
                Ok ()

        rawAbi =
            case rt of
                RtRawWord ->
                    True

                _ ->
                    False

        -- P5: is this defun even a CANDIDATE for a frame-free body?  Only a
        -- top-level SURFACE defun (the generic closure ABI) is.  An Rt defun
        -- already has its own frame decision (the lean ABI's `allocating`
        -- membership), a closure body is called through rt_callN with a
        -- GC-array env, and a rawAbi defun is frame-free by ABI — so this
        -- classification COMPOSES with those three instead of second-guessing
        -- them (H5/H6).  QBE_NOLEAF=1 restores the pre-P5 shape for the A/B.
        leafOk =
            sOuter.c.leafFree
                && entry
                && (case rt of
                        RtGeneric ->
                            True

                        _ ->
                            False
                   )

        -- AREA 6: does a value parameter arrive as a WORD (not a pointer)?
        -- Exactly the word arm's RtGeneric class — the closure ABI, whose
        -- callers (directCall, RawCall, the generated rt_callN) load the word
        -- out of the arg slot and pass it in the register.  The lean and
        -- rawAbi classes are Rt->Rt internal conventions and stay
        -- pointer/register as they were (their callee-side prologue blits, or
        -- reads the register directly, and both are arm-independent).
        paramWordsD =
            rt == RtGeneric && wordArm sOuter

        -- VR1: this defun reads its value params THROUGH the incoming `l`
        -- pointers instead of blitting them into its own frame at entry.
        -- Only a top-level RtGeneric defun with at least one value param is
        -- eligible (a closure body is called through rt_callN with GC-array
        -- pointers, and an Rt key's lean/word ABI has no `:val` params at all).
        --
        -- AREA 6: NEVER ON THE WORD ARM.  `%a<i>` there IS the value word, so
        -- a ptrRead body would dereference a fixnum as an address — the exact
        -- silent-wrong shape the arm's polarity forbids.  The walk that builds
        -- `sOuter.ptrRead` is arm-blind (it reasons about the val arm's
        -- pointers), so the arm is excluded HERE, at the one seat that decides.
        ptrReadD =
            entry
                && not rawAbi
                && not (wordArm sOuter)
                && not (isRtKey key)
                && nparams > 0
                && Set.member key sOuter.c.ptrRead

        -- S4: the ONLY binder types the S1 table can give is the defun's own
        -- MONOTYPE, peeled in parameter order (Mid's `params` is in the
        -- callee's order, param 1 outermost, and `Rep.TFun` is
        -- `arg -> result`, so the peel lines up). A polymorphic defun, a
        -- defun with no scheme, or a non-arrow type yields NOTHING — deny by
        -- default. Closure bodies (entry = False) get nothing: they are
        -- separate functions with no scheme of their own.
        intParams =
            if entry && sOuter.c.rep then
                intParamsOf (Dict.get key sOuter.c.table) lambda.params

            else
                Set.empty

        -- U3b: the result area's width — see `resultSlotBase`.
        slotBase =
            resultSlotBase sOuter.c.layout

        -- F7 — A WORD-CLASS PARAMETER OF A VALUE-ABI DEFUN.  The checker
        -- ADMITS `word`/`*T` parameters in a signature that is not all-word
        -- (J11 refuses bool/float/struct/array there by name and lets these two
        -- through), and the value ABI carries them as ordinary frame slots with
        -- the CALLER boxing the word — a number tag plus the payload word,
        -- MEASURED on the caller's staging.  A raw use of such a parameter
        -- (`mknum(w)`, `w + 1`, `w < 3`, a raw call argument) therefore needs
        -- the PAYLOAD, and before F7 there was no entry for it anywhere, so it
        -- died at rawWordArg with "binder id N is not a raw word".
        --
        -- THE READ IS AT THE USE, NOT HOISTED INTO THE PROLOGUE, and that is
        -- the correctness property: `lowerSelfTail` REBINDS the parameter slots
        -- (`recur` blits the newest argument into them) and an assignment would
        -- rewrite the slot too, so a prologue temp would hand every later pass
        -- the FIRST iteration's payload.  The base is the parameter's SLOT, or
        -- the incoming `%a<i>` pointer for a ptrRead body (which owns no slot —
        -- `ptrReadKeys` excludes self-tails, so that read cannot go stale), and
        -- the offset is the layout's payload base: 8 on the val arm, where the
        -- payload word IS the word.  The word arm has no payload WORD at a
        -- fixed offset — its box is a tagged Value word — so there the read is
        -- `wordPayloadWord` (the arm's one payload-extraction seat), which
        -- untags a fixnum; a word can only be boxed on that arm as a fixnum,
        -- because `mknum`'s assert is the caller's bound.
        --
        -- The declared CLASS comes from `valParams` (the .mid signature), whose
        -- `False` is exactly a scalar class: on a non-all-word signature the
        -- checker admits only `word`/`*T` of the scalar classes, so a `False`
        -- here IS word-class.  A key ABSENT from the table is all-`:val` (the
        -- Elm-lane defuns and the conservative default), so it contributes
        -- nothing.
        wordParamReads =
            if entry && rt == RtGeneric && not rawAbi then
                let
                    classes =
                        Maybe.withDefault [] (Dict.get key sOuter.c.valParams)
                in
                List.indexedMap
                    (\i p ->
                        if (List.drop i classes |> List.head) == Just False then
                            Just
                                ( p.id
                                , ( if ptrReadD then
                                        Il.Tmp ("a" ++ String.fromInt i)

                                    else
                                        Il.Tmp (slotTmp (i + slotBase))
                                  , sOuter.c.layout.payloadBase
                                  )
                                )

                        else
                            Nothing
                    )
                    lambda.params
                    |> List.filterMap identity

            else
                []

        s0 =
            { blocks = []
            , curLabel = "start"
            , curBody = []
            , tmp = 0
            , lbl = 0
            , slot =
                -- VR1: a ptrRead defun's params occupy NO frame slots — the
                -- body reads them through `%a<i>`, so the params' slots are
                -- simply not reserved and the frame is N slots smaller (the
                -- memset at rt_frame_enter is proportional to it).
                if ptrReadD then
                    slotBase + ncaps

                else
                    slotBase + nparams + ncaps
            , c =
                { census = sOuter.c.census
                , binderSlots =
                    Dict.fromList
                        ((if rawAbi then
                            -- rawAbi params are WORD registers, not frame slots —
                            -- the slot counter still reserves the params' slots so
                            -- the body's own temps get the SAME slot numbers as
                            -- every other Rt defun (the slots are simply never
                            -- written/read).
                            []

                          else if ptrReadD then
                            -- VR1: not frame slots either — s.paramPtr names them,
                            -- so an unhandled read path is a LOUD "unbound binder"
                            -- instead of a silent read of an unwritten slot.
                            []

                          else
                            List.indexedMap (\i p -> ( p.id, i + slotBase )) lambda.params
                         )
                            -- NOTE, because the two counters disagree on purpose: a
                            -- capture is numbered ABOVE the params
                            -- (nparams + slotBase + j) even under ptrReadD, whose
                            -- fresh-slot counter starts at slotBase + ncaps with NO
                            -- param reservation — so a ptrRead defun with captures
                            -- would hand out temps that collide with these slots.
                            -- That is unreachable, and reachable only from one place:
                            -- lowerDefun (:1528) passes captures = [] to EVERY entry
                            -- defun, so the capture list is always empty where
                            -- ptrReadD can be true.  If an entry defun ever gets
                            -- captures, the ptrRead slot base above must become
                            -- slotBase + nparams + ncaps to match.
                            ++ List.indexedMap (\j cid -> ( cid, nparams + slotBase + j )) captures
                        )
                , rawInt = Dict.empty
                , rawFloat =
                    -- DPARAM: a `float` parameter IS its `d` register — the
                    -- binder is registered HERE (never in `rawWord`), which is
                    -- what makes `rawFloatOf`/`isFloatKnown` read it as a raw
                    -- float and `lowerValValue` rebox it at a value boundary.
                    -- Nothing is stored to a frame slot: the parameter never
                    -- leaves the register (the prologue's `paramBlits` skips
                    -- the rawAbi class entirely).
                    if rawAbi then
                        Dict.fromList
                            (List.filterMap
                                (\pair ->
                                    let
                                        ( base, p ) =
                                            pair
                                    in
                                    if base.width == 0 then
                                        Just ( p.id, Il.Tmp ("a" ++ String.fromInt base.reg) )

                                    else
                                        Nothing
                                )
                                (List.map2 (\b p -> ( b, p )) bases lambda.params)
                            )

                    else
                        Dict.empty
                , rawWord =
                    if rawAbi then
                        -- each rawAbi param arrives in its own `l` register (a0..);
                        -- B6: a parameter wider than one word (a struct VALUE) is
                        -- COPIED from its incoming register into a fresh stack
                        -- block in the prologue, and the binder names THAT block —
                        -- so a struct parameter is an ordinary struct value (its
                        -- address) for the whole body.  DPARAM: a `float`
                        -- parameter is NOT a raw word — it is a `d` register and
                        -- `rawFloat` above owns it, so a float in a word position
                        -- stays the loud class error it should be.
                        Dict.fromList
                            (List.filterMap
                                (\pair ->
                                    let
                                        ( base, p ) =
                                            pair
                                    in
                                    if base.width == 0 then
                                        Nothing

                                    else
                                        Just
                                            ( p.id
                                            , if base.width > 1 then
                                                Il.Tmp ("bx" ++ String.fromInt base.reg)

                                              else
                                                Il.Tmp ("a" ++ String.fromInt base.reg)
                                            )
                                )
                                (List.map2 (\b p -> ( b, p )) bases lambda.params)
                            )

                    else
                        Dict.empty
                , paramPtr =
                    if ptrReadD then
                        Dict.fromList
                            (List.indexedMap (\i p -> ( p.id, Il.Tmp ("a" ++ String.fromInt i) )) lambda.params)

                    else
                        Dict.empty
                , paramPayload = Dict.fromList wordParamReads
                , intBinders = intParams
                , layout = sOuter.c.layout
                , table = sOuter.c.table
                , rep = sOuter.c.rep
                , primDirect = sOuter.c.primDirect
                , midCons = sOuter.c.midCons
                , rtLean = sOuter.c.rtLean
                , rec = sOuter.c.rec
                , consArr = sOuter.c.consArr
                , typeSpec = sOuter.c.typeSpec
                , midGcYoung = sOuter.c.midGcYoung
                , cseLevel = sOuter.c.cseLevel
                , allocHoist = Nothing
                , funcs = []
                , datas = sOuter.c.datas
                , dataKeys = sOuter.c.dataKeys
                , dataN = sOuter.c.dataN
                , cloN = sOuter.c.cloN + 1
                , binderN = sOuter.c.binderN
                , arities = sOuter.c.arities
                , defuns = sOuter.c.defuns
                , seeded = sOuter.c.seeded
                , defunKey =
                    -- The SELF-tail check (lowerApp) must fire only when the
                    -- function being compiled IS that defun.  A closure body
                    -- (entry = False) is a SEPARATE function: tail-calling its
                    -- enclosing defun there is a plain cross-function call, not
                    -- an in-frame loop of the closure — so it gets no self key.
                    if entry then
                        key

                    else
                        ""
                , binderKey =
                    -- The BINDER-MAP key is the `key` handed to lowerFunBody in
                    -- BOTH cases: a top-level defun's own key, or — for a closure
                    -- — its ENCLOSING defun's key (lowerClosure passes s.defunKey),
                    -- which is exactly whose binder map holds the closure params'
                    -- types.  A nested closure passes "" (its enclosing closure had
                    -- no self key), so its lookups deny.
                    key
                , qname = qname
                , abi = sOuter.c.abi
                , valParams = sOuter.c.valParams
                , structRef = sOuter.c.structRef
                , structParam = sOuter.c.structParam
                , structParamRoots = sOuter.c.structParamRoots
                , structUnrooted = sOuter.c.structUnrooted
                , bodyRootPush = False
                , floatRet = sOuter.c.floatRet
                , floatRetSlot = Nothing
                , wordRetSlot = Nothing
                , loops = sOuter.c.loops
                , ptrRead = sOuter.c.ptrRead
                , noCollect = sOuter.c.noCollect
                , leafFree = sOuter.c.leafFree
                , shape = shapeFor sOuter.c.arities sOuter.c.shape entry lambda key
                 -- Q1b: a `tcall` is legal exactly where OUR OWN return convention is
                  -- the one the callee must produce into — abi1 forwards OUR hidden
                  -- sret pointer to the callee and C4 re-checks that the two
                  -- classes agree.  That is RtGeneric — every surface defun and
                  -- every closure body — and nothing else: a lean body returns
                  -- `:val`, a rawAbi word body a word, and a tcall from either is
                  -- refused by the backend's C4 check (loudly, naming the
                  -- condition), so Mid must not emit one there.
                  --
                  -- U3a moved the CLASS, not this rule: an RtGeneric body's return
                  -- is now `:val` (see retTy), so its tcalls are `tcall :val`.
                  , tailEmit = rt == RtGeneric
                 -- U1: the frame CLASS, as `proKind` below decides it — the one
                  -- fact `lowerRawTailCall`'s frame-leave guard needs.  Spelled as
                  -- the same two-constructor case so the guard cannot drift from
                  -- the prologue the defun actually emits.
                  , pooledFrame =
                    case rt of
                        RtLeanFree ->
                            False

                        RtRawWord ->
                            False

                        _ ->
                            True
                }
            }

        -- THIS UNIT: a `-> float` defun reserves ONE slot for its result.  It
        -- is the join a word-valued tail If does not have: both branches store
        -- their `d` there and `jmp @ret`, and `@ret` loads it.  A defun that
        -- does not return a float reserves nothing (`Nothing`).
        --
        -- THE WORD TWIN, and why it is conditional: the same slot protocol is
        -- what a two-ret WORD join needs, but a slot on EVERY word-tail defun
        -- would move the runtime's emission (runtime.mid has many), so it is
        -- reserved only when the pure estimator says the tail CAN produce such
        -- a join.  An over-estimate costs a slot + a store/load on a defun that
        -- did not need one — SAFE, but it moves bytes, so the corpus's
        -- byte-identity is what holds the estimator to account; an
        -- under-estimate leaves `lowerTailWordBranches`'s loud Err.  The float
        -- arm comes first, so a float defun never takes this one.
        --
        -- SLOT LAYOUT (w32): a machine-word result cell is TWO slots wide, so
        -- the reservation takes both — the second is never a slot any temp can
        -- name, which is what keeps the 8-byte store inside the frame
        -- (`wideRetCellFor`).
        freshRetSlot wide st =
            let
                ( slotN, s1 ) =
                    freshSlot st
            in
            if wide then
                let
                    ( _, s2 ) =
                        freshSlots 1 s1
                in
                ( slotN, s2 )

            else
                ( slotN, s1 )

        sDefun =
            if Set.member key sOuter.c.floatRet then
                let
                    ( slotN, s1 ) =
                        freshRetSlot (wideRetCellFor sOuter.c.layout key True) s0
                in
                (setFloatRetSlot (Just slotN ) s1)

            else if rt == RtRawWord && not (rawAbiRetIsAgg key) && wordTailJoinsTwoRets s0 lambda.body then
                let
                    ( slotN, s1 ) =
                        freshRetSlot (wideRetCellFor sOuter.c.layout key False) s0
                in
                (setWordRetSlot (Just slotN ) s1)

            else
                s0

        -- the (empty) @start block, closed by its fallthrough to @body
        sStart =
            closeBlock (Jmp "body") sDefun

        -- the signature, the return type and the prologue kind all switch on
        -- `rt` — RtGeneric is the GENERIC (closure-ABI) shape, byte-identical
        -- to the pre-midabi emission (the QBE_NORTLEAN=1 bisect hatch pins
        -- that identity).
        retTy =
            case rt of
                RtLeanRooted ->
                    closureRetClass sOuter

                RtLeanFree ->
                    closureRetClass sOuter

                RtRawWord ->
                    rawAbiRetSigClass sOuter key

                RtGeneric ->
                    -- U3a — THE CLASS FLIP.  A surface defun / closure body
                    -- used to return the 80-byte `:ret` (`.done` | `.tail`),
                    -- because a tail call could only be expressed by RETURNING
                    -- a request for Rt.bounce to chase.  Nothing builds a
                    -- `.tail` any more (the apply chain `tcall`s, the static
                    -- arity-5+ sites went non-tail, and U3b deleted the
                    -- builders/chasers outright), so the closure ABI returns
                    -- the finished Value: 40 bytes,
                    -- `:val`.  That is what makes the F-site `tcall :val` into
                    -- Rt.apply-tail legal at abi1's C4 (the callee's class must
                    -- equal the enclosing body's).
                    --
                    -- The `@ret` block: an aggregate return is "ret the ADDRESS
                    -- of the block in slot 0", a word return "ret the word IN
                    -- slot 0" — so FM-1 moved that block too (`closeRetValue`,
                    -- which loads the word on the word arm).
                    closureRetClass sOuter

        paramsList =
            case rt of
                RtLeanRooted ->
                    -- A's uniform direct shape: 3 pointer args (the caller
                    -- pads unused ones with the LAST REAL arg's pointer,
                    -- exactly rtPrimSlotsZig's convention — the padding is
                    -- never blitted) plus the count word, which the callee
                    -- ignores (the arity is static in the tree).
                    [ ( "a0", Base L ), ( "a1", Base L ), ( "a2", Base L ), ( "an", Base W ) ]

                RtLeanFree ->
                    [ ( "a0", Base L ), ( "a1", Base L ), ( "a2", Base L ), ( "an", Base W ) ]

                RtRawWord ->
                    -- B6: ONE `l` register per parameter, struct VALUE
                    -- parameters included — a struct crosses as the address of
                    -- the caller's storage and the callee copies it into its
                    -- own block at entry (see `structParamCopies`).
                    --
                    -- DPARAM: a `float` parameter is the one `d` register.
                    -- The width table's 0 IS that class (Mid.Rt.paramWords),
                    -- and the ordinal is still the parameter's own, so the `l`
                    -- registers' numbers do not move.  The class is read from
                    -- the SAME table the call site reads (`rawAbiArg`), so the
                    -- two ends of the ABI cannot disagree.
                    List.indexedMap
                        (\i _ ->
                            ( "a" ++ String.fromInt i
                            , if paramWidthAt i widths == 0 then
                                Base D

                              else
                                Base L
                            )
                        )
                        lambda.params

                RtGeneric ->
                    -- VR1: a value param is an `l` POINTER to the caller's
                    -- 40-byte slot.  QBE's `:val` (a >16-byte aggregate) is
                    -- passed by value on the machine stack, so the old shape
                    -- paid a caller copy + a callee entry copy for every
                    -- argument; `l` passes the address the caller already has.
                    List.map (\i -> ( "a" ++ String.fromInt i, Base L )) (List.range 0 (nparams - 1))

        proKind =
            case rt of
                RtLeanFree ->
                    PAlloc

                RtRawWord ->
                    PAlloc

                _ ->
                    PFrame

        -- THE RESULT AREA'S SLOT-0 USE (the frame-free refuse reads it): is
        -- the @ret block's `slot 0` the RESULT?  It is for every value-returning
        -- body (`closeRetValue` loads slot 0) and for an aggregate rawAbi one;
        -- it is NOT for a rawAbi WORD or `d` result, which comes back in a
        -- register / the float-ret slot.  `pallocSlotRefusal`'s note says why
        -- the difference matters: folding an unused slot 0 into the edge into
        -- `@ret` would make it live at every safepoint instead of none.
        retInSlot0 =
            case rt of
                RtRawWord ->
                    rawAbiRetIsAgg key

                _ ->
                    True

        rtChecks =
            case rt of
                RtRawWord ->
                    -- no lean-arity bound: a word-ABI defun may take 0..maxArity
                    -- word params (Rt.halt is 0-ary); the capture bound still
                    -- holds (an Rt defun is never a closure).  The rawAbi
                    -- ARITY RECORD (stage 6 A1) checks the declared param
                    -- count against Mid.Rt.rawAbiArity instead of a bound —
                    -- for the DECLARED rawAbi keys only, which is what the
                    -- record covers (B6: a user defun's all-word signature
                    -- makes it word-ABI without the record ever naming it).
                    (if Set.member key MidRt.rawAbi then
                        rawAbiArityAgree key nparams

                     else
                        Ok ()
                    )
                        |> Result.andThen (\_ -> rtCapsErr)

                RtLeanRooted ->
                    rtArityErr |> Result.andThen (\_ -> rtCapsErr)

                RtLeanFree ->
                    rtArityErr |> Result.andThen (\_ -> rtCapsErr)

                RtGeneric ->
                    Ok ()
    in
    rtChecks
        |> Result.andThen
            (\_ ->
                case rt of
                    -- rawAbi bodies RETURN A WORD by default: lower the tail
                    -- through the raw-word path and hand the word to the @ret
                    -- block.  stage 6 B1: an AGGREGATE-returning rawAbi defun
                    -- (Rt.apply/Rt.apply-tail) lowers through the VALUE path
                    -- instead, so its body may end in an If/recur — the word
                    -- tail rejects both.
                    RtRawWord ->
                        if rawAbiRetIsAgg key then
                            startBlock "body" sStart
                                |> lowerTail lambda.body
                                |> Result.map (\s1 -> ( s1, Il.Tmp (slotTmp 0), False ))

                        else
                            startBlock "body" sStart
                                |> lowerTailWord lambda.body
                                |> Result.map (\( s1, retWord, _ ) -> ( s1, retWord, False ))

                    _ ->
                        startBlock "body" sStart
                            |> lowerTail lambda.body
                            |> Result.map
                                (\s1 ->
                                    let
                                        -- P5: THE FRAME-FREE DECISION.  It runs
                                        -- on the COMPLETE body (every path has
                                        -- closed its block) and BEFORE the @ret
                                        -- block exists — because the two things
                                        -- it decides are the frame-leave call
                                        -- here and the frame-enter in the
                                        -- prologue (via `pro`).
                                        --
                                        -- The predicate is Mid.Qbe.Liveness's
                                        -- LINEAR tier: no allocation-capable
                                        -- call site anywhere in the defun (so
                                        -- no safepoint to be live across) and
                                        -- no frame address escaped it.  It is
                                        -- deliberately NOT the per-safepoint
                                        -- slot maps (P8's half): those need a
                                        -- backward CFG fixpoint, and a defun
                                        -- with no safepoint has nothing for
                                        -- that fixpoint to say.
                                        leaf =
                                            leafOk
                                                && Liveness.frameFree
                                                    (Liveness.classify
                                                        { nslots = s1.slot
                                                        , noCollect = sOuter.c.noCollect
                                                        , layout = s1.c.layout
                                                        }
                                                        (List.reverse s1.blocks)
                                                    )
                                    in
                                    ( s1, Il.Tmp (slotTmp 0), leaf )
                                )
            )
        |> Result.andThen
            (\( s1, rawWordResult, leaf ) ->
                -- THE FRAME-FREE ROOT REFUSE (unit B): a defun that keeps the
                -- `PAlloc` shape while it CAN allocate must have an EMPTY live
                -- set at every safepoint — see `pallocSlotRefusal`.
                pallocSlotRefusal
                    { key = key
                    , proKind = proKind
                    , leaf = leaf
                    , retInSlot0 = retInSlot0
                    , valParams =
                        -- THE SAME KEY SPACE AS `ptrReadCallees`: `Site.callee`
                        -- is the EMITTED symbol (`q_<mangled key>`), while the
                        -- table is keyed by the defun key — so the mapping is
                        -- made once here, exactly as the callee set is.
                        Dict.fromList
                            (List.map
                                (\( k, classes ) -> ( "q_" ++ mangle k, classes ))
                                (Dict.toList s1.c.valParams)
                            )
                    , structRef = s1.c.structRef
                    , structParam = s1.c.structParam
                    , structUnrooted = s1.c.structUnrooted
                    , ptrReadCallees =
                        -- THE ARM IS DECIDED WHERE THE CALLEE READS (VR1's
                        -- ptrReadD excludes the word arm: `%a<i>` there IS the
                        -- value word), so the refuse must read the SAME fact —
                        -- a word-arm "ptrRead" callee blits at entry and is
                        -- safe, and refusing it would move the corpus.  An Rt
                        -- key is never ptrRead (ptrReadD excludes it), so it is
                        -- not a callee this rule can name.
                        if wordArm s1 then
                            Set.empty

                        else
                            Set.fromList
                                (List.map (\k -> "q_" ++ mangle k)
                                    (List.filter (\k -> not (isRtKey k)) (Set.toList s1.c.ptrRead))
                                )
                    }
                    s1
                    |> Result.map
                        (\proEff ->
                            ( s1
                            , rawWordResult
                            , if leaf then
                                PLeaf

                              else
                                proEff
                            )
                        )
            )
        |> Result.map
            (\( s1, rawWordResult, pro ) ->
                let
                    -- THE FRAME CLASS THIS DEFUN EMITS (mid-c F3) is carried in
                    -- the tuple: it is the analysis's own answer, so a defun
                    -- whose live-ACROSS set is non-empty is ROOTED even though
                    -- the static `proKind` (the ABI) said frame-free.  `leaf`
                    -- is the same fact read back (a PLeaf body has no frame).
                    leaf =
                        pro == PLeaf

                    -- THE `@ret` EXIT FOR A LATE-ROOTED DEFUN.  The two
                    -- frame-free ABIs' arms below never emit one — their static
                    -- class said there was no frame — and the analysis can root
                    -- them only after the body exists, so the exit is added
                    -- here.  On the word arm this is the marker `withPrologue`
                    -- splices the gated unlink into; on the val arm it is the
                    -- `Rt.frame-leave` call, and it comes AFTER the result has
                    -- been read out of its slot (the block is pooled at leave).
                    exitFrame st =
                        if pro == PFrame && proKind /= PFrame then
                            emitFrameExit st

                        else
                            st

                    -- every tail path ended in a closed block (jmp @ret/@body)
                    sRet =
                        case rt of
                            -- FRAME-FREE lean: no pooled frame was entered,
                            -- so there is nothing to pop — the scratch block
                            -- dies with this C frame at `ret`.
                            RtLeanFree ->
                                startBlock "ret" s1 |> exitFrame |> closeRetValue

                            -- rawAbi returns the body's WORD; an aggregate
                            -- (i.e. VALUE-shaped) return hands slot 0 to sret —
                            -- for the 80-byte `:ret`, the body left
                            -- mknum(buf) in slot 0 (buf = the :ret the loop
                            -- built in a malloc'd buffer), so the @ret block
                            -- reads the address back out of the number's
                            -- payload word 0 and blits the 80 bytes into the
                            -- sret area (slots 0+1).  FM-1: on the word arm the
                            -- value class is `l`, so slot 0 IS the word
                            -- (`closeRetValue`).
                            RtRawWord ->
                                case rawAbiRetClass key of
                                    Agg "val" ->
                                        startBlock "ret" s1 |> exitFrame |> closeRetValue

                                    -- U3b: NO `Agg "ret"` ARM.  It was the
                                    -- 80-byte `.tail` blit (plus the P1a
                                    -- `free` of the malloc'd cell): the body
                                    -- left `mknum(retbuf)` in slot 0, this
                                    -- block read the pointer back out of the
                                    -- number's payload and copied 80 bytes
                                    -- into the sret area.  With `struct Ret`
                                    -- and `Rt.tail-known` deleted, no rawAbi
                                    -- key can return `:ret`, so every
                                    -- aggregate-returning rawAbi body takes the
                                    -- `Agg "val"` arm above — slot 0 IS the
                                    -- result and there is nothing to blit.

                                    _ ->
                                        -- THIS UNIT: a `-> float` result is a
                                        -- `d` register, and the tail left it in
                                        -- the defun's float-ret slot (both the
                                        -- flat leaf and the branch join write
                                        -- it), so `@ret` loads it back.
                                        case s1.c.floatRetSlot of
                                            Just slotN ->
                                                let
                                                    ( rT, s2 ) =
                                                        freshTmp s1
                                                in
                                                startBlock "ret" s2
                                                    |> emit (Load (Just rT) D LoadD (Il.Tmp (slotTmp slotN)))
                                                    |> exitFrame
                                                    |> closeBlock (Ret (Just (Il.Tmp rT)))

                                            -- THIS UNIT: the WORD twin — the
                                            -- defun reserved a slot because its
                                            -- tail can join two `ret` branches,
                                            -- and every one of them stored its
                                            -- word there, so `@ret` loads it
                                            -- (the width is the result CLASS).
                                            Nothing ->
                                                case s1.c.wordRetSlot of
                                                    Just slotN ->
                                                        let
                                                            ( rT, s2 ) =
                                                                freshTmp s1

                                                            w =
                                                                wordRetWidth s1.c.layout key
                                                        in
                                                        startBlock "ret" s2
                                                            |> emit (Load (Just rT) w.ty w.load (Il.Tmp (slotTmp slotN)))
                                                            |> exitFrame
                                                            |> closeBlock (Ret (Just (Il.Tmp rT)))

                                                    Nothing ->
                                                        startBlock "ret" s1
                                                            |> exitFrame
                                                            |> closeBlock (Ret (Just rawWordResult))

                            _ ->
                                if leaf then
                                    -- P5 FRAME-FREE: no pooled frame was
                                    -- entered, so there is nothing to pop and
                                    -- no registry entry to truncate — the
                                    -- alloc8 block dies with this C frame at
                                    -- `ret`, exactly the lean arm's shape.
                                    startBlock "ret" s1
                                        |> closeRetValue

                                else
                                    -- stage 6 B0 / U-N2: the frame is left here —
                                    -- a `q_Rt_x2eframe_x2dleave` CALL on the val arm
                                    -- (the pooled block goes back to the pool and
                                    -- the registry truncates to the enter-time
                                    -- watermark), the inline UNLINK of globals word
                                    -- 1 on the word arm (see emitFrameExit).
                                    startBlock "ret" s1
                                        |> emitFrameExit
                                        |> closeRetValue

                    -- THE WIDE RESULT CELL, IF ANY (slot layout, w32): read ONCE
                    -- and used for both the frame's size and the coalescer's
                    -- pin, so the two cannot disagree (`wideRetCell`).
                    wideRet =
                        wideRetCell s1

                    pending =
                        { func =
                            { name =
                                -- stage 6 A1: the DRIVER ENTRY is exported as
                                -- `main`, not q_Rt_x2emain — crt0 links `main`
                                -- (the rtCallFuncs naming precedent: those
                                -- dispatchers are `export function` rt_callN).
                                -- Nothing else may name a defun `main`: the
                                -- override is keyed to Rt.main ONLY.
                                if key == "Rt.main" then
                                    "main"

                                else
                                    qname
                            , export_ =
                                -- The allocating seat is EXPORTED: the Zig
                                -- applyGo calls it for the partial-application env
                                -- array (the bridge in tools/qbe/rt.zig's weak
                                -- extern).  It was hatch-conditional until Z0; the
                                -- collector is unconditional, so the export is too.
                                -- Rt.main is ALWAYS exported: it is the program's
                                -- entry point under QBE_MIDDRIVER=1.
                                key == "Rt.allocVector" || key == "Rt.main"
                            , ret = retTy
                            , envParam = ncaps > 0
                            , params = paramsList
                            , blocks =
                                -- F3: a defun the analysis ROOTED after its
                                -- body was lowered could not have spelled its
                                -- own `tailcall` exit (the DSL guard reads the
                                -- STATIC class), so the exit is inserted at
                                -- every tcall of such a body.
                                if pro == PFrame && proKind /= PFrame then
                                    rootTailCallSites s1 (List.reverse sRet.blocks)

                                else
                                    List.reverse sRet.blocks
                            }
                        , nslots = s1.slot
                        , nparams = nparams
                        , ncaps = ncaps
                        , slotPrefix =
                            resultSlotBase s1.c.layout
                                + ncaps
                                + (if ptrReadD then
                                    0

                                   else
                                    nparams
                                  )
                        , pro = pro
                        , rawAbi = rawAbi
                        , paramWords = paramWordsD
                        , ptrRead = ptrReadD
                        , paramWidths = widths
                        , structParamRoots =
                            Maybe.withDefault [] (Dict.get key sOuter.c.structParamRoots)
                        , bodyRootPush = sRet.c.bodyRootPush
                        , entryKey =
                            if entry then
                                Just key

                            else
                                Nothing
                        , wideRetSlot = wideRet
                        , allocHoist = sRet.c.allocHoist
                        , -- THE PRE-FRAME FACT (handoff-rt2b-preframe): this body
                          -- IS one of the four comparison-family fixnum guards, so
                          -- `withPrologue` may put a frameless entry in front of its
                          -- frame (`preFrameShape`).  Gated on everything the
                          -- splice's soundness rests on: the WORD arm (the fast block
                          -- computes `sar`/`tagTrue` arithmetic — this arm's
                          -- encoding, and the val arm's emit must not move), a
                          -- TOP-LEVEL defun (`entry`), and the lean POINTER param
                          -- shape (`%a0`/`%a1` ARE the addresses of the caller's
                          -- value words; `paramWords`/`ptrRead`/`rawAbi` are the
                          -- three classes where that is false).
                          preFrame =
                            if entry && wordArm sOuter && not rawAbi && not paramWordsD && not ptrReadD then
                                preFrameShape lambda

                            else
                                Nothing
                        }
                in
                ( pending, sRet )
            )



{-| B6 — each parameter's incoming register and its width in words.  The
REGISTER is the parameter's ORDINAL (`a0`, `a1`, ...): the word ABI passes ONE
register per parameter however wide it is — a struct VALUE crosses as the
ADDRESS of the caller's storage, and the callee copies `width` words out of it
at entry.  A parameter of width 1 is its own word, so the copy is skipped.
DPARAM: width 0 is the `d` class (a `float` parameter), which is its own
register and copies nothing.
-}
paramBases : List Int -> List { reg : Int, width : Int }
paramBases widths =
    List.indexedMap (\i w -> { reg = i, width = w }) widths


{-| One parameter's width in the ABI table, by POSITION — the class question
both ends of a word-ABI call ask (`0` = the `d` class, see Mid.Rt.paramWords).
A position the table does not cover reads as 1 (`l`), the default the whole
table uses for a key it does not hold.
-}
paramWidthAt : Int -> List Int -> Int
paramWidthAt i ws =
    Maybe.withDefault 1 (List.head (List.drop i ws))


-- ============================ TAIL / VALUE LOWERING ============================
-- Tail mode: the value lands in slot 0 and every COMPLETING path closes its
-- block with `jmp @ret` (or, for the self-tail loop, `jmp @body`).


lowerTail : Exp -> S -> Result String S
lowerTail exp s =
    case exp of
        NoTail inner ->
            lowerTail inner s

        App _ ->
            lowerApp exp 0 True s

        If block ->
            lowerIf block 0 True s

        Let block ->
            lowerLetBinders block.binders s
                |> Result.andThen (lowerTail block.body)

        Case branch ->
            lowerCase branch 0 True s

        Lam lambda ->
            lowerClosure lambda 0 s
                |> Result.map (jumpTo "ret")

        Unsafe (RawTailCall tc) ->
            -- U1 (handoff apply-chain): the DSL's own tail call.  This is the
            -- arm the construct exists for — `RawCall` below can only ever
            -- express a SELF-tail loop, and a cross-defun relay lowered to a
            -- `call` + `jmp @ret` keeps a frame per hop.
            lowerRawTailCall tc s

        Unsafe (RawCall call) ->
            -- RawCall self-tail (zigretire stage 4): the collector's mark/sweep
            -- loops recurse through RawCall (Rt->Rt), and a 150k-deep list must
            -- not build 150k C frames.  When the call is THIS defun (the same
            -- key s.defunKey names), compile it as the in-frame loop the `App`
            -- self-tail already gets (stage args, blit to the param slots 2+i,
            -- jump @body).
            --
            -- NOT gated on the collector hatch (retired at Z0: this is the
            -- only route).  It was, on the stated non-assumption that
            -- "the pre-existing Rt helpers never put a self-RawCall in tail
            -- position" — MEASURED FALSE (2026-10-19): Rt.fillGo (runtime.mid,
            -- `return call Rt.fillGo(...)`) and ten more Rt helpers do exactly
            -- that, so under the default emit they were a native `call` with a
            -- 440-byte `alloc8` frame per iteration.  The seed-built compiler
            -- then died SIGSEGV with rsp 8 B below the stack bottom inside
            -- q_Rt.fillGo at the DEFAULT 8 MiB stack (and still at 64 MiB), on
            -- a workload the JS compiler runs in 1.5 s: the scale wall was
            -- stack depth.  A tail call is a tail call in either host mode, and
            -- the loop is what the hatch already emitted for these same defuns.
            if call.sym == s.c.defunKey then
                lowerSelfTail call.args s

            else
                lowerVal exp 0 s
                    |> Result.map (jumpTo "ret")

        _ ->
            lowerVal exp 0 s
                |> Result.map (jumpTo "ret")


{-| What a rawAbi WORD tail branch DID (stage 6 B0perf-2 nested-If fix):
`TailRet w` — the branch ended in `jmp @ret` carrying word `w`; `TailBody` —
the branch self-tailed (`jmp @body`).  The tail-`If` join combines THESE (a
branch that is itself an If has ALREADY reduced its own branches to one
shape), instead of peeking at the most-recently-closed block — which, for a
nested If, is the INNER else and hides the branch's real tail.  A
(TailRet,TailRet) join has no phi node, so it is a loud Err UNLESS the defun
reserved its result slot (`wordRetSlot`), in which case both branches stored
into it and the join is the float arm's (`lowerTailWordBranches`).
-}
type TailShape
    = TailRet Il.Arg
    | TailBody


{-| The rawAbi tail (stage 6 U2): the defun's tail VALUE is a WORD, not the
slot-0 `:val` `lowerTail` produces.  Statements (a `Let` chain) fold in the
same way; the leaf lowers through `rawWordArg` and the body block closes with
`jmp @ret`, handing the word to the caller's @ret block.  A tail `If` is the
word-valued branch join (`lowerIfWord`, stage 6 B0perf-2) and a tail `App` is
the self-tail loop (`lowerSelfTailWord`) — the two arms a word loop needs,
mirroring `lowerTail`'s handling of the same shapes.  An unknown App and a
closure stay a loud Err.  The returned `TailShape` is the branch's OWN report
(not a read of the block stack), so a nested word-tail If joins on what each
branch actually DID.

THIS UNIT: a two-ret join is no longer one of the refusals — a defun whose tail
can produce one reserves `wordRetSlot` (`wordTailJoinsTwoRets`) and every leaf
STORES its word there (`storeWordRetTail`), so `@ret` has ONE value to load.
The join's Err is kept as the fallback for the case the estimator did not
reserve, so an under-estimate is loud rather than silent.
-}
lowerTailWord : Exp -> S -> Result String ( S, Il.Arg, TailShape )
lowerTailWord exp s =
    case exp of
        NoTail inner ->
            lowerTailWord inner s

        Let block ->
            lowerLetBinders block.binders s
                |> Result.andThen (lowerTailWord block.body)

        If block ->
            lowerIfWord block s

        App _ ->
            case wordSelfTailArgs exp s of
                Just args ->
                    lowerSelfTailWord args s

                Nothing ->
                    Err "qbe: raw-abi defun tail is an App (a word-valued tail call is not lowered — only a self-tail `recur` on the rawAbi word params is expressible)"

        _ ->
            -- THIS UNIT: a `-> float` defun's tail is a FLOAT WORD (a `d`
            -- register), so it goes through `rawFltArg` — the classifier that
            -- knows which raw nodes produce a float.  Keyed on S, so the two
            -- branch walkers (`lowerIfWord`/`lowerTailWordBranches`) inherit
            -- it: an `if`-terminated float defun joins its two branches at the
            -- same leaf.  A WORD tail whose defun reserved a result slot stores
            -- its word there first, for the same reason (see
            -- `storeWordRetTail`).
            (if Set.member s.c.defunKey s.c.floatRet then
                rawFltArg exp s
                    |> Result.map (storeFloatRetTail s.c.defunKey)

             else
                rawWordArg exp s
                    |> Result.map storeWordRetTail
            )
                |> Result.map (\( a, s1 ) -> ( jumpTo "ret" s1, a, TailRet a ))


{-| THIS UNIT — where a `-> float` defun's tail value goes.  The word tail
returns its value through the `@ret` block's ARGUMENT, which only works when
ONE path reaches `@ret`; a two-branch tail If has two, and there is no phi.  So
a float result is STORED into the defun's one `floatRetSlot` (reserved at the
defun's start) and `@ret` loads it — one return path for the flat tail and the
branch join alike.  `key` is the SELF key: a closure body inside a float defun
has `""` and must not store into its enclosing defun's slot.
-}
storeFloatRetTail : String -> ( Il.Arg, S ) -> ( Il.Arg, S )
storeFloatRetTail key ( a, s ) =
    if key /= "" && Set.member key s.c.floatRet then
        case s.c.floatRetSlot of
            Just slotN ->
                ( a, emit (Store StoreD a (Il.Tmp (slotTmp slotN))) s )

            Nothing ->
                ( a, s )

    else
        ( a, s )


{-| THIS UNIT — the WORD twin of `storeFloatRetTail`: where a word-tail defun
that reserved a result slot puts the leaf's word.  The word tail returns its
value through the `@ret` block's ARGUMENT, which only works when ONE path
reaches `@ret`; a two-branch tail If has two, and there is no phi.  So the
word is STORED into the defun's one `wordRetSlot` and `@ret` loads it — one
return path for the flat tail and the branch join alike.

No key test: the slot is reserved on the defun's OWN body decision
(`rt == RtRawWord`, which a closure body never is — it is `RtGeneric`), and the
closure's S carries `Nothing`, so a body that must not store cannot.
-}
storeWordRetTail : ( Il.Arg, S ) -> ( Il.Arg, S )
storeWordRetTail ( a, s ) =
    case s.c.wordRetSlot of
        Just slotN ->
            ( a, emit (Store (wordRetWidth s.c.layout s.c.defunKey).store a (Il.Tmp (slotTmp slotN))) s )

        Nothing ->
            ( a, s )


{-| THIS UNIT — the WIDTH of the word result slot, read from the result CLASS
(`rawAbiRetClass`) so the store and the load cannot disagree with the
signature: `l` for every user defun and `w` for `Rt.main` (whose exit code is a
`w` word).  Both are one frame word.
-}
wordRetWidth : RtLayout.ValLayout -> String -> { ty : Ty, store : StoreTy, load : LoadOp }
wordRetWidth layout key =
    case rawAbiRetClass key of
        -- Rt.main's exit code is a C `int` at BOTH widths.
        Base W ->
            { ty = W, store = StoreW, load = LoadW }

        _ ->
            -- Every other rawAbi word result is a MACHINE word (D1: an address,
            -- a byte count) — `l` at BOTH widths, the same class the signature
            -- spells through `rawAbiRetSigClass`.
            { ty = L, store = StoreL, load = LoadL }


{-| SLOT LAYOUT — IS A RESULT CELL WIDER THAN ONE VALUE SLOT?  (the w32 arm)

The two result-cell protocols (`floatRetSlot`, `wordRetSlot`) hold a MACHINE
value: `stored`/`loadd` is 8 bytes for a `-> float` result and `storel`/`loadl`
is 8 bytes for a word result, because an ADDRESS is a machine pointer at both
widths (the `valueTyOf` note).  A frame SLOT is `valSizeBytes` wide, so at 8 a
cell is exactly one slot and at 4 it is TWO — and before this the access at the
cell's base ran 4 bytes past a frame sized for one slot (the R5 width finding:
the w32 `alloc8 16` + `%s3 = add %f, 12` + `storel`/`loadl` geometry of
`Rt.gcScanValueArray`/`Rt.gcScavValueArray`/`Rt.argvLowCopy`).

So at 4 bytes the cell RESERVES two slots AT ALLOCATION TIME (`freshSlots`), so
the second one is never handed to a body temp: it stays the high half of one
machine word, not a slot anything else can name.  NOTHING about the value
changes — the store and the load stay 8 bytes wide, because narrowing a
pointer is not a fix.

`Rt.main`'s result is a `w` word at both widths (`wordRetWidth`), so it needs no
second slot.  At 8 bytes every cell is one slot and this answers False, which is
what keeps the w64 emit byte-identical.
-}
wideRetCellFor : RtLayout.ValLayout -> String -> Bool -> Bool
wideRetCellFor layout key isFloat =
    layout.wordBytes < 8 && (isFloat || rawAbiRetClass key /= Base W)


{-| The same fact read back off the reserved body: the cell's slot index when it
is WIDE (so the coalescer can hold both halves where they are), else `Nothing`.
-}
wideRetCell : S -> Maybe Int
wideRetCell s =
    if s.c.layout.wordBytes >= 8 then
        Nothing

    else
        case s.c.floatRetSlot of
            Just k ->
                Just k

            Nothing ->
                case s.c.wordRetSlot of
                    Just k ->
                        if rawAbiRetClass s.c.defunKey /= Base W then
                            Just k

                        else
                            Nothing

                    Nothing ->
                        Nothing


{-| THIS UNIT — does a rawAbi WORD tail NEED the result slot?  A pure SYNTACTIC
estimator over the IL tail, run BEFORE the body is lowered: `True` at the first
tail-position `If` whose two branches BOTH end in `ret` — the join
`lowerTailWordBranches` refuses (no phi node), and the one the slot is for.

It mirrors the lowering arm for arm: `NoTail`/`Let` descend to their body; an
`If`'s branch SHAPE is `TailBody` only when it is a self-tail (or an If whose
BOTH arms are), else `TailRet` — exactly `lowerTailWord`'s leaf/self-tail arms
and the join's `(TailBody,TailBody)` reduction; everything else is the leaf.
A NEW ARM in `lowerTailWord` must be mirrored here.

Over-estimate = a slot a defun did not need: safe, but it moves bytes, so
`tools/osier-corpus-ssa.sh` names it.  Under-estimate = the existing loud Err.
-}
wordTailJoinsTwoRets : S -> Exp -> Bool
wordTailJoinsTwoRets s exp =
    case exp of
        NoTail inner ->
            wordTailJoinsTwoRets s inner

        Let block ->
            wordTailJoinsTwoRets s block.body

        If block ->
            (not (wordTailIsBody s block.thenBranch) && not (wordTailIsBody s block.elseBranch))
                || wordTailJoinsTwoRets s block.thenBranch
                || wordTailJoinsTwoRets s block.elseBranch

        _ ->
            False


{-| The shape one tail BRANCH reports, as `lowerTailWord`/the join compute it:
`TailBody` when the branch self-tails (or is an If whose both arms do), else
`TailRet`.  A non-self App is the lowering's loud Err either way, so answering
`TailRet` for it decides nothing.
-}
wordTailIsBody : S -> Exp -> Bool
wordTailIsBody s exp =
    case exp of
        NoTail inner ->
            wordTailIsBody s inner

        Let block ->
            wordTailIsBody s block.body

        If block ->
            wordTailIsBody s block.thenBranch && wordTailIsBody s block.elseBranch

        App _ ->
            wordSelfTailArgs exp s /= Nothing

        _ ->
            False


{-| The self-tail App check shared by `lowerTailWord`'s App arm — the same
test `lowerApp` makes (head is the self GRef at its declared arity), so a
rawAbi word defun's `recur` compiles to the in-frame loop the `:val` side
already gets.  A non-self App (or a `force` thunk) is `Nothing` -> loud.
-}
wordSelfTailArgs : Exp -> S -> Maybe (List Exp)
wordSelfTailArgs exp s =
    let
        ( head, args ) =
            spine exp
    in
    case head of
        GRef ref ->
            if not ref.force && ref.key == s.c.defunKey && Dict.get ref.key s.c.arities == Just (List.length args) then
                Just args

            else
                Nothing

        _ ->
            Nothing


{-| The rawAbi WORD self-tail (`recur` -> `jmp @body`).  The params are `l`
REGISTERS (a0..), never memory slots, so a loop-carried word can only re-enter
@body when it is ALREADY in its param register — the loop keeps its mutable
state in memory (the counter cell for Rt.copyWordsGo) and `recur`s on the
CONSTANT param.  A computed arg would need a register copy the word ABI cannot express
(no phi node, and `%a0` is already defined by the signature), so it is a loud
Err, not a silent wrong loop.
-}
lowerSelfTailWord : List Exp -> S -> Result String ( S, Il.Arg, TailShape )
lowerSelfTailWord args s =
    lowerSelfTailWordArgs args 0 s
        |> Result.map (\s1 -> ( jumpTo "body" s1, Il.Con 0, TailBody ))


lowerSelfTailWordArgs : List Exp -> Int -> S -> Result String S
lowerSelfTailWordArgs args i s =
    case args of
        [] ->
            Ok s

        e :: rest ->
            rawWordArg e s
                |> Result.andThen
                    (\( a, s1 ) ->
                        case a of
                            Il.Tmp t ->
                                if t == "a" ++ String.fromInt i then
                                    lowerSelfTailWordArgs rest (i + 1) s1

                                else
                                    Err
                                        ("qbe: raw-abi self-tail arg "
                                            ++ String.fromInt i
                                            ++ " is not the param register a"
                                            ++ String.fromInt i
                                            ++ " — the word loop can only recur on its constant params (the mutable state lives in memory)"
                                        )

                            _ ->
                                Err
                                    ("qbe: raw-abi self-tail arg "
                                        ++ String.fromInt i
                                        ++ " is not a param register — a computed word would need a register copy the word ABI cannot express"
                                    )
                    )


{-| The rawAbi WORD-valued tail If (stage 6 B0perf-2): each BRANCH is a
`lowerTailWord` tail, so a branch that `recur`s closes with `jmp @body` and a
branch that returns a word closes with `jmp @ret`.  The CONDITION is the
shared `condTest`: a WORD cond (`i == 0`) jumps on the raw 0/1 word directly
(`jnz` — no box, no slot); a `:val` cond (`mkbool(i == 0)`) keeps the
byte-identical jmpf machinery.  Exactly ONE branch may be ret-bound (the
other must be a self-tail) UNLESS the defun reserved `wordRetSlot`: then both
branches have stored their word in it, the join needs no phi, and `@ret` loads
the one value — which is what makes a two-armed tail `if` legal on the word
ABI (THIS UNIT).  A two-ret join with NO slot is still a LOUD Err, never a
silent wrong word at @ret.  The join combines each branch's `TailShape` (not a
read of the block stack): a branch that is ITSELF an If has already reduced its
own arms to one shape, so a NESTED ret-bound word survives.
-}
lowerIfWord : { cond : Exp, thenBranch : Exp, elseBranch : Exp, falseLabel : String, endLabel : String } -> S -> Result String ( S, Il.Arg, TailShape )
lowerIfWord block s =
    case condTest block.cond s of
        WordTest ->
            lowerIfWordWordCond block s

        ValTest ->
            -- The condition is a `val` (`mkbool(..)`), and a boolean is an
            -- IMMEDIATE on the word arm: the cond slot holds the value itself,
            -- not a tag+payload pair, so the payload read below is VAL-ARM
            -- ONLY (this is `lowerIf`'s `wordArm` fork, verbatim).
            let
                ( cslot, s0 ) =
                    freshSlot s
            in
            let* s1 = lowerVal block.cond cslot s0 in
            let
                ( tagT, s2 ) =
                    freshTmp s1

                ( isbT, s3 ) =
                    freshTmp s2

                ( pldT, s4 ) =
                    freshTmp s3

                ( p8T, s5 ) =
                    freshTmp s4

                ( iszT, s6 ) =
                    freshTmp s5

                ( jfT, s7 ) =
                    freshTmp s6

                ( thenLbl, s8 ) =
                    freshLbl "then" s7

                ( elseLbl, s9 ) =
                    freshLbl "else" s8
            in
            Ok
                (if wordArm s then
                    -- the tag alone: there is no payload word to read
                    readTag tagT (Il.Tmp (slotTmp cslot)) s9
                        |> emit (Cmp (Just isbT) W Ceq (Il.Tmp tagT) (Il.Con s.c.layout.tagTrue))
                        |> closeBlock (Jnz (Il.Tmp isbT) thenLbl elseLbl)

                 else
                    emit (Load (Just tagT) W LoadW (Il.Tmp (slotTmp cslot))) s9
                        |> emit (Cmp (Just isbT) W Ceq (Il.Tmp tagT) (Il.Con s.c.layout.tagBoolean))
                        |> emit (Bin (Just p8T) L Add (Il.Tmp (slotTmp cslot)) (Il.Con 8))
                        |> emit (Load (Just pldT) W LoadW (Il.Tmp p8T))
                        |> emit (Cmp (Just iszT) W Ceq (Il.Tmp pldT) (Il.Con 0))
                        |> emit (Bin (Just jfT) W And (Il.Tmp isbT) (Il.Tmp iszT))
                        |> closeBlock (Jnz (Il.Tmp jfT) elseLbl thenLbl)
                )
                |> Result.andThen (lowerTailWordBranches thenLbl elseLbl block)


{-| The WORD-cond tail If: `jnz` on the raw 0/1 word (then on nonzero, else
on zero) — no `mkbool`, no slot, no reload.  The branches are the same
`lowerTailWordBranches` tail join as the `:val` arm.
-}
lowerIfWordWordCond : { cond : Exp, thenBranch : Exp, elseBranch : Exp, falseLabel : String, endLabel : String } -> S -> Result String ( S, Il.Arg, TailShape )
lowerIfWordWordCond block s =
    let
        ( thenLbl, s1 ) =
            freshLbl "then" s

        ( elseLbl, s2 ) =
            freshLbl "else" s1
    in
    rawWordArg block.cond s2
        |> Result.andThen
            (\( w, s3 ) ->
                Ok (closeBlock (Jnz w thenLbl elseLbl) s3)
                    |> Result.andThen (lowerTailWordBranches thenLbl elseLbl block)
            )


{-| The two tail branches of a word-valued tail If, joined on `TailShape` —
the shared tail of `lowerIfWord`'s `:val` and word arms (byte-identical to the
pre-word-cond B0perf-2 body).
-}
lowerTailWordBranches : String -> String -> { cond : Exp, thenBranch : Exp, elseBranch : Exp, falseLabel : String, endLabel : String } -> S -> Result String ( S, Il.Arg, TailShape )
lowerTailWordBranches thenLbl elseLbl block s =
    startBlock thenLbl s
        |> lowerTailWord block.thenBranch
        |> Result.andThen
            (\( s_then, _, shapeThen ) ->
                lowerTailWord block.elseBranch (startBlock elseLbl s_then)
                    |> Result.andThen
                        (\( s_else, _, shapeElse ) ->
                            case ( shapeThen, shapeElse ) of
                                ( TailBody, TailBody ) ->
                                    Ok ( s_else, Il.Con 0, TailBody )

                                ( TailRet w, TailBody ) ->
                                    Ok ( s_else, w, TailRet w )

                                ( TailBody, TailRet w ) ->
                                    Ok ( s_else, w, TailRet w )

                                ( TailRet _, TailRet _ ) ->
                                    if Set.member s.c.defunKey s.c.floatRet then
                                        -- THIS UNIT: a `-> float` defun's two
                                        -- branches both STORED their `d` in
                                        -- the defun's float-ret slot before
                                        -- their `jmp @ret`, so the join needs
                                        -- no phi and `@ret` loads the slot.
                                        Ok ( s_else, Il.Con 0, TailRet (Il.Con 0) )

                                    else if s.c.wordRetSlot /= Nothing then
                                        -- THIS UNIT: the same arm for a WORD
                                        -- result — the estimator reserved the
                                        -- slot for exactly this join, so both
                                        -- branches stored their word in it and
                                        -- `@ret` loads it.  The returned word is
                                        -- the marker the float arm returns, and
                                        -- nothing reads it (`@ret` loads).
                                        Ok ( s_else, Il.Con 0, TailRet (Il.Con 0) )

                                    else
                                        Err "qbe: raw-abi defun tail If joins two word-returning branches (a word-valued join is not lowered — one branch must be a self-tail recur)"
                        )
            )


lowerVal : Exp -> Int -> S -> Result String S
lowerVal exp dest s =
    case exp of
        Lit lit ->
            lowerLit lit dest s

        Var id ->
            -- Rt raw nodes (osier-consspike): a WORD binder (a raw address,
            -- tag or byte held in a temp) is NOT a Value and cannot be read
            -- in a value position — reboxing it as, say, a number would be a
            -- silent type confusion.  Loud, like every register-class error.
            if Dict.member id s.c.rawWord then
                Err ("qbe: raw word binder read in a VALUE position (binder id " ++ String.fromInt id ++ ") — raw binders are legal only inside raw node arguments")

            else
                lowerValValue id dest s

        GRef ref ->
            lowerGRefValue ref dest s

        NoTail inner ->
            lowerVal inner dest s

        App _ ->
            lowerApp exp dest False s

        PrimApp app ->
            lowerPrimApp app dest s

        Let block ->
            let* s1 = lowerLetBinders block.binders s in
            lowerVal block.body dest s1

        If block ->
            lowerIf block dest False s

        Lam lambda ->
            lowerClosure lambda dest s

        Case branch ->
            lowerCase branch dest False s

        Con con ->
            lowerCon con dest s

        Tup es ->
            lowerTup es dest s

        RecordLit setters ->
            lowerRecordLit setters dest s

        RecordGet rec field ->
            lowerRecordGet rec field dest s

        RecordUpdate update ->
            lowerRecordUpdate update dest s

        ListLit es ->
            lowerVal (buildList es) dest s

        StreamRef { varName } ->
            -- Exactly Mid.ToZinc's `Symbol varName; Prim "value"`: materialize
            -- the stream's NAME as a symbol Value in a ROOTED frame slot, then
            -- run the REAL `value` primitive via rt_prim (which reads the value
            -- table the runtime wired — Vm.init's *stinput*/*stoutput*/*sterror*).
            let
                ( symSlot, s1 ) =
                    freshSlot s
            in
            let* s2 = lowerLit (LSymbol varName) symSlot s1 in
            rtPrimSlots "value" [ symSlot ] dest s2

        ShortAnd block ->
            lowerShortAnd block dest s

        ShortOr block ->
            lowerShortOr block dest s

        NotEqual block ->
            lowerNotEqual block dest s

        Loop block ->
            lowerLoop block dest s

        Break ->
            lowerLoopLeaf "exit" s

        Continue ->
            lowerLoopLeaf "top" s

        -- Unsafe (osier-rawnodes / osier-consspike): the Rt-program
        -- lowering — legal only under Rt.* keys (Mid.Audit enforces that on
        -- every compile), and only VALUE producers reach here (RawMkValue,
        -- RawVecLoad, WithRoots; word producers are a loud error: they bind
        -- to raw temps in `let` positions, never to value destinations).
        Unsafe node ->
            lowerRawVal node dest s


{-| VR1 — the base ADDRESS of a binder's 40-byte Value: the incoming `l`
pointer for a ptrRead parameter (the CALLER's rooted slot, read in place — no
copy), otherwise the binder's own frame slot.  The two maps are disjoint
(ptrRead params are registered in `paramPtr` and NOT in `binderSlots`), so this
is also the total answer for a Value binder.
-}
valueBaseOf : Int -> S -> Maybe Il.Arg
valueBaseOf id s =
    case Dict.get id s.c.paramPtr of
        Just p ->
            Just p

        Nothing ->
            Maybe.map (\slot -> Il.Tmp (slotTmp slot)) (Dict.get id s.c.binderSlots)


-- The original `Var` body (everything except the raw-word check above).
lowerValValue : Int -> Int -> S -> Result String S
lowerValValue id dest s =
    -- S4: a binder whose value is held RAW (unboxed Int local) is
    -- reconstructed as a tagged Value HERE.  This single place is the
    -- rebox-at-every-boundary rule: call arguments, aggregate stores,
    -- returns, tail-call moves and case scrutinees all reach their
    -- binder through `lowerVal`.
    case Dict.get id s.c.rawInt of
        Just raw ->
            reboxArg dest raw s

        Nothing ->
            -- S4f: the same boundary for a raw FLOAT (`tagFloat` +
            -- `stored`) — the one place a raw `d` operand is turned
            -- back into a 40-byte value.
            case Dict.get id s.c.rawFloat of
                Just raw ->
                    Ok (reboxFloat dest raw s)

                Nothing ->
                    case valueBaseOf id s of
                        Just src ->
                            Ok (emit (Blit src (Il.Tmp (slotTmp dest)) s.c.layout.valSizeBytes) s)

                        Nothing ->
                            Err ("qbe: unbound binder id " ++ String.fromInt id ++ " (corrupt Mid tree)")



-- ============================ RT RAW NODES (osier-consspike) ============================
-- The Unsafe-node lowering — Rt.* defuns only (Mid.Audit holds that on every
-- compile).  THE REGISTER CLASS: value producers land in an ordinary rooted
-- frame slot through `dest`; word producers (addresses, tags, payload words)
-- are computed into raw TEMPS and reach this section only through
-- `rawWordArg` (raw-argument positions of other raw nodes) or through a
-- `let` binder recorded in `s.rawWord` (lowerLetBinder's isRawWordExp arm).
--
-- GC CONTRACT, restated from Mid.Ir's header: a raw array address is a
-- register temp, INVALID across any safepoint; `rt_vec_alloc` is the only
-- safepoint these nodes can introduce, and a well-formed Rt body fills and
-- consumes before the next one.  Values live in rooted frame slots (the
-- pooled ROOT_VALUE_ARRAY), which is also why `WithRoots` needs no code
-- here — see its arm.


lowerRawVal : UnsafeNode -> Int -> S -> Result String S
lowerRawVal node dest s =
    case node of
        RawTailCall _ ->
            -- U1: unreachable for checked input — the DSL's J16 admits a
            -- `tailcall` only in TAIL position, and a value position would be
            -- asking a terminator for a value.  Loud rather than lowered into
            -- a slot the caller would then read.
            Err "qbe: a `tailcall` in a VALUE position — it is a TERMINATOR and produces no value (the DSL checker refuses this shape before lowering; reaching here is a compiler bug)"

        RawMkValue mk ->
            -- Build a Value cell in the dest slot: the u32 tag, then payload
            -- word i at offset 8 + 8i (gc/types.zig's extern union behind the
            -- tag — :val = align 8 { w, l 4 }, word 0 at 8).  Unwritten
            -- payload words stay ZERO (the slot was zeroed at rt_frame_enter),
            -- which is a valid number-0-shaped tail — the caller writes every
            -- word its constructor has.  Float-typed words (isFloatWordExp)
            -- lower into `d` temps and store with `stored`.
            storeValueWords mk.tag mk.words dest s

        RawMkNumAssert a ->
            -- THE ASSERTED FIXNUM (perf payload u1).  The VAL arm is `mknum`'s
            -- cell byte for byte — the same `storeValueWords` call with the
            -- same tag and the same one word — so the frozen val emit cannot
            -- move by construction.  The WORD arm is the ONE fixnum writer with
            -- the boxing seat replaced by a named die (`storeWordCellWith True`):
            -- the round trip is still COMPUTED on every dynamic word, so a
            -- wrong assertion is a loud death at the first execution instead of
            -- a silently dropped top three bits.
            rawWordArg a.word s
                |> Result.andThen (\( w, s1 ) -> storeWordCellWith True RtLayout.tagNumber [ w ] dest s1)

        RawVecLoad load ->
            -- Element i's VALUE, blitted into the dest slot (a load never
            -- barriers).
            --
            -- AREA 3 (perf word-arm-area3rt): the ARM IS UNCHANGED — `elemAddr`
            -- strides by the layout and the blit width is `valSizeBytes`, so at
            -- 8 bytes this copies the one word that IS the element.  What the
            -- refusal that used to stand here was really about is the BASE: a
            -- word-arm site that computed one with `payload(v, 0)` gets element
            -- 0, not an array.  That is fixed at the SITES (runtime.mid's
            -- `vecbody(v)`, which is `payload(v, 0)` on the val arm and the
            -- BODY on the word arm), not by refusing the node — and the audit
            -- that makes it total is `vecbody`'s own contract.
            rawWordArg load.vec s
                |> Result.andThen
                    (\( vecT, s1 ) ->
                        rawWordArg load.index s1
                            |> Result.map
                                (\( idxT, s2 ) ->
                                    let
                                        ( eT, s3 ) =
                                            elemAddr vecT idxT s2
                                    in
                                    emit (Blit (Il.Tmp eT) (Il.Tmp (slotTmp dest)) s.c.layout.valSizeBytes) s3
                                )
                    )

        RawVecStore store ->
            -- Store the VALUE at vec[i] THROUGH the runtime's ONE barrier
            -- seat.  The stored value is lowered into a fresh ROOTED slot
            -- first — its address is the argument.
            -- `dest` is deliberately IGNORED: this node is an effect, and its
            -- let binder's slot stays zero (a valid Value; nothing reads it).
            -- AREA 3 (perf word-arm-area3rt): admitted on the same argument as
            -- RawVecLoad — the BASE is the sites' business (`vecbody`), and the
            -- seam (`Rt.vecStorePlain`/`Rt.vecStoreYoung`) is already twinned:
            -- 8-byte stride, one word stored, the barrier reading the block
            -- header at `-2` off the BODY.  The stored value is lowered into a
            -- fresh ROOTED slot first — its address is the argument, and it is
            -- an 8-byte slot on this arm.
            rawWordArg store.vec s
                |> Result.andThen
                    (\( vecT, s1 ) ->
                        rawWordArg store.index s1
                            |> Result.andThen
                                (\( idxT, s2 ) ->
                                    let
                                        ( vslot, s3 ) =
                                            freshSlot s2
                                    in
                                    lowerVal store.value vslot s3
                                        |> Result.map
                                            (\s4 ->
                                                -- zighost Z2: THE SEAM IS MID'S.
                                                -- Both writers are rawAbi word
                                                -- defuns (runtime.mid
                                                -- Rt.vecStorePlain /
                                                -- Rt.vecStoreYoung), so the
                                                -- call is 3 words and the
                                                -- callee loads the region
                                                -- from rt_glob_addr ITSELF —
                                                -- the emission no longer has
                                                -- to fetch it (the deleted Zig
                                                -- seat took it as a 4th arg
                                                -- because hostshim could not
                                                -- name the block; it can, and
                                                -- Mid reads it directly).
                                                --
                                                -- young build: the NURSERY
                                                -- barrier — store, then
                                                -- record the vector in the
                                                -- remembered set iff it is an
                                                -- OLD live value-array and
                                                -- the stored Value references
                                                -- young.
                                                --
                                                -- young off: the PLAIN seat —
                                                -- a mark-sweep has no
                                                -- remembered set, so the
                                                -- store IS the whole contract
                                                -- (the record arms below name
                                                -- the same defun: a freshly
                                                -- allocated array cannot be
                                                -- old).
                                                --
                                                -- The index crosses as `l`
                                                -- (the callee's param is a
                                                -- word register, not the C
                                                -- `int` the Zig seat took).
                                                if s.c.midGcYoung then
                                                    emit
                                                        (Call Nothing (Base W)
                                                            (Il.Sym ("q_" ++ mangle "Rt.vecStoreYoung"))
                                                            [ ArgVal (Base L) vecT
                                                            , ArgVal (Base L) idxT
                                                            , ArgVal (Base L) (Il.Tmp (slotTmp vslot))
                                                            ]
                                                        )
                                                        s4

                                                else
                                                    emit
                                                        (Call Nothing (Base W)
                                                            (Il.Sym ("q_" ++ mangle "Rt.vecStorePlain"))
                                                            [ ArgVal (Base L) vecT
                                                            , ArgVal (Base L) idxT
                                                            , ArgVal (Base L) (Il.Tmp (slotTmp vslot))
                                                            ]
                                                        )
                                                        s4
                                            )
                                )
                    )

        WithRoots rooted ->
            -- DOCUMENTED NO-OP on this backend: rt_frame_enter already
            -- registered the WHOLE pooled frame as one ROOT_VALUE_ARRAY, so
            -- every Value binder of `rooted.binders` is a live root for the
            -- entire body — the node is the backend-INDEPENDENT statement of
            -- the discipline (Mid.Ir's header), and a backend without the
            -- rooted-frame convention lowers it to real pushes.  The body is
            -- lowered in place, into the same dest.
            lowerVal rooted.body dest s

        RawByteStore bs ->
            -- One byte into a raw buffer (effect; dest ignored like
            -- RawVecStore's).  NO write barrier — raw bytes hold no GC
            -- pointers by construction (Mid.Ir's node contract).
            rawWordArg bs.ptr s
                |> Result.andThen
                    (\( pT, s1 ) ->
                        rawWordArg bs.index s1
                            |> Result.andThen
                                (\( iT, s2 ) ->
                                    rawWordArg bs.value s2
                                        |> Result.map
                                            (\( vT, s3 ) ->
                                                let
                                                    ( aT, s4 ) =
                                                        freshTmp s3
                                                in
                                                emit
                                                    (Bin (Just aT) L Add pT iT)
                                                    s4
                                                    |> emit (Store StoreB vT (Il.Tmp aT))
                                            )
                                )
                    )

        RawWordStore ws ->
            -- One word at ptr + (unit width)*index (effect; dest ignored like
            -- RawByteStore's).  NO write barrier — the word is host
            -- bookkeeping (a header, a page descriptor, a free-list link) or a
            -- payload word, not a GC Value reference (Mid.Ir's node contract).
            -- A MACHINE word is `l` at BOTH widths (VAL-REMOVAL V1/U1c D1); a
            -- VALUE word is `storel` at 8 bytes and `storew` at 4 (U1c-2a
            -- D10), and at 8 the two are the same instruction, so the w64 emit
            -- is byte-identical.  QBE's Subtyping rule is what lets the `l`
            -- value temp sit in a `storew` (MEASURED: the low 32 bits land,
            -- the same rule RawMemStore's narrow stores already rely on).
            rawWordArg ws.ptr s
                |> Result.andThen
                    (\( pT, s1 ) ->
                        rawWordArg ws.index s1
                            |> Result.andThen
                                (\( iT, s2 ) ->
                                    rawWordArg ws.value s2
                                        |> Result.map
                                            (\( vT, s3 ) ->
                                                case ws.unit of
                                                    UnitMachine ->
                                                        let
                                                            ( aT, s4 ) =
                                                                wordAddr pT iT s3
                                                        in
                                                        emit (Store StoreL vT (Il.Tmp aT)) s4

                                                    UnitValue ->
                                                        let
                                                            ( aT, s4 ) =
                                                                unitAddr pT iT s3
                                                        in
                                                        storeUnit vT (Il.Tmp aT) s4
                                            )
                                )
                    )

        RawMemStore ms ->
            -- (cffi U6) `width` bytes of the value's LOW bits at ptr + off —
            -- `storeb`/`storeh`/`storew`, addressed at a BYTE offset.  The
            -- value is a word expression and the sub-word stores take a `w`
            -- operand; QBE's Subtyping rule lets the `l` temp sit in that
            -- slot (MEASURED: the low 16 bits land), so no narrowing `copy`
            -- is emitted.  NO barrier: a narrow field is host data.
            rawWordArg ms.ptr s
                |> Result.andThen
                    (\( pT, s1 ) ->
                        rawWordArg ms.value s1
                            |> Result.map
                                (\( vT, s2 ) ->
                                    let
                                        ( aT, s3 ) =
                                            memAddr pT ms.off s2
                                    in
                                    emit (Store (memStoreTy ms.width) vT (Il.Tmp aT)) s3
                                )
                    )

        RawCall call ->
            -- STEP 5 (osier-midprims): Rt->Rt calls, the recursive helpers'
            -- voice (deepEqual, numberText, the list walks) — and since
            -- M3fix-4 a user .mid's cross-module call, which is this same
            -- shape.  Lowered for any key this program DEFINES: args are
            -- VALUES lowered into fresh slots, then the call.  THE LEAN ABI
            -- (osier-midabi): the same shape rtPrimSlots' mid route emits — 3
            -- pointer args padded with the last real slot, plus the count
            -- word, DIRECT :val return, one blit to dest — no rt_bounce
            -- anywhere on an Rt->Rt edge.  SOUNDNESS: the staged slots live in
            -- the CALLER's frame, and the classification guarantees the
            -- pairing — if the CALLEE can allocate, this caller is
            -- `allocating` too, so these slots are ROOTED (rt_frame_enter); if
            -- the callee is frame-free, no GC can run anywhere under this
            -- call.  QBE_NORTLEAN=1 restores the fat :val-args shape.
            --
            -- THE ACCEPTANCE (M3fix-4) is MEMBERSHIP IN THIS PROGRAM's defun
            -- set (`s.defuns`) — the keys whose `q_` symbol the emission fold
            -- or the Rt seeding can produce — NOT a name SHAPE: since M3 a
            -- user .mid `call` may name ANOTHER user module's exported defun,
            -- and that RawCall lowers to this same `q_<key>` call (grefsOf's
            -- Unsafe arm supplies the call-graph edge, so the callee IS
            -- emitted — MEASURED: accepting without that edge links with an
            -- undefined `q_CrossB_x2eg`).  A key that names no defun of this
            -- program stays a LOUD Err below: that is what stops a call to
            -- nothing.  HONEST SPAN, MEASURED: `defuns` is the PROGRAM's, not
            -- the EMITTED set — for a non-Rt key the two coincide (the grefsOf
            -- edge just above), and since M3-rtcall the SAME edge reports an
            -- injected Rt KEY too (a RawCall to any program defun is a call
            -- edge), so `reach` pulls the Rt callee and its closure into the
            -- emitted set and the two coincide for an Rt key as well.  The
            -- residual: an Rt key reached ONLY through a PRIM (a PrimApp, not
            -- a RawCall) stays seeded by Mid.Rt.seeds/rtDeps, which this arm
            -- never sees — that path is the used-prim census, unchanged.
            if Dict.member call.sym s.c.abi then
                -- stage 6 U2 / B6: a WORD-ABI defun is WORD-in/WORD-out — it
                -- never appears in a VALUE position (its let binder is a raw
                -- temp, via isRawWordExp/rawWordArg).
                Err ("qbe: word-ABI call in a VALUE position (" ++ call.sym ++ ") — a word-producing defun binds to a let binder and is legal only in raw-argument/tail positions")

            else if Dict.member call.sym s.c.defuns then
                lowerArgsToSlots call.args s
                    |> Result.andThen
                        (\( slots, s1 ) ->
                            -- The callee's ABI is chosen by the SAME rule
                            -- lowerDefun uses: an Rt.* key is lean when
                            -- QBE_NORTLEAN is off, EVERY program defun
                            -- (a user .mid's exported defun included) is
                            -- RtGeneric.  Calling a RtGeneric defun with the
                            -- lean shape is a silent ABI clash (MEASURED on
                            -- the first cut of M3fix-4: the lean 4-arg call
                            -- reached a 1-:val-param callee and the built
                            -- binary SEGFAULTED), so the shape is keyed on the
                            -- callee, not on the program-wide flag alone.
                            if s.c.rtLean && isRtKey call.sym then
                                if List.length slots >= 1 && List.length slots <= maxDirectArity then
                                    let
                                        ( vp, s2 ) =
                                            freshTmp s1

                                        ptrs =
                                            List.map (\sl -> ArgVal (Base L) (Il.Tmp (slotTmp sl))) slots

                                        pad =
                                            ArgVal (Base L) (Il.Tmp (slotTmp (lastSlot slots)))

                                        padded =
                                            ptrs ++ List.repeat (maxDirectArity - List.length ptrs) pad
                                    in
                                    Ok
                                        (emit
                                            (Call (Just vp)
                                                (closureRetClass s)
                                                (Il.Sym ("q_" ++ mangle call.sym))
                                                (padded ++ [ ArgVal (Base W) (Il.Con (List.length slots)) ])
                                            )
                                            s2
                                            |> storeCallResult s vp dest
                                        )

                                else
                                    Err ("qbe: rawCall to " ++ call.sym ++ " stages arity " ++ String.fromInt (List.length slots) ++ " — the lean ABI passes 1.." ++ String.fromInt maxDirectArity ++ " pointer args")

                            else
                                let
                                    ( operands, s2 ) =
                                        argOperands slots s1

                                    ( rp, s3 ) =
                                        freshTmp s2
                                in
                                -- U3a: the generic-ABI callee returns the
                                -- finished `:val` (no `.done`/`.tail` pair to
                                -- unwrap), so there is no bounce here either —
                                -- the same flip as directCall's non-tail arm.
                                -- AREA 6: and the arguments cross through the
                                -- SAME fork (`argOperands`) — address on the
                                -- value arm, value word on the word arm.
                                Ok
                                    (emit (Call (Just rp) (closureRetClass s) (Il.Sym ("q_" ++ mangle call.sym)) operands) s3
                                        |> storeCallResult s rp dest
                                    )
                        )

            else
                Err ("qbe: rawCall to " ++ call.sym ++ " — not a defun of this program (word-level C seats are rawCallRaw)")

        RawStrByte _ ->
            Err wordProducerMessage

        RawTagOf _ ->
            Err wordProducerMessage

        RawPayload _ ->
            Err wordProducerMessage

        RawAllocVector _ ->
            Err wordProducerMessage

        RawVecAddr _ ->
            Err wordProducerMessage

        RawVecBody _ ->
            Err wordProducerMessage

        RawVecLen _ ->
            Err wordProducerMessage

        -- step 5's word producers (and the float words, a class over) never
        -- appear in value positions either:
        RawPayload32 _ ->
            Err wordProducerMessage

        RawTagIs _ ->
            Err wordProducerMessage

        RawBin _ ->
            Err wordProducerMessage

        RawUn _ ->
            Err wordProducerMessage

        RawCmp _ ->
            Err wordProducerMessage

        RawFltBin _ ->
            Err "qbe: raw FLOAT-word node in a value position — float words are legal only nested in float-argument positions and RawMkValue word lists"

        RawFltCmp _ ->
            Err "qbe: raw FLOAT-word node in a value position — float words are legal only nested in float-argument positions and RawMkValue word lists"

        RawIToF _ ->
            Err "qbe: raw FLOAT-word node in a value position — float words are legal only nested in float-argument positions and RawMkValue word lists"

        RawLoadFlt _ ->
            Err "qbe: raw FLOAT-word node in a value position — float words are legal only nested in float-argument positions and RawMkValue word lists"

        RawAllocRaw _ ->
            Err wordProducerMessage

        RawByteLoad _ ->
            Err wordProducerMessage

        RawWordLoad _ ->
            Err wordProducerMessage

        -- cffi U6: a width-typed load is a WORD producer (an `l` temp — every
        -- sub-word load WIDENS into the word class), so a value position is
        -- the same loud error RawWordLoad gets.
        RawMemLoad _ ->
            Err wordProducerMessage

        RawCallRaw _ ->
            Err wordProducerMessage

        -- cffi U2: the typed C boundary is a WORD producer on every width it
        -- lowers (FW32S/FW32U arrive extended from the `w` result; FW64 and
        -- FVoid are an `l` temp), so a value position is the same loud
        -- "raw word in VALUE position" error RawCallRaw gets.  An `f64` result
        -- is a FLOAT word and gets the float family's message (cffi U3).
        RawCallExtern call ->
            case call.result of
                FF64 ->
                    Err "qbe: raw FLOAT-word node in a value position — float words are legal only nested in float-argument positions and RawMkValue word lists"

                _ ->
                    Err wordProducerMessage

        RawCallAgg call ->
            -- stage 6 A1: a rawCallAgg in VALUE position is the driver's
            -- "sret result as a Value" shape — `Call (Just t) <value class>
            -- <callee> [word args]` then the copy of the result into the
            -- dest slot, EXACTLY the rtApply non-tail shape (lowerApp's
            -- rtApply arm: the call, then the result into dest).  This is how
            -- the driver turns rt_callN/rt_call2r's results into Values.  Only
            -- shape "val" fits a Value slot — "ret" is 80 B and cannot.
            -- FM-1: the class and the copy follow the arm (`closureRetClass` /
            -- `storeCallResult`) — the rt_callN bridges it names flip with it.
            if call.shape /= "val" then
                Err "qbe: rawCallAgg in a VALUE position must be shape \"val\" (a 40-B :val fits the slot; \"ret\" is 80 B and cannot)"

            else
                lowerRawCallAgg call s
                    |> Result.map
                        (\( fnA, args, s1 ) ->
                            let
                                ( t, s2 ) =
                                    freshTmp s1
                            in
                            emit (Call (Just t) (closureRetClass s) fnA args) s2
                                |> storeCallResult s t dest
                        )

        RawDataAddr _ ->
            Err wordProducerMessage

        RawCStr _ ->
            Err wordProducerMessage

        RawSym _ ->
            Err wordProducerMessage

        RawAllocN _ ->
            Err wordProducerMessage


wordProducerMessage : String
wordProducerMessage =
    "qbe: raw WORD node in a value position — word producers (rawAllocVector, rawVecAddr, rawTagOf, rawPayload) bind to let binders and are legal only in raw-argument positions"


-- ==================== THE WORD ARM'S CELL WRITER AND READERS (VR3b3) ====================
-- AREA A (the writer below) and AREA B (the readers).  EVERY number here comes
-- from `Mid.RtLayout`'s word-arm heap contract — `heapPtrTag`, `untagMask`,
-- `tagBits`, `heapHeaderBytes`, `heapHeaderOffset`, `heapBodyUnitOffset` — and
-- none is spelled: a
-- literal 1 / 3 / 8 / 16 / 24 in this section would be a second statement of
-- the layout, which is the failure this arc exists to prevent.
--
-- THE SHAPE.  A word-arm Value is ONE word, and untagging it (`w AND
-- untagMask`) yields the BODY, with the 2-word GC header `heapHeaderOffset`
-- (= -16) BEFORE it (RtLayout's THE CONVENTION, which is the RUNTIME's: a seat
-- returns `mknum(body)`).  A 40-byte Value's payload read is NOT that shape and
-- neither is a shifted field offset: the val arm's `payloadWordOffset` (a tag
-- word then payload words) has no word-arm meaning at all, which is why every
-- read below is a `if wordArm s then <body shape> else <record shape>` fork.


{-| The VALUE WORD at a slot address, into a fresh temp AT THE INSTANCE'S WIDTH
(VAL-REMOVAL V1/U1c D1: the U1b route read a hardcoded `LoadL`, i.e. 8 bytes out
of a 4-byte slot — the next slot's bytes as the value). -}
wordValueWord : Il.Arg -> S -> ( String, S )
wordValueWord base s =
    let
        ( v, s1 ) =
            freshTmp s
    in
    ( v, emitValueLoad v base s1 )


{-| UNTAG: THE BODY ADDRESS of a word-arm heap object — the untagged word IS
the body, because a seat returns `mknum(body)` and the 2-word GC header sits
`heapHeaderOffset` (= -16) BEFORE it (`RtLayout`'s THE CONVENTION, aligned to
`runtime.mid`'s gcAlloc on the owner's decision).  On the val arm this is the
identity — `untagMask` is all ones — so the function is total, and only the
word arm ever calls it.

THIS IS THE ONE MATERIALIZATION SEAT (VAL-REMOVAL V1/U1c D2), so it is also
where the width's widening lives: the untag is computed at the VALUE width (`w`
at 4 bytes, a `w` temp — U1b measured that handing such a temp to an `l add` is
`invalid type for first operand`), then at 4 bytes only it is widened with
`EXTUW` — an untagged address has zero high bits under D4, so the zero-extend is
exact and the sign-extend would be too (D3 states the polarity; `extuw` says
"address").  At 8 bytes the untag already IS the address: the SAME one
instruction and the SAME temp name as before this unit.
-}
wordBodyOf : Il.Arg -> S -> ( String, S )
wordBodyOf valueWord s =
    let
        ( untagged, s1 ) =
            freshTmp s

        s2 =
            emitValueBin untagged And valueWord (Il.Con (RtLayout.untagMask s.c.layout)) s1
    in
    if valueTyOf s.c.layout == W then
        let
            ( body, s3 ) =
                freshTmp s2
        in
        ( body, emit (Unary (Just body) L Extuw (Il.Tmp untagged)) s3 )

    else
        ( untagged, s2 )


{-| The header's KIND CODE of a word-arm heap object, into a `w` temp — the ONE
reader of bits `heapKindShift..heapKindMask` in the emitter.

It ALSO refuses code 0 BY NAME (VR3b3 area C, discharging VR3c's promissory
note).  Code 0's single owner is NO CODE — a val-arm header — and no word-arm
allocator writes it (`Rt.allocKind` refuses 0 at run time).  So a word-arm
reader that meets 0 has been handed a val-arm block or uninitialised memory;
returning "not the code you asked for" would be the silent read of another
layout's bytes.  The die is emitted by the CALLER, which owns the block
structure; this function only computes the code and the "is it 0" flag.
-}
wordKindCode : Il.Arg -> S -> ( String, String, S )
wordKindCode valueWord s =
    let
        ( body, s1 ) =
            wordBodyOf valueWord s

        ( hdrA, s2 ) =
            freshTmp s1

        ( hdr, s3 ) =
            freshTmp s2

        ( code, s4 ) =
            freshTmp s3
    in
    ( code
    , hdr
    , s4
        -- THE HEADER IS `heapHeaderOffset` (= -16) FROM THE BODY, never at the
        -- body and never at a block base: a seat RETURNS the body, so the two
        -- header words precede it.  MEASURED (found by RUNNING): reading AT the
        -- untagged address saw the body's first word as a "header" (code 0) and
        -- refused a good cons; reading `block - 16` was off by a whole object.
        |> emit (Bin (Just hdrA) L Add (Il.Tmp body) (Il.Con (RtLayout.heapHeaderOffset s.c.layout)))
        |> emitValueLoad hdr (Il.Tmp hdrA)
        |> emit (Bin (Just code) W Shr (Il.Tmp hdr) (Il.Con s.c.layout.heapKindShift))
        |> emit (Bin (Just code) W And (Il.Tmp code) (Il.Con s.c.layout.heapKindMask))
    )


{-| WHICH CODES THE WORD ARM'S CELL WRITER CAN WRITE — the ONE statement of it,
so the writer and every caller that can refuse at COMPILE time (the `mk*` path,
which returns `Result`) cannot disagree about what is ported.

The immediates (number, boolean, nil, error) need no heap object.  A STRING is
written here as a whole cell: its body is RAW (`heapKindScanned` false), so the
two raw words it carries (byte pointer, length) are never traced by the
collector and the cell is sound.  Every other heap code is writable ONLY as
`mkval(code, bodyBase)` — ONE word, the body its own Mid seat already allocated
and filled (the seat-return convention, perf word-arm-area3rt) — because a body
the emitter laid out itself would put the val arm's raw pointers into a body the
collector SCANS.  The WORD COUNT is therefore part of the judgment, not just the
code: `wordCellRefusal code wordCount`.
-}
wordCellRefusal : Int -> Int -> Maybe String
wordCellRefusal code wordCount =
    case RtLayout.wordTagShape code of
        RtLayout.WordNoForm why ->
            Just ("a cell with " ++ why)

        RtLayout.WordImmediate _ ->
            Nothing

        RtLayout.WordHeapCode c ->
            if c == RtLayout.tagString then
                Nothing

            else if wordCount == 1 then
                -- THE SEAT-RETURN CONVENTION (perf word-arm-area3rt).  ONE word
                -- means the CALLER already allocated the body through the
                -- code's Mid seat — `Rt.allocCons`/`allocKind`/`allocVector`
                -- return `mknum(body)` and write the 2-word header INCLUDING
                -- this code — so the cell writer's whole job is the tag
                -- (`body OR heapPtrTag`).  The scan contract is then the
                -- ALLOCATOR's (the scan bit is derived from the code by
                -- `Rt.kindHdr`), which is exactly why this is sound: the
                -- emitter is not inventing a body, it is tagging one.
                Nothing

            else
                Just
                    ("a heap cell with the kind code "
                        ++ String.fromInt c
                        ++ " and "
                        ++ String.fromInt wordCount
                        ++ " payload words - a word-arm heap cell is written by its ALLOCATOR (one word: the body the seat returned), because a body the emitter laid out itself would have to carry the val arm's raw pointers into a body the collector SCANS. Settle the layout in runtime.mid's constructor, not here"
                    )


{-| THE WORD ARM'S CELL WRITER (perf VR3b3, area A) - the ONE place the emitter
writes a Value word.

The val arm writes a 40-byte record (a tag word then payload words).  The word
arm writes ONE word, and WHICH word depends on the code's SHAPE
(`RtLayout.wordTagShape`):

  * `WordImmediate` - the code's word encoding is a tag, not a heap object: a
    number is the i61 fixnum (`n` shifted up into the tag's free low bits), a
    boolean is `tagTrue + (x == 0)` (there is no payload word to carry the
    flag), nil and error are the tag alone.  NOTHING is allocated.
  * `WordHeapCode` - a heap object: allocate through the code's Mid seat, write
    the body through `heapBodyUnitOffset` (the seat RETURNS the body), and store
    `body OR heapPtrTag` - the 2-word GC header is the SEAT's, at
    `heapHeaderOffset` (16 bytes) BEFORE the body, so no site here computes a
    header address or subtracts one.  The header's KIND CODE is written by the
    seat (`Rt.kindHdr`), which is why the seat call is the place the code is
    named, not a second store here.

Which codes are writable is `wordCellRefusal`'s ONE statement; this function
implements exactly that set.  A heap code whose body would have to carry a RAW
word into a body the collector SCANS is refused there: inlining the body changes
the object graph the collector walks, and keeping the val arm's
pointer-in-payload makes the body word an address the scanner reads as a fixnum,
i.e. an object nothing keeps alive.  That is a heap-LAYOUT decision
(runtime.mid's constructors + the scan contract), so it refuses rather than
emits something that links and corrupts.
-}
storeWordCell : Int -> List Il.Arg -> Int -> S -> Result String S
storeWordCell =
    storeWordCellWith False


{-| `storeWordCell` WITH THE OVERFLOW POLICY AS AN ARGUMENT (perf payload u1).

`assertFits = False` is every caller that exists — the `mknum` cell, whose
failure arm BOXES.  `True` is the `mknum!` assert: the failure arm DIES BY NAME
(`storeWordCellWith True RtLayout.tagNumber`) and a compile-time constant
outside i61 is a compile-time refusal, so an asserted site can never allocate
and a defun holding only asserts leaves `allocating` (`Mid.Rt.unsafeSafepoint`).

Nothing else about the writer moves: the word shapes, the `Il.Con` exactness
gates and the heap-code arms are shared, which is what keeps the two spellings
from drifting into two emitters.
-}
storeWordCellWith : Bool -> Int -> List Il.Arg -> Int -> S -> Result String S
storeWordCellWith assertFits code words dest s0 =
    case RtLayout.wordTagShape code of
        RtLayout.WordNoForm why ->
            Err (wordArmUnsupported (wordArea "AREA 3 (HEAP-OBJECT CONSTRUCTION)" ("a cell with " ++ why)))

        RtLayout.WordImmediate tags ->
            case words of
                [] ->
                    -- nil / error: the tag ALONE is the value.
                    Ok (emitValueStore (Il.Con (Maybe.withDefault 0 (List.head tags))) (Il.Tmp (slotTmp dest)) s0)

                [ w ] ->
                    if code == RtLayout.tagNumber then
                        -- A FIXNUM: the value is shifted UP into the bits the
                        -- tag leaves free (the exact inverse of the reader's
                        -- SAR).  Inline, no runtime call, no allocation.
                        --
                        -- AREA 4 (perf word-arm-area4): THE ONE OVERFLOW CHECK
                        -- PER ARITHMETIC WRITE, and now it BOXES instead of
                        -- refusing.
                        --
                        -- THE CHECK IS A ROUND TRIP, and that is what makes it
                        -- work for BOTH kinds of word this node is handed.  A
                        -- word-arm fixnum is an i61, so `w << 3 >> 3 == w`
                        -- exactly when `w` fits.  Two populations reach here:
                        --
                        --   * a NUMBER that may be out of range — the result of
                        --     an arithmetic op, which is the case this unit
                        --     exists for; it fails the round trip and is BOXED;
                        --   * a POINTER carried as a fixnum — the seat-return
                        --     convention (`mknum(body)`, `mknum(cell + 16)`,
                        --     `mknum(buf)`), which is how EVERY heap address in
                        --     the runtime travels.  A user-space address on
                        --     x86-64 is below 2^47, so `p << 3` cannot overflow
                        --     and the round trip HOLDS: a pointer never boxes.
                        --     That is a PRECONDITION of this arm and it is
                        --     stated as one, not assumed: the check COMPUTES the
                        --     answer, and the only thing taken on faith is that
                        --     no heap address reaches 2^60 (the address space
                        --     does not allow it).
                        --
                        -- SO THE FAILURE BRANCH IS THE BOXING SEAT.  `Rt.boxInt`
                        -- allocates a code-13 cell holding the raw i64, which is
                        -- why `wordMkAllocSeat` names it for `tagNumber` and why
                        -- every defun whose only allocation is a `mknum` is now
                        -- ROOTED on the word arm (the third place the
                        -- `mk*`-as-safepoint rule has had to hold).
                        case w of
                            Il.Con n ->
                                if n < 0 - RtLayout.wordFixnumLimitOf s0.c.layout || n >= RtLayout.wordFixnumLimitOf s0.c.layout then
                                    if assertFits then
                                        -- A `mknum!` SITE WHOSE CONSTANT IS OUTSIDE
                                        -- THE FIXNUM: the assertion is FALSE and
                                        -- the compiler can see it, so this is a
                                        -- COMPILE-TIME refusal naming the defun —
                                        -- never a die at run time (the claim is
                                        -- checkable here, and the cheapest loud
                                        -- answer is the earliest one).
                                        Err
                                            (wordArmUnsupported
                                                (wordArea "AREA 4 (THE BOXED INTEGER)"
                                                    ((if s0.c.defunKey == "" then "" else s0.c.defunKey ++ ": ")
                                                        ++ "`mknum!` asserts an "
                                                        ++ (fixnumWords s0.c.layout).tag
                                                        ++ " fixnum, and this site's constant "
                                                        ++ String.fromInt n
                                                        ++ " does not fit it — write `mknum` (which boxes) or fix the constant"
                                                    )
                                                )
                                            )

                                    else if valueTyOf s0.c.layout == W then
                                        -- THE BOX, AT 4 BYTES (D5/D7): a constant
                                        -- outside i29 is a boxed integer whose
                                        -- body is ONE raw `w`, so `Il.Con n` is
                                        -- exact for an i32 and anything wider
                                        -- refuses by name.
                                        if n < -2147483648 || n > 2147483647 then
                                            Err
                                                (wordArmUnsupported
                                                    (wordArea "AREA 4 (THE BOXED INTEGER)"
                                                        ((if s0.c.defunKey == "" then "" else s0.c.defunKey ++ ": ")
                                                            ++ word32IntRefusal ("the boxed integer for " ++ String.fromInt n)
                                                        )
                                                    )
                                                )

                                        else
                                            Ok (boxWordInt "const" (Il.Con n) dest s0)

                                    else
                                        -- A COMPILE-TIME constant outside i61.  `n`
                                        -- is host-exact (it is a double that came
                                        -- from a host Int), so the i64 is rebuilt
                                        -- from base-2^26 LIMBS rather than emitted
                                        -- as an `Il.Con` — `String.fromInt` prints
                                        -- 2^60 as 1152921504606847000 (MEASURED), so
                                        -- a `Con` at this magnitude is a different
                                        -- number wearing the right spelling.
                                        let
                                            ( v, s1 ) =
                                                emitExactWord n s0
                                        in
                                        Ok (boxWordInt "const" v dest s1)

                                else if n <= 1125899906842624 && n >= -1125899906842624 then
                                    -- INSIDE i61 AND INSIDE 2^50, so `n * 8` stays
                                    -- at or below 2^53 — the measured-exact zone of
                                    -- BOTH hosts' printers — and `Il.Con` may carry
                                    -- it.  (The gate was 2^52 until the AREA 4
                                    -- review: `n * 8` then reached 2^55, where
                                    -- `String.fromInt` prints 36028797018963970 for
                                    -- the exact ...968, so the old gate let a wrong
                                    -- constant through the arm it existed to
                                    -- protect.  Latent — the parser's literals are
                                    -- `SmallInteger`, and `fromInt` is exact there —
                                    -- but the comment above it was false at the top
                                    -- of its own range.)
                                    Ok (emitValueStore (Il.Con (n * 8)) (Il.Tmp (slotTmp dest)) s0)

                                else
                                    -- INSIDE i61 BUT ABOVE 2^50: `n * 8` is up to
                                    -- 2^63 and `Il.Con` would PRINT it through
                                    -- `String.fromInt`, which prints the SHORTEST
                                    -- round-tripping double decimal and so loses
                                    -- the low digits of any non-power-of-two above
                                    -- 2^53 (the same trap the boxing arm avoids).
                                    -- So the exact i64 is rebuilt from limbs and
                                    -- SHIFTED AT RUNTIME instead of in the host.
                                    --
                                    -- UNREACHABLE AT 4 BYTES: this arm needs
                                    -- |n| > 2^50 and the 4-byte fixnum bound is
                                    -- 2^28, so the gate refuses such a literal
                                    -- before the seat is entered.  Guarded anyway
                                    -- (fail-closed): a limb-rebuilt i64 stored
                                    -- into a 4-byte word would be the silent
                                    -- truncation D5 exists to remove.
                                    if valueTyOf s0.c.layout == W then
                                        Err
                                            (wordArmUnsupported
                                                (wordArea "AREA 4 (THE BOXED INTEGER)"
                                                    ((if s0.c.defunKey == "" then "" else s0.c.defunKey ++ ": ")
                                                        ++ word32IntRefusal ("the boxed integer for " ++ String.fromInt n)
                                                    )
                                                )
                                            )

                                    else
                                        let
                                            ( v, s1 ) =
                                                emitExactWord n s0

                                            ( sh, s2 ) =
                                                freshTmp s1
                                        in
                                        Ok (emitValueBin sh Shl v (Il.Con s0.c.layout.tagBits) s2
                                                |> (\st -> storeWordWord (Il.Tmp sh) dest st)
                                           )

                            _ ->
                                if assertFits then
                                    -- THE ASSERT'S DYNAMIC WORD: the SAME test,
                                    -- and the failure arm DIES BY NAME instead of
                                    -- boxing (perf payload u1).  The claim is
                                    -- checked on every execution, so an unsound
                                    -- `mknum!` site is loud here rather than a
                                    -- silently truncated fixnum.
                                    let
                                        ( sh, s1 ) =
                                            freshTmp s0

                                        ( back, s2 ) =
                                            freshTmp s1

                                        ( fits, s3 ) =
                                            freshTmp s2

                                        ( okLbl, s4 ) =
                                            freshLbl "asrtok" s3

                                        ( badLbl, s5 ) =
                                            freshLbl "asrtbad" s4

                                        msgText =
                                            (if s0.c.defunKey == "" then "" else s0.c.defunKey ++ ": ")
                                                ++ "qbe-rt: `mknum!` asserts an "
                                                ++ (fixnumWords s0.c.layout).tag
                                                ++ " fixnum and this word does not "
                                                ++ (fixnumWords s0.c.layout).check
                                                ++ " — the site's precondition is false (a count, a class code, an offset or a pointer below "
                                                ++ (fixnumWords s0.c.layout).ptr
                                                ++ " all fit; a number from arithmetic may not)"

                                        ( msgName, s6 ) =
                                            freshData ("msg:" ++ msgText)
                                                (\n -> { name = n, align = Just 8, items = [ DStr msgText, DByte 0 ], export_ = False })
                                                s5
                                    in
                                    Ok
                                        (s6
                                            |> emitFixnumFit sh back fits w
                                            |> closeBlock (Jnz (Il.Tmp fits) okLbl badLbl)
                                            |> startBlock badLbl
                                            |> emit (Call Nothing (Base L) (Il.Sym ("q_" ++ mangle "Rt.die")) [ ArgVal (Base L) (Il.Sym msgName) ])
                                            |> closeBlock Hlt
                                            |> startBlock okLbl
                                            |> storeWordWord (Il.Tmp sh) dest
                                        )

                                else
                                    -- THE DYNAMIC BOX (D5/D7): a word that fails
                                    -- the fit test is a boxed integer, at BOTH
                                    -- widths — the 4-byte arm's box is one raw
                                    -- `w` (`Rt.boxInt`'s body, U1c-2a), so there
                                    -- is nothing left to refuse here.  The shape
                                    -- is `wordToValue`'s, which the argument
                                    -- staging seat (F11) shares.
                                    Ok (wordToValue "dyn" w dest s0)

                    else if code == RtLayout.tagBoolean then
                        -- A BOOLEAN: one bit of information, TWO immediates
                        -- (`booleanSplit`), so `tagTrue + (w == 0)` is
                        -- branch-free: true when the word is non-zero, false
                        -- when it is zero.
                        let
                            ( isZero, s1 ) =
                                freshTmp s0

                            ( isZeroL, s2 ) =
                                freshTmp s1

                            ( v, s3 ) =
                                freshTmp s2
                        in
                        Ok
                            (storeWordWord (Il.Tmp v) dest
                                (s3
                                    -- QBE's compare produces a `w` temp even at
                                    -- `l` width, and a `w` temp may not be the
                                    -- first operand of an `l` op (MEASURED:
                                    -- `invalid type for first operand %t in
                                    -- add` - the text pins could not see this,
                                    -- the assembler could), so the flag is
                                    -- widened before it is added.
                                    |> emitValueCmp isZero Ceq w (Il.Con 0)
                                    |> emitValueExtend isZeroL (Il.Tmp isZero)
                                    |> emitValueBin v Add (Il.Tmp isZeroL) (Il.Con s0.c.layout.tagTrue)
                                )
                            )

                    else
                        Err (wordArmUnsupported (wordArea "AREA 3 (HEAP-OBJECT CONSTRUCTION)" ("a cell with the code " ++ String.fromInt code ++ " and one payload word - that code's word encoding is a bare immediate and has no payload")))

                _ ->
                    Err (wordArmUnsupported (wordArea "AREA 3 (HEAP-OBJECT CONSTRUCTION)" ("a cell with the code " ++ String.fromInt code ++ " and " ++ String.fromInt (List.length words) ++ " payload words - that code's word encoding is a single immediate and has no payload")))

        RtLayout.WordHeapCode c ->
            if c == RtLayout.tagString then
                storeWordStringCell words dest s0

            else if c == RtLayout.tagFloat then
                storeWordFloatCell words dest s0

            else
                case words of
                    [ body ] ->
                        -- THE SEAT-RETURN CONVENTION, WRITTEN DOWN (perf
                        -- word-arm-area3rt).  ONE word means the caller has
                        -- ALREADY allocated and filled the body through the
                        -- code's Mid seat (`Rt.allocCons`/`allocKind`/
                        -- `allocVector`, which return `mknum(body)` and write
                        -- the 2-word header INCLUDING this code) — so the only
                        -- thing left is the tag: `body OR heapPtrTag`.
                        --
                        -- This is NOT the val arm's shape.  There, `mkval(code,
                        -- w0, w1, ..)` writes a 40-byte Value whose payload
                        -- words ARE w0, w1, ..; here the words are not a body,
                        -- the CALLER's allocation is.  A site passing more than
                        -- one word is therefore still refused below: it has not
                        -- allocated a body, and inventing one here would be the
                        -- layout decision `wordCellRefusal` exists to keep out
                        -- of the emitter.
                        let
                            ( w, s1 ) =
                                freshTmp s0
                        in
                        Ok
                            (s1
                                |> emitValueBin w Or body (Il.Con (RtLayout.heapPtrTag s1.c.layout))
                                |> storeWordWord (Il.Tmp w) dest
                            )

                    _ ->
                        -- The defun is NAMED: a site refusal is only useful if
                        -- the reader knows which runtime defun has not been
                        -- twinned yet (the same precision `wordVecRefusal` got).
                        Err
                            (wordArmUnsupported
                                (wordArea "AREA 3 (HEAP-OBJECT CONSTRUCTION)"
                                    ((if s0.c.defunKey == "" then "" else s0.c.defunKey ++ ": ")
                                        ++ Maybe.withDefault "an unwritable heap code" (wordCellRefusal code (List.length words))
                                    )
                                )
                            )


{-| The one store of a word-arm Value word.  Shared by every `storeWordCell`
arm so the tag has ONE writer. -}
storeWordWord : Il.Arg -> Int -> S -> S
storeWordWord value dest s =
    emitValueStore value (Il.Tmp (slotTmp dest)) s


{-| THE RUNTIME'S `mkstr(bytes, len)` — the tag of a string cell `Rt.allocRaw`
already allocated, whose BYTES ARE INLINE (perf word-arm-rawroot item 1).

The cell is ONE code-1 block: body unit 0 = the byte pointer (the cell's own
bytes, `body + 2 units`), unit `lenFieldWord` = the length, units 2.. = the
bytes.  So the seat that handed the caller its byte base wrote unit 0 already
and this writer has NOTHING TO ALLOCATE — which is the whole point: `mkstr` used
to allocate the cell AFTER the caller had filled a separate byte block, so the
byte pointer was a RAW WORD live across an allocation (a collection there
reclaimed the bytes) and the block it named was reachable only through a body
the collector never walks (a collection afterwards reclaimed them again).

`bytes` is therefore the BYTE BASE — body + 2 units — and the body is
`bytes - 2 units`.  MEASURED, before: 154 of 6000 surviving `String.join`
strings at QBE_HEAP_MB=1; after: 6000, byte-identical to the val arm.

A LITERAL is not this writer: its bytes are a static data symbol, so its cell
owns none and is built by `storeWordStringLiteral`.
-}
storeWordStringCell : List Il.Arg -> Int -> S -> Result String S
storeWordStringCell words dest s0 =
    case words of
        [ bytes, len ] ->
            let
                ( bodyArg, s1 ) =
                    byteBaseToBody bytes s0

                s2 =
                    storeWordBodyWord bodyArg RtLayout.lenFieldWord len s1

                ( taggedWord, s3 ) =
                    freshTmp s2
            in
            Ok
                -- THE SEAT RETURNED THE BYTE BASE, so the body is one header and
                -- two units BELOW it and the Value word is `body OR heapPtrTag`
                -- - NO header arithmetic here (BLOCKER 1: the header is 16 bytes
                -- BEFORE the body, so subtracting it made the value word point
                -- one whole object too low, and the real allocator then aborted
                -- on the resulting body write).
                (s3
                    |> emitValueBin taggedWord Or bodyArg (Il.Con (RtLayout.heapPtrTag s3.c.layout))
                    |> storeWordWord (Il.Tmp taggedWord) dest
                )

        _ ->
            Err (wordArmUnsupported (wordArea "AREA 3 (HEAP-OBJECT CONSTRUCTION)" "a runtime mkstr that is not exactly (byte base, length) - the cell Rt.allocRaw returned and the length mkstr writes"))


{-| The body of a string cell, from the BYTE BASE `Rt.allocRaw` returns (perf
word-arm-rawroot item 1): the two units below it are the byte pointer and the
length, so `body = base - heapBodyUnitOffset layout 2`.

ONE spelling, used by both string writers, so the offset is not restated.
-}
byteBaseToBody : Il.Arg -> S -> ( Il.Arg, S )
byteBaseToBody base s0 =
    let
        ( body, s1 ) =
            freshTmp s0
    in
    ( Il.Tmp body
    , emit (Bin (Just body) L Sub base (Il.Con (RtLayout.heapBodyUnitOffset s0.c.layout 2))) s1
    )


{-| A word-arm STRING LITERAL's cell (area A) and where its length lives (area
D): body unit 0 is the byte pointer, body unit `lenFieldWord` is the length.

THE BYTES STAY THE STATIC DATA SYMBOL (perf word-arm-rawroot item 1 keeps it
that way): immutable, NUL-terminated, never moved, so there is no cross-heap edge
and nothing to scavenge — exactly as on the val arm.  The cell therefore owns NO
inline bytes and is allocated at TWO units: `Rt.allocRaw(0)` reserves exactly
`[byte pointer | length]`, and its returned byte base is one-past-the-block, so
the body is derived from it like any other (`byteBaseToBody`).

WHY THIS IS NOT `storeWordStringCell`: that writer tags a cell a caller FILLED,
and takes the byte base as the cell's own bytes.  A literal's byte pointer is a
static symbol, so it is written here and the promotion fixup in `Rt.gcScavPtr`
recognises the difference by exactly this: unit 0 names `body + 2 units` iff the
cell owns its bytes.
-}
storeWordStringLiteral : Il.Arg -> Int -> Int -> S -> Result String S
storeWordStringLiteral byteSym nbytes dest s0 =
    let
        ( baseArg, s1 ) =
            midGcAllocSeat "Rt.allocRaw" (Il.Con 0) s0

        ( bodyArg, s2 ) =
            byteBaseToBody baseArg s1

        s3 =
            storeWordBodyWord bodyArg 0 byteSym s2

        s4 =
            storeWordBodyWord bodyArg RtLayout.lenFieldWord (Il.Con nbytes) s3

        ( taggedWord, s5 ) =
            freshTmp s4
    in
    Ok
        (s5
            |> emitValueBin taggedWord Or bodyArg (Il.Con (RtLayout.heapPtrTag s5.c.layout))
            |> storeWordWord (Il.Tmp taggedWord) dest
        )


{-| A word-arm SYMBOL LITERAL's cell (perf word-arm-records R1): a code-2 block
whose body is ONE raw word, the NUL-terminated name pointer.

IT ALLOCATES, AND THAT IS WHY IT IS NOT IN `storeWordCell`.  `storeWordCell`'s
one-word heap arm means the CALLER has already allocated and filled the body —
and the runtime's own word-arm symbol construction says exactly that:
`Rt.intern`/`Rt.intInsertAt` are `vecbody(allocKind(mknum(2), mknum(1)))` +
`wstore(sym, 0, store)` + `mkval(2, sym)`, so their `mkval`'s word IS an
allocated BODY.  A literal's word is the static name pointer, which is a
different thing in the same position.  Routing both through one writer is the
defect shape this arc keeps paying for (a parameter whose MEANING two sites
disagree about), so the two live apart: `mkval(2, body)` keeps the generic arm,
and this writer is named for what it does.  MEASURED, not hypothesised: the
first cut put the allocating branch inside `storeWordCell` and every word-arm
program's link into the runtime's intern path refused (2 words expected, 1
passed) — the refusal was correct, and the lesson is that the two meanings
cannot share a dispatch.

THE SHAPE IS THE RUNTIME'S, MEASURED — NOT THE DESIGN'S.  The design priced this
cell as the STRING cell's twin (`[byte pointer, length]`, two body words, "the
length word kept so `len32(sym)` is honest the day one appears").  The runtime
already builds word-arm symbols, and it builds them with ONE word:
`Rt.intern`/`Rt.intInsertAt`'s word splices are `vecbody(allocKind(mknum(2),
mknum(1)))` + `wstore(sym, 0, store)` + `mkval(2, sym)` — the name pointer
only, because there IS no length reader (`symEq`/`symLess`/`pvZ` walk
NUL-terminated bytes, `deepEq`'s symbol arm is `symEq`).

A two-word LITERAL beside a one-word INTERNED symbol would make `len32(sym)`
honest for literals and an OVERRUN for interned ones — the same off-by-one class
this unit exists to kill, planted by the layout.  So the literal matches the
runtime: ONE word, no length.  That is also why the emitter needs this writer at
all rather than the string cell's: the CODE is the constructor on this arm
(`tagis(v, 2)` reads it), so a symbol written through the string's seat (code 1)
would be indistinguishable from a string — the mixed-representation read this
arm exists to prevent.  The code lives in `Rt.allocSym`'s body, never in a
caller's argument.

THE BYTES ARE STATIC AND SHARED with the `sym:` data def `RawCStr`/`RawDataAddr`
use, so a symbol's bytes are never copied and there is no cross-heap edge.
-}
storeWordSymbolLiteral : Il.Arg -> Int -> S -> Result String S
storeWordSymbolLiteral bytes dest s0 =
    let
        -- THE SEAT TAKES THE BODY WORD COUNT (1: the name pointer).
        ( bodyArg, s1 ) =
            midGcAllocSeat "Rt.allocSym" (Il.Con 1) s0

        s2 =
            storeWordBodyWord bodyArg 0 bytes s1

        ( taggedWord, s3 ) =
            freshTmp s2
    in
    Ok
        (s3
            |> emitValueBin taggedWord Or bodyArg (Il.Con (RtLayout.heapPtrTag s3.c.layout))
            |> storeWordWord (Il.Tmp taggedWord) dest
        )


{-| AREA 5's CELL (perf word-arm-area3rt, and only as much of it as the
construction path needs): a word-arm FLOAT is a code-12 block whose body is the
one f64 word — `heapKindScanned` false, so nothing traces it.

WHY IT IS BUILT HERE AND NOT BY A RUNTIME `mkval(12, ..)`.  A float's single
word is the DOUBLE, not a body base, so it must not go through the cell writer's
one-word rule (which tags a body) — and a `d`-class operand cannot cross the lean
ABI at all, so no runtime seat can receive it.  The shape is therefore the string
cell's: ALLOCATE through a seat that returns the body (`Rt.allocFloat`, code 12,
count 1), store the double at body unit 0 with `stored`, and tag the body.  NO
DETOUR through a scratch slot: MEASURED, the first version boxed the double's
address and called a `Rt.mkFloatCell` seat, which then had to tag its own cell
with `mkval(12, body)` — i.e. it re-entered this writer with a BODY where a
double was expected, and qbe rejected the result (`invalid type for first operand
%t15 in stored`).
-}
storeWordFloatCell : List Il.Arg -> Int -> S -> Result String S
storeWordFloatCell words dest s0 =
    case words of
        [ f ] ->
            let
                ( bodyArg, s1 ) =
                    midGcAllocSeat "Rt.allocFloat" (Il.Con 1) s0

                ( a, s2 ) =
                    freshTmp s1

                s3 =
                    emit (Bin (Just a) L Add bodyArg (Il.Con (RtLayout.heapBodyUnitOffset s2.c.layout 0))) s2
                        |> emit (Store StoreD f (Il.Tmp a))

                ( taggedWord, s4 ) =
                    freshTmp s3
            in
            Ok
                (s4
                    |> emitValueBin taggedWord Or bodyArg (Il.Con (RtLayout.heapPtrTag s4.c.layout))
                    |> storeWordWord (Il.Tmp taggedWord) dest
                )

        _ ->
            Err (wordArmUnsupported (wordArea "AREA 5 (FLOATS)" "a float cell that is not exactly one float word"))


{-| AREA 5: `fload(v)` ON THE WORD ARM — the f64 at body unit 0 of a code-12
cell, read as a `d` operand.

WHY A SHAPE TEST AND NOT A BLIND UNTAG.  On the val arm `fload` reads
`slot + 8` of ANY Value: a 40-byte record always has a payload word there, so a
mistagged argument answers garbage BITS rather than a fault.  Under the word arm
there is no such word — `v` is either a tagged heap pointer, a fixnum, or an
immediate — so the read has to name its shape, and the honest answer for the
three non-heap shapes is a LOUD refusal, not the zero the payload reader answers:
`payload(nil, i)` reads an unwritten (zeroed) slot on the val arm, but `fload`
of an immediate would read a DOUBLE out of nothing.

THE REACHABLE DOMAIN IS FLOAT CELLS ONLY, and it is stated rather than assumed:
every `fload` site in `runtime.mid` is a float arm (`Rt.asF` after its
`tagis(x, 12)` test, `Rt.toI32` after the same test, `Rt.fRender` on the value
`Rt.floatText` was handed, and the float arms of `Rt.+ - * f/ < <= > >= =` where
both operands have already been converted by `Rt.asF`).  So the refusal arm is
unreachable from a well-formed program and is there for the mistagged case — the
direction the arc always chooses: loud, never a wrong bit pattern.

THE CODE IS NOT TESTED (only the SHAPE): a word-arm heap block's kind is its
header, and `tagis`/`wordTagIs` is the ONE place a tag is tested.  A second
kind test here would be the duplicate reader this module's own layout note
forbids; the shape test is what the READ requires, and the caller's `tagis` is
what the SEMANTICS requires.
-}
wordFloatPayload : Il.Arg -> S -> ( Il.Arg, S )
wordFloatPayload valueWord s0 =
    let
        ( l, s1 ) =
            wordValueWord valueWord s0

        ( t, s2 ) =
            freshTmp s1

        ( isHeap, s3 ) =
            freshTmp s2

        ( okLbl, s4 ) =
            freshLbl "fltok" s3

        ( badLbl, s5 ) =
            freshLbl "fltbad" s4

        ( r, s6 ) =
            freshTmp s5

        msgText =
            (if s0.c.defunKey == "" then "" else s0.c.defunKey ++ ": ") ++ wordFloatRefusal

        ( msgName, s7 ) =
            freshData ("msg:" ++ msgText)
                (\n -> { name = n, align = Just 8, items = [ DStr msgText, DByte 0 ], export_ = False })
                s6
    in
    ( Il.Tmp r
    , s7
        |> emit (Bin (Just t) W And (Il.Tmp l) (Il.Con s0.c.layout.tagMask))
        |> emit (Cmp (Just isHeap) W Ceq (Il.Tmp t) (Il.Con (RtLayout.heapPtrTag s7.c.layout)))
        |> closeBlock (Jnz (Il.Tmp isHeap) okLbl badLbl)
        |> startBlock badLbl
        |> emit (Call Nothing (Base L) (Il.Sym ("q_" ++ mangle "Rt.die")) [ ArgVal (Base L) (Il.Sym msgName) ])
        |> closeBlock Hlt
        |> startBlock okLbl
        |> (\s8 ->
                let
                    ( bodyArg, s9 ) =
                        wordBodyOf (Il.Tmp l) s8

                    ( a, s10 ) =
                        freshTmp s9
                in
                s10
                    |> emit (Bin (Just a) L Add (Il.Tmp bodyArg) (Il.Con (RtLayout.heapBodyUnitOffset s10.c.layout 0)))
                    |> emit (Load (Just r) D LoadD (Il.Tmp a))
           )
    )


{-| THE DYNAMIC NUMERIC WORD — `mknum`'s own shape, in ONE place.

`w` is a raw `l` operand holding the i64.  A word inside the fixnum bound
becomes the tagged fixnum (`emitFixnumFit` + the shifted store); anything else
is BOXED by `boxWordInt` (fixnum test failed, so `Rt.boxInt` holds the i64 in a
code-13 cell).  `prov` names the writer for the QBE_LOWCENSUS box counter:
`dyn` at the `mknum` cell, `argstage` at a value-ABI call's ARGUMENT STAGING
(F11) — the two seats share this shape so a word cannot get one policy at a
`mknum` and another at a call site.
-}
wordToValue : String -> Il.Arg -> Int -> S -> S
wordToValue prov w dest s0 =
    let
        ( sh, s1 ) =
            freshTmp s0

        ( back, s2 ) =
            freshTmp s1

        ( fits, s3 ) =
            freshTmp s2

        ( okLbl, s4 ) =
            freshLbl "fixok" s3

        ( boxLbl, s5 ) =
            freshLbl "fixbox" s4

        ( joinLbl, s6 ) =
            freshLbl "fixjoin" s5
    in
    s6
        |> emitFixnumFit sh back fits w
        |> closeBlock (Jnz (Il.Tmp fits) okLbl boxLbl)
        |> startBlock boxLbl
        |> (\st -> boxWordInt prov w dest st)
        |> jumpTo joinLbl
        |> startBlock okLbl
        |> storeWordWord (Il.Tmp sh) dest
        |> jumpTo joinLbl
        |> startBlock joinLbl


{-| AREA 4 (perf word-arm-area4): THE BOXING SEAT — store `w` into `dest` as a
BOXED integer, the i64 living in a code-13 heap cell instead of the fixnum's
tag bits.

`w` is a raw `l` operand holding the i64, NOT a Value: the whole reason this
function exists is that `w` does not fit the i61 fixnum, so there is no
fixnum-shaped word to hand over.  `Rt.boxInt` therefore takes a `word` parameter
(its own docstring states why a `val` one would be wrong) and returns the tagged
Value, exactly as `Rt.globalClosure` does — so the result IS the Value and no
untag follows.  (FM-1: `l` on the word arm, the 40-byte aggregate on the value
arm — `rawAbiRetSigClass`/`callResultWord` keep the two shapes one statement.)

THIS IS THE ALLOCATION THE CLASSIFIER CANNOT SEE.  It is a real safepoint, which
is why `Mid/RtLayout.wordMkAllocSeat` answers `Just "Rt.boxInt"` for
`tagNumber`; that table is the one statement `Mid.Rt.unsafeSafepoint` reads.
-}
boxWordInt : String -> Il.Arg -> Int -> S -> S
boxWordInt prov w dest s0 =
    let
        ( vp, s1 ) =
            freshTmp s0

        -- FM-1: on the word arm the call's temp IS the tagged word; on the
        -- value arm it is an ADDRESSABLE aggregate temp, so the one word is
        -- LOADED out of it rather than used directly (the same measured trap
        -- `midGcAllocSeat` records: an aggregate temp used in an integer op
        -- takes its own ADDRESS).
        sCall =
            (setCensus (bump ("boxint_" ++ prov) (bump "boxint_total" s1.c.census) ) s1)
                |> emit (Call (Just vp) (rawAbiRetSigClass s0 "Rt.boxInt") (Il.Sym ("q_" ++ mangle "Rt.boxInt")) [ ArgVal (Base L) w ])

        ( word, s2 ) =
            callResultWord sCall vp
    in
    -- QBE_LOWCENSUS: THIS is the only compiler seat that emits `Rt.boxInt`, so
    -- `prov` names the writer that needed it — `const` (a compile-time word
    -- outside i61), `dyn` (a runtime word whose fixnum round trip failed),
    -- `biglit` (a literal too large for a fixnum) or `argstage` (a raw word
    -- staged as a value-ABI call argument, F11).  The runtime boxes from its
    -- own `mknum` too; those sites are runtime.mid's text, not this counter.
    storeWordWord word dest s2


{-| THE FIXNUM-FIT TEST, in ONE place (VAL-REMOVAL V1/U1c D5).

At 8 bytes the test is the VALUE-WIDTH ROUND TRIP: `%sh =l shl %w, tagBits` then
`%back =l sar %sh, tagBits` must equal `%w` — sound because an 8-byte value word
holds all 64 bits.

At 4 bytes that round trip is NOT the test, it is the SILENT WRONG: the value
word is 32 bits, so `shl` truncates before `sar` ever sees it, and any raw word
whose LOW 32 bits round-trip passes — a heap address above 2^32 (or above 2^29,
where the tag lives) is then handed on as a fixnum and truncated. So the test is
the BOUND, in an `l` compare against the instance's own `wordFixnumLimitOf`
(2^28 at 4 bytes, 2^60 at 8): `-limit <= w <= limit - 1`. The raw word is `l` at
both widths (D1), so this is one compare pair and one `and`.

`%sh` is still the shifted value word at the VALUE width's arithmetic — spelled
`emitValueBin` so the 4-byte arm's `shl` writes the 4-byte word the store
truncates to anyway; at 8 bytes that is the `=l shl` it always was.
-}
emitFixnumFit : String -> String -> String -> Il.Arg -> S -> S
emitFixnumFit sh back fits w s =
    if valueTyOf s.c.layout == W then
        s
            |> emit (Cmp (Just back) L Csge w (Il.Con (0 - RtLayout.wordFixnumLimitOf s.c.layout)))
            |> emit (Cmp (Just fits) L Csle w (Il.Con (RtLayout.wordFixnumLimitOf s.c.layout - 1)))
            |> emit (Bin (Just fits) W And (Il.Tmp fits) (Il.Tmp back))
            -- THE OK ARM STORES `sh`, so the 4-byte arm must DEFINE it — and
            -- what it must define is the TAGGED WORD, exactly as the 8-byte
            -- arm's `shl tagBits` is: the 4-byte READERS untag with
            -- `sar tagBits` (`wordPayloadNum`/`wordPayloadLadder`), so the
            -- writer has to shift.  `=w shl` truncates to the 4-byte word the
            -- store writes, which is exact under the bound the test just
            -- proved (|w| < 2^28 => `w << 3` fits 32 bits).  MEASURED: the
            -- first cut emitted the identity `and -1` here and every fixnum
            -- reached its reader divided by 8 (gcInit's own knobs came back as
            -- 1/8 of themselves, then a low-reservation die).
            |> emitValueBin sh Shl w (Il.Con s.c.layout.tagBits)

    else
        s
            |> emitValueBin sh Shl w (Il.Con s.c.layout.tagBits)
            |> emitValueBin back Sar (Il.Tmp sh) (Il.Con s.c.layout.tagBits)
            |> emitValueCmp fits Ceq (Il.Tmp back) w


{-| THE EXACT i64 OF A HOST `Int`, as an `l` operand — the emission a value at
or beyond 2^53 needs, because `Il.Con` carries a host `Int` and its PRINTING
loses the low digits (`String.fromInt` answers 1152921504606847000 for 2^60 —
MEASURED; the same trap `lowerLitVal`'s `LNumberBig` arm avoids with limbs).

THE SPLIT IS DONE ON THE DECIMAL, NOT BY DIVISION, and that is forced by the
HOST RULE `IntegerLiteral`'s header states: this module's source is compiled by
BOTH hosts — natively (i64) and by stock Elm under node, where `Int` is a double
AND `//` IS `(a/b)|0`, a 32-bit truncation.  So a quotient here is wrong in one
host or unavailable in the other: the first cut of this function used `//` and
MEASURED `2^60 // 2^26 == 0` under node (it emitted `mul 0, 4503599627370496`
and boxed ZERO); the second cut used `floor`, which the SELFHOST surface
language does not have at all (MEASURED: `qbe-bootstrap.sh --status` reported
`err type error at 5220:13: unknown name: floor`).  Both spellings are dead ends
and the reason is the same: division is the thing this host pair disagrees about.

`IntegerLiteral.limbsOf` never divides — it accumulates base-2^26 limbs from the
DIGITS with multiply-add, whose intermediates stay under 2^31 so both hosts agree
exactly.  So the split goes through the decimal: `String.fromInt n`, which is
EXACT for every `Int` this function can be handed, because `SmallInteger` is
bounded at 2^53 and every integer up to 2^53 is an exact double AND prints
exactly.  (A host `Int` above that cannot reach here: `Il.Con` values come from
`SmallInteger`, whose invariant the parser enforces lexically.  If that invariant
were ever violated the digits would round under node — the class only the fixed
point catches — which is why the invariant, not this function, is the guarantee.)

Three base-2^26 limbs, `2^26` and `2^52` exact constants, and the intermediate
products WRAP in two's complement — exactly the i64 bit pattern wanted.  A
NEGATIVE `n` is `0 - v`, the same wrap `lowerLitVal` uses.

An `n` whose digits will not parse cannot happen (`String.fromInt` is canonical);
`Nothing` therefore answers the zero limb triple and the caller still emits a
well-formed word, so a violation surfaces as a wrong NUMBER rather than as
malformed .ssa.
-}
emitExactWord : Int -> S -> ( Il.Arg, S )
emitExactWord n s0 =
    let
        ( l0, s1 ) =
            freshTmp s0

        ( l1, s2 ) =
            freshTmp s1

        ( l2, s3 ) =
            freshTmp s2

        ( t1, s4 ) =
            freshTmp s3

        ( t2, s5 ) =
            freshTmp s4

        ( t3, s6 ) =
            freshTmp s5

        ( t4, s7 ) =
            freshTmp s6

        ( t5, s8 ) =
            freshTmp s7

        -- the split, from the DECIMAL (see the doc comment): no division, so it
        -- is exact on both hosts.  The fallback triple is all zeros rather than
        -- a refusal, so a violation shows up as a wrong number, not as .ssa
        -- that will not assemble.
        limbs =
            case IntegerLiteral.limbsOf (String.fromInt n) of
                Just l ->
                    l

                Nothing ->
                    { negative = False, l0 = 0, l1 = 0, l2 = 0 }

        limb0 =
            limbs.l0

        limb1 =
            limbs.l1

        limb2 =
            limbs.l2

        s9 =
            s8
                |> emit (Bin (Just t1) L Mul (Il.Con limb1) (Il.Con 67108864))
                |> emit (Bin (Just t2) L Add (Il.Tmp t1) (Il.Con limb0))
                |> emit (Bin (Just t3) L Mul (Il.Con limb2) (Il.Con 4503599627370496))
                |> emit (Bin (Just t4) L Add (Il.Tmp t3) (Il.Tmp t2))

        s10 =
            if n < 0 then
                emit (Bin (Just t5) L Sub (Il.Con 0) (Il.Tmp t4)) s9

            else
                s9
    in
    ( (if n < 0 then Il.Tmp t5 else Il.Tmp t4), s10 )


{-| One BODY word of a word-arm heap object, at `heapBodyUnitOffset`.  `bodyArg`
IS the body address — what the allocation seats return. -}
storeWordBodyWord : Il.Arg -> Int -> Il.Arg -> S -> S
storeWordBodyWord bodyArg word value s0 =
    let
        ( a, s1 ) =
            freshTmp s0
    in
    s1
        |> emit (Bin (Just a) L Add bodyArg (Il.Con (RtLayout.heapBodyUnitOffset s0.c.layout word)))
        |> emitValueStore value (Il.Tmp a)


{-| S3 (VR3b3 FIX): the vec family's input contract is a RAW ELEMENT-ARRAY
ADDRESS, and on the word arm nothing can produce one: `payload(v, 0)` yields the
first body VALUE WORD (a tagged value), and `elemAddr` would then use a tagged
address as a base - a misaligned read into the wrong object.  The constructors
refuse loudly (`wordCellRefusal`), but a pure READER (`Rt.deepEq`, `Rt.revGo`)
contains no constructor, so once AREA 6 lands it would lower and read wrong.
Refused by name until `vecload`/`vecstore` are re-expressed over the word arm's
body (a real port, not a stride).
-}
wordVecRefusal : String -> String -> String
wordVecRefusal who what =
    wordArmUnsupported
        (wordArea
            "AREA 3 (PAYLOAD ACCESS)"
            ((if who == "" then "" else who ++ ": ")
                ++ "`"
                ++ what
                ++ "` - its input contract is a raw element-array address, which on the word arm nothing can produce: `payload(v, 0)` yields the first body VALUE WORD (a tagged value), so `elemAddr` would use a tagged address as a base and read into the wrong object"
            )
        )


{-| AREA B/D: the i32 FIELD of a word-arm payload word — the LOW HALF of body
unit `i`, read AT ITS ADDRESS.  Deliberately NOT `wordPayloadWord` followed by a
load: that function LOADS the 8-byte body word, so a second load would
dereference its VALUE (MEASURED: `payload32(s, 1)` emitted `movq 8(%rax), %rax`
then `movl (%rax), %eax`, i.e. it loaded the length 6 and then read memory at
address 6 — a SEGV, found by the len probe the moment it ran).

The shape test is the same tag test, and a word that is not a heap object
REFUSES: an i32 FIELD exists only in a heap body (a fixnum's value lives in a
register, and the val-arm sites that read `payload32` of a boolean are AREA 2's
boolean test, which the word arm does on the TAG, not on a payload field).
-}
wordPayloadField32 : PayloadHint -> Il.Arg -> Int -> S -> ( Il.Arg, S )
wordPayloadField32 hint base word s0 =
    case hint of
        PAny ->
            wordPayloadField32Ladder base word s0

        PNum ->
            wordPayloadField32Num base word s0

        PFixnum ->
            -- A PROVEN FIXNUM, word 0 only (`mknum!` says the word fits i61,
            -- nothing about a body unit): `sar`, then the low half exactly as
            -- the ladder's fixnum arm takes it.
            if word == 0 then
                let
                    ( l, s1 ) =
                        wordValueWord base s0

                    ( w32, s2 ) =
                        freshTmp s1

                    ( r, s3 ) =
                        freshTmp s2
                in
                ( Il.Tmp r
                , s3
                    |> emitValueBin w32 Sar (Il.Tmp l) (Il.Con s1.c.layout.tagBits)
                    |> emit (Bin (Just w32) W And (Il.Tmp w32) (Il.Con -1))
                    |> emit (Unary (Just r) L Extsw (Il.Tmp w32))
                )

            else
                wordPayloadField32Ladder base word s0


{-| THE PNum FIELD READ (perf payload u2): a number's i32 field.  Fixnum ->
`sar` + low half, heap -> the body word's low half, anything else -> 0.  NO
boolean arm and NO refusal: a `PNum` producer is a number or nil.

THE BOOLEAN ARM IS WHAT MAKES THIS A SEPARATE SHAPE RATHER THAN A SHORTER
LADDER: the ladder must answer `payload32(mkbool(x), 0)` (Rt.main's count read),
and a boolean is not a `PNum` producer, so a hinted site can never be handed one
without the hint being wrong.
-}
wordPayloadField32Num : Il.Arg -> Int -> S -> ( Il.Arg, S )
wordPayloadField32Num base word s0 =
    let
        ( l, s1 ) =
            wordValueWord base s0

        ( t, s2 ) =
            freshTmp s1

        ( isFix, s3 ) =
            freshTmp s2

        ( isHeap, s4 ) =
            freshTmp s3

        ( heapLbl, s5 ) =
            freshLbl "f2heap" s4

        ( zeroLbl, s6 ) =
            freshLbl "f2zero" s5

        ( joinLbl, s7 ) =
            freshLbl "f2join" s6

        ( fixLbl, s8 ) =
            freshLbl "f2fix" s7

        ( chkLbl, s9 ) =
            freshLbl "f2chk" s8

        ( r, s10 ) =
            freshTmp s9

        ( rw, s10b ) =
            freshTmp s10

        s11 =
            s10b |> emit (Bin (Just t) W And (Il.Tmp l) (Il.Con s10b.c.layout.tagMask))

        s12 =
            if word == 0 then
                s11
                    |> emit (Cmp (Just isFix) W Ceq (Il.Tmp t) (Il.Con s10b.c.layout.tagNumber))
                    |> closeBlock (Jnz (Il.Tmp isFix) fixLbl chkLbl)
                    |> startBlock chkLbl

            else
                s11

        s13 =
            s12
                |> emit (Cmp (Just isHeap) W Ceq (Il.Tmp t) (Il.Con (RtLayout.heapPtrTag s12.c.layout)))
                |> closeBlock (Jnz (Il.Tmp isHeap) heapLbl zeroLbl)
                |> startBlock zeroLbl
                |> emit (Bin (Just rw) W Xor (Il.Tmp t) (Il.Tmp t))
                |> emit (Unary (Just r) L Extsw (Il.Tmp rw))
                |> jumpTo joinLbl
                |> startBlock heapLbl

        s14 =
            let
                ( bodyArg, sa ) =
                    wordBodyOf (Il.Tmp l) s13

                ( a, sb ) =
                    freshTmp sa

                ( wT, sc ) =
                    freshTmp sb
            in
            sc
                |> emit (Bin (Just a) L Add (Il.Tmp bodyArg) (Il.Con (RtLayout.heapBodyUnitOffset sc.c.layout word)))
                |> emit (Load (Just wT) W LoadW (Il.Tmp a))
                |> emit (Unary (Just r) L Extsw (Il.Tmp wT))
                |> jumpTo joinLbl

        s15 =
            if word == 0 then
                let
                    ( w32, sa ) =
                        freshTmp (startBlock fixLbl s14)
                in
                sa
                    |> emitValueBin w32 Sar (Il.Tmp l) (Il.Con s14.c.layout.tagBits)
                    |> emit (Bin (Just w32) W And (Il.Tmp w32) (Il.Con -1))
                    |> emit (Unary (Just r) L Extsw (Il.Tmp w32))
                    |> jumpTo joinLbl

            else
                s14

        s16 =
            s15 |> startBlock joinLbl
    in
    ( Il.Tmp r, s16 )


{-| THE FIELD LADDER — the `PAny` read, and the base tree's emit byte for byte. -}
wordPayloadField32Ladder : Il.Arg -> Int -> S -> ( Il.Arg, S )
wordPayloadField32Ladder base word s0 =
    let
        ( l, s1 ) =
            wordValueWord base s0

        ( t, s2 ) =
            freshTmp s1

        ( isFix, s3 ) =
            freshTmp s2

        ( isTrue, s3c ) =
            freshTmp s3

        ( isFalse, s3d ) =
            freshTmp s3c

        ( isBool, s4 ) =
            freshTmp s3d

        ( isHeap, s5 ) =
            freshTmp s4

        ( heapLbl, s6 ) =
            freshLbl "fheap" s5

        ( badLbl, s7 ) =
            freshLbl "fbad" s6

        ( joinLbl, s8 ) =
            freshLbl "fjoin" s7

        ( fixLbl, s9 ) =
            freshLbl "ffix" s8

        ( boolLbl, s10 ) =
            freshLbl "fbool" s9

        ( chkLbl, s11 ) =
            freshLbl "fchk" s10

        ( chk2Lbl, s11b ) =
            freshLbl "fchk2" s11

        ( r, s12 ) =
            freshTmp s11b

        msgText =
            (if s0.c.defunKey == "" then "" else s0.c.defunKey ++ ": ") ++ wordField32Refusal

        ( msgName, s13 ) =
            freshData ("msg:" ++ msgText)
                (\n -> { name = n, align = Just 8, items = [ DStr msgText, DByte 0 ], export_ = False })
                s12

        -- 1. the tag, then the IMMEDIATE arms (word 0 only) and the heap arm.
        --
        -- THE FIXNUM ARM IS A REAL PORT, NOT A RELAXATION (perf
        -- word-arm-area3rt).  `payload32(v, 0)` on a NUMBER is an idiom the
        -- runtime uses constantly (`payload32(found, 0)` in Rt.main reads the
        -- low half of a count returned as a fixnum): on the val arm it is a
        -- 32-bit LOAD of the payload word, which works for any Value.  A
        -- fixnum's word 0 on the word arm is its value in a register, so the
        -- same read is the low 32 bits of the arithmetic-shifted value,
        -- SIGN-EXTENDED exactly as the val arm's `loadw` + `extsw` is.
        --
        -- THE BOOLEAN ARM IS THE VAL ARM'S FIELD, PORTED.  A val-arm boolean is
        -- `{tag 3, payload word 0 = 1 | 0}`, so `payload32(b, 0)` is its FLAG;
        -- the word arm's boolean is an IMMEDIATE whose flag is the tag itself
        -- (`...011` true, `...100` false), so the same read is `t == tagTrue`
        -- as a word.
        --
        -- MEASURED (each cost one run of a real binary): without the fixnum
        -- arm, `main = 7` dies at Rt.main's first `payload32` of a count;
        -- without the boolean arm it dies in `Rt.cStrEq`, which returns
        -- `payload32(eq, 0)` of its own boolean.
        s14 =
            s13
                |> emit (Bin (Just t) W And (Il.Tmp l) (Il.Con s13.c.layout.tagMask))
                |> (\st ->
                        if word == 0 then
                            st
                                |> emit (Cmp (Just isFix) W Ceq (Il.Tmp t) (Il.Con s13.c.layout.tagNumber))
                                |> closeBlock (Jnz (Il.Tmp isFix) fixLbl chkLbl)
                                |> startBlock chkLbl
                                -- A BOOLEAN HAS **TWO** IMMEDIATES: `...011`
                                -- true and `...100` false.  Testing only
                                -- tagTrue let FALSE fall through to the heap
                                -- test and die — MEASURED: Rt.metaGo answers
                                -- `mkbool(0)` on a miss and Rt.main's
                                -- `payload32(found, 0)` killed the first run of
                                -- a real binary.
                                |> emit (Cmp (Just isTrue) W Ceq (Il.Tmp t) (Il.Con s13.c.layout.tagTrue))
                                |> emit (Cmp (Just isFalse) W Ceq (Il.Tmp t) (Il.Con s13.c.layout.tagFalse))
                                |> emit (Bin (Just isBool) W Or (Il.Tmp isTrue) (Il.Tmp isFalse))
                                |> closeBlock (Jnz (Il.Tmp isBool) boolLbl chk2Lbl)
                                |> startBlock chk2Lbl

                        else
                            st
                   )

        -- 2. a heap object, or the loud refusal.
        s15 =
            s14
                |> emit (Cmp (Just isHeap) W Ceq (Il.Tmp t) (Il.Con (RtLayout.heapPtrTag s14.c.layout)))
                |> closeBlock (Jnz (Il.Tmp isHeap) heapLbl badLbl)
                |> startBlock badLbl
                |> emit (Call Nothing (Base L) (Il.Sym ("q_" ++ mangle "Rt.die")) [ ArgVal (Base L) (Il.Sym msgName) ])
                |> closeBlock Hlt
                |> startBlock heapLbl

        -- 3. the heap arm: the LOW HALF of body unit `word`, sign-extended.
        s16 =
            let
                ( bodyArg, sa ) =
                    wordBodyOf (Il.Tmp l) s15

                ( a, sb ) =
                    freshTmp sa

                ( wT, sc ) =
                    freshTmp sb
            in
            sc
                |> emit (Bin (Just a) L Add (Il.Tmp bodyArg) (Il.Con (RtLayout.heapBodyUnitOffset sc.c.layout word)))
                |> emit (Load (Just wT) W LoadW (Il.Tmp a))
                |> emit (Unary (Just r) L Extsw (Il.Tmp wT))
                |> jumpTo joinLbl

        -- 4. the fixnum arm (word 0 only): shift the tag bits off, then take the
        -- low half.  The `W And -1` is how this file narrows an `l` temp to the
        -- `w` class (`extsw` takes a word); it is the same trick `readTag` uses
        -- for its mask.
        s17 =
            if word == 0 then
                -- THE FRESH TEMP MUST COME FROM THE STATE THE EMIT CHAIN RETURNS
                -- (perf word-arm-surface).  MEASURED: allocating `w32` in a
                -- `let` whose state was then DISCARDED (the chain started from
                -- `s16` again) left the counter one behind, so the NEXT
                -- `payload32` in the same defun was handed the same number — and
                -- because this arm defines it `l` (`sar`) and then `w` (`and`),
                -- qbe rejected the module: "invalid type for first operand
                -- %t250 in and".  One `payload32` per defun never showed it;
                -- `case s of "hi" -> ..` does (two reads in one body).
                let
                    ( w32, sa ) =
                        freshTmp (startBlock fixLbl s16)
                in
                sa
                    |> emitValueBin w32 Sar (Il.Tmp l) (Il.Con s13.c.layout.tagBits)
                    |> emit (Bin (Just w32) W And (Il.Tmp w32) (Il.Con -1))
                    |> emit (Unary (Just r) L Extsw (Il.Tmp w32))
                    |> jumpTo joinLbl

            else
                s16

        -- 5. the boolean arm (word 0 only): the flag IS the tag, so the field is
        -- the ALREADY-COMPUTED compare result (`isBool`, 0/1 in the `w` class),
        -- widened to the word class exactly as the other arms' fields are.
        s18 =
            if word == 0 then
                s17
                    |> startBlock boolLbl
                    |> emit (Unary (Just r) L Extsw (Il.Tmp isTrue))
                    |> jumpTo joinLbl

            else
                s17

        s19 =
            s18 |> startBlock joinLbl
    in
    ( Il.Tmp r, s19 )


{-| The i32-field refusal's message: an i32 field is a body unit, so a word that
is not a heap object has none. -}
wordField32Refusal : String
wordField32Refusal =
    "qbe-rt: word arm: i32 field read on a word that is not a heap object (...001) - a fixnum's value lives in a register and has no field, and an immediate (nil/true/false/error) has no body. Refusing."


-- THE `mknum` OVERFLOW REFUSAL IS GONE (perf word-arm-area4).  It used to say
-- "boxing onto the heap is AREA 4's overflow path, which does not exist yet";
-- the path exists, so `storeWordCell`'s failure branch BOXES the wrapped i64 and
-- nothing emits that message any more.  The definition is deleted rather than
-- left standing: a refusal string no code path can emit reads like a behaviour
-- the runtime still has, which is exactly the kind of stale text this unit's
-- AREA 4 review asked to be cleaned up.


{-| AREA B: the loud refusal a payload read emits when the word it was handed is
neither a fixnum nor a heap object.  ASCII only (the emitted data item is a
surface-language string literal, and a non-ASCII byte there is a parse error the
val arm never sees — MEASURED at VR3c). -}
wordPayloadRefusal : String
wordPayloadRefusal =
    "qbe-rt: word arm: payload read on a word that is neither a fixnum (...000) nor a heap object (...001) - nil/true/false/error have no payload, so this would read another layout's bits. Refusing."


{-| AREA 5: the loud refusal `fload` emits under the word arm when the word it
was handed is not a heap object.  ASCII only, for `wordPayloadRefusal`'s reason
(the emitted data item is a surface-language string literal).
-}
wordFloatRefusal : String
wordFloatRefusal =
    "qbe-rt: word arm: fload on a word that is not a heap object - a word-arm float is a code-12 [hdr | f64] cell, so its double lives in the cell's body unit 0; a fixnum or an immediate has no f64 word to read, and reading one out of the tag bits would print a wrong number. Refusing."


{-| AREA B, THE ONE PAYLOAD-WORD READER.  Under the word arm a payload word is
NOT a shifted field offset of a 40-byte record: it is a SHAPE, decided by the
value's low tag, and each shape reads different bytes.

  * `...000` fixnum: the payload IS the value, arithmetic-shifted DOWN out of
    the tag bits (`SAR`), and it exists only at word 0.
  * `...001` heap object: untag, step past the 2-word header, step `word` body
    units in, load 8 bytes.
  * anything else (nil, true, false, error, reserved): REFUSE, loudly.  Those
    have no payload word at all, so the val arm's blind read here is exactly the
    silent read of another layout's bytes this arm must not reproduce.

The two shapes need a branch (there is no arithmetic that covers both), and QBE
has no `phi`, so the ONE result temp is assigned in each arm and used after the
join — QBE's own SSA construction handles that.
-}
wordPayloadWord : PayloadHint -> Il.Arg -> Int -> S -> ( Il.Arg, S )
wordPayloadWord hint base word s0 =
    case hint of
        PAny ->
            wordPayloadLadder base word s0

        PNum ->
            wordPayloadNum base word s0

        PFixnum ->
            -- A PROVEN FIXNUM: THE WHOLE READ IS `sar`.  `mknum!(w)` already
            -- asserted the round trip (and dies by name when it fails), so the
            -- tag bits are the only thing to take off, there is no second shape
            -- to branch to, and there is nothing left to refuse.  A fixnum has
            -- a payload word at word 0 only, so a `word` index above 0 keeps
            -- the ladder: the assertion says nothing about a body unit.
            if word == 0 then
                let
                    ( l, s1 ) =
                        wordValueWord base s0

                    ( r, s2 ) =
                        freshTmp s1

                    s3 =
                        emitValueBin r Sar (Il.Tmp l) (Il.Con s1.c.layout.tagBits) s2

                    -- THE PAYLOAD IS A VALUE WORD, AND EVERY CALLER WANTS A
                    -- `word` (VAL-REMOVAL V1/U1c-2a): at 4 bytes the `sar` is a
                    -- `w` temp and must be sign-extended into `l` (exact — the
                    -- payload is an i32); at 8 bytes `widenToL` is the identity
                    -- and this is the ONE instruction the seat always emitted.
                    ( rL, s4 ) =
                        widenToL r s3
                in
                ( Il.Tmp rL, s4 )

            else
                wordPayloadLadder base word s0


{-| THE LADDER — the `PAny` read, and the base tree's emit byte for byte. -}
wordPayloadLadder : Il.Arg -> Int -> S -> ( Il.Arg, S )
wordPayloadLadder base word s0 =
    let
        ( l, s1 ) =
            wordValueWord base s0

        ( t, s2 ) =
            freshTmp s1

        ( isFix, s3 ) =
            freshTmp s2

        ( isHeap, s4 ) =
            freshTmp s3

        ( isNil, s4b ) =
            freshTmp s4

        ( isTrue, s4c ) =
            freshTmp s4b

        ( isFalse, s4d ) =
            freshTmp s4c

        ( isZeroTag, s4e ) =
            freshTmp s4d

        ( heapLbl, s5 ) =
            freshLbl "pheap" s4e

        ( badLbl, s6 ) =
            freshLbl "pbad" s5

        ( zeroLbl, s6b ) =
            freshLbl "pzero" s6

        ( joinLbl, s7 ) =
            freshLbl "pjoin" s6b

        ( fixLbl, s8 ) =
            freshLbl "pfix" s7

        ( chkLbl, s9 ) =
            freshLbl "pchk" s8

        ( chk2Lbl, s9b ) =
            freshLbl "pchk2" s9

        ( r, s10 ) =
            freshTmp s9b

        ( rw, s10b ) =
            freshTmp s10

        msgText =
            (if s0.c.defunKey == "" then "" else s0.c.defunKey ++ ": ") ++ wordPayloadRefusal

        ( msgName, s11 ) =
            freshData ("msg:" ++ msgText)
                (\n -> { name = n, align = Just 8, items = [ DStr msgText, DByte 0 ], export_ = False })
                s10b

        -- 1. the tag, and the FIRST branch: a fixnum (word 0 only) or not.
        s12 =
            emit (Bin (Just t) W And (Il.Tmp l) (Il.Con s11.c.layout.tagMask)) s11

        s13 =
            if word == 0 then
                s12
                    |> emit (Cmp (Just isFix) W Ceq (Il.Tmp t) (Il.Con s11.c.layout.tagNumber))
                    |> closeBlock (Jnz (Il.Tmp isFix) fixLbl chkLbl)
                    |> startBlock chkLbl

            else
                s12

        -- 2. a heap object, an IMMEDIATE, or the loud refusal.
        --
        -- THE IMMEDIATE ARM IS THE VAL ARM'S VALUE, PORTED (perf
        -- word-arm-area3rt).  On the val arm `payload(nil, i)`,
        -- `payload(true, i)` and `payload(false, i)` all read an UNWRITTEN
        -- payload word, i.e. ZERO — the slot is zeroed at frame entry and the
        -- tag write is the whole of `mknil`/`mkbool`.  Sites lean on that
        -- (`Rt.main`'s `payload(prc, 0) != 0`), so the faithful twin is 0, not
        -- a refusal.  ERROR is NOT here: its payload word 0 is a real message
        -- pointer on the val arm, so a word-arm error has no equivalent read
        -- and still refuses by name.
        s14 =
            s13
                |> emit (Cmp (Just isHeap) W Ceq (Il.Tmp t) (Il.Con (RtLayout.heapPtrTag s11.c.layout)))
                |> closeBlock (Jnz (Il.Tmp isHeap) heapLbl chk2Lbl)
                |> startBlock chk2Lbl
                |> emit (Cmp (Just isNil) W Ceq (Il.Tmp t) (Il.Con s11.c.layout.tagNil))
                |> emit (Cmp (Just isTrue) W Ceq (Il.Tmp t) (Il.Con s11.c.layout.tagTrue))
                |> emit (Cmp (Just isFalse) W Ceq (Il.Tmp t) (Il.Con s11.c.layout.tagFalse))
                |> emit (Bin (Just isZeroTag) W Or (Il.Tmp isNil) (Il.Tmp isTrue))
                |> emit (Bin (Just isZeroTag) W Or (Il.Tmp isZeroTag) (Il.Tmp isFalse))
                |> closeBlock (Jnz (Il.Tmp isZeroTag) zeroLbl badLbl)
                |> startBlock badLbl
                |> emit (Call Nothing (Base L) (Il.Sym ("q_" ++ mangle "Rt.die")) [ ArgVal (Base L) (Il.Sym msgName) ])
                |> closeBlock Hlt
                |> startBlock zeroLbl
                -- `r` is a VALUE-width temp in every arm of this ladder, so the
                -- zero is built in its OWN `w` temp and re-entered as a value
                -- word (`and -1` at 4 bytes, `extsw` at 8) — a temp has ONE
                -- class in QBE, and MEASURED: assigning it in both classes makes
                -- the assembler reject the shift in the fixnum arm ("invalid type
                -- for first operand %t28 in shl").  The widen to the `l` the
                -- caller needs happens ONCE, at the join (`emitWordExtend`).
                |> emit (Bin (Just rw) W Xor (Il.Tmp t) (Il.Tmp t))
                |> emitValueExtend r (Il.Tmp rw)
                |> jumpTo joinLbl
                |> startBlock heapLbl

        -- 3. the heap arm: untag, past the header, `word` units in.
        s15 =
            let
                ( bodyArg, sa ) =
                    wordBodyOf (Il.Tmp l) s14

                ( a, sb ) =
                    freshTmp sa
            in
            sb
                |> emit (Bin (Just a) L Add (Il.Tmp bodyArg) (Il.Con (RtLayout.heapBodyUnitOffset sb.c.layout word)))
                |> emitValueLoad r (Il.Tmp a)
                |> jumpTo joinLbl

        -- 4. the fixnum arm (word 0 only): shift the tag bits off.
        s16 =
            if word == 0 then
                s15
                    |> startBlock fixLbl
                    |> emitValueBin r Sar (Il.Tmp l) (Il.Con s11.c.layout.tagBits)
                    |> jumpTo joinLbl

            else
                s15

        s17 =
            s16 |> startBlock joinLbl

        -- ONE widen at the join: every arm above lands `r` as a VALUE word, and
        -- the caller adds it to (or stores it at) an ADDRESS, which is `l`.
        -- At 8 bytes this names `r` itself and emits nothing (byte-identical).
        ( rL, s18 ) =
            widenToL r s17
    in
    ( Il.Tmp rL, s18 )


{-| THE `PNum` READ (perf payload u2): the operand is provably a NUMBER, so the
tag test has two arms and NO refusal.

  * `...000` fixnum: `sar` (word 0 only — a fixnum has no body unit).
  * `...001` heap object: the body word, as the ladder reads it.
  * anything else: `0`.  A `PNum` producer is `mknum`/`mknum!`/`mknil` (or a
    conditional VALUE over them), and on this arm `mknil`'s payload word is
    exactly what the ladder's own immediate arm answers — the val arm's
    unwritten slot, i.e. zero — so the faithful read of `nil` is 0 and there is
    nothing here to refuse.  That is the whole saving: two branches instead of
    six compares, no die call and no refusal data item.
-}
wordPayloadNum : Il.Arg -> Int -> S -> ( Il.Arg, S )
wordPayloadNum base word s0 =
    let
        ( l, s1 ) =
            wordValueWord base s0

        ( t, s2 ) =
            freshTmp s1

        ( isFix, s3 ) =
            freshTmp s2

        ( isHeap, s4 ) =
            freshTmp s3

        ( heapLbl, s5 ) =
            freshLbl "nheap" s4

        ( zeroLbl, s6 ) =
            freshLbl "nzero" s5

        ( joinLbl, s7 ) =
            freshLbl "njoin" s6

        ( fixLbl, s8 ) =
            freshLbl "nfix" s7

        ( chkLbl, s9 ) =
            freshLbl "nchk" s8

        ( r, s10 ) =
            freshTmp s9

        ( rw, s10b ) =
            freshTmp s10

        -- 1. the tag, and (word 0 only) the fixnum branch.
        s11 =
            s10b |> emit (Bin (Just t) W And (Il.Tmp l) (Il.Con s10b.c.layout.tagMask))

        s12 =
            if word == 0 then
                s11
                    |> emit (Cmp (Just isFix) W Ceq (Il.Tmp t) (Il.Con s10b.c.layout.tagNumber))
                    |> closeBlock (Jnz (Il.Tmp isFix) fixLbl chkLbl)
                    |> startBlock chkLbl

            else
                s11

        -- 2. a heap object, or ZERO.  No die arm: a `PNum` value is a number or
        -- nil, and both have an answer.
        s13 =
            s12
                |> emit (Cmp (Just isHeap) W Ceq (Il.Tmp t) (Il.Con (RtLayout.heapPtrTag s12.c.layout)))
                |> closeBlock (Jnz (Il.Tmp isHeap) heapLbl zeroLbl)
                |> startBlock zeroLbl
                -- the `w`-class zero, re-entered as a value word exactly as the
                -- ladder's zero arm is (the widen to `l` is at the join)
                |> emit (Bin (Just rw) W Xor (Il.Tmp t) (Il.Tmp t))
                |> emitValueExtend r (Il.Tmp rw)
                |> jumpTo joinLbl
                |> startBlock heapLbl

        -- 3. the heap arm: untag, past the header, `word` units in.
        s14 =
            let
                ( bodyArg, sa ) =
                    wordBodyOf (Il.Tmp l) s13

                ( a, sb ) =
                    freshTmp sa
            in
            sb
                |> emit (Bin (Just a) L Add (Il.Tmp bodyArg) (Il.Con (RtLayout.heapBodyUnitOffset sb.c.layout word)))
                |> emitValueLoad r (Il.Tmp a)
                |> jumpTo joinLbl

        -- 4. the fixnum arm (word 0 only).
        s15 =
            if word == 0 then
                s14
                    |> startBlock fixLbl
                    |> emitValueBin r Sar (Il.Tmp l) (Il.Con s10b.c.layout.tagBits)
                    |> jumpTo joinLbl

            else
                s14

        s16 =
            s15 |> startBlock joinLbl

        ( rL, s17 ) =
            widenToL r s16
    in
    ( Il.Tmp rL, s17 )


{-| AREA 3, THE ELEMENT COUNT ON THE WORD ARM (perf word-arm-area3rt, the
review's BLOCKER 2).

A word-arm vector's length is NOT in the body — the body IS the elements — so it
lives where the ALLOCATOR put it: the GC header's count word, one word before the
body (`gcAlloc`: `wstore(cursor, -1, countW)`).  `RtLayout` states the header's
shape (`heapHeaderOffset` = -16 for word 0), so the count word's address is
`body + heapHeaderOffset + wordBytes` — written as that sum rather than a second
constant, so a header that ever gains a word moves this reader with it.

THE SHAPE FORK IS `wordVecBody`'s, and for the same reason: a fixnum's "count" is
not a length (it has no elements), and an immediate has neither — both REFUSE
loudly.  Only a heap object answers, and it answers from the header.

WHY THIS IS A SEPARATE READER FROM `len32`: a string's payload word 1 is its BYTE
length on the val arm, but the header's count for a word-arm string is
`2 + ceil(bytes/8)` — body WORDS (the byte pointer, the length, then the bytes,
which are INLINE since perf word-arm-rawroot item 1), a different number.  A
single reader would have to know the code, and `payload32`-shaped code has no way
to ask; so the two reads are two names and the runtime's sites are classified one
by one.  Nothing reads `veclen` of a string today, and this is the number it
would answer.
-}
wordVecLen : Il.Arg -> S -> ( Il.Arg, S )
wordVecLen base s0 =
    let
        ( l, s1 ) =
            wordValueWord base s0

        ( t, s2 ) =
            freshTmp s1

        ( isHeap, s3 ) =
            freshTmp s2

        ( heapLbl, s4 ) =
            freshLbl "lheap" s3

        ( badLbl, s5 ) =
            freshLbl "lbad" s4

        ( joinLbl, s6 ) =
            freshLbl "ljoin" s5

        ( r, s7 ) =
            freshTmp s6

        ( wT, s8 ) =
            freshTmp s7

        msgText =
            (if s0.c.defunKey == "" then "" else s0.c.defunKey ++ ": ") ++ wordVecLenRefusal

        ( msgName, s9 ) =
            freshData ("msg:" ++ msgText)
                (\n -> { name = n, align = Just 8, items = [ DStr msgText, DByte 0 ], export_ = False })
                s8

        s10 =
            s9
                |> emit (Bin (Just t) W And (Il.Tmp l) (Il.Con s9.c.layout.tagMask))
                |> emit (Cmp (Just isHeap) W Ceq (Il.Tmp t) (Il.Con (RtLayout.heapPtrTag s9.c.layout)))
                |> closeBlock (Jnz (Il.Tmp isHeap) heapLbl badLbl)
                |> startBlock badLbl
                |> emit (Call Nothing (Base L) (Il.Sym ("q_" ++ mangle "Rt.die")) [ ArgVal (Base L) (Il.Sym msgName) ])
                |> closeBlock Hlt
                |> startBlock heapLbl

        s11 =
            let
                ( bodyArg, sa ) =
                    wordBodyOf (Il.Tmp l) s10

                ( a, sb ) =
                    freshTmp sa
            in
            sb
                |> emit
                    (Bin (Just a) L Add
                        (Il.Tmp bodyArg)
                        -- THE COUNT WORD IS ONE INSTANCE WORD PAST THE HEADER'S
                        -- START, so the step is the LAYOUT's word (`wordBytes`
                        -- is 4 at QBE_WORDWIDTH=32), not the module's 8-byte
                        -- constant: with `RtLayout.wordBytes` this read landed
                        -- at body + 0 at 4 bytes — element 0, a tagged pointer —
                        -- and `veclen` answered 0x0b22e5d1, i.e. the smoke read
                        -- its own first field as a length (MEASURED SIGSEGV in
                        -- Rt.recGetGo).
                        (Il.Con (RtLayout.heapHeaderOffset sb.c.layout + sb.c.layout.wordBytes))
                    )
                |> emit (Load (Just wT) W LoadW (Il.Tmp a))
                |> emit (Unary (Just r) L Extsw (Il.Tmp wT))
                |> jumpTo joinLbl
                |> startBlock joinLbl
    in
    ( Il.Tmp r, s11 )


{-| The `veclen` refusal's message.  ASCII only. -}
wordVecLenRefusal : String
wordVecLenRefusal =
    "qbe-rt: word arm: element count of a word that is not a heap object (...001) - a fixnum is a number and an immediate (nil/true/false/error) is not a collection, so neither has a length; a string's length is len32, not this. Refusing."


{-| AREA 3 (PAYLOAD ACCESS), THE ELEMENT BASE ON THE WORD ARM (perf
word-arm-area3rt).

`vecbody(v)` answers "where do this Value's elements start", and on the word arm
the answer depends on the SHAPE, exactly as a payload read does:

  * `...000` fixnum: the payload IS the base word — this is how a raw C pointer
    travels through the runtime (`mknum(ptr)`), so it is returned
    arithmetic-shifted DOWN out of the tag bits (`SAR`), the exact inverse of
    the write.  A site that handed `payload(v, 0)` to `vecload` on the val arm
    was doing the same thing for the same reason.
  * `...001` heap object: the BODY — the untag (`AND untagMask`) and NOTHING
    ELSE, because the seat-return convention already makes the untagged word the
    body (`RtLayout` THE CONVENTION; `wordBodyOf` is the same one instruction).
    NOT a payload LOAD: the body's first word IS element 0 on this arm, so
    handing element 0 to `vecload` would use a tagged value as an address, which
    is the mixed-representation read this arm exists to prevent.
  * anything else (nil, true, false, error, reserved): REFUSE, loudly.  An
    immediate has no elements, so the val arm's blind `payload(v, 0)` here would
    read another layout's bytes.

The branch structure and the single result temp are `wordPayloadWord`'s (QBE has
no `phi`, so each arm assigns `r` and the join reads it) — the two functions are
SIBLINGS and deliberately not folded into one: a payload read returns the VALUE
WORD at a body unit, this returns the ADDRESS of body unit 0.
-}
wordVecBody : PayloadHint -> Il.Arg -> S -> ( Il.Arg, S )
wordVecBody hint base s0 =
    case hint of
        PAny ->
            wordVecBodyLadder base s0

        PNum ->
            wordVecBodyNum base s0

        PFixnum ->
            -- A PROVEN FIXNUM: the base IS the word (`mknum(ptr)` is how the
            -- runtime's own element bases travel), so the whole read is `sar` —
            -- then the widen to the `l` an ADDRESS needs (the identity at 8
            -- bytes: same temp, no instruction).
            let
                ( l, s1 ) =
                    wordValueWord base s0

                ( r, s2 ) =
                    freshTmp s1

                s3 =
                    emitValueBin r Sar (Il.Tmp l) (Il.Con s1.c.layout.tagBits) s2

                ( rL, s4 ) =
                    widenToL r s3
            in
            ( Il.Tmp rL, s4 )


{-| THE `PNum` ELEMENT BASE (perf payload u2): fixnum -> `sar` (the base word),
heap -> the untag (the body), anything else -> 0.  No refusal: a `PNum` value is
a number or nil, and 0 is the base neither of them has.
-}
wordVecBodyNum : Il.Arg -> S -> ( Il.Arg, S )
wordVecBodyNum base s0 =
    let
        ( l, s1 ) =
            wordValueWord base s0

        ( t, s2 ) =
            freshTmp s1

        ( isFix, s3 ) =
            freshTmp s2

        ( isHeap, s4 ) =
            freshTmp s3

        ( heapLbl, s5 ) =
            freshLbl "bnheap" s4

        ( zeroLbl, s6 ) =
            freshLbl "bnzero" s5

        ( joinLbl, s7 ) =
            freshLbl "bnjoin" s6

        ( fixLbl, s8 ) =
            freshLbl "bnfix" s7

        ( chkLbl, s9 ) =
            freshLbl "bnchk" s8

        ( r, s10 ) =
            freshTmp s9

        ( rw, s10b ) =
            freshTmp s10

        s11 =
            s10b
                |> emit (Bin (Just t) W And (Il.Tmp l) (Il.Con s10b.c.layout.tagMask))
                |> emit (Cmp (Just isFix) W Ceq (Il.Tmp t) (Il.Con s10b.c.layout.tagNumber))
                |> closeBlock (Jnz (Il.Tmp isFix) fixLbl chkLbl)
                |> startBlock chkLbl

        s12 =
            s11
                |> emit (Cmp (Just isHeap) W Ceq (Il.Tmp t) (Il.Con (RtLayout.heapPtrTag s11.c.layout)))
                |> closeBlock (Jnz (Il.Tmp isHeap) heapLbl zeroLbl)
                |> startBlock zeroLbl
                |> emit (Bin (Just rw) W Xor (Il.Tmp t) (Il.Tmp t))
                |> emitValueExtend r (Il.Tmp rw)
                |> jumpTo joinLbl
                |> startBlock heapLbl
                -- the untag AT THE VALUE WIDTH (U1c D2): at 4 bytes `=l and` of
                -- a `w` temp is the "invalid type for first operand" U1b
                -- measured, and the widen to the `l` base address is at the join
                |> emitValueBin r And (Il.Tmp l) (Il.Con (RtLayout.untagMask s11.c.layout))
                |> jumpTo joinLbl
                |> startBlock fixLbl
                |> emitValueBin r Sar (Il.Tmp l) (Il.Con s11.c.layout.tagBits)
                |> jumpTo joinLbl

        s13 =
            s12 |> startBlock joinLbl

        ( rL, s14 ) =
            widenToL r s13
    in
    ( Il.Tmp rL, s14 )


{-| THE ELEMENT-BASE LADDER — the `PAny` read, and the base tree's emit byte for
byte. -}
wordVecBodyLadder : Il.Arg -> S -> ( Il.Arg, S )
wordVecBodyLadder base s0 =
    let
        ( l, s1 ) =
            wordValueWord base s0

        ( t, s2 ) =
            freshTmp s1

        ( isFix, s3 ) =
            freshTmp s2

        ( isHeap, s4 ) =
            freshTmp s3

        ( heapLbl, s5 ) =
            freshLbl "bheap" s4

        ( badLbl, s6 ) =
            freshLbl "bbad" s5

        ( joinLbl, s7 ) =
            freshLbl "bjoin" s6

        ( fixLbl, s8 ) =
            freshLbl "bfix" s7

        ( chkLbl, s9 ) =
            freshLbl "bchk" s8

        ( r, s10 ) =
            freshTmp s9

        ( msgName, s11 ) =
            freshData ("msg:" ++ wordVecBodyRefusal)
                (\n -> { name = n, align = Just 8, items = [ DStr wordVecBodyRefusal, DByte 0 ], export_ = False })
                s10

        -- 1. the tag, and the FIRST branch: a fixnum (a base word) or not.
        s12 =
            s11
                |> emit (Bin (Just t) W And (Il.Tmp l) (Il.Con s11.c.layout.tagMask))
                |> emit (Cmp (Just isFix) W Ceq (Il.Tmp t) (Il.Con s11.c.layout.tagNumber))
                |> closeBlock (Jnz (Il.Tmp isFix) fixLbl chkLbl)
                |> startBlock chkLbl

        -- 2. a heap object, or the loud refusal.
        s13 =
            s12
                |> emit (Cmp (Just isHeap) W Ceq (Il.Tmp t) (Il.Con (RtLayout.heapPtrTag s12.c.layout)))
                |> closeBlock (Jnz (Il.Tmp isHeap) heapLbl badLbl)
                |> startBlock badLbl
                |> emit (Call Nothing (Base L) (Il.Sym ("q_" ++ mangle "Rt.die")) [ ArgVal (Base L) (Il.Sym msgName) ])
                |> closeBlock Hlt
                |> startBlock heapLbl

        -- 3. the heap arm: THE UNTAG **IS** THE BODY.  No header step.
        --
        -- THIS WAS WRONG AND THE `vec` PROBE CAUGHT IT (review BLOCKER 1's fix
        -- earning its keep on its first run): the arm read
        -- `(v AND untagMask) + heapHeaderBytes`, i.e. 16 bytes PAST the body —
        -- element 2 where element 0 was asked for, on every heap object.  The
        -- seat-return convention is what settles it: a seat returns
        -- `mknum(BODY)` and the Value word is `body OR heapPtrTag`, so the
        -- UNTAG *is* the body (`RtLayout`'s THE CONVENTION: body unit 0 is at
        -- offset 0 from it, and the 2-word header sits `heapHeaderOffset` =
        -- -16 BEFORE it).  `wordBodyOf` — what every payload read uses — is the
        -- same one instruction, and a base cannot differ from it.
        --
        -- WHY NO ORACLE SAW IT: no word-arm program can construct a heap vector
        -- yet, so the arm was unexecuted; the diff row runs programs and the
        -- probe set had no element read.  Both are now closed.
        s14 =
            s13
                |> emitValueBin r And (Il.Tmp l) (Il.Con (RtLayout.untagMask s13.c.layout))
                |> jumpTo joinLbl

        -- 4. the fixnum arm: shift the tag bits off.
        s15 =
            s14
                |> startBlock fixLbl
                |> emitValueBin r Sar (Il.Tmp l) (Il.Con s12.c.layout.tagBits)
                |> jumpTo joinLbl

        s16 =
            s15 |> startBlock joinLbl

        -- the base is an ADDRESS: one widen at the join (identity at 8 bytes)
        ( rL, s17 ) =
            widenToL r s16
    in
    ( Il.Tmp rL, s17 )


{-| The `vecbody` refusal's message: an immediate names no elements.  ASCII only
(the emitted data item is a string the runtime prints). -}
wordVecBodyRefusal : String
wordVecBodyRefusal =
    "qbe-rt: word arm: element base of a word that is neither a fixnum nor a heap object (...001) - an immediate (nil/true/false/error) has no elements, so a vecload/vecstore/vecaddr on it would read another layout's bytes. Refusing."


{-| AREA C: THE WORD-ARM TAG TEST (`tagis(v, code)`), the reader VR3c's fix
and its review named as the promissory note.

A VALTAG is what the caller asks about, and under the word arm its ENCODING is
not the valtag (`RtLayout.wordTagShape`):

  * `WordImmediate tags` — nil, true/false and error are IMMEDIATES: the test is
    `(w AND tagMask) == tag`, one compare (two OR'd for a boolean, which has two
    immediates).
  * `WordHeapCode code` — a heap object: the tag must be `heapPtrTag` AND the
    header's kind code must be `code`.  The header read is BRANCHED, never
    unconditional: a fixnum untagged is a small integer, so reading a "header"
    off it would fault.
  * `WordNoForm why` — refused at COMPILE time by name.

AND CODE 0 IS REFUSED BY NAME, which is the note this function discharges.
Code 0's single owner is NO CODE (a val-arm header) and no word-arm allocator
writes it, so a word-arm reader that meets 0 has been handed a val-arm block or
uninitialised memory.  Returning "not the code you asked for" would hide that,
so the read dies with the reason.  A tag MISMATCH is not an error (a tag test
asks a question and gets an answer); only the impossible code is.
-}
wordTagIs : Il.Arg -> Int -> S -> Result String ( Il.Arg, S )
wordTagIs base code s0 =
    case RtLayout.wordTagShape code of
        RtLayout.WordNoForm why ->
            Err (wordArmUnsupported (wordArea "AREA 2 (TAG TESTS)" ("`tagis(v, " ++ String.fromInt code ++ ")` - " ++ why)))

        -- AREA 4 (perf word-arm-area4): A NUMBER HAS **TWO** WORD ENCODINGS, so
        -- `tagis(v, 0)` is the one immediate test that is not a tag compare.
        -- A value inside i61 is the `...000` fixnum; one outside it is a
        -- code-13 heap block.  Both ARE numbers, and `tagis(v, 0)` is the
        -- runtime's numeric predicate — it is what `Rt.+ - * / = < <= > >=`,
        -- `Rt.asF`, `Rt.numText`'s callers and `Rt.number?` all ask.  Answering
        -- the fixnum tag alone would say "not a number" for every boxed value,
        -- i.e. the printer would stop printing it and `=` would stop comparing
        -- it.  So this ONE reader is extended: fixnum OR kind code 13.
        --
        -- IT IS STILL ONE PLACE.  `wordTagShape tagNumber` keeps its
        -- `WordImmediate [0]` row, because that is the encoding a CONSTRUCTION
        -- site must produce for a value that fits; the second encoding is a
        -- question only a READER can be asked, and this is the reader.
        RtLayout.WordImmediate tags ->
            if code == RtLayout.tagNumber then
                wordNumberTagIs base s0

            else
                wordImmediateTagIs base tags s0


        RtLayout.WordHeapCode c ->
            let
                ( v, s1 ) =
                    wordValueWord base s0

                ( t, s2 ) =
                    freshTmp s1

                ( isHeap, s3 ) =
                    freshTmp s2

                ( isC, s4 ) =
                    freshTmp s3

                ( ext, s5 ) =
                    freshTmp s4

                ( heapLbl, s6 ) =
                    freshLbl "kheap" s5

                ( notLbl, s7 ) =
                    freshLbl "knot" s6

                ( badLbl, s8 ) =
                    freshLbl "kzero" s7

                ( okLbl, s9 ) =
                    freshLbl "kok" s8

                ( joinLbl, s10 ) =
                    freshLbl "kjoin" s9

                ( msgName, s11 ) =
                    freshData ("msg:" ++ wordKindZeroRefusal)
                        (\n -> { name = n, align = Just 8, items = [ DStr wordKindZeroRefusal, DByte 0 ], export_ = False })
                        s10

                -- 1. the tag says "a heap object" or it does not.  The header
                --    read is INSIDE the heap branch: untagging a fixnum yields a
                --    small integer, so an unconditional header load would fault.
                s12 =
                    s11
                        |> emit (Bin (Just t) W And (Il.Tmp v) (Il.Con s11.c.layout.tagMask))
                        |> emit (Cmp (Just isHeap) W Ceq (Il.Tmp t) (Il.Con (RtLayout.heapPtrTag s11.c.layout)))
                        |> closeBlock (Jnz (Il.Tmp isHeap) heapLbl notLbl)
                        |> startBlock notLbl
                        |> emit (Bin (Just isC) W Xor (Il.Tmp isHeap) (Il.Tmp isHeap))
                        |> jumpTo joinLbl

                -- 2. the heap branch: the kind code, and CODE 0 REFUSED BY NAME.
                ( hdrCode, _, s13 ) =
                    wordKindCode (Il.Tmp v) (startBlock heapLbl s12)

                ( isZero, s14 ) =
                    freshTmp s13

                s15 =
                    s14
                        |> emit (Cmp (Just isZero) W Ceq (Il.Tmp hdrCode) (Il.Con 0))
                        |> closeBlock (Jnz (Il.Tmp isZero) badLbl okLbl)
                        |> startBlock badLbl
                        |> emit (Call Nothing (Base L) (Il.Sym ("q_" ++ mangle "Rt.die")) [ ArgVal (Base L) (Il.Sym msgName) ])
                        |> closeBlock Hlt
                        |> startBlock okLbl
                        |> emit (Cmp (Just isC) W Ceq (Il.Tmp hdrCode) (Il.Con c))
                        |> jumpTo joinLbl
                        |> startBlock joinLbl
                        |> emit (Unary (Just ext) L Extsw (Il.Tmp isC))
            in
            Ok ( Il.Tmp ext, s15 )


{-| THE IMMEDIATE HALF of `wordTagIs`: the tag alone answers it, with one compare
or (a boolean, which has TWO immediates) the OR of two.

THE TAG AND THE COMPARE RESULT ARE DISTINCT TEMPS, and that is load-bearing
(VR3b3 FIX, BLOCKER 2).  Folding the compares into `t` - the tag temp -
destroyed the tag after the first compare, so the second compared the 0/1
RESULT against `tagFalse` and `tagis(v, tagBoolean)` answered FALSE for `false`;
MEASURED, and reachable through `Rt.deepEq`'s `tagis(a, 3)` the moment AREA 6
admits calls.  No text pin could see it (both spellings are two compares and an
`or`), which is why the probe set now carries a boolean `tagis`.
-}
wordImmediateTagIs : Il.Arg -> List Int -> S -> Result String ( Il.Arg, S )
wordImmediateTagIs base tags s0 =
    let
        ( v, s1 ) =
            wordValueWord base s0

        ( t, s2 ) =
            freshTmp s1

        ( is, s3 ) =
            freshTmp s2

        ( ext, s4 ) =
            freshTmp s3

        s5 =
            emit (Bin (Just t) W And (Il.Tmp v) (Il.Con s4.c.layout.tagMask)) s4

        s6 =
            case tags of
                [] ->
                    emit (Bin (Just is) W Xor (Il.Tmp t) (Il.Tmp t)) s5

                firstTag :: rest ->
                    List.foldl
                        (\one acc ->
                            let
                                ( o, sa ) =
                                    freshTmp acc
                            in
                            emit (Cmp (Just o) W Ceq (Il.Tmp t) (Il.Con one)) sa
                                |> emit (Bin (Just is) W Or (Il.Tmp is) (Il.Tmp o))
                        )
                        (emit (Cmp (Just is) W Ceq (Il.Tmp t) (Il.Con firstTag)) s5)
                        rest
    in
    Ok ( Il.Tmp ext, emit (Unary (Just ext) L Extsw (Il.Tmp is)) s6 )


{-| AREA 4: `tagis(v, 0)` — "is this a NUMBER?", where a word-arm number has TWO
encodings: the `...000` i61 fixnum, and a code-13 heap block for a value that
did not fit.  Answering only the fixnum tag would make every boxed value answer
"not a number", and `tagis(v, 0)` is the numeric predicate the whole runtime
asks (`Rt.+ - * / = < <= > >=`, `Rt.asF`, `Rt.toI32`, `Rt.number?`, and the
printer's dispatch), so that would stop the printer printing and `=` comparing.

THE HEAP HALF IS BRANCHED, for `wordTagIs`'s reason: untagging a fixnum yields a
small integer, so an unconditional header load would fault.  A heap object that
is NOT code 13 (a cons, a string) answers FALSE — and its header's code is read
by the same `wordKindCode`, which is what keeps code 0 a loud refusal here too.

THE SHAPE IS FIXNUM-FIRST AND SHORT-CIRCUITED (handoff-rt2-fixnumis).  The
fixnum's answer IS the first compare's result, so it lands in the RESULT temp
and the block jumps STRAIGHT to the join: 4 ops and one branch, and — the
reason this unit exists — no second compare, no `or`, and nothing live across a
block.  The first cut computed `isFix`, then `isHeap`, branched on the LATTER
and OR'd the two at a join: 7 ops for the same truth value, with a live value
crossing two blocks.  MEASURED on the emitted .s of the four comparison defuns:
the long form made QBE spill (frame 88 -> 216 B, static stack refs 50 -> 94) and
the guard that used it read +4.0% on monoarith; this form is what makes a
word-arm guard cheap at all.

ONLY A NON-FIXNUM PAYS FOR THE HEAP TEST, and the two answers a heap object can
give are the only two the second arm produces (`code == 13` is a boxed Int;
every other code is not a number, and code 0 still dies).
-}
wordNumberTagIs : Il.Arg -> S -> Result String ( Il.Arg, S )
wordNumberTagIs base s0 =
    let
        ( v, s1 ) =
            wordValueWord base s0

        ( t, s2 ) =
            freshTmp s1

        ( isHeap, s4 ) =
            freshTmp s2

        -- ONE result temp, assigned in EVERY arm before the join: QBE has no
        -- phi and demands dominance, so a temp defined only in one arm and read
        -- after the join is "used undefined" (MEASURED: `%t5 is used undefined
        -- in @nok_3` on `intbig`).
        ( isEither, s7 ) =
            freshTmp s4

        ( ext, s8 ) =
            freshTmp s7

        ( heapLbl, s9 ) =
            freshLbl "nheap" s8

        ( notLbl, s10 ) =
            freshLbl "nnot" s9

        ( badLbl, s11 ) =
            freshLbl "nzero" s10

        ( okLbl, s12 ) =
            freshLbl "nok" s11

        ( joinLbl, s13 ) =
            freshLbl "njoin" s12

        ( zeroLbl, s13b ) =
            freshLbl "nnum0" s13

        ( msgName, s14 ) =
            freshData ("msg:" ++ wordKindZeroRefusal)
                (\n -> { name = n, align = Just 8, items = [ DStr wordKindZeroRefusal, DByte 0 ], export_ = False })
                s13b

        -- 1. the tag, FIXNUM FIRST: the compare's result IS the answer for a
        --    fixnum, so it is written into the result temp and the block jumps
        --    over the rest.  Only a non-fixnum asks whether it is a heap
        --    object, and only a heap object reads a header.
        s15 =
            s14
                |> emit (Bin (Just t) W And (Il.Tmp v) (Il.Con s14.c.layout.tagMask))
                |> emit (Cmp (Just isEither) W Ceq (Il.Tmp t) (Il.Con s14.c.layout.tagNumber))
                |> closeBlock (Jnz (Il.Tmp isEither) joinLbl notLbl)
                |> startBlock notLbl
                |> emit (Cmp (Just isHeap) W Ceq (Il.Tmp t) (Il.Con (RtLayout.heapPtrTag s14.c.layout)))
                |> closeBlock (Jnz (Il.Tmp isHeap) heapLbl zeroLbl)
                |> startBlock zeroLbl
                |> emit (Bin (Just isEither) W Xor (Il.Tmp isEither) (Il.Tmp isEither))
                |> jumpTo joinLbl

        -- 2. the heap branch: a code-13 block is a boxed number, and code 0 is
        --    refused by name (it means NO CODE — a val-arm header).
        ( hdrCode, _, s16 ) =
            wordKindCode (Il.Tmp v) (startBlock heapLbl s15)

        ( isZero, s17 ) =
            freshTmp s16
    in
    Ok
        ( Il.Tmp ext
        , s17
            |> emit (Cmp (Just isZero) W Ceq (Il.Tmp hdrCode) (Il.Con 0))
            |> closeBlock (Jnz (Il.Tmp isZero) badLbl okLbl)
            |> startBlock badLbl
            |> emit (Call Nothing (Base L) (Il.Sym ("q_" ++ mangle "Rt.die")) [ ArgVal (Base L) (Il.Sym msgName) ])
            |> closeBlock Hlt
            |> startBlock okLbl
            |> emit (Cmp (Just isEither) W Ceq (Il.Tmp hdrCode) (Il.Con RtLayout.tagBigInt))
            |> jumpTo joinLbl
            |> startBlock joinLbl
            |> emit (Unary (Just ext) L Extsw (Il.Tmp isEither))
        )


-- The ONE refusal message of the kind-code reader: code 0 means NO CODE.
wordKindZeroRefusal : String
wordKindZeroRefusal =
    "qbe-rt: word arm: a heap header carries KIND CODE 0, which means NO CODE (a val-arm header). No word-arm allocator writes 0, so this object is not a word-arm block. Refusing the kind read."


-- The tag + payload words of a Value cell into the dest slot, temp supply
-- threaded (each word's payload-address temp is fresh — a first cut
-- allocated them all from one frozen state and every word shared a name).
storeValueCell : Int -> List Il.Arg -> Int -> S -> S
storeValueCell code words dest s0 =
    if wordArm s0 then
        -- The word arm's writer CAN refuse (a heap code whose layout is not
        -- settled).  Every call site is behind either the per-defun pre-walk
        -- whitelist or the area-7 Rt gate, so a refusal here is a
        -- belt-and-braces arm; it emits the POISON word (`...111`, the reserved
        -- tag the collector and every reader die on) rather than a plausible
        -- word, so a reach that slipped a gate fails at the first read instead
        -- of silently.
        case storeWordCell code words dest s0 of
            Ok s1 ->
                s1

            Err _ ->
                emitValueStore (Il.Con s0.c.layout.tagMask) (Il.Tmp (slotTmp dest)) s0

    else
        let
            s1 =
                emit (Store StoreW (Il.Con code) (Il.Tmp (slotTmp dest))) s0

            go : Int -> S -> List Il.Arg -> S
            go i acc ws =
                case ws of
                    [] ->
                        acc

                    w :: rest ->
                        let
                            ( pT, acc1 ) =
                                freshTmp acc

                            acc2 =
                                acc1
                                    |> emit (Bin (Just pT) L Add (Il.Tmp (slotTmp dest)) (Il.Con (RtLayout.payloadWordOffset s0.c.layout i)))
                                    |> emitValueStore w (Il.Tmp pT)
                        in
                        go (i + 1) acc2 rest
        in
        go 0 s1 words


{-| The Exp-level RawMkValue path: lower each word (float-typed words into
`d` temps stored with `stored`, integer words into the l class with
`storel`), then the same cell stores as storeValueCell.
-}
storeValueWords : Int -> List Exp -> Int -> S -> Result String S
storeValueWords tag words dest s0 =
    if wordArm s0 then
        -- AREA A (perf VR3b3): under the word arm a `mk*` cell is the ONE cell
        -- writer, and its refusals are COMPILE-TIME here (this path returns
        -- Result) rather than the writer's belt-and-braces poison.
        case wordCellRefusal tag (List.length words) of
            Just why ->
                -- The DEFUN is named, for the same reason `wordVecRefusal` names
                -- it: a site refusal is only useful if the reader knows which
                -- runtime defun has not been twinned yet (perf word-arm-area3rt).
                Err
                    (wordArmUnsupported
                        (wordArea "AREA 3 (HEAP-OBJECT CONSTRUCTION)"
                            ((if s0.c.defunKey == "" then "" else s0.c.defunKey ++ ": ") ++ why)
                        )
                    )

            Nothing ->
                List.foldl
                    (\e acc ->
                        Result.andThen
                            (\( ws, st ) ->
                                if isFloatWordExp st e then
                                    rawFltArg e st
                                        |> Result.map (\( a, st2 ) -> ( ws ++ [ a ], st2 ))

                                else
                                    rawWordArg e st
                                        |> Result.map (\( a, st2 ) -> ( ws ++ [ a ], st2 ))
                            )
                            acc
                    )
                    (Ok ( [], s0 ))
                    words
                    |> Result.andThen (\( ws, s1 ) -> storeWordCell tag ws dest s1)

    else
        storeValueWordsVal tag words dest s0


storeValueWordsVal : Int -> List Exp -> Int -> S -> Result String S
storeValueWordsVal tag words dest s0 =
    List.foldl
        (\e acc ->
            Result.andThen
                (\( ws, st ) ->
                    if isFloatWordExp st e then
                        rawFltArg e st
                            |> Result.map (\( a, st2 ) -> ( ws ++ [ ( a, True ) ], st2 ))

                    else
                        rawWordArg e st
                            |> Result.map (\( a, st2 ) -> ( ws ++ [ ( a, False ) ], st2 ))
                )
                acc
        )
        (Ok ( [], s0 ))
        words
        |> Result.map
            (\( ws, s1 ) ->
                let
                    sTag =
                        emit (Store StoreW (Il.Con tag) (Il.Tmp (slotTmp dest))) s1

                    go : Int -> S -> List ( Il.Arg, Bool ) -> S
                    go i st rest =
                        case rest of
                            [] ->
                                st

                            ( w, isFlt ) :: more ->
                                let
                                    ( pT, st1 ) =
                                        freshTmp st

                                    st2 =
                                        st1
                                            |> emit (Bin (Just pT) L Add (Il.Tmp (slotTmp dest)) (Il.Con (RtLayout.payloadWordOffset s0.c.layout i)))
                                            |> emit (Store (if isFlt then StoreD else StoreL) w (Il.Tmp pT))
                                in
                                go (i + 1) st2 more
                in
                go 0 sTag ws
            )



-- Evaluate a list of raw-word expressions (RawMkValue's payload words) in
-- order, threading the temp supply.
rawWordArgs : List Exp -> S -> Result String ( List Il.Arg, S )
rawWordArgs exps s =
    case exps of
        [] ->
            Ok ( [], s )

        e :: rest ->
            rawWordArg e s
                |> Result.andThen
                    (\( a, s1 ) ->
                        rawWordArgs rest s1
                            |> Result.map (\( as_, s2 ) -> ( a :: as_, s2 ))
                    )


{-| (cffi U2) ONE argument of a typed C call: the operand expression and the
REGISTER CLASS the `extern` declaration gives that position.  Zipped from the
IR node's parallel `argWidths`/`args` lists, so the emitter reads the width
the DECLARATION wrote (carried in the node) rather than re-deriving it.

A length disagreement is a LOUD internal error: the checker pins the arity
from the same declaration, so a mismatch here means the two readers of one
table drifted — the failure this repo keeps paying for — and it must never
fall back to the old all-word convention.
-}
type alias FfiArg =
    { exp : Exp
    , width : FfiWidth
    }


zipWidths : String -> List FfiWidth -> List Exp -> Result String (List FfiArg)
zipWidths sym widths exps =
    if List.length widths == List.length exps then
        Ok (List.map2 (\w e -> { exp = e, width = w }) widths exps)

    else
        Err
            ("qbe: cffi U2: the declaration's "
                ++ String.fromInt (List.length widths)
                ++ " argument width(s) and the call's "
                ++ String.fromInt (List.length exps)
                ++ " argument(s) disagree — the checker and the emitter read one table and it drifted"
            )


{-| (cffi U3) ONE declared argument's OPERAND: the `d` class goes through
`rawFltArg` (the float-producer route `RawLoadFlt`/`RawIToF` already use) and
every word class through `rawWordArg`.

The class this dispatches on is `ffiArgClass ew.width` — the SAME function the
call's `ArgVal` reads two lines below, so an operand cannot be LOWERED as one
class and TYPED as another.  Where the U2 unit refused an `f64` parameter
loudly, this is the arm that lifts it: `strfromd(str, n, fmt, 1.5)` is the
fixture (`tools/qbe/fixtures/ffid-f64.mid`), and plan §3.2 MEASURED the
`call $fmod(d %x, d %y)` shape this produces.

NOT `List.member`/`==` on `FfiWidth`: MEASURED, the selfhost's `List.member`
demands `comparable` elements and rejects a user ADT (the trap Check.elm:598
records — it broke a bootstrap emit in U2 with "cannot unify comparable with
Mid.Ir.FfiWidth").  A `case` walk is what both compilers accept.
-}
rawFfiArg : FfiArg -> S -> Result String ( Il.Arg, S )
rawFfiArg ew st =
    case ew.width of
        FF64 ->
            rawFltArg ew.exp st

        FW32S ->
            rawWordArg ew.exp st

        FW32U ->
            rawWordArg ew.exp st

        FW64 ->
            rawWordArg ew.exp st

        FVoid ->
            rawWordArg ew.exp st


{-| (cffi U4) Insert the IL's `...` marker after the declaration's FIXED
arguments — the one thing a variadic call needs that a fixed one does not.

WHY THE MARKER IS MANDATORY EVEN WITH ZERO VARIADIC ARGUMENTS: QBE sets the
SysV vector-register count (`%al`) from the arguments AFTER the marker
(MEASURED, plan §5: `movl $1, %eax` with one `d` among them, `movl $0, %eax`
with none).  A variadic callee's `va_start` prologue reads `%al` whatever the
number of arguments, so omitting the marker for `printf(fmt)` would hand it
whatever the previous code left in `%eax` — the silent ABI break this whole
arc exists to prevent.  Position, not argument count, is what QBE reads.

The split point is `fixedArgs`, NOT "the last word-class argument": a fixed
`ptr` argument is `FW64` exactly like a variadic word, so the count has to come
from the declaration (it rides on the node for that reason).
-}
withEllipsis : Bool -> Int -> List CallArg -> List CallArg
withEllipsis varargs fixedArgs args =
    if varargs then
        let
            ( fixedPart, variadicPart ) =
                splitAtCount fixedArgs args
        in
        fixedPart ++ [ ArgEllipsis ] ++ variadicPart

    else
        args


splitAtCount : Int -> List a -> ( List a, List a )
splitAtCount n xs =
    if n <= 0 then
        ( [], xs )

    else
        case xs of
            [] ->
                ( [], [] )

            x :: rest ->
                let
                    ( a, b ) =
                        splitAtCount (n - 1) rest
                in
                ( x :: a, b )


{-| The register class of one DECLARED argument.  `w` for the 32-bit family
(a C `int` parameter is read from %edi/%esi/...), `l` for i64/u64/ptr — plan
§3.2's measured table.  `FF64` and `FVoid` cannot appear in a parameter
position (the grammar refuses `void` there, and the `d` class is U3's); the
`w` fallback here is UNREACHABLE for checked input and is not a silent
default: the checker classified the argument against this same table.
-}
ffiArgClass : FfiWidth -> AbiTy
ffiArgClass w =
    case w of
        FW32S ->
            Base W

        FW32U ->
            Base W

        FW64 ->
            Base L

        FF64 ->
            Base D

        FVoid ->
            Base L



{-| THE ALLOCATION SITE.  Two routings, one entry point:

  * the WORD arm takes the INLINE young-bump fast path (`midGcAllocYoung`) for
    every seat `wordAllocPlan` knows, and the seat CALL as its slow path;
  * the VAL arm — and any word-arm seat with no plan — takes the seat call
    (`midGcAllocSeatCall`), unchanged: it is the differential oracle.

The val arm's state is handed to `midGcAllocSeatCall` untouched, so every
val-arm temp keeps the name it had before this unit and the val arm's emit is
byte-for-byte what it was.
-}
midGcAllocSeat : String -> Il.Arg -> S -> ( Il.Arg, S )
midGcAllocSeat seatKey lenA s =
    if wordArm s then
        case wordAllocPlan seatKey of
            Just plan ->
                if siteCapped plan lenA s then
                    midGcAllocSeatCall seatKey lenA s

                else
                    midGcAllocYoung plan seatKey lenA s

            Nothing ->
                midGcAllocSeatCall seatKey lenA s

    else
        midGcAllocSeatCall seatKey lenA s


{-| CONTRACTION C2's KEEP-INLINE RULE, as one predicate over the site's
compile-time `(kind, cls)` pair.

WHY THE PAIR AND NOT A USE COUNT.  The census that priced this rung
(handoff-contraction-plan observation 5, re-measured here on the C1 emit) is
flat in the size ladder — every site's count is a CONSTANT — so `cls` is the
only size fact a site has, and `kind` is the only fact about what the cell IS.
A site whose pair is in `siteCap` reverts to the seat call (`midGcAllocSeatCall`,
which still exists and is still the slow path); everything else stays inline.
A site with NO compile-time count has no pair to look up, and the table is a
CAP rather than an allow-list, so it stays inline.

THE POLICY THE TABLE ENCODES, and it is a policy rather than a fit: a site's
byte cost is FIXED (~1.0 kB of checks, address work and a join, whatever the
object's size), while what it buys is two framed calls per EXECUTION.  So the
sites worth reverting are the numerous-and-cold ones, and in this emit those
are exactly the LITERAL cells — a symbol or a string the caller writes into
immediately — while the per-node cells the compiler allocates on every
expression (kind 14 records) stay inline.  The class term is the SMALL RUNG:
one 8-word granularity step, which is every literal cell the census found
(`cls = 1`); a literal cell above that rung stays inline.

THE LEVEL IS WHAT ACTIVATES IT.  `QBE_NOCSE=2` is the ladder height that turns
this rung ON (`QBE_NOCSE=1`, THE SHIPPING DEFAULT, is the level below it and
reproduces C1's bytes exactly — that is this rung's attribution window).  C2
measured the rung and did NOT raise the level: -19.16 MB of seed for +24.4% on
the int7 wall (see `siteCap`'s own note and handoff-c2-cap-result).
-}
siteCapped : WordAllocPlan -> Il.Arg -> S -> Bool
siteCapped plan lenA s =
    if rungOn 2 s.c.cseLevel then
        case constClassOf plan lenA of
            Just pair ->
                List.member pair siteCap

            Nothing ->
                False

    else
        False


{-| IS RUNG `rung` ON AT THIS LEVEL?  `QBE_NOCSE` is the LADDER HEIGHT: the
highest rung this build ships.  `1` = C1's hoist (THE SHIPPING LEVEL), `2` =
C1 + C2's site cap, `0` = nothing (the pre-C1 bytes).  So a level N emit is the
attribution window for the rung BEFORE it — `0` reproduces pre-C1, `1`
reproduces C1 — and a rung is switched on by MOVING THE LEVEL UP, never by
re-spelling the sites.
-}
rungOn : Int -> Int -> Bool
rungOn rung level =
    level >= rung


{-| The `(kind, cls)` pairs C2 caps — see `siteCapped` for the policy.  A TABLE,
not a heuristic: the same program always takes the same decision, and the
decision is a compile-time constant of the site.

THE MEASUREMENT THIS TABLE WAS PRICED WITH, which is why the level that applies
it is 2 and not the default: 25,163 inline allocation sites in the C1 emit,
95% of them literal cells at the small rung; reverting them takes the selfhost
emit 66,180,579 -> 47,019,304 B (-28.95%, the plan projected -10..14 MB) and
costs +24.4% on the int7 wall (111.43 -> 138.62 s, A/B/A/B, both drivers
emitting byte-identical output).  The two numbers are the SAME COIN: U-R1
measured the inline path at -22% on this proxy, and the sites this table
reverts are exactly where that 22% was earned.
-}
siteCap : List ( Int, Int )
siteCap =
    [ ( RtLayout.tagSymbol, smallRung )
    , ( RtLayout.tagString, smallRung )
    ]


{-| `gcSizeClass (2 + 1)`: the class of a cell whose body plus header fits ONE
8-word granularity step.  Named rather than spelled `1` so the table says what
it means if the ladder's constants ever move.
-}
smallRung : Int
smallRung =
    Tuple.first (gcSizeClass 3)


{-| A site's `(kind, cls)` pair when its count is a COMPILE-TIME constant (the
whole population on this emit), and `Nothing` when it is not — the count is a
temp, so the class is only known at run time and the site cannot be looked up.
`plan.countConst` is the same function `wordAllocHeader` classifies with, so
the table cannot drift from the header the site emits.
-}
constClassOf : WordAllocPlan -> Il.Arg -> Maybe ( Int, Int )
constClassOf plan lenA =
    case lenA of
        Il.Con n ->
            Just ( plan.kind, Tuple.first (gcSizeClass (2 + plan.countConst n)) )

        _ ->
            Nothing


{-| The Mid routing for the raw allocating nodes: box the length
word into a number Value slot, call the Mid seat's lean-ABI `q_Rt_*` entry
(one pointer arg, direct `:val` return), and read the body address back out
of the result's payload word 0 into a raw temp.  The seat is `Rt.allocVector`
/ `Rt.allocRaw` — the Mid allocating seats whose bodies own the heap and
trigger `Rt.collect` (Mid.RtGc).

THIS IS THE SLOW PATH of `midGcAllocSeat`'s word arm as well as the whole of
its val arm: it is the seat that owns the collect trigger, the scavenge, the
free-list pop, the growth and the out-of-memory die, so the inline fast path
never has to restate any of them.
-}
midGcAllocSeatCall : String -> Il.Arg -> S -> ( Il.Arg, S )
midGcAllocSeatCall seatKey lenA s =
    let
        ( slot, s1 ) =
            freshSlot s

        s2 =
            storeValueCell s.c.layout.tagNumber [ lenA ] slot s1

        ( vp, s3 ) =
            freshTmp s2

        slotArg =
            ArgVal (Base L) (Il.Tmp (slotTmp slot))

        padded =
            slotArg :: List.repeat (maxDirectArity - 1) slotArg

        ( aT, s4 ) =
            freshTmp s3

        ( t, s5 ) =
            freshTmp s4
    in
    if wordArm s then
        -- THE WORD ARM (perf VR3b3 area A).  The LEAN ABI's params are POINTERS
        -- to Value slots in BOTH arms (the callee reads `payload(count, 0)`
        -- through the pointer it was given), so the call's argument shape does
        -- not move — only the RESULT does.  Under the word arm the seat returns
        -- the block address as a FIXNUM (`mknum(addr)`), i.e. `addr` shifted up
        -- into the tag's free bits, so the body address is the untag (no load)
        -- plus the 2-word header.  That is what every caller consumes: a raw
        -- BODY pointer.
        let
            -- THE RETURN IS A FIXNUM, NOT A TAGGED POINTER.  VR3c's seats return
            -- `mknum(blockaddr)` (the address shifted UP into the tag bits), so
            -- the recovery is the FIXNUM untag - an arithmetic shift DOWN - and
            -- NOT `untagMask`: masking `addr << 3` with `-8` returns `addr << 3`
            -- again, i.e. eight times the address (MEASURED: the harness read a
            -- header 8x off and SEGFAULTED on the payload probe; the text pins
            -- could not see it because both spellings are one instruction).
            --
            -- FM-1: the seat's class is `l` on this arm, so the call's temp IS
            -- the fixnum word.  (It used to be the ADDRESS of an 8-byte
            -- aggregate temp — `sar %t1, 3` then assembled to
            -- `leaq -8(%rbp), %rax; sarq $3, %rax`, shifting the SPILL SLOT's
            -- address, and the harness SEGFAULTED on the store: the trap
            -- `callResultWord` states.)
            ( body, s6 ) =
                freshTmp s5

            sCall =
                -- FM-1: the seat is a LEAN defun (3 slot pointers + a count),
                -- so its class is the closure ABI's value class on this arm —
                -- NOT a rawAbi key's (those are listed in `rawAbiRetClass`,
                -- and a seat is not one of them).
                emit (Call (Just vp) (closureRetClass s) (Il.Sym ("q_" ++ mangle seatKey)) (padded ++ [ ArgVal (Base W) (Il.Con 1) ])) s6

            ( word, s7 ) =
                callResultWord sCall vp

            s8 =
                -- THE SEAT RETURNS `mknum(BODY)`, so the fixnum untag IS the
                -- body address: `sar tagBits`, and NO header arithmetic
                -- (BLOCKER 1).
                emitValueBin body Sar word (Il.Con s.c.layout.tagBits) s7

            -- THE UNTAG LEAVES THE VALUE WORD, AND EVERY CALLER OF THIS SEAT
            -- WANTS AN ADDRESS (VAL-REMOVAL V1/U1c-2a).  At 8 bytes the untag
            -- IS the `l` address, so this arm takes NO temp and emits nothing
            -- — the emit is byte-identical, which is why the fork is written
            -- out instead of calling `emitWordExtend` with a pre-allocated
            -- name (a fresh temp that never emits would still consume a temp
            -- NUMBER and move every later name).  At 4 bytes it is
            -- `%n =l extsw %u`, exact because the body address is below 2^28
            -- (D4's reservation), so the sign bit is 0.
            ( bodyR, s9 ) =
                if valueTyOf s.c.layout == W then
                    let
                        ( n, sa ) =
                            freshTmp s8
                    in
                    emitWordExtend n body sa

                else
                    ( body, s8 )
        in
        ( Il.Tmp bodyR, s9 )

    else
        ( Il.Tmp t
        , emit (Call (Just vp) (Agg "val") (Il.Sym ("q_" ++ mangle seatKey)) (padded ++ [ ArgVal (Base W) (Il.Con 1) ])) s5
            |> emit (Bin (Just aT) L Add (Il.Tmp vp) (Il.Con (RtLayout.payloadWordOffset s.c.layout 0)))
            |> emitValueLoad t (Il.Tmp aT)
        )


-- ============ U-R1 (perf inline-alloc): THE INLINE YOUNG-BUMP FAST PATH ============
-- WHAT THIS DELETES.  `runtime.mid`'s allocation path is TWO framed `:val`
-- calls per object: the emitter calls the seat (`q_Rt_allocSym`/
-- `..._allocVector`/`..._allocRecord`/`..._allocRaw`/`..._allocFloat`), and the
-- seat calls `Rt.gcAlloc`.  MEASURED on the post-U-P3 leaf profile, `gcAlloc`
-- is 24.2% of the samples — the top row — and every one of those calls paid
-- frameBlock, a root push, the U-P3 live bumps, one `mknum` box per argument
-- and frame-leave before it reached the nursery.  U-P2 had already removed the
-- third call (`Rt.kindHdr`); this removes the two that are left on the FAST
-- path, and leaves both of them in place as the slow path.
--
-- WHAT IT EMITS, in `Rt.gcAlloc`'s OWN ORDER (the reference is that defun; this
-- is its nursery arm, with `kind` a compile-time constant):
--
--   1. THE REGION WORD is `wload(rt_glob_addr(), 0)` — a `loadl $rt_glob` and
--      a load.  `rt_glob_addr` is a `ret $rt_glob` accessor, so calling it
--      would be a call per allocation; a symbol IS a legal `l` operand for
--      load/store (MEASURED against the vendored qbe, tools/qbe fixtures'
--      shape: `%r =l loadl $rt_glob`).
--   2. THE COLLECT TRIGGER, FIRST, exactly as gcAlloc tests it
--      (`allocated > (heapEnd - heapStart) / 4`).  A taken trigger is a SLOW
--      path: the seat is called, and it collects and allocates.  This is why
--      the inline path cannot change the collection cadence — it is the same
--      test, on the same words, in the same order.
--   3. THE NURSERY TEST: `young != 0` and `cursor + phys <= youngEnd`.  ONE
--      test covers BOTH of gcAlloc's: its `phys <= youngEnd - youngStart`
--      (the giant request) is implied, because `cursor >= youngStart`, so a
--      request bigger than the whole nursery also fails `cursor + phys <=
--      youngEnd`.  A failure is a SLOW path, so a FILL still goes through the
--      seat's scavenge-then-retry: the retry-fits rule stays gcAlloc's.
--   4. THE HEADER is the KIND-CONTRACT word with U-P2's inlined arithmetic
--      (`scan*2 + cls*4 + kind*2^24`) — the same number `Rt.kindHdr` states
--      and gcAlloc's three writers store, and `scan` is DERIVED from the kind
--      code through `RtLayout.heapKindScanned`, so the two statements cannot
--      drift.  The class ladder above it is gcAlloc's too (`gcSizeClass`).
--   5. THE BUMP is the two cursor stores (`youngCursor`, `allocated`).
--   6. THE SLOW PATH is `midGcAllocSeatCall` — the existing seat call,
--      unchanged, so `Rt.allocKind`'s code-0 refusal, the free-list pop, the
--      scavenge, the growth and the out-of-memory die all stay where they are.
--
-- WHY IT IS SOUND AT A SAFEPOINT.  An allocation site is ALREADY a safepoint
-- (U-P3's live-bump pass emits a `storel L, %lp` before every `Call`), so the
-- inlined body needs no new live-store class: it replaces a call with code at
-- an already-covered safepoint.  The fast path contains NO call, so nothing
-- between the header store and the bump can collect, and the block is born
-- complete — the atomic-build invariant (all field values BEFORE the alloc) is
-- untouched, because the allocation is still the last thing that happens.
--
-- WHAT IT DOES NOT DO: it does not touch the block map (the nursery's blocks
-- are never in it — gcAlloc's young arm writes no `bmPtr` byte either), it
-- does not write the region's `kind`/`count` STAGING pair (only `gcAllocGo`'s
-- free-list pop reads them, and that pop is reached only from gcAlloc, which
-- writes them just before), and it does not carry the RS/FORWARDED bits (a
-- fresh header has them clear; `hdrW`'s own arithmetic clears them).


{-| THE SIZE LADDER, as `runtime.mid`'s `Rt.gcAlloc` states it: 8-word
granularity up to 4096 words, then 4096-word granularity above
(`classOf(total) = (total <= 4096) ? ((total+7)/8) : (512 + (total-1)/4096)`,
`phys(cls) = (cls <= 512) ? cls*8 : (cls-511)*4096`).  The THREE writers of a
header (gcAlloc's bump, gcAllocGo's free-list pop, this emitter) must agree,
and gcAlloc's own spelling is the reference.  These are here rather than in
`Mid/RtLayout.elm` because they are the collector's allocation POLICY, not the
value layout — and that module's parse contract (`tools/qbe/layout-census.sh`)
admits no new top-level constant.
-}
gcSmallLimit : Int
gcSmallLimit =
    4096


gcSmallGran : Int
gcSmallGran =
    8


gcBigBase : Int
gcBigBase =
    512


gcBigGran : Int
gcBigGran =
    4096


{-| `(class, physical BYTES)` for a body size in WORDS — gcAlloc's ladder,
folded for the compile-time-count sites (a record literal's `n + 1`, a symbol
cell's 1, a string cell's 2, a float cell's 1: five of the seven seats).

THE BYTES ARE `phys * 8`, and that factor is LOAD-BEARING: gcAlloc's `phys` is
a WORD count (`physLo = cls * 8`, `physHi = (cls-511) * 4096`) and every use
multiplies it back — `youngCursor = yc0 + phys * 8`, `allocated + phys * 8`,
`phys * 8 <= youngEnd - youngStart`.  MEASURED the hard way: a first cut that
bumped by `phys` (words) instead of `phys * 8` (bytes) handed out an 8-byte
block for a 32-byte object, the nursery overwrote its own live objects, and the
word-arm elm gate went 146 rows RED on rc 139.
-}
gcSizeClass : Int -> ( Int, Int )
gcSizeClass total =
    if total <= gcSmallLimit then
        let
            cls =
                (total + gcSmallGran - 1) // gcSmallGran
        in
        ( cls, cls * gcSmallGran * RtLayout.wordBytes )

    else
        let
            cls =
                gcBigBase + (total - 1) // gcBigGran
        in
        ( cls, (cls - gcBigBase + 1) * gcBigGran * RtLayout.wordBytes )


{-| 2^n, as a product: the selfhost subset has no `^` (Prelude), and the KIND
CODE's unit is `2 ^ RtLayout.heapKindShift` — derived here rather than
restated as `16777216`, so the shift has one statement.
-}
pow2 : Int -> Int
pow2 n =
    if n <= 0 then
        1

    else
        2 * pow2 (n - 1)


{-| THE KIND-CONTRACT HEADER WORD for a code and a class — gcAlloc's
`scanK * 2 + cls * 4 + kindW * 16777216` with `scanK` DERIVED from the code
(`RtLayout.heapKindScanned` is the same five-code set `Rt.kindHdr` sums).
-}
gcHeaderWord : Int -> Int -> Int
gcHeaderWord kind cls =
    (if RtLayout.heapKindScanned kind then
        2

     else
        0
    )
        + cls * 4
        + kind * pow2 RtLayout.heapKindShift


{-| `runtime.mid`'s `struct Region`, by NAME, for the six fields the inline
allocation path reads (slots 2/4/11 and 28/30/31 — the U5 row in TestMain
pins the declaration's field order, and U-R1's row pins these six against it).
A record rather than a list so a mistyped field is a compile error and there is
no fallback slot.
-}
type alias RegionSlots =
    { heapStart : Int
    , heapEnd : Int
    , allocated : Int
    , young : Int
    , youngEnd : Int
    , youngCursor : Int
    }


regionSlots : RegionSlots
regionSlots =
    { heapStart = 2
    , heapEnd = 4
    , allocated = 11
    , young = 28
    , youngEnd = 30
    , youngCursor = 31
    }


{-| A Region field's BYTE offset: a slot index times a C word.  The struct is
`word`-typed on BOTH arms (Mid's front end sizes `word` at 8 bytes under any
layout — the same fact `Rt.hostInit`'s blob carries), so this is
`RtLayout.wordBytes`, never the arm's Value size.
-}
regionOff : Int -> Int
regionOff slot =
    slot * RtLayout.wordBytes


{-| THE PLAN PER SEAT: the KIND CODE the seat passes to `gcAlloc`, how the
emitter's LENGTH argument becomes `gcAlloc`'s COUNT word, and whether the seat
returns a BYTE BASE inside a cell it also initialises (the string cell).

Every one of these is `runtime.mid`'s seat body restated for the emitter —
`Rt.allocSym`/`allocVector` pass the length straight through, `allocRecord`
adds the names word (`n + 1`), `allocFloat` allocates one word, and
`allocRaw(bytes)` allocates `2 + ceil(bytes/8)` words and hands back `body + 2
units` after writing the cell's own byte self-address into unit 0 and 0 into
unit 1.  The seats KEEP those bodies: they are the slow path, and their
refusals (`allocKind(0)`) stay loud there.
-}
type alias WordAllocPlan =
    { kind : Int
    , count : Il.Arg -> S -> ( Il.Arg, S )
    , countConst : Int -> Int -- the same transform on a COMPILE-TIME length: the constant branch of `count`, and what C2's cap classifies the site by
    , byteBase : Bool
    }


wordAllocPlan : String -> Maybe WordAllocPlan
wordAllocPlan seatKey =
    case seatKey of
        "Rt.allocSym" ->
            Just { kind = RtLayout.tagSymbol, count = countIdentity, countConst = constIdentity, byteBase = False }

        "Rt.allocVector" ->
            Just { kind = RtLayout.tagVector, count = countIdentity, countConst = constIdentity, byteBase = False }

        "Rt.allocRecord" ->
            Just { kind = RtLayout.tagRecord, count = countPlusOne, countConst = constPlusOne, byteBase = False }

        "Rt.allocFloat" ->
            Just { kind = RtLayout.tagFloat, count = countOne, countConst = constOne, byteBase = False }

        "Rt.allocRaw" ->
            Just { kind = RtLayout.tagString, count = countStringCell, countConst = constStringCell, byteBase = True }

        _ ->
            Nothing


-- The COUNT transforms.  A length that is already an `Il.Con` is folded HERE,
-- which is what keeps the five constant-count seats' whole size ladder (and
-- their header word) a compile-time constant.
constIdentity : Int -> Int
constIdentity n =
    n


constOne : Int -> Int
constOne _ =
    1


constPlusOne : Int -> Int
constPlusOne n =
    n + 1


countIdentity : Il.Arg -> S -> ( Il.Arg, S )
countIdentity len s =
    ( len, s )


countOne : Il.Arg -> S -> ( Il.Arg, S )
countOne _ s =
    ( Il.Con 1, s )


countPlusOne : Il.Arg -> S -> ( Il.Arg, S )
countPlusOne len s =
    case len of
        Il.Con n ->
            ( Il.Con (constPlusOne n), s )

        _ ->
            let
                ( t, s1 ) =
                    binArg Add len (Il.Con 1) s
            in
            ( Il.Tmp t, s1 )


{-| `Rt.allocRaw`'s body word count: `2 + ceil(bytes/8)` — the two header units
(the byte self-address and the length) plus the bytes.
-}
constStringCell : Int -> Int
constStringCell n =
    2 + (n + RtLayout.wordBytes - 1) // RtLayout.wordBytes


countStringCell : Il.Arg -> S -> ( Il.Arg, S )
countStringCell len s0 =
    let
        vb =
            s0.c.layout.wordBytes

        -- ceil(bytes / vb) + 2, the two header units plus the bytes — at 8
        -- bytes this is `(bytes + 7) / 8 + 2`, the IL it always was.
        shift =
            if vb == 4 then
                2

            else
                3
    in
    case len of
        Il.Con n ->
            ( Il.Con (2 + (n + vb - 1) // vb), s0 )

        _ ->
            let
                ( w0, s1 ) =
                    binArg Add len (Il.Con (vb - 1)) s0

                ( w1, s2 ) =
                    binArg Shr (Il.Tmp w0) (Il.Con shift) s1

                ( w2, s3 ) =
                    binArg Add (Il.Tmp w1) (Il.Con 2) s2
            in
            ( Il.Tmp w2, s3 )


-- Small emitters over the current block: a binary op into a fresh temp (the
-- temp's NAME), an `l` compare into a fresh `w` flag (its NAME), a `w` op over
-- two flags, a widening of a flag to `l`, and a word load off an address temp.
-- (VAL-REMOVAL V1/U1c-2a) `binArg`/`cmpArg`/`loadWordAt` ARE MACHINE-WIDTH:
-- every caller is the inline allocation plan, whose operands are the Region
-- struct's fields, block sizes in BYTES and addresses — host words at BOTH
-- widths (`regionOff` already strides `RtLayout.wordBytes`).  At 8 bytes this
-- is the identical instruction `emitValueBin` produced (the corpus is the
-- proof); at 4 bytes it is the difference between an address and a truncated
-- one, which is why the distinction had to be stated.
binArg : BinOp -> Il.Arg -> Il.Arg -> S -> ( String, S )
binArg op a b s =
    let
        ( t, s1 ) =
            freshTmp s
    in
    ( t, emit (Bin (Just t) L op a b) s1 )


cmpArg : CmpOp -> Il.Arg -> Il.Arg -> S -> ( String, S )
cmpArg op a b s =
    let
        ( t, s1 ) =
            freshTmp s
    in
    ( t, emit (Cmp (Just t) L op a b) s1 )


binFlag : BinOp -> String -> String -> S -> ( String, S )
binFlag op a b s =
    let
        ( t, s1 ) =
            freshTmp s
    in
    ( t, emit (Bin (Just t) W op (Il.Tmp a) (Il.Tmp b)) s1 )


widenFlag : String -> S -> ( String, S )
widenFlag f s =
    let
        ( t, s1 ) =
            freshTmp s
    in
    ( t, emit (Unary (Just t) L Extsw (Il.Tmp f)) s1 )


loadWordAt : String -> S -> ( String, S )
loadWordAt addr s =
    let
        ( t, s1 ) =
            freshTmp s
    in
    ( t, emit (Load (Just t) L LoadL (Il.Tmp addr)) s1 )


{-| THE HEADER WORD AND THE BLOCK SIZE (in BYTES, as gcAlloc's `phys * 8`) for a
count in WORDS.  A constant count
folds to two `Il.Con`s; a runtime count (a vector built at a length the caller
computed) emits gcAlloc's branchless ladder — `small` as a 0/1 flag widened to
`l`, both arms of each select computed and one multiplied by 0, which is exact
because both are small positive words.  Both of gcAlloc's divisors are powers
of two, which is why its `/` is a shift here: `>> 3` is `/ gcSmallGran` and
`>> 12` is `/ gcBigGran`.

THE SIZE IS IN GC WORDS FOR A COUNT IN VALUE UNITS (VAL-REMOVAL V1/U1c-2a,
`allocTotalWords`).  The ladder counts 8-byte words at BOTH widths (its own
`sweep` advances `phys * 8` bytes), so a 4-byte-word object needs
`ceil((header + count*4) / 8)` words where the 8-byte arm needs `2 + count` —
the SAME NUMBER at 8 bytes, but not the same INSTRUCTIONS, so the fork is in
the emitter rather than in a token.
-}
allocTotalWords : RtLayout.ValLayout -> Int -> Int
allocTotalWords layout n =
    if layout.wordBytes == 4 then
        (2 * layout.wordBytes + n * layout.wordBytes + 7) // 8

    else
        2 + n


wordAllocHeader : Int -> Il.Arg -> S -> ( Il.Arg, Il.Arg, S )
wordAllocHeader kind countA s0 =
    case countA of
        Il.Con n ->
            let
                ( cls, phys ) =
                    gcSizeClass (allocTotalWords s0.c.layout n)
            in
            ( Il.Con (gcHeaderWord kind cls), Il.Con phys, s0 )

        _ ->
            let
                ( total, s1 ) =
                    if s0.c.layout.wordBytes == 4 then
                        let
                            ( m0, sa ) =
                                binArg Mul countA (Il.Con s0.c.layout.wordBytes) s0

                            ( m1, sb ) =
                                binArg Add (Il.Tmp m0) (Il.Con (2 * s0.c.layout.wordBytes)) sa

                            ( m2, sc ) =
                                binArg Add (Il.Tmp m1) (Il.Con 7) sb
                        in
                        binArg Shr (Il.Tmp m2) (Il.Con 3) sc

                    else
                        binArg Add countA (Il.Con 2) s0

                ( smallW, s2 ) =
                    cmpArg Csle (Il.Tmp total) (Il.Con gcSmallLimit) s1

                ( small, s3 ) =
                    widenFlag smallW s2

                ( clUp, s4 ) =
                    binArg Add (Il.Tmp total) (Il.Con (gcSmallGran - 1)) s3

                ( clsLo, s5 ) =
                    binArg Shr (Il.Tmp clUp) (Il.Con 3) s4

                ( hiBase, s6 ) =
                    binArg Sub (Il.Tmp total) (Il.Con 1) s5

                ( clsHi0, s7 ) =
                    binArg Shr (Il.Tmp hiBase) (Il.Con 12) s6

                ( clsHi, s8 ) =
                    binArg Add (Il.Tmp clsHi0) (Il.Con gcBigBase) s7

                ( clsGap, s9 ) =
                    binArg Sub (Il.Tmp clsLo) (Il.Tmp clsHi) s8

                ( clsAdd, s10 ) =
                    binArg Mul (Il.Tmp small) (Il.Tmp clsGap) s9

                ( cls, s11 ) =
                    binArg Add (Il.Tmp clsHi) (Il.Tmp clsAdd) s10

                ( physLo, s12 ) =
                    binArg Mul (Il.Tmp cls) (Il.Con (gcSmallGran * RtLayout.wordBytes)) s11

                ( bigIdx, s13 ) =
                    binArg Sub (Il.Tmp cls) (Il.Con (gcBigBase - 1)) s12

                ( physHi, s14 ) =
                    binArg Mul (Il.Tmp bigIdx) (Il.Con (gcBigGran * RtLayout.wordBytes)) s13

                ( physGap, s15 ) =
                    binArg Sub (Il.Tmp physLo) (Il.Tmp physHi) s14

                ( physAdd, s16 ) =
                    binArg Mul (Il.Tmp small) (Il.Tmp physGap) s15

                ( phys, s17 ) =
                    binArg Add (Il.Tmp physHi) (Il.Tmp physAdd) s16

                ( clsBits, s18 ) =
                    binArg Mul (Il.Tmp cls) (Il.Con 4) s17

                ( hdr, s19 ) =
                    binArg Add
                        (Il.Tmp clsBits)
                        (Il.Con
                            (kind
                                * pow2 RtLayout.heapKindShift
                                + (if RtLayout.heapKindScanned kind then
                                    2

                                   else
                                    0
                                  )
                            )
                        )
                        s18
            in
            ( Il.Tmp hdr, Il.Tmp phys, s19 )


{-| THE FAST ARM'S RESULT, in the join's temp.  A plain seat hands back the
BODY; `Rt.allocRaw` hands back the BYTE BASE and initialises the two units
below it (unit 0 the cell's own byte self-address — `Rt.gcScavPtr`'s promotion
fixup reads it — and unit 1 the length, which `mkstr` overwrites), so this
writes both and returns `body + 2 units`, exactly as the seat does.
-}
wordAllocResult : WordAllocPlan -> String -> Il.Arg -> S -> S
wordAllocResult plan res body s0 =
    if plan.byteBase then
        let
            ( base, s1 ) =
                binArg Add body (Il.Con (RtLayout.heapBodyUnitOffset s0.c.layout 2)) s0

            ( lenUnit, s2 ) =
                binArg Add body (Il.Con (RtLayout.heapBodyUnitOffset s0.c.layout 1)) s1
        in
        s2
            |> storeUnit (Il.Tmp base) body
            |> storeUnit (Il.Con 0) (Il.Tmp lenUnit)
            |> emit (Bin (Just res) L Add (Il.Tmp base) (Il.Con 0))

    else
        emit (Bin (Just res) L Add body (Il.Con 0)) s0


{-| CONTRACTION C1 — the six Region ADDRESSES the inline allocation path reads,
resolved ONCE per defun and threaded to every site.

WHY THIS IS SOUND (the whole argument, restated against the runtime):
`runtime.mid:5654`'s `wstore(glob, 0, base)` is the ONLY store to globals word
0 (MEASURED: `rg 'wstore\((glob|base|g), 0,' runtime.mid` answers that one line
plus the prose at :5693 that states the property), and `gcInit` is the only
function that runs it. So the region pointer is WRITE-ONCE and its six field
addresses are invariant for the life of the process — `add %region, K` is a
constant of the activation, which is what makes it hoistable, and the region is
not a collected object (`:5693`) so a value parked across a safepoint cannot
go stale the way a heap pointer would.

WHAT IS NOT HOISTED, and must never be: the LOADS. `allocated` (slot 11) and
`youngCursor` (slot 31) are written by every allocation and by every collect,
`heapStart`/`heapEnd`/`young`/`youngEnd` by the growth path, so their VALUES
are per-site reads. C1 hoists ADDRESS ARITHMETIC ONLY.

THE BOOT WINDOW: the region is legitimately 0 before the first allocation
(`Rt.gcInit` is reached lazily through the seat). A defun activated in that
window caches 0 — and every one of its sites then takes the absent check's
SLOW arm, which is the correct path. The cached address is only ever
dereferenced AFTER the per-site check proves the region non-zero, so the hoist
cannot read a stale region; it can only miss the fast path for one activation.
-}
type alias AllocAddrs =
    { region : String
    , allocated : String
    , heapStart : String
    , heapEnd : String
    , young : String
    , youngEnd : String
    , youngCursor : String
    }


{-| One defun's hoist: the addresses above plus the prologue instructions that
define them (withPrologue splices those into the ENTRY block). `Nothing` in
`S.allocHoist` means no inline site has been lowered yet, so a defun with no
allocation pays nothing.
-}
type alias AllocHoist =
    { addrs : AllocAddrs
    , prologue : List Il.Inst
    }


{-| This defun's hoisted addresses, materializing them at the FIRST inline
site. The temps are allocated here (so the site can name them) but DEFINED in
the prologue — which is emitted before every block, and the entry block
dominates them all, so the def-use order is the IL's ordinary one.
-}
allocHoistFor : S -> ( AllocAddrs, S )
allocHoistFor s =
    case s.c.allocHoist of
        Just hoist ->
            ( hoist.addrs, s )

        Nothing ->
            let
                ( regionT, s1 ) =
                    freshTmp s

                ( allocatedT, s2 ) =
                    freshTmp s1

                ( heapStartT, s3 ) =
                    freshTmp s2

                ( heapEndT, s4 ) =
                    freshTmp s3

                ( youngT, s5 ) =
                    freshTmp s4

                ( youngEndT, s6 ) =
                    freshTmp s5

                ( cursorT, s7 ) =
                    freshTmp s6

                addrs =
                    { region = regionT
                    , allocated = allocatedT
                    , heapStart = heapStartT
                    , heapEnd = heapEndT
                    , young = youngT
                    , youngEnd = youngEndT
                    , youngCursor = cursorT
                    }

                at t slot =
                    Bin (Just t) L Add (Il.Tmp regionT) (Il.Con (regionOff slot))

                hoist =
                    { addrs = addrs
                    , prologue =
                        Load (Just regionT) L LoadL (Il.Sym RtGc.globDataSym)
                            :: List.map2 at
                                [ allocatedT, heapStartT, heapEndT, youngT, youngEndT, cursorT ]
                                [ regionSlots.allocated
                                , regionSlots.heapStart
                                , regionSlots.heapEnd
                                , regionSlots.young
                                , regionSlots.youngEnd
                                , regionSlots.youngCursor
                                ]
                    }
            in
            ( addrs, (setAllocHoist (Just hoist ) s7) )


{-| THE INLINE YOUNG-BUMP ALLOCATION.  Emits the tests and the bump and leaves
the result in ONE temp that BOTH arms define: the IL is non-SSA on purpose
(`Mid.Qbe.Il`'s header — QBE's own SSA construction renames a temp assigned in
two branches), so the join needs no slot and no phi.

The preamble has TWO shapes and they differ ONLY in where the region load and
the six address adds come from: `allocHoistFor` (the prologue, C1) or this
site (`cseLevel = 0`, i.e. `QBE_NOCSE=0`, the pre-C1 shape reproduced
instruction for instruction — C1's attribution window, so the temp supply order
in that arm is part of the contract). Everything after the preamble is ONE
copy, shared by both.
-}
midGcAllocYoung : WordAllocPlan -> String -> Il.Arg -> S -> ( Il.Arg, S )
midGcAllocYoung plan seatKey lenA s0 =
    let
        ( slowLbl, s1 ) =
            freshLbl "allocslow" s0

        ( chkLbl, s2 ) =
            freshLbl "allocchk" s1

        ( fastLbl, s3 ) =
            freshLbl "allocfast" s2

        ( joinLbl, s4 ) =
            freshLbl "allocjoin" s3

        ( res, s5 ) =
            freshTmp s4

        ( countA, s6 ) =
            plan.count lenA s5

        ( hdrA, physA, s7 ) =
            wordAllocHeader plan.kind countA s6

        -- THE REGION, in one of two shapes.  C1: ONE load in the defun
        -- prologue, reused by every site (and the `add %region, K` addresses
        -- with it).  `QBE_NOCSE=1`: the pre-C1 shape — the load and every
        -- address re-materialized HERE.
        ( regionT, hoisted, s8 ) =
            if not (rungOn 1 s0.c.cseLevel) then
                let
                    ( r, sa ) =
                        freshTmp s7

                    ( absentT, sb ) =
                        freshTmp sa
                in
                ( r
                , Nothing
                , sb
                    |> emit (Load (Just r) L LoadL (Il.Sym RtGc.globDataSym))
                    |> emit (Cmp (Just absentT) L Ceq (Il.Tmp r) (Il.Con 0))
                    |> closeBlock (Jnz (Il.Tmp absentT) slowLbl chkLbl)
                    |> startBlock chkLbl
                )

            else
                let
                    ( addrs, sa ) =
                        allocHoistFor s7

                    -- THE ABSENT CHECK STAYS PER SITE.  It is the one part of
                    -- the preamble that is NOT invariant: the region is
                    -- legitimately 0 until `Rt.gcInit` runs, and keeping the
                    -- check here is what makes a cached 0 harmless — it routes
                    -- the site to the seat call (correct, merely slow) instead
                    -- of dereferencing a null region.
                    ( absentT, sb ) =
                        freshTmp sa
                in
                ( addrs.region
                , Just addrs
                , sb
                    |> emit (Cmp (Just absentT) L Ceq (Il.Tmp addrs.region) (Il.Con 0))
                    |> closeBlock (Jnz (Il.Tmp absentT) slowLbl chkLbl)
                    |> startBlock chkLbl
                )

        -- ONE Region field's ADDRESS: the hoisted temp, or one `add` emitted
        -- HERE, at its load.  The second shape is what keeps the hatch arm
        -- byte-identical to pre-C1 — not merely the same instruction SET but
        -- the same ORDER (add, load, add, load), which is also the order
        -- Peephole and the temp supply see.
        field : (AllocAddrs -> String) -> Int -> S -> ( String, S )
        field pick slot sh =
            case hoisted of
                Just addrs ->
                    ( pick addrs, sh )

                Nothing ->
                    memAddr (Il.Tmp regionT) (regionOff slot) sh

        -- THE COLLECT TRIGGER (gcAlloc's, first): allocated > (heapEnd - heapStart)/4
        ( alAt, s9 ) =
            field .allocated regionSlots.allocated s8

        ( allocatedW, s10 ) =
            loadWordAt alAt s9

        ( hsAt, s11 ) =
            field .heapStart regionSlots.heapStart s10

        ( heapStartW, s12 ) =
            loadWordAt hsAt s11

        ( heAt, s13 ) =
            field .heapEnd regionSlots.heapEnd s12

        ( heapEndW, s14 ) =
            loadWordAt heAt s13

        ( spanT, s15 ) =
            binArg Sub (Il.Tmp heapEndW) (Il.Tmp heapStartW) s14

        ( limT, s16 ) =
            binArg Shr (Il.Tmp spanT) (Il.Con 2) s15

        ( overT, s17 ) =
            cmpArg Csgt (Il.Tmp allocatedW) (Il.Tmp limT) s16

        -- THE NURSERY: young != 0 and cursor + phys <= youngEnd
        ( yoAt, s18 ) =
            field .young regionSlots.young s17

        ( youngW, s19 ) =
            loadWordAt yoAt s18

        ( offT, s20 ) =
            cmpArg Ceq (Il.Tmp youngW) (Il.Con 0) s19

        ( yeAt, s21 ) =
            field .youngEnd regionSlots.youngEnd s20

        ( youngEndW, s22 ) =
            loadWordAt yeAt s21

        ( ycAt, s23 ) =
            field .youngCursor regionSlots.youngCursor s22

        ( cursorW, s24 ) =
            loadWordAt ycAt s23

        -- THE BUMP IS IN BYTES (`physA` is `phys * 8`, gcAlloc's own unit).
        ( nextT, s25 ) =
            binArg Add (Il.Tmp cursorW) physA s24

        ( fillT, s26 ) =
            cmpArg Csgt (Il.Tmp nextT) (Il.Tmp youngEndW) s25

        ( bad1, s27 ) =
            binFlag Or overT offT s26

        ( bad2, s28 ) =
            binFlag Or bad1 fillT s27

        fastOpened =
            s28
                |> closeBlock (Jnz (Il.Tmp bad2) slowLbl fastLbl)
                |> startBlock fastLbl

        -- THE HEADER: the two words gcAlloc writes, at -16 and -8 from the body
        -- at 8 bytes, at -8 and -4 at 4 (the header is `heapHeaderBytes`).
        -- THE COUNT'S STEP IS THE INSTANCE'S WORD (`layout.wordBytes`), not the
        -- module's 8-byte constant: at 4 bytes the constant put the count AT the
        -- body (`cursor - 0`), so every inline-allocated object was born with a
        -- header count of whatever its body unit 0 later held and `veclen`
        -- answered 0 — MEASURED: `Vecfill.fill 1000` at QBE_WORDWIDTH=32 died in
        -- `Rt.recGetGo`'s own bound (`0 >= veclen(rec) - 1`) on the Builder
        -- record, while the w64 arm was byte-identical (the constant IS 8 there).
        ( hdrAt, s29 ) =
            binArg Sub (Il.Tmp cursorW) (Il.Con (0 - RtLayout.heapHeaderOffset s28.c.layout)) fastOpened

        ( cntAt, s30 ) =
            binArg Sub (Il.Tmp cursorW) (Il.Con (0 - RtLayout.heapHeaderOffset s28.c.layout - s28.c.layout.wordBytes)) s29

        ( bumpedT, s31 ) =
            binArg Add (Il.Tmp allocatedW) physA s30

        fastDone =
            s31
                |> storeUnit hdrA (Il.Tmp hdrAt)
                |> storeUnit countA (Il.Tmp cntAt)
                -- `youngCursor` and `allocated` are the Region STRUCT's fields
                -- — machine words at both widths (`regionOff`), never the
                -- value unit — so these two are `storel` on every instance.
                |> emit (Store StoreL (Il.Tmp nextT) (Il.Tmp ycAt))
                |> emit (Store StoreL (Il.Tmp bumpedT) (Il.Tmp alAt))
                |> wordAllocResult plan res (Il.Tmp cursorW)
                |> jumpTo joinLbl
                |> startBlock slowLbl

        ( slowBody, s32 ) =
            midGcAllocSeatCall seatKey lenA fastDone
    in
    ( Il.Tmp res
    , s32
        |> emit (Bin (Just res) L Add slowBody (Il.Con 0))
        |> jumpTo joinLbl
        |> startBlock joinLbl
    )


{-| stage 6 P1b Step B — the slot base of a Value operand, when that operand
is ALREADY a slot-resident binder (a `:val` param, a value `let`, a capture,
a case scrutinee).  A field projection (`payload`/`payload32`/`tagis`/
`tagOf`) on such a binder reads its word straight out of the binder's OWN
slot; the pre-existing shape re-`lowerVal`-ed the binder into a FRESH slot
first, which for a `:val` is a full 40-byte Blit — so `Rt.applyGo`'s five
`payload(f, k)`/`tagis(f, 6)` reads re-blitted the same 40-byte `f` five
times.  rawInt/rawFloat/rawWord binders are never in `binderSlots` (a binder
is registered in exactly ONE map — lowerLetBinder), so the membership test
alone picks out the real Value slots.
-}
slotBaseOf : Exp -> S -> Maybe Il.Arg
slotBaseOf exp s =
    -- stage 6 P1b Step B: the read-direct-from-slot fast path.  B4 removed the
    -- midDriver gate (there is no OFF route any more), so this is unconditional.
    case exp of
        Var id ->
            valueBaseOf id s

        _ ->
            Nothing


{-| The base address of a Value operand for a field projection: the binder's
own slot when `slotBaseOf` matches (no copy), else a fresh slot holding the
lowered Value (the pre-existing shape).  Exactly the semantics `lowerVal`-then-
load had; only the redundant Blit is gone.
-}
rawValueBase : Exp -> S -> Result String ( Il.Arg, S )
rawValueBase v s =
    case slotBaseOf v s of
        Just base ->
            Ok ( base, s )

        Nothing ->
            let
                ( vslot, s1 ) =
                    freshSlot s
            in
            lowerVal v vslot s1
                |> Result.map (\s2 -> ( Il.Tmp (slotTmp vslot), s2 ))


{-| Evaluate ONE raw-word expression (a raw node argument position): a word
constant, a raw-word binder's temp, or a word-producing raw node computed
into a fresh temp.  Anything else — a Value binder, a value expression — is a
LOUD register-class error, never an implicit rebox or address-of.
-}
rawWordArg : Exp -> S -> Result String ( Il.Arg, S )
rawWordArg exp s =
    case exp of
        Lit (LNumber n) ->
            Ok ( Il.Con n, s )

        Lit (LNumberBig digits) ->
            -- A raw WORD constant is `Il.Con`-shaped, i.e. a host number, so a
            -- literal above 2^53 has no honest form in this position.  Loud,
            -- never rounded.
            Err
                ("a raw-word literal above 2^53 (`"
                    ++ digits
                    ++ "`) has no exact `Il.Con` form — spell it as a value literal instead"
                )

        Var id ->
            case Dict.get id s.c.rawWord of
                Just a ->
                    Ok ( a, s )

                Nothing ->
                    -- B4: an INT binder (S4's raw `l` operand) IS a word — the
                    -- same register class, one representation.  Without this
                    -- arm a `word n = 3;` local could not be read in ANY raw
                    -- position (a compare, an index, `mknum(n)`), so a
                    -- READ-ONLY loop bound was unexpressible: exactly the
                    -- register the auto-cell rule promises to leave alone.
                    case Dict.get id s.c.rawInt of
                        Just a ->
                            Ok ( a, s )

                        Nothing ->
                            case Dict.get id s.c.paramPayload of
                                Just ( base, off ) ->
                                    -- F7: a WORD-CLASS parameter of a VALUE-ABI
                                    -- defun — its slot holds the boxed Value
                                    -- the CALLER built, so the raw word is the
                                    -- box's PAYLOAD.  Read at the use, so a
                                    -- self-tail's parameter rebind is visible
                                    -- on every pass.
                                    if wordArm s then
                                        -- THE WORD ARM boxes a word as a
                                        -- tagged Value WORD (MEASURED: the
                                        -- caller stages the literal 41 as
                                        -- `storel 328`), so the read is the
                                        -- arm's ONE payload-extraction seat:
                                        -- a fixnum comes back `sar`-ed, and a
                                        -- shape with no payload word refuses
                                        -- loudly there rather than returning a
                                        -- tag.  `mknum`'s assert at the CALL
                                        -- is the arm's bound: an i61 word is
                                        -- the only word a 64-bit tagged Value
                                        -- can carry.
                                        Ok (wordPayloadWord PAny base 0 s)

                                    else
                                        let
                                            ( addr, s1 ) =
                                                if off == 0 then
                                                    ( base, s )

                                                else
                                                    let
                                                        ( pa, s2 ) =
                                                            freshTmp s
                                                    in
                                                    ( Il.Tmp pa, emit (Bin (Just pa) L Add base (Il.Con off)) s2 )

                                            ( pv, s3 ) =
                                                freshTmp s1
                                        in
                                        Ok ( Il.Tmp pv, emitValueLoad pv addr s3 )

                                Nothing ->
                                    Err ("qbe: binder id " ++ String.fromInt id ++ " is not a raw word — value binders cannot appear in raw-argument positions [" ++ s.c.defunKey ++ "]")

        Unsafe (RawAllocVector len) ->
            rawWordArg len s
                |> Result.map
                    (\( lenA, s1 ) ->
                        midGcAllocSeat "Rt.allocVector" lenA s1
                    )

        Unsafe (RawVecAddr addr) ->
            -- AREA 3 (PAYLOAD ACCESS), the ELEMENT-ADDRESS half (perf
            -- word-arm-area3rt).  The arm is UNCHANGED and it is `elemAddr`'s:
            -- it strides by the LAYOUT, so at 8 bytes it is the word arm's
            -- element address.  What was missing was not this node but a way to
            -- produce the BASE it takes — `RawVecBody`, which is why the
            -- refusal this arm used to raise is gone rather than relaxed.
            rawWordArg addr.vec s
                |> Result.andThen
                    (\( vecT, s1 ) ->
                        rawWordArg addr.index s1
                            |> Result.map
                                (\( idxT, s2 ) ->
                                    let
                                        ( eT, s3 ) =
                                            elemAddr vecT idxT s2
                                    in
                                    ( Il.Tmp eT, s3 )
                                )
                    )

        Unsafe (RawVecBody body) ->
            -- THE ELEMENT BASE of a Value (perf word-arm-area3rt).
            --
            -- THE VAL ARM IS THE SAME EMIT AS `payload(v, 0)` — same temps, same
            -- ops, same order — so every runtime site rewritten to `vecbody(v)`
            -- emits the val arm's .ssa BYTE FOR BYTE.  That is what keeps the
            -- corpus at 159/159 with NO re-freeze; a rewrite that emitted
            -- anything else here would MOVE the val arm, which is exactly the
            -- defect the corpus exists to catch.
            --
            -- THE WORD ARM is the SHAPE fork `wordPayloadWord` makes, one step
            -- earlier: a fixnum's payload IS the base word (a `mknum(ptr)` Value
            -- carries a raw C pointer, and the runtime's staging buffers travel
            -- that way), a heap object's base is its BODY (untag, then past the
            -- 2-word header), and an immediate has neither — so it refuses
            -- loudly, as a payload read does.  Note what is NOT here: no
            -- `payloadWordOffset`, because on this arm a payload word is not a
            -- shifted field of a 40-byte record.
            if wordArm s then
                rawValueBase body.value s
                    |> Result.map (\( base, s1 ) -> wordVecBody (payloadHint body.value s) base s1)

            else
                rawValueBase body.value s
                    |> Result.map
                        (\( base, s1 ) ->
                            let
                                ( aT, s2 ) =
                                    freshTmp s1

                                ( t, s3 ) =
                                    freshTmp s2
                            in
                            ( Il.Tmp t
                            , emit (Bin (Just aT) L Add base (Il.Con (RtLayout.payloadWordOffset s.c.layout 0))) s3
                                |> emitValueLoad t (Il.Tmp aT)
                            )
                        )

        Unsafe (RawVecLen body) ->
            -- THE ELEMENT COUNT (perf word-arm-area3rt, the review's BLOCKER 2).
            --
            -- THE VAL ARM IS THE SAME EMIT AS `payload32(v, 1)` — same temps,
            -- same ops, same order — so a runtime site rewritten to `veclen(v)`
            -- emits the val arm's .ssa BYTE FOR BYTE (the corpus is the proof,
            -- and it is why this is a node rather than an arm-spliced defun: a
            -- `call Rt.vecLen(..)` would move every one of those sites on the
            -- val arm).
            --
            -- THE WORD ARM READS THE HEADER'S COUNT WORD.  `gcAlloc` writes
            -- `wstore(cursor, -1, countW)` — header word 1, i.e. ONE word
            -- before the body — because an inline body has no room for a count
            -- of its own.  The low half is taken and sign-extended, exactly as
            -- the val arm's `loadw` + `extsw` is: both arms answer an i32.
            if wordArm s then
                rawValueBase body.value s
                    |> Result.map (\( base, s1 ) -> wordVecLen base s1)

            else
                rawValueBase body.value s
                    |> Result.map
                        (\( base, s1 ) ->
                            let
                                ( aT, s2 ) =
                                    freshTmp s1

                                ( wT, s3 ) =
                                    freshTmp s2

                                ( t, s4 ) =
                                    freshTmp s3
                            in
                            ( Il.Tmp t
                            , emit (Bin (Just aT) L Add base (Il.Con (RtLayout.payloadWordOffset s.c.layout 1))) s4
                                |> emit (Load (Just wT) W LoadW (Il.Tmp aT))
                                |> emit (Unary (Just t) L Extsw (Il.Tmp wT))
                            )
                        )

        Unsafe (RawTagOf v) ->
            -- S2 (VR3b3 FIX): REFUSED under the word arm.  `tagof` promises the
            -- VALTAG (`Mid.Ir`'s `RawTagOf` contract), and on the word arm the
            -- value word's low bits name the SHAPE (...001 = "a heap object"),
            -- not the constructor - every heap object would answer 1, nil 2,
            -- error 5.  A consumer comparing against valtag constants would be
            -- silently wrong, so the honest answer is the loud one; `tagis` is
            -- the reader that dispatches correctly (`wordTagIs`).
            if wordArm s then
                Err
                    (wordArmUnsupported
                        (wordArea
                            "AREA 2 (TAG TESTS)"
                            "`tagof(v)` - the word arm's value tag names the SHAPE (...001 = a heap object), not the VALTAG the node promises, so a consumer comparing against valtag constants would be silently wrong; `tagis` dispatches to the word encoding and is the reader to use"
                        )
                    )

            else
                rawValueBase v s
                    |> Result.map
                        (\( base, s1 ) ->
                            let
                                ( t, s2 ) =
                                    freshTmp s1
                            in
                            ( Il.Tmp t, emit (Load (Just t) W LoadW base) s2 )
                        )

        Unsafe (RawPayload p) ->
            -- AREA B (perf VR3b3): a payload word.  A 40-byte Value's payload
            -- word `i` is at `payloadWordOffset i`; a word-arm payload is a
            -- SHAPE decided by the value's low tag (`wordPayloadWord`), and a
            -- read on a word that has no payload refuses loudly.
            if wordArm s then
                rawValueBase p.value s
                    |> Result.map (\( base, s1 ) -> wordPayloadWord (payloadHint p.value s) base p.word s1)

            else
                rawValueBase p.value s
                    |> Result.map
                        (\( base, s1 ) ->
                            let
                                ( aT, s2 ) =
                                    freshTmp s1

                                ( t, s3 ) =
                                    freshTmp s2
                            in
                            ( Il.Tmp t
                            , emit (Bin (Just aT) L Add base (Il.Con (RtLayout.payloadWordOffset s.c.layout p.word))) s3
                                |> emitValueLoad t (Il.Tmp aT)
                            )
                        )

        -- ===== STEP 5 (osier-midprims): the scalar + string word producers
        Unsafe (RawPayload32 p) ->
            -- the i32 FIELDS (str.len, vector.len, boolean): loadsw at the
            -- word's low half + extsw to the l word class.  A 64-bit read
            -- here would compare garbage high halves against Zig-built
            -- Values (the extern-struct store never writes them).
            if wordArm s then
                -- AREA B + D (perf VR3b3): the i32 field of a word-arm payload
                -- word.  The shape dispatch is `wordPayloadWord`'s (the same
                -- fixnum/heap split, the same refusal), and the field is the
                -- LOW HALF of that 8-byte word: a string's `len` is body unit
                -- `lenFieldWord`, read here with no string-specific arm.
                rawValueBase p.value s
                    |> Result.map (\( base, s1 ) -> wordPayloadField32 (payloadHint p.value s) base p.word s1)

            else
                rawValueBase p.value s
                    |> Result.map
                        (\( base, s1 ) ->
                            let
                                ( aT, s2 ) =
                                    freshTmp s1

                                ( wT, s3 ) =
                                    freshTmp s2

                                ( t, s4 ) =
                                    freshTmp s3
                            in
                            ( Il.Tmp t
                            , emit (Bin (Just aT) L Add base (Il.Con (RtLayout.payloadWordOffset s.c.layout p.word))) s4
                                |> emit (Load (Just wT) W LoadW (Il.Tmp aT))
                                |> emit (Unary (Just t) L Extsw (Il.Tmp wT))
                            )
                        )

        Unsafe (RawTagIs ti) ->
            -- tag == n as 0/1 (w), extended to the l word class — box it with
            -- RawMkValue tag 3 to branch (`If` reads a boolean Value).
            -- AREA C (perf VR3b3): under the word arm the VALTAG is dispatched
            -- to its word ENCODING by `wordTagIs` (an immediate compare, or a
            -- header kind-code read with code 0 refused by name).
            if wordArm s then
                rawValueBase ti.value s
                    |> Result.andThen (\( base, s1 ) -> wordTagIs base ti.tag s1)

            else
                rawValueBase ti.value s
                    |> Result.map
                        (\( base, s1 ) ->
                            let
                                ( tagT, s2 ) =
                                    freshTmp s1

                                ( isT, s3 ) =
                                    freshTmp s2

                                ( t, s4 ) =
                                    freshTmp s3
                            in
                            ( Il.Tmp t
                            , emit (Load (Just tagT) W LoadW base) s4
                                |> emit (Cmp (Just isT) W Ceq (Il.Tmp tagT) (Il.Con ti.tag))
                                |> emit (Unary (Just t) L Extsw (Il.Tmp isT))
                            )
                        )

        Unsafe (RawBin bin) ->
            -- RAdd..RDiv AND the three shifts at `l` (i64 wrap/trunc).  A
            -- shift moves the WHOLE word, so its class is the word's: at `l`
            -- the count is masked by the RESULT class — the hardware's own
            -- rule, modulo 64 at a 64-bit result — which is QBE's own
            -- documented contract ("the shifting amount is taken modulo the
            -- size of the result type", vendor/qbe/doc/il.txt:698-704) and not
            -- the mod-32 a `w` op imposes.  The REST of the bitwise family
            -- (and/or/xor) stays at `w` with the JS contract: SIGN-extend back
            -- (extsw).  So the mod-32 masking IS the `w` class's rule and
            -- remains the CALLER's contract THERE (the JS/Elm Bitwise family
            -- masks mod 32); at `l` it is the hardware's.  The node is the
            -- bare op.
            rawWordArg bin.a s
                |> Result.andThen (\( aT, s1 ) -> rawWordArg bin.b s1 |> Result.map (\( bT, s2 ) -> ( aT, bT, s2 )))
                |> Result.map
                    (\( aT, bT, s3 ) ->
                        case bin.op of
                            RAdd ->
                                let
                                    ( t, s4 ) =
                                        freshTmp s3
                                in
                                ( Il.Tmp t, emit (Bin (Just t) L Add aT bT) s4 )

                            RSub ->
                                let
                                    ( t, s4 ) =
                                        freshTmp s3
                                in
                                ( Il.Tmp t, emit (Bin (Just t) L Sub aT bT) s4 )

                            RMul ->
                                let
                                    ( t, s4 ) =
                                        freshTmp s3
                                in
                                ( Il.Tmp t, emit (Bin (Just t) L Mul aT bT) s4 )

                            RDiv ->
                                let
                                    ( t, s4 ) =
                                        freshTmp s3
                                in
                                ( Il.Tmp t, emit (Bin (Just t) L Div aT bT) s4 )

                            RShl ->
                                let
                                    ( t, s4 ) =
                                        freshTmp s3
                                in
                                ( Il.Tmp t, emit (Bin (Just t) L Shl aT bT) s4 )

                            RShAr ->
                                let
                                    ( t, s4 ) =
                                        freshTmp s3
                                in
                                ( Il.Tmp t, emit (Bin (Just t) L Sar aT bT) s4 )

                            RShR ->
                                let
                                    ( t, s4 ) =
                                        freshTmp s3
                                in
                                ( Il.Tmp t, emit (Bin (Just t) L Shr aT bT) s4 )

                            _ ->
                                -- the i32 family: and/or/xor at `w` into t,
                                -- then the SIGN extension INTO the l result
                                -- temp.  The three shifts are `l` arms above
                                -- now (a shift is a word-width op) and the
                                -- arithmetic family has its own, so the only
                                -- ops that can ARRIVE here are the three
                                -- bitwise ones; the catch-all below is the Elm
                                -- exhaustiveness check's, not the IR's (Elm
                                -- has no refinement on `bin.op`).
                                let
                                    ( t, s4 ) =
                                        freshTmp s3

                                    ( rT, s5 ) =
                                        freshTmp s4

                                    wop =
                                        case bin.op of
                                            RBitAnd ->
                                                And

                                            RBitOr ->
                                                Or

                                            RBitXor ->
                                                Xor

                                            _ ->
                                                -- UNREACHABLE BY CONSTRUCTION:
                                                -- the three shifts are the `l`
                                                -- arms above and `+ - * /` are
                                                -- their own arms, so nothing
                                                -- else reaches this case.
                                                And
                                in
                                ( Il.Tmp rT
                                , emit (Bin (Just t) W wop aT bT) s5
                                    |> emit (Unary (Just rT) L Extsw (Il.Tmp t))
                                )
                    )

        Unsafe (RawUn un) ->
            rawWordArg un.v s
                |> Result.map
                    (\( vT, s1 ) ->
                        case un.op of
                            RBitNot ->
                                -- ~i32: xor -1 at `w`, sign-extended back
                                let
                                    ( t, s2 ) =
                                        freshTmp s1

                                    ( rT, s3 ) =
                                        freshTmp s2
                                in
                                ( Il.Tmp rT
                                , emit (Bin (Just t) W Xor vT (Il.Con -1)) s3
                                    |> emit (Unary (Just rT) L Extsw (Il.Tmp t))
                                )

                            RSext ->
                                let
                                    ( rT, s2 ) =
                                        freshTmp s1
                                in
                                ( Il.Tmp rT, emit (Unary (Just rT) L Extsw vT) s2 )

                            RUext ->
                                let
                                    ( rT, s2 ) =
                                        freshTmp s1
                                in
                                ( Il.Tmp rT, emit (Unary (Just rT) L Extuw vT) s2 )

                            RFToI32 ->
                                -- f64 word -> i32: Dtosi at `w` (DOUBLE to
                                -- int — `stosi` is the SINGLE variant, the
                                -- stale spelling this comment carried), then
                                -- truncate toward zero, THEN extsw into the l
                                -- class (the ToInt32 result re-enters word
                                -- math sign-extended).
                                let
                                    ( t, s2 ) =
                                        freshTmp s1

                                    ( rT, s3 ) =
                                        freshTmp s2
                                in
                                ( Il.Tmp rT
                                , emit (Unary (Just t) W Dtosi vT) s3
                                    |> emit (Unary (Just rT) L Extsw (Il.Tmp t))
                                )

                            RFToI64 ->
                                -- f64 word -> i64: the SAME `dtosi`, one class
                                -- wider.  QBE's `dtosi` takes an `l` result
                                -- (vendor/qbe/doc/il.txt:866, the `I(dd)`
                                -- signature), so nothing narrows and there is
                                -- no `extsw` re-widening step: the result IS
                                -- the word class, which is what makes a
                                -- magnitude past 2^31 survive into `mknum`.
                                let
                                    ( rT, s2 ) =
                                        freshTmp s1
                                in
                                ( Il.Tmp rT, emit (Unary (Just rT) L Dtosi vT) s2 )
                    )

        Unsafe (RawCmp cmp) ->
            -- signed i64 compare -> 0/1: the Cmp lands at `w`, extsw widens
            -- (0/1 unchanged) into the l word class so RawMkValue can box it.
            rawWordArg cmp.a s
                |> Result.andThen (\( aT, s1 ) -> rawWordArg cmp.b s1 |> Result.map (\( bT, s2 ) -> ( aT, bT, s2 )))
                |> Result.map
                    (\( aT, bT, s3 ) ->
                        let
                            ( t, s4 ) =
                                freshTmp s3

                            ( rT, s5 ) =
                                freshTmp s4
                        in
                        ( Il.Tmp rT
                        , emit (Cmp (Just t) L (rawCmpOp cmp.op) aT bT) s5
                            |> emit (Unary (Just rT) L Extsw (Il.Tmp t))
                        )
                    )

        Unsafe (RawAllocRaw len) ->
            -- GC_STR safepoint (Mid.Ir's node contract): n raw bytes via the
            -- runtime's allocRaw seat.  The result is a raw temp, invalid
            -- across the NEXT safepoint — the same discipline RawAllocVector
            -- states.
            rawWordArg len s
                |> Result.map
                    (\( lenA, s1 ) ->
                        midGcAllocSeat "Rt.allocRaw" lenA s1
                    )

        Unsafe (RawByteLoad bl) ->
            -- loadub + extuw: a byte is 0..255 (zero-extend; there is no
            -- sign in a byte).
            rawWordArg bl.ptr s
                |> Result.andThen
                    (\( pT, s1 ) ->
                        rawWordArg bl.index s1
                            |> Result.map
                                (\( iT, s2 ) ->
                                    let
                                        ( aT, s3 ) =
                                            freshTmp s2

                                        ( t, s4 ) =
                                            freshTmp s3

                                        ( rT, s5 ) =
                                            freshTmp s4
                                    in
                                    ( Il.Tmp rT
                                    , emit (Bin (Just aT) L Add pT iT) s5
                                        |> emit (Load (Just t) W LoadUb (Il.Tmp aT))
                                        |> emit (Unary (Just rT) L Extuw (Il.Tmp t))
                                    )
                                )
                    )

        Unsafe (RawWordLoad wl) ->
            -- loadl at ptr + 8*index (the index is a WORD offset — Mid.Ir's
            -- node contract).  A MACHINE word, `l` at BOTH widths (VAL-REMOVAL
            -- V1/U1c D1: `wordAddr` strides 8 whatever the width, so U1b's
            -- value-word read here read 4 bytes of an 8-byte slot).
            --
            -- (U1c-2a D10) THE VALUE UNIT IS THE OTHER CASE, and it differs ONLY
            -- in the width: stride `wordBytes` (8 at both arms' 8-byte word, 4
            -- at QBE_WORDWIDTH=32), `loadw` then `extsw` into the `l` the node
            -- promises.  At 8 bytes it is the SAME TWO INSTRUCTIONS as the
            -- machine arm — `elemAddr`'s `mul 8` is `wordAddr`'s — which is
            -- what keeps every w64 emit byte-identical.
            rawWordArg wl.ptr s
                |> Result.andThen
                    (\( pT, s1 ) ->
                        rawWordArg wl.index s1
                            |> Result.map
                                (\( iT, s2 ) ->
                                    case wl.unit of
                                        UnitMachine ->
                                            let
                                                ( aT, s3 ) =
                                                    wordAddr pT iT s2

                                                ( t, s4 ) =
                                                    freshTmp s3
                                            in
                                            ( Il.Tmp t
                                            , emit (Load (Just t) L LoadL (Il.Tmp aT)) s4
                                            )

                                        UnitValue ->
                                            let
                                                ( aT, s3 ) =
                                                    unitAddr pT iT s2

                                                ( t, s4 ) =
                                                    freshTmp s3
                                            in
                                            if valueTyOf s.c.layout == W then
                                                let
                                                    ( rT, s5 ) =
                                                        freshTmp s4
                                                in
                                                ( Il.Tmp rT
                                                , -- THE STATE THAT CARRIES `s5`, not `s4`: the
                                                  -- widening's temp was taken from `s4`, so emitting
                                                  -- on `s4` would hand the caller a counter that had
                                                  -- not seen it — the NEXT `freshTmp` then answered
                                                  -- `rT`'s own name and the .ssa redefined a temp
                                                  -- (`%t =w and %t, 7` over an `l` definition, MEASURED
                                                  -- as qbe's "invalid type for first operand").
                                                  emit (Load (Just t) W LoadW (Il.Tmp aT)) s5
                                                    |> emit (Unary (Just rT) L Extsw (Il.Tmp t))
                                                )

                                            else
                                                ( Il.Tmp t
                                                , emit (Load (Just t) L LoadL (Il.Tmp aT)) s4
                                                )
                                )
                    )

        Unsafe (RawMemLoad ml) ->
            -- (cffi U6) load{ub,sb,uh,sh,uw,w} at ptr + off, WIDENING to `l`
            -- in ONE instruction: the `l` result type IS the extension, which
            -- is why nothing follows it (MEASURED on the vendored qbe: `=l
            -- loadsh` of 0xFFFE gives -2, `=l loaduh` gives 65534, `=l
            -- loadsb` of 0xC8 gives -56, `=l loaduw` gives 4294967295).
            --
            -- Why not the `w` + `extuw` shape RawByteLoad uses: that shape is
            -- a two-instruction spelling of the same thing, and it is
            -- retained AS the existing shape it is (its sites are the string
            -- and byte-buffer reads, whose emitted bytes the corpus pins).
            rawWordArg ml.ptr s
                |> Result.map
                    (\( pT, s1 ) ->
                        let
                            ( aT, s2 ) =
                                memAddr pT ml.off s1

                            ( t, s3 ) =
                                freshTmp s2
                        in
                        ( Il.Tmp t
                        , emit (Load (Just t) L (memLoadOp ml.width ml.signed) (Il.Tmp aT)) s3
                        )
                    )

        Unsafe (RawCallRaw seat) ->
            -- alloc-FREE C seat, word args -> word result (Base L both
            -- sides).  rt_halt's `l` result is never defined (the seat exits)
            -- but nothing reads a halt's binder — dead-in-practice, valid IL.
            List.foldl
                (\e acc ->
                    Result.andThen
                        (\( args, st ) ->
                            rawWordArg e st
                                |> Result.map (\( a, st2 ) -> ( args ++ [ ArgVal (Base L) a ], st2 ))
                        )
                        acc
                )
                (Ok ( [], s ))
                seat.args
                |> Result.andThen
                    (\( args, s1 ) ->
                        let
                            ( t, s2 ) =
                                freshTmp s1

                            -- stage 6 U2: the surface's `rawcall rt_halt()`
                            -- (the prim halt arm) routes to the Mid rawAbi
                            -- defun Rt.halt (q_Rt_x2ehalt).  B4 deleted the
                            -- Zig rt_halt seat, so this is unconditional.
                            callee =
                                if seat.sym == "rt_halt" then
                                    "q_" ++ mangle "Rt.halt"

                                else
                                    seat.sym
                        in
                        -- stage 6 A1: the halt arm's 0 words are checked
                        -- against the rawAbi arity record (a param added to
                        -- Rt.halt in U3-U5 would under-apply here otherwise).
                        if seat.sym == "rt_halt" then
                            rawAbiArityAgree "Rt.halt" (List.length args)
                                |> Result.map (\_ -> ( Il.Tmp t, emit (Call (Just t) (Base L) (Il.Sym callee) args) s2 ))

                        else
                            Ok ( Il.Tmp t, emit (Call (Just t) (Base L) (Il.Sym callee) args) s2 )
                    )

        Unsafe (RawCallExtern seat) ->
            -- (cffi U2) THE TYPED C BOUNDARY — the width fix.  This is the
            -- ONE arm that emits a C call's register classes from the
            -- DECLARATION rather than from `RawCallRaw`'s "everything is a
            -- word" convention:
            --
            --   argument  FW32S / FW32U -> `w`   (a C `int` parameter is
            --                 what %edi holds; passing `l` happens to work,
            --                 which is why this half of the bug was
            --                 invisible — plan §3.2)
            --             FW64        -> `l`   (i64/u64/ptr)
            --   result    FW32S       -> `=w call` + `extsw`  (SIGN-extend:
            --                 the ABI leaves %rax's upper 32 bits
            --                 UNSPECIFIED, so an `l` read of a C `int`
            --                 return is the measured SILENT bug)
            --             FW32U       -> `=w call` + `extuw`
            --             FW64/FVoid  -> `=l call` (FVoid's temp is the
            --                 same dead word RawCallRaw yields today)
            --             FF64        -> `=d call` (an `xmm` result, the
            --                 float-word producer class — cffi U3)
            --
            -- MEASURED against the vendored QBE (plan §3.1): `=w call` +
            -- `extsw` emits `movslq %eax`; `=w call` + `extuw` emits
            -- `movl %eax, %r32d`; `=l call` emits a bare `movq %rax`; a
            -- `=d call` leaves the value in `%xmm0` (the strfromd/fmod
            -- probes).
            let* ws = zipWidths seat.sym seat.argWidths seat.args in
            List.foldl
                (\ew acc ->
                    Result.andThen
                        (\( args, st ) ->
                            rawFfiArg ew st
                                |> Result.map (\( a, st2 ) -> ( args ++ [ ArgVal (ffiArgClass ew.width) a ], st2 ))
                        )
                        acc
                )
                (Ok ( [], s ))
                ws
                |> Result.map
                    (\( args, st ) ->
                        ( withEllipsis seat.varargs seat.fixedArgs args, st )
                    )
                |> Result.andThen
                    (\( args, s1 ) ->
                        let
                            ( t, s2 ) =
                                freshTmp s1

                            -- the EXTENSION temp needs its own
                            -- allocation: the counter must survive
                            -- into s3, or the next freshTmp hands
                            -- out the same name again (MEASURED:
                            -- `%t1 =w csltl %t1, 0`, an
                            -- unassemblable clash).
                            ( e, s3 ) =
                                freshTmp s2
                        in
                        case seat.result of
                            FW32S ->
                                Ok
                                    ( Il.Tmp e
                                    , emit (Call (Just t) (Base W) (Il.Sym seat.sym) args) s3
                                        |> emit (Unary (Just e) L Extsw (Il.Tmp t))
                                    )

                            FW32U ->
                                Ok
                                    ( Il.Tmp e
                                    , emit (Call (Just t) (Base W) (Il.Sym seat.sym) args) s3
                                        |> emit (Unary (Just e) L Extuw (Il.Tmp t))
                                    )

                            FW64 ->
                                Ok
                                    ( Il.Tmp t
                                    , emit (Call (Just t) (Base L) (Il.Sym seat.sym) args) s2
                                    )

                            FVoid ->
                                -- the declared result is DEAD — the
                                -- same `l` temp `rawcall free(..)`
                                -- emits today, so a `-> void`
                                -- declaration moves no existing
                                -- shape (R-09 states the read
                                -- hazard).
                                Ok
                                    ( Il.Tmp t
                                    , emit (Call (Just t) (Base L) (Il.Sym seat.sym) args) s2
                                    )

                            FF64 ->
                                -- (cffi U3) the `d` class: the
                                -- value arrives in %xmm0, so the
                                -- call's own result type is `d`
                                -- and the temp is a FLOAT word —
                                -- isFloatWordExp says so, and the
                                -- checker only ever lets it into a
                                -- float slot (R-16).  No extension:
                                -- there is nothing to extend.
                                Ok
                                    ( Il.Tmp t
                                    , emit (Call (Just t) (Base D) (Il.Sym seat.sym) args) s2
                                    )
                    )

        Unsafe (RawCall call) ->
            -- stage 6 U2: a rawAbi Rt->Rt call (Rt.die/Rt.halt) — WORD args,
            -- WORD result, named q_Rt_* callee.  The lean-:val RawCall lives
            -- in lowerRawVal; this arm is the raw-word twin, reached through
            -- isRawWordExp/rawWordOf when the let binder is a raw temp.
            --
            -- DPARAM: each argument crosses in the CALLEE's declared class
            -- (`rawAbiArg`): an `l` word for a word-class parameter, a `d`
            -- float word for a `float` one.  The class comes from the same ABI
            -- table entry the callee's signature is built from, so an argument
            -- can never be passed in a register the parameter is not.
            if Dict.member call.sym s.c.abi then
                if Dict.member call.sym s.c.defuns then
                    List.indexedMap (\i e -> ( i, e )) call.args
                        |> List.foldl
                            (\( i, e ) acc ->
                                Result.andThen
                                    (\( args, st ) ->
                                        rawAbiArg call.sym i e st
                                            |> Result.map (\( a, st2 ) -> ( args ++ [ a ], st2 ))
                                    )
                                    acc
                            )
                            (Ok ( [], s ))
                        |> Result.map
                            (\( args, s1 ) ->
                                let
                                    ( t, s2 ) =
                                        freshTmp s1
                                in
                                ( Il.Tmp t
                                , emit (Call (Just t) (rawAbiRetSigClass s1 call.sym) (Il.Sym ("q_" ++ mangle call.sym)) args)
                                    -- mid-c scan-map: a push from a SURFACE body is the
                                    -- one this defun must unwind at its exits.  An
                                    -- `Rt.*` body's own `call Rt.rootPushValue(..)` is
                                    -- the runtime's HAND-ROOTED shape (Rt.argvGo), which
                                    -- balances its own `Rt.rootPop`; snapshotting and
                                    -- splicing there would add instructions to the
                                    -- runtime's emit and move the corpus.
                                    (if call.sym == "Rt.rootPushValue" && not (isRtKey s1.c.defunKey) then
                                        setBodyRootPush True s2

                                     else
                                        s2
                                    )
                                )
                            )

                else
                    Err ("qbe: rawCall to rawAbi defun " ++ call.sym ++ " — not in this compile (Mid.Rt.driverSeeds/gcSeeds must seed it)")

            else
                Err ("qbe: rawCall to " ++ call.sym ++ " in a word position — a non-rawAbi Rt call is a :val producer, never a word")

        Unsafe (RawCallAgg call) ->
            -- Call through a RUNTIME WORD with an AGGREGATE result (stage 6
            -- U1a; Mid.Ir's node contract).  The callee and every arg take
            -- the raw-word path; the result is the sret buffer ADDRESS as a
            -- word — the caller reads the fields with RawWordLoad at
            -- +0/+40/+48/... .  Shape "ret" emits `:ret` (80 B, the
            -- bounce-loop call-result shape), "val" emits `:val` (40 B, the
            -- tagged Value).  Legality MEASURED on the vendored qbe:
            -- `%r =:ret call %f(l %argv, w 2)` assembles exit 0 and the
            -- sret temp is addressable (movq %rax,%rcx; movq 40(%rcx),%rcx).
            -- NOT a safepoint-free seat — the callee is unknown generated
            -- code (Mid.Rt classifies the node conservatively allocating).
            -- A1: the callee may ALSO be a NAMED exported symbol (Il.Sym) —
            -- the generated-code call shape (rt_callN by name),
            -- not just a loaded code pointer in a temp.
            -- U3b: `ret` IS NO LONGER A LEGAL SHAPE HERE.  `:ret` survives
            -- only as the WORD arm's frozen closure return (see
            -- `closureRetClass`), and the word arm cannot reach a RawCallAgg
            -- at all (the ported-construct belt refuses everything but value
            -- copies), so an `aggcall ret` on the value arm would name a type
            -- the module no longer emits.  Loud, never a silent reinterpretation.
            if call.shape /= "val" then
                Err
                    ("qbe: rawCallAgg shape \""
                        ++ call.shape
                        ++ "\" — only \"val\" is legal since U3b collapsed the `:ret` call-result shape into `:val` (the `.tail` protocol is gone; a `:ret` sret block has no producer left)"
                    )

            else
                lowerRawCallAgg call s
                    |> Result.map
                        (\( fnA, args, s1 ) ->
                            let
                                ( t, s2 ) =
                                    freshTmp s1
                            in
                            ( Il.Tmp t
                            , emit (Call (Just t) (Agg call.shape) fnA args) s2
                            )
                        )

        Unsafe (RawDataAddr names) ->
            -- (E) the STATIC names array of a positional record: first ensure
            -- each name's `sym:` data def exists (freshData is idempotent —
            -- the SAME defs LSymbol lowering creates), COLLECTING each def's
            -- ACTUAL symbol (freshData names it "dN"; a DRef must point at
            -- that generated name, NOT the "sym:" content key — a DRef to an
            -- undefined symbol fails qbe assembly), then freshData a
            -- content-keyed array of those DRefs and return Il.Sym of it
            -- (Il.Sym IS an Arg — lowerLit LSymbol stores the same class).
            let
                ensure : String -> ( List String, S ) -> ( List String, S )
                ensure name ( acc, st ) =
                    let
                        ( symName, st1 ) =
                            freshData ("sym:" ++ name)
                                (\n -> { name = n, align = Just 8, items = [ DStr name, DByte 0 ], export_ = False })
                                st
                    in
                    ( symName :: acc, st1 )

                ( symNamesRev, s1 ) =
                    List.foldl ensure ( [], s ) names

                ( arrName, s2 ) =
                    freshData ("recnames:" ++ String.join "," names)
                        (\n ->
                            { name = n
                            , align = Just 8
                            , -- THE TWO ARMS' NAMES ARRAYS CARRY DIFFERENT ELEMENT
                              -- KINDS, deliberately (perf word-arm-records R1):
                              --
                              --   val   an array of SYMBOL VALUE structs (40 B
                              --         each: tag 2, pad, name pointer, union
                              --         padding) — the SAME layout a runtime
                              --         dynamic names array has, so Rt.recGet
                              --         walks both with RawVecLoad.  Must match
                              --         gc/types.zig's Value extern struct
                              --         (tag u32@0, union@8).
                              --   word  an array of RAW NAME POINTERS (8 B
                              --         each, `DRef` words).  A word-arm symbol
                              --         is a heap block, so a symbol cannot live
                              --         in `.data` at all; the array holds the
                              --         NUL-terminated name bytes directly, and
                              --         the runtime materialises a symbol cell
                              --         only where a symbol is genuinely in a
                              --         Value position (recToChain's cars).
                              --         Each word is 8-aligned, so it reads as
                              --         tag `000` — a fixnum-looking word the
                              --         collector correctly skips.
                              items =
                                if wordArm s then
                                    List.map (\sn -> DRef sn) (List.reverse symNamesRev)

                                else
                                    List.concatMap
                                        (\sn ->
                                            [ DWord s.c.layout.tagSymbol
                                            , DZero (RtLayout.abiAlign - s.c.layout.valueTagBytes)
                                            , DRef sn
                                            , DZero (s.c.layout.valSizeBytes - s.c.layout.payloadBase - s.c.layout.wordBytes)
                                            ]
                                        )
                                        (List.reverse symNamesRev)
                            , export_ = False
                            }
                        )
                        s1
            in
            Ok ( Il.Sym arrName, s2 )

        Unsafe (RawCStr content) ->
            -- (stage 6 U2) the ADDRESS of a static NUL-terminated string:
            -- freshData the `sym:`-keyed def (the SAME dedup LSymbol and
            -- RawDataAddr's ensure use — a rawstr literal and a symbol/record
            -- field of the same content share ONE data def) and return its
            -- symbol as the word (Il.Sym IS an Arg).
            let
                ( symName, s1 ) =
                    freshData ("sym:" ++ content)
                        (\n -> { name = n, align = Just 8, items = [ DStr content, DByte 0 ], export_ = False })
                        s
            in
            Ok ( Il.Sym symName, s1 )

        Unsafe (RawSym name) ->
            -- (stage 6 A1b) the ADDRESS of a FUNCTION symbol: Il.Sym of the
            -- name VERBATIM (rt_callN/a q_Rt_* defun) — a CODE
            -- label, not a data def.  This is the ONLY rawWordArg producer of
            -- a function Il.Sym; RawCStr/RawDataAddr above go through
            -- freshData and yield dN DATA defs.  `lowerRawCallAgg` accepts
            -- ONLY this (and a loaded code pointer) as a call target.
            Ok ( Il.Sym name, s )

        Unsafe (RawAllocN words) ->
            -- (B4) `n` WORDS of STACK storage: QBE `%t =l allocN 8n`
            -- (Il.Alloc — the same node the prologue uses for the pooled and
            -- lean frames and B6 uses for a struct parameter's entry copy).
            -- A constant size, so vendor/qbe's amd64 isel turns it into a
            -- fixed frame slot: the block costs frame space, never a runtime
            -- call, and the frame's exit reclaims it — which is exactly what
            -- makes a cell or a declared local free-less.
            let
                ( t, s1 ) =
                    freshTmp s
            in
            Ok ( Il.Tmp t, emit (Alloc t (8 * words)) s1 )

        Unsafe (RawFltBin bin) ->
            -- f64 word binop -> `d` temp.  Operands are FLOAT-word
            -- expressions (rawFltArg); landing one in an integer-word
            -- position is a QBE type error at parse time — loud, by design.
            rawFltArg bin.a s
                |> Result.andThen (\( aT, s1 ) -> rawFltArg bin.b s1 |> Result.map (\( bT, s2 ) -> ( aT, bT, s2 )))
                |> Result.map
                    (\( aT, bT, s3 ) ->
                        let
                            ( t, s4 ) =
                                freshTmp s3
                        in
                        ( Il.Tmp t
                        , emit (Bin (Just t) D (rawFltBinOp bin.op) aT bT) s4
                        )
                    )

        Unsafe (RawFltCmp cmp) ->
            -- f64 compare -> 0/1 in an l word temp (the `*d` Cmp family,
            -- extsw-widened like RawCmp).
            rawFltArg cmp.a s
                |> Result.andThen (\( aT, s1 ) -> rawFltArg cmp.b s1 |> Result.map (\( bT, s2 ) -> ( aT, bT, s2 )))
                |> Result.map
                    (\( aT, bT, s3 ) ->
                        let
                            ( t, s4 ) =
                                freshTmp s3

                            ( rT, s5 ) =
                                freshTmp s4
                        in
                        ( Il.Tmp rT
                        , emit (Cmp (Just t) D (rawFltCmpOp cmp.op) aT bT) s5
                            |> emit (Unary (Just rT) L Extsw (Il.Tmp t))
                        )
                    )

        Unsafe (RawIToF v) ->
            -- i64 word -> f64 (asFloat's number arm): sltof.
            rawWordArg v s
                |> Result.map
                    (\( vT, s1 ) ->
                        let
                            ( t, s2 ) =
                                freshTmp s1
                        in
                        ( Il.Tmp t, emit (Unary (Just t) D Sltof vT) s2 )
                    )

        Unsafe (RawLoadFlt v) ->
            -- `fload(v)` — payload word 0 of a float VALUE, read as an f64.
            --
            -- THE VAL ARM reads `slot + 8`, and the old comment here called that
            -- "a safe bit read of ANY Value (no trap on a mistagged arg)".  That
            -- is true only of a 40-byte Value: there `slot + 8` is always a
            -- payload word.  UNDER THE WORD ARM A SLOT IS EIGHT BYTES, so
            -- `slot + 8` is the NEXT FRAME SLOT — the same shape as the two
            -- defects perf word-arm-surface found, and a read of another
            -- binder's value rather than of garbage.
            --
            -- THIS IS THE SITE AREA 5 WAS OWED, and it is why the float port is
            -- not one arm in `lowerLitWord`.  The standing instruction here
            -- ("WHEN AREA 5 LANDS, THIS SITE MUST BE FORKED IN THE SAME UNIT")
            -- is discharged by `wordFloatPayload`: a word-arm float is a code-12
            -- heap block whose body unit 0 is the f64, so the read is untag ->
            -- body unit 0 -> `loadd`, with a LOUD refusal on a word that is not
            -- a heap object.  MEASURED before the fork: `main = 2.0` linked and
            -- ran on the word arm and printed a value read from the neighbouring
            -- slot, rc 0 and no stderr — the silent-wrong class.
            --
            -- EVERY float reader goes through here (`Rt.asF`, `Rt.toI32`,
            -- `Rt.fRender` — hence `Rt.floatText` and the printer — and the
            -- float arms of `Rt.=`/`Rt.<`/`Rt.<=`/`Rt.>`/`Rt.>=`/`Rt.+`/`-`/
            -- `*`/`f/`), which is what makes this the unit's second emitter
            -- change rather than an optional one.
            let
                ( vslot, s1 ) =
                    freshSlot s
            in
            lowerVal v vslot s1
                |> Result.map
                    (\s2 ->
                        if wordArm s2 then
                            wordFloatPayload (Il.Tmp (slotTmp vslot)) s2

                        else
                            let
                                ( aT, s3 ) =
                                    freshTmp s2

                                ( t, s4 ) =
                                    freshTmp s3
                            in
                            ( Il.Tmp t
                            , emit (Bin (Just aT) L Add (Il.Tmp (slotTmp vslot)) (Il.Con 8)) s4
                                |> emit (Load (Just t) D LoadD (Il.Tmp aT))
                            )
                    )

        Unsafe (RawStrByte sb) ->
            -- byte i of a string Value (str.data[i]) as a WORD: the data
            -- pointer is payload word 0 (a full 64-bit pointer — RawPayload),
            -- the read is loadub at ptr + index, widened ZERO (bytes are
            -- 0..255; extuw — char-code's -1 out-of-range answer is built by
            -- the CALLER's bounds test, not by sign bits).
            rawWordArg sb.index s
                |> Result.andThen
                    (\( idxT, s1 ) ->
                        let
                            ( vslot, s2 ) =
                                freshSlot s1
                        in
                        let* s3 = lowerVal sb.str vslot s2 in
                        -- THE DATA POINTER IS A DIFFERENT SHAPE PER
                        -- ARM (VR3b3 FIX, S1).  val: payload word 0
                        -- of a 40-byte record, at slot+8.  word:
                        -- body unit 0 of the heap object the value
                        -- names, through the SAME reader as
                        -- `payload(s, 0)` - the val-arm `slot+8`
                        -- shape read the NEXT SLOT on the word arm,
                        -- where a slot is 8 bytes.
                        if wordArm s3 then
                            let
                                ( aT, s4 ) =
                                    wordPayloadWord PAny (Il.Tmp (slotTmp vslot)) 0 s3
                            in
                            Ok
                                (let
                                    ( bT, s5 ) =
                                        freshTmp s4

                                    ( wT, s6 ) =
                                        freshTmp s5

                                    ( rT, s7 ) =
                                        freshTmp s6
                                 in
                                 ( Il.Tmp rT
                                 , s7
                                    |> emit (Bin (Just bT) L Add aT idxT)
                                    |> emit (Load (Just wT) W LoadUb (Il.Tmp bT))
                                    |> emit (Unary (Just rT) L Extuw (Il.Tmp wT))
                                 )
                                )

                        else
                            Ok
                                (let
                                    ( pT, s4 ) =
                                        freshTmp s3

                                    ( aT, s5 ) =
                                        freshTmp s4

                                    ( bT, s6 ) =
                                        freshTmp s5

                                    ( wT, s7 ) =
                                        freshTmp s6

                                    ( rT, s8 ) =
                                        freshTmp s7
                                 in
                                 ( Il.Tmp rT
                                 , s8
                                    |> emit (Bin (Just pT) L Add (Il.Tmp (slotTmp vslot)) (Il.Con 8))
                                    |> emit (Load (Just aT) L LoadL (Il.Tmp pT))
                                    |> emit (Bin (Just bT) L Add (Il.Tmp aT) idxT)
                                    |> emit (Load (Just wT) W LoadUb (Il.Tmp bT))
                                    |> emit (Unary (Just rT) L Extuw (Il.Tmp wT))
                                 )
                                )
                    )

        Unsafe other ->
            Err ("qbe: raw argument position holds a value-producing raw node (" ++ rawNodeName other ++ ") — only word producers are legal there")

        _ ->
            Err "qbe: raw argument position holds a value expression — only word constants, raw-word binders and word-producing raw nodes are legal"


{-| DPARAM — ONE argument of a WORD-ABI call, in the CALLEE's declared class: a
parameter whose width in the ABI table is 0 is a `d` register, so the argument
crosses as a float word (`rawFltArg`); every other parameter is an `l` word
(`rawWordArg`).  The table is the SAME one the callee's signature is built
from (`paramWidthAt` in both), so the two ends cannot disagree — a `d` argument
passed as `l` would hand the callee a pointer-sized garbage float, silently.
-}
rawAbiArg : String -> Int -> Exp -> S -> Result String ( Il.CallArg, S )
rawAbiArg key i e s =
    if paramWidthAt i (Maybe.withDefault [] (Dict.get key s.c.abi)) == 0 then
        rawFltArg e s
            |> Result.map (\( a, s1 ) -> ( ArgVal (Base D) a, s1 ))

    else
        rawWordArg e s
            |> Result.map (\( a, s1 ) -> ( ArgVal (Base L) a, s1 ))


{-| Evaluate ONE float-word expression (the `d` register class): a
float-producing raw node, nested, a float LITERAL (materialized as a `d` temp
by `rawFloatOf`), or — since DPARAM — a `float` PARAMETER's binder, which IS
its `d` register.  A Value or integer word is a loud register-class error.
-}
rawFltArg : Exp -> S -> Result String ( Il.Arg, S )
rawFltArg exp s =
    case exp of
        -- DPARAM: a `float` PARAMETER is a `d` register, so a `Var` IS a raw
        -- float operand (before this unit no float was nameable, which is why
        -- this arm did not exist).  `rawFloatOf` owns the lookup — its Var arm
        -- returns the binder's register and its miss is the loud "not in
        -- scope" error — so the two classifiers cannot disagree about what a
        -- float word is.
        Var _ ->
            rawFloatOf exp s

        -- THE FLOAT LITERAL, on the RAW `d` class.  The checker types `2.0` as
        -- a float and the lowerer emits `Lit (LFloat 2.0)`; this classifier was
        -- the only thing between that literal and a `d` operand, and it
        -- admitted raw PRODUCERS only, so `x f/ 2.0` refused with the
        -- non-raw wildcard below.  `rawFloatOf` is the whole materialization
        -- (a `d` temp loaded from the shared `flt:` static — the same
        -- `floatData` key the val arm's heap-boxed literal path uses, so a
        -- literal still has exactly ONE data item), and it is what the float
        -- operand positions already call for a computed float; nothing about
        -- the representation is new here, only the ADMISSION of the literal.
        --
        -- A `NoTail` wrapper never reaches this arm: `lowerTailWord` strips it
        -- before dispatching, and the operand sites build bare nodes — but
        -- `rawFloatOf` unwraps it anyway, so a future site that passes one
        -- through still lands on the same temp.
        Lit (LFloat _) ->
            rawFloatOf exp s

        Unsafe node ->
            case node of
                RawFltBin _ ->
                    rawWordArg exp s

                RawFltCmp _ ->
                    rawWordArg exp s

                RawIToF _ ->
                    rawWordArg exp s

                RawLoadFlt _ ->
                    rawWordArg exp s

                -- cffi U2/U3 — THE SIXTH CLASSIFICATION SITE, and the one that
                -- is NOT compiler-forced (this case has a wildcard): a typed C
                -- call in a float-word position is a float producer when the
                -- declaration says its result is `f64` (cffi U3 — the strfromd
                -- result feeding `mkflt`, a float compare or another `d`
                -- argument).  Any other result class is a WORD, which in a
                -- float slot is the same loud class error a word gets.
                RawCallExtern call ->
                    case call.result of
                        FF64 ->
                            rawWordArg exp s

                        _ ->
                            Err
                                ("qbe: float-word position holds a C call '"
                                    ++ call.sym
                                    ++ "' whose declared result is a WORD class — only a declared `f64` (`d`) result is a float word"
                                )

                -- THIS UNIT — THE SEVENTH CLASSIFICATION SITE: a mid-c call in
                -- a FLOAT-WORD position.  Legal exactly when the callee is a
                -- `-> float` defun (`s.floatRet`), which is also the only case
                -- whose emit site annotates the result `d`; anything else is
                -- the loud class error, naming the callee so the reader knows
                -- which declaration to look at.
                RawCall call ->
                    if Set.member call.sym s.c.floatRet then
                        rawWordArg exp s

                    else
                        Err
                            ("qbe: float-word position holds a call to '"
                                ++ call.sym
                                ++ "', whose declared result is not a `float` — only a `-> float` defun or a declared `f64` extern is a float word"
                            )

                _ ->
                    Err ("qbe: float-word position holds a non-float raw node (" ++ rawNodeName node ++ ")")

        _ ->
            Err "qbe: float-word position holds a non-raw expression — only the float-producing raw nodes are legal"


rawCmpOp : RawCmpOp -> CmpOp
rawCmpOp op =
    case op of
        RCeq ->
            Ceq

        RCne ->
            Cne

        RClts ->
            Cslt

        RCles ->
            Csle

        RCgts ->
            Csgt

        RCges ->
            Csge


rawFltBinOp : RawFltBinOp -> BinOp
rawFltBinOp op =
    case op of
        RFAdd ->
            Add

        RFSub ->
            Sub

        RFMul ->
            Mul

        RFDiv ->
            Div


rawFltCmpOp : RawFltCmpOp -> CmpOp
rawFltCmpOp op =
    case op of
        RFLt ->
            Cltd

        RFLe ->
            Cled

        RFGt ->
            Cgtd

        RFGe ->
            Cged

        RFEq ->
            Ceqd

        RFNe ->
            Cned


{-| A RawMkValue word is FLOAT-typed when it is one of the float-producing
nodes — storeValueCell writes those with `stored` (8 bytes at the word
offset), everything else with `storel`.

DPARAM: a `float` PARAMETER's binder is one too (it IS a `d` register), which
is why this reads `S` — a word store of it must be `stored`, and a `storel`
would truncate the value to the wrong class.
-}
isFloatWordExp : S -> Exp -> Bool
isFloatWordExp s exp =
    case exp of
        Var id ->
            Dict.member id s.c.rawFloat

        Unsafe node ->
            case node of
                RawFltBin _ ->
                    True

                RawIToF _ ->
                    True

                RawLoadFlt _ ->
                    True

                -- (cffi U3) a declared `f64` result IS a float word: the call
                -- emits `=d call` and its temp lives in an `xmm` register, so
                -- the mk* / payload-word paths that store float words with
                -- `stored` (8 bytes) must classify it here.
                RawCallExtern call ->
                    case call.result of
                        FF64 ->
                            True

                        _ ->
                            False

                _ ->
                    False

        _ ->
            False


rawNodeName : UnsafeNode -> String
rawNodeName node =
    case node of
        RawCall _ ->
            "rawCall"

        RawTagOf _ ->
            "rawTagOf"

        RawPayload _ ->
            "rawPayload"

        RawMkValue _ ->
            "rawMkValue"

        RawMkNumAssert _ ->
            "rawMkNumAssert"

        RawAllocVector _ ->
            "rawAllocVector"

        RawVecLoad _ ->
            "rawVecLoad"

        RawVecAddr _ ->
            "rawVecAddr"

        RawVecBody _ ->
            "rawVecBody"

        RawVecLen _ ->
            "rawVecLen"

        RawVecStore _ ->
            "rawVecStore"

        RawStrByte _ ->
            "rawStrByte"

        WithRoots _ ->
            "withRoots"

        RawPayload32 _ ->
            "rawPayload32"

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
            "rawAllocRaw"

        RawByteLoad _ ->
            "rawByteLoad"

        RawByteStore _ ->
            "rawByteStore"

        RawWordLoad _ ->
            "rawWordLoad"

        RawWordStore _ ->
            "rawWordStore"

        -- cffi U6 — the width and the sign in the NAME, so an error message
        -- about a misplaced narrow access says which access it was.
        RawMemLoad m ->
            "rawMemLoad " ++ memWidthName m.width ++ (if m.signed then "/signed" else "/unsigned")

        RawMemStore m ->
            "rawMemStore " ++ memWidthName m.width

        RawCallRaw seat ->
            "rawCallRaw " ++ seat.sym

        RawCallExtern seat ->
            "rawCallExtern " ++ seat.sym

        RawCallAgg call ->
            "rawCallAgg " ++ call.shape

        RawDataAddr _ ->
            "rawDataAddr"

        RawCStr _ ->
            "rawCStr"

        RawSym _ ->
            "rawSym"

        RawAllocN _ ->
            "rawAllocN"

        RawTailCall tc ->
            "rawTailCall " ++ tc.shape ++ " -> " ++ tailTargetName tc.target


tailTargetName : TailTarget -> String
tailTargetName target =
    case target of
        TailKey key ->
            key

        TailSym sym ->
            "rawsym(\"" ++ sym ++ "\")"


-- U1/P1: A CONSTANT INDEX FOLDS THE STRIDE MULTIPLY AWAY.  `mul stride, n`
-- with a literal `n` is one instruction of pure emit text on every element
-- access the selfhost makes (13,107 of them, MEASURED); the byte offset is
-- known at lowering time, so the pair collapses into the ONE `add base,
-- stride*n` shape `memAddr` already emits.  A computed index keeps both.
constScaledAddr : Int -> Il.Arg -> Il.Arg -> S -> Maybe ( String, S )
constScaledAddr stride base idxT s =
    case idxT of
        Il.Con n ->
            let
                ( t, s1 ) =
                    freshTmp s
            in
            Just
                ( t
                , emit (Bin (Just t) L Add base (Il.Con (stride * n))) s1
                )

        _ ->
            Nothing


-- &vec[index] — a fresh `l` temp holding vec + vs*index (the index may be a
-- constant or a computed word; either way it enters as an `l` operand).
elemAddr : Il.Arg -> Il.Arg -> S -> ( String, S )
elemAddr vecT idxT s =
    case constScaledAddr s.c.layout.valSizeBytes vecT idxT s of
        Just folded ->
            folded

        Nothing ->
            let
                ( offT, s1 ) =
                    freshTmp s

                ( t, s2 ) =
                    freshTmp s1
            in
            ( t
            , s2
                |> emit (Bin (Just offT) L Mul (Il.Con s.c.layout.valSizeBytes) idxT)
                |> emit (Bin (Just t) L Add vecT (Il.Tmp offT))
            )


-- &ptr[index] at WORD stride — elemAddr one size down, for the raw word
-- buffer (RawWordLoad/RawWordStore): ptr + 8*index, the index a word offset.
--
-- (VAL-REMOVAL V1/U1c-2a) THIS IS THE MACHINE stride, and it stays 8 at both
-- widths: a free-list link, a page descriptor and a libc pointer are host
-- words.  `unitAddr` is the VALUE-unit twin below it.
wordAddr : Il.Arg -> Il.Arg -> S -> ( String, S )
wordAddr ptrT idxT s =
    case constScaledAddr 8 ptrT idxT s of
        Just folded ->
            folded

        Nothing ->
            let
                ( offT, s1 ) =
                    freshTmp s

                ( t, s2 ) =
                    freshTmp s1
            in
            ( t
            , s2
                |> emit (Bin (Just offT) L Mul (Il.Con 8) idxT)
                |> emit (Bin (Just t) L Add ptrT (Il.Tmp offT))
            )


-- &ptr[index] at VALUE-UNIT stride — a value word is `wordBytes` (8 at both
-- 8-byte arms, 4 at QBE_WORDWIDTH=32), so a vload/vstore's index is a UNIT
-- index on every instance.  The VAL arm's `wordBytes` is 8 as well, so a
-- `vload` reaching val-arm TEXT (a shared runtime.mid line) addresses exactly
-- what the `wload` it replaced did — the val arm is untouched by D10.
unitAddr : Il.Arg -> Il.Arg -> S -> ( String, S )
unitAddr ptrT idxT s =
    case constScaledAddr s.c.layout.wordBytes ptrT idxT s of
        Just folded ->
            folded

        Nothing ->
            let
                ( offT, s1 ) =
                    freshTmp s

                ( t, s2 ) =
                    freshTmp s1
            in
            ( t
            , s2
                |> emit (Bin (Just offT) L Mul (Il.Con s.c.layout.wordBytes) idxT)
                |> emit (Bin (Just t) L Add ptrT (Il.Tmp offT))
            )


-- (cffi U6) &ptr[off BYTES] — the width-typed family's address: the offset
-- is a COMPILE-TIME constant, so it is one `add` (and NO `add` at all at
-- offset 0: the base temp IS the address).  Deliberately not `wordAddr` with a
-- divided index — a byte offset is not a word offset, and the whole point of
-- the byte layout table is that a field may sit at byte 4 or 6.
memAddr : Il.Arg -> Int -> S -> ( String, S )
memAddr ptrT off s =
    if off == 0 then
        case ptrT of
            Il.Tmp t ->
                ( t, s )

            _ ->
                let
                    ( t, s1 ) =
                        freshTmp s
                in
                ( t, emit (Bin (Just t) L Add ptrT (Il.Con 0)) s1 )

    else
        let
            ( t, s1 ) =
                freshTmp s
        in
        ( t, emit (Bin (Just t) L Add ptrT (Il.Con off)) s1 )


-- (cffi U6) the load MNEMONIC for a memory width and a sign rule — the table
-- `doc/il.txt:715-745` states and the vendored qbe was MEASURED against.  The
-- sign is an ARGUMENT, not an inference: `loaduw` and `loadw` are one word
-- apart in meaning and identical in register class.
memLoadOp : MemWidth -> Bool -> LoadOp
memLoadOp width signed =
    case ( width, signed ) of
        ( MemB, True ) ->
            LoadSb

        ( MemB, False ) ->
            LoadUb

        ( MemH, True ) ->
            LoadSh

        ( MemH, False ) ->
            LoadUh

        ( MemW, True ) ->
            LoadW

        ( MemW, False ) ->
            LoadUw


-- (cffi U6) the store MNEMONIC for a memory width — `storeb`/`storeh`/`storew`
-- (both signs write the same bytes; only a LOAD's extension is signed).
memStoreTy : MemWidth -> StoreTy
memStoreTy width =
    case width of
        MemB ->
            StoreB

        MemH ->
            StoreH

        MemW ->
            StoreW


-- (cffi U6) a memory width as this module's messages spell it.
memWidthName : MemWidth -> String
memWidthName width =
    case width of
        MemB ->
            "1B"

        MemH ->
            "2B"

        MemW ->
            "4B"


-- ============================ LITERALS ============================
-- Number/boolean/symbol materialize as INLINE stores (immediates; a symbol's
-- name pointer is the static data symbol — stable forever, the VM's own
-- "literal, never GC-allocated" contract).  Floats load from static data.
-- Strings need a GC copy (rt_string) because string bytes live in the heap.
-- Non-ASCII string/symbol literals are rejected loudly (Elm 0.19 has no byte
-- API, so a byte length cannot be computed honestly).


lowerLit : Lit -> Int -> S -> Result String S
lowerLit lit dest s =
    if wordArm s then
        lowerLitWord lit dest s

    else
        lowerLitVal lit dest s


{-| perf VR3b2, AREA 2 — THE IMMEDIATE TAG WRITES under the word arm.

A word-arm literal is a TAGGED IMMEDIATE, not a tag word plus payload words: a
fixnum is `n * 8` (tag `...000`, exact for every `n` in i61), `true`/`false` are
the `...011`/`...100` immediates.  A literal that is NOT an immediate — a float
cell, a symbol, a string — is a HEAP object and stays LOUD (areas 3/5).  A fixnum
outside i61 is not an immediate either, and since AREA 4 it is BOXED rather than
refused — but `LNumber` cannot reach that boundary at all (see the arm below), and
`LNumberBig`, the arm that can, boxes it there.
-}
lowerLitWord : Lit -> Int -> S -> Result String S
lowerLitWord lit dest s =
    case lit of
        LNumber n ->
            -- AREA 4 REVIEW FIX (perf word-arm-area4): `Il.Con (n * 8)` is safe
            -- only while the product is a number EVERY host's printer spells
            -- exactly, and the node host's `String.fromInt` prints the SHORTEST
            -- decimal that round-trips as a double — which stops being the exact
            -- integer once the product needs 17 digits.  MEASURED end to end
            -- before this gate: `main = 2251799813685269` (2^51 + 21, a legal
            -- `SmallInteger` literal) emitted `storel 18014398509482150` where
            -- the exact product is ...152, and the binary DIED at its first
            -- payload read; the val arm printed it exactly.
            --
            -- `LNumber` is bounded by the parser's `SmallInteger` at 2^53, and
            -- `String.fromInt` is exact for every |n| <= 2^53 on BOTH hosts (the
            -- selfhost's `fromInt` is `Rt.numText`, word-exact), so the limb
            -- rebuild below is exact over the whole domain.  The gate is 2^50:
            -- `n * 8` then stays AT OR UNDER 2^53 (at the gate's own boundary,
            -- n = 2^50, the product IS 2^53 — which is inside the exact zone;
            -- "under" was the wrong word, and `storeWordCell`'s parallel
            -- comment says "at or below"), the zone every host prints exactly.
            if n <= 1125899906842624 && n >= -1125899906842624 then
                Ok (emitValueStore (Il.Con (n * 8)) (Il.Tmp (slotTmp dest)) s)

            else if n <= 9007199254740992 && n >= -9007199254740992 then
                -- INSIDE i61 (so still an UNBOXED fixnum — the value semantics
                -- do not move) but past the printer's exact range: rebuild the
                -- i64 from limbs and SHIFT AT RUNTIME, the shape storeWordCell's
                -- inside-i61 else-arm already uses.
                let
                    ( v, s1 ) =
                        emitExactWord n s

                    ( sh, s2 ) =
                        freshTmp s1
                in
                Ok (emitValueBin sh Shl v (Il.Con s1.c.layout.tagBits) s2
                        |> (\st -> storeWordWord (Il.Tmp sh) dest st)
                   )

            else
                -- ABOVE 2^53, which the PARSER cannot produce: `SmallInteger` is
                -- bounded there and a bigger literal arrives as `LNumberBig`
                -- DIGITS.  So this is a probe or a compiler bug — and it must be
                -- LOUD, because the limb bridge above is `String.fromInt`, which
                -- is itself lossy above 2^53 on this host: routing this case
                -- through it would emit a different number wearing the right
                -- spelling, which is the defect this arm was fixed for.
                Err
                    ("the literal "
                        ++ String.fromInt n
                        ++ " is a raw `LNumber` above the parser's SmallInteger bound (2^53), where no host's `String.fromInt` is guaranteed to spell the exact integer — a real literal that big reaches the emitter as `LNumberBig` DIGITS, never as a host number, so this is a compiler bug or a probe. Refusing rather than emitting a rounded constant."
                    )

        LNumberBig digits ->
            -- AREA 4 (perf word-arm-area4): A BIG LITERAL IS NOW EXACT ON BOTH
            -- SIDES OF THE i61 BOUNDARY.  The range decision is made on the
            -- DIGITS — never on a host number, which is the VR3b2 trap this
            -- removes — and the value is then built from base-2^26 limbs, so a
            -- literal like 2^60-1 keeps every digit.  Inside i61 it is shifted
            -- up into the tag bits like any other fixnum; outside it is BOXED.
            --
            -- `bigmul` (2^60-1) and `above53` (2^53+1) are the inside rows;
            -- `maxi64`, `hexmax`, `mini64` are the boxed ones.  MEASURED
            -- fail-before: this arm was an EMIT refusal, so the whole `intbig`
            -- module refused to build on the word arm.
            case IntegerLiteral.limbsOf digits of
                Nothing ->
                    Err
                        ("LNumberBig \""
                            ++ digits
                            ++ "\" is not a decimal digit string — the parser validates before this form exists, so this is a compiler bug"
                        )

                Just limbs ->
                    let
                        ( t1, s1 ) =
                            freshTmp s

                        ( t2, s2 ) =
                            freshTmp s1

                        ( t3, s3 ) =
                            freshTmp s2

                        ( t4, s4 ) =
                            freshTmp s3

                        ( t5, s5 ) =
                            freshTmp s4

                        s6 =
                            s5
                                |> emit (Bin (Just t1) L Mul (Il.Con limbs.l1) (Il.Con 67108864))
                                |> emit (Bin (Just t2) L Add (Il.Tmp t1) (Il.Con limbs.l0))
                                |> emit (Bin (Just t3) L Mul (Il.Con limbs.l2) (Il.Con 4503599627370496))
                                |> emit (Bin (Just t4) L Add (Il.Tmp t3) (Il.Tmp t2))

                        s7 =
                            if limbs.negative then
                                emit (Bin (Just t5) L Sub (Il.Con 0) (Il.Tmp t4)) s6

                            else
                                s6

                        value =
                            if limbs.negative then
                                Il.Tmp t5

                            else
                                Il.Tmp t4
                    in
                    if RtLayout.bigLiteralFitsFixnum digits then
                        let
                            ( sh, s8 ) =
                                freshTmp s7
                        in
                        Ok (emitValueBin sh Shl value (Il.Con s7.c.layout.tagBits) s8
                                |> (\st -> storeWordWord (Il.Tmp sh) dest st)
                           )

                    else
                        Ok (boxWordInt "biglit" value dest s7)

        LBoolean b ->
            Ok (emitValueStore (Il.Con (if b then s.c.layout.tagTrue else s.c.layout.tagFalse)) (Il.Tmp (slotTmp dest)) s)

        LFloat f ->
            -- AREA 5, THE HEAP-BOXED FLOAT LITERAL (perf word-arm-floats).  The
            -- val arm's two steps with the CELL WRITER swapped: the double is
            -- loaded from the shared `flt:` static data item (the same
            -- `floatData` key `rawFloatOf` resolves to, so a literal has ONE
            -- data item), then handed to `storeWordFloatCell`, which allocates
            -- the code-12 block through `Rt.allocFloat`, stores the f64 at body
            -- unit 0 and tags the body.
            --
            -- THE ALLOCATION IS VISIBLE TO THE FRAME DECISION, and that is the
            -- difference from the val arm rather than a detail: this emits a
            -- real `q_Rt_x2eallocFloat` call, `Rt.allocFloat` is in
            -- `runtime.allocating`, so a surface defun whose only heap object
            -- is a float literal is ROOTED here and frame-free on the val arm.
            -- The double itself is an `l`/`d` temp across that call, never a
            -- `:val`, so there is no rooting question at this site.
            let
                ( fname, s1 ) =
                    floatData f s

                ( x, s2 ) =
                    freshTmp s1
            in
            let* s3 = Ok (emit (Load (Just x) D LoadD (Il.Sym fname)) s2) in
            storeWordFloatCell [ Il.Tmp x ] dest s3

        LSymbol str ->
            -- A word-arm SYMBOL is a HEAP BLOCK (perf word-arm-records R1): code
            -- 2 (the constructor, so `tagis(v, 2)` answers) with ONE raw body
            -- word, the name pointer — the shape `Rt.intern` already builds,
            -- which `storeWordSymbolCell` states and justifies.  The bytes stay
            -- the static `sym:` data symbol (shared with RawCStr/RawDataAddr),
            -- so there is no copy and no cross-heap edge.
            --
            -- The one place a word-arm SYMBOL VALUE is materialised from
            -- nothing: the record family's names array holds raw name POINTERS
            -- (see `RawDataAddr`), and `recToChain` materialises cells like this
            -- one for the chain route's cars.
            let
                ( symname, s1 ) =
                    freshData ("sym:" ++ str)
                        (\n -> { name = n, align = Just 8, items = [ DStr str, DByte 0 ], export_ = False })
                        s
            in
            storeWordSymbolLiteral (Il.Sym symname) dest s1

        LString str ->
            -- A word-arm string is a HEAP BLOCK (perf VR3b3 area A): code 1 (a
            -- RAW body), body unit 0 = the byte pointer, body unit
            -- `lenFieldWord` = the length (area D's placement).  The bytes stay
            -- the static data symbol — immutable, NUL-terminated, no copy — so
            -- there is no cross-heap edge and nothing to scavenge, exactly as on
            -- the val arm; the cell owns no inline bytes (perf word-arm-rawroot
            -- item 1), which is what `storeWordStringLiteral` states.
            let
                ( strname, s1 ) =
                    freshData ("str:" ++ str)
                        (\n -> { name = n, align = Just 8, items = [ DStr str, DByte 0 ], export_ = False })
                        s
            in
            storeWordStringLiteral (Il.Sym strname) (utf8ByteLength str) dest s1


lowerLitVal : Lit -> Int -> S -> Result String S
lowerLitVal lit dest s =
    let
        d =
            slotTmp dest

        storeTag t =
            emit (Store StoreW (Il.Con t) (Il.Tmp d)) s

        afterTag s1 =
            let
                ( d8, s2 ) =
                    freshTmp s1
            in
            ( d8, emit (Bin (Just d8) L Add (Il.Tmp d) (Il.Con 8)) s2 )
    in
    case lit of
        LNumber n ->
            let
                ( d8, s1 ) =
                    afterTag (storeTag s.c.layout.tagNumber)
            in
            Ok (emitValueStore (Il.Con n) (Il.Tmp d8) s1)

        LNumberBig digits ->
            -- THE EXACT EMISSION (L3-U1).  The digits are the value; they reach
            -- the payload as three base-2^26 limbs (`IntegerLiteral.limbsOf`),
            -- because each limb is host-exact and the sum is the i64 the
            -- literal denotes (two's-complement wrap does the rest).
            --
            -- WHY NOT `Il.Con <digits>`: `Il.Con` carries a host `Int`, and
            -- that is exactly the number this arm exists because we do not
            -- have.  Emitting `storel <digits>` verbatim is the design's
            -- stated shape (§3.4); it needs a new `Arg` constructor read by all
            -- 85 `Con` sites, and this limb form is the same exactness with no
            -- new `Arg` arm — the emitted .ssa says two `mul`s and two `add`s
            -- where the design's sketch says one `storel`.
            case IntegerLiteral.limbsOf digits of
                Nothing ->
                    Err
                        ("LNumberBig \""
                            ++ digits
                            ++ "\" is not a decimal digit string — the parser validates before this form exists, so this is a compiler bug"
                        )

                Just limbs ->
                    let
                        ( d8, s1 ) =
                            afterTag (storeTag s.c.layout.tagNumber)

                        ( t1, s2 ) =
                            freshTmp s1

                        ( t2, s3 ) =
                            freshTmp s2

                        ( t3, s4 ) =
                            freshTmp s3

                        ( t4, s5 ) =
                            freshTmp s4

                        ( t5, s6 ) =
                            freshTmp s5

                        -- `l0 + l1 * 2^26 + l2 * 2^52`, then `0 - v` for a
                        -- negative literal.  2^26 and 2^52 are powers of two,
                        -- so both constants are exact on every host, and the
                        -- intermediate products WRAP in two's complement —
                        -- which is exactly the i64 bit pattern wanted (a
                        -- 2^63 magnitude lands on INT64_MIN).
                        s7 =
                            emit (Bin (Just t1) L Mul (Il.Con limbs.l1) (Il.Con 67108864)) s6

                        s8 =
                            emit (Bin (Just t2) L Add (Il.Tmp t1) (Il.Con limbs.l0)) s7

                        s9 =
                            emit (Bin (Just t3) L Mul (Il.Con limbs.l2) (Il.Con 4503599627370496)) s8

                        s10 =
                            emit (Bin (Just t4) L Add (Il.Tmp t3) (Il.Tmp t2)) s9

                        s11 =
                            if limbs.negative then
                                emit (Bin (Just t5) L Sub (Il.Con 0) (Il.Tmp t4)) s10

                            else
                                s10

                        stored =
                            if limbs.negative then
                                Il.Tmp t5

                            else
                                Il.Tmp t4
                    in
                    Ok (emitValueStore stored (Il.Tmp d8) s11)

        LBoolean b ->
            let
                ( d8, s1 ) =
                    afterTag (storeTag s.c.layout.tagBoolean)
            in
            Ok (emit (Store StoreW (Il.Con (if b then 1 else 0)) (Il.Tmp d8)) s1)

        LFloat f ->
            let
                ( fname, s1 ) =
                    floatData f s

                ( x, s2 ) =
                    freshTmp s1
            in
            Ok
                -- Load the double into a FRESH temp and let `reboxFloat` write
                -- the tagged cell — the same shape as LNumber above, and the
                -- only float-store path in the backend.  Targeting the payload
                -- address with the load itself (the old shape) clobbered that
                -- address with the loaded double and never wrote the payload at
                -- all, leaving a tag-only cell that printed as 0.0.
                (emit (Load (Just x) D LoadD (Il.Sym fname)) s2
                    |> (\s3 -> reboxFloat dest (Il.Tmp x) s3)
                )

        LSymbol name ->
            let
                ( d8, s1 ) =
                    afterTag (storeTag s.c.layout.tagSymbol)

                ( sname, s2 ) =
                    freshData ("sym:" ++ name)
                        (\n -> { name = n, align = Just 8, items = [ DStr name, DByte 0 ], export_ = False })
                        s1
            in
            Ok (emitValueStore (Il.Sym sname) (Il.Tmp d8) s2)

        LString str ->
            let
                ( strname, s1 ) =
                    freshData ("str:" ++ str)
                        (\n -> { name = n, align = Just 8, items = [ DStr str, DByte 0 ], export_ = False })
                        s
            in
            -- The string data IS the static data symbol (immutable,
            -- null-terminated, the `str:` freshData key) — no Zig-nursery
            -- copy, so no cross-heap edge and nothing a Zig scavenge can
            -- reclaim.  rt_string is not called at all (its Zig-nursery
            -- allocation was the corrected-criterion hole), so both the
            -- QBE_NOSTRINGINTERN flag AND the intern_live >= 2048 runtime
            -- fallback are unreachable.
            Ok (storeValueCell s.c.layout.tagString [ Il.Sym strname, Il.Con (utf8ByteLength str) ] dest s1)


-- ==================== S4: UNBOXED Int LOCALS (representation v1) ====================
--
-- WHAT THIS IS: monomorphisation step S4/M1 — the representation half, at a
-- scope that needs NO ABI change.  Inside a defun the CHECKER typed as a
-- CLOSED MONOTYPE, an Int local is held in a RAW QBE `l` operand instead of a
-- 40-byte frame slot, and `+ - *` / `< <= > >=` / `=` on operands already
-- KNOWN to be Ints emit the native i64 op with NO tag test and NO `rt_prim`
-- fallback.
--
-- WHERE THE TYPE COMES FROM — and the gap this step had to work around.
-- The plan's seat is `Dict binderId monotype`, the per-binder half of the S1
-- table.  THAT HALF DOES NOT EXIST and cannot exist at S1: `Type.Infer`
-- exposes only `inferUnit`/`CheckedUnit` (Type/Infer.elm:1) and
-- `CheckedUnit.file` is the UNTYPED elm-syntax `File.File` (Infer.elm:61-67),
-- so per-binder types live only in an `InferState` nothing exposes —
-- producing them is the plan's S2 accumulator plus the S3 seed re-freeze,
-- neither of which has landed.  So this step reads the half the table DOES
-- have (the defun's closed monotype, `QbeTypes.Monotype`) and derives binder
-- types from the Mid tree itself:
--
--   * PARAMETERS, from the checker: the monotype is peeled in parameter order
--     (`Rep.TFun arg res`; Mid's `Lambda.params` is in the callee's order,
--     param 1 outermost), so `Map : (a -> b) -> List a -> List b` yields
--     nothing while `Fib.fib : Int -> Int` yields exactly param 0.  This is
--     the brief's gate: a POLYMORPHIC defun (or one with no scheme) gets
--     NOTHING, which is why the reach is the ~30% of tabled defuns S1
--     measured as monotypes.
--   * LET binders, from the IR: deny-by-default, see `isIntKnown`.
--
-- WHY THE LOCAL HALF IS SOUND AND NOT A CHEAPER ANALOGUE: it is not a guess
-- about the checker's answer, it is a fact about the VM's values.  `LNumber n`
-- lowers to `tagNumber` + an i64 payload (lowerLit), the VM has ONE integer
-- tag and a separate float tag (gc/types.zig), and primAdd/Sub/Mul promote
-- only when a FLOAT is present.  So "this operand is an Int" is decidable from
-- the IR alone, and stays true regardless of what the surrounding scheme says
-- — a `let x = i + 1` inside a POLYMORPHIC `fold` is an Int too.  The two
-- halves are complementary: the checker half covers binders whose type comes
-- from a signature, the IR half covers binders whose defining expression is in
-- view.
--
-- WHAT IS DELIBERATELY NOT DONE (deny by default — the failure mode here is
-- WRONG BYTES, not a crash):
--   * FLOAT. `LFloat` locals are NOT unboxed: every float arithmetic route
--     goes through `rt_prim` (Mid/Qbe/Il.elm has NO `addd`/`subd`/`muld` and
--     no float compare), so a raw `d` temp would be reboxed into a staging
--     slot at every single use — churn, no win.  The Float half of this
--     step's brief needs IL ops in `Mid/Qbe/Il.elm` + `Mid/Qbe/Print.elm`,
--     which are OUTSIDE this step's write scope.  Reported as a gap, not
--     silently skipped.
--   * PARAMETERS as raw temps (no ABI change is the whole point of v1).
--   * CASE/destructuring-scrutinee binders and CASE alt binds: both are read
--     back through `slotTmp` by the path machinery (VPath/VField), i.e. as
--     40-byte Values; unboxing them would need every path step taught the
--     representation.  Denied.
--   * INNER LAMBDA parameters: no scheme of their own, so no source.  Denied.
--   * Anything whose Int-ness is not PROVEN by `isIntKnown`.  A binder that
--     escapes into a closure IS reboxed — `captureBlits` handles the raw case
--     explicitly — so escapes are covered, not denied.
--
-- GC SAFETY IS STRUCTURAL: a raw `l` operand is not a pointer and is never
-- placed in a `ROOT_VALUE_ARRAY` (it does not live in a frame slot at all);
-- the collector's `scanValue` is tag-directed with a total `else => {}` arm,
-- so nothing new gets scanned.  No new rooting protocol is added, deliberately.
--
-- REBOXING IS THE BOUNDARY RULE, and it is applied at ONE place: every use of
-- a binder as a VALUE goes through `lowerVal`, whose `Var` arm reboxes.  Call
-- arguments (`stageArgs`), aggregate stores, `:val` returns, tail-call
-- argument moves, case scrutinees and closure captures all route through
-- `lowerVal` or through the explicit rebox in `captureBlits`, so an escaping
-- value is reconstructed as a tagged `Value` exactly as before.


{-| The binder ids of `params` the checker says are `Int`, given the defun's
type.  `Nothing` (no scheme), `Polymorphic` (open — the plan's "wait for the
specialiser" case), a non-arrow type, and any parameter whose domain is not
literally `Int []` all yield NOTHING for that position: the peel STOPS rather
than guessing, so a partially-typed defun contributes only its leading Ints.
-}
intParamsOf : Maybe QbeTypes.Entry -> List Binder -> Set Int
intParamsOf maybeEntry params =
    case Maybe.map .defunType maybeEntry of
        Just (QbeTypes.Monotype t) ->
            peelIntParams t params

        _ ->
            Set.empty


peelIntParams : Rep.Type -> List Binder -> Set Int
peelIntParams t params =
    case params of
        [] ->
            Set.empty

        p :: rest ->
            case t of
                Rep.TFun arg res ->
                    Set.union
                        (if isIntType arg then
                            Set.singleton p.id

                         else
                            Set.empty
                        )
                        (peelIntParams res rest)

                _ ->
                    Set.empty


isIntType : Rep.Type -> Bool
isIntType t =
    case t of
        Rep.TCon "Int" [] ->
            True

        _ ->
            False


{-| UNIT B: the checker's zonked type for a binder id, read ONLY through the
per-defun binder map (`table[binderKey].binders`) — the same seat
`closedRecordNames` reads, but keyed by `binderKey` (the enclosing defun's key
for a closure, whose params' types live in ITS map).  `Nothing` is the
deny-by-default answer: a synthetic binder, a conflicted range, or a unit whose
inference never ran.  NEVER a guessed type.
-}
typeOfBinder : S -> Int -> Maybe Rep.Type
typeOfBinder s id =
    Dict.get s.c.binderKey s.c.table
        |> Maybe.andThen
            (\entry ->
                case entry.binders of
                    QbeTypes.Binders binderMap ->
                        Dict.get id binderMap

                    QbeTypes.BindersAbsent ->
                        Nothing
            )


{-| The MTagEq-inline license: a type whose VALUES are compiler-emitted `Con`
vectors (element 0 a content-keyed `sym:` pointer), so payload-pointer equality
== name equality.  Builtin value types (`Int`/`Float`/`Bool`/`Char`/`String`/
`List`/`Never`/`()`) are NOT `Con` vectors; user ADTs (and Prelude's
`Maybe`/`Result`/`Order`, qualified `"Mod.Name"`) are.  Anything else (TVar,
tuple, record, function) denies.
-}
isUserAdt : Rep.Type -> Bool
isUserAdt t =
    case t of
        Rep.TCon name _ ->
            not (List.member name [ "Int", "Float", "Bool", "Char", "String", "List", "Never", "()" ])

        _ ->
            False


{-| THE PREDICATE, with the pass switch folded in so every consumer reads
exactly one decision: an expression is Int-known iff the pass is ON and
`isIntKnown` proves it.  There is no second place to forget `s.c.rep`.

VAL ARM ONLY, and the reason it is `not (wordArm s)` is measured (perf
word-arm-surface): S4's val-arm premise is that a raw `l` operand holds the
number, and every reader and writer of that premise is 40-byte-shaped —
`rawIntOf`'s boxed `Var` reads the payload at `slot + 8`, and `reboxArg` writes
`tagNumber` at the slot and the payload at `slot + 8`, i.e. SIXTEEN bytes into
an EIGHT-byte slot, clobbering the next one.  A program with no arithmetic at
all reached it: `let ( a, b ) = ( 1, "hi" )` proved `a` an Int from its literal,
held it raw, reboxed it at the boundary, and the word arm printed `0` for `1`.

THE WORD ARM HAS ITS OWN FORK — `isIntWExp`, `rawIntOfW` and `rawCmpW` below
(perf S4-w U1) — because the REPRESENTATION differs, not the type fact: on that
arm an Int Value is ONE tagged word (a fixnum, `payload = sar w 3`, or a code-13
heap cell, `payload = body word 0`), so the untag is a two-arm read and the
Boolean it produces is one immediate (`storeWordCell tagBoolean`), never the
12-byte `reboxBoolean` shape.  This predicate stays val-arm-only so the val
arm's emit cannot move; a reader that wants "an Int the WORD arm can go raw on"
asks `isIntWExp`, and there is exactly one such reader per operator.

THE GC RULE THE WORD-ARM FORK SATISFIES: a raw operand is an INTEGER (an
untagged i61 payload, a code-13 cell's i64, or an i64 op result).  It lives ONLY
in QBE temps — registers, or QBE's own spill area, which the collector never
scans.  It is never written into an Osier frame slot, never entered in
`binderSlots`, never in the root chain, never a root, and nothing the collector
moves can change it.  A TAGGED word lives only where it lives today: a frame
slot, under the existing `PFrame`/`PLeaf` classes.
-}
isIntExp : S -> Exp -> Bool
isIntExp s exp =
    s.c.rep && not (wordArm s) && isIntKnown s exp


{-| THE WORD ARM'S ONE DECISION POINT for "this operand's Int value can be
taken raw".  `isIntKnown` is the type fact (arm-agnostic, unchanged); this adds
the pass switch, the arm, and the SHAPES the word-arm reader implements —
exactly `rawIntOfW`'s domain, so the branch in `lowerCompare`/`lowerNumEq`
cannot admit an operand whose reader would have to refuse (a `RecordGet`'s
positional read is 40-byte-shaped, `LNumberBig` has no exact `Il.Con`).
Everything excluded here routes to `Rt.<`/`Rt.=`/`Rt.+` exactly as it does
today.

E3b IS THE SECOND DISJUNCT, and it is the only shape whose Int-ness is not
`isIntKnown`'s: a saturated direct call the TABLE types as returning `Int`
(`isIntAppW`).  It lives HERE and not in `isIntKnown` so the val arm's emit
cannot move — the val arm's App fact is a separate, already-named unit.
-}
isIntWExp : S -> Exp -> Bool
isIntWExp s exp =
    s.c.rep
        && wordArm s
        && ((isIntKnown s exp && hasRawIntWordForm exp) || isIntAppW s exp)


{-| E3b: the SHAPE whose VALUE is an `Int` because the checker's table says the
CALL returns one — a saturated direct application of a closed monotype whose
peeled result at the call's arity is `Int`.  The reading is `Monomorphise`'s
`appResultType`/`groundResult` (Monomorphise.elm:1065/1104) without its `Pass`:

  * an unforced, non-`Rt` `GRef` head — the runtime is hand-built Mid, absent
    from the table, so it has no scheme;
  * `spine`-saturated at the recorded arity (an under-/over-application has no
    entry type to peel);
  * the entry's unit was CHECKED (`Binders`, not `BindersAbsent` — a trusted
    body's return type is outside the checker's argument);
  * the defun's type is `Monotype` — closed, so its peeled result is GROUND by
    construction and carries no var id from another unit's namespace.  A
    polymorphic entry is DENIED even when its body peels to `Int`: that is the
    `g : a -> a` control, and widening it is not this unit.

The CALLEE boxes at its own boundary, so what the call leaves in its slot is a
TAGGED word; `rawIntOfW`'s `App` arm untags it once.
-}
isIntAppW : S -> Exp -> Bool
isIntAppW s exp =
    case exp of
        NoTail inner ->
            isIntAppW s inner

        App _ ->
            let
                ( head, args ) =
                    spine exp
            in
            case head of
                GRef ref ->
                    if ref.force || isRtKey ref.key then
                        False

                    else
                        case ( Dict.get ref.key s.c.arities, Dict.get ref.key s.c.table ) of
                            ( Just n, Just entry ) ->
                                List.length args == n && entryResultIsInt entry n

                            _ ->
                                False

                _ ->
                    False

        _ ->
            False


{-| The table half of `isIntAppW`: peel `n` `TFun` domains off the entry's
recorded type and ask whether what is left is `Int`.
-}
entryResultIsInt : QbeTypes.Entry -> Int -> Bool
entryResultIsInt entry n =
    case ( entry.binders, entry.defunType ) of
        ( QbeTypes.Binders _, QbeTypes.Monotype t ) ->
            Maybe.withDefault False (Maybe.map isIntType (peelFun t n))

        _ ->
            False


peelFun : Rep.Type -> Int -> Maybe Rep.Type
peelFun t n =
    if n <= 0 then
        Just t

    else
        case t of
            Rep.TFun _ res ->
                peelFun res (n - 1)

            _ ->
                Nothing


{-| The SHAPE half of `isIntWExp`'s `isIntKnown` disjunct, kept beside
`isIntKnown` so a shape added to one and not the other is visible in one
screen.  `rawIntOfW`'s final arms are the loud backstop: this predicate decides
the ROUTE, that reader decides the BYTES.
-}
hasRawIntWordForm : Exp -> Bool
hasRawIntWordForm exp =
    case exp of
        Lit (LNumber _) ->
            True

        Var _ ->
            True

        NoTail inner ->
            hasRawIntWordForm inner

        PrimApp app ->
            List.member app.prim [ "+", "-", "*" ]
                && List.length app.args == 2
                && List.all hasRawIntWordForm app.args

        _ ->
            False


{-| Deny-by-default proof that `exp`'s VALUE is an Int.  Deliberately small:
each admitted shape is one whose Int-ness is a fact about the VM's values (see
the section header).  `App`, `GRef`, `Con`, `If`, `Let`, `Case`, record/list
operations and every prim outside `+ - *` return False, so all of them keep
their frame slots and their `rt_prim` routes.
-}
isIntKnown : S -> Exp -> Bool
isIntKnown s exp =
    case exp of
        Lit (LNumber _) ->
            True

        Lit (LNumberBig _) ->
            -- NOT admitted, deliberately: every caller of `isIntKnown` feeds
            -- `rawInt2`, whose operand form is `Il.Con Int` — a HOST number,
            -- i.e. exactly what a big literal is not. Denying it here routes
            -- the expression to the general path, which materializes the
            -- literal exactly (`lowerLitVal`'s limb arm) and then computes.
            -- Slower for that one expression, exact; admitting it would mean a
            -- rounded operand in the fast path.
            False

        Var id ->
            Set.member id s.c.intBinders
                || (s.c.typeSpec && typeOfBinder s id == Just (Rep.TCon "Int" []))

        RecordGet rec field ->
            -- UNIT B item 3: a closed-tail record Var whose FIELD is Int —
            -- the checker's type, not the field value's spelling.  `s.rec`
            -- because the raw positional read only exists under E's layout.
            s.c.rec && s.c.typeSpec && closedRecordFieldType s rec field == Just (Rep.TCon "Int" [])

        NoTail inner ->
            isIntKnown s inner

        PrimApp app ->
            List.member app.prim [ "+", "-", "*" ]
                && List.length app.args == 2
                && List.all (isIntKnown s) app.args

        _ ->
            False


{-| THE PREDICATE for the Char/String-ordering branch of `lowerCompare`: an
expression is PROVEN a string Value (a Char is a 1-byte String — see the
branch's doc) iff it is a string literal, or a binder whose checker type is
`Char`/`String` (read through the SAME per-defun binder map `isIntKnown` reads,
gated on `s.c.typeSpec` so the QBE_NOTYPESPEC=1 hatch reproduces the pre-change
emission).  Deny-by-default, exactly like `isIntKnown`.
-}
isStrExp : S -> Exp -> Bool
isStrExp s exp =
    isStrKnown s exp


isStrKnown : S -> Exp -> Bool
isStrKnown s exp =
    case exp of
        Lit (LString _) ->
            True

        Var id ->
            s.c.typeSpec && isStrType (typeOfBinder s id)

        RecordGet rec field ->
            -- a Char/String FIELD compared by ordering (the record-read result
            -- is a boxed string Value, so no `s.rec` positional gate — only the
            -- checker's field TYPE is needed, read like isIntKnown's arm).
            s.c.typeSpec && isStrType (closedRecordFieldType s rec field)

        NoTail inner ->
            isStrKnown s inner

        _ ->
            False


isStrType : Maybe Rep.Type -> Bool
isStrType t =
    case t of
        Just (Rep.TCon name []) ->
            name == "Char" || name == "String"

        _ ->
            False


{-| The RAW `l`-typed operand holding `exp`'s Int value.  DOMAIN: exactly
`isIntKnown`'s — every admitted shape here is an admitted shape there, and the
final arms are loud errors rather than a fallback, so a future shape added to
one and not the other cannot silently pick up a wrong representation.

`Var` covers both halves of the binder world: a raw binder contributes its own
operand with no instruction at all, and a BOXED Int binder (a parameter of a
monotype defun, which v1 does not unbox) contributes `loadl (slot + 8)` — the
tag is provably `tagNumber`, so its payload word IS the Int.
-}
rawIntOf : Exp -> S -> Result String ( Il.Arg, S )
rawIntOf exp s =
    case exp of
        Lit (LNumber n) ->
            Ok ( Il.Con n, s )

        Lit (LNumberBig digits) ->
            Err
                ("an i64 literal above 2^53 (`"
                    ++ digits
                    ++ "`) has no exact `Il.Con` operand — the raw Int fast path cannot carry it"
                )

        NoTail inner ->
            rawIntOf inner s

        Var id ->
            case Dict.get id s.c.rawInt of
                Just raw ->
                    Ok ( raw, s )

                Nothing ->
                    case valueBaseOf id s of
                        Just base ->
                            let
                                ( p, s1 ) =
                                    freshTmp s

                                ( t, s2 ) =
                                    freshTmp s1
                            in
                            Ok
                                ( Il.Tmp t
                                , emit (Bin (Just p) L Add base (Il.Con 8)) s2
                                    |> emit (Load (Just t) L LoadL (Il.Tmp p))
                                )

                        Nothing ->
                            Err ("qbe: raw Int operand not in scope: binder " ++ String.fromInt id ++ " (corrupt Mid tree)")

        RecordGet rec field ->
            case closedRecordField s rec field of
                Just ( rank, Rep.TCon "Int" [] ) ->
                    -- UNIT B item 3: the field is Int by the checker's type, so
                    -- its boxed payload IS the i64 — but ONLY for a positional
                    -- tag-14 vector.  A closed-TRecord binder is NOT always a
                    -- vector (blocker-1): host-built records (Io.stat/TaskStat)
                    -- are assoc CHAINS (tag 4), and Record.remove returns a chain
                    -- through the trusted-lie scheme.  So tag-test the base slot:
                    -- tag 14 -> the raw data[rank]+8 read; anything else -> the
                    -- existing boxed route (assoc+snd / recGet walk), whose
                    -- tagNumber payload is the Int.  One predicted branch; the
                    -- compiler-built case stays on the raw arm.
                    case rec of
                        Var id ->
                            case valueBaseOf id s of
                                Just rbase ->
                                    let
                                        ( jt, s0 ) =
                                            freshTmp s

                                        ( tagT, s1 ) =
                                            freshTmp s0

                                        ( is14T, s2 ) =
                                            freshTmp s1

                                        ( rawLbl, s3 ) =
                                            freshLbl "rfieldraw" s2

                                        ( fallLbl, s4 ) =
                                            freshLbl "rfieldwalk" s3

                                        ( joinLbl, s5 ) =
                                            freshLbl "rfieldjoin" s4

                                        sTest =
                                            emit (Load (Just tagT) W LoadW rbase) s5
                                                |> emit (Cmp (Just is14T) W Ceq (Il.Tmp tagT) (Il.Con s.c.layout.tagRecord))
                                                |> closeBlock (Jnz (Il.Tmp is14T) rawLbl fallLbl)

                                        ( d8, s6 ) =
                                            freshTmp sTest

                                        ( d, s7 ) =
                                            freshTmp s6

                                        ( p, s8 ) =
                                            freshTmp s7

                                        sRaw =
                                            emit (Bin (Just d8) L Add rbase (Il.Con 8)) (startBlock rawLbl s8)
                                                |> emit (Load (Just d) L LoadL (Il.Tmp d8))
                                                |> emit (Bin (Just p) L Add (Il.Tmp d) (Il.Con (s.c.layout.valSizeBytes * rank + 8)))
                                                |> emit (Load (Just jt) L LoadL (Il.Tmp p))
                                                |> jumpTo joinLbl

                                        ( fbSlot, s9 ) =
                                            freshSlot sRaw

                                        ( fp, s9b ) =
                                            freshTmp s9
                                    in
                                    lowerVal (RecordGet rec field) fbSlot (startBlock fallLbl s9b)
                                        |> Result.map
                                            (\s10 ->
                                                ( Il.Tmp jt
                                                , emit (Bin (Just fp) L Add (Il.Tmp (slotTmp fbSlot)) (Il.Con 8)) s10
                                                    |> emit (Load (Just jt) L LoadL (Il.Tmp fp))
                                                    |> jumpTo joinLbl
                                                    |> startBlock joinLbl
                                                )
                                            )

                                Nothing ->
                                    Err ("qbe: raw Int record base not in scope: binder " ++ String.fromInt id ++ " (corrupt Mid tree)")

                        _ ->
                            Err "qbe: deny-by-default violation — isIntKnown admitted a RecordGet with no raw Int form"

                _ ->
                    Err "qbe: deny-by-default violation — isIntKnown admitted a RecordGet with no raw Int form"

        PrimApp app ->
            case ( app.prim, app.args ) of
                ( "+", [ a, b ] ) ->
                    rawIntBin Add a b s

                ( "-", [ a, b ] ) ->
                    rawIntBin Sub a b s

                ( "*", [ a, b ] ) ->
                    rawIntBin Mul a b s

                _ ->
                    Err ("qbe: deny-by-default violation — isIntKnown admitted a PrimApp with no raw Int form: " ++ app.prim)

        _ ->
            Err "qbe: deny-by-default violation — isIntKnown admitted an expression with no raw Int form"


rawIntBin : BinOp -> Exp -> Exp -> S -> Result String ( Il.Arg, S )
rawIntBin op a b s =
    rawInt2 a b s
        |> Result.map
            (\( aa, bb, s1 ) ->
                let
                    ( r, s2 ) =
                        freshTmp s1
                in
                ( Il.Tmp r, emit (Bin (Just r) L op aa bb) s2 )
            )


{-| Both operands as raw `l` operands, LEFT FIRST (PrimApp args are in POP
order, so `a` is the VM's first pop = the lhs — the same order the existing
tag-testing inlines use).
-}
rawInt2 : Exp -> Exp -> S -> Result String ( Il.Arg, Il.Arg, S )
rawInt2 a b s =
    rawIntOf a s
        |> Result.andThen
            (\( aa, s1 ) ->
                rawIntOf b s1
                    |> Result.map (\( bb, s2 ) -> ( aa, bb, s2 ))
            )


-- ==================== S4-w U1: RAW Int COMPARES ON THE WORD ARM ====================
-- `< <= > >=` and `=` over two operands `isIntWExp` admits lower to: untag(a),
-- untag(b), ONE `Cmp`, then the EXISTING Boolean writer.  NO frame slot, NO
-- call, NO boxing, NO ABI change — the result is an immediate
-- (`storeWordCell RtLayout.tagBoolean`), and both operands live only in QBE
-- temps (the GC rule is in `isIntExp`'s doc).
--
-- WHY IT IS EXACT.  A compare never overflows: the operands are i64 payloads,
-- the compare is an i64 compare, and the VM's `Rt.<` family compares exactly
-- those payloads (`payload(a, 0) < payload(b, 0)` after its own numeric tag
-- test).  The intermediate `+ - *` INSIDE an operand (`i + 1 < n`) are i64 ops
-- compared as i64 — the VM's `Rt.+` computes the same i64 and boxes only at a
-- VALUE boundary, so an in-range chain is bit-identical and an out-of-range one
-- wraps identically on both routes (L3's semantics).  MEASURED (`=` on the word
-- arm): two DISTINCT code-13 cells of equal value compare equal, and a cell
-- against the literal of its value compares equal — a raw `ceql` on the
-- untagged payloads is the same answer `Rt.=`'s number arm gives.

{-| The RAW `l`-typed operand holding `exp`'s Int value ON THE WORD ARM.
DOMAIN: exactly `isIntWExp`'s — every admitted shape here is an admitted shape
there, and the final arms are loud errors rather than a fallback, so a shape
added to one and not the other cannot silently pick up a wrong representation
(R-e).  The reader is the word arm's own: a `Var`'s slot holds the TAGGED word
(an `Rt.*` defun's param is passed that way by value), so its payload is the
two-arm untag below, never the val arm's `slot + 8`.
-}
rawIntOfW : Exp -> S -> Result String ( Il.Arg, S )
rawIntOfW exp s =
    case exp of
        Lit (LNumber n) ->
            Ok ( Il.Con n, s )

        Lit (LNumberBig digits) ->
            Err
                ("an i64 literal above 2^53 (`"
                    ++ digits
                    ++ "`) has no exact `Il.Con` operand — the word arm's raw Int compare cannot carry it"
                )

        NoTail inner ->
            rawIntOfW inner s

        Var id ->
            case Dict.get id s.c.rawInt of
                Just raw ->
                    Ok ( raw, s )

                Nothing ->
                    case valueBaseOf id s of
                        Just base ->
                            Ok (rawIntWordOf base s)

                        Nothing ->
                            Err ("qbe: raw Int operand not in scope: binder " ++ String.fromInt id ++ " (corrupt Mid tree)")

        RecordGet _ _ ->
            Err "qbe: deny-by-default violation — the word arm has no raw Int form for a RecordGet operand"

        PrimApp app ->
            case ( app.prim, app.args ) of
                ( "+", [ a, b ] ) ->
                    rawIntBinW Add a b s

                ( "-", [ a, b ] ) ->
                    rawIntBinW Sub a b s

                ( "*", [ a, b ] ) ->
                    rawIntBinW Mul a b s

                _ ->
                    Err ("qbe: deny-by-default violation — the word arm has no raw Int form for a PrimApp: " ++ app.prim)

        App _ ->
            -- E3b: the callee boxed its result at ITS boundary (one overflow
            -- check per value boundary, never per op), so the slot holds a
            -- TAGGED word and ONE untag here is the whole cost of the call.
            -- The slot is a real frame slot — a call is a safepoint, so the
            -- tagged word must be rooted while it is the only copy; the raw
            -- operand that comes out of it is an integer and lives only in
            -- QBE temps (the GC rule).
            if isIntAppW s exp then
                let
                    ( slot, s1 ) =
                        freshSlot s
                in
                lowerApp exp slot False s1
                    |> Result.map (\s2 -> rawIntWordOf (Il.Tmp (slotTmp slot)) s2)

            else
                Err "qbe: deny-by-default violation — the word arm has no raw Int form for an App the table does not type Int"

        _ ->
            Err "qbe: deny-by-default violation — the word arm has no raw Int form for this expression"


rawIntBinW : BinOp -> Exp -> Exp -> S -> Result String ( Il.Arg, S )
rawIntBinW op a b s =
    rawIntOfW a s
        |> Result.andThen
            (\( aa, s1 ) ->
                rawIntOfW b s1
                    |> Result.map
                        (\( bb, s2 ) ->
                            let
                                ( r, s3 ) =
                                    freshTmp s2
                            in
                            ( Il.Tmp r, emit (Bin (Just r) L op aa bb) s3 )
                        )
            )


{-| THE TWO-ARM UNTAG of a word-arm Int: a fixnum (`...000`) shifts its payload
down out of the tag bits, and a code-13 heap cell carries the i64 at body unit 0
(`Rt.boxInt` writes it there; the seat-return convention makes the UNTAGGED word
the body, so body unit 0 is at `heapBodyUnitOffset` from it).  ONE compare, two
arms, one join — QBE has no `phi`, so the single result temp is assigned in each
arm and read after the join.

NO KIND CHECK (plan O2): the type fact says Int, so the only two shapes that can
arrive are those two, and a `Rt.die` arm would cost code on every converted
site.  The trust level is `Rt.+`'s own payload read.  Every number comes from
`s.c.layout` / `RtLayout`, never spelled.
-}
rawIntWordOf : Il.Arg -> S -> ( Il.Arg, S )
rawIntWordOf base s0 =
    let
        ( w, s1 ) =
            wordValueWord base s0

        ( t, s2 ) =
            freshTmp s1

        ( isFix, s3 ) =
            freshTmp s2

        ( fixLbl, s4 ) =
            freshLbl "rifix" s3

        ( heapLbl, s5 ) =
            freshLbl "riheap" s4

        ( joinLbl, s6 ) =
            freshLbl "rijoin" s5

        ( body, s7 ) =
            freshTmp s6

        ( addr, s8 ) =
            freshTmp s7

        ( r, s9 ) =
            freshTmp s8
    in
    ( Il.Tmp r
    , s9
        |> emit (Bin (Just t) W And (Il.Tmp w) (Il.Con s9.c.layout.tagMask))
        |> emit (Cmp (Just isFix) W Ceq (Il.Tmp t) (Il.Con s9.c.layout.tagNumber))
        |> closeBlock (Jnz (Il.Tmp isFix) fixLbl heapLbl)
        |> startBlock heapLbl
        -- THE UNTAG LIVES IN THE VALUE WORD, the widening after it (VAL-REMOVAL
        -- V1/U1c-2a): `and` at `w` then `extuw` into `l` at 4 bytes.  At 8
        -- bytes `valueTyOf` IS `L`, so the same `and` is emitted with the same
        -- temp and the widening branch takes no temp at all — the corpus pins
        -- that identity.
        |> (\sx ->
                let
                    untagged =
                        body

                    sy =
                        emitValueBin untagged And (Il.Tmp w) (Il.Con (RtLayout.untagMask sx.c.layout)) sx
                in
                if valueTyOf sy.c.layout == W then
                    let
                        ( wide, sz ) =
                            freshTmp sy
                    in
                    ( wide, emit (Unary (Just wide) L Extuw (Il.Tmp untagged)) sz )

                else
                    ( untagged, sy )
           )
        |> (\( bodyL, sx ) ->
                sx
                    |> emit (Bin (Just addr) L Add (Il.Tmp bodyL) (Il.Con (RtLayout.heapBodyUnitOffset sx.c.layout 0)))
                    |> emit (Load (Just r) L LoadL (Il.Tmp addr))
           )
        |> jumpTo joinLbl
        |> startBlock fixLbl
        -- BOTH ARMS ASSIGN `r`, so both must assign the SAME TYPE (QBE types a
        -- temp per name).  The heap arm's `loadl` is `l`; at 4 bytes the
        -- fixnum's `sar` is a `w`, so it is sign-extended into `r` — exact,
        -- the payload is an i32 — while at 8 bytes the shift writes `r`
        -- directly, exactly as before (VAL-REMOVAL V1/U1c-2a).
        |> (\sx ->
                if valueTyOf sx.c.layout == W then
                    let
                        ( sh, sy ) =
                            freshTmp sx
                    in
                    sy
                        |> emitValueBin sh Sar (Il.Tmp w) (Il.Con sy.c.layout.tagBits)
                        |> emit (Unary (Just r) L Extsw (Il.Tmp sh))

                else
                    emitValueBin r Sar (Il.Tmp w) (Il.Con sx.c.layout.tagBits) sx
           )
        |> jumpTo joinLbl
        |> startBlock joinLbl
    )


{-| ONE `Cmp` over the two raw operands, then the EXISTING word-arm Boolean
writer (`storeWordCell tagBoolean` = `tagTrue + (flag == 0)`, ONE immediate).

LEFT FIRST: `PrimApp` args are in POP order, so `a` is the VM's first pop = the
lhs, the same order `rawInt2` uses.  The census key `cmp_fast_int_w` is bumped
here and nowhere else, so the `# lowcensus:` line attributes the conversion.

THE COMPARE IS A VALUE-WORD COMPARE (`emitValueCmp`, VAL-REMOVAL V1/U1c D1) and
the widening that follows is left as `extuw`: at 4 bytes the compare is `=w`,
so a hardcoded `=l ceql` is `invalid type for first operand %s in ceql`
(MEASURED on the U1b review's F1 probe — NotEqual-of-Var with rep=True, a
construct the width gate ADMITS) while `%cL =l extuw %c` reads the same flag word
at both widths.
-}
rawCmpW : CmpOp -> List Exp -> Int -> S -> Result String S
rawCmpW op args dest s0 =
    case args of
        [ a, b ] ->
            rawIntOfW a s0
                |> Result.andThen
                    (\( aa, s1 ) ->
                        rawIntOfW b s1
                            |> Result.andThen
                                (\( bb, s2 ) ->
                                    let
                                        ( c, s3 ) =
                                            freshTmp s2

                                        -- A `Cmp` defines a `w` temp, and a `w`
                                        -- temp may not be the first operand of
                                        -- storeWordCell's `l`-width `(flag == 0)`
                                        -- compare (MEASURED: "invalid type for
                                        -- first operand ... in ceql"), so the
                                        -- flag is widened first — the same
                                        -- `Extuw` `lowerStrCmp` does.
                                        ( cL, s4 ) =
                                            freshTmp s3

                                        s5 =
                                            setCensus (bump "cmp_fast_int_w" s4.c.census) s4
                                    in
                                    storeWordCell RtLayout.tagBoolean [ Il.Tmp cL ] dest
                                        (emit (Unary (Just cL) L Extuw (Il.Tmp c))
                                            (emitValueCmp c op aa bb s5)
                                        )
                                )
                    )

        _ ->
            Err ("qbe: the word arm's raw Int compare needs exactly two operands, got " ++ String.fromInt (List.length args))



{-| REBOX: write the raw `l` operand into frame slot `dest` as the tagged Value
it would have been.

THE TWO ARMS WRITE DIFFERENT SHAPES, so this is the ONE fork.  The val arm's
below is 40 bytes — `tagNumber` at offset 0, the payload at offset 8, exactly
`lowerLit`'s `LNumber` arm.  Under the WORD arm those same two stores are
TWELVE bytes into an EIGHT-byte slot: the tag lands in the value word and the
payload in THE NEXT SLOT, which is the clobbering defect class perf
word-arm-surface found here (R-b).  So the word arm writes ONE word through
`storeWordCell RtLayout.tagNumber` — the fixnum shift, the round-trip overflow
check and the `Rt.boxInt` arm, i.e. the boundary writer that already exists —
and spells no layout number itself.

It answers `Result` because that writer does (it refuses a heap code whose body
it would have to lay out); `tagNumber` is an immediate, so the word arm's
answer is always `Ok`, and the type is what keeps a future code honest.
-}
reboxArg : Int -> Il.Arg -> S -> Result String S
reboxArg dest raw s =
    if wordArm s then
        storeWordCell RtLayout.tagNumber [ raw ] dest s

    else
        let
            ( d8, s1 ) =
                freshTmp s
        in
        Ok
            (emit (Store StoreW (Il.Con s.c.layout.tagNumber) (Il.Tmp (slotTmp dest))) s1
                |> emit (Bin (Just d8) L Add (Il.Tmp (slotTmp dest)) (Il.Con 8))
                |> emitValueStore raw (Il.Tmp d8)
            )


{-| REBOX a `w`-typed comparison result as a tagged Boolean Value.  The VM's
booleans carry a WORD payload (`lowerLit`'s `LBoolean` arm stores `StoreW`), so
this is that same shape, not a new one.

VAL ARM ONLY, and the reason is the 40-byte shape it writes: `StoreW tagBoolean`
at `slot + 0` then the payload at `slot + 8` is TWELVE bytes into an EIGHT-byte
slot under the word arm — the next slot's value clobbered with a tag, the same
defect class perf word-arm-surface found in `reboxArg`.  A word-arm boolean is
ONE immediate (`tagTrue + (w == 0)`, `storeWordCell RtLayout.tagBoolean [w]`).

NOTHING FORKS IT HERE, and what keeps that safe is REACHABILITY, not a belt —
MEASURED, the same way `RawLoadFlt`'s note was: under the word arm every caller
is either dead or denied.  `lowerCompare`/`lowerNumEq`'s proven-Int and
proven-Float arms are denied by `isIntExp`/`isFloatExp` (which return False
under the arm), and `lowerStrCmp` — the caller this doc used to instruct a
future port to fork — DOES fork now (VR3d, the Char/String-ordering port): it
calls `storeWordCell RtLayout.tagBoolean [ flag ]` under the word arm and
reaches this function only on the val arm.  The standing instruction is
therefore DISCHARGED, and what remains is the reachability argument above: a
new caller under the word arm must fork the same way.
-}
reboxBoolean : Int -> Il.Arg -> S -> S
reboxBoolean dest raw s =
    let
        ( d8, s1 ) =
            freshTmp s
    in
    emit (Store StoreW (Il.Con s.c.layout.tagBoolean) (Il.Tmp (slotTmp dest))) s1
        |> emit (Bin (Just d8) L Add (Il.Tmp (slotTmp dest)) (Il.Con 8))
        |> emit (Store StoreW raw (Il.Tmp d8))


-- ==================== S4f: UNBOXED Float LOCALS ====================
--
-- WHAT THIS IS: the Float half of the representation pass.  A Float local whose
-- Float-ness is PROVEN FROM THE IR is held in a raw QBE `d` operand with NO
-- frame slot, and `+ - * f/` / `< <= > >= ==` on two such operands emit the
-- native double op with the tag test and the `rt_prim` CALL deleted.
--
-- THE TWO HALVES ARE NOT SYMMETRIC, AND THE MONOTYPE HALF IS DENIED —
-- MEASURED, NOT ASSUMED.  S4's Int proof has two sources: the checker's defun
-- monotype (peeled in parameter order, `intParamsOf`) and the IR.  For Int both
-- are sound because an Int-typed value is ALWAYS `tagNumber`: every integer
-- token is materialized as `storew tagNumber; storel n` (Mid/FromAst.elm
-- `Integer`/`Hex` arms), and Int and Float do not unify, so nothing else can
-- arrive at an Int parameter.
--
-- For Float the monotype half is UNSOUND on this front end, and the cause is
-- that SAME literal materialization: an integer token the checker types FLOAT
-- is still emitted as `tagNumber`.  MEASURED on the six-line
-- `f : Float -> Float; f x = x + 1.0; main = f 3`: the call site is
-- `storew 0; storel 3` (tagNumber = 0).  The VM is TAG-directed and
-- PROMOTES — `+ - *` take the f64 arm when EITHER operand is `.float`
-- (vendor/osier-rt/src/rt/prims.zig:727-764, primAdd/primSub/primMul) — so the VM answers 4.0, while a
-- raw `loadd` of that parameter's payload reinterprets the i64 payload bits as
-- a double.  MEASURED by hand-patching exactly what the monotype half would
-- emit into that .ssa: 4.0 (elmvm) vs 1.0 (native), BOTH exit 0.  That is the
-- silent-wrong class this project treats as disqualifying, and it is reachable
-- from the SOURCE LANGUAGE (`f 3` is well-typed Elm: `3` unifies with Float),
-- so a Float PARAMETER is not a raw source and `floatParamsOf` deliberately
-- does not exist.  The gate test for it is `NoRep.floatParam` (byte-identical
-- ON/OFF) plus `run norep-floatparam-i`, which calls it with an INT argument;
-- `Flt.intAtFloat` keeps the shape in the differential.
--
-- WHAT IS PROVEN INSTEAD, and why it is a fact about the VM's VALUES rather
-- than a guess about the checker — every admitted shape yields a value the VM
-- tags `tagFloat` UNCONDITIONALLY:
--   * `LFloat f` lowers to `storew tagFloat` + the double (lowerLit) — there is
--     no other way for that bit pattern to get there;
--   * `+ - * f/` whose operands are BOTH proven Float: the promote rule takes
--     the f64 arm (one float operand suffices) and returns `valFloat(...)`, so
--     the result is `tagFloat` too.  The float arithmetic is CLOSED under the
--     representation, which is what makes a raw chain legal.
-- Everything else — a Float-monotype parameter (measured above), an `App` (the
-- callee's tag is not in view), a record/list/tuple field read, a case or
-- destructure bind, `Basics.toFloat` — is DENIED and keeps its frame slot and
-- its `rt_prim` route.
--
-- CONSEQUENCE FOR THE TYPE SOURCE: unlike Int, there is no boxed-but-proven
-- Float binder (S4's `intBinders` holds Int-monotype parameters whose payload
-- is read on demand with `loadl (slot + 8)`), so `rawFloat` IS the binder half
-- of the predicate.  One map, because there is exactly one way to know.
--
-- REBOXING a raw Float at a boundary is `storew tagFloat` + `stored`
-- (`reboxFloat`, also the ONE place that writes a float Value — `lowerLit`'s
-- LFloat arm goes through it, so there is no second float-store path).
-- Escapes reach it through `lowerVal`'s `Var` arm, `rawFloatOf`'s `Nothing` is
-- a loud error rather than a fallback, and `captureBlits` reboxes explicitly:
-- the same boundaries, and no NEW `binderSlots` read, that S4's closed
-- enumeration established (S4 review Q1: exactly three reads of `binderSlots`
-- exist — lowerVal, rawIntOf's boxed-Var path, captureBlits).
--
-- COMPARISON SEMANTICS ARE THE VM'S, NaN INCLUDED.  The VM's primEq on two
-- floats is `asFloat a1 == asFloat a2` and primLt/Le/Gt/Ge is `asFloat a1 <
-- asFloat a2` (prims.zig:1328-1405) — IEEE, so `NaN == NaN` is FALSE, `NaN <
-- x` is FALSE and `-0.0 == 0.0` is TRUE.  QBE's `ceqd`/`cltd`/... are the
-- ORDERED IEEE compares and give the same answers; the unordered `cuod`/`cod`
-- pair is used nowhere here.  tools/qbe/fixtures/float.elm pins all of it
-- (nanEq/nanLt/negZeroEq/nanRel).
--
-- GC SAFETY IS STRUCTURAL, as for Int: a raw `d` temp is not a GC pointer and
-- is never placed in a `ROOT_VALUE_ARRAY` (it does not live in a frame slot at
-- all), and the collector's `scanValue` is tag-directed with a total
-- `else => {}` arm.  No new rooting protocol is added, deliberately.


{-| ONE definition of the static data item a Float value lives in, shared by
the literal arm (`lowerLit`) and the raw read (`rawFloatOf`) so that the same
float always resolves to the same `$dN` — `freshData` dedups on this key.

THE KEY IS THE ITEM'S OWN SPELLING (`Print.printFloat`), not a second
rendering: two formatters for one value is how `-0.0` and `0.0` ended up
sharing one item — `String.fromFloat` prints both as "0", so the negative
zero's item was a POSITIVE zero (MEASURED: `1.0 f/ -0.0` printed `Infinity`).
Keying on the printed text makes the dedup question and the value question the
same question, so `0.0` and `-0.0` are two items and two equal values are
still one.
-}
floatData : Float -> S -> ( String, S )
floatData f s =
    freshData ("flt:" ++ Print.printFloat f)
        (\n -> { name = n, align = Just 8, items = [ DDouble f ], export_ = False })
        s


{-| THE PREDICATE, with the pass switch folded in exactly as `isIntExp` does:
one decision, one place to read `s.c.rep` — and, for the same measured reason, one
place to read the ARM.  `reboxFloat` writes a `tagFloat` word at the slot and
the double at `slot + 8`, the 40-byte shape; a raw Float local on the word arm
would clobber the next slot.  AREA 5 does not exist here yet.
-}
isFloatExp : S -> Exp -> Bool
isFloatExp s exp =
    s.c.rep && not (wordArm s) && isFloatKnown s exp


{-| Deny-by-default proof that `exp`'s VALUE is `tagFloat`.  Each admitted
shape is one whose tag is settled by the VM's own rules (see the section
header) — NOT by the checker's opinion, which is what denies the parameter
case.  `App`, `GRef`, `Con`, `If`, `Let`, `Case`, every record/list operation
and every prim outside the float-arithmetic set return False.
-}
isFloatKnown : S -> Exp -> Bool
isFloatKnown s exp =
    case exp of
        Lit (LFloat _) ->
            True

        Var id ->
            -- the raw binder IS the proof: only a raw float PRODUCER (a raw
            -- node's binder, a float literal's temp) or a `float` PARAMETER's
            -- register is ever put here
            Dict.member id s.c.rawFloat

        NoTail inner ->
            isFloatKnown s inner

        PrimApp app ->
            List.member app.prim [ "+", "-", "*", "f/" ]
                && List.length app.args == 2
                && List.all (isFloatKnown s) app.args

        _ ->
            False


{-| The RAW `d`-typed operand holding `exp`'s Float value.  DOMAIN: exactly
`isFloatKnown`'s, and the final arms are loud errors rather than a fallback, so
a shape added to one and not the other cannot silently pick up a wrong
representation.
-}
rawFloatOf : Exp -> S -> Result String ( Il.Arg, S )
rawFloatOf exp s =
    case exp of
        Lit (LFloat f) ->
            let
                ( fname, s1 ) =
                    floatData f s

                ( x, s2 ) =
                    freshTmp s1
            in
            Ok ( Il.Tmp x, emit (Load (Just x) D LoadD (Il.Sym fname)) s2 )

        NoTail inner ->
            rawFloatOf inner s

        Var id ->
            case Dict.get id s.c.rawFloat of
                Just raw ->
                    Ok ( raw, s )

                Nothing ->
                    Err ("qbe: raw Float operand not in scope: binder " ++ String.fromInt id ++ " (corrupt Mid tree)")

        PrimApp app ->
            case ( app.prim, app.args ) of
                ( "+", [ a, b ] ) ->
                    rawFloatBin Add a b s

                ( "-", [ a, b ] ) ->
                    rawFloatBin Sub a b s

                ( "*", [ a, b ] ) ->
                    rawFloatBin Mul a b s

                ( "f/", [ a, b ] ) ->
                    rawFloatBin Div a b s

                _ ->
                    Err ("qbe: deny-by-default violation — isFloatKnown admitted a PrimApp with no raw Float form: " ++ app.prim)

        _ ->
            Err "qbe: deny-by-default violation — isFloatKnown admitted an expression with no raw Float form"


rawFloatBin : BinOp -> Exp -> Exp -> S -> Result String ( Il.Arg, S )
rawFloatBin op a b s =
    rawFloat2 a b s
        |> Result.map
            (\( aa, bb, s1 ) ->
                let
                    ( r, s2 ) =
                        freshTmp s1
                in
                ( Il.Tmp r, emit (Bin (Just r) D op aa bb) s2 )
            )


{-| Both operands as raw `d` operands, LEFT FIRST — the same POP order
`rawInt2` documents (args[0] is the VM's first pop = the lhs).
-}
rawFloat2 : Exp -> Exp -> S -> Result String ( Il.Arg, Il.Arg, S )
rawFloat2 a b s =
    rawFloatOf a s
        |> Result.andThen
            (\( aa, s1 ) ->
                rawFloatOf b s1
                    |> Result.map (\( bb, s2 ) -> ( aa, bb, s2 ))
            )


{-| REBOX: write the raw `d` operand into frame slot `dest` as the tagged
40-byte Value it would have been — `tagFloat` at offset 0, the double at
offset 8.  This is the mirror of `reboxArg` and the ONLY place a float Value is
written.
-}
reboxFloat : Int -> Il.Arg -> S -> S
reboxFloat dest raw s =
    let
        ( d8, s1 ) =
            freshTmp s
    in
    emit (Store StoreW (Il.Con s.c.layout.tagFloat) (Il.Tmp (slotTmp dest))) s1
        |> emit (Bin (Just d8) L Add (Il.Tmp (slotTmp dest)) (Il.Con 8))
        |> emit (Store StoreD raw (Il.Tmp d8))


{-| Lift an integer-family `CmpOp` into the float family.  Total by
construction and the identity on everything else: at operand type `D` the
equality family already prints the same mnemonic (`ceqd`/`cned`), and the
`*d` variants were only ever built here.
-}
floatCmpOp : CmpOp -> CmpOp
floatCmpOp op =
    case op of
        Cslt ->
            Cltd

        Csle ->
            Cled

        Csgt ->
            Cgtd

        Csge ->
            Cged

        _ ->
            op


-- ============================ GREF AS A VALUE ============================


globalDescName : String -> String
globalDescName key =
    "gd_" ++ mangle key


lowerGRefValue : { key : String, force : Bool } -> Int -> S -> Result String S
lowerGRefValue ref dest s =
    if ref.force then
        -- 0-arg thunk: apply it for its value (the VM's `m g p` — the body
        -- re-executes on every reference; a direct call matches exactly).
        directCall ref.key [] dest False s

    else
        let
            ( rp, s1 ) =
                freshTmp s
        in
        Ok
            (emit (Call (Just rp) (rawAbiRetSigClass s "Rt.globalClosure") (Il.Sym ("q_" ++ mangle "Rt.globalClosure")) [ ArgVal (Base L) (Il.Sym (globalDescName ref.key)) ]) s1
                |> storeCallResult s rp dest
            )



-- ============================ APPLICATION ============================
-- App spines are flattened at lowering time (`twice add1 10` is NESTED Apps
-- in the raw tree; the Arity pass that flattens them for ZINC is not run).


spine : Exp -> ( Exp, List Exp )
spine exp =
    case exp of
        App app ->
            let
                ( head, args ) =
                    spine app.fn
            in
            ( head, args ++ app.args )

        NoTail inner ->
            spine inner

        _ ->
            ( exp, [] )


lowerApp : Exp -> Int -> Bool -> S -> Result String S
lowerApp exp dest isTail s =
    let
        ( head, args ) =
            spine exp
    in
    case head of
        GRef ref ->
            if ref.force then
                -- 0-arg thunk head: force it.  With no spine args in tail
                -- position the force IS the tail call; otherwise force as a
                -- plain value and apply the spine args through the generic
                -- path.
                if List.isEmpty args && isTail then
                    directCall ref.key [] dest True s

                else
                    let* s1 = directCall ref.key [] dest False s in
                    if List.isEmpty args then
                        Ok s1

                    else
                        rtApply (slotTmp dest) args dest isTail s1

            else
                case Dict.get ref.key s.c.arities of
                    Nothing ->
                        Err ("qbe: no arity for global " ++ ref.key)

                    Just n ->
                        if List.length args == n then
                            if isTail && ref.key == s.c.defunKey then
                                -- SELF-TAIL: the one tail call QBE can
                                -- express — an in-frame loop.
                                lowerSelfTail args s

                            else
                                directCall ref.key args dest isTail s

                        else
                            -- under-/over-applied known head: materialize the
                            -- global closure, then the generic apply path
                            -- (rt_apply builds/saturates partials exactly
                            -- like the VM's apply).
                            let* s1 = lowerGRefValue { key = ref.key, force = False } dest s in
                            rtApply (slotTmp dest) args dest isTail s1

        _ ->
            -- first-class head (Var, call result, closure): value into a
            -- slot, generic apply.
            let
                ( hslot, s1 ) =
                    freshSlot s
            in
            let* s2 = lowerVal head hslot s1 in
            rtApply (slotTmp hslot) args dest isTail s2


lowerSelfTail : List Exp -> S -> Result String S
lowerSelfTail args s =
    -- VR1 TRIPWIRE: a ptrRead defun owns NO param slots, so this loop's rebind
    -- (blit into slots 2+i, jump @body) would write slots the body no longer
    -- reads.  ptrReadKeys excludes a defun with a self-tail by construction —
    -- so reaching this is a bug in THAT walk, and it must be a compile error,
    -- never a silent wrong loop.
    --
    -- Otherwise: stage EVERY arg into a fresh rooted slot BEFORE blitting any
    -- of them into the param slots.  The VM's appterm evaluates all args before
    -- rebinding, and an arg that reads a param (directly or nested) must see
    -- the OLD value, not one already overwritten by an earlier arg's blit.
    if Set.member s.c.defunKey s.c.ptrRead then
        Err ("qbe: internal — " ++ s.c.defunKey ++ " is a pointer-param callee and a self-tail loop (ptrReadKeys must exclude it)")

    else
        lowerArgsToSlots args s
            |> Result.map
                (\( slots, s1 ) ->
                    List.foldl
                        (\( slot, i ) acc ->
                            emit (Blit (Il.Tmp (slotTmp slot)) (Il.Tmp (slotTmp (i + resultSlotBase s.c.layout))) s.c.layout.valSizeBytes) acc
                        )
                        s1
                        (List.indexedMap (\i slot -> ( slot, i )) slots)
                        |> jumpTo "body"
                )



-- Lower every arg into a ROOTED frame slot first (an arg's own lowering can
-- contain calls — safepoints — and only slots survive those), THEN emit the
-- stack staging as pure copies immediately before the call.  Between the
-- staging blits and the callee's prologue copies into its own rooted frame
-- there is no safepoint, so the unrooted stack copies are safe; staging
-- EARLIER would leave stale interior pointers under the moving GC.


stageArgs : List Exp -> S -> Result String ( List String, Int, S )
stageArgs args s =
    lowerArgsToSlots args s
        |> Result.andThen
            (\( slots, s1 ) -> Ok (stageSlots slots s1))


lowerArgsToSlots : List Exp -> S -> Result String ( List Int, S )
lowerArgsToSlots args s =
    List.foldl
        (\arg acc ->
            acc
                |> Result.andThen
                    (\( slots, s1 ) ->
                        let
                            ( tslot, s2 ) =
                                freshSlot s1
                        in
                        (case arg of
                            Var id ->
                                case Dict.get id s2.c.rawWord of
                                    Just operand ->
                                        if wordArm s2 then
                                            -- F11 — A RAW WORD PRODUCER AS A
                                            -- VALUE-ABI ARGUMENT (word arm only).
                                            -- A `word` binder is ONE raw `l`, and
                                            -- on this arm a Value IS its tagged
                                            -- word, so the argument is staged as
                                            -- exactly `mknum`: `wordToValue` is
                                            -- the seat the `mknum` cell uses
                                            -- (fixnum fit test, `Rt.boxInt`
                                            -- otherwise), so the callee receives
                                            -- the value `mknum(k)` would have
                                            -- made.  The VAL arm keeps the loud
                                            -- refusal in `lowerVal`: there a
                                            -- Value is a 40-byte cell and a raw
                                            -- word is not one.
                                            Ok (wordToValue "argstage" operand tslot s2)

                                        else
                                            lowerVal arg tslot s2

                                    Nothing ->
                                        lowerVal arg tslot s2

                            _ ->
                                lowerVal arg tslot s2
                        )
                            |> Result.map (\s3 -> ( slots ++ [ tslot ], s3 ))
                    )
        )
        (Ok ( [], s ))
        args


-- Pure staging into CONTIGUOUS FRAME SLOTS, in PARAMETER order (arg 1 first
-- — the callee's %a0).  MEASURED CONSTRAINT: QBE lowers `alloc8 N` as a
-- DYNAMIC `subq $N, %rsp` (not a prologue slot), so a staging alloc inside a
-- loop body leaks N bytes of stack per iteration until the guard page kills
-- the process — churn.ssa's loop proved it.  Frame staging has no per-
-- iteration cost, and the staged copies are rooted (they sit inside the
-- ROOT_VALUE_ARRAY range), which is conservative-but-correct for the GC.
stageSlots : List Int -> S -> ( List String, Int, S )
stageSlots slots s =
    let
        n =
            List.length slots

        ( cbase, s1 ) =
            freshSlots (max 1 n) s

        base =
            slotTmp cbase
    in
    ( List.map (\i -> base ++ "_" ++ String.fromInt i) (List.range 0 (n - 1))
    , cbase
    , List.foldl
        (\( slot, i ) acc ->
            let
                ptmp =
                    base ++ "_" ++ String.fromInt i
            in
            acc
                |> emit (Bin (Just ptmp) L Add (Il.Tmp base) (Il.Con (s.c.layout.valSizeBytes * i)))
                |> emit (Blit (Il.Tmp (slotTmp slot)) (Il.Tmp ptmp) s.c.layout.valSizeBytes)
        )
        s1
        (List.indexedMap (\i slot -> ( slot, i )) slots)
    )


{-| AREA 6 — WHAT ONE ARGUMENT CROSSES AS, in ONE place.

On the VALUE arm each argument is the ADDRESS of the rooted frame slot it was
lowered into (VR1): the callee blits 40 bytes out of it at entry, and a
pointer into the caller's live frame is what makes the lazy read sound.

On the WORD arm a value parameter IS ONE WORD (`:val` is 8 bytes, VR1's
word-arm convention), so the slot's WORD is loaded and the register carries
the value itself.  Passing the address there would make the callee dereference
a fixnum — the arm's silent-wrong shape, and the reason this is a fork and not
a comment.

BOTH arms hand the callee one `l` operand per argument; only its meaning
flips, which is why every RtGeneric call site goes through here.
-}
argOperands : List Int -> S -> ( List Il.CallArg, S )
argOperands slots s =
    if wordArm s then
        List.foldl
            (\sl ( acc, st ) ->
                let
                    ( v, st1 ) =
                        freshTmp st

                    st2 =
                        emitValueLoad v (Il.Tmp (slotTmp sl)) st1

                    -- THE PARAMETER IS TYPED `l` ON EVERY INSTANCE (the lean
                    -- ABI's argument register carries the value WORD), so a
                    -- 4-byte value word is widened here (VAL-REMOVAL V1/U1c-2a).
                    -- `extsw` round-trips exactly: the callee stores it back
                    -- with `storew`, i.e. the low 32 bits, which is the word
                    -- this temp holds.  At 8 bytes it is the identity, and the
                    -- SAME temp is passed (no instruction, no name).
                    ( passed, st3 ) =
                        if valueTyOf st2.c.layout == W then
                            let
                                ( w, sw ) =
                                    freshTmp st2
                            in
                            emitWordExtend w v sw

                        else
                            ( v, st2 )
                in
                ( acc ++ [ ArgVal (Base L) (Il.Tmp passed) ]
                , st3
                )
            )
            ( [], s )
            slots

    else
        ( List.map (\sl -> ArgVal (Base L) (Il.Tmp (slotTmp sl))) slots, s )


{-| U3a: an ORDINARY call reached from a TAIL position still has to close the
block.  Before this unit the non-tail lowering was unreachable in tail position
(the tcall arm and the tail-known arm both terminated), so `lowerTail`'s App arm
could hand the block straight to `@ret`; with the arity-5+ sites going non-tail
the value is blitted into slot 0 and the block must `jmp @ret` itself.  MEASURED
as the bug that made the first cut emit a function with no `@body` at all (a
qbe `block @body is used undefined`) — an unterminated block is DROPPED, not
an error.
-}
tailClose : Bool -> S -> S
tailClose isTail s =
    if isTail then
        jumpTo "ret" s

    else
        s


-- Direct saturated call to a known defun.  TWO lowerings, a STATIC choice:
--
--   * TAIL within the tcall budget (arity <= maxTailCallArgs): a real `tcall`
--     after Rt.stage-tail + rt_frame_leave.  The callee returns straight to
--     OUR caller, so the chain is constant-stack.
--   * everything else (non-tail, arity over the budget, or a body class that
--     cannot carry a `tcall`): an ordinary `call`.  U3a deleted the third
--     answer — `Rt.tail-known` building a `.tail` request for Rt.bounce to
--     chase — because nothing builds a `.tail` any more; the 240 arity-5+
--     sites keep a correct, rlimit-bounded, growing lowering (one frame per
--     hop, the design's priced 95%/240 split), and the non-tail call returns
--     the finished Value with NO bounce — U3b deleted the bounce itself.
directCall : String -> List Exp -> Int -> Bool -> S -> Result String S
directCall key args dest isTail s =
    if isTail && s.c.tailEmit && List.length args <= maxTailCallArgs then
        -- ================= Q1b: A REAL TAIL CALL =================
        -- `tcall :val $q_F(l %b0, ..., l %bN)` — the callee returns straight
        -- to OUR caller (abi1 forwards fn->retr as its hidden sret argument,
        -- which is why C4 demands the callee's return class equal ours).
        --
        -- THE MID CONVENTION, in the order the instructions are emitted:
        --   1. stageArgs: lower every arg into a ROOTED frame slot (an arg's
        --      own lowering can contain calls — safepoints — and only slots
        --      survive those), then copy them into ONE contiguous frame block.
        --   2. Rt.stage-tail: copy that block into memory that SURVIVES our
        --      rt_frame_leave (tsbuf for <=3 args, the GC allocvec above it).
        --      This copy is not redundant: our pooled frame goes back to the
        --      pool and the callee's frame-enter may pop and MEMSET the same
        --      block, so a pointer into our own frame would hand the callee
        --      its own zeroing.
        --   3. %b<i> = %buf + 40*i — the argument pointers the callee blits
        --      from at entry.
        --   4. rt_frame_leave: our pooled frame is left HERE, before the jump.
        --   5. the tcall (which tears down the machine frame and jumps), then
        --      a bare `ret` — required by the IL grammar; emit.c suppresses it
        --      because the block already ended in the jmp.
        -- Between (2) and the callee's prologue blit NOTHING can collect, so
        -- the unrooted staged copies are safe.  Keep it that way: do not add a
        -- GC-allocating call to this sequence.
        --
        -- AREA 6 — THE WORD ARM NEEDS NO STAGING AT ALL, and the reason is the
        -- convention, not a shortcut: its arguments cross in REGISTERS, so
        -- there is nothing that has to survive our rt_frame_leave.  The words
        -- are loaded out of their rooted slots BEFORE the leave (QBE spills a
        -- temp live across a call to its own machine frame, which the leave
        -- does not touch — the leave releases the POOLED block), and the
        -- staged copy exists only to keep POINTERS valid, which this arm never
        -- passes.  Keeping Rt.stage-tail here would be a copy of data nobody
        -- reads, and its `nargs * sizeof(val)` count is the one place the
        -- runtime's own stride would then have to be right for nothing.
        lowerArgsToSlots args s
            |> Result.andThen
                (\( slots, s1 ) ->
                    if wordArm s then
                        let
                            ( operands, s2 ) =
                                argOperands slots s1
                        in
                        Ok
                            (emitFrameExit s2
                                |> emit (TailCall (closureRetClass s) (Il.Sym ("q_" ++ mangle key)) operands)
                                |> closeBlock (Ret Nothing)
                            )

                    else
                        let
                            ( _, base, s2 ) =
                                stageSlots slots s1

                            nargs =
                                List.length args

                            ( bp, s3 ) =
                                freshTmp s2

                            argPtrs =
                                List.map (\i -> ( bp ++ "_" ++ String.fromInt i, i )) (List.range 0 (nargs - 1))
                        in
                        rawAbiArityAgree "Rt.stage-tail" 2
                            |> Result.andThen
                                (\_ ->
                                    Ok
                                        (emit
                                            (Call (Just bp)
                                                (Base L)
                                                (Il.Sym ("q_" ++ mangle "Rt.stage-tail"))
                                                [ ArgVal (Base L) (Il.Tmp (slotTmp base))
                                                , ArgVal (Base L) (Il.Con nargs)
                                                ]
                                            )
                                            s3
                                            |> (\sx ->
                                                    List.foldl
                                                        (\( ptmp, i ) acc ->
                                                            emit (Bin (Just ptmp) L Add (Il.Tmp bp) (Il.Con (sx.c.layout.valSizeBytes * i))) acc
                                                        )
                                                        sx
                                                        argPtrs
                                               )
                                            |> emitFrameExit
                                            |> emit
                                                (TailCall
                                                    (closureRetClass s)
                                                    (Il.Sym ("q_" ++ mangle key))
                                                    (List.map (\( ptmp, _ ) -> ArgVal (Base L) (Il.Tmp ptmp)) argPtrs)
                                                )
                                            |> closeBlock (Ret Nothing)
                                        )
                                )
                )

    else
        -- NON-TAIL — and, since U3a, ALSO the arity-5+ STATIC TAIL site: a
        -- tcall's register budget is four (rdi is spent on the hidden sret
        -- pointer, rax on a closure's env), and the old answer for the 240
        -- sites over that budget was `Rt.tail-known` — build a `.tail`
        -- request, blit it into the return area, and let Rt.bounce chase it.
        -- Nothing builds a `.tail` any more, so those sites take the ordinary
        -- call: a CORRECT, rlimit-bounded, growing lowering (the design's
        -- 95%/240 split, unchanged), one frame per hop instead of none.
        -- U3b deleted Rt.tail-known with the rest of the `.tail` family, so
        -- this arm is the ONLY answer left over the tcall budget.
        --
        -- VR1 — each arg crosses as an `l` POINTER to the rooted frame slot it
        -- was just lowered into.  The contiguous staging block (and the
        -- 40-byte copy into it) is gone: the slot IS the argument.  U3a: the
        -- callee returns the finished Value (a surface defun's body is `:val`
        -- now), so there is no `.done` to unwrap and NO BOUNCE.
        --
        -- AREA 6 made the two arms ONE shape again: the argument's MEANING
        -- flips (address vs word — `argOperands`) and the width flips (40 vs
        -- 8), but the result class is `:val` on both, so the call, the blit
        -- and the tail close are written once.
        lowerArgsToSlots args s
            |> Result.andThen
                (\( slots, s1 ) ->
                    let
                        ( operands, s2 ) =
                            argOperands slots s1

                        ( rp, s3 ) =
                            freshTmp s2
                    in
                    Ok
                        (emit (Call (Just rp) (closureRetClass s) (Il.Sym ("q_" ++ mangle key)) operands) s3
                            |> storeCallResult s rp dest
                            |> tailClose isTail
                        )
                )


-- Generic application through the runtime (first-class closures, partials,
-- over-application).  BOTH arms now hand back the finished `:val`: the non-tail
-- Rt.apply returns applyGo's value, and the tail arm `tcall`s Rt.apply-tail
-- (U3a), whose chain returns the value too — there is no `.tail` shape left to
-- blit into the return area.
--
-- stage 6 B1: under QBE_MIDDRIVER=1 the generic apply routes to the Mid
-- rawAbi defuns Rt.apply / Rt.apply-tail — the SAME aggregate result shapes
-- (`:val`/`:ret`), a symbol swap, and the nargs ARG CLASS changes: the Zig
-- seats take nargs as i32 `w`, the rawAbi defuns' params are `l` registers
-- (QBE subtyping is `l`->`w` only, so a `w` arg to an `l` param would be a
-- usecheck failure — MEASURED against the vendored qbe).
rtApply : String -> List Exp -> Int -> Bool -> S -> Result String S
rtApply fslotTmp args dest isTail s =
    let
        midKey =
            if isTail then
                "Rt.apply-tail"

            else
                "Rt.apply"

        ( callee, nargsTy ) =
            ( "q_" ++ mangle midKey, Base L )

        -- stage 6 B1fix (should-fix 1): the call site's aggregate class and
        -- sret size are DERIVED from rawAbiRetClass — the ONE source of truth
        -- that lowerDefun's ret type also reads.  The old code hard-wired
        -- `Agg "ret"`/`Agg "val"` and a second size table here: a 40-vs-80-byte
        -- sret drift (someone edits rawAbiRetClass, or adds a third aggregate
        -- class) would silently read/write 40 B of adjacent memory at the
        -- blit.  Deriving both from the one function makes that drift
        -- impossible.  U3b: with the `Agg "ret"` key gone there is exactly ONE
        -- aggregate answer left, so the size is simply the module's `:val`.
        -- FM-1: the class is the ARM's (`rawAbiRetSigClass`) — and it must be,
        -- because the tcall below demands it EQUAL the enclosing body's class.
        retCls =
            rawAbiRetSigClass s midKey
    in
    stageArgs args s
        |> Result.andThen
            (\( _, baseSlot, s1 ) ->
                rawAbiArityAgree midKey 3
                    |> Result.andThen
                        (\_ ->
                            if isTail && s.c.tailEmit then
                                -- ============ U2/U3a: A REAL TAIL CALL ============
                                -- `tcall :val $q_Rt.apply-tail(l %buf, l %b0, l %b1, l n)`
                                -- — the generic-apply tail site RETURNS THROUGH
                                -- US instead of nesting two frames per hop.
                                --
                                -- LEGAL ONLY BECAUSE THE CLASSES MATCH: `Rt.apply-tail`
                                -- is `rawAbiRetClass` Agg "val" (40 B) and so is the
                                -- enclosing RtGeneric body (`s.tailEmit` is TRUE
                                -- exactly there) — abi1's C4.  U2 emitted `:ret`
                                -- here because the body's class WAS `:ret`; U3a's
                                -- flip moved both together, which is the only way
                                -- the next hop (apply-tail -> applyTailGo) could
                                -- become a tcall as well.
                                --
                                -- THE SEQUENCE, in emission order (the Mid
                                -- convention, and the reason each step exists):
                                --   1. stageArgs: lower every arg into a ROOTED
                                --      frame slot, then copy them into ONE
                                --      contiguous frame block (an arg's own
                                --      lowering may call — safepoints — and only
                                --      slots survive those).
                                --   2. Rt.stage-apply: copy the closure CELL and
                                --      that block into ONE C-HEAP (malloc'd) block
                                --      shaped [closure, arg0..argN].  It SURVIVES our
                                --      rt_frame_leave (our pooled frame goes back
                                --      to the pool and the callee's frame-enter
                                --      may pop and MEMSET it).  NEVER the shared
                                --      tsbuf — an over-applied chain can hold two
                                --      staged blocks at once (see the seat).  NOT
                                --      the GC nursery either: the block must
                                --      survive the applied callee's whole body,
                                --      whose allocation volume is user-controlled
                                --      (the lapprobe row; U2's fix).
                                --   3. %b<i> = %buf + 40*i — the two argument
                                --      pointers Rt.apply-tail takes as
                                --      (fslot, args) = (buf, buf + 40).
                                --   4. rt_frame_leave: OUR frame is left HERE.
                                --   5. the tcall (teardown + jmp), then a bare
                                --      `ret` — required by the IL grammar; emit.c
                                --      suppresses it because the block already
                                --      ended in the jmp.
                                -- Between (2) and the callee's read of `buf`
                                -- NOTHING can collect, so the unrooted staged copy
                                -- is safe.  Keep it that way.
                                let
                                    nargs =
                                        List.length args

                                    ( bp, s2 ) =
                                        freshTmp s1

                                    argPtrs =
                                        List.map (\i -> ( bp ++ "_" ++ String.fromInt i, i )) (List.range 0 1)
                                in
                                rawAbiArityAgree "Rt.stage-apply" 3
                                    |> Result.andThen
                                        (\_ ->
                                            Ok
                                                (emit
                                                    (Call (Just bp)
                                                        (Base L)
                                                        (Il.Sym ("q_" ++ mangle "Rt.stage-apply"))
                                                        [ ArgVal (Base L) (Il.Tmp fslotTmp)
                                                        , ArgVal (Base L) (Il.Tmp (slotTmp baseSlot))
                                                        , ArgVal (Base L) (Il.Con nargs)
                                                        ]
                                                    )
                                                    s2
                                                    |> (\sx ->
                                                            List.foldl
                                                                (\( ptmp, i ) acc ->
                                                                    emit (Bin (Just ptmp) L Add (Il.Tmp bp) (Il.Con (sx.c.layout.valSizeBytes * i))) acc
                                                                )
                                                                sx
                                                                argPtrs
                                                       )
                                                    |> emitFrameExit
                                                    |> emit
                                                        (TailCall
                                                            retCls
                                                            (Il.Sym callee)
                                                            [ ArgVal (Base L) (Il.Tmp (bp ++ "_0"))
                                                            , ArgVal (Base L) (Il.Tmp (bp ++ "_1"))
                                                            , ArgVal (Base L) (Il.Con nargs)
                                                            ]
                                                        )
                                                    |> closeBlock (Ret Nothing)
                                                )
                                        )

                            else if isTail then
                                -- ================= A GUARD, NOT A CODE PATH =================
                                -- PROVABLY UNREACHABLE (handoff-apply-chain-u2-review
                                -- NICE-TO-HAVE 4), and the pre-U2 lowering that used to
                                -- live here is DELETED rather than kept as a branch no gate
                                -- reaches.  Every body that can hold a generic apply is
                                -- RtGeneric: lowerFunBody classifies away from RtGeneric
                                -- only for Rt.* keys, lowerClosure always passes
                                -- RtGeneric, and the RtLang lane cannot express a generic
                                -- apply at all (every App it lowers has a GRef head).  It
                                -- is a GUARD because the alternative is worse than an
                                -- error: the old shape would now feed Rt.apply-tail the
                                -- pre-U2 (fslot, frame-args) convention, whose failure is a
                                -- rooting gap — a range of `nargs` from the block drops the
                                -- LAST ARG — and not a crash.  Loud here, loud in abi1's
                                -- C4 if it ever fires.
                                Err
                                    ("qbe: internal — a generic apply in TAIL position inside "
                                        ++ s.c.defunKey
                                        ++ ", whose body is not RtGeneric.  A `tcall` into Rt.apply-tail is legal only where the enclosing return class EQUALS the callee's (abi1's C4 — `closureRetClass`, i.e. `:val` on the value arm), and the pre-U2 call+blit+jump lowering is deleted because it would pass the old (fslot, frame-args) convention into the new Rt.apply-tail body."
                                    )

                            else
                                let
                                    ( rp, s2 ) =
                                        freshTmp s1
                                in
                                Ok
                                    (emit
                                        (Call (Just rp)
                                            retCls
                                            (Il.Sym callee)
                                            [ ArgVal (Base L) (Il.Tmp fslotTmp)
                                            , ArgVal (Base L) (Il.Tmp (slotTmp baseSlot))
                                            , ArgVal nargsTy (Il.Con (List.length args))
                                            ]
                                        )
                                        s2
                                        |> storeCallResult s rp dest
                                    )
                        )
            )



-- ============================ LET ============================


lowerLetBinders : List LetBinder -> S -> Result String S
lowerLetBinders binders s =
    List.foldl
        (\b acc -> Result.andThen (lowerLetBinder b) acc)
        (Ok s)
        binders


lowerLetBinder : LetBinder -> S -> Result String S
lowerLetBinder binder s =
    case binder of
        LetBind bind ->
            -- S4-w U3: the WORD arm's half of the same rule — an Int local
            -- proven from the IR is held as a raw `l` operand with NO FRAME
            -- SLOT and the slot counter does NOT advance (the structural half
            -- of the measurement).  `rawIntOfW` reads a raw binder's operand
            -- directly (`s.c.rawInt`), so a chain of such binders stays raw;
            -- every place one ESCAPES goes through `reboxArg`, which forks to
            -- the word arm's one-word writer.
            if isIntWExp s bind.value then
                rawIntOfW bind.value s
                    |> Result.map
                        (\( raw, s1 ) ->
                            setRawIntBinder bind.binder.id raw s1
                        )

            else if isIntExp s bind.value then
                -- S4 (the val arm): an Int local gets NO FRAME SLOT AT ALL — a
                -- raw `l` operand, reboxed only where it escapes.
                rawIntOf bind.value s
                    |> Result.map
                        (\( raw, s1 ) ->
                            (setRawIntBinder bind.binder.id raw s1)
                        )

            else if isFloatExp s bind.value then
                -- S4f: the Float half of the same rule — a Float local PROVEN
                -- from the IR gets no frame slot either.  The two tests are
                -- disjoint (their base cases are `LNumber` vs `LFloat`, and a
                -- binder is registered by exactly one of them), so their order
                -- does not matter; Int is first because it came first.
                rawFloatOf bind.value s
                    |> Result.map
                        (\( raw, s1 ) ->
                            (setRawFloat (Dict.insert bind.binder.id raw s1.c.rawFloat ) s1)
                        )

            else if isRawWordExp s.c.abi bind.value || isRawVarAlias s bind.value then
                -- Rt raw nodes (osier-consspike): a WORD-producing node binds
                -- to a raw temp, not a frame slot — a slot IS a 40-byte Value
                -- the collector scans, and a bare address in one is a garbage
                -- tag away from a crash.  The S4 rawInt shape, one register
                -- class over; reads go through rawWordArg, and lowerVal's Var
                -- arm rejects the value-position read.
                --
                -- B6 adds the SECOND half of that gate: `Var` of a binder that
                -- is ALREADY raw (`word z = a;` where `a` is a word-ABI
                -- parameter or a raw temp) is itself a word producer.  Before
                -- B6 no reachable program could have such a binder (a `word`
                -- parameter did not exist: every parameter was a 40-byte Value
                -- slot), which is exactly the gap B3 pinned — the same
                -- "`word z = w;` fails identically on two plain word binders"
                -- row.  rawWordArg's `Var` arm already resolves it; only the
                -- GATE was missing.
                rawWordOf bind.value s
                    |> Result.map
                        (\( raw, s1 ) ->
                            (setRawWord (Dict.insert bind.binder.id raw s1.c.rawWord ) s1)
                        )

            else
                let
                    ( bslot, s1 ) =
                        freshSlot s
                in
                lowerVal bind.value bslot s1
                    |> Result.map (\s2 -> (setBinderSlots (Dict.insert bind.binder.id bslot s2.c.binderSlots ) s2))

        LetDestruct destruct ->
            lowerLetDestruct destruct s


-- The word-producing raw nodes (Mid.Ir's register-class split): exactly these
-- may bind a `let` binder to a raw temp.  RawVecStore is deliberately ABSENT
-- — it is an effect whose (ignored) result is the stored value's shape, and
-- it takes the ordinary slot path so its dummy binder's slot stays a valid
-- zeroed Value.
isRawWordExp : Dict String (List Int) -> Exp -> Bool
isRawWordExp abi exp =
    case exp of
        Unsafe node ->
            case node of
                RawAllocVector _ ->
                    True

                RawVecAddr _ ->
                    True

                RawVecBody _ ->
                    True

                RawVecLen _ ->
                    True

                RawTagOf _ ->
                    True

                RawPayload _ ->
                    True

                -- ===== STEP 5 word producers
                RawPayload32 _ ->
                    True

                RawTagIs _ ->
                    True

                RawBin _ ->
                    True

                RawUn _ ->
                    True

                RawCmp _ ->
                    True

                RawAllocRaw _ ->
                    True

                RawByteLoad _ ->
                    True

                RawWordLoad _ ->
                    True

                -- cffi U6: width-typed memory loads WIDEN into the word class
                -- (the `l` result type is what makes the extension the op's
                -- own), so the class is RawWordLoad's.
                RawMemLoad _ ->
                    True

                RawStrByte _ ->
                    True

                RawCallRaw _ ->
                    True

                -- cffi U2/U3: the typed C boundary is a WORD producer on every
                -- word width it lowers (the 32-bit family arrives EXTENDED into
                -- an `l` temp) — the same class RawCallRaw has.  An `f64`
                -- result is NOT: its temp is a `d` register, and binding it to
                -- a raw word binder would be a movq of an xmm (cffi U3).
                RawCallExtern call ->
                    case call.result of
                        FF64 ->
                            False

                        _ ->
                            True

                RawCallAgg _ ->
                    True

                RawDataAddr _ ->
                    True

                RawCStr _ ->
                    True

                RawSym _ ->
                    True

                RawAllocN _ ->
                    True

                RawCall call ->
                    -- stage 6 U2 / B6: a call to a WORD-ABI defun is a WORD
                    -- producer; a :val RawCall stays on the slot path.
                    Dict.member call.sym abi

                _ ->
                    False

        _ ->
            False


{-| B6 — is this expression a REBIND of an already-raw binder?  The one shape
`isRawWordExp` cannot see (it is a pure node test): `Var id` where `id` is in
`s.c.rawWord`.  `rawWordArg`'s `Var` arm resolves such a read, so the binding is
a straight alias of the same `l` operand — no temp, no slot, no copy.

F7 adds `paramPayload`: a WORD-CLASS parameter of a VALUE-ABI defun is not raw
itself (its slot holds a boxed Value), but `rawWordArg` resolves it to the
payload read, so `word z = w;` binds z to that raw operand — the same alias
rule, one map over.
-}
isRawVarAlias : S -> Exp -> Bool
isRawVarAlias s exp =
    case exp of
        Var id ->
            Dict.member id s.c.rawWord || Dict.member id s.c.paramPayload

        _ ->
            False


-- Compute a word-producing raw node into a fresh `l` temp — the binder-side
-- entry into rawWordArg's node cases (isRawWordExp has already gated the
-- call, so the value-binder error paths there are unreachable here).
rawWordOf : Exp -> S -> Result String ( Il.Arg, S )
rawWordOf exp s =
    rawWordArg exp s


{-| The shared RawCallAgg lowering (stage 6 A1/A1b): the callee is a FUNCTION
— either the `RawSym` producer (an `Il.Sym` naming a code label VERBATIM:
rt_callN/rt_call2r are called BY NAME with an aggregate result,
corpus-proven at Lower's directCall/rtApply arms) or a loaded code pointer in
a raw temp.  A DATA symbol (`RawCStr`/`RawDataAddr`, or any `Il.Sym` not from
a direct `RawSym`) and a constant (`Il.Con`) are NOT call targets and are
rejected loudly — qbe would otherwise silently assemble a call into static
data (the A1-review blocker).  Args are word producers, each a Base L word.
The two arms (word position returns the sret ADDRESS; value position blits
the :val into a slot) share this so the callee rule is ONE place.
-}
lowerRawCallAgg : { fn : Exp, args : List Exp, shape : String } -> S -> Result String ( Il.Arg, List Il.CallArg, S )
lowerRawCallAgg call s =
    let
        callee : Result String ( Il.Arg, S )
        callee =
            case call.fn of
                Unsafe (RawSym name) ->
                    Ok ( Il.Sym name, s )

                Unsafe (RawCStr _) ->
                    Err "qbe: rawCallAgg callee must be a FUNCTION symbol (rawsym(\"...\")) or a raw-word TEMP (a loaded code pointer), not a rawstr DATA address"

                Unsafe (RawDataAddr _) ->
                    Err "qbe: rawCallAgg callee must be a FUNCTION symbol (rawsym(\"...\")) or a raw-word TEMP (a loaded code pointer), not a recnames DATA address"

                _ ->
                    rawWordArg call.fn s
                        |> Result.andThen
                            (\( fnA, s1 ) ->
                                case fnA of
                                    Il.Tmp _ ->
                                        Ok ( fnA, s1 )

                                    Il.Con _ ->
                                        Err "qbe: rawCallAgg callee must be a FUNCTION symbol (rawsym(\"...\")) or a raw-word TEMP (a loaded code pointer), not a constant"

                                    Il.Sym _ ->
                                        Err "qbe: rawCallAgg callee must be a FUNCTION symbol (rawsym(\"...\")) or a raw-word TEMP (a loaded code pointer), not a DATA symbol (rawstr/recnames produce data defs, never call targets)"
                            )
    in
    callee
        |> Result.andThen
            (\( fnA, s1 ) ->
                rawWordCallArgs call.args s1
                    |> Result.map (\( args, s2 ) -> ( fnA, args, s2 ))
            )


{-| The shared raw-WORD argument lowering: every argument through
`rawWordArg`, each a `Base L` word, in source order.  Shared by `RawCallAgg`
and the DSL tail call (U1) so the two call shapes cannot disagree about how
an argument crosses — and so the `tailcall`'s "word-class only" checker rule
(J16) has exactly ONE emitter to be true about.
-}
rawWordCallArgs : List Exp -> S -> Result String ( List Il.CallArg, S )
rawWordCallArgs args s =
    List.foldl
        (\e acc ->
            Result.andThen
                (\( accArgs, st ) ->
                    rawWordArg e st
                        |> Result.map (\( a, st2 ) -> ( accArgs ++ [ ArgVal (Base L) a ], st2 ))
                )
                acc
        )
        (Ok ( [], s ))
        args


{-| U1 (handoff apply-chain) — THE DSL TAIL CALL: `tcall <shape> <callee>(words)`
followed by a bare `ret`, BLOCK-FINAL (Q1a's `Il.TailCall`, the instruction
Q1b uses for Lower's own static tail sites).  The block's `@ret` stays
emitted and unreachable — MEASURED as 11 bytes of `.text` per defun (U2's
census), not per hop.

THE CALLEE.  A `TailKey` defun is mangled here, beside every other `q_` name,
and must be IN THIS COMPILE — a tcall to a defun that was never seeded would
be an undefined symbol at assembly, so it is refused by name instead.  A
`TailSym` symbol is baked in verbatim (the backend-generated `rt_call2r`
family is its site).  An empty symbol is refused: it would emit `$()`.

THE FRAME-EXIT GUARD (the design's sixth refusal, and the one no other layer
can state).  A `tcall` jumps out of this machine frame, so the frame must be
EXITED first, and the two arms exit differently:

  * the VAL arm holds a POOLED frame: skipping the leave means the pooled block
    never goes back to the pool, so a chain of hops LEAKS one block per hop (an
    RSS regression nothing in the gate surface sees, because each individual
    run still answers correctly);
  * the WORD arm holds a NATIVE frame (perf U-N2) linked into the frame chain:
    skipping the unlink leaves globals word 1 pointing at a stack block the
    `tcall` invalidates, and the next collect walks a dead frame — a stale
    chain head, which is a WRONG-ANSWER bug, not a leak.

The DSL spells its own exit protocol in Mid source (the LIFO order interleaves
runtime-owned pops with the frame exit, which no Lower-side automatic one can
express), so this arm only CHECKS that the current block already exited: it
looks for `Rt.frame-leave`'s call (val arm) or `frameUnlinkMarker` (word arm).
A PAlloc body (frame-free lean / rawAbi) owns no frame and needs neither.
-}
lowerRawTailCall : { target : TailTarget, args : List Exp, shape : String } -> S -> Result String S
lowerRawTailCall tc s =
    if tc.shape /= "ret" && tc.shape /= "val" then
        Err ("qbe: rawTailCall shape \"" ++ tc.shape ++ "\" — only \"ret\" and \"val\" are legal")

    else if s.c.pooledFrame && not (emittedFrameExit s) then
        Err
            ("qbe: `tailcall` in "
                ++ s.c.qname
                ++ " — this defun holds a frame and the block has not exited it before the tail call.  The frame must be left FIRST: spell `call Rt.frame-leave();` (after any registry pops it must follow) immediately before the `tailcall`, and make sure Lower's own frame exit ran (the `@ret` block's leave/unlink).  Without it every hop orphans one pooled block (val arm) or leaves the frame chain pointing at a dead stack block the collector then walks (word arm) — neither is a value check"
            )

    else
        case tailCallCallee s tc.target of
            Err msg ->
                Err msg

            Ok ( fnA, s0 ) ->
                rawWordCallArgs tc.args s0
                    |> Result.map
                        (\( args, s1 ) ->
                            let
                                ( parked, s2 ) =
                                    freshLbl "taildead" s1
                            in
                            -- `Ret Nothing` closes the block (the IL requires a
                            -- terminator; emit.c suppresses the `ret` because
                            -- the tcall already jumped).  The PARKED label is
                            -- defensive: a caller that emitted after this term
                            -- would otherwise reopen a block with this same
                            -- label and produce a duplicate — the checker
                            -- admits no such caller today, and the park makes
                            -- one a no-op instead of an unassemblable module.
                            --
                            -- FM-1: the tcall's CLASS is the arm's value class.
                            -- abi1's C4 demands it EQUAL the enclosing body's,
                            -- and on the word arm both are `l` — a `:val` here
                            -- against a `function l` body is the half-flip qbe
                            -- rejects by name (MEASURED on this unit's first
                            -- fixture build: "tcall: the callee returns an
                            -- aggregate, the enclosing function does not").
                            startBlock parked
                                (closeBlock (Ret Nothing)
                                    (emit (TailCall (tailShapeClass s tc.shape) fnA args) s2)
                                )
                        )


{-| The tail call's callee, as an `Il.Arg`, plus the loud refusals: a defun
key must be in this compile, an extern symbol must be a real name.  Mirrors
`lowerRawCallAgg`'s callee rule (a `Con`/data symbol is never a call target)
with the two extra facts only a tcall's target can carry.
-}
tailCallCallee : S -> TailTarget -> Result String ( Il.Arg, S )
tailCallCallee s target =
    case target of
        TailKey key ->
            if Dict.member key s.c.defuns then
                Ok ( Il.Sym ("q_" ++ mangle key), s )

            else
                Err ("qbe: `tailcall` to " ++ key ++ " — not in this compile (Mid.Rt.driverSeeds/gcSeeds must seed it); the emitted tcall would name an undefined symbol")

        TailSym sym ->
            if sym == "" then
                Err "qbe: `tailcall rawsym(\"\")` — an empty extern symbol would emit `$()`"

            else
                Ok ( Il.Sym sym, s )


{-| Has the CURRENT block already EXITED its frame?  The DSL spells its own
exit protocol, so "before the terminator" is exactly "somewhere in this block's
instruction list" — the pops that must FOLLOW the frame exit (dance-pop ->
frame-leave -> args-pop -> free) are in the same block, which is why the check
cannot be "the immediately preceding instruction".

TWO SHAPES, one per arm (perf U-N2): the val arm's pooled frame leaves through
a CALL to `Rt.frame-leave`; the word arm's native frame unlinks INLINE and marks
itself with `frameUnlinkMarker` (a `Cmt` — a comment in the printed IL that no
consumer reads).  A guard left keying only on the old symbol would silently
pass a word-arm body that skipped the unlink — the stale-chain-head class.
-}
emittedFrameExit : S -> Bool
emittedFrameExit s =
    List.any
        (\inst ->
            case inst of
                Call _ _ (Il.Sym name) [] ->
                    name == "q_" ++ mangle "Rt.frame-leave"

                Cmt txt ->
                    txt == frameUnlinkMarker

                _ ->
                    False
        )
        s.curBody



-- ============================ IF ============================
-- The VM's jmpf semantics EXACTLY (interp.zig .jmpf): false branch iff the
-- cond is a boolean with payload 0; anything else falls through.  THE
-- WORD-COND ARM (stage 6 P1c): a condition whose class is `:word` — a raw
-- 0/1 word — branches with a direct `jnz` on the word (no `mkbool`, no
-- frame slot, no reload); a `:val` condition keeps the byte-identical jmpf
-- machinery below (the compatibility seat: every existing `mkbool(..)`
-- spelling lowers exactly as it always did).


{-| Which lowering an `if` CONDITION takes.  `WordTest` — the cond is a raw
0/1 word, jumped on directly.  `ValTest` — the cond is a `:val` (a boolean
Value), tested by the jmpf machinery.  The word domain is EXACTLY the raw
word producers (`isRawWordExp`, plus `RawFltCmp` which is a word 0/1 but not
a raw-word BINDER) and a raw-word `Var` / `Lit (LNumber _)`.  Everything else
— a boolean Value, a `:val` `?:` join, `ShortAnd`/`ShortOr` (the checker
types them `:val`) — is `ValTest`.  A word-VALUED join (`If` with word
branches) is NOT admitted as a cond by the checker (J1 rejects it), so this
classifier never has to face it: treating such an `If` as `ValTest` would
box its 0/1 as a NUMBER and jmpf would silently misread it — which is
exactly why the checker refuses that shape loudly.
-}
type CondTest
    = WordTest
    | ValTest


condTest : Exp -> S -> CondTest
condTest exp s =
    case exp of
        NoTail inner ->
            condTest inner s

        Lit (LNumber _) ->
            WordTest

        Lit (LNumberBig _) ->
            WordTest

        Var id ->
            if Dict.member id s.c.rawWord then
                WordTest

            else
                ValTest

        Unsafe node ->
            if isWordCondNode s.c.abi node then
                WordTest

            else
                ValTest

        _ ->
            ValTest


{-| The word-producing `Unsafe` nodes that are a legal bare word CONDITION —
`isRawWordExp`'s domain (the raw-word producers, including a rawAbi
`RawCall`) plus `RawFltCmp` (a word 0/1 that `rawWordArg` lowers but
`isRawWordExp` deliberately excludes — it is not a raw-word BINDER node).
The float-word producers (`RawFltBin`/`RawIToF`/`RawLoadFlt`) are a `d`
class, not a 0/1 word, and are absent — the checker rejects a `:float` cond.
-}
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

        -- cffi U6: a width-typed load is a 0/1-capable word (`if (p->u16)`),
        -- the same class RawWordLoad has.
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

        -- (cffi U3) a `d` result is not a 0/1 word — the same reason the
        -- float-word producers are absent from this list.
        RawCallExtern call ->
            case call.result of
                FF64 ->
                    False

                _ ->
                    True

        RawCallAgg _ ->
            True

        RawFltCmp _ ->
            True

        RawDataAddr _ ->
            True

        RawCStr _ ->
            True

        RawSym _ ->
            True

        RawAllocN _ ->
            True

        RawCall call ->
            Dict.member call.sym abi

        _ ->
            False


lowerIf : { cond : Exp, thenBranch : Exp, elseBranch : Exp, falseLabel : String, endLabel : String } -> Int -> Bool -> S -> Result String S
lowerIf block dest isTail s =
    case condTest block.cond s of
        WordTest ->
            lowerIfWordCond block dest isTail s

        ValTest ->
            let
                ( cslot, s0 ) =
                    freshSlot s
            in
            let* s1 = lowerVal block.cond cslot s0 in
            let
                ( tagT, s2 ) =
                    freshTmp s1

                ( isbT, s3 ) =
                    freshTmp s2

                ( pldT, s4 ) =
                    freshTmp s3

                ( p8T, s5 ) =
                    freshTmp s4

                ( iszT, s6 ) =
                    freshTmp s5

                ( jfT, s7 ) =
                    freshTmp s6

                ( thenLbl, s8 ) =
                    freshLbl "then" s7

                ( elseLbl, s9 ) =
                    freshLbl "else" s8

                ( joinLbl, s10 ) =
                    if isTail then
                        ( "ret", s9 )

                    else
                        freshLbl "join" s9
            in
            Ok
                (if wordArm s then
                    -- WORD ARM (area 2): a boolean is an IMMEDIATE —
                    -- `true` is `...011`, `false` is `...100` — so the
                    -- test is the tag compare alone.  There is no
                    -- payload word to read (the val arm's second
                    -- compare and its AND are the whole difference),
                    -- and a non-boolean condition takes the ELSE
                    -- branch, exactly as the val arm's
                    -- `isBool && payload == 0` does.
                    readTag tagT (Il.Tmp (slotTmp cslot)) s10
                        |> emit (Cmp (Just isbT) W Ceq (Il.Tmp tagT) (Il.Con s.c.layout.tagTrue))
                        |> closeBlock (Jnz (Il.Tmp isbT) thenLbl elseLbl)

                 else
                    emit (Load (Just tagT) W LoadW (Il.Tmp (slotTmp cslot))) s10
                        |> emit (Cmp (Just isbT) W Ceq (Il.Tmp tagT) (Il.Con s.c.layout.tagBoolean))
                        |> emit (Bin (Just p8T) L Add (Il.Tmp (slotTmp cslot)) (Il.Con 8))
                        |> emit (Load (Just pldT) W LoadW (Il.Tmp p8T))
                        |> emit (Cmp (Just iszT) W Ceq (Il.Tmp pldT) (Il.Con 0))
                        |> emit (Bin (Just jfT) W And (Il.Tmp isbT) (Il.Tmp iszT))
                        |> closeBlock (Jnz (Il.Tmp jfT) elseLbl thenLbl)
                )
                |> Result.andThen (lowerIfBranches thenLbl elseLbl joinLbl block dest isTail)


{-| The WORD-cond value/tail If: `jnz` on the raw 0/1 word (then on nonzero,
else on zero) — no `mkbool`, no slot, no reload.  The branches are the same
`lowerIfBranches` value join as the `:val` arm, so a `?:`/`EIfBlock` whose
CONDITION is a word but whose branches are VALUES (`(nslots < 8192) ?
mknum(..) : mknum(0)`) lowers with a word test and value branches — the
word cond threads through the `Let { x = If .. }` join without boxing.
-}
lowerIfWordCond : { cond : Exp, thenBranch : Exp, elseBranch : Exp, falseLabel : String, endLabel : String } -> Int -> Bool -> S -> Result String S
lowerIfWordCond block dest isTail s =
    let
        ( thenLbl, s1 ) =
            freshLbl "then" s

        ( elseLbl, s2 ) =
            freshLbl "else" s1

        ( joinLbl, s3 ) =
            if isTail then
                ( "ret", s2 )

            else
                freshLbl "join" s2
    in
    rawWordArg block.cond s3
        |> Result.andThen
            (\( w, s4 ) ->
                Ok (closeBlock (Jnz w thenLbl elseLbl) s4)
                    |> Result.andThen (lowerIfBranches thenLbl elseLbl joinLbl block dest isTail)
            )


{-| The two branches of a value/tail If — the shared tail of `lowerIf`'s
`:val` and word arms (byte-identical to the pre-word-cond body).
-}
lowerIfBranches : String -> String -> String -> { cond : Exp, thenBranch : Exp, elseBranch : Exp, falseLabel : String, endLabel : String } -> Int -> Bool -> S -> Result String S
lowerIfBranches thenLbl elseLbl joinLbl block dest isTail s =
    startBlock thenLbl s
        |> (\s11 ->
                if isTail then
                    lowerTail block.thenBranch s11

                else
                    lowerVal block.thenBranch dest s11
                        |> Result.map (jumpTo joinLbl)
           )
        |> Result.andThen
            (\s12 ->
                if isTail then
                    lowerTail block.elseBranch (startBlock elseLbl s12)

                else
                    lowerVal block.elseBranch dest (startBlock elseLbl s12)
                        |> Result.map (\st -> startBlock joinLbl (jumpTo joinLbl st))
            )



-- ============================ LOOPS (B4) ============================
-- The ONE new block structure: `Loop { cond, body }` emits, inside the
-- current defun,
--
--     <preceding block>  jmp @loopN
--     @loopN:            <cond test>  jnz @bodyN, @exitN   (word cond)
--                        <val test>  jnz @exitN, @bodyN   (val cond)
--     @bodyN:            <body>       jmp @loopN
--     @exitN:            <the continuation>
--
-- NO PHI: a loop-carried word local is a `RawAllocN` CELL the surface
-- lowerer emits (store/load), and a val local is a frame slot — the frame is
-- one pooled ROOT_VALUE_ARRAY, so every slot is a live root for the whole
-- body, including across the back edge.  Nothing is joined, so nothing needs
-- a phi, and the ONLY blocks a Break/Continue name are the frame's two
-- labels (no label strings enter the tree: `loops` is the enclosing stack,
-- so nested loops nest correctly by construction).
--
-- THE CONDITION IS RE-EVALUATED PER ITERATION at @loopN, never hoisted — the
-- surface `SWhile`'s cond is an ordinary expression lowered into that block.


lowerLoop : { cond : Exp, body : Exp } -> Int -> S -> Result String S
lowerLoop block dest s =
    let
        ( topLbl, s1 ) =
            freshLbl "loop" s

        ( exitLbl, s2 ) =
            freshLbl "loopexit" s1

        ( bodyLbl, s3 ) =
            freshLbl "loopbody" s2

        -- enter the loop: close the preceding block into the entry block, then
        -- start the CONDITION there (the back edge re-enters this same label)
        sEnter =
            startBlock topLbl (jumpTo topLbl s3)

        frame =
            { top = topLbl, exit = exitLbl }

        -- the body, then the back edge, then the exit block; `dest` receives a
        -- valid nil Value (the loop's own value — a dead binder in every
        -- surface use, but a frame slot is a scanned 40-byte Value and must
        -- never hold garbage)
        lowerBody st0 =
            let
                ( bodySlot, st1 ) =
                    freshSlot st0

                stBody =
                    startBlock bodyLbl (setLoops (frame :: st1.c.loops ) st1)
            in
            lowerVal block.body bodySlot stBody
                |> Result.map
                    (\st2 ->
                        storeNil dest
                            (startBlock exitLbl (jumpTo topLbl (setLoops (st0.c.loops ) st2)))
                    )
    in
    case condTest block.cond sEnter of
        WordTest ->
            rawWordArg block.cond sEnter
                |> Result.andThen (\( w, st ) -> Ok (closeBlock (Jnz w bodyLbl exitLbl) st))
                |> Result.andThen (\st -> lowerBody st)

        ValTest ->
            let
                ( cslot, s4 ) =
                    freshSlot sEnter
            in
            lowerVal block.cond cslot (startBlock topLbl (jumpTo topLbl s4))
                |> Result.map
                    (\st ->
                        -- the VM's jmpf test: a FALSY value EXITS the loop.  The
                        -- test itself is `falsyJump` — the same one `lowerIf`
                        -- uses, so the arm's tag question is asked in one place.
                        falsyJump cslot exitLbl bodyLbl st
                    )
                |> Result.andThen (\st -> lowerBody st)


{-| A `break`/`continue` LEAF: close the current block with the jump and then
PARK a fresh, unreachable block.  The park is what makes a leaf usable in a
VALUE position at all — every value-position caller (`lowerIfBranches`, the
`Let` binder arm, `lowerTail`) closes ITS block with a jump after lowering a
subexpression, and without a fresh label that second close would emit a
duplicate block label (invalid QBE).  Nothing ever enters the parked block.
-}
lowerLoopLeaf : String -> S -> Result String S
lowerLoopLeaf which s =
    case s.c.loops of
        [] ->
            Err "qbe: a break/continue leaf outside any loop — the surface checker must reject this first"

        frame :: _ ->
            let
                target =
                    if which == "top" then
                        frame.top

                    else
                        frame.exit

                ( parked, s1 ) =
                    freshLbl "loopdead" s
            in
            Ok (startBlock parked (closeBlock (Jmp target) s1))


-- ============================ SHORT-CIRCUIT BOOLEANS ============================
-- Mid.ToZinc's ShortAnd/ShortOr/NotEqual, transcribed onto the same jmpf
-- machinery lowerIf uses (jmpfFalse = the VM's exact .jmpf: false branch iff
-- the value is a boolean with payload 0; anything else falls through).
--   a && b  : a falsy -> literal False, else the VALUE of b (not coerced).
--   a || b  : a truthy -> literal True, else the VALUE of b.
--   a /= b  : `=` is the FULL primEq (deep for cons/vector, name for symbol);
--             False when a==b, True when a!=b.
-- The right side is only lowered on its own block reached by a jump, so it is
-- NOT evaluated when the left side decides (the brief's "must not evaluate"
-- requirement).


lowerShortAnd : { left : Exp, right : Exp, falseLabel : String, endLabel : String } -> Int -> S -> Result String S
lowerShortAnd block dest s =
    let
        ( cslot, s0 ) =
            freshSlot s
    in
    let* s1 = lowerVal block.left cslot s0 in
    let
        ( falseLbl, s2 ) =
            freshLbl "andf" s1

        ( trueLbl, s3 ) =
            freshLbl "andt" s2

        ( endLbl, s4 ) =
            freshLbl "ande" s3
    in
    Ok (jmpfFalse cslot falseLbl trueLbl s4)
        |> Result.andThen (lowerVal block.right dest)
        |> Result.map (\st -> startBlock falseLbl (jumpTo endLbl st))
        |> Result.andThen (lowerLit (LBoolean False) dest)
        |> Result.map (\st -> startBlock endLbl (jumpTo endLbl st))


lowerShortOr : { left : Exp, right : Exp, falseLabel : String, endLabel : String } -> Int -> S -> Result String S
lowerShortOr block dest s =
    let
        ( cslot, s0 ) =
            freshSlot s
    in
    let* s1 = lowerVal block.left cslot s0 in
    let
        ( falseLbl, s2 ) =
            freshLbl "orf" s1

        ( trueLbl, s3 ) =
            freshLbl "ort" s2

        ( endLbl, s4 ) =
            freshLbl "ore" s3
    in
    Ok (jmpfFalse cslot falseLbl trueLbl s4)
        |> Result.andThen (lowerLit (LBoolean True) dest)
        |> Result.map (\st -> startBlock falseLbl (jumpTo endLbl st))
        |> Result.andThen (lowerVal block.right dest)
        |> Result.map (\st -> startBlock endLbl (jumpTo endLbl st))


lowerNotEqual : { left : Exp, right : Exp, falseLabel : String, endLabel : String } -> Int -> S -> Result String S
lowerNotEqual block dest s =
    let
        ( eqSlot, s0 ) =
            freshSlot s
    in
    -- `=` here is primEq via lowerNumEq (inline i64 compare for number/number,
    -- rt_prim "=" for every other tag pair), exactly Mid.ToZinc's NotEqual.
    let* s1 = lowerNumEq "cmp_ne" [ block.left, block.right ] eqSlot s0 in
    let
        ( falseLbl, s2 ) =
            freshLbl "nef" s1

        ( trueLbl, s3 ) =
            freshLbl "net" s2

        ( endLbl, s4 ) =
            freshLbl "nee" s3
    in
    Ok (jmpfFalse eqSlot falseLbl trueLbl s4)
        |> Result.andThen (lowerLit (LBoolean False) dest)
        |> Result.map (\st -> startBlock falseLbl (jumpTo endLbl st))
        |> Result.andThen (lowerLit (LBoolean True) dest)
        |> Result.map (\st -> startBlock endLbl (jumpTo endLbl st))



-- ============================ CASE / PATTERNS ============================
-- The VM's own match semantics, transcribed from Lower.Pattern / Mid.ToZinc
-- (the ZINC emitter's readPath/matchInstrs/emitBinds) and prims.zig:
--   * MCons/MEmpty/MVector are TAG tests (cons=4, nil=5, vector=10).
--   * MTagEq/MLitEq run the REAL `=` primitive via rt_prim (deep/name
--     equality — a symbol tag is compared by NAME, never pointer: a QBE
--     symbol's name points at static data while the VM interns, so only the
--     byte compare in primEq is exact).
--   * The Steps are ALLOC-FREE pointer chases (fst/snd = car/cdr loads,
--     hd/tl = nil-guarded car/cdr, IdxStep = vector.data[i] blit), so no
--     GC can run mid-chase; the result lands in a ROOTED slot before any
--     later safepoint reads it.
-- ROOTING AUDIT (the hazard this construct is most prone to): the scrutinee
-- is lowered ONCE into a rooted slot and every test/bind reads it (or a
-- sub-value blitted into ANOTHER rooted slot) from there.  Every value live
-- across a safepoint — rt_prim "=", rt_con, and any alt body's own calls —
-- sits in a pooled-frame slot, so the GC rewrites it in place.  A sub-value
-- read into a slot and then followed by an allocation (lowerEqMatch reads the
-- sub-value BEFORE materializing a string literal via rt_string) is safe
-- because the slot is rooted the whole time.  Dead scrutinee/bind slots stay
-- conservative roots (they hold whole tagged Values, never interior
-- pointers), so the collector never chases a stale address.


lowerCase : { scrutinee : Exp, scrutId : Binder, alts : List Alt, endLabel : String } -> Int -> Bool -> S -> Result String S
lowerCase branch dest isTail s =
    let
        -- UNIT B item 1's license, computed ONCE: the scrutinee's checker type,
        -- only for a Var scrutinee (a non-Var scrutinee is Gap E — deny).
        scrutType =
            case branch.scrutinee of
                Var id ->
                    typeOfBinder s id

                _ ->
                    Nothing

        ( scrutSlot, s1 ) =
            freshSlot s
    in
    let* s2 = lowerVal branch.scrutinee scrutSlot s1 in
    lowerAlts branch.alts scrutSlot scrutType dest isTail
        (setBinderSlots (Dict.insert branch.scrutId.id scrutSlot s2.c.binderSlots ) s2)


lowerAlts : List Alt -> Int -> Maybe Rep.Type -> Int -> Bool -> S -> Result String S
lowerAlts alts scrutSlot scrutType dest isTail s =
    let
        ( errLbl, sE ) =
            freshLbl "cerr" s

        ( endLbl, sEnd ) =
            freshLbl "cend" sE
    in
    let* sA = lowerAltsLoop alts errLbl endLbl scrutSlot scrutType dest isTail sEnd in
    lowerNonExhaustive "non-exhaustive case" (startBlock errLbl sA)
        |> Result.map (startBlock endLbl)


-- Emit alts in order: each alt's tests jump to the NEXT alt's entry on
-- failure (the last alt's to the error label).  A passing alt binds, runs its
-- body, and (non-tail) joins endLbl.
lowerAltsLoop : List Alt -> String -> String -> Int -> Maybe Rep.Type -> Int -> Bool -> S -> Result String S
lowerAltsLoop alts errLbl endLbl scrutSlot scrutType dest isTail s =
    case alts of
        [] ->
            Ok s

        alt :: rest ->
            let
                ( restFailLbl, s1 ) =
                    case rest of
                        [] ->
                            ( errLbl, s )

                        _ ->
                            freshLbl "cnext" s
            in
            lowerMatchTests alt.matches scrutSlot scrutType restFailLbl s1
                |> Result.andThen (lowerBinds alt.binds scrutSlot)
                |> Result.andThen
                    (\s2 ->
                        if isTail then
                            lowerTail alt.body s2

                        else
                            lowerVal alt.body dest s2
                                |> Result.map (jumpTo endLbl)
                    )
                |> Result.andThen
                    (\s3 ->
                        case rest of
                            [] ->
                                Ok s3

                            _ ->
                                lowerAltsLoop rest errLbl endLbl scrutSlot scrutType dest isTail (startBlock restFailLbl s3)
                    )


-- A destructuring let is the same machinery as a single always-matching alt:
-- value -> scrutinee slot, ordered tests (any failure -> simple-error), then
-- the pattern bindings in a block that FALLS THROUGH to the continuation.
lowerLetDestruct : { scrutId : Binder, value : Exp, matches : List Match, binds : List ( Binder, ValuePath ), badLabel : String, okLabel : String } -> S -> Result String S
lowerLetDestruct destruct s =
    let
        scrutType =
            case destruct.value of
                Var id ->
                    typeOfBinder s id

                _ ->
                    Nothing

        ( scrutSlot, s1 ) =
            freshSlot s
    in
    let* s2 = lowerVal destruct.value scrutSlot s1 in
    let
        ( errLbl, s3 ) =
            freshLbl "lerr" s2

        ( okLbl, s4 ) =
            freshLbl "lok" s3

        s5 =
            (setBinderSlots (Dict.insert destruct.scrutId.id scrutSlot s4.c.binderSlots ) s4)
    in
    let* s6 = lowerMatchTests destruct.matches scrutSlot scrutType errLbl s5 in
    lowerNonExhaustive "non-exhaustive let pattern" (jumpTo okLbl s6 |> startBlock errLbl)
        |> Result.map (startBlock okLbl)
        |> Result.andThen (lowerBinds destruct.binds scrutSlot)


-- Run each test in order; a failing test jumps to failLbl.  Falls through iff
-- ALL pass (the ZINC emitter's `matchInstrs ++ Jmpf nextLabel` per test).
lowerMatchTests : List Match -> Int -> Maybe Rep.Type -> String -> S -> Result String S
lowerMatchTests matches scrutSlot scrutType failLbl s =
    List.foldl
        (\m acc -> Result.andThen (lowerMatch m scrutSlot scrutType failLbl) acc)
        (Ok s)
        matches


lowerMatch : Match -> Int -> Maybe Rep.Type -> String -> S -> Result String S
lowerMatch match scrutSlot scrutType failLbl s =
    case match of
        -- THE EXPECTED VALUE IS A VALTAG, and it is the TOP-LEVEL constant, not
        -- `s.layout.tagCons`.  MEASURED (this site, first run): the word
        -- instance's `tagCons` field is the POINTER TAG (1 — every word-arm heap
        -- object carries it), while the KIND that identifies a cons is the
        -- VALTAG 4.  Passing `s.layout.tagCons` therefore asked "is this a
        -- kind-1 block?" and every cons answered no, so `1 :: 2 :: []` fell
        -- through both alternatives and died "non-exhaustive case" on a
        -- well-formed value.  The val instance's fields equal the top-level
        -- constants, so the val emit is unchanged (the corpus says so).
        MCons steps ->
            lowerTagMatch steps scrutSlot RtLayout.tagCons failLbl s

        MEmpty steps ->
            lowerTagMatch steps scrutSlot RtLayout.tagNil failLbl s

        MVector steps ->
            lowerTagMatch steps scrutSlot RtLayout.tagVector failLbl s

        MTagEq steps tag ->
            -- UNIT B item 1: inline the payload-pointer compare when the
            -- scrutinee is a USER-ADT Var and the tag is read straight from the
            -- Con's element 0 (steps == [IdxStep 0] — the shape namedMatch
            -- emits for a bare-constructor pattern, e.g. adtmatch's `case e of
            -- Lit n -> ...`).  Under the user-ADT type the only reachable
            -- symbol value is a compiler-emitted content-keyed `sym:` pointer,
            -- so pointer equality == name equality.  Anything else (a non-Var
            -- scrutinee — Gap E; a nested path; a non-ADT scrutinee) keeps the
            -- real `=` call.
            --
            -- THE WORD ARM NEVER INLINES IT (perf word-arm-frontier), and this
            -- is a CORRECTNESS fork, not a perf choice:
            --   * the inline's whole emission is "the name pointer is the
            --     payload WORD of the symbol Value", read at `slot + 8`.  On the
            --     word arm a slot holds ONE word (the tagged body), so `slot + 8`
            --     is the NEXT FRAME SLOT — the exact `fieldBase` defect this arc
            --     already paid for once.  The name there is BODY WORD 0
            --     (`fieldBase 0` plus a load): a different accessor, not a
            --     different constant;
            --   * the inline is LICENSED by pointer identity of the compiler's
            --     content-keyed `sym:` blobs.  That licence survives `Con` (a
            --     constructor's tag symbol and the pattern's literal both come
            --     from the same `freshData "sym:"` dedup), but it is a licence
            --     the runtime's symbols do not have to honour: `Rt.intern` builds
            --     a code-2 cell whose name is a MALLOC'd copy.  `Rt.=`'s symbol
            --     arm is `payload(a,0) == payload(b,0) || Rt.symEq(a, b, 0)`, and
            --     on the word arm `payload(v, 0)` IS the name pointer while
            --     `strbyte`/`symEq` are UNCHANGED (stated at `Rt.allocSym`), so
            --     the runtime route is byte-correct without that licence on
            --     EITHER arm.
            -- The cost is a call per tag test.  A word-arm inline is a follow-up,
            -- and if it is written it must go through ONE named accessor
            -- (`symbolNamePtr`: val = the payload word, word = body word 0) —
            -- the two arms' payload word means two different things, which is
            -- the rule `fieldBase`'s doc states.
            if (s.c.typeSpec && steps == [ IdxStep 0 ] && (Maybe.map isUserAdt scrutType == Just True)) && not (wordArm s) then
                lowerPtrEqMatch steps scrutSlot tag failLbl s

            else
                lowerEqMatch steps scrutSlot (LSymbol tag) failLbl s

        MLitEq steps lit ->
            lowerEqMatch steps scrutSlot lit failLbl s


-- Read the value at `steps`, test its tag == expected; pass -> passLbl,
-- fail -> failLbl.
--
-- THE TEST ITSELF IS ARM-SPLIT, and the word half is NOT a tag compare: under
-- the word arm every heap object carries the SAME `...001` pointer tag, so
-- `expected` names a KIND (cons = 4, vector = 10) that lives in the GC header,
-- not in the word — while nil is an IMMEDIATE and stays a tag compare.
-- `wordTagIs` is that reader, already written and probe-pinned for `tagis`, and
-- `RtLayout.wordTagShape` is what decides which of the two a valtag is, so this
-- site cannot disagree with the encoding.  A valtag with no word-arm encoding
-- refuses at COMPILE time (hence the `Result`).
lowerTagMatch : List Step -> Int -> Int -> String -> S -> Result String S
lowerTagMatch steps scrutSlot expected failLbl s =
    let
        ( p, s1 ) =
            freshSlot s

        sRead =
            readSteps steps scrutSlot p s1
    in
    if wordArm s then
        let
            ( passLbl, s2 ) =
                freshLbl "cpass" sRead
        in
        wordTagIs (Il.Tmp (slotTmp p)) expected s2
            |> Result.map
                (\( flag, s3 ) ->
                    closeBlock (Jnz flag passLbl failLbl) s3
                        |> startBlock passLbl
                )

    else
        let
            ( tagT, s2 ) =
                freshTmp sRead

            ( isM, s3 ) =
                freshTmp s2

            ( passLbl, s4 ) =
                freshLbl "cpass" s3
        in
        Ok
            (emit (Load (Just tagT) W LoadW (Il.Tmp (slotTmp p))) s4
                |> emit (Cmp (Just isM) W Ceq (Il.Tmp tagT) (Il.Con expected))
                |> closeBlock (Jnz (Il.Tmp isM) passLbl failLbl)
                |> startBlock passLbl
            )


-- Read the value at `steps`, then run the REAL `=` prim against `lit` (the
-- VM's deep/name equality).  args = [lit, sub-value] so rt_prim's first pop
-- (a1) is the literal — the same operand order Mid.ToZinc pushes.
lowerEqMatch : List Step -> Int -> Lit -> String -> S -> Result String S
lowerEqMatch steps scrutSlot lit failLbl s =
    let
        ( p, s1 ) =
            freshSlot s

        sRead =
            readSteps steps scrutSlot p s1

        ( l, s2 ) =
            freshSlot sRead
    in
    let* s3 = lowerLit lit l s2 in
    let
        ( r, s4 ) =
            freshSlot s3
    in
    rtPrimSlots "=" [ l, p ] r s4
        |> Result.map
            (\s5 ->
                let
                    ( passLbl, s6 ) =
                        freshLbl "cpass" s5
                in
                jmpfFalse r failLbl passLbl s6
            )


-- UNIT B item 1: the MTagEq inline.  Read the Con's tag symbol at `steps`
-- (a bare symbol Value: tag at +0, content-keyed `sym:` pointer at +8) and the
-- materialized `LSymbol tag` literal, then compare the PAYLOAD POINTERS — not
-- the tags — and jump on equality.  Licensed by lowerMatch: only a user-ADT
-- scrutinee at `steps == [IdxStep 0]`, where pointer equality == name equality.
--
-- VAL ARM ONLY (perf word-arm-frontier).  `+8` is the 40-byte shape; on the word
-- arm the name is body word 0 behind the tagged pointer, so `lowerMatch` never
-- reaches this function there.  The doc above ("the payload pointer at +8") is
-- therefore a statement about ONE arm — the reason a word-arm version of it must
-- be a named accessor rather than this constant.
lowerPtrEqMatch : List Step -> Int -> String -> String -> S -> Result String S
lowerPtrEqMatch steps scrutSlot tag failLbl s =
    let
        ( p, s1 ) =
            freshSlot s

        sRead =
            readSteps steps scrutSlot p s1

        ( l, s2 ) =
            freshSlot sRead
    in
    lowerLit (LSymbol tag) l s2
        |> Result.map
            (\s3 ->
                let
                    ( pp, s4 ) =
                        freshTmp s3

                    ( lp, s5 ) =
                        freshTmp s4

                    ( sp, s6 ) =
                        freshTmp s5

                    ( lp2, s7 ) =
                        freshTmp s6

                    ( eq, s8 ) =
                        freshTmp s7

                    ( passLbl, s9 ) =
                        freshLbl "cpass" s8
                in
                emit (Bin (Just pp) L Add (Il.Tmp (slotTmp p)) (Il.Con 8)) s9
                    |> emit (Bin (Just lp) L Add (Il.Tmp (slotTmp l)) (Il.Con 8))
                    |> emitValueLoad sp (Il.Tmp pp)
                    |> emitValueLoad lp2 (Il.Tmp lp)
                    |> emitValueCmp eq Ceq (Il.Tmp sp) (Il.Tmp lp2)
                    |> closeBlock (Jnz (Il.Tmp eq) passLbl failLbl)
                    |> startBlock passLbl
            )


-- Bind each pattern variable by reading its path from the scrutinee slot into
-- a fresh rooted slot.
lowerBinds : List ( Binder, ValuePath ) -> Int -> S -> Result String S
lowerBinds binds scrutSlot s =
    List.foldl
        (\( binder, path ) acc ->
            Result.andThen (lowerBind binder path scrutSlot) acc
        )
        (Ok s)
        binds


lowerBind : Binder -> ValuePath -> Int -> S -> Result String S
lowerBind binder path scrutSlot s =
    let
        ( bslot, s1 ) =
            freshSlot s
    in
    lowerPath path scrutSlot bslot s1
        |> Result.map (\s2 -> (setBinderSlots (Dict.insert binder.id bslot s2.c.binderSlots ) s2))


lowerPath : ValuePath -> Int -> Int -> S -> Result String S
lowerPath path scrutSlot dest s =
    case path of
        VPath steps ->
            Ok (readSteps steps scrutSlot dest s)

        VField steps field ->
            -- A record field pattern reads the record via its steps into a
            -- ROOTED slot, then (E) tag-tests it: tag 14 -> Rt.recGet (the
            -- name walk — pattern sites do not take the positional arm, whose
            -- rank needs the scrutinee's binder type, which lowerPath does not
            -- carry); tag 4 -> the old assoc/snd chain.  The record is in a
            -- rooted slot before any call, so an allocation inside recGet/
            -- assoc/snd can never see an unrooted record.
            let
                ( p, s1 ) =
                    freshSlot s

                sRead =
                    readSteps steps scrutSlot p s1

                ( recB, s2 ) =
                    freshBinder sRead

                s3 =
                    (setBinderSlots (Dict.insert recB.id p s2.c.binderSlots ) s2)
            in
            if s.c.rec then
                lowerVal (recordAccessBody s3.c.layout recB Nothing field) dest s3

            else
                let
                    ( l, s4 ) =
                        freshSlot s3
                in
                let* s5 = lowerLit (LSymbol field) l s4 in
                let
                    ( r, s6 ) =
                        freshSlot s5
                in
                let* s7 = rtPrimSlots "assoc" [ l, p ] r s6 in
                rtPrimSlots "snd" [ r ] dest s7


-- Apply `steps` from srcSlot, writing the reached value into dstSlot.  Pure:
-- every step is an alloc-free pointer chase.
readSteps : List Step -> Int -> Int -> S -> S
readSteps steps src dst s =
    case steps of
        [] ->
            emit (Blit (Il.Tmp (slotTmp src)) (Il.Tmp (slotTmp dst)) s.c.layout.valSizeBytes) s

        step :: rest ->
            let
                ( mid, s1 ) =
                    freshSlot s
            in
            readSteps rest mid dst (lowerStep step src mid s1)


lowerStep : Step -> Int -> Int -> S -> S
lowerStep step src dst s =
    case step of
        FstStep ->
            chaseField 0 src dst s

        SndStep ->
            if s.c.consArr then
                chaseCdr src dst s

            else
                chaseField 1 src dst s

        HdStep ->
            lowerHdTl True src dst s

        TlStep ->
            lowerHdTl False src dst s

        IdxStep j ->
            -- Element `j` of an ADT vector.  `IdxStep` is produced ONLY for a
            -- constructor pattern's arguments (`Mid.FromAst`'s ADT branch,
            -- `IdxStep (j + 1)`), and `KindCon` is the only shape
            -- `Mid.Qbe.Flatten` resolves it against, so the base is always a
            -- VECTOR body — which is what `fieldBase` returns on both arms.
            let
                ( dataBase, s1 ) =
                    fieldBase 0 src s

                ( eT, s2 ) =
                    freshTmp s1
            in
            emit (Bin (Just eT) L Add dataBase (Il.Con (s.c.layout.valSizeBytes * j))) s2
                |> emit (Blit (Il.Tmp eT) (Il.Tmp (slotTmp dst)) s.c.layout.valSizeBytes)


{-| THE BASE OF PAYLOAD WORD `n` OF THE VALUE IN SLOT `src` — the ONE statement
of the difference between the arms for every pointer chase in the pattern
matcher (perf word-arm-surface).

`n` IS A PAYLOAD WORD INDEX, NOT A BYTE OFFSET, and that is load-bearing: the
val arm's payload words are 8 bytes apart (each HOLDS a pointer into a separate
array) while the Value itself is 40 bytes, so `payloadWordOffset` and
`valSizeBytes` are two different strides and only the first one indexes a
payload.  The word arm's are `wordBytes` apart.

val arm: the payload word HOLDS A POINTER to a separate array, so the base is
`[[src + payloadWordOffset n]]`.

word arm: the slot holds ONE WORD — the TAGGED POINTER to the body — so the
base is `untag([src]) + payloadWordOffset n`, the SAME `vecbody` identity the
runtime states (`wordBodyOf` is the untag, and a word-arm body is INLINE, so
"the array" and "the first element" are the same address).

MEASURED, AND IT IS WHY THIS IS AN INDIRECTION AND NOT AN OFFSET: the first cut
read `src + off` directly and `1 :: 2 :: []` printed the whole list instead of
its head.  `src` is a FRAME SLOT address; `src + 8` is the NEXT FRAME SLOT, not
the object's payload — and the slot allocator happened to hand the pattern
matcher's own scratch slot that exact address, so the "car" read back a copy of
the scrutinee.  A frame slot and a heap object are different memories.

THE VAL ARM'S EMIT IS UNCHANGED BYTE FOR BYTE: `payloadWordOffset n` on the val
instance is exactly the byte offset each caller already spelled (`8` for fst,
`16` for snd), the base temp is allocated FIRST and the address temp second —
the order every call site already used — so the corpus stays identical.
-}
fieldBase : Int -> Int -> S -> ( Il.Arg, S )
fieldBase n src s =
    if wordArm s then
        let
            ( v, s1 ) =
                freshTmp s

            ( body, s2 ) =
                wordBodyOf (Il.Tmp v) (emitValueLoad v (Il.Tmp (slotTmp src)) s1)

            ( baseT, s3 ) =
                freshTmp s2
        in
        ( Il.Tmp baseT
        , emit (Bin (Just baseT) L Add (Il.Tmp body) (Il.Con (RtLayout.payloadWordOffset s.c.layout n))) s3
        )

    else
        let
            ( baseT, s1 ) =
                freshTmp s

            ( p8, s2 ) =
                freshTmp s1
        in
        ( Il.Tmp baseT
        , emit (Bin (Just p8) L Add (Il.Tmp (slotTmp src)) (Il.Con (RtLayout.payloadWordOffset s.c.layout n))) s2
            |> emit (Load (Just baseT) L LoadL (Il.Tmp p8))
        )


-- fst/snd: blit PAYLOAD WORD `n` of the value in `src` into dst — `0` for the
-- car (`FstStep`), `1` for the cdr when the cons carries two interior pointers
-- (`SndStep` with `consArr`).  `n` is a WORD INDEX and not a byte offset, which
-- is `fieldBase`'s contract and the reason `8`/`16` — the offsets every
-- pre-unit caller spelled — are no longer accepted here: `8` would compile
-- clean and mean "payload word 8", which is past the end of a cons on both
-- arms.  THE NAME AND THE DOC CARRY THE UNIT because this wrapper is exactly
-- where the old meaning used to live: it forwarded a byte offset to a function
-- that had become index-parameterised, and a caller copying an old call site
-- would have compiled and silently mis-read on BOTH arms.
chaseField : Int -> Int -> Int -> S -> S
chaseField n src dst s =
    let
        ( base, s1 ) =
            fieldBase n src s
    in
    emit (Blit base (Il.Tmp (slotTmp dst)) s1.c.layout.valSizeBytes) s1


-- (A) the cdr of a cons: element 1 of the 2-element array `car` heads
-- (*(car + vs)).  The cons Value's cdr payload word is now NULL, so the cdr
-- VALUE is derived through the car pointer, exactly like the Zig readers.
-- Under the word arm the body is inline, so this is element 1 of the SAME base
-- (`fieldBase 0` + one element) — see `fieldBase`.
chaseCdr : Int -> Int -> S -> S
chaseCdr src dst s =
    let
        ( carBase, s1 ) =
            fieldBase 0 src s

        ( cdrT, s2 ) =
            freshTmp s1
    in
    emit (Bin (Just cdrT) L Add carBase (Il.Con s.c.layout.valSizeBytes)) s2
        |> emit (Blit (Il.Tmp cdrT) (Il.Tmp (slotTmp dst)) s.c.layout.valSizeBytes)


-- hd/tl (prims.zig primHd/primTl): nil -> nil, else car/cdr.  The nil arm is
-- dead in well-typed patterns (an MCons test precedes) but kept for exact
-- parity with the VM primitive.
lowerHdTl : Bool -> Int -> Int -> S -> S
lowerHdTl isHd src dst s =
    let
        ( tagT, s1 ) =
            freshTmp s

        ( isnil, s2 ) =
            freshTmp s1

        ( nilLbl, s3 ) =
            freshLbl "hnil" s2

        ( chaseLbl, s4 ) =
            freshLbl "hcar" s3

        ( doneLbl, s5 ) =
            freshLbl "hdone" s4
    in
    readTag tagT (Il.Tmp (slotTmp src)) s5
        |> emit (Cmp (Just isnil) W Ceq (Il.Tmp tagT) (Il.Con s.c.layout.tagNil))
        |> closeBlock (Jnz (Il.Tmp isnil) nilLbl chaseLbl)
        |> startBlock nilLbl
        |> storeNil dst
        |> jumpTo doneLbl
        |> startBlock chaseLbl
        |> (if isHd then
                chaseField 0 src dst

            else if s.c.consArr then
                chaseCdr src dst

            else
                chaseField 1 src dst
           )
        |> jumpTo doneLbl
        |> startBlock doneLbl


storeNil : Int -> S -> S
storeNil dst s =
    if wordArm s then
        -- perf VR3b2 (area 2): nil is the `...010` IMMEDIATE and the slot IS
        -- one word, so there is no payload word to clear — one store.
        emitValueStore (Il.Con s.c.layout.tagNil) (Il.Tmp (slotTmp dst)) s

    else
        let
            ( d8, s1 ) =
                freshTmp s
        in
        emit (Store StoreW (Il.Con s.c.layout.tagNil) (Il.Tmp (slotTmp dst))) s1
            |> emit (Bin (Just d8) L Add (Il.Tmp (slotTmp dst)) (Il.Con 8))
            |> emitValueStore (Il.Con 0) (Il.Tmp d8)


-- The VM's jmpf test (interp.zig .jmpf): false iff the slot is a boolean with
-- payload 0; anything else falls through.  Closes the current block and starts
-- the true branch's block.
jmpfFalse : Int -> String -> String -> S -> S
jmpfFalse slot falseLbl trueLbl s =
    startBlock trueLbl (falsyJump slot falseLbl trueLbl s)


{-| The BLOCK-CLOSING half of `jmpfFalse`, on its own for the one caller that
must supply its own next block: `lowerLoop`'s condition test, whose true branch
is the loop body's label and is started by the body's own lowering (starting it
here as well would emit a DUPLICATE block label — invalid QBE).

Keeping the test in ONE function is what makes the loop condition arm-correct:
the val arm's `isBool && payload == 0` pair and the word arm's single
`tagFalse` compare are the same question, and before AREA 6 `lowerLoop` spelled
the val arm's pair INLINE — a word-arm loop would have read a tag WORD off a
one-word value and tested a payload word that does not exist.
-}
falsyJump : Int -> String -> String -> S -> S
falsyJump slot falseLbl trueLbl s =
    let
        ( tagT, s1 ) =
            freshTmp s

        ( isbT, s2 ) =
            freshTmp s1

        ( pldT, s3 ) =
            freshTmp s2

        ( p8T, s4 ) =
            freshTmp s3

        ( iszT, s5 ) =
            freshTmp s4

        ( jfT, s6 ) =
            freshTmp s5
    in
    (if wordArm s then
        -- perf VR3b2 (area 2): `false` is the `...100` IMMEDIATE, so the test
        -- is the tag compare alone — the val arm's `isBool && payload == 0`
        -- pair collapses to one compare, and the branch sense is preserved:
        -- a FALSE value goes to falseLbl, everything else to trueLbl.
        readTag tagT (Il.Tmp (slotTmp slot)) s6
            |> emit (Cmp (Just isbT) W Ceq (Il.Tmp tagT) (Il.Con s.c.layout.tagFalse))
            |> closeBlock (Jnz (Il.Tmp isbT) falseLbl trueLbl)

     else
        emit (Load (Just tagT) W LoadW (Il.Tmp (slotTmp slot))) s6
            |> emit (Cmp (Just isbT) W Ceq (Il.Tmp tagT) (Il.Con s.c.layout.tagBoolean))
            |> emit (Bin (Just p8T) L Add (Il.Tmp (slotTmp slot)) (Il.Con 8))
            |> emit (Load (Just pldT) W LoadW (Il.Tmp p8T))
            |> emit (Cmp (Just iszT) W Ceq (Il.Tmp pldT) (Il.Con 0))
            |> emit (Bin (Just jfT) W And (Il.Tmp isbT) (Il.Tmp iszT))
            |> closeBlock (Jnz (Il.Tmp jfT) falseLbl trueLbl)
    )


-- The unreachable (in well-typed Elm) non-exhaustive failure arm: raise via a
-- runtime exit.  Loud, never a silent miscompile.
lowerNonExhaustive : String -> S -> Result String S
lowerNonExhaustive msg s =
    let
        ( msgName, s1 ) =
            freshData ("msg:" ++ msg)
                (\n -> { name = n, align = Just 8, items = [ DStr msg, DByte 0 ], export_ = False })
                s

        -- stage 6 U2: the die arm retargets from the Zig `rt_die` seat to the
        -- Mid rawAbi defun Rt.die (q_Rt_x2edie) — the same single WORD argument
        -- (the static message address), a symbol swap; the result type follows
        -- the callee (Base L for the Mid word-ABI defun).  B4 deleted the Zig
        -- rt_die seat, so this is unconditional.
        --
        -- stage 6 A1 (was the U2 review's nice-to-have 5, "NOT DERIVED"):
        -- the single WORD argument below is now checked against
        -- Mid.Rt.rawAbiArity — a param added to Rt.die in U3-U5 without
        -- touching this site is a compile Err, not the silent under-apply
        -- (the callee reading a garbage register) the rawAbi convention
        -- exists to kill.
        ( rtDieSym, rtDieRet ) =
            ( "q_" ++ mangle "Rt.die", Base L )

        dieArgs =
            [ ArgVal (Base L) (Il.Sym msgName) ]
    in
    rawAbiArityAgree "Rt.die" (List.length dieArgs)
        |> Result.map
            (\_ ->
                emit (Call Nothing rtDieRet (Il.Sym rtDieSym) dieArgs) s1
                    |> closeBlock Hlt
            )


-- ============================ CON (ADT construction) ============================
-- (VAL-REMOVAL V1/U1c-3d) THE 4-BYTE STAGING BLOCK: ROOTED, AND FREED.
--
-- `Rt.con` and `Rt.closure` both take a CONTIGUOUS array of Value words as a
-- `val` — a number Value holding the array's address — because they are
-- VALUE-ABI defuns (their result is `val`), and a raw `word` parameter of one
-- is BOXED by the caller (the F7 `paramPayload` rule: the compiler refuses a
-- raw read of it — MEASURED on this very unit's first cut, "value binders
-- cannot appear in raw-argument positions").  At 8 bytes the array is a frame
-- block and its address is a 61-bit fixnum.  At 4 bytes a FRAME address is 47
-- bits, which no 4-byte value word can hold: the emitter's fixnum fit test
-- fails and the `Rt.boxInt` fallback truncates the payload to 4 bytes, so
-- `payload(argsPtr, 0)` reads garbage (MEASURED: closchurn, a capturing-lambda
-- fixture, SEGVs at 4 bytes and answers "6000/0|6000/0" at 8).  The array must
-- therefore live in the C HEAP, below 2^32, where the box is EXACT.
--
-- (W497) "BELOW 2^32" IS NOW A CHECKED PRECONDITION, NOT A PRAYER.  The box
-- is exact only while the C heap stays under 2^32, and nothing in the tree
-- stopped glibc from sending this malloc to mmap (~0x7f..) instead of the brk
-- arena: MEASURED (W491) `MALLOC_MMAP_THRESHOLD_=1` SEGVs the green 4-byte run
-- 3/3 with the payload truncated and the collector walking a garbage array.
-- The guard below is therefore emitted IN FRONT OF the stores — one `l`
-- compare against 2^32 and a named death — because THIS is the only seat whose
-- base is boxed (see `stagedBaseRefusal`; a check in `Rt.rootPushValueArray`
-- is over-broad: a FRAME array's base is mmap'd high on the same runs and is
-- registered 8-byte-exact, so the same test there refuses correct runs).
--
-- U1c-2a moved the CON array there and stopped: it was never registered (a
-- scavenge inside the callee's own allocation moved a staged value with
-- nothing to repair the copy) and never freed (+6 MB/s C heap, MEASURED).  This
-- pair does all three: stage, register, free.
--
--   * the COUNT is an i32 at offset 0 and the values start at +4 — exactly what
--     `Rt.rootPushValueArray(base, np)` reads AT SCAN TIME;
--   * the push is emitted AFTER the stores and is alloc-free by contract (its
--     only allocation, the registry grow, is libc), so no collection can land
--     between the stores and the entry that describes them;
--   * the teardown is `rootPopTo(watermark)` — never a bare pop — and then
--     `free`, emitted after the callee returns.
-- (W497) The staging seat's refusal, named once so the row in TestMain can pin
-- the sentence itself rather than a symbol.  It PINS the remedy too: glibc
-- falls back to mmap when the brk arena cannot grow, and a lowered
-- MALLOC_MMAP_THRESHOLD_ is what sends a tiny malloc to ~0x7f.., so the
-- operator is told which knob to put back — or to run the arm where a base
-- above 2^32 is ordinary.
stagedBaseRefusal : String
stagedBaseRefusal =
    "qbe-rt: staging base above 2^32 — the 4-byte value box would truncate; raise MALLOC_MMAP_THRESHOLD_ (or unset it) or run the 8-byte arm"


stageCHeapValues : List Int -> S -> ( Il.Arg, Maybe ( String, String ), S )
stageCHeapValues slots s =
    let
        n =
            List.length slots

        ( bp, s1 ) =
            freshTmp s

        ( argBase, s2 ) =
            freshTmp s1

        ( wm, s3 ) =
            freshTmp s2

        ( over, s3a ) =
            freshTmp s3

        ( overLbl, s3b ) =
            freshLbl "stagebase" s3a

        ( baseOkLbl, s3c ) =
            freshLbl "stageok" s3b

        ( msgName, s3d ) =
            freshData ("msg:" ++ stagedBaseRefusal)
                (\nm ->
                    { name = nm
                    , align = Just 8
                    , items = [ DStr stagedBaseRefusal, DByte 0 ]
                    , export_ = False
                    }
                )
                s3c

        s4 =
            emit
                (Call (Just bp)
                    (Base L)
                    (Il.Sym "malloc")
                    [ ArgVal (Base L) (Il.Con (4 + max 1 (n * s.c.layout.valSizeBytes))) ]
                )
                s3d
                |> emit (Store StoreW (Il.Con n) (Il.Tmp bp))
                |> emit (Bin (Just argBase) L Add (Il.Tmp bp) (Il.Con 4))
                -- THE FAIL-CLOSED BOUND, before anything is stored: an address
                -- at or above 2^32 does not fit the 4-byte box the callee reads
                -- (`payload(argsPtr, 0)`), so it dies by name here instead of
                -- truncating into a garbage array the collector then walks.
                |> emit (Cmp (Just over) L Csge (Il.Tmp argBase) (Il.Con 4294967296))
                |> closeBlock (Jnz (Il.Tmp over) overLbl baseOkLbl)
                |> startBlock overLbl
                |> emit
                    (Call Nothing
                        (Base L)
                        (Il.Sym ("q_" ++ mangle "Rt.die"))
                        [ ArgVal (Base L) (Il.Sym msgName) ]
                    )
                |> closeBlock Hlt
                |> startBlock baseOkLbl
                |> (\sx ->
                        List.foldl
                            (\( slot, i ) acc ->
                                let
                                    ( vt, sa ) =
                                        freshTmp acc

                                    ( at, sb ) =
                                        freshTmp sa
                                in
                                sb
                                    |> emit (Load (Just vt) W LoadW (Il.Tmp (slotTmp slot)))
                                    |> emit (Bin (Just at) L Add (Il.Tmp argBase) (Il.Con (s.c.layout.valSizeBytes * i)))
                                    |> emit (Store StoreW (Il.Tmp vt) (Il.Tmp at))
                            )
                            sx
                            (List.indexedMap (\i slot -> ( slot, i )) slots)
                   )
                |> emit (Call (Just wm) (Base L) (Il.Sym ("q_" ++ mangle "Rt.rootWatermark")) [])
                |> emit
                    (Call Nothing
                        (Base L)
                        (Il.Sym ("q_" ++ mangle "Rt.rootPushValueArray"))
                        [ ArgVal (Base L) (Il.Tmp argBase)
                        , ArgVal (Base L) (Il.Tmp bp)
                        ]
                    )
    in
    ( Il.Tmp argBase, Just ( bp, wm ), s4 )


tearDownCHeapValues : Maybe ( String, String ) -> S -> S
tearDownCHeapValues teardown sx =
    case teardown of
        Just ( bp, wm ) ->
            emit
                (Call Nothing
                    (Base L)
                    (Il.Sym ("q_" ++ mangle "Rt.rootPopTo"))
                    [ ArgVal (Base L) (Il.Tmp wm) ]
                )
                sx
                |> emit (Call Nothing (Base L) (Il.Sym "free") [ ArgVal (Base L) (Il.Tmp bp) ])

        Nothing ->
            sx


-- The VM's MX representation (Mid.ToZinc Con): a vector[tag, a1..an] — element
-- 0 is the BARE ctor name as a symbol, then the args in source order.  The tag
-- and each arg are lowered into ROOTED slots first, then rt_con allocates the
-- vector and copies them through the write barrier (values.valVector +
-- writeBarrierVectorStore, exactly the VM's absvector + address-> path), so
-- the collector sees the VM's own vector layout.
lowerCon : { tag : String, args : List Exp } -> Int -> S -> Result String S
lowerCon con dest s =
    let
        ( tagSlot, s1 ) =
            freshSlot s
    in
    let* s2 = lowerLit (LSymbol con.tag) tagSlot s1 in
    lowerArgsToSlots con.args s2
        |> Result.andThen
            (\( slots, s3 ) ->
                let
                    n =
                        List.length slots

                    -- rt_con / Rt.con read `args` as a CONTIGUOUS
                    -- [*]Value array, so stage the (rooted, but not
                    -- necessarily adjacent) arg slots into one
                    -- contiguous block immediately before the call —
                    -- pure copies, no safepoint between.
                    --
                    -- (VAL-REMOVAL V1/U1c-3d) AT 4 BYTES THAT BLOCK IS A
                    -- ROOTED, FREED C-HEAP MALLOC.  U1c-2a staged it there for
                    -- a real reason — `Rt.con` takes the base as a `val`, i.e.
                    -- a number Value, and a 47-bit stack address does not fit
                    -- one — but it then (a) never freed it (+6 MB/s C heap,
                    -- MEASURED) and (b) never registered it, so a scavenge
                    -- inside `Rt.con`'s own allocation (`allocKind`) moved a
                    -- staged value with nothing to repair the copy.  Both are
                    -- fixed HERE, in the emitter:
                    --   * the block carries its own COUNT as an i32 at offset
                    --     0 (the values start at +4), which is exactly what
                    --     `Rt.rootPushValueArray(base, np)` reads AT SCAN TIME;
                    --   * `rootPushValueArray` is emitted AFTER the stores and
                    --     BEFORE the call (a push is alloc-free by contract, so
                    --     no collection can land between the stores and the
                    --     entry that describes them);
                    --   * `rootPopTo(watermark)` — never a bare pop — and then
                    --     `free` are emitted after the call returns.
                    -- WHY NOT THE FRAME BLOCK THE 8-BYTE ARM USES: a raw
                    -- `word` parameter is not available to a value-ABI defun
                    -- (`Rt.con` returns `val`, so its `word` params are BOXED —
                    -- MEASURED: the compiler refuses "value binders cannot
                    -- appear in raw-argument positions"), so the address must
                    -- ride a number Value, and a C-heap base below 2^32 is the
                    -- one that boxes EXACTLY at four bytes.
                    w32 =
                        valueTyOf s.c.layout == W

                    ( blockArg, teardown, s4 ) =
                        if w32 then
                            stageCHeapValues slots s3

                        else
                            let
                                ( _, cbase, s4b ) =
                                    stageSlots slots s3
                            in
                            ( Il.Tmp (slotTmp cbase), Nothing, s4b )

                    ( rp, s5 ) =
                        freshTmp s4
                in
                -- The Mid route: Con through the Mid defun
                -- Rt.con (tag, args, n) — the allocation is
                -- Rt.allocVector (the Mid collector), so the ADT
                -- vector lands in the MID heap (no cross-heap
                -- edge).  The args base and n are boxed as number
                -- Values in fresh slots (the lean ABI passes
                -- POINTERS to Value slots, plus a count word).
                let
                    ( argsPtrSlot, sA ) =
                        freshSlot s5

                    ( nSlot, sB ) =
                        freshSlot sA

                    sC =
                        storeValueCell s.c.layout.tagNumber [ blockArg ] argsPtrSlot sB

                    sD =
                        storeValueCell s.c.layout.tagNumber [ Il.Con n ] nSlot sC
                in
                Ok
                    (emit
                        (Call (Just rp)
                            (closureRetClass s)
                            (Il.Sym ("q_" ++ mangle "Rt.con"))
                            [ ArgVal (Base L) (Il.Tmp (slotTmp tagSlot))
                            , ArgVal (Base L) (Il.Tmp (slotTmp argsPtrSlot))
                            , ArgVal (Base L) (Il.Tmp (slotTmp nSlot))
                            , ArgVal (Base W) (Il.Con 3)
                            ]
                        )
                        sD
                        |> storeCallResult s rp dest
                        |> tearDownCHeapValues teardown
                    )
            )


-- Tuples are the VM's right-nested cons chain (Mid.ToZinc Tup: `@p` = cons),
-- so `(a, b, c)` = cons(a, cons(b, c)).  Lowered here — rather than left
-- failing loudly — because a destructuring LET (in scope) is only parseable by
-- this compiler as a tuple/record/list pattern, and the tuple form is the
-- minimal route to a real LetDestruct-with-bindings fixture (records and
-- ListLit stay out of scope).  The tuple PATTERN is MCons + FstStep/SndStep —
-- the same Step/Match machinery the Case lowering already implements.
lowerTup : List Exp -> Int -> S -> Result String S
lowerTup es dest s =
    lowerVal (buildTuple es) dest s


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


-- ============================ AGGREGATES ============================
-- Records, tuples and lists all desugar to the VM's own prim sequences
-- (Mid.ToZinc's RecordLit/RecordGet/RecordUpdate/ListLit/Tup emission), so
-- representation parity is BY CONSTRUCTION: `cons`/`@p`/`emptylist`/`assoc`/
-- `snd` route through rt_prim, which runs the REAL VM primitive.  Every
-- element is lowered into a ROOTED frame slot before any later allocation
-- (lowerPrimApp -> lowerArgsToSlots -> rtPrimSlots), and the accumulator of
-- a right-nested cons chain is always the RESULT of an rt_prim call living in
-- a rooted slot, so a moving collection can never see an unrooted element or
-- a stale interior pointer mid-build (see ROOTING AUDIT in the report).


-- [a, b, c] = cons a (cons b (cons c nil)) — the VM's ListLit: start from
-- emptylist, cons each element in source order (right-nested).
buildList : List Exp -> Exp
buildList es =
    case es of
        x :: xs ->
            PrimApp { prim = "cons", args = [ x, buildList xs ] }

        [] ->
            PrimApp { prim = "emptylist", args = [ Lit (LNumber 0) ] }


-- {f=e1, g=e2} = cons (@p (sym f) e1) (cons (@p (sym g) e2) nil): an assoc
-- list in SOURCE order, the first field at the head.  `@p` = cons (prims.zig
-- primAtP), so a pair is (sym field . value); RecordGet then reads it with
-- assoc + snd.  This is EXACTLY Mid.ToZinc's RecordLit.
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


-- rec.f = snd (assoc (sym f) rec) — Mid.ToZinc's RecordGet.  assoc takes
-- (key, list) in pop order (args[0] is the first pop = key), returns the
-- first (field . value) pair whose car matches by NAME, or nil if absent —
-- snd of nil then faults exactly as the VM does.
buildRecordGet : Exp -> String -> Exp
buildRecordGet rec field =
    PrimApp
        { prim = "snd"
        , args =
            [ PrimApp { prim = "assoc", args = [ Lit (LSymbol field), rec ] } ]
        }


-- {base | f=e1, g=e2} prepends each (field . value) pair onto base in source
-- order (Mid.ToZinc RecordUpdate): the result is (g,e2) :: (f,e1) :: base, so
-- assoc's FIRST-occurrence search finds the new value and the domain is
-- preserved (the old field, if present, is merely shadowed — the type
-- checker forbids adding fields, and duplicate labels shadow the same way).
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


-- ============================ E: POSITIONAL RECORDS ============================
-- The corrected design (handoff osier-phase3-ea-plan, Variant B): a record is
-- tag 14 (ValTag `record`) with payload [data, len, names] — data = the n
-- field VALUES in canonical order; len = n; names = the address of a STATIC,
-- content-keyed array of `sym:<field>` DRefs (RawDataAddr).  Equality is over
-- VALUES only (len + Rt.vecEq), exactly Elm's order-insensitive `==`.  Every
-- access site tag-tests: tag 14 -> positional data[rank] (closed row) or
-- Rt.recGet/Rt.recUpd (open/absent/non-Var); tag 4 -> the old assoc/snd chain
-- (host-built records).  QBE_NOREC=1 restores the assoc-chain route everywhere
-- (the hatch must reproduce the 00cc7da corpus byte-for-byte).


-- The canonical field order: first-occurrence dedup (scoped labels keep the
-- assoc first-match semantics), then a stable sort by name.  The selfhost
-- subset has NO List.sort (Basics.compare is numeric-only in this lane), so the
-- order is an insertion sort over Prelude.compare (byte-lexicographic).
dedupFirst : List String -> List String
dedupFirst names =
    List.foldl (\n acc -> if List.member n acc then acc else acc ++ [ n ]) [] names


-- Byte-lexicographic string comparison, expressible in the selfhost subset:
-- String.toList + Char.toCode + integer `<` (Prelude.compare is NOT importable
-- into Lower — the real-elm build refuses to compile Prelude's own prim names).
compareCharLists : List Char -> List Char -> Order
compareCharLists xs ys =
    case ( xs, ys ) of
        ( [], [] ) ->
            EQ

        ( [], _ ) ->
            LT

        ( _, [] ) ->
            GT

        ( x :: xr, y :: yr ) ->
            let
                cx =
                    Char.toCode x

                cy =
                    Char.toCode y
            in
            if cx < cy then
                LT

            else if cx > cy then
                GT

            else
                compareCharLists xr yr


compareStrings : String -> String -> Order
compareStrings a b =
    compareCharLists (String.toList a) (String.toList b)


insertString : String -> List String -> List String
insertString x acc =
    case acc of
        [] ->
            [ x ]

        y :: rest ->
            case compareStrings x y of
                LT ->
                    x :: acc

                _ ->
                    y :: insertString x rest


sortStrings : List String -> List String
sortStrings names =
    List.foldl insertString [] names


canonicalNames : List String -> List String
canonicalNames names =
    sortStrings (dedupFirst names)


-- A record literal's canonical (name, value) pairs: first-occurrence dedup,
-- stable sort by name.
recordFields : List ( String, Exp ) -> List ( String, Exp )
recordFields setters =
    let
        dedup =
            List.foldl
                (\p acc ->
                    if List.any (\q -> Tuple.first q == Tuple.first p) acc then
                        acc

                    else
                        acc ++ [ p ]
                )
                []
                setters
    in
    sortByFirst dedup


sortByFirst : List ( String, Exp ) -> List ( String, Exp )
sortByFirst pairs =
    List.foldl insertPair [] pairs


insertPair : ( String, Exp ) -> List ( String, Exp ) -> List ( String, Exp )
insertPair p acc =
    case acc of
        [] ->
            [ p ]

        q :: rest ->
            case compareStrings (Tuple.first p) (Tuple.first q) of
                LT ->
                    p :: acc

                _ ->
                    q :: insertPair p rest


rankOf : String -> List String -> Maybe Int
rankOf field names =
    case List.indexedMap (\i n -> ( i, n )) names |> List.filter (\( _, n ) -> n == field) of
        ( i, _ ) :: _ ->
            Just i

        [] ->
            Nothing


-- The canonical sorted field names of a record subexpression, when it is a Var
-- whose binderId has a zonked TRecord with a CLOSED tail in the ENCLOSING
-- defun's per-binder table (Lower's S already carries table + binderKey).
-- Keyed by `binderKey`, not `defunKey` — the SAME key `typeOfBinder` reads: a
-- closure's params' types live in its enclosing defun's map, so a record read
-- in a closure body resolves there (a nested closure inside a closure has no
-- key, so it denies).  Anything else (absent binder, non-Var subexpression,
-- open-tail row) -> Nothing, i.e. the walk (recGet/recUpd), never the
-- positional arm.
closedRecordNames : S -> Exp -> Maybe (List String)
closedRecordNames s rec =
    Tuple.first (closedRecordNamesWhy s rec)


{-| `closedRecordNames` plus WHY: the second element is the route tag
`QBE_LOWCENSUS` counts (`recget_pos`, `recget_pos_duplabel`, or the `rg_*`
denial reason).  ONE ladder, so the measurement and the decision cannot drift —
the counters are the ladder's own answers, not a second reading of it.

The reasons, in the order the ladder asks them: `rg_nodefun` (the ENCLOSING
defun has no binder map at all — a unit with no checker record, or a closure
nested inside another closure, whose enclosing key is ""),
`rg_absent` (the map exists but is `BindersAbsent`), `rg_notmap` (the binder id
is not in it), `rg_notrec` (its type is not a `TRecord`), `rg_opentail` (a
`TRecord` with an open tail — a polymorphic row, never a positional vector),
`rg_nonvar` (the base is not a `Var`), and `rg_nofield` (closed row, field
absent — raised by the CALLER, which is where the field is known).
-}
closedRecordNamesWhy : S -> Exp -> ( Maybe (List String), String )
closedRecordNamesWhy s rec =
    case rec of
        Var id ->
            case Dict.get s.c.binderKey s.c.table of
                Nothing ->
                    ( Nothing, "rg_nodefun" )

                Just entry ->
                    case entry.binders of
                        QbeTypes.BindersAbsent ->
                            ( Nothing, "rg_absent" )

                        QbeTypes.Binders binderMap ->
                            case Dict.get id binderMap of
                                Nothing ->
                                    ( Nothing, "rg_notmap" )

                                Just ty ->
                                    case ty of
                                        Rep.TRecord row ->
                                            case row.tail of
                                                Rep.REmpty ->
                                                    let
                                                        rawNames =
                                                            List.map (\f -> Rep.labelName (Tuple.first f)) row.fields
                                                    in
                                                    ( Just (canonicalNames rawNames)
                                                    , if List.length rawNames /= List.length (dedupFirst rawNames) then
                                                        "recget_pos_duplabel"

                                                      else
                                                        "recget_pos"
                                                    )

                                                Rep.RVar _ ->
                                                    ( Nothing, "rg_opentail" )

                                        _ ->
                                            ( Nothing, "rg_notrec" )

        _ ->
            ( Nothing, "rg_nonvar" )


{-| UNIT B item 3: the `(rank, field-type)` of a record field read, for a
closed-tail, DUPLICATE-LABEL-FREE `TRecord` Var in the binder map.  `Nothing` —
the walk or the ordinary boxed read, never a raw positional read — for an
absent binder, a non-Var base, an open-tail row, a duplicate-label row (whose
value is an assoc CHAIN, not a positional vector, even under E), or a field not
in the row.  Keyed by `binderKey` (not `defunKey`), so a closure's record base
resolves against its ENCLOSING defun's binder map.
-}
closedRecordField : S -> Exp -> String -> Maybe ( Int, Rep.Type )
closedRecordField s rec field =
    case rec of
        Var id ->
            typeOfBinder s id
                |> Maybe.andThen
                    (\ty ->
                        case ty of
                            Rep.TRecord row ->
                                case row.tail of
                                    Rep.REmpty ->
                                        let
                                            names =
                                                List.map (\f -> Rep.labelName (Tuple.first f)) row.fields
                                        in
                                        if List.length names /= List.length (dedupFirst names) then
                                            -- duplicate labels -> a scoped-label
                                            -- chain, never a positional vector.
                                            Nothing

                                        else
                                            case List.filter (\( n, _ ) -> Rep.labelName n == field) row.fields of
                                                ( _, ft ) :: _ ->
                                                    rankOf field (canonicalNames names)
                                                        |> Maybe.map (\r -> ( r, ft ))

                                                [] ->
                                                    Nothing

                                    _ ->
                                        Nothing

                            _ ->
                                Nothing
                    )

        _ ->
            Nothing


{-| The field TYPE only (drop the rank).
-}
closedRecordFieldType : S -> Exp -> String -> Maybe Rep.Type
closedRecordFieldType s rec field =
    Maybe.map Tuple.second (closedRecordField s rec field)


{-| `tagis(value, tag)` as a BOXED BOOLEAN, for `If`/`falsyJump`.

THE `tag` ARGUMENT IS A VALTAG, AND THE CALLER MUST PASS THE MODULE CONSTANT
(perf word-arm-records R3).  `RawTagIs`'s `tag` is dispatched by `wordTagShape`,
which is keyed on VALTAGS — and on the word arm the `ValLayout` INSTANCE's
`tag*` fields are the WORD ENCODINGS, where every heap code collapses to
`heapPtrTag` (1).  Passing `layout.tagRecord` therefore asks "is this a STRING"
on the word arm: the same meaning drift that produced the poisoned record in R2.
The val arm's instance fields ARE the valtags, so passing the constants changes
nothing there — the val emit is byte-identical (the corpus is the proof).

The BOXED-BOOLEAN tag is a valtag too (`wordTagShape tagBoolean` answers the two
word immediates), so it is spelled as the constant for the same reason.
-}
boxTagIs : RtLayout.ValLayout -> Exp -> Int -> Exp
boxTagIs layout value tag =
    Unsafe (RawMkValue { tag = RtLayout.tagBoolean, words = [ Unsafe (RawTagIs { value = value, tag = tag }) ] })


-- The shared access body: tag 14 -> positional (Just rank) or recGet walk;
-- tag 4 -> assoc/snd chain; else (defensive) -> recGet walk.  `recB` is the
-- binder the record subexpression was bound to (evaluated ONCE).
recordAccessBody : RtLayout.ValLayout -> Binder -> Maybe Int -> String -> Exp
recordAccessBody layout recB rank field =
    let
        recV =
            Var recB.id

        -- THE ELEMENT BASE, NOT PAYLOAD WORD 0 (perf word-arm-area3rt).  This is
        -- the ONE seat where the compiler itself spelled the val arm's
        -- "vector -> separate array" idiom instead of the runtime's text, so the
        -- runtime-wide rewrite could not reach it: on the word arm payload word 0
        -- of a record is element 0, and using it as an array base reads the
        -- wrong object.  `RawVecBody` is the same emit on the val arm (that is
        -- what the node IS), so the val arm's .ssa does not move.
        positional =
            Unsafe (RawVecLoad { vec = Unsafe (RawVecBody { value = recV }), index = Lit (LNumber (Maybe.withDefault 0 rank)) })

        walk =
            PrimApp { prim = "recGet", args = [ recV, Lit (LSymbol field) ] }

        chain =
            PrimApp { prim = "snd", args = [ PrimApp { prim = "assoc", args = [ Lit (LSymbol field), recV ] } ] }
    in
    If
        { cond = boxTagIs layout recV RtLayout.tagRecord
        , thenBranch = Maybe.withDefault walk (Maybe.map (\_ -> positional) rank)
        , elseBranch =
            If
                { cond = boxTagIs layout recV RtLayout.tagCons
                , thenBranch = chain
                , elseBranch = walk
                , falseLabel = "r4"
                , endLabel = "rg4"
                }
        , falseLabel = "r14"
        , endLabel = "rg"
        }


-- Bind the record subexpression ONCE, then the access body (its evaluation can
-- allocate; the Let slot roots it across the tag test and both arms).
recordAccessExp : RtLayout.ValLayout -> Binder -> Exp -> Maybe Int -> String -> Exp
recordAccessExp layout recB rec rank field =
    Let { binders = [ LetBind { binder = recB, value = rec } ], body = recordAccessBody layout recB rank field }


lowerRecordLit : List ( String, Exp ) -> Int -> S -> Result String S
lowerRecordLit setters dest s =
    if s.c.rec then
        lowerRecordLitPos setters dest s

    else
        lowerVal (buildRecord setters) dest s


hasDuplicateLabels : List ( String, Exp ) -> Bool
hasDuplicateLabels setters =
    let
        names =
            List.map Tuple.first setters
    in
    List.length names /= List.length (dedupFirst names)


lowerRecordLitPos : List ( String, Exp ) -> Int -> S -> Result String S
lowerRecordLitPos setters dest s =
    if hasDuplicateLabels setters then
        -- scoped labels ({ x = 1, x = 2 }): the positional vector holds ONE
        -- value per name and cannot represent the duplicate, so keep the
        -- assoc-chain route (Record.remove's removeFieldImpl needs the chain).
        lowerVal (buildRecord setters) dest s

    else
        case recordFields setters of
            [] ->
                -- {} stays the old emptylist route (nil) — avoids allocArray(Value, 0).
                lowerVal (PrimApp { prim = "emptylist", args = [ Lit (LNumber 0) ] }) dest s

            fields ->
                let
                    n =
                        List.length fields

                    names =
                        List.map Tuple.first fields
                in
                -- All values FIRST (their lowering can allocate), THEN the data
                -- array, then alloc-free stores + wrap — the data temp stays valid
                -- because nothing between the alloc and the wrap can move the heap.
                lowerArgsToSlots (List.map Tuple.second fields) s
                    |> Result.andThen
                        (\( slots, s1 ) ->
                            let
                                -- All field values are in slots FIRST (their lowering
                                -- can allocate), THEN the data array, then alloc-free
                                -- stores + wrap — the data temp stays valid because
                                -- nothing between the alloc and the wrap moves the
                                -- heap.  The data array allocates through the
                                -- Mid seat Rt.allocVector (no cross-heap edge);
                                -- rt_vec_alloc is no longer emitted by anything.
                                --
                                -- THE WORD ARM ALLOCATES A DIFFERENT OBJECT (perf
                                -- word-arm-records R2): ONE code-14 block whose body
                                -- is `[data_0 .. data_{n-1} | namesBase]`, so the
                                -- seat is `Rt.allocRecord` — which adds the names
                                -- word to the count itself (`n + 1`), because that
                                -- `+ 1` is the layout and no call site may be able
                                -- to disagree with it.
                                ( dataArg, s2 ) =
                                    midGcAllocSeat
                                        (if wordArm s then "Rt.allocRecord" else "Rt.allocVector")
                                        (Il.Con n)
                                        s1

                                -- The store goes to the PLAIN Mid seat
                                -- (Rt.vecStorePlain, zighost Z2): the data array
                                -- was allocated one statement ago, so it cannot
                                -- be an old block and there is nothing to
                                -- remember — the plain store IS the whole
                                -- contract (the barrier would be a wasted
                                -- region load per field).
                                --
                                -- (VAL-REMOVAL V1/U1c-3b) TRUE AT 8 BYTES, NOT
                                -- AT 4, AND THE DIFFERENCE IS MEASURED, not
                                -- argued: `Rt.allocRecord`'s nursery path only
                                -- takes requests that FIT the nursery, and a
                                -- bigger one falls through to gcAlloc's OLD path
                                -- — at w32 a seat probe answered OLD for
                                -- `allocRecord(400000)` under
                                -- QBE_MIDGC_YOUNG_MB=1, and the record-literal
                                -- count is the literal's field count, so the
                                -- premise "one statement ago, so it is young" is
                                -- a bound on the PROGRAM, not a property of the
                                -- allocator.  An old record holding young Values
                                -- and stored through the plain seat is never
                                -- recorded, so the scavenge reclaims its fields
                                -- (the unbarriered old->young store).  At 4
                                -- bytes the seat is the BARRIER the runtime's own
                                -- record builders already use (`Rt.recUpd`/
                                -- `recAppend` store through `vecstore`, i.e.
                                -- this same pair); 8 bytes keeps the plain seat,
                                -- and the w64 emit does not move.
                                storeSym =
                                    if s.c.midGcYoung && s.c.layout.valSizeBytes == 4 then
                                        Il.Sym ("q_" ++ mangle "Rt.vecStoreYoung")

                                    else
                                        Il.Sym ("q_" ++ mangle "Rt.vecStorePlain")

                                s3 =
                                    List.foldl
                                        (\( i, slot ) st ->
                                            emit
                                                (Call Nothing (Base W) storeSym
                                                    [ ArgVal (Base L) dataArg
                                                    , ArgVal (Base W) (Il.Con i)
                                                    , ArgVal (Base L) (Il.Tmp (slotTmp slot))
                                                    ]
                                                )
                                                st
                                        )
                                        s2
                                        (List.indexedMap (\i slot -> ( i, slot )) slots)
                            in
                            rawWordArg (Unsafe (RawDataAddr names)) s3
                                |> Result.andThen
                                    (\( namesArg, s4 ) ->
                                        if wordArm s then
                                            -- THE NAMES WORD, at body index `n`: a
                                            -- RAW store of the static names-array
                                            -- address (NOT a value store — the
                                            -- word is a pointer the collector
                                            -- skips, not a Value).  The address
                                            -- is `elemAddr`, i.e. the layout's own
                                            -- stride, never a hand-spelled `+8n`.
                                            let
                                                ( aT, s5 ) =
                                                    elemAddr dataArg (Il.Con n) s4

                                                s6 =
                                                    emitValueStore namesArg (Il.Tmp aT) s5
                                            in
                                            -- the slot holds the TAGGED BODY: the
                                            -- one-word heap arm of `storeWordCell`
                                            -- ("the caller has already allocated
                                            -- the body"), so the tag has ONE writer
                                            -- on this arm too.
                                            --
                                            -- THE CODE IS THE MODULE CONSTANT, NOT
                                            -- `s.layout.tagRecord`: on the word arm
                                            -- the instance's `tag*` fields are the
                                            -- WORD ENCODINGS (every heap code is
                                            -- `heapPtrTag` = 1), so the instance
                                            -- field would name the STRING code here.
                                            -- MEASURED: that exact slip took the
                                            -- string branch, refused, and the
                                            -- poison-on-error path in
                                            -- `storeValueCell` emitted `...111`.
                                            storeWordCell RtLayout.tagRecord [ dataArg ] dest s6

                                        else
                                            Ok (storeValueCell s.c.layout.tagRecord [ dataArg, Il.Con n, namesArg ] dest s4)
                                    )
                        )


{-| A record READ.  `QBE_LOWCENSUS` counts every call (the denominator) and
which route the read takes: `recget_pos` (the positional `RawVecLoad`),
`recget_pos_duplabel` (positional on a row whose labels COLLIDE — the value at
runtime may still be an assoc chain, which the emitted tag test decides), or
one of the `rg_*` denial reasons below.  The reason is `closedRecordNamesWhy`'s
own answer, i.e. the ladder that DECIDES the route, so the counter cannot drift
from the decision.
-}
lowerRecordGet : Exp -> String -> Int -> S -> Result String S
lowerRecordGet rec field dest s =
    let
        s1 =
            (setCensus (bump "recget_total" s.c.census ) s)
    in
    if s1.c.rec then
        let
            ( namesM, why ) =
                closedRecordNamesWhy s1 rec

            rank =
                rankOf field (Maybe.withDefault [] namesM)

            route =
                case namesM of
                    Just _ ->
                        if rank == Nothing then
                            "rg_nofield"

                        else
                            why

                    Nothing ->
                        why

            c1 =
                bump route s1.c.census

            c2 =
                if route == "recget_pos" || route == "recget_pos_duplabel" then
                    c1

                else
                    bump "recget_assoc" c1

            c3 =
                if route == "rg_nonvar" then
                    bump ("rg_nonvar_" ++ nonVarShape rec) c2

                else
                    c2

            ( recB, s0 ) =
                freshBinder (setCensus (c3 ) s1)
        in
        lowerVal (recordAccessExp s0.c.layout recB rec rank field) dest s0

    else
        lowerVal (buildRecordGet rec field) dest
            (setCensus (bump "rg_norec" (bump "recget_assoc" s1.c.census) ) s1)


{-| The base-shape sub-count of `rg_nonvar`: WHICH non-Var expression the record
subexpression is.  A `Var` never reaches it (that is the route's own name).
-}
nonVarShape : Exp -> String
nonVarShape exp =
    case exp of
        App _ ->
            "app"

        RecordGet _ _ ->
            "recget"

        Case _ ->
            "case"

        Let _ ->
            "let"

        If _ ->
            "if"

        PrimApp _ ->
            "primapp"

        Lit _ ->
            "lit"

        _ ->
            "other"


-- recInsert applied once per update, left to right (the walk form; no
-- positional copy — recInsert handles BOTH `=` update and `<-` insertion:
-- find-and-overwrite when present, append when absent).
applyUpdates : Exp -> List ( String, Exp ) -> Exp
applyUpdates base updates =
    List.foldl (\( f, e ) acc -> PrimApp { prim = "recInsert", args = [ acc, Lit (LSymbol f), e ] }) base updates


-- The update's walk form: tag 14 -> recUpd fold; tag 4 -> the old chain
-- prepend (host-built base); else -> recUpd fold (defensive).
recordUpdateWalkExp : RtLayout.ValLayout -> Binder -> Exp -> List ( String, Exp ) -> Exp
recordUpdateWalkExp layout baseB base updates =
    let
        baseV =
            Var baseB.id

        walk =
            applyUpdates baseV updates

        chain =
            buildRecordUpdate { base = baseV, updates = updates }
    in
    Let
        { binders = [ LetBind { binder = baseB, value = base } ]
        , body =
            If
                { cond = boxTagIs layout baseV RtLayout.tagRecord
                , thenBranch = walk
                , elseBranch =
                    If
                        { cond = boxTagIs layout baseV RtLayout.tagCons
                        , thenBranch = chain
                        , elseBranch = walk
                        , falseLabel = "u4"
                        , endLabel = "ug4"
                        }
                , falseLabel = "u14"
                , endLabel = "ug"
                }
        }


-- The update's positional form (closed+Var): 1 alloc + one store per canonical
-- field (the update's pre-lowered slot, or a copy of base.data[rank]) + wrap,
-- reusing base's names pointer.  Direct IL so the update VALUES lower BEFORE
-- the data array allocates (their lowering can allocate; the data temp is only
-- live across alloc-free stores).
--
-- THE TAG TEST IS A SEAT, NOT A SITE (perf word-arm-records R4): `recordTagBranch`
-- below opens both of this function's tag-test blocks (record vs cons), so the
-- two cannot drift from each other or from a `case`'s `lowerTagMatch`.
recordTagBranch : Int -> String -> String -> Int -> S -> Result String S
recordTagBranch slot yesLbl noLbl tag s =
    if wordArm s then
        -- The valtag names a GC-header KIND here, and every heap object carries
        -- the SAME `...001` pointer tag, so `wordTagIs` (which `wordTagShape`
        -- dispatches) is the only correct reader — and it DIES by name on a
        -- header code 0, i.e. a val-arm block, rather than answering "not the
        -- code you asked for".
        wordTagIs (Il.Tmp (slotTmp slot)) tag s
            |> Result.map (\( flag, s1 ) -> closeBlock (Jnz flag yesLbl noLbl) s1)

    else
        let
            ( tagT, s1 ) =
                freshTmp s

            ( isT, s2 ) =
                freshTmp s1
        in
        Ok
            (s2
                |> emit (Load (Just tagT) W LoadW (Il.Tmp (slotTmp slot)))
                |> emit (Cmp (Just isT) W Ceq (Il.Tmp tagT) (Il.Con tag))
                |> closeBlock (Jnz (Il.Tmp isT) yesLbl noLbl)
            )


lowerRecordUpdateClosed : Binder -> List String -> List String -> List ( String, Binder ) -> Int -> S -> Result String S
lowerRecordUpdateClosed baseB baseNames resultNames updPairs dest s =
    let
        n =
            List.length resultNames

        baseV =
            Var baseB.id

        baseRankOf : String -> Maybe Int
        baseRankOf f =
            rankOf f baseNames

        slotFor : String -> Maybe Int
        slotFor f =
            case List.filter (\( uf, _ ) -> uf == f) updPairs of
                ( _, b ) :: _ ->
                    -- the update value's ROOTED slot (updB.id was mapped to it
                    -- in lowerRecordUpdate); NOT b.id itself, which is a
                    -- negative synthetic binder id.
                    Dict.get b.id s.c.binderSlots

                [] ->
                    Nothing

        ( baseSlot, s1 ) =
            freshSlot s
    in
    let* s2 = lowerVal baseV baseSlot s1 in
    let
        ( recLbl, s3 ) =
            freshLbl "updrec" s2

        ( notRecLbl, s4 ) =
            freshLbl "updchain" s3

        ( joinLbl, s5 ) =
            freshLbl "updjoin" s4
    in
    let* s6 = recordTagBranch baseSlot recLbl notRecLbl RtLayout.tagRecord s5 in
    let
        -- tag-14 arm: allocate, copy/store, wrap.  The
        -- update values were pre-lowered into rooted
        -- slots, so the data array allocates AFTER them
        -- (same load-bearing order as lowerRecordLitPos).
        --
        -- THE SEAT IS THE ARM'S (perf word-arm-records
        -- R4): the word arm builds the SAME one-block
        -- record a literal build does, so it allocates
        -- `Rt.allocRecord(n)` — whose `+ 1` IS the names
        -- word, in the seat and in its name — and NOT
        -- `Rt.allocVector(n)`, which is a word short and
        -- would put the names store past the block.
        ( ndArg, s7 ) =
            midGcAllocSeat
                (if wordArm s6 then
                    "Rt.allocRecord"

                 else
                    "Rt.allocVector"
                )
                (Il.Con n)
                (startBlock recLbl s6)

        -- The plain store seat (see lowerRecordLitPos — and its U1c-3b note:
        -- at 4 bytes this is the BARRIER, because allocRecord can land in OLD
        -- space when the block is bigger than the nursery).
        storeSym =
            if s.c.midGcYoung && s.c.layout.valSizeBytes == 4 then
                Il.Sym ("q_" ++ mangle "Rt.vecStoreYoung")

            else
                Il.Sym ("q_" ++ mangle "Rt.vecStorePlain")

        storeOne : Int -> String -> S -> Result String S
        storeOne rank name st =
            case slotFor name of
                Just uslot ->
                    Ok
                        (emit
                            (Call Nothing (Base W) storeSym
                                [ ArgVal (Base L) ndArg
                                , ArgVal (Base W) (Il.Con rank)
                                , ArgVal (Base L) (Il.Tmp (slotTmp uslot))
                                ]
                            )
                            st
                        )

                Nothing ->
                    -- copy base's value for this field:
                    -- read base.data[baseRankOf name]
                    -- (the base's data array is in the
                    -- BASE's canonical order, which
                    -- differs from the RESULT's when
                    -- `<-` inserted a field).
                    case baseRankOf name of
                        Nothing ->
                            Err ("qbe: record update field " ++ name ++ " is absent from a closed base row (corrupt Mid tree)")

                        Just brank ->
                            if wordArm st then
                                -- THE WORD ARM HAS NO
                                -- PAYLOAD INDIRECTION
                                -- AND NO 40-BYTE STRIDE
                                -- (perf word-arm-records
                                -- R4).  The value word
                                -- IS the body, so the
                                -- field is
                                -- `elemAddr body brank`:
                                -- the layout's own
                                -- stride through the
                                -- SHARED accessors, no
                                -- hand-spelled `+ 8`
                                -- (which is the next
                                -- FRAME SLOT here) and
                                -- no `* valSizeBytes`.
                                let
                                    ( dataArg, st1 ) =
                                        fieldBase 0 baseSlot st

                                    ( elemT, st2 ) =
                                        elemAddr dataArg (Il.Con brank) st1
                                in
                                Ok
                                    (emit
                                        (Call Nothing (Base W) storeSym
                                            [ ArgVal (Base L) ndArg
                                            , ArgVal (Base W) (Il.Con rank)
                                            , ArgVal (Base L) (Il.Tmp elemT)
                                            ]
                                        )
                                        st2
                                    )

                            else
                                let
                                    ( dataT, st1 ) =
                                        freshTmp st

                                    ( p8T, st2 ) =
                                        freshTmp st1

                                    ( elemT, st3 ) =
                                        freshTmp st2
                                in
                                Ok
                                    (st3
                                        |> emit (Bin (Just p8T) L Add (Il.Tmp (slotTmp baseSlot)) (Il.Con 8))
                                        |> emit (Load (Just dataT) L LoadL (Il.Tmp p8T))
                                        |> emit (Bin (Just elemT) L Add (Il.Tmp dataT) (Il.Con (s.c.layout.valSizeBytes * brank)))
                                        |> emit
                                            (Call Nothing (Base W) storeSym
                                                [ ArgVal (Base L) ndArg
                                                , ArgVal (Base W) (Il.Con rank)
                                                , ArgVal (Base L) (Il.Tmp elemT)
                                                ]
                                            )
                                    )

        wrap : S -> Result String S
        wrap st =
            -- The result's names array is content-keyed
            -- on the RESULT field set (base ++
            -- `<-`-inserted fields), NOT the base's — an
            -- insertion extends the row.
            rawWordArg (Unsafe (RawDataAddr resultNames)) st
                |> Result.andThen
                    (\( namesArg, st1 ) ->
                        if wordArm st1 then
                            -- THE ONE-BLOCK BUILD (perf
                            -- word-arm-records R4): the
                            -- names blob's address is a
                            -- RAW body word at index `n`
                            -- (a pointer the collector
                            -- skips, not a Value), and
                            -- the slot holds the TAGGED
                            -- BODY through the cell
                            -- writer's one-word arm —
                            -- the same two statements
                            -- lowerRecordLitPos makes.
                            let
                                ( aT, st2 ) =
                                    elemAddr ndArg (Il.Con n) st1
                            in
                            storeWordCell RtLayout.tagRecord [ ndArg ] dest (emitValueStore namesArg (Il.Tmp aT) st2)
                                |> Result.map (jumpTo joinLbl)

                        else
                            Ok
                                (storeValueCell s.c.layout.tagRecord [ ndArg, Il.Con n, namesArg ] dest st1
                                    |> jumpTo joinLbl
                                )
                    )
    in
    let*
        sRec =
            List.foldl
                (\( rank, name ) acc -> Result.andThen (storeOne rank name) acc)
                (Ok s7)
                (List.indexedMap (\rank name -> ( rank, name )) resultNames)
                |> Result.andThen wrap
    in
    -- not-rec arm: tag 4 -> chain prepend;
    -- else -> recUpd walk.
    let
        ( chainLbl, s8 ) =
            freshLbl "updassoc" sRec

        ( walkLbl, s9 ) =
            freshLbl "updwalk" s8

        chain =
            buildRecordUpdate { base = baseV, updates = List.map (\( f, b ) -> ( f, Var b.id )) updPairs }

        walk =
            applyUpdates baseV (List.map (\( f, b ) -> ( f, Var b.id )) updPairs)
    in
    let* s10 = recordTagBranch baseSlot chainLbl walkLbl RtLayout.tagCons (startBlock notRecLbl s9) in
    let*
        s11 =
            lowerVal chain dest (startBlock chainLbl s10)
                |> Result.map (jumpTo joinLbl)
    in
    lowerVal walk dest (startBlock walkLbl s11)
        |> Result.map (\s12 -> startBlock joinLbl (jumpTo joinLbl s12))


lowerRecordUpdate : { base : Exp, updates : List ( String, Exp ) } -> Int -> S -> Result String S
lowerRecordUpdate update dest s =
    if s.c.rec then
        case closedRecordNames s update.base of
            Just baseNames ->
                -- pre-lower base and the update values into rooted slots, bind
                -- them, then the positional (closed) form.  The RESULT's field
                -- set is the base's row UNION the updates (a `<-` insertion
                -- ADDS fields), canonicalized.
                let
                    resultNames =
                        canonicalNames (baseNames ++ List.map Tuple.first update.updates)

                    ( baseSlot, s0 ) =
                        freshSlot s

                    ( baseB, s1 ) =
                        freshBinder s0
                in
                let* s2 = lowerVal update.base baseSlot s1 in
                lowerArgsToSlots (List.map Tuple.second update.updates) s2
                    |> Result.andThen
                        (\( updSlots, s3 ) ->
                            let
                                ( updBs, s4 ) =
                                    freshBinders (List.length updSlots) s3

                                updPairs =
                                    List.map2 (\( f, _ ) b -> ( f, b )) update.updates updBs

                                s5 =
                                    List.foldl
                                        (\( b, slot ) st -> (setBinderSlots (Dict.insert b.id slot st.c.binderSlots ) st))
                                        (setBinderSlots (Dict.insert baseB.id baseSlot s4.c.binderSlots ) s4)
                                        (List.map2 (\b slot -> ( b, slot )) updBs updSlots)
                            in
                            lowerRecordUpdateClosed baseB baseNames resultNames updPairs dest s5
                        )

            Nothing ->
                let
                    ( baseB, s0 ) =
                        freshBinder s
                in
                lowerVal (recordUpdateWalkExp s0.c.layout baseB update.base update.updates) dest s0

    else
        lowerVal (buildRecordUpdate update) dest s


-- ============================ PRIMAPPS ============================
-- Inline: the VM's own semantics, transcribed from prims.zig —
--   + - *  : NO tag guard; float promotion when EITHER side is .float;
--             i64 WRAPPING arithmetic otherwise (primAdd/Sub/Mul).
--   < <= > >= : both numeric AND neither float -> i64 compare; anything
--             else -> False (primLt/Le/Gt/Ge).
--   =       : both number -> payload compare; else rt_prim (primEq's
--             tag-pairwise string/symbol/bool/nil/deep paths).
-- Every non-fast path (and every other prim name) goes to rt_prim, which
-- runs the VM's REAL primitive — so the slow path is exact by construction.


lowerPrimApp : { prim : String, args : List Exp } -> Int -> S -> Result String S
lowerPrimApp app dest s =
    -- THE INLINE FAST PATHS ARE A VAL-ARM SHAPE (perf word-arm-arith).
    --
    -- `lowerArith`/`lowerCompare`/`lowerNumEq` end in a GENERIC tail that emits
    -- the 40-byte Value directly — the tag word at `slot + 0`, the payload at
    -- `slot + 8` — and each is gated on an operand TYPE, never on the arm.  So
    -- under the word arm each of the three SKIPS that tail and calls the
    -- runtime through `rtPrimSlots` instead, which is the SAME ground the
    -- AGGREGATE prims are admitted on: `Rt.+`/`-`/`*`/`/`/`<`/`=` read their
    -- operands through the layout-derived accessors (`payload`, `payload32`,
    -- `mknum`, `tagis`), so they are arm-clean BY CONSTRUCTION rather than by a
    -- site sweep.
    --
    -- THE FORK LIVES INSIDE EACH OF THE THREE, NOT HERE, and that is
    -- deliberate: `lowerCompare`'s PROVEN-STRING branch must still be ENTERED
    -- under the word arm — it is where the byte-lexicographic loop LIVES, and
    -- (VR3d) where it now lowers that loop with the arm's own readers instead
    -- of refusing.  Gating the whole call here instead SKIPPED that branch,
    -- which at VR3b was the refusal becoming unreachable and the word arm
    -- printing `0` for `"a" < "b"` — MEASURED, in that unit's first cut.
    --
    -- THIS IS A CLASSIFICATION, NOT A NEW MECHANISM, and that is MEASURED:
    -- `2 ^ 3` and `7 // 2` already built, linked and ran correctly under
    -- `QBE_VALREP=word` before this unit, because `pow` and `/` have no inline
    -- arm at all and so already took this route.  What was missing was only the
    -- three forks.
    --
    -- `f/` KEEPS its inline branch and is NOT routed: it is float-only, and
    -- under the word arm it is refused by name (AREA 5, `wordArmPrimUnported`)
    -- with `isFloatExp` already denying, so the branch is unreachable there
    -- rather than silently taken.
    if List.length app.args == 2 && List.member app.prim [ "+", "-", "*" ] then
        lowerArith app.prim app.args dest s

    else if List.length app.args == 2 && app.prim == "f/" && List.all (isFloatExp s) app.args then
        -- S4f: Elm's `/` (prim `f/`) on two PROVEN Floats is QBE's `divd`.
        -- THIS IS A SEPARATE BRANCH ON PURPOSE: `f/` must NOT be routed
        -- through `lowerArith`, whose inline's integer arm assumes `+ - *`.
        -- MEASURED, on the first cut that did route it: `7 / 2` (integer
        -- TOKENS at type Float) took that arm and answered 3 where the VM's
        -- primFdiv promotes and answers 3.5, and `1 / 0` — which is Infinity
        -- in the VM — hit an i64 `div` and died with SIGFPE (no output).  A
        -- non-float operand pair therefore keeps the ordinary `rt_prim` route
        -- below, where primFdiv does the promotion.
        rawFloatBin Div (first app.args) (second app.args) s
            |> Result.map (\( r, s1 ) -> reboxFloat dest r s1)

    else if List.length app.args == 2 && List.member app.prim [ "<", "<=", ">", ">=" ] then
        lowerCompare (cmpOp app.prim) app.args dest s

    else if List.length app.args == 2 && app.prim == "=" then
        lowerNumEq "cmp_eq" app.args dest s

    else
        lowerArgsToSlots app.args s
            |> Result.andThen (\( slots, s1 ) -> rtPrimSlots app.prim slots dest s1)


{-| The census key for a comparison operator class.  `=`/`/=` do not come
through here (they are `lowerNumEq`'s, which passes "cmp_eq"/"cmp_ne").
-}
cmpCensusTag : CmpOp -> String
cmpCensusTag op =
    case op of
        Cslt ->
            "cmp_lt"

        Csle ->
            "cmp_le"

        Csgt ->
            "cmp_gt"

        Csge ->
            "cmp_ge"

        -- The FLOAT classes never reach this function (they are `floatCmpOp`'s
        -- operands, inside the proven-Float branch); they are mapped anyway so
        -- the census key is total rather than a crash waiting for a caller.
        Ceq ->
            "cmp_eq"

        Cne ->
            "cmp_ne"

        Ceqd ->
            "cmp_eq"

        Cned ->
            "cmp_ne"

        Cltd ->
            "cmp_lt"

        Cled ->
            "cmp_le"

        Cgtd ->
            "cmp_gt"

        Cged ->
            "cmp_ge"


cmpOp : String -> CmpOp
cmpOp prim =
    case prim of
        "<" ->
            Cslt

        "<=" ->
            Csle

        ">" ->
            Csgt

        _ ->
            Csge


{-| The census key for an arith prim: `+ - *` only (lowerPrimApp gates it).
-}
arithPrimTag : String -> String
arithPrimTag prim =
    case prim of
        "+" ->
            "plus"

        "-" ->
            "minus"

        _ ->
            "mul"


arithOp : String -> BinOp
arithOp prim =
    case prim of
        "+" ->
            Add

        "-" ->
            Sub

        _ ->
            -- `+ - *` only: every caller is inside `lowerArith`, which
            -- `lowerPrimApp` gates to that set.  `Div` — the float division —
            -- is built directly in `lowerPrimApp`'s `f/` branch instead,
            -- because `lowerArith`'s inline integer arm is only correct for
            -- `+ - *`.
            Mul


lowerArgs2 : List Exp -> S -> Result String ( Int, Int, S )
lowerArgs2 args s =
    let
        ( a1, s1 ) =
            freshSlot s

        ( a2, s2 ) =
            freshSlot s1
    in
    -- PrimApp args are in POP order: args[0] is the VM's first pop = lhs.
    let* s3 = lowerVal (first args) a1 s2 in
    lowerVal (second args) a2 s3
        |> Result.map (\s4 -> ( a1, a2, s4 ))


first : List Exp -> Exp
first list =
    case list of
        x :: _ ->
            x

        [] ->
            Lit (LNumber 0)


second : List Exp -> Exp
second list =
    case list of
        _ :: y :: _ ->
            y

        _ ->
            Lit (LNumber 0)


lowerArith : String -> List Exp -> Int -> S -> Result String S
lowerArith prim args dest s0 =
    let
        -- QBE_LOWCENSUS: the arith DENOMINATOR.  Bumped here, before any
        -- branch, so every `+ - *` site counts exactly once whatever route it
        -- takes; the branches below add the split.
        s =
            (setCensus (bump "arith_total" s0.c.census ) s0)
    in
    -- DOMAIN: `+ - *` only (`lowerPrimApp` gates it, and the else-branch below
    -- — its integer arm — is only correct for those).  `f/` has its OWN branch
    -- there for exactly that reason.
    --
    -- S4f: both operands PROVEN Float -> the native f64 op (`Bin dst D op`
    -- prints `%r =d add`/`sub`/`mul`, i.e. QBE's addd/subd/muld), with neither
    -- the tag test nor the `rt_prim` call emitted.  The VM's primAdd/Sub/Mul
    -- take the f64 arm as soon as ONE operand is a Float, so with both
    -- operands proven `tagFloat` this is the same arithmetic the fast path
    -- used to reach through a call.
    if List.length args == 2 && List.all (isFloatExp s) args then
        rawFloatBin (arithOp prim) (first args) (second args) s
            |> Result.map (\( r, s1 ) -> reboxFloat dest r (setCensus (bump "arith_fast_float" s1.c.census ) s1))

    else if List.length args == 2 && List.all (isIntExp s) args then
        -- S4: both operands PROVEN Int -> the native i64 op, with neither the tag
        -- test nor the `rt_prim` fallback emitted at all.  The VM's primAdd/Sub/Mul
        -- take the i64 wrapping path exactly when neither operand is a Float, so
        -- this is the same semantics minus the runtime test.  Any other operand
        -- pair (a Float anywhere, an unknown type, a non-2-ary app) keeps the whole
        -- existing shape.
        rawIntBin (arithOp prim) (first args) (second args) s
            |> Result.andThen (\( r, s1 ) -> reboxArg dest r (setCensus (bump "arith_fast_int" s1.c.census ) s1))

    else if List.length args == 2 && List.all (isIntWExp s) args then
        -- S4-w U3: BOTH OPERANDS PROVEN INT ON THE WORD ARM -> the raw i64 op,
        -- then ONE rebox at the value boundary through `storeWordCell
        -- tagNumber` (whose fixnum arm IS `mknum`: `w << 3 >> 3 == w`, and the
        -- failure branch is the `Rt.boxInt` seat).  That round trip is the ONE
        -- overflow check per VALUE, not per op: the intermediates of
        -- `a + b + c` stay raw, and only the value that becomes a Value is
        -- checked.  No second writer, no per-op test, no call on the fast path.
        rawIntBinW (arithOp prim) (first args) (second args) s
            |> Result.andThen
                (\( r, s1 ) ->
                    storeWordCell RtLayout.tagNumber [ r ] dest
                        (setCensus (bump "arith_fast_int_w" s1.c.census) s1)
                )

    else if wordArm s then
        -- ============ THE WORD ARM TAKES THE RUNTIME ROUTE ============
        -- (perf word-arm-arith.)  The tail below emits the 40-byte shape — the
        -- tag word at `slot + 0` and the payload at `slot + 8` — and under this
        -- arm those are the value word and THE NEXT FRAME SLOT.  `Rt.+`/`-`/`*`
        -- instead read their operands with `payload` (a fixnum's `SAR`, a heap
        -- object's body load) and write the result with `mknum`, which is the
        -- i61 shift AND its round-trip check: `+ - *` WRAP at i64 (L3's
        -- semantics) for every result that fits, and a result outside i61 is
        -- BOXED onto the heap by that same check's failure branch (perf
        -- word-arm-area4), so the value is never silently truncated.
        lowerArgsToSlots args
            (setCensus
                (censusPair s "arith" "arith_shape" args
                    (bump "arith_route_word" (bump ("arith_" ++ arithPrimTag prim) s.c.census))
                )
                s
            )
            |> Result.andThen (\( slots, s1 ) -> rtPrimSlots prim slots dest s1)

    else
        lowerArgs2 args s
        |> Result.andThen
            (\( a1, a2, s1 ) ->
                let
                    ( ta, s2 ) =
                        freshTmp s1

                    ( tb, s3 ) =
                        freshTmp s2

                    ( fa, s4 ) =
                        freshTmp s3

                    ( fb, s5 ) =
                        freshTmp s4

                    ( o1, s6 ) =
                        freshTmp s5

                    ( o2, s7 ) =
                        freshTmp s6

                    ( anyf, s8 ) =
                        freshTmp s7

                    ( iLbl, s9 ) =
                        freshLbl "pinline" s8

                    ( fLbl, s10 ) =
                        freshLbl "pfb" s9

                    ( jLbl, s11 ) =
                        freshLbl "pjoin" s10

                    ( xa, s12 ) =
                        freshTmp s11

                    ( xb, s13 ) =
                        freshTmp s12

                    ( pa, s14 ) =
                        freshTmp s13

                    ( pb, s15 ) =
                        freshTmp s14

                    ( r, s16 ) =
                        freshTmp s15

                    ( d8, s17 ) =
                        freshTmp s16

                    op =
                        arithOp prim
                in
                Ok
                    (emit (Load (Just ta) W LoadW (Il.Tmp (slotTmp a1))) s17
                        |> emit (Load (Just tb) W LoadW (Il.Tmp (slotTmp a2)))
                        |> emit (Cmp (Just fa) W Ceq (Il.Tmp ta) (Il.Con s.c.layout.tagFloat))
                        |> emit (Cmp (Just fb) W Ceq (Il.Tmp tb) (Il.Con s.c.layout.tagFloat))
                        |> emit (Bin (Just o1) W Or (Il.Tmp fa) (Il.Tmp fb))
                        |> emit (Bin (Just o2) W Xor (Il.Con 1) (Il.Tmp o1))
                        |> emit (Cmp (Just anyf) W Ceq (Il.Tmp o2) (Il.Con 0))
                        |> closeBlock (Jnz (Il.Tmp anyf) fLbl iLbl)
                        |> startBlock iLbl
                        |> emit (Bin (Just pa) L Add (Il.Tmp (slotTmp a1)) (Il.Con 8))
                        |> emitValueLoad xa (Il.Tmp pa)
                        |> emit (Bin (Just pb) L Add (Il.Tmp (slotTmp a2)) (Il.Con 8))
                        |> emitValueLoad xb (Il.Tmp pb)
                        |> emit (Bin (Just r) L op (Il.Tmp xa) (Il.Tmp xb))
                        |> emit (Store StoreW (Il.Con s.c.layout.tagNumber) (Il.Tmp (slotTmp dest)))
                        |> emit (Bin (Just d8) L Add (Il.Tmp (slotTmp dest)) (Il.Con 8))
                        |> emitValueStore (Il.Tmp r) (Il.Tmp d8)
                        |> jumpTo jLbl
                        |> startBlock fLbl
                    )
                    |> Result.andThen (\s18 -> rtPrimSlots prim [ a1, a2 ] dest s18)
                    |> Result.map (jumpTo jLbl)
                    |> Result.map (startBlock jLbl)
            )


lowerCompare : CmpOp -> List Exp -> Int -> S -> Result String S
lowerCompare op args dest s0 =
    let
        -- QBE_LOWCENSUS: the comparison DENOMINATOR and this OPERATOR's class
        -- split (`cmp_lt_*`, `cmp_le_*`, `cmp_gt_*`, `cmp_ge_*`; `=` and `/=`
        -- are `lowerNumEq`'s, which takes the same census).  Bumped before any
        -- branch: the classification is over the OPERANDS' type facts, so it is
        -- the same whichever route the site then takes.
        tag =
            cmpCensusTag op

        s =
            (setCensus (censusPair s0 tag "cmp_shape" args (bump (tag ++ "_total") (bump "cmp_total" s0.c.census)) ) s0)
    in
    -- S4f: both operands PROVEN Float -> ONE ordered IEEE compare, no tag test
    -- and no `rt_prim` call.  The VM's primLt/Le/Gt/Ge take the f64 arm as soon
    -- as one operand is a Float, and it is `asFloat a1 < asFloat a2` — the same
    -- answer QBE's `cltd`/`cled`/`cgtd`/`cged` give, NaN included (both are
    -- ordered: NaN compares false).
    if List.length args == 2 && List.all (isFloatExp s) args then
        rawFloat2 (first args) (second args) s
            |> Result.map
                (\( aa, bb, s1 ) ->
                    let
                        ( c, s2 ) =
                            freshTmp s1
                    in
                    reboxBoolean dest (Il.Tmp c) (emit (Cmp (Just c) D (floatCmpOp op) aa bb) s2)
                )

    else if List.length args == 2 && List.all (isIntExp s) args then
        -- S4: both operands PROVEN Int -> one i64 compare, no tag test, no
        -- `rt_prim` fallback.  The VM's primLt/Le/Gt/Ge return False whenever
        -- either operand is a Float, so the fast path (taken only when NEITHER
        -- is) is the same answer via the i64 route they already use internally.
        rawInt2 (first args) (second args) s
            |> Result.map
                (\( aa, bb, s1 ) ->
                    let
                        ( c, s2 ) =
                            freshTmp s1
                    in
                    reboxBoolean dest (Il.Tmp c) (emitValueCmp c op aa bb s2)
                )

    else if List.length args == 2 && List.all (isStrExp s) args then
        -- Char ordering: a Char is a 1-byte String at the VM (there is NO Char
        -- ValTag — Mid/FromAst lowers a Char literal to an LString), so a Char
        -- (or String) ordering operand is tagString.  Both operands PROVEN a
        -- string Value -> ONE byte-lexicographic compare, inline, no tag test
        -- and no `rt_prim` call.  The Rt.< family answers False for ANY
        -- non-number, which is the silent Char-ordering mislower this branch
        -- replaces.  Byte-lexicographic UTF-8 order IS code-point order, so
        -- this is real-Elm's Char/String ordering in the VM's byte model.
        --
        -- PORTED TO THE WORD ARM AT VR3d (perf word-arm-flip), which is what
        -- let the flip land: this branch used to REFUSE BY NAME under the arm
        -- because `lowerStrLess` read the byte pointer at `slot + 8` and the
        -- length at `slot + 16` of a 40-byte Value — THE NEXT TWO FRAME SLOTS
        -- when a slot is one word — and routing it to the numeric-only `Rt.<`
        -- would have been the silent Char-ordering mislower the inline branch
        -- exists to prevent.  The port is the two accessor calls the old
        -- refusal named (`payload(x, 0)` for the bytes, `payload32(x, 1)` for
        -- the length, both already twinned), applied INSIDE `lowerStrLess` so
        -- the loop below stays one implementation, plus the boolean rebox fork
        -- in `lowerStrCmp` (a word-arm boolean is one immediate).  Its
        -- behavioural oracle is qbe-check's `charord` row — which was RED on
        -- the flipped tree at this exact refusal and green after the port.
        lowerArgs2 args s
            |> Result.andThen (\( a1, a2, s1 ) -> lowerStrCmp op a1 a2 dest s1)

    else if wordArm s && List.length args == 2 && List.all (isIntWExp s) args then
        -- S4-w U1: both operands PROVEN Int ON THE WORD ARM -> untag each (the
        -- two-arm read: fixnum `sar`, code-13 cell `loadl` body word 0), ONE
        -- `Cmp c L op`, then the existing word-arm Boolean writer.  NO frame
        -- slot, NO `Rt.<` call, NO boxing.  Placed AFTER the S4/S4f/string
        -- branches and BEFORE the runtime route, so the val arm's own S4 branch
        -- (gated `not (wordArm s)`) and this one can never both apply.
        rawCmpW op args dest s

    else if wordArm s then
        -- ============ THE WORD ARM TAKES THE RUNTIME ROUTE ============
        -- (perf word-arm-arith.)  The tail below emits the 40-byte shape — the
        -- tag word at `slot + 0`, the payload at `slot + 8` — and under this
        -- arm those are the value word and THE NEXT FRAME SLOT.  `Rt.<`/`<=`/
        -- `>`/`>=` read their operands with `payload`/`tagis` and answer through
        -- `mkbool`, so the i64 compare and the Boolean are both the layout's.
        -- The PROVEN-FLOAT and PROVEN-STRING branches above are the ones this
        -- fork deliberately still lets run: the float one is dead (`isFloatExp`
        -- denies here) and the string one REFUSES by name.
        lowerArgsToSlots args (setCensus (bump "cmp_route_word" s.c.census ) s)
            |> Result.andThen (\( slots, s1 ) -> rtPrimSlots (cmpName op) slots dest s1)

    else
        lowerArgs2 args s
        |> Result.andThen
            (\( a1, a2, s1 ) ->
                let
                    ( ta, s2 ) =
                        freshTmp s1

                    ( tb, s3 ) =
                        freshTmp s2

                    ( na, s4 ) =
                        freshTmp s3

                    ( fa, s5 ) =
                        freshTmp s4

                    ( numa, s6 ) =
                        freshTmp s5

                    ( nb, s7 ) =
                        freshTmp s6

                    ( fb, s8 ) =
                        freshTmp s7

                    ( numb, s9 ) =
                        freshTmp s8

                    ( num2, s10 ) =
                        freshTmp s9

                    ( anyf, s11 ) =
                        freshTmp s10

                    ( o1, s12 ) =
                        freshTmp s11

                    ( ok, s13 ) =
                        freshTmp s12

                    ( iLbl, s14 ) =
                        freshLbl "pinline" s13

                    ( fLbl, s15 ) =
                        freshLbl "pfb" s14

                    ( jLbl, s16 ) =
                        freshLbl "pjoin" s15

                    ( xa, s17 ) =
                        freshTmp s16

                    ( xb, s18 ) =
                        freshTmp s17

                    ( pa, s19 ) =
                        freshTmp s18

                    ( pb, s20 ) =
                        freshTmp s19

                    ( c, s21 ) =
                        freshTmp s20

                    ( d8, s22 ) =
                        freshTmp s21
                in
                Ok
                    (emit (Load (Just ta) W LoadW (Il.Tmp (slotTmp a1))) s22
                        |> emit (Load (Just tb) W LoadW (Il.Tmp (slotTmp a2)))
                        |> emit (Cmp (Just na) W Ceq (Il.Tmp ta) (Il.Con s.c.layout.tagNumber))
                        |> emit (Cmp (Just fa) W Ceq (Il.Tmp ta) (Il.Con s.c.layout.tagFloat))
                        |> emit (Bin (Just numa) W Or (Il.Tmp na) (Il.Tmp fa))
                        |> emit (Cmp (Just nb) W Ceq (Il.Tmp tb) (Il.Con s.c.layout.tagNumber))
                        |> emit (Cmp (Just fb) W Ceq (Il.Tmp tb) (Il.Con s.c.layout.tagFloat))
                        |> emit (Bin (Just numb) W Or (Il.Tmp nb) (Il.Tmp fb))
                        |> emit (Bin (Just num2) W And (Il.Tmp numa) (Il.Tmp numb))
                        |> emit (Bin (Just anyf) W Or (Il.Tmp fa) (Il.Tmp fb))
                        |> emit (Bin (Just o1) W Xor (Il.Con 1) (Il.Tmp anyf))
                        |> emit (Bin (Just ok) W And (Il.Tmp num2) (Il.Tmp o1))
                        |> closeBlock (Jnz (Il.Tmp ok) iLbl fLbl)
                        |> startBlock iLbl
                        |> emit (Bin (Just pa) L Add (Il.Tmp (slotTmp a1)) (Il.Con 8))
                        |> emitValueLoad xa (Il.Tmp pa)
                        |> emit (Bin (Just pb) L Add (Il.Tmp (slotTmp a2)) (Il.Con 8))
                        |> emitValueLoad xb (Il.Tmp pb)
                        |> emitValueCmp c op (Il.Tmp xa) (Il.Tmp xb)
                        |> emit (Store StoreW (Il.Con s.c.layout.tagBoolean) (Il.Tmp (slotTmp dest)))
                        |> emit (Bin (Just d8) L Add (Il.Tmp (slotTmp dest)) (Il.Con 8))
                        |> emit (Store StoreW (Il.Tmp c) (Il.Tmp d8))
                        |> jumpTo jLbl
                        |> startBlock fLbl
                    )
                    |> Result.andThen (\s23 -> rtPrimSlots (cmpName op) [ a1, a2 ] dest s23)
                    |> Result.map (jumpTo jLbl)
                    |> Result.map (startBlock jLbl)
            )


cmpName : CmpOp -> String
cmpName op =
    case op of
        Cslt ->
            "<"

        Csle ->
            "<="

        Csgt ->
            ">"

        _ ->
            ">="


{-| The `isStrExp` (both-operands-PROVEN-string) branch of `lowerCompare`:
byte-lexicographic ordering of two String VALUES (a Char is a 1-byte String in
this VM, so this is also Char ordering — and byte-lexicographic UTF-8 order IS
code-point order).  `<=`/`>=` are `not (b<a)`/`not (a<b)`, `>` is `b<a`, so ONE
`lowerStrLess` computation covers all four operators.  Emitted inline (the Rt
defuns are out of this module's budget, and there is no string-compare prim to
route through).  The comparison loop keeps its index AND its result in stack
slots (not SSA temps) because this IL has no phi nodes: a loop-carried value
must live in memory.
-}
lowerStrCmp : CmpOp -> Int -> Int -> Int -> S -> Result String S
lowerStrCmp op aSlot bSlot dest s =
    let
        ( x, y ) =
            case op of
                Cslt ->
                    ( aSlot, bSlot )

                Csle ->
                    -- a <= b  ==  not (b < a)
                    ( bSlot, aSlot )

                Csgt ->
                    -- a > b  ==  b < a
                    ( bSlot, aSlot )

                _ ->
                    -- a >= b  ==  not (a < b)
                    ( aSlot, bSlot )

        neg =
            op == Csle || op == Csge
    in
    lowerStrLess x y s
        |> Result.andThen
            (\( resT, s1 ) ->
                if wordArm s1 then
                    -- THE WORD ARM'S BOOLEAN IS ONE IMMEDIATE (VR3d): the
                    -- standing instruction `reboxBoolean`'s doc carried —
                    -- "whoever ports Char/String ordering to the word arm must
                    -- fork this in the SAME unit" — discharged here, because
                    -- that function writes the 40-byte shape (tag word at
                    -- `slot + 0`, payload at `slot + 8`), which is TWELVE bytes
                    -- into an eight-byte slot on this arm.  `storeWordCell
                    -- tagBoolean [flag]` is `tagTrue + (flag == 0)`, the same
                    -- encoding `mkbool` uses.
                    --
                    -- The flag is WIDENED to `l` first: `lowerStrLess` leaves a
                    -- `w` temp and a `w` temp may not be an `l` op's first
                    -- operand (MEASURED in storeWordCell's own boolean arm).
                    let
                        ( rawL, s2 ) =
                            freshTmp s1

                        s3 =
                            emit (Unary (Just rawL) L Extuw (Il.Tmp resT)) s2
                    in
                    if neg then
                        let
                            ( rT, s4 ) =
                                freshTmp s3
                        in
                        storeWordCell RtLayout.tagBoolean
                            [ Il.Tmp rT ]
                            dest
                            (emit (Bin (Just rT) L Xor (Il.Con 1) (Il.Tmp rawL)) s4)

                    else
                        storeWordCell RtLayout.tagBoolean [ Il.Tmp rawL ] dest s3

                else if neg then
                    let
                        ( rT, s2 ) =
                            freshTmp s1
                    in
                    Ok (reboxBoolean dest (Il.Tmp rT) (emit (Bin (Just rT) W Xor (Il.Con 1) (Il.Tmp resT)) s2))

                else
                    Ok (reboxBoolean dest (Il.Tmp resT) s1)
            )


{-| Byte-lexicographic `x < y` of two String VALUES held in slots `xSlot`/`ySlot`.
Returns the name of the `w` temp holding 0/1, with the current block left at the
comparison's join label (started, OPEN) so the caller can negate/rebox into it.
The read is bounded: the loop body runs only while `i < lenX && i < lenY`, so
`loadub (data + i)` never reads past either string's bytes.
-}
lowerStrLess : Int -> Int -> S -> Result String ( String, S )
lowerStrLess xSlot ySlot s =
    let
        ( dxT, s0 ) =
            freshTmp s

        ( dyT, s1 ) =
            freshTmp s0

        ( lxw, s2 ) =
            freshTmp s1

        ( lyw, s3 ) =
            freshTmp s2

        ( lxT, s4 ) =
            freshTmp s3

        ( lyT, s5 ) =
            freshTmp s4

        ( idxSlot, s6 ) =
            freshSlot s5

        ( resSlot, s7 ) =
            freshSlot s6

        ( loopLbl, s8 ) =
            freshLbl "strloop" s7

        ( bodyLbl, s9 ) =
            freshLbl "strbody" s8

        ( nextLbl, s10 ) =
            freshLbl "strnext" s9

        ( diffLbl, s11 ) =
            freshLbl "strdiff" s10

        ( tieLbl, s12 ) =
            freshLbl "strtie" s11

        ( joinLbl, s13 ) =
            freshLbl "strjoin" s12

        ( iT, s14 ) =
            freshTmp s13

        ( geX, s15 ) =
            freshTmp s14

        ( geY, s16 ) =
            freshTmp s15

        ( doneT, s17 ) =
            freshTmp s16

        ( axT, s18 ) =
            freshTmp s17

        ( baT, s19 ) =
            freshTmp s18

        ( bxT, s20 ) =
            freshTmp s19

        ( bbT, s21 ) =
            freshTmp s20

        ( neT, s22 ) =
            freshTmp s21

        ( i1T, s23 ) =
            freshTmp s22

        ( ltDiff, s24 ) =
            freshTmp s23

        ( ltTie, s25 ) =
            freshTmp s24

        ( resT, s26 ) =
            freshTmp s25

        ( x8, s27 ) =
            freshTmp s26

        ( y8, s28 ) =
            freshTmp s27

        ( x16, s29 ) =
            freshTmp s28

        ( y16, s30 ) =
            freshTmp s29

        -- THE DATA POINTER AND THE LENGTH, PER ARM (VR3d's port of Char/String
        -- ordering to the word arm; the rest of the loop below is arm-blind).
        --
        --   val  : payload word 0 at `slot + 8` (the byte pointer), payload
        --          word 1's i32 at `slot + 16` (the length).
        --   word : body unit 0 of the heap object the value names, and the i32
        --          field of body unit `lenFieldWord` — the SAME two readers
        --          `RawStrByte` and `RawPayload32` already lower this arm
        --          with, so a string's bytes and length have ONE definition
        --          per arm in this module, not two.
        reads =
            if wordArm s30 then
                let
                    ( dX, sA ) =
                        wordPayloadWord PAny (Il.Tmp (slotTmp xSlot)) 0 s30

                    ( dY, sB ) =
                        wordPayloadWord PAny (Il.Tmp (slotTmp ySlot)) 0 sA

                    ( lX, sC ) =
                        wordPayloadField32 PAny (Il.Tmp (slotTmp xSlot)) RtLayout.lenFieldWord sB

                    ( lY, sD ) =
                        wordPayloadField32 PAny (Il.Tmp (slotTmp ySlot)) RtLayout.lenFieldWord sC
                in
                { dx = dX, dy = dY, lx = lX, ly = lY, st = sD }

            else
                { dx = Il.Tmp dxT
                , dy = Il.Tmp dyT
                , lx = Il.Tmp lxT
                , ly = Il.Tmp lyT
                , st =
                    s30
                        |> emit (Bin (Just x8) L Add (Il.Tmp (slotTmp xSlot)) (Il.Con 8))
                        |> emitValueLoad dxT (Il.Tmp x8)
                        |> emit (Bin (Just y8) L Add (Il.Tmp (slotTmp ySlot)) (Il.Con 8))
                        |> emitValueLoad dyT (Il.Tmp y8)
                        |> emit (Bin (Just x16) L Add (Il.Tmp (slotTmp xSlot)) (Il.Con 16))
                        |> emit (Load (Just lxw) W LoadW (Il.Tmp x16))
                        |> emit (Unary (Just lxT) L Extsw (Il.Tmp lxw))
                        |> emit (Bin (Just y16) L Add (Il.Tmp (slotTmp ySlot)) (Il.Con 16))
                        |> emit (Load (Just lyw) W LoadW (Il.Tmp y16))
                        |> emit (Unary (Just lyT) L Extsw (Il.Tmp lyw))
                }
    in
    Ok
        ( resT
        , emitValueStore (Il.Con 0) (Il.Tmp (slotTmp idxSlot)) reads.st
            |> closeBlock (Jmp loopLbl)
            |> startBlock loopLbl
            |> emitValueLoad iT (Il.Tmp (slotTmp idxSlot))
            |> emitValueCmp geX Csle reads.lx (Il.Tmp iT)
            |> emitValueCmp geY Csle reads.ly (Il.Tmp iT)
            |> emit (Bin (Just doneT) W Or (Il.Tmp geX) (Il.Tmp geY))
            |> closeBlock (Jnz (Il.Tmp doneT) tieLbl bodyLbl)
            |> startBlock bodyLbl
            |> emit (Bin (Just axT) L Add reads.dx (Il.Tmp iT))
            |> emit (Load (Just baT) W LoadUb (Il.Tmp axT))
            |> emit (Bin (Just bxT) L Add reads.dy (Il.Tmp iT))
            |> emit (Load (Just bbT) W LoadUb (Il.Tmp bxT))
            |> emit (Cmp (Just neT) W Cne (Il.Tmp baT) (Il.Tmp bbT))
            |> closeBlock (Jnz (Il.Tmp neT) diffLbl nextLbl)
            |> startBlock nextLbl
            |> emitValueBin i1T Add (Il.Tmp iT) (Il.Con 1)
            |> emitValueStore (Il.Tmp i1T) (Il.Tmp (slotTmp idxSlot))
            |> jumpTo loopLbl
            |> startBlock diffLbl
            |> emit (Cmp (Just ltDiff) W Cslt (Il.Tmp baT) (Il.Tmp bbT))
            |> emit (Store StoreW (Il.Tmp ltDiff) (Il.Tmp (slotTmp resSlot)))
            |> jumpTo joinLbl
            |> startBlock tieLbl
            |> emitValueCmp ltTie Cslt reads.lx reads.ly
            |> emit (Store StoreW (Il.Tmp ltTie) (Il.Tmp (slotTmp resSlot)))
            |> jumpTo joinLbl
            |> startBlock joinLbl
            |> emit (Load (Just resT) W LoadW (Il.Tmp (slotTmp resSlot)))
        )


{-| `=`'s lowering, ALSO used by `/=` (`lowerNotEqual` is this plus a
negated Boolean), so the operator class arrives as `tag` — `QBE_LOWCENSUS`
cannot tell the two apart from the arguments alone.  `cmp_eq`/`cmp_ne`.
-}
lowerNumEq : String -> List Exp -> Int -> S -> Result String S
lowerNumEq tag args dest s0 =
    let
        s =
            (setCensus (censusPair s0 tag "cmp_shape" args (bump (tag ++ "_total") (bump "cmp_total" s0.c.census)) ) s0)
    in
    -- S4f: both operands PROVEN Float -> one ordered f64 equality.  primEq on
    -- two floats is `asFloat a1 == asFloat a2` (IEEE: NaN != NaN, -0.0 == 0.0)
    -- and QBE's `ceqd` is the same compare.
    if List.length args == 2 && List.all (isFloatExp s) args then
        rawFloat2 (first args) (second args) s
            |> Result.map
                (\( aa, bb, s1 ) ->
                    let
                        ( c, s2 ) =
                            freshTmp s1
                    in
                    reboxBoolean dest (Il.Tmp c) (emit (Cmp (Just c) D Ceqd aa bb) s2)
                )

    else if List.length args == 2 && List.all (isIntExp s) args then
        -- S4: both operands PROVEN Int -> a single i64 payload compare.  primEq's
        -- number/number arm compares payloads, and two Ints are both
        -- `tagNumber`-tagged, so the tag loads and the branch are redundant.
        rawInt2 (first args) (second args) s
            |> Result.map
                (\( aa, bb, s1 ) ->
                    let
                        ( c, s2 ) =
                            freshTmp s1
                    in
                    reboxBoolean dest (Il.Tmp c) (emitValueCmp c Ceq aa bb s2)
                )

    else if wordArm s && List.length args == 2 && List.all (isIntWExp s) args then
        -- S4-w U1: both operands PROVEN Int ON THE WORD ARM -> one raw `ceql`
        -- over the untagged payloads, then the existing word-arm Boolean
        -- writer.  MEASURED exact: `Rt.=`'s number arm compares exactly those
        -- payloads, and a code-13 cell's payload is its body word 0 (which
        -- `Rt.boxInt` wrote), so a fixnum/cell pair and two distinct cells of
        -- equal value all answer the same as the runtime.
        rawCmpW Ceq args dest s

    else if wordArm s then
        -- ============ THE WORD ARM TAKES THE RUNTIME ROUTE ============
        -- (perf word-arm-arith.)  The tail below emits the 40-byte shape — the
        -- tag word at `slot + 0`, the payload at `slot + 8` — and under this arm
        -- those are the value word and THE NEXT FRAME SLOT.  `Rt.=` is the
        -- PORTED deep-equality: every arm of it reads through `tagis`/
        -- `payload`/`veclen`/`len32`, and its record arm is the word-spliced
        -- `Rt.recEqGo` (perf word-arm-records R2), so this fork is what makes
        -- `==` on records EXECUTE instead of merely compile.
        lowerArgsToSlots args (setCensus (bump "cmp_route_word" s.c.census ) s)
            |> Result.andThen (\( slots, s1 ) -> rtPrimSlots "=" slots dest s1)

    else
        lowerArgs2 args s
        |> Result.andThen
            (\( a1, a2, s1 ) ->
                let
                    ( ta, s2 ) =
                        freshTmp s1

                    ( tb, s3 ) =
                        freshTmp s2

                    ( na, s4 ) =
                        freshTmp s3

                    ( nb, s5 ) =
                        freshTmp s4

                    ( ok, s6 ) =
                        freshTmp s5

                    ( iLbl, s7 ) =
                        freshLbl "pinline" s6

                    ( fLbl, s8 ) =
                        freshLbl "pfb" s7

                    ( jLbl, s9 ) =
                        freshLbl "pjoin" s8

                    ( xa, s10 ) =
                        freshTmp s9

                    ( xb, s11 ) =
                        freshTmp s10

                    ( pa, s12 ) =
                        freshTmp s11

                    ( pb, s13 ) =
                        freshTmp s12

                    ( c, s14 ) =
                        freshTmp s13

                    ( d8, s15 ) =
                        freshTmp s14
                in
                Ok
                    (emit (Load (Just ta) W LoadW (Il.Tmp (slotTmp a1))) s15
                        |> emit (Load (Just tb) W LoadW (Il.Tmp (slotTmp a2)))
                        |> emit (Cmp (Just na) W Ceq (Il.Tmp ta) (Il.Con s.c.layout.tagNumber))
                        |> emit (Cmp (Just nb) W Ceq (Il.Tmp tb) (Il.Con s.c.layout.tagNumber))
                        |> emit (Bin (Just ok) W And (Il.Tmp na) (Il.Tmp nb))
                        |> closeBlock (Jnz (Il.Tmp ok) iLbl fLbl)
                        |> startBlock iLbl
                        |> emit (Bin (Just pa) L Add (Il.Tmp (slotTmp a1)) (Il.Con 8))
                        |> emitValueLoad xa (Il.Tmp pa)
                        |> emit (Bin (Just pb) L Add (Il.Tmp (slotTmp a2)) (Il.Con 8))
                        |> emitValueLoad xb (Il.Tmp pb)
                        |> emitValueCmp c Ceq (Il.Tmp xa) (Il.Tmp xb)
                        |> emit (Store StoreW (Il.Con s.c.layout.tagBoolean) (Il.Tmp (slotTmp dest)))
                        |> emit (Bin (Just d8) L Add (Il.Tmp (slotTmp dest)) (Il.Con 8))
                        |> emit (Store StoreW (Il.Tmp c) (Il.Tmp d8))
                        |> jumpTo jLbl
                        |> startBlock fLbl
                    )
                    |> Result.andThen (\s16 -> rtPrimSlots "=" [ a1, a2 ] dest s16)
                    |> Result.map (jumpTo jLbl)
                    |> Result.map (startBlock jLbl)
            )


-- rt_prim(name, argsBlock, nargs): the exact VM primitive, value-stack and
-- all (rt pushes the args REVERSED so the first pop is args[0] — the same
-- order the ZINC emitter's RTL pushes produce).  STAGES FROM SLOTS: the args
-- were lowered once, into rooted frame slots; re-lowering an expression here
-- would duplicate calls and mis-order effects.
--
-- PASS A (QBE_NOPRIMDIRECT=1 disables it): when the prim is one of the
-- runtime's table entries and the arity is 1..3, emit the DIRECT per-prim C
-- entry instead of the name-dispatched generic one —
--
--   %r =:val call $rt_prim_<mangled>(l %sA, l %sB, l %sC, w n)
--
-- with one `l` argument per staged slot padded to the runtime's uniform
-- 3-pointer ABI (the padding is passed, never read — see tools/qbe/rt.zig
-- Direct).  THE DIRECT FORM NEVER VARIES WITH ARITY: `n` is the count the
-- generic call would have passed, so the callee hands the handler exactly the
-- stack it would have got from `rt_prim` — the arity is the CALL SITE's, as
-- before, and there is no second arity table anywhere to drift from
-- prims.zig's.
--
-- WHAT IT DELETES, per call: the name-dispatch (std.mem.span + strlen + the
-- StaticStringMap hash), the vaInit `allocArray(Value, 12)` 480-byte GC array
-- and its ROOT_PTR slot, and the per-arg vaPush (each with an
-- inOldgen + valueReferencesNursery write-barrier scan); plus, at the call
-- site, the n-slot contiguous staging block stageSlots emits (2n
-- instructions).  MEASURED share of this mechanism: 48-54% of wall on the
-- five slowest suite programs (osier-midpasses plan).
--
-- FALLBACKS (the generic path is PRESERVED, unchanged): arity 0 (the C ABI
-- cannot express "no argument pointers"), arity > 3 (beyond the runtime's
-- direct_arity; no table prim is), and any name the runtime has no direct
-- entry for — which now fails at LINK time with the exact undefined symbol,
-- loudly, instead of at run time through unknownPrim.
rtPrimSlots : String -> List Int -> Int -> S -> Result String S
rtPrimSlots prim slots dest s =
    -- THE MID ROUTE (osier-consspike; THE FLIP, osier-flip step 6): when the
    -- prim has a Mid implementation AND its Rt defun was injected, the staged
    -- slots call the Rt DEFUN.  THE FLIP MADE THIS THE DEFAULT (run.js: the
    -- Mid route unless QBE_MIDZIG=1 selects the old Zig path for a bisect);
    -- QBE_MIDZIG=1 is emit-only on this tree (its .ssa references rt_prim_*
    -- symbols rt.o no longer defines — a loud link failure, never a silent
    -- fallback).
    --
    -- THE LEAN ABI (osier-midabi): the call is the EXACT SHAPE pass A
    -- established against the Zig wrappers (rtPrimSlotsZig below) — 3
    -- POINTER args padded with the last real slot's address, plus the count
    -- word, DIRECT :val return, one blit to dest — with the Rt defun's q_
    -- symbol in place of rt_prim_*.  No :val by-value argument copies, no
    -- 80-byte :ret staging, no rt_bounce call.  The args are already in the
    -- CALLER's ROOTED frame slots, which is precisely what the callee's
    -- pointer params read (a lean callee's prologue blits them before its
    -- first safepoint, and a frame-free callee has none).  QBE_NORTLEAN=1
    -- restores the fat generic-ABI emission for a bisect.
    case ( s.c.midCons, midPrimRoute prim slots s ) of
        ( True, Ok (Just key) ) ->
            if s.c.rtLean then
                if List.length slots >= 1 && List.length slots <= maxDirectArity then
                    let
                        ( vp, s1 ) =
                            freshTmp s

                        ptrs =
                            List.map (\sl -> ArgVal (Base L) (Il.Tmp (slotTmp sl))) slots

                        pad =
                            ArgVal (Base L) (Il.Tmp (slotTmp (lastSlot slots)))

                        padded =
                            ptrs ++ List.repeat (maxDirectArity - List.length ptrs) pad
                    in
                    Ok
                        (emit
                            (Call (Just vp)
                                (closureRetClass s)
                                (Il.Sym ("q_" ++ mangle key))
                                (padded ++ [ ArgVal (Base W) (Il.Con (List.length slots)) ])
                            )
                            s1
                            |> storeCallResult s vp dest
                        )

                else
                    Err ("qbe: prim " ++ prim ++ " stages arity " ++ String.fromInt (List.length slots) ++ " — the lean ABI passes 1.." ++ String.fromInt maxDirectArity ++ " pointer args (A's direct_arity bound)")

            else
                let
                    ( rp, s1 ) =
                        freshTmp s
                in
                -- U3a: same flip as the RawCall arm above — a generic-ABI
                -- callee returns the finished `:val`.
                Ok
                    (emit (Call (Just rp) (closureRetClass s) (Il.Sym ("q_" ++ mangle key)) (List.map (\sl -> ArgVal (Base L) (Il.Tmp (slotTmp sl))) slots)) s1
                        |> storeCallResult s rp dest
                    )

        ( True, Err msg ) ->
            Err msg

        _ ->
            rtPrimSlotsZig prim slots dest s


-- The Rt defun key to route `prim` through, if it has one:
-- the prim must HAVE a Mid implementation, the STAGED ARITY must be that
-- implementation's (read from Mid.Rt.impls, not hardcoded — step 5's
-- hand-off: a literal arity silently mis-handles every non-binary prim,
-- e.g. empty? 1, substring 3, absvector 1), and that defun must be present
-- in this compile (injected — QBE_NOMIDRT=1 removes it and the route falls
-- back to the Zig entry; POST-FLIP that fallback is EMIT-ONLY, because the
-- flip deleted the flipped prims' Zig handlers — the emitted rt_prim_* call
-- fails at LINK time, loudly, rather than reaching an absent function).
--
-- THE SEED GUARD (step-5 review): when the defun IS injected but is NOT in
-- the set this compile will EMIT (s.seeded, from used-prim seeding), the call
-- this seat is about to make could never resolve — that is exactly a census
-- miss (calledPrims did not report a prim the lowering stages), and it must
-- FAIL THE COMPILE naming the prim rather than reach the linker as an
-- undefined `q_Rt_*`.  A census miss is otherwise invisible on every default
-- (Zig-route) oracle and only shows up as a link error on the Mid route; six
-- such seats were found by reading after step 5 landed.
midPrimRoute : String -> List Int -> S -> Result String (Maybe String)
midPrimRoute prim slots s =
    case MidRt.primImpl prim of
        Just impl ->
            if List.length slots /= impl.arity then
                Ok Nothing

            else if not (Dict.member impl.key s.c.defuns) then
                Ok Nothing

            else if Set.member impl.key s.c.seeded then
                Ok (Just impl.key)

            else
                Err
                    ("qbe: the prim \""
                        ++ prim
                        ++ "\" has a Mid implementation ("
                        ++ impl.key
                        ++ ") and that defun is injected, but the used-prim census (calledPrims) does not report the prim as called — so "
                        ++ impl.key
                        ++ " would never be emitted and this call would not link. Add the missing census arm in Mid.Qbe.Lower (see calledPrims' doc comment)."
                    )

        Nothing ->
            Ok Nothing


rtPrimSlotsZig : String -> List Int -> Int -> S -> Result String S
rtPrimSlotsZig prim slots dest s =
    if s.c.primDirect && List.length slots >= 1 && List.length slots <= maxDirectArity then
        let
            ( rp, s1 ) =
                freshTmp s

            -- The uniform ABI is 3 pointers: pass the staged slots and pad
            -- with the last one.  Padding is never read by the wrapper.
            ptrs =
                List.map (\sl -> ArgVal (Base L) (Il.Tmp (slotTmp sl))) slots

            pad =
                ArgVal (Base L) (Il.Tmp (slotTmp (lastSlot slots)))

            padded =
                ptrs ++ List.repeat (maxDirectArity - List.length ptrs) pad
        in
        Ok
            (emit
                (Call (Just rp)
                    (Agg "val")
                    (Il.Sym ("rt_prim_" ++ manglePrim prim))
                    (padded ++ [ ArgVal (Base W) (Il.Con (List.length slots)) ])
                )
                s1
                |> emit (Blit (Il.Tmp rp) (Il.Tmp (slotTmp dest)) s.c.layout.valSizeBytes)
            )

    else
        let
            ( pnm, s0 ) =
                freshData ("pnm:" ++ prim)
                    (\n -> { name = n, align = Just 8, items = [ DStr prim, DByte 0 ], export_ = False })
                    s

            ( _, base, s1 ) =
                stageSlots slots s0

            ( rp, s2 ) =
                freshTmp s1
        in
        Ok
            (emit
                (Call (Just rp)
                    (Agg "val")
                    (Il.Sym "rt_prim")
                    [ ArgVal (Base L) (Il.Sym pnm)
                    , ArgVal (Base L) (Il.Tmp (slotTmp base))
                    , ArgVal (Base W) (Il.Con (List.length slots))
                    ]
                )
                s2
                |> emit (Blit (Il.Tmp rp) (Il.Tmp (slotTmp dest)) s.c.layout.valSizeBytes)
            )


-- The 3-pointer ABI's padding value: the LAST staged slot, reused.  Never
-- read by the wrapper (it only touches the first `nargs`), but it must be a
-- DEFINED `l` operand or the .ssa is malformed.  Only ever called with a
-- non-empty list — the direct branch requires at least one slot.
lastSlot : List Int -> Int
lastSlot slots =
    case slots of
        [] ->
            0

        [ x ] ->
            x

        _ :: rest ->
            lastSlot rest


-- The runtime's uniform direct-entry ABI width (tools/qbe/rt.zig
-- `direct_arity`).  A call site with more staged slots than this keeps the
-- generic route; no prim in the runtime's table is wider.
maxDirectArity : Int
maxDirectArity =
    3


-- Prim name -> the C symbol suffix of its direct entry.  REUSES `mangle`
-- below (the QBE-identifier mangler the defun keys already go through:
-- [a-zA-Z0-9] pass through, every other BYTE becomes `_xHH` at a fixed two
-- digits) — one mangler, one injective mapping, no second convention to keep
-- in step.  tools/qbe/rt.zig's `symChar`/`symSuffix` implement the SAME
-- function over the same table names (all 58 are ASCII, so Elm's codepoint
-- walk and Zig's byte walk agree); the two sides are held together by the
-- LINKER — a disagreement is an undefined symbol, never a silent
-- mis-dispatch.
manglePrim : String -> String
manglePrim prim =
    mangle prim


-- ============================ CLOSURES ============================
-- An inner Lam compiles to its own QBE function (env = captures array) plus,
-- at the creation site, contiguous staging of the captured values and one
-- rt_make_closure(desc, capBase, K).  Capture order is ASCENDING BINDER ID
-- (ids are unique per Defun, so the order is deterministic and stable).


lowerClosure : Lambda -> Int -> S -> Result String S
lowerClosure lambda dest s =
    let* caps = freeVars lambda in
    let
        captures =
            Set.toList caps

        k =
            List.length captures

        ( cbase, s1 ) =
            freshSlots k s

        qname =
            "clo" ++ String.fromInt s.c.cloN ++ "_" ++ mangle s.c.defunKey

        ( descName, s2 ) =
            freshData ("desc:" ++ qname)
                (\n ->
                    { name = n
                    , align = Just 8
                    , items =
                        [ DRef qname
                        , DWord (List.length lambda.params)
                        , DWord k
                        , DZero (RtLayout.descTotalBytes - RtLayout.descCacheOffset)
                        ]
                    , export_ = False
                    }
                )
                s1
    in
    if List.length lambda.params > s.c.layout.maxArity then
        Err ("qbe: closure has arity > " ++ String.fromInt s.c.layout.maxArity ++ " (rt_callN table limit)")

    else
        lowerFunBody False s1.c.defunKey qname lambda captures RtGeneric s2
            |> Result.andThen
                (\( pending, sInner ) ->
                    -- blit each capture's CURRENT slot into its
                    -- staging slot (contiguous, so the staging
                    -- base is one pointer)
                    let* s3 = captureBlits captures cbase s2 in
                    let
                        ( rp, s4 ) =
                            freshTmp s3
                    in
                    Ok
                        -- The Mid route: the closure goes through the Mid
                        -- defun Rt.closure (desc, capBase, K) — the env array
                        -- is Rt.allocVector (the Mid collector), so the
                        -- closure's captures land in the MID heap (no
                        -- cross-heap edge).  desc/capBase/K are boxed as number
                        -- Values in fresh slots (the lean ABI passes POINTERS to
                        -- Value slots + a count word).
                        (let
                            ( descSlot, sA ) =
                                freshSlot s4

                            ( capBaseSlot, sB ) =
                                freshSlot sA

                            ( kSlot, sC ) =
                                freshSlot sB

                            sD =
                                storeValueCell s.c.layout.tagNumber [ Il.Sym descName ] descSlot sC

                            -- (VAL-REMOVAL V1/U1c-3d) THE CAPTURE BLOCK AT 4
                            -- BYTES: the same seat as `lowerCon`'s — the base
                            -- is an address, a value word cannot hold a stack
                            -- address, and a C-heap block below 2^32 boxes
                            -- EXACTLY.  MEASURED before this: closchurn (6000
                            -- capturing lambdas) SEGVs at 4 bytes and answers
                            -- "6000/0|6000/0" at 8; the crash is
                            -- `q_Rt_x2eclosureFill` reading the truncated base.
                            -- 8 bytes keeps the frame block: unchanged emit.
                            ( capArg, teardown, sD2 ) =
                                if valueTyOf s.c.layout == W && k > 0 then
                                    stageCHeapValues (List.range cbase (cbase + k - 1)) sD

                                else if k == 0 then
                                    ( Il.Con 0, Nothing, sD )

                                else
                                    ( Il.Tmp (slotTmp cbase), Nothing, sD )

                            sE =
                                storeValueCell s.c.layout.tagNumber [ capArg ] capBaseSlot sD2

                            sF =
                                storeValueCell s.c.layout.tagNumber [ Il.Con k ] kSlot sE
                        in
                        emit
                            (Call (Just rp)
                                (closureRetClass s)
                                (Il.Sym ("q_" ++ mangle "Rt.closure"))
                                [ ArgVal (Base L) (Il.Tmp (slotTmp descSlot))
                                , ArgVal (Base L) (Il.Tmp (slotTmp capBaseSlot))
                                , ArgVal (Base L) (Il.Tmp (slotTmp kSlot))
                                , ArgVal (Base W) (Il.Con 3)
                                ]
                            )
                            sF
                            |> storeCallResult s rp dest
                            |> tearDownCHeapValues teardown
                            |> mergeClosureResult pending sInner
                        )
                )


captureBlits : List Int -> Int -> S -> Result String S
captureBlits captures cbase s =
    List.foldl
        (\( cid, i ) acc ->
            acc
                |> Result.andThen
                    (\s1 ->
                        -- S4: a RAW binder captured by the closure is REBOXED
                        -- into its contiguous capture slot — the same boundary
                        -- rule as everywhere else.  Only after that does the
                        -- ordinary slot-to-slot blit apply.
                        case Dict.get cid s1.c.rawInt of
                            Just raw ->
                                reboxArg (cbase + i) raw s1

                            Nothing ->
                                case Dict.get cid s1.c.rawFloat of
                                    Just raw ->
                                        Ok (reboxFloat (cbase + i) raw s1)

                                    Nothing ->
                                        case valueBaseOf cid s1 of
                                            Just src ->
                                                Ok (emit (Blit src (Il.Tmp (slotTmp (cbase + i))) s.c.layout.valSizeBytes) s1)

                                            Nothing ->
                                                Err ("qbe: capture not in scope (corrupt Mid tree): binder " ++ String.fromInt cid)
                    )
        )
        (Ok s)
        (List.indexedMap (\i cid -> ( cid, i )) captures)


freshSlots : Int -> S -> ( Int, S )
freshSlots n s =
    ( s.slot, { s | slot = s.slot + n } )


-- Free binder ids of a Lam (its params excluded, binders bound INSIDE
-- excluded).  Mid binder ids are unique per Defun, so there is no shadowing
-- to model: subtract exactly the binders this subtree introduces.
freeVars : Lambda -> Result String (Set Int)
freeVars lambda =
    fvExp lambda.body
        |> Result.map (\s -> Set.diff s (Set.fromList (List.map .id lambda.params)))


fvExp : Exp -> Result String (Set Int)
fvExp exp =
    case exp of
        Lit _ ->
            Ok Set.empty

        Var id ->
            Ok (Set.singleton id)

        GRef _ ->
            Ok Set.empty

        StreamRef _ ->
            Ok Set.empty

        Lam lambda ->
            freeVars lambda

        NoTail inner ->
            fvExp inner

        App app ->
            setsUnion (fvExp app.fn :: List.map fvExp app.args)

        PrimApp app ->
            setsUnion (List.map fvExp app.args)

        Let block ->
            let
                binderIds =
                    Set.fromList
                        (List.concatMap
                            (\b ->
                                case b of
                                    LetBind bind ->
                                        [ bind.binder.id ]

                                    LetDestruct d ->
                                        d.scrutId.id :: List.map (\p -> (Tuple.first p).id) d.binds
                            )
                            block.binders
                        )

                inner =
                    Result.map2 Set.union
                        (setsUnion (List.map fvExp (letValues block.binders)))
                        (fvExp block.body)
            in
            Result.map (\s -> Set.diff s binderIds) inner

        If block ->
            setsUnion (List.map fvExp [ block.cond, block.thenBranch, block.elseBranch ])

        ShortAnd block ->
            setsUnion (List.map fvExp [ block.left, block.right ])

        ShortOr block ->
            setsUnion (List.map fvExp [ block.left, block.right ])

        NotEqual block ->
            setsUnion (List.map fvExp [ block.left, block.right ])

        Loop block ->
            setsUnion (List.map fvExp [ block.cond, block.body ])

        Break ->
            Ok Set.empty

        Continue ->
            Ok Set.empty

        Case branch ->
            let
                boundIds =
                    Set.fromList
                        (branch.scrutId.id
                            :: List.concatMap
                                (\a -> List.map (\p -> (Tuple.first p).id) a.binds)
                                branch.alts
                        )
            in
            Result.map (\s -> Set.diff s boundIds)
                (setsUnion (fvExp branch.scrutinee :: List.map (\a -> fvExp a.body) branch.alts))

        Con con ->
            setsUnion (List.map fvExp con.args)

        Tup es ->
            setsUnion (List.map fvExp es)

        RecordLit setters ->
            setsUnion (List.map (\p -> fvExp (Tuple.second p)) setters)

        RecordGet rec _ ->
            fvExp rec

        RecordUpdate update ->
            setsUnion (List.map fvExp (update.base :: List.map Tuple.second update.updates))

        ListLit es ->
            setsUnion (List.map fvExp es)

        -- Unsafe (osier-rawnodes / osier-consspike): free-variable computation
        -- over a raw body is NOT sound to approximate — a raw node's args
        -- reference binders, and closure capture built on an
        -- under-approximation is a silent miscompile.  Loud Err instead.
        -- DECIDED by the spike: Rt defuns are TOP-LEVEL Lams (the lowerDefun
        -- path — this walker never sees their bodies), and Rt bodies close
        -- over nothing (every Rt defun's inputs are its params); a future Rt
        -- defun wanting an inner closure hits this loud seat and must decide.
        Unsafe _ ->
            Err "qbe: freeVars over an unsafe node — closure capture of raw bodies is not supported (Rt defuns are top-level by construction; osier-consspike)"


setsUnion : List (Result String (Set Int)) -> Result String (Set Int)
setsUnion results =
    List.foldl
        (\r acc -> Result.map2 Set.union acc r)
        (Ok Set.empty)
        results


-- THE MID-OWNED GLOBALS BLOCK (stage 6 U1c, plan correction C3): the
-- mutable state Mid cannot keep in a frame lives in one `export data
-- $rt_glob = { z N }` — .bss, WRITABLE (`vendor/qbe/emit.c:92`) — addressed
-- through this 0-arg accessor whose body is `ret $rt_glob` (a global symbol
-- IS a legal `l` ret operand — MEASURED: the /tmp probe assembles and runs,
-- the address is a link-time constant).  RtGc's slots go through the
-- EXISTING RawCallRaw (callW emits the symbol verbatim, word->word — the
-- same ABI the deleted `rt_midgc_region`/`rt_midgc_set_region` Zig seats
-- had) + RawWordLoad/RawWordStore.  UNCONDITIONAL since Z0 (it was gated on
-- the collector hatch, whose route was the only non-Mid one): both defs are
-- emitted on every compile.  The layout table (what each slot is
-- FOR) is Mid.RtGc's GLOBALS BLOCK section.
globBlockData : DataDef
globBlockData =
    { name = RtGc.globDataSym
    , align = Just 8
    , items = [ DZero (8 * RtGc.globWords) ]
    , export_ = True
    }


globBlockFunc : Func
globBlockFunc =
    { name = RtGc.globAddrSym
    , export_ = True
    , ret = Base L
    , envParam = False
    , params = []
    , blocks =
        [ { label = "start"
          , body = []
          , jump = Ret (Just (Il.Sym RtGc.globDataSym))
          }
        ]
    }


-- ============================ FINISH ============================
-- Assemble the final Module: inject each function's prologue into @start
-- (frame size is known only after the body walk), add the global Descs, the
-- rt_callN dispatchers (rt_apply calls through this table by static arity),
-- and the driver's meta table (name -> {code, arity} per top-level defun).


finishModule : S -> List String -> Il.Module
finishModule s keys =
    let
        pendings =
            List.reverse s.c.funcs

        funcs =
            List.map (withPrologue s.c.layout) pendings
                ++ (globBlockFunc :: rtCallFuncs s.c.layout)
                -- stage 6 P1d Step B: the two-range apply bridge.  B4 closed
                -- the hatch (the Mid route is the only route), so it is
                -- unconditional.
                ++ [ rtCallTwoRange s ]
                -- F9: the WORD-ABI entry dispatch, WORD ARM ONLY — the class-2
                -- path in `Rt.main` is a `>>> QBE_WORDVAL-ONLY` region and the
                -- val arm refuses class 2 by name, so emitting the family there
                -- would be 17 exported symbols nothing can call.
                ++ (if wordArmLayout s.c.layout then
                        rtCallwFuncs s.c.layout

                    else
                        []
                   )

        -- Rt.* defuns (osier-consspike) are INTERNAL: no global Desc (only a
        -- GRef'd defun needs one, and surface code cannot GRef an Rt key), no
        -- meta-table row (the driver's entry table is the SURFACE program's
        -- callable surface — Rt defuns are called by emitted call sites, not
        -- by name from the command line).
        surfaceKeys =
            List.filter (\k -> not (isRtKey k)) keys

        globalDescs =
            List.filterMap
                (\key ->
                    case Dict.get key s.c.defuns of
                        Just defun ->
                            case defun.value of
                                Lam lambda ->
                                    Just
                                        { name = globalDescName key
                                        , align = Just RtLayout.abiAlign
                                        , items =
                                            [ DRef ("q_" ++ mangle key)
                                            , DWord (List.length lambda.params)
                                            , DWord 0
                                            , DZero (RtLayout.descTotalBytes - RtLayout.descCacheOffset)
                                            ]
                                        , export_ = False
                                        }

                                _ ->
                                    Nothing

                        Nothing ->
                            Nothing
                )
                surfaceKeys

        ( metaDatas, metaFuncs ) =
            metaTable (List.filter (\p -> surfaceEntry p.entryKey) pendings)
    in
    { layout = s.c.layout
    , types = []
    , datas =
        List.reverse s.c.datas
            ++ globalDescs
            ++ metaDatas
            -- stage 6 B0: the frame machinery's freelist/frame_top globals.
            -- B4 closed the hatch, so the block is unconditional (the Mid
            -- frame pair always reads rt_glob).
            ++ [ globBlockData ]
    , funcs = funcs ++ metaFuncs
    }


-- A pending's entry key names a SURFACE defun (Rt.* entries are internal —
-- see finishModule's Rt filter).
surfaceEntry : Maybe String -> Bool
surfaceEntry mkey =
    case mkey of
        Just k ->
            not (isRtKey k)

        Nothing ->
            True


-- ================= FM-2: TEMP-SLOT COALESCING =================
-- Every temporary Lower hands out gets its OWN frame slot (`freshSlot`), so a
-- defun's frame is as wide as the total number of temporaries it ever mentions
-- (MEASURED on the seed: 236,886 slot temps, median 16 slots/defun, p90 88).
-- This pass renumbers the TEMP TAIL — the slots the counter handed out — so two
-- slots whose live ranges are disjoint share one index.  The reserved prefix
-- (result + params + captures, `PendingFunc.slotPrefix`) never moves: the
-- prologue's param/capture copies are emitted from ABI indices AFTER this pass
-- runs, so those slots must keep the indices the prologue will write.
--
-- THE GC INVARIANT IS PRESERVED BY CONSTRUCTION, because the remap is a
-- BIJECTION ON WRITES: a full-width store to `%s<k>` becomes a full-width store
-- to `%s<pi(k)>`, so "covered" moves with the write and `liveBumpPass` (which
-- runs on the REMAPPED body, below) stays sound.  A reused slot holding a DEAD
-- Value is scan-safe — any full-width word is a tagged Value, so the collector
-- keeps garbage one collection longer.  Stated, not hidden.
--
-- WHAT MAY BE RENUMBERED AT ALL — the soundness rule, and the one attempt 1
-- got wrong.  A slot is COALESCIBLE only if its ADDRESS is never computed and
-- never used as a value:
--
--   * its address is never an operand of a `Bin`/`Cmp`/`Unary`, never a stored
--     value, never a call/tcall argument, never a `ret`/`jnz` operand — i.e. the
--     only references to it are the ADDRESS operand of a `load`/`store`/`blit`;
--   * it is not a member of an INTERIOR-ADDRESS REGION: a temp derived from a
--     slot address (`%s9_1 =l add %s9, 8` — the emitter's staging blocks,
--     boxed cells and payload words) means "the storage at base + 8j", so the
--     whole interval [base, base+j] must keep its RELATIVE geometry.  A region
--     member is therefore pinned to its own index (which keeps every derived
--     address correct without rewriting a single one — the derivation is
--     relative to a base that does not move).
--
-- Anything else is PINNED (identity, never shared, never moved).  That is
-- deliberately blunt: the RtGeneric/lean ABIs hand slot addresses to callees
-- (sret/out-params, the alloc seats, `Rt.con`'s staged arg array, a slot
-- address boxed as a number payload), so a callee can write storage this
-- analysis never sees, and a MOVED address that a program observes (the word
-- arm boxes slot addresses as number payloads) would change an answer.  Pinning
-- costs the win on those slots and buys the correctness argument: the pass
-- never reasons about an address it cannot see the whole life of.
--
-- MEASURED on the seed (5810 defuns, 237,262 slots): 103,624 slots (43.7%) are
-- pinned under this rule — 5 per defun median — and 133,638 are coalescible.
--
-- DETERMINISM: intervals are built from a total instruction order, buckets are
-- walked by ascending index, and a bucket's slots are read in ascending slot
-- order.  No `Set.fold` over a Dict decides an order, and the subset has no
-- `List.sort` (the bucket walk IS the sort).
coalesceTempsOn : Bool
coalesceTempsOn =
    True


{-| THE BISECT HATCH: an allow-list of emitted defun symbols (`PendingFunc.func.name`).
`[]` means "coalesce every defun"; a non-empty list coalesces ONLY the named
defuns and gives every other one the identity remap, which is how a culprit
defun is isolated one binary search at a time without moving anything else.
-}
coalesceOnly : List String
coalesceOnly =
    []


{-| THE OBSERVED-BLOCK MOVE (P4), and its bisect hatch in the same shape as
`coalesceTempsOn`/`coalesceOnly`: with this `False` an observed slot's block is
pinned where the emitter left it (the pre-P4 layout), which is the exact
rollback the corpus attribution compares the new layout against.

A top-level constant rather than a `Flags` field: the coalescer sits BELOW
`lowerWith`'s argument list, and threading a flag would move Main.elm, run.js,
selfhost/NativeMain.elm and TestMain's four flag records — outside this unit's
file set, for a hatch whose whole use is a bisect.  This file's own hatches are
constants for the same reason.
-}
slotGapColor : Bool
slotGapColor =
    True


coalescePending : RtLayout.ValLayout -> PendingFunc -> PendingFunc
coalescePending layout pending =
    let
        nslots =
            pending.nslots

        valBytes =
            layout.valSizeBytes
    in
    if not coalesceTempsOn || not (wordArmLayout layout) || nslots <= 0 then
        pending

    else if not (List.isEmpty coalesceOnly) && not (List.member pending.func.name coalesceOnly) then
        pending

    else
        let
            blocks =
                pending.func.blocks

            addr =
                slotAddrMap valBytes nslots blocks

            ( observed, regions, escaped ) =
                slotClassify valBytes nslots addr blocks

            -- SLOT LAYOUT (w32): a machine-word result cell occupies slots
            -- `k`/`k+1`, and its 8-byte access must keep them ADJACENT, so both
            -- are held where they are — the same treatment an OBSERVED slot
            -- gets, without the observed-set's suffix rule (which would switch
            -- coalescing off entirely for every defun that carries such a cell).
            widePinned =
                case pending.wideRetSlot of
                    Just k ->
                        Set.fromList [ k, k + 1 ]

                    Nothing ->
                        Set.empty
        in
        if escaped then
            -- An address outside the slot area: the frame must keep its size, or
            -- the derived address would point past the block `alloc8` reserves.
            pending

        else
            let
                prefix =
                    pending.slotPrefix

                -- THE BLOCK GRAPH, BUILT ONCE for the two analyses that walk it
                -- (this pass needs the successors, `liveBumpPass` the
                -- predecessors); each of them used to rebuild both.
                cfg =
                    blockCfg blocks

                ivs =
                    slotIntervals cfg valBytes nslots prefix addr blocks

                -- The regions as MAXIMAL RUNS of consecutive region slots, so two
                -- derived addresses that touch move as one block.
                runs =
                    regionRuns nslots regions

                ( pinned, units ) =
                    slotUnits nslots prefix observed widePinned runs ivs

                taken =
                    Set.union pinned (Set.fromList (List.range 0 (prefix - 1)))

                plan =
                    colorUnits nslots taken units

                rename k =
                    Maybe.withDefault k (Dict.get k plan)

                names =
                    Dict.fromList
                        (List.concatMap
                            (\u ->
                                List.map
                                    (\i ->
                                        ( slotTmp (unitBase u + i)
                                        , slotTmp (rename (unitBase u) + i)
                                        )
                                    )
                                    (List.range 0 (unitWidth u - 1))
                            )
                            units
                        )

                mapped =
                    List.map
                        (\b ->
                            { b
                                | body = List.map (mapInstSlots names) b.body
                                , jump = mapJumpSlots names b.jump
                            }
                        )
                        blocks

                top =
                    List.foldl (\u acc -> max acc (rename (unitBase u) + unitWidth u - 1))
                        (Dict.foldl (\_ v acc -> max acc v) (max 0 (prefix - 1)) plan)
                        units

                newN =
                    1
                        + List.foldl (\k acc -> max acc k) top (Set.toList pinned)

                fn =
                    pending.func
            in
            { pending
                | func = { fn | blocks = mapped }
                , nslots = newN
            }


-- Every temp that holds a frame address, as `temp -> byte offset from %f`.
-- Seeded with the prologue's own slot defs (`%s<i> =l add %f, 8*i`) because the
-- prologue is emitted AFTER the body walk, and with `%f` itself at 0.  A temp
-- assigned two different offsets keeps the LAST one (SSA temps are assigned
-- once, so this cannot happen for a well-formed body).
slotAddrMap : Int -> Int -> List Block -> Dict String Int
slotAddrMap valBytes nslots blocks =
    let
        step inst d =
            case inst of
                Bin (Just t) L Add a b ->
                    case addOffset d a b of
                        Just off ->
                            Dict.insert t off d

                        Nothing ->
                            d

                _ ->
                    d
    in
    List.foldl (\i d -> Dict.insert (slotTmp i) (valBytes * i) d)
        (List.foldl step (Dict.singleton "f" 0) (List.concatMap .body blocks))
        (List.range 0 (nslots - 1))


addOffset : Dict String Int -> Il.Arg -> Il.Arg -> Maybe Int
addOffset d a b =
    case ( argOffset d a, argOffset d b ) of
        ( Just oa, Nothing ) ->
            case b of
                Il.Con k ->
                    Just (oa + k)

                _ ->
                    Nothing

        ( Nothing, Just ob ) ->
            case a of
                Il.Con k ->
                    Just (k + ob)

                _ ->
                    Nothing

        _ ->
            Nothing


argOffset : Dict String Int -> Il.Arg -> Maybe Int
argOffset d a =
    case a of
        Il.Tmp t ->
            Dict.get t d

        _ ->
            Nothing


-- ========================= SLOT BITSETS (EMIT-1) =========================
--
-- A SET OF SLOT INDICES is a bitset: `Array Int`, `bsWordBits` slots per word,
-- slot `k` in word `k // bsWordBits` at bit `modBy bsWordBits k`.  The two
-- slot analyses below merge sets once per predecessor per sweep over up to
-- 1,733 slots (ledger #346), which is where the emit's Dict/Set tree traffic
-- came from: a merge was one tree node per element, and now it is one word per
-- `bsWordBits` elements.
--
-- 31 BITS PER WORD, NOT 64, and that is not an arbitrary number.  Elm's
-- `Bitwise` is the 32-bit JS operators, so bit 31 is a SIGN bit: a word with it
-- set is a negative Int, and the SELFHOST's own backend (which compiles this
-- file) is free to implement the same operators at 64 bits.  Capping the word
-- at 31 bits keeps every value in `[0, 2^31)` and every `and`/`or`/`xor`/shift
-- identical under BOTH implementations.
--
-- CAPACITY IS AN INVARIANT: every bitset one analysis compares is built with
-- the same capacity, and an index at or past it is DROPPED (`Array.set` out of
-- range is a no-op).  Each analysis picks a capacity that covers every index it
-- can produce, so nothing it can decide is dropped.
bsWordBits : Int
bsWordBits =
    31


bsWords : Int -> Int
bsWords n =
    (n + bsWordBits - 1) // bsWordBits


bsEmpty : Int -> Array Int
bsEmpty n =
    Array.repeat (bsWords n) 0


-- 31 bits set, the whole word.
bsFullWord : Int
bsFullWord =
    2147483647


-- EVERY member in `[0, n)`: the lattice TOP the forward MUST analysis starts
-- from.  The last word carries only the bits that exist, so no member above
-- `n - 1` can appear — a phantom member would make `bumpOf` name a slot that is
-- not there.
bsAll : Int -> Array Int
bsAll n =
    let
        words =
            bsWords n

        lastBits =
            n - (words - 1) * bsWordBits

        lastMask =
            if lastBits == bsWordBits then
                bsFullWord

            else
                (Bitwise.shiftLeftBy lastBits 1) - 1

        go i acc =
            if i >= words then
                acc

            else if i == words - 1 then
                go (i + 1) (Array.set i lastMask acc)

            else
                go (i + 1) (Array.set i bsFullWord acc)
    in
    go 0 (bsEmpty n)


bsMask : Int -> Int
bsMask k =
    Bitwise.shiftLeftBy (modBy bsWordBits k) 1


bsMember : Int -> Array Int -> Bool
bsMember k bs =
    if k < 0 then
        False

    else
        case Array.get (k // bsWordBits) bs of
            Just w ->
                Bitwise.and w (bsMask k) /= 0

            Nothing ->
                False


bsInsert : Int -> Array Int -> Array Int
bsInsert k bs =
    if k < 0 then
        bs

    else
        case Array.get (k // bsWordBits) bs of
            Just w ->
                if Bitwise.or w (bsMask k) == w then
                    bs

                else
                    Array.set (k // bsWordBits) (Bitwise.or w (bsMask k)) bs

            Nothing ->
                bs


bsRemove : Int -> Array Int -> Array Int
bsRemove k bs =
    if k < 0 then
        bs

    else
        case Array.get (k // bsWordBits) bs of
            Just w ->
                if Bitwise.and w (bsMask k) == 0 then
                    bs

                else
                    Array.set (k // bsWordBits) (Bitwise.and w (Bitwise.complement (bsMask k))) bs

            Nothing ->
                bs


bsFromList : Int -> List Int -> Array Int
bsFromList cap ks =
    List.foldl (\k acc -> bsInsert k acc) (bsEmpty cap) ks


-- Word-wise combine.  A word whose answer EQUALS the left operand's is left
-- alone, so `bsUnion acc empty` returns `acc` itself (no allocation) and an
-- unchanged block state is the same Array it was.  `b` is read with a 0
-- default: the capacity invariant makes the two lengths equal, and a short `b`
-- would mean "no bits there".
bsZip : (Int -> Int -> Int) -> Array Int -> Array Int -> Array Int
bsZip f a b =
    let
        n =
            Array.length a

        go i acc =
            if i >= n then
                acc

            else
                let
                    wa =
                        Maybe.withDefault 0 (Array.get i acc)

                    wb =
                        Maybe.withDefault 0 (Array.get i b)

                    w =
                        f wa wb
                in
                if w == wa then
                    go (i + 1) acc

                else
                    go (i + 1) (Array.set i w acc)
    in
    go 0 a


bsUnion : Array Int -> Array Int -> Array Int
bsUnion a b =
    bsZip Bitwise.or a b


bsInter : Array Int -> Array Int -> Array Int
bsInter a b =
    bsZip Bitwise.and a b


-- THE POPCOUNT, by the standard SWAR ladder over 31 bits (every intermediate
-- stays below 2^31, so the 32-bit and 64-bit readings agree).  THE LADDER IS
-- SEQUENTIAL, and the last two folds are where that matters: each fold adds
-- BYTE SUMS, so the 16-bit fold must read the RESULT of the 8-bit one.  Reading
-- all three terms off `x3` sums byte0+byte1+byte2 and drops byte3 — bits 24..30
-- of every 31-bit word, i.e. exactly the slots at index 24..30 (mod 31) — and
-- this popcount is the ONLY convergence test of both slot fixpoints, so the
-- undercount stops a fixpoint early instead of failing loudly.
bsPopcountWord : Int -> Int
bsPopcountWord w =
    let
        x1 =
            w - Bitwise.and (Bitwise.shiftRightZfBy 1 w) 1431655765

        x2 =
            Bitwise.and x1 858993459 + Bitwise.and (Bitwise.shiftRightZfBy 2 x1) 858993459

        x3 =
            Bitwise.and (x2 + Bitwise.shiftRightZfBy 4 x2) 252645135

        x4 =
            x3 + Bitwise.shiftRightZfBy 8 x3
    in
    Bitwise.and (x4 + Bitwise.shiftRightZfBy 16 x4) 63


bsPopcount : Array Int -> Int
bsPopcount bs =
    let
        n =
            Array.length bs

        go i acc =
            if i >= n then
                acc

            else
                go (i + 1) (acc + bsPopcountWord (Maybe.withDefault 0 (Array.get i bs)))
    in
    go 0 0


bsTopBit : Int -> Int
bsTopBit w =
    if w >= 65536 then
        16 + bsTopBit (Bitwise.shiftRightZfBy 16 w)

    else if w >= 256 then
        8 + bsTopBit (Bitwise.shiftRightZfBy 8 w)

    else if w >= 16 then
        4 + bsTopBit (Bitwise.shiftRightZfBy 4 w)

    else if w >= 4 then
        2 + bsTopBit (Bitwise.shiftRightZfBy 2 w)

    else if w >= 2 then
        1 + bsTopBit (Bitwise.shiftRightZfBy 1 w)

    else
        0


-- 1 + the highest member, or 0 for the empty set (the `bumpOf` fold, without
-- the fold).
bsHighestPlus1 : Array Int -> Int
bsHighestPlus1 bs =
    let
        go i =
            if i < 0 then
                0

            else
                let
                    w =
                        Maybe.withDefault 0 (Array.get i bs)
                in
                if w == 0 then
                    go (i - 1)

                else
                    i * bsWordBits + bsTopBit w + 1
    in
    go (Array.length bs - 1)


-- The members, ASCENDING (the order `Set.toList` gives, which is what the
-- callers' `note`/order-sensitive consumers were written against).
bsToList : Array Int -> List Int
bsToList bs =
    let
        n =
            Array.length bs

        bits base w acc =
            if w == 0 then
                acc

            else if Bitwise.and w 1 == 1 then
                bits (base + 1) (Bitwise.shiftRightZfBy 1 w) (base :: acc)

            else
                bits (base + 1) (Bitwise.shiftRightZfBy 1 w) acc

        go i acc =
            if i >= n then
                List.reverse acc

            else
                go (i + 1) (bits (i * bsWordBits) (Maybe.withDefault 0 (Array.get i bs)) acc)
    in
    go 0 []


-- The low `bit` bits, as a value in [0, 2^31).
lowBits : Int -> Int
lowBits bit =
    (Bitwise.shiftLeftBy bit 1) - 1


-- The index of the LOWEST set bit of a NON-ZERO 31-bit word.
lowestBit : Int -> Int
lowestBit z =
    if Bitwise.and z 65535 == 0 then
        16 + lowestBit (Bitwise.shiftRightZfBy 16 z)

    else if Bitwise.and z 255 == 0 then
        8 + lowestBit (Bitwise.shiftRightZfBy 8 z)

    else if Bitwise.and z 15 == 0 then
        4 + lowestBit (Bitwise.shiftRightZfBy 4 z)

    else if Bitwise.and z 3 == 0 then
        2 + lowestBit (Bitwise.shiftRightZfBy 2 z)

    else if Bitwise.and z 1 == 0 then
        1

    else
        0


bsWindowFree : Int -> Int -> Array Int -> Bool
bsWindowFree k end bs =
    if k > end then
        True

    else if bsMember k bs then
        False

    else
        bsWindowFree (k + 1) end bs


{-| ONE defun's block graph, built ONCE and threaded to every pass that walks it
(`slotIntervals` needs the successors, `liveBumpPass` the predecessors too).
`first` is the entry block's label, which both analyses treat specially.
-}
type alias BlockCfg =
    { succs : Dict String (List String)
    , preds : Dict String (List String)
    , entry : String
    }


blockCfg : List Block -> BlockCfg
blockCfg blocks =
    let
        labels =
            List.map .label blocks

        succOf b =
            case b.jump of
                Jmp l ->
                    [ l ]

                Jnz _ t f ->
                    [ t, f ]

                Fallthrough ->
                    nextLabel labels b.label

                Ret _ ->
                    []

                Hlt ->
                    []

        succs =
            Dict.fromList (List.map (\b -> ( b.label, succOf b )) blocks)

        preds =
            List.foldl
                (\b acc ->
                    List.foldl
                        (\s acc2 ->
                            Dict.insert s
                                (b.label :: Maybe.withDefault [] (Dict.get s acc2))
                                acc2
                        )
                        acc
                        (succOf b)
                )
                (Dict.fromList (List.map (\b -> ( b.label, [] )) blocks))
                blocks

        entry =
            case blocks of
                b :: _ ->
                    b.label

                [] ->
                    ""
    in
    { succs = succs, preds = preds, entry = entry }



{-| One allocatable unit: a slot, or a REGION of `width` consecutive slots that
must keep its internal geometry.  `lo`/`hi` are the unit's live range over the
total instruction order (`slotIntervals`).
-}
type alias SlotUnit =
    { base : Int
    , width : Int
    , lo : Int
    , hi : Int
    }


-- FIELD ACCESS GOES THROUGH NAMED FUNCTIONS, not `u.base`: the SELFHOST
-- (Osier's own type checker, which compiles this file) infers a record from the
-- expression that built it and answers "record does not have field base" on a
-- field read through a lambda-bound value (MEASURED: tools/qbe-bootstrap.sh
-- --status refused the emit at exactly such a read).  An annotation on the
-- function is what pins it.
unitBase : SlotUnit -> Int
unitBase u =
    u.base


unitWidth : SlotUnit -> Int
unitWidth u =
    u.width


unitLo : SlotUnit -> Int
unitLo u =
    u.lo


unitHi : SlotUnit -> Int
unitHi u =
    u.hi


setUnitBase : Int -> SlotUnit -> SlotUnit
setUnitBase b u =
    { base = b, width = u.width, lo = u.lo, hi = u.hi }


{-| Which slots may be renumbered, and which may not be touched at all.

`observed` is the IMMOVABLE set: a slot whose address becomes a VALUE this defun
can see.  The word arm really does this — `reboxArg`'s payload store, and
`%t33 =l shl %s9, 3` / `%t35 =w ceql %t34, %s9` / `Rt.boxInt(l %s9)` in the
staged interpreter — so moving such a slot would change an answer.  Identity.

`regions` are the interior-address intervals: `%s9_1 =l add %s9, 8` names the
storage at base + 8j, so [base, base+j] must keep its RELATIVE geometry.  A
region moves as a BLOCK or not at all, and a region containing an observed slot
is immovable.

A POINTER use (a call/tcall argument, a load/store address, a blit operand) is
NOT an observation: the callee reads (and may write) ONE word at that address —
the lean ABI's `payload(%a<i>, 0)` — and `slotIntervals` already marks such a
slot live at the call, so sharing it with a value that is dead there is exactly
as sound as sharing any other slot.  Treating a call's write as NOT a def is
the conservative direction (the old value stays live across the call).
-}
slotClassify : Int -> Int -> Dict String Int -> List Block -> ( Set Int, Set Int, Bool )
slotClassify valBytes nslots addr blocks =
    let
        inFrame off =
            off >= 0 && off < valBytes * nslots

        slotOfArg a =
            case argOffset addr a of
                Just off ->
                    if inFrame off then
                        Just (off // valBytes)

                    else
                        Nothing

                Nothing ->
                    Nothing

        escOf esc a =
            case argOffset addr a of
                Just off ->
                    if inFrame off then
                        esc

                    else
                        True

                Nothing ->
                    esc

        derivedPair a b =
            case ( a, b ) of
                ( Il.Tmp ta, Il.Con _ ) ->
                    Dict.member ta addr

                ( Il.Con _, Il.Tmp tb ) ->
                    Dict.member tb addr

                _ ->
                    False

        -- (operand, is it an OBSERVED value rather than a pointer use)
        ops inst =
            case inst of
                Bin _ _ Add a b ->
                    if derivedPair a b then
                        [ ( a, False ), ( b, False ) ]

                    else
                        [ ( a, True ), ( b, True ) ]

                Bin _ _ _ a b ->
                    [ ( a, True ), ( b, True ) ]

                Cmp _ _ _ a b ->
                    [ ( a, True ), ( b, True ) ]

                Unary _ _ _ a ->
                    [ ( a, True ) ]

                Load _ _ _ a ->
                    [ ( a, False ) ]

                Store _ v a ->
                    [ ( v, True ), ( a, False ) ]

                Blit s d _ ->
                    [ ( s, False ), ( d, False ) ]

                Call _ _ t args ->
                    ( t, True ) :: List.map (\x -> ( x, False )) (List.filterMap callArgOperand args)

                TailCall _ t args ->
                    ( t, True ) :: List.map (\x -> ( x, False )) (List.filterMap callArgOperand args)

                _ ->
                    []

        jumpOps j =
            case j of
                Jnz a _ _ ->
                    [ ( a, True ) ]

                Ret (Just a) ->
                    [ ( a, True ) ]

                _ ->
                    []

        addRegion acc baseName k =
            case Dict.get baseName addr of
                Just off ->
                    if baseName == "f" then
                        Set.insert ((off + k) // valBytes) acc

                    else
                        Set.union acc
                            (Set.fromList
                                (List.range (min (off // valBytes) ((off + k) // valBytes))
                                    (max (off // valBytes) ((off + k) // valBytes))
                                )
                            )

                Nothing ->
                    acc

        regionStep inst acc =
            case inst of
                Bin _ L Add a b ->
                    case ( a, b ) of
                        ( Il.Tmp ta, Il.Con k ) ->
                            addRegion acc ta k

                        ( Il.Con k, Il.Tmp tb ) ->
                            addRegion acc tb k

                        _ ->
                            acc

                _ ->
                    acc

        stepBlock b ( obs, esc ) =
            List.foldl
                (\( a, isObs ) ( o0, e0 ) ->
                    ( if isObs then
                        case slotOfArg a of
                            Just k ->
                                Set.insert k o0

                            Nothing ->
                                o0

                      else
                        o0
                    , escOf e0 a
                    )
                )
                ( obs, esc )
                (List.concatMap ops b.body ++ jumpOps b.jump)
    in
    ( List.foldl stepBlock ( Set.empty, False ) blocks
        |> Tuple.first
    , List.foldl regionStep Set.empty (List.concatMap .body blocks)
    , List.foldl stepBlock ( Set.empty, False ) blocks
        |> Tuple.second
    )


-- The region set as MAXIMAL RUNS of consecutive slots, so two derived addresses
-- that touch move as one block.  A run is found by walking the slot indices, so
-- no sort is needed.
regionRuns : Int -> Set Int -> List ( Int, Int )
regionRuns nslots regSet =
    let
        go k open acc =
            if k >= nslots then
                case open of
                    Just s ->
                        ( s, nslots - 1 ) :: acc

                    Nothing ->
                        acc

            else if Set.member k regSet then
                case open of
                    Just s ->
                        go (k + 1) (Just s) acc

                    Nothing ->
                        go (k + 1) (Just k) acc

            else
                case open of
                    Just s ->
                        go (k + 1) Nothing (( s, k - 1 ) :: acc)

                    Nothing ->
                        go (k + 1) Nothing acc
    in
    List.reverse (go 0 Nothing [])


{-| The allocatable units, plus the slots that stay where they are: every member
of a region that contains a WIDE slot (`wide`: a machine-word result cell's two
halves, slot layout w32), and (added by the caller) the reserved prefix.

THE ONE BLOCK THAT TRAVELS WHOLE (P4).  A slot whose address is OBSERVED — a
bounding of it as a VALUE, which on the word arm is `Rt.closure(desc, capBase,
cnt)`'s capBase and `Rt.con`'s staged arg array — is the BASE of a block a
CALLEE reads at a stride this analysis cannot see: `cnt` is a runtime number,
`stageSlots` builds the block out of consecutive `freshSlot`s and passes only
the base, so the extent is not in the IL.  The block's slots must therefore keep
their RELATIVE geometry.

That is not a reason to pin them where the emitter left them, and pinning them
there is what costs the frame: an observed slot sits at a HIGH index (the
staging block is created late), and every slot below it that the analysis could
not place then stays as padding.  MEASURED on the selfhost before this change:
`Lower.rawIntOfW` allocated 299 slots and used 23 — the gap was slots 10..285,
contiguous and interior; 635 selfhost defuns carry such a gap.  So the block is
ONE unit of that width, and it is placed like any other unit: first-fit, at the
LOWEST free window at or after the reserved prefix.  Everything below it that is
dead is then gone from the frame (and from `slotDefs` and the zero stores,
which `withPrologue` generates from the post-pass slot count).

THE INTERVAL IS THE WHOLE FUNCTION (`lo = 0`, `hi = the last index in it`): the
block's extent is a runtime count, so no other unit may be placed inside its
window at ANY point, not just while the observed slot's own interval is live.

THE FIXED POINT.  A region that reaches into the block must travel WITH it — a
derived address reads across the pair, so a block base between a run's two ends
would split one geometry in two.  `settle` therefore pulls the base down to the
start of any run that ends at or above it, until no run straddles it.  It
terminates (each round strictly lowers the base, 0 is the floor).

THE ONE FALLBACK.  The reserved prefix is immovable, so a region that reaches
BELOW it cannot be carried by the block: that defun keeps the pre-P4 layout
(everything from the lowest observed slot up stays pinned).  MEASURED on the
corpus and the selfhost: no defun takes this arm.
-}
slotUnits : Int -> Int -> Set Int -> Set Int -> List ( Int, Int ) -> Dict Int ( Int, Int ) -> ( Set Int, List SlotUnit )
slotUnits nslots prefix observed wide runs ivs =
    let
        inRun k =
            List.any (\( a, b ) -> k >= a && k <= b) runs

        rangeIv a b =
            List.foldl
                (\k acc ->
                    case Dict.get k ivs of
                        Just ( lo, hi ) ->
                            case acc of
                                Just ( x, y ) ->
                                    Just ( min x lo, max y hi )

                                Nothing ->
                                    Just ( lo, hi )

                        Nothing ->
                            acc
                )
                Nothing
                (List.range a b)

        -- The lowest observed slot: the block starts at it or below.
        suffix =
            Set.foldl (\k acc -> min acc k) nslots observed

        settle base =
            let
                next =
                    List.foldl (\( a, b ) acc -> if b >= base then min acc a else acc) base (runs ++ wideRuns)
            in
            if next == base then
                base

            else
                settle next

        -- A wide result cell's two halves are a two-slot region: the block may
        -- not start between them (they are also pinned below, which is a belt
        -- and not the argument — `wide` is EMPTY on the 8-byte arm, where a slot
        -- IS a machine word, so only the botched layout of the w32 arm could
        -- ever reach it).
        wideRuns =
            Set.foldl
                (\k acc ->
                    if Set.member (k + 1) wide then
                        ( k, k + 1 ) :: acc

                    else
                        acc
                )
                []
                wide

        blockLo =
            if slotGapColor then
                settle suffix

            else
                suffix

        freeBlock =
            slotGapColor && suffix < nslots && blockLo >= prefix

        blockBase =
            if freeBlock then
                blockLo

            else
                suffix

        wholeHi =
            Dict.foldl (\_ ( _, hi ) acc -> max acc hi) 0 ivs

        blockUnit =
            if freeBlock then
                [ { base = blockBase, width = nslots - blockBase, lo = 0, hi = wholeHi } ]

            else
                []

        -- One half of a wide result cell may not move on its own: the two
        -- halves must stay adjacent.  (The block carries a wide cell that sits
        -- inside it, which keeps them adjacent by construction.)
        held k =
            Set.member k wide

        stepRun ( a, b ) ( pin, us ) =
            if a < prefix || List.any held (List.range a b) then
                ( Set.union pin (Set.fromList (List.range a b)), us )

            else if b >= blockBase then
                if freeBlock then
                    ( pin, us )

                else
                    ( Set.union pin (Set.fromList (List.range a b)), us )

            else
                case rangeIv a b of
                    Just ( lo, hi ) ->
                        ( pin, { base = a, width = b - a + 1, lo = lo, hi = hi } :: us )

                    Nothing ->
                        ( pin, us )

        stepSlot k ( pin, us ) =
            if inRun k then
                ( pin, us )

            else if k < prefix || held k then
                ( Set.insert k pin, us )

            else if k >= blockBase then
                if freeBlock then
                    ( pin, us )

                else
                    ( Set.insert k pin, us )

            else
                case Dict.get k ivs of
                    Just ( lo, hi ) ->
                        ( pin, { base = k, width = 1, lo = lo, hi = hi } :: us )

                    Nothing ->
                        ( pin, us )

        ( pins, units ) =
            List.foldl stepSlot
                (List.foldl stepRun ( Set.fromList (List.range 0 (prefix - 1)), blockUnit ) runs)
                (List.range 0 (nslots - 1))
    in
    ( pins, List.reverse units )


{-| Live ranges as `[lo, hi]` over ONE total order: block start offsets in
EMISSION order, instruction index within the block, and the block's END for the
jump.  The dataflow is the ordinary backward UNION may-live fixpoint (the mirror
of `liveBumpPass`'s forward MUST), which is what makes a WRAPPING range sound: a
value written at the loop's tail and read at its head is live-in at the head, so
its interval starts at the head's first index and ends at the tail's last one,
covering the back edge that a first-mention/last-mention interval misses.

The entry block's live-in is the PREFIX, not the empty set: the prologue writes
the result, param and capture slots before the first body instruction, so those
slots hold values from index 0.
-}
slotIntervals : BlockCfg -> Int -> Int -> Int -> Dict String Int -> List Block -> Dict Int ( Int, Int )
slotIntervals cfg valBytes nslots prefix addr blocks =
    let
        -- CAPACITY: every real slot is below `nslots`, and the only index above
        -- it this walk can produce is a `Blit` source range's END (a range that
        -- reaches the frame's last byte).  A derived ADDRESS past the frame end
        -- is not in play here: `slotClassify` marks such a defun `escaped` and
        -- the caller skips coalescing outright.  A blit-range end is never a
        -- unit (units are built from indices below `nslots`), so dropping it
        -- changes no decision — it only keeps a term out of the convergence
        -- weight.
        cap =
            nslots

        emptyBs =
            bsEmpty cap

        starts =
            Tuple.second
                (List.foldl
                    (\b ( i, acc ) ->
                        ( i + List.length b.body + 1
                        , Dict.insert b.label ( i, List.length b.body ) acc
                        )
                    )
                    ( 0, Dict.empty )
                    blocks
                )

        startOf lbl =
            Maybe.withDefault ( 0, 0 ) (Dict.get lbl starts)

        -- The slot indices an ARG names.  Possibly repeated, which is harmless:
        -- re-inserting a member is a no-op and `note` only takes a min/max.
        slotOf a =
            case argOffset addr a of
                Just off ->
                    [ off // valBytes ]

                Nothing ->
                    []

        slotRange a n =
            case argOffset addr a of
                Just off ->
                    if n <= 0 then
                        []

                    else
                        List.range (off // valBytes) ((off + n - 1) // valBytes)

                Nothing ->
                    []

        callSlots t args =
            slotOf t
                ++ List.concatMap slotOf (List.filterMap callArgOperand args)

        uses inst =
            case inst of
                Load _ _ _ a ->
                    slotOf a

                Store _ v _ ->
                    -- The ADDRESS operand is a pointer, not a read of the
                    -- storage: a store DEFINES its slot and needs nothing of
                    -- the old value.  Counting it as a use (as Liveness.elm
                    -- does, for a different question) would extend every
                    -- written slot back to its block's first instruction and
                    -- collapse the sharing this pass exists for.
                    slotOf v

                Blit s _ n ->
                    slotRange s n

                Call _ _ t args ->
                    callSlots t args

                TailCall _ t args ->
                    callSlots t args

                Bin _ _ _ a b ->
                    slotOf a ++ slotOf b

                Cmp _ _ _ a b ->
                    slotOf a ++ slotOf b

                Unary _ _ _ a ->
                    slotOf a

                _ ->
                    []

        defs inst =
            case inst of
                Store _ _ a ->
                    slotOf a

                Blit _ d n ->
                    slotRange d n

                _ ->
                    []

        jumpUses j =
            case j of
                Jnz a _ _ ->
                    slotOf a

                Ret (Just a) ->
                    slotOf a

                _ ->
                    []

        -- PER-INSTRUCTION FACTS, READ OFF THE BODY ONCE.  `uses`/`defs` are two
        -- or three `argOffset` tree walks each, and the fixpoint re-reads every
        -- instruction of every block on every sweep; the masks never change, so
        -- they are computed once here and the sweeps only merge them.
        stepMap =
            Dict.fromList
                (List.map
                    (\b -> ( b.label, List.map (\i -> ( defs i, uses i )) b.body ))
                    blocks
                )

        transfer live steps =
            List.foldl
                (\( ds, us ) acc ->
                    List.foldl (\k a -> bsInsert k a)
                        (List.foldl (\k a -> bsRemove k a) acc ds)
                        us
                )
                live
                (List.reverse steps)

        outOf st b =
            List.foldl (\s acc -> bsUnion acc (Maybe.withDefault emptyBs (Dict.get s st)))
                (List.foldl (\k a -> bsInsert k a) emptyBs (jumpUses b.jump))
                (Maybe.withDefault [] (Dict.get b.label cfg.succs))

        -- The ENTRY block's live-in seed: the prologue's ABI writes.  Declared
        -- BEFORE `sweep` because OSIER'S OWN CHECKER (which compiles this file)
        -- resolves a `let` binding only after its definition — a forward
        -- reference at the same level answers "unknown name" (MEASURED: it
        -- refused the selfhost emit at exactly this line).
        seed =
            List.foldl (\k a -> bsInsert k a) emptyBs (List.range 0 (prefix - 1))

        -- SWEPT IN REVERSE EMISSION ORDER, because this is a BACKWARD analysis:
        -- a block's state comes from its successors, and the successors of a
        -- block are LATER in emission order.  Sweeping in emission order lets a
        -- fact travel one block per sweep — MEASURED: the compiler's own emit
        -- (4,015 defuns, some with thousands of blocks) took 4 minutes with the
        -- hatch off and more than 45 with it, entirely in this loop.  Reverse
        -- order is the Gauss-Seidel direction that converges in a couple of
        -- sweeps on reducible flow.
        --
        -- The ENTRY block's live-in keeps the PREFIX seed on every sweep: the
        -- prologue writes the result, param and capture slots before the first
        -- body instruction, so those slots hold values from index 0.
        sweep st =
            List.foldl
                (\b acc ->
                    let
                        fromBody =
                            transfer (outOf acc b) (Maybe.withDefault [] (Dict.get b.label stepMap))
                    in
                    Dict.insert b.label
                        (if b.label == cfg.entry then
                            bsUnion seed fromBody

                         else
                            fromBody
                        )
                        acc
                )
                st
                (List.reverse blocks)

        weight st =
            Dict.foldl (\_ v acc -> acc + bsPopcount v) 0 st

        settle fuel st =
            if fuel <= 0 then
                st

            else
                let
                    next =
                        sweep st
                in
                if weight next == weight st then
                    st

                else
                    settle (fuel - 1) next

        empty =
            Dict.fromList (List.map (\b -> ( b.label, emptyBs )) blocks)

        liveIn =
            settle ((List.length blocks + 1) * (nslots + 2) + 8)
                (Dict.insert cfg.entry seed empty)

        note k lo hi acc =
            case Dict.get k acc of
                Just ( a, b ) ->
                    Dict.insert k ( min a lo, max b hi ) acc

                Nothing ->
                    Dict.insert k ( lo, hi ) acc

        noteList ks lo hi acc =
            List.foldl (\k a -> note k lo hi a) acc ks

        blockIntervals b acc =
            let
                ( s0, len ) =
                    startOf b.label

                steps =
                    Maybe.withDefault [] (Dict.get b.label stepMap)

                acc1 =
                    List.foldl
                        (\( i, pair ) a ->
                            noteList (Tuple.first pair ++ Tuple.second pair) (s0 + i) (s0 + i) a
                        )
                        acc
                        (List.indexedMap (\i pair -> ( i, pair )) steps)

                acc2 =
                    noteList (bsToList (Maybe.withDefault emptyBs (Dict.get b.label liveIn))) s0 s0 acc1

                acc3 =
                    noteList (bsToList (outOf liveIn b)) (s0 + len) (s0 + len) acc2
            in
            acc3
    in
    List.foldl blockIntervals Dict.empty blocks


{-| Greedy block colouring in ascending start order: at every program point,
expire the units that ended before it, then give each unit starting here the
LOWEST base whose whole `[base, base+width-1]` run is neither permanently taken
(observed, pinned region, reserved prefix) nor held by a live unit.  Units that
touch do not share — a slot mentioned by the same instruction twice keeps one
index.
-}
colorUnits : Int -> Set Int -> List SlotUnit -> Dict Int Int
colorUnits nslots taken units =
    let
        buckets =
            List.foldl
                (\u d ->
                    Dict.insert (unitLo u) (u :: Maybe.withDefault [] (Dict.get (unitLo u) d)) d
                )
                Dict.empty
                units

        -- THE EVENT POINTS, not every instruction index: only a point where a
        -- unit STARTS can change the allocation, so the walk is over the
        -- distinct `lo` values (ascending, which is what `Set.toList` gives).
        -- Walking the whole instruction range instead is O(instructions) per
        -- defun and made the compiler's own 68 MB emit take >44 minutes
        -- (MEASURED; the emit is 4 minutes with the hatch off).
        points =
            Set.toList (Set.fromList (List.map unitLo units))

        -- THE OCCUPANCY IS MAINTAINED, NOT REBUILT.  `taken` never moves; a
        -- unit's run is SET when it is placed and CLEARED when it expires, so
        -- the walk costs one bit write per slot of the unit it is placing
        -- instead of re-folding every active unit into a fresh `Set` for every
        -- unit at every point (which is where the Dict/Set tree traffic inside
        -- this function came from).
        --
        -- CLEARING IS SOUND BECAUSE ACTIVE UNITS ARE PAIRWISE DISJOINT: each was
        -- placed in a run that no live unit held (the window test saw to that)
        -- and a `taken` member is never free, so an expiring unit's run holds no
        -- bit another live unit or `taken` owns.
        --
        -- THE OCCUPANCY MUST COVER EVERY INDEX FIRST-FIT CAN PLACE, and first-fit
        -- may legally place PAST the frame: fragmentation pushes a unit's base
        -- above `nslots`, and the planner has always allowed that (the old
        -- `Set`-based occupancy recorded those bits).  An `nslots`-wide bitset
        -- is therefore NOT enough — `bsInsert` past the array is a SILENT no-op,
        -- so the tail of such a unit goes unrecorded and the NEXT unit lands
        -- inside it (both live -> a silent clobber).  Every index below a placed
        -- base has an occupied bit within `maxWidth` of it, so a base is at most
        -- `maxWidth * (|taken| + sum of widths) <= maxWidth * nslots`; this
        -- capacity is that bound plus one whole unit of margin.
        maxWidth =
            List.foldl (\u m -> max m (unitWidth u)) 1 units

        cap =
            (maxWidth + 1) * nslots

        occ0 =
            bsFromList cap (Set.toList taken)

        clearRun k end occ =
            if k > end then
                occ

            else
                clearRun (k + 1) end (bsRemove k occ)

        setRun k end occ =
            if k > end then
                occ

            else
                setRun (k + 1) end (bsInsert k occ)

        -- THE LOWEST FREE INDEX AT OR AFTER `i`, word-wise.  Every word's unused
        -- high bits are zero, so a fully occupied occupancy answers the CAPACITY
        -- (`nwords * bsWordBits`, NOT `nslots`), which is past every base a
        -- placement can reach — exactly where the old scan-from-0 would have put
        -- the first free window once nothing below it is free.
        lowestFreeFrom i occ =
            let
                nwords =
                    Array.length occ

                firstWord =
                    i // bsWordBits

                freeIn k =
                    let
                        all =
                            bsFullWord - Maybe.withDefault 0 (Array.get k occ)
                    in
                    if k == firstWord then
                        Bitwise.and all (Bitwise.complement (lowBits (modBy bsWordBits i)))

                    else
                        all

                scan k =
                    if k >= nwords then
                        nwords * bsWordBits

                    else
                        let
                            z =
                                freeIn k
                        in
                        if z == 0 then
                            scan (k + 1)

                        else
                            k * bsWordBits + lowestBit z
            in
            if i <= 0 then
                scan 0

            else
                scan firstWord

        -- The first index at or after the cursor whose whole run is free.  The
        -- cursor is the LOWEST free index, and a free run's first index is free,
        -- so nothing below it can be the answer — the scan never has to start at
        -- 0 again.
        firstRun w i occ =
            if bsWindowFree i (i + w - 1) occ then
                i

            else
                firstRun w (i + 1) occ

        go ps active plan occ cur =
            case ps of
                [] ->
                    plan

                p :: rest ->
                    let
                        ( expiring, active1 ) =
                            List.partition (\a -> unitHi a < p) active

                        occ1 =
                            List.foldl
                                (\a acc -> clearRun (unitBase a) (unitBase a + unitWidth a - 1) acc)
                                occ
                                expiring

                        -- An expiring unit's base is the lowest index it frees,
                        -- and nothing else became free, so the cursor drops to
                        -- the lowest of those.
                        cur1 =
                            List.foldl (\a acc -> min acc (unitBase a)) cur expiring

                        -- A RECORD, not a 4-tuple: Elm has no 4-tuples, and a
                        -- nested tuple pattern is exactly what the subset's
                        -- pattern support gets wrong.
                        placed =
                            List.foldl
                                (\u acc ->
                                    let
                                        idx =
                                            firstRun (unitWidth u) acc.cur acc.occ

                                        filled =
                                            setRun idx (idx + unitWidth u - 1) acc.occ
                                    in
                                    { act = setUnitBase idx u :: acc.act
                                    , plan = Dict.insert (unitBase u) idx acc.plan
                                    , occ = filled
                                    , cur = lowestFreeFrom acc.cur filled
                                    }
                                )
                                { act = active1, plan = plan, occ = occ1, cur = cur1 }
                                (List.reverse (Maybe.withDefault [] (Dict.get p buckets)))
                    in
                    go rest placed.act placed.plan placed.occ placed.cur
    in
    go points [] Dict.empty occ0 (lowestFreeFrom 0 occ0)


-- The uniform rewrite: EVERY slot temp in every Inst AND every Jump, so the GC
-- invariant (`a full-width store to %s<k>` becomes one to `%s<pi(k)>`) holds by
-- construction.  Derived names (`s9_1`) are not keys here, and they do not need
-- to be: a derived address's base and target are both pinned, so the derivation
-- still spells the same storage.
mapInstSlots : Dict String String -> Inst -> Inst
mapInstSlots names inst =
    case inst of
        Bin d t op a b ->
            Bin d t op (mapArgSlots names a) (mapArgSlots names b)

        Cmp d t op a b ->
            Cmp d t op (mapArgSlots names a) (mapArgSlots names b)

        Load d t op a ->
            Load d t op (mapArgSlots names a)

        Store st v a ->
            Store st (mapArgSlots names v) (mapArgSlots names a)

        Blit s d n ->
            Blit (mapArgSlots names s) (mapArgSlots names d) n

        Call d tgt t args ->
            Call d tgt (mapArgSlots names t) (List.map (mapCallArgSlots names) args)

        TailCall tgt t args ->
            TailCall tgt (mapArgSlots names t) (List.map (mapCallArgSlots names) args)

        Unary d t op a ->
            Unary d t op (mapArgSlots names a)

        Alloc n k ->
            Alloc n k

        Cmt s ->
            Cmt s


mapArgSlots : Dict String String -> Il.Arg -> Il.Arg
mapArgSlots names a =
    case a of
        Il.Tmp t ->
            Il.Tmp (Maybe.withDefault t (Dict.get t names))

        _ ->
            a


callArgOperand : CallArg -> Maybe Il.Arg
callArgOperand a =
    case a of
        ArgVal _ x ->
            Just x

        ArgEnv x ->
            Just x

        ArgEllipsis ->
            Nothing


mapCallArgSlots : Dict String String -> CallArg -> CallArg
mapCallArgSlots names a =
    case a of
        ArgVal ty x ->
            ArgVal ty (mapArgSlots names x)

        ArgEnv x ->
            ArgEnv (mapArgSlots names x)

        ArgEllipsis ->
            ArgEllipsis


mapJumpSlots : Dict String String -> Jump -> Jump
mapJumpSlots names j =
    case j of
        Jmp l ->
            Jmp l

        Jnz a t f ->
            Jnz (mapArgSlots names a) t f

        Ret (Just a) ->
            Ret (Just (mapArgSlots names a))

        Ret Nothing ->
            Ret Nothing

        Hlt ->
            Hlt

        Fallthrough ->
            Fallthrough


-- ============== THE PRE-FRAME ENTRY (handoff-rt2b-preframe) ==============
{-| WHAT THIS IS.  `Rt.< <= > >=` open with a fixnum fast path whose whole
point is to answer a comparison of two fixnums without paying the defun's
frame.  Inside the body that is impossible: the frame's slots, the link, the
param blits and the payload extraction are all already emitted around it, so
the fast block costs ~76 machine ops from the function's first instruction to
its `ret` (MEASURED, `/tmp/w146/cmpfast.s`, Rt.< on the word arm).  This fact
is the SPLICE that puts an equivalent block IN FRONT of the frame: a new entry
block that reads the two argument WORDS, tests them for the fixnum tag, and on
the fast path computes `mkbool(sar(a,3) OP sar(b,3))` and returns it; every
other operand jumps to `@slow`, which is the existing prologue + body verbatim.

WHY THE FAST PATH STILL PAYS THE FUNCTION'S OWN PROLOGUE, STATED RATHER THAN
HIDDEN: QBE emits `pushq %rbp; movq %rsp,%rbp; subq $fsz,%rsp` and the
callee-saved pushes at FUNCTION entry, and `fn->leaf` is cleared by any `call`
OR `tcall` (vendor/qbe/parse.c:712,739; amd64/emit.c:754), so no block of a
body that can call `Rt.die` can be emitted before them — not as a block split
and not as a wrapper that `tcall`s its slow body.  What the split DOES skip is
everything this unit can control: the slot materialization, the gap zeroing,
the two param blits, the link/watermark, the body's own guard, and the
payload extraction's die arms.  The alternative — moving `alloc8` into the
slow block so the guard precedes the frame's `subq` — is REFUSED, and the
refusal is a measurement: `amd64/isel.c:894` assigns slots to the allocs of
`fn->start` ONLY, so an `alloc8` in a later block becomes `salloc` and sets
`fn->dynalloc`, which re-spells the alloc as a runtime `subq` at its site and
rewrites the epilogue of EVERY `ret` in the function.  A whole-function
codegen change to save one `subq` is not a trade this unit makes.

THE MATCH IS ON THE LOWERED TREE, AND IT STATES THE SEMANTICS.  The four
guards are ONE shape in `Mid.Ir` (RtLang/LowerToIr's `MkBool` = `RawMkValue`
tag 3, `NumIsFast` = `RawTagIs` tag 0, `Payload` = `RawPayload` word 0):

    If { cond = ShortAnd (mkbool (RawTagIs (Var a) 0)) (mkbool (RawTagIs (Var bb) 0))
       , thenBranch = mkbool (RawCmp op (RawPayload (Var a) 0) (RawPayload (Var bb) 0))
       }

so the fact is read off the Lambda in `lowerFunBody` and carried here on a
`PendingFunc` field.  Why not the Il block graph (which is what a "shape match
on the lowered guard" sounds like): the guard and its fast block are EIGHTEEN
blocks of tag-test and `&&` plumbing out of that defun's sixty, so the match
would be an unreadable literal that rots the moment a tagis spelling moves —
and a literal that rots silently is exactly what a compiler must not carry.
Why not respell the four guards in `runtime.mid` so the shape is one
instruction: a source change lands on BOTH arms, and the val arm's emit is the
frozen differential oracle this unit may not move.

SOUNDNESS, IN THE FORM THE SPLICE ACTUALLY NEEDS.  `RawTagIs v 0` is TRUE for
every tag-0 word, and a fixnum IS a tag-0 word, so for two fixnums the body's
guard is TRUE and the body's answer is exactly `mkbool(payload(a,0) OP
payload(bb,0))` — the expression the fast block computes, with the word arm's
`payload(v, 0)` = `sar v, 3` and `mkbool(w)` = `tagTrue + (w == 0)` (the same
`storeWordWord`-adjacent encoding `RawMkValue` tag 3 emits, see the boolean
arm of the heap-code lowering).  The frameless block is therefore a COPY of an
answer the body already gives, not a new rule.  A boxed Int (code 13) or a
float fails the fixnum test and takes `@slow`, where the body answers it by
its own guard exactly as it does today.  The block allocates nothing (no frame
⇒ no root slots ⇒ nothing a GC walk could miss), never touches the
`rt_glob` chain, reads its operands only as WORDS, and its `ret` leaves the
stack exactly as the function's own epilogue would.
-}
type alias PreFrame =
    { op : CmpOp -- the Il compare the answer uses (Cslt/Csle/Csgt/Csge)
    }


{-| The four guards' shape, read off the defun's `Mid.Ir` body.  `Just` only
when the body is EXACTLY the guard: two params, `if both numeric then return
the payload compare`, with the compare's operands being those same two params.
-}
preFrameShape : Lambda -> Maybe PreFrame
preFrameShape lambda =
    case lambda.params of
        [ p1, p2 ] ->
            case lambda.body of
                If iff ->
                    case iff.cond of
                        ShortAnd sa ->
                            if numFastGuard p1.id sa.left && numFastGuard p2.id sa.right then
                                preFrameAnswer p1.id p2.id iff.thenBranch

                            else
                                Nothing

                        _ ->
                            Nothing

                _ ->
                    Nothing

        _ ->
            Nothing


{-| `mkbool(numIsFast(v))` — the numeric test, as the Ir tree spells it. -}
numFastGuard : Int -> Exp -> Bool
numFastGuard id e =
    case e of
        Unsafe (RawMkValue mk) ->
            mk.tag
                == RtLayout.tagBoolean
                && (case mk.words of
                        [ Unsafe (RawTagIs ti) ] ->
                            ti.tag == 0 && ti.value == Var id

                        _ ->
                            False
                   )

        _ ->
            False


{-| `mkbool(payload(a, 0) OP payload(bb, 0))` — the answer, and the operator
the frameless block must compute.  Only the integer compare family matches: a
float compare or an equality would not be the expression `sar`+`cslt` means.
-}
preFrameAnswer : Int -> Int -> Exp -> Maybe PreFrame
preFrameAnswer id1 id2 e =
    case e of
        Unsafe (RawMkValue mk) ->
            if mk.tag /= RtLayout.tagBoolean then
                Nothing

            else
                case mk.words of
                    [ Unsafe (RawCmp c) ] ->
                        if payloadZero id1 c.a && payloadZero id2 c.b then
                            preFrameOp c.op

                        else
                            Nothing

                    _ ->
                        Nothing

        _ ->
            Nothing


payloadZero : Int -> Exp -> Bool
payloadZero id e =
    case e of
        Unsafe (RawPayload p) ->
            p.word == 0 && p.value == Var id

        _ ->
            False


preFrameOp : RawCmpOp -> Maybe PreFrame
preFrameOp op =
    case op of
        RClts ->
            Just { op = Cslt }

        RCles ->
            Just { op = Csle }

        RCgts ->
            Just { op = Csgt }

        RCges ->
            Just { op = Csge }

        _ ->
            Nothing


{-| THE GUARD, on the raw argument words.  `%a0`/`%a1` are ADDRESSES of the
caller's value words on this arm (the lean ABI's `l` params, the prologue's
blits read through them), so each operand costs one load.

The tag test is ONE branch, not two: a word is a fixnum iff its low three bits
are zero, and `(a | b) & 7 == 0` iff both are — an OR of the low bits is zero
exactly when each operand's is.
-}
preFrameGuard : RtLayout.ValLayout -> List Inst
preFrameGuard layout =
    [ Load (Just "pfa") (valueTyOf layout) (valueLoadOf layout) (Il.Tmp "a0")
    , Load (Just "pfb") (valueTyOf layout) (valueLoadOf layout) (Il.Tmp "a1")
    , Bin (Just "pfo") W Or (Il.Tmp "pfa") (Il.Tmp "pfb")
    , Bin (Just "pft") W And (Il.Tmp "pfo") (Il.Con 7)
    , Cmp (Just "pfc") W Ceq (Il.Tmp "pft") (Il.Con 0)
    ]


{-| THE FAST ANSWER: `mkbool(sar(a,3) OP sar(b,3))`, the exact instruction
sequence the body's own fast block emits for the same expression on this arm
(`%c =w csltl`, `extsw`, `%z =w ceql`, `extsw`, `add tagTrue`) — with the
frame's slot traffic and the payload extraction's tag dispatch removed,
because the guard has already established that both operands are fixnums.
-}
preFrameFast : RtLayout.ValLayout -> PreFrame -> List Inst
preFrameFast layout pf =
    -- THE SHIFT IS A VALUE-WORD OP (VAL-REMOVAL V1/U1c-2a): `pfa`/`pfb` were
    -- loaded with `valueTyOf`, so at 4 bytes the shift is a `w` shift.  At 8
    -- bytes `valueTyOf` IS `L`, so this is the instruction it always emitted.
    [ Bin (Just "pfqa") (valueTyOf layout) Sar (Il.Tmp "pfa") (Il.Con 3)
    , Bin (Just "pfqb") (valueTyOf layout) Sar (Il.Tmp "pfb") (Il.Con 3)
    , Cmp (Just "pfcm") (valueTyOf layout) pf.op (Il.Tmp "pfqa") (Il.Tmp "pfqb")
    , widenInst layout "pfw" "pfcm"
    , Cmp (Just "pfz") (valueTyOf layout) Ceq (Il.Tmp "pfw") (Il.Con 0)
    , widenInst layout "pfzl" "pfz"
    , Bin (Just "pfr") (valueTyOf layout) Add (Il.Tmp "pfzl") (Il.Con layout.tagTrue)
    ]


-- @start gets: %f =l call rt_frame_enter(w F); one %s<i> per slot; param
-- blits from the %a<i> pointers; capture blits from the %env array.
withPrologue : RtLayout.ValLayout -> PendingFunc -> Func
withPrologue layout pending0 =
    let
        pending =
            coalescePending layout pending0

        f =
            pending.func

        slotDefs =
            List.map
                (\i ->
                    Bin (Just (slotTmp i)) L Add (Il.Tmp "f") (Il.Con (layout.valSizeBytes * i))
                )
                (List.range 0 (pending.nslots - 1))

        -- B6 — THE STRUCT-PARAMETER ENTRY COPY.  A struct VALUE parameter
        -- crosses as `width` consecutive `l` words (the caller passes the
        -- struct's address and its layout is the defun's own signature, so
        -- the callee is the only side that needs the width).  One `allocN`
        -- stack block per such parameter, then one store per word: after the
        -- prologue the parameter IS its storage — an ordinary struct value —
        -- so `x.f`, `x.f = e`, `&x` and a struct-typed copy all work through
        -- the rules that already exist, and the callee's writes reach only its
        -- OWN copy (C's by-value semantics).
        --
        -- MEASURED LIMIT (stated, not hidden): this is a copy at the callee's
        -- entry, not the plan's lazy register form (`x.f` reading the field's
        -- own register, `&x` triggering the spill).  The register form needs
        -- the field's register to be addressable and a way to name "field k of
        -- a register tuple", which no Ir node can spell — and it would make a
        -- field STORE through the parameter ill-defined (registers are not
        -- storage).  The entry copy is the same information, no new node, and
        -- it keeps the whole struct-value rule set (read, store, `&x`, copy)
        -- working unchanged inside the callee.
        --
        -- F13: WHY IT IS STILL AN UNSCANNED BLOCK, measured rather than
        -- assumed.  Moving these words into the parameter's reserved frame
        -- slots (so the analysis sees them and the frame's scan keeps them
        -- fresh) was built and MEASURED: the emit, the binding, the rooting and
        -- the live bump all came out right, and the reproducer still died —
        -- because a struct's storage is a MIXED block (`val` field = one Value
        -- word + 4 padding words; `word` field = a RAW word) while the frame
        -- walk reads every live slot as a Value.  `structCopyRefusal`'s F13
        -- note has the numbers and the prerequisite; do not re-try the slot copy
        -- without one of them.
        structParamCopies =
            List.concatMap
                (\b ->
                    if b.width > 1 then
                        (Alloc ("bx" ++ String.fromInt b.reg) (8 * b.width)
                            :: List.concatMap
                                (\k ->
                                    let
                                        sfx =
                                            String.fromInt b.reg ++ "_" ++ String.fromInt k
                                    in
                                    -- SOURCE: the incoming address register (`%a<reg>`)
                                    -- plus the field's byte offset; DESTINATION: the
                                    -- fresh block.  Two addresses, two temps — the
                                    -- first cut of this emitted a load and a store at
                                    -- the SAME address (the block), i.e. a no-op
                                    -- copy that read uninitialised stack, and it took
                                    -- a RUN of the example to see it (the .ssa looked
                                    -- plausible; the .s showed `movq 0(%rsp), %rax` /
                                    -- `movq %rax, 0(%rsp)`).
                                    [ Bin (Just ("ca" ++ sfx)) L Add (Il.Tmp ("a" ++ String.fromInt b.reg)) (Il.Con (8 * k))
                                    , Load (Just ("cv" ++ sfx)) (valueTyOf layout) (valueLoadOf layout) (Il.Tmp ("ca" ++ sfx))
                                    , Bin (Just ("ba" ++ sfx)) L Add (Il.Tmp ("bx" ++ String.fromInt b.reg)) (Il.Con (8 * k))
                                    , Store (valueStoreOf layout) (Il.Tmp ("cv" ++ sfx)) (Il.Tmp ("ba" ++ sfx))
                                    ]
                                )
                                (List.range 0 (b.width - 1))
                        )

                    else
                        []
                )
                (paramBases pending.paramWidths)

        -- (mid-c G2) THE STRUCT-PARAM FIELD ROOTS.  For every `val`-class field
        -- word of every struct parameter's entry copy: register the COPY's
        -- word as a kind-1 registry root (`Rt.rootPushValue`).  AFTER the copy
        -- (a root naming a word that does not hold the pointer yet would
        -- relocate garbage), pointing at `%bx<reg>` — the callee's own block,
        -- NEVER the caller's `%a<reg>` (the caller's struct is the caller's
        -- problem, and its frame roots it its own way).
        --
        -- WHY KIND 1 AND NOT KIND 0: the field word holds a TAGGED value word.
        -- `Rt.rootPushValue` scans it with `Rt.gcScavValue` (tag 1 relocates
        -- `v-1` in place and re-tags, tag 7 is the poison die, anything else is
        -- an immediate) — the exact read a word-arm frame slot gets, and each
        -- arm's own `gcScavValue` owns its value layout.  `Rt.rootPushPtr`
        -- (kind 0) would hand `gcScavPtr` the TAGGED word as a raw pointer and
        -- read a block header one byte off.  See `structCopyRefusal`'s G2 note.
        --
        -- THE WATERMARK IS SNAPSHOTTED FIRST (`%rwm` = registry depth, from the
        -- globals block), in the same two instructions `frameLinkWm` uses, so
        -- the exits truncate to the depth this defun ENTERED at rather than
        -- counting its own pushes (F3-REGR: never raise the depth).
        --
        -- mid-c scan-map WIDENED THE GATE, NOT THE PROTOCOL: a body push (a
        -- struct LOCAL's declaration, `pending.bodyRootPush`) needs the SAME
        -- snapshot with no param pushes at all, so this list is emitted when
        -- EITHER says "this defun pushes".  The splice below is gated the same
        -- way, and it skips `preframe_fast` (a return that never ran this
        -- prologue tail, so `%rwm` is undefined there).
        structRootPushes =
            if pending.rawAbi then
                List.concatMap
                    (\( i, ws ) ->
                        List.concatMap
                            (\k ->
                                let
                                    sfx =
                                        String.fromInt i ++ "_" ++ String.fromInt k
                                in
                                [ Bin (Just ("rsa" ++ sfx)) L Add (Il.Tmp ("bx" ++ String.fromInt i)) (Il.Con (8 * k))
                                , Call (Just ("rsp" ++ sfx)) (Base L) (Il.Sym "q_Rt_x2erootPushValue") [ ArgVal (Base L) (Il.Tmp ("rsa" ++ sfx)) ]
                                ]
                            )
                            ws
                    )
                    (List.indexedMap Tuple.pair pending.structParamRoots)

            else
                []

        structRootPro =
            if List.isEmpty structRootPushes && not pending.bodyRootPush then
                []

            else
                [ Bin (Just "rwg") L Add (Il.Sym RtGc.globDataSym) (Il.Con registryDepthOff)
                , Load (Just "rwm") L LoadL (Il.Tmp "rwg")
                ]
                    ++ structRootPushes

        paramBlits =
            -- rawAbi params are `l` REGISTERS (never blitted into slots —
            -- the body reads them through `s.rawWord`); VR1's ptrRead defuns
            -- are `l` POINTERS read in place through `s.paramPtr`; every other
            -- ABI copies the incoming `%a<i>` into its frame slot.
            --
            -- AREA 6: WHAT `%a<i>` IS DEPENDS ON THE ARM.  On the value arm it
            -- is a POINTER to the caller's 40-byte slot, so the copy is a
            -- `blit`.  On the word arm a value parameter IS ONE WORD (`:val` is
            -- 8 bytes, VR1's word-arm convention), so the copy is a plain
            -- 8-byte `storel` of the register — a `blit` there would dereference
            -- the VALUE WORD as an address (the word arm's silent-wrong shape).
            -- `paramWords` is set for exactly the RtGeneric class on the word
            -- arm (see lowerFunBody).
            if pending.rawAbi then
                structParamCopies

            else if pending.ptrRead then
                []

            else if pending.paramWords then
                List.map
                    (\i -> Store (valueStoreOf layout) (Il.Tmp ("a" ++ String.fromInt i)) (Il.Tmp (slotTmp (i + resultSlotBase layout))))
                    (List.range 0 (pending.nparams - 1))

            else
                List.map
                    (\i -> Blit (Il.Tmp ("a" ++ String.fromInt i)) (Il.Tmp (slotTmp (i + resultSlotBase layout))) layout.valSizeBytes)
                    (List.range 0 (pending.nparams - 1))

        capBlitsPro =
            List.concatMap
                (\j ->
                    [ Bin (Just ("e" ++ String.fromInt j)) L Add (Il.Tmp "env") (Il.Con (layout.valSizeBytes * j))
                    , Blit (Il.Tmp ("e" ++ String.fromInt j)) (Il.Tmp (slotTmp (pending.nparams + resultSlotBase layout + j))) layout.valSizeBytes
                    ]
                )
                (List.range 0 (pending.ncaps - 1))

        -- The frame base.  PFrame: the ROOTED block — NATIVE on the word arm
        -- (perf U-N2: a QBE `alloc` block in THIS defun's own machine frame,
        -- linked into the frame chain that globals word 1 heads), still the
        -- POOLED heap block on the val arm (the frozen differential oracle).
        -- PAlloc: the lean frame-FREE scratch block (osier-midabi) — no
        -- runtime call, no zeroing, no root push; unzeroed slot TAILS are
        -- never interpreted (every read is tag-directed, the block is
        -- never registered as a root, and blit is a raw copy).
        -- PLeaf: the same block for a SURFACE defun (perf P5), plus the one
        -- zero the pooled frame used to supply (see leafTailZero below).
        --
        -- THE ONE INVARIANT EVERY ARM KEEPS: `%f` IS THE SLOT BASE, not the
        -- block's address.  A native block therefore carries its 2-word header
        -- (live@0, next@8) BELOW `%f`: the block is `%f - nativeFrameHdrBytes`,
        -- slots begin at `%f + 0`.  That is what keeps `slotDefs` (and every
        -- `%s<i>` the body was emitted against) identical on all three arms.
        nativeFrame =
            case pending.pro of
                PFrame ->
                    wordArmLayout layout

                _ ->
                    False

        enterInsts =
            case pending.pro of
                PFrame ->
                    if nativeFrame then
                        -- U-N2: the block IS the frame — `24 + 8*nslots` bytes
                        -- of this defun's own stack frame, then `%f` moves past
                        -- the header to the slot base.  No call, no pool, no
                        -- registry entry: the chain link below is the frame's
                        -- whole registration.
                        [ Alloc "f" (nativeFrameHdrBytes + layout.valSizeBytes * pending.nslots)
                        , Bin (Just "f") L Add (Il.Tmp "f") (Il.Con nativeFrameHdrBytes)
                        ]

                    else
                        -- stage 6 B0: the pooled frame is entered through the Mid
                        -- rawAbi defun q_Rt_x2eframeEnter (its param is `l`, the
                        -- raw-word ABI — so the nslots arg is Base L, not the Zig
                        -- seat's Base W i32).  B4 deleted the Zig rt_frame_enter
                        -- seat, so this is unconditional.
                        [ Call (Just "f") (Base L) (Il.Sym ("q_" ++ mangle "Rt.frame-enter")) [ ArgVal (Base L) (Il.Con pending.nslots) ] ]

                PAlloc ->
                    [ Alloc "f" (layout.valSizeBytes * pending.nslots) ]

                PLeaf ->
                    [ Alloc "f" (layout.valSizeBytes * pending.nslots) ]

        -- P5 / H3 — THE RESULT AREA'S ZERO.  A frame-free defun has no
        -- enter-side memset, so whatever the RETURN path reads without a tag
        -- test of its own has to be MATERIALIZED here.  U3b cut that set down
        -- to ONE read on the value arm: the `.done` result at slot 0, which is
        -- read as the number 0 (tag 0) if nothing writes it.
        --
        -- SLOT 1 IS GONE, ON BOTH ARMS.  It used to carry the `.done`/
        -- `.tail` discriminator of the 80-byte `:ret` return shape, and the
        -- store here existed because a 64-bit reader compared that word
        -- against zero (MEASURED: with a 4-byte `storew` the four padding
        -- bytes at 44..47 stayed uninitialised, the compare saw non-zero, the
        -- `.done` path was missed, and the pre-U3a `Rt.bounce` chased a
        -- `.tail` built out of stack garbage — a wild jump into the heap,
        -- ASan: `PC is at a non-executable region`, with only that one defun
        -- changed).  U3b deleted the slot, the reader and the store on the
        -- value arm; AREA 6 deleted the word arm's `:ret` and its kind word
        -- with it (`closureRetClass`), so ONE store is the whole of this.
        --
        -- Every OTHER slot is read tag-directed, which is the SAME argument
        -- the lean frame-free arm (PAlloc) has always rested on: the block is
        -- never registered as a root and a blit is a raw copy, so an unzeroed
        -- word past a cell's last written one is never interpreted.
        leafTailZero =
            case pending.pro of
                PLeaf ->
                    [ Store (valueStoreOf layout) (Il.Con 0) (Il.Tmp (slotTmp 0)) ]

                _ ->
                    []

        -- ================= perf U-P3 "live-zero" (Lower's half) =================
        -- THE FRAME'S LIVE COUNT IS BUMPED HERE, ONE STATIC STORE PER CALL SITE.
        -- The runtime's half is frame-enter's word arm: it no longer memsets the
        -- block and it enters with `live = 0` (runtime.mid, the U-P3 NOTE above
        -- frameBlock).  So a kind-2 scan of the frame covers only the slots this
        -- pass has bumped, and everything below a bump must already hold a
        -- GC-safe word.  Two obligations follow, and both are emitted here:
        --
        --  (a) THE BUMP.  Before every instruction that can reach a safepoint
        --      (`isCallInst` — see the CONSERVATIVE SET note below), store
        --      `L = 1 + (highest slot that definitely holds a Value)` into the
        --      header's live word.  `%lp` is `%f - 40`, the header's slot 0.
        --  (b) THE ENTER-SIDE ZEROING.  Coverage is a PREFIX, so a slot below L
        --      that has NOT been written is covered with whatever the reused
        --      block holds — the qbe-gcbug class.  Every such slot is zeroed
        --      ONCE, in the prologue (before the param blits, so nothing this
        --      pass zeroes can clobber a Value), with one 8-byte store.  The set
        --      is computed from the same fixpoint the bumps are.
        --
        -- WHY THE ZEROING IS NOT LAZY, i.e. why the gaps cannot be filled at
        -- the site that covers them: a slot that is not definitely written at a
        -- site IS written on some path (that is what "not definite" means), so
        -- a store at the site would clobber a live Value on that path — and in
        -- a loop it would clobber the previous iteration's.  Enter is the only
        -- point where "unwritten" is guaranteed on every path.
        --
        -- CONSERVATIVE SET: every `Call` is a safepoint.  Mid.Rt.allocating
        -- could exclude the non-collecting callees, and Liveness.allocCapable
        -- does exactly that for the frame-free decision — but a MISSED site here
        -- is a stale pointer after promotion (silent-wrong, and the reason this
        -- unit is review-gated), while an extra site costs one store the
        -- skip rule below usually elides.  A `tcall` is NOT a site: on the word
        -- arm the emitted order is args -> frame-leave -> tcall, so a store
        -- there would write into a frame that has already gone back to the
        -- pool, and nothing can collect between the last bump and the jump.
        liveBumpArm =
            case pending.pro of
                PFrame ->
                    wordArmLayout layout

                _ ->
                    False

        -- The slots the PROLOGUE itself writes (param blits, capture blits and
        -- the PLeaf result zero) are written before any body instruction, so the
        -- fixpoint starts from them.  Read off the emitted instructions rather
        -- than from nparams/ncaps, so an ABI variant that skips a blit cannot
        -- desynchronise the seed from the code.
        slotNames =
            Dict.fromList (List.map (\k -> ( slotTmp k, k )) (List.range 0 (pending.nslots - 1)))

        prologueWritten =
            Set.fromList
                (List.filterMap (fullSlotWrite slotNames layout.valSizeBytes) (leafTailZero ++ paramBlits ++ capBlitsPro))

        ( bumped, zeroSlots ) =
            if liveBumpArm then
                liveBumpPass
                    { valBytes = layout.valSizeBytes
                    , nslots = pending.nslots
                    , seed = prologueWritten
                    , slots = slotNames
                    }
                    pending.func.blocks

            else
                ( pending.func.blocks, [] )

        -- ================= FM-3: THE TWO PER-DEFUN ELISIONS =================
        -- BOTH PREDICATES ARE POST-PASS FACTS ABOUT THE EMITTED BODY, never the
        -- analysis's belief: the bump decision is read back off the stores the
        -- pass actually emitted, and the apply family off the calls the body
        -- actually makes.  `bumped` IS the body as it will be printed, so these
        -- are exactly the facts the collector's walk and the pushers see.
        bodyInsts =
            List.concatMap .body bumped

        -- (i) APPLY-FREE.  A rootPush entry names a slot, and the slot it names
        -- is one in its DIRECT caller's frame (the apply arms stage their args
        -- in their own caller).  So a defun that never calls one of those defuns
        -- can have no entry naming a slot in ITS frame, and the watermark it
        -- snapshots at enter has nothing to truncate at exit.  A TRANSITIVE
        -- apply call does not matter: the intermediate defun's own exit
        -- truncates back to the depth IT entered at.
        applyFree =
            not (List.any isApplyPushInst bodyInsts)

        -- (ii) ZERO-BUMP.  No `storel N, %lp` was emitted, so the header's live
        -- word never leaves 0 and the chain walk scans NOTHING of this frame.
        -- A frame that contributes no root needs no registration at all: the
        -- link, the enter-side live=0 store and the unlink go together.
        zeroBump =
            not (List.any isLiveBumpStore bodyInsts)

        -- THE EXIT, spliced where emitFrameExit left its marker.  Both elisions
        -- are visible in the body, so the exit is where they must be applied.
        exitInsts =
            frameExitInsts (not applyFree) (not zeroBump)

        spliced =
            if nativeFrame then
                List.map (\b -> { b | body = spliceFrameExits exitInsts b.body }) bumped

            else
                bumped

        livePtrDef =
            if liveBumpArm && not zeroBump then
                [ Bin (Just livePtrTmp) L Sub (Il.Tmp "f") (Il.Con liveFieldBack) ]

            else
                []

        zeroStores =
            List.map (\k -> Store (valueStoreOf layout) (Il.Con 0) (Il.Tmp (slotTmp k))) zeroSlots

        -- U-N2 — THE NATIVE FRAME'S TWO PROLOGUE WRITES, both word-arm-only.
        --
        -- (a) live = 0.  The bump pass below owns the count from here on; the
        --     zero is what makes the FIRST bump meaningful ("nothing covered
        --     yet") and it is stored through `%lp` (the header's word 0) so it
        --     cannot drift from the bumps' own address.
        -- (b) THE LINK.  globals word 1 is the frame chain's head and this
        --     store is the frame's ENTIRE registration: there is no root
        --     registry entry, no pool.  `hdr = %f - 24`: `%lp` is `hdr->live`,
        --     `%f - 16` is `hdr->next`, `%f - 8` is `hdr->wm` (the registry
        --     depth, so the exit can truncate what the apply arms pushed).
        --
        --     IT RUNS LAST IN THE PROLOGUE, after the gap zeroing, for the
        --     P1e reason re-stated: from the moment the link lands, a collect
        --     may walk this frame, so every slot the walk can see must already
        --     hold a GC-safe word.  The ORDER is the correctness property.
        liveZero =
            if nativeFrame && not zeroBump then
                -- THE LIVE WORD IS A MACHINE WORD, so the zero store is a
                -- MACHINE store at both widths (VAL-REMOVAL V1/U1c-2b).  At 8
                -- bytes `valueStoreOf` IS StoreL, so this changes nothing
                -- there, and at 4 it is the only correct store: the word is
                -- read by both chain walkers with `wload` (a 64-bit load), so
                -- a `storew` left its high half as stack garbage and a collect
                -- between the link and the frame's first bump scanned a
                -- garbage-length slot range.  MEASURED as a defect (a w32 frame
                -- walk read 0x7fff… as a length) — but NOTE it was NOT the
                -- whole of the w32 corruption: with this fixed the collector
                -- still fails above ~150k live objects, which is why Rt.collect
                -- and Rt.gcScavenge remain fail-closed at 4 bytes.
                [ Store StoreL (Il.Con 0) (Il.Tmp livePtrTmp) ]

            else
                []

        -- FM-3 SPLITS THE TWO HALVES, and each half is now gated on its own
        -- per-defun fact (both POST-PASS, computed below):
        --
        --   * the WATERMARK (frameLinkWm) survives only for a defun that CALLS a
        --     rootPush-calling defun: an entry a pusher writes names a slot in
        --     its direct caller's frame, so only such a defun can have anything
        --     to truncate at exit.  An APPLY-FREE defun's watermark is dead at
        --     both ends.
        --   * the LINK (frameLink, with the enter-side live=0 store) survives
        --     only for a defun that BUMPED: the walk scans `live` slots, so a
        --     frame whose live word never leaves 0 is walked for nothing and
        --     need not be in the chain.  ZERO-BUMP drops link, live=0 and the
        --     unlink as ONE decision (live=0 without the link is the U-N2
        --     fresh-stack bug class).
        --
        -- THE ORDER IS UNCHANGED: watermark first (it snapshots the ambient
        -- depth), link last (it joins the frame to the chain only once every
        -- slot it can cover holds a GC-safe word).
        frameLinkWm =
            if nativeFrame && not applyFree then
                [ Bin (Just "fwm") L Add (Il.Sym RtGc.globDataSym) (Il.Con registryDepthOff)
                , Load (Just "wmv") L LoadL (Il.Tmp "fwm")
                , Bin (Just "fwa") L Sub (Il.Tmp "f") (Il.Con 8)
                , Store StoreL (Il.Tmp "wmv") (Il.Tmp "fwa")
                ]

            else
                []

        frameLink =
            if nativeFrame && not zeroBump then
                -- THE LINK, LAST IN THE PROLOGUE, so the frame joins the chain
                -- only once every slot it can cover holds a GC-safe word (the
                -- watermark, when this defun keeps one, is already written).
                [ Bin (Just "fg") L Add (Il.Sym RtGc.globDataSym) (Il.Con 8)
                -- THE PARENT COMES OUT OF GLOBALS WORD 1, never out of this
                -- block's own `next` word: the block is fresh stack, so its
                -- next word is whatever the last occupant left there.  Loading
                -- it (instead of the chain head) is a WRONG-ANSWER bug that
                -- only a collect can see — MEASURED while building this unit:
                -- dictstress passed at a 16 GiB heap and SEGFAULTed in the FIRST
                -- collect at the default 64 MiB, walking a stack word as a frame.
                , Load (Just "fp") L LoadL (Il.Tmp "fg")
                , Bin (Just "fna") L Sub (Il.Tmp "f") (Il.Con 16)
                , Store StoreL (Il.Tmp "fp") (Il.Tmp "fna")
                , Store StoreL (Il.Tmp livePtrTmp) (Il.Tmp "fg")
                ]

            else
                []

        -- CONTRACTION C1 — THE ALLOCATION SITE'S INVARIANT PREAMBLE, ONCE PER
        -- ACTIVATION.  The region pointer is write-once (`runtime.mid:5654`
        -- `wstore(glob, 0, base)` is the ONLY store to globals word 0 — MEASURED
        -- by `rg` over runtime.mid; the prose at :5693 states it), so its six
        -- ADDRESSES are loop-invariant for the whole activation, while the
        -- VALUES at those addresses (cursor, allocated) are not and stay
        -- per-site loads.  One `loadl $rt_glob` + six `add %region, K` here
        -- replaces seven instructions at every inline site in this defun.
        --
        -- PLACEMENT IS THE ENTRY BLOCK, not the first site: a site's block does
        -- not dominate the later ones (measured shape: a site in @then_5, the
        -- next one past @join_7), and the entry block dominates everything.
        -- The absent check stays PER SITE (see midGcAllocYoung): with the check
        -- in place a cached 0 can only route a site to the seat call, which is
        -- the correct — merely slow — path, so the hoist cannot dereference a
        -- stale region even in the boot window before `Rt.gcInit` runs.
        --
        -- BEFORE frameLink, because that store is this frame's entire
        -- registration and must stay the LAST thing the prologue does.
        allocHoistPro =
            case pending.allocHoist of
                Just h ->
                    h.prologue

                Nothing ->
                    []

        -- THE PROLOGUE'S INSTRUCTIONS AFTER `enterInsts`, in ONE list: the
        -- pre-frame split hands `enterInsts` to the guard block (it must stay in
        -- `fn->start`) and leaves this tail to `@slow`, and the no-split path
        -- concatenates the two exactly as it always did.
        prologueTail =
            slotDefs
                ++ livePtrDef
                ++ liveZero
                ++ zeroStores
                ++ leafTailZero
                ++ paramBlits
                ++ structRootPro
                ++ capBlitsPro
                ++ allocHoistPro
                ++ frameLinkWm
                ++ frameLink

        prologue =
            -- THE PRE-FRAME SPLIT (handoff-rt2b-preframe): a guard-only entry
            -- block, a frameless fast-return block, then the prologue + body
            -- as `@slow`.  The guard block is `fn->start` because it carries
            -- `enterInsts` — the `alloc8` MUST stay in the first block (see the
            -- section doc above: a later-block alloc8 becomes `dynalloc` and
            -- rewrites the epilogue of every ret in the function).
            case ( pending.preFrame, nativeFrame, spliced ) of
                ( Just pf, True, b0 :: rest ) ->
                    [ { label = "preframe"
                      , body = enterInsts ++ preFrameGuard layout
                      , jump = Jnz (Il.Tmp "pfc") "preframe_fast" "preframe_slow"
                      }
                    , { label = "preframe_fast"
                      , body = preFrameFast layout pf
                      , jump = Ret (Just (Il.Tmp "pfr"))
                      }
                    , { b0 | label = "preframe_slow", body = prologueTail ++ b0.body }
                    ]
                        ++ rest

                _ ->
                    case spliced of
                        b0 :: rest ->
                            { b0 | body = enterInsts ++ prologueTail ++ b0.body } :: rest

                        [] ->
                            []
    in
    { f
        | blocks =
            if List.isEmpty structRootPushes && not pending.bodyRootPush then
                prologue

            else
                spliceStructRootExits structRootExit prologue
    }


{-| G2's exit protocol: hand the registry back to the depth the defun entered at
before it leaves, at EVERY exit — the `@ret` block's `Ret` and every `TailCall`.
`Rt.rootPopTo` pops exactly what this defun pushed however many, and its guard
(`wm > n` dies) makes a lost balance loud instead of a stale kind-1 root that
the next collect would chase through a dead stack word.  A missed exit leaks
roots into the caller's activation; that is the F3-REGR class, which is why the
splice is keyed on the INSTRUCTION (`Ret`/`TailCall`) rather than on a site the
lowering would have to remember to mark.
-}
structRootExit : List Inst
structRootExit =
    [ Call (Just "rwpop") (Base L) (Il.Sym "q_Rt_x2erootPopTo") [ ArgVal (Base L) (Il.Tmp "rwm") ] ]


spliceStructRootExits : List Inst -> List Block -> List Block
spliceStructRootExits exit blocks =
    List.map
        (\b ->
            -- a RETURN block and a TAIL-CALL block are this defun's only exits
            -- (`Rt.die`/`Rt.halt` never come back).  A `TailCall` is an
            -- INSTRUCTION, so the pop goes immediately before it (the same
            -- placement `rootTailCallSites` uses); a `Ret` is the block's JUMP,
            -- so the pop is the last body instruction.
            --
            -- `preframe_fast` IS NOT AN EXIT THIS PROTOCOL CAN SEE: it is the
            -- pre-frame guard's frameless return and it jumps `Ret` WITHOUT
            -- running `prologueTail`, so `%rwm` is undefined there (mid-c
            -- scan-map; a pop spliced into it is a QBE undefined temp, or a pop
            -- of a garbage depth).
            let
                withTailCall =
                    List.concatMap
                        (\i ->
                            case i of
                                TailCall _ _ _ ->
                                    exit ++ [ i ]

                                _ ->
                                    [ i ]
                        )
                        b.body
            in
            case b.jump of
                Ret _ ->
                    if b.label == "preframe_fast" then
                        b

                    else if List.any isTailCallInst b.body then
                        { b | body = withTailCall }

                    else
                        { b | body = withTailCall ++ exit }

                _ ->
                    { b | body = withTailCall }
        )
        blocks


isTailCallInst : Inst -> Bool
isTailCallInst i =
    case i of
        TailCall _ _ _ ->
            True

        _ ->
            False



-- ==================== U-P3's LIVE-BUMP ANALYSIS ====================
-- The header's live word, as a byte offset BACK from the slot base `%f`.
-- PERF U-N2: on the word arm the frame is a NATIVE block whose 2-word header
-- sits immediately below the slots ({live@0, next@8}, slots at +16), so the
-- live word is `%f - 24` and `%lp` is the block's own address.  The pass runs
-- on that arm ONLY (`liveBumpArm`), so this constant is its whole answer; the
-- val arm's pooled frame (5-word header, live at `%f - 40`) never reads it.
liveFieldBack : Int
liveFieldBack =
    nativeFrameHdrBytes


-- U-N2: the native frame header's width in BYTES — THREE words:
--
--   word 0  live   the bump count the chain walk reads as its scan length
--   word 1  next   the parent frame (globals word 1 is the chain head)
--   word 2  wm     the ROOT REGISTRY depth at enter
--
-- `liveFieldBack` MUST equal this (the live word, reached from the slot base),
-- and runtime.mid's two chain walkers spell the same numbers as `wload(f, 1)`
-- and `f + 24`.
--
-- WHY THREE AND NOT THE PLAN'S TWO: `Rt.frame-leave` did two things on the word
-- arm — it unlinked the chain AND it truncated the root registry back to the
-- frame's enter-time watermark (`Rt.rootPopTo(hdr->wm)`).  The registry did NOT
-- die with the shadow stack: its surviving users are `Rt.apply`'s ApplyState
-- args root, `Rt.apply-tail`'s staged-block root and `Rt.main`'s entry-arg
-- root, all of which point INTO a caller's frame (a native block now) and all of
-- which are popped by whoever's frame was current when they were pushed.  Drop
-- the watermark and those entries outlive the block they point into, so the
-- registry's kind-2 scan reads a dead stack range — MEASURED: with a 2-word
-- header, dictstress SEGFAULTs at the default 64 MiB heap in the FIRST collect
-- (QBE_MIDGC_STATS: one scavenge, then the crash), and passes at 16 GiB where
-- nothing collects.  So the exit truncates, and the header carries the depth.
nativeFrameHdrBytes : Int
nativeFrameHdrBytes =
    24


-- The ROOT REGISTRY's depth, as a BYTE offset into the globals block: word 5
-- (Mid/RtGc.elm's `globRootSlot` + 1; runtime.mid's Rt.rootPush/rootPopTo spell
-- it literally the same way).  It is the number `Rt.rootWatermark` returns and
-- `Rt.rootPopTo` truncates to, i.e. exactly what frame-leave snapshotted.
registryDepthOff : Int
registryDepthOff =
    40


-- The temp holding that address, for the whole body.
livePtrTmp : String
livePtrTmp =
    "lp"


-- U-N2 — THE FRAME EXIT, ONE STATEMENT PER ARM.
--
-- THE WORD ARM UNLINKS; IT CALLS NOTHING.  The frame is a native block: no
-- pool to return it to, no registry entry to truncate, no watermark to pop, so
-- the whole exit is `globals[1] = hdr->next` — two adds, one load, one store,
-- and no safepoint (which is why the tail-call sites can run it immediately
-- before the jump).
--
-- EVERY EXIT ARM MUST RUN IT.  A skipped unlink leaves globals word 1 pointing
-- at a stack block the next `ret`/`tcall` invalidates, and the collector then
-- walks a dead frame: the symptom is a tag-15 poison die or a silently wrong
-- value under churn, NOT a crash at the exit.  The arms are the `@ret` block
-- and both tail-call sites; `Rt.die`/`Rt.halt` are exempt (they never return).
--
-- THE MARKER IS NOT DECORATION.  The DSL `tailcall` guard (lowerRawTailCall)
-- recognised `call Rt.frame-leave` by symbol, and on this arm that call no
-- longer exists; `frameUnlinkMarker` is the shape it looks for instead, so a
-- body that skips the unlink stays a COMPILE ERROR instead of becoming a
-- silent stale chain head.
frameUnlinkMarker : String
frameUnlinkMarker =
    "qbe: native frame unlink (globals word 1 = hdr->next)"


emitFrameExit : S -> S
emitFrameExit s =
    if wordArm s then
        -- FM-3: THE INSTRUCTIONS ARE NOT EMITTED HERE ANY MORE.  Both elisions
        -- are facts about the EMITTED body (a call to a rootPush-calling defun;
        -- a `storel N, %lp`), and this site is emitted while the body is still
        -- being built — so the facts cannot be known yet.  This arm emits the
        -- MARKER only; `withPrologue` splices `frameExitInsts` in its place
        -- (see spliceFrameExits) once the body is complete.
        --
        -- THE GUARD IS UNAFFECTED, AND THAT IS THE POINT: the marker is
        -- emitted at EVERY exit site, linked or not, so `emittedFrameExit` (the
        -- DSL `tailcall` tripwire) still sees an exited frame at lowering time
        -- — the splice runs long after it, and it drops the marker only where
        -- it also dropped the whole exit (an unlinked defun's exit IS empty).
        -- So a tcall whose block skipped the exit is still a compile error, and
        -- no legal tcall is refused (R2's trap, closed by construction).
        emit (Cmt frameUnlinkMarker) s

    else
        emit (Call Nothing (Base W) (Il.Sym ("q_" ++ mangle "Rt.frame-leave")) []) s


{-| (mid-c F3) THE TAIL-CALL EXIT FOR A DEFUN THE ANALYSIS ROOTED LATE.

`lowerRawTailCall`'s guard reads `pooledFrame`, the STATIC class from `rt`,
because a `tailcall` is lowered while the body is still being built and the
analysis that can root the defun needs the FINISHED body.  So a defun whose
`PFrame` comes from that analysis never spelled the exit the DSL demands of a
framed body — and it must not jump out with its frame still linked: on the val
arm the pooled block would never go back to the pool (a leak per hop), and on
the word arm globals word 1 would keep pointing at a stack block the tcall
invalidates (the collector then walks a dead frame — a WRONG ANSWER).

So the exit is inserted at every `tailcall`, which is exactly where the DSL's
own protocol puts it: after the body's registry pops and frees, immediately
before the jump.  Both arms use `emitFrameExit`'s shapes, spelled as the SAME
instructions — the word arm's marker (spliced into the gated unlink by
`withPrologue`) and the val arm's `Rt.frame-leave` call.

MEASURED (this unit): exactly one defun takes this path today,
`Rt.applyTailGo` — slot 3 holds the closure `f` across its `Rt.boxInt` staging
call and it has two tcalls.  `Rt.apply-tail`'s tcalls are the same shape but its
across set is EMPTY, so it stays frame-free and keeps its own protocol.
-}
rootTailCallSites : S -> List Block -> List Block
rootTailCallSites s blocks =
    let
        exit =
            if wordArm s then
                Cmt frameUnlinkMarker

            else
                -- the literal `q_` symbol, never built with `mangle` at run
                -- time: a top-level non-literal is recomputed at every use in
                -- the selfhost (see `isApplyPushSym`'s note).
                Call Nothing (Base W) (Il.Sym "q_Rt_x2eframe_x2dleave") []
    in
    List.map (\b -> { b | body = insertBeforeTailCalls exit b.body }) blocks


insertBeforeTailCalls : Inst -> List Inst -> List Inst
insertBeforeTailCalls exit body =
    List.concatMap
        (\i ->
            case i of
                TailCall _ _ _ ->
                    [ exit, i ]

                _ ->
                    [ i ]
        )
        body


{-| FM-3 — THE WORD ARM'S EXIT, built at SPLICE time so the two per-defun facts
can gate it.  `keepTrunc` is the APPLY-FREE complement (a defun that never calls
a rootPush-calling defun has no registry entries pointing into its frame, so
there is nothing to truncate) and `keepUnlink` is the ZERO-BUMP complement (a
frame whose live word never leaves 0 is scanned for no slot, so it need not be
in the chain at all).
-}
frameExitInsts : Bool -> Bool -> List Inst
frameExitInsts keepTrunc keepUnlink =
    (if keepTrunc then
        -- THE REGISTRY TRUNCATION, INLINED (Rt.rootPopTo's body, which is what
        -- frame-leave ran): restore the depth this frame entered at.  The apply
        -- arms' entries point INTO this block, so they must go before the block
        -- does.
        --
        -- IT IS A MIN, NOT AN ASSIGNMENT (mid-c F3-REGR).  The watermark is
        -- `min(wm, n)`, never `wm`: a body may LEGITIMATELY have dropped the
        -- depth below its own enter-time watermark by the time the exit runs,
        -- and then `storel wm, glob+40` RAISES it and resurrects entries whose
        -- cells have already been popped — and freed.  MEASURED (F3-REGR): the
        -- selfhost SEGVed because `Rt.applyTailGo`'s own exit protocol pops
        -- TWICE (its dance root and the entry `Rt.apply-tail` pushed for the
        -- staged block) and then frees both the ApplyState and the block; F3's
        -- spliced tcall exit then restored the pre-pop depth, so the next
        -- collect walked the freed 640-byte block (garbage cells, one of them
        -- "als + 1;" — a tag-1 word that made the walker's `mknum(v-1)` box,
        -- i.e. ALLOCATE inside the scavenge, which re-entered gcScavenge and
        -- reset the nursery under the outer walk) and the freed ApplyState.
        -- The val arm's frame-leave keeps its LOUD `wm > n` guard, which is the
        -- same condition expressed as a die; this arm cannot afford a call or
        -- a block per exit, so the clamp is branchless arithmetic: `t = n +
        -- (wm <= n) * (wm - n)` is exactly `min wm n` for the small
        -- non-negative depths this reads.
        [ Bin (Just "fwm") L Add (Il.Sym RtGc.globDataSym) (Il.Con registryDepthOff)
        , Load (Just "fwn") L LoadL (Il.Tmp "fwm")
        , Bin (Just "fwa") L Sub (Il.Tmp "f") (Il.Con 8)
        , Load (Just "wmv") L LoadL (Il.Tmp "fwa")
        , Cmp (Just "fwle") L Csle (Il.Tmp "wmv") (Il.Tmp "fwn")
        , Unary (Just "fwex") L Extsw (Il.Tmp "fwle")
        , Bin (Just "fwd") L Sub (Il.Tmp "wmv") (Il.Tmp "fwn")
        , Bin (Just "fwmul") L Mul (Il.Tmp "fwex") (Il.Tmp "fwd")
        , Bin (Just "fwt") L Add (Il.Tmp "fwn") (Il.Tmp "fwmul")
        , Store StoreL (Il.Tmp "fwt") (Il.Tmp "fwm")
        ]

     else
        []
    )
        ++ (if keepUnlink then
                -- THE UNLINK: globals word 1 = hdr->next.
                [ Bin (Just "fg") L Add (Il.Sym RtGc.globDataSym) (Il.Con 8)
                , Bin (Just "fna") L Sub (Il.Tmp "f") (Il.Con 16)
                , Load (Just "fp") L LoadL (Il.Tmp "fna")
                , Store StoreL (Il.Tmp "fp") (Il.Tmp "fg")
                ]

            else
                []
           )


{-| Replace every `frameUnlinkMarker` in one body with the gated exit sequence.
An empty sequence drops the marker too: a comment naming an unlink that is not
there would be a lie in the printed IL (and the marker's only consumer, the DSL
guard, ran during lowering).
-}
spliceFrameExits : List Inst -> List Inst -> List Inst
spliceFrameExits exit body =
    case body of
        [] ->
            []

        Cmt txt :: rest ->
            if txt == frameUnlinkMarker then
                (if List.isEmpty exit then
                    []

                 else
                    Cmt txt :: exit
                )
                    ++ spliceFrameExits exit rest

            else
                Cmt txt :: spliceFrameExits exit rest

        i :: rest ->
            i :: spliceFrameExits exit rest


-- FM-3 (i) — THE APPLY FAMILY, as the MANGLED symbols the emitted calls carry.
-- Enumerated from runtime.mid's ACTUAL `Rt.rootPush*` callers (`rg -n rootPush
-- runtime.mid` plus the enclosing-defun scan), not from a list carried in a
-- brief: Rt.rootPush and its three wrappers, Rt.frame-enter, Rt.main, Rt.apply,
-- Rt.apply-tail, Rt.applyTailGo, Rt.applyPartGo, Rt.hostRun.  A defun that
-- calls NONE of these can have no registry entry naming a slot in its own
-- frame — the entry a pusher writes names a slot in its DIRECT caller's frame —
-- so its watermark is dead.
--
-- SPELLED OUT AS LITERALS, never built with `mangle` at run time: a top-level
-- non-literal value is RECOMPUTED AT EVERY USE in the selfhost.  MEASURED on
-- this unit's first cut, which wrote `List.map (\k -> "q_" ++ mangle k) [...]`:
-- the compiler's own emit called that list ONCE PER INSTRUCTION of every defun
-- (a 344-byte frame plus eleven char-by-char `mangle` walks each time), i.e. a
-- per-instruction cost the elision was paying for.  The predicate is a chain of
-- string comparisons instead — no list, no allocation.
isApplyPushSym : String -> Bool
isApplyPushSym name =
    (name == "q_Rt_x2erootPush")
        || (name == "q_Rt_x2erootPushPtr")
        || (name == "q_Rt_x2erootPushValue")
        || (name == "q_Rt_x2erootPushValueArray")
        || (name == "q_Rt_x2eframe_x2denter")
        || (name == "q_Rt_x2emain")
        || (name == "q_Rt_x2eapply")
        || (name == "q_Rt_x2eapply_x2dtail")
        || (name == "q_Rt_x2eapplyTailGo")
        || (name == "q_Rt_x2eapplyPartGo")
        || (name == "q_Rt_x2ehostRun")


-- A tcall is a direct call for this purpose: it hands the callee the same slot
-- addresses a call would.
isApplyPushInst : Inst -> Bool
isApplyPushInst inst =
    case inst of
        Call _ _ (Il.Sym name) _ ->
            isApplyPushSym name

        TailCall _ (Il.Sym name) _ ->
            isApplyPushSym name

        _ ->
            False


-- FM-3 (ii) — the bump store, read back off the emitted body: `storel N, %lp`
-- is the ONLY thing that writes the header's live word, and the enter-side
-- `storel 0, %lp` is added by the prologue AFTER this predicate runs (it is not
-- in `bumped`), so a body that matches here has no bump at all.
isLiveBumpStore : Inst -> Bool
isLiveBumpStore inst =
    case inst of
        Store StoreL _ (Il.Tmp a) ->
            a == livePtrTmp

        _ ->
            False


-- A FULL-width Value store into a slot — the only thing that makes a slot
-- covered.  The word arm's Value IS one 8-byte word, so StoreL/StoreD/blit(8)
-- all qualify; a `storew` does NOT (it writes the low 4 bytes of the tag word,
-- which on this arm is half a Value — the trap U-P3's brief names, and the
-- reason this predicate is not "any store to the slot").
--
-- The slot is recognised by its ADDRESS TEMP (`%s<i>`, withPrologue's
-- slotDefs): every interior address is a further Add off one of those, so only
-- a BARE `%s<i>` operand is a slot write.  The map is built from nslots rather
-- than parsed out of the name — the subset has no String.toInt.
fullSlotWrite : Dict String Int -> Int -> Inst -> Maybe Int
fullSlotWrite slots valBytes inst =
    case inst of
        Store StoreL _ (Il.Tmp a) ->
            Dict.get a slots

        Store StoreW _ (Il.Tmp a) ->
            -- THE 4-BYTE ARM'S FULL WRITE (VAL-REMOVAL V1/U1c-2b-fix).  A
            -- Value is `layout.valSizeBytes` wide, and at 4 bytes that width
            -- IS `storew` (`valueStoreOf` -> StoreW), so a `storew` writes the
            -- whole slot and covers it.  Recognising only StoreL/StoreD/Blit
            -- here left the pass blind to 5,759 of the 5,802 value-slot writes
            -- in vecfill's 4-byte emit (MEASURED), so `live` stayed at the
            -- prologue's blits and every young block named by a BODY slot was
            -- left un-relocated by the scavenge: a stale root, MEASURED as
            -- Rt.symEq reading a poisoned body at ~124k live objects.  At 8
            -- bytes this arm is UNREACHABLE by construction (a storew there is
            -- half a slot — the trap the note below names), so the w64 emit is
            -- unchanged and the corpus stays byte-identical.
            if valBytes == 4 then
                Dict.get a slots

            else
                Nothing

        Store StoreD _ (Il.Tmp a) ->
            Dict.get a slots

        Blit _ (Il.Tmp a) n ->
            if n >= valBytes then
                Dict.get a slots

            else
                Nothing

        _ ->
            Nothing


isCallInst : Inst -> Bool
isCallInst inst =
    case inst of
        Call _ _ _ _ ->
            True

        _ ->
            False


-- 1 + the highest slot that definitely holds a Value, or 0 for none.  A
-- bitset's answer is `bsHighestPlus1` (the top non-empty word, then the top bit
-- in it), so the per-element fold this used to be is gone.
bumpOf : Array Int -> Int
bumpOf st =
    bsHighestPlus1 st


-- THE CONVERGENCE TEST, AS A WEIGHT AND NOT AS `==`.  Every step of this
-- dataflow SHRINKS (a block's state is an intersection of its predecessors' and
-- a set of fixed writes, so it can only lose slots), which makes "the sum of the
-- slot counts plus the stored values" a measure that strictly decreases whenever
-- anything changed — so an unchanged weight IS the fixpoint.  It is spelled this
-- way because `==` on a Dict of Sets is a deep structural compare that no
-- selfhost path exercises: MERGED into this unit's first staged driver, the
-- word-arm build of the compiler reached a Mid prim's HALT arm on it (a
-- pre-existing word-arm gap in a prim nothing else calls).
stateWeight : ( Array Int, Int ) -> Int
stateWeight state =
    bsPopcount (Tuple.first state) + Tuple.second state


-- THE MUST-MERGE, BY HAND.  `Set.intersect` is core-libs' `Dict.filter`, and
-- NO selfhost path exercises that primitive: MERGED into this unit's first
-- staged driver, the word-arm build of the compiler reached a Mid prim's HALT
-- arm inside it (a pre-existing word-arm gap in a prim nothing calls, which is
-- a finding of its own).  Set.member/insert/foldl are all exercised, so the
-- intersection is spelled with those.
keepBoth : Array Int -> Array Int -> Array Int
keepBoth a b =
    bsInter a b


type alias LiveBumpOpts =
    { valBytes : Int
    , nslots : Int
    , seed : Set Int
    , slots : Dict String Int
    }


{-| Rewrite one PFrame word-arm body into the U-P3 shape: a `storel L, %lp`
before every call, and the enter-side zero list.  The analysis is a forward
MUST dataflow over the block CFG — the state is `(slots that definitely hold a
Value, the live count already established on every path)`, the merge is
(intersection, min), and the entry block starts from the prologue's writes with
nothing stored.  A block with no predecessor starts EMPTY (not from the top):
unreachable code is then analysed as if nothing were written, which covers
nothing it should not.

The iteration is a decreasing chain on a finite lattice, so it terminates: each
round either stabilises or strictly shrinks one block's state, and the total
shrinkage is bounded by the total STARTING weight — `blocks * (2 * nslots + 1)`,
since a block starts at popcount `nslots` plus level `nslots + 1`.  That is the
fuel (see the worklist's own comment for why it is spent per step, not per
sweep).

-}
liveBumpPass : LiveBumpOpts -> List Block -> ( List Block, List Int )
liveBumpPass opts blocks =
    let
        -- THE BLOCK GRAPH, BUILT ONCE (the predecessors this analysis merges
        -- over, the successors a worklist enqueues).
        cfg =
            blockCfg blocks

        emptyBs =
            bsEmpty opts.nslots

        seedBs =
            bsFromList opts.nslots (Set.toList opts.seed)

        top =
            bsAll opts.nslots

        -- one block's transfer: bump before every call, then record the writes
        transfer ( st, ln ) body =
            List.foldl
                (\i ( s0, l0 ) ->
                    let
                        ( s1, l1 ) =
                            if isCallInst i then
                                let
                                    b =
                                        bumpOf s0
                                in
                                if b > l0 then
                                    ( s0, b )

                                else
                                    ( s0, l0 )

                            else
                                ( s0, l0 )
                    in
                    case fullSlotWrite opts.slots opts.valBytes i of
                        Just k ->
                            ( bsInsert k s1, l1 )

                        Nothing ->
                            ( s1, l1 )
                )
                ( st, ln )
                body

        inStateOf st lbl =
            if lbl == cfg.entry then
                ( seedBs, 0 )

            else
                case Maybe.withDefault [] (Dict.get lbl cfg.preds) of
                    [] ->
                        ( emptyBs, 0 )

                    ps ->
                        List.foldl
                            (\p ( sa, la ) ->
                                case Dict.get p st of
                                    Just sl ->
                                        let
                                            ( s, l ) =
                                                sl
                                        in
                                        ( keepBoth sa s, min la l )

                                    Nothing ->
                                        ( sa, la )
                            )
                            ( top, opts.nslots + 1 )
                            ps

        byLabel =
            Dict.fromList (List.map (\b -> ( b.label, b )) blocks)

        -- A WORKLIST, NOT FULL SWEEPS.  The state is a decreasing chain on a
        -- finite lattice, so its fixpoint is UNIQUE and the iteration order is
        -- free: a block is reprocessed only when a PREDECESSOR's state moved,
        -- and its successors are enqueued only when its own state strictly
        -- shrank.  The sweep shape this replaces walked every block of every
        -- defun once per round, and the compiler's own emit has defuns with
        -- hundreds of blocks, most of them settled long before the last round.
        --
        -- TERMINATION is the same argument the fuel counted, and `fuel` still
        -- counts it: every EFFECTIVE step strictly shrinks one block's state by
        -- at least 1, and the total shrinkage is bounded by the total STARTING
        -- weight, `blocks * (2 * nslots + 1)` (popcount `nslots` + level
        -- `nslots + 1` per block).  A step that changes nothing consumes the
        -- queue entry instead of the fuel.
        work fuel queue sts =
            if fuel <= 0 then
                sts

            else
                case queue of
                    [] ->
                        sts

                    lbl :: rest ->
                        case Dict.get lbl byLabel of
                            Just b ->
                                let
                                    next =
                                        transfer (inStateOf sts lbl) b.body
                                in
                                if stateWeight next == stateWeight (Maybe.withDefault next (Dict.get lbl sts)) then
                                    work fuel rest sts

                                else
                                    work (fuel - 1)
                                        (Maybe.withDefault [] (Dict.get lbl cfg.succs) ++ rest)
                                        (Dict.insert lbl next sts)

                            Nothing ->
                                work fuel rest sts

        states =
            if List.any (\b -> List.any isCallInst b.body) blocks then
                -- FUEL PER EFFECTIVE STEP, not per sweep: the sweep shape this
                -- replaced spent one per FULL sweep, so the old number was a
                -- count of sweeps.  A step is one block's state change, so the
                -- budget is the whole starting weight (see `work`) plus one
                -- block's worth of margin.
                work
                    ((List.length blocks + 1) * (2 * opts.nslots + 1) + 8)
                    (List.map .label blocks)
                    (Dict.fromList (List.map (\b -> ( b.label, ( top, opts.nslots + 1 ) )) blocks))

            else
                -- NO CALL, NO SAFEPOINT, nothing to bump: the common case for a
                -- leaf defun, and the reason this pass costs nothing on one.
                Dict.fromList (List.map (\b -> ( b.label, ( emptyBs, 0 ) )) blocks)

        -- the emitted pass: identical decisions to `transfer`, plus the body.
        -- The accumulator is a RECORD, not a tuple: the subset's pattern support
        -- is flat tuples only (a nested tuple pattern parses and then reads the
        -- wrong lanes — MEASURED as a segfault in the staged bootstrap driver).
        emitIn st0 ln0 body =
            let
                step i acc =
                    let
                        s0 =
                            acc.written

                        l0 =
                            acc.stored

                        b =
                            if isCallInst i then
                                bumpOf s0

                            else
                                l0

                        emits =
                            isCallInst i && b > l0

                        acc1 =
                            if emits then
                                { acc
                                    | insts = Store StoreL (Il.Con b) (Il.Tmp livePtrTmp) :: acc.insts
                                    , stored = b
                                    , zeros = List.filter (\k -> not (bsMember k s0)) (List.range 0 (b - 1)) ++ acc.zeros
                                }

                            else
                                acc

                        acc2 =
                            case fullSlotWrite opts.slots opts.valBytes i of
                                Just k ->
                                    { acc1 | written = bsInsert k acc1.written }

                                Nothing ->
                                    acc1
                    in
                    { acc2 | insts = i :: acc2.insts }
            in
            List.foldl step { insts = [], written = st0, stored = ln0, zeros = [] } body

        walked =
            List.map
                (\b ->
                    let
                        ( st0, ln0 ) =
                            inStateOf states b.label

                        done =
                            emitIn st0 ln0 b.body
                    in
                    ( { b | body = List.reverse done.insts }, done.zeros )
                )
                blocks
    in
    ( List.map Tuple.first walked
    , Set.toList (Set.fromList (List.concatMap Tuple.second walked))
    )


-- The block that follows `lbl` in EMISSION order (QBE's Fallthrough).
nextLabel : List String -> String -> List String
nextLabel labels lbl =
    case labels of
        [] ->
            []

        x :: rest ->
            if x == lbl then
                case rest of
                    y :: _ ->
                        [ y ]

                    [] ->
                        []

            else
                nextLabel rest lbl



-- rt_callN: the arity dispatch table entry.  rt_apply cannot call a
-- generated function directly (it only has the code pointer), so it calls
-- through these; QBE allows `call %fn(...)` through a temporary.
--
-- ABI NOTE (MEASURED, the hard way): a `:val %a` PARAMETER arrives by value
-- ON THE STACK — a Zig caller passing `*Value` in a register mismatches and
-- the callee reads garbage.  So these dispatchers take PLAIN `l` pointer
-- params and pass each as a `:val` CALL ARGUMENT — QBE copies the 40 bytes
-- from the pointer onto the outgoing stack at the call site, which is
-- exactly what a C/Zig `*Value` argument is.
rtCallFuncs : RtLayout.ValLayout -> List Func
rtCallFuncs layout =
    List.map
        (\n ->
            let
                argNames =
                    List.map (\i -> "a" ++ String.fromInt i) (List.range 0 (n - 1))

                params =
                    ( "fn", Base L ) :: ( "e", Base L ) :: List.map (\a -> ( a, Base L )) argNames

                -- PERF VR3b2 — THE `:val` PARAMETER ABI IS NOT SIZE-INVARIANT.
                -- MEASURED on the vendored qbe: a `:val` parameter arrives BY
                -- VALUE ON THE STACK when the aggregate is 40 bytes and IN A
                -- REGISTER when it is 8 (amd64/sysv.c passes <=16 B aligned
                -- aggregates in registers).  A `:val` CALL ARGUMENT built from
                -- an `l` operand is the 40-byte case only because qbe puts the
                -- aggregate in memory and reads the `l` as its address; at 8
                -- bytes it passes the `l` ITSELF as the word — i.e. the
                -- POINTER instead of the value it points at.  So under the
                -- word arm each pointer is dereferenced first and the loaded
                -- word is what crosses.  The callee side needs no change: its
                -- prologue `blit %a<i>, %s<slot>, 8` copies the aggregate
                -- either way.
                loadArgs =
                    if wordArmLayout layout then
                        List.map (\a -> Load (Just ("v" ++ a)) (valueTyOf layout) (valueLoadOf layout) (Il.Tmp a)) argNames

                    else
                        []

                -- THE PARAMETER REGISTER IS `l` ON EVERY INSTANCE (`params`
                -- below), so a 4-byte value word is widened before it crosses:
                -- the arg slots hold the value word and qbe refuses a `w` temp
                -- in an `l` argument position (MEASURED at
                -- QBE_WORDWIDTH=32: "invalid type for first operand %va0 in
                -- arg").  `extsw` is exact — the word a closure parameter
                -- carries is an i32 at 4 bytes and the callee re-enters the
                -- value word with `storew`/`blit`, i.e. these 4 bytes.  At 8
                -- bytes there is no instruction and the SAME name crosses, so
                -- the 8-byte emit is byte-identical (the corpus is the proof).
                widenArgs =
                    if wordArmLayout layout && valueTyOf layout == W then
                        List.map (\a -> Unary (Just ("w" ++ a)) L Extsw (Il.Tmp ("v" ++ a))) argNames

                    else
                        []

                argName a =
                    if wordArmLayout layout && valueTyOf layout == W then
                        "w" ++ a

                    else
                        "v" ++ a

                callArgs =
                    if wordArmLayout layout then
                        ArgEnv (Il.Tmp "e") :: List.map (\a -> ArgVal (Base L) (Il.Tmp (argName a))) argNames

                    else
                        ArgEnv (Il.Tmp "e") :: List.map (\a -> ArgVal (Base L) (Il.Tmp a)) argNames
            in
            { name = "rt_call" ++ String.fromInt n
            , export_ = True
            -- U3a: the closure ABI returns the finished Value, so this bridge
            -- FORWARDS it — Value in, Value out, one copy — and there is
            -- nothing left to bounce.  It deliberately does NOT become a
            -- `tcall`: its only growing-stack consumer was Rt.bounceGo
            -- (deleted with the trampoline), and every remaining caller READS
            -- the returned value.  FM-1: the class is the ARM's, and it is ONE
            -- binding (`valueRetClassOf`) — the bridge's own `ret`, its inner
            -- call and the closure bodies it forwards to cannot disagree.
            , ret = valueRetClassOf layout
            , envParam = False
            , params = params
            , blocks =
                [ { label = "start"
                  , body =
                        loadArgs
                            ++ widenArgs
                            ++ [ Call (Just "r") (valueRetClassOf layout) (Il.Tmp "fn") callArgs ]
                  , jump = Ret (Just (Il.Tmp "r"))
                  }
                ]
            }
        )
        (List.range 0 layout.maxArity)


-- rt_callwN — THE WORD-ABI ENTRY DISPATCH (F9).  `Rt.main` names a defun from
-- argv and has only its CODE POINTER, so it must go through a generated bridge
-- (the rt_callN precedent).  But a word-ABI defun — every parameter one raw
-- word, the result one raw word (the meta row's class 2) — takes neither of
-- rt_callN's two transformations: it must NOT receive the caller's tagged
-- Values, and its result is a raw word, not a Value.  So this bridge passes
-- each argument THROUGH untouched (`l` in, `l` in the inner call) and hands the
-- RAW result back through a caller-supplied cell.
--
-- WHY OUT-OF-BAND AND NOT A RESULT CLASS.  The Mid surface can only spell an
-- indirect call as `aggcall val` (Ast's EAggCall has exactly two shapes, `ret`
-- and `val`, and U3b made `val` the only legal one), and a `:val` call result
-- is, per QBE's IL contract, "a POINTER to a memory location holding the
-- value" — an address, not a word.  So the result cannot be read as the raw
-- word the callee returned, and this family stores it into `out` instead; `Rt`
-- reads it with `wload(out, 0)`.  The alternative — spelling the boxing here —
-- would be a SECOND statement of `mknum`, which the untag/box discipline
-- forbids.
--
-- NO `env` ARGUMENT in the inner call (unlike rt_callN's `ArgEnv`): the callee
-- is a top-level defun, whose signature has no environment parameter.  The `e`
-- parameter is kept so the driver's argument list has one shape for both
-- families; it is passed as 0 and dropped here.
rtCallwFuncs : RtLayout.ValLayout -> List Func
rtCallwFuncs layout =
    List.map
        (\n ->
            let
                argNames =
                    List.map (\i -> "a" ++ String.fromInt i) (List.range 0 (n - 1))

                params =
                    ( "fn", Base L )
                        :: ( "e", Base L )
                        :: ( "out", Base L )
                        :: List.map (\a -> ( a, Base L )) argNames
            in
            { name = "rt_callw" ++ String.fromInt n
            , export_ = True
            -- The class is the VALUE-WORD class of this instance (FM-1's one
            -- statement): the callee IS a word-ABI defun on the arm this family
            -- is emitted for, so its result class is `l` at 8 bytes and `w` at
            -- 4 — the same class the callee's own `function` line carries.
            , ret = valueRetClassOf layout
            , envParam = False
            , params = params
            , blocks =
                [ { label = "start"
                  , body =
                        [ Call (Just "r")
                            (valueRetClassOf layout)
                            (Il.Tmp "fn")
                            (List.map (\a -> ArgVal (Base L) (Il.Tmp a)) argNames)
                        , Store (valueStoreOf layout) (Il.Tmp "r") (Il.Tmp "out")
                        ]
                  , jump = Ret (Just (Il.Tmp "r"))
                  }
                ]
            }
        )
        (List.range 0 layout.maxArity)


-- rt_call2r: the two-range apply bridge (stage 6 P1d Step B).  Rt.apply's
-- saturated/over-applied arms build `buf = [captures(napp) ++ args(nargs)]`
-- and hand it to rt_callN, whose callee blits its params from ONE contiguous
-- array — so every closure call pays a malloc(640) + two copyWords loops just
-- to stage the two ranges together.  This bridge takes the two ranges
-- separately (code, caps, napp, args, nargs): the callee's free-variable
-- captures are passed as its env (`e = caps + napp*40`), and its params are
-- the applied captures (caps[0..napp)) then the applied args (args[0..nargs))
-- — param i's pointer is (i < napp) ? caps + i*40 : args + (i-napp)*40,
-- computed with a branchless select (no copy, no malloc).  B4 closed the
-- hatch, so finishModule emits it unconditionally (the Mid route is the only
-- route).
--
-- ARITY > 16: the dispatch chain ends at @arity{maxArity} (the last c{k} test
-- falls through), so arity > maxArity would run the arity-16 block and read
-- params past both ranges — silent corruption.  UNREACHABLE by construction:
-- Lower rejects an arity over maxArity loudly (the same convention as
-- Rt.callArity's table and Rt.bounceGo's 17-arm chain, whose own note at
-- runtime.mid:4332 documents the same gap).  Kept as a stated parity gap, not
-- a live hazard; if maxArity ever grows, this chain follows it automatically.
rtCallTwoRange : S -> Func
rtCallTwoRange s =
    let
        layout =
            s.c.layout

        -- U3a/AREA 6 — THE CLASS, in ONE binding.  This function's own return
        -- class and the class it `tcall`s with are the SAME value, so the hop
        -- cannot be a class mismatch: `closureRetClass` is the closure ABI's
        -- one statement of it (`:val` on both arms), and `lowerFunBody` gives
        -- every RtGeneric body — which is what `%code`, the DYNAMIC callee
        -- here, points at — that same class.  A mismatch is therefore
        -- unrepresentable AT THIS SITE, and the check that can still fail is
        -- the backend's abi1 C4, which REFUSES a tcall whose class disagrees
        -- with the enclosing function's BY NAME ("tcall: the callee returns an
        -- aggregate, the enclosing function does not") — never a silent call.
        -- Both directions are measured in tools/qbe/tcall-class-probe.sh.
        tailClass =
            closureRetClass s

        -- (i < napp) ? caps + i*40 : args + (i-napp)*40, branchless:
        --   p = (args - napp*40) + (i<napp)*(caps + napp*40 - args) + i*40
        paramPtr : Int -> List Inst
        paramPtr i =
            [ Cmp (Just ("ci" ++ String.fromInt i)) L Cslt (Il.Con i) (Il.Tmp "napp")
            , Unary (Just ("cl" ++ String.fromInt i)) L Extuw (Il.Tmp ("ci" ++ String.fromInt i))
            , Bin (Just ("sel" ++ String.fromInt i)) L Mul (Il.Tmp ("cl" ++ String.fromInt i)) (Il.Tmp "diff")
            , Bin (Just ("pa" ++ String.fromInt i)) L Add (Il.Tmp "base") (Il.Tmp ("sel" ++ String.fromInt i))
            , Bin (Just ("p" ++ String.fromInt i)) L Add (Il.Tmp ("pa" ++ String.fromInt i)) (Il.Con (i * layout.valSizeBytes))
            ]

        -- THE WORD ARM'S ARGUMENT LOAD — and WHY IT IS NOT IN THE ARITY BLOCK.
        -- A `tcall` must be the LAST INSTRUCTION of its block (abi1 checks it),
        -- and this backend's `gcm` BREAKS that invariant on any block that both
        -- loads and tcalls: `sink()` re-materialises a load's address chain in
        -- the load's block via `addins`, which APPENDS — so the copies land
        -- AFTER the tcall.  The copies it recurses into are dead (`sinkref`
        -- emits the instruction BEFORE rewriting its args), so `schedblk` has
        -- no use edge to order them by and leaves them where they landed.
        -- MEASURED: the arity blocks' address chains are shared prefixes, so
        -- `gvn` CSEs them into a dominator; the load then has no local chain
        -- and `sink()` fires every time.  (The val arm never sees this: it
        -- passes arg POINTERS, so its tcall blocks hold no load at all.)
        -- Moving the load one block EARLIER — into the dispatch block that
        -- proves the argument exists — leaves every tcall block with only
        -- env/args/tcall, and the dead copies land in a block with no tcall.
        -- SAFE: `@c{k}` is reached only when `arity >= k` (every `@c{j}` before
        -- it tested `arity == j` and fell through), so argument k-1 is always
        -- present.  Cost is unchanged: each argument is loaded exactly once.
        argLoad : Int -> List Inst
        argLoad i =
            paramPtr i
                ++ [ Load (Just ("pv" ++ String.fromInt i)) (valueTyOf layout) (valueLoadOf layout) (Il.Tmp ("p" ++ String.fromInt i)) ]
                ++ (if valueTyOf layout == W then
                        -- THE PARAMETER REGISTER IS `l` (VAL-REMOVAL V1/U1c-2a):
                        -- a 4-byte value word is widened before it crosses, the
                        -- same reason and the same `extsw` as `rtCallFuncs`.
                        -- MEASURED at QBE_WORDWIDTH=32: "invalid type for first
                        -- operand %pv0 in arg".  At 8 bytes no instruction and
                        -- the same name crosses (byte-identical).
                        [ Unary (Just ("wv" ++ String.fromInt i)) L Extsw (Il.Tmp ("pv" ++ String.fromInt i)) ]

                    else
                        []
                   )

        arityBlock : Int -> Block
        arityBlock n =
            let
                callArgs =
                    ArgEnv (Il.Tmp "e")
                        :: List.map
                            (\i ->
                                ArgVal (Base L)
                                    (Il.Tmp
                                        (if wordArmLayout layout then
                                            (if valueTyOf layout == W then
                                                "wv" ++ String.fromInt i

                                             else
                                                "pv" ++ String.fromInt i
                                            )

                                         else
                                            "p" ++ String.fromInt i
                                        )
                                    )
                            )
                            (List.range 0 (n - 1))

                -- U3a — THE TCALL, and its budget.  The callee is the closure's
                -- code pointer and it now returns the finished `:val` (the
                -- closure ABI flipped), so this hop can JUMP: `rt_call2r`'s
                -- frame is reused by the callee instead of stacking under it.
                -- The budget is the same one `maxTailCallArgs` states for the
                -- DSL — rdi is spent on the hidden sret pointer and rax on the
                -- closure env, leaving four integer registers for params plus
                -- the sret/env pair.  Arity 5+ keeps the ordinary call: the
                -- callee then returns THROUGH this frame to this frame's
                -- caller — a CONSTANT +1 per such hop, not growth (this func
                -- was itself tcall'd into, so its frame is the loop's slot).
                --
                -- ON BOTH ARMS — the word arm's exclusion is GONE, and it went
                -- by MEASUREMENT, not by re-argument (perf word-arm-area6).
                -- It stood on this: "dropping `not (wordArmLayout layout)`
                -- makes the word arm emit `tcall :val %code(env %e, l %pv0)`
                -- in a block that LOADED `%pv0` first, and the vendored QBE
                -- REJECTS exactly that — 'tcall must be the last instruction
                -- of its block'".  MEASURED at the tree before this commit,
                -- four shapes: that EXACT shape ASSEMBLES (rc 0) — a
                -- `tcall :val` with `%pv0b =l loadl %pv0` immediately before
                -- it AND a bare `ret` after it, inside a caller returning
                -- `:val`.  The reproduction that had seemed to red it was
                -- malformed in two independent ways: its `export function`
                -- omitted the return type ("newline expected, got ??"), and
                -- its mutation put the load AFTER the tcall, which trips the
                -- bare-`ret` rule rather than anything about the load.  (The
                -- load does move on this arm — one block earlier, see
                -- `argLoad` — but for a different reason: `gcm`'s sink pass
                -- appends dead copies to a block that both loads and tcalls,
                -- which is a REAL refusal and is what the first cut hit.)
                -- What QBE DOES refuse is a CLASS MISMATCH — a caller returning `l`
                -- while the callee returns `:val` — and that is unreachable
                -- from here: `tailClass` is ONE binding, used by the tcall,
                -- by the ordinary call's result and by this function's own
                -- `ret`, and the closure bodies `%code` names read the same
                -- `closureRetClass`.  Both directions (the legal emit
                -- assembles; a mutated class is refused BY NAME) are measured
                -- in tools/qbe/tcall-class-probe.sh.
                --
                -- WHAT THE EXCLUSION COST, MEASURED on the flipped tree with
                -- clostail-big's own instrument (an OWNED 8 MiB stack via
                -- prlimit + QBE_NO_RLIMIT=1): the generic-apply tail chain was
                -- NOT constant-stack — n=8000 rc 0, n=9000 rc 139 (SIGSEGV),
                -- ~1 KB per hop, because every hop of a RE-ENTERED chain
                -- stacked one `rt_call2r` frame.  The "constant +1 per such
                -- hop" above is true only for a chain that does not re-enter;
                -- the closure tail chain does.  With the tcall it is FLAT at
                -- n=1e6 under that same owned stack (the qbe-check
                -- `clostail-big` row, green since this commit).
                canTail =
                    n <= maxTailCallArgs
            in
            { label = "arity" ++ String.fromInt n
            , body =
                (if wordArmLayout layout then
                    -- the last arity has no `@c{maxArity}` to have loaded its
                    -- final argument, so it loads that one itself — safe here
                    -- because arity > maxTailCallArgs means an ordinary CALL,
                    -- which has no last-instruction rule.
                    if n == layout.maxArity then
                        argLoad (n - 1)

                    else
                        []

                 else
                    List.concatMap paramPtr (List.range 0 (n - 1))
                )
                    ++ [ if canTail then
                            TailCall tailClass (Il.Tmp "code") callArgs

                         else
                            Call (Just "r") tailClass (Il.Tmp "code") callArgs
                       ]
            , jump =
                if canTail then
                    Ret Nothing

                else
                    Ret (Just (Il.Tmp "r"))
            }

        -- @c{k}: arity == k ? arity{k} : next.  k runs 1..maxArity-1; the last
        -- falls through to @arity{maxArity} (arity is bounded <= maxArity by
        -- the closure arity check, so the chain is total).
        dispatchBlock : Int -> Block
        dispatchBlock k =
            { label = "c" ++ String.fromInt k
            , body =
                (if wordArmLayout layout then
                    argLoad (k - 1)

                 else
                    []
                )
                    ++ [ Cmp (Just ("d" ++ String.fromInt k)) L Ceq (Il.Tmp "arity") (Il.Con k) ]
            , jump =
                Jnz (Il.Tmp ("d" ++ String.fromInt k))
                    ("arity" ++ String.fromInt k)
                    (if k < layout.maxArity - 1 then
                        "c" ++ String.fromInt (k + 1)

                     else
                        "arity" ++ String.fromInt layout.maxArity
                    )
            }

        start =
            { label = "start"
            , body =
                [ Bin (Just "napp40") L Mul (Il.Tmp "napp") (Il.Con layout.valSizeBytes)
                , Bin (Just "e") L Add (Il.Tmp "caps") (Il.Tmp "napp40")
                , Bin (Just "diff") L Sub (Il.Tmp "e") (Il.Tmp "args")
                , Bin (Just "base") L Sub (Il.Tmp "args") (Il.Tmp "napp40")
                , Bin (Just "arity") L Add (Il.Tmp "napp") (Il.Tmp "nargs")
                , Cmp (Just "d0") L Ceq (Il.Tmp "arity") (Il.Con 0)
                ]
            , jump =
                Jnz (Il.Tmp "d0") "arity0" (if layout.maxArity > 0 then "c1" else "arity0")
            }
    in
    { name = "rt_call2r"
    , export_ = True
    -- U3a: `:val` out — the callee returns the finished Value.  AREA 6: the
    -- SAME binding the arity blocks `tcall` with (`tailClass`), so the tcall's
    -- class and this function's own cannot disagree.
    , ret = tailClass
    , envParam = False
    , params =
        [ ( "code", Base L )
        , ( "caps", Base L )
        , ( "napp", Base L )
        , ( "args", Base L )
        , ( "nargs", Base L )
        ]
    , blocks =
        start
            :: (List.map dispatchBlock (List.range 1 (layout.maxArity - 1))
                    ++ List.map arityBlock (List.range 0 layout.maxArity)
               )
    }


-- F1 — THE ENTRY'S ABI CLASS, the meta row's class word (RtLayout.metaClassOffset).
--
-- WHY THE ROW NEEDS IT: `Rt.main` names the entry from argv and calls it
-- through `rt_callN`, which passes the caller's argument VALUES in `l`
-- registers and reads a `:val` result.  An entry whose signature uses a `d`
-- register (a `float` parameter, or a `float` result) is a different ABI and
-- cannot be called that way; before this word the driver called it anyway, and
-- the miscompile was silent (MEASURED: `-> float` entry printed 0, float-param
-- entry segfaulted rc=139).
--
-- DERIVED FROM THE EMITTED SIGNATURE, not from a second table: `paramWidths` is
-- the same per-parameter width list `paramWords` (Mid.Rt, DPARAM's table) gave
-- the prologue and every call site — width 0 IS the `d` register — and
-- `func.ret` is the class `rawAbiRetSigClass` gave the signature.  So the row
-- cannot say `d` where the emitted `function` line says `l`, or the reverse.
--
-- F9 ADDED THE TWO WORD-ABI CLASSES.  2 IS THE WORD ABI: a defun whose every
-- parameter is ONE raw word and whose result is one raw word (`defun chain(n :
-- word) -> word`) is called correctly by NO other route: `rt_callN` hands it
-- the caller's tagged VALUES (MEASURED on F1's tree: `UserMidElseif.chain 3`
-- printed 5 instead of 40, `chain 0` printed `[]`, `onesided 1` SIGSEGVed) and
-- the float class is a different register file.  The signal is `rawAbi` — the
-- SAME `Mid.Rt.abiTable` membership (`wordAbiSig`) that decides this defun's
-- prologue and every call site — so the class cannot name an ABI the emitted
-- signature does not have.  Two exclusions keep it honest, and the first one
-- has a class of its own since the fix round:
--
--   * width > 1 with a word result is CLASS 3, not 0.  A width-0 parameter is
--     the `d` class (class 1 already claims it); a width>1 one is a STRUCT
--     VALUE, so `rawAbi` still holds (a struct parameter FORCES the word ABI)
--     while the callee reads a block ADDRESS — an argument the by-name driver
--     can build on NEITHER arm: `rt_callwN` would pass a word where the
--     address belongs, and `rt_callN` a tagged Value where the word belongs.
--     Class 0 here was a SILENT MISCOMPILE (MEASURED, c789891: a struct-param
--     `-> word` entry named by name SIGSEGVed, rc=139), so `Rt.main` refuses
--     class 3 by name instead.
--   * a non-word result is NOT class 2.  `rt_callwN` returns the raw word and
--     the driver boxes it with `mknum`, which is a NUMBER constructor; an
--     aggregate result (the `rawAbi` OVERRIDE keys, Rt-only and never in this
--     table) has no box.
--
-- CLASS 0 IS THEREFORE EXACTLY THE VALUE ABI (`rt_callN` in, `:val` out): every
-- signature this table can hand it is one the value ladder serves, and a
-- word-ABI signature is class 2 or class 3 — never 0.  A `val` PARAMETER beside
-- a word RESULT stays class 0, and correctly so: a `val` keeps the VALUE ABI
-- (`wordAbiSig`), so the value boundary TAGS the returned word (`return 7`
-- stores 56) and the driver's `:val` read is right (MEASURED: class-0 row,
-- `UserMidWordStruct.valw 5` -> 7).
entryAbiClass : PendingFunc -> Int
entryAbiClass p =
    if List.any (\w -> w == 0) p.paramWidths || p.func.ret == Base D then
        1

    else if p.rawAbi && isWordRetClass p.func.ret && not (List.all (\w -> w == 1) p.paramWidths) then
        3

    else if p.rawAbi && List.all (\w -> w == 1) p.paramWidths && isWordRetClass p.func.ret then
        2

    else
        0


{-| Is this the machine WORD class (the one `rt_callwN` forwards and `mknum`
boxes)?  `l` at 8 bytes, `w` at 4 (VAL-REMOVAL's width axis) — never `d`, never
an aggregate. -}
isWordRetClass : AbiTy -> Bool
isWordRetClass t =
    t == Base L || t == Base W


-- The driver's lookup table: one name string, one {name, code, arity} entry
-- per top-level defun, plus the array + length the runtime walks.
metaTable : List PendingFunc -> ( List DataDef, List Func )
metaTable pendings =
    let
        entries =
            List.filterMap
                (\p ->
                    case p.entryKey of
                        Just key ->
                            Just ( p, key )

                        Nothing ->
                            Nothing
                )
                pendings

        n =
            List.length entries

        nameDatas =
            List.indexedMap
                (\i ( _, key ) ->
                    { name = "mname" ++ String.fromInt i
                    , align = Just 8
                    , items = [ DStr key, DByte 0 ]
                    , export_ = False
                    }
                )
                entries

        -- One INLINE array of rows (name ptr, code ptr, arity w, class w = 24
        -- B/row at align 8).  The rows live in a SINGLE data symbol so their
        -- 24-byte stride holds by construction; the old `l $meta0, l $meta1`
        -- array of per-row POINTERS only resolved because QBE happened to emit
        -- the 20-byte row symbols contiguously at a 24-byte stride — a layout
        -- the Zig `[*]const Meta` type did not actually describe.
        --
        -- F1: the row's last 4 bytes are the ENTRY'S ABI CLASS
        -- (`entryAbiClass`, RtLayout.metaClassOffset) — they were the `z 4`
        -- alignment pad, so the stride and every reader's offsets are
        -- unchanged and the class costs the row nothing.
        metaRowsItems =
            List.concatMap
                (\( i, ( p, _ ) ) ->
                    [ DRef ("mname" ++ String.fromInt i)
                    , DRef p.func.name
                    , DWord p.nparams
                    , DWord (entryAbiClass p)
                    ]
                )
                (List.indexedMap (\i e -> ( i, e )) entries)

        tableDatas =
            [ { name = "meta_rows"
              , align = Just 8
              , items = metaRowsItems
              , export_ = False
              }
            , { name = "qbe_meta"
              , align = Just 8
              , items = [ DRef "meta_rows" ]
              , export_ = True
              }
            , { name = "qbe_meta_len"
              , align = Just 8
              , items = [ DWord n ]
              , export_ = True
              }
            ]
    in
    ( nameDatas ++ tableDatas, [] )


-- QBE identifiers are [a-zA-Z_$][a-zA-Z0-9_$]*; every other BYTE becomes
-- _xHH at a FIXED two digits, and any codepoint above a byte becomes _uHHHHHH
-- at a fixed six.  Fixed width is what makes mangle INJECTIVE on all strings:
-- a variable-width escape collides — before this fix mangle "_" and
-- mangle "\u{0005}f" both rendered _x5f (0x5f vs 0x5-then-"f").  Deterministic,
-- collision-free, and never parsed back.
mangle : String -> String
mangle str =
    String.join "" (List.map mangleChar (String.toList str))


mangleChar : Char -> String
mangleChar c =
    let
        code =
            Char.toCode c
    in
    if (code >= 48 && code <= 57) || (code >= 65 && code <= 90) || (code >= 97 && code <= 122) then
        String.fromChar c

    else if code < 256 then
        "_x" ++ hex2 code

    else
        "_u" ++ hex6 code


hex2 : Int -> String
hex2 code =
    String.fromChar (hexDigit (code // 16)) ++ String.fromChar (hexDigit (modBy 16 code))


-- 0x10FFFF (the largest codepoint) fits exactly: top pair <= 0x10.
hex6 : Int -> String
hex6 code =
    hex2 (code // 65536) ++ hex2 (modBy 65536 code // 256) ++ hex2 (modBy 256 code)


hexDigit : Int -> Char
hexDigit d =
    if d < 10 then
        Char.fromCode (48 + d)

    else
        Char.fromCode (87 + d) -- 'a' - 10 + d
