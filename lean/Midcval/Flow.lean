/-
midcval — Flow: the FLOW-SENSITIVE slot facts R2 reads (unit 4).

SCOPE.  `Origin.Origins.slot` is ONE fact per slot per DEFUN: the join of every
store to that slot anywhere in the text.  R2 used to mask that whole-defun set
with the `live` window at a collecting call, so a row meant "this slot is unsafe
SOMEWHERE in the defun AND is inside the window at SOME call" — two facts that
need not coincide.  MEASURED (ledger #370): the seed's byte-cursor row was
exactly that shape; on the current emit the cursor slot is overwritten before
every collecting call and the defun runs clean under churn.

This file computes, per program POINT, the fact that actually reaches it: a
FORWARD dataflow over the CFG (`Cfg.succs`/`preds`) whose state is a sparse map
from slot index to fact, whose join is the pointwise `Fact.join`, and whose
transfer is the slot-write rule of one instruction.  R2 then asks, at each
collecting call, whether the slots `k < live` hold scan-safe words THERE.

THE STATE IS SPARSE BECAUSE THE ABSENT ENTRY IS TOP.  A slot not in the map is
`Fact.top` (deny by default), which is also the INITIAL fact of every slot: the
frame is uninitialised at entry, and a slot the prologue does not store is TOP
until something stores it.  Two consequences, both deliberate:

  * the prologue NARROWS the state (`storel 0, %s<k>` makes slot `k` the
    constant 0, `blit %a<j>, %s<k>, 8` makes it the param's fact), so a slot the
    prologue initialises is known at every later point, and a slot it does not
    is TOP — never "safe" (plan §4 (i));
  * the JOIN keeps exactly the slots BOTH sides know: a predecessor that has not
    written the slot contributes TOP, so one path without the write erases what
    the other path knows.  That is the fail-closed direction (plan §4 (iii)); an
    unreached block's calls read every slot as TOP.

THE ESCAPED-SLOT RULE (plan §4 (ii)).  A call whose ARGUMENT is a frame-slot
address hands the callee the ability to write that slot, so the slot is TOP
after the call.  This is blunt on purpose — the callee may only read it, and
then the rule over-fires; a `valueCell`-style refinement is a later unit's call,
not this one's, and the over-fire is MEASURED in the unit's report.

WHAT THIS FILE DOES NOT DO.  It does not change `Origins` (R1b/R3 keep the
whole-defun facts), it does not check anything, and its `converged` flag is the
same discipline as the reaching-definitions worklist: a fixpoint that runs out
of fuel REFUSES (exit 2 in `Main`), it never reports a truncated answer.
-/

import Std
import Midcval.Cfg
import Midcval.Origin

namespace Midcval

/-! ## 1. The state and its join -/

/-- Write one slot's fact.  `Fact.top` is the ABSENT entry, so writing TOP is an
erase — this is what keeps the map sparse (a defun with 46 slots carries only
the handful of slots the prologue and the stores have narrowed). -/
def setSlotFact (st : Std.HashMap Nat Fact) (k : Nat) (f : Fact) : Std.HashMap Nat Fact :=
  if f == Fact.top then st.erase k else st.insert k f

/-- The JOIN of two states at a block entry: the pointwise `Fact.join`, over the
slots BOTH sides know.  A slot absent from either side is TOP there and
`Fact.join` with TOP is TOP, so the result keeps exactly the intersection.

This is the whole of plan §4 (iii): the join fails CLOSED.  One predecessor
that has not written the slot — or has not been processed yet — contributes
TOP, never "missing = safe". -/
def joinState (a b : Std.HashMap Nat Fact) : Std.HashMap Nat Fact :=
  Id.run do
    let mut m : Std.HashMap Nat Fact := {}
    for (k, fa) in a.toList do
      match b.get? k with
      | some fb => m := setSlotFact m k (Fact.join fa fb)
      | none => pure ()
    return m

/-- Structural equality of two slot states.  `==` on a `Std.HashMap` is not
trusted for a CONVERGENCE test (the same reason `mapEqNat` is not): a false
"equal" would silently stop the worklist on a state that is still moving. -/
def mapEqFact (a b : Std.HashMap Nat Fact) : Bool :=
  a.size == b.size && a.toList.all (fun kv =>
    match b.get? kv.1 with
    | some v => v == kv.2
    | none => false)

/-! ## 2. The transfer of one instruction -/

/-- A call's arguments that are FRAME-SLOT ADDRESSES: the callee may write those
slots through the pointer, so they are TOP after the call. -/
def escapeSlots (c : Ctx) (args : List CallArg) (st : Std.HashMap Nat Fact) :
    Std.HashMap Nat Fact :=
  args.foldl (fun s a => match callArgSlot c.slots a with
    | some k => s.erase k
    | none => s) st

/-- Site → the frame slot its instruction LOADS from, when that instruction is
`loadl %s<k>`: the site's value is the CONTENT of slot `k` at that point.

WHY THE FLOW MUST RESOLVE IT.  `Origin.factOfDef` gives such a site the
DEFUN-WIDE `slots` fact of `k` (`Origin.lean:319-322`), whose map has no arm for
a write a CALLEE performs through an escaped address.  A `loadl` from a slot the
call handed to someone else therefore re-imported the pre-call join and
LAUNDERED the callee's unknown write back into a scanned slot (MEASURED: the
`fixtures/escape-load.ssa` shape was R2-silent while its `blit` twin fired).  The
flow's own state IS the slot's content at this point — `escapeSlots` erases an
escaped slot — so the store arm reads it from here. -/
def loadSlotOfSite (c : Ctx) : Array (Option Nat) :=
  Id.run do
    let mut a : Array (Option Nat) := Array.replicate c.vars.n none
    for b in [0:c.f.blocks.size] do
      let blk := c.f.blocks.getD b Cfg.emptyBlock
      for i in [0:blk.body.size] do
        match c.vars.defAt.getD b #[] |>.getD i none with
        | some s =>
          match blk.body.getD i (.cmt "") with
          | .load _ _ "loadl" ad =>
            match slotOf c.slots ad with
            | some k => a := a.set! s (some k)
            | none => pure ()
          | _ => pure ()
        | none => pure ()
    return a

/-- The fact of the word a `storel` writes.  A site that is a `loadl` from a
frame slot is read from the FLOW (`st.getD k`, TOP when the slot is not known),
because the load's value IS that slot's content; every other site reads
`og.site` as before.  A temp with no reaching site keeps `factOfArg`'s answer
(a frame temp is a proven address, anything else TOP).

The join is the same one `Origin.factJoinOver` takes, so the answer is still an
OVER-approximation — but now of the words that can actually reach this store,
including the unknown a callee wrote through an escaped address. -/
def valueFact (c : Ctx) (og : Origins) (rd : Std.HashMap Nat Nat)
    (loadSite : Array (Option Nat)) (st : Std.HashMap Nat Fact) (v : Arg) : Fact :=
  match v with
  | .tmp x =>
    let m := c.vars.sitesOf rd x
    if m == 0 then factOfArg c.vars rd og.site v
    else
      Id.run do
        let mut f : Fact := Fact.bot
        let mut m := m
        while m != 0 do
          let i := (firstBit m).getD 0
          m := m - (m &&& ((1 : Nat) <<< i))
          let fi := match loadSite.getD i none with
            | some k => st.getD k Fact.top
            | none => og.site.getD i Fact.top
          f := Fact.join f fi
        return f
  | _ => factOfArg c.vars rd og.site v

/-- One instruction's effect on the slot state.  Only three shapes write a slot
(`storel`, `blit`, and a call that receives a slot address); everything else —
a temp definition, a load, a comment — leaves the slots alone.

The VALUE written reads `og.site` (the converged per-site facts) for everything
that is flow-exact there — a site's fact is fixed by its defining instruction —
and the FLOW for the two shapes whose value is a slot's CONTENT: a `loadl` from
a frame slot (`valueFact`) and the SOURCE SLOT of a `blit`.  Both are the fact
at THIS point, not the defun-wide join. -/
def transfer (c : Ctx) (og : Origins) (rd : Std.HashMap Nat Nat)
    (loadSite : Array (Option Nat))
    (st : Std.HashMap Nat Fact) (i : Inst) : Std.HashMap Nat Fact :=
  match i with
  | .store _ v ad =>
    match slotOf c.slots ad with
    | some k => setSlotFact st k (valueFact c og rd loadSite st v)
    | none => st
  | .blit src dst n =>
    let f := match slotOf c.slots src with
      | some j => st.getD j Fact.top
      | none =>
        match src with
        | .tmp x => if c.cells.contains x then Fact.valueCell else factOfArg c.vars rd og.site src
        | _ => factOfArg c.vars rd og.site src
    (slotSpan c.slots dst (n.toNat / 8)).foldl (fun s k => setSlotFact s k f) st
  | .call _ _ _ args => escapeSlots c args st
  | .tcall _ _ args => escapeSlots c args st
  | _ => st

/-! ## 3. One block -/

/-- Walk one block from its ENTRY state: the state BEFORE each instruction
(`record = true`), and the EXIT state.  The reaching-definitions map `cur` is
threaded exactly as `Origins.compute` threads it, because a stored value's fact
reads the sites that reach it. -/
def blockWalk (c : Ctx) (og : Origins) (loadSite : Array (Option Nat)) (b : Nat)
    (entry : Std.HashMap Nat Fact)
    (record : Bool := true) : Array (Std.HashMap Nat Fact) × Std.HashMap Nat Fact :=
  Id.run do
    let blk := c.f.blocks.getD b Cfg.emptyBlock
    let mut out : Array (Std.HashMap Nat Fact) := #[]
    let mut st := entry
    let mut cur := c.vars.inAt c.cfg b
    for i in [0:blk.body.size] do
      let ins := blk.body.getD i (.cmt "")
      if record then out := out.push st
      st := transfer c og cur loadSite st ins
      match c.vars.defAt.getD b #[] |>.getD i none with
      | some s =>
        match c.vars.nameId.get? (c.vars.nameOf.getD s "?") with
        | some id => cur := cur.insert id ((1 : Nat) <<< s)
        | none => pure ()
      | none => pure ()
    return (out, st)

/-! ## 4. The fixpoint -/

/-- The slots the defun WRITES anywhere, as a bitmask over slot indices.  This is
the domain R2 reports over: it is the same key set the defun-wide
`Masks.unsafeSlots` was built from (`Origins.slot`'s keys), so the flow does not
silently widen or narrow the set of slots R2 can name.  A slot outside it is
never stored, and — as before this unit — is not reported. -/
def slotDomain (c : Ctx) : Nat :=
  Id.run do
    let mut m : Nat := 0
    for b in [0:c.f.blocks.size] do
      let blk := c.f.blocks.getD b Cfg.emptyBlock
      for i in [0:blk.body.size] do
        for k in defsSlots c.slots (blk.body.getD i (.cmt "")) do
          m := m ||| ((1 : Nat) <<< k)
    return m

/-- The number of bits set in `n`. -/
def popCount (n : Nat) : Nat :=
  Id.run do
    let mut c := 0
    let mut m := n
    while m != 0 do
      let i := (firstBit m).getD 0
      m := m - (m &&& ((1 : Nat) <<< i))
      c := c + 1
    return c

structure Flow where
  /-- The state at each block's ENTRY.  `none` = the block was never reached
  from the program's entry; a call there reads every slot as TOP. -/
  entry : Array (Option (Std.HashMap Nat Fact))
  /-- The slots the defun writes anywhere (see `slotDomain`). -/
  dom : Nat
  converged : Bool
  passes : Nat
  deriving Inhabited

/-- THE FORWARD FIXPOINT.  A worklist seeded at block 0 (whose entry state is
EMPTY — every slot TOP, which is the frame at enter), each pop walking one block
and joining its exit state into every successor's entry.

TERMINATION.  Every entry state only moves UP the fact lattice: a join widens a
slot's fact (`Fact.join` is `||`/`|||` on the fields) and a slot that leaves the
map leaves it as TOP, the maximum.  `Fact`'s height is at most 18 (two 8-bit tag
masks plus two booleans), so a block's entry can change at most
`18 * (domain slots + 1)` times, and each change requeues at most its own block,
whose pop requeues its SUCCESSORS.  The fuel below is that bound with slack;
`Soundness.fact_join_mono` (with `fact_le_refl`/`fact_le_trans`/
`fact_le_join_left`/`fact_join_idem`) is the step-level half of the monotonicity
argument, and — as with every other analysis here — the fuel is a GUARD, not the
argument: running out of it sets `converged = false` and `Main` refuses the file
(exit 2) instead of reporting a truncated answer. -/
def Flow.compute (c : Ctx) (og : Origins) : Flow :=
  Id.run do
    let nb := c.f.blocks.size
    let dom := slotDomain c
    let loadSite := loadSlotOfSite c
    let mut entry : Array (Option (Std.HashMap Nat Fact)) := Array.replicate nb none
    let mut stack : Array Nat := #[]
    let mut queued : Array Bool := Array.replicate nb false
    let mut passes := 0
    let mut fuel := (nb + 1) * (18 * (popCount dom + 1) + 2)
    if nb > 0 then
      entry := entry.set! 0 (some {})
      stack := stack.push 0
      queued := queued.set! 0 true
    while stack.size > 0 && fuel > 0 do
      fuel := fuel - 1
      let b := stack.back!
      stack := stack.pop
      queued := queued.set! b false
      passes := passes + 1
      let e := (entry.getD b none).getD {}
      let exit := (blockWalk c og loadSite b e false).2
      for s in (c.cfg.succs.getD b #[]) do
        if s < nb then
          let prev := entry.getD s none
          let new := match prev with
            | some p => joinState p exit
            | none => exit
          let same := match prev with
            | some p => mapEqFact p new
            | none => false
          if !same then
            entry := entry.set! s (some new)
            if !(queued.getD s false) then
              queued := queued.set! s true
              stack := stack.push s
    return { entry, dom, converged := stack.size == 0, passes }

/-! ## 5. The R2 read -/

/-- The slots R2 may name at a point: every slot in the DOMAIN whose fact there
is not scan-safe.  A slot absent from the state is TOP, which `isScanSafe`
rejects — the fail-closed reading of "the prologue did not store it". -/
def Flow.unsafeAt (dom : Nat) (st : Std.HashMap Nat Fact) : Nat :=
  Id.run do
    let mut u := dom
    for (k, f) in st.toList do
      if isScanSafe f.tagNotPtr f.tag then u := u - (u &&& ((1 : Nat) <<< k))
    return u

/-! ## 6. The join, machine-checked at BUILD time (plan §2 S1)

The join is the one part of this file whose failure would be silent: a join that
took the UNION of the arms' facts, or that read an absent slot as "safe", would
still converge and still report rows — just not the sound ones.  The toy below
is a 3-block diamond whose slot 0 is UNSAFE in one arm and the constant 0 in the
other, and the two `#guard`s pin the two directions: the joined state at the
call in `@join` is UNSAFE (one unsafe arm is enough), and the same toy with the
unsafe store in BOTH arms is unsafe too (the join cannot launder a fact by
repeating it).  A build that flips either fails HERE, not in a fixture.

`@join`'s instruction 0 is the `live` bump and instruction 1 the collecting
call, so the state read is the one BEFORE the call. -/
def toySrc (armA armB : String) : String :=
  "type :val = align 8 { l }\n\n" ++
  "function l $q_toy(l %a0) {\n@start\n\t%f =l alloc8 40\n\t%f =l add %f, 24\n" ++
  "\t%s0 =l add %f, 0\n\t%lp =l sub %f, 24\n\tstorel 0, %lp\n\tstorel 0, %s0\n" ++
  "\t%c =w ceqw %a0, 0\n\tjnz %c, @armA, @armB\n" ++
  "@armA\n" ++ armA ++ "\tjmp @join\n" ++
  "@armB\n" ++ armB ++ "\tjmp @join\n" ++
  "@join\n\tstorel 1, %lp\n\t%z =l call $q_toy_alloc(l %a0)\n\tret %z\n}\n"

/-- Is slot 0 UNSAFE in the state at `@join`'s collecting call, for this toy? -/
def toySlot0UnsafeAtJoin (src : String) : Bool :=
  match parseSsa src with
  | .error _ => false
  | .ok p =>
    match p.funcs.toList with
    | [f] =>
      match Ctx.ofFunc f with
      | .error _ => false
      | .ok c =>
        let og := Origins.compute c
        let fl := Flow.compute c og
        match c.cfg.index.get? "join" with
        | some b =>
          let st := (blockWalk c og (loadSlotOfSite c) b
            ((fl.entry.getD b none).getD {})).1.getD 1 {}
          let f0 := st.getD 0 Fact.top
          !(isScanSafe f0.tagNotPtr f0.tag)
        | none => false
    | _ => false

/-- The unsafe arm's two instructions: an `extsw` of a tag mask, the shape
`fixtures/tag1.ssa` and `fixtures/scan-unsafe.ssa` pin. -/
def toyUnsafe : String := "\t%u =w and %a0, 7\n\t%u2 =l extsw %u\n\tstorel %u2, %s0\n"
/-- The safe arm: the constant 0. -/
def toySafe : String := "\tstorel 0, %s0\n"

-- one unsafe arm is enough: the join of the arms is UNSAFE
#guard toySlot0UnsafeAtJoin (toySrc toyUnsafe toySafe)
-- and it does not matter WHICH arm it is in: a join that kept the first
-- predecessor's state instead of joining would pass one of these two and fail
-- the other, so the pair is what pins the JOIN rather than one path
#guard toySlot0UnsafeAtJoin (toySrc toySafe toyUnsafe)
-- and the same in both arms (re-joining cannot launder it)
#guard toySlot0UnsafeAtJoin (toySrc toyUnsafe toyUnsafe)
-- the control: two safe arms are SAFE, so the guard above is not vacuous
#guard !(toySlot0UnsafeAtJoin (toySrc toySafe toySafe))

end Midcval
