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
from slot index to fact (plus the LOADED fact of each `loadl`-defined temp, see
below), whose join is the pointwise `Fact.join`, and whose transfer is the
slot-write rule of one instruction.  R2 then asks, at each collecting call,
whether the slots `k < live` hold scan-safe words THERE.

A `loadl %s<k>` COPIES a word, and the copy is fixed at the LOAD POINT: a
`storel` to `k` afterwards narrows the slot without changing what the temp holds,
and a callee's write through an escaped address widens the slot without changing
it either.  So the state also carries, per load SITE, the slot content that load
saw (`St.temps`), and a `storel` of such a temp reads THAT, not the slot at the
store.  Reading the slot at the store was this file's fix-round-1 bug (MEASURED:
`fixtures/load-fact-plain-clear.ssa` and `load-fact-cursor-clear.ssa` were
silent on it).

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

/-- The state at a program point: the SLOT facts (sparse — absent is TOP) and the
LOADED facts of the temps a `loadl %s<k>` defined, keyed by the load's SITE.

WHY THE LOADED FACTS ARE PART OF THE STATE.  A `loadl %s<k>` copies slot `k`'s
CONTENT into a temp, and that content is a property of the LOAD POINT: a `storel`
to `k` between the load and the store of that temp narrows the slot but does not
change the word the temp holds, and a callee's write through an escaped address
widens it but does not change that word either.  Reading the slot again at the
STORE (`st.slots` at the `storel`) is therefore wrong in BOTH directions —
MEASURED (review, w141): it silenced the byte-cursor row `s1g-cursor-clear` and
let the escape laundering survive `s1d-esc-clear`.  The temp's fact is recorded
where the load executes and travels with the state.

An entry here is KEPT even when it is `Fact.top` (see `setTempFact`): "the load
recorded TOP" and "no load fact was recorded" are different answers, and only the
second falls back to the defun-wide site fact. -/
structure St where
  /-- Slot index → fact.  Absent is `Fact.top`. -/
  slots : Std.HashMap Nat Fact := {}
  /-- Load site → the slot content that load saw.  Absent is "not recorded". -/
  temps : Std.HashMap Nat Fact := {}
  deriving Inhabited

/-- Write one temp's LOADED fact.  Unlike `setSlotFact` this does NOT erase on
TOP: an absent entry means "the load has not been recorded here" and falls back
to `Origins.site`, which is narrower than TOP — so erasing a recorded TOP would
resurrect the laundering the record exists to stop. -/
def setTempFact (st : Std.HashMap Nat Fact) (s : Nat) (f : Fact) : Std.HashMap Nat Fact :=
  st.insert s f

/-- The JOIN of two SLOT states at a block entry: the pointwise `Fact.join`, over
the slots BOTH sides know.  A slot absent from either side is TOP there and
`Fact.join` with TOP is TOP, so the result keeps exactly the intersection.

This is the whole of plan §4 (iii): the join fails CLOSED.  One predecessor
that has not written the slot — or has not been processed yet — contributes
TOP, never "missing = safe". -/
def joinSlots (a b : Std.HashMap Nat Fact) : Std.HashMap Nat Fact :=
  Id.run do
    let mut m : Std.HashMap Nat Fact := {}
    for (k, fa) in a.toList do
      match b.get? k with
      | some fb => m := setSlotFact m k (Fact.join fa fb)
      | none => pure ()
    return m

/-- The JOIN of two LOADED-fact maps: over the UNION of the two KEY SETS, each
site joined with TOP on the side that does not know it — in EITHER argument
order.  A path that did not execute the load leaves the temp undefined, and TOP
is the only sound answer for it.

That is the DUAL of `joinSlots`, and the asymmetry is the point: there an absent
slot already IS TOP, here absent means "fall back to the defun-wide site fact",
which is narrower than TOP — so the join must ADD the key rather than drop it.
The key set therefore grows monotonically (bounded by the number of `loadl`-from-
slot sites) and each value only moves up the lattice, which is what the fuel in
`Flow.compute` bounds.

