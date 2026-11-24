/-
midcval — Origin: the value-origin lattice, computed from the text.

SCOPE.  A forward MAY analysis per defun: `temp ↦ Origin` and `slot ↦ Origin`,
where the join is `Abi.Origin.join` and the default for anything unknown is
`val` (deny by default, plan §1 D4 / Lower.elm:149).  The rules:

  `call $q_*` / `$rt_call*`        → val   (a Mid defun's `l` may be a pointer)
  `call <extern>`                  → `Abi.externOrigin` (libc → word/rawptr)
  arithmetic / bitwise / shift     → word
  compare / convert (unary)        → word
  `loadl %s<k>`                    → that SLOT's class (the fixpoint)
  `loadl <other>`                  → val   (an object's payload may be a pointer)
  `loadw`/`loadub`/…/`loadd`       → word
  `%f`,`%lp`,`%fg`,…,`alloc8`,
   `add %f, 8k`, `add %s<k>, 8j`   → rawptr
  the literal `0` (and any constant) → imm

STATUS.  The lattice has height 3, so the fixpoint reaches a least fixed point
in at most a few passes; the loop is bounded and reports `converged = false` if
the bound is hit, which the caller turns into `exit 2`.  This OVER-approximates
`val` (sound for rooting) and may report a raw-word result of a `q_Rt_*` defun
as `val` — the plan's D4 imprecision, MEASURED by the run and reported, not
fixed here (plan §8 Q1).
-/

import Std
import Midcval.Cfg

namespace Midcval

structure Origins where
  temp : Std.HashMap String Origin
  slot : Std.HashMap Nat Origin
  converged : Bool
  deriving Inhabited

/-- The origin an argument has under the current maps. -/
def originOfArg (t : Std.HashMap String Origin) (a : Arg) : Origin :=
  match a with
  | .con _ => .imm
  | .sym _ => .rawptr
  | .tmp s =>
    match t.get? s with
    | some o => o
    | none => if frameTemps.contains s then .rawptr else .val

/-- The origin a `call`/`tcall` result has, by callee. -/
def originOfCall (target : Arg) : Origin :=
  match target with
  | .sym s => externOrigin s
  | _ => .val

/-- The origin of an arithmetic/bitwise result.  THIS IS THE SUBTLE RULE.

A computed `l` is NOT automatically a word: the emitter BUILDS tagged pointers
with these very instructions (MEASURED: `%t6 =l or %t5, 1` stores a tag-1
pointer into the result slot; `%t5 =l and %t1, -8` is a heap payload address).
So:

  `add`/`sub`/`shl`   → the JOIN of the operands.  Pointer arithmetic on a
                        static address (`%t22 =l add %t21, 88` where
                        `%t21 =l loadl $rt_glob`) stays `rawptr`; adding two
                        Values stays `val`.
  `sar`/`shr`         → word  (a fixnum decode: `sar %t, 3`)
  `mul`/`div`         → word
  `and`/`or`/`xor`    → val   (a tag being OR'd in, or a payload mask)
-/
def binOrigin (t : Std.HashMap String Origin) (op : String) (a b : Arg) : Origin :=
  -- `x - x` / `x xor x` is the emit's ZERO IDIOM (MEASURED: `%t9 =w xor %t1,
  -- %t1` then `extsw` then a store into a slot): the result is the constant 0,
  -- which the scan reads as "no payload".
  --
  -- ONLY xor/sub.  `x and x` and `x or x` are `x`, NOT 0, so treating them as
  -- the zero idiom would classify a live Value as `.imm` — scan-SAFE and
  -- non-val, an UNDER-approximation that silences R1a/R1b/R2 for it.  MEASURED
  -- on the seed: 20,013 self-`xor` (`=w`, where the rule is correct), 46
  -- self-`or` (`%t5 =w or %t2, %t2` over a `ceqw` result — a bool
  -- normalization, where it is NOT 0), 0 self-`and`.  Those 46 now fall to the
  -- `and`/`or` arm below (`.val`, the deny-by-default side).
  if a == b && (op == "xor" || op == "sub") then .imm
  else
    match op with
    | "sar" | "shr" => .word
    | "mul" | "div" => .word
    | "and" | "or" | "xor" => .val
    | "add" | "sub" | "shl" => max (originOfArg t a) (originOfArg t b)
    | _ => .val

/-- The temp an instruction defines, with its origin. -/
def originOfDef (c : Ctx) (t : Std.HashMap String Origin) (s : Std.HashMap Nat Origin)
    (i : Inst) : Option (String × Origin) :=
  match i with
  | .bin (some d) _ op a b =>
    if c.slots.contains d then some (d, .rawptr)
    else if frameTemps.contains d then some (d, .rawptr)
    else some (d, binOrigin t op a b)
  | .cmp (some d) _ _ _ _ => some (d, .word)
  | .unary (some d) _ _ a =>
    if frameTemps.contains d then some (d, .rawptr)
    else if (originOfArg t a) == .imm then some (d, .imm)
    else some (d, .word)
  | .load (some d) _ op a =>
    if frameTemps.contains d then some (d, .rawptr)
    else if op == "loadl" then
      match slotOf c.slots a with
      | some k => some (d, s.getD k .val)
      | none =>
        -- `loadl $rt_glob` is the globals BLOCK's address: static, never moves.
        match a with
        | .sym _ => some (d, .rawptr)
        | .tmp x => if frameTemps.contains x then some (d, .rawptr) else some (d, .val)
        | _ => some (d, .val)
    else some (d, .word)
  | .alloc d _ => some (d, .rawptr)
  | .call (some d) _ target _ =>
    if frameTemps.contains d then some (d, .rawptr) else some (d, originOfCall target)
  | _ => none

/-- The slot writes an instruction performs, with the value's origin. -/
def originOfStores (c : Ctx) (t : Std.HashMap String Origin) (s : Std.HashMap Nat Origin)
    (i : Inst) : List (Nat × Origin) :=
  match i with
  | .store _ v addr => (slotOf c.slots addr).map (fun k => (k, originOfArg t v)) |>.toList
  | .blit src dst n =>
    -- `blit %s<k>, %s<j>, 8` copies slot k's CONTENT into slot j, so the class
    -- written is the SOURCE SLOT's, not the source address temp's.
    let o := match slotOf c.slots src with
      | some k => s.getD k .val
      | none => originOfArg t src
    (slotSpan c.slots dst (n.toNat / 8)).map (fun k => (k, o))
  | _ => []

/-- The fixpoint.  `passes` bounds it: the lattice is 3 tall and each pass
propagates one step, so 8 passes cannot be reached by a convergent program. -/
def Origins.compute (c : Ctx) : Origins :=
  Id.run do
    let mut t : Std.HashMap String Origin := {}
    for s in frameTemps do t := t.insert s .rawptr
    let mut s : Std.HashMap Nat Origin := {}
    let mut converged := true
    let mut pass := 0
    let mut changed := true
    while changed && pass < 8 do
      changed := false
      pass := pass + 1
      for blk in c.f.blocks do
        for i in blk.body do
          match originOfDef c t s i with
          | some (d, o) =>
            let old := t.getD d .imm
            let new := max old o
            if new != old then
              t := t.insert d new
              changed := true
          | none => pure ()
          for (k, o) in originOfStores c t s i do
            let old := s.getD k .imm
            let new := max old o
            if new != old then
              s := s.insert k new
              changed := true
    if changed then converged := false
    return { temp := t, slot := s, converged := converged }

end Midcval
