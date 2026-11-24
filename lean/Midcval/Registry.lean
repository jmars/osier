/-
midcval — Registry: the ROOT REGISTRY model (plan §2 D3), R3's exemption.

SCOPE.  `runtime.mid:8814-8888` gives the registry three verbs and two shapes:

    Rt.rootPush(kind, slot, np)        kind 0 = a POINTER cell, 1 = a by-value
                                       Value cell, 2 = N by-value Values at
                                       base with the LIVE COUNT at `np`
    Rt.rootPushPtr(slot)               = rootPush(0, slot, 0)
    Rt.rootPushValue(slot)             = rootPush(1, slot, 0)
    Rt.rootPushValueArray(base, np)    = rootPush(2, base, np)
    Rt.rootPop()                       depth - 1
    Rt.rootPopTo(wm)                   depth := wm

and the walker (`Rt.gcMarkRoots`, runtime.mid:7280-7329) reads the entry by kind
and scans the cell / the array.  An entry therefore ROOTS a slot or a block for
as long as it is live, which is exactly what a frame-free defun needs and cannot
get from a `live` word.

THE MODEL (deliberately COARSE, v1).  A per-defun forward MAY dataflow over a
set of RANGES: a push GENs `(base temp, length)`, `rootPop`/`rootPopTo` KILL the
whole set.  The kills are coarse on purpose — `rootPopTo(wm)` truncates to a
depth the text does not track, so "all of them" is the sound direction for a
MAY-over-roots question?  No: killing too much makes R3 fire MORE, which is the
safe direction for a checker that must not go vacuous, and the reverse
(keeping a popped range alive forever) is the failure `registry-popped.ssa`
guards.  A join UNIONS, so a push on one path counts on all of them.