WHY THE UNION AND NOT `a` EXTENDED BY `b`'s KEYS (the u4 review's should-fix 1):
starting from `a` visits only `b`'s keys, so a site that `a` records and `b` does
NOT kept `a`'s narrow fact — the answer depended on which predecessor the
worklist popped first, and the docstring claimed a soundness the code had half
of.  Walking both maps makes the result a function of the two SETS, so the
disclosed cost is precision, not soundness: a temp loaded in one arm of a
diamond and cleanly redefined in the other now over-fires (TOP) in both orders,
where one order used to be precise. -/
def joinTemps (a b : Std.HashMap Nat Fact) : Std.HashMap Nat Fact :=
  Id.run do
    let mut m : Std.HashMap Nat Fact := {}
    for (k, fa) in a.toList do
      m := setTempFact m k (Fact.join fa (b.getD k Fact.top))
    for (k, fb) in b.toList do
      m := setTempFact m k (Fact.join (a.getD k Fact.top) fb)
    return m

/-- The join of two states: the two maps' own joins. -/
def joinState (a b : St) : St :=
  { slots := joinSlots a.slots b.slots, temps := joinTemps a.temps b.temps }

/-- Structural equality of two fact maps.  `==` on a `Std.HashMap` is not
trusted for a CONVERGENCE test (the same reason `mapEqNat` is not): a false
"equal" would silently stop the worklist on a state that is still moving. -/
def mapEqFact (a b : Std.HashMap Nat Fact) : Bool :=
  a.size == b.size && a.toList.all (fun kv =>
    match b.get? kv.1 with
    | some v => v == kv.2
    | none => false)

/-- Structural equality of two states, for the same reason. -/
def stEq (a b : St) : Bool :=
  mapEqFact a.slots b.slots && mapEqFact a.temps b.temps

/-! ## 2. The transfer of one instruction -/

/-- The WHOLE slot domain, TOP: the fail-closed answer to a write the text
cannot place (F3).  `Ctx.frame.nslots` is the frame's own slot count, so this
covers every slot a fact could be held for; a slot outside `fl.dom` is not
reported by R2 anyway. -/
def topSlots (c : Ctx) (st : St) : St :=
  let all := (List.range c.frame.nslots).foldl (fun s k => setSlotFact s k Fact.top) st.slots
  { st with slots := all }

/-- Is this call argument an address the slot map could NOT place?

