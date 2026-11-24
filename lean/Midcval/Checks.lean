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
over blocks (a value that differs between predecessors is UNKNOWN, and an
unknown `live` is read as 0 — the conservative direction for R1b and the empty
window for R2).  R1/R2 are checked on `native` frames only; R3 (Safepoints)
covers the frame-free arms.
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

/-- The `live` value at each block's entry.  `none` = not yet known; a join that
disagrees is `some none` (unknown), represented as `(known := true, v := none)`. -/
def liveEntry (c : Ctx) : Array (Option Nat) :=
  Id.run do
    let n := c.f.blocks.size
    let mut known : Array Bool := #[]
    let mut v : Array (Option Nat) := #[]
    for _ in [0:n] do
      known := known.push false
      v := v.push none
    let mut fuel := 4 * n + 16
    let mut changed := true
    while changed && fuel > 0 do
      changed := false
      fuel := fuel - 1
      -- each block's exit value, once per round
      let mut exits : Array (Option Nat) := #[]
      for b in [0:n] do
        exits := exits.push (liveWalk c b (v.getD b none)).2
      for b in [0:n] do
        let mut k := false
        let mut val : Option Nat := none
        let mut disagree := false
        for p in (c.cfg.preds.getD b #[]) do
          if p < n && known.getD p false then
            let pv := exits.getD p none
            if !k then
              k := true
              val := pv
            else if val != pv then
              disagree := true
        let newVal := if disagree then none else val
        if k != known.getD b false || newVal != v.getD b none then
          known := known.set! b k
          v := v.set! b newVal
          changed := true
    return v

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
      let (before, _) := liveWalk c b (entry.getD b none)
      let after := Live.walk c lv b
      for i in [0:blk.body.size] do
        let ins := blk.body.getD i (.cmt "")
        match ins with
        | .call _ _ target _ =>
          if callIsSafepoint calls mc target then
            let loc : Loc := { func := fname, block := blk.label, idx := i }
            let liveHere := (before.getD i none).getD 0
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
            -- R1b: every val slot live across the call is inside the bump
            match firstBit ((afterHere.slots &&& m.valSlots) >>> liveHere) with
            | some d =>
              let k := d + liveHere
              vs := { inv := "R1b", loc,
                      msg := s!"val slot %s{k} is live across the call but live = {liveHere}" } :: vs
            | none => pure ()
            -- R2: every scanned slot is scan-safe
            match firstBit (m.unsafeSlots &&& (((1 : Nat) <<< liveHere) - 1)) with
            | some k =>
              let o := og.slot.getD k .val
              vs := { inv := "R2", loc,
                      msg := s!"scanned slot %s{k} holds a {repr o} (live = {liveHere})" } :: vs
            | none => pure ()
        | _ => pure ()
    return vs

end Midcval
