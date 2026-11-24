/-
midcval — Cfg: the per-defun context and the instruction-level facts every
check reads.

SCOPE.  Block successors, the slot-temp table, and the uses/defs of one
instruction (temps and slot contents).  This is the shared vocabulary of
`Liveness`, `Origin`, `Checks` and `Safepoints`; no invariant lives here.

STATUS.  Successors are `Il.elm`'s five jumps (Il.elm:166-171): `jmp` one
successor, `jnz` two, `ret`/`hlt` none, `Fallthrough` the next block in
emission order.  DOMINANCE IS NOT COMPUTED: R6 (enter/leave balance) is not one
of this unit's steps (the brief's S3/S4 name R1/R2/R5/R3/R7), and no other
check needs a dominator set — a dominance computation with no consumer would be
dead code.  It is R6's input when R6 lands.

SLOT TEMPS.  `%s<k> =l add %f, 8*k` and the struct-field chain
`%s<k>_<j> =l add %s<k>, 8*j` both name a SLOT ADDRESS; `slotTempsOf` reads the
pair out of the DEFINING instruction rather than out of the name, so a temp
that merely looks like a slot (`%s9` defined some other way) is not treated as
one.  `Abi.slotIndexOf` (the name form) is used only by R5's
"referenced but never defined" arm.
-/

import Std
import Midcval.Ssa

namespace Midcval

/-- One violated invariant, with the locator the plan's S5 requires: the defun,
the block, the instruction index, and a message naming the temp/slot/constant. -/
structure Violation where
  inv : String
  loc : Loc
  msg : String
  deriving Repr, Inhabited

def Violation.render (v : Violation) : String :=
  s!"{v.inv} {v.loc.render}: {v.msg}"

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

/-- The slot address a temp names, if its DEFINING instruction is a slot chain. -/
def slotTempsOf (f : Func) : Std.HashMap String (Nat × Nat) :=
  Id.run do
    let mut m : Std.HashMap String (Nat × Nat) := {}
    for b in f.blocks do
      for i in b.body do
        match i with
        | .bin (some d) "l" "add" (.tmp base) (.con n) =>
          if n >= 0 && n % 8 == 0 && d != base then
            if base == "f" then
              m := m.insert d (n.toNat / 8, 0)
            else
              match m.get? base with
              | some (k, j) => m := m.insert d (k + j + n.toNat / 8, 0)
              | none => pure ()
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

/-- The slot a temp's ADDRESS names, if it names one. -/
def slotOf (slots : Std.HashMap String (Nat × Nat)) (a : Arg) : Option Nat :=
  match a with
  | .tmp t => match slots.get? t with
    | some p => some (p.1 + p.2)
    | none => none
  | _ => none

/-- The `n` slots a slot-addressed `blit` covers. -/
def slotSpan (slots : Std.HashMap String (Nat × Nat)) (a : Arg) (n : Nat) : List Nat :=
  match slotOf slots a with
  | some s => (List.range (max 1 n)).map (fun w => s + w)
  | none => []

def callArgSlot (slots : Std.HashMap String (Nat × Nat)) : CallArg → Option Nat
  | .val _ a => slotOf slots a
  | .env a => slotOf slots a
  | .ellipsis => none

/-- The slots whose CONTENT an instruction reads. -/
def usesSlots (slots : Std.HashMap String (Nat × Nat)) (i : Inst) : List Nat :=
  match i with
  | .load _ _ _ a => (slotOf slots a).toList
  | .blit src _ n => slotSpan slots src (n.toNat / 8)
  | .call _ _ _ args => args.filterMap (callArgSlot slots)
  | .tcall _ _ args => args.filterMap (callArgSlot slots)
  | _ => []

/-- The slots whose CONTENT an instruction writes. -/
def defsSlots (slots : Std.HashMap String (Nat × Nat)) (i : Inst) : List Nat :=
  match i with
  | .store _ _ addr => (slotOf slots addr).toList
  | .blit _ dst n => slotSpan slots dst (n.toNat / 8)
  | _ => []

/-- A dense numbering of a defun's temps, so a live set can be a Nat BITMASK
instead of a persistent hash set.  This is a performance decision with a
correctness payoff: `Std.HashSet.insert` on a set with more than one owner
copies the whole table, which made the analyses O(instructions x live-set) —
30 s on a 2 MB artifact.  A Nat bitmask is a value: union is `|||`, erase is
`a - (a &&& mask)`, and membership is one `&&&`. -/
structure Vars where
  id : Std.HashMap String Nat
  mask : Array Nat
  name : Array String
  deriving Inhabited

def Vars.ofFunc (f : Func) : Vars :=
  Id.run do
    let mut id : Std.HashMap String Nat := {}
    let mut mask : Array Nat := #[]
    let mut name : Array String := #[]
    let mut ts : Array String := #[]
    for blk in f.blocks do
      for i in blk.body do
        for t in usesTemps i do ts := ts.push t
        for t in defsTemps i do ts := ts.push t
      for t in usesOfJump blk.jump do ts := ts.push t
    for p in f.params do ts := ts.push p.2
    if f.hasEnv then ts := ts.push "env"
    for t in frameTemps do ts := ts.push t
    for t in ts do
      if !id.contains t then
        id := id.insert t mask.size
        mask := mask.push (1 <<< mask.size)
        name := name.push t
    { id, mask, name }

/-- Everything a check needs about one defun. -/
structure Ctx where
  f : Func
  frame : Frame
  slots : Std.HashMap String (Nat × Nat)
  cfg : Cfg
  vars : Vars
  deriving Inhabited

def Ctx.ofFunc (f : Func) : Except String Ctx := do
  let frame ← classify f
  let cfg ← Cfg.build f
  pure { f := f, frame := frame, slots := slotTempsOf f, cfg := cfg, vars := Vars.ofFunc f }

end Midcval