Two shapes, both fail-closed (the review's F3/P3/P4):

  * a temp `Cfg.unresolvedAddrTemps` proved is a frame address the text could
    not place (`%p = add %s1, %temp`): the callee may write ANY slot byte
    through it;
  * in a defun that has LEAKED a slot address to memory (`Ctx.addrLeak`), any
    argument that is not a resolved slot address may be the reloaded pointer,
    so the text cannot rule out a write through it.

A resolved slot address is NOT this predicate: `callArgSlots`' precise arm
already hands out exactly the slots that word overlaps.  Neither is `%f`, the
frame BASE: the emit never passes it to a call (MEASURED: 0 of the 196 gate
artifacts), and covering it is a decision about whether the emit's out-parameter
convention applies to a whole-block hand-out — recorded for the next unit, not
taken here. -/
def argUnplaced (c : Ctx) (a : CallArg) : Bool :=
  match a with
  | .val _ (.tmp t) | .env (.tmp t) =>
      c.unresolvedAddr.contains t || (c.addrLeak && !c.slots.contains t)
  | _ => false

/-- What a callee may leave in a slot whose ADDRESS it was handed.

A call's arguments that are FRAME-SLOT ADDRESSES hand the callee one word per
pointer (`Cfg.callArgSlots`: an unaligned `%p = add %s0, 4` hands out slots 0 and
1), so after the call those slots hold whatever the callee wrote through them.

  * A MID DEFUN (`$q_*`, emitted by this printer, AND defined in this artifact
    — `Ctx.defined`; the name alone is not enough, W500) writes through a
    caller's slot under the SAME discipline every slot in this model is read
    with: the word is
    a VAL or the constant 0 (`Fact.valueCell`, the fact a payload cell and an `l`
    param already carry).  That is an ASSUMPTION about the callee, not an
    analysis of it — the validator does not follow the callee's stores through
    its own parameter — and it is the model's existing one (a cell's content is a
    Value by the emit's contract, docs/mid-c.md §3 contract 1: a `val` is a GC
    reference and the frame's slots are what roots it).  The previous answer,
    TOP, made EVERY out-parameter call erase its slots and turned every later
    safepoint in the defun into an R2 row — MEASURED: 836 of the 2,110 R2 rows on
    a w64 Vecfill emit fire at a call that is handed the slot address directly,
    and their downstream erases are most of the rest.
  * ANYTHING ELSE (`$rt_*`, a bare libc extern, an UNDEFINED `q_*`, an INDIRECT
    target) keeps TOP, deny by default: `read`/`write`/`memcpy` into a frame
    slot put arbitrary bytes there, an indirect target is opaque, and a `q_*`
    the artifact does not define is an unresolved extern wearing the prefix —
    nothing checked its out-parameter discipline.

A LOADED fact is not a slot, so the temp map is untouched. -/
def escapeSlots (c : Ctx) (target : Arg) (args : List CallArg) (st : St) : St :=
  let written : Fact :=
    match target with
    -- BY DEFINITION, NOT BY NAME (W500, the same hole Part B closed on the R3
    -- side): the valueCell fact is an assumption about code this artifact
    -- defines and checks, and `isMidDefun` is only the SPELLING `q_`.  An
    -- undefined `q_*` target keeps TOP, exactly like an extern.
    | .sym s => if isMidDefun s && c.defined.contains s then Fact.valueCell else Fact.top
    | _ => Fact.top
  let st := { st with slots := args.foldl (fun s a =>
      (callArgSlots c.layout.slotStride c.slots a).foldl
        (fun s k => setSlotFact s k (Fact.join (st.slots.getD k Fact.bot) written)) s) st.slots }
  -- THE FAIL-CLOSED ARM (F3): an argument the slot map could not place may be a
  -- write into any slot, so the whole domain goes TOP — never "no slot, no
  -- escape", which is what `overlapSlots`' empty answer would otherwise mean.
  if args.any (argUnplaced c) then topSlots c st else st

/-- The fact of the word a `storel` writes — and of a `blit`'s NON-SLOT source,
which is the same question (the word the temp holds, at this point).  A temp
whose reaching sites include a `loadl %s<k>` is read from the LOADED fact the
flow recorded at that site (a property of the LOAD POINT, carried in the state —
see `St`), and from `og.site` for every other site.  A site with no recorded load
fact falls back to `og.site`, whose `loadl` arm is the DEFUN-WIDE `slots` fact of
`k` (`Origin.lean:297-301`) — an over-approximation of the words that can reach
the load, and the reason a load fact must be recorded even when it is TOP.

The join is the same one `Origin.factJoinOver` takes, so the answer is an
OVER-approximation of the words that can actually reach this store. -/
def valueFact (c : Ctx) (og : Origins) (rd : Std.HashMap Nat Nat)
    (st : St) (v : Arg) : Fact :=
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
          let fi := match st.temps.get? i with
            | some f => f
            | none => og.site.getD i Fact.top
          f := Fact.join f fi
        return f
  | _ => factOfArg c.vars rd og.site v

/-- One instruction's effect on the state.  Every STORE writes the slot — an
8-aligned `storel` the stored value's fact, every narrow op (`storew`/`storeh`/
`storeb`/`stored`) TOP, and a store through an unaligned alias TOP to EVERY slot
it overlaps — a `blit` writes its destination slots (per-slot paired, or TOP
when it is partial or unaligned), and a call that receives a slot address Tops
every slot that address may hand out.  One shape records a LOADED fact (`loadl`
from a frame slot), and everything else — a temp definition, a load through a
cell, a comment — leaves the state alone.

