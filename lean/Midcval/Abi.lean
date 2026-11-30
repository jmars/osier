/-
midcval — Abi: THE FRAME ABI AND THE VALUE-ORIGIN TABLE, stated once.

SCOPE.  This file is the validator's AXIOM SET: the numbers and symbol tables
that `lean/Midcval/*.lean` reason with, each with the source it was measured
from.  Nothing here computes anything about a program; it is the vocabulary.

STATUS.  Every constant below was MEASURED from the tree at the revision named
in its docstring, and `tools/midcval/abi-probe.sh` re-measures the ones the
emitter can move (S0).  A PASS there is evidence the shape has not drifted; it
is not evidence the shape is correct — that is the contracts' job
(docs/mid-c.md §3), not this file's.

THE FRAME (the word arm's native block, perf U-N2).  A defun that holds a
ROOTED frame allocates `24 + 8*nslots` bytes and moves `%f` past a THREE-WORD
header:

    %f - 24   live   the bump count the chain walk reads as its scan length
    %f - 16   next   the parent frame (globals word 1 is the chain head)
    %f - 8    wm     the root-registry depth the frame entered at
    %f + 8*k  slot k  (the slot base; `%s<k> =l add %f, 8*k`)

The collector's chain walk is runtime.mid:7306-7329: `f = wload(glob, 1)` then,
per frame, `gcScanValueArray(f + 24, wload(f, 0))` — the scan window is
`[f+24, f+24+8*live)`.  Lower.elm's `nativeFrameHdrBytes = 24`
(Lower.elm:15700-15702), `liveFieldBack = nativeFrameHdrBytes`
(Lower.elm:15684-15686) and `registryDepthOff = 40` (Lower.elm:15708-15710) are
the same numbers, and the prologue/epilogue that write them are
Lower.elm:15555-15600 (the LINK runs LAST: "The ORDER is the correctness
property") and Lower.elm:7151 (the bump precedes every call that can reach a
safepoint).

THE OTHER TWO FRAME SHAPES, recognized so they are never mistaken for the
native one (Lower.elm:483-506, the `Pro` type):

  * FRAME-FREE (`PLeaf`/`PAlloc`, Lower.elm:486-506): `%f =l alloc8 (8*nslots)`
    with NO header, NO `%lp`, NO link.  The block is a plain QBE stack slot:
    unregistered, unzeroed, never scanned.  It is sound exactly when nothing
    that must survive a collection lives in it.
  * POOLED (`PFrame` on the val arm, Lower.elm:15393-15410): `%f =l call
    $q_Rt_x2eframeEnter(l nslots)` — a heap block registered as a kind-2 root.
    The validator REFUSES this shape (see `Ssa.lean`'s `FrameKind`): it never
    appears in a word-arm emit (MEASURED: 0 occurrences of `frameEnter` in the
    user-mid group and in tools/bootstrap/compiler.ssa), and shipping an
    untested check for it would be worse than refusing it loudly.

VALUE ORIGIN (plan §1 D4).  At .ssa level a Value and a raw word are both `l`,
so origin is a 3-point lattice and the default is the SOUND one:
`call $q_*` (a Mid defun) → VAL; `$rt_*`/bare externs → the table below
(`externOrigin`), unknown → VAL; arithmetic/bitwise/shift/convert/compare
results → WORD; `loadl` of a slot → that slot's class; `%f`, `%lp`, `%fg`,
`%fna` and `alloc8` → RAWPTR.  Over-approximating VAL is sound for rooting and
may over-report a rawAbi word result held across a later safepoint; that count
is MEASURED by the run, not fixed here (plan §8 Q1: an owner decision).
-/

namespace Midcval

/-! ## 1. The lattice -/

/-- What an `l` value may be, for the rooting checks.  `val` is TOP: it is what
an unknown value is, and joining it with anything stays `val` (deny by
default — the emitter's own rule, Lower.elm:149). -/
inductive Origin
  | val     -- may hold a TAGGED POINTER: the collector may move it
  | imm     -- a CONSTANT from the text: a fixnum (tag 0) or the enter-time 0,
            -- which the scan reads as "no payload" — GC-safe but not a pointer
  | word    -- a COMPUTED word (arithmetic/bitwise/shift/convert/compare, or a
            -- sub-word load): its TAG is not known from the text
  | rawptr  -- a proven address (a frame slot, a raw block, the globals)
  deriving Repr, DecidableEq, Inhabited

/-- The join of the may-lattice: `val` absorbs (it is the sound default).
`imm` is below both non-`val` points: a constant joined with a computed word is
a computed word. -/
def Origin.join : Origin → Origin → Origin
  | .val, _ => .val
  | _, .val => .val
  | .imm, x => x
  | x, .imm => x
  | .word, .word => .word
  | _, _ => .rawptr

instance : Max Origin := ⟨Origin.join⟩

/-- Is this origin one the collector must treat as a reference? -/
def Origin.isVal : Origin → Bool
  | .val => true
  | _ => false

/-- The tag bits the collector MISREADS, as a mask over `0..7`: bit 1 (a word
FOLLOWED as a heap pointer) and bit 7 (the POISON a forwarded young body
carries).  MEASURED, runtime.mid:6988-7003 (`Rt.gcScavValue`, the word arm):
`tag = v & 7`; 1 → follow; 7 → `Rt.gcVD` dies; every other tag → an immediate,
skipped. -/
def unsafeTagBits : Nat := ((1 : Nat) <<< 1) ||| ((1 : Nat) <<< 7)

/-- May a scanned slot hold this word without the collector misreading it?

R2's contract (docs/mid-c.md §3 contract 1 + Lower.elm:15580-15585) is "a VAL or
the constant 0".  The two halves are separate facts and both are safe:

  * a GENUINE pointer is safe — tag 1 is the tag the scan FOLLOWS, and following
    it is the relocation the program needs;
  * a word whose possible tags are neither 1 nor 7 is safe — the scan SKIPS it.

So the unsafe case is exactly a word that may carry tag 1 without BEING the
tagged pointer, or that may carry the poison tag 7.  TWO MASKS separate them,
and the reason is the JOIN:

  * `tag` — every tag the word may carry, whatever it is;
  * `tagNotPtr` — the tags it may carry when it is NOT the pointer (0 when the
    word IS the pointer, `tag` otherwise).

A single `ptr : Bool` cannot be joined: `ptr` is an IS-property, so `a || b`
claims "one of the arms IS the pointer" for the whole join, and a word that is a
Value on one path and an interior `add %v, 8` on another became `ptr = true` and
SCAN-SAFE on both (review B1', MEASURED: R2 0 on a diamond that stores an
interior tag-1 word).  Both masks are MAY sets, so `|||` is exactly the right
join, and the interior arm keeps its tag 1 in `tagNotPtr`.  `heap` (Origin's
other bit) is NOT this predicate: it means "may be OR BE DERIVED from a tagged
pointer", and an interior address — `%c = add %v, 8` off a Value, MEASURED as
R2-silent before this predicate — is heap-derived, tag 1, and NOT a pointer:
`gcScavPtr(v-1)` reads a garbage header there (runtime.mid:8822-8824's own
words).  `tag` alone is also NOT the predicate: taken alone it flags every
stored Value, whose own word has tag 1 (that is the tag the emit's `or %t5, 1`
builds) — which is what `tagNotPtr = 0` exempts. -/
def isScanSafe (tagNotPtr tag : Nat) : Bool :=
  -- the POISON is a misread whatever the value is (a genuine Value never
  -- carries it), so tag 7 is checked first and unconditionally
  (tag &&& ((1 : Nat) <<< 7)) == 0
    && ((tagNotPtr &&& ((1 : Nat) <<< 1)) == 0)

/-! ## 2. The frame constants (each cites its source) -/

/-- The native frame header's width in bytes — THREE words.  Lower.elm:15700
(`nativeFrameHdrBytes = 24`); runtime.mid:7315-7320 spells the same numbers
(`live@0`, `next@8`, `wm@16`, slots begin at `+24`).

IT IS 24 AT BOTH WORD WIDTHS, and that is MEASURED, not inherited: Lower.elm
keeps `nativeFrameHdrBytes` a constant (words 0..2 are `l`-class header words —
`live`, `next`, `wm` — read and written with the 8-byte ops at both widths), and
both emits spell the same prologue — `%f =l add %f, 24`, `%lp =l sub %f, 24`,
`%fg =l add $rt_glob, 8`, `%fwm =l add $rt_glob, 40`, `storel 0, %lp` (MEASURED
on a w64 and a w32 Vecfill emit: 290/292 `add %f, 24`, 286/288 `%lp = sub`, 29/29
`%fwm = add $rt_glob, 40`, 592/588 `%fg =l add $rt_glob, 8`).  Only the SLOT
stride follows the word width (`Layout.slotStride`), so the 32-byte header the
U1c-2b instrument proposed is NOT what the current emit carries. -/
def hdrBytes : Nat := 24

/-- THE WORD-PARAMETERISED PART OF THE ABI: the word width the emit declares and
the stride of one frame slot (a Value word).

MEASURED, both arms of the shipping tree:
  * word 64 (`QBE_VALREP=word QBE_WORDWIDTH=64`, the default): `type :val = align
    8 { l }`, frame slots at `%f + 8k` (`%s1 =l add %f, 8`), `alloc8 24 + 8n`.
  * word 32 (`QBE_WORDWIDTH=32`): `type :val = align 8 { w }`, frame slots at
    `%f + 4k` (`%s1 =l add %f, 4`), `alloc8 24 + 4n`; the header stays `l`-class
    and 24 bytes (`storel 0, %lp`, `%lp =l sub %f, 24`), and a slot is written and
    read with the 4-byte op (`storew`/`loadw`).

THE ARM IS THE OTHER FLAG, AND IT IS NOT A LAYOUT.  `QBE_VALREP=val` is the
40-byte VALUE CELL arm (`type :val = align 8 { w, l, l, l, l }`) whose frame is a
POOLED heap block (`%f =l call $q_Rt_x2eframeEnter(...)`); `Ssa.FrameKind.pooled`
is a REFUSAL, so no check in this library ever runs on that arm and there is
nothing for a layout record to parameterise (MEASURED, `Abi`'s pool note: 0
occurrences of `frameEnter` in the word-arm emits).  `WordWidth`/`Layout` is the
WORD arm's geometry only. -/
structure Layout where
  /-- the word width the emit declares: 32 or 64 -/
  width : Nat
  /-- bytes per frame slot AND per heap Value word: 4 at 32, 8 at 64 -/
  slotStride : Nat
  deriving Repr, Inhabited, BEq

/-- The 8-byte word arm — the default, and every w64 number on record. -/
def word64Layout : Layout := { width := 64, slotStride := 8 }

/-- The 4-byte word arm (VAL-REMOVAL U1b/U1c). -/
def word32Layout : Layout := { width := 32, slotStride := 4 }

/-- Is `op` the store that writes ONE WHOLE VALUE WORD at this layout?  At 8
bytes that is `storel`; at 4 bytes `storew`.  The R2/R5 rule keys on this: a
store narrower than a word leaves the rest of the slot stale, and (at 8 bytes) a
`storel` covers exactly one slot. -/
def Layout.isWordStore (l : Layout) (op : String) : Bool :=
  if l.slotStride == 8 then op == "storel" else op == "storew"

/-- The load that reads ONE WHOLE VALUE WORD at this layout (`loadl` at 8,
`loadw` at 4).  A `loadl` at 4 bytes spans TWO slots, so it is not a slot's
content and never carries a slot fact. -/
def Layout.isWordLoad (l : Layout) (op : String) : Bool :=
  if l.slotStride == 8 then op == "loadl" else op == "loadw"

/-- The Value loads the emit spells on this layout: the word load plus its
unsigned/signed widening forms (a 4-byte `loaduw` of a Value word at 32). -/
def Layout.isValueLoad (l : Layout) (op : String) : Bool :=
  l.isWordLoad op || (l.slotStride == 4 && (op == "loaduw" || op == "loadub"))

/-- `%lp = %f - 24`: the live word, reached from the slot base.  Lower.elm:15684
(`liveFieldBack = nativeFrameHdrBytes`). -/
def liveFieldBack : Nat := 24

/-- The root registry's depth, as a byte offset into `$rt_glob`: word 5.
Lower.elm:15708-15710 (`registryDepthOff = 40`). -/
def registryDepthOff : Nat := 40

/-- The globals block's symbol.  The frame chain's head is its word 1, and the
link/unlink are `storel %lp, %fg` / `storel %fp, %fg` where
`%fg =l add $rt_glob, 8` — i.e. `linkOff` bytes in.  runtime.mid:7306-7307
("glob word 1 is frame_top"). -/
def globSym : String := "rt_glob"

/-- `globals word 1` in bytes. -/
def linkOff : Nat := 8

/-- The frame-block size a native frame's `alloc8` must carry. -/
def frameBytes (l : Layout) (nslots : Nat) : Nat := hdrBytes + l.slotStride * nslots

/-! ## 3. Symbols: who is a Mid defun, who is an extern, who can collect -/

/-- The mangler's escape for a non-identifier byte: `Mid.Qbe.Print`'s
`mangle` writes `_x<hex>` (MEASURED: `Rt.allocRecord` → `Rt_x2eallocRecord`,
`Rt.apply-tail` → `Rt_x2eapply_x2dtail`).  De-mangling is only used to read a
NAME, never to decide a value's origin from a name we did not also see called
against a body in this module. -/
def demangle (s : String) : String :=
  s.replace "_x2e" "." |>.replace "_x2d" "-" |>.replace "_x3d" "="
    |>.replace "_x3c" "<" |>.replace "_x3e" ">" |>.replace "_x3a" ":"

/-- A defun this module DEFINES: the printer prefixes Mid keys with `q_`
(Lower.elm's `qname`, `"q_" ++ mangle key`). -/
def isMidDefun (sym : String) : Bool := sym.startsWith "q_"

/-- The KEY a symbol names, de-mangled: drop the printer's `q_` prefix (every
Mid defun is emitted as `$q_<mangled key>`, `isMidDefun`) and undo the escapes.

ONE rule, used by BOTH `isAllocSeat` and `isNoReturn`.  A second copy is exactly
how `isAllocSeat` came to match no real symbol at all: it de-mangled the symbol
WITHOUT dropping `q_`, so `"q_Rt.allocSym".startsWith "Rt.alloc"` was false for
every emitted name and the seat-root arm was dead code (handoff-midcval-
validator-core-review, BLOCKING 2). -/
def demangleKey (sym : String) : String :=
  demangle (if sym.startsWith "q_" then (sym.drop 2).toString else sym)

/-- The allocator/collector seats.  These are ROOTS of the safepoint fixpoint
regardless of what their bodies call: an `Rt.alloc*` seat can trigger a
collection between its entry and its return.  The list is the plan's §1 D4
naming ("the `Rt.alloc*`/`allocVector`/`allocRaw` keys and the `rt_*`
allocating helpers"), read off the EMITTED names (MEASURED: the 7 `Rt.alloc*`
seats + `Rt.cons`/`Rt.boxInt`/`Rt.vecStore*`/`Rt.rootPush*`/`Rt.apply*`/
`Rt.collect`/`Rt.gcAlloc*` in tools/bootstrap/compiler.ssa) — NOT read from
`Mid.Rt.allocating`, which the validator must not consult (plan §1 D2).

The match runs on `demangleKey`, so it sees `Rt.allocSym` for the emitted
`$q_Rt_x2eallocSym`; without that prefix strip the arm is dead and the seats
enter the fixpoint only through their bodies, which contradicts this table
(MEASURED before the fix: 1,651 seed call sites hinged on it, 1,645 of them
`Rt.emptylist`, right only because that body cannot collect). -/
def isAllocSeat (sym : String) : Bool :=
  let k := demangleKey sym
  let families :=
    ["Rt.alloc", "Rt.collect", "Rt.gcAlloc", "Rt.gcGrow", "Rt.gcInit",
     "Rt.gcPromoteAlloc", "Rt.gcScav", "Rt.gcSweep", "Rt.gcDrain",
     "Rt.cons", "Rt.emptylist", "Rt.boxInt", "Rt.boxFloat", "Rt.vecAlloc",
     "Rt.apply", "Rt.stage-apply", "Rt.argvInstall"]
  families.any (fun f => k.startsWith f)

/-- The value origin a CALL RESULT has, by callee symbol.  `q_*` defuns are Mid
code: their `l` result may be a tagged pointer (plan §1 D4).  `$rt_callN` is
the closure dispatch table — its result is whatever the closure returned, i.e.
a Value.  The bare libc/POSIX entries return raw words or raw memory.  An
unknown symbol is VAL (deny by default). -/
def externOrigin (sym : String) : Origin :=
  if isMidDefun sym then .val
  else if sym.startsWith "rt_call" then .val
  else
    match sym with
    | "malloc" | "calloc" | "realloc" | "mmap" | "mmap64" => .rawptr
    | "rt_glob_addr" => .rawptr
    | "strtod" | "strtoll" | "strfromd" => .word
    | "getenv" | "getcwd" | "getpid" | "read" | "write" | "close" | "openat"
    | "lseek" | "dup" | "dup2" | "fork" | "execvp" | "waitpid" | "kill"
    | "pipe" | "poll" | "mkstemp" | "unlink" | "fnmatch" | "clock_gettime"
    | "getrlimit" | "setrlimit" | "chdir" | "closedir" | "opendir" | "readdir"
    | "getdents64" | "fstatat" | "setenv" | "memset" | "memcpy" | "memmove"
    | "free" | "exit" | "_exit" | "__errno_location" => .word
    | _ => .val

/-- A call that cannot return: `Rt.die`/`Rt.halt`/`Rt.hostDieErr` and libc's
`exit`/`_exit`.  After such a call no continuation exists, so a liveness query
"live after the call" is empty — which is why the emitter may skip a bump
before `call $q_Rt_x2edie` (MEASURED: `@pbad_9` in gcInit bumps nothing) and
why the validator must not read that as a missing root. -/
def isNoReturn (sym : String) : Bool :=
  -- a Mid defun is called as `$q_<key>`: `demangleKey` drops the `q_`
  match demangleKey sym with
  | "Rt.die" | "Rt.halt" | "Rt.hostDieErr" | "exit" | "_exit" | "abort" => true
  | _ => false

/-- The temp names the prologue fixes.  A defun's slot temps are `s<k>`; the
frame temps are `f`, `lp`, `fg`, `fp`, `fna`, `fwm`, `wmv`, `fwa` and the
struct-param blocks `bx<reg>` (Lower.elm:15380-15440). -/
def frameTemps : List String := ["f", "lp", "fg", "fp", "fna", "fwm", "wmv", "fwa"]

/- NO NAME-BASED SLOT ATTRIBUTION.  `%s<k>`/`%s<k>_<j>` LOOK like slot
addresses, but the emitter gives a derived-address temp a fresh counter name
(MEASURED on the merged seed: `%s142_0 =l add %s5, 0` in a 15-slot frame), so a
name is not evidence of a slot index and this file carries no parser for one.
The attribution is `Cfg.slotTempsOf`, read off the DEFINING instruction — which
is what R5 uses (unit 3's fix, `Checks.checkR5`). -/

end Midcval
