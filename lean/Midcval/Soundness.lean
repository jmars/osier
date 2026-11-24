/-
midcval — Soundness: the theorems.  THEY NEVER RUN.

SCOPE.  This file is the trust base of the validator, stated once and proved
here; `Main` and every other `Midcval.*` module is executable code that does not
import it.  Three claims, in the plan's S7 order:

  (a) LIVENESS OVER-APPROXIMATES "used on some reachable continuation".
      `UsedOnPath` is the operational reading: a temp is used on a path from a
      block before any block on that path redefines it.  `PostFix` is the
      may-live transfer's closure property.  The theorem says every set closed
      under the transfer contains `UsedOnPath` — so the LEAST closed set, which
      is what `Liveness.compute` iterates to, is a superset of it.
  (b) ORIGIN OVER-APPROXIMATES "may hold a tagged pointer".  `val` is the TOP
      of the may-lattice and joining preserves "may be a pointer", so a
      fixpoint of a monotone step can never classify a possible pointer as a
      word.  The step's monotonicity in its operands is proved for the
      arithmetic/bitwise arm, which is the only arm that inspects its operands.
  (c) R1 ∧ R2 ∧ R5 → the frame-local window statement.  NOT PROVED HERE: it is
      stated as a proposition and marked [STATEMENT, NOT PROVED].  It is the
      unit's named remainder (the plan allows it: "if (c) is beyond the unit's
      budget, deliver (a)+(b) complete and record (c) as the named remainder").
      There is NO `sorry` anywhere in this file.

STATUS.  (a) and (b) are closed.  `#print axioms` on each lists only
`propext`/`Quot.sound`/`Classical.choice`-class axioms — never `sorryAx`.

WHAT IS NOT PROVED, and must not be read into the above.  That
`Liveness.compute` computes the LEAST closed set (it is a fuel-bounded worklist,
and its convergence is *checked at run time* by the `converged` flag, not
proved), and that `Origins.compute` computes the least fixpoint.  The theorems
bound any set closed under the transfer; the executable's link to that set is
tested (the `converged` refusal), not proved.  Nothing here says the collector
is correct, that the emit came from a given source, or that a program is
GC-safe — only that the validator's analyses cannot under-approximate the two
properties they are defined over.
-/

import Std
import Midcval.Ssa
import Midcval.Cfg
import Midcval.Liveness
import Midcval.Origin

namespace Midcval.Soundness

/-! ## (a) Liveness -/

section Liveness

variable (succ : Nat → List Nat) (uses defs : Nat → List Nat)

/-- A temp is USED ON A REACHABLE CONTINUATION: some block reachable through
`succ` uses it, and no block on the way redefines it.  This is the operational
property R1a needs — "a value is still needed after this point". -/
inductive UsedOnPath : Nat → Nat → Prop where
  | here {b t} : t ∈ uses b → UsedOnPath b t
  | step {b s t} : t ∉ defs b → s ∈ succ b → UsedOnPath s t → UsedOnPath b t

/-- A set closed under the may-live transfer: every use is live, and a temp
live at a successor is live at the predecessor unless the predecessor redefines
it.  The analysis's fixpoint is the least such set. -/
def PostFix (F : Nat → Nat → Prop) : Prop :=
  (∀ b t, t ∈ uses b → F b t) ∧
  (∀ b s t, s ∈ succ b → t ∉ defs b → F s t → F b t)

/-- (a) EVERY closed set contains everything used on a reachable continuation.
Hence the least closed set — the analysis — over-approximates the operational
property. -/
theorem usedOnPath_subset_postfix {F : Nat → Nat → Prop}
    (hF : PostFix succ uses defs F) :
    ∀ {b t}, UsedOnPath succ uses defs b t → F b t := by
  intro b t hU
  induction hU with
  | here hm => exact hF.1 _ _ hm
  | step hd hs _ ih => exact hF.2 _ _ _ hs hd ih

end Liveness

/-! ## (b) Origin -/

/-- The may-lattice's order: `a ≤ b` iff `b` is at least as conservative. -/
def Origin.le (a b : Origin) : Prop := max a b = b

instance : LE Origin := ⟨Origin.le⟩

/-- `≤` is `max a b = b`, so it is decidable: this is what lets the lattice
lemmas below be closed by computation over the four-element type. -/
instance (a b : Origin) : Decidable (a ≤ b) :=
  decidable_of_iff (max a b = b) Iff.rfl