WHAT IS EXEMPT — THE CELL, NOT A REGISTER COPY.  At a safepoint, the temps
exempt from R3 are the RANGE's own ADDRESS temps: the pushed base (`%cell`,
`%t246`) and an address derived from it (`%d = add %cell, 8*k`).  Those are the
words the entry roots, and they are raw addresses, not Values.  A temp that
LOADS THROUGH the range (`%v = loadl %cell`) is NOT exempt and must not be: a
kind-1 entry makes the collector rewrite the CELL in place
(runtime.mid:7077-7080 `kind==1 -> gcScavValue(slot)` → :6991-6993
`wstore(c, 0, <scavenged>+1)`), so the register copy taken before the collection
holds the PRE-scavenge address and is stale — the same staleness R1a names for
framed defuns (Checks.lean:12-16, "the collector updates the SLOT, not the
register").  The frame's `live` word is the analogy that decides it: it exempts
SLOTS (R1b), never registers (R1a stays).  Exempting the register copy made R3
vacuous for the one pattern the registry model was built to clear — MEASURED by
the review on `fixtures/registry-reg-stale.ssa`, which now fires.

The exemption is still COARSE in the other direction (it may exempt a name's
other sites), which only ever ADDS exemptions; nothing here exempts a register.

Everything else still fires.

NOT MODELLED, named: the registry's DEPTH (a push's own entry is only live until
its matching pop, and `rootPopTo` truncates to a frame watermark the model does
not track), the apply arms' staging blocks past their `live` count, and the
`Rt.apply-tail` `np` pointer (a length read through an address, so a range's
length is `0` = unbounded here).  R4 (unit 2's own "no interference" invariant)
is a different unit; this file answers only "is a live Value rooted?".
-/

import Std
import Midcval.Cfg
import Midcval.Origin

namespace Midcval

/-- A live registry entry: the base temp whose address was pushed, and the number
of words the entry covers (`0` = the text does not say). -/
structure Range where
  base : String
  len : Nat
  deriving Repr, Inhabited, BEq

/-- The defun's registry facts. -/
structure Pushed where
  /-- Block → the ranges MAY-live at its entry. -/
  pushedIn : Array (List Range)
  /-- Block → the ranges MAY-live at its exit (what its successors join). -/
  pushedOut : Array (List Range)
  /-- `%d = base + 8*k` → (base, k): the address chain a load goes through. -/
  derived : Std.HashMap String (String × Nat)
  converged : Bool
  deriving Inhabited

/-- The demangled key of a called symbol, without the `q_` prefix. -/
def callKey (sym : String) : String :=
  demangle (if sym.startsWith "q_" then (sym.drop 2).toString else sym)

/-- The range a call GENs, if it is a registry push.  `rootPushPtr`/`rootPush`
root an address cell (one word); `rootPushValue` roots one Value cell;
`rootPushValueArray` roots a block the text gives no length for. -/
def pushRangeOf (i : Inst) : Option Range :=
  match i with
  | .call (some _) _ (.sym s) args =>
    let k := callKey s
    let firstTmp : Option String :=
      (args.filterMap (fun a => match a with
        | .val _ (.tmp t) => some t
        | .env (.tmp t) => some t
        | _ => none)).head?
    if k.startsWith "Rt.rootPush" then
      match firstTmp with
      | some t =>
        if k == "Rt.rootPushValue" then some { base := t, len := 1 }
        else if k == "Rt.rootPushPtr" then some { base := t, len := 1 }
        else some { base := t, len := 0 }
      | none => none
    else none
  | _ => none

/-- Is this call a registry pop (any of `rootPop`/`rootPopTo`)? -/
def isPopCall (i : Inst) : Bool :=
  match i with
  | .call _ _ (.sym s) _ => (callKey s).startsWith "Rt.rootPop"
  | _ => false

/-- The address chains of a defun: `%d =l add %base, 8*k` (k ≥ 0) records
(base, k), transitively through another chain temp. -/
def derivedOf (f : Func) : Std.HashMap String (String × Nat) :=
  Id.run do
    let mut m : Std.HashMap String (String × Nat) := {}
    for _ in [0:3] do
      for b in f.blocks do
        for i in b.body do
          match i with
          | .bin (some d) _ "add" (.tmp a) (.con n) =>
            if n >= 0 && n % 8 == 0 && d != a then
              match m.get? a with
              | some (base, k) => m := m.insert d (base, k + n.toNat / 8)
              | none => if !m.contains d then m := m.insert d (a, n.toNat / 8)
          | _ => pure ()
    return m

/-- Add a range to a may-set unless an equal one is already there. -/
def addRange (rs : List Range) (r : Range) : List Range :=
  if rs.contains r then rs else r :: rs

/-- The forward fixpoint of the range set.  Union at joins, clear on a pop. -/
def Pushed.compute (c : Ctx) : Pushed :=
  Id.run do
    let n := c.f.blocks.size
    let derived := derivedOf c.f
    let mut pushedIn : Array (List Range) := Array.replicate n []
    let mut pushedOut : Array (List Range) := Array.replicate n []
    let mut fuel := 4 * n + 16
    let mut changed := true
    while changed && fuel > 0 do
      changed := false
      fuel := fuel - 1
      for b in [0:n] do
        let mut entry : List Range := []
        for p in (c.cfg.preds.getD b #[]) do
          if p < n then
            for r in (pushedOut.getD p []) do entry := addRange entry r
        let blk := c.f.blocks.getD b Cfg.emptyBlock
        let mut cur := entry
        for i in blk.body do
          if isPopCall i then cur := []
          else
            match pushRangeOf i with
            | some r => cur := addRange cur r
            | none => pure ()
        if !(cur == pushedOut.getD b []) || !(entry == pushedIn.getD b []) then
          pushedIn := pushedIn.set! b entry
          pushedOut := pushedOut.set! b cur
          changed := true
    return { pushedIn, pushedOut, derived, converged := !changed }

/-- Is `t` rooted under `rs`, following one address-chain step? -/
def rootedTemp (p : Pushed) (rs : List Range) (t : String) : Bool :=
  if rs.any (fun r => r.base == t) then true
  else
    match p.derived.get? t with
    | some (base, _) => rs.any (fun r => r.base == base)
    | none => false

/-- The rooted temp NAMES at each instruction of one block, computed by walking
the block from its may-live entry.  Entry `i` is the set AFTER instruction `i`,
which is the state a check at instruction `i` needs.

ONLY THE RANGE'S OWN ADDRESS TEMPS ARE ROOTED — the pushed base and an address
derived from it.  The set does NOT propagate through a definition: `%v = loadl
%cell` is a REGISTER COPY of the cell's content, and the entry rewrites the cell
in place, so the copy goes stale across the collection (see the file header). -/
def Pushed.walkRooted (c : Ctx) (p : Pushed) (b : Nat) : Array (List String) :=
  Id.run do
    let blk := c.f.blocks.getD b Cfg.emptyBlock
    let mut rs := p.pushedIn.getD b []
    let mut names : List String := []
    let mut out : Array (List String) := #[]
    for i in blk.body do
      if isPopCall i then
        rs := []
        names := []
      else
        match pushRangeOf i with
        | some r => rs := addRange rs r
        | none => pure ()
      -- a definition that IS a live range's base, or an address inside one
      for d in defsTemps i do
        if !names.contains d && rootedTemp p rs d then names := d :: names
      out := out.push names
    return out

end Midcval
