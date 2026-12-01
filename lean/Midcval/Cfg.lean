/-
midcval — Cfg: the per-defun context and the instruction-level facts every
check reads.

SCOPE.  Block successors, post-dominators, the slot-temp table, and the
DEFINITION SITES the analyses are keyed by.  This is the shared vocabulary of
`Liveness`, `Origin`, `Checks`, `Registry` and `Safepoints`; no invariant lives
here.

SUCCESSORS are `Il.elm`'s five jumps (Il.elm:166-171): `jmp` one successor,
`jnz` two, `ret`/`hlt` none, `Fallthrough` the next block in emission order.
POST-DOMINATORS (`Cfg.pdom`) are R6's input: `n` post-dominates `b` iff every
path from `b` to an exit passes `n`, computed as the standard greatest
fixpoint.

DEFINITION SITES (unit 2, plan §3 S1 D2).  The `.ssa` is NOT SSA: a temp name
is DEFINED in both arms of a diamond (MEASURED by the unit-1 worker), so
name-keyed may-liveness marks a temp live on paths that never defined it.  So
every definition becomes its own value id — a SITE — and a USE expands to the
set of sites that may reach it:

  * `Vars.label` names a site `t5#2` (the third definition of `%t5`); the
    checks print that, so a message says WHICH definition it means.
  * `Vars.rdIn` is the block-entry REACHING-DEFINITIONS map
    (`name ↦ Nat bitmask of sites`), a forward must-analysis with gen/kill per
    instruction and UNION at joins — the textbook rule, and the one R1a's
    precision rests on.
  * `Vars.usesAt` / `Vars.killAt` / `Vars.jumpUses` are that map EXPANDED onto
    the instruction stream: the sites an instruction's uses may read, and the
    sites a definition kills (every site of the name it defines — see
    `Liveness`'s note on why the kill is the whole name and not just one site).

SLOT TEMPS.  `%s<k> =l add %f, 8*k` and the struct-field chain
`%s<k>_<j> =l add %s<k>, 8*j` both name a SLOT ADDRESS; `slotTempsOf` reads the
pair out of the DEFINING instruction rather than out of the name, so a temp
that merely looks like a slot (`%s9` defined some other way) is not treated as
one.  This is the ONLY slot attribution in the validator: the name form
(`Abi.slotIndexOf`) is gone, because the emitter gives derived-address temps
fresh counter names (`%s142_0 =l add %s5, 0`), so a name is not evidence.

The pair carries a BYTE OFFSET as well as a slot index, because the text may
name an address that is not 8-aligned (`%p = add %s0, 4`, unit 6).  Only the
offset-0 pair is a slot address (`slotOf`), which is every alias the old code
registered; the write sites ask `overlapSlots` instead, which answers the slots
a write of a given WIDTH touches.  The emitter never produces an unaligned
alias (MEASURED on the BigLit emit, 1,977,241 B: 6,264 `=l add %t, n` defs, 0
of them a slot-chain alias with `n % 8 ≠ 0`), so this is soundness on arbitrary
`.ssa`, not a row on the corpus.
-/

import Std
import Midcval.Ssa

namespace Midcval

/-- One violated invariant, with the locator the plan's S5 requires: the defun,
the block, the instruction index, and a message naming the temp/slot/constant.

`sub` is the fine-grained id (`R1a`/`R1b`) the counts break out.  The RENDERED
tag is `inv` (`R1`), which is the shape `tools/midcval/run-corpus.sh` parses
(`R<k> <count>` summary lines and `R<k> ...` violation lines, README "The
validator's report contract"). -/
structure Violation where
  inv : String
  loc : Loc
  msg : String
  sub : String := ""
  deriving Repr, Inhabited

def Violation.render (v : Violation) : String :=
  s!"{v.inv} {v.loc.render}: {v.msg}"

/-! ## The frame's two stores (R6's markers)

The LINK is `storel %lp, %fg` and the UNLINK is `storel %fp, %fg`
(Lower.elm:15631-15644 and 15800-15816: `frameLink` / `frameExitInsts`); both
write `globals word 1`, the chain head, through `%fg =l add $rt_glob, 8`.  They
live here rather than in `Abi` because they are patterns over the instruction
type, and `Abi` is imported by `Ssa`. -/

/-- The frame's LINK store: globals word 1 = this frame's header. -/
def isLinkStore : Inst → Bool
  | .store "storel" (.tmp "lp") (.tmp "fg") => true
  | _ => false

/-- The frame's UNLINK store: globals word 1 = hdr->next. -/
def isUnlinkStore : Inst → Bool
  | .store "storel" (.tmp "fp") (.tmp "fg") => true
  | _ => false

/-- The CFG of one defun.  Blocks are indexed by their position in the text. -/
structure Cfg where
  labels : Array String
  index : Std.HashMap String Nat
  succs : Array (Array Nat)
  preds : Array (Array Nat)
  deriving Inhabited

def Cfg.emptyBlock : Block := { label := "", body := #[], jump := .hlt }

/-- Build the CFG, FAIL CLOSED on the two label errors QBE itself rejects,
before any analysis can read them as something they are not:

  * a jump to a label the defun does not define.  Resolving it to "no
    successor" leaves the block a silent dead end, and may-liveness then
    UNDER-approximates (the temps the missing block would use are not live), so
    R1a can go quiet.  MEASURED before this refusal: `jmp @nowhere` ran to FAIL
    1 with no refusal.
  * a DUPLICATE block label.  The `index` insert would silently keep the LAST
    block of that name, so every jump to it resolves to the wrong block and the
    earlier one becomes unreachable. -/
def Cfg.build (f : Func) : Except String Cfg := do
  let n := f.blocks.size
  let labels := f.blocks.map (fun b => b.label)
  let mut seen : Std.HashSet String := {}
  for i in [0:n] do
    let l := labels.getD i ""
    if seen.contains l then throw s!"duplicate block label '@{l}'"
    seen := seen.insert l
  for i in [0:n] do
    let b := f.blocks.getD i Cfg.emptyBlock
    let defined (l : String) : Except String Unit :=
      if seen.contains l then pure () else throw s!"jump to undefined label '@{l}'"
    match b.jump with
    | .jmp l => defined l
    | .jnz _ t e => defined t; defined e
    | _ => pure ()
  let index : Std.HashMap String Nat := Id.run do
    let mut m : Std.HashMap String Nat := {}
    for i in [0:n] do
      m := m.insert (labels.getD i "") i
    return m
  let succs : Array (Array Nat) := Id.run do
    let mut out : Array (Array Nat) := #[]
    for i in [0:n] do
      let b := f.blocks.getD i Cfg.emptyBlock
      let s : Array Nat :=
        match b.jump with
        | .jmp l => match index.get? l with | some j => #[j] | none => #[]
        | .jnz _ t e =>
          let a := match index.get? t with | some j => #[j] | none => #[]
          let c := match index.get? e with | some j => #[j] | none => #[]
          a ++ c
        | .ret _ => #[]
        | .hlt => #[]
        | .fall => if i + 1 < n then #[i + 1] else #[]
      out := out.push s
    return out
  let preds : Array (Array Nat) := Id.run do
    let mut out : Array (Array Nat) := Array.mkEmpty n
    for _ in [0:n] do
      out := out.push #[]
    for i in [0:n] do
      for j in (succs.getD i #[]) do
        if j < n then
          out := out.set! j ((out.getD j #[]).push i)
    return out
  return { labels, index, succs, preds }

/-- Post-dominators, as a block-index bitmask per block: bit `n` of `pdom[b]`
is set iff EVERY path from `b` to an exit passes `n`.  Exit blocks (no
successors) are post-dominated by themselves only.

A WORKLIST, not a round-robin fixpoint: this runs on every defun that keeps a
frame, and a round-robin pass over a 1037-block defun (the seed's
`Rt.execGo`) took ~4 s, because a block whose successors are all still at the
initial universe never changes and so never seeds its predecessors.  Here the
initial values are the universe and the worklist is seeded with every block in
REVERSE order, so the acyclic part settles in ONE pass and only a change
re-queues a predecessor. -/
def Cfg.pdom (c : Cfg) : Array Nat :=
  Id.run do
    let n := c.succs.size
    let full := (1 : Nat) <<< n - 1
    let mut p : Array Nat := Array.replicate n 0
    let mut stack : Array Nat := #[]
    let mut queued : Array Bool := Array.replicate n false
    for i in [0:n] do
      let b := n - 1 - i
      if (c.succs.getD b #[]).isEmpty then p := p.set! b ((1 : Nat) <<< b)
      else p := p.set! b full
      stack := stack.push b
      queued := queued.set! b true
    while stack.size > 0 do
      let b := stack.back!
      stack := stack.pop
      queued := queued.set! b false
      let s := c.succs.getD b #[]
      if !s.isEmpty then
        let mut inter := full
        for x in s do inter := inter &&& p.getD x full
        let new := ((1 : Nat) <<< b) ||| inter
        if new != p.getD b 0 then
          p := p.set! b new
          for q in (c.preds.getD b #[]) do
            if q < n && !(queued.getD q false) then
              queued := queued.set! q true
              stack := stack.push q
    return p

/-- The LOWEST set bit's index, if any.

`n &&& (n - 1)` clears the lowest set bit, so `n ^^^ (n &&& (n - 1))` is that
bit alone and its `log2` is its index — O(1) on a bignum, because `Nat.log2`
reads the size.

MEASURED, and this one line was the whole performance problem: the obvious
implementation (walk `i` upward from 0 testing `n.testBit i`) is O(INDEX), and
the masks here are over definition SITES, so a single-site mask in a 3000-site
defun put the lowest bit at 2971 — ~3000 `testBit` calls per operand, 12 us per
`factOfArg`, and a seed run of over ten minutes. -/
def firstBit (n : Nat) : Option Nat :=
  if n == 0 then none
  else some (Nat.log2 (n ^^^ (n &&& (n - 1))))

/-- The slot address a temp names, if its DEFINING instruction is a slot chain.

The pair is `(slot, byteOffset)` — the SECOND component is the byte offset
into that slot, not a second slot index.  An 8-ALIGNED chain is `(k, 0)` and is
the only kind `slotOf` resolves (so every check that reads a slot address is
byte-for-byte what it was); an UNALIGNED one (`%p = add %s0, 4`) is `(0, 4)`
and a chain carries the remainder (`%q = add %p, 4` is `(1, 0)`).  The offset
is what the write sites need: a word written through `%p` covers bytes 4..12,
the upper half of slot 0 and the lower half of slot 1 (`overlapSlots`). -/
def slotTempsOf (l : Layout) (f : Func) : Std.HashMap String (Nat × Nat) :=
  Id.run do
    let mut m : Std.HashMap String (Nat × Nat) := {}
    let stride := l.slotStride
    for b in f.blocks do
      for i in b.body do
        match i with
        | .bin (some d) "l" "add" (.tmp base) (.con n) =>
          if n >= 0 && d != base then
            if base == "f" then
              m := m.insert d (n.toNat / stride, n.toNat % stride)
            else
              match m.get? base with
              | some (k, j) =>
                let t := j + n.toNat
                m := m.insert d (k + t / stride, t % stride)
              | none => pure ()
        | _ => pure ()
    return m

/-- The PAYLOAD-CELL addresses of a defun: temps whose 8-byte content is a
VALUE (an `l` cell of a heap object).  Read off the DEFINING instruction, in
text order and transitively, exactly as `slotTempsOf` reads a slot address:

  * `%d =l and %y, -8` — the tagged pointer's CELL.  `payload(v, 0)` is `v - 1`
    and `v & ~7` is that same address (runtime.mid:6991-6993 re-tags the cell
    in place), so the masked pointer IS the cell that holds the value word;
  * `%d =l add %y, 8k` — k cells on, for an 8-aligned `k >= 0`.  A NEGATIVE
    offset is a HEADER word, not a cell: the emitter reads an object's tag word
    at `%t6 =l add %t5, -16` (MEASURED in the seed, 19,310 sites);
  * `%d =l add %y, %z` where ONE of them is such a cell and the OTHER is a
    stride MULTIPLE (`%z =l mul 8, %i`) — the same cell, with an INDEX the text
    does not fold (`%t2307 =l mul 8, 0` / `%t2308 =l add %t490, %t2307` /
    `%t2309 =l loadl %t2308`, MEASURED in every corpus artifact: the emitter
    does not constant-fold the literal index, so a literal-only rule missed the
    whole class).

Anything else — a call result, an arithmetic result, a frame temp, an address
the text does not resolve — is not a cell address.  A FRAME SLOT is one too,
but it is `slotTempsOf`'s fact and R2 reads it from the slot's own content, so
it is not repeated here. -/
def cellTempsOf (l : Layout) (f : Func) : Std.HashSet String :=
  Id.run do
    let mut m : Std.HashSet String := {}
    let stride := l.slotStride
    -- `%z =l mul stride, %i` (either operand order): a STRIDE MULTIPLE, so an
    -- `add` of it to a cell is a cell.
    let mut mul : Std.HashSet String := {}
    for b in f.blocks do
      for i in b.body do
        match i with
        | .bin (some d) "l" "mul" (.con k) (.tmp _) => if k.toNat == stride then mul := mul.insert d
        | .bin (some d) "l" "mul" (.tmp _) (.con k) => if k.toNat == stride then mul := mul.insert d
        | _ => pure ()
    -- three passes so a chain whose base is defined in a LATER block (a back
    -- edge) still resolves; the chains are at most a few links deep
    for _ in [0:3] do
      for b in f.blocks do
        for i in b.body do
          match i with
          | .bin (some d) "l" "and" (.tmp y) (.con n) =>
            if n < 0 && n % 8 == 0 && d != y then m := m.insert d
          | .bin (some d) "l" "add" (.tmp y) (.con n) =>
            if n >= 0 && n % stride == 0 && m.contains y then m := m.insert d
          | .bin (some d) "l" "add" (.tmp y) (.tmp z) =>
            if (m.contains y && mul.contains z) || (m.contains z && mul.contains y) then
              m := m.insert d
          | _ => pure ()
    return m

/-! ## Uses and defs of one instruction -/

def Arg.temp? : Arg → Option String
  | .tmp t => some t
  | _ => none

def CallArg.temps : CallArg → List String
  | .val _ a => a.temp?.toList
  | .env a => a.temp?.toList
  | .ellipsis => []

/-- The temps an instruction READS. -/
def usesTemps : Inst → List String
  | .bin _ _ _ a b => a.temp?.toList ++ b.temp?.toList
  | .cmp _ _ _ a b => a.temp?.toList ++ b.temp?.toList
  | .load _ _ _ a => a.temp?.toList
  | .unary _ _ _ a => a.temp?.toList
  | .store _ v addr => v.temp?.toList ++ addr.temp?.toList
  | .blit src dst _ => src.temp?.toList ++ dst.temp?.toList
  | .call _ _ target args => target.temp?.toList ++ args.flatMap CallArg.temps
  | .tcall _ target args => target.temp?.toList ++ args.flatMap CallArg.temps
  | .alloc _ _ => []
  | .cmt _ => []

/-- The temps an instruction WRITES. -/
def defsTemps : Inst → List String
  | .bin (some d) _ _ _ _ => [d]
  | .cmp (some d) _ _ _ _ => [d]
  | .load (some d) _ _ _ => [d]
  | .unary (some d) _ _ _ => [d]
  | .call (some d) _ _ _ => [d]
  | .alloc d _ => [d]
  | _ => []

def usesOfJump : Jump → List String
  | .jnz c _ _ => c.temp?.toList
  | .ret (some a) => a.temp?.toList
  | _ => []

/-- The `(slot, byteOffset)` pair a temp's ADDRESS names, if the text resolves
it.  Unlike `slotOf`, this keeps an UNALIGNED alias: `%p = add %s0, 4` is
`(0, 4)`, the byte 4 of slot 0. -/
def slotBytes (slots : Std.HashMap String (Nat × Nat)) (a : Arg) : Option (Nat × Nat) :=
  match a with
  | .tmp t => slots.get? t
  | _ => none

/-- The slot a temp's ADDRESS names, if it names one — an 8-ALIGNED alias and
nothing else.  An unaligned alias (`(k, off)` with `off ≠ 0`) is NOT a slot
address: a word through it straddles two slots and no single slot's content is
the word read or written (`overlapSlots` is the write sites' question). -/
def slotOf (slots : Std.HashMap String (Nat × Nat)) (a : Arg) : Option Nat :=
  match slotBytes slots a with
  | some (k, 0) => some k
  | _ => none

/-- The byte width a store op writes: `storeb` 1, `storeh` 2, `storew` 4,
`storel`/`stored` 8.  A `storel` is the only one whose 8 bytes are a whole slot,
which is why the write arms key on the OP and not on "a store happened". -/
def storeWidth : String → Nat
  | "storeb" => 1
  | "storeh" => 2
  | "storew" => 4
  | _ => 8

/-- The byte width a load op READS, the same table as `storeWidth` plus the
sign/zero-extending forms and the two float loads.  R5's span bound reads it:
an access may not end past the block, whatever its width. -/
def loadWidth : String → Nat
  | "loadb" | "loadsb" | "loadub" => 1
  | "loadh" | "loadsh" | "loaduh" => 2
  | "loadw" | "loadsw" | "loaduw" | "loads" => 4
  | _ => 8

/-- The slots a `w`-byte write through `a` covers: every slot whose bytes the
write touches.  A `storel` through `%p = add %s0, 4` writes bytes 4..12 — the
upper half of slot 0 and the lower half of slot 1 — so it covers both, while an
aligned write of `w ≤ 8` covers exactly its own slot.  A temp the text does not
resolve to an alias covers none. -/
def overlapSlots (stride : Nat) (slots : Std.HashMap String (Nat × Nat)) (a : Arg) (w : Nat) : List Nat :=
  match slotBytes slots a with
  | some (k, off) => (List.range ((off + w - 1) / stride + 1)).map (fun i => k + i)
  | none => []

/-- The `n` slots a slot-addressed `blit` covers — the READ side's question
(`usesSlots`), and deliberately unchanged by the write-side rules: a blit reads
its source slots whatever the byte count. -/
def slotSpan (slots : Std.HashMap String (Nat × Nat)) (a : Arg) (n : Nat) : List Nat :=
  match slotOf slots a with
  | some s => (List.range (max 1 n)).map (fun w => s + w)
  | none => []

/-- The slots a call's slot-addressed arguments hand to the callee.  The callee
may write ONE word through each, so every slot that word overlaps is handed
out: `call $q_demo_mut(l %p)` with `%p = add %s0, 4` hands out slots 0 and 1. -/
def callArgSlots (stride : Nat) (slots : Std.HashMap String (Nat × Nat)) : CallArg → List Nat
  | .val _ a => overlapSlots stride slots a stride
  | .env a => overlapSlots stride slots a stride
  | .ellipsis => []

/-- The slots whose CONTENT an instruction reads. -/
def usesSlots (stride : Nat) (slots : Std.HashMap String (Nat × Nat)) (i : Inst) : List Nat :=
  match i with
  | .load _ _ _ a => (slotOf slots a).toList
  | .blit src _ n => slotSpan slots src (n.toNat / stride)
  | .call _ _ _ args => args.flatMap (callArgSlots stride slots)
  | .tcall _ _ args => args.flatMap (callArgSlots stride slots)
  | _ => []

/-- The slots whose CONTENT an instruction writes.  A store covers every slot
its WIDTH touches (`overlapSlots`), so a slot written only through an unaligned
alias or a partial blit is in `slotDomain` and R2 can name it. -/
def defsSlots (stride : Nat) (slots : Std.HashMap String (Nat × Nat)) (i : Inst) : List Nat :=
  match i with
  | .store op _ addr => overlapSlots stride slots addr (storeWidth op)
  | .blit _ dst n => overlapSlots stride slots dst n.toNat
  | _ => []

/-! ## The frame addresses the text cannot place (F3's fail-closed arm)

`overlapSlots` answers "no slot" for an address `slotTempsOf` did not resolve,
which is right for the PRECISE arms (a resolved alias must not be widened) and
wrong for a WRITE through a frame address the text simply could not name.  The
two predicates here are that distinction: what the text cannot place, and
whether the defun has let such an address out of the slot model. -/

/-- The temps whose value is a FRAME-DERIVED ADDRESS the slot map could not
resolve: an `add`/`sub` of a slot address (`%f`, a resolved slot temp, or one of
these) with something that is NOT itself an address.

MEASURED on the corpus, this class is EMPTY (0 `add %sK, %temp` sites and 0
slot-address stores to a non-slot destination over the 196 gate artifacts), so
the fail-closed arm below costs the shipping emit nothing — it is hardening
against a shape the text can state and the model could not follow (the review's
P3: `%p = add %s1, %off` then `call $q_demo_mut(l %p)`).

`add`/`sub` only, and exactly one operand may be an address: `%t = add %v, 8`
off a heap Value is an interior POINTER (R2's class, not a frame address), and a
`mul`/`and`/`shl` of a frame address states no geometry this model could bound. -/
def unresolvedAddrTemps (f : Func) (slots : Std.HashMap String (Nat × Nat)) : Std.HashSet String :=
  Id.run do
    let mut m : Std.HashSet String := {}
    -- three passes so a chain whose first link lives in a later block (a back
    -- edge) still resolves, as `cellTempsOf` does
    for _ in [0:3] do
      for b in f.blocks do
        for i in b.body do
          match i with
          | .bin (some d) "l" op (.tmp a) (.tmp c) =>
            if (op == "add" || op == "sub") && !slots.contains d then
              let isAddr (x : String) : Bool := x == "f" || slots.contains x || m.contains x
              if (isAddr a && !isAddr c) || (isAddr c && !isAddr a) then m := m.insert d
          | _ => pure ()
    return m

/-- Does the defun STORE a frame address where the slot model cannot see it —
`storel %s1, %cell`, a slot address written out to a cell?  The write itself is
harmless (the cell is not scanned as a slot); what it means is that a LATER
store or call through the reloaded pointer is a write into this frame that no
slot fact records (the review's P4).  Under this flag `Flow` tops the slot
domain for every address the text cannot place, so the answer is fail-closed —
and MEASURED, no artifact in the 196-defun corpus carries the shape. -/
def addrLeakOf (f : Func) (slots : Std.HashMap String (Nat × Nat)) : Bool :=
  Id.run do
    for b in f.blocks do
      for i in b.body do
        match i with
        | .store _ v dst =>
          let vAddr : Bool := match v with
            | .tmp t => t == "f" || slots.contains t
            | _ => false
          if vAddr && (slotBytes slots dst).isNone then return true
        | _ => pure ()
    return false

/-! ## The definition sites (plan §3 S1 D2)

A live set is a Nat BITMASK over SITES.  This is both the precision device and
the performance decision the unit-1 worker measured: `Std.HashSet.insert` on a
set with more than one owner copies the whole table (30 s on a 2 MB artifact);
a Nat is a value, union is `|||`, erase is `a - (a &&& mask)`, membership is
one `&&&`.
-/

/-- The defun's site table plus the reaching-definitions fixpoint.  See the
file header for the meaning of each field.

THE FIXPOINT IS PRUNED AND ID-KEYED, and both are needed for the seed to run in
budget (MEASURED: the naive form — a `HashMap String Nat` per block, full name
domain, round-robin — cost 366 ms on the probe's `Rt.execGo` alone, whose
extrapolation over 2.38M seed instructions is minutes).  Three devices:

  * only names with MORE THAN ONE definition site are in the domain (`single`
    holds the others): a name defined once cannot be reached by anything but
    that one site, so it needs no entry at all;
  * the domain is interned to a dense `Nat` id (`nameId`), so a map key is a
    word, not a string;
  * each block carries only the names RELEVANT to it (`rel`, a backward
    "upward-exposed uses" fixpoint over name-id masks), so a block that uses
    one name carries one entry instead of the whole domain.

`rdIn` is not stored: a block's entry map is the union of its predecessors'
`rdOut`, filtered by `rel[b]`, reconstructed on demand by `Vars.inAt` — a few
entries, computed once per consumer. -/
structure Vars where
  /-- Number of definition sites. -/
  n : Nat
  /-- Site → `t5#2`, the name a message prints. -/
  label : Array String
  /-- Site → the temp name it defines. -/
  nameOf : Array String
  /-- Site → its own bit. -/
  mask : Array Nat
  /-- Name → the union of its sites' bits. -/
  nameMask : Std.HashMap String Nat
  /-- Block → instruction → the site that instruction defines. -/
  defAt : Array (Array (Option Nat))
  /-- Block → instruction → the sites its USES may read. -/
  usesAt : Array (Array Nat)
  /-- Block → instruction → the sites its DEFS kill (every site of the name). -/
  killAt : Array (Array Nat)
  /-- Block → the sites its jump's uses may read. -/
  jumpUses : Array Nat
  /-- A name with EXACTLY ONE definition site → that site.  Such a name needs no
  reaching-definitions entry at all (the only site that may reach a use is its
  own), so the fixpoint's maps carry the MULTI-site names only. -/
  single : Std.HashMap String Nat
  /-- A MULTI-site name → its dense id. -/
  nameId : Std.HashMap String Nat
  /-- Param name → the mask of its ENTRY sites (defined at entry, not by an
  instruction). -/
  paramMask : Std.HashMap String Nat
  /-- Param name → its declared CLASS (`l`, `w`, `s`, `d`, `:…`).  Kept beside
  `paramMask` because the ABI's VALUE declaration is per CLASS, not per param:
  an `l` param is a Value, a `w` param is a RAW word.  See `Origins.compute`. -/
  paramClass : Std.HashMap String String
  /-- Block → the mask of name IDS defined anywhere in it. -/
  defMask : Array Nat
  /-- Block → the mask of name IDS relevant at its entry. -/
  rel : Array Nat
  /-- Did the RELEVANCE fixpoint converge inside its fuel bound?  Its
  truncation is SILENT and in the UNSOUND direction (a dropped name removes a
  use's site mask → liveness under-approximates → R1a/R1b/R3 can miss rows), so
  a false flag makes `Main` refuse with exit 2 like the other three analyses. -/
  relConverged : Bool
  /-- The mask of every site that is the ONLY definition of its name.  Such a
  name has no reaching-definitions entry (`single`), so its site is what a use
  reads; R1a's intersection (Checks) needs that set as a mask too. -/
  singleMask : Nat
  /-- Block → the last site per relevant name id defined in it. -/
  genAt : Array (List (Nat × Nat))
  /-- Block → the reaching-definitions map at its EXIT (id → site mask). -/
  rdOut : Array (Std.HashMap Nat Nat)
  deriving Inhabited

/-- The KILL mask of instruction `i` in block `b`. -/
def Vars.killAtOf (vs : Vars) (b i : Nat) : Nat := (vs.killAt.getD b #[]).getD i 0

/-- The USE mask of instruction `i` in block `b`. -/
def Vars.usesAtOf (vs : Vars) (b i : Nat) : Nat := (vs.usesAt.getD b #[]).getD i 0

/-- The entry map of a block: the union of its predecessors' exits, filtered by
the block's relevance mask. -/
def rdInOf (rel : Nat) (rdOut : Array (Std.HashMap Nat Nat))
    (preds : Array Nat) : Std.HashMap Nat Nat :=
  Id.run do
    let mut m : Std.HashMap Nat Nat := {}
    for p in preds do
      for (k, v) in (rdOut.getD p {}) do
        if rel.testBit k then m := m.insert k (m.getD k 0 ||| v)
    return m

/-- Structural equality of two id-keyed masks.  `==` on a `Std.HashMap` is not
trusted here: the reaching-definitions fixpoint's convergence test is the one
place a false "changed" costs the whole fuel bound, and a false "equal" would
silently truncate the analysis. -/
def mapEqNat (a b : Std.HashMap Nat Nat) : Bool :=
  a.size == b.size && a.toList.all (fun kv => b.getD kv.1 0 == kv.2)

/-- The sites a use of `t` may read: its one site if it has exactly one, else
the fixpoint's entry for its id (0 = unknown). -/
def Vars.sitesOf (vs : Vars) (cur : Std.HashMap Nat Nat) (t : String) : Nat :=
  match vs.single.get? t with
  | some s => (1 : Nat) <<< s
  | none =>
    match vs.nameId.get? t with
    | some id => cur.getD id 0
    | none => 0

/-- The reaching-definitions map at block `b`'s ENTRY: the union of its
predecessors' exits, filtered by `rel[b]`.  Recomputed on demand instead of
stored — a few entries, and only for the blocks a consumer walks. -/
def Vars.inAt (vs : Vars) (cfg : Cfg) (b : Nat) : Std.HashMap Nat Nat :=
  rdInOf (vs.rel.getD b 0) vs.rdOut (cfg.preds.getD b #[])

def Vars.ofFunc (f : Func) (cfg : Cfg) : Vars :=
  Id.run do
    let nb := f.blocks.size
    -- (1) number the sites: the params first (defined at entry), then every
    -- instruction that writes a temp, in text order.  Every array here is a
    -- `let mut` local so `push` is an in-place update: building the table
    -- through a pure accumulator copies the whole array per site (MEASURED on
    -- the probe: 0.5 s -> 13 s, the same trap as `HashSet.insert`).
    let mut label : Array String := #[]
    let mut nameOf : Array String := #[]
    let mut mask : Array Nat := #[]
    let mut nameMask : Std.HashMap String Nat := {}
    let mut ord : Std.HashMap String Nat := {}
    let mut paramMask : Std.HashMap String Nat := {}
    let mut paramClass : Std.HashMap String String := {}
    for p in f.params do
      let t := p.2
      let k := ord.getD t 0
      let s := label.size
      let bit := (1 : Nat) <<< s
      label := label.push s!"{t}#{k}"
      nameOf := nameOf.push t
      mask := mask.push bit
      nameMask := nameMask.insert t (nameMask.getD t 0 ||| bit)
      ord := ord.insert t (k + 1)
      paramMask := paramMask.insert t (paramMask.getD t 0 ||| bit)
      paramClass := paramClass.insert t p.1
    let mut defAt : Array (Array (Option Nat)) := #[]
    for b in [0:nb] do
      let blk := f.blocks.getD b Cfg.emptyBlock
      let mut row : Array (Option Nat) := #[]
      for i in [0:blk.body.size] do
        match defsTemps (blk.body.getD i (.cmt "")) with
        | [d] =>
          let k := ord.getD d 0
          let s := label.size
          let bit := (1 : Nat) <<< s
          label := label.push s!"{d}#{k}"
          nameOf := nameOf.push d
          mask := mask.push bit
          nameMask := nameMask.insert d (nameMask.getD d 0 ||| bit)
          ord := ord.insert d (k + 1)
          row := row.push (some s)
        | _ => row := row.push none
      defAt := defAt.push row
    let ns := label.size
    -- (2) the DOMAIN: a name defined once needs no entry (its one site is what
    -- every use reads); the rest get a dense id, in name order so the numbering
    -- is deterministic across runs.
    let mut single : Std.HashMap String Nat := {}
    let mut multi : List String := []
    for (nm, m) in nameMask.toList do
      let l := Nat.log2 m
      if m == ((1 : Nat) <<< l) then single := single.insert nm l
      else multi := nm :: multi
    let mut singleMask : Nat := 0
    for (_, s) in single.toList do singleMask := singleMask ||| ((1 : Nat) <<< s)
    let multis := multi.mergeSort (fun a b => a < b)
    let mut nameId : Std.HashMap String Nat := {}
    for nm in multis do
      let id := nameId.size
      nameId := nameId.insert nm id
    -- (3) per-block facts: the ids the block defines, the ids it needs at its
    -- entry (a use before any definition of that name inside the block), and
    -- the last site per defined id.
    let mut defMask : Array Nat := #[]
    let mut needMask : Array Nat := #[]
    let mut genAt : Array (List (Nat × Nat)) := #[]
    for b in [0:nb] do
      let blk := f.blocks.getD b Cfg.emptyBlock
      let mut dm : Nat := 0
      let mut nm : Nat := 0
      let mut defined : Std.HashMap String Nat := {}
      let mut gen : Std.HashMap Nat Nat := {}
      for i in [0:blk.body.size] do
        let ins := blk.body.getD i (.cmt "")
        for t in usesTemps ins do
          match nameId.get? t with
          | some id => if !defined.contains t then nm := nm ||| ((1 : Nat) <<< id)
          | none => pure ()
        for d in defsTemps ins do
          match nameId.get? d with
          | some id =>
            dm := dm ||| ((1 : Nat) <<< id)
            defined := defined.insert d id
            match defAt.getD b #[] |>.getD i none with
            | some s => gen := gen.insert id ((1 : Nat) <<< s)
            | none => pure ()
          | none => pure ()
      defMask := defMask.push dm
      needMask := needMask.push nm
      genAt := genAt.push gen.toList
    -- (4) the RELEVANCE fixpoint (backward): a block needs a name if it uses it
    -- before defining it, or if a successor needs it and the block does not
    -- define it.  This is what keeps a block's map to the few names that can
    -- actually reach a use through it.
    let mut rel : Array Nat := Array.replicate nb 0
    let mut fuel := 4 * nb + 16
    let mut changed := true
    while changed && fuel > 0 do
      changed := false
      fuel := fuel - 1
      for bi in [0:nb] do
        let b := nb - 1 - bi
        let dm := defMask.getD b 0
        let mut r := needMask.getD b 0
        for s in (cfg.succs.getD b #[]) do
          -- the successor's relevance, minus the names this block DEFINES
          -- (those are provided by the block's own gen, not by its entry)
          let rs := rel.getD s 0
          r := r ||| (rs - (rs &&& dm))
        if r != rel.getD b 0 then
          rel := rel.set! b r
          changed := true
    -- `changed` is false here only when a whole backward pass added nothing:
    -- that is the convergence signal `relConverged` carries to `Main`.
    let relConverged := !changed
    -- (5) the reaching-definitions fixpoint, on a worklist: a block recomputes
    -- only when a predecessor's exit map grew.
    let mut rdOut : Array (Std.HashMap Nat Nat) := Array.replicate nb {}
    let mut stack : Array Nat := #[]
    let mut queued : Array Bool := Array.replicate nb false
    for i in [0:nb] do
      let b := nb - 1 - i
      stack := stack.push b
      queued := queued.set! b true
    while stack.size > 0 do
      let b := stack.back!
      stack := stack.pop
      queued := queued.set! b false
      let inb := rdInOf (rel.getD b 0) rdOut (cfg.preds.getD b #[])
      let mut o := inb
      let dm := defMask.getD b 0
      let mut dmi := dm
      while dmi != 0 do
        let id := (firstBit dmi).getD 0
        dmi := dmi - (dmi &&& ((1 : Nat) <<< id))
        o := o.erase id
      for (id, s) in genAt.getD b [] do o := o.insert id s
      if !(mapEqNat o (rdOut.getD b {})) then
        rdOut := rdOut.set! b o
        for q in (cfg.preds.getD b #[]) do
          if q < nb && !(queued.getD q false) then
            queued := queued.set! q true
            stack := stack.push q
    -- (6) expand the converged maps onto the instruction stream: the sites a
    -- use may read, and the sites a definition kills.
    let mut usesAt : Array (Array Nat) := #[]
    let mut killAt : Array (Array Nat) := #[]
    let mut jumpUses : Array Nat := #[]
    for b in [0:nb] do
      let blk := f.blocks.getD b Cfg.emptyBlock
      let mut cur := rdInOf (rel.getD b 0) rdOut (cfg.preds.getD b #[])
      let mut ua : Array Nat := #[]
      let mut ka : Array Nat := #[]
      for i in [0:blk.body.size] do
        let ins := blk.body.getD i (.cmt "")
        let mut um := 0
        for t in usesTemps ins do
          um := um ||| (match single.get? t with
            | some s => (1 : Nat) <<< s
            | none => match nameId.get? t with
              | some id => cur.getD id 0
              | none => 0)
        let mut km := 0
        for d in defsTemps ins do km := km ||| nameMask.getD d 0
        ua := ua.push um
        ka := ka.push km
        match defAt.getD b #[] |>.getD i none with
        | some s =>
          let nm := nameOf.getD s "?"
          match nameId.get? nm with
          | some id => cur := cur.insert id ((1 : Nat) <<< s)
          | none => pure ()
        | none => pure ()
      let mut jm := 0
      for t in usesOfJump blk.jump do
        jm := jm ||| (match single.get? t with
          | some s => (1 : Nat) <<< s
          | none => match nameId.get? t with
            | some id => cur.getD id 0
            | none => 0)
      usesAt := usesAt.push ua
      killAt := killAt.push ka
      jumpUses := jumpUses.push jm
    return { n := ns, label, nameOf, mask, nameMask, defAt, usesAt, killAt, jumpUses,
             single, singleMask, nameId, paramMask, paramClass, defMask, rel, relConverged,
             genAt, rdOut }

/-- Everything a check needs about one defun. -/
structure Ctx where
  f : Func
  /-- The word layout the emit declares (Abi.Layout): the slot stride every
  slot-address and slot-content rule reads. -/
  layout : Layout
  frame : Frame
  slots : Std.HashMap String (Nat × Nat)
  /-- The PAYLOAD-CELL addresses (`cellTempsOf`): a load through one reads a
  VALUE, not an unknown word. -/
  cells : Std.HashSet String
  /-- The frame addresses the text cannot place in a slot
  (`unresolvedAddrTemps`): a write through one covers the whole slot domain. -/
  unresolvedAddr : Std.HashSet String
  /-- Did the defun store a frame address where the slot model cannot see it
  (`addrLeakOf`)?  When it did, every address the text cannot place is a
  possible write into this frame. -/
  addrLeak : Bool
  cfg : Cfg
  vars : Vars
  /-- The names of the defuns THIS ARTIFACT defines (`Calls.defined`,
  `Safepoints.lean`).  `Flow.escapeSlots` reads it: the out-parameter
  discipline it grants a `q_*` callee is an assumption about a defun that was
  checked defun-by-defun in the same text, so a `q_*` symbol the file does not
  carry must not get it (`fixtures/escape-ghost-middefun-slot.ssa`).

  THE DEFAULT IS THE FAIL-CLOSED DIRECTION, and it is load-bearing: a caller
  that builds a `Ctx` without saying what the artifact defines gets `{}`, i.e.
  no callee is granted the fact.  `Main.analyse` is the one site that passes
  the real set. -/
  defined : Std.HashSet String := {}
  deriving Inhabited

def Ctx.ofFunc (layout : Layout) (f : Func) (defined : Std.HashSet String := {}) : Except String Ctx := do
  let frame ← classify layout f
  let cfg ← Cfg.build f
  let slots := slotTempsOf layout f
  pure { f := f, layout := layout, frame := frame, slots := slots,
         cells := cellTempsOf layout f,
         unresolvedAddr := unresolvedAddrTemps f slots,
         addrLeak := addrLeakOf f slots,
         cfg := cfg, vars := Vars.ofFunc f cfg, defined := defined }

end Midcval
