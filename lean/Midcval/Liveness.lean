/-
midcval — Liveness: may-liveness over DEFINITION SITES (unit 2) and slot
contents.

SCOPE.  The backward UNION may-live fixpoint the plan's S2/S1 asks for:
`live := (live \ kills) ∪ uses` per instruction, the block transfer from
`liveOut`, and ranges extended across blocks so a value live-in/live-out of a
block is live on every path through it.  An EMISSION-ORDER interval model is
UNSOUND (the FM-2 attempt-1 defect: a range that wraps across a back edge was
read as empty — handoff-fm2-coalesce-result obs 4), which is why this file has
a block fixpoint and not an interval table.

WHY SITES AND NOT NAMES.  The `.ssa` is not SSA — `%t5` is defined in both arms
of a diamond — so a name-keyed live set marks a temp live on paths that never
defined it (unit 1 MEASURED this as one of R1a's three causes of imprecision).
`Cfg.Vars` numbers each DEFINITION as its own site and expands each use to the
sites that may reach it; this file's live set is a bitmask over those sites.

THE KILL IS THE WHOLE NAME.  At `d = op ...` the instruction kills every site
of `d`'s name, not just `d`'s own site.  The soundness argument is one line: if
a later use reads site `s' ≠ site(d)` of the same name, some path from `s'` to
that use avoids `d`, and backward propagation along THAT path is what keeps
`s'` live; killing `s'` at `d` only stops the propagation along the paths that
DO pass `d`, where the use reads `d`'s site and not `s'`.  A kill that is too
eager is the failure mode that matters (`plan §5 (ii)`): it drops a live use and
a negative stops firing.

REPRESENTATION.  A live set is a Nat BITMASK: sites are densely numbered by
`Cfg.Vars`, slot `k` of the SLOT half is bit `k`.  Union is `|||`, erase is
`a - (a &&& mask)`, membership is one `&&&`.  A persistent `Std.HashSet` was the
obvious choice and was MEASURED at 30 s on a 2 MB artifact, because `insert` on
a set with more than one owner copies the whole table — every insert then costs
O(live set).  A Nat is a value, so a live set costs O(words) and no copy.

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

/-- The may-live sets at one program point: temps (over SITES) and slot
contents (over slot indices). -/
structure Pt where
  temps : Nat := 0
  slots : Nat := 0
  deriving Inhabited, DecidableEq, Repr

/-- The union of two program points (the join of the may-lattice). -/
def Pt.union (a b : Pt) : Pt := { temps := a.temps ||| b.temps, slots := a.slots ||| b.slots }

def Pt.isEq (a b : Pt) : Bool := a.temps == b.temps && a.slots == b.slots

/-- Per-block live-in/live-out, plus whether the fixpoint converged. -/
structure Live where
  liveIn : Array Pt
  liveOut : Array Pt
  converged : Bool
  deriving Inhabited

/-- The transfer: `uses ∪ (liveOut \ kills)` over a block's body and its jump.

The JUMP is the block's LAST thing, so its uses are the innermost layer: they
join liveOut BEFORE the body is folded, or a body definition would fail to kill
them.  The body is folded from its LAST instruction to its first, because
live-before(i) = (live-after(i) \ defs(i)) ∪ uses(i). -/
def Live.transfer (c : Ctx) (b : Nat) (out : Pt) : Pt :=
  Id.run do
    let blk := c.f.blocks.getD b Cfg.emptyBlock
    let vs := c.vars
    let mut p : Pt := { out with temps := out.temps ||| vs.jumpUses.getD b 0 }
    for j in [0:blk.body.size] do
      let i := blk.body.size - 1 - j
      p := { p with temps := p.temps - (p.temps &&& vs.killAtOf b i) }
      p := { p with temps := p.temps ||| vs.usesAtOf b i }
      for d in defsSlots c.layout.slotStride c.slots (blk.body.getD i (.cmt "")) do
        let m := (1 : Nat) <<< d
        p := { p with slots := p.slots - (p.slots &&& m) }
      for u in usesSlots c.layout.slotStride c.slots (blk.body.getD i (.cmt "")) do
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
    let mut cur : Pt := { lv.liveOut.getD b {} with
      temps := (lv.liveOut.getD b {}).temps ||| vs.jumpUses.getD b 0 }
    out := out.set! m cur
    let mut i := m
    while i > 0 do
      i := i - 1
      let ins := blk.body.getD i (.cmt "")
      cur := { cur with temps := cur.temps - (cur.temps &&& vs.killAtOf b i) }
      cur := { cur with temps := cur.temps ||| vs.usesAtOf b i }
      for d in defsSlots c.layout.slotStride c.slots ins do
        let mm := (1 : Nat) <<< d
        cur := { cur with slots := cur.slots - (cur.slots &&& mm) }
      for u in usesSlots c.layout.slotStride c.slots ins do
        cur := { cur with slots := cur.slots ||| ((1 : Nat) <<< u) }
      out := out.set! i cur
    return out

end Midcval
