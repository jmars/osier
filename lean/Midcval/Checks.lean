/-
midcval — Checks: R1 (rooted), R2 (scan-safe), R5 (frame geometry).

SCOPE.  Three decidable checks over the parsed text, each returning
`Violation`s with the plan's locator (defun, block, instruction index, the
temp/slot/constant).

R1 ROOTED, split into the two facts the emit's discipline actually states
(Lower.elm:15566-15585 + docs/qbe-backend.md:137-150):

  R1a  no `val`-origin TEMP is live across a call that may collect.  A QBE
       register holding a pre-call pointer is stale after a scavenge even when
       the same value also sits in a scanned slot — the collector updates the
       SLOT, not the register.  This is the class docs/qbe-backend.md:139-141
       names (QBE promoting a slot store+reload into a callee-saved register).
  R1b  every `val`-origin SLOT whose content is live across a call that may
       collect has index < the `live` word stored before that call.  That is
       the bump discipline: `storel N, %lp` must cover what must survive.

R2 SCAN-SAFE.  At a call that may collect, every slot `k < live` holds a
`val`-origin value or a constant (`Abi.Origin.isScanSafe`); a COMPUTED word or
a raw address in a scanned slot is the C1 class ("payload read on a word that
is neither fixnum nor heap object").

R5 FRAME GEOMETRY.  Every `%s<k>` / `%s<k>_<j>` referenced satisfies
`k+j < nslots`; every `live` bump is `0 ≤ N ≤ nslots`; `%lp = %f - 24` exactly.

STATUS.  The `live` word is tracked by a small constant-propagation fixpoint
over blocks, SEEDED with the ABI's enter-time 0 and propagated across block
edges (see `liveEntry` for the seed and for why R1b and R2 read opposite ends of
a predecessor disagreement).  R1/R2 are checked on `native` frames only; R3
(Safepoints) covers the frame-free arms.

`tcall` SITES ARE NOT CHECKED HERE.  `checkR1R2` matches `.call` only, so a
`tcall` safepoint (MEASURED: 5,766 in the seed) skips R1/R2.  That is safe on
THIS emitter only because the frame is UNLINKED before a tcall, so the caller's
slots are out of the chain while the callee runs: MEASURED, 5,758 of the 5,766
are immediately preceded by `%fp =l loadl %fna` / `storel %fp, %fg`, and the
other 8 are in defuns whose frame is not native at all (`apply_tail`,
`applyTailGo` are ZERO-BUMP — `alloc8` with no `%lp`/link — and `rt_call2r` has
no `%f`).  The unlink is an R6 property (enter/leave balance), which is NOT
checked in this unit and lands with unit 2.  Until R6 exists this is a stated
dependency of the check, not something the check proves.
-/

import Std
import Midcval.Cfg
import Midcval.Liveness
import Midcval.Origin
import Midcval.Safepoints

namespace Midcval

/-! ## The `live` word's value -/

/-- The `live` value a bump instruction writes, if it is a bump. -/
def bumpValue (c : Ctx) (i : Inst) : Option Nat :=
  match i with
  | .store "storel" (.con n) (.tmp t) =>
    if t == "lp" && n >= 0 then some n.toNat else none
  | _ => none

/-- Walk one block from a starting `live` value; return the value BEFORE each
instruction (`[i]`), and the exit value. -/
def liveWalk (c : Ctx) (b : Nat) (entry : Option Nat) : Array (Option Nat) × Option Nat :=
  Id.run do
    let body := (c.f.blocks.getD b Cfg.emptyBlock).body
    let mut out : Array (Option Nat) := #[]
    let mut cur := entry
    for i in [0:body.size] do
      out := out.push cur
      match bumpValue c (body.getD i (.cmt "")) with
      | some n => cur := some n
      | none => pure ()
    return (out, cur)

/-- The `live` value at each block's entry, as a pair of arrays
`(smallest, largest)` over the paths that reach the block.  `none` = no path has
delivered a value yet.

THE SEED.  `live` starts at 0 at enter (the prologue's `storel 0, %lp`, the
frame header in `Abi.lean`), and the ENTRY block has no predecessor to deliver
that value, so it is seeded here.  Without the seed no block is ever known,
nothing crosses a block boundary, and every call site whose covering bump sits
in an earlier block reads `live = 0` — which makes R2's window
`((1 <<< 0) - 1)` EMPTY (it cannot contain a violation) and makes R1b report
every live val slot with "live = 0".  MEASURED before this fix: 921/921 seed
R1b rows said "live = 0", and `scan-unsafe.ssa` with its bump moved one block
earlier PASSed.

THE TWO DIRECTIONS.  Predecessors may disagree, and the two checks need
OPPOSITE ends of the disagreement:

  * R2 scans the slots `k < live`, so the widest window ANY path can scan is the
    MAXIMUM of the predecessors' exits.  Choosing a narrower value cannot
    contain a violation — that is the unsound direction the old "disagree →
    unknown → 0" rule took.
  * R1b asserts that a live val slot's index is < `live`, i.e. that the bump
    covers it on EVERY path, so it needs the MINIMUM.  Reporting against the
    maximum would hide a slot that a narrower path does not cover.

Both ride one fixpoint: the maximum only grows and the minimum only shrinks, so
the iteration is monotone and the fuel bound is never the thing that decides. -/
def liveEntry (c : Ctx) : Array (Option Nat) × Array (Option Nat) :=
  Id.run do
    let n := c.f.blocks.size
    let mut lo : Array (Option Nat) := #[]
    let mut hi : Array (Option Nat) := #[]
    for _ in [0:n] do
      lo := lo.push none
      hi := hi.push none
    -- the seed: `live = 0` at enter, for the block that has no predecessor
    if n > 0 then
      lo := lo.set! 0 (some 0)
      hi := hi.set! 0 (some 0)
    let mut fuel := 4 * n + 16
    let mut changed := true
    while changed && fuel > 0 do
      changed := false
      fuel := fuel - 1
      -- each block's exit values, once per round
      let mut exitsLo : Array (Option Nat) := #[]
      let mut exitsHi : Array (Option Nat) := #[]
      for b in [0:n] do
        let eHi := hi.getD b none
        let xHi := (liveWalk c b eHi).2
        exitsHi := exitsHi.push xHi
        -- the two walks are the same one wherever no predecessor has disagreed,
        -- so the second is only paid where it can differ (the fixpoint runs on
        -- every block of a 68 MB artifact; two walks per block per round is a
        -- 2x on the whole analysis)
        exitsLo := exitsLo.push (if lo.getD b none == eHi then xHi else (liveWalk c b (lo.getD b none)).2)
      for b in [0:n] do
        let mut newLo := lo.getD b none
        let mut newHi := hi.getD b none
        -- a block is known as soon as ANY predecessor has a computed exit
        for p in (c.cfg.preds.getD b #[]) do
          if p < n then
            match exitsLo.getD p none with
            | some pl => newLo := some (match newLo with | some x => min x pl | none => pl)
            | none => pure ()
            match exitsHi.getD p none with
            | some ph => newHi := some (match newHi with | some x => max x ph | none => ph)
            | none => pure ()
        if newLo != lo.getD b none || newHi != hi.getD b none then
          lo := lo.set! b newLo
          hi := hi.set! b newHi
          changed := true
    return (lo, hi)

/-! ## R5 -/

/-- Every temp an instruction mentions (used or defined), plus the jump's. -/
def mentions (c : Ctx) (i : Inst) : List String :=
  usesTemps i ++ defsTemps i

def checkR5 (c : Ctx) : List Violation :=
  Id.run do
    let fname := c.f.name
    let ns := c.frame.nslots
    let mut vs : List Violation := []
    for b in [0:c.f.blocks.size] do
      let blk := c.f.blocks.getD b Cfg.emptyBlock
      let locAt (i : Nat) : Loc := { func := fname, block := blk.label, idx := i }
      for i in [0:blk.body.size] do
        let ins := blk.body.getD i (.cmt "")
        for t in mentions c ins do
          match slotIndexOf t with
          | some (k, j) =>
            if k + j >= ns then
              vs := { inv := "R5", loc := locAt i,
                      msg := s!"%{t} names slot {k + j} but the frame has {ns} slots" } :: vs
          | none => pure ()
        match bumpValue c ins with
        | some n =>
          if n > ns then
            vs := { inv := "R5", loc := locAt i,
                    msg := s!"live bump {n} exceeds the frame's {ns} slots" } :: vs
        | none => pure ()
    -- Every DERIVED slot address, whatever its temp is called: the defining
    -- instruction `add %s<k>, 8*j` (or `add %f, 8*k`) is the fact, not the
    -- name.  This is the arm that catches a struct-field access past the last
    -- slot (the plan's ~165-addresses expectation).
    for (t, kj) in c.slots.toArray do
      if kj.1 + kj.2 >= ns then
        vs := { inv := "R5", loc := { func := fname, block := "(prologue)", idx := 0 },
                msg := s!"%{t} derives slot {kj.1 + kj.2} but the frame has {ns} slots" } :: vs
    -- `%lp = %f - 24` exactly, once, in the prologue
    if c.frame.kind == .native then
      let blk0 := c.f.blocks.getD 0 Cfg.emptyBlock
      let ok := blk0.body.any (fun i => match i with
        | .bin (some "lp") "l" "sub" (.tmp "f") (.con n) => n == liveFieldBack
        | _ => false)
      if !ok then
        vs := { inv := "R5", loc := { func := fname, block := blk0.label, idx := 0 },
                msg := s!"no `%lp = %f - {liveFieldBack}` in the prologue" } :: vs
    return vs

/-! ## R1 / R2 -/

def checkR1R2 (calls : Calls) (mc : Std.HashSet String) (c : Ctx) (lv : Live)
    (og : Origins) (m : Masks) : List Violation :=
  Id.run do
    let fname := c.f.name
    let mut vs : List Violation := []
    if c.frame.kind != .native then return vs
    let entry := liveEntry c
    for b in [0:c.f.blocks.size] do
      let blk := c.f.blocks.getD b Cfg.emptyBlock
      -- R1b reads the SMALLEST entry `live`, R2 the LARGEST (see `liveEntry`).
      -- One walk when they agree, which is every block that saw no disagreement.
      let eHi := entry.2.getD b none
      let (beforeHi, _) := liveWalk c b eHi
      let beforeLo := if entry.1.getD b none == eHi then beforeHi else (liveWalk c b (entry.1.getD b none)).1
      let after := Live.walk c lv b
      for i in [0:blk.body.size] do
        let ins := blk.body.getD i (.cmt "")
        match ins with
        | .call _ _ target _ =>
          if callIsSafepoint calls mc target then
            let loc : Loc := { func := fname, block := blk.label, idx := i }
            let liveCover := (beforeLo.getD i none).getD 0
            let liveHere := (beforeHi.getD i none).getD 0
            let afterHere := after.getD (i + 1) {}
            -- R1a: no val temp live ACROSS the call.  The call's own dst is
            -- excluded: it is CREATED by the call, so it is live-out without
            -- being stale.
            let dstMask := match ins with
              | .call (some d) _ _ _ =>
                match c.vars.id.get? d with
                | some id => c.vars.mask.getD id 0
                | none => 0
              | _ => 0
            match firstBit ((afterHere.temps &&& m.valTemps) - ((afterHere.temps &&& m.valTemps) &&& dstMask)) with
            | some id =>
              let nm := c.vars.name.getD id "?"
              vs := { inv := "R1a", loc,
                      msg := s!"val temp %{nm} is live across a collecting call" } :: vs
            | none => pure ()
            -- R1b: every val slot live across the call is inside the bump.
            -- Against the SMALLEST entry `live`: the bump must cover the slot
            -- on EVERY path, so a narrower path is a violation.
            match firstBit ((afterHere.slots &&& m.valSlots) >>> liveCover) with
            | some d =>
              let k := d + liveCover
              vs := { inv := "R1b", loc,
                      msg := s!"val slot %s{k} is live across the call but live = {liveCover}" } :: vs
            | none => pure ()
            -- R2: every scanned slot is scan-safe, over the WIDEST window
            -- (`liveHere` = the largest entry `live`; more slots, never fewer)
            match firstBit (m.unsafeSlots &&& (((1 : Nat) <<< liveHere) - 1)) with
            | some k =>
              let o := og.slot.getD k .val
              vs := { inv := "R2", loc,
                      msg := s!"scanned slot %s{k} holds a {repr o} (live = {liveHere})" } :: vs
            | none => pure ()
        | _ => pure ()
    return vs

end Midcval
