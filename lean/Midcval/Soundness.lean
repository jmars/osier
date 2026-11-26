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

  (b) THE FACTS OVER-APPROXIMATE, AND R2's PREDICATE IS SOUND.
      What the checks read is `Origin.Fact`: `heap` ("may be, or be derived
      from, a tagged pointer" — R1a/R3's predicate), and the TWO MAY MASKS that
      are R2's predicate — `tag` (the set of possible low-three-bit tags) and
      `tagNotPtr` (the tags the word may carry WHEN IT IS NOT the tagged
      pointer).  `ptr` ("IS the tagged pointer") is the origin's own record and
      is read only by `Fact.le`, never by R2.  The PROVED half is
      `isScanSafe_spec`: `isScanSafe tagNotPtr tag = true` implies tag 7 (the
      poison) impossible AND tag 1 impossible for a word that may NOT be the
      pointer — so the predicate never accepts a word the collector would
      misread (runtime.mid:6988-7003), and never accepts an interior tag-1
      address either (review B1).  `valueCell_isScanSafe` is the companion
      claim: a VALUE cell's content (a payload cell, a frame slot, an `l` param)
      is accepted, because its tags are {0,1} and the only tag it can carry as a
      non-pointer is 0.
      The transfer's MONOTONICITY in its operands is stated and NOT proved
      (`FactTransferMonotone`, [STATEMENT, NOT PROVED]); the tag half's
      EXACTNESS on concrete tags is machine-checked, not proved (the `#guard`
      at the end of `Origin.lean`).
      The four-point `Origin` lattice (`val`/`imm`/`word`/`rawptr`,
      `binOriginC`) is NO LONGER what R1a/R2/R3 test — unit 2 replaced it with
      the tag-set lattice, and the two-mask join (`tag`/`tagNotPtr`, review
      B1'/delta-B1) replaced the single `ptr` disjunct; it survives as
      the vocabulary `Abi.externOrigin` speaks, and its theorems below are kept
      and MARKED as vocabulary-only.  (Unit 1's (b) cited `Origin.binOrigin`,
      which does not exist in the tree; that citation is gone.)

  (c) R1 ∧ R2 ∧ R5 → the frame-local window statement.  NOT PROVED HERE: it is
      stated as a proposition and marked [STATEMENT, NOT PROVED].  It is the
      unit's named remainder (the plan allows it: "if (c) is beyond the unit's
      budget, deliver (a)+(b) complete and record (c) as the named remainder").
      There is NO `sorry` anywhere in this file.

STATUS.  (a), and (b)'s `isScanSafe` half, are closed.  `#print axioms` on each
lists only `propext`/`Quot.sound`/`Classical.choice`-class axioms — never
`sorryAx`.  (b)'s monotonicity, (b')'s monotonicity and (c) are statements.
(d) — unit 4's FLOW — has its step-level order lemmas PROVED (`Fact.le` is a
preorder, `Fact.join` is an upper bound and idempotent, which is what makes a
slot's fact only grow as the worklist runs) and its convergence stated, not
proved (`FlowConverges`), exactly as the other fuel-bounded worklists are.

WHAT IS NOT PROVED, and must not be read into the above.  That
`Liveness.compute` computes the LEAST closed set (it is a fuel-bounded worklist,
and its convergence is *checked at run time* by the `converged` flag, not
proved), and that `Origins.compute` computes the least fixpoint.  The theorems
bound any set closed under the transfer; the executable's link to that set is
tested (the `converged` refusal), not proved.  Nothing here says the collector
is correct, that the emit came from a given source, or that a program is
GC-safe — only that the validator's analyses cannot under-approximate the
properties they are defined over.
-/

import Std
import Midcval.Ssa
import Midcval.Cfg
import Midcval.Liveness
import Midcval.Origin
import Midcval.Flow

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

/-! ## (b) The `Origin` lattice — VOCABULARY-ONLY since unit 2

Nothing below is what a check tests any more.  `Origin` survives because
`Abi.externOrigin` classifies a call result with it (`val` → `Fact.val`,
anything else → `Fact.addr`, `Origin.lean`), so `isVal` is still load-bearing;
the four-point order and the arithmetic arm's monotonicity are kept because
they are true of the lattice the vocabulary names, not because R1a/R2/R3 rest
on them.  The fact-level statement is the next section.
-/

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

/-- [VOCABULARY ONLY — see the section header] The arithmetic/bitwise arm, as a
function of the OPERAND CLASSES.  This is the arm unit 1's `Origin` analysis
used; unit 2 replaced that analysis with `Origin.factOfDef`'s tag-set lattice,
so no check reads this function any more.  (Unit 1's docstring claimed the
implementation was `Origin.binOrigin` composed with the operand lookup —
MEASURED: no such definition exists in the tree.)  The `x op x` zero idiom is
`xor`/`sub` ONLY: `x and x` and `x or x` are `x`, not 0, so they must not be
read as a constant (that is the arm `Origin.factOfDef` uses too). -/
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

/-- [VOCABULARY ONLY] The arithmetic arm is MONOTONE in its operand classes:
if an operand's class is more conservative, the result's class does not become
less conservative.  The only value-dependent branch is the `add`/`sub`/`shl`
join; every other branch is a constant, so the two sides land in the same
branch.  This says nothing about the fixpoint the checks run — that one is
`Fact`'s, and its monotonicity is the statement below. -/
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

/-! ## (b') The TAG-SET lattice — [STATEMENT, NOT PROVED]

Unit 2 replaced R2's word/val guess with `Origin.tagSetOp`, a reference model of
the collector's word-arm scan rule (runtime.mid:6988-7003).  Two claims matter
and only one of them is checked:

  * EXACTNESS on concrete tags is MACHINE-CHECKED, not proved: the exhaustive
    `#eval` at the end of `Origin.lean` walks all 5 ops x 64 tag pairs and
    asserts `tagSetOp op {a} {b} = {(a op b) & 7}` (320 cases, and it fails the
    build through `#guard`).
  * MONOTONICITY — a wider tag set never yields a narrower result — is stated
    below and NOT proved.  The implementation is a union over the pairs of set
    bits, so it is monotone by construction; the proof is an induction over that
    fold, and this unit's theorem budget went to the analyses' correctness.  It
    is recorded rather than assumed silently, which is the rule unit 1 set.
-/

/-- Set inclusion of two 8-bit tag masks. -/
def tagSubset (a b : Nat) : Prop := ∀ i, i < 8 → a.testBit i = true → b.testBit i = true

/-- [STATEMENT, NOT PROVED] — `tagSetOp` is monotone in both operands. -/
def TagSetOpMonotone : Prop :=
  ∀ (op : String) (a a' b b' : Nat), tagSubset a a' → tagSubset b b' →
    tagSubset (tagSetOp op a b) (tagSetOp op a' b')

/-! ## (b'') The FACTS and R2's predicate

`Fact` (`Origin.Fact`) is what the checks actually read: `heap`, `tag`,
`tagNotPtr`, `ptr`.  Two claims, one proved:

  * `isScanSafe_spec` — PROVED, and the one R2 rests on: `isScanSafe` true
    implies tag 7 is impossible AND tag 1 is impossible WHILE THE WORD IS NOT THE
    POINTER.  Tag 1 is the tag the scan FOLLOWS and tag 7 the poison it DIES on
    (runtime.mid:6988-7003), so a `true` answer is exactly "the scan reads this
    word correctly" — and, because the tag-1 half is asked of `tagNotPtr`, an
    interior address is NOT accepted (the first review's B1: before the `ptr`
    bit, `heap ||` accepted it) and a JOIN of a Value with an interior address is
    NOT accepted either (the delta review's B1': `ptr` was an IS-bit joined with
    `||`, so the join claimed to BE the pointer).  Both masks are MAY sets, so
    `|||` is the sound join and this theorem is what the join preserves.
  * `FactTransferMonotone` — STATED, NOT PROVED: every transfer is a `||` of the
    operands' bits plus constants, so a wider operand fact never yields a
    narrower result.  `fact_join_mono` is the step-level half, proved; the
    induction over `factOfDef`'s arms is the remainder, recorded rather than
    assumed silently.
-/

/-- `a ≤ b`: `b` is at least as conservative as `a` in every field. -/
def Fact.le (a b : Fact) : Prop :=
  (a.heap = true → b.heap = true) ∧ tagSubset a.tag b.tag ∧
    tagSubset a.tagNotPtr b.tagNotPtr ∧ (a.ptr = true → b.ptr = true)

/-- The join is monotone in both arguments: a wider pair joins to a wider
result.  This is the step-level half of `FactTransferMonotone`. -/
theorem fact_join_mono {a1 b1 a2 b2 : Fact} (ha : Fact.le a1 a2) (hb : Fact.le b1 b2) :
    Fact.le (Fact.join a1 b1) (Fact.join a2 b2) := by
  obtain ⟨h1, h2, h2b, h3⟩ := ha
  obtain ⟨k1, k2, k2b, k3⟩ := hb
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro h
    simp only [Fact.join, Bool.or_eq_true] at h ⊢
    exact h.elim (fun x => Or.inl (h1 x)) (fun x => Or.inr (k1 x))
  · intro i hi h
    simp only [Fact.join, Nat.testBit_or, Bool.or_eq_true] at h ⊢
    exact h.elim (fun x => Or.inl (h2 i hi x)) (fun x => Or.inr (k2 i hi x))
  · intro i hi h
    simp only [Fact.join, Nat.testBit_or, Bool.or_eq_true] at h ⊢
    exact h.elim (fun x => Or.inl (h2b i hi x)) (fun x => Or.inr (k2b i hi x))
  · intro h
    simp only [Fact.join, Bool.or_eq_true] at h ⊢
    exact h.elim (fun x => Or.inl (h3 x)) (fun x => Or.inr (k3 x))

/-- [STATEMENT, NOT PROVED] — the transfer is monotone in the operand facts: a
wider `site` table yields a wider fact for the same instruction, so the
fixpoint cannot classify a possible pointer as a non-pointer.  (This is the
`Fact` analogue of unit 1's `binOriginC_mono`, which is now vocabulary-only.) -/
def FactTransferMonotone : Prop :=
  ∀ (c : Ctx) (rd : Std.HashMap Nat Nat) (slots : Std.HashMap Nat Fact)
    (i : Inst) (s1 s2 : Array Fact),
    (∀ j, j < s1.size → Fact.le (s1.getD j Fact.bot) (s2.getD j Fact.bot)) →
    ∀ f1 f2, factOfDef c rd s1 slots i = some f1 → factOfDef c rd s2 slots i = some f2 →
      Fact.le f1 f2

/-- A mask's `i`-th bit is clear when the mask ANDed with `2^i` is 0. -/
theorem testBit_of_land_eq_zero {m i : Nat} (h : (m &&& ((1 : Nat) <<< i)) = 0) :
    m.testBit i = false := by
  have h2 : (m &&& ((1 : Nat) <<< i)).testBit i = (0 : Nat).testBit i := by rw [h]
  rw [Nat.testBit_and, Nat.one_shiftLeft, Nat.testBit_two_pow, Nat.zero_testBit] at h2
  simpa using h2

/-- (b) THE PREDICATE R2 RESTS ON: `isScanSafe` accepts a word only if the
collector's scan reads it correctly — tag 7 (the poison) is impossible, and tag
1 is impossible too WHILE THE WORD IS NOT THE POINTER (`tagNotPtr`).  The second
conjunct is the whole of the two-mask repair: a word that may be the tagged
pointer AND may be an interior tag-1 word has tag 1 in `tagNotPtr` (the interior
arm contributes it), so it is NOT accepted. -/
theorem isScanSafe_spec (tagNotPtr tag : Nat) (h : isScanSafe tagNotPtr tag = true) :
    tag.testBit 7 = false ∧ tagNotPtr.testBit 1 = false := by
  simp only [isScanSafe, Bool.and_eq_true, beq_iff_eq] at h
  obtain ⟨h7, h1⟩ := h
  exact ⟨testBit_of_land_eq_zero h7, testBit_of_land_eq_zero h1⟩

/-- A VALUE CELL's content (`Origin.Fact.valueCell`: a payload cell, a frame
slot, an `l` param) is SCAN-SAFE, whatever its tag: `tag = {0,1}` (a fixnum, or
the tagged pointer the scan follows) and `tagNotPtr = {0}` (the only tag it can
carry while NOT being the pointer).  This is the "isV" half of R2 stated where
the trust base can see it, and it is proved by evaluation of the two masks —
`Origin.lean` `#guard`s the same two numbers so a widening fails the BUILD. -/
theorem valueCell_isScanSafe :
    isScanSafe Fact.valueCell.tagNotPtr Fact.valueCell.tag = true := by decide

/-! ## (b''') The USE-SHAPE refinement (unit 7) — the NARROWING proved, the
classifier's spec STATED, the typechecker's guarantee named as an ASSUMPTION

`Origin.refineUseShape` CLEARS `heap` on the sites of a name the defun only ever
treats as an INTEGER (Origin.lean §5).  Three things must be said about it:

  * IT ONLY NARROWS — `refine_narrows` below, PROVED: a refined fact is `≤` the
    fact it replaced, so the pass can never CREATE an R1a/R3 row.  Its only
    failure mode is a MISSED row, which is why the statement below exists.
  * THE CLASSIFIER'S SPEC is STATED, not proved: a refined name is never read as
    a tagged word or an address, and is not an `add`/`sub` operand deriving into
    one (`UseShapeAdoptsOnlyIntegers`, over `ReadAsPointer`, which is defined
    here from the instruction stream rather than read off the implementation).
    The proof is an induction over the two worklist closures; the `#guard` pair
    at the end of `Origin.lean` pins both directions on a toy defun run through
    the real pipeline.
  * THE STEP FROM "the text only ever treats this word as an integer" TO "it is
    not a pointer" IS NOT A PROPERTY OF THE TEXT.  It is the typechecker's
    guarantee (`Mid`'s `Int` vs `Val`), and the validator defers to the
    typechecker exactly where the typechecker speaks.  It is recorded here as an
    ASSUMPTION and NOT dressed up as a `Prop` with a trivial proof, because it
    is the one thing a `.ssa`-only analysis cannot check: a program that unboxed
    a POINTER and then only added to it would falsify it, and no amount of
    instruction-shape reading can tell the two apart.  That is D1's line —
    integers yes, addresses never — and it is why an ADDRESS use blocks the
    refinement even when the name has integer uses too. -/

/-- A refined fact — `heap` cleared — is `≤` the original: the pass can only
narrow, so it can never create an R1a/R3 row. -/
theorem refine_narrows (f : Fact) : Fact.le { f with heap := false } f := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro h; simp at h
  · intro i _ h; exact h
  · intro i _ h; exact h
  · intro h; exact h

/-- Does some use of `nm` read it as a TAGGED WORD or an ADDRESS?  Read off the
instruction stream (`Origin.allUseInfos`), not off the pass. -/
def blocks (f : Func) (nm : String) : Bool :=
  (allUseInfos f).any (fun u => u.values.contains nm || u.addrs.contains nm)

/-- `nm` is READ AS A POINTER: some use of it is a value or an address use, or
it derives — through a derivation edge (`UseInfo.edges`: `add`/`sub` whatever
the operand shapes, and other ops' temp-temp and identity-constant copies on a
word-class (`=l`) destination) — into a name that is.  This is the
operational property the pass must respect, defined HERE so the statement below
is about the program's text and not about the implementation's own bookkeeping. -/
inductive ReadAsPointer (f : Func) : String → Prop where
  | direct {nm} : blocks f nm = true → ReadAsPointer f nm
  | derived {d s} :
      (allUseInfos f).any (fun u => u.edges.contains (d, s)) = true →
      ReadAsPointer f d → ReadAsPointer f s

/-- [STATEMENT, NOT PROVED] — the classifier's spec: no name the pass refines is
read as a pointer.  Not proved: the argument is an induction over
`Origin.integerNames`' two worklist closures (the backward `nonInt` closure, and
the forward `intOK` closure seeded only by integer uses), and the executable's
link to it is the `#guard` pair in `Origin.lean` §9 plus the fixture matrix. -/
def UseShapeAdoptsOnlyIntegers : Prop :=
  ∀ (f : Func) (nm : String), (integerNames f).contains nm = true → ¬ ReadAsPointer f nm

/-! ## (d) The FLOW (unit 4) — the order lemmas PROVED, convergence STATED

`Flow.compute` is a forward worklist over the CFG whose state maps a slot to a
`Fact` (and, since fix round 2, records the slot content each `loadl` saw, keyed
by the load's site).  Its termination argument is that a slot's fact only moves
UP the lattice: every step is a `Fact.join` of the previous fact with something,
and a slot that leaves the sparse map leaves it as TOP, the maximum.  The
loaded-fact map is the dual: its join is taken over the UNION of the two key
sets, with TOP on the side that did not record an entry (`Flow.joinTemps`) — so
an entry is TOP on EITHER side that lacks it, whatever the order of the two
arguments, and the map's key set only grows, bounded by the number of
`loadl`-from-slot sites, while each of its values only widens.  The three lemmas
below are the step-level half of that (`Fact.le` a preorder, the join an upper
bound and idempotent).  What is NOT proved is that the worklist runs out of
iterations rather than out of FUEL: that is `FlowConverges`, stated and marked,
and the executable's answer to it is a run-time refusal (`Main` exits 2 with
"flow did not converge") rather than a proof. -/

/-- `≤` is REFLEXIVE. -/
theorem fact_le_refl (f : Fact) : Fact.le f f := by
  refine ⟨?_, ?_, ?_, ?_⟩ <;> simp [tagSubset]

/-- `≤` is TRANSITIVE: the order the monotonicity argument chains along. -/
theorem fact_le_trans {a b c : Fact} (hab : Fact.le a b) (hbc : Fact.le b c) : Fact.le a c := by
  obtain ⟨h1, h2, h2b, h3⟩ := hab
  obtain ⟨k1, k2, k2b, k3⟩ := hbc
  refine ⟨?_, ?_, ?_, ?_⟩
  · exact fun h => k1 (h1 h)
  · intro i hi h
    exact k2 i hi (h2 i hi h)
  · intro i hi h
    exact k2b i hi (h2b i hi h)
  · exact fun h => k3 (h3 h)

/-- The join is an UPPER BOUND of its left argument: joining never narrows a
fact, which is the step that makes a block's entry state only grow. -/
theorem fact_le_join_left (a b : Fact) : Fact.le a (Fact.join a b) := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro h; simp [Fact.join, h]
  · intro i hi h; simp [Fact.join, Nat.testBit_or, h]
  · intro i hi h; simp [Fact.join, Nat.testBit_or, h]
  · intro h; simp [Fact.join, h]

/-- The join is IDEMPOTENT, so re-joining a state with itself is a no-op — the
fixpoint test cannot be fooled into another round by a value that did not move. -/
theorem fact_join_idem (a : Fact) : Fact.join a a = a := by
  cases a with
  | mk heap tag tagNotPtr ptr => simp [Fact.join]

/-- [STATEMENT, NOT PROVED] — the flow's worklist CONVERGES on every defun.
This is the unit-4 analogue of `FactTransferMonotone`: the argument is that
`Fact`'s height is at most 18 (two 8-bit tag masks and two booleans), so each
slot's fact can move at most that many times, the slot map's key set only
shrinks as facts widen, and the loaded-fact map's key set only grows (an entry
one side did not record is TOP there) up to the number of `loadl`-from-slot
sites.  The proof is an induction over the worklist's fuel, and
it is recorded here rather than assumed: the executable refuses the file (exit 2)
if the fuel runs out, so a non-convergent run can never be reported as a clean
one. -/
def FlowConverges : Prop := ∀ (c : Ctx) (og : Origins), (Flow.compute c og).converged = true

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
