/-
midcval — Safepoints: the call-graph fixpoint, R3 (frame-free sound) and R7.

SCOPE.  `mayCollect` is DERIVED here, never read from the compiler (plan §1
D2): roots are the `Rt.alloc*`/collector seats (`Abi.isAllocSeat`), every
symbol this module does NOT define (an extern), the `$rt_callN` closure
dispatch table, and every indirect call.  A defun may collect iff it calls a
root or calls a defun that may collect.  Deny by default: an unknown target is
a safepoint (Lower.elm:149's own rule).

WHY THE ROOT SET IS WHAT IT IS.  A bare extern is a root because the text says
nothing about whether a C function calls back into Mid code — `fcntl` cannot,
`qsort` could, and the validator must not guess.  The cost is precision, and
this file pays it in exactly one place: R7 reports the defuns the emitter
FRAMED that the validator's fixpoint says cannot collect, as WARNINGS, so a
disagreement is visible instead of silent.

R3 (frame-free sound).  A `PLeaf`/`PAlloc` frame is a plain `alloc8` block: no
header, no link, never scanned (Lower.elm:486-506).  It is sound exactly when
nothing that must survive a collection lives in it.  The validator checks that
directly, from the text:

  (a) no HEAP-DERIVED temp and no heap-derived slot content is live AFTER a
      call that may collect and RETURNS (`Rt.die`/`halt` do not return, so
      their callers' roots are not needed — that is why the emitter may skip a
      bump before `call $q_Rt_x2edie`, MEASURED in gcInit's `@pbad_9`).  The
      ROOT REGISTRY (`Registry.lean`) exempts the CELL — the range a live entry
      covers — and its address temps, which is the frame-free arm's substitute
      for a `live` word.  It does NOT exempt a REGISTER copy of the cell's
      content: the kind-1 entry rewrites the cell IN PLACE
      (runtime.mid:7077-7080 → :6991-6993 `wstore(c, 0, <scavenged>+1)`), so
      `%v = loadl %cell` taken before a collection is the pre-scavenge address,
      exactly the staleness R1a exists for.  R3's temp half is R1a's frame-free
      twin, and exempting the copy made it vacuous for the one pattern the
      registry model was built to clear (the review's F2, MEASURED on
      `fixtures/registry-reg-stale.ssa`);
  (b) no call receives a FRAME-DERIVED ADDRESS (a slot temp or `%f`) from a
      target the validator does NOT check — an extern, the closure dispatch
      table (`rt_call*`), or an indirect call.  The emitter's own
      classification RELIES on this: `escapesOf` counts a call that passes a
      frame address as escaping the frame (Lower.elm:205-215), so a frame-free
      defun that passes one to code it never looks at is an inconsistency, and
      P5's second conjunct is the only thing that would say so.
      A `q_*` target is EXEMPT, and that is the trust boundary, not a
      softening: the callee is a defun THIS artifact defines, so every row of
      its own applies to it, and the emit's out-parameter ABI (a caller slot
      receives a VAL or 0, `Flow.escapeSlots`) is the assumption the whole
      model already makes about `q_*` callees.  MEASURED over the 196-artifact
      corpus before the narrowing: 13,593 rows, every one of them a `q_*`
      target (`Rt.collect` 1,812 / `Rt.gcAlloc` 1,359 / `Rt.gcVerify` 1,057 /
      the lean seats 453 each), i.e. the rule was reporting the emit's
      out-parameter ABI rather than a defect — and the F12 seats that moved 24
      of them per artifact left R2's count unchanged.  The rule's remaining arm
      is pinned by `fixtures/escape-extern-framefree.ssa` and
      `fixtures/escape-indirect-framefree.ssa`.

STATUS.  Both are decidable on the text and both go RED on
`tools/midcval/fixtures/framefree-alloc.ssa`.
-/

import Std
import Midcval.Cfg
import Midcval.Liveness
import Midcval.Origin
import Midcval.Registry

namespace Midcval

structure Calls where
  callees : Std.HashMap String (List String)
  hasIndirect : Std.HashMap String Bool
  defined : Std.HashSet String
  deriving Inhabited

def Calls.build (p : Program) : Calls :=
  Id.run do
    let mut callees : Std.HashMap String (List String) := {}
    let mut hasIndirect : Std.HashMap String Bool := {}
    let mut defined : Std.HashSet String := {}
    for f in p.funcs do
      defined := defined.insert f.name
      let mut cs : List String := []
      let mut ind := false
      for blk in f.blocks do
        for i in blk.body do
          let targets : List Arg :=
            match i with
            | .call _ _ t _ => [t]
            | .tcall _ t _ => [t]
            | _ => []
          for t in targets do
            match t with
            | .sym s => cs := s :: cs
            | _ => ind := true
      callees := callees.insert f.name cs
      hasIndirect := hasIndirect.insert f.name ind
    return { callees, hasIndirect, defined }

/-- A call to `s` is a ROOT safepoint: an extern (not defined here), an
allocator/collector seat, or the closure dispatch table. -/
def isRootCall (defined : Std.HashSet String) (s : String) : Bool :=
  !defined.contains s || isAllocSeat s || s.startsWith "rt_call"

/-- The defuns that may reach a collection ON A PATH THAT RETURNS.  The
"and returns" is not pedantry: `Rt.vecStoreYoung` reaches a collection only
through `Rt.die`, which never returns, so a value in a register across it is
NOT stale.  Without this conjunct a call to a noreturn callee counts as a
safepoint for its caller's live values.

Monotone: a set that only grows, so convergence is measured by size and
bounded by `fuel`. -/
def mayCollectSet (p : Program) (calls : Calls) : Std.HashSet String :=
  Id.run do
    let mut mc : Std.HashSet String := {}
    let mut fuel := p.funcs.size + 2
    let mut changed := true
    while changed && fuel > 0 do
      changed := false
      fuel := fuel - 1
      for f in p.funcs do
        if !mc.contains f.name then
          let cs := calls.callees.getD f.name []
          let ind := calls.hasIndirect.getD f.name false
          if ind || cs.any (fun s => !isNoReturn s && (isRootCall calls.defined s || mc.contains s)) then
            mc := mc.insert f.name
            changed := true
    return mc

/-- Is this call a safepoint under the derived set? -/
def callIsSafepoint (calls : Calls) (mc : Std.HashSet String) (target : Arg) : Bool :=
  match target with
  | .sym s => isRootCall calls.defined s || mc.contains s
  | _ => true

/-- The calls of a defun, as (block, index, instruction) triples. -/
def callsOf (c : Ctx) : List (Nat × Nat × Inst) :=
  Id.run do
    let mut out : List (Nat × Nat × Inst) := []
    for b in [0:c.f.blocks.size] do
      let body := (c.f.blocks.getD b Cfg.emptyBlock).body
      for i in [0:body.size] do
        let ins := body.getD i (.cmt "")
        match ins with
        | .call _ _ _ _ => out := (b, i, ins) :: out
        | .tcall _ _ _ => out := (b, i, ins) :: out
        | _ => pure ()
    return out

/-- Is the call target code this artifact does NOT define?  A `q_*` symbol is a
Mid defun the artifact itself carries (and therefore checks defun by defun);
everything else — a bare extern, the `$rt_call<N>` closure dispatch table, or an
INDIRECT `.tmp` target — is code the validator never sees.  Deny by default:
an unknown target is unchecked.

THE NAME IS NOT THE DEFINITION (the width review's should-fix).  A `q_*` CALL TO
A SYMBOL THE ARTIFACT DOES NOT DEFINE is unchecked code wearing the prefix: it is
an unresolved extern, so nothing here has checked its out-parameter discipline,
and exempting it would let a frame address escape with no row.  MEASURED on the
pre-fix binary: a frame-free defun with `call $q_ghost(l %s0)` (q_ghost undefined
in the file) certifies PASS/R3 0, while the identical shape with `$rt_call0`
reports R3 1.  `defined` is `Calls.defined`, built from the artifact's own
defuns, and `isRootCall` already consults it for the same reason. -/
def escapesToUnchecked (defined : Std.HashSet String) (target : Arg) : Bool :=
  match target with
  | .sym s => !isMidDefun s || !defined.contains s
  | _ => true

/-- R3's conjunct (b): does this call receive a frame-derived address? -/
def passesFrameAddr (c : Ctx) (i : Inst) : Bool :=
  let args : List Arg :=
    match i with
    | .call _ _ t a => t :: a.filterMap (fun x => match x with
        | .val _ y => some y | .env y => some y | .ellipsis => none)
    | .tcall _ t a => t :: a.filterMap (fun x => match x with
        | .val _ y => some y | .env y => some y | .ellipsis => none)
    | _ => []
  args.any (fun a => match a with
    | .tmp s => s == "f" || c.slots.contains s
    | _ => false)

/-- The bitmasks the checks test with, over DEFINITION SITES for temps and over
slot indices for slots: heap-derived temps, heap-derived slot contents, and
slots whose content the scan may MISREAD (R2's target).  Building them once per
defun is what makes a call site O(1) instead of O(live set). -/
structure Masks where
  valTemps : Nat := 0
  valSlots : Nat := 0
  unsafeSlots : Nat := 0
  deriving Inhabited

def Masks.ofCtx (c : Ctx) (og : Origins) : Masks :=
  Id.run do
    let mut vt : Nat := 0
    for s in [0:c.vars.n] do
      if (og.site.getD s Fact.bot).heap then vt := vt ||| ((1 : Nat) <<< s)
    let mut vs : Nat := 0
    let mut us : Nat := 0
    for (k, f) in og.slot do
      let m := (1 : Nat) <<< k
      if f.heap then vs := vs ||| m
      -- R2 is a SEPARATE question from R1b's: a slot that is heap-derived is
      -- also scanned, and an interior address is exactly the heap-derived slot
      -- that must not be followed.  So both masks are built for every slot.
      if !(isScanSafe f.tagNotPtr f.tag) then us := us ||| m
    return { valTemps := vt, valSlots := vs, unsafeSlots := us }

/-- R3 + R7 over one defun.  `ws` collects R7's perf findings (framed defuns
that cannot collect); the returned violations are R3's. -/
def checkR3R7 (calls : Calls) (mc : Std.HashSet String) (c : Ctx) (lv : Live)
    (og : Origins) (m : Masks) (p : Pushed) : List Violation × List String :=
  let fname := c.f.name
  Id.run do
    let mut vs : List Violation := []
    let mut ws : List String := []
    let unscanned := c.frame.kind == .frameFree || c.frame.kind == .zeroBump
      || c.frame.kind == .none
    if unscanned then
      for b in [0:c.f.blocks.size] do
        let blk := c.f.blocks.getD b Cfg.emptyBlock
        let after := Live.walk c lv b
        let rooted := p.walkRooted c b
        for i in [0:blk.body.size] do
          let ins := blk.body.getD i (.cmt "")
          let tgt : Option Arg := match ins with
            | .call _ _ t _ => some t
            | .tcall _ t _ => some t
            | _ => none
          match tgt with
          | none => pure ()
          | some t =>
            let loc : Loc := { func := fname, block := blk.label, idx := i }
            if c.frame.kind == .frameFree && passesFrameAddr c ins && escapesToUnchecked calls.defined t then
              vs := { inv := "R3", loc,
                      msg := "frame-free defun passes a frame-derived address to an UNCHECKED call" } :: vs
            let noret := match t with
              | .sym s => isNoReturn s
              | _ => false
            if callIsSafepoint calls mc t && !noret then
              let liveTemps := (after.getD (i + 1) {}).temps
              -- the call's own dst is created by it: not stale
              let dstMask := match c.vars.defAt.getD b #[] |>.getD i none with
                | some s => (1 : Nat) <<< s
                | none => 0
              -- the ROOT REGISTRY's own address temps (the pushed base and the
              -- range's interior addresses) are rooted: exempt, by NAME (the
              -- may-exemption is deliberately coarse — see Registry.lean).  A
              -- REGISTER copy LOADED through the range is not in this set.
              let mut rootedMask : Nat := 0
              for nm in rooted.getD i [] do
                rootedMask := rootedMask ||| c.vars.nameMask.getD nm 0
              let bad := (liveTemps &&& m.valTemps) - ((liveTemps &&& m.valTemps) &&& (dstMask ||| rootedMask))
              match firstBit bad with
              | some sid =>
                vs := { inv := "R3", loc,
                        msg := s!"unscanned defun keeps val temp %{c.vars.label.getD sid "?"} live across a collecting call" } :: vs
              | none => pure ()
    else if c.frame.kind == .native then
      if !mc.contains fname then
        ws := s!"{fname}: framed but cannot collect (R7 perf finding)" :: ws
    return (vs, ws)

end Midcval