ONLY an 8-ALIGNED `storel` WRITES THE STORED VALUE'S FACT.  The collector reads
the whole 8-byte word (`runtime.mid:6991-7003`, `tag = v & 7`), so a NARROW
store — `storew`/`storeh`/`storeb` — leaves the upper half of the slot stale and
the result is not the stored value's word; `stored` writes 8 bytes of DOUBLE
bits, which the text cannot call a Value either.  Those write TOP to the slot,
and a store through an unaligned alias (`%p = add %s0, 4`) writes TOP to the
upper half of slot 0 and the lower half of slot 1 — neither slot's 8-byte word
is the value's.  The same rules `Origin.factOfStores` takes, so the defun-wide
map and the flow do not disagree about what a store wrote.

The VALUE written reads `og.site` (the converged per-site facts) for everything
that is flow-exact there — a site's fact is fixed by its defining instruction —
and the FLOW for the shapes whose value is a slot's CONTENT or a temp's LOADED
word: a `loadl` from a frame slot (`valueFact`, from the recorded load fact),
the SOURCE SLOT of a `blit` (each destination slot from ITS OWN source slot —
`Origin.blitFacts`), and a `blit` out of a temp (also `valueFact`, so an
escaped-then-loaded word is not laundered through the defun-wide site fact).
All of them are the fact at THIS point, not the defun-wide join. -/
def transfer (c : Ctx) (og : Origins) (rd : Std.HashMap Nat Nat)
    (site : Option Nat) (st : St) (i : Inst) : St :=
  match i with
  | .store op v ad =>
    let f := match slotBytes c.slots ad with
      | some (_, 0) => if c.layout.isWordStore op then valueFact c og rd st v else Fact.top
      | _ => Fact.top
    let slots := (overlapSlots c.layout.slotStride c.slots ad (storeWidth op)).foldl
      (fun s k => setSlotFact s k f) st.slots
    -- THE FAIL-CLOSED ARM (F3/P4): in a defun that has leaked a slot address to
    -- memory, a store through an address the text cannot place may be a write
    -- through the reloaded pointer, so the whole slot domain goes TOP.
    if c.addrLeak && (slotBytes c.slots ad).isNone then topSlots c { st with slots := slots }
    else { st with slots := slots }
  | .load _ _ op ad =>
    if !c.layout.isWordLoad op then st else
    match slotOf c.slots ad, site with
    | some k, some s =>
      -- the temp's fact is the slot's content HERE, which a later `storel` to
      -- the slot (or a callee's write through it) does not change
      { st with temps := setTempFact st.temps s (st.slots.getD k Fact.top) }
    | _, _ => st
  | .blit src dst n =>
    let f := match slotOf c.slots src with
      | some j => st.slots.getD j Fact.top
      | none =>
        match src with
        | .tmp x => if c.cells.contains x then Fact.valueCell else valueFact c og rd st src
        | _ => valueFact c og rd st src
    let slots := (blitFacts c.layout.slotStride c.slots src dst n f (fun k => st.slots.getD k Fact.top)).foldl
      (fun s (k, v) => setSlotFact s k v) st.slots
    -- the same fail-closed arm as `.store`: a blit through an address the text
    -- cannot place, in a defun that has leaked one, may write any slot
    if c.addrLeak && (slotBytes c.slots dst).isNone then topSlots c { st with slots := slots }
    else { st with slots := slots }
  | .call _ _ target args => escapeSlots c target args st
  | .tcall _ target args => escapeSlots c target args st
  | _ => st

/-! ## 3. One block -/

/-- Walk one block from its ENTRY state: the state BEFORE each instruction
(`record = true`), and the EXIT state.  The reaching-definitions map `cur` is
threaded exactly as `Origins.compute` threads it, because a stored value's fact
reads the sites that reach it. -/
def blockWalk (c : Ctx) (og : Origins) (b : Nat)
    (entry : St)
    (record : Bool := true) : Array St × St :=
  Id.run do
    let blk := c.f.blocks.getD b Cfg.emptyBlock
    let mut out : Array St := #[]
    let mut st := entry
    let mut cur := c.vars.inAt c.cfg b
    for i in [0:blk.body.size] do
      let ins := blk.body.getD i (.cmt "")
      if record then out := out.push st
      let site := c.vars.defAt.getD b #[] |>.getD i none
      st := transfer c og cur site st ins
      match site with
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
        for k in defsSlots c.layout.slotStride c.slots (blk.body.getD i (.cmt "")) do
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
  entry : Array (Option St)
  /-- The slots the defun writes anywhere (see `slotDomain`). -/
  dom : Nat
  converged : Bool
  passes : Nat
  deriving Inhabited

/-- THE FORWARD FIXPOINT.  A worklist seeded at block 0 (whose entry state is
EMPTY — every slot TOP, which is the frame at enter), each pop walking one block
and joining its exit state into every successor's entry.

TERMINATION.  Every entry state only moves UP the lattice: a join widens a
slot's fact (`Fact.join` is `||`/`|||` on the fields), a slot that leaves the
slot map leaves it as TOP, the maximum, and a loaded-fact key that appears in
the temp map is TOP on the side that did not record it (`joinTemps`).  `Fact`'s
height is at most 18 (two 8-bit tag masks plus two booleans), so a block's entry
can change at most `18 * (domain slots + load sites + 1)` times, and each change
requeues at most its own block, whose pop requeues its SUCCESSORS.  The fuel
below is that bound with slack (`c.vars.n` bounds the load sites);
`Soundness.fact_join_mono` (with `fact_le_refl`/`fact_le_trans`/
`fact_le_join_left`/`fact_join_idem`) is the step-level half of the monotonicity
argument, and — as with every other analysis here — the fuel is a GUARD, not the
argument: running out of it sets `converged = false` and `Main` refuses the file
(exit 2) instead of reporting a truncated answer. -/
def Flow.compute (c : Ctx) (og : Origins) : Flow :=
  Id.run do
    let nb := c.f.blocks.size
    let dom := slotDomain c
    let mut entry : Array (Option St) := Array.replicate nb none
    let mut stack : Array Nat := #[]
    let mut queued : Array Bool := Array.replicate nb false
    let mut passes := 0
    let mut fuel := (nb + 1) * (18 * (popCount dom + c.vars.n + 2))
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
      let exit := (blockWalk c og b e false).2
      for s in (c.cfg.succs.getD b #[]) do
        if s < nb then
          let prev := entry.getD s none
          let new := match prev with
            | some p => joinState p exit
            | none => exit
          let same := match prev with
            | some p => stEq p new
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
def Flow.unsafeAt (dom : Nat) (st : St) : Nat :=
  Id.run do
    let mut u := dom
    for (k, f) in st.slots.toList do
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
      match Ctx.ofFunc word64Layout f with
      | .error _ => false
      | .ok c =>
        let og := Origins.compute c
        let fl := Flow.compute c og
        match c.cfg.index.get? "join" with
        | some b =>
          let st := (blockWalk c og b
            ((fl.entry.getD b none).getD {})).1.getD 1 {}
          let f0 := st.slots.getD 0 Fact.top
          !(isScanSafe f0.tagNotPtr f0.tag)
        | none => false
    | _ => false

/-- The LOAD-FACT toy (fix round 2, the w141 blocker): slot 1 gets an unsafe
word, a temp LOADS it, slot 1 is CLEARED, and the temp is stored into slot 0.  A
`storel`-time read of slot 1 sees the clear and calls slot 0 safe; the word the
temp actually holds is the unsafe one, so the state at the collecting call must
be UNSAFE.  With `clearFirst` the clear moves BEFORE the load, and then the
loaded word IS the constant 0 — the control that fails if the read is pinned to
the store instead of the load. -/
def toyLoadSrc (clearFirst : Bool) : String :=
  "type :val = align 8 { l }\n\n" ++
  "function l $q_toyLoad(l %a0) {\n@start\n\t%f =l alloc8 40\n\t%f =l add %f, 24\n" ++
  "\t%s0 =l add %f, 0\n\t%s1 =l add %f, 8\n\t%lp =l sub %f, 24\n" ++
  "\tstorel 0, %lp\n\tstorel 0, %s0\n" ++
  "\t%u =w and %a0, 7\n\t%u2 =l extsw %u\n\tstorel %u2, %s1\n" ++
  (if clearFirst then "\tstorel 0, %s1\n" else "") ++
  "\t%t =l loadl %s1\n" ++
  (if clearFirst then "" else "\tstorel 0, %s1\n") ++
  "\tstorel %t, %s0\n\tstorel 2, %lp\n" ++
  "\t%z =l call $q_toy_alloc(l %a0)\n\tret %z\n}\n"

/-- Is slot 0 UNSAFE in the state at the FIRST call of the single-block toy? -/
def toySlot0UnsafeAtCall (src : String) : Bool :=
  match parseSsa src with
  | .error _ => false
  | .ok p =>
    match p.funcs.toList with
    | [f] =>
      match Ctx.ofFunc word64Layout f with
      | .error _ => false
      | .ok c =>
        let og := Origins.compute c
        let fl := Flow.compute c og
        let blk := c.f.blocks.getD 0 Cfg.emptyBlock
        let states := (blockWalk c og 0 ((fl.entry.getD 0 none).getD {})).1
        Id.run do
          for i in [0:blk.body.size] do
            match blk.body.getD i (.cmt "") with
            | .call _ _ _ _ =>
              let st := states.getD i {}
              let f0 := st.slots.getD 0 Fact.top
              return !(isScanSafe f0.tagNotPtr f0.tag)
            | _ => pure ()
          return false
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

-- the LOADED fact is the one the load saw, not the slot's at the store: the
-- clear between the load and the store must not launder it ...
#guard toySlot0UnsafeAtCall (toyLoadSrc false)
-- ... and the same defun with the clear BEFORE the load loads the constant 0,
-- which is SAFE — so the guard above is not vacuous, and a build that read the
-- slot at the store would fail exactly one of these two
#guard !(toySlot0UnsafeAtCall (toyLoadSrc true))

/-! ## 7. The NARROW STORE and the JOIN-TEMPS union, machine-checked (unit 5)

Two rules whose failure would also be silent: a store op that is not `storel`
must not claim the stored value's fact for the whole slot, and a join of two
loaded-fact maps must not depend on which predecessor arrived first.  Both are
`#guard`ed on toys, in the style of the two above. -/

/-- THE NARROW-STORE toy: slot 0 is cleared and then written with a VALUE-shaped
word (`%a0` is an `l` param, `Fact.valueCell`), and ONLY THE STORE OP decides
what slot 0 holds.  `storew` writes 4 bytes, so the slot's upper half keeps the
0 the clear put there and the collector's 8-byte read is NOT the value's word —
TOP, UNSAFE.  `storel` writes all 8 bytes — the value's fact, SAFE.  Keying the
rule on the ADDRESS, or on "a store happened", fails one of the two. -/
def toyNarrowSrc (op : String) : String :=
  "type :val = align 8 { l }\n\n" ++
  "function l $q_toyNarrow(l %a0) {\n@start\n\t%f =l alloc8 40\n\t%f =l add %f, 24\n" ++
  "\t%s0 =l add %f, 0\n\t%lp =l sub %f, 24\n\tstorel 0, %lp\n\tstorel 0, %s0\n" ++
  "\t" ++ op ++ " %a0, %s0\n" ++
  "\tstorel 1, %lp\n\t%z =l call $q_toy_alloc(l %a0)\n\tret %z\n}\n"

-- a 4-byte store into a slot the scan reads 8 bytes of: UNSAFE
#guard toySlot0UnsafeAtCall (toyNarrowSrc "storew")
-- the same text with `storel`: the value's own fact, SAFE
#guard !(toySlot0UnsafeAtCall (toyNarrowSrc "storel"))

/-- THE JOIN-TEMPS toy: a diamond whose `loadl %s1` is in ONE arm, and a
`storel %t, %s0` in `@join`.  Slot 1 holds the constant 0 at the load, so the
loaded word is SAFE — the interesting case — while `%t` is UNDEFINED on the
other arm.  The state at the store must be UNSAFE on slot 0: a path that did not
execute the load leaves the temp undefined, and TOP is the only sound answer.
`swap` puts the load's arm on the `jnz`'s SECOND target, which the worklist pops
FIRST (the u4 review's p_c3b) — the two guards together pin that the join is a
function of the two states, not of their order.  `dominating` moves the load
BEFORE the branch: then both arms know the temp and the control is SAFE.

`@join`'s instruction 0 is the store and 1 the `live` bump, so the state read is
the one AFTER the store and before the collecting call. -/
def toyJTSrc (swap dominating : Bool) : String :=
  "type :val = align 8 { l }\n\n" ++
  "function l $q_toyJT(l %a0) {\n@start\n\t%f =l alloc8 40\n\t%f =l add %f, 24\n" ++
  "\t%s0 =l add %f, 0\n\t%s1 =l add %f, 8\n\t%lp =l sub %f, 24\n" ++
  "\tstorel 0, %lp\n\tstorel 0, %s0\n\tstorel 0, %s1\n" ++
  (if dominating then "\t%t =l loadl %s1\n" else "") ++
  "\t%c =w ceqw %a0, 0\n" ++
  (if swap then "\tjnz %c, @noload, @load\n" else "\tjnz %c, @load, @noload\n") ++
  "@load\n" ++ (if dominating then "" else "\t%t =l loadl %s1\n") ++ "\tjmp @join\n" ++
  "@noload\n\tjmp @join\n" ++
  "@join\n\tstorel %t, %s0\n\tstorel 1, %lp\n\t%z =l call $q_toy_alloc(l %a0)\n\tret %z\n}\n"

-- the load in the arm pushed first: the undefined path is the SECOND arrival
#guard toySlot0UnsafeAtJoin (toyJTSrc false false)
-- ... and the same program with the arms swapped, where it is the FIRST arrival:
-- a join that kept the first predecessor's map passes one and fails the other
#guard toySlot0UnsafeAtJoin (toyJTSrc true false)
-- the control: with the load BEFORE the branch, both arms know the temp and the
-- word it holds is the constant 0, so slot 0 is SAFE
#guard !(toySlot0UnsafeAtJoin (toyJTSrc true true))

/-! ## 8. The UNALIGNED ALIAS, machine-checked (unit 6)

The copy family's central rule: a write through an alias the text resolves to a
NON-ZERO byte offset covers more than one slot, so no single slot's 8-byte word
is the stored value's and every slot it overlaps is TOP.  `%p = add %s0, off`
with `off = 4` writes bytes 4..12 — the upper half of slot 0 and the lower half
of slot 1 — so slot 0 must be UNSAFE even though the stored word is a Value.
The `off = 0` twin is the SAME text with an ALIGNED alias: `%p` IS slot 0 and
the value's fact lands, so a build that Tops every alias, or that stops
resolving the aligned one, fails exactly one of the two guards. -/
def toyAliasSrc (off : Nat) : String :=
  "type :val = align 8 { l }\n\n" ++
  "function l $q_toyAlias(l %a0) {\n@start\n\t%f =l alloc8 40\n\t%f =l add %f, 24\n" ++
  "\t%s0 =l add %f, 0\n\t%s1 =l add %f, 8\n\t%lp =l sub %f, 24\n" ++
  "\tstorel 0, %lp\n\tstorel 0, %s0\n\tstorel 0, %s1\n" ++
  "\t%p =l add %s0, " ++ toString off ++ "\n" ++
  "\tstorel %a0, %p\n" ++
  "\tstorel 2, %lp\n\t%z =l call $q_toy_alloc(l %a0)\n\tret %z\n}\n"

-- a `storel` through `add %s0, 4` clobbers slot 0's upper half: UNSAFE
#guard toySlot0UnsafeAtCall (toyAliasSrc 4)
-- the aligned twin (`add %s0, 0`) IS slot 0, so the value's fact lands: SAFE
#guard !(toySlot0UnsafeAtCall (toyAliasSrc 0))

end Midcval