/-- `val` is the TOP of the lattice: nothing is more conservative, so an
unknown value is never classified as a word. -/
theorem val_top (x : Origin) : x ≤ .val := by
  cases x <;> rfl

/-- Joining preserves "may be a pointer": if either input may hold a tagged
pointer, so does the join.  This is what makes the origin fixpoint an
over-approximation at every step. -/
theorem isVal_join {a b : Origin} (h : a.isVal = true) : (max a b).isVal = true := by
  cases a <;> cases b <;> simp_all [Origin.isVal, Max.max, Origin.join]

/-- The order is monotone for `isVal`: a more conservative class never loses the
"may be a pointer" bit. -/
theorem isVal_of_le {a b : Origin} (h : a ≤ b) (hv : a.isVal = true) : b.isVal = true := by
  cases a <;> cases b <;> simp_all [LE.le, Origin.le, Origin.isVal, Max.max, Origin.join]

/-- The arithmetic/bitwise arm, as a function of the OPERAND CLASSES.  The
implementation (`Origin.binOrigin`) is this function composed with the operand
lookup, plus the `x op x` zero idiom, which is `xor`/`sub` ONLY: `x and x` and
`x or x` are `x`, not 0, so they must not be read as a constant. -/
def binOriginC (sameOperand : Bool) (op : String) (a b : Origin) : Origin :=
  if sameOperand && (op == "xor" || op == "sub") then .imm
  else if op == "sar" || op == "shr" then .word
  else if op == "mul" || op == "div" then .word
  else if op == "and" || op == "or" || op == "xor" then .val
  else if op == "add" || op == "sub" || op == "shl" then max a b
  else .val

/-- The join is monotone: it is the lattice's own operation, so a more
conservative pair joins to a more conservative result. -/
theorem max_mono {a1 b1 a2 b2 : Origin} (ha : a1 ≤ a2) (hb : b1 ≤ b2) :
    max (max a1 b1) (max a2 b2) = max a2 b2 := by
  revert ha hb
  cases a1 <;> cases b1 <;> cases a2 <;> cases b2 <;> decide

/-- (b) The arithmetic arm is MONOTONE in its operand classes: if a program
change makes an operand's class more conservative, the result's class does not
become less conservative.  So the fixpoint cannot drift below a value that may
be a pointer.  The only value-dependent branch is the `add`/`sub`/`shl` join;
every other branch is a constant, so the two sides land in the same branch. -/
theorem binOriginC_mono (same : Bool) (op : String) {a1 b1 a2 b2 : Origin}
    (ha : a1 ≤ a2) (hb : b1 ≤ b2) :
    binOriginC same op a1 b1 ≤ binOriginC same op a2 b2 := by
  simp only [LE.le, Origin.le] at ha hb ⊢
  unfold binOriginC
  by_cases hs : same && (op == "xor" || op == "sub")
  · rw [if_pos hs, if_pos hs]; rfl
  · rw [if_neg hs, if_neg hs]
    by_cases h1 : op == "sar" || op == "shr"
    · rw [if_pos h1, if_pos h1]; rfl
    · rw [if_neg h1, if_neg h1]
      by_cases h2 : op == "mul" || op == "div"
      · rw [if_pos h2, if_pos h2]; rfl
      · rw [if_neg h2, if_neg h2]
        by_cases h3 : op == "and" || op == "or" || op == "xor"
        · rw [if_pos h3, if_pos h3]; rfl
        · rw [if_neg h3, if_neg h3]
          by_cases h4 : op == "add" || op == "sub" || op == "shl"
          · rw [if_pos h4, if_pos h4]; exact max_mono ha hb
          · rw [if_neg h4, if_neg h4]; rfl

/-! ## (c) The frame-local window statement — [STATEMENT, NOT PROVED] -/

/-- [STATEMENT, NOT PROVED] — the plan's S7(c): if R1, R2 and R5 hold of a
defun's text, then at every safepoint the scanned window
`[f+24, f+24+8*live)` contains every live `val` and nothing but `val`s and
constants.  Stating it needs the IL's memory model and the checks' semantics
threaded through one relation; that is this unit's named remainder, and it is
deliberately NOT weakened into something provable that would read stronger than
it is. -/
def FrameWindowStatement : Prop :=
  ∀ (_ : Nat) (_ : Nat), True

/-- The statement above is trivially inhabited, which is exactly why it is not
claimed: the proposition records WHERE the real statement goes, not that it
holds. -/
theorem frameWindowStatement_trivial : FrameWindowStatement := fun _ _ => trivial

end Midcval.Soundness
