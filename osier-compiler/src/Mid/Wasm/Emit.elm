module Mid.Wasm.Emit exposing (emitBoundaryModuleAt, emitBoundaryModuleAtWith, emitBoundaryModuleAtWithPages, emitModuleAt, emitModuleAtWith, emitModuleAtWithPages, frameChainBytesFor, frameRegionBytesFor, pinnedMaxPages, stackLimit, synthesizedKeys, word32ProbeModule)

-- Mid.Wasm.Emit — `Mid.Ir` -> a WebAssembly BINARY module (W1 of the wasm
-- plan: handoff-jsbackend-wasm-plan §2 D6/D7, §3 W1; the JS<->wasm BOUNDARY is
-- W2, handoff-jsbackend-w2-ctx).
--
-- THIS IS A THIRD CONSUMER OF THE SAME TREE (`Mid.Interp` runs it,
-- `Mid.QbeModule` emits QBE IL, `Mid.Js.Emit` emits JavaScript), and it
-- replaces nothing above the IR: the front end, the audit and the runtime
-- splice are `Mid.WasmModule`'s, exactly as they are `Mid.JsModule`'s.
--
-- ======================== TWO MODES ========================
-- `emitModule` is W1's mode: the reached mid defuns as a module, every function
-- `(i64..) -> i64`, no helpers, no heap — the shape `Rt.vecStorePlain` needed
-- and the shape a host that stages raw WORDS drives.
--
-- `emitBoundaryModule` is W2's: the same defuns PLUS the marshalling surface
-- the generated JS host calls (§2 D3) —
--
--     __box_int(i64) -> i64          __unbox_int(i64) -> i64
--     __box_bool(i64) -> i64         __unbox_bool(i64) -> i64
--     __box_float(i64 bits) -> i64   __unbox_float(i64 bits) -> i64
--     __box_nil() -> i64             __unbox_tag(i64) -> i64
--     __box_string(i64 ptr, i64 len) -> i64    __unbox_data(i64) -> i64
--     __box_symbol(i64 ptr, i64 len) -> i64    __unbox_len(i64) -> i64
--     __box_cons(i64 car, i64 cdr) -> i64      __vec_get(i64 v, i64 i) -> i64
--     __box_vector(i64 n, i64 args) -> i64
--     __box_lambda(i64 handle) -> i64          __unbox_lambda(i64) -> i64  [W7d]
--     __reset()
--
-- plus a BUMP HEAP (`__alloc`, a mutable i64 global, `memory.grow`) and the
-- rawcall seats as wasm IMPORTS (`env.getpid` etc.) that the JS host provides
-- over node (§2 D3(ii)).
--
-- ======================== THE ABI (W2's slice of §2 D3) ========================
-- A `:val` (the 40-byte tagged value, `Mid.RtLayout.valLayout`) lives in wasm
-- linear memory.  A boundary value crosses as an i64 POINTER to that cell —
-- NOT as the QBE val arm's by-value 40-byte blit.  The two agree observationally
-- for this unit's served set because every served seat only READS its arguments
-- and the host copies (boxes) every value it passes in, so no aliasing of a
-- caller's storage is observable; making the by-value convention byte-exact is
-- W4's business (plan §3 W4), not a silent claim here.
--
-- THE CELL (valLayout): tag i32 at offset 0, payload word i at
-- `payloadBase + wordBytes*i` (8 + 8i), size `valSizeBytes` (40).  A string's
-- payload word 0 is its UTF-8 byte pointer and word 1 its BYTE length; a
-- symbol's word 0 is a NUL-terminated name; a cons's word 0 is the pair array
-- (element 0 = car, element 1 = cdr, elements 40 bytes apart).
--
-- ======================== THE PORTED SET ========================
-- W1 ported word literals, binders, `let`, `if` and RawBin RAdd/RMul +
-- RawWordLoad/Store (one small Rt defun's needs).  W2 ADDS exactly the nodes
-- the boundary's served seats need — each one a named constructor here, and
-- every other constructor still refused BY NAME (the matches are exhaustive,
-- so a new `Mid.Ir` constructor fails the build):
--
--   * `If` — the condition is a BOOLEAN `:val` (the val arm's `If` tests
--     `tag==3 && payload==0`; MEASURED in the val-arm .ssa of Rt.number?),
--     not W1's bare word;
--   * `ShortOr` — the val arm's `||` over boolean values, normalising to a
--     canonical boxed true/false;
--   * `Unsafe (RawTagIs v t)` — `i32.load(v+0) == t` as an i64 word 0/1;
--   * `Unsafe (RawPayload v w)` / `RawPayload32 v w` — the i64 / sign-extended
--     i32 payload word at `v + payloadBase + wordBytes*w`;
--   * `Unsafe (RawMkValue tag words)` — `__alloc(40)` + the tag + the payload
--     words (the heap cell every mknum/mkbool builds);
--   * `Unsafe (RawMkNumAssert word)` — the runtime's ASSERTED fixnum, i.e. the
--     same cell at the number tag: this lane has no overflow concept to assert,
--     so `mknum!` and `mknum` are one lowering here (the QBE val arm's
--     byte-identical emit of both is the measurement);
--   * `Unsafe (RawVecBody v)` — the element base (payload word 0);
--   * `Unsafe (RawVecLoad {vec,index})` — the element ADDRESS, 40-byte stride
--     (the value is that cell; the host unboxes it);
--   * `Unsafe (RawCallRaw {sym,args})` — a call to a declared wasm IMPORT.
--   * `Unsafe (RawCall {sym,args})` [W3] — a call to a PROGRAM defun of this
--     compile (a user `.mid` module's `call`, or `call Rt.<exported>`): a
--     direct wasm `call` by the callee's function index, plus the reach edge
--     `Mid.WasmModule.grefs` takes from the same node;
--   * `Unsafe (RawCmp {op,a,b})` [W3] — the mid lane's raw word comparison; all
--     six ops are one signed i64 instruction plus the 0/1 widening;
--   * `RawBin RSub` [W3] — the second arithmetic op (unary minus is `0 - w`).
--
-- ======================== THE HEAP (plan §5 item 1, R7) ========================
-- THE ROOTING RULE IS ENFORCED BY CONSTRUCTION HERE, not by the runtime's GC:
-- the wasm side owns a BUMP ALLOCATOR over linear memory, and the generated
-- host still calls `__reset` after EVERY boundary call — but at this width that
-- export is a NO-OP: the arena is MONOTONE (see that seat for the measurement
-- that forced it, and the 64 MiB ceiling it costs), so a boxed value DOES
-- outlive the call that made it, by design.  No collection runs, so a pointer
-- cannot go stale inside a call, and nothing is left to go stale across one.
-- The Mid GC is W4's (it is mid code and lands in wasm natively there).
--
-- ============ THE SAFEPOINT DISCIPLINE (ledger #952, V2 wave 2's audit) ============
-- THE RULE, stated as the property this emitter guarantees: a Value that lives
-- across a COLLECT SEAT lives in MEMORY (linear memory), never only in a wasm
-- local.  This is the wasm analog of the QBE lane's spill-slot rule (ledger
-- #370/#951), and it is enforced by CONSTRUCTION, in two steps:
--
--   1. THE SEATS ARE SYNTHESIZED (`synthesizedKeys`: `Rt.gcAlloc`,
--      `Rt.collect`, `Rt.gcInit`).  The runtime's own trees for those three —
--      the region collector, its mmap, its mark/sweep — NEVER enter a module:
--      `synthesizedBody` replaces the body, and `collectImports` takes no
--      import edge from an exempted defun (so a seat the body would have
--      rawcalled cannot be declared).  A module therefore contains NO
--      SCANNING, MOVING OR RECLAIMING code at all.
--   2. THE SYNTHESIZED BODIES ARE BUMP-ONLY.  `Rt.gcAlloc` takes its bytes
--      from `__malloc`/`__alloc`, `Rt.collect` answers a fresh nil cell from
--      the same bump, and `Rt.gcInit` publishes the region marker word.  None
--      of the three reads, marks, moves or frees a live cell, so no call to
--      one can invalidate a word another frame holds — in a local, in the
--      linear-memory cell, or in a caller's argument.
--
-- CONSEQUENCE, and it is the whole point: there is no collect seat in an
-- emitted module, so "a Value live only in a local across a collect seat"
-- cannot arise here.  A local (i64) is a raw word or a body address; the bump
-- heap never moves what it holds, and nothing rewinds the bump pointer (the
-- boundary's `__reset` is a no-op — the arena is monotone), so no word is
-- invalidated between host calls either.  The hazard becomes real the
-- day a collecting seat is wired in: then a value crossing it must be stored
-- into the frame/rooted cell BEFORE the seat, and `TestMain`'s
-- "WASM SAFEPOINT ..." rows are the instrument that goes red (they pin the
-- synthesized set by name, the absence of any runtime import from the three
-- bodies, and the i32-wrapped glob-store shape).
--
-- ======================== DETERMINISM (plan §6 R8) ========================
-- The emitted bytes are a function of the defun list the CALLER passes, in
-- the caller's order, plus the import list in first-encounter tree order
-- (deduplicated, never sorted by a Dict walk): nothing here reads a `Dict`'s
-- iteration order.  Two compiles of one program emit BYTE-IDENTICAL modules.
--
-- ======================== W4: THE BOOT (plan §2 D4) ========================
-- The module now DRIVES the run instead of being called into: `__boot` calls the
-- entry through the `__osier_entry` import and then prints the value with the
-- RUNTIME's own `Rt.printValue` — the same runtime.mid defun the native arm runs,
-- lowered here like any other tree (pvV/pvRec/pvS/pvZ/pvN/pvByte/pvNeed,
-- numText/digitCount/numFill, floatText/fShortest/fRender/fExpAt/fExpGo/fDigit/
-- fEmitByte/fEmit, cStrLenGo/byteCopyGo/copyWords/copyWordsGo, die).  Its
-- `write` is the host's `env.write` seat, so NO JS copy of the printer sits on
-- this path; the entry itself is still the JS half (the split's other side), and
-- what crosses back is one boxed value.
--
-- TWO SYNTHESIZED ARTIFACTS come with it, both previously the QBE lane's:
--   * the DATA SEGMENT (`layoutStatics`) — every `rawstr`/string/symbol literal,
--     content-keyed, NUL-terminated, at a fixed base: the analog of the
--     `qbe_meta` static table Mid.Qbe.Lower generates;
--   * the SELF-TAIL LOOP (`emitSelfTail`/`hasSelfTail`) — node has no wasm PTC
--     (`return_call` does not validate, MEASURED at plan time), so a saturated
--     self-call in TAIL position rewrites the parameters and `br`s back into the
--     function's `loop`; and the DEPTH GUARD (`guardBody`, `stackLimit`) which
--     turns non-tail stack exhaustion into a named diagnostic.
--
-- W7a ADDS the non-GC prim surface the seat measurement asked for, each node a
-- mirror of `Mid.Qbe.Lower`'s arm rather than a re-derivation:
--
--   * `RawBin`'s BITWISE SIX (`RBitAnd`/`RBitOr`/`RBitXor`/`RShl`/`RShAr`/`RShR`)
--     — the three AND/OR/XOR as an i32 op between `i32.wrap_i64` and the
--     matching extension (the QBE lane's `w`-op-then-`extsw` shape), and since
--     W8 the three SHIFTS as plain i64 ops (`i64.shl`/`i64.shr_s`/`i64.shr_u`),
--     which is the QBE lane's `l`-class shift arm: a shift moves the whole
--     word, so its count must be the hardware's modulo 64 and not an i32
--     narrowing's modulo 32;
--   * `RawUn` (`RBitNot`/`RSext`/`RUext`/`RFToI32`) — the truncating float
--     conversion is the one place this backend TRAPS where the native lane is
--     undefined (see the arm);
--   * `RawVecStore` — the runtime's plain barrier contract, which on a
--     non-collecting bump heap is the five word stores and nothing else;
--   * the IF CONDITION CLASS, carried in the emit state instead of guessed
--     structurally (`condClass`/`isRawWordExp`, the mirror of
--     `Mid.Qbe.Lower.condTest`/`isRawWordExp`).  W3 refused a condition it could
--     not see (a `Var`, a call result); this is what unblocks the record and
--     I/O seats.
--
-- W7b ADDS the one node the four remaining non-GC seats were waiting on:
--
--   * `WithRoots` — the GC rooting discipline, which is a DOCUMENTED NO-OP on
--     every backend that roots a whole frame: `Mid.Qbe.Lower`'s arm says so in
--     as many words (`rt_frame_enter` registers the pooled frame as one
--     ROOT_VALUE_ARRAY), and this backend has no collector at all.  Lowering it
--     is what lets `cons`/`@p`/`recToChain`/`shen.str->bytes` LOWER.
--
-- W7d ADDS THE CLOSURE HANDLE, which is what lets `cons`/`@p`/`assoc`/`snd` be
-- served seats (W7b measured them off the list: a JS closure crossed into wasm
-- as an INERT tag-6 cell, so a list or record BUILT on the wasm side that
-- CARRIED one came back and died in the host's tag-6 unbox arm — four
-- previously-matching sweep rows).
--
--   * `__box_lambda(handle)` — the cell now carries a CLOSURE HANDLE: payload
--     word 0 is an id in the host's table of JS functions.  The host owns the
--     table, so the cell can be COPIED anywhere in wasm memory (a cons, a
--     vector, a record field) and still name the same function when it comes
--     back;
--   * `__unbox_lambda(cell)` — reads that id back for the host, which returns
--     the JS function it registered.  Identity is preserved because the table is
--     keyed by the closure: boxing one function twice yields one id.
--
-- WHY A HANDLE AND NOT THE PLAN'S TRAMPOLINE (§2 D3(iii)).  A trampoline is the
-- form a closure takes when WASM has to CALL it: a wasm function forwarding to
-- an `__host_call(fnTag, argc, argvPtr)` import.  Nothing in this emitter can
-- call a value — `Lam`, an under-applied `App`, a bare `GRef` and `RawCallAgg`
-- are all named refusals below, because a wasm call through a value is a
-- `call_indirect` table index and this backend builds no table.  So the
-- trampoline would be an import no reached defun can call, while the HANDLE is
-- the part that is load-bearing: it is what makes a closure cell survive being
-- carried through wasm and called again on the JS side (which is the direction
-- that applies closures — the JS half's `$app`).  A trampoline becomes necessary
-- the day some served seat APPLIES a closure argument; that seat cannot lower
-- until this emitter grows `call_indirect`, and the two land together.
--
-- W8a ADDS THE SUB-WORD STRUCT FIELD, one arm pair for the whole family:
--
--   * `Unsafe (RawMemLoad {width,signed,ptr,off})` / `RawMemStore {...}` — the
--     width-typed field accessor `Mid.RtLang.LowerToIr.fieldLoad`/`fieldStore`
--     emits for an `i8`/`u8`/`i16`/`u16`/`i32`/`u32` declaration (`i64`/`u64`
--     already take the word path).  The arm mirrors `Mid.Qbe.Lower`'s exactly:
--     a BYTE offset in the memory operand's immediate, a load that widens into
--     the word class in one instruction (`load8_s`/`load16_s`/`load32_s` and
--     their `_u` twins), and the matching `store8`/`store16`/`store32`.  The
--     sign is the node's field, never inferred.
--
-- W8b ADDS THE FUNCTION TABLE, and with it the one node family that needs an
-- indirect call:
--
--   * THE TABLE (section 4) plus ONE ACTIVE ELEMENT SEGMENT (section 9) over
--     every REACHED defun in reach order, followed by the SYNTHESIZED
--     DISPATCHERS `rt_call0` .. `rt_call32` and `rt_call2r` — the wasm analog of
--     `Mid.Qbe.Lower.rtCallFuncs`/`rtCallTwoRange` (:19229/:19303) and of the
--     `qbe_meta` table it publishes.  A table index is a SLOT NUMBER and tables
--     are a separate index space, so no function/import/export index moves;
--   * `Unsafe (RawSym sym)` — the function-symbol address, which in this
--     backend is a TABLE INDEX CONSTANT.  That is what a closure cell's word 0
--     carries (`Rt.apply-at` reads it as `wload(code, 0)` and hands it to
--     `rt_callN`), so the runtime's "word 0 is the code pointer" invariant is
--     preserved with an index in place of an address — emitter-internal, with
--     `runtime.mid` untouched;
--   * `Unsafe (RawCallAgg {fn,args,shape})` — `call_indirect`: the args in
--     source order, then the table index, then the type of `(nargs) -> i64`.
--     Both shapes (`val`, `ret`) answer an i64 ADDRESS of the callee's block,
--     because every function in this module returns one word: the `:val`
--     aggregate return and the 80-byte `:ret` block differ in what the callee
--     writes there, not in what crosses.
--
-- THE INDEX IS THE ARC'S SILENT-WRONG RISK (plan §5 item 1).  Every function in
-- this module has the same `(i64..) -> i64` shape, so a `call_indirect` through
-- the WRONG slot cannot trap on a type mismatch — it runs a different function
-- and prints a different number.  The guard is `checkTable`, run at emit time: it
-- compares the slot `rawsym` will bake in against the slot the element segment
-- writes AND against the code section's own position derivation, and fails the
-- emit loudly on any disagreement — plus the probe, whose closure body is a
-- distinct defun, so the value proves the slot points where the name says.
--
-- W8c SETTLES THE `rawsym` KEY CONVENTION, and seeds the appliers so closure
-- VALUES are exercised end to end:
--
--   * THE CONVENTION, in one sentence: in THIS lane a `rawsym` argument is a
--     `Mid` KEY (`W8bMem.ident`), because the function table is keyed by `Mid`
--     key — reached defuns in reach order, then the synthesized
--     `rt_call0`..`rt_call32`/`rt_call2r` dispatchers, which the runtime names
--     unmangled on both lanes anyway.  The QBE lane instead bakes the symbol
--     verbatim as a LINKER symbol, so a user defun there needs the MANGLED label
--     (`q_W8bMem_x2eident`) — the divergence W8b's result recorded as finding
--     (B).  It is settled here rather than papered over: a mangled spelling is
--     NOT a key of this table and the `RawSym` arm refuses it BY NAME, so a
--     `.mid` carrying one fails loudly instead of baking a slot that could mean
--     anything.  `Mid.WasmModule.rawCallEdges` takes a `RawSym` naming a defun of
--     this program as a REACH EDGE, which is what puts a closure body (named,
--     never called) into the table at all.
--   * THE SEEDS: a closure value crosses the apply family
--     (`Rt.apply-at` -> `Rt.callArity` -> `rt_callN`, and its partial arm
--     `Rt.applyPartGo` -> `allocvec`/`allocKind`/`copyWords`/`rootPushPtr`), so
--     `Mid.WasmModule.bootSeeds` seeds `Rt.apply` and `Rt.hostCall` — the whole
--     of that chain then lowers in every artifact, which is what keeps a served
--     program's closures from being a compile error the day a seat applies one
--     (W8e's `Rt.hostRun` reaches the same chain).
--
-- W8d SETTLES THE HEAP POLICY, and it is three changes plus one deletion:
--
--   * `Rt.gcAlloc` and `Rt.collect` are the two defuns whose BODY this emitter
--     REPLACES (`synthesizedKeys`): the runtime's allocation door becomes a
--     bump allocation out of the IMMORTAL half of the heap (`__malloc`, above
--     the floor a rewind used to spare — since the arena went monotone nothing
--     is reclaimed at all) and its collect becomes a documented
--     no-op returning nil.  Both are the W8 plan's §2(b) decision; the reasons,
--     and the floor interaction, are stated at the bodies;
--   * the MEMORY SECTION gains a pinned MAXIMUM (`Bin.memoryLimits`,
--     `pinnedMaxPages`), so `memory.grow` past 64 MiB fails instead of growing
--     to the engine's own bound;
--   * `__alloc`/`__malloc` BOUNDS-CHECK the grow they already performed and
--     call the named `osier_out_of_memory` import when it fails, where the
--     result used to be dropped (`0x1A`) and the first store into the block
--     trapped with an unnamed `memory access out of bounds`.
--
-- GC U1 MAKES THE HEAP WALKABLE, and it is one partition plus one allocator
-- (`checkHeapLayout`, `allocKBody`, `heapCheckText` in Mid.Js.Emit):
--
--   * the linear memory is PARTITIONED once, at emit time —
--     [statics | host cells | C heap | frame region | GC heap] — so each region
--     has a fixed base that no later unit has to move.  `__alloc`/`__malloc`
--     still bump the C heap (raw, immortal, eternal by the runtime's own
--     contract) and now die on THAT region's ceiling instead of running into
--     the next one;
--   * every VALUE-BEARING allocation goes through `__allocK`, which bumps the
--     GC heap and writes the collector's header itself: the scan bit, the kind
--     code, the count, and — new — the TRUE CLASS from `Rt.gcAlloc`'s own
--     ladder.  A raw block (`allocraw`, `allocN`, the closure descriptor) gets
--     the same header with kind 0, so the walk steps over it;
--   * the result: `[gcBase, gcCursor)` is a sequence of class'd blocks, which
--     is what `OSIER_JS_HEAPCHECK=1` walks and what U2's marker will scan.
--     Nothing is reclaimed yet — that is U4 — and `Rt.collect` is still the
--     documented no-op.
--
-- W8f ADDS THE EXEC SEAM, and it is one special case plus one seat:
--
--   * `rawcall fork()` does NOT become an import.  The `RawCallExtern` arm lowers
--     it to the unconditional `__osier_spawn(argc, argv)` seat, whose host
--     implementation starts a real child (`child_process.spawn`) wired to the
--     pipes the host's own `pipe` seat made, and answers a REAL pid — so the
--     runtime's `pid == 0` child arm (`Rt.hostExecChild`: dup2/execvp/_exit) is
--     COMPILED BUT UNREACHABLE, and the PARENT path (`close` the write ends,
--     poll the read ends, `waitpid`) is the one that runs.  No `runtime.mid`
--     edit: the interception is an emitter-side reading of one rawcall node,
--     exactly as `__boot`'s Program arm reads `Rt.hostRun`.
--   * the operands come from the enclosing binders `argc`/`argv`, which is the
--     one place this backend names a runtime VARIABLE rather than a defun —
--     see the arm for why, and for the loud refusal when they are absent.
--
-- WHAT IS DELIBERATELY NOT HERE, each a NAMED refusal below: closures/lambdas as
-- VALUES (`Lam`, an under-applied `App`, a bare `GRef`), `Case`, the aggregate
-- builders (`Con`/`Tup`/`RecordLit`/...), `Loop`/`Break`/`Continue`,
-- `RawTagOf`, and
-- `LFloat` (an f64 constant would
-- need a compile-time bit encoder; no servable seat's closure contains one).
-- W8e ported `RawAllocN` (the frame block whose address is taken), so it is no
-- longer on this list.
--
-- A CLOSURE VALUE IS BUILT BY THE RUNTIME, NOT BY THIS EMITTER, and that is why
-- no `Lam` arm was needed for W8c: `Rt.closure`/`Rt.applyPartGo` are mid defuns
-- that write the cell (tag 6, body word 0 = the code slot, word 1 = remaining
-- arity, word 2 = captures) with `mkval`/`wstore`/`vecstore`, and this emitter
-- lowers those words like any other.  A `Lam` in a VALUE position is the
-- Mid-level spelling of the same cell (plan §W8c read them that way), but no
-- reached runtime defun contains one — MEASURED by seeding the whole apply
-- chain — so the refusal stays and the cell shape is the runtime's own.

import Dict exposing (Dict)
import Mid.Ir exposing (Binder, Defun, Exp(..), LetBinder(..), Lit(..), MemWidth(..), RawUnit(..), RawBinOp(..), RawCmpOp(..), RawFltBinOp(..), RawFltCmpOp(..), RawUnOp(..), UnsafeNode(..))
import Mid.RtGc as RtGc
import Mid.RtLayout as RtLayout
import Mid.Wasm.Bin as Bin exposing (Bytes)
import Set exposing (Set)


-- ============================ THE MODULE ============================


{-| The module at an EXPLICIT layout instance (VAL-REMOVAL V2/J2).  This is the
ONLY door (0.7 deleted the `valLayout`-defaulted `emitModule`/`emitBoundaryModule`):
`Mid.WasmModule` passes the instance it selected, and a PROGRAM at the 4-byte
word is still refused by name at `emitWith` until the value-model port lands
(wave 2).
-}
emitModuleAt : RtLayout.ValLayout -> Set String -> Dict String Defun -> List String -> Result String Bytes
emitModuleAt layout =
    emitModuleAtWithPages pinnedMaxPages layout Dict.empty


{-| The same module, WITH the runtime's declared parameter classes (`MidRt.Runtime`'s
`valParams`) — the table the frame's `live` count and slot map are derived from.
Kept as a separate entry so a caller that has no runtime in hand (TestMain's
audits) keeps the all-`:val` default rather than inventing one.
-}
emitModuleAtWith : RtLayout.ValLayout -> Dict String (List Bool) -> Set String -> Dict String Defun -> List String -> Result String Bytes
emitModuleAtWith layout =
    emitModuleAtWithPages pinnedMaxPages layout


{-| `emitModuleAtWith` at an EXPLICIT module memory maximum, in 64 KiB pages —
THE PROGRAM-SIZED BUDGET (`pinnedMaxPages`'s doc has the why and the host's
knob, `OSIER_MODULE_MB`).  The defaulted entries above pass `pinnedMaxPages`, so
every caller that does not ask keeps the 64 MiB ceiling byte for byte.
-}
emitModuleAtWithPages : Int -> RtLayout.ValLayout -> Dict String (List Bool) -> Set String -> Dict String Defun -> List String -> Result String Bytes
emitModuleAtWithPages modulePages layout =
    emitWith modulePages layout False


{-| The boundary module at an EXPLICIT value-layout instance.  See
`emitModuleAt`; the word32 instance is the probe's (`word32ProbeModule`), and a
PROGRAM at word32 is refused by name in `emitWith`.
-}
emitBoundaryModuleAt : RtLayout.ValLayout -> Set String -> Dict String Defun -> List String -> Result String Bytes
emitBoundaryModuleAt layout =
    emitBoundaryModuleAtWithPages pinnedMaxPages layout Dict.empty


{-| `emitBoundaryModuleAt` with the parameter-class table (see `emitModuleAtWith`).
-}
emitBoundaryModuleAtWith : RtLayout.ValLayout -> Dict String (List Bool) -> Set String -> Dict String Defun -> List String -> Result String Bytes
emitBoundaryModuleAtWith layout =
    emitBoundaryModuleAtWithPages pinnedMaxPages layout


{-| `emitBoundaryModuleAtWith` at an EXPLICIT module memory maximum, in 64 KiB
pages — the door lane's `OSIER_MODULE_MB` reaches the emit here (see
`pinnedMaxPages`).
-}
emitBoundaryModuleAtWithPages : Int -> RtLayout.ValLayout -> Dict String (List Bool) -> Set String -> Dict String Defun -> List String -> Result String Bytes
emitBoundaryModuleAtWithPages modulePages layout =
    emitWith modulePages layout True


{-| The first argument is the runtime's WORD-ABI defun set (`Mid.Rt.rawAbi`).
It is needed for exactly one question — whether a `Var` bound to a `RawCall`
holds a raw word or a `:val` pointer (`condClass`) — and the QBE lane answers it
from the same set (`s.c.abi` in `Mid.Qbe.Lower.isRawWordExp`).  Passing it in
rather than re-deriving it is the same rule the rest of this module follows: the
runtime is the one place that knows its own calling convention.
-}
emitWith : Int -> RtLayout.ValLayout -> Bool -> Dict String (List Bool) -> Set String -> Dict String Defun -> List String -> Result String Bytes
emitWith modulePages layout boundary valParamClasses rawAbiKeys defuns keys =
    case sequence (List.map (lookup defuns) keys) of
        Err msg ->
            Err msg

        Ok picked ->
            let
                -- W4: the boot's IMPORTS are unconditional in boundary mode —
                -- the entry CALLBACK the wasm side calls, the depth guard's
                -- diagnostic, and (todo #4b) the effect-program refusal — so
                -- they are declared before the module's own rawcall seats and
                -- every later index shifts by three (the import list, not a
                -- constant, is the source of the indices).
                --
                -- W8e: `__boot` NO LONGER CALLS `__osier_no_effect_loop` (a
                -- Program entry now runs `Rt.hostRun`), so the seat is
                -- DECLARED AND UNUSED in every artifact.  It stays because the
                -- property it names is still the lane's rule — an arm that
                -- cannot run refuses BY NAME, never by printing a `[vector 4]`
                -- — and the exec path (W8f) is the arm that owns the question
                -- now: its host seats refuse with the same one-line diagnostic.
                -- Deleting the row here and its seat in `Mid.Js.Emit` is the
                -- cleanup that belongs to W8f, when there is nothing left to
                -- refuse.
                --
                -- W8f: `__osier_spawn(argc, argv)` is the SEVENTH
                -- unconditional seat and the one that replaces `fork`.  It is
                -- unconditional (not collected from the tree) because the arm
                -- that emits it is a special case of `RawCallExtern`, and
                -- `collectUnsafe` deliberately does NOT contribute a `fork`
                -- import: no artifact declares a seat the host must supply for
                -- nothing (W8e's rule at `collectImports`).
                --
                -- THE ARGV PAIR (the js lane's boot contract): `__osier_argc`
                -- and `__osier_argv` are the host's `argc`/`argv` — the two
                -- words `Rt.main` receives from libc — as two zero-arity
                -- imports, because a wasm export cannot be handed one.  `argv`
                -- answers the ADDRESS of a C `char**` the host stages in linear
                -- memory: slots 0/1 are the program and entry names (which
                -- `Rt.argvGo` never reads) and slots 2.. hold the arguments, the
                -- same shape `Rt.main` installs (`Rt.argvLowCopy`'s note).  They
                -- are unconditional for W8f's reason: `__boot` is a helper, not
                -- a picked defun, so nothing in the tree names them.
                imports =
                    if boundary then
                        ("__osier_entry", 0)
                            :: ("osier_stack_overflow", 0)
                            :: ("__osier_no_effect_loop", 0)
                            :: ("osier_out_of_memory", 0)
                            :: ("__host_call", 3)
                            :: ("__osier_spawn", 2)
                            :: ("__osier_argc", 0)
                            :: ("__osier_argv", 0)
                            :: collectImports picked

                    else
                        []

                -- W4: the DATA SEGMENT — every `rawstr` in the picked defuns,
                -- content-keyed and laid out at a fixed base, which is the
                -- wasm analog of the `qbe_meta` static table the QBE lane
                -- generates (Lower.elm:19359).  The arena starts after it.
                statics =
                    if boundary then
                        layoutStatics picked

                    else
                        []

                staticEnd =
                    List.foldl (\( _, addr, bs ) m -> max m (addr + List.length bs)) staticBase statics

                -- W7c: THE FIXED CELL BLOCK.  Two host seats need an address in
                -- linear memory that is STABLE for the life of the instance:
                -- `__errno_location` (the runtime reads errno through it after a
                -- syscall-shaped import) and `rt_glob_addr` (the runtime's
                -- GLOBALS BLOCK — the string-stream registry at words 14/15 and
                -- the intern table at words 8208..8210, runtime.mid's O5 notes).
                -- The arena is the wrong home for them: these addresses must be
                -- stable for the LIFE of the instance by contract, not by an
                -- allocator's policy (the per-call rewind used to overwrite them
                -- outright; even with the monotone arena, a cell taken from it is
                -- only as durable as the policy that handed it out).  So the
                -- block is reserved
                -- BELOW the arena and exposed by one helper (`__host_cells`).
                --
                -- It is emitted ONLY when a reached defun calls one of the two
                -- seats, so a module that needs neither keeps the byte-identical
                -- layout it had before this unit (helper list, arena and pages
                -- unchanged).
                --
                -- V2/J4 (F1): THE WORD ARM REACHES THE GLOBALS BLOCK AS DATA.
                -- The word text's census instrumentation spells its seat
                -- `wload(rawsym("rt_glob"), 7)` (runtime.mid, the QBE_WORDVAL-ONLY
                -- regions), which `collectImports` cannot see: it walks
                -- `RawCallRaw` seats only, and a `RawSym` is not a call.  So the
                -- block would go unreserved under the one arm whose text reads
                -- it.  Reserving it whenever the word layout is selected is the
                -- fail-closed reading — the census is a property of the arm, not
                -- of a name this module happens to spell — and it leaves the val
                -- arm's `imports`-driven answer untouched, because `word32` is
                -- False there.
                needsCells =
                    boundary
                        && (RtLayout.isWord32Layout layout
                                || List.any
                                    (\( s, _ ) -> s == "rt_glob_addr" || s == "__errno_location")
                                    imports
                           )

                cellsBase =
                    alignUp staticEnd

                -- GC U1: THE FIXED HEAP LAYOUT.  The linear memory is
                -- partitioned ONCE, here, and every base is derived from the
                -- statics' own end, so no two regions can overlap:
                --
                --   [0, 4096)             page 0's low KiB (nothing writes it)
                --   [staticBase, end)     the data segment
                --   [cellsBase, +cells)   the host's fixed cells (errno + globs)
                --   [cHeapBase, cHeapEnd) THE C HEAP: raw, immortal, UNWALKED
                --                         (`__alloc`/`__malloc`, the host's
                --                         staging, argv, `malloc`'s seat)
                --   [frameBase, +frames)  THE FRAME REGION: the JS-side frame
                --                         chain U3 writes (the wasm collector
                --                         walks it from the globals block's
                --                         word 1); NOTHING else may bump here
                --   [gcBase, ceiling)     THE GC HEAP: managed, class'd,
                --                         WALKABLE (`__allocK` only)
                --
                -- WHY THE SPLIT.  A walk is `header -> class -> size -> next`,
                -- so EVERY byte between the region's base and its cursor must
                -- belong to a block whose header says its own size.  A raw
                -- byte buffer (`allocraw`) or a host staging block has no such
                -- header, so it cannot live in the walked region; the two
                -- heaps are what makes "the GC heap is walkable" a property of
                -- the region rather than a promise about every call site.
                cHeapBase =
                    if needsCells then
                        alignUp (cellsBase + hostCellsBytes)

                    else
                        alignUp staticEnd

                cHeapEnd =
                    alignUp (cHeapBase + cHeapBytes)

                frameBase =
                    alignUp cHeapEnd

                frameBytes =
                    frameRegionBytesFor modulePages

                gcBase =
                    alignUp (frameBase + frameBytes)

                -- GC U4/PART A: the region's CEILING is the module's declared
                -- memory maximum, and the js lane's layout (below) carves the
                -- collector's tables and heap inside [gcBase, gcEnd).
                gcEnd =
                    modulePages * 65536

                gcLayoutMaybe =
                    if boundary && RtLayout.isWord32Layout layout then
                        gcLayoutFor frameBytes gcBase gcEnd

                    else
                        Nothing

                -- The published layout, as one ACTIVE data segment inside the
                -- globals block (which `needsCells` reserves at the word
                -- layout), so `Rt.gcInitJs` reads it with `wload(glob, 40+k)`.
                layoutSegments =
                    case gcLayoutMaybe of
                        Just l ->
                            [ ( "@gc-layout"
                              , cellsBase + 8 + 8 * gcLayoutFirstWord
                              , gcLayoutBytes l
                              )
                            ]

                        Nothing ->
                            []
            in
            case ( checkImports imports, checkHeapLayout modulePages gcBase ) of
                ( Err msg, _ ) ->
                    Err msg

                ( _, Err msg ) ->
                    Err msg

                ( Ok (), Ok () ) ->
                    let
                        importCount =
                            List.length imports

                        helperNames =
                            -- GC U2: the stress collector's four seats are
                            -- APPENDED after `__host_cells`, so no existing
                            -- helper's index (or export, or type index) moves.
                            if boundary then
                                -- GC U4/PART A: the U2 STRESS COLLECTOR'S SEATS
                                -- ARE NOT EMITTED ANY MORE.  They were a second
                                -- walker standing in for the collector; the real
                                -- one is now in every artifact, and under
                                -- `OSIER_JS_GC_STRESS` it simply collects at
                                -- every allocation (the Region's `stress` word).
                                -- Two walkers would also disagree about where the
                                -- heap starts (the tables now sit between the
                                -- region's base and its first block).
                                (if needsCells then
                                    boundaryHelpers ++ [ "__host_cells" ]

                                 else
                                    boundaryHelpers
                                )

                            else
                                []

                        fx0 =
                            { alloc =
                                if boundary then
                                    Just importCount

                                else
                                    Nothing
                            , helpers =
                                Dict.fromList
                                    (List.indexedMap
                                        (\i n -> ( n, importCount + i ))
                                        helperNames
                                    )
                            , imports =
                                Dict.fromList
                                    (List.indexedMap (\i ( sym, _ ) -> ( sym, i )) imports)
                            , funcs =
                                -- W3: the PROGRAM defuns' function indices, so a
                                -- mid defun's `RawCall` to another defun of this
                                -- compile is a direct wasm `call` (both halves are
                                -- in ONE module — that is the split's point).
                                Dict.fromList
                                    (List.indexedMap
                                        (\i d -> ( d.key, importCount + List.length helperNames + i ))
                                        picked
                                    )
                            , arities =
                                Dict.fromList (List.map (\d -> ( d.key, arityOfDefun d )) picked)
                            , statics =
                                Dict.fromList (List.map (\( s, addr, _ ) -> ( s, addr )) statics)
                            , cHeapBase = cHeapBase
                            , cHeapEnd = cHeapEnd
                            , gcBase = gcBase
                            , frameBase = frameBase
                            , pages = modulePages
                            , cells = cellsBase
                            , depth =
                                if boundary then
                                    Just 1

                                else
                                    Nothing
                            , rawAbi = rawAbiKeys
                            , valParams = valParamClasses
                            , table = Dict.empty
                            , types = Dict.empty
                            , layout = layout
                            , word32 = RtLayout.isWord32Layout layout
                            }
                    in
                    case sequence (List.map (helperFunc fx0) helperNames) of
                        Err msg ->
                            Err msg

                        Ok helpers ->
                            let
                                -- W8b: THE TYPE TABLE is decided HERE, not in
                                -- `assemble`, because an indirect call needs its
                                -- type INDEX while the body is being emitted.
                                -- The order is the one `assemble` wrote before
                                -- this unit (the imports' types, then the
                                -- helpers', then the defuns'), with this unit's
                                -- additions APPENDED — so no existing key's index
                                -- moves and every artifact that reaches neither
                                -- `RawSym` nor `RawCallAgg` keeps its old type
                                -- indices.
                                dispatchTypeKeys =
                                    List.map (\n -> typeKey n 1) (List.range 0 (maxDispatchArity + 2))
                                        ++ List.map (\( _, n ) -> typeKey n 1) dispatchers

                                typeKeys =
                                    distinct
                                        (List.map (\( _, a ) -> typeKey a 1) imports
                                            ++ List.map (\h -> typeKey h.arity h.results) helpers
                                            ++ List.map (\d -> typeKey (arityOfDefun d) 1) picked
                                            ++ (if boundary then
                                                    dispatchTypeKeys

                                                else
                                                    []
                                               )
                                        )

                                -- W8b: the FUNCTION TABLE's slots, in table
                                -- order: the reached defuns (reach order, the
                                -- order `picked` already is — plan §6 R7), then
                                -- the dispatchers.  `assemble` re-derives the
                                -- same list from the code section's positions and
                                -- `checkTable` makes the two agree or the emit
                                -- fail.
                                defunTableEntries =
                                    List.filterMap
                                        (\d -> Maybe.map (\ix -> ( d.key, ix )) (Dict.get d.key fx0.funcs))
                                        picked

                                dispatcherBase =
                                    importCount + List.length helpers + List.length picked

                                tableEntries =
                                    defunTableEntries
                                        ++ List.indexedMap (\k ( n, _ ) -> ( n, dispatcherBase + k )) dispatchers

                                fx =
                                    { fx0
                                        | types = Dict.fromList (List.indexedMap (\i k -> ( k, i )) typeKeys)
                                        , table =
                                            if boundary then
                                                Dict.fromList (List.indexedMap (\i ( n, _ ) -> ( n, i )) tableEntries)

                                            else
                                                Dict.empty
                                    }
                            in
                            case
                                sequence
                                    (List.map (dispatcherFunc fx)
                                        (if boundary then
                                            dispatchers

                                         else
                                            []
                                        )
                                    )
                            of
                                Err msg ->
                                    Err msg

                                Ok synthetic ->
                                    case sequence (List.map (emitFunc fx) picked) of
                                        Err msg ->
                                            Err msg

                                        Ok funcs ->
                                            assemble boundary
                                                imports
                                                helpers
                                                funcs
                                                picked
                                                (statics ++ layoutSegments)
                                                cHeapBase
                                                gcBase
                                                modulePages
                                                (if RtLayout.isWord32Layout layout then
                                                    Just (frameBase + frameBytes)

                                                 else
                                                    Nothing
                                                )
                                                typeKeys
                                                synthetic
                                                tableEntries



type alias Helper =
    { name : String
    , arity : Int
    , results : Int
    , body : Bytes
    }


-- ==================== THE WIDTH-32 LAYOUT PROBE (V2/J2, R5) ====================
-- VAL-REMOVAL V2 wave 1's emit-shape oracle for the 4-byte word.  This is NOT a
-- second code generator: it is the module-level PROBE `Mid.WasmModule` exposes
-- (the same mechanism W1's `Rt.vecStorePlain` probe uses — pinned inputs, a
-- module that must validate), and it exists because a PROGRAM at word32 is
-- wave 2's (the boundary marshalling, the boot printer and every value-model
-- seat).  What it proves is the LAYOUT: the untag seat, the two-word header at
-- `heapHeaderOffset`, the payload at `payloadBase`, and the word stride — every
-- number read from the `RtLayout.ValLayout` instance, never spelled.
--
-- THE SHAPE, at `word32Layout` (all four numbers are its fields):
--
--     probe(word) -> body:
--       body = word AND untagMask            -- THE ONE UNTAG SEAT (D2)
--       i32.store body + heapHeaderOffset       = kindCode << heapKindShift
--       i32.store body + heapHeaderOffset + 4   = count
--       i32.store body + payloadBase (offset)   = a payload word
--       return body
--
-- THE WIDEN IS IDENTITY HERE, and that is the wasm32 fact U1c-1 states in as
-- many words: "wasm32's machine word IS its value word", so the QBE lane's
-- `extuw` into `l` (wordBodyOf's second half) has no wasm instruction to be.
-- The untag is still at the VALUE width (i32.and), which is the half that can
-- be wrong; the probe's row asserts the mask is `untagMask` and that no 64-bit
-- untag appears.
word32ProbeModule : RtLayout.ValLayout -> Result String Bytes
word32ProbeModule layout =
    if not (RtLayout.isWord32Layout layout) then
        Err "wasm: the layout probe is the 4-byte word instance's (Mid.RtLayout.word32Layout)"

    else
        let
            headerAt =
                RtLayout.heapHeaderOffset layout

            countAt =
                headerAt + layout.wordBytes

            -- 2^heapKindShift without a bitwise primitive (the subset has none)
            kindScale =
                List.foldl (\_ acc -> acc * 2) 1 (List.range 1 RtLayout.heapKindShift)

            hdr =
                kindScale

            payloadWord =
                16705

            locals =
                Bin.vec [ Bin.u32 1 ++ [ 0x7F ] ]

            body =
                [ 0x20, 0x00 ]
                    ++ i32s (RtLayout.untagMask layout)
                    ++ [ 0x71 ]
                    ++ [ 0x21, 0x01 ]
                    ++ lget 1
                    ++ i32s headerAt
                    ++ [ 0x6A ]
                    ++ i32c hdr
                    ++ [ 0x36, 0x02, 0x00 ]
                    ++ lget 1
                    ++ i32s countAt
                    ++ [ 0x6A ]
                    ++ i32c 1
                    ++ [ 0x36, 0x02, 0x00 ]
                    ++ lget 1
                    ++ i32c payloadWord
                    ++ [ 0x36, 0x02 ]
                    ++ Bin.u32 layout.payloadBase
                    ++ lget 1
                    ++ [ 0x0B ]

            codeBody =
                locals ++ body
        in
        Ok
            (Bin.moduleBytes
                [ Bin.section 1 (Bin.vec [ [ 0x60 ] ++ Bin.vec [ [ 0x7F ] ] ++ Bin.vec [ [ 0x7F ] ] ])
                , Bin.section 3 (Bin.vec [ Bin.u32 0 ])
                , Bin.section 5 (Bin.vec [ Bin.memoryLimits 1 pinnedMaxPages ])
                , Bin.section 7
                    (Bin.vec
                        [ Bin.utf8 "probe" ++ [ 0x00 ] ++ Bin.u32 0
                        , Bin.utf8 "memory" ++ [ 0x02 ] ++ Bin.u32 0
                        ]
                    )
                , Bin.section 10 (Bin.vec [ Bin.u32 (List.length codeBody) ++ codeBody ])
                ]
            )


{-| The module's bytes, or the INDEX SELF-CHECK's refusal.

`assemble` is where the CODE SECTION's positions are decided (imports, then the
helpers, then the defuns in reach order, then the synthesized dispatchers), so it
is where W8b's `checkTable` runs: the table's slots are compared against these
positions, and a disagreement fails the emit instead of emitting a
`call_indirect` that would run a different function.  The two derivations are
deliberately separate — the table's defun slots come from `fx.funcs` (the dict a
`RawCall` also resolves through), its dispatcher slots from the table-order
constant in `emitWith`, and the positions here from the section's own counts.
-}
assemble :
    Bool
    -> List ( String, Int )
    -> List Helper
    -> List ( Int, Bytes )
    -> List Defun
    -> List ( String, Int, List Int )
    -> Int
    -> Int
    -> Int
    -> Maybe Int
    -> List Int
    -> List ( Int, Bytes )
    -> List ( String, Int )
    -> Result String Bytes
assemble boundary imports helpers funcs picked statics cHeapBase gcBase modulePages frameTopMaybe typeKeys synthetic tableEntries =
    let
        helperKeys =
            List.map (\h -> typeKey h.arity h.results) helpers

        funcKeys =
            List.map (\( a, _ ) -> typeKey a 1) funcs

        -- W8b: the synthesized dispatchers are FUNCTION-SECTION entries like any
        -- other function (they are not imports and not exported), so they are
        -- appended after the defuns' bodies and their keys land in section 3.
        syntheticKeys =
            List.map (\( a, _ ) -> typeKey a 1) synthetic

        allKeys =
            helperKeys ++ funcKeys ++ syntheticKeys

        types =
            List.map
                (\k ->
                    let
                        results =
                            modBy 2 k

                        params =
                            k // 2
                    in
                    funcType params results
                )
                typeKeys

        typeIndex k =
            indexOf k typeKeys

        importCount =
            List.length imports

        helperCount =
            List.length helpers

        importEntries =
            List.map
                (\( sym, arity ) ->
                    Bin.utf8 "env" ++ Bin.utf8 sym ++ [ 0x00 ] ++ Bin.u32 (typeIndex (typeKey arity 1))
                )
                imports

        helperExports =
            List.indexedMap
                (\i h -> Bin.utf8 h.name ++ [ 0x00 ] ++ Bin.u32 (importCount + i))
                helpers

        funcExports =
            List.indexedMap
                (\i defun ->
                    Bin.utf8 defun.key ++ [ 0x00 ] ++ Bin.u32 (importCount + helperCount + i)
                )
                picked

        helperCodes =
            List.map (\h -> Bin.u32 (List.length h.body) ++ h.body) helpers

        funcCodes =
            List.map (\( _, body ) -> Bin.u32 (List.length body) ++ body) (funcs ++ synthetic)

        -- W8b: THE TABLE (section 4) and its ONE ELEMENT SEGMENT (section 9).
        -- Section 4 sits between the function section (3) and memory (5);
        -- section 9 sits between the export section (7) and the code section
        -- (10) — the format requires the ids to increase, and nothing here
        -- reorders anything else.
        tableSlots =
            List.map Tuple.second tableEntries

        tableSection =
            if List.isEmpty tableSlots then
                []

            else
                [ Bin.section 4 (Bin.vec [ Bin.funcTable (List.length tableSlots) ]) ]

        elemSection =
            if List.isEmpty tableSlots then
                []

            else
                [ Bin.section 9 (Bin.vec [ Bin.activeElemSegment 0 tableSlots ]) ]

        -- THE INDEPENDENT DERIVATION the self-check compares against: every
        -- function's index as THIS section numbers them.
        codeSectionTable =
            List.indexedMap (\i d -> ( d.key, importCount + helperCount + i )) picked
                ++ List.indexedMap
                    (\k ( n, _ ) -> ( n, importCount + helperCount + List.length funcs + k ))
                    dispatchers

        globalSection =
            if boundary then
                [ Bin.section 6
                    (Bin.vec
                        ([ -- GC U1: THE C HEAP'S CURSOR (index 0) — the raw,
                          -- immortal region.  `__alloc` and `__malloc` bump it
                          -- (they are the same allocator: nothing has rewound
                          -- either since the boundary's `__reset` became a
                          -- no-op), and it is bounded by `cHeapEnd`: a C-heap
                          -- block may never reach into the frame region or the
                          -- GC heap, because neither is walkable C-heap memory.
                          [ 0x7E, 0x01 ] ++ i64c cHeapBase ++ [ 0x0B ]
                        , -- the depth counter the guard increments (W4's pinned
                          -- stack bound); a mutable i64 global, index 1.
                          [ 0x7E, 0x01 ] ++ i64c 0 ++ [ 0x0B ]
                        , -- W7c: THE FLOOR, index 2.  It used to be where the
                          -- boundary's `__reset` rewound the cursor (global 0),
                          -- so a `malloc`'d block below it survived the rewind
                          -- while boxes above it were reclaimed.  `__reset` is a
                          -- NO-OP since the arena went monotone, so no rewind
                          -- reads this global: `__malloc` still advances it as the
                          -- marker a host GC would reclaim ABOVE.  It starts at
                          -- the C heap's base.
                          [ 0x7E, 0x01 ] ++ i64c cHeapBase ++ [ 0x0B ]
                        , -- GC U1: THE GC HEAP'S CURSOR (index 3) — the walked
                          -- region's bump pointer.  `__allocK` is its only
                          -- writer, and every block it hands out carries the
                          -- collector's header (class + kind + scan bit), so
                          -- [gcBase, this) is a sequence of class'd blocks.
                          [ 0x7E, 0x01 ] ++ i64c gcBase ++ [ 0x0B ]
                        -- GC U2: THE STRESS COLLECTOR'S TWELVE WORDS, indices
                        -- 4..15 — all i32, all zero, all MUTABLE.  Nothing reads
                        -- them unless `OSIER_JS_GC_STRESS=1` armed the lane
                        -- (`__gc_stress`), so a default run's emit gains twelve
                        -- zero-initialised globals and no behaviour: global 4 is
                        -- the only one on a hot path (`__allocK` reads it to
                        -- decide whether to record a block start).
                        ]
                            ++ List.map (\_ -> [ 0x7F, 0x01 ] ++ i32c 0 ++ [ 0x0B ]) (List.range 1 13)
                            ++ frameGlobals frameTopMaybe
                        )
                    )
                ]


            else
                []

        -- W4: the data segment — one ACTIVE segment per static string at its
        -- fixed address (flags 0x00, then the offset expression).  Content-keyed
        -- by `layoutStatics`, in first-encounter order, so two compiles emit the
        -- same bytes (plan §6 R8).
        dataSection =
            if List.isEmpty statics then
                []

            else
                [ Bin.section 11
                    (Bin.vec
                        (List.map
                            (\( _, addr, bs ) ->
                                [ 0x00 ] ++ i32c addr ++ [ 0x0B ] ++ Bin.u32 (List.length bs) ++ bs
                            )
                            statics
                        )
                    )
                ]

        pages =
            -- GC U1: the memory starts covering the GC heap's BASE, so the
            -- region's address is mapped before anything bumps into it.  This is
            -- a page count, not a reservation of RAM: wasm's initial memory is
            -- zeroed pages of a linear address space (a page is committed when
            -- it is first touched).
            --
            -- GC U4/PART A: ON THE JS LANE IT COVERS THE WHOLE GC REGION.  The
            -- runtime's allocator has no `memory.grow` (the native copy reserves
            -- with mmap); its ceiling is the region the emitter carved, so the
            -- mapping must already cover it or the first store past the old base
            -- traps.  Growth stays available for the C heap below it.
            if boundary && frameTopMaybe /= Nothing then
                max 1 modulePages

            else
                max 1 ((gcBase + 65535) // 65536)

        -- W8d: THE PINNED CEILING.  The memory's MAXIMUM is a compile-time
        -- number, so a `memory.grow` past it answers -1 and `__alloc` turns
        -- that into the named out-of-memory diagnostic instead of a silent
        -- wrong or an engine trap.  See `pinnedMaxPages` for the derivation
        -- and for the host knob that raises it for a program that needs more.
        maxPages =
            max pages modulePages

        importSection =
            if List.isEmpty imports then
                []

            else
                [ Bin.section 2 (Bin.vec importEntries) ]

        bytes =
            Bin.moduleBytes
                (List.concat
                    [ [ Bin.section 1 (Bin.vec types) ]
                    , importSection
                    , [ Bin.section 3
                            (Bin.vec (List.map (\k -> Bin.u32 (typeIndex k)) allKeys))
                      ]
                    , tableSection
                    , [ Bin.section 5 (Bin.vec [ Bin.memoryLimits pages maxPages ]) ]
                    , globalSection
                    , [ Bin.section 7
                            (Bin.vec (memoryExport :: (helperExports ++ funcExports)))
                      ]
                    , elemSection
                    , [ Bin.section 10 (Bin.vec (helperCodes ++ funcCodes)) ]
                    , dataSection
                    ]
                )
    in
    if List.isEmpty tableEntries then
        -- No table (W1's mode): there are no slots to check, and the code
        -- section's positions are not an index space anything can name.
        Ok bytes

    else
        checkTable { entries = tableEntries, codeSection = codeSectionTable }
            |> Result.map (\() -> bytes)


{-| Where the static data segment starts: above page 0's low KiB (the host
stages its string bytes through the arena, not here) and 8-aligned so a word
load of a static is aligned.
-}
staticBase : Int
staticBase =
    4096


{-| W8d: THE PINNED HEAP CEILING, in wasm pages (64 KiB each) — 64 MiB, i.e.
1024 pages.  Three facts fix this number, and none of them is a guess:

  * IT MUST CLEAR THE MEASURED ALLOCATION PROFILE.  The census (runtime.mid's
    QBE_ALLOC_CENSUS knob, read on the NATIVE arm, the arm that has the census)
    over the seven effect rows this arc exists to serve — asyncorder,
    fastexec, asyncpure, nowunit, dirunit, statunit, statplus — reads a total
    allocated of 5,568 / 5,120 / 2,496 / 2,624 / 1,472 / 8,128 / 2,048 bytes
    (peak 8,128 on statunit).  Because this backend NEVER RECLAIMS
    (collect is a documented no-op, below), the bump heap's requirement is the
    run's TOTAL allocation, not its live set, so the peak of that column is the
    floor the pin must clear.  1024 pages clears it by ~8,000x.
  * IT MUST MATCH THE OTHER ARM'S BUDGET.  The native arm's heap is sized from
    QBE_HEAP_MB, whose default is 64 MiB (runtime.mid's gcInit) — the same
    number the collector's growth rule and its 8x ceiling are written against.
    Pinning wasm at the same 64 MiB means one budget number means the same
    thing on both arms, instead of a wasm-specific constant nobody can compare.
  * IT MUST BE SMALL ENOUGH TO FAIL LOUDLY.  An unpinned wasm memory grows to
    the engine's 4 GiB, so an exhausted heap surfaces as an engine trap in
    whatever instruction touched the missing page.  1024 pages makes the
    exhaustion point reachable (and cheap to probe) and the failure NAMED
    (`__alloc`'s failed `memory.grow` -> `osier_out_of_memory`).

RAISING IT IS NOT A KNOB FOR A ROW, and it is not how a row that needs more is
fixed (plan risk #3): a sweep row that exhausts this pin is the signal that the
collecting-GC unit is due, because a non-collecting heap's requirement grows
with the RUN's allocation and no pin can follow it.  The 177-row sweep is the
measurement that the pin holds for every served row today; the census is the
measurement that it is not merely large.

BUT IT IS A HOST KNOB FOR A WHOLE-COMPILER PROGRAM (`OSIER_MODULE_MB`), and the
distinction is the point: a ROW's requirement is the collector's job, while a
PROGRAM that IS a compiler legitimately holds a bigger working set than any
fixed 64 MiB module — MEASURED at the self-host door, whose emit-phase working
set is a BURST (w763: 36.4 MB live at the death, flat peaks across the run, no
kind ratchets), i.e. the ceiling was marginal for the whole run and the death
is a peak landing on an allocation that no longer fitted.  So the emit takes
the page count as a PARAMETER (`emitBoundaryModuleAtWithPages` /
`emitModuleAtWithPages`, reached from `Mid.WasmModule.compileEntry`'s
`moduleMb`) and the host sets it:

  * `OSIER_MODULE_MB`, in MiB → `moduleMb * 16` pages (1 page = 64 KiB).  Unset
    or empty is 64, i.e. this constant: every artifact the gates and the corpus
    emit is byte-identical to before the knob existed.
  * READ ONCE FROM THE ENVIRONMENT, at boot, on both compiler drivers —
    `osier-compiler/run.js`'s flag vector (`qbeModuleMb`) and the self-host
    artifact's own `Doors` (`selfhost/NativeMain.elm`) — so a bootstrapped
    compiler and a run.js compile answer the same number.
  * The EMIT-time bound stays `checkHeapLayout`'s: past the word arm's fixnum
    ceiling (2^28 = 256 MiB, i.e. 4096 pages) the emit refuses by name, and an
    invalid value is refused by the reader, so the knob cannot silently widen a
    layout the value model cannot address.
  * WHAT A MiB OF BUDGET BUYS IS NOT A MiB OF HEAP, and that is the number a
    resizer needs: `gcLayoutFor` sizes the collector's OWN tables against the
    heap's capacity — a mark stack and a remembered set of one 8-byte entry per
    granule (32 B at the w32 word) plus a one-byte-per-granule block map, i.e.
    `capBytes/4 + capBytes/4 + capBytes/32` — so the tables cost 53% of the
    heap they describe and `heapBytes ≈ (moduleMiB - 5.5) / 1.53`.  MEASURED on
    this file's own rungs: 1024 pages -> predicted 37.6 MB, MEASURED 38.4 MB
    (40,294,304 B swept); 1600 pages -> predicted 60.3 MB, MEASURED 61 MB
    (`midgc: out of memory: heap at its ceiling of 61 MB` at the door, 37 min
    in).  So the DOOR needs ~1.53x the budget of the heap it wants, and the
    fixnum ceiling tops the achievable heap out at ~164 MB.
  * `tools/js-selfhost.sh` is the one caller that sets it for its door runs
    (`JS_SELFHOST_MODULE_MB`, default 200 MiB → 3200 pages, ~127 MB of heap by
    that identity).  MEASURED AT THAT RUNG: the door ran 47 min with NO `midgc`
    death at all — the GC heap ceiling stopped being the wall, and the door
    stopped one region over instead, on `js: gc frame region exhausted: 524248
    bytes hold 11898 frames and this one needs 5 slots (+24 B)`.  THAT REGION
    IS NOT THIS KNOB — it is `frameRegionBytesFor`, which is now a FUNCTION OF
    THIS NUMBER (1/16 of the module budget, floored at 1 MiB), because the
    emit's required depth and the budget its heap needs are the same question
    asked twice.  So a bigger budget buys a deeper frame chain with no second
    number to set; Js/Emit's `$frPeak` census (`frames=`/`frcap=` under
    `OSIER_JS_CAPDBG=1`) is what reports the depth the chain actually reached.
-}
pinnedMaxPages : Int
pinnedMaxPages =
    1024


{-| GC U1: THE C HEAP'S SIZE, in bytes — the raw region the `malloc`/`free`
seats, the host's staging blocks, `argv` and a defun's `RawAllocN` blocks come
out of.

IT IS NOT "IMMORTAL", AND THAT IS THE CHEAP-LIFETIME UNIT'S MEASUREMENT.  The
ledger at the js self-host door's 5.5 s death (16,777,216 B used, instrumented
by w744; Mid.Wasm.Emit/Js.Emit's arms are the consumers) was
  * 73.2% — `Rt.gcScanValueArray`'s TWO `RawAllocN` auto-cells (767,061 calls x
    2 x 4 B): the collector's own scan loop, one pair per scanned block body per
    collect.  They are FRAME-scoped by the language's own rule, and (C1) they
    now come from the defun's module frame — `framePushBytes` reserves
    `slots + cells`, `emitExp`'s RawAllocN arm addresses cell `k` through the
    header's `live` word.  Zero C-heap bytes.
  * 21.9% — runtime `malloc`s the runtime itself FREES (the 64 KiB
    read-file-as-string tmp, the grown line/exec buffers): `free` was
    `return 0n`, and (B1) it is now a host-side exact-size free list, so
    malloc/free of one size is a recycle rather than a fresh block.
  * 4.9% — never-freed runtime mallocs, dominated by one per-run-shaped
    804,992 B block.

So the region's requirement is now the run's LIVE set (the never-freed blocks
plus the buffers in flight), which is what makes a small bound a bound with
margin rather than a run budget: MEASURED at the door, `live 16/817,264 B` with
`reused 290/3,416,304 B` and `malloc 22/1,079,640 B`.  A program that exhausts
it still dies on the named `osier_out_of_memory` line — the same contract
`pinnedMaxPages` states for the whole module — and that line now carries the
seat's census (`malloc`/`freed`/`reused`/`live`, count and bytes).

THE SIZE IS NOW 4 MiB, AND THE 12 MiB IT GIVES BACK IS THE LIVE-SET UNIT'S
REBALANCE (the cheap-lifetime plan's M-F, priced there and never taken).  The
number that decides it is the MIDGC CEILING, not the C heap's own comfort:
`gcLayoutFor` carves the GC region out of what is left under `pinnedMaxPages`,
so every byte reserved here is a byte the collector cannot use, and the js
self-host door DIED at exactly that ceiling with a ~92%-live heap (`mark=679762
of 745889 blocks`, `liveB` 29.5 MB of a 32.1 MB swept range) — i.e. the wall
was the heap's SIZE, not a leak.  The trigger is measured, not assumed: at that
death the C heap's LIVE set was `live 17/817,368 B` (the census on the same
exit seat as the live dump), so 4 MiB is 5.1x the largest measured live set and
the 16 MiB was 20x it.  `OSIER_JS_LIVEDUMP=1` (the js lane's live census) is
what says the ceiling died of a WORKING SET rather than retention: over 1,555
dumps of the door, EVERY kind's live count falls back as well as rises (lambda
2,689 -> 234,450 blocks), the peaks are FLAT across the run's four quarters
(29.6 / 33.7 / 35.5 / 30.9 MB) and no kind ratchets up.

WHAT THE REBALANCE BOUGHT, MEASURED (the same door, before -> after):
`midgc: out of memory: heap at its ceiling of 30 MB` -> `38 MB`;
`swept=` 32,102,304 -> 40,294,304 B; collects 1,195 -> 1,814; closure
evaluations 53.0M -> 101.9M (1.92x further into the emit, `fns=242
sites=134` unchanged).  Only 8.2 MB of the 12 reached the GC heap: the
collector's OWN tables (mark stack, remembered set, block map) are sized
against `capBytes`, so ~3.8 MB of the gain is spent before the first block.
THE SAME WALL IS STILL THE WALL — the live set at the second death is 36.4 MB
of a 40.3 MB swept range, so the emit's working set grows with the progress a
bigger heap buys; what would let it finish is a bigger module pin or a
streaming emitter, not this constant.  The pin is now the DOOR-LANE KNOB
`OSIER_MODULE_MB` (see `pinnedMaxPages`: `tools/js-selfhost.sh` sets 200 MiB for
its door runs, i.e. 3200 pages), and a streaming emitter is still the
structural answer a reviewer should price before another resize.  That is the
next unit's question, recorded here because this constant's doc is where a
reader will look.
-}
cHeapBytes : Int
cHeapBytes =
    4 * 1024 * 1024


{-| THE FRAME REGION'S SIZE, in bytes, AS A FUNCTION OF THE MODULE BUDGET — the
door's current wall, sized from the measurement it printed instead of a guess.

WHAT IT HOLDS.  Two frame chains share this region, each getting HALF of it
(`frSplitAt` is the midpoint: the JS-side chain grows up from `__fr_base`, the
module's frames grow down from the region's end).  So the per-chain capacity is
`(frameRegionBytesFor pages - stagingSpan) / 2` bytes.

THE MEASURED RULE.  A frame costs `24 B header + 4 B per slot` on the JS chain.
MEASURED at the js self-host door (w764, `--work /tmp/w764/door2`):
`js: gc frame region exhausted: 524248 bytes hold 11898 frames and this one
needs 5 slots (+24 B)` — 524,248 B / 11,898 frames = **44.1 B a frame**, and
11,898 frames is a FLOOR on the peak (the run died at it; it never reported the
depth it would have reached).  `$frPeak` (Js/Emit's `$rtPush` census, under
`OSIER_JS_CAPDBG=1`) is the instrument that reports the actual peak, and it has
now been READ AT THE DOOR (w766, the same run, `--work /tmp/w766/door1`):
**peak 33,064 frames**, reached in ONE late phase — the depth sits at 1,041
frames for two thirds of the run (cells 70M..209M), then jumps 20x inside ~1M
cells (cells 440M: 33,059 -> 33,067) as the emit walks the program's site table
(`sites=` 134 -> 595, `fns=` 242 -> 812 in the same window) — so 33,064 x 44.1 B
= **1.46 MB a chain is the REQUIREMENT**, 2.8x what the 1 MiB region's 524 KB
half held, and the sizing below is the disposition the C heap was given
(`cHeapBytes` = 5.1x its largest measured live set) applied to it.

THE RULE TAKEN: `frameRegionBytesFor pages = max 1 MiB (pages * 4096)`, i.e. the
region is **1/16 of the module budget**, floored at the old 1 MiB for a module
under 16 MiB.  WHY A FRACTION AND NOT A CONSTANT: the region comes out of the
same budget the GC heap does (`gcLayoutFor` carves the heap out of what is left
above `gcBase`), so a fixed 4 MiB would either starve a small module or pin a
large one to a depth its own budget has outgrown; the emit's required depth is a
property of the PROGRAM being compiled, and a program whose compile needs a
bigger budget also needs a deeper frame chain.  It also makes the door's rung
self-sizing: `OSIER_MODULE_MB=200` (3200 pages) is 12.5 MiB of frames, i.e.
~148,900 frames a chain at 44.1 B — 4.5x the MEASURED 33,064-frame peak and
12.5x the 11,898-frame wall, for 11.5 MiB of the module (which costs the door's
heap ~7.5 MB of its ~127 MB, the tables being 53% of what they describe; that
trade is MEASURED good: the run after this change reached the peak with the
`midgc` ceiling never appearing).
THE 0.6x THIS RULE DOES NOT TAKE, PRICED: the C heap's discipline is 5.1x, and
5.1 x 1.46 MB a chain is 14.9 MiB of region — 1/14 of the module at this rung,
i.e. 1.9 MB more of the module and so ~1.2 MB LESS of the door's heap than the
1/16 taken here.  NOT taken, and the reason is measured rather
than argued: the door's next wall after this change is the WASM side's own
2000-frame budget (`stackLimit`, `wasm: stack depth exceeded`, 55m46s), so the
last 0.6x of JS-chain margin would spend heap on a seat that is no longer the
wall.  A unit that raises `stackLimit` should re-price this fraction with it.

WHAT A BIGGER REGION COSTS (the geometry w764 named): `gcBase` is
`frameBase + frameRegionBytesFor pages`, so widening the region SHIFTS every
address above it — the GC layout words, the data segment, and therefore the
emitted artifact's own bytes.  Both widths' corpus baselines are the QBE lane
and do not read this emitter (MEASURED: byte-identical after this change), and
no gate row pins a frame address; the gate's own artifacts are simply re-emitted.
-}
frameRegionBytesFor : Int -> Int
frameRegionBytesFor modulePages =
    max (1024 * 1024) (modulePages * 4096)


{-| GC U3: THE WASM-SIDE STAGING SLOTS.  The JS-side frame chain covers values
a JS local or argument array holds; it cannot cover a value the MODULE itself
holds in a wasm local while it allocates — wasm locals are unscannable, which
is what U2 MEASURED (`frames=0` and every block poisoned).  So the cell writers
hand-written in this file (`cell`'s box_* bodies, `__box_lambda`'s descriptor,
`wordMkValueBytes`'s cells) STORE THEIR OPERAND WORDS HERE before they call the
allocator, and the stress collector walks these slots as an extra root region.

WHY A FIXED ARRAY AND NOT A FRAME: these writers never nest across an
allocation (the collector allocates nothing, so a collect cannot re-enter one),
so the live operands at any collect are exactly the ones the innermost writer
stored last.  The slots sit at the FRAME REGION's base, below everything the
JS-side chain bumps, and the JS chain's own base skips them (`__fr_base`),
because the two disciplines must not share a word.  Stride: the runtime's
8-byte host word (`wordWidth`), the SAME stride the collector reads a frame's
slots at — `stressCollectBody`'s `staging` term states that in one place.
-}
stagingWords : Int
stagingWords =
    8


stagingSpan : Int
stagingSpan =
    24 + 8 * stagingWords


{-| One staging store: `staging[i] = value`, where `value` is the i32 word
expression the writer is about to use.  `frameBase` is the region's base and
the slots start one frame header (24 B) above it, so a reader that treats the
region's first 24 bytes as a header scans the same shape a frame has.
-}
stagingSlot : Int -> Int -> Bytes -> Bytes
stagingSlot frameBase i value =
    store32 (i64c (frameBase + 24 + 8 * i)) value

-- ================= GC U4/PART B: THE WASM-SIDE FRAME =================
-- WHAT IT FIXES, MEASURED (U2/U3's poison table): a Value the MODULE holds in a
-- wasm LOCAL across an allocating call is invisible to every root walk — wasm
-- locals cannot be scanned — so the stress collector poisons it and the six
-- fixtures that reach such a window print garbage or trap.  The JS side's frame
-- (U3) covers the host's locals; this is the module's half.
--
-- THE SHAPE IS U3's, because the walker is the SAME code: {live@0, next@8} and
-- `live` VALUE SLOTS at +24, at the runtime's 8-byte host stride
-- (`stressCollectBody`'s `frameChain` reads exactly `load32(f,0)`,
-- `load32(f,8)` and `scanWords 0 gw (f+24) live`).
--
-- AND ITS HEAD IS ITS OWN WORD (`frameBase + 0`), NOT the globals block's word 1.
-- That word IS the runtime's frame head, and `Rt.frame-enter`/`frame-leave`
-- write it with the OLD FrameHdr shape (`next` at BYTE 16); a module frame
-- landing on top of a runtime frame makes that `frame-leave` restore a stale
-- slot word as the head — MEASURED (the w32 boundary probe's apply property
-- came back with a FRAME ADDRESS as the closure handle).  So the collector
-- walks TWO chains, one per shape, and neither side can unlink the other.
--
-- WHERE IT LIVES: the module's frames grow DOWN from the frame region's end
-- while the JS chain grows UP from `__fr_base`; `__fr_end` is moved to the
-- MIDPOINT so each side's existing exhaustion check bounds the other by
-- construction, with no shared cursor.
--
-- WHICH LOCALS ARE COVERED: every PARAMETER (stored at entry) and every
-- LET-BOUND binder (stored at its `local.set`), which is the plan's U2 rule.
-- An expression TEMPORARY (`emitExpsInto`'s slot, a compound expression's
-- intermediate) is NOT covered — it is not a binder and the emitter has no
-- environment for it; a value that lives only in such a local across an
-- allocating call is a known, named hole rather than a silent one, and the
-- stress run at every allocation is the instrument that finds it.
--
-- A slot is NEVER cleared and `live` is the frame's SLOT COUNT, so a dead
-- binder (or a slot never written this call) is still scanned: the marker reads
-- it as a Value and a word that is not a heap pointer names nothing, i.e. the
-- error is RETENTION, never a wrong mark — the same direction U3 chose.

frameHeaderBytes : Int
frameHeaderBytes =
    24


{-| The `next` link's byte offset in a frame header — a MODULE word (8 bytes),
the same on both lanes and both widths: `Rt.gcMarkRoots` reads it as
`wload(f, 1)`.  Only the SLOTS follow the value word.
-}
frameNextOffset : Int
frameNextOffset =
    8


{-| GC U4/PART A: THE SLOT STRIDE IS THE VALUE WORD, and this is the
slot-stride disagreement PART B left open, settled the way the w32 WALK reads:
`gcScanValueArray` steps `base + VALBYTES` (`Rt.gcMarkRoots` scans
`frame + 24` with `count = live`), so a slot IS one value word — 4 bytes here,
8 at the 64-bit word, which is why the 8-byte lane's emit is unchanged.

WHAT PART B SHIPPED AND WHY IT MOVED: `frameSlotStride = 8` (the host word) put
each 4-byte value in an 8-byte slot, so half of every frame was padding the walk
read as a separate `Value` word — retention at best, a MISSED ROOT at worst
(the walk would step past the low half of a slot into its zero high half and
then into the next slot's low half, i.e. NOTHING it scanned was the value it
named).  The frames are the collector's roots now, so the two strides must be
the same one.
-}
frameSlotStride : Fx -> Int
frameSlotStride fx =
    fx.layout.wordBytes


{-| The WASM frame cursor (i64): the base of the innermost MODULE frame, bumped
down by each entry and restored by each exit.  Appended AFTER U2's twelve stress
words, so no existing global index moves. -}
frameCursorGlobal : Int
frameCursorGlobal =
    -- U2's stress block is globals 4..16 (the List.range 1 13 sites), so the
    -- cursor follows them rather than reusing a number.
    17


{-| The MIDPOINT of the frame region: the JS chain's end and the module frames'
floor.  Encoded once, read by `__fr_end` and by the push's exhaustion check.
`pages` decides both through `frameRegionBytesFor`. -}
frSplitAt : Int -> Int -> Int
frSplitAt modulePages frameBase =
    alignUp (frameBase + stagingSpan + (frameRegionBytesFor modulePages - stagingSpan) // 2)


{-| THE JS-SIDE CHAIN'S BYTE CAPACITY at one module budget — `__fr_end` minus
`__fr_base`, the number the door's wall line prints as `524248 bytes hold 11898
frames`.  Exposed so the sizing rule has a pin that names the door's own rung
instead of a reader re-deriving the halving by hand. -}
frameChainBytesFor : Int -> Int
frameChainBytesFor modulePages =
    frSplitAt modulePages 0 - stagingSpan


{-| GC U4/PART B: the module frame cursor's global entry (index 17, after U2's
thirteen stress words), or nothing on the val arm (no frame discipline there). -}
frameGlobals : Maybe Int -> List Bytes
frameGlobals frameTopMaybe =
    case frameTopMaybe of
        Just frameTop ->
            [ [ 0x7E, 0x01 ] ++ i64c frameTop ++ [ 0x0B ] ]

        Nothing ->
            []


frameOn : Fx -> Bool
frameOn fx =
    fx.word32 && (fx.depth /= Nothing) && Dict.member "rt_glob_addr" fx.imports


{-| The depth guard's entry half, as `wrapBody` calls it — named here so the
framed wrapper (`emitFuncFromTree`) and the unframed one emit the same bytes. -}
guardForFx : Fx -> Bytes
guardForFx fx =
    case fx.depth of
        Just depthIdx ->
            guardBody fx depthIdx

        Nothing ->
            []


{-| THE MODULE CHAIN'S OWN HEAD WORD, at `frameBase + 0` — the one word of the
staging block's 24-byte pseudo-header nothing writes (the slots start at +24).

WHY NOT THE GLOBALS BLOCK'S WORD 1 (the native frame head): that word is ALSO
written by the runtime's own `Rt.frame-enter`/`Rt.frame-leave`, whose header is
the OLD shape (`{live@0, wm@8, next@16}`, slots at +40 — runtime.mid:534-556's
FrameHdr, and gcMarkRoots's note at :7849-7854 says it must be re-aimed).  Two
shapes on one chain is not merely a walk that misreads: `Rt.frame-leave` reads
`wload(glob,1)` and restores `hdr->next` — BYTE 16 — so a module frame landing
on top of a runtime frame makes the runtime's leave restore a stale slot word as
the head.  MEASURED, and it cost a commit: `Rt.apply-at`'s closure handle came
back as a frame address (17898632) and the w32 boundary probe's property 25 went
red.  So the module keeps its OWN chain and the collector walks BOTH.
-}
frameHeadAt : Fx -> Bytes
frameHeadAt fx =
    i64c fx.frameBase


{-| `slot[i] = value`, where `value` is an i64 word expression: the address is
the CURRENT frame (`frameCursorGlobal`) plus the slot's offset. -}
frameSlotStore : Fx -> Int -> Bytes -> Bytes
frameSlotStore fx slot value =
    if frameOn fx then
        store32
            (gget frameCursorGlobal
                ++ i64c (frameHeaderBytes + frameSlotStride fx * slot)
                ++ [ 0x7C ]
            )
            (w32 value)

    else
        []


{-| THE ENTRY: `tmp = cursor - size`, the floor check, the header, the chain
link and the parameter stores.  `tmp` is a local ABOVE every body local.

GC U5: `stored` is the SCANNED parameters only — `(local index, slot)` for each
`:val` parameter, in slot order.  A scalar-class parameter (`word`/`int`/`bool`/
`float`/`*T`) is deliberately NOT stored: the frame is a root array the walker
reads as VALUES, and a raw word there is either ignored (tags 0 and 2..6) or the
walker's own named die (tag 7).  It needs no root — a scalar-class argument can
only hold a word the collector neither moves nor frees (`Mid.Rt.valParamsTable`'s
doc says exactly that).
-}
framePushBytes : Fx -> Int -> List ( Int, Int ) -> Int -> Int -> Bytes
framePushBytes fx tmp stored slots cells =
    if frameOn fx then
        let
            -- THE RAW CELL AREA FOLLOWS THE SCANNED SLOTS (the cheap-lifetime
            -- unit's C1): `RawAllocN` takes its block from HERE instead of the
            -- immortal C heap, because its lifetime is the native frame's
            -- (`allocN 8n`, reclaimed at exit).  `live` is the SLOT count
            -- alone, so `gcMarkRoots` still stops at `slots` and never reads a
            -- raw word; cell k sits at `24 + stride*slots + wordWidth*k`
            -- (`emitExp`'s RawAllocN arm computes it through the header's
            -- `live` word, so the body's address bytes need no second count).
            -- A CELL IS ONE MACHINE WORD (8 B at both widths) — the old arm's
            -- own `c.word` — while a scanned slot is one VALUE word (4 B at
            -- w32), so the two strides are NOT the same number.
            size =
                frameHeaderBytes + frameSlotStride fx * slots + wordWidth * cells

        in
        List.concat
            [ gget frameCursorGlobal
            , i64c size
            , [ 0x7D ]
            , lset tmp
            , -- A FRAME BELOW THE JS CHAIN'S CEILING IS THE NAMED DIE, not an
              -- overwrite of the JS side's frames: the region is split, so the
              -- check is a constant compare.
              ifVoid
                (lget tmp
                    ++ i64c (frSplitAt fx.pages fx.frameBase)
                    ++ [ 0x53 ]
                )
                (case Dict.get "osier_stack_overflow" fx.imports of
                    Just diagIdx ->
                        -- every import answers an i64, so the die's result is DROPPED
                        -- (`guardBody` does the same at its own call).
                        callIdx diagIdx ++ [ 0x1A ]

                    Nothing ->
                        []
                )
            , -- THE HEADER IS A MACHINE WORD, and the walker reads it as one:
              -- `gcMarkRoots` does `wload(f, 0)` / `wload(f, 1)`, and `wload` is
              -- `RawWordLoad UnitMachine` — 8 BYTES AT BOTH WIDTHS (`unitBytes`).
              -- Storing the count and the chain link with `store32` left the upper
              -- half of each word as whatever the previous frame's slot wrote
              -- there, so the walker read a `live` count of `n | garbage << 32`
              -- and scanned straight past the frame into the region (MEASURED:
              -- `qbe-rt: midgc: unknown value tag in mark walk` on ANY fixture
              -- under OSIER_JS_GC_STRESS=1, including `main = 7`).
              store64 (lget tmp) (i64c slots)
            , store64 (off (lget tmp) frameNextOffset) (load64 (frameHeadAt fx))
            , store64 (frameHeadAt fx) (lget tmp)
            , -- THE CURSOR MOVES BEFORE THE PARAMETER STORES: `frameSlotStore`
              -- addresses the frame through the GLOBAL, so a store emitted
              -- before this line would land in the PARENT's frame (or, at the
              -- top of the region, in the GC heap's first block — MEASURED: it
              -- did, and dictbasic's pinned -1956 came back as a `non-exhaustive
              -- case` because a block header was overwritten).
              lget tmp
            , gset frameCursorGlobal
            , List.concat (List.map (\i -> frameSlotStore fx i (i64c 0)) (List.range 0 (slots - 1)))
            , List.concat (List.map (\( i, slot ) -> frameSlotStore fx slot (lget i)) stored)
            ]

    else
        []


{-| THE EXIT: restore the chain head from this frame's `next` and give the
region back.  Emitted before the body's result is re-read, so a return value in
the wrapper's local is untouched (the pop writes memory only). -}
framePopBytes : Fx -> Int -> Int -> Bytes
framePopBytes fx slots cells =
    if frameOn fx then
        let
            -- THE SAME NUMBER THE PUSH RESERVED, cells included: a pop that
            -- omitted them would leave the module cursor off by
            -- `wordWidth*cells` after every return.
            size =
                frameHeaderBytes + frameSlotStride fx * slots + wordWidth * cells
        in
        store64
            (frameHeadAt fx)
            (load64 (off (gget frameCursorGlobal) frameNextOffset))
            ++ gget frameCursorGlobal
            ++ i64c size
            ++ [ 0x7C ]
            ++ gset frameCursorGlobal

    else
        []


frameSlotOf : St -> Int -> Maybe Int
frameSlotOf st id =
    Dict.get id st.slots


{-| GC U5: THE DECLARED PARAMETER CLASSES for one defun, as one flag per
parameter — `True` for a `:val` (a possible heap reference) and `False` for the
scalar classes.  A key the table does not know, or a table whose arity disagrees
with the defun's, is ALL-`:val`: the conservative direction is to root a word the
walker may die on, never to drop a reference it would have kept — and a dropped
root is silent.
-}
valParamFlags : Fx -> String -> Int -> List Bool
valParamFlags fx key arity =
    case Dict.get key fx.valParams of
        Just flags ->
            if List.length flags == arity then
                flags

            else
                List.repeat arity True

        Nothing ->
            List.repeat arity True


valAt : List Bool -> Int -> Bool
valAt flags i =
    Maybe.withDefault True (List.head (List.drop i flags))


{-| GC U4/PART A: THE JS LANE'S REGION LAYOUT — computed HERE and nowhere else.

THE AGREEMENT MECHANISM, stated because the brief asks for it and because it is
the one thing that can silently drift: the emitter lays the region out (it is
the only side that knows `gcBase`/`gcEnd`), writes the numbers into the GLOBALS
BLOCK as a DATA SEGMENT at glob words `gcLayoutFirstWord`.. (8-byte words, so
address `cells + 8 + 8 * 40`), and the runtime's seat `Rt.gcInitJs` INSTALLS
them into a `struct Region` instead of deriving anything — `wload(glob, 40+k)`.
So the values cannot disagree: there is one derivation, in Elm, and the runtime
stores what it read.

WHY A DATA SEGMENT AND NOT A CONSTANT THE RUNTIME SPELLS: `gcBase` depends on
the statics' own length, which only the emit knows, and the runtime text is
spliced from a file that both lanes share.  A data segment is applied at
instantiation, before any code runs, so the words are in place for the first
allocation (and `gcInitJs`'s `wload` is the first read).

THE ARITHMETIC is the runtime's own layout, with the CEILING'S ARCHAIC ROWS
RE-CUT to this lane: the region's base holds the 512-byte struct (the mark stack
starts at word 64, runtime.mid's `markTop = 64`), then the mark stack, the
remembered-set table, the class table, the block map, and the HEAP LAST — the
same order `Rt.gcInit` lays out, so `bmPtr`/`classTab`/`markEnd` mean the same
thing on both lanes.  Sizes are all stated against `capBytes`, so the only
unknown is `capBytes`, and it is found by shrinking until the whole region fits
under the module's ceiling.

  markEnd   = 64 + capWords/4 + 64     (one entry per 32-byte granule, +64 spare)
  rsWords   = capWords/4               (the same bound: one entry per granule)
  bmBytes   = capWords/4 + 16          (one byte per granule, + the 16 dead bytes
                                        the first block's header needs — the C1
                                        fix, runtime.mid's gcInit note)
  numClasses= the runtime's own ladder count for `capWords`

`capWords = capBytes / 8` because `capBytes` is stated in the runtime's
8-byte-word units: the class ladder steps in 8 VALUE words, and at this lane a
value word is 4 bytes, so a class step is 32 bytes (`cls * 8 * VALBYTES`).
-}
gcLayoutFirstWord : Int
gcLayoutFirstWord =
    40


type alias GcLayout =
    { base : Int
    , heapStart : Int
    , heapEnd : Int
    , capEnd : Int
    , classTab : Int
    , bmPtr : Int
    , markEnd : Int
    , rsBase : Int
    , rsEnd : Int
    , numClass : Int
    , heapBytes : Int
    , frameChain : Int
    , regionSize : Int
    }


{-| The layout for one `gcBase`, or `Nothing` when not even the minimum fits
(a layout error the emitter refuses by name rather than truncating).
-}
gcLayoutFor : Int -> Int -> Int -> Maybe GcLayout
gcLayoutFor frameBytes gcBase gcEnd =
    let
        wordBytes =
            4

        granule =
            8 * wordBytes

        attempt capBytes =
            let
                capWords =
                    capBytes // 8

                -- one mark-stack entry per granule; the sweep's smallest block
                -- is one class step = 8 value words = `granule` bytes
                granuleCount =
                    capBytes // granule

                markEnd =
                    64 + granuleCount + 64

                numClass =
                    1
                        + (if capWords <= 4096 then
                            (capWords + 7) // 8

                           else
                            512 + (capWords - 4096 + 4095) // 4096
                          )

                rsBase =
                    gcBase + markEnd * 8

                classTab =
                    rsBase + granuleCount * 8

                bmPtr =
                    classTab + numClass * 8 + 16

                heapStart =
                    -- ALIGNED, and that is a CORRECTNESS requirement, not tidiness:
                    -- the word arm's tag scheme is `body | heapPtrTag` and its
                    -- untag is `v & -8`, so a body whose address is not 8-aligned
                    -- is un-tagged to a DIFFERENT address.  MEASURED the hard
                    -- way: `granuleCount + 16` put heapStart at ...966 (6 mod 8)
                    -- and the printer read a string's data pointer out of the
                    -- wrong 8 bytes (`unreachable` from the kind dispatch).
                    alignUp (bmPtr + granuleCount + 16)

                capEnd =
                    heapStart + capBytes
            in
            if capEnd <= gcEnd then
                Just
                    { base = gcBase
                    , heapStart = heapStart
                    , heapEnd = capEnd
                    , capEnd = capEnd
                    , classTab = classTab
                    , bmPtr = bmPtr
                    , markEnd = markEnd
                    , rsBase = rsBase
                    , rsEnd = rsBase + granuleCount * 8
                    , numClass = numClass
                    , heapBytes = capBytes
                    , frameChain = frameBaseOf frameBytes gcBase
                    , regionSize = capEnd - gcBase
                    }

            else
                Nothing

        fit capBytes =
            if capBytes < 1048576 then
                Nothing

            else
                case attempt capBytes of
                    Just l ->
                        Just l

                    Nothing ->
                        fit (capBytes - 65536)
    in
    fit (alignUp ((gcEnd - gcBase) - 1048576))


{-| The module frame chain's own head word address, which the emitter already
owns (`frameBase + 0`, PART B).  Stated as a function so the layout below cannot
spell a different address than `frameHeadAt` does.
-}
frameBaseOf : Int -> Int -> Int
frameBaseOf frameBytes gcBase =
    gcBase - frameBytes


{-| The 13 published words, little-endian i64, in the order the runtime's seat
reads them (`Rt.gcInitJs`'s `wload(glob, gcLayoutFirstWord + k)`).
-}
gcLayoutWords : GcLayout -> List Int
gcLayoutWords l =
    [ l.base
    , l.heapStart
    , l.heapEnd
    , l.capEnd
    , l.classTab
    , l.bmPtr
    , l.markEnd
    , l.rsBase
    , l.rsEnd
    , l.numClass
    , l.heapBytes
    , l.frameChain
    , l.regionSize
    ]


gcLayoutBytes : GcLayout -> List Int
gcLayoutBytes l =
    List.concatMap
        (\w ->
            List.map (\k -> modBy 256 (w // (256 ^ k))) (List.range 0 7)
        )
        (gcLayoutWords l)


isJust : Maybe a -> Bool
isJust m =
    case m of
        Just _ ->
            True

        Nothing ->
            False


{-| GC U1: THE LAYOUT'S OWN GUARD.  Every address this emitter hands out must
stay inside the module's declared memory (`modulePages` pages), and — because
the word arm stores a body address as a FIXNUM (`mknum(body)` is a raw shift,
`RtLayout.wordFixnumLimitOf` = 2^28) — every address must be below 2^28 as well.
64 MiB satisfies both by construction, so the check is a statement of the
invariant rather than a tuning knob: a layout whose GC heap does not fit is an
emit-time error naming the numbers, never a truncated pointer at run time.  It
is also the BOUND ON `OSIER_MODULE_MB`: past the fixnum ceiling (256 MiB) the
emit refuses by name, which is why the knob is sized in tens of MiB, not GiB.
-}
checkHeapLayout : Int -> Int -> Result String ()
checkHeapLayout modulePages gcBase =
    let
        ceiling =
            modulePages * 65536

        fixnumCeiling =
            -- The SMALLER of the two arms' limits (the 4-byte word's i29), so
            -- the check is safe at either layout.
            RtLayout.wordFixnumLimitOf RtLayout.word32Layout
    in
    if gcBase >= ceiling then
        Err
            ("wasm: the GC heap's base ("
                ++ String.fromInt gcBase
                ++ ") does not fit under the module's memory ceiling ("
                ++ String.fromInt ceiling
                ++ " bytes): cHeapBytes + frameRegionBytesFor leave no GC heap"
            )

    else if ceiling > fixnumCeiling then
        Err
            ("wasm: the memory ceiling ("
                ++ String.fromInt ceiling
                ++ ") is at or past the word arm's fixnum limit ("
                ++ String.fromInt fixnumCeiling
                ++ "): a body address above it would truncate when stored"
            )

    else
        Ok ()



-- ============================ W8b: THE FUNCTION TABLE ============================
-- A wasm CODE POINTER is a TABLE SLOT NUMBER, and `call_indirect` is the only
-- instruction that calls through one.  Three things live here: the dispatchers
-- the runtime's `rawsym("rt_callN")` names, the pointer arithmetic the two-range
-- bridge needs, and the SELF-CHECK that makes a wrong slot fail the emit
-- instead of printing a different number (plan §5 item 1, the arc's risk #1).


{-| A function type's KEY: params and results packed into one `Int`, so the type
table is a keyed list — `assemble` writes the section from the list and resolves
a key to its index.  Hoisted out of `assemble` in W8b because an INDIRECT CALL
needs its type index while the body is being emitted, not afterwards.
-}
typeKey : Int -> Int -> Int
typeKey params results =
    params * 2 + results


{-| The dispatch ceiling — `Mid.RtLayout.maxArity` (the `rt_callN` table bound
the closure ABI is built around), read from the layout rather than spelled here
a second time.
-}
maxDispatchArity : Int
maxDispatchArity =
    RtLayout.maxArity


{-| W8b: the SYNTHESIZED DISPATCHERS, as (name, wasm arity) in TABLE ORDER.
`rt_callN` is `Mid.Qbe.Lower.rtCallFuncs`'s parameter list — (`fn`, `e`, then the
N argument pointers) — and `rt_call2r` is `rtCallTwoRange`'s (`code`, `caps`,
`napp`, `args`, `nargs`).  They are not `Mid.Ir` defuns: no `.mid` source
contains them, the QBE lane synthesizes them the same way, and the table is what
makes them addressable.
-}
dispatchers : List ( String, Int )
dispatchers =
    List.map (\n -> ( "rt_call" ++ ByteString.fromInt n, n + 2 )) (List.range 0 maxDispatchArity)
        ++ [ ( "rt_call2r", 5 ) ]


{-| One dispatcher's code body (locals included; the code entry's length prefix
is the caller's, exactly as for `emitFunc`'s answer).

`rt_callN(fn, e, a0 .. a(n-1))` forwards `a0..a(n-1)` to the closure body `fn`
names and DROPS `e`: a wasm defun's signature is its positional parameters and
nothing else, because a capture that crosses a call is W8c's closure-value work
(and until it lands, no reached defun has one).  The indirect call's type is the
CALLEE's arity `n`, not the dispatcher's `n + 2` — that is the whole point of a
dispatcher.
-}
dispatcherFunc : Fx -> ( String, Int ) -> Result String ( Int, Bytes )
dispatcherFunc fx ( name, arity ) =
    if name == "rt_call2r" then
        twoRangeBody fx

    else
        typeAt fx (typeKey (arity - 2) 1)
            |> Result.andThen
                (\ti ->
                    let
                        -- the callee's argument count, and this dispatcher's own
                        -- first LOCAL (params are 0 .. arity-1): the argument
                        -- block the host call needs.
                        nargs =
                            arity - 2

                        block =
                            arity

                        c =
                            cellOf fx.layout
                    in
                    case ( fx.alloc, Dict.get "__host_call" fx.imports ) of
                        ( Just allocIdx, Just hostIdx ) ->
                            Ok
                                ( arity
                                , localGroups [ 2 ]
                                    ++ lget 0
                                    ++ i64c 0
                                    ++ [ 0x53 ] -- i64.lt_s: a HOST closure (see hostCodeMarker)
                                    ++ [ 0x04, 0x7E ]
                                    -- THE ARGUMENT BLOCK HOLDS VALUE WORDS AT THE VALUE
                                    -- STRIDE (W32 P3).  Each `a_k` is the ADDRESS of
                                    -- the k-th value cell (`Rt.callArity` passes
                                    -- `buf + VALBYTES*k`), so the word is LOADED out
                                    -- of the cell: the consumer is the host's
                                    -- `$unboxVal`, which wants a word and would
                                    -- read a pointer as one.  MEASURED before the
                                    -- fix: `store64` at a 4-byte stride wrote each
                                    -- 8-byte argument over its neighbour (the block
                                    -- is `c.word * nargs` = 4*nargs bytes) and the
                                    -- host read `arg1<<32 | arg0`.
                                    ++ i64c (c.word * max 1 nargs)
                                    ++ callIdx allocIdx
                                    ++ lset block
                                    ++ List.concat
                                        (List.indexedMap
                                            (\k _ ->
                                                store32
                                                    (off (lget block) (c.word * k))
                                                    (load32 (lget (2 + k)))
                                            )
                                            (List.range 0 (nargs - 1))
                                        )
                                    -- F2-PROPER: THE CODE WORD, NOT THE HANDLE.  A
                                    -- handle is per SITE once the code half is
                                    -- per-site, so the host cannot find a
                                    -- closure's captures from it; the code word
                                    -- below is `0 - cell` (`__box_lambda` writes
                                    -- it), which the host decodes back to the
                                    -- cell it must apply.
                                    ++ lget 0
                                    ++ i64c nargs
                                    ++ lget block
                                    ++ callIdx hostIdx
                                    -- THE ANSWER CROSSES IN A CELL, the `val` ABI
                                    -- every runtime defun returns: the host hands
                                    -- back a VALUE WORD (`$boxVal` — at this
                                    -- layout the word IS the box), while the
                                    -- callers (`Rt.callArity`, `Rt.apply-at`)
                                    -- read `vecload(r, 0)` because a table call
                                    -- returns the callee's cell.  MEASURED
                                    -- without this box: `vecload` read four bytes
                                    -- AT the value word's address — the effect
                                    -- rows dispatched a garbage word and trapped
                                    -- in the next tag test.
                                    ++ lset (block + 1)
                                    ++ i64c c.size
                                    ++ callIdx allocIdx
                                    ++ lset block
                                    ++ store32 (lget block) (w32 (lget (block + 1)))
                                    ++ lget block
                                    ++ [ 0x05 ]
                                    ++ List.concatMap lget (List.range 2 (arity - 1))
                                    ++ callIndirect (lget 0) ti
                                    ++ [ 0x0B, 0x0B ]
                                )

                        _ ->
                            Err "wasm: the rt_callN dispatchers need the boundary heap and the __host_call import"
                )


{-| `rt_call2r`: the TWO-RANGE apply bridge — `Rt.apply-at`'s applied-captures
arm calls it with the applied captures and the applied args kept in their own
arrays, so nothing is copied and nothing is malloc'd (the QBE lane's reason for
existing, `Mid.Qbe.Lower:19303`).

Locals 5/6/7 are `base`, `diff` and the total `arity`; the dispatch is one void
`if` per arity inside one `block (result i64)`, each arm `br`ing out with the
callee's value, and the LAST arm (`maxDispatchArity`) unconditional — the QBE
chain's own shape, including its stated parity gap: an arity above
`maxDispatchArity` lands in the last arm rather than being refused, because the
closure-arity check upstream makes it unrepresentable.
-}
twoRangeBody : Fx -> Result String ( Int, Bytes )
twoRangeBody fx =
    sequence (List.map (twoRangeArm fx) (List.range 0 maxDispatchArity))
        |> Result.map
            (\arms ->
                ( 5
                , localGroups [ 5 ]
                    ++ twoRangeSetup (cellOf fx.layout)
                    ++ [ 0x02, 0x7E ]
                    ++ twoRangeHost fx
                    ++ List.concat arms
                    ++ [ 0x0B, 0x0B ]
                )
            )


{-| THE HOST-CLOSURE ARM — the seat whose absence made a JS closure
unapplicable from inside wasm at ANY arity (W32 P3).

`Rt.applyGo`/`Rt.applyTailGo` reach the SATURATED arm of a closure through THIS
dispatcher (`rt_call2r`), not through `rt_callN`: a JS closure is always
saturated (`$boxVal` boxes it with its full arity, so `napp = arity - rem = 0`)
and the saturated path is `rt_call2r(fn, env, napp, args, rem)`.  Before this
arm, `fn` — the negative host marker — went straight into `call_indirect` as a
table index.  MEASURED on a hand-built cell: `table index is out of bounds`.

The arm is the same test `rt_callN` makes (`fn < 0`, `i64.lt_s`), then
`__host_call(code, nargs, args)` with `code` the closure's own descriptor word 0
(`0 - cell` at the w32 arm, so the host decodes the CELL it must apply — F2-PROPER;
it was the untagged handle before the code half went per-site) and `args` the
caller's OWN value-cell block — which is why the two seats agree at the 4-byte
word without a copy.  `napp != 0` is refused by a
trap rather than served: an applied-capture host call cannot be represented (a
JS closure's captures live in its cell), so any such call is a defect upstream
and must not be silently answered.  A module that does not import
`__host_call` (which `dispatcherFunc` already refuses) gets no arm, so its host
closures still trap at `call_indirect` — fail-closed, never a wrong call.
-}
twoRangeHost : Fx -> Bytes
twoRangeHost fx =
    let
        c =
            cellOf fx.layout
    in
    case ( fx.alloc, Dict.get "__host_call" fx.imports ) of
        ( Just allocIdx, Just hostIdx ) ->
            lget 0
                ++ i64c 0
                ++ [ 0x53 ]
                ++ [ 0x04, 0x40 ]
                ++ lget 2
                ++ i64c 0
                ++ [ 0x52 ]
                ++ [ 0x04, 0x40 ]
                ++ [ 0x00, 0x0B ]
                -- F2-PROPER: `lget 0` (the code word `0 - cell`), not `lget 1`
                -- (the handle): the host reads the closure's captures out of the
                -- CELL, and a per-site handle no longer names one.  See
                -- `dispatcherFunc`'s host arm for the full reason.
                ++ lget 0
                ++ lget 4
                ++ lget 3
                ++ callIdx hostIdx
                -- BOXED IN A CELL, `dispatcherFunc`'s host arm and the reason
                -- there stated: the caller does `vecload(r, 0)`.  `lset 8`/
                -- `lset 9` are this body's two spare locals (the arms use 5/6/7).
                ++ lset 8
                ++ i64c c.size
                ++ callIdx allocIdx
                ++ lset 9
                ++ store32 (lget 9) (w32 (lget 8))
                ++ lget 9
                ++ [ 0x0C, 0x01 ]
                ++ [ 0x0B ]

        _ ->
            []


{-| `base = args - napp*valSize` (local 5), `diff = (caps + napp*valSize) -
args` (local 6), `arity = napp + nargs` (local 7) — `rtCallTwoRange`'s `start`
block, instruction for instruction.
-}
twoRangeSetup : Cell -> Bytes
twoRangeSetup c =
    lget 3
        ++ lget 2
        ++ i64c c.size
        ++ [ 0x7E, 0x7D ]
        ++ lset 5
        ++ lget 1
        ++ lget 2
        ++ i64c c.size
        ++ [ 0x7E, 0x7C ]
        ++ lget 3
        ++ [ 0x7D ]
        ++ lset 6
        ++ lget 2
        ++ lget 4
        ++ [ 0x7C ]
        ++ lset 7


{-| ONE arity of the two-range dispatch.  `arity == n` (local 7) selects it; the
arm pushes n parameter pointers, then the table index, then `call_indirect`.
Every arm but the last is a void `if` whose body `br 1`s out of the enclosing
`block (result i64)` — depth 1 from inside the `if` — so the value crosses and
the fall-through reaches the next arity test.
-}
twoRangeArm : Fx -> Int -> Result String Bytes
twoRangeArm fx n =
    typeAt fx (typeKey n 1)
        |> Result.map
            (\ti ->
                let
                    call =
                        List.concatMap (twoRangeParam (cellOf fx.layout)) (List.range 0 (n - 1))
                            ++ callIndirect (lget 0) ti
                in
                if n < maxDispatchArity then
                    lget 7 ++ i64c n ++ [ 0x51, 0x04, 0x40 ] ++ call ++ [ 0x0C, 0x01, 0x0B ]

                else
                    call
            )


{-| Param `i`'s pointer, BRANCHLESS — `rtCallTwoRange.paramPtr` exactly:
`(i < napp) ? caps + i*valSizeBytes : args + (i - napp)*valSizeBytes`, computed as
`base + (i < napp)*diff + i*valSizeBytes`, with the comparison widened to a 0/1 word
(`i64.lt_s` then `i64.extend_i32_u`) so `diff` is either counted or dropped.

The stride is the cell's `valSizeBytes`: this is the ARM the wasm
backend emits, and `Mid.Qbe.Lower.rtCallTwoRange`'s twin strides on
`layout.valSizeBytes` for the same reason.
-}
twoRangeParam : Cell -> Int -> Bytes
twoRangeParam c i =
    lget 5
        ++ (i64c i ++ lget 2 ++ [ 0x53, 0xAD ])
        ++ lget 6
        ++ [ 0x7E, 0x7C ]
        ++ i64c (i * c.size)
        ++ [ 0x7C ]


{-| `call_indirect (type ti)` through table 0, with `indexBytes` as the slot.

THE INDEX IS NARROWED: the instruction's index operand is an **i32** while this
backend's word class is i64, so the slot number is wrapped first.  MEASURED —
without the wrap the module fails validation with `call_indirect[0] expected
type i32, found i64.const of type i64`.  MVP encoding: one table, so the table
byte is a constant 0.
-}
callIndirect : Bytes -> Int -> Bytes
callIndirect indexBytes ti =
    indexBytes ++ [ 0xA7 ] ++ (0x11 :: (Bin.u32 ti ++ Bin.u32 0))


{-| A type index, or a LOUD failure.  `indexOf` answers 0 for a missing key,
which on an indirect call would be a well-formed module calling through the
wrong signature — so this door does not use it.
-}
typeAt : Fx -> Int -> Result String Int
typeAt fx k =
    case Dict.get k fx.types of
        Just i ->
            Ok i

        Nothing ->
            Err
                ("wasm: the function type "
                    ++ ByteString.fromInt (k // 2)
                    ++ "i64 -> "
                    ++ ByteString.fromInt (modBy 2 k)
                    ++ "i64 is not in this module's type table, so an indirect call would name a type index that does not exist"
                )


{-| W8b — THE INDEX SELF-CHECK, the arc's risk #1 (`handoff-jsbackend-w8-plan`
§5 item 1).  A `call_indirect` through the wrong slot is a SILENT wrong answer
here: every function in this module has the same `(i64..) -> i64` shape, so the
engine's signature check cannot catch a swapped slot — it just runs a different
function.

`entries` is the table as `rawsym` sees it (slot order, each slot's function
index); `codeSection` is the SAME list derived independently, from the code
section's own position formula (imports, then helpers, then the defuns in reach
order, then the synthesized dispatchers).  A disagreement anywhere — a name at
the wrong slot, or a slot naming a different function — fails the EMIT with both
numbers, because there is no later door that would notice.
-}
checkTable : { entries : List ( String, Int ), codeSection : List ( String, Int ) } -> Result String ()
checkTable { entries, codeSection } =
    if List.length entries /= List.length codeSection then
        Err
            ("wasm: the function table has "
                ++ ByteString.fromInt (List.length entries)
                ++ " slots where the code section has "
                ++ ByteString.fromInt (List.length codeSection)
                ++ " functions — every slot must name exactly one of them"
            )

    else
        case checkTableUnique entries of
            Err msg ->
                Err msg

            Ok () ->
                checkTableRow 0 entries codeSection


{-| No two slots may share a name: a `.mid` defun literally called `rt_call2`
would collide with the synthesized dispatcher, and `Dict.fromList` keeps the
LAST, so `rawsym` would bake in a slot the name does not mean.
-}
checkTableUnique : List ( String, Int ) -> Result String ()
checkTableUnique entries =
    let
        go seen rest =
            case rest of
                [] ->
                    Ok ()

                ( name, _ ) :: more ->
                    let
                        -- SUBSET ORDER: the message is built BEFORE the
                        -- `Set.member` test.  The subset's `member` carries a
                        -- `comparable` constraint (real elm's `List.member` does
                        -- not), and a `++` on that same value afterwards is
                        -- refused (`cannot unify comparable with appendable`).
                        dupMsg =
                            "wasm: the function table lists \"" ++ name ++ "\" twice — one name, two slots, so rawsym would name the wrong function"
                    in
                    if Set.member name seen then
                        Err dupMsg

                    else
                        go (Set.insert name seen) more
    in
    go Set.empty entries


checkTableRow : Int -> List ( String, Int ) -> List ( String, Int ) -> Result String ()
checkTableRow slot actual expected =
    case ( actual, expected ) of
        ( [], [] ) ->
            Ok ()

        ( ( aName, aIdx ) :: moreA, ( eName, eIdx ) :: moreE ) ->
            if aName /= eName then
                Err
                    ("wasm: the function table's slot "
                        ++ ByteString.fromInt slot
                        ++ " is \""
                        ++ aName
                        ++ "\" but the code section's slot "
                        ++ ByteString.fromInt slot
                        ++ " is \""
                        ++ eName
                        ++ "\""
                    )

            else if aIdx /= eIdx then
                Err
                    ("wasm: the function table puts \""
                        ++ aName
                        ++ "\" in slot "
                        ++ ByteString.fromInt slot
                        ++ " pointing at function "
                        ++ ByteString.fromInt aIdx
                        ++ ", but the code section puts it at function "
                        ++ ByteString.fromInt eIdx
                        ++ " — rawsym would bake in a slot that runs a DIFFERENT function"
                    )

            else
                checkTableRow (slot + 1) moreA moreE

        _ ->
            Err "wasm: the function table and the code section disagree on their length"


{-| W7c: the size of the FIXED CELL BLOCK `__host_cells` points at — 8 bytes for
the errno cell (a C `int`, read through one byte by the runtime) plus the
GLOBALS BLOCK the runtime addresses through `rt_glob_addr`.

`globBlockWords` is 8211 because that is the runtime's own layout, not a number
chosen here: `Rt.intTab` lazily publishes the intern table at GLOBALS words
8208/8209/8210 (`wload(glob, 8208)` — a WORD offset), and the string-stream
registry uses words 14/15.  The block is zero at boot (wasm memory starts
zeroed), which is exactly the state those seats expect: a zero intern-table
pointer means "malloc it", a zero stream count means "none registered".

V2/J4 (F1): THE BLOCK IS 8-BYTE WORDED AT BOTH LAYOUTS, AND THAT IS NOT AN
OVERSIGHT.  Every seat in the runtime's globals text is a `wload`/`wstore`, and
those are MACHINE words: `Mid.Qbe.Lower.wordAddr` strides 8 whatever the width
(`unitAddr` is the value-unit one), so `wload(glob, 8208)` names byte 65664 at
w32 exactly as it does at w64, and the QBE lane's own block is `z 65664` at both
widths.  Sizing this block in `layout.wordBytes` would put the intern table past
its end and into the arena — the "seat 2 read words 8208..8210 past the emitted
block" corruption `Mid.RtGc`'s note records, reintroduced at w32.
-}
hostCellsBytes : Int
hostCellsBytes =
    8 + globBlockWords * 8


globBlockWords : Int
globBlockWords =
    8211


{-| V2/J4 (F1): THE DATA SYMBOL'S WASM ADDRESS, or `Nothing` when this module
has no such symbol.  `Mid.RtGc.globDataSym` ("rt_glob") is the ONE name the
word arm's runtime text spells as a `rawsym` that is NOT a function: the QBE
lane resolves it as a `.bss` block and hands out its address through
`rt_glob_addr`.  Here the twin is the FIXED CELL BLOCK's globals half, which
starts after the 8-byte errno cell — the very `fx.cells + 8` that the JS host's
`rt_glob_addr` answers (`Js/Emit.elm`'s `$hostCells() + 8n`), so the two
spellings of the seat name one address.

GATED ON `word32` ON PURPOSE: at the val layout no runtime text spells this
name (the census lives in `QBE_WORDVAL-ONLY` regions), so answering an address
there would hand out a pointer to a cell block the emitter did not reserve.
-}
globDataAddress : String -> Fx -> Maybe Int
globDataAddress sym fx =
    if fx.word32 && sym == RtGc.globDataSym then
        Just (fx.cells + 8)

    else
        Nothing


alignUp : Int -> Int
alignUp n =
    ((n + 7) // 8) * 8


{-| The data segment's layout: every `rawstr` in the picked defuns, NUL-
terminated, content-keyed (the SAME string is one segment, the QBE lane's
`freshData` dedup) and placed back to back from `staticBase` in
FIRST-ENCOUNTER order — a caller's order, never a `Dict`'s.
-}
layoutStatics : List Defun -> List ( String, Int, List Int )
layoutStatics defuns =
    layoutStaticsGo staticBase [] (List.concatMap (\d -> collectStatics d.value) defuns)


layoutStaticsGo : Int -> List String -> List String -> List ( String, Int, List Int )
layoutStaticsGo addr seen strings =
    case strings of
        [] ->
            []

        s :: rest ->
            if List.member s seen then
                layoutStaticsGo addr seen rest

            else
                let
                    bs =
                        Bin.utf8Bytes s ++ [ 0 ]

                    here =
                        alignUp addr
                in
                ( s, here, bs ) :: layoutStaticsGo (here + List.length bs) (s :: seen) rest


collectStatics : Exp -> List String
collectStatics exp =
    case exp of
        Lit (LString s) ->
            [ s ]

        Lit (LSymbol s) ->
            [ s ]

        Lit _ ->
            []

        Var _ ->
            []

        GRef _ ->
            []

        StreamRef _ ->
            []

        Lam l ->
            collectStatics l.body

        NoTail inner ->
            collectStatics inner

        App app ->
            collectStatics app.fn ++ List.concatMap collectStatics app.args

        PrimApp app ->
            List.concatMap collectStatics app.args

        Let block ->
            List.concatMap collectStatics (letValues block.binders) ++ collectStatics block.body

        Case branch ->
            collectStatics branch.scrutinee
                ++ List.concatMap (\a -> collectStatics a.body) branch.alts

        Con con ->
            List.concatMap collectStatics con.args

        Tup es ->
            List.concatMap collectStatics es

        RecordLit setters ->
            List.concatMap (\p -> collectStatics (Tuple.second p)) setters

        RecordGet rec _ ->
            collectStatics rec

        RecordUpdate update ->
            collectStatics update.base
                ++ List.concatMap (\p -> collectStatics (Tuple.second p)) update.updates

        ListLit es ->
            List.concatMap collectStatics es

        If block ->
            collectStatics block.cond ++ collectStatics block.thenBranch ++ collectStatics block.elseBranch

        ShortAnd block ->
            collectStatics block.left ++ collectStatics block.right

        ShortOr block ->
            collectStatics block.left ++ collectStatics block.right

        NotEqual block ->
            collectStatics block.left ++ collectStatics block.right

        Loop block ->
            collectStatics block.cond ++ collectStatics block.body

        Break ->
            []

        Continue ->
            []

        Unsafe node ->
            collectStaticsUnsafe node


collectStaticsUnsafe : UnsafeNode -> List String
collectStaticsUnsafe node =
    case node of
        RawCStr s ->
            [ s ]

        RawCall r ->
            List.concatMap collectStatics r.args

        RawCallRaw r ->
            List.concatMap collectStatics r.args

        RawCmp r ->
            collectStatics r.a ++ collectStatics r.b

        RawMkValue mk ->
            List.concatMap collectStatics mk.words

        RawMkNumAssert a ->
            collectStatics a.word

        RawTagIs r ->
            collectStatics r.value

        RawPayload r ->
            collectStatics r.value

        RawPayload32 r ->
            collectStatics r.value

        RawVecBody body ->
            collectStatics body.value

        RawVecLoad r ->
            collectStatics r.vec ++ collectStatics r.index

        RawVecLen r ->
            collectStatics r.value

        RawStrByte r ->
            collectStatics r.str ++ collectStatics r.index

        RawByteLoad r ->
            collectStatics r.ptr ++ collectStatics r.index

        RawByteStore r ->
            collectStatics r.ptr ++ collectStatics r.index ++ collectStatics r.value

        RawBin r ->
            collectStatics r.a ++ collectStatics r.b

        RawWordLoad r ->
            collectStatics r.ptr ++ collectStatics r.index

        RawWordStore r ->
            collectStatics r.ptr ++ collectStatics r.index ++ collectStatics r.value

        RawAllocRaw e ->
            collectStatics e

        RawAllocVector e ->
            collectStatics e

        RawLoadFlt e ->
            collectStatics e

        RawIToF e ->
            collectStatics e

        RawTagOf e ->
            collectStatics e

        RawUn r ->
            collectStatics r.v

        RawFltBin r ->
            collectStatics r.a ++ collectStatics r.b

        RawFltCmp r ->
            collectStatics r.a ++ collectStatics r.b

        RawVecAddr r ->
            collectStatics r.vec ++ collectStatics r.index

        RawVecStore r ->
            collectStatics r.vec ++ collectStatics r.index ++ collectStatics r.value

        RawCallAgg r ->
            collectStatics r.fn ++ List.concatMap collectStatics r.args

        RawTailCall r ->
            List.concatMap collectStatics r.args

        RawCallExtern r ->
            List.concatMap collectStatics r.args

        RawMemLoad r ->
            collectStatics r.ptr

        RawMemStore r ->
            collectStatics r.ptr ++ collectStatics r.value

        WithRoots r ->
            collectStatics r.body

        RawAllocN _ ->
            []

        RawDataAddr _ ->
            []

        RawSym _ ->
            []


memoryExport : Bytes
memoryExport =
    Bin.utf8 "memory" ++ [ 0x02 ] ++ Bin.u32 0


{-| A function type: 0x60, then the parameter types, then the result types.
Every parameter is i64; the result is i64 for every function except `__reset`
(arity 0, no result), which is the ONE void seat in the boundary surface.
-}
funcType : Int -> Int -> Bytes
funcType arity results =
    [ 0x60 ]
        ++ Bin.vec (List.repeat arity [ 0x7E ])
        ++ Bin.vec (List.repeat results [ 0x7E ])


lookup : Dict String Defun -> String -> Result String Defun
lookup defuns key =
    case Dict.get key defuns of
        Just defun ->
            Ok defun

        Nothing ->
            Err ("wasm: unknown global referenced: " ++ key)


-- ============================ IMPORTS ============================
-- §2 D3(ii): the rawcall seats are wasm IMPORTS the generated JS host provides
-- over node.  The list is built from the CALLS a module actually makes (first
-- encounter in tree order, deduplicated), so a module that calls nothing
-- imports nothing — an unused import would be a seat the host must supply for
-- no reason, and a missing one is a link error.


{-| `(symbol, arity)` for every `RawCallRaw` in the picked defuns.  A symbol
reached at two DIFFERENT arities is refused by `importArityOk` (one import has
one type).

W8d: a defun whose BODY this emitter replaces (`synthesizedKeys`) contributes
NO imports, for the same reason `Mid.WasmModule`'s seed walk takes no call edges
from it — the emitted body calls only the boundary's bump heap.  MEASURED:
without this, seeding `Rt.collect` declares `clock_gettime` (its tree's own
timing rawcall) and the module fails to INSTANTIATE with a seat the host does
not provide, while the emitted body never calls it.
-}
collectImports : List Defun -> List ( String, Int )
collectImports defuns =
    dedupePairs
        (List.concatMap
            (\d ->
                if List.member d.key synthesizedKeys then
                    []

                else
                    collectIn d.value
            )
            defuns
        )


dedupePairs : List ( String, Int ) -> List ( String, Int )
dedupePairs pairs =
    dedupePairsGo [] pairs


dedupePairsGo : List String -> List ( String, Int ) -> List ( String, Int )
dedupePairsGo seen pairs =
    case pairs of
        [] ->
            []

        ( s, a ) :: rest ->
            if List.member s seen then
                dedupePairsGo seen rest

            else
                ( s, a ) :: dedupePairsGo (s :: seen) rest


collectIn : Exp -> List ( String, Int )
collectIn exp =
    case exp of
        Lit _ ->
            []

        Var _ ->
            []

        GRef _ ->
            []

        StreamRef _ ->
            []

        Lam l ->
            collectIn l.body

        NoTail inner ->
            collectIn inner

        App app ->
            collectIn app.fn ++ List.concatMap collectIn app.args

        PrimApp app ->
            List.concatMap collectIn app.args

        Let block ->
            List.concatMap collectIn (letValues block.binders) ++ collectIn block.body

        Case branch ->
            collectIn branch.scrutinee
                ++ List.concatMap (\a -> collectIn a.body) branch.alts

        Con con ->
            List.concatMap collectIn con.args

        Tup es ->
            List.concatMap collectIn es

        RecordLit setters ->
            List.concatMap (\p -> collectIn (Tuple.second p)) setters

        RecordGet rec _ ->
            collectIn rec

        RecordUpdate update ->
            collectIn update.base
                ++ List.concatMap (\p -> collectIn (Tuple.second p)) update.updates

        ListLit es ->
            List.concatMap collectIn es

        If block ->
            collectIn block.cond ++ collectIn block.thenBranch ++ collectIn block.elseBranch

        ShortAnd block ->
            collectIn block.left ++ collectIn block.right

        ShortOr block ->
            collectIn block.left ++ collectIn block.right

        NotEqual block ->
            collectIn block.left ++ collectIn block.right

        Loop block ->
            collectIn block.cond ++ collectIn block.body

        Break ->
            []

        Continue ->
            []

        Unsafe node ->
            collectUnsafe node


collectUnsafe : UnsafeNode -> List ( String, Int )
collectUnsafe node =
    case node of
        RawCallRaw { sym, args } ->
            ( sym, List.length args ) :: List.concatMap collectIn args

        RawCallExtern r ->
            -- W8f: `fork` is INTERCEPTED (the `RawCallExtern` arm emits
            -- `__osier_spawn`), so it contributes no import of its own — the
            -- seat is unconditional in the boundary list, and a declared `fork`
            -- would be a seat the host supplies for nothing.
            if r.sym == "fork" then
                List.concatMap collectIn r.args

            else
                ( r.sym, List.length r.args ) :: List.concatMap collectIn r.args

        RawCall r ->
            List.concatMap collectIn r.args

        RawCallAgg r ->
            collectIn r.fn ++ List.concatMap collectIn r.args

        RawTailCall r ->
            List.concatMap collectIn r.args

        RawCmp r ->
            collectIn r.a ++ collectIn r.b

        RawMkValue mk ->
            List.concatMap collectIn mk.words

        RawMkNumAssert a ->
            collectIn a.word

        RawTagIs r ->
            collectIn r.value

        RawTagOf e ->
            collectIn e

        RawPayload r ->
            collectIn r.value

        RawPayload32 r ->
            collectIn r.value

        RawVecBody body ->
            collectIn body.value

        RawVecLoad r ->
            collectIn r.vec ++ collectIn r.index

        RawVecAddr r ->
            collectIn r.vec ++ collectIn r.index

        RawVecStore r ->
            collectIn r.vec ++ collectIn r.index ++ collectIn r.value

        RawVecLen r ->
            collectIn r.value

        RawStrByte r ->
            collectIn r.str ++ collectIn r.index

        WithRoots r ->
            collectIn r.body

        RawBin r ->
            collectIn r.a ++ collectIn r.b

        RawUn r ->
            collectIn r.v

        RawFltBin r ->
            collectIn r.a ++ collectIn r.b

        RawFltCmp r ->
            collectIn r.a ++ collectIn r.b

        RawWordLoad r ->
            collectIn r.ptr ++ collectIn r.index

        RawWordStore r ->
            collectIn r.ptr ++ collectIn r.index ++ collectIn r.value

        RawByteLoad r ->
            collectIn r.ptr ++ collectIn r.index

        RawByteStore r ->
            collectIn r.ptr ++ collectIn r.index ++ collectIn r.value

        RawMemLoad r ->
            collectIn r.ptr

        RawMemStore r ->
            collectIn r.ptr ++ collectIn r.value

        RawAllocRaw e ->
            collectIn e

        RawAllocVector e ->
            collectIn e

        RawLoadFlt e ->
            collectIn e

        RawIToF e ->
            collectIn e

        RawAllocN _ ->
            []

        RawDataAddr _ ->
            []

        RawCStr _ ->
            []

        RawSym _ ->
            []


{-| Every import must have ONE arity: two call sites at different arities for
one symbol would need two types and one import table row cannot carry both.
The check is a named refusal rather than a silently-picked arity.
-}
checkImports : List ( String, Int ) -> Result String ()
checkImports pairs =
    case pairs of
        [] ->
            Ok ()

        ( sym, _ ) :: rest ->
            let
                arities =
                    distinct (List.map Tuple.second (List.filter (\( s, _ ) -> s == sym) pairs))
            in
            if List.length arities <= 1 then
                checkImports rest

            else
                Err
                    ("wasm: the import "
                        ++ sym
                        ++ " is called at two different arities "
                        ++ ByteString.join "/" (List.map ByteString.fromInt arities)
                        ++ " — one wasm import has one type"
                    )


-- ============================ THE BOUNDARY HELPERS ============================
-- Hand-written wasm, one function per entry of `boundaryHelpers`, in that
-- order: `__alloc` first (every other helper calls it) and the exported
-- marshalling surface after.  All parameters and results are i64; a cell
-- pointer is an i64 holding an i32 address.
--
-- WHY THEY ARE NOT `Mid.Ir` TREES: they are the ABI itself — the boundary's
-- caller-side convention — not program code.  A tree would have to name
-- `RawAllocN`, `RawMemStore` and the payload widths anyway, and would then be
-- indistinguishable from a defun the program could reach.  The names all begin
-- with `__` and no `Mid.Ir` key can (`Rt.*` and source module keys).


boundaryHelpers : List String
boundaryHelpers =
    [ "__alloc"
    , "__allocVector"
    , "__boot"
    , "__box_int"
    , "__box_bool"
    , "__box_float"
    , "__box_nil"
    , "__box_lambda"
    , "__box_string"
    , "__box_symbol"
    , "__box_cons"
    , "__box_vector"
    , "__vec_get"
    , "__unbox_tag"
    , "__unbox_int"
    , "__unbox_float"
    , "__unbox_bool"
    , "__unbox_data"
    , "__unbox_len"
    , "__unbox_lambda"
    , "__box_stream"
    , "__malloc"
    , "__reset"
    , -- GC U1: the managed allocator and the four layout readers the
      -- `OSIER_JS_HEAPCHECK` diagnostic walks the heap with.  They are
      -- APPENDED, so no existing helper's index moves (a helper's index is
      -- positional: `fx.alloc` is the first one).
      "__allocK"
    , "__gc_base"
    , "__gc_cursor"
    , "__c_base"
    , "__c_cursor"
    , -- GC U3: the FRAME REGION's bounds, so the host (which owns the JS-side
      -- frames, one per active JS function) can bump inside the range U1
      -- reserved for it without duplicating a number the layout computes.
      "__fr_base"
    , "__fr_end"
    ]


{-| THE 4-BYTE WORD'S MARSHALLING SURFACE (VAL-REMOVAL V2/J4) — the
`__box_*`/`__unbox_*` twins for `word32Layout`, or `Nothing` when this name is
not word-shaped (the heap seats, `__boot`).  NOTHING in this surface traps any
more: the two closure helpers were the last fail-closed seats and W32 P3 ported
them (see their bodies for the measured layout).

THE ABI, stated once.  At w32 a Value IS one 32-bit word — `payload << tagBits`
for a fixnum, `body + heapPtrTag` for a heap object — and the module's i64
parameters carry it sign-extended (this emitter's "a cell pointer is an i64
holding an i32 address").  So:

  * `__box_int` is the IDENTITY of the word (a fixnum is its own box), and the
    host is what builds the word (`Js.Emit`'s `$mkfixnum`);
  * `__box_bool` writes the instance's TWO immediates (`tagTrue`/`tagFalse`),
    which is why `booleanSplit` makes it a compare rather than a payload bit;
  * every HEAP box needs the runtime's GC HEADER, which a val cell does not have:
    the 2-word header sits BEFORE the body and its KIND CODE
    (`kind << heapKindShift`) is what a word-arm tag test reads.  The scan bit
    is DERIVED from the code (`RtLayout.heapKindScanned`, as `Rt.kindHdr` does)
    and the CLASS field is written 0 — no collector runs in this module (its
    `Rt.collect` is the synthesized bump-nil body), so nothing reads a class.

THE KIND CODE IS THE VALTAG INTEGER, NOT THE INSTANCE'S TAG FIELD — and that is
the one way this file can be got wrong silently: at `word32Layout` the tag
FIELDS are the low-3-bit word tags (`tagCons`/`tagVector`/`tagString`/... are all
1, `heapPtrTag`), so a header written from `l.tagCons` would say "code 1" for
every object.  The header's bits 24..27 are the `RtLayout` MODULE-level constants
(the ValTag integers: cons 4, vector 10, float 12, stream 11, string 1, symbol
2) — the same numbers `runtime.mid`'s KIND-CONTRACT block lists and
`heapKindScanned` takes.  MEASURED (the probe): every box read back kind 1 until
the constants were the module-level ones.

WHAT A BODY WORD IS, per code, is the runtime's own layout (RtLayout's "WHERE A
WORD-ARM STRING KEEPS ITS LENGTH" and the string/closure seats): a string is
`[byte pointer, length]`, a cons/vector is `count` Value words, a float is the
f64's 8 bytes at body unit 0, a stream is `[fd, flags]`.

THE CLOSURE SEATS ARE PORTED (W32 P3).  A w32 closure body is
`[desc, arity<<tagBits, handle+1, cnt<<tagBits]` — the runtime's own four words
with a host marker where a code pointer goes — and BOTH ends of the dispatchers
check that marker (`rt_callN` and the two-range `rt_call2r`), because a value
built by `__box_lambda` reaches the runtime through `Rt.applyGo`, not only
through `Rt.apply-at`.  A trap here would be loud; a val-shaped read would be a
silent wrong number, which is why the layout was measured before it was written.
-}
wordHelperFunc : Fx -> String -> Maybe Helper
wordHelperFunc fx name =
    let
        l =
            fx.layout

        -- GC U1: the managed allocator's index — EVERY cell this surface
        -- builds goes through it, including the closure descriptor block (which
        -- holds no Value, so it is allocated with the RAW kind word 0: a
        -- class'd block the walk steps over, which nothing scans).
        allocKIdx =
            Maybe.withDefault 0 (Dict.get "__allocK" fx.helpers)

        headerBytes =
            2 * l.wordBytes

        -- The header word's KIND PART — `scan * 2 + code * 2^heapKindShift`,
        -- the bits `__allocK` cannot derive from the size.  `hdr` is the same
        -- number as an emitted constant (its remaining readers are the val
        -- arm's cell writers).
        hdrInt kind =
            (if RtLayout.heapKindScanned kind then 2 else 0) + kind * (2 ^ l.heapKindShift)

        -- THE UNTAGGED BODY ADDRESS (`w & untagMask`) — defined before its
        -- readers because the self-host front end (this file is in
        -- `selfhost/manifest.json`) does not resolve a FORWARD reference in a
        -- `let` (MEASURED: `--emit-check` answered "type error ... unknown name:
        -- bodyOf" when this binding sat below `kindOfBody`).
        bodyOf =
            w32 (lget 0) ++ i32s (0 - (l.tagMask + 1)) ++ [ 0x71 ]

        -- GC U1: A SLOT HOLDS A BODY, NOT A BLOCK.  `__allocK` answers the
        -- address two words PAST the collector's header and writes the header
        -- itself (class + kind + scan bit + count), so these three derive from
        -- the body: the tag is `body | heapPtrTag`, unit i is `body + i*word`,
        -- and there is no header or count word to store here at all.
        tagged slot =
            lget slot ++ i64c 1 ++ [ 0x84 ]

        unit slot i =
            off (lget slot) (l.wordBytes * i)

        -- The header word's KIND CODE, `(hdr >> heapKindShift) & heapKindMask`,
        -- read at `body + heapHeaderOffset`.
        kindOfBody =
            bodyOf
                ++ i32s (0 - headerBytes)
                ++ [ 0x6A, 0x28, 0x02, 0x00 ]
                ++ i32c l.heapKindShift
                ++ [ 0x76 ]
                ++ i32c l.heapKindMask
                ++ [ 0x71 ]

        cell kind units words arity =
            Just
                { name = name
                , arity = arity
                , results = 1
                , body =
                    localGroups [ 1 ]
                        -- GC U3: THE OPERANDS ARE WASM LOCALS until the body is
                        -- written, and `__allocK` can collect in between, so
                        -- they are staged where the marker can walk them FIRST.
                        ++ List.concat (List.indexedMap (\i w -> stagingSlot fx.frameBase i w) words)
                        ++ i64c (hdrInt kind)
                        ++ i64c (units * l.wordBytes)
                        ++ callIdx allocKIdx
                        ++ lset 2
                        ++ List.concat (List.indexedMap (\i w -> store32 (unit 2 i) w) words)
                        ++ tagged 2
                        ++ [ 0x0B ]
                }

        unary body =
            Just { name = name, arity = 1, results = 1, body = localGroups [] ++ body ++ [ 0x0B ] }
    in
    case name of
        "__box_int" ->
            -- THE WORD IS THE BOX: `$boxedInt` hands `n * 2^tagBits`.
            unary (lget 0)

        "__box_bool" ->
            -- `tagTrue + (flag == 0)` — the boolean WRITE's own arithmetic
            -- (RtLayout's `booleanSplit`: the two immediates are adjacent).
            unary (w32 (lget 0) ++ [ 0x45 ] ++ i32c l.tagTrue ++ [ 0x6A, 0xAC ])

        "__box_nil" ->
            Just { name = name, arity = 0, results = 1, body = localGroups [] ++ i64c l.tagNil ++ [ 0x0B ] }

        "__box_float" ->
            -- Locals: 1 = block (arity 1, so the first local is index 1).  The
            -- double's 8 bytes ARE body units 0..1, so one i64 store covers
            -- both (alignment is a hint, never a trap).
            Just
                { name = name
                , arity = 1
                , results = 1
                , body =
                    localGroups [ 1 ]
                        ++ i64c (hdrInt RtLayout.tagFloat)
                        ++ i64c (2 * l.wordBytes)
                        ++ callIdx allocKIdx
                        ++ lset 1
                        ++ store64 (unit 1 0) (lget 0)
                        ++ tagged 1
                        ++ [ 0x0B ]
                }

        "__box_string" ->
            cell RtLayout.tagString 2 [ w32 (lget 0), w32 (lget 1) ] 2

        "__box_symbol" ->
            cell RtLayout.tagSymbol 2 [ w32 (lget 0), w32 (lget 1) ] 2

        "__box_cons" ->
            cell RtLayout.tagCons 2 [ w32 (lget 0), w32 (lget 1) ] 2

        "__box_stream" ->
            cell RtLayout.tagStream 2 [ w32 (lget 0), w32 (lget 1) ] 2

        "__box_vector" ->
            -- `__box_vector(n, args)`: the host STAGES the n element words (the
            -- same array `__box_vector` takes at the val arm), so the body is
            -- one `memory.copy` of `n` words.  Locals: 2 = block, 3 = i (used
            -- by the dynamic size only through the stack).
            Just
                { name = name
                , arity = 2
                , results = 1
                , body =
                    localGroups [ 1 ]
                        ++ i64c (hdrInt RtLayout.tagVector)
                        ++ lget 0
                        ++ i64c l.wordBytes
                        ++ [ 0x7E ]
                        ++ callIdx allocKIdx
                        ++ lset 2
                        ++ w32 (lget 2)
                        ++ w32 (lget 1)
                        ++ w32 (lget 0)
                        ++ i32c l.wordBytes
                        ++ [ 0x6C ]
                        ++ [ 0xFC, 0x0A, 0x00, 0x00 ]
                        ++ tagged 2
                        ++ [ 0x0B ]
                }

        "__box_lambda" ->
            -- GC U6: THE SCANNED CAPTURE BLOCK.  The host closure's cell is a
            -- SCANNED block in the runtime's own closure shape, and a closure's
            -- captured heap words are FOLDED INTO IT — so a live cell roots its
            -- captures, and the captures die with the cell.  (w741 had to clear
            -- the scan bit: the cell's body was a raw descriptor.  This unit
            -- makes every walked word a legal Value instead, so the block is
            -- declared scanned by its kind code and the emitter no longer
            -- touches a header `__allocK` wrote.)
            --
            --     cell : code 6, SCANNED, count = 4 + cnt value words
            --            [ desc, arity*8, handle+1, 0, capture 0 … capture cnt-1 ]
            --     desc : the last 24 bytes of the SAME block, address
            --            body + (4 + cnt) * wordBytes (the
            --            `descTotalBytes`/`descArityOffset` ABI)
            --
            -- WHY EACH WALKED WORD IS LEGAL (`Rt.kindHdr`'s scan set / the
            -- "a scanned body holds only legal values" invariant in
            -- runtime-float.mid):
            --   * body 0 is the DESCRIPTOR ADDRESS, 8-aligned, so its low three
            --     bits are 0 and the marker reads it as a FIXNUM and ignores it
            --     (its reader is `Rt.applyGo`'s `payload(f,0)` -> `wload(code,0)`,
            --     the negative host marker both dispatchers test);
            --   * body 1 is the REMAINING ARITY AS A FIXNUM (`arity << tagBits`);
            --     every reader divides by 8 (`payload32(f,1) / 8`);
            --   * body 2 is the HANDLE TAGGED (`handle + 1`), and `$fnIdOf`
            --     SKIPS every id ≡ 6 (mod 8), so this word is never ≡ 7 — the
            --     runtime's reserved "dead body" tag, which `Rt.gcMarkValue`
            --     dies on by name (w741 MEASURED it on `setops`).  Any other
            --     residue reads as tag 1 with a tiny, out-of-heap value, which
            --     `Rt.gcMarkPtr`'s range test ignores;
            --   * body 3 is the capture count, kept 0: `Rt.applyPartGo` reads
            --     `payload32(f,3) / 8` as the cell's env length and a JS closure
            --     is always SATURATED (`rem == arity`), so a non-zero count here
            --     would make the partial arm copy `cnt` garbage words out of the
            --     handle.  The WALK does not read this word — it reads the
            --     allocator's count word, which this body rewrites to `4 + cnt`
            --     AFTER the allocation (the class, and therefore the physical
            --     size, is already the allocator's and is bigger: the descriptor
            --     sits past the walked range but inside the block);
            --   * bodies 4..4+cnt-1 are the CAPTURES — tagged heap words, i.e.
            --     exactly what roots them.
            let
                -- (4 + cnt) * wordBytes + descTotalBytes, the byte size
                -- `allocKBody` turns into the allocator's class
                bodyBytes =
                    lget 2 ++ i64c 4 ++ [ 0x7C ] ++ i64c l.wordBytes ++ [ 0x7E ]
                        ++ i64c RtLayout.descTotalBytes
                        ++ [ 0x7C ]

                -- body + (4 + cnt) * wordBytes — where the descriptor lives
                descAt =
                    lget 3
                        ++ i64c (4 * l.wordBytes)
                        ++ [ 0x7C ]
                        ++ lget 2
                        ++ i64c l.wordBytes
                        ++ [ 0x7E, 0x7C ]
            in
            Just
                { name = name
                , arity = 3
                , results = 1
                , body =
                    -- Locals: 3 = the body.  Nothing is live across the single
                    -- allocation except the three RAW arguments (a handle, an
                    -- arity and a count — integers, not heap words), so no
                    -- staging slot; the host writes the capture words after the
                    -- call returns, and it cannot collect (host stores only).
                    localGroups [ 1 ]
                        ++ i64c (RtLayout.tagLambda * (2 ^ l.heapKindShift))
                        ++ bodyBytes
                        ++ callIdx allocKIdx
                        ++ lset 3
                        -- body 0 = the descriptor, at the block's own tail
                        ++ store32 (unit 3 0) (w32 descAt)
                        ++ store32 (unit 3 1) (w32 (lget 1) ++ i32c (2 ^ l.tagBits) ++ [ 0x6C ])
                        ++ store32 (unit 3 2) (w32 (lget 0) ++ i32c 1 ++ [ 0x6A ])
                        ++ store32 (unit 3 3) (i32c 0)
                        -- F2-PROPER: THE CODE WORD IS `0 - cell`, NOT THE CONSTANT
                        -- `hostCodeMarker`.  Both dispatchers hand the JS half the
                        -- code word (not the handle) so the host can read the
                        -- closure's captures out of the very cell that was
                        -- applied, and the desc address is known RIGHT HERE
                        -- (descAt = body + (4+cnt)*word) — the cell word is
                        -- `tagged 3`.  It stays NEGATIVE (a cell address is a
                        -- positive 8-aligned body), so `rt_callN`/`rt_call2r`'s
                        -- `fn < 0` host test, `Rt.apply-at`'s and `Rt.applyGo`'s
                        -- `wload(code, 0)` handoff, and the probe's sign pin are
                        -- all unchanged.
                        ++ store64 descAt (i64c 0 ++ tagged 3 ++ [ 0x7D ])
                        ++ store64 (off descAt RtLayout.descArityOffset) (lget 1)
                        ++ store64 (off descAt RtLayout.descCacheOffset) (i64c 0)
                        -- THE COUNT WORD: the allocator wrote the block's own
                        -- value-word size there (it sizes the class); the walk
                        -- must read only the words that are Values, so it is
                        -- rewritten to `4 + cnt`.
                        ++ store32
                            (off (lget 3) (0 - l.wordBytes))
                            (w32 (lget 2) ++ i32c 4 ++ [ 0x6A ])
                        ++ tagged 3
                        ++ [ 0x0B ]
                }

        "__unbox_lambda" ->
            -- W32 P3: THE HANDLE BACK OUT — body word 2 minus the tag its writer
            -- put there (`__box_lambda`), the inverse of `Rt.applyGo`'s
            -- `payload(f, 2) - 1`.  `$unboxVal`'s tag-6 arm indexes the host's
            -- `$fnTab` with the answer, so a cell that returns to the host still
            -- names the SAME JS function.
            unary
                (bodyOf
                    ++ i32s (l.payloadBase + 2 * l.wordBytes)
                    ++ [ 0x6A, 0x28, 0x02, 0x00 ]
                    ++ i32c 1
                    ++ [ 0x6B, 0xAC ]
                )

        "__vec_get" ->
            Just
                { name = name
                , arity = 2
                , results = 1
                , body =
                    localGroups []
                        ++ bodyOf
                        ++ w32 (lget 1)
                        ++ i32c l.wordBytes
                        ++ [ 0x6C, 0x6A, 0x28, 0x02, 0x00, 0xAC, 0x0B ]
                }

        "__unbox_tag" ->
            unary (w32 (lget 0) ++ i32c l.tagMask ++ [ 0x71, 0xAC ])

        "__unbox_bool" ->
            unary (w32 (lget 0) ++ i32c l.tagTrue ++ [ 0x46, 0xAC ])

        "__unbox_int" ->
            -- A NUMBER HAS TWO WORD ENCODINGS (RtLayout's AREA 4): the `...000`
            -- fixnum is `word >> tagBits`, a boxed (code-13) one carries the raw
            -- i32 in body unit 0.
            unary
                (w32 (lget 0)
                    ++ i32c l.tagMask
                    ++ [ 0x71, 0x45 ]
                    ++ ifShape
                        (w32 (lget 0) ++ i32c l.tagBits ++ [ 0x75, 0xAC ])
                        (bodyOf ++ [ 0x28, 0x02, 0x00, 0xAC ])
                )

        "__unbox_float" ->
            -- The f64's bits: an i64.load AT the body address (the address is
            -- the 4-byte word, so no wrap is needed — unlike `load64`, whose
            -- argument is an i64).
            unary (bodyOf ++ [ 0x29, 0x03, 0x00 ])

        "__unbox_data" ->
            unary (bodyOf ++ [ 0x28, 0x02, 0x00, 0xAC ])

        "__unbox_len" ->
            -- TWO SHAPES, and the KIND decides (this node is what `$unboxVal`
            -- asks for a string or a vector): a VECTOR's length is the header's
            -- count word (`body + heapHeaderOffset + wordBytes`, `wordVecLen`'s
            -- own address — body unit 1 is element 1), while a STRING's byte
            -- length is body unit 1 (`allocRaw`'s shape).  A record shares the
            -- vector's shape.
            unary
                (kindOfBody
                    ++ i32c RtLayout.tagVector
                    ++ [ 0x46 ]
                    ++ kindOfBody
                    ++ i32c RtLayout.tagRecord
                    ++ [ 0x46, 0x72 ]
                    ++ ifShape
                        (bodyOf
                            ++ i32s (l.wordBytes - headerBytes)
                            ++ [ 0x6A, 0x28, 0x02, 0x00, 0xAC ]
                        )
                        (bodyOf ++ i32c l.wordBytes ++ [ 0x6A, 0x28, 0x02, 0x00, 0xAC ])
                )

        _ ->
            Nothing


{-| One helper: its name, parameter count, result count and CODE BODY (local
declarations, code, end).
-}
helperFunc : Fx -> String -> Result String Helper
helperFunc fx name =
    let
        cell =
            cellOf fx.layout

        allocCall =
            case fx.alloc of
                Just i ->
                    Ok (callIdx i)

                Nothing ->
                    Err "wasm: the boundary helpers need the heap (this module was emitted without it)"
    in
    case wordHelperFunc fx name of
        Just helper ->
            -- VAL-REMOVAL V2/J4: THE 4-BYTE WORD'S BOUNDARY ABI.  At
            -- `word32Layout` a Value IS one 32-bit word (`payload << 3` for a
            -- fixnum, `body | 1` for a heap object), so this marshalling
            -- surface is a different set of instructions: the val bodies below
            -- would allocate 4 bytes and `store64` a cell's tag+payload into
            -- them.  The branch is keyed on `fx.word32`, so a val artifact's
            -- bytes are untouched by construction.
            Ok helper

        Nothing ->
            helperFuncVal fx cell allocCall name


{-| The helper bodies this emitter has always had, unchanged: the val arm's
cell marshalling.  Every name `wordHelperFunc` answers `Nothing` for (the heap
seats, `__boot`, and the two closure seats) lands here at either layout.
-}
helperFuncVal : Fx -> Cell -> Result String Bytes -> String -> Result String Helper
helperFuncVal fx cell allocCall name =
    case name of
        "__alloc" ->
            allocCall
                |> Result.andThen
                    (\_ ->
                        oomIndex fx
                            |> Result.map
                                (\oom ->
                                    { name = name
                                    , arity = 1
                                    , results = 1
                                    , body = localGroups [ 2 ] ++ allocBody oom fx.cHeapEnd ++ [ 0x0B ]
                                    }
                                )
                    )

        "__allocVector" ->
            -- GC U1: the element body is a MANAGED block (a vector body is a
            -- run of Value words the marker must scan, so it is the vector code
            -- and the walk sees one block of `count * 4` bytes, zero-filled).
            case Dict.get "__allocK" fx.helpers of
                Nothing ->
                    Err "wasm: __allocVector needs the managed allocator (__allocK)"

                Just kIdx ->
                    Ok
                        { name = name
                        , arity = 1
                        , results = 1
                        , body =
                            localGroups [ 3 ]
                                ++ allocVectorBody cell
                                    (i64c (wordHdrInt fx RtLayout.tagVector))
                                    (callIdx kIdx)
                                ++ [ 0x0B ]
                        }

        "__boot" ->
            -- THE BOOT ANALOG (plan §2 D4, option A).  The wasm side drives the
            -- run: call the entry through the `__osier_entry` import (the JS
            -- half evaluates the osier entry and boxes its value), then print it
            -- with the RUNTIME's own `Rt.printValue` — lowered from runtime.mid
            -- like any other defun, whose `write` is the host's `env.write`
            -- seat.  Nothing on this path is a JS copy of runtime behaviour.
            --
            -- THE EFFECT-PROGRAM ARM (todo #4b; W8e makes it RUN).  `Rt.main`
            -- asks the RUNTIME's own `Rt.hostIsProgram` and, when the answer is
            -- yes, drives `Rt.hostRun(fptr, modelslot)` and prints
            -- `vecload(modelslot, 0)` — the final model (runtime.mid:9856-9859).
            -- This boot mirrors that EXACTLY: same predicate, same call, same
            -- read of the destination cell, same printer.  The destination is a
            -- 40-byte cell from the bump heap (`__alloc`), because `hostRun`
            -- stores a `:val` into it (`vecstore(outAddr, 0, ...)`).
            --
            -- WHY IT IS A RUNTIME BRANCH, not a compile-time one: the entry's
            -- SHAPE decides (a `Platform.program` returns a
            -- `vector[Program, m0, c0, update]`), and the same predicate is what
            -- keeps this arm from ever disagreeing with the native one about
            -- what a Program is (todo #4b's property).
            --
            -- THE LOOP NEEDS, and where it comes from (W8a-W8f): the
            -- 180-defun reach now LOWERS — the last gap was `RawAllocN` (the
            -- frame block behind `Stat st;`/`HostTs t;`/the loop-carried word
            -- locals), ported in W8e — and the host lane's syscall seats
            -- (clock_gettime, poll, getdents64, fstatat, memset, pipe) are
            -- hosted over node in `Mid.Js.Emit`'s `$wasmEnv`.  The EXEC path's
            -- `fork` is intercepted into `__osier_spawn` (W8f), so an effect
            -- program that execs runs a REAL child; only the unreachable child
            -- arm's own steps (dup2/execvp/_exit) and the process seats
            -- (dup/kill/lseek) still refuse by name.
            let
                entryImport =
                    Dict.get "__osier_entry" fx.imports

                unboxHelper =
                    Dict.get "__unbox_bool" fx.helpers

                -- ONE VALUE WORD, at the selected layout's width: the entry
                -- cell `__boot` fills holds exactly one of them.
                storeWord addr value =
                    if fx.word32 then
                        store32 addr (w32 value)

                    else
                        store64 addr value

                -- ONE VALUE WORD read back, the mirror of `storeWord`.
                loadWord addr =
                    if fx.word32 then
                        load32 addr ++ [ 0xAD ]

                    else
                        load64 addr

                bootBody =
                    Maybe.map5
                        (\entryIdx unboxIdx pvIdx isProgIdx allocIdx ->
                            \runIdx bootIdx installIdx argcIdx argvIdx ->
                                { name = name
                                , arity = 0
                                , results = 1
                                , body =
                                    localGroups [ 3 ]
                                        -- THE BOOT CONTRACT, FIRST (this unit):
                                        -- `Rt.main`'s prologue before its
                                        -- dispatch ladder is `Rt.boot(mknil)`
                                        -- (the values table and the three
                                        -- streams, runtime.mid:10187) and then
                                        -- `Rt.argvInstall(mode, nargs, argv)`
                                        -- (:10239).  Everything else in that
                                        -- prologue is the DRIVER's — the entry
                                        -- lookup in qbe_meta, the ABI-class
                                        -- refusals, the argument staging — and
                                        -- this lane's driver is this boot, so
                                        -- these two seats are what a js
                                        -- artifact was missing: without them
                                        -- `Runtime.argv ()` reaches `Rt.value`
                                        -- with NO values table and answers the
                                        -- MISS path (the interned `*argv*`
                                        -- symbol), and every argv-driven
                                        -- program dies in the list walk.
                                        --
                                        -- `Rt.boot`'s argument is IGNORED (its
                                        -- `dummy` is unreferenced), so the word
                                        -- below is never unmarshalled.
                                        ++ i64c 0
                                        ++ callIdx bootIdx
                                        ++ [ 0x1A ] -- drop Rt.boot's nil answer
                                        -- mode = mknum(1), i.e. AOTRUN_ARGV's
                                        -- arm: the host's argv IS the program's
                                        -- (`Rt.main`'s `entry_nargs` is 0 under
                                        -- that mode — this lane's entry takes
                                        -- no arguments at all).
                                        ++ i64c (2 ^ fx.layout.tagBits)
                                        ++ callIdx argcIdx
                                        ++ i64c fx.layout.tagBits
                                        ++ [ 0x86 ] -- i64.shl: mknum(nargs)
                                        ++ callIdx argvIdx
                                        ++ i64c fx.layout.tagBits
                                        ++ [ 0x86 ] -- i64.shl: mknum(argv)
                                        ++ callIdx installIdx
                                        ++ [ 0x1A ] -- drop Rt.argvInstall's answer
                                        ++ callIdx entryIdx
                                        ++ lset 0
                                        ++ lget 0
                                        ++ callIdx isProgIdx
                                        ++ callIdx unboxIdx
                                        ++ i64c 0
                                        ++ [ 0x52 ] -- i64.ne: a Program entry takes the loop arm
                                        ++ ifShape
                                            (-- Rt.main's two arguments are `mknum(..)`
                                             -- of an ADDRESS, and hostRun reads each
                                             -- with `payload(x, 0)`.  The ENTRY cell
                                             -- holds the entry's value word; the
                                             -- MODEL cell is the destination.  Both
                                             -- cross as fixnums (`<< tagBits`), which
                                             -- is what the frame LEAVES in each cell
                                             -- — so both are allocated before the
                                             -- shift, and the destination is read
                                             -- back by the printer after the run.
                                             -- (`__box_int` CANNOT do this: at the
                                             -- word arm it is the IDENTITY — the word
                                             -- is the box — so handing it an address
                                             -- hands hostRun a raw pointer where it
                                             -- expects a fixnum, and `payload`
                                             -- decodes the address as a number.)
                                             i64c cell.size
                                                ++ callIdx allocIdx
                                                ++ lset 1
                                                ++ i64c cell.size
                                                ++ callIdx allocIdx
                                                ++ lset 2
                                                ++ storeWord (lget 2) (lget 0)
                                                ++ lget 2
                                                ++ i64c fx.layout.tagBits
                                                ++ [ 0x86 ] -- i64.shl: mknum(entry cell)
                                                ++ lget 1
                                                ++ i64c fx.layout.tagBits
                                                ++ [ 0x86 ] -- mknum(model cell)
                                                ++ callIdx runIdx
                                                ++ [ 0x1A ] -- drop hostRun's nil answer
                                                -- THE MODEL IS IN the destination
                                                -- CELL: Rt.main reads it the same
                                                -- way (`vecload(modelslot, 0)`),
                                                -- and printing the ADDRESS would
                                                -- print an untagged word as a
                                                -- number (MEASURED: 9269).
                                                ++ loadWord (lget 1)
                                                ++ callIdx pvIdx
                                            )
                                            (lget 0 ++ callIdx pvIdx)
                                        ++ [ 0x0B ]
                                }
                        )
                        entryImport
                        unboxHelper
                        (Dict.get "Rt.printValue" fx.funcs)
                        (Dict.get "Rt.hostIsProgram" fx.funcs)
                        fx.alloc
                        -- map5, then the rest through andThen: elm/core's Maybe
                        -- stops at map5, and the boot contract's five seats
                        -- (Rt.hostRun, then Rt.boot/Rt.argvInstall, then the
                        -- argv pair) each narrow it by one.
                        |> Maybe.andThen (\mk -> Maybe.map mk (Dict.get "Rt.hostRun" fx.funcs))
                        |> Maybe.andThen
                            (\mk ->
                                Maybe.map2 mk
                                    (Dict.get "Rt.boot" fx.funcs)
                                    (Dict.get "Rt.argvInstall" fx.funcs)
                            )
                        |> Maybe.andThen
                            (\mk ->
                                Maybe.map2 mk
                                    (Dict.get "__osier_argc" fx.imports)
                                    (Dict.get "__osier_argv" fx.imports)
                            )
            in
            case bootBody of
                Just helper ->
                    Ok helper

                Nothing ->
                    Err
                        ("wasm: the boot export needs the __osier_entry, __osier_argc and __osier_argv imports, the __unbox_bool helper, the boundary heap, and the Rt.printValue, Rt.hostIsProgram, Rt.hostRun, Rt.boot and Rt.argvInstall defuns (got "
                            ++ (if Dict.member "__osier_entry" fx.imports then
                                    "the entry import"

                                else
                                    "NO entry import"
                               )
                            ++ ", "
                            ++ (if Dict.member "__unbox_bool" fx.helpers then
                                    "the unbox helper"

                                else
                                    "NO unbox helper"
                               )
                            ++ ", "
                            ++ (if Dict.member "Rt.printValue" fx.funcs then
                                    "the printer"

                                else
                                    "NO printer — the reach did not seed it"
                               )
                            ++ ", "
                            ++ (if Dict.member "Rt.hostIsProgram" fx.funcs then
                                    "the Program predicate"

                                else
                                    "NO Program predicate — the reach did not seed it"
                               )
                            ++ ", "
                            ++ (if Dict.member "Rt.hostRun" fx.funcs then
                                    "the effect loop"

                                else
                                    "NO effect loop — the reach did not seed Rt.hostRun"
                               )
                            ++ ", "
                            ++ (if Dict.member "Rt.boot" fx.funcs then
                                    "the boot"

                                else
                                    "NO boot — the reach did not seed Rt.boot"
                               )
                            ++ ", "
                            ++ (if Dict.member "Rt.argvInstall" fx.funcs then
                                    "the argv installer"

                                else
                                    "NO argv installer — the reach did not seed Rt.argvInstall"
                               )
                            ++ ", "
                            ++ (if Dict.member "__osier_argc" fx.imports && Dict.member "__osier_argv" fx.imports then
                                    "the argv pair"

                                else
                                    "NO argv pair — the host seats are missing"
                               )
                            ++ (case fx.alloc of
                                    Just _ ->
                                        " and the heap"

                                    Nothing ->
                                        " and NO heap — this module was emitted without the boundary helpers"
                               )
                            ++ ")"
                        )

        "__box_int" ->
            allocCall
                |> Result.map (\a -> { name = name, arity = 1, results = 1, body = localGroups [ 1 ] ++ boxCell fx.layout a 1 0 [ lget 0 ] ++ [ 0x0B ] })

        "__box_bool" ->
            allocCall
                |> Result.map (\a -> { name = name, arity = 1, results = 1, body = localGroups [ 1 ] ++ boxCell fx.layout a 1 3 [ lget 0 ] ++ [ 0x0B ] })

        "__box_float" ->
            allocCall
                |> Result.map (\a -> { name = name, arity = 1, results = 1, body = localGroups [ 1 ] ++ boxCell fx.layout a 1 12 [ lget 0 ] ++ [ 0x0B ] })

        "__box_nil" ->
            allocCall
                |> Result.map (\a -> { name = name, arity = 0, results = 1, body = localGroups [ 1 ] ++ boxCell fx.layout a 0 5 [] ++ [ 0x0B ] })

        "__box_lambda" ->
            -- W7d/W8e: a JS closure's cell on the wasm side is the RUNTIME'S OWN
            -- CLOSURE SHAPE, with a host marker where a code pointer goes:
            --
            --     cell  : tag 6, payload [desc, arity, handle, 0]
            --     desc  : [HOST_CODE_MARKER, arity | ncaps<<32, cache]
            --
            -- The marker is what `rt_callN` tests (`fn < 0`): a table slot is
            -- never negative, so a negative code word means "this body lives in
            -- the JS half" and the dispatcher forwards to `__host_call`
            -- (plan §2 D3(iii)'s `__host_call` bridge, which is what makes a
            -- front-end closure APPLICABLE from inside wasm — the effect loop
            -- applies the `Platform.program` update and every continuation the
            -- front end built, and those are JS functions).
            --
            -- WHY THE DESC BLOCK AND NOT JUST A HANDLE: `Rt.apply-at` reads
            -- `wload(desc, 1)` for the ARITY and `wload(desc, 0)` for the code,
            -- and `payload32(cell, 1)` for the remaining arity — the runtime's
            -- own three reads (runtime.mid:12781-12784).  A handle alone leaves
            -- all three reading garbage, which is exactly the trap this unit
            -- hit ("function signature mismatch") before the shape was right.
            -- The remaining arity equals the full arity, so a JS closure is
            -- always SATURATED here (its captures are the JS function's own, so
            -- no wasm-side partial application is representable).
            --
            -- `__unbox_lambda` reads the handle back out of payload word 2, so a
            -- cell that returns to the host still names the SAME JS function.
            allocCall
                |> Result.map
                    (\a ->
                        { name = name
                        , arity = 2
                        , results = 1
                        , body =
                            localGroups [ 2 ]
                                ++ i64c 24
                                ++ a
                                ++ lset 2
                                ++ store64 (lget 2) (i64c hostCodeMarker)
                                ++ store64 (off (lget 2) 8) (lget 1)
                                ++ store64 (off (lget 2) 16) (i64c 0)
                                ++ i64c cell.size
                                ++ a
                                ++ lset 3
                                ++ store32 (lget 3) (i32c fx.layout.tagLambda)
                                ++ store64 (off (lget 3) cell.payload) (lget 2)
                                ++ store64 (off (lget 3) (cell.payload + cell.word)) (lget 1)
                                ++ store64 (off (lget 3) (cell.payload + 2 * cell.word)) (lget 0)
                                ++ store64 (off (lget 3) (cell.payload + 3 * cell.word)) (i64c 0)
                                ++ lget 3
                                ++ [ 0x0B ]
                        }
                    )

        "__box_string" ->
            allocCall
                |> Result.map (\a -> { name = name, arity = 2, results = 1, body = localGroups [ 2 ] ++ boxText fx.layout a 1 ++ [ 0x0B ] })

        "__box_symbol" ->
            allocCall
                |> Result.map (\a -> { name = name, arity = 2, results = 1, body = localGroups [ 2 ] ++ boxText fx.layout a 2 ++ [ 0x0B ] })

        "__box_cons" ->
            allocCall
                |> Result.map (\a -> { name = name, arity = 2, results = 1, body = localGroups [ 2 ] ++ boxCons fx.layout a ++ [ 0x0B ] })

        "__box_vector" ->
            allocCall
                |> Result.map (\a -> { name = name, arity = 2, results = 1, body = localGroups [ 3 ] ++ boxVector fx.layout a ++ [ 0x0B ] })

        "__vec_get" ->
            Ok { name = name, arity = 2, results = 1, body = localGroups [] ++ elemAddr cell (load64 (off (lget 0) cell.payload)) (lget 1) ++ [ 0x0B ] }

        "__unbox_tag" ->
            Ok { name = name, arity = 1, results = 1, body = localGroups [] ++ load32 (lget 0) ++ [ 0xAD, 0x0B ] }

        "__unbox_int" ->
            Ok { name = name, arity = 1, results = 1, body = localGroups [] ++ load64 (off (lget 0) cell.payload) ++ [ 0x0B ] }

        "__unbox_float" ->
            Ok { name = name, arity = 1, results = 1, body = localGroups [] ++ load64 (off (lget 0) cell.payload) ++ [ 0x0B ] }

        "__unbox_bool" ->
            Ok { name = name, arity = 1, results = 1, body = localGroups [] ++ load64 (off (lget 0) cell.payload) ++ [ 0x0B ] }

        "__unbox_data" ->
            Ok { name = name, arity = 1, results = 1, body = localGroups [] ++ load64 (off (lget 0) cell.payload) ++ [ 0x0B ] }

        "__unbox_len" ->
            Ok { name = name, arity = 1, results = 1, body = localGroups [] ++ load64 (off (lget 0) (cell.payload + cell.word)) ++ [ 0x0B ] }

        "__unbox_lambda" ->
            -- W7d/W8e: the CLOSURE HANDLE a tag-6 cell carries.  It lives in
            -- payload word 2 (the runtime's CAPTURES word — see `__box_lambda`
            -- for the cell shape); the host dereferences it in its own table.
            Ok { name = name, arity = 1, results = 1, body = localGroups [] ++ load64 (off (lget 0) (cell.payload + 2 * cell.word)) ++ [ 0x0B ] }

        "__host_cells" ->
            -- W7c: the FIXED CELL BLOCK's base address (see `emitWith`'s note).
            -- Word 0 of it is the 4-byte errno cell; the GLOBALS BLOCK starts at
            -- byte 8, so `rt_glob_addr` is this value plus 8.  A constant, so a
            -- module that does not need the block does not get the helper and
            -- its bytes are unchanged.
            Ok { name = name, arity = 0, results = 1, body = localGroups [] ++ i64c fx.cells ++ [ 0x0B ] }

        "__box_stream" ->
            -- W7c: a STREAM (tag 11) crossing the boundary.  Unlike a cons or a
            -- vector, its payload words are RAW values — `mkval(11, fd, flags)`,
            -- the fd (or the string-stream index) and the packed flags word — so
            -- the box is ONE cell carrying those two words verbatim, and the host
            -- reads them back with `__unbox_data`/`__unbox_len` (the payload-WORD
            -- accessors; `__vec_get` is the vector one and would dereference the
            -- fd).  Nothing on either side dereferences them, so the round trip
            -- is exact.
            --
            -- THE CELL LOCAL IS 2, NOT 1: the two parameters ARE locals 0 and 1,
            -- so a `boxCell` that named local 1 would overwrite the flags word
            -- with the cell pointer (MEASURED: the file arm's flags came back as
            -- the cell address, which is `> 1`, so `read-byte` took the
            -- string-stream arm and halted on a bogus index).
            allocCall
                |> Result.map (\a -> { name = name, arity = 2, results = 1, body = localGroups [ 1 ] ++ boxCell fx.layout a 2 11 [ lget 0, lget 1 ] ++ [ 0x0B ] })

        "__reset" ->
            -- THE W32 BOUNDARY'S RESET IS A NO-OP: THE ARENA IS MONOTONE.
            -- THIS SEAT IS LAYOUT-SHARED: `wordHelperFunc` answers Nothing for
            -- `__reset`, so helperFuncVal — the fall-through BOTH layouts use —
            -- builds it, and a val artifact's export is a no-op too.  Only the
            -- w32 host ever reaches it live: run.js refuses `QBE_VALREP=val`
            -- by name since V3, so the val arm's `$bnd` never runs.
            -- It used to rewind the cursor to the malloc floor after every
            -- boundary call, which is only sound if no boxed value outlives its
            -- call — and the JS half breaks that by DESIGN: a record is an assoc
            -- chain of `$sym`-boxed field names held in `Rt.cons` cells, and a
            -- cons is IMMORTAL (the runtime allocates through `__malloc`), so
            -- the callee STORES a per-call box in an object that outlives the
            -- call.  The next call's boxes then re-use those bytes and the
            -- stored word names a different object's block base, which every
            -- kind reader refuses ("a heap value word whose header KIND code is
            -- 0" — the in-wasm trap; the JS-side `$die`).  MEASURED: with this
            -- reset disabled in the ARTIFACT, mxint/records/mxstring answer
            -- 175/40/their golden from the same emitted module, and with it
            -- enabled all three trap.
            --
            -- THE COST IS NAMED RATHER THAN HIDDEN: nothing the host allocates
            -- is reclaimed, so a host-side loop that boxes a value per iteration
            -- grows the arena until the 64 MiB ceiling (a named OOM line), and
            -- that is the SAME policy the rest of this lane already has —
            -- `Rt.gcAlloc` is `__malloc`-backed and `Rt.collect` is the
            -- documented no-op, so no runtime object is reclaimed either.  A
            -- reclamation that spares a rooted box needs a real host-side GC or
            -- an intern table for the JS half's symbols; that is not this unit.
            Ok { name = name, arity = 0, results = 0, body = localGroups [] ++ [ 0x0B ] }

        "__malloc" ->
            -- W7c: THE IMMORTAL ALLOCATION (`malloc`'s seat).  The runtime's
            -- `malloc` is IMMORTAL by design (the intern table, the
            -- string-stream registry and their name buffers are read in LATER
            -- boundary calls — `open` registers a stream, `read-byte` reads it).
            -- So this arm is `__alloc` plus one store that advances the floor
            -- (global 2) to the cursor after the block.  The floor used to be
            -- what `__reset`'s rewind spared; the rewind is a no-op now (the
            -- arena is monotone), so the store has no reader — it is kept as the
            -- marker a host GC would reclaim ABOVE, which is what "free is a
            -- no-op" already meant.
            allocCall
                |> Result.andThen
                    (\_ ->
                        oomIndex fx
                            |> Result.map
                                (\oom ->
                                    { name = name
                                    , arity = 1
                                    , results = 1
                                    , body = localGroups [ 2 ] ++ allocBodyWith oom (gget 0 ++ gset 2) fx.cHeapEnd ++ [ 0x0B ]
                                    }
                                )
                    )

        -- GC U1: THE MANAGED ALLOCATOR.  A separate helper from `__alloc`
        -- because the two write DIFFERENT regions: `__alloc` is the C heap
        -- (raw, immortal, unwalked) and this one is the GC heap (class'd,
        -- walked).  A caller that builds a Value uses THIS one; a caller that
        -- wants bytes uses `__alloc`.
        "__allocK" ->
            oomIndex fx
                |> Result.map
                    (\oom ->
                        { name = name
                        , arity = 2
                        , results = 1
                        , body = localGroups [ 5 ] ++ allocKBody fx oom ++ [ 0x0B ]
                        }
                    )

        -- GC U1: THE LAYOUT READERS.  Four constants and one global read, and
        -- they exist so the HOST can walk the heap without the emitter having
        -- to thread the layout through the bridge: the diagnostic asks the
        -- module where its regions are instead of being told.
        "__gc_base" ->
            Ok { name = name, arity = 0, results = 1, body = localGroups [] ++ i64c fx.gcBase ++ [ 0x0B ] }

        "__gc_cursor" ->
            Ok { name = name, arity = 0, results = 1, body = localGroups [] ++ gget 3 ++ [ 0x0B ] }

        "__c_base" ->
            Ok { name = name, arity = 0, results = 1, body = localGroups [] ++ i64c fx.cHeapBase ++ [ 0x0B ] }

        "__c_cursor" ->
            Ok { name = name, arity = 0, results = 1, body = localGroups [] ++ gget 0 ++ [ 0x0B ] }

        -- GC U3: THE FRAME REGION'S BOUNDS.  Two constants, for the same
        -- reason the four above exist: the host owns the JS-side frames (one
        -- per active JS function) and must bump inside the range the layout
        -- reserved for them, so it asks the module instead of re-deriving a
        -- number only `Mid.Wasm.Emit` knows.
        "__fr_base" ->
            Ok { name = name, arity = 0, results = 1, body = localGroups [] ++ i64c (fx.frameBase + stagingSpan) ++ [ 0x0B ] }

        "__fr_end" ->
            -- GC U4/PART B: the JS chain's end is now the region's MIDPOINT,
            -- not its top: the MODULE's own frames (`framePushBytes`) grow DOWN
            -- from the top, and a static split is what makes each side's
            -- exhaustion check bound the other without a shared cursor.
            Ok { name = name, arity = 0, results = 1, body = localGroups [] ++ i64c (frSplitAt fx.pages fx.frameBase) ++ [ 0x0B ] }

        _ ->
            -- GC U2: the stress collector's four seats (see the stress section).
            case stressHelperFunc fx name of
                Just answer ->
                    answer

                Nothing ->
                    Err ("wasm: the boundary helper " ++ name ++ " has no body (boundaryHelpers and helperFunc disagree)")


{-| The `osier_out_of_memory` import's index — the seat `__alloc`'s failed
`memory.grow` calls.  Absent means the import list and this helper disagree,
which is a compile-time bug, not a run-time condition.
-}
oomIndex : Fx -> Result String Int
oomIndex fx =
    case Dict.get "osier_out_of_memory" fx.imports of
        Just i ->
            Ok i

        Nothing ->
            Err "wasm: the heap's exhaustion guard needs the osier_out_of_memory import (the boundary import list is its source)"


{-| `__alloc(n)`: align n up to 8, take the bump pointer, grow memory by whole
pages if the block would not fit, advance the pointer, return the OLD one.

Locals: 1 = p, 2 = end.
-}
allocBody : Int -> Int -> Bytes
allocBody oom ceiling =
    allocBodyWith oom [] ceiling


{-| `__alloc`'s body with an optional FLOOR ADVANCE appended after the cursor
store.  W7c's `__malloc` passes `global.get 0; global.set 2` so the floor
follows the cursor — the CURSOR AFTER the block just handed out, which is what
used to make that block (and everything below it) survive the boundary's rewind
(the rewind is a no-op now: the whole arena is monotone, so every block
survives).  `__alloc` passes nothing.

W8e FOUND THIS ARM WRONG: it used to pass `global.get 2; global.set 2`, which
writes the floor back to itself and therefore never advances it.  The defect was
INVISIBLE while nothing malloc'd on a path that later allocated again (the
printer's buffer block is used within the one call that malloc'd it), and it is
FATAL the moment it is not: `Rt.hostInit` mallocs the 1.9 MB host blob through
this seat, `__reset` then rewinds the cursor to the OLD floor, and every arena
allocation after that lands INSIDE the blob.  MEASURED as the effect loop's
first wrong answer: a cons whose pair array was allocated at the blob's own
base (71848) — the model came back as a string with three NUL bytes on the end
because the update's cells were being written over the host state.  The fix is
the one the doc always claimed; it is one `global.get`'s operand.

W8d: THE GROW IS BOUNDS-CHECKED, and a failed one is the NAMED out-of-memory
diagnostic.  `memory.grow` answers the PREVIOUS page count, or -1 when the
request would pass the memory's declared maximum (`Bin.memoryLimits`, pinned by
`pinnedMaxPages`).  Before this unit the result was DROPPED (`0x1A`), so a
request past the ceiling advanced the cursor anyway and the first store into
the block trapped with `RuntimeError: memory access out of bounds` — an
unnamed engine trap, which is the failure mode plan risk #3 says must not
exist.  The `if (grow < 0)` arm calls `osier_out_of_memory` (the host prints
one line and exits 1) and then `unreachable`, which is the belt for a host that
answers instead of exiting: continuing would hand out a block that is not
there.
-}
allocBodyWith : Int -> Bytes -> Int -> Bytes
allocBodyWith oom floorAdvance ceiling =
    List.concat
        [ [ 0x23 ] ++ Bin.u32 0 ++ lset 1
        , lget 0
        , i64c 7
        , [ 0x7C, 0x42 ]
        , Bin.s64 -8
        , [ 0x83, 0x20 ]
        , Bin.u32 1
        , [ 0x7C, 0x21 ]
        , Bin.u32 2
        , -- GC U1: THE C HEAP'S OWN CEILING.  The region ends at `ceiling`
          -- (the frame region's base): growing memory past it would succeed
          -- and hand out an address inside a region this allocator does not
          -- own, so the test is here and not left to `memory.grow`.
          lget 2
        , i64c ceiling
        , [ 0x55, 0x04, 0x40 ]
        , callIdx oom
        , [ 0x1A, 0x00, 0x0B ]
        , lget 2
        , memBytes
        , [ 0x56, 0x04, 0x40 ]
        , lget 2
        , memBytes
        , [ 0x7D ]
        , i64c 65535
        , [ 0x7C ]
        , i64c 65536
        , [ 0x80, 0xA7, 0x40, 0x00 ]
        , -- W8d: grow's answer is -1 on a failure; anything else is the old
          -- page count and is non-negative, so `< 0` is the whole test.
          i32c 0
        , [ 0x48, 0x04, 0x40 ]
        , callIdx oom
        , [ 0x1A, 0x00, 0x0B, 0x0B ]
        , lget 2
        , gset 0
        , floorAdvance
        , lget 1
        ]


{-| GC U4/PART A: `__allocK(hdrKind, n)` is now A THIN DOOR ONTO THE RUNTIME'S
ALLOCATOR — `Rt.gcInit` once (the lane thunk, which installs the Region this
module's layout reserved) and then `Rt.gcAlloc(region, kind, count)`.  That is
the unit's point: ONE collector, ONE allocator.  The bump body that used to live
here (and `Rt.gcAlloc`'s synthesized twin behind it) is deleted; what remains is
the ABI conversion the emitter's callers spell:

    arg 0  hdrKind = scan * 2 + kind * 2^heapKindShift   (the packed kind word)
    arg 1  n       = the body's size in BYTES

and `Rt.gcAlloc` takes `(region, kind code, body VALUE-WORD count)`.  So:

    kind  = (hdrKind >>> heapKindShift) & heapKindMask
    count = ceil(n / wordBytes) = (n + wordBytes - 1) >>> shift

Both halves are the same numbers the old body computed, so the class the runtime
derives from `count` is the class the emitter always wrote, and the block the
runtime hands out is the size it always handed out (`cls * 8 * wordBytes` at
both widths — the runtime's `phys * VALBYTES`, runtime.mid's gcSweep twin).

NO `memory.grow`: the Region's ceiling is inside the module's DECLARED memory
(`pinnedMaxPages`, and `pages` now maps the whole GC region up front), so the
allocator can never store past the mapping.  NO census/statics: the GC heap's
own block map and the region's counters are the record now.

Locals: 2 = count, 3 = region, 4 = kind code.
-}
allocKBody : Fx -> Int -> Bytes
allocKBody fx _ =
    let
        wb =
            fx.layout.wordBytes

        -- body bytes -> body value words (the same shift the old body used)
        shift =
            if wb == 8 then
                3

            else if wb == 4 then
                2

            else
                0

        globIdx =
            Maybe.withDefault 0 (Dict.get "rt_glob_addr" fx.imports)

        gcInitIdx =
            Maybe.withDefault 0 (Dict.get "Rt.gcInit" fx.funcs)

        gcAllocIdx =
            Maybe.withDefault 0 (Dict.get "Rt.gcAlloc" fx.funcs)
    in
    List.concat
        [ -- count = (n + wb - 1) >>> shift
          lget 1
        , i64c (wb - 1)
        , [ 0x7C ]
        , i64c shift
        , [ 0x88 ]
        , lset 2
        , -- kind = (hdrKind >>> heapKindShift) & heapKindMask
          lget 0
        , i64c fx.layout.heapKindShift
        , [ 0x88 ]
        , i64c fx.layout.heapKindMask
        , [ 0x83 ]
        , lset 4
        , -- region = i64.load(rt_glob_addr()); region == 0 ? gcInit(0) : region
          callIdx globIdx
        , [ 0xA7 ]
        , [ 0x29, 0x03, 0x00 ]
        , lset 3
        , lget 3
        , i64c 0
        , [ 0x51 ]
        , [ 0x04, 0x7E ]
        , i64c 0
        , callIdx gcInitIdx
        , [ 0x05 ]
        , -- the raw glob word is a BARE address; `Rt.gcAlloc` takes a VALUE
          -- (that is what the thunk's `mknum!` answers), so tag it here — the
          -- same shift `mknum!` is.
          lget 3
        , i64c fx.layout.tagBits
        , [ 0x86 ]
        , [ 0x0B ]
        , lset 3
        , -- Rt.gcAlloc(region, kind, count) -> the block's BODY address.  All
          -- three parameters are VALUES (`Rt.gcAlloc` unboxes each with
          -- `payload`), so the two raw words this body derived are tagged the
          -- way `mknum!` tags — region above, kind and count here.
          lget 3
        , lget 4
        , i64c fx.layout.tagBits
        , [ 0x86 ]
        , lget 2
        , i64c fx.layout.tagBits
        , [ 0x86 ]
        , callIdx gcAllocIdx
        , -- ANSWER THE RAW BODY ADDRESS.  `Rt.gcAlloc` answers a VALUE (`mknum!`
          -- of the body), and every caller of this helper — `allocraw`'s byte
          -- writes, `mkstr`'s data pointer, the closure descriptor — treats the
          -- answer as a BARE ADDRESS (the old bump body answered one).  So untag
          -- it here, once, instead of at eight call sites.
          i64c fx.layout.tagBits
        , [ 0x88 ]
        ]


-- ==================== GC U2: THE MARK-AND-POISON STRESS COLLECTOR ====================
-- THE KNOB IS `OSIER_JS_GC_STRESS=1`, read by the HOST at boot and pushed in
-- through the exported `__gc_stress(flag)` seat: nothing here is armed by
-- default, and an unarmed run's allocator is exactly U1's bump (one extra
-- `global.get 4 / i32.eqz / if` on the allocation path, and the block-start
-- store it guards is skipped).
--
-- WHAT IT IS.  At EVERY `__allocK` (and at an explicit `Rt.collect`) the
-- collector runs, in this order:
--
--   1. CLEAR the previous collect's marks.  The marks live in a BYTE MAP, one
--      byte per granule of the GC heap, beside the heap and OUTSIDE it (a
--      C-heap block, allocated by the first `__gc_stress(1)`); the heap itself
--      is never annotated, so a mark can never corrupt a live body.  A byte's
--      meaning: 0 = not a block start, 1 = start and unmarked, 2 = MARKED this
--      collect.  (A poisoned block keeps its 1: it is not a state, it is what
--      the body now holds — `stressPoisonWord`.)
--   2. MARK from the roots this arm HAS: the values table (glob word 3 — 256
--      rows, 16 B each, the Value at +8: `Rt.boot`'s own numbers), the root
--      registry (glob words 4/5/6, entries `{kind, slot, np}` at 24 B each),
--      the FRAME CHAIN (glob word 1 — 0 until U3, which fills it from the JS
--      side: one block per active JS function, `{live, next, wm}` + slots, so
--      `frames=N` is that side's activation depth), and (U3) the WASM-SIDE
--      STAGING SLOTS at the frame region's base, where this file's own cell
--      writers put their operands before they allocate.  THE GLOB BLOCK IS
--      8-BYTE-WORDED even
--      at the 4-byte value word (`wload`/`wstore` lower at `wordWidth`), so
--      those slots sit at +24/+32/+40/+48 while a GC-heap block's header is
--      4-byte-worded: `stressCollectBody` keeps the two strides in `gw` and
--      `wb` and never mixes them.
--   3. POISON every unmarked block's body with `stressPoisonWord`, on the way
--      past.  Nothing is freed and no free list is linked (the native
--      `QBE_MIDGC_NOREUSE` discriminator), so this is a DIAGNOSTIC: a stale
--      reference reads the poison instead of a plausible object.
--
-- WHY A MAP AND NOT THE HEADER'S MARK BIT.  The native marker writes bit 0 of
-- a block's header, which is sound only because its block map proves the
-- address IS a block start (`Rt.gcMarkPtr`'s two per-pointer invariants).  This
-- arm has no block map, so the START BIT is recorded by the allocator itself —
-- the one place that knows a block began — and the marker's O(1) test is "is
-- this granule a start", which makes a mark PRECISE: a mark can only ever land
-- on a real block, so an over-approximated root cannot corrupt anything (it can
-- only retain garbage, which this collector does not reclaim anyway).
--
-- THE GRANULE.  A granule is `stressGranuleWords` value words: 32 B at the
-- 4-byte word, 64 B at the 8-byte one.  Every class size `__allocK` hands out
-- is a multiple of it (the sub-page ladder is `cls * 8` words, the page ladder
-- `4096`-word granules), so "granule" and "block start" are the same address
-- set, and the map index of a block is `(block - gcBase) >>> granuleShift`.
--
-- WHAT THIS UNIT DOES NOT PROVE.  Nothing is reclaimed, so a green run is not a
-- correctness proof of a collector; the POISON REPORT is the deliverable, and
-- what it reports is which live blocks the roots that exist today cannot reach.
-- The census is printed by the host (`$gcCensus`, Mid.Js.Emit) from the twelve
-- globals below.

{-| The stress collector's twelve globals, indices 4..15 (the module's globals
0..3 are U1's heap cursors and the depth guard).  `__allocK` reads only the
FLAG on its hot path.
-}
gStressFlag : Int
gStressFlag =
    4


gStressMap : Int
gStressMap =
    5


gStressBlocks : Int
gStressBlocks =
    6


gStressMarked : Int
gStressMarked =
    7


gStressPoisoned : Int
gStressPoisoned =
    8


gStressWords : Int
gStressWords =
    9


gStressFirst : Int
gStressFirst =
    10


gStressFirstKind : Int
gStressFirstKind =
    11


gStressCollects : Int
gStressCollects =
    12


gStressRoots : Int
gStressRoots =
    13


gStressFrames : Int
gStressFrames =
    14


gStressPoisonTotal : Int
gStressPoisonTotal =
    15


{-| GC U3: MARK-ONLY (`OSIER_JS_GC_STRESS=2`).  The DOOR arms the map (so every
block start is recorded) and collects ONCE — the live fraction at the ceiling is
the measurement the plan asks for.  It must not disturb the run, because the
self-hosted compiler's own runtime reaches an explicit `Rt.collect` mid-run
(MEASURED: 26 of them before the trap this seat was added for), and poisoning
there destroys live data in a lane whose roots are not complete yet.
-}
gStressMarkOnly : Int
gStressMarkOnly =
    16


{-| The map's granule, in value words (see the section note).
-}
stressGranuleWords : Int
stressGranuleWords =
    8


{-| The word every poisoned body is filled with: the repo's own POISON (15) —
tag 7, the reserved "a collect found this body dead" tag the runtime's
`gcMarkValue` dies on by name.  A stale reader gets a word the value dispatch
refuses, never a plausible object.
-}
stressPoisonWord : Int
stressPoisonWord =
    15


{-| The four helper names this section adds.  APPENDED to `helperNames`, so
every existing helper's function index, export and type index is unchanged.
-}
stressHelpers : List String
stressHelpers =
    [ "__gc_stress", "__gc_stress_stats", "__gcStress", "__gcMark", "__gc_stress_once" ]


{-| The byte size of the granule map: one byte per granule of the WHOLE GC heap
the module can ever map (the memory ceiling minus `gcBase`), so the map never
has to grow and an index can never fall outside it.
-}
stressMapBytes : Fx -> Int -> Int
stressMapBytes fx granule =
    ((fx.pages * 65536) - fx.gcBase) // granule + 1


{-| i32 locals: `localGroups` declares i64 groups, and every counter, index and
address this section derives is an i32 (all of them are below 2^31).
-}
localGroupsI32 : List Int -> Bytes
localGroupsI32 groups =
    Bin.vec (List.map (\n -> Bin.u32 n ++ [ 0x7F ]) groups)


{-| An i32 expression as the i64 the memory operators and the ABI take.
-}
i64e : Bytes -> Bytes
i64e b =
    b ++ [ 0xAD ]


{-| `address + k` from an i32 base expression.
-}
addr32 : Bytes -> Int -> Bytes
addr32 base k =
    i64e base ++ i64c k ++ [ 0x7C ]


{-| `if (cond) { body }` at the void type.
-}
ifVoid : Bytes -> Bytes -> Bytes
ifVoid cond body =
    cond ++ [ 0x04, 0x40 ] ++ body ++ [ 0x0B ]


{-| This section's four bodies, or `Nothing` for every other name.  A `Maybe`
rather than more arms of `helperFuncVal`'s case, so the two additions this unit
makes to that function are one line each.
-}
stressHelperFunc : Fx -> String -> Maybe (Result String Helper)
stressHelperFunc fx name =
    let
        granule =
            stressGranuleWords * fx.layout.wordBytes
    in
    if name == "__gc_stress" then
        Just (Ok { name = name, arity = 1, results = 1, body = localGroups [] ++ stressSetterBody fx (stressMapBytes fx granule) ++ [ 0x0B ] })

    else if name == "__gc_stress_once" then
        Just
            (Result.map
                (\collectIdx ->
                    { name = name
                    , arity = 0
                    , results = 0
                    , body = localGroups [] ++ ifVoid (gget gStressFlag) (callIdx collectIdx) ++ [ 0x0B ]
                    }
                )
                (Dict.get "__gcStress" fx.helpers
                    |> Maybe.map Ok
                    |> Maybe.withDefault (Err "wasm: the once seat needs __gcStress")
                )
            )

    else if name == "__gc_stress_stats" then
        Just (Ok { name = name, arity = 1, results = 1, body = localGroups [] ++ stressStatsBody ++ [ 0x0B ] })

    else if name == "__gcStress" then
        Just
            (Result.map
                (\markIdx ->
                    { name = name, arity = 0, results = 0, body = localGroupsI32 [ 22 ] ++ stressCollectBody fx markIdx ++ [ 0x0B ] }
                )
                (stressMarkIndex fx)
            )

    else if name == "__gcMark" then
        Just
            (Result.map
                (\markIdx ->
                    { name = name, arity = 2, results = 1, body = localGroupsI32 [ 10 ] ++ stressMarkBody fx markIdx ++ [ 0x0B ] }
                )
                (stressMarkIndex fx)
            )

    else
        Nothing


{-| The recursive marker's own index (`__gcMark`), which its body calls; absent
only in a module emitted without the boundary helpers, where nothing calls it
either.
-}
stressMarkIndex : Fx -> Result String Int
stressMarkIndex fx =
    case Dict.get "__gcMark" fx.helpers of
        Just i ->
            Ok i

        Nothing ->
            Err "wasm: the stress collector needs its marker (__gcMark) in the helper set"


{-| `__gc_stress(flag)`: arm or disarm the lane and answer the map's base.  The
FIRST arming allocates the map from the C heap (`__malloc`), which is immortal
and outside the walked region, and leaves it zeroed — memory a monotone bump
allocator hands out for the first time is zeroed by the engine.
-}
stressSetterBody : Fx -> Int -> Bytes
stressSetterBody fx mapBytes =
    let
        allocMap =
            case Dict.get "__malloc" fx.helpers of
                Just mi ->
                    i64c mapBytes ++ callIdx mi ++ [ 0xA7 ] ++ gset gStressMap

                Nothing ->
                    i32c 0 ++ gset gStressFlag
    in
    List.concat
        [ -- the flag IS the argument: 1 = collect at every allocation (the
          -- fixture-scale instrument), 2 = mark-only + no cadence (the door's).
          w32 (lget 0)
        , gset gStressFlag
        , w32 (lget 0)
        , i32c 2
        , [ 0x46 ]
        , gset gStressMarkOnly
        , ifVoid (gget gStressFlag)
            (ifVoid (gget gStressMap ++ [ 0x45 ]) allocMap)
        , gget gStressMap
        , [ 0xAD ]
        ]


{-| `__gc_stress_stats(which)`: the host's read door for the twelve globals (the
wasm side has no printer of its own that is always in reach).
-}
stressStatsBody : Bytes
stressStatsBody =
    let
        rows =
            [ ( 0, gStressMap )
            , ( 1, gStressBlocks )
            , ( 2, gStressMarked )
            , ( 3, gStressPoisoned )
            , ( 4, gStressWords )
            , ( 5, gStressFirst )
            , ( 6, gStressFirstKind )
            , ( 7, gStressCollects )
            , ( 8, gStressRoots )
            , ( 9, gStressFrames )
            , ( 10, gStressPoisonTotal )
            , ( 11, gStressFlag )
            ]
    in
    List.concatMap
        (\( which, g ) ->
            w32 (lget 0) ++ i32c which ++ [ 0x46, 0x04, 0x7E ] ++ gget g ++ [ 0xAD, 0x05 ]
        )
        rows
        ++ i64c 0
        ++ List.repeat (List.length rows) 0x0B


{-| `__gcMark(word, mode)`: mark the block a WORD names, and (if the block is
scanned) recurse into its body.

`mode` is the caller's statement about the word:
  * 0 — a legal Value word: tag 1 (`heapPtrTag`) is `body + 1`, everything else
    is an immediate and names nothing.  This is the root sets' and the scanned
    kinds' rule (`RtLayout`'s scanned-body invariant).
  * 1 — ALSO accept a RAW body address (`w & 1 == 0`).  Two seats in this
    backend store one: a code-6 closure cell's body word 0 is its DESCRIPTOR
    block's address (`__box_lambda`) and a code-1/2 string/symbol body word 0 is
    its BYTE block's address (`Rt.allocRaw`).  THE LAMBDA-DESCRIPTOR DECISION,
    stated: such a block is LIVE when its owner is, so it is marked from its
    owner — and it is never SCANNED, because its header's scan bit is 0 (a kind-0
    block's words are raw).  That is the whole of the decision: mark, do not
    scan, and only where a raw word is legal.

A candidate that is out of the region, off the granule grid, or not a recorded
block start is IGNORED — never a mark, never a die: a false candidate is a
fixnum that happened to land in range, and ignoring it is what keeps the walk
sound in the direction that matters (it can retain garbage; it cannot free or
corrupt a live block).

Locals: 2 = tag, 3 = candidate, 4 = block, 5 = granule index, 6 = map byte,
7 = header, 8 = kind, 9 = count, 10 = j, 11 = body.
-}
stressMarkBody : Fx -> Int -> Bytes
stressMarkBody fx markIdx =
    let
        l =
            fx.layout

        wb =
            l.wordBytes

        granule =
            stressGranuleWords * wb

        gshift =
            if wb == 8 then
                6

            else
                5

        hdrBytes =
            2 * wb

        ret0 =
            i64c 0 ++ [ 0x0F ]

        -- `map[gi]` and `store8 map[gi] v`.
        mapAt =
            gget gStressMap ++ lget 5 ++ [ 0x6A ]

        -- mark the kind-6/1/2 "unit 0 is a raw body address" edge.
        rawEdge =
            load32 (addr32 (lget 11) 0) ++ [ 0xAD ] ++ i64c 1 ++ callIdx markIdx ++ [ 0x1A ]

        -- the scanned-body walk: every word as a Value (mode 0).
        -- `br_if 1` exits the enclosing block when the index reaches the count
        -- and `br 0` is the back edge (label 0 is the LOOP): the label numbers
        -- are the whole correctness of a wasm loop and getting them wrong is a
        -- hang, not an error.
        scanLoop =
            i32c 0
                ++ lset 10
                ++ [ 0x02, 0x40, 0x03, 0x40 ]
                ++ lget 10
                ++ lget 9
                ++ [ 0x4E, 0x0D, 0x01 ]
                ++ (i64e (lget 11)
                        ++ i64e (lget 10)
                        ++ i64c wb
                        ++ [ 0x7E, 0x7C ]
                        |> load32
                   )
                ++ [ 0xAD ]
                ++ i64c 0
                ++ callIdx markIdx
                ++ [ 0x1A ]
                ++ lget 10
                ++ i32c 1
                ++ [ 0x6A ]
                ++ lset 10
                ++ [ 0x0C, 0x00, 0x0B, 0x0B ]
    in
    List.concat
        [ -- candidate = 0
          i32c 0, lset 3
        , -- tag = word & 7
          w32 (lget 0), i32c 7, [ 0x71 ], lset 2
        , -- if (tag == heapPtrTag) { candidate = word - 1 } else { if (mode != 0 && word even) candidate = word }
          lget 2
        , i32c (RtLayout.heapPtrTag l)
        , [ 0x46, 0x04, 0x40 ]
        , w32 (lget 0), i32c 1, [ 0x6B ], lset 3
        , [ 0x05 ]
        , ifVoid (w32 (lget 1))
            (ifVoid (w32 (lget 0) ++ i32c 1 ++ [ 0x71, 0x45 ]) (w32 (lget 0) ++ lset 3))
        , [ 0x0B ]
        , -- a candidate of 0 names nothing
          ifVoid (lget 3 ++ [ 0x45 ]) ret0
        , -- block = candidate - 2 words
          lget 3, i32c (0 - hdrBytes), [ 0x6A ], lset 4
        , -- range and grid guards
          ifVoid (lget 4 ++ i32c fx.gcBase ++ [ 0x48 ]) ret0
        , ifVoid (lget 4 ++ w32 (gget 3) ++ [ 0x4E ]) ret0
        , -- GC U3: A RAW CANDIDATE IS AN INTERIOR ADDRESS, so it is resolved to
          -- the GRANULE IT LANDS IN before the start-bit test.  The word the
          -- emitter's `mkstr` carries is `allocraw`'s BYTE BASE — `body + 2
          -- units`, i.e. 16 bytes into its block at the 4-byte word — so
          -- requiring the derived block to be granule-aligned (U2's rule)
          -- rejected exactly the one raw pointer this lane actually produces.
          -- Rounding DOWN is the retain-only direction: a candidate can mark
          -- the block whose first granule holds it, and nothing else.  A
          -- tagged candidate (`mode 0`) is unaffected — its block is exact.
          ifVoid
            (lget 2
                ++ i32c 1
                ++ [ 0x47 ]
                ++ w32 (lget 1)
                ++ [ 0x45 ]
                ++ [ 0x45, 0x71 ]
            )
            ((lget 4
                ++ i32c fx.gcBase
                ++ [ 0x6B ]
                ++ i32c (granule - 1)
                ++ [ 0x71 ]
                ++ lset 6
             )
                ++ (lget 4 ++ lget 6 ++ [ 0x6B ] ++ lset 4)
            )
        , -- off the granule grid: not a block start (a fixnum that landed in
          -- range is the case this guard exists for)
          ifVoid (lget 4 ++ i32c fx.gcBase ++ [ 0x6B ] ++ i32c (granule - 1) ++ [ 0x71 ]) ret0
        , -- granule index
          lget 4, i32c fx.gcBase, [ 0x6B ], i32c gshift, [ 0x76 ], lset 5
        , -- the map byte must be exactly 1 (a start, unmarked)
          mapAt, [ 0x2D, 0x00, 0x00 ], lset 6
        , ifVoid (lget 6 ++ i32c 1 ++ [ 0x47 ]) ret0
        , -- mark it
          mapAt, i32c 2, [ 0x3A, 0x00, 0x00 ]
        , gget gStressMarked, i32c 1, [ 0x6A ], gset gStressMarked
        , load32 (addr32 (lget 4) 0), lset 7
        , -- a RAW body's words are not Values: mark the block, scan nothing
          ifVoid (lget 7 ++ i32c 1 ++ [ 0x76 ] ++ i32c 1 ++ [ 0x71, 0x45 ]) ret0
        , lget 7
        , i32c l.heapKindShift
        , [ 0x76 ]
        , i32c l.heapKindMask
        , [ 0x71 ]
        , lset 8
        , load32 (addr32 (lget 4) wb), lset 9
        , lget 4, i32c hdrBytes, [ 0x6A ], lset 11
        , -- the raw edge, for the three codes whose unit 0 is an address
          lget 8
        , i32c RtLayout.tagString
        , [ 0x46 ]
        , lget 8
        , i32c RtLayout.tagSymbol
        , [ 0x46, 0x6A ]
        , lget 8
        , i32c RtLayout.tagLambda
        , [ 0x46, 0x6A ]
        , [ 0x04, 0x40 ]
        , rawEdge
        , [ 0x05 ]
        , scanLoop
        , [ 0x0B ]
        , ret0
        ]


{-| The collect call `__allocK` (and the synthesized `Rt.collect`) makes when
the lane is armed: one `if (flag)`.  An unarmed allocation pays the global read
and nothing else.
-}
stressCollectCall : Fx -> Bytes
stressCollectCall fx =
    case Dict.get "__gcStress" fx.helpers of
        Just i ->
            -- THE CADENCE is flag == 1 (`OSIER_JS_GC_STRESS=1`).  Flag 2 is the
            -- DOOR's mode: the map is armed (so every block start is recorded)
            -- but nothing collects per allocation — U2 MEASURED that a collect
            -- at every allocation over the door's 1.5 M-block heap is ~10^12
            -- block visits.  Mode 2 collects ONCE, from the host's census seat
            -- (`__gc_stress_once`), which is the measurement the plan asks for:
            -- the live fraction of the real heap at the moment it runs out.
            ifVoid (gget gStressFlag ++ i32c 1 ++ [ 0x46 ]) (callIdx i)

        Nothing ->
            []


{-| `__allocK`'s BLOCK-START RECORD — the one place in the module that knows a
block began, and therefore the only source of the map's "this granule is a
block start" bit.  `local 5` is the block (the cursor the allocator just took).
-}
stressStartRecord : Fx -> Bytes
stressStartRecord fx =
    let
        gshift =
            if fx.layout.wordBytes == 8 then
                6

            else
                5
    in
    ifVoid (gget gStressFlag)
        (gget gStressMap
            ++ w32 (lget 5)
            ++ i32c fx.gcBase
            ++ [ 0x6B ]
            ++ i32c gshift
            ++ [ 0x76, 0x6A ]
            ++ i32c 1
            ++ [ 0x3A, 0x00, 0x00 ]
        )


{-| `__gcStress()`: ONE collect — clear, mark from the roots that exist, poison
everything unmarked, count.  Called from `__allocK` before it hands a block out
(so the block being allocated is never its own collect's garbage) and from the
synthesized `Rt.collect`.

Locals: 1 = cursor, 2 = i, 3 = n, 4 = block, 5 = granule index, 6 = map byte,
7 = header, 8 = count, 9 = j, 10 = glob, 11 = registry base, 12 = root kind,
13 = root slot, 14 = root np, 15 = frame, 16 = class, 17 = body, 18 = entry,
19 = next (frames), 20 = values table, 21 = a nested count.
-}
stressCollectBody : Fx -> Int -> Bytes
stressCollectBody fx markIdx =
    let
        l =
            fx.layout

        wb =
            l.wordBytes

        -- THE GLOBALS BLOCK AND ITS TABLES ARE 8-BYTE-WORDED ON THIS LANE,
        -- whatever the value word is.  `runtime.mid`'s slot arithmetic is
        -- `wload`/`wstore`, and THIS EMITTER lowers those at `wordWidth` — the
        -- MODULE constant (8) — because a `.bss` slot is host data, not a Value
        -- (`wordWidth`'s own note: "the UnitMachine half ... reads the module
        -- constant").  So `Rt.boot` puts the values table at
        -- `rt_glob_addr() + 24`, not +12, and the registry at +32/+40/+48.
        -- MEASURED, not inferred: an emitted `Rt.boot` is `call rt_glob_addr;
        -- i64.const 3; i64.const 8; i64.mul; i64.add; i64.store`, and reading
        -- the slot at 3*4 answered 0 on every artifact this unit ran.
        gw =
            wordWidth

        granule =
            stressGranuleWords * wb

        gshift =
            if wb == 8 then
                6

            else
                5

        hdrBytes =
            2 * wb

        zero g =
            i32c 0 ++ gset g

        localZero i =
            i32c 0 ++ lset i

        -- `block { loop { if (!done) { <body>; br 0 } } }` — label 0 is the
        -- LOOP and label 1 the enclosing block, which is why the exit is
        -- `br_if 1` on the NEGATED condition and the back edge is `br 0`.
        loopWhile done body =
            [ 0x02, 0x40, 0x03, 0x40 ] ++ done ++ [ 0x0D, 0x01 ] ++ body ++ [ 0x0C, 0x00, 0x0B, 0x0B ]

        ifElseVoid cond thenB elseB =
            cond ++ [ 0x04, 0x40 ] ++ thenB ++ [ 0x05 ] ++ elseB ++ [ 0x0B ]

        -- `__gcMark(word, mode)`, its answer dropped.
        markCall wordBytes mode =
            wordBytes ++ i64c mode ++ callIdx markIdx ++ [ 0x1A ]

        -- `count` slots at `base` (an i64 address expression), each a Value.
        -- The stride is the caller's: a GC-heap BODY's units are `wb` bytes
        -- (the emitter's own cells), a FRAME's slots and a registry VALUE
        -- ARRAY's elements are `gw` (the runtime text's 8-byte host words).
        scanWords mode stride base count =
            localZero 9
                ++ loopWhile
                    (lget 9 ++ count ++ [ 0x4E ])
                    (markCall (i64e (load32 (base ++ i64e (lget 9) ++ i64c stride ++ [ 0x7E, 0x7C ]))) mode
                        ++ lget 9
                        ++ i32c 1
                        ++ [ 0x6A ]
                        ++ lset 9
                    )

        -- 1. THE CLEAR: a mark byte set last collect goes back to "start".
        clearMarks =
            localZero 2
                ++ loopWhile
                    (lget 2 ++ lget 3 ++ [ 0x4E ])
                    (gget gStressMap
                        ++ lget 2
                        ++ [ 0x6A, 0x2D, 0x00, 0x00 ]
                        ++ lset 6
                        ++ ifVoid (lget 6 ++ i32c 2 ++ [ 0x46 ])
                            (gget gStressMap ++ lget 2 ++ [ 0x6A ] ++ i32c 1 ++ [ 0x3A, 0x00, 0x00 ])
                        ++ lget 2
                        ++ i32c 1
                        ++ [ 0x6A ]
                        ++ lset 2
                    )

        -- 2a. THE VALUES TABLE (glob word 3): 256 entries, stride 4 words, the
        -- Value at +8 — the w32 walker's own numbers (`gcMarkValuesTab`).
        valuesTab =
            (load32 (addr32 (lget 10) (3 * gw)) ++ lset 20)
                ++ ifVoid (lget 20)
                    (localZero 2
                        ++ loopWhile
                            (lget 2 ++ i32c 256 ++ [ 0x4E ])
                            ((lget 20 ++ lget 2 ++ i32c (2 * gw) ++ [ 0x6C, 0x6A ])
                                ++ lset 18
                                ++ ifVoid (load32 (addr32 (lget 18) 0))
                                    (gget gStressRoots
                                        ++ i32c 1
                                        ++ [ 0x6A ]
                                        ++ gset gStressRoots
                                        ++ markCall (i64e (load32 (addr32 (lget 18) gw))) 0
                                    )
                                ++ lget 2
                                ++ i32c 1
                                ++ [ 0x6A ]
                                ++ lset 2
                            )
                    )

        -- 2b. THE ROOT REGISTRY (glob words 4/5/6): `{kind, slot, np}`, three
        -- words an entry, dispatched exactly as `Rt.gcMarkRoots` dispatches.
        registry =
            (load32 (addr32 (lget 10) (4 * gw)) ++ lset 11)
                ++ (load32 (addr32 (lget 10) (5 * gw)) ++ lset 3)
                ++ localZero 2
                ++ loopWhile
                    (lget 2 ++ lget 3 ++ [ 0x4E ])
                    ((lget 11 ++ lget 2 ++ i32c (3 * gw) ++ [ 0x6C, 0x6A ])
                        ++ lset 18
                        ++ (load32 (addr32 (lget 18) 0) ++ lset 12)
                        ++ (load32 (addr32 (lget 18) gw) ++ lset 13)
                        ++ (load32 (addr32 (lget 18) (2 * gw)) ++ lset 14)
                        ++ gget gStressRoots
                        ++ i32c 1
                        ++ [ 0x6A ]
                        ++ gset gStressRoots
                        ++ ifVoid (lget 12 ++ [ 0x45 ])
                            (markCall (i64e (load32 (addr32 (lget 13) 0))) 1)
                        ++ ifVoid (lget 12 ++ i32c 1 ++ [ 0x46 ])
                            (markCall (i64e (load32 (addr32 (lget 13) 0))) 0)
                        ++ ifVoid (lget 12 ++ i32c 3 ++ [ 0x46 ])
                            (markCall (i64e (load32 (addr32 (lget 13) 0))) 0)
                        ++ ifVoid (lget 12 ++ i32c 2 ++ [ 0x46 ])
                            ((load32 (addr32 (lget 14) 0) ++ lset 21)
                                ++ scanWords 0 gw (i64e (lget 13)) (lget 21)
                            )
                        ++ lget 2
                        ++ i32c 1
                        ++ [ 0x6A ]
                        ++ lset 2
                    )

        -- 2c. THE FRAME CHAIN (glob word 1).  GC U3 fills it: the JS host
        -- pushes one block per active JS function (`$rtPush`) and pops it on
        -- every exit, so what this walks is the JS side's activation stack —
        -- the values a JS local, a JS argument array or a JS partial closure
        -- holds.  It does NOT cover a value the MODULE holds in a wasm local:
        -- that is the plan's U2 remainder, and the staging slot below is the
        -- short half of it (the cell writers' operands only).
        frameChain head =
            (head ++ lset 15)
                ++ loopWhile
                    (lget 15 ++ [ 0x45 ])
                    (gget gStressFrames
                        ++ i32c 1
                        ++ [ 0x6A ]
                        ++ gset gStressFrames
                        ++ (load32 (addr32 (lget 15) gw) ++ lset 19)
                        ++ (load32 (addr32 (lget 15) 0) ++ lset 21)
                        ++ scanWords 0 gw (i64e (lget 15) ++ i64c 24 ++ [ 0x7C ]) (lget 21)
                        ++ (lget 19 ++ lset 15)
                    )

        frames =
            -- 2c(i) THE HOST CHAIN (glob word 1): the JS host's frames and the
            -- runtime's own frame-enter blocks.
            frameChain (load32 (addr32 (lget 10) gw))
                -- 2c(ii) GC U4/PART B: THE MODULE CHAIN (frameBase + 0), the wasm
                -- defuns' frames.  It is a SECOND chain on purpose — see
                -- `frameHeadAt`: the runtime's FrameHdr is the OLD shape, so one
                -- shared chain lets its `frame-leave` restore a stale word.
                ++ frameChain (load32 (i64e (i32c fx.frameBase)))

        -- 2d. GC U3: THE WASM-SIDE STAGING SLOTS.  The module's own cell writers
        -- (`cell`'s per-box bodies, `__box_lambda`'s descriptor, the emitter's
        -- `mkstr`/boxed-int writers) hold their operands in WASM LOCALS across
        -- the allocator call, and a local cannot be scanned — so they copy the
        -- operands into this fixed array first.  It is not a frame: it has no
        -- `next`, it never nests (the collector allocates nothing), and its
        -- slots sit at the same stride a frame's do, which is why the same
        -- `scanWords` walks it.
        staging =
            scanWords 1 gw (i64e (i32c fx.frameBase) ++ i64c 24 ++ [ 0x7C ]) (i32c stagingWords)

        -- 3. THE POISON WALK: every block from `gcBase` to the cursor, once.
        poisonWalk =
            (i32c fx.gcBase ++ lset 4)
                ++ loopWhile
                    (lget 4 ++ lget 1 ++ [ 0x4E ])
                    ((lget 4 ++ i32c fx.gcBase ++ [ 0x6B ] ++ i32c gshift ++ [ 0x76 ] ++ lset 5)
                        ++ (gget gStressMap ++ lget 5 ++ [ 0x6A, 0x2D, 0x00, 0x00 ] ++ lset 6)
                        ++ (load32 (addr32 (lget 4) 0) ++ lset 7)
                        ++ (load32 (addr32 (lget 4) wb) ++ lset 8)
                        ++ (lget 4 ++ i32c hdrBytes ++ [ 0x6A ] ++ lset 17)
                        ++ (gget gStressBlocks ++ i32c 1 ++ [ 0x6A ] ++ gset gStressBlocks)
                        ++ ifElseVoid (gget gStressMarkOnly ++ [ 0x45 ] ++ (lget 6 ++ i32c 2 ++ [ 0x47 ]) ++ [ 0x71 ])
                            (gget gStressPoisoned
                                ++ i32c 1
                                ++ [ 0x6A ]
                                ++ gset gStressPoisoned
                                ++ gget gStressPoisonTotal
                                ++ i32c 1
                                ++ [ 0x6A ]
                                ++ gset gStressPoisonTotal
                                ++ ifVoid (gget gStressFirst ++ [ 0x45 ])
                                    ((lget 4 ++ gset gStressFirst)
                                        ++ (lget 7
                                                ++ i32c l.heapKindShift
                                                ++ [ 0x76 ]
                                                ++ i32c l.heapKindMask
                                                ++ [ 0x71 ]
                                                ++ gset gStressFirstKind
                                           )
                                    )
                                ++ (gget gStressWords ++ lget 8 ++ [ 0x6A ] ++ gset gStressWords)
                                ++ localZero 9
                                ++ loopWhile
                                    (lget 9 ++ lget 8 ++ [ 0x4E ])
                                    (store32
                                        (i64e (lget 17) ++ i64e (lget 9) ++ i64c wb ++ [ 0x7E, 0x7C ])
                                        (i32c stressPoisonWord)
                                        ++ lget 9
                                        ++ i32c 1
                                        ++ [ 0x6A ]
                                        ++ lset 9
                                    )
                            )
                            (gget gStressMap ++ lget 5 ++ [ 0x6A ] ++ i32c 1 ++ [ 0x3A, 0x00, 0x00 ])
                        ++ (lget 7 ++ i32c 2 ++ [ 0x76 ] ++ i32c 4194303 ++ [ 0x71 ] ++ lset 16)
                        ++ (lget 16
                                ++ i32c 512
                                ++ [ 0x4A, 0x04, 0x7E ]
                                ++ (lget 16
                                        ++ i32c 512
                                        ++ [ 0x6B ]
                                        ++ i32c (4096 * wb)
                                        ++ [ 0x6C ]
                                        ++ i32c (4096 * wb)
                                        ++ [ 0x6A, 0xAC ]
                                   )
                                ++ [ 0x05 ]
                                ++ (lget 16 ++ i32c (8 * wb) ++ [ 0x6C, 0xAC ])
                                ++ [ 0x0B, 0xA7 ]
                                ++ lget 4
                                ++ [ 0x6A ]
                                ++ lset 4
                           )
                    )
    in
    List.concat
        [ -- the gates: an unarmed lane costs one global read
          ifVoid (gget gStressFlag ++ [ 0x45 ]) [ 0x0F ]
        , ifVoid (gget gStressMap ++ [ 0x45 ]) [ 0x0F ]
        , zero gStressBlocks
        , zero gStressMarked
        , zero gStressPoisoned
        , zero gStressWords
        , zero gStressFirst
        , zero gStressFirstKind
        , zero gStressRoots
        , zero gStressFrames
        , -- the cursor, and the used region's granule count
          w32 (gget 3)
        , lset 1
        , lget 1
        , i32c fx.gcBase
        , [ 0x6B ]
        , i32c gshift
        , [ 0x76 ]
        , lset 3
        , clearMarks
        , -- the globals block (absent -> no roots at all: every block poisons)
          (case Dict.get "rt_glob_addr" fx.imports of
            Just gi ->
                callIdx gi ++ [ 0xA7 ] ++ lset 10

            Nothing ->
                i32c 0 ++ lset 10
          )
        , ifVoid (lget 10) (List.concat [ valuesTab, registry, frames, staging ])
        , poisonWalk
        , gget gStressCollects
        , i32c 1
        , [ 0x6A ]
        , gset gStressCollects
        ]


{-| `__allocVector(count)`: the ELEMENT BODY of a vector — `count` 40-byte cells,
ZERO-FILLED (the runtime's `Rt.allocVector` memsets the body: "a vector body is
zero at birth on both arms", runtime.mid:5792).  The result is the body address,
which is what `RawAllocVector` means on the val arm (Mid.Qbe.Lower's
`midGcAllocSeatCall` loads payload word 0 of the seat's result).

Locals: 1 = p, 2 = i, 3 = end.
-}
allocVectorBody : Cell -> Bytes -> Bytes -> Bytes
allocVectorBody c hdrKind allocCall =
    List.concat
        [ hdrKind
        , lget 0
        , i64c c.size
        , [ 0x7E ]
        , allocCall
        , lset 1
        , lget 1
        , lget 0
        , i64c c.size
        , [ 0x7E, 0x7C ]
        , lset 3
        , lget 1
        , lset 2
        , [ 0x02, 0x40, 0x03, 0x40 ]
        , lget 2
        , lget 3
        , [ 0x5A, 0x0D, 0x01 ]
        , (if c.word == 8 then
            store64 (lget 2) (i64c 0)

           else
            store32 (lget 2) (i32c 0)
          )
        , lget 2
        , i64c c.word
        , [ 0x7C ]
        , lset 2
        , [ 0x0C, 0x00, 0x0B, 0x0B ]
        , lget 1
        ]


{-| `memory.size` as the i64 byte count of the memory.
-}
memBytes : Bytes
memBytes =
    [ 0x3F, 0x00, 0xAD ] ++ i64c 65536 ++ [ 0x7E ]


{-| A cell write shared by the scalar boxes: allocate 40 bytes into local 1,
write the tag and the payload words, return the cell.
-}
boxCell : RtLayout.ValLayout -> Bytes -> Int -> Int -> List Bytes -> Bytes
boxCell layout allocCall cell tag payloadWords =
    let
        c =
            cellOf layout
    in
    List.concat
        [ i64c c.size
        , allocCall
        , lset cell
        , store32 (lget cell) (i32c tag)
        ]
        ++ List.concat
            (List.indexedMap
                (\i w -> store64 (off (lget cell) (c.payload + c.word * i)) w)
                payloadWords
            )
        ++ lget cell


{-| `__box_string` / `__box_symbol`: copy the host's staging bytes into an
arena buffer, NUL-terminate it, and build the cell (tag 1 = string, 2 =
symbol).  Locals: 2 = buf, 3 = cell.
-}
boxText : RtLayout.ValLayout -> Bytes -> Int -> Bytes
boxText layout allocCall tag =
    let
        c =
            cellOf layout
    in
    List.concat
        [ lget 1
        , i64c 1
        , [ 0x7C ]
        , allocCall
        , lset 2
        , w32 (lget 2)
        , w32 (lget 0)
        , w32 (lget 1)
        , [ 0xFC, 0x0A, 0x00, 0x00 ]
        , store8 ([ 0x20 ] ++ Bin.u32 2 ++ lget 1 ++ [ 0x7C ]) (i32c 0)
        , i64c c.size
        , allocCall
        , lset 3
        , store32 (lget 3) (i32c tag)
        , store64 (off (lget 3) c.payload) (lget 2)
        , store64 (off (lget 3) (c.payload + c.word)) (lget 1)
        , lget 3
        ]


{-| `__box_cons(car, cdr)`: a pair array of two 40-byte cells, then the cons
cell whose payload words are the two element ADDRESSES.  Locals: 2 = pair,
3 = cell.
-}
boxCons : RtLayout.ValLayout -> Bytes -> Bytes
boxCons layout allocCall =
    let
        c =
            cellOf layout
    in
    List.concat
        [ i64c (2 * c.size)
        , allocCall
        , lset 2
        , w32 (lget 2)
        , w32 (lget 0)
        , i32c c.size
        , [ 0xFC, 0x0A, 0x00, 0x00 ]
        , w32 (off (lget 2) c.size)
        , w32 (lget 1)
        , i32c c.size
        , [ 0xFC, 0x0A, 0x00, 0x00 ]
        , i64c c.size
        , allocCall
        , lset 3
        , store32 (lget 3) (i32c layout.tagCons)
        , store64 (off (lget 3) c.payload) (lget 2)
        , store64 (off (lget 3) (c.payload + c.word)) (off (lget 2) c.size)
        , lget 3
        ]


{-| `__box_vector(n, args)`: the runtime's vector shape from n boxed element
cells — element 0 is the ADT's tag SYMBOL for a constructor value and just the
first element for a plain vector, because the runtime makes no distinction
(`Rt.con` builds the same {tag, args..} array `absvector` builds).  `args` is a
host-staged array of n pointers, allocated through `__alloc` too, so it comes out
of the same monotone arena as the element cells — nothing reclaims it (the
per-call reset window the old contract named is gone).

Locals: 2 = i, 3 = body, 4 = cell.
-}
boxVector : RtLayout.ValLayout -> Bytes -> Bytes
boxVector layout allocCall =
    let
        c =
            cellOf layout
    in
    List.concat
        [ lget 0
        , i64c c.size
        , [ 0x7E ]
        , allocCall
        , lset 3
        , i64c 0
        , lset 2
        , [ 0x02, 0x40, 0x03, 0x40 ]
        , lget 2
        , lget 0
        , [ 0x5A, 0x0D, 0x01 ]
        , w32 (elemAddr c (lget 3) (lget 2))
        , w32 (load64 (dynOff c (lget 1) (lget 2)))
        , i32c c.size
        , [ 0xFC, 0x0A, 0x00, 0x00 ]
        , lget 2
        , i64c 1
        , [ 0x7C ]
        , lset 2
        , [ 0x0C, 0x00, 0x0B, 0x0B ]
        , i64c c.size
        , allocCall
        , lset 4
        , store32 (lget 4) (i32c layout.tagVector)
        , store64 (off (lget 4) c.payload) (lget 3)
        , store64 (off (lget 4) (c.payload + c.word)) (lget 0)
        , lget 4
        ]


{-| The element ADDRESS of a vector/cons body: `base + 40*i`.
-}
elemAddr : Cell -> Bytes -> Bytes -> Bytes
elemAddr c base i =
    base ++ i ++ i64c c.size ++ [ 0x7E, 0x7C ]


{-| `address + word-index * 8` for a raw pointer array.
-}
dynOff : Cell -> Bytes -> Bytes -> Bytes
dynOff c base i =
    base ++ i ++ i64c c.word ++ [ 0x7E, 0x7C ]


-- ============================ ONE FUNCTION ============================


type alias Fx =
    { alloc : Maybe Int
    , helpers : Dict String Int
    , imports : Dict String Int
    , funcs : Dict String Int
    , arities : Dict String Int
    , statics : Dict String Int
    , -- GC U1: THE LAYOUT'S THREE BASES.  `cHeapBase`/`cHeapEnd` bound the raw
      -- region `__alloc`/`__malloc` bump (global 0); `gcBase` is the managed
      -- region `__allocK` bumps (global 3).  They replace the single `arena`,
      -- which was both.
      cHeapBase : Int
    , cHeapEnd : Int
    , gcBase : Int
    , -- GC U3: the reserved FRAME REGION's base (`frameBase` ..
      -- `frameBase + frameRegionBytesFor`), read by the host through `__fr_base`
      -- / `__fr_end` and bumped by the JS-side frame discipline.
      frameBase : Int
    , -- GC U1: THE MODULE'S DECLARED MEMORY MAXIMUM, in 64 KiB pages — the
      -- budget `pinnedMaxPages` names, or the number the caller passed for this
      -- program (`emitModuleAtWithPages` / `emitBoundaryModuleAtWithPages`, the
      -- host's `OSIER_MODULE_MB`).  Every region below is carved out of it.
      pages : Int
    , cells : Int
    , depth : Maybe Int
    , rawAbi : Set String
    , -- GC U5 (this unit): THE DECLARED PARAMETER CLASSES (`Mid.Rt.valParamsTable`),
      -- per key and per position: True for a `:val` parameter — a possible heap
      -- REFERENCE, which the module frame must mirror into a SCANNED slot — and
      -- False for the scalar classes (`word`/`int`/`bool`/`float`/`*T`), whose
      -- word the walker must never read: `Rt.gcMarkValue` DIES on tag 7
      -- ("unknown value tag in mark walk"), and a `word` parameter is exactly
      -- where such a word comes from.  A key absent from this dict is all-`:val`
      -- (the safe default, and what every front-end defun is).
      valParams : Dict String (List Bool)
    , -- W8b: TABLE SLOT for every name a `RawSym` may bake in — the reached
      -- defuns by key, then the synthesized dispatchers by name.  An empty table
      -- is a module emitted without one (W1's mode), and `RawSym`/`RawCallAgg`
      -- are refused there rather than pointed at a table that does not exist.
      table : Dict String Int
    , -- W8b: type key -> type SECTION index, so an indirect call can name its
      -- signature while the body is being emitted.
      types : Dict Int Int
    , -- VAL-REMOVAL V2/J2: WHICH VALUE REPRESENTATION this module models.  At
      -- `RtLayout.valLayout` (the 40-byte tagged cell) nothing below moves; at
      -- `RtLayout.word32Layout` (ONE 4-byte tagged word) every value-model seat
      -- reads the record.  `word32` is the instance test the width-dependent
      -- arms branch on, derived from the record so the two can never disagree.
      layout : RtLayout.ValLayout
    , word32 : Bool
    }


type alias St =
    { next : Int
    , index : Dict Int Int
    , fx : Fx
    , -- W4: is this expression in TAIL position (Mid.Ir marks a non-tail
      -- occurrence with `NoTail`)?  Only a tail self-call becomes a `br`, so the
      -- flag is the difference between the loop and a real wasm call.
      tail : Bool
    , -- the number of enclosing wasm BLOCKS (`if` bodies) between this site and
      -- the function's `loop` — the label depth a `br` needs.
      blocks : Int
    , -- W8e: the `st.blocks` value at every enclosing `Loop` node's site, the
      -- innermost first.  A `Loop` opens TWO wasm labels (a void `block` for
      -- `break` and a void `loop` for the back edge), so a `Break`/`Continue`
      -- inside one needs `(st.blocks - base)` plus the label it targets, and a
      -- self-tail `br` has to step over both labels of every enclosing Loop.
      loopBases : List Int
    , selfKey : String
    , selfArity : Int
    , -- W7a: the binders this defun's own `let`s proved to hold a RAW WORD —
      -- the mirror of `Mid.Qbe.Lower`'s `s.c.rawWord`, and the one fact that
      -- tells an `if`'s two condition CLASSES apart when the condition is a
      -- `Var`.  Populated at the binder (`emitLet`), read by `condClass`.
      rawWords : Dict Int ()
    , -- W8f: the binders IN SCOPE by NAME (a `Mid.Ir` binder carries both an
      -- id and the source name), the mirror of the QBE lane's `s.c.env`.  The
      -- ONE reader is the `fork` arm, which needs the exec leaf's own
      -- `argc`/`argv` operands at a site where the runtime passes neither (see
      -- that arm for why the name, and not a struct offset, is the anchor).
      names : Dict String Int
    , -- GC U4/PART B: the MODULE frame's slot state — every binder this defun
      -- binds (parameter or `let`) maps to one SLOT in the frame the entry
      -- pushes, and `nextSlot` is the next free one (it starts at the arity,
      -- because the parameters take slots 0..arity-1).  The frame's SIZE is
      -- this counter at the end of the body, which is why the push is emitted
      -- AFTER the body is built and prepended to it.
      slots : Dict Int Int
    , nextSlot : Int
    , -- GC U4/PART B (the cheap-lifetime unit's C1): THE RAW CELL AREA this
      -- defun has allocated IN ITS FRAME so far.  One per WORD of a `RawAllocN`
      -- (`RawAllocN n` advances it by n), and the frame's size is
      -- `slots + cells`: the cells sit ABOVE the scanned slots, so `live` still
      -- counts slots alone and the walker never reads a raw word.
      nextCell : Int
    , -- GC U5: THE `:val` PARAMETERS' (local index, slot) pairs, for the SELF-TAIL
      -- rewrite: a saturated self-call rewrites the parameters, and the frame's
      -- copies of the scanned ones have to be refreshed with them (`emitSelfTail`).
      paramSlots : List ( Int, Int )
    }


{-| SUBSET: a MULTI-FIELD record update inside a CLOSURE needs a base whose type
is KNOWN when the update is inferred.  The subset infers a lambda body BEFORE
unifying the lambda against the caller's argument type, so the `St` a
`\( bytes, st1 ) ->` pattern binds is still an unbound variable; a multi-field
update on it narrows the base to its FIRST field and the second is refused
(`record does not have field blocks` — real elm accepts the same code).  These
top-level spellings of the updates the closures make give the base a known type
and are otherwise the same expressions.
-}
ifBranchSt : St -> St -> Int -> St
ifBranchSt st st1 next =
    { st1 | next = next, blocks = st.blocks + 1, tail = st.tail }


ifElseSt : St -> St -> St
ifElseSt st st2 =
    { st2 | blocks = st.blocks + 1, tail = st.tail }


boolStepSt : St -> Int -> St
boolStepSt st1 next =
    { st1 | next = next, tail = False }


loopStepSt : St -> St -> Int -> St
loopStepSt st st1 next =
    { st1
        | next = next
        , tail = False
        , loopBases = st.blocks :: st.loopBases
    }


letStepSt : St -> St -> Binder -> Exp -> St
letStepSt st st1 binder value =
    let
        idx =
            st1.next

        raw =
            isRawWordExp st.fx st.rawWords value
    in
    { st1
        | next = idx + 1
        , index = Dict.insert binder.id idx st1.index
        , names = Dict.insert binder.name idx st1.names
        , -- GC U5: A RAW-WORD BINDER TAKES NO SLOT.  The frame is a root array the
          -- walker reads as Values; `isRawWordExp` is the same judgment `condClass`
          -- reads, so a binder this emitter already knows is a bare word is one the
          -- collector cannot use and must not scan (see `framePushBytes`).
          slots =
            if raw then
                st1.slots

            else
                Dict.insert binder.id st1.nextSlot st1.slots
        , nextSlot =
            if raw then
                st1.nextSlot

            else
                st1.nextSlot + 1
        , tail = st.tail
        , rawWords =
            if raw then
                Dict.insert binder.id () st1.rawWords

            else
                st1.rawWords
    }


{-| One defun -> its arity and its CODE BODY (the local declarations, the
expression, and the closing `end`; the enclosing code entry's length prefix is
the caller's).

W4 adds two wrappers, both in BOUNDARY mode only:

  * THE SELF-TAIL LOOP — node v26 has no wasm PTC (the tail-call opcode does not
    validate, MEASURED at plan time), so a saturated self-call in TAIL position
    re-enters a `loop` with the parameters rewritten instead of growing the
    stack.  A defun with no such call is emitted exactly as before: no loop, no
    extra bytes;
  * THE DEPTH GUARD — every entry bumps a global counter, and passing the pinned
    bound (`stackLimit`) calls a named diagnostic instead of dying in an engine
    trap.
-}
emitFunc : Fx -> Defun -> Result String ( Int, Bytes )
emitFunc fx defun =
    case synthesizedBody fx defun of
        -- W8d: a defun whose body this emitter REPLACES (the heap policy —
        -- `synthesizedKeys`) answers a whole (arity, body) here, guard and all.
        Just body ->
            body

        Nothing ->
            emitFuncFromTree fx defun


emitFuncFromTree : Fx -> Defun -> Result String ( Int, Bytes )
emitFuncFromTree fx defun =
    case defun.value of
        Lam lambda ->
            let
                arity =
                    List.length lambda.params

                -- GC U5: WHICH PARAMETERS ARE ROOTS.  A `:val` parameter may hold
                -- a heap reference, so it takes a SCANNED frame slot; a scalar
                -- one is not stored at all (see `framePushBytes`).  The slot map
                -- is dense over the scanned parameters, so `live` is exactly the
                -- number of Values the frame holds.
                paramFlags =
                    valParamFlags fx defun.key arity

                storedParams =
                    List.indexedMap (\i b -> ( b, i )) lambda.params
                        |> List.filter (\( _, i ) -> valAt paramFlags i)
                        |> List.map (\( b, i ) -> { binder = b, local = i, slot = 0 })
                        |> List.indexedMap (\slot p -> { p | slot = slot })

                paramsById =
                    Dict.fromList (List.map (\p -> ( p.binder.id, p.slot )) storedParams)

                st0 =
                    { next = arity
                    , index = Dict.fromList (List.indexedMap (\i b -> ( b.id, i )) lambda.params)
                    , fx = fx
                    , tail = True
                    , blocks = 0
                    , loopBases = []
                    , selfKey = defun.key
                    , selfArity = arity
                    , rawWords = Dict.empty
                    , names = Dict.fromList (List.indexedMap (\i b -> ( b.name, i )) lambda.params)
                    , slots = paramsById
                    , nextSlot = Dict.size paramsById
                    , nextCell = 0
                    , paramSlots =
                        List.map (\( i, slot ) -> ( i, slot ))
                            (List.indexedMap (\i p -> ( p.local, i )) storedParams)
                    }
            in
            emitExp st0 lambda.body
                |> Result.map
                    (\( bodyBytes, st1 ) ->
                        let
                            loops =
                                hasSelfTail defun.key arity lambda.body

                            core =
                                if loops then
                                    -- W7a: THE LOOP'S TYPE.  A `br` back to a
                                    -- loop must carry the loop's RESULT, and a
                                    -- self-tail restart has no result to
                                    -- carry — so the loop is VOID and an outer
                                    -- `block (result i64)` owns the function's
                                    -- value: the body leaves the i64 on the
                                    -- stack and `br 1` carries it OUT of the
                                    -- loop into the block (a void loop cannot
                                    -- pass a value through its own `end`, and a
                                    -- `br` to the loop cannot supply one it does
                                    -- not have yet — the two shapes MEASURED
                                    -- invalid before this one).  The self-tail
                                    -- `br` depths are unchanged: the block sits
                                    -- OUTSIDE the loop, so `st.blocks` still
                                    -- counts only the `if`s.  The `unreachable`
                                    -- after the loop's `end` is what makes the
                                    -- block's end type-check: the validator
                                    -- treats a loop's `end` as a REACHABLE
                                    -- fall-through with the loop's (void) result,
                                    -- so without it the block would end with an
                                    -- empty stack (`type mismatch in block,
                                    -- expected [i64] but got []`).  And the
                                    -- PREVIOUS shape declared the loop
                                    -- `(result i64)`, so every module containing
                                    -- a `recur` defun failed
                                    -- `WebAssembly.validate` with `type mismatch
                                    -- in br, expected [i64] but got []` (p2pad,
                                    -- whose `Rt.repeat`/`Rt.joinFill` reach
                                    -- `recur`); no reached defun had a self-tail
                                    -- before W7a, which is why it was never
                                    -- seen.
                                    [ 0x02, 0x7E, 0x03, 0x40 ]
                                        ++ bodyBytes
                                        ++ [ 0x0C ]
                                        ++ Bin.u32 1
                                        ++ [ 0x0B, 0x00, 0x0B ]

                                else
                                    bodyBytes

                            -- GC U4/PART B: THE MODULE FRAME.  The push is
                            -- built HERE, after the body, because its size is
                            -- the slot count the body turned out to need; it is
                            -- prepended, so the emitted order is
                            -- locals, guard, push, body, pop, result.
                            frameSlots =
                                st1.nextSlot

                            frameOnHere =
                                frameOn fx

                            frameTmp =
                                st1.next + 1

                            ( extra, wrapped ) =
                                if frameOnHere then
                                    ( 2
                                    , guardForFx fx
                                        ++ framePushBytes fx frameTmp
                                            (List.indexedMap (\slot p -> ( p.local, slot )) storedParams)
                                            frameSlots
                                            st1.nextCell
                                        ++ core
                                        ++ lset st1.next
                                        ++ (case fx.depth of
                                                Just depthIdx ->
                                                    [ 0x23 ] ++ Bin.u32 depthIdx ++ i64c 1 ++ [ 0x7D, 0x24 ] ++ Bin.u32 depthIdx

                                                Nothing ->
                                                    []
                                           )
                                        ++ framePopBytes fx frameSlots st1.nextCell
                                        ++ lget st1.next
                                        ++ [ 0x0B ]
                                    )

                                else
                                    wrapBody fx st1.next core

                            locals =
                                st1.next - arity + extra
                        in
                        ( arity
                        , localGroups
                            (if locals <= 0 then
                                []

                             else
                                [ locals ]
                            )
                            ++ wrapped
                        )
                    )

        _ ->
            Err ("wasm: defun " ++ defun.key ++ " is not a Lam (every program defun is one — Mid.Ir's header)")


{-| The entry half of the depth guard: `depth = depth + 1`, and if the counter
passed the pinned bound, call the named diagnostic (an import that writes to
stderr and exits).  `emitFunc` decrements it on the normal exit path; a `br`
back to a self-tail loop does not decrement, which is right — the frame is still
live.
-}
guardBody : Fx -> Int -> Bytes
guardBody fx depthIdx =
    case Dict.get "osier_stack_overflow" fx.imports of
        Nothing ->
            []

        Just diagIdx ->
            [ 0x23 ]
                ++ Bin.u32 depthIdx
                ++ i64c 1
                ++ [ 0x7C, 0x24 ]
                ++ Bin.u32 depthIdx
                ++ [ 0x23 ]
                ++ Bin.u32 depthIdx
                ++ i64c stackLimit
                ++ [ 0x55, 0x04, 0x40 ]
                ++ callIdx diagIdx
                ++ [ 0x1A, 0x0B ]


{-| THE PINNED WASM STACK BOUND, in nested wasm frames — ONE number, MEASURED on
this host (node v26.13.1), laddered three ways:

  * a hand-built module with a THIN frame (1 param, no locals): returns at
    13,906 nested frames and traps at 13,937;
  * a hand-built module with a FAT frame (3 params + 20 i64 locals): returns at
    4,031 and traps at 4,062 — the frame size is what moves the ceiling, by
    about 4x between these two shapes;
  * the EMITTED code: a user `.mid` defun recursing non-tail (`Deep.count`,
    1 param, a few temps) returns at 64,000 and dies at 96,000, where node
    reports the overflow as the SAME catchable `RangeError` the JS arm's budget
    produces — so the failure is loud either way, but the depth is not a number
    the language can promise.

The pin is therefore set at HALF the fattest measured ceiling: any emitted frame
shape gets a NAMED diagnostic well before the engine's own check, which is the
whole point (an unpinned guard cannot tell a loud failure from a correct answer).
WHAT IT BOUNDS: NON-TAIL recursion only — a self-tail call is a `loop` and
consumes no frames (MEASURED: `Deep.tailsum` at 1,000 iterations, and the
printer's own pvNeed/pvRec/fEmit chains, all loops).
-}
stackLimit : Int
stackLimit =
    2000


-- ============================ W8d: THE HEAP POLICY ============================
-- TWO defuns of the runtime's reach have their BODY REPLACED here rather than
-- lowered from their `Mid.Ir` tree, and each replacement is the statement of a
-- decision from the W8 plan (§2(b), W8d):
--
--   * `Rt.gcAlloc` — the runtime's allocation door.  The val arm's body is a
--     REGION allocator (`gcInit` mmaps a region and the body bumps, collects,
--     grows and writes a GC header and a block-map byte).  This backend has ONE
--     allocator — the boundary's bump heap over linear memory — and no
--     collector, so the region is a concept it does not have.  The body here
--     takes the SAME block shape from that heap instead: `2 + count + 4*count*
--     kind` words (the val arm's `total`), the body at block+16 (the val arm
--     returns `cursor`, whose header occupies the 16 bytes below it), and a
--     `:val` cell (tag 0, payload word 0 = the body) as the answer, because
--     every caller reads `payload(v, 0)`.
--
--     THE FLOOR DECISION, stated: this allocation comes from `__malloc`, the
--     IMMORTAL half of the bump heap, not from `__alloc`.  The floor (global 2)
--     is where `__reset`'s rewind used to cut, so `__alloc`'s blocks were the
--     boundary's boxes — they lived inside one call by construction (the
--     box-call-unbox convention, §2 D3).  The rewind is a NO-OP now (the arena
--     is monotone), so both halves are immortal; the choice is kept for the
--     record and for the marker a host GC would reclaim above.  A runtime heap
--     object is the opposite of a transient box: the intern table, a stream
--     cell, a closure a global holds — it is read in LATER boundary calls, and
--     the native arm's collector is free to keep it forever.  So the split is
--     the same one
--     `malloc`/`__malloc` already made (W7c), applied to the runtime's own
--     allocations: `gcAlloc` advances the floor exactly as `__malloc` does.
--     The consequence is honest and is what `pinnedMaxPages` is about: NOTHING
--     THIS ARM ALLOCATES IS EVER RECLAIMED, so the ceiling is a run budget.
--
--   * `Rt.collect` — a DOCUMENTED NO-OP returning nil, which is the same
--     statement `WithRoots` already makes one layer up (W7b: "the GC rooting
--     discipline, which is a documented no-op on every backend that roots a
--     whole frame ... this backend has no collector at all").  Collecting is
--     not merely unnecessary here, it is UNSOUND: the JS host holds i32 box
--     pointers across the boundary and the runtime's 33031-slot root array is
--     not registered with anything (the door `Mid.Ir`'s GC-rooting note at
--     :80-105 describes), so a collector that MOVED an object would leave both
--     sides reading the old address.  The nil it answers is the value the val
--     arm's own callers discard (`payload(call Rt.collect(..), 0)` reads 0).
--
--   * `Rt.gcInit` [W8e] — the region allocator's INIT, replaced by "publish a
--     non-zero region word and answer it".  The real body mmaps a collector
--     region of hundreds of MiB — a reservation this arm neither has nor
--     needs, since the collector it initialises is the no-op above.  See
--     `gcInitCore` for what is kept and what is dropped.
--
--     THIS STOP IS DEFENSIVE, NOT EXERCISED (MEASURED at 92993c6, the W8e
--     rescue): with the key REMOVED every one of the 177-row sweep's 151
--     artifacts is BYTE-IDENTICAL, and no artifact imports `mmap` either way —
--     so no served row reaches `Rt.gcInit` today (the val arm's allocation goes
--     through the `allocvec`/`mkval`/`allocraw` nodes, not through the
--     `Rt.alloc*` seats).  It stays because the stop is what keeps the walk out
--     of the region collector's half the day something does reach it.
--
-- WHY THIS IS SAFE TO DO BY KEY.  `synthesizedKeys` is the one list, and
-- `Mid.WasmModule`'s seed walk STOPS at those keys: a defun whose body this
-- emitter replaces contributes no call edges, because its emitted body calls
-- only the bump heap.  Without that, seeding `Rt.gcAlloc` would drag in the
-- region collector's half of the runtime (`gcAllocGo`/`gcSweep`/...), which the
-- replacement exists precisely so an artifact never carries — and the walk that
-- SEEDS a tree is not the walk that replaces it.  (The `RawMkNumAssert` nodes
-- that half carries are ported now — see the `RawMkNumAssert` arm — but porting
-- a node is not a reason to link the defuns the replacement leaves out.)  The
-- same stop keeps `Rt.gcInit`'s `mmap`/`memset` seats out of an artifact that
-- reaches it (W8e) — no served row does today (see the bullet above).
synthesizedKeys : List String
synthesizedKeys =
    -- GC U4/PART A: ONE COLLECTOR.  `Rt.gcAlloc` and `Rt.collect` are NO LONGER
    -- replaced — both lower from their runtime.mid trees, which is what makes
    -- the mid-runtime's mark/sweep the js lane's real collector (W716 MEASURED
    -- the whole collector lowering: 28 reached keys, +36 KB, validates and
    -- runs).  The one key left is `Rt.gcInit`, and what replaces it is not a
    -- bump body but a LANE THUNK: the emitter's only hook for "this defun's
    -- implementation is the other lane's" is this list, so `Rt.gcInit` forwards
    -- to the runtime.mid seat `Rt.gcInitJs` (see `synthesizedBody` below), whose
    -- body installs the Region the emitter's own layout reserved.  The
    -- sub-key's real body is NOT lowered: it mmaps, which the js host has no
    -- seat for.
    [ "Rt.gcInit" ]


{-| GC U4/PART A: THE LANE THUNK.  `synthesizedBody` still stops at
`synthesizedKeys` for the reach walk (that is what keeps `mmap` and the native
region carve out of an artifact), but the body it answers for `Rt.gcInit` is a
single `local.get 0; call Rt.gcInitJs; end` — the runtime.mid seat that installs
this lane's Region from the layout words the emitter publishes (the agreement,
stated at `gcLayoutWords`).  `Rt.gcInitJs` is seeded by `Mid.WasmModule.bootSeeds`
for exactly the same reason `Rt.gcAlloc` was: a synthesized defun contributes no
call edges, so nothing else would put it in the module.
-}
synthesizedBody : Fx -> Defun -> Maybe (Result String ( Int, Bytes ))
synthesizedBody fx defun =
    if defun.key == "Rt.gcInit" then
        Just
            (case Dict.get "Rt.gcInitJs" fx.funcs of
                Just idx ->
                    Ok ( 1, localGroups [] ++ lget 0 ++ callIdx idx ++ [ 0x0B ] )

                Nothing ->
                    Err "wasm: Rt.gcInit forwards to Rt.gcInitJs, which the seed set must carry (Mid.WasmModule.bootSeeds)"
            )

    else
        Nothing


{-| W8e: the code word a JS-half closure's descriptor carries — at the VAL arm
only, since F2-PROPER.  At the w32 (WORD) arm the descriptor's word 0 is
`0 - cell` instead (see `__box_lambda`'s seat): the host has to be handed the
CELL whose captures it reads, and the desc's code word is the one word both
dispatchers forward.  The constant keeps its meaning — a table slot is a
non-negative index into the function table, so a NEGATIVE code word means "this
body lives in the JS half" — and it is still exactly what `rt_callN` tests.
-}
hostCodeMarker : Int
hostCodeMarker =
    -1


{-| The depth guard's two halves around a body: the entry bump (and the named
diagnostic past `stackLimit`), and the exit decrement.  `temp` is the local the
exit path stages the result in — the emitter's `st.next` for a lowered defun,
and the last core local + 1 for a synthesized body.  The answer is the number of
EXTRA locals the wrapper needs and the wrapped body.
-}
wrapBody : Fx -> Int -> Bytes -> ( Int, Bytes )
wrapBody fx temp core =
    case fx.depth of
        Nothing ->
            ( 0, core ++ [ 0x0B ] )

        Just depthIdx ->
            ( 1
            , guardBody fx depthIdx
                ++ core
                ++ lset temp
                ++ [ 0x23 ]
                ++ Bin.u32 depthIdx
                ++ i64c 1
                ++ [ 0x7D, 0x24 ]
                ++ Bin.u32 depthIdx
                ++ lget temp
                ++ [ 0x0B ]
            )


{-| Does this body contain a saturated SELF call in TAIL position?  `NoTail`
marks a non-tail occurrence (and anything inside an argument/operand is not a
tail position by construction), so the walk stops at `NoTail` and descends only
through the forms whose body IS the tail: `Let`'s body and both `If` branches.
-}
hasSelfTail : String -> Int -> Exp -> Bool
hasSelfTail key arity exp =
    case exp of
        NoTail _ ->
            False

        Let block ->
            hasSelfTail key arity block.body

        If block ->
            hasSelfTail key arity block.thenBranch || hasSelfTail key arity block.elseBranch

        App app ->
            case app.fn of
                GRef ref ->
                    ref.key == key

                _ ->
                    False

        -- A WORD-ABI self-call (`return call Rt.x(i + 1)`) is a `RawCall`, not an
        -- `App`, and it is the shape every one of the runtime's recursive
        -- walkers is written in — so a body that recurses only that way is one
        -- the loop wrapper has to be emitted for (`RawCall` below is the site
        -- that branches to it).
        Unsafe (RawCall r) ->
            r.sym == key && List.length r.args == arity

        Unsafe (RawTailCall r) ->
            case r.target of
                _ ->
                    False

        _ ->
            False



{-| Local declarations: one group of `n` i64 locals per entry (every local in
this emitter is i64).
-}
localGroups : List Int -> Bytes
localGroups groups =
    Bin.vec (List.map (\n -> Bin.u32 n ++ [ 0x7E ]) groups)


-- ============================ EXPRESSIONS ============================


emitExp : St -> Exp -> Result String ( Bytes, St )
emitExp st exp =
    let
        c =
            cellOf st.fx.layout
    in
    case exp of
        Lit (LNumber n) ->
            Ok ( i64c n, st )

        -- W4: a STRING/SYMBOL literal is a static byte sequence plus a heap cell
        -- that points at it — the QBE lane's `storeValueCell` cell over a
        -- content-keyed `str:` data def (Mid.Qbe.Lower:10308).  The bytes live
        -- in this module's data segment (`layoutStatics`), so nothing is copied
        -- and nothing can move.
        -- J4b: THE KIND CODE IS THE MODULE CONSTANT, not the instance's TAG
        -- FIELD.  At `word32Layout` `layout.tagSymbol` is 1 (the heap pointer
        -- tag), so a w32 symbol cell's header said "kind 1" — a STRING — and
        -- `Rt.=`'s symbol arm was skipped for the string arm, which died on the
        -- shape (MEASURED: `Rt.=` trapped inside `affinev`).  The val values are
        -- unchanged: on the val arm the two names are the same integers.
        Lit (LString s) ->
            emitStaticCell st RtLayout.tagString s (List.length (Bin.utf8Bytes s))

        Lit (LSymbol s) ->
            emitStaticCell st RtLayout.tagSymbol s 0

        -- W4: a boolean literal is a canonical boxed boolean (`reboxBoolean`'s
        -- shape: tag 3, payload 1/0).
        --
        -- J4b AT w32: it is the `tagTrue`/`tagFalse` IMMEDIATE — no cell, no
        -- allocation, and the encoding `$cond`/`isFalse` test.
        Lit (LBoolean b) ->
            if st.fx.word32 then
                Ok
                    ( i64c
                        (if b then
                            st.fx.layout.tagTrue

                         else
                            st.fx.layout.tagFalse
                        )
                    , st
                    )

            else
                case st.fx.alloc of
                    Nothing ->
                        refuse "a boolean literal (the heap — this module was emitted without the boundary helpers)"

                    Just allocIdx ->
                        let
                            cell =
                                st.next
                        in
                        Ok
                            ( i64c c.size
                                ++ callIdx allocIdx
                                ++ lset cell
                                ++ store32 (lget cell) (i32c st.fx.layout.tagBoolean)
                                ++ store64 (off (lget cell) c.payload) (i64c (if b then 1 else 0))
                                ++ lget cell
                            , { st | next = cell + 1 }
                            )

        Lit lit ->
            refuse ("the literal " ++ litLabel lit ++ " (this emitter lowers word and static string/symbol literals only)")

        Var id ->
            case Dict.get id st.index of
                Just i ->
                    Ok ( lget i, st )

                Nothing ->
                    Err
                        ("wasm: unbound binder id "
                            ++ ByteString.fromInt id
                            ++ " (a Var with no local — a tree this emitter did not build)"
                        )

        NoTail inner ->
            -- `NoTail` is Mid.Ir's "this occurrence is NOT a tail call" marker
            -- (the `recur` form's non-tail spellings).  The flag is what keeps a
            -- self call from being rewritten into a `br` that would skip the
            -- code after it.
            emitExp { st | tail = False } inner

        Let block ->
            emitLet st block.binders block.body

        If block ->
            emitIf st block

        ShortOr block ->
            emitShortOr st block

        ShortAnd block ->
            emitShortAnd st block

        Loop block ->
            emitLoop st block

        Break ->
            case st.loopBases of
                base :: _ ->
                    -- `br` to the enclosing Loop's EXIT block: the labels
                    -- between this site and that block are the `if`s opened
                    -- inside the loop body, and the block sits just outside the
                    -- loop — one more than the loop itself.
                    Ok ( [ 0x0C ] ++ Bin.u32 (st.blocks - base + 1) ++ [ 0x00 ], st )

                [] ->
                    refuse "Break (a break outside any loop — the surface checker must reject this first)"

        Continue ->
            case st.loopBases of
                base :: _ ->
                    -- `br` to the loop's TOP (the condition test), which is what
                    -- makes a `for`'s step part of the body (C semantics).
                    Ok ( [ 0x0C ] ++ Bin.u32 (st.blocks - base) ++ [ 0x00 ], st )

                [] ->
                    refuse "Continue (a continue outside any loop — the surface checker must reject this first)"

        App app ->
            emitApp st app

        Unsafe node ->
            emitUnsafe { st | tail = False } node

        other ->
            refuse (expLabel other)


{-| A static byte sequence's `:val` cell: tag, the DATA SEGMENT address, and
(for a string) the byte length — the val arm's `[byte pointer, length]` payload.
-}
emitStaticCell : St -> Int -> String -> Int -> Result String ( Bytes, St )
emitStaticCell st tag str len =
    let
        c =
            cellOf st.fx.layout
    in
    case ( st.fx.alloc, Dict.get str st.fx.statics ) of
        ( Just allocIdx, Just addr ) ->
            let
                cell =
                    st.next

                -- J4b: AT w32 the literal is a code-`tag` block whose body
                -- units 0/1 are the static's address and length (`__box_string`'s
                -- shape, and the shape every w32 reader expects).  The val arm's
                -- 40-byte cell is built otherwise — untouched.
                wordCell =
                    i64c (wordHdrInt st.fx tag)
                        ++ i64c (2 * st.fx.layout.wordBytes)
                        ++ callIdx
                            (Maybe.withDefault 0 (Dict.get "__allocK" st.fx.helpers))
                        ++ lset cell
                        ++ store32 (lget cell) (i32c addr)
                        ++ store32 (off (lget cell) st.fx.layout.wordBytes) (i32c len)
                        -- GC U1: `cell` is the BODY (`__allocK` answers two
                        -- words past the header), so the tag goes on it alone.
                        ++ lget cell
                        ++ i64c (RtLayout.heapPtrTag st.fx.layout)
                        ++ [ 0x84, 0xA7, 0xAC ]
            in
            Ok
                ( if st.fx.word32 then
                    wordCell

                  else
                    i64c c.size
                        ++ callIdx allocIdx
                        ++ lset cell
                        ++ store32 (lget cell) (i32c tag)
                        ++ store64 (off (lget cell) c.payload) (i64c addr)
                        ++ store64 (off (lget cell) (c.payload + c.word)) (i64c len)
                        ++ lget cell
                , { st | next = cell + 1 }
                )

        ( Nothing, _ ) ->
            refuse "a static string literal (the heap — this module was emitted without the boundary helpers)"

        ( _, Nothing ) ->
            refuse
                ("the static string \""
                    ++ str
                    ++ "\" (it is not in this module's data segment — the data layout and the tree disagree)"
                )


{-| `fn args`: a saturated application.  Two shapes are lowered:
  * a SELF call in tail position -> `br` to the defun's `loop` with the
    parameters rewritten (the `recur` idiom, W4's PTC substitute);
  * any other saturated call to a defun of THIS module -> a direct wasm `call`
    (the callee is in `fx.funcs` by construction: the reach put it there).
An under-applied application would need a closure, and a call to a key this
compile did not emit is a dangling reference; both are refused by name.
-}
emitApp : St -> { fn : Exp, args : List Exp } -> Result String ( Bytes, St )
emitApp st app =
    case app.fn of
        GRef ref ->
            if List.length app.args /= arityOf st ref.key then
                refuse
                    ("the under- or over-applied call to "
                        ++ ref.key
                        ++ " (a closure value — plan §2 D3(iii) is not ported)"
                    )

            else if ref.key == st.selfKey && st.tail then
                emitSelfTail st app.args

            else
                case Dict.get ref.key st.fx.funcs of
                    Nothing ->
                        refuse
                            ("the call to "
                                ++ ref.key
                                ++ " (not a defun of the emitted module — the reach and the App edge disagree)"
                            )

                    Just idx ->
                        emitExps { st | tail = False } app.args
                            |> Result.map
                                (\( argBytes, st1 ) ->
                                    ( List.concat argBytes ++ callIdx idx, st1 )
                                )

        _ ->
            refuse "an application whose callee is not a GRef (a computed function value — plan §2 D3(iii))"


arityOf : St -> String -> Int
arityOf st key =
    case Dict.get key st.fx.arities of
        Just n ->
            n

        Nothing ->
            -1


{-| A defun's parameter count (every program defun is a `Lam`).
-}
arityOfDefun : Defun -> Int
arityOfDefun defun =
    case defun.value of
        Lam lambda ->
            List.length lambda.params

        _ ->
            0


{-| The self-tail rewrite: evaluate every argument into a FRESH local (so an
argument may read a parameter's old value), assign the parameters, and branch
back to the `loop`.  The branch's label depth is the number of `if` blocks the
site sits inside (`st.blocks`), because the loop is the function's outermost
block.
-}
emitSelfTail : St -> List Exp -> Result String ( Bytes, St )
emitSelfTail st args =
    let
        slots =
            List.indexedMap (\i _ -> st.next + i) args
    in
    emitExpsInto st slots args
        |> Result.map
            (\( argBytes, st1 ) ->
                ( argBytes
                    ++ List.concat
                        (List.indexedMap
                            (\i slot -> lget slot ++ lset i)
                            slots
                        )
                    ++ List.concat
                        (List.map
                            (\( local, slot ) -> frameSlotStore st.fx slot (lget local))
                            st.paramSlots
                        )
                    ++ [ 0x0C ]
                    ++ Bin.u32 (st.blocks + 2 * List.length st.loopBases)
                , st1
                )
            )


{-| Emit each expression into its OWN pre-assigned local, in order.
-}
emitExpsInto : St -> List Int -> List Exp -> Result String ( Bytes, St )
emitExpsInto st slots exps =
    case ( slots, exps ) of
        ( slot :: moreSlots, e :: moreExps ) ->
            emitExp { st | tail = False }
                e
                |> Result.andThen
                    (\( bytes, st1 ) ->
                        emitExpsInto { st1 | next = max st1.next (slot + 1) } moreSlots moreExps
                            |> Result.map
                                (\( rest, st2 ) -> ( bytes ++ lset slot ++ rest, st2 ))
                    )

        _ ->
            Ok ( [], st )



{-| `if` over a CONDITION whose class this emitter now TELLS, the way
`Mid.Qbe.Lower`'s `condTest` does: a mid tree's condition is a RAW WORD when the
tree says so and a BOXED BOOLEAN otherwise.  W3 classified structurally and
refused anything it could not see (a `Var`, a call result), which is what left
the record/I-O seats refused; W7a carries the fact instead.

The two classes, and where each test comes from:

  * a BOXED BOOLEAN — `RawMkValue` at the layout's boolean tag, `ShortOr` /
    `ShortAnd` / `NotEqual`, and EVERY other shape (`Mid.Qbe.Lower.condTest`'s
    `_ -> ValTest` default: a call result, a `let`-bound `:val`, …) — is tested
    `tag==3 && payload==0` (MEASURED in Rt.number?'s val-arm .ssa);
  * a RAW WORD TEST — the word-producing `Unsafe` nodes of
    `Mid.Qbe.Lower.isWordCondNode` (`RawCmp`, `RawBin`, `RawUn`, `RawTagIs`,
    the payload/byte/vector readers, `RawCallRaw`, …), a numeric literal, and a
    `Var` whose binder this defun proved to hold a raw word — is tested against
    zero.

MIRRORED, NOT RE-DERIVED: both halves are `condTest`/`isWordCondNode` copied,
including the default.  One consequence is deliberate: `RawFltCmp` is absent
from `isWordCondNode` (the checker rejects a `:float` condition), so it lands on
the boxed default exactly as it does in the QBE lane.
-}
emitIf : St -> { cond : Exp, thenBranch : Exp, elseBranch : Exp, falseLabel : String, endLabel : String } -> Result String ( Bytes, St )
emitIf st block =
    let
        slot =
            st.next
    in
    case condClass st block.cond of
        CondBoxedBool ->
            emitExp { st | tail = False } block.cond
                |> Result.andThen
                    (\( condBytes, st1 ) ->
                        emitExp (ifBranchSt st st1 (slot + 1)) block.thenBranch
                            |> Result.andThen
                                (\( thenBytes, st2 ) ->
                                    emitExp (ifElseSt st st2) block.elseBranch
                                        |> Result.map
                                            (\( elseBytes, st3 ) ->
                                                ( condBytes
                                                    ++ lset slot
                                                    ++ isFalse st.fx.layout slot
                                                    ++ ifShape elseBytes thenBytes
                                                , -- GC U4/PART B: THE FRAME'S SIZE IS
                                                  -- THE MAX OVER BOTH BRANCHES.  The two
                                                  -- arms bind their OWN slots from the
                                                  -- same starting counter (they are
                                                  -- exclusive, so a shared number is
                                                  -- correct), but the state this merge
                                                  -- keeps is the ELSE arm's — so without
                                                  -- the max, a THEN arm with more binders
                                                  -- than the ELSE arm stores slots PAST
                                                  -- the frame the entry reserved, which
                                                  -- lands in the parent frame (MEASURED:
                                                  -- `Rt.apply-at`'s handle came back as a
                                                  -- frame address).
                                                  { st3
                                                    | blocks = st.blocks
                                                    , nextSlot = max st2.nextSlot st3.nextSlot
                                                    , nextCell = max st2.nextCell st3.nextCell
                                                  }
                                                )
                                            )
                                )
                    )

        CondWordTest ->
            emitExp { st | tail = False } block.cond
                |> Result.andThen
                    (\( condBytes, st1 ) ->
                        emitExp (ifBranchSt st st1 (slot + 1)) block.thenBranch
                            |> Result.andThen
                                (\( thenBytes, st2 ) ->
                                    emitExp (ifElseSt st st2) block.elseBranch
                                        |> Result.map
                                            (\( elseBytes, st3 ) ->
                                                -- `i64.eqz` -> an i32 "is the test
                                                -- false", the same shape the boxed
                                                -- arm feeds the `if`.
                                                ( condBytes ++ [ 0x50 ] ++ ifShape elseBytes thenBytes
                                                , { st3
                                                    | blocks = st.blocks
                                                    , nextSlot = max st2.nextSlot st3.nextSlot
                                                    , nextCell = max st2.nextCell st3.nextCell
                                                  }
                                                )
                                            )
                                )
                    )


{-| `Loop { cond, body }` — the B4 loop family (`Mid.Ir`:228), whose QBE shape is

    @loopN: <cond test>  jnz @exitN
    @bodyN: <body>       jmp @loopN
    @exitN: <the continuation>

and whose wasm shape is the same three blocks, spelled with the two labels wasm
gives a loop:

    block                     ;; the BREAK target   (br 1 from the top)
      loop                    ;; the back edge      (br 0)
        <cond> <is-false> br_if 1
        <body>
        br 0
      end
    end
    <a nil cell>              ;; the node's value

THE CONDITION IS TESTED WITH `emitIf`'s OWN two classes (`condClass`), and the
`br_if` is on "is the test FALSE" — the same polarity `ifShape`'s first slot
carries, so the two control forms can never disagree about what a false
condition is.

WHY THE BODY IS EMITTED ONCE (Mid.Ir's INIT-ONCE rule): a binder declared in
the body is initialised once per ENTRY to the block and the back edge re-enters
at the CONDITION, never at the declarations — which is exactly what the QBE
arm's labels give, and why the node is not desugared to `if { body; recur }`.

THE VALUE IS DEAD in every surface use (Mid.Ir says so, and the QBE arm stores
`nil` into the dest slot to keep a scanned frame slot from holding garbage), so
it is one nil cell from the bump heap: it must be a valid `:val` pointer because
a `let` binder would hold it, and it costs one allocation per loop ENTRY, not
per iteration.
-}
emitLoop : St -> { cond : Exp, body : Exp } -> Result String ( Bytes, St )
emitLoop st block =
    let
        slot =
            st.next
    in
    case st.fx.alloc of
        Nothing ->
            refuse "Loop (its value is a nil cell — this module was emitted without the boundary helpers)"

        Just allocIdx ->
            emitExp { st | tail = False } block.cond
                |> Result.andThen
                    (\( condBytes, st1 ) ->
                        emitExp
                            (loopStepSt st st1 (slot + 1))
                            block.body
                            |> Result.map
                                (\( bodyBytes, st2 ) ->
                                    ( [ 0x02, 0x40, 0x03, 0x40 ]
                                        ++ condBytes
                                        ++ (case condClass st block.cond of
                                                CondBoxedBool ->
                                                    lset slot ++ isFalse st.fx.layout slot

                                                CondWordTest ->
                                                    [ 0x50 ]
                                           )
                                        ++ [ 0x0D, 0x01 ]
                                        ++ bodyBytes
                                        ++ [ 0x0C, 0x00, 0x0B, 0x0B ]
                                        ++ (if st.fx.word32 then
                                                -- J4b: a word-arm nil IS the
                                                -- `tagNil` immediate, so the node's
                                                -- dead value costs no allocation and
                                                -- there is no cell to zero.
                                                i64c st.fx.layout.tagNil

                                            else
                                                i64c (cellOf st.fx.layout).size
                                                    ++ callIdx allocIdx
                                                    ++ lset slot
                                                    ++ store32 (lget slot) (i32c st.fx.layout.tagNil)
                                                    ++ store64 (off (lget slot) (cellOf st.fx.layout).payload) (i64c 0)
                                                    ++ lget slot
                                           )
                                    , { st2 | loopBases = st.loopBases }
                                    )
                                )
                    )


{-| The `if` block both arm shapes share: `(if (false?) then <source-else>
else <source-then>)`, an i64 result.
-}
ifShape : Bytes -> Bytes -> Bytes
ifShape elseBytes thenBytes =
    [ 0x04, 0x7E ] ++ elseBytes ++ [ 0x05 ] ++ thenBytes ++ [ 0x0B ]


type CondClass
    = CondBoxedBool
    | CondWordTest


{-| `Mid.Qbe.Lower.condTest` mirrored (see `emitIf`): word iff the tree says
word, boxed otherwise.  Total on purpose — there is no third answer, so there is
nothing left to refuse.
-}
condClass : St -> Exp -> CondClass
condClass st exp =
    case exp of
        NoTail inner ->
            condClass st inner

        Lit (LNumber _) ->
            CondWordTest

        Lit (LNumberBig _) ->
            CondWordTest

        Var id ->
            if Dict.member id st.rawWords then
                CondWordTest

            else
                CondBoxedBool

        Unsafe node ->
            if isWordCondNode node then
                CondWordTest

            else
                CondBoxedBool

        _ ->
            CondBoxedBool


{-| `Mid.Qbe.Lower.isWordCondNode`, constructor for constructor: the nodes whose
value is a bare 0/1-capable word, so a condition can `jnz` on it directly
instead of reading a box's tag and payload.
-}
isWordCondNode : UnsafeNode -> Bool
isWordCondNode node =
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

        -- cffi U2/U3: the typed C boundary is a word producer on every word
        -- width it lowers; an `f64` result is NOT (its temp is a float word).
        RawCallExtern call ->
            case call.result of
                Mid.Ir.FF64 ->
                    False

                _ ->
                    True

        -- The address/byte/symbol producers and the frame alloc are words too.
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

        -- Everything else answers a :val, or answers nothing useful as a
        -- condition: a call to a program defun (`RawCall` — its defuns are
        -- :val-shaped), the effect/aggregate nodes, and the VAL-building nodes.
        RawCall _ ->
            False

        RawMkValue _ ->
            False

        RawMkNumAssert _ ->
            False

        RawVecLoad _ ->
            False

        RawVecStore _ ->
            False

        RawWordStore _ ->
            False

        RawByteStore _ ->
            False

        RawMemStore _ ->
            False

        WithRoots _ ->
            False

        RawFltBin _ ->
            False

        RawFltCmp _ ->
            False

        RawIToF _ ->
            False

        RawLoadFlt _ ->
            False

        RawTailCall _ ->
            False


{-| `Mid.Qbe.Lower.isRawWordExp` mirrored — plus its `isRawVarAlias` partner,
which is the `Var` arm here: a binder bound to a raw word makes the binder that
READS it a raw word too, and on this backend that alias costs nothing (one local
holding the same i64).

This is the fact `condClass` reads for a `Var`, so it is the mechanism that
replaces W3's structural guess: a `:val` binder is NOT in the set and gets the
boxed test, a word binder IS and gets the `i64.eqz` test.
-}
isRawWordExp : Fx -> Dict Int () -> Exp -> Bool
isRawWordExp fx rawWords exp =
    case exp of
        Var id ->
            Dict.member id rawWords

        Unsafe node ->
            isRawWordNode fx node

        _ ->
            False


{-| `Mid.Qbe.Lower.isRawWordExp`'s node half, constructor for constructor.  The
`RawCall` arm is the one that needs the runtime's own answer: a call to a
WORD-ABI defun answers a word, every other call answers a `:val`.
-}
isRawWordNode : Fx -> UnsafeNode -> Bool
isRawWordNode fx node =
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

        RawMemLoad _ ->
            True

        RawStrByte _ ->
            True

        RawCallRaw _ ->
            True

        RawCallExtern call ->
            case call.result of
                Mid.Ir.FF64 ->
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
            Set.member call.sym fx.rawAbi

        RawMkValue _ ->
            False

        RawMkNumAssert _ ->
            False

        RawVecLoad _ ->
            False

        RawVecStore _ ->
            False

        RawWordStore _ ->
            False

        RawByteStore _ ->
            False

        RawMemStore _ ->
            False

        WithRoots _ ->
            False

        RawFltBin _ ->
            False

        RawFltCmp _ ->
            False

        RawIToF _ ->
            False

        RawLoadFlt _ ->
            False

        RawTailCall _ ->
            False


{-| `left || right` over boolean values: if `left` is false, evaluate `right`
and answer a CANONICAL boxed true/false (the QBE val arm's @orf/@ort shape).
-}
emitShortOr : St -> { left : Exp, right : Exp, falseLabel : String, endLabel : String } -> Result String ( Bytes, St )
emitShortOr st block =
    let
        lslot =
            st.next

        rslot =
            st.next + 1
    in
    emitExp { st | next = lslot + 1, tail = False } block.left
        |> Result.andThen
            (\( lBytes, st1 ) ->
                emitExp (boolStepSt st1 (rslot + 1)) block.right
                    |> Result.map
                        (\( rBytes, st2 ) ->
                            ( lBytes
                                ++ lset lslot
                                ++ isFalse st.fx.layout lslot
                                ++ [ 0x04, 0x7E ]
                                ++ rBytes
                                ++ lset rslot
                                ++ isFalse st.fx.layout rslot
                                ++ [ 0x04, 0x7E ]
                                ++ boxBool st.fx 0
                                ++ [ 0x05 ]
                                ++ boxBool st.fx 1
                                ++ [ 0x0B ]
                                ++ [ 0x05 ]
                                ++ boxBool st.fx 1
                                ++ [ 0x0B ]
                            , { st2 | blocks = st.blocks }
                            )
                        )
            )


{-| `left && right` over boolean values: if `left` is FALSE the answer is a
canonical boxed false; otherwise `right`'s truth decides.  The mirror of
`emitShortOr` (the QBE val arm's @andf/@andt shape).
-}
emitShortAnd : St -> { left : Exp, right : Exp, falseLabel : String, endLabel : String } -> Result String ( Bytes, St )
emitShortAnd st block =
    let
        lslot =
            st.next

        rslot =
            st.next + 1
    in
    emitExp { st | next = lslot + 1, tail = False } block.left
        |> Result.andThen
            (\( lBytes, st1 ) ->
                emitExp (boolStepSt st1 (rslot + 1)) block.right
                    |> Result.map
                        (\( rBytes, st2 ) ->
                            ( lBytes
                                ++ lset lslot
                                ++ isFalse st.fx.layout lslot
                                ++ [ 0x04, 0x7E ]
                                ++ boxBool st.fx 0
                                ++ [ 0x05 ]
                                ++ rBytes
                                ++ lset rslot
                                ++ isFalse st.fx.layout rslot
                                ++ [ 0x04, 0x7E ]
                                ++ boxBool st.fx 0
                                ++ [ 0x05 ]
                                ++ boxBool st.fx 1
                                ++ [ 0x0B ]
                                ++ [ 0x0B ]
                            , { st2 | blocks = st.blocks }
                            )
                        )
            )


{-| `tag==3 && payload==0` on the value the local points at — the val arm's
"is this false" test, as an i32 0/1.

J4b AT w32: a word-arm boolean is TWO IMMEDIATES (`booleanSplit`), so truth is
the tag COMPARE and there is no payload word to read — `(w AND tagMask) ==
tagTrue` answers "true", inverted here. -}
isFalse : RtLayout.ValLayout -> Int -> Bytes
isFalse layout slot =
    if RtLayout.isWord32Layout layout then
        w32 (lget slot)
            ++ i32c layout.tagMask
            ++ [ 0x71 ]
            ++ i32c layout.tagTrue
            ++ [ 0x46, 0x45 ]

    else
        load32 (lget slot)
            ++ i32c layout.tagBoolean
            ++ [ 0x46 ]
            ++ load32 (off (lget slot) (cellOf layout).payload)
            ++ i32c 0
            ++ [ 0x46, 0x71 ]


-- ============ THE 4-BYTE WORD'S IN-WASM SEATS (VAL-REMOVAL V2 / J4b) ============
-- J4 landed the boundary ABI — the `__box_*`/`__unbox_*` word twins and the JS
-- host's word half — and proved it on an emitted module's exports.  THESE are
-- the seats that marshalling was a prerequisite for: the `Unsafe` arms that
-- read and write the value model INSIDE the module, which is where a w32
-- program spends its life.
--
-- THE SPEC IS THE NATIVE LANE, and each seat below names its twin in
-- `Mid.Qbe.Lower`.  The three steps are `RtLayout`'s and they are the SAME three
-- everywhere: the value word's low bits are the tag (`tagMask`), a HEAP tag is
-- `heapPtrTag` (= 1 — every heap constructor collapses to it), and the
-- UNTAGGED WORD IS THE BODY, because the 2-word GC header sits
-- `heapHeaderOffset` (= -8 here, not -16) BEFORE it.  WHICH object a heap word
-- names is the header's KIND CODE (`wordKindOf`), and that code is the
-- MODULE-LEVEL VALTAG integer (`RtLayout.tagCons` 4, `tagVector` 10, ...) —
-- never `layout.tagCons`, which is the word tag 1.
--
-- WHERE THIS LANE CANNOT SPEAK THE NATIVE ARM'S SENTENCE, stated once rather
-- than repeated: `Mid.Qbe.Lower`'s refusals are `Rt.die` calls carrying a data
-- string, and this emitter's data segment is derived from the TREE's `rawstr`
-- nodes before any arm runs while its import list is pinned by TestMain — so an
-- arm cannot mint a message or a seat.  The instrument HERE is `unreachable`: a
-- `RuntimeError`, loud and catchable and never a wrong number, with no text.
-- Every refusal below says so at its seat and the probe pins it.


{-| The value word of a w32 value as an i32: `i32.wrap_i64` of the local that
holds it.  The word class on this emitter's stack is ALWAYS i64 (a value word is
an i64 holding a sign-extended i32), so every reader wraps and every writer
extends — the same narrowing `RawPayload32`'s val arm has always spelled. -}
wordOf : Int -> Bytes
wordOf slot =
    w32 (lget slot)


{-| THE TAG: `w AND tagMask`. -}
wordTagOf : Fx -> Int -> Bytes
wordTagOf fx slot =
    wordOf slot ++ i32c fx.layout.tagMask ++ [ 0x71 ]


{-| THE BODY ADDRESS: `w AND untagMask` (`RtLayout`'s step 1). -}
wordBodyOf : Fx -> Int -> Bytes
wordBodyOf fx slot =
    wordOf slot ++ i32s (0 - (fx.layout.tagMask + 1)) ++ [ 0x71 ]


{-| THE HEADER'S KIND CODE as an i32 — `(hdr >> heapKindShift) & heapKindMask`,
read at `body + heapHeaderOffset` (`Mid.Qbe.Lower.wordKindCode`). -}
wordKindOf : Fx -> Int -> Bytes
wordKindOf fx slot =
    wordBodyOf fx slot
        ++ i32s (RtLayout.heapHeaderOffset fx.layout)
        ++ [ 0x6A, 0x28, 0x02, 0x00 ]
        ++ i32c fx.layout.heapKindShift
        ++ [ 0x76 ]
        ++ i32c fx.layout.heapKindMask
        ++ [ 0x71 ]


{-| THE KIND READ WITH CODE 0 REFUSED (`wordTagIs`'s heap half).  The code is
stored in `scratch` — an i64 local, because wasm locals are one class — and 0
TRAPS: code 0 has no owner on the word arm (no word-arm allocator writes it), so
a reader that meets one has been handed a val-arm block or uninitialised memory,
and answering "not the code you asked for" would hide that.

The trap is this lane's refusal (`Rt.die`'s counterpart, see the section note):
`unreachable`. -}
wordKindChecked : Fx -> Int -> Int -> Bytes
wordKindChecked fx slot scratch =
    wordKindOf fx slot
        ++ [ 0xAC ]
        ++ lset scratch
        ++ wordOf scratch
        ++ [ 0x45, 0x04, 0x40, 0x00, 0x0B ]


{-| `cond` then/else as an I64 expression — the value class of every arm here
(`ifShape`'s shape with the arms named in source order). -}
ifWord : Bytes -> Bytes -> Bytes -> Bytes
ifWord cond thenBytes elseBytes =
    cond ++ [ 0x04, 0x7E ] ++ thenBytes ++ [ 0x05 ] ++ elseBytes ++ [ 0x0B ]


{-| THE IMMEDIATE TAG TEST (`Mid.Qbe.Lower.wordImmediateTagIs`): the tag alone
answers, with TWO compares OR'd for a boolean (which has two immediates).
MEASURED on the native lane: the compare results need their own temp per tag —
folding them into the tag temp made `tagis(v, 3)` answer false for `false`. -}
wordImmediateIs : Fx -> List Int -> Int -> Bytes
wordImmediateIs fx tags slot =
    case tags of
        [] ->
            i32c 0 ++ [ 0xAC ]

        first :: rest ->
            (List.foldl
                (\one acc -> acc ++ wordTagOf fx slot ++ i32c one ++ [ 0x46, 0x72 ])
                (wordTagOf fx slot ++ i32c first ++ [ 0x46 ])
                rest
            )
                ++ [ 0xAC ]


{-| `tagis(v, code)` AT w32 — `Mid.Qbe.Lower.wordTagIs`, seat for seat.

A VALTAG is what the caller asks about and its WORD ENCODING is
`RtLayout.wordTagShape`'s: an IMMEDIATE is a tag compare (nil 2, true 3/false 4,
error 5), a HEAP CODE is "the tag is `heapPtrTag` AND the header's kind is that
code" (the header read is BRANCHED — a fixnum untagged is a small integer, so an
unconditional header load would fault), and a code with no word form is refused
BY NAME at compile time by the arm.

`tagis(v, 0)` is the ONE immediate test that is not a tag compare: a word-arm
NUMBER has two encodings, the `...000` fixnum and a code-13 box (AREA 4), and
this is the numeric predicate the whole runtime asks (`Rt.+ - * / = <`, `Rt.asF`,
`Rt.number?`, the printer's dispatch). -}
wordTagIsBytes : Fx -> Int -> RtLayout.WordTagShape -> Int -> Int -> Bytes
wordTagIsBytes fx code shape slot scratch =
    case shape of
        RtLayout.WordNoForm _ ->
            -- unreachable in fact: `emitUnsafe` refuses this shape AT COMPILE
            -- TIME by name (the native lane's refusal is compile-time too), so
            -- this arm is the total function's bottom, not a runtime path.
            [ 0x00 ]

        RtLayout.WordHeapCode kindCode ->
            ifWord
                (wordTagOf fx slot ++ i32c (RtLayout.heapPtrTag fx.layout) ++ [ 0x46 ])
                (wordKindChecked fx slot scratch ++ wordOf scratch ++ i32c kindCode ++ [ 0x46, 0xAC ])
                (i32c 0 ++ [ 0xAC ])

        RtLayout.WordImmediate tags ->
            if code == RtLayout.tagNumber then
                ifWord
                    (wordTagOf fx slot ++ i32c (RtLayout.heapPtrTag fx.layout) ++ [ 0x46 ])
                    (wordKindChecked fx slot scratch ++ wordOf scratch ++ i32c RtLayout.tagBigInt ++ [ 0x46, 0xAC ])
                    (wordTagOf fx slot ++ [ 0x45, 0xAC ])

            else
                wordImmediateIs fx tags slot


{-| A PAYLOAD WORD AT w32 — `Mid.Qbe.Lower.wordPayloadLadder`'s shape, with ONE
arm this width ADDS over the native ladder and one it answers differently:

  * `...000` FIXNUM, word 0: the payload IS the value shifted DOWN (`i32.shr_s`
    by `tagBits`, sign-preserving, the exact inverse of the writer's `shl`);
  * `...001` HEAP: untag, step PAST the header, `wordIndex` units in, load 4
    bytes and sign-extend — at this width a payload word IS 4 bytes, so the
    8-byte read (`RawPayload`) and the 32-bit read (`RawPayload32`) are ONE
    instruction and both reach this seat.  THE ONE EXCEPTION IS A FLOAT CELL,
    AND IT IS THE ARM THIS WIDTH ADDS: native has no such branch and needs
    none — its stride is already 8, so its value-width load of body word 0 IS
    the whole f64 (`Lower.elm`'s `wordPayloadLadder` heap arm is one
    `emitValueLoad` with no kind test).  At stride 4 the read has to be special
    or it returns half the bits: a code-12 cell's body unit 0 holds the whole
    f64 (8 bytes, `RtLayout.storeWordFloatCell` / `__box_float`), so
    `payload(f, 0)` must answer those 8 bytes — exactly what the val arm's
    payload word 0 answered (the bits).  A 4-byte read here returns the LOW
    HALF of the bits, which is 0 for every float whose fraction and exponent
    low half vanish (MEASURED: 3.5 against 4.0 compared EQUAL this way, so
    `Rt.fShortest`'s round-trip search stopped at p=1 and the printer rendered
    "4.0" for 3.5).  The read is a WORD load into the same i64 stack class the
    rest of the arms use, so no conversion is needed.
  * nil / true / false: 0.  That is the val arm's UNWRITTEN payload slot (the
    tag write is the whole of `mknil`/`mkbool`) and sites lean on it —
    `Rt.main`'s `payload(prc, 0) != 0` — so 0 is the faithful twin, not a
    refusal;
  * anything else (the error tag, or a fixnum at a word index above 0): TRAP.
    The native ladder DIES BY NAME here (an error's payload word 0 is a real
    message pointer on the val arm, so a word-arm error has no equivalent read);
    this lane's refusal is `unreachable`, and the seat is unreachable from a
    well-formed program that already tested its shape. -}
wordPayloadBytes : Fx -> Int -> Int -> Bytes
wordPayloadBytes fx wordIndex slot =
    let
        wordRead =
            wordBodyOf fx slot
                ++ i32c (fx.layout.wordBytes * wordIndex)
                ++ [ 0x6A, 0x28, 0x02, 0x00, 0xAC ]

        heapRead =
            if wordIndex == 0 then
                ifWord
                    (wordKindOf fx slot ++ i32c RtLayout.tagFloat ++ [ 0x46 ])
                    (wordBodyOf fx slot ++ [ 0x29, 0x03, 0x00 ])
                    wordRead

            else
                wordRead

        fixRead =
            wordOf slot ++ i32c fx.layout.tagBits ++ [ 0x75, 0xAC ]

        isZeroShape =
            (wordTagOf fx slot ++ i32c fx.layout.tagNil ++ [ 0x46 ])
                ++ (wordTagOf fx slot ++ i32c fx.layout.tagTrue ++ [ 0x46, 0x72 ])
                ++ (wordTagOf fx slot ++ i32c fx.layout.tagFalse ++ [ 0x46, 0x72 ])

        nonFixnum =
            ifWord isZeroShape (i32c 0 ++ [ 0xAC ]) [ 0x00 ]
    in
    ifWord
        (wordTagOf fx slot ++ i32c (RtLayout.heapPtrTag fx.layout) ++ [ 0x46 ])
        heapRead
        (if wordIndex == 0 then
            ifWord (wordTagOf fx slot ++ [ 0x45 ]) fixRead nonFixnum

         else
            nonFixnum
        )


{-| AN i32 FIELD OF A PAYLOAD WORD AT w32 — `Mid.Qbe.Lower.wordPayloadField32`
(`payload32(v, w)`), and DIFFERENT FROM `wordPayloadBytes` in exactly one arm:
a BOOLEAN's field is its FLAG, and at this width the flag IS the tag
(`...011` true, `...100` false), so `payload32(true, 0)` answers 1 and
`payload32(false, 0)` answers 0 — the tag compare, not the ladder's 0.  The
native twin has the measurement: without the boolean arm, `Rt.cStrEq` (which
returns `payload32(eq, 0)` of its own boolean) dies, and `Rt.pvV`'s boolean print
arm reads this field to choose between "true" and "false".

The other shapes are the ladder's: fixnum (word 0) `>> tagBits`, heap
`load32(body + wordBytes*w)` sign-extended.  Anything else TRAPS — the native
field reader dies by name here (it has no zero arm: an i32 FIELD exists only in
a heap body, and nil is not one). -}
wordField32Bytes : Fx -> Int -> Int -> Bytes
wordField32Bytes fx wordIndex slot =
    let
        heapRead =
            wordBodyOf fx slot
                ++ i32c (fx.layout.wordBytes * wordIndex)
                ++ [ 0x6A, 0x28, 0x02, 0x00, 0xAC ]

        fixRead =
            wordOf slot ++ i32c fx.layout.tagBits ++ [ 0x75, 0xAC ]

        -- `t == tagTrue` — true's flag is 1, false's is 0.
        boolRead =
            wordTagOf fx slot ++ i32c fx.layout.tagTrue ++ [ 0x46, 0xAC ]

        isBool =
            (wordTagOf fx slot ++ i32c fx.layout.tagTrue ++ [ 0x46 ])
                ++ (wordTagOf fx slot ++ i32c fx.layout.tagFalse ++ [ 0x46, 0x72 ])
    in
    ifWord
        (wordTagOf fx slot ++ i32c (RtLayout.heapPtrTag fx.layout) ++ [ 0x46 ])
        heapRead
        (if wordIndex == 0 then
            ifWord (wordTagOf fx slot ++ [ 0x45 ]) fixRead (ifWord isBool boolRead [ 0x00 ])

         else
            [ 0x00 ]
        )


{-| The header word for a heap code: the SCAN KIND from `RtLayout.heapKindScanned`
(as `Rt.kindHdr` derives it) plus the code at `heapKindShift`.  The CLASS field
is 0: no collector runs in a module this emitter produces (its `Rt.collect` is
the synthesized bump-nil body), so nothing reads a class.

THE CODE IS THE MODULE-LEVEL CONSTANT, never `layout.tag*` — at `word32Layout`
every heap tag field is 1, so a header written from one would say "code 1" for a
cons, a vector and a string alike (the defect class w564's probe caught). -}
wordHdrInt : Fx -> Int -> Int
wordHdrInt fx kind =
    (if RtLayout.heapKindScanned kind then 2 else 0) + kind * (2 ^ fx.layout.heapKindShift)


{-| GC U1: THE RAW BLOCK'S KIND WORD — 0, i.e. "no code, no scan".  A block
allocated for bytes or for words that are not Values (`allocraw`'s string
buffers, `allocN`'s auto-cells, the closure descriptor) still needs a HEADER,
because the walk steps block by block and a headerless block is a walk that
lands off its cursor; it just must not claim to be a Value.  Code 0 is the one
word the marker's kind dispatch can never mistake for a scanned object.
-}
rawHdrKind : Int
rawHdrKind =
    0


{-| `(body | heapPtrTag)`, the word-arm heap Value word, from a body address held
in a local (as an i64 whose low 32 bits are the address). -}
wordTagged : Fx -> Int -> Bytes
wordTagged fx slot =
    wordOf slot ++ i32c (RtLayout.heapPtrTag fx.layout) ++ [ 0x72, 0xAC ]


{-| THE WORD-ARM VALUE WRITER AT w32 — `Mid.Qbe.Lower.storeWordCellWith`, code
for code, and the ONE place this emitter writes a Value word for the word
layout.

  * `mknum` — `w << tagBits` with the AREA 4 OVERFLOW BOX: a word outside i29
    becomes a code-13 (RAW) heap cell holding the raw i32, which is exactly what
    `__unbox_int` forks on.  The fit test is the i29 BOUND, not a shift round
    trip (at this width `shl` truncates before `sar` sees it, so the round trip
    passes on the low 32 bits of anything — `emitFixnumFit`'s measured note).
  * `mkbool` — `tagTrue + (w == 0)`: two IMMEDIATES, no payload word to carry
    the flag (`RtLayout.booleanSplit`).
  * `mknil` / an error — the immediate alone, nothing allocated.
  * `mkstr` — the seat-return convention's string: the word handed in is the
    BYTE BASE of the cell `Rt.allocRaw` already filled, so the body is
    `base - 2 units`, the length goes at body unit `lenFieldWord`, and the value
    is `body | heapPtrTag` (`storeWordStringCell`, blunder for blunder — its
    MEASURED note records the header-arithmetic cut that pointed one whole
    object too low).
  * `mkfloat` — a code-12 block the EMITTER lays out: `Rt.allocFloat` is a
    defun this module may not contain, and a float cell is RAW by construction,
    so the header is written here (the boundary helpers write their own for the
    same reason).
  * any other heap code with ONE word — `body | heapPtrTag`: the caller already
    allocated and filled the body through the code's seat, which wrote the
    header (`allocCons`/`allocKind`/`allocVector` return `mknum(body)`).
  * anything else — refused by name, exactly as `wordCellRefusal` does: a body
    the emitter laid out itself would carry the val arm's raw pointers into a
    body the collector SCANS. -}
wordMkValueBytes : Fx -> Int -> Int -> List Exp -> St -> Result String ( Bytes, St )
wordMkValueBytes fx tag allocIdx words st =
    emitExps st words
        |> Result.andThen
            (\( ws, st1 ) ->
                let
                    -- THE SLOTS START AFTER THE OPERANDS' OWN TEMPORARIES.
                    -- `emitExps` allocates the locals an operand needs (a
                    -- `payload(..)` read is a class test plus a load), so its
                    -- answer state `st1` — not the state handed in — is where
                    -- this writer's three locals begin.  Reading `st.next`
                    -- here made an operand's temporary land on `slot`: the
                    -- string case then wrote THAT value into body unit 0, so
                    -- `mkstr(dstW, payload(len, 0))` built a cell whose byte
                    -- base was `mknum(len)` (MEASURED: `Io.getenv` strings came
                    -- back with the right length and NUL bytes, runtime.mid's
                    -- `Rt.getenv` being the first site whose second operand is
                    -- not a bare local).
                    slot =
                        st1.next

                    second =
                        st1.next + 1

                    cell =
                        st1.next + 2

                    limit =
                        RtLayout.wordFixnumLimitOf fx.layout

                    -- `-limit <= w <= limit - 1`, both compares at i64 (the word
                    -- class) and ANDed as their i32 results.
                    fits =
                        lget slot
                            ++ i64c (0 - limit)
                            ++ [ 0x59 ]
                            ++ lget slot
                            ++ i64c (limit - 1)
                            ++ [ 0x57, 0x71 ]

                    -- `(cell + headerBytes) | heapPtrTag`, normalised to the
                    -- sign-extended i32 the value class carries.
                    -- GC U1: `cell` IS the body now (`__allocK` answers two
                    -- words past the header), so the tag goes on it directly.
                    taggedCell =
                        lget cell
                            ++ i64c (RtLayout.heapPtrTag fx.layout)
                            ++ [ 0x84, 0xA7, 0xAC ]

                    boxBytes =
                        -- GC U3: the boxed word is a local across the allocator's
                        -- collect; stage it (see `stagingSlot`).
                        stagingSlot fx.frameBase 0 (wordOf slot)
                            ++ i64c (wordHdrInt fx RtLayout.tagBigInt)
                            ++ i64c fx.layout.wordBytes
                            ++ callIdx allocIdx
                            ++ lset cell
                            ++ store32 (lget cell) (wordOf slot)
                            ++ taggedCell

                    answer =
                        case RtLayout.wordTagShape tag of
                            RtLayout.WordNoForm why ->
                                Err ("RawMkValue — a cell with " ++ why)

                            RtLayout.WordImmediate tags ->
                                case ws of
                                    [] ->
                                        Ok (i64c (Maybe.withDefault 0 (List.head tags)))

                                    w :: [] ->
                                        if tag == RtLayout.tagNumber then
                                            Ok
                                                (w
                                                    ++ lset slot
                                                    ++ ifWord
                                                        fits
                                                        (wordOf slot ++ i32c fx.layout.tagBits ++ [ 0x74, 0xAC ])
                                                        boxBytes
                                                )

                                        else if tag == RtLayout.tagBoolean then
                                            Ok
                                                (w
                                                    ++ lset slot
                                                    ++ (wordOf slot
                                                            ++ [ 0x45 ]
                                                            ++ i32c fx.layout.tagTrue
                                                            ++ [ 0x6A, 0xAC ]
                                                       )
                                                )

                                        else
                                            Err
                                                ("RawMkValue — a cell with the code "
                                                    ++ ByteString.fromInt tag
                                                    ++ " and one payload word (that code's word encoding is a bare immediate)"
                                                )

                                    _ ->
                                        Err
                                            ("RawMkValue — a cell with the code "
                                                ++ ByteString.fromInt tag
                                                ++ " and "
                                                ++ ByteString.fromInt (List.length ws)
                                                ++ " payload words (that code's word encoding is a single immediate)"
                                            )

                            RtLayout.WordHeapCode code ->
                                if code == RtLayout.tagString then
                                    -- THE ONE PLACE THIS LANE'S `mkstr` DIFFERS
                                    -- FROM THE NATIVE WRITER, and why.  The
                                    -- native `storeWordStringCell` takes the BYTE
                                    -- BASE of a cell `Rt.allocRaw` allocated with
                                    -- the bytes INLINE (its unit 0 is `body + 2
                                    -- units`, so the writer derives the body and
                                    -- never writes unit 0).  This lane's
                                    -- `allocraw(n)` is a bare block from the bump
                                    -- heap with NO header (§W4: the node's value
                                    -- IS the address), so the cell has to be
                                    -- BUILT: header, unit 0 = the byte base, unit
                                    -- 1 = the length — `__box_string`'s shape,
                                    -- which is what every reader of a w32 string
                                    -- expects.
                                    case ws of
                                        b :: l :: [] ->
                                            -- GC U4 RESIDUE (w741): THE CELL IS THE
                                            -- BLOCK `allocraw` ALREADY ALLOCATED —
                                            -- `storeWordStringCell`'s word arm, code
                                            -- for code (Lower.elm:7983-8010): the
                                            -- seat answered the BYTE BASE, so the
                                            -- body is two units below it, unit 1 is
                                            -- the length, and the Value word is
                                            -- `body | heapPtrTag`.  NOTHING HERE
                                            -- ALLOCATES, so there is no live value
                                            -- across a collect to stage — and unit 0
                                            -- is not written because `allocraw` wrote
                                            -- it (`Rt.allocRaw`'s own note).
                                            Ok
                                                (b
                                                    ++ lset slot
                                                    ++ l
                                                    ++ lset second
                                                    -- unit 1 = `base - wordBytes`
                                                    -- (the whole block is
                                                    -- `base - 2*wordBytes`; unit 0
                                                    -- is `allocraw`'s byte pointer)
                                                    ++ store32
                                                        (lget slot
                                                            ++ i64c (0 - fx.layout.wordBytes)
                                                            ++ [ 0x7C ]
                                                        )
                                                        (wordOf second)
                                                    ++ lget slot
                                                    ++ i64c (0 - (2 * fx.layout.wordBytes))
                                                    ++ [ 0x7C ]
                                                    ++ i64c (RtLayout.heapPtrTag fx.layout)
                                                    ++ [ 0x84, 0xA7, 0xAC ]
                                                )

                                        _ ->
                                            Err "RawMkValue — a string cell that is not exactly (byte base, length)"

                                else if code == RtLayout.tagFloat then
                                    case ws of
                                        f :: [] ->
                                            Ok
                                                (f
                                                    ++ lset slot
                                                    ++ i64c (wordHdrInt fx RtLayout.tagFloat)
                                                    ++ i64c (2 * fx.layout.wordBytes)
                                                    ++ callIdx allocIdx
                                                    ++ lset cell
                                                    ++ store64 (lget cell) (lget slot)
                                                    ++ taggedCell
                                                )

                                        _ ->
                                            Err "RawMkValue — a float cell that is not exactly one float word"

                                else
                                    case ws of
                                        body :: [] ->
                                            Ok (body ++ lset slot ++ wordTagged fx slot)

                                        _ ->
                                            Err
                                                ("RawMkValue — a heap cell with the kind code "
                                                    ++ ByteString.fromInt code
                                                    ++ " and "
                                                    ++ ByteString.fromInt (List.length ws)
                                                    ++ " payload words (a word-arm heap cell is written by its ALLOCATOR: one word, the body the seat returned)"
                                                )
                in
                answer
                    |> Result.map
                        (\( b ) -> ( b, { st1 | next = max st1.next (cell + 1) } ))
            )


boxBool : Fx -> Int -> Bytes
boxBool fx k =
    case Dict.get "__box_bool" fx.helpers of
        Just i ->
            i64c k ++ callIdx i

        Nothing ->
            []


emitLet : St -> List LetBinder -> Exp -> Result String ( Bytes, St )
emitLet st binders body =
    case binders of
        [] ->
            emitExp st body

        binder :: rest ->
            case binder of
                LetDestruct _ ->
                    refuse "a destructuring Let (LetDestruct) — its failure path is a Case, which this emitter does not lower"

                LetBind bind ->
                    emitExp { st | tail = False } bind.value
                        |> Result.andThen
                            (\( valueBytes, st1 ) ->
                                let
                                    idx =
                                        st1.next

                                    st2 =
                                        letStepSt st st1 bind.binder bind.value
                                in
                                let
                                    -- GC U4/PART B: the binder's slot mirror.  ONE
                                    -- store, right after the `local.set` that names
                                    -- it, so a collect at ANY later point in this
                                    -- defun finds the value in memory.
                                    slotStore =
                                        case Dict.get bind.binder.id st2.slots of
                                            Just slot ->
                                                frameSlotStore st.fx slot (lget idx)

                                            Nothing ->
                                                []
                                in
                                emitLet st2 rest body
                                    |> Result.map
                                        (\( bodyBytes, st3 ) ->
                                            ( valueBytes ++ [ 0x21 ] ++ Bin.u32 idx ++ slotStore ++ bodyBytes, st3 )
                                        )
                            )


-- ============================ RAW NODES ============================


emitUnsafe : St -> UnsafeNode -> Result String ( Bytes, St )
emitUnsafe st node =
    let
        c =
            cellOf st.fx.layout
    in
    case node of
        RawBin r ->
            case rawBinShape r.op of
                BinWord opcode ->
                    emitExp st r.a
                        |> Result.andThen
                            (\( aBytes, st1 ) ->
                                emitExp st1 r.b
                                    |> Result.map (\( bBytes, st2 ) -> ( aBytes ++ bBytes ++ [ opcode ], st2 ))
                            )

                BinWide opcode ->
                    -- W7a: THE BITWISE THREE.  The op is an i32 op and the
                    -- operands are words, so each side is narrowed with
                    -- `i32.wrap_i64` and the result is widened back SIGNED
                    -- (`i64.extend_i32_s`) — which is what makes and/or/xor
                    -- i32 ops on a 64-bit word, the JS/Elm Bitwise contract
                    -- `Mid.Qbe.Lower` implements at its `w` class.  W8 moved
                    -- THE SHIFTS OUT of this shape: a shift is a word-width op
                    -- and is emitted as `i64.shl`/`i64.shr_s`/`i64.shr_u` by
                    -- `rawBinShape`'s `BinWord` arms, so its count is taken
                    -- modulo 64 by the instruction's definition rather than
                    -- modulo 32 by a narrowing.
                    emitExp st r.a
                        |> Result.andThen
                            (\( aBytes, st1 ) ->
                                emitExp st1 r.b
                                    |> Result.map
                                        (\( bBytes, st2 ) ->
                                            ( aBytes
                                                ++ [ 0xA7 ]
                                                ++ bBytes
                                                ++ [ 0xA7, opcode, 0xAC ]
                                            , st2
                                            )
                                        )
                            )

        RawWordLoad r ->
            -- (w32 P2) THE UNIT DECIDES THE STRIDE **AND** THE WIDTH, and that
            -- is the ONE thing a width changes here (`Mid.Ir`'s node note):
            -- `UnitMachine` is the host word — 8 bytes at BOTH widths
            -- (`wordWidth`) — while `UnitValue` is one word of the VALUE
            -- representation, `layout.wordBytes` (4 at QBE_WORDWIDTH=32).  A
            -- value unit read at w32 is an `i32.load` widened into the word
            -- class in one instruction, exactly the native lane's `loadw` +
            -- `extsw` (`Mid.Qbe.Lower`'s RawWordLoad arm).  At 8 bytes the two
            -- units emit the same instructions, which is why every w64 emit —
            -- the corpus's pins — is byte-identical across this change.
            let
                stride =
                    unitBytes st.fx r.unit
            in
            emitExp st r.ptr
                |> Result.andThen
                    (\( ptrBytes, st1 ) ->
                        emitExp st1 r.index
                            |> Result.map
                                (\( indexBytes, st2 ) ->
                                    ( unitAddr stride ptrBytes indexBytes ++ unitLoad stride, st2 )
                                )
                    )

        RawWordStore r ->
            let
                stride =
                    unitBytes st.fx r.unit
            in
            emitExp st r.ptr
                |> Result.andThen
                    (\( ptrBytes, st1 ) ->
                        emitExp st1 r.index
                            |> Result.andThen
                                (\( indexBytes, st2 ) ->
                                    emitExp st2 r.value
                                        |> Result.map
                                            (\( valueBytes, st3 ) ->
                                                ( unitAddr stride ptrBytes indexBytes
                                                    ++ unitStore stride valueBytes
                                                    ++ i64c 0
                                                , st3
                                                )
                                            )
                                )
                    )

        -- W8a (cffi U6): the width-typed STRUCT FIELD.  `off` is a BYTE offset
        -- (Mid.Ir's node contract), so the address is the bare pointer and the
        -- offset rides the memory operand's immediate; the load WIDENS into the
        -- word class in one instruction, exactly like the QBE arm's
        -- `=l loadsh` (`Mid.Qbe.Lower`'s `memLoadOp`/`memAddr`).
        RawMemLoad r ->
            emitExp st r.ptr
                |> Result.map
                    (\( ptrBytes, st1 ) ->
                        ( memLoad r.width r.signed ptrBytes r.off, st1 )
                    )

        RawMemStore r ->
            emitExp st r.ptr
                |> Result.andThen
                    (\( ptrBytes, st1 ) ->
                        emitExp st1 r.value
                            |> Result.map
                                (\( valueBytes, st2 ) ->
                                    -- the store answers a DEAD word 0, exactly as
                                    -- RawWordStore/RawByteStore do: every node is
                                    -- a value producer, so the binder's
                                    -- `local.set` needs *something* on the stack.
                                    ( memStore r.width ptrBytes r.off valueBytes ++ i64c 0, st2 )
                                )
                    )

        -- J4b: THE TAG TEST AT w32 is `wordTagIsBytes` — the tag compare for an
        -- immediate, and "heap tag AND the header's KIND code" for a heap
        -- constructor (`tagis(v, 4)` on a cons), with code 0 refused and the
        -- number tag answering either of its TWO encodings.  A code with no
        -- word form is refused HERE, at compile time, by name — the native
        -- lane's refusal is compile-time too.
        RawTagIs r ->
            if st.fx.word32 then
                case RtLayout.wordTagShape r.tag of
                    RtLayout.WordNoForm why ->
                        refuse ("RawTagIs(v, " ++ ByteString.fromInt r.tag ++ ") — " ++ why)

                    shape ->
                        emitExp st r.value
                            |> Result.map
                                (\( valueBytes, st1 ) ->
                                    let
                                        slot =
                                            st.next

                                        scratch =
                                            st.next + 1
                                    in
                                    ( valueBytes
                                        ++ lset slot
                                        ++ wordTagIsBytes st.fx r.tag shape slot scratch
                                    , { st1 | next = max st1.next (scratch + 1) }
                                    )
                                )

            else
                emitExp st r.value
                    |> Result.map
                        (\( valueBytes, st1 ) ->
                            ( load32 valueBytes
                                ++ i32c r.tag
                                ++ [ 0x46, 0xAD ]
                            , st1
                            )
                        )

        -- J4b: THE PAYLOAD READ.  At w32 it is `wordPayloadBytes` (the ladder:
        -- fixnum `>> tagBits`, heap body word, nil/true/false 0, error a trap),
        -- and both nodes reach it: at this width a payload word IS 4 bytes —
        -- EXCEPT a float cell's word 0, which is the whole 8-byte f64 (see the
        -- ladder's own note; the read is the i64 load the val arm's payload
        -- word answered).
        RawPayload r ->
            if st.fx.word32 then
                emitExp st r.value
                    |> Result.map
                        (\( valueBytes, st1 ) ->
                            let
                                slot =
                                    st.next
                            in
                            ( valueBytes ++ lset slot ++ wordPayloadBytes st.fx r.word slot
                            , { st1 | next = max st1.next (slot + 1) }
                            )
                        )

            else
                emitExp st r.value
                    |> Result.map
                        (\( valueBytes, st1 ) ->
                            ( load64 (off valueBytes (c.payload + c.word * r.word)), st1 )
                        )

        RawPayload32 r ->
            if st.fx.word32 then
                emitExp st r.value
                    |> Result.map
                        (\( valueBytes, st1 ) ->
                            let
                                slot =
                                    st.next
                            in
                            ( valueBytes ++ lset slot ++ wordField32Bytes st.fx r.word slot
                            , { st1 | next = max st1.next (slot + 1) }
                            )
                        )

            else
                emitExp st r.value
                    |> Result.map
                        (\( valueBytes, st1 ) ->
                            ( load32 (off valueBytes (c.payload + c.word * r.word)) ++ [ 0xAC ]
                            , st1
                            )
                        )

        RawMkNumAssert a ->
            -- THE ASSERT (perf payload u1) IS THE SAME CELL WRITER, AT THE NUMBER
            -- TAG: on the val arm `mknum!` lowers exactly as `mknum` (the QBE
            -- lane's 170/170 byte-identical emit is the measurement), because
            -- this lane has no overflow concept to assert — the boundary heap is
            -- a bump allocator and a fixnum is a cell on either spelling.  It was
            -- refused BY NAME until the runtime's own collector internals carried
            -- the spelling: the js lane links those defuns, so the refusal turned
            -- a shipping gate row red.
            --
            -- AT w32 IT IS THE WORD WRITER TOO, WITH THE BOX KEPT.  The native
            -- arm's failure path is a `Rt.die` NAMING the defun whose
            -- precondition was false; this lane cannot mint a message, and the
            -- BOX answers the SAME NUMBER (`__unbox_int` reads it) rather than a
            -- wrong one — so the assert's failure arm is the overflow box here,
            -- which a well-formed site (a count, a class code, an offset, a
            -- pointer) never takes.
            if st.fx.word32 then
                case ( st.fx.alloc, Dict.get "__allocK" st.fx.helpers ) of
                    ( Just _, Just allocIdx ) ->
                        wordMkValueBytes st.fx RtLayout.tagNumber allocIdx [ a.word ] st

                    _ ->
                        refuse "RawMkNumAssert (the boxed-integer cell — this module was emitted without the boundary heap)"

            else
                emitValueCell st "RawMkNumAssert (the asserted fixnum — the same cell writer as RawMkValue)" st.fx.layout.tagNumber [ a.word ]

        RawMkValue mk ->
            if st.fx.word32 then
                case ( st.fx.alloc, Dict.get "__allocK" st.fx.helpers ) of
                    ( Just _, Just allocIdx ) ->
                        wordMkValueBytes st.fx mk.tag allocIdx mk.words st

                    _ ->
                        refuse "RawMkValue (the heap cell a value is built in — the boundary heap is W2's)"

            else
                emitValueCell st "RawMkValue" mk.tag mk.words

        -- J4b: THE ELEMENT BASE.  A fixnum's payload IS the base word (how a raw
        -- C pointer travels: `mknum(ptr)`), a heap object's body is the untag and
        -- NOTHING ELSE — the body's first word IS element 0 on this arm, so a
        -- payload LOAD here would use a tagged value as an address.  Anything
        -- else has no elements: trap (the native `wordVecBody` dies by name).
        RawVecBody r ->
            if st.fx.word32 then
                emitExp st r.value
                    |> Result.map
                        (\( valueBytes, st1 ) ->
                            let
                                slot =
                                    st.next
                            in
                            ( valueBytes
                                ++ lset slot
                                ++ ifWord
                                    (wordTagOf st.fx slot ++ i32c (RtLayout.heapPtrTag st.fx.layout) ++ [ 0x46 ])
                                    (wordBodyOf st.fx slot ++ [ 0xAC ])
                                    (ifWord
                                        (wordTagOf st.fx slot ++ [ 0x45 ])
                                        (wordOf slot ++ i32c st.fx.layout.tagBits ++ [ 0x75, 0xAC ])
                                        [ 0x00 ]
                                    )
                            , { st1 | next = max st1.next (slot + 1) }
                            )
                        )

            else
                emitExp st r.value
                    |> Result.map
                        (\( valueBytes, st1 ) ->
                            ( load64 (off valueBytes c.payload), st1 )
                        )

        RawVecLoad r ->
            -- J4b: THE ELEMENT'S VALUE, WHICH IS A LOAD.  `Mid.Qbe.Lower`'s arm
            -- is `Blit elemAddr dest valSizeBytes` — "Element i's VALUE" — so an
            -- address is only half the node, and an address used as a value is
            -- how a w32 list printed its own heap offset (`[cons 9140 . false]`:
            -- addresses at the element base and one word on) instead of its
            -- element.  At w32 an element IS one 4-byte value word, so the read
            -- is `i64.load32_s` (sign-extending into the word class exactly like
            -- every other value read); the val arm keeps the cell ADDRESS it
            -- always answered, byte for byte.
            emitExp st r.vec
                |> Result.andThen
                    (\( vecBytes, st1 ) ->
                        emitExp st1 r.index
                            |> Result.map
                                (\( indexBytes, st2 ) ->
                                    let
                                        addr =
                                            elemAddr c vecBytes indexBytes
                                    in
                                    ( if st.fx.word32 then
                                        w32 addr ++ [ 0x35, 0x02, 0x00 ]

                                      else
                                        -- THE VAL ARM IS AN ADDRESS, NOT A LOAD,
                                        -- and that is not the w32 shape: this
                                        -- lane's val Value IS the cell's address
                                        -- (a frame slot or an inline array
                                        -- element), so `elemAddr` already names
                                        -- it.  Left byte-for-byte as it was.
                                        addr
                                    , st2
                                    )
                                )
                    )

        -- W4: `rawstr("...")` — the address of a NUL-terminated static in the
        -- DATA SEGMENT (`layoutStatics`).  This is the wasm analog of the QBE
        -- lane's content-keyed `$d` data defs, and the reason the data section
        -- exists at all: the printer's fixed pieces ("[cons ", "true", …) are
        -- static bytes, not allocations.
        RawCStr str ->
            case Dict.get str st.fx.statics of
                Just addr ->
                    Ok ( i64c addr, st )

                Nothing ->
                    refuse
                        ("the static string "
                            ++ "\""
                            ++ str
                            ++ "\" (it is not in this module's data segment — the data layout and the tree disagree)"
                        )

        -- W8b: `rawstr`'s FUNCTION-symbol twin, now a TABLE INDEX.  A wasm code
        -- pointer is a table slot, and the table is what makes one addressable:
        -- the index is the value a closure cell's word 0 carries (`Rt.apply-at`
        -- reads it with `wload(code, 0)` and hands it to `rt_callN`), so word 0
        -- keeps the runtime's meaning with a slot number where the QBE lane puts
        -- an address.  A name the table does not hold is refused BY NAME rather
        -- than guessed: a mangled QBE label (`q_Rt_...`) is not a key of this
        -- module, and a defun the reach did not take has no slot.
        --
        -- V2/J4 (F1): THE ONE DATA SYMBOL.  `rawsym` names a table slot in this
        -- emitter BECAUSE every name the val arm spells that way is a code
        -- pointer; the word arm adds one spelling that is NOT — the GLOBALS
        -- BLOCK, `Mid.RtGc.globDataSym` ("rt_glob"), which the QBE lane resolves
        -- as a `.bss` block (`globAddrSym`/`rt_glob_addr` answer its address).
        -- Its wasm twin is the fixed cell block's globals half: the block starts
        -- 8 bytes into it (`$hostCells() + 8` on the JS side, Js/Emit.elm), so
        -- the address is `fx.cells + 8` — the SAME address `rt_glob_addr`
        -- answers, which is the property that makes the two spellings one seat.
        -- MEASURED before this arm existed: the word32 program refused with
        -- "the function symbol rawSym \"rt_glob\" ... is not ported by this
        -- emitter".  It is reachable only when the block is reserved, which is
        -- why `needsCells` takes the word layout as a trigger; a module that
        -- spelled this name without the block would read bytes below the arena
        -- that are not the globals, so the arm is gated on `fx.word32` and the
        -- reservation is gated on the same fact.
        RawSym sym ->
            case Dict.get sym st.fx.table of
                Just slot ->
                    Ok ( i64c slot, st )

                Nothing ->
                    case globDataAddress sym st.fx of
                        Just addr ->
                            Ok ( i64c addr, st )

                        Nothing ->
                            refuse
                                ("the function symbol rawSym \""
                                    ++ sym
                                    ++ "\" (it is not in this module's function table — the table holds the reached defuns by key and the synthesized rt_call0..rt_call32/rt_call2r dispatchers, and a name outside that set is a QBE-mangled label or a defun the reach did not take"
                                    ++ (if st.fx.word32 then
                                            ", and the only data symbol the word arm resolves is \"" ++ RtGc.globDataSym ++ "\""

                                        else
                                            ""
                                       )
                                    ++ ")"
                                )

        -- W8b: AN AGGREGATE CALL — `aggcall <shape> <callee>(args)`, the
        -- runtime's own indirect call (`rt_callN`/`rt_call2r` by symbol, or a
        -- code pointer loaded out of a closure body).  The stack order is the
        -- instruction's: every argument in source order, THEN the table index
        -- (call_indirect pops the index last), then the type of `nargs -> i64`.
        --
        -- ONE CLASS FOR EVERY SHAPE.  A `:val` result and the 80-byte `:ret`
        -- block differ in what the CALLEE writes, not in what crosses: both hand
        -- back one word, the address of the block (`vecload(r, 0)` at every
        -- `rt_callN`/`rt_call2r` site reads a value at exactly that address).
        RawCallAgg r ->
            if Dict.isEmpty st.fx.table then
                refuse "RawCallAgg (an indirect call through the function table — this module was emitted without one)"

            else if List.length r.args > maxDispatchArity + 2 then
                refuse
                    ("an aggregate call with "
                        ++ ByteString.fromInt (List.length r.args)
                        ++ " arguments (the type table covers 0.."
                        ++ ByteString.fromInt (maxDispatchArity + 2)
                        ++ ", the dispatchers' own signatures)"
                    )

            else
                emitExps st r.args
                    |> Result.andThen
                        (\( argBytes, st1 ) ->
                            emitExp { st1 | tail = False } r.fn
                                |> Result.andThen
                                    (\( fnBytes, st2 ) ->
                                        typeAt st.fx (typeKey (List.length r.args) 1)
                                            |> Result.map
                                                (\ti ->
                                                    ( List.concat argBytes ++ callIndirect fnBytes ti, st2 )
                                                )
                                    )
                        )

        -- W4: `allocraw(n)` — n RAW BYTES from the bump heap.  The runtime's
        -- `Rt.allocRaw` returns a `:val` whose payload word 0 is the body, and
        -- every caller reads exactly that (`payload(v, 0)`), so the cell is not
        -- built here: the node's value IS the body address.
        RawAllocRaw len ->
            case Dict.get "__allocK" st.fx.helpers of
                Nothing ->
                    refuse "RawAllocRaw (the heap — this module was emitted without the boundary helpers)"

                Just allocIdx ->
                    -- GC U4 RESIDUE (w741): THE RUNTIME'S OWN BYTE-BUFFER SHAPE
                    -- (`Rt.allocRaw`, runtime-alloc.mid:186-206), not a bare
                    -- block.  A word-arm string is ONE block whose unit 0 is the
                    -- byte pointer TO ITS OWN BYTES and whose unit 1 is the
                    -- length, so nothing is reachable through a body the
                    -- collector does not scan.  MEASURED (nested, stress): the
                    -- old shape allocated the bytes in a code-0 block of their
                    -- own, `mkstr` wrapped them in a SECOND block naming them
                    -- with a RAW word, and the sweep freed the byte block under
                    -- the live string — the value printed after that collect was
                    -- whatever the freed bytes held.
                    --
                    -- So: `n = len + 2 units`, kind code 1 (a string: code 1 is
                    -- NOT in `heapKindScanned`), unit 0 = the byte base, unit 1 =
                    -- 0 (`mkstr` writes the real length), and the ANSWER is the
                    -- byte base — what every `allocraw(...)` caller already
                    -- treats it as (`word buf = allocraw(n)`).
                    emitExp st len
                        |> Result.map
                            (\( bytes, st1 ) ->
                                let
                                    slot =
                                        st1.next

                                    units =
                                        2 * st.fx.layout.wordBytes
                                in
                                ( i64c (wordHdrInt st.fx RtLayout.tagString)
                                    ++ bytes
                                    ++ i64c units
                                    ++ [ 0x7C ]
                                    ++ callIdx allocIdx
                                    ++ lset slot
                                    ++ store32 (lget slot) (w32 (lget slot) ++ i32c units ++ [ 0x6A ])
                                    ++ store32 (off (lget slot) st.fx.layout.wordBytes) (i32c 0)
                                    ++ lget slot
                                    ++ i64c units
                                    ++ [ 0x7C ]
                                , { st1 | next = slot + 1 }
                                )
                            )

        -- W8e: `allocN(n)` — n WORDS of storage whose ADDRESS is taken
        -- (`Mid.Ir`:721).  Two uses: the AUTO-CELL of a loop-carried word
        -- local (`RawAllocN 1` — a register cannot be live across a back edge
        -- without a phi), and a declared struct/array local (`Stat st;` in
        -- `Rt.hostLeafStat`/`Rt.hostDirIsDir`, `HostTs t;` in
        -- `Rt.hostNowMs`).  The QBE arm carves the block from the FRAME
        -- (`allocN 8n`) and the frame's exit reclaims it; this arm has no
        -- frame, so the block comes from the bump heap at 8n bytes.
        --
        -- THE LIFETIME OBLIGATION IS THE QBE ARM'S, and it still holds: the
        -- address must not outlive the frame (Mid.Ir's note — the surface
        -- rejects `return &local` for exactly this reason).  Here a block
        -- lives until the arena is reclaimed — which never happens (the
        -- boundary's `__reset` is a no-op), so it outlives the boundary call
        -- far more easily than the obligation needs, and every use the language
        -- permits is still in range.  What this arm does NOT get is the
        -- reclamation: a RECURSIVE defun allocates one block per frame (depth
        -- bounded by `stackLimit`), and a LOOP allocates one block per
        -- INVOCATION, not per iteration, because the cell is declared before
        -- the loop and reused by every back edge.
        RawAllocN count ->
            -- THE CELL COMES FROM THE MODULE FRAME (the cheap-lifetime unit's
            -- C1).  The block IS the native frame's raw memory — a loop-carried
            -- word local's auto-cell, or `Stat st;`/`ReadBlk`/`Exec`-shaped
            -- struct local — so its lifetime is exactly the frame's, and every
            -- defun on this arm already PUSHES one (`framePushBytes`, framed by
            -- `frameOn`).  The address is `cursor + 24 + 4*live +
            -- wordWidth*k`, where `live` is the header word the push wrote:
            -- cells sit ABOVE the scanned slots, so the walker reads slots only
            -- and a raw word is never scanned.  `k` is `st.nextCell`, and the
            -- push's size is `24 + 4*slots + wordWidth*cells`, so the two ends
            -- of the frame agree by construction (see `framePopBytes`).
            --
            -- THE CELL IS THE MACHINE WORD, 8 BYTES AT BOTH WIDTHS, and that
            -- is the old arm's own size (`allocN`'s `c.word * count`): a cell
            -- holds a raw word, and the stores the language emits into it are
            -- `i64.store`s.  A 4-byte stride here overlapped two cells (MEASURED:
            -- `Rt.cp-length`'s `p`/`c` cells shared 48..55, the walk returned 1
            -- for every string, and wasm2string's pin went 6:5 -> 6:1).
            --
            -- WHY THIS IS THE WHOLE OF THE 73% (MEASURED at the self-host
            -- door): `Rt.gcScanValueArray`'s `p`/`n` are loop-carried, so the
            -- lowerer makes each a cell and each collect allocated two of them
            -- from the immortal C heap — 767,061 calls, 12.3 MB of 16.8 MB.
            -- Frame cells give back one address computation per cell per call,
            -- and no allocation at all.
            if frameOn st.fx then
                Ok
                    ( load64 (gget frameCursorGlobal)
                        ++ i64c 2
                        ++ [ 0x86 ] -- i64.shl: `live` (slots) x 4, the w32 stride
                        ++ i64c frameHeaderBytes
                        ++ [ 0x7C ] -- i64.add: past the three header words
                        ++ i64c (wordWidth * st.nextCell)
                        ++ [ 0x7C ] -- i64.add: this call's cell offset
                    , { st | nextCell = st.nextCell + count }
                    )

            else
            -- THE VAL ARM KEEPS THE C HEAP (w720's choice, and it must stay
            -- BYTE-IDENTICAL: `frameOn` is False there, so there is no frame to
            -- carve and no depth guard to bound one).  The rest of this arm's
            -- rationale is unchanged from GC U4/PART A:
            --
            -- GC U4/PART A RESIDUE (w720): THE CELL COMES FROM THE C HEAP, NOT
            -- THE COLLECTING HEAP.  Two reasons, and the second is the one a
            -- run measured:
            --
            -- (1) LIFETIME.  This block is the NATIVE FRAME'S raw memory (QBE's
            -- `allocN 8n`, reclaimed by the frame's exit) — a loop-carried word
            -- local's auto-cell or a `Stat st;` struct local, i.e. RAW WORDS
            -- that no walker scans on either arm.  In the GC heap it was a
            -- class'd block with no root: the collector could reclaim it while
            -- its frame still used it.
            --
            -- (2) THE COLLECTOR'S OWN CELLS.  `Rt.gcMarkRoots`/`gcSweep`/
            -- `gcDrain`/`gcVerify` all carry `while` loops, so the surface
            -- lowers each with an auto-cell — and under `OSIER_JS_GC_STRESS`
            -- (collect at EVERY allocation) that cell's allocation re-entered
            -- the collector from inside the collector.  MEASURED as the
            -- 2000-frame die on every fixture, and the wasm stack named the
            -- cycle: gcMarkRoots -> __allocK -> Rt.gcAlloc -> Rt.collect ->
            -- gcMarkRoots.  It is NOT a depth-guard leak (the guard's inc in
            -- `guardBody` and its two dec sites are balanced: a 5000-cell
            -- program runs with collects OFF and never gains depth) and it is
            -- not a guard fix that cures it — the C-heap seat does not collect,
            -- so the cycle has no edge.
            --
            -- `__alloc` is the C heap's own bump seat: immortal, UNWALKED,
            -- bounded by `cHeapEnd`.  Nothing to scan (raw words only), nothing
            -- to free (the native frame's exit reclaimed it; here it lives as
            -- long as the arena, which is the boundary's contract for every
            -- C-heap block).
            case Dict.get "__alloc" st.fx.helpers of
                Nothing ->
                    refuse "RawAllocN (the frame block — this module was emitted without the boundary helpers)"

                Just allocIdx ->
                    Ok ( i64c (c.word * count) ++ callIdx allocIdx, st )

        -- W4: `allocvec(n)` — the element body of an n-element vector
        -- (`__allocVector`), zero-filled exactly as `Rt.allocVector` memsets it.
        RawAllocVector count ->
            case Dict.get "__allocVector" st.fx.helpers of
                Nothing ->
                    refuse "RawAllocVector (the vector body helper — this module was emitted without the boundary helpers)"

                Just idx ->
                    emitExp st count
                        |> Result.map (\( bytes, st1 ) -> ( bytes ++ callIdx idx, st1 ))

        -- W4: a byte of a RAW buffer: load8_u, zero-extended to the word class.
        RawByteLoad r ->
            emitExp st r.ptr
                |> Result.andThen
                    (\( p, st1 ) ->
                        emitExp st1 r.index
                            |> Result.map
                                (\( i, st2 ) ->
                                    ( w32 (p ++ i ++ [ 0x7C ]) ++ [ 0x2D, 0x00, 0x00, 0xAD ], st2 )
                                )
                    )

        -- W4: store one byte into a raw buffer (no barrier: raw bytes hold no
        -- GC pointers by construction — Mid.Ir's node contract).
        RawByteStore r ->
            emitExp st r.ptr
                |> Result.andThen
                    (\( p, st1 ) ->
                        emitExp st1 r.index
                            |> Result.andThen
                                (\( i, st2 ) ->
                                    emitExp st2 r.value
                                        |> Result.map
                                            (\( v, st3 ) ->
                                                ( w32 (p ++ i ++ [ 0x7C ])
                                                    ++ w32 v
                                                    ++ [ 0x3A, 0x00, 0x00 ]
                                                    ++ i64c 0
                                                , st3
                                                )
                                            )
                                )
                    )

        -- W4: byte i of a STRING value's bytes (`strbyte`): the data pointer is
        -- payload word 0, exactly as `pvS`/`cStrLenGo` read it.
        --
        -- J4b AT w32: the data pointer is BODY UNIT 0 of the code-1 cell (the
        -- same word `__unbox_data` answers), reached by untagging first — the
        -- val arm's payload load would read the block header.
        RawStrByte r ->
            if st.fx.word32 then
                emitExp st r.str
                    |> Result.andThen
                        (\( s, st1 ) ->
                            emitExp st1 r.index
                                |> Result.map
                                    (\( i, st2 ) ->
                                        let
                                            -- THE SLOTS COME FROM st2, NOT st:
                                            -- `i`'s own temporaries start at
                                            -- st1.next and the store to `slot`
                                            -- runs BEFORE them, so a slot taken
                                            -- from st.next is clobbered by the
                                            -- index expression it is about to
                                            -- index with (`strbyte(a, payload(i,
                                            -- 0))` read the payload AS the
                                            -- string and trapped on its tag).
                                            slot =
                                                st2.next

                                            islot =
                                                st2.next + 1
                                        in
                                        ( s
                                            ++ lset slot
                                            ++ i
                                            ++ lset islot
                                            ++ ifWord
                                                (wordTagOf st.fx slot ++ i32c (RtLayout.heapPtrTag st.fx.layout) ++ [ 0x46 ])
                                                (wordBodyOf st.fx slot
                                                    ++ [ 0x28, 0x02, 0x00 ]
                                                    ++ wordOf islot
                                                    ++ [ 0x6A, 0x2D, 0x00, 0x00, 0xAC ]
                                                )
                                                [ 0x00 ]
                                        , { st2 | next = max st2.next (islot + 1) }
                                        )
                                    )
                        )

            else
                emitExp st r.str
                    |> Result.andThen
                        (\( s, st1 ) ->
                            emitExp st1 r.index
                                |> Result.map
                                    (\( i, st2 ) ->
                                        ( w32 (load64 (off s c.payload) ++ i ++ [ 0x7C ])
                                            ++ [ 0x2D, 0x00, 0x00, 0xAD ]
                                        , st2
                                        )
                                    )
                        )

        -- W4: the ELEMENT COUNT of a vector/record — `payload32(v, 1)` on the val
        -- arm (Mid.Ir's RawVecLen contract), sign-extended into the word class.
        --
        -- J4b AT w32 it is the GC HEADER'S COUNT WORD, one instance word past the
        -- header's start (`body + heapHeaderOffset + wordBytes`), exactly as
        -- `Mid.Qbe.Lower.wordVecLen` reads it: the body IS the elements here, so
        -- the count is not in the body.  Only a heap object answers — a fixnum is
        -- a number and an immediate is not a collection, so both trap (the native
        -- reader dies by name).
        RawVecLen r ->
            if st.fx.word32 then
                emitExp st r.value
                    |> Result.map
                        (\( v, st1 ) ->
                            let
                                slot =
                                    st.next
                            in
                            ( v
                                ++ lset slot
                                ++ ifWord
                                    (wordTagOf st.fx slot ++ i32c (RtLayout.heapPtrTag st.fx.layout) ++ [ 0x46 ])
                                    (wordBodyOf st.fx slot
                                        ++ i32s (RtLayout.heapHeaderOffset st.fx.layout + st.fx.layout.wordBytes)
                                        ++ [ 0x6A, 0x28, 0x02, 0x00, 0xAC ]
                                    )
                                    [ 0x00 ]
                            , { st1 | next = max st1.next (slot + 1) }
                            )
                        )

            else
                emitExp st r.value
                    |> Result.map
                        (\( v, st1 ) ->
                            ( load32 (off v (c.payload + c.word)) ++ [ 0xAC ], st1 )
                        )

        -- W4: the ADDRESS of element `index` of a body base — the same
        -- `base + 40*i` RawVecLoad answers; the two nodes differ only in whether
        -- the element is then read as a value.
        RawVecAddr r ->
            emitExp st r.vec
                |> Result.andThen
                    (\( v, st1 ) ->
                        emitExp st1 r.index
                            |> Result.map (\( i, st2 ) -> ( elemAddr c v i, st2 ))
                    )

        RawCallRaw r ->
            case Dict.get r.sym st.fx.imports of
                Nothing ->
                    refuse ("the rawcall seat " ++ r.sym ++ " (no wasm import was declared for it)")

                Just idx ->
                    emitExps st r.args
                        |> Result.map
                            (\( argBytes, st1 ) ->
                                ( List.concat argBytes ++ callIdx idx, st1 )
                            )

        -- W3: a mid defun's `call X` (mid-c's `call`, a bare cross-module call,
        -- or `call Rt.<exported>`) is a call to a PROGRAM defun — an
        -- INTRA-module wasm call by key, not a boundary import.  The reach
        -- already put the callee in this module (`Mid.WasmModule.grefs`), so a
        -- key with no function index here is a dangling reference and is
        -- refused by name.
        RawCall r ->
            -- SELF-TAIL, WORD ABI.  `Mid.Rt`'s recursive walkers (`gcMarkRoots`,
            -- `gcMarkValuesTab`, `gcScanValueArray`, `gcClearClasses`, `gcDrain`,
            -- `gcSweep`) are written `return call Rt.x(i + 1)`, and a `word`-ABI
            -- call lowers to THIS node, not to `App`: before this arm existed the
            -- self-tail rewrite above only ever saw a front-end `App`, so every
            -- one of those walkers was a REAL wasm recursion — and the walkers
            -- nest per root, per slot, per heap class, so the depth guard fired
            -- on any program that collected (MEASURED: the js door died here at
            -- the pinned 2000 frames, and `stackLimit` 200000 did not save it).
            -- The rewrite is the same one `App` uses: evaluate the arguments into
            -- fresh locals, assign the parameters, restore the chain and `br`
            -- back to the loop.
            if r.sym == st.selfKey && st.tail && List.length r.args == st.selfArity then
                emitSelfTail st r.args

            else
                case Dict.get r.sym st.fx.funcs of
                    Nothing ->
                        refuse
                            ("the call to "
                                ++ r.sym
                                ++ " (not a defun of the emitted module — the reach and the RawCall edge disagree)"
                            )

                    Just idx ->
                        emitExps st r.args
                            |> Result.map
                                (\( argBytes, st1 ) ->
                                    ( List.concat argBytes ++ callIdx idx, st1 )
                                )

        -- W7a: the UNARY word ops.  Each is a narrowing plus one i32 op and a
        -- widening — `Mid.Qbe.Lower`'s `RawUn` arm, instruction for
        -- instruction: `~x` is `x ^ -1` at `w`, sign-extended back; `sext`/`uext`
        -- are the two extensions; `ftoi32` reads the float word's BITS as an f64
        -- and truncates toward zero.
        --
        -- THE ONE SEMANTIC DIFFERENCE, NAMED: `i32.trunc_f64_s` TRAPS on a NaN,
        -- an infinity or an out-of-range operand where QBE's `dtosi` is
        -- undefined behaviour (the native lane gets whatever the hardware
        -- does).  A trap is a catchable `RuntimeError` with no diagnostic, so it
        -- is loud but unnamed; it is recorded on this unit's result node rather
        -- than papered over with a saturating sequence the native lane does not
        -- have.
        RawUn r ->
            emitExp st r.v
                |> Result.map
                    (\( bytes, st1 ) ->
                        ( bytes
                            ++ (case r.op of
                                    RBitNot ->
                                        [ 0xA7, 0x41 ] ++ Bin.s64 -1 ++ [ 0x73, 0xAC ]

                                    RSext ->
                                        [ 0xA7, 0xAC ]

                                    RUext ->
                                        [ 0xA7, 0xAD ]

                                    RFToI32 ->
                                        [ 0xBF, 0xAA, 0xAC ]

                                    RFToI64 ->
                                        -- THE SAME READ, ONE INSTRUCTION SHORTER:
                                        -- `f64.reinterpret_i64` then
                                        -- `i64.trunc_f64_s` (0xB0) — no
                                        -- `i64.extend_i32_s` narrowing step, so
                                        -- the i64 the node promises IS the i64
                                        -- the backend's word class holds.  The
                                        -- trap/UB divergence named above applies
                                        -- to this arm unchanged.
                                        [ 0xBF, 0xB0 ]
                               )
                        , st1
                        )
                    )

        -- W7a: `vecstore` — store the VALUE CELL at `vec[i]`, at the val arm's
        -- 40-byte stride.  THERE IS NO BARRIER TO RUN ON THIS BACKEND: the wasm
        -- side owns a BUMP HEAP with no collection (this module's header, plan
        -- §5 item 1), so `Rt.vecStorePlain`'s whole body — five word stores and
        -- nothing else, runtime.mid's val-arm twin — IS the contract, and the
        -- young writer's remembered-set half has no collector to inform.  The
        -- node's own value is a dead word (Mid.Ir's effect contract), so the arm
        -- answers 0.
        --
        -- W8c: THE THREE RESERVED SLOTS ARE LIVE ACROSS THE WHOLE ARM.  `vec`,
        -- `i` and `value` are each evaluated into its own local and the five
        -- stores read all three at the end, so every sub-expression's SCRATCH
        -- has to be allocated ABOVE them — hence the chain starts at
        -- `valSlot + 1`.  Handing the first sub-expression `next = idxSlot`
        -- (W7a's shape) let a value expression that ALLOCATES scratch out of the
        -- index slot it had just been assigned: MEASURED by W8b's probe (its
        -- value was `mknum(41)` inline, and the mknum cell's address was written
        -- to the index local, so the store addressed `buf + 40*cellAddr` ->
        -- `RuntimeError: memory access out of bounds`; recorded as W8b finding
        -- A), and re-measured by this unit on the two-level value in
        -- /tmp/w349/probe/W8cVec.mid.  The 170-row sweep cannot see it (a
        -- vecstore whose value allocates is not on any served row), which is why
        -- the fix is proven by a probe.
        RawVecStore r ->
            let
                vecSlot =
                    st.next

                idxSlot =
                    st.next + 1

                valSlot =
                    st.next + 2
            in
            emitExp { st | next = valSlot + 1 } r.vec
                |> Result.andThen
                    (\( vecBytes, st1 ) ->
                        emitExp st1 r.index
                            |> Result.andThen
                                (\( idxBytes, st2 ) ->
                                    emitExp st2 r.value
                                        |> Result.map
                                            (\( valBytes, st3 ) ->
                                                ( vecBytes
                                                    ++ lset vecSlot
                                                    ++ idxBytes
                                                    ++ lset idxSlot
                                                    ++ valBytes
                                                    ++ lset valSlot
                                                    ++ (if st.fx.word32 then
                                                            -- J4b: ONE element IS one
                                                            -- 4-byte value word at this
                                                            -- width, so the write is the
                                                            -- single `store32` the val
                                                            -- arm's five words collapse
                                                            -- into (and the barrier is
                                                            -- still a no-op: the bump
                                                            -- heap never collects).
                                                            store32
                                                                (elemAddr c (lget vecSlot) (lget idxSlot))
                                                                (wordOf valSlot)

                                                        else
                                                            List.concat
                                                                (List.map
                                                                    (\k ->
                                                                        store64
                                                                            (off (elemAddr c (lget vecSlot) (lget idxSlot)) (c.word * k))
                                                                            (load64 (off (lget valSlot) (c.word * k)))
                                                                    )
                                                                    [ 0, 1, 2, 3, 4 ]
                                                                )
                                                       )
                                                    ++ i64c 0
                                                , { st3 | next = valSlot + 1 }
                                                )
                                            )
                                )
                    )

        WithRoots rooted ->
            -- DOCUMENTED NO-OP — `Mid.Qbe.Lower`'s arm for this node, mirrored
            -- (osier-compiler/src/Mid/Qbe/Lower.elm:5159): that backend's
            -- `rt_frame_enter` registers the whole pooled frame as one
            -- ROOT_VALUE_ARRAY, so every Value binder of `rooted.binders` is a
            -- live root for the entire body, and the node costs no code.  THIS
            -- backend has no collector at all — values live in a bump arena
            -- nothing reclaims (the boundary's `__reset` is a no-op), and a root
            -- is a root until the arena dies — so the same conclusion holds for
            -- a stronger reason.  The
            -- node is the backend-INDEPENDENT statement of the rooting
            -- discipline (Mid.Ir's header), and a backend without the
            -- rooted-frame convention lowers it to real pushes; this one has
            -- nothing to emit.  The body is lowered in place, into the same
            -- dest, exactly as the QBE arm's `lowerVal rooted.body dest s`.
            emitExp st rooted.body

        RawCmp r ->
            emitExp st r.a
                |> Result.andThen
                    (\( aBytes, st1 ) ->
                        emitExp st1 r.b
                            |> Result.map
                                (\( bBytes, st2 ) ->
                                    -- the opcode answers an i32 0/1; the node's
                                    -- value is a WORD, so it is widened back.
                                    ( aBytes ++ bBytes ++ [ rawCmpOpcode r.op, 0xAD ], st2 )
                                )
                    )

        -- W3: THE FLOAT WORD.  A "float word" in the mid lane is an i64 holding
        -- an f64's BITS (the val arm's `mkflt` stores exactly that in the cell's
        -- payload), so the arithmetic is reinterpret -> f64 op -> reinterpret
        -- back and nothing about the value layout changes.
        RawIToF e ->
            emitExp st e
                |> Result.map
                    (\( bytes, st1 ) ->
                        ( bytes ++ [ 0xB9, 0xBD ], st1 )
                    )

        RawFltBin r ->
            emitExp st r.a
                |> Result.andThen
                    (\( aBytes, st1 ) ->
                        emitExp st1 r.b
                            |> Result.map
                                (\( bBytes, st2 ) ->
                                    ( aBytes
                                        ++ [ 0xBF ]
                                        ++ bBytes
                                        ++ [ 0xBF ]
                                        ++ [ rawFltBinOpcode r.op, 0xBD ]
                                    , st2
                                    )
                                )
                    )

        RawFltCmp r ->
            emitExp st r.a
                |> Result.andThen
                    (\( aBytes, st1 ) ->
                        emitExp st1 r.b
                            |> Result.map
                                (\( bBytes, st2 ) ->
                                    ( aBytes
                                        ++ [ 0xBF ]
                                        ++ bBytes
                                        ++ [ 0xBF ]
                                        ++ [ rawFltCmpOpcode r.op, 0xAD ]
                                    , st2
                                    )
                                )
                    )

        -- W4: `fload(v)` reads payload word 0 — the f64 BITS — as a WORD.  The
        -- mid lane's float-word convention is "an i64 holding the bits" (see
        -- RawFltBin/RawIToF below, which reinterpret at the operand), so this is
        -- a WORD load, not an `f64.load`: W3 emitted `f64.load` here and no
        -- fixture reached it (it was recorded as ported-and-unexercised); the
        -- float printer is the first code that does, and `f64.load` would leave
        -- an f64 on the stack where the surrounding emitter expects an i64.
        RawLoadFlt e ->
            if st.fx.word32 then
                -- J4b: a w32 float is a code-12 cell whose body unit 0 holds
                -- the f64's 8 bytes, so the read UNTAGS first and loads 8 bytes
                -- at the body (`Mid.Qbe.Lower.wordFloatPayload`).  The val arm's
                -- `payload` load would read the block's header.
                emitExp st e
                    |> Result.map
                        (\( bytes, st1 ) ->
                            let
                                slot =
                                    st.next
                            in
                            ( bytes
                                ++ lset slot
                                ++ ifWord
                                    (wordTagOf st.fx slot ++ i32c (RtLayout.heapPtrTag st.fx.layout) ++ [ 0x46 ])
                                    (wordBodyOf st.fx slot ++ [ 0x29, 0x03, 0x00 ])
                                    [ 0x00 ]
                            , { st1 | next = max st1.next (slot + 1) }
                            )
                        )

            else
                emitExp st e
                    |> Result.map
                        (\( bytes, st1 ) ->
                            ( load64 (off bytes c.payload), st1 )
                        )

        -- W4: a DECLARED-C-SEAT call (`extern` in the .mid header): an import,
        -- exactly like `rawcall`, with the DECLARATION's widths deciding the
        -- register normalisation.  The boundary's import ABI is i64 in and i64
        -- out, so a C `int` (32-bit) argument is truncated and re-extended to
        -- its own signedness and a 32-bit result is read through its own
        -- extension — the width fix the QBE lane's `RawCallExtern` exists for.
        -- A float-width (FF64) argument or result is i64 BITS here, which is
        -- this emitter's float-word convention, so it needs no conversion.
        --
        -- W8f: THE FORK INTERCEPT, and it lands HERE because `fork` is an
        -- `extern` in runtime.mid's header (`extern fork() -> i32;`), so
        -- `rawcall fork()` reaches this emitter as a `RawCallExtern` and never
        -- as a `RawCallRaw` (MEASURED — the plan named the other node).
        -- One wasm instance cannot fork, so the child arm below it
        -- (`Rt.hostExecChild`'s dup2/execvp/_exit) is COMPILED BUT
        -- UNREACHABLE: the host's `__osier_spawn` starts a real process and
        -- answers a REAL pid, so `pid == 0` is never true.
        --
        -- WHY THE ARGUMENTS ARE THE LEAF'S OWN BINDERS.  `fork` takes none, and
        -- the child's command line lives only in the enclosing frame
        -- (`Rt.hostLeafExec`'s `argc`/`argv`, read off the decoded plan's
        -- `*CmdState`), so there is nothing at this site to read it out of
        -- memory from.  The arm therefore passes those two binders BY NAME.
        -- (The pipes the child inherits are not passed: the host's `pipe` seat
        -- created them and the exec leaf forks immediately after making its
        -- two, so the host pairs them itself.)
        --
        -- THE OTHER FORKS IN THE REACH GET `(0, 0)`, and that is a RUNTIME
        -- refusal, not an emit-time one: `Rt.execGo` — the SYNCHRONOUS prim
        -- runner behind a plan that is not a single plain command (a pipeline,
        -- a subshell, a redirect) — is reached from `Rt.exec-plan` and so is in
        -- every effect artifact's reach, with `argc0`/`argv0` locals of its
        -- own and a dup2-wired child this host does not serve.  Refusing it at
        -- EMIT time would fail every effect program's compile; passing `(0, 0)`
        -- makes `__osier_spawn` refuse BY NAME (`[seat: __osier_spawn]`) only
        -- if such a plan is ever actually executed.  No served row executes
        -- one (MEASURED: the sweep's two exec rows are single commands).
        RawCallExtern r ->
            if r.sym == "fork" then
                case Dict.get "__osier_spawn" st.fx.imports of
                    Nothing ->
                        Err "wasm: rawcall fork reached the emitter with no __osier_spawn import declared (the boundary import list and this arm disagree)"

                    Just spawnIdx ->
                        -- the declaration's own result width (i32), applied to
                        -- the i64 the seat answers — the same normalisation the
                        -- arm below applies to every FW32S extern result.
                        Ok
                            ( (case ( Dict.get "argc" st.names, Dict.get "argv" st.names ) of
                                ( Just argcIdx, Just argvIdx ) ->
                                    lget argcIdx ++ lget argvIdx

                                _ ->
                                    i64c 0 ++ i64c 0
                              )
                                ++ callIdx spawnIdx
                                ++ [ 0xA7, 0xAC ]
                            , st
                            )

            else
                case Dict.get r.sym st.fx.imports of
                    Nothing ->
                        refuse ("the extern seat " ++ r.sym ++ " (no wasm import was declared for it)")

                    Just idx ->
                        emitExps st r.args
                            |> Result.map
                                (\( argBytes, st1 ) ->
                                    ( List.concat
                                        (List.map2
                                            (\width bytes ->
                                                case width of
                                                    Mid.Ir.FW32S ->
                                                        bytes ++ [ 0xA7, 0xAC ]

                                                    Mid.Ir.FW32U ->
                                                        bytes ++ [ 0xA7, 0xAD ]

                                                    _ ->
                                                        bytes
                                            )
                                            r.argWidths
                                            argBytes
                                        )
                                        ++ callIdx idx
                                        ++ (case r.result of
                                                Mid.Ir.FW32S ->
                                                    [ 0xA7, 0xAC ]

                                                Mid.Ir.FW32U ->
                                                    [ 0xA7, 0xAD ]

                                                _ ->
                                                    []
                                           )
                                    , st1
                                    )
                                )

        other ->
            refuse ("the raw node " ++ unsafeLabel other)


{-| Emit a list of expressions in order, threading the local state.
-}
emitExps : St -> List Exp -> Result String ( List Bytes, St )
emitExps st exps =
    case exps of
        [] ->
            Ok ( [], st )

        e :: rest ->
            emitExp { st | tail = False } e
                |> Result.andThen
                    (\( bytes, st1 ) ->
                        emitExps st1 rest
                            |> Result.map
                                (\( more, st2 ) -> ( bytes :: more, st2 ))
                    )


{-| The address of word `index` at a stride of `bytes`: `ptr + bytes*index`,
narrowed to the i32 a wasm memory operand is.  The index is a WORD index in that
unit: `unitAddr wordWidth` for the host word, `unitAddr layout.wordBytes` for the
value word (`RawWordLoad`/`RawWordStore`'s `unit`).
-}
unitAddr : Int -> Bytes -> Bytes -> Bytes
unitAddr bytes ptrBytes indexBytes =
    ptrBytes
        ++ indexBytes
        ++ [ 0x42 ]
        ++ Bin.s64 bytes
        ++ [ 0x7E, 0x7C, 0xA7 ]


{-| HOW MANY BYTES ONE RAW WORD IS, per the IR's `unit` (`Mid.Ir`'s node note):
the host word for `UnitMachine` — 8 at every width — and the VALUE word for
`UnitValue`, `layout.wordBytes` (4 at QBE_WORDWIDTH=32).
-}
unitBytes : Fx -> RawUnit -> Int
unitBytes fx unit =
    case unit of
        UnitMachine ->
            wordWidth

        UnitValue ->
            fx.layout.wordBytes


{-| The load of one raw word of `bytes` bytes, widened into the word class: an
`i64.load` at 8 (the machine word — and the value word at w64, which is why the
w64 emit is unchanged), an `i32.load` + `i64.extend_i32_s` at 4 (the native
lane's `loadw` + `extsw`).
-}
unitLoad : Int -> Bytes
unitLoad bytes =
    if bytes == wordWidth then
        [ 0x29, 0x03, 0x00 ]

    else
        [ 0x28, 0x02, 0x00, 0xAC ]


{-| The store half of `unitLoad`: the value expression is an i64 at the word
class, so the narrow arm wraps it to the i32 the store takes.
-}
unitStore : Int -> Bytes -> Bytes
unitStore bytes valueBytes =
    if bytes == wordWidth then
        valueBytes ++ [ 0x37, 0x03, 0x00 ]

    else
        valueBytes ++ [ 0xA7, 0x36, 0x02, 0x00 ]


{-| How a `RawBinOp` lowers: an i64 instruction at the word class, or an i32
instruction between two narrowings (`BinWide`) with a SIGNED widening back.  The
split is `Mid.Ir`'s own: the integer family (`+ - * /`) and THE THREE SHIFTS are
i64 word ops, and the remaining bitwise three (and/or/xor) are i32 (the IR's
`RawBin` note, kept backend-neutral there and realised here).
-}
type RawBinShape
    = BinWord Int
    | BinWide Int


rawBinShape : RawBinOp -> RawBinShape
rawBinShape op =
    case op of
        RAdd ->
            BinWord 0x7C

        RSub ->
            BinWord 0x7D

        RMul ->
            BinWord 0x7E

        RDiv ->
            -- W4: `i64.div_s` — the runtime's own signed division (numFill's
            -- digit split, floatText's `(dot + 7) / 8`).
            BinWord 0x7F

        RBitAnd ->
            BinWide 0x71

        RBitOr ->
            BinWide 0x72

        RBitXor ->
            BinWide 0x73

        RShl ->
            -- W8: the SHIFTS are word-width ops, so they are `i64.shl` (0x86)
            -- and NOT the `BinWide` i32 shape the three bitwise ops keep.  The
            -- count is taken modulo 64 by the instruction's own definition —
            -- the same hardware rule QBE documents for `l`
            -- (vendor/qbe/doc/il.txt:698-704), and the mirror of
            -- `Mid.Qbe.Lower`'s `L` arm.
            BinWord 0x86

        RShAr ->
            BinWord 0x87

        RShR ->
            BinWord 0x88


{-| The SIGNED i64 comparison opcodes.  Every `RawCmpOp` is ported: a comparison
is one instruction and a word's class is already the emitter's only word class,
so unlike the arithmetic family there is no shape it cannot carry.  The result
is the raw word 0/1 (`i64.extend_i32`), which is what the mid lane's own
`c == 1` produces and what `emitIf`'s word test consumes.
-}
rawCmpOpcode : RawCmpOp -> Int
rawCmpOpcode op =
    case op of
        RCeq ->
            0x51

        RCne ->
            0x52

        RClts ->
            0x53

        RCgts ->
            0x55

        RCles ->
            0x57

        RCges ->
            0x59


rawFltBinOpcode : RawFltBinOp -> Int
rawFltBinOpcode op =
    case op of
        RFAdd ->
            0xA0

        RFSub ->
            0xA1

        RFMul ->
            0xA2

        RFDiv ->
            0xA3


rawFltCmpOpcode : RawFltCmpOp -> Int
rawFltCmpOpcode op =
    case op of
        RFEq ->
            0x61

        RFNe ->
            0x62

        RFLt ->
            0x63

        RFGt ->
            0x64

        RFLe ->
            0x65

        RFGe ->
            0x66


-- ============================ BYTE HELPERS ============================


{-| THE CELL SHAPE, as the value-model builders read it — the ONE derived view
of `Mid.RtLayout.ValLayout`'s sizes (`valSizeBytes`/`payloadBase`/`wordBytes`).

VAL-REMOVAL V2/J2: the emitters take the record instead of the three constants,
so the 8-byte and 4-byte instances are the SAME code with a different record; a
builder that needs numbers takes a `Cell` (a `fx`/`st` site passes
`cellOf fx.layout` / `cellOf st.fx.layout`).  The 40-byte instance this was
first written for is gone (0.6/0.7) — `cellOf` reads a layout, never a named
instance.
-}
type alias Cell =
    { size : Int
    , payload : Int
    , word : Int
    }


cellOf : RtLayout.ValLayout -> Cell
cellOf layout =
    { size = layout.valSizeBytes
    , payload = layout.payloadBase
    , word = layout.wordBytes
    }


{-| THE MACHINE WORD — the host word, 8 bytes at every width: the fixed cell
block and the `UnitMachine` half of `RawWordLoad`/`RawWordStore` are host data,
so they read the module constant and never a layout instance (VAL-REMOVAL 0.7 —
the `valLayout` they used to spell is gone).  The `UnitValue` half is the VALUE
word and reads `layout.wordBytes` through `unitBytes` instead; at w64 the two
coincide, which is the whole reason this constant was once enough.
-}
wordWidth : Int
wordWidth =
    RtLayout.wordBytes


i64c : Int -> Bytes
i64c n =
    0x42 :: Bin.s64 n


{-| `i32.const`.  BOTH integer constants' immediates are SLEB128 in the binary
format, so this is the SAME encoder as `i64c`'s (`Bin.s64`).  It used to be
`Bin.u32`, which is unsigned: a negative value was CLAMPED to `0x00` and a
value in [64, 128) was written as one byte whose 0x40 bit reads back NEGATIVE
(`i32c 100` decoded as -28).  `s64` reproduces `u32`'s bytes on [0, 64) and
encodes the rest correctly, which is why this change moves no in-range constant.
-}
i32c : Int -> Bytes
i32c n =
    0x41 :: Bin.s64 n


{-| The name the negative-immediate call sites use (a signed memory offset or
mask).  ONE encoder, two names: a second body is how `i32c`'s unsigned form
survived as long as it did.
-}
i32s : Int -> Bytes
i32s n =
    i32c n


lget : Int -> Bytes
lget i =
    0x20 :: Bin.u32 i


lset : Int -> Bytes
lset i =
    0x21 :: Bin.u32 i


gset : Int -> Bytes
gset i =
    0x24 :: Bin.u32 i


{-| `global.get` — the read half of `gset`.  W7c needs it for the floor
(global 2): `__malloc` reads the CURSOR and advances the floor to it.  The
write half's other reader, the boundary's `__reset` rewind, is gone (that
export is a no-op since the arena went monotone).
-}
gget : Int -> Bytes
gget i =
    0x23 :: Bin.u32 i


callIdx : Int -> Bytes
callIdx i =
    0x10 :: Bin.u32 i


w32 : Bytes -> Bytes
w32 addr =
    addr ++ [ 0xA7 ]


load32 : Bytes -> Bytes
load32 addr =
    w32 addr ++ [ 0x28, 0x02, 0x00 ]


load64 : Bytes -> Bytes
load64 addr =
    w32 addr ++ [ 0x29, 0x03, 0x00 ]


store32 : Bytes -> Bytes -> Bytes
store32 addr value =
    w32 addr ++ value ++ [ 0x36, 0x02, 0x00 ]


store64 : Bytes -> Bytes -> Bytes
store64 addr value =
    w32 addr ++ value ++ [ 0x37, 0x03, 0x00 ]


store8 : Bytes -> Bytes -> Bytes
store8 addr value =
    w32 addr ++ value ++ [ 0x3A, 0x00, 0x00 ]


{-| W8a (cffi U6): `width` bytes at `ptr + off`, WIDENED into the word class in
ONE instruction — the wasm mirror of QBE's `=l loadsh` (`Mid.Qbe.Lower`'s
`memLoadOp`, MEASURED against the vendored qbe: `loadsh` of 0xFFFE is -2,
`loaduh` 65534, `loaduw` 4294967295).  MemB = i64.load8_s/u, MemH =
i64.load16_s/u, MemW = i64.load32_s/u.

The BYTE offset rides the memory operand's `offset` immediate (wasm adds it to
the address before the bounds check), so the computed address is the bare
pointer.  The SIGN is the node's own field, never inferred: `i32` and `u32` are
the same four bytes and only the declaration says which extension the read
needs (`Mid.Ir.RawMemLoad`'s note).
-}
memLoad : MemWidth -> Bool -> Bytes -> Int -> Bytes
memLoad width signed ptrBytes byteOff =
    w32 ptrBytes ++ memLoadOpcode width signed ++ [ memAlign width ] ++ Bin.u32 byteOff


{-| W8a (cffi U6): the store mirror — the LOW `width` bytes of the word value,
`store8`/`store16`/`store32` at the i64 class.  No extension and no sign: both
signs write the same bytes (`Mid.Ir.RawMemStore`).  NO BARRIER either — a narrow
field is host data, never a GC Value reference, so the write barrier the
`RawVecStore` arm spells out does not apply.
-}
memStore : MemWidth -> Bytes -> Int -> Bytes -> Bytes
memStore width ptrBytes byteOff valueBytes =
    w32 ptrBytes ++ valueBytes ++ memStoreOpcode width ++ [ memAlign width ] ++ Bin.u32 byteOff


{-| `Mid.Qbe.Lower.memLoadOp`, opcode for opcode.  The i64 forms are chosen over
`i32.load8_s` + `i64.extend_i32_s` because the word class IS i64 and the
single instruction is the same extension QBE performs in one `loadsh`.
-}
memLoadOpcode : MemWidth -> Bool -> Bytes
memLoadOpcode width signed =
    case ( width, signed ) of
        ( MemB, True ) ->
            [ 0x30 ]

        ( MemB, False ) ->
            [ 0x31 ]

        ( MemH, True ) ->
            [ 0x32 ]

        ( MemH, False ) ->
            [ 0x33 ]

        ( MemW, True ) ->
            [ 0x34 ]

        ( MemW, False ) ->
            [ 0x35 ]


{-| `Mid.Qbe.Lower.memStoreTy`, opcode for opcode (StoreB/StoreH/StoreW).
-}
memStoreOpcode : MemWidth -> Bytes
memStoreOpcode width =
    case width of
        MemB ->
            [ 0x3C ]

        MemH ->
            [ 0x3D ]

        MemW ->
            [ 0x3E ]


{-| The memory operand's alignment HINT, log2 of the access width.  Wasm
validates only that the hint does not EXCEED the access size, so an unaligned
field still works; where a field actually lands is the layout table's business
(`Mid.RtLayout`), not this emitter's.
-}
memAlign : MemWidth -> Int
memAlign width =
    case width of
        MemB ->
            0

        MemH ->
            1

        MemW ->
            2


{-| `address + k` as an i64 expression.
-}
off : Bytes -> Int -> Bytes
off addr k =
    addr ++ i64c k ++ [ 0x7C ]


-- ============================ NAMES FOR REFUSALS ============================
-- Every constructor this slice does not lower is refused BY NAME.  These
-- matches are exhaustive, so a constructor added to `Mid.Ir` fails the build.


expLabel : Exp -> String
expLabel exp =
    case exp of
        Lit lit ->
            "the literal " ++ litLabel lit

        Var _ ->
            "Var"

        GRef ref ->
            "GRef " ++ ref.key ++ " (a call between defuns — W4)"

        StreamRef _ ->
            "StreamRef"

        Lam _ ->
            "Lam (a nested closure)"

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

        Unsafe _ ->
            "Unsafe"


litLabel : Lit -> String
litLabel lit =
    case lit of
        LNumber _ ->
            "LNumber"

        LNumberBig _ ->
            "LNumberBig (an i64 literal outside 2^53)"

        LFloat _ ->
            "LFloat"

        LString _ ->
            "LString"

        LSymbol _ ->
            "LSymbol"

        LBoolean _ ->
            "LBoolean"


unsafeLabel : UnsafeNode -> String
unsafeLabel node =
    case node of
        RawCall _ ->
            "RawCall"

        RawTagOf _ ->
            "RawTagOf"

        RawPayload _ ->
            "RawPayload"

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

        RawPayload32 _ ->
            "RawPayload32"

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

        RawCallRaw _ ->
            "RawCallRaw"

        RawCallExtern _ ->
            "RawCallExtern"

        RawCallAgg _ ->
            "RawCallAgg"

        RawDataAddr _ ->
            "RawDataAddr"

        RawCStr _ ->
            "RawCStr"

        RawSym _ ->
            "RawSym"

        RawAllocN _ ->
            "RawAllocN"

        RawTailCall _ ->
            "RawTailCall"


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


refuse : String -> Result String a
refuse what =
    Err
        ("wasm: "
            ++ what
            ++ " is not ported by this emitter (Mid.Wasm.Emit's header lists the ported set: word/string/symbol/bool literals, binders, let, a classed if, ShortOr/ShortAnd, App/GRef (a saturated self-tail becomes a loop, any other saturated call a direct wasm call), the whole RawBin family (the integer ops at i64, the bitwise six at i32 between a wrap and an extension), RawCmp, RawUn, the word/byte load-store family, the width-typed struct field (RawMemLoad/RawMemStore: i8/u8/i16/u16/i32/u32), RawTagIs/RawPayload/RawPayload32/RawMkValue/RawVecBody/RawVecLoad/RawVecAddr/RawVecStore/RawVecLen/RawStrByte/RawCStr, RawAllocRaw/RawAllocVector (the bump heap), RawCall/RawCallRaw/RawCallExtern, RawIToF/RawFltBin/RawFltCmp/RawLoadFlt (the float word), WithRoots (the rooted-frame no-op), RawSym/RawCallAgg (the function table and call_indirect). STILL REFUSED BY NAME: the aggregate/closure forms (Lam, an under-applied App, a bare GRef), Case/Con/Tup/Record*/ListLit, Loop/Break/Continue, RawTagOf/RawTailCall/RawDataAddr/RawAllocN, and LFloat)"
        )


{-| THE VALUE CELL WRITER, and the reason `RawMkValue` and `RawMkNumAssert` are
one arm's worth of code: on this lane they are the SAME cell.  `__alloc(valSizeBytes)`
+ the tag at offset 0 + one payload word per word at `payloadBase + wordWidth*i`
(the boundary heap's cell block, plan §2 D3).  `what` is the name a refusal
reports when the module was emitted without a heap (W1's mode) — the only way
this writer can fail.
-}
emitValueCell : St -> String -> Int -> List Exp -> Result String ( Bytes, St )
emitValueCell st what tag words =
    let
        c =
            cellOf st.fx.layout
    in
    case st.fx.alloc of
        Nothing ->
            refuse (what ++ " (the heap cell a value is built in — the boundary heap is W2's)")

        Just allocIdx ->
            emitExps st words
                |> Result.map
                    (\( wordBytes, st1 ) ->
                        let
                            cell =
                                st1.next

                            st2 =
                                { st1 | next = cell + 1 }
                        in
                        ( i64c c.size
                            ++ callIdx allocIdx
                            ++ lset cell
                            ++ store32 (lget cell) (i32c tag)
                            ++ List.concat
                                (List.indexedMap
                                    (\i w ->
                                        store64 (off (lget cell) (c.payload + c.word * i)) w
                                    )
                                    wordBytes
                                )
                            ++ lget cell
                        , st2
                        )
                    )


-- ============================ SMALL HELPERS ============================


distinct : List Int -> List Int
distinct items =
    List.foldl
        (\x acc ->
            if List.member x acc then
                acc

            else
                acc ++ [ x ]
        )
        []
        items


indexOf : Int -> List Int -> Int
indexOf wanted items =
    let
        go i rest =
            case rest of
                [] ->
                    0

                x :: more ->
                    if x == wanted then
                        i

                    else
                        go (i + 1) more
    in
    go 0 items


sequence : List (Result String a) -> Result String (List a)
sequence results =
    List.foldr (Result.map2 (::)) (Ok []) results
