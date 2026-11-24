/-
midcval — Liveness: may-liveness over temps AND slot contents.

SCOPE.  The backward UNION may-live fixpoint the plan's S2 asks for:
`live := (live \ defs) ∪ uses` per instruction, the block transfer from
`liveOut`, and ranges extended across blocks so a value live-in/live-out of a
block is live on every path through it.  An EMISSION-ORDER interval model is
UNSOUND (the FM-2 attempt-1 defect: a range that wraps across a back edge was
read as empty — handoff-fm2-coalesce-result obs 4), which is why this file has
a block fixpoint and not an interval table.

REPRESENTATION.  A live set is a Nat BITMASK: temps are densely numbered by
`Cfg.Vars`, slot k is bit k.  Union is `|||`, erase is `a - (a &&& mask)`,
membership is one `&&&`.  A persistent `Std.HashSet` was the obvious choice and
was MEASURED at 30 s on a 2 MB artifact, because `insert` on a set with more
than one owner copies the whole table — every insert then costs O(live set).
A Nat is a value, so a live set costs O(words) and no copy.

STATUS.  May-liveness only GROWS, so the fixpoint's convergence is an exact
comparison of the bitmasks and the loop carries a fuel bound; a defun still
moving when the fuel runs out is reported as `converged = false` and the caller
REFUSES the file (exit 2) — never a silently truncated analysis.

WHY SLOTS ARE TRACKED.  A slot is written by `storel V, %s<k>` / `blit ...,
%s<k>` and read by `loadl %s<k>` / a call argument naming its address.  R1b
needs exactly that: a slot whose content must survive a call is live AFTER it,
and the `live` word must cover it.
-/

import Std
import Midcval.Cfg

namespace Midcval

/-- The may-live sets at one program point: temps and slot contents. -/
structure Pt where
  temps : Nat := 0
  slots : Nat := 0
  deriving Inhabited, DecidableEq, Repr

/-- The union of two program points (the join of the may-lattice). -/
def Pt.union (a b : Pt) : Pt := { temps := a.temps ||| b.temps, slots := a.slots ||| b.slots }

def Pt.isEq (a b : Pt) : Bool := a.temps == b.temps && a.slots == b.slots

/-- The lowest set bit's index, if any.  Fuel-bounded rather than dividing the
mask, so the recursion is structural and the result is total. -/
def firstBitAux (n i : Nat) : Nat → Option Nat
  | 0 => none
  | fuel + 1 => if n.testBit i then some i else firstBitAux n (i + 1) fuel

def firstBit (n : Nat) : Option Nat := firstBitAux n 0 (Nat.log2 n + 2)

/-- Per-block live-in/live-out, plus whether the fixpoint converged. -/
structure Live where
  liveIn : Array Pt
  liveOut : Array Pt
  converged : Bool
  deriving Inhabited

/-- The transfer: `uses ∪ (liveOut \ defs)` over a block's body and its jump. -/
def Live.transfer (c : Ctx) (b : Nat) (out : Pt) : Pt :=
  Id.run do
    let blk := c.f.blocks.getD b Cfg.emptyBlock
    let vs := c.vars
    -- The JUMP is the block's LAST thing, so its uses are the innermost layer:
    -- they join liveOut BEFORE the body is folded, or a body definition would
    -- fail to kill them.
    let mut p := out
    for u in usesOfJump blk.jump do
      match vs.id.get? u with
      | some id => p := { p with temps := p.temps ||| vs.mask.getD id 0 }
      | none => pure ()
    -- BACKWARD: live-before(i) = (live-after(i) \ defs(i)) ∪ uses(i), so the
    -- body is folded from its LAST instruction to its first.
    for j in [0:blk.body.size] do
      let i := blk.body.getD (blk.body.size - 1 - j) (.cmt "")
      for d in defsTemps i do
        match vs.id.get? d with
        | some id => p := { p with temps := p.temps - (p.temps &&& vs.mask.getD id 0) }
        | none => pure ()
      for d in defsSlots c.slots i do
        let m := (1 : Nat) <<< d
        p := { p with slots := p.slots - (p.slots &&& m) }
      for u in usesTemps i do
        match vs.id.get? u with
        | some id => p := { p with temps := p.temps ||| vs.mask.getD id 0 }
        | none => pure ()
      for u in usesSlots c.slots i do
        p := { p with slots := p.slots ||| ((1 : Nat) <<< u) }
    return p

def Live.compute (c : Ctx) : Live :=
  Id.run do
    let n := c.cfg.succs.size
    let mut liveIn : Array Pt := #[]
    let mut liveOut : Array Pt := #[]
    for _ in [0:n] do
      liveIn := liveIn.push {}
      liveOut := liveOut.push {}
    let mut fuel := 2 * n * n + 64
    let mut stack : Array Nat := #[]
    for i in [0:n] do stack := stack.push i
    let mut queued : Array Bool := #[]
    for _ in [0:n] do queued := queued.push false
    let mut converged := true
    while stack.size > 0 && fuel > 0 do
      fuel := fuel - 1
      let b := stack.back!
      stack := stack.pop
      queued := queued.set! b false
      let mut out : Pt := {}
      for s in (c.cfg.succs.getD b #[]) do
        if s < n then
          out := out.union (liveIn.getD s {})
      liveOut := liveOut.set! b out
      let newIn := Live.transfer c b out
      if !newIn.isEq (liveIn.getD b {}) then
        liveIn := liveIn.set! b newIn
        for p in (c.cfg.preds.getD b #[]) do
          if p < n && !(queued.getD p false) then
            queued := queued.set! p true
            stack := stack.push p
    if fuel == 0 && stack.size > 0 then converged := false
    return { liveIn, liveOut, converged }

/-- The live sets BEFORE each instruction of a block (`[0]` = live-in,
`[m]` = live-out ∪ the jump's uses).  So the live set AFTER instruction `i` is
`after[i+1]`. -/
def Live.walk (c : Ctx) (lv : Live) (b : Nat) : Array Pt :=
  Id.run do
    let blk := c.f.blocks.getD b Cfg.emptyBlock
    let vs := c.vars
    let m := blk.body.size
    let mut out : Array Pt := #[]
    for _ in [0:m+1] do out := out.push {}
    let mut cur := lv.liveOut.getD b {}
    for u in usesOfJump blk.jump do
      match vs.id.get? u with
      | some id => cur := { cur with temps := cur.temps ||| vs.mask.getD id 0 }
      | none => pure ()
    out := out.set! m cur
    let mut i := m
    while i > 0 do
      i := i - 1
      let ins := blk.body.getD i (.cmt "")
      for d in defsTemps ins do
        match vs.id.get? d with
        | some id => cur := { cur with temps := cur.temps - (cur.temps &&& vs.mask.getD id 0) }
        | none => pure ()
      for d in defsSlots c.slots ins do
        let m := (1 : Nat) <<< d
        cur := { cur with slots := cur.slots - (cur.slots &&& m) }
      for u in usesTemps ins do
        match vs.id.get? u with
        | some id => cur := { cur with temps := cur.temps ||| vs.mask.getD id 0 }
        | none => pure ()
      for u in usesSlots c.slots ins do
        cur := { cur with slots := cur.slots ||| ((1 : Nat) <<< u) }
      out := out.set! i cur
    return out

end Midcval
