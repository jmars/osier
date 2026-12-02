/-
λρG — Stage 2: the store discipline at the JUDGMENT level.

This file turns the stage-1 representation choice (Typing.lean's `caseR` checks
branch bodies under `Δᵢ ++ Δ` and concludes under bare `Δ`) into THEOREMS about
the judgment, and connects them to the row-algebra lemmas already proved in
RowGadt.lean / RowGadtEscape.lean.

CAVEAT, STATED NOT HIDDEN. `Unifies` and `Captures` are `axiom`s in Typing.lean,
so EVERY theorem here about the judgment is CONDITIONAL on those two relations
(and on nothing else). In particular, no closed `HasType` derivation is
constructible that uses a `Unifies`/`Captures` premise; the only fully-closed
derivations are the unifier-free ones (`var`, `ins`, the plain `Result` tier).
Stage 4 replaces the axioms with a SOUND (not complete) relation; nothing here
changes for that replacement.

FINDING (refutation, not weakening). The proposed store-weakening lemma —
  `HasType Γ CEnv Δ R e t → HasType Γ CEnv (Δ' ++ Δ) R e t`
("extra equations available from an enclosing branch do not invalidate a
derivation") — is FALSE as stated. The counterexample is R-UPD-INS: pushing a
fresh ROW equation `ρ ≐ {ℓ : τ | ρ''}` on top of the store refines the open row
`ρ`, so `InsertionRejected` now fires and an insertion `{ x | ℓ ← y }` that was
typeable under the empty store becomes UNtypeable. Adding equations is NOT
monotone for the judgment; the store has one anti-monotone reading (the `ins`
guard) and this is the exact place. See `store_weakening_left_false`.

CONTENTS (all closed; 32 `theorem` declarations + 2 predicate definitions):
  §1 `store_weakening_left_false` — the proposed left-append weakening is FALSE.
  §2 store lookups under `++` — the positive reading is monotone
     (`tyEqFor`/`rowEqFor` right-append preserves exactly, left-append preserves
     availability), and `InsertionRejected` is monotone both ways with the
     right-append OR-decomposition `insertionRejected_append_right`.
  §3 `result_weakening_right` — R-RESULT right-weakens UNCONDITIONALLY.
  §4 branch scope / no escape — VACUOUS BY CONSTRUCTION (documented, not padded).
  §5 the two escape obligations, restated at the judgment level and wired to the
     RowGadt/RowGadtEscape row algebra.
  §5b the RECORD use-discharge's freeze — `rigidOfFv_record_tail` (the tail is
     frozen), `determined_not_rigidified` and its `.row` twin (the third class),
     and `appRecordDisch_freeze_necessary` (frozen and unfrozen premises differ),
     with the unifier laws as hypotheses under their side conditions.
  §6 `weakening_right_ty`/`weakening_right_br` — the TRUE monotonicity:
     RIGHT-append weakening for the WHOLE judgment, every rule except `ins`
     (whose negative premise is discharged by `hΔ' : ∀ r, ¬ InsertionRejected Δ' r`).
-/

import Typing

open Typing

namespace TypingStore

--------------------------------------------------------------------------------
-- 1. The proposed store-weakening lemma is FALSE (the R-UPD-INS counterexample)
--------------------------------------------------------------------------------

/-- **STORE WEAKENING (left-append) IS FALSE.** The proposed lemma
`HasType Γ CEnv Δ R e t → HasType Γ CEnv (Δ' ++ Δ) R e t` does not hold: a
fresh row equation pushed on top of the store refines the open row `ρ`, flipping
the R-UPD-INS guard and turning an allowed insertion into a rejected one.

Concretely: `{ x | ℓ ← y }` with base row the open `ρ` type-checks under the
empty store, but under `Δ' = [ρ ≐ {ℓ : τ | ρ''}]` the SAME expression is
untypeable because `InsertionRejected Δ' (Row.var ρ)` holds and the `ins` rule's
`¬ InsertionRejected` premise fails. This derivation needs NO unifier (the `ins`
rule has no `Unifies`/`Captures` premise), so the counterexample is fully closed,
not conditional on the axioms. -/
theorem store_weakening_left_false :
    ¬ (∀ (Γ : Ctx) (CEnv : CtorEnv) (Δ Δ' : Store) (R : Rigid) (e : Expr) (t : Ty),
        HasType Γ CEnv Δ R e t → HasType Γ CEnv (Δ' ++ Δ) R e t) := by
  intro hweak
  let ρ : RowVar := ⟨0⟩
  let ρ'' : RowVar := ⟨1⟩
  let ℓ : Label := "ℓ"
  let t_v : Ty := Ty.tcon "Int" []
  let t_f : Ty := Ty.tcon "Str" []
  let s_scrut : Scheme := ⟨[], Ty.record (Row.var ρ)⟩
  let s_val : Scheme := ⟨[], t_v⟩
  let Γ : Ctx := [("x", s_scrut), ("y", s_val)]
  let CEnv : CtorEnv := []
  let R : Rigid := Rigid.empty
  let e : Expr := Expr.var "x"
  let v : Expr := Expr.var "y"
  let Δ' : Store := [Equation.rowEq ρ (Row.field ℓ t_f (Row.var ρ''))]
  -- The two leaves are `var` rule applications: unifier-free, fully closed.
  have hx : HasType Γ CEnv [] R e (Ty.record (Row.var ρ)) :=
    HasType.var Γ CEnv [] R "x" s_scrut (Ty.record (Row.var ρ))
      (by simp [lookupVar, Γ])
      ⟨fun x => x, by simp [s_scrut, substVarTy, substVarRow]⟩
  have hv : HasType Γ CEnv [] R v t_v :=
    HasType.var Γ CEnv [] R "y" s_val t_v
      (by simp [lookupVar, Γ])
      ⟨fun x => x, by simp [s_val, t_v, substVarTy]⟩
  -- Empty store: no tail is refined, so insertion is allowed.
  have hrej_empty : ¬ InsertionRejected [] (Row.var ρ) := by
    intro h
    cases h with
    | up_ins _ _ _ heq => cases heq
  have hderiv : HasType Γ CEnv [] R (Expr.ins e ℓ v) (Ty.record (Row.field ℓ t_v (Row.var ρ))) :=
    HasType.ins Γ CEnv [] R e v ℓ (Row.var ρ) t_v hx hv hrej_empty
  -- Under Δ', the tail ρ IS refined, so insertion is rejected.
  have hins_Δ' : InsertionRejected Δ' (Row.var ρ) :=
    InsertionRejected.up_ins (Row.var ρ) ρ (Row.field ℓ t_f (Row.var ρ'')) rfl rfl
  -- No `ins` derivation exists under Δ': the only constructor concluding
  -- `Expr.ins` carries the premise `¬ InsertionRejected Δ' (Row.var ρ)`.
  have hnot : ¬ HasType Γ CEnv Δ' R (Expr.ins e ℓ v) (Ty.record (Row.field ℓ t_v (Row.var ρ))) := by
    intro h
    cases h with
    | ins _ _ _ _ _ _ _ _ _ _ _ hrej' => exact hrej' hins_Δ'
  have hbad := hweak Γ CEnv [] Δ' R (Expr.ins e ℓ v) (Ty.record (Row.field ℓ t_v (Row.var ρ))) hderiv
  have hbad' : HasType Γ CEnv Δ' R (Expr.ins e ℓ v) (Ty.record (Row.field ℓ t_v (Row.var ρ))) := by
    simpa using hbad
  exact hnot hbad'

--------------------------------------------------------------------------------
-- 2. Store lookups under append (the positive reading is monotone)
--------------------------------------------------------------------------------

/-- RIGHT-append preserves an existing lookup exactly: an equation already in Δ
survives `Δ ++ Δ'` with the same body (Δ is scanned first, so no shadowing).
This is the fact the discharge rules (R-APP-DISCH / R-SEL-DISCH / R-UPD-DISCH,
and R-RESULT's tiers) need for the monotone direction. -/
theorem tyEqFor_append_right (Δ Δ' : Store) (a : TyVar) (τ : Ty) :
    tyEqFor Δ a = some τ -> tyEqFor (Δ ++ Δ') a = some τ := by
  induction Δ generalizing τ with
  | nil => intro h; cases h
  | cons e Δ ih =>
      intro h
      cases e with
      | tyEq b τ₀ =>
          by_cases hba : b = a
          · subst b
            have hτ : τ₀ = τ := by simpa [tyEqFor, List.find?_cons] using h
            simp [tyEqFor, hτ]
          · have hΔ : tyEqFor Δ a = some τ := by simpa [tyEqFor, List.find?_cons, hba] using h
            simpa [tyEqFor, List.find?_cons, hba] using ih τ hΔ
      | rowEq ρ r =>
          have hΔ : tyEqFor Δ a = some τ := by simpa [tyEqFor, List.find?_cons] using h
          simpa [tyEqFor, List.find?_cons] using ih τ hΔ

theorem rowEqFor_append_right (Δ Δ' : Store) (ρ : RowVar) (r : Row) :
    rowEqFor Δ ρ = some r -> rowEqFor (Δ ++ Δ') ρ = some r := by
  induction Δ generalizing r with
  | nil => intro h; cases h
  | cons e Δ ih =>
      intro h
      cases e with
      | rowEq ρ' r₀ =>
          by_cases hρ : ρ' = ρ
          · subst ρ'
            have hr : r₀ = r := by simpa [rowEqFor, List.find?_cons] using h
            simp [rowEqFor, hr]
          · have hΔ : rowEqFor Δ ρ = some r := by simpa [rowEqFor, List.find?_cons, hρ] using h
            simpa [rowEqFor, List.find?_cons, hρ] using ih r hΔ
      | tyEq a τ =>
          have hΔ : rowEqFor Δ ρ = some r := by simpa [rowEqFor, List.find?_cons] using h
          simpa [rowEqFor, List.find?_cons] using ih r hΔ

/-- RIGHT-append preserves a lookup EXACTLY (not merely some-preservation) when
Δ' contributes NO row equation on `ρ`: `rowEqFor (Δ ++ Δ') ρ = rowEqFor Δ ρ`.
`rowEqFor_append_right` above only gives `some r`-preservation; the body-tail
clause of `GeneralizesRespectsRefined` needs the full equality (the `none` case
included), which this provides under the hypothesis that Δ' has no row equation
on the head. -/
theorem rowEqFor_append_right_eq (Δ Δ' : Store) (ρ : RowVar)
    (hΔ' : ∀ ρ', rowEqFor Δ' ρ' = none) :
    rowEqFor (Δ ++ Δ') ρ = rowEqFor Δ ρ := by
  induction Δ generalizing ρ with
  | nil =>
      change rowEqFor Δ' ρ = none
      exact hΔ' ρ
  | cons e Δ ih =>
      cases e with
      | rowEq ρ' r₀ =>
          by_cases hρ : ρ' = ρ
          · subst ρ'
            simp [rowEqFor]
          · simpa [rowEqFor, List.find?_cons, hρ] using (ih ρ)
      | tyEq a τ =>
          simpa [rowEqFor, List.find?_cons] using (ih ρ)

/-- LEFT-append only ADDS equations, never removes: availability is monotone.
It may SHADOW (change the body), but never deletes — which is exactly why
left-append is NOT a weakening for the discharge rules. -/
theorem tyEqFor_append_mono_left (Δ' Δ : Store) (a : TyVar) :
    (∃ τ, tyEqFor Δ a = some τ) -> (∃ τ, tyEqFor (Δ' ++ Δ) a = some τ) := by
  intro h
  induction Δ' generalizing Δ with
  | nil => simpa using h
  | cons e Δ' ih =>
      cases e with
      | tyEq b τ₀ =>
          by_cases hba : b = a
          · subst b
            exact ⟨τ₀, by simp [tyEqFor]⟩
          · rcases ih Δ h with ⟨τ, hτ⟩
            exact ⟨τ, by simpa [tyEqFor, List.find?_cons, hba] using hτ⟩
      | rowEq ρ r =>
          rcases ih Δ h with ⟨τ, hτ⟩
          exact ⟨τ, by simpa [tyEqFor, List.find?_cons] using hτ⟩

theorem rowEqFor_append_mono_left (Δ' Δ : Store) (ρ : RowVar) :
    (∃ r, rowEqFor Δ ρ = some r) -> (∃ r, rowEqFor (Δ' ++ Δ) ρ = some r) := by
  intro h
  induction Δ' generalizing Δ with
  | nil => simpa using h
  | cons e Δ' ih =>
      cases e with
      | rowEq ρ' r₀ =>
          by_cases hρ : ρ' = ρ
          · subst ρ'
            exact ⟨r₀, by simp [rowEqFor]⟩
          · rcases ih Δ h with ⟨r, hr⟩
            exact ⟨r, by simpa [rowEqFor, List.find?_cons, hρ] using hr⟩
      | tyEq a τ =>
          rcases ih Δ h with ⟨r, hr⟩
          exact ⟨r, by simpa [rowEqFor, List.find?_cons] using hr⟩

/-- `InsertionRejected` is monotone in the store in BOTH append directions:
adding equations can only REFINE more tails, never fewer. This is the
anti-monotonicity of the `ins` rule made explicit: more equations -> fewer
allowed insertions. -/
theorem insertionRejected_mono_left (Δ' Δ : Store) (r : Row) :
    InsertionRejected Δ r -> InsertionRejected (Δ' ++ Δ) r := by
  intro h
  cases h with
  | up_ins ρ b htail heq =>
      rcases rowEqFor_append_mono_left Δ' Δ ρ ⟨b, heq⟩ with ⟨b', hb'⟩
      exact InsertionRejected.up_ins r ρ b' htail hb'

theorem insertionRejected_mono_right (Δ Δ' : Store) (r : Row) :
    InsertionRejected Δ r -> InsertionRejected (Δ ++ Δ') r := by
  intro h
  cases h with
  | up_ins ρ b htail heq =>
      exact InsertionRejected.up_ins r ρ b htail (rowEqFor_append_right Δ Δ' ρ b heq)

/-- The precise behavior of the `ins` guard under RIGHT-append: a row is
rejected in `Δ ++ Δ'` iff it is rejected in Δ OR in Δ'. (The `ins` case of the
weakening needs exactly this: `¬ InsertionRejected (Δ ++ Δ') r` follows from
`¬ InsertionRejected Δ r` together with `¬ InsertionRejected Δ' r`.) -/
theorem insertionRejected_append_right (Δ Δ' : Store) (r : Row) :
    InsertionRejected (Δ ++ Δ') r ↔ InsertionRejected Δ r ∨ InsertionRejected Δ' r := by
  constructor
  · induction Δ generalizing r with
    | nil =>
        intro h
        right
        simpa using h
    | cons e Δ ih =>
        intro h
        cases h with
        | up_ins ρ b htail heq =>
            cases e with
            | rowEq ρ' r₀ =>
                by_cases hρ : ρ' = ρ
                · subst ρ'
                  left
                  exact InsertionRejected.up_ins r ρ r₀ htail (by simp [rowEqFor])
                · have heq' : rowEqFor (Δ ++ Δ') ρ = some b := by
                    simpa [rowEqFor, List.find?_cons, hρ] using heq
                  rcases ih r (InsertionRejected.up_ins r ρ b htail heq') with hL | hR
                  · left; exact insertionRejected_mono_left [Equation.rowEq ρ' r₀] Δ r hL
                  · right; exact hR
            | tyEq a τ =>
                have heq' : rowEqFor (Δ ++ Δ') ρ = some b := by
                  simpa [rowEqFor, List.find?_cons] using heq
                rcases ih r (InsertionRejected.up_ins r ρ b htail heq') with hL | hR
                · left; exact insertionRejected_mono_left [Equation.tyEq a τ] Δ r hL
                · right; exact hR
  · intro h
    rcases h with h | h
    · exact insertionRejected_mono_right Δ Δ' r h
    · exact insertionRejected_mono_left Δ Δ' r h

--------------------------------------------------------------------------------
-- 3. R-RESULT is monotone under RIGHT-append (unconditionally)
--------------------------------------------------------------------------------

/-- The branch-result check is monotone in the store's positive reading: a
`Result` derivation under Δ survives `Δ ++ Δ'` UNCONDITIONALLY (no freshness, no
row-equation exclusion) — its only store reads are `tyEqFor`/`rowEqFor`, which
right-append preserves exactly. This is the judgment-level half of why the
discharge rules compose; the `ins` rule is the one exception (Section 2). -/
theorem result_weakening_right (Δ Δ' : Store) (R : Rigid) (t_b t_r : Ty) (v : Verdict) :
    Result Δ R t_b t_r v -> Result (Δ ++ Δ') R t_b t_r v := by
  intro h
  induction h with
  | tier_plain hU => exact Result.tier_plain hU
  | tier_T a τ heq hnotrow hocc hrec =>
      rename_i hrec_ih
      exact Result.tier_T a τ (tyEqFor_append_right Δ Δ' a τ heq) hnotrow hocc hrec_ih
  | tier_R ρ r heq hneed =>
      exact Result.tier_R ρ r (rowEqFor_append_right Δ Δ' ρ r heq) hneed

--------------------------------------------------------------------------------
-- 4. BRANCH SCOPE / NO ESCAPE, at the judgment level
--------------------------------------------------------------------------------

/-
**VACUOUS BY CONSTRUCTION, honestly labelled.** The `caseR` conclusion and the
`HasTypeBranches` recursion are both indexed by BARE `Δ`; the branch's captured
store `Δᵢ` appears only inside the `HasTypeBranches.cons` PREMISES
(`Captures R t_p t_s Δᵢ`, the body under `Δᵢ ++ Δ`, the result check under
`Δᵢ ++ Δ`). There is NO constructor whose conclusion is `HasType … (Δᵢ ++ Δ) …`
while its own store index is `Δ` — so "nothing a branch captures survives it" is
TRUE BY THE SHAPE OF THE RULE, not by a theorem. No lemma is proved here because
there is nothing to prove: a lemma would be a restatement of `rfl`-level index
unfolding.

What would have to change for it to be CONTENT-FUL: a rule whose conclusion is
under `Δᵢ ++ Δ` — i.e. threading the branch's equations OUT into the ambient
store (the unifier-in-rules presentation `case e of {…} ⊳ Δᵢ` that stage 1
deliberately REJECTED in favour of constraint-based capture). Under such a
presentation the no-escape lemma becomes the real theorem `(Δᵢ ++ Δ) ⇒ Δ`
(truncation), i.e. RowGadt's `h2a_truncation` instantiated at `Store` — which is
already proved there as a polymorphic list fact. So the judgment-level discipline
and the row-algebra H2-a lemmas MEET at exactly this point: the judgment makes
H2-a definitional, and RowGadt proves the list fact that would be needed if it
were not.
-/

--------------------------------------------------------------------------------
-- 5. The two escape obligations, restated at the judgment level
--------------------------------------------------------------------------------

/-
`RefinedTailVar` and `GeneralizesRespectsRefined` now live IN Typing.lean (they
moved DOWN a layer so R-LET could reference `GeneralizesRespectsRefined` without
a circular import — this file imports Typing). They are in scope here via
`open Typing`; the theorems below keep their names and statements, now referring
to the single moved definition instead of a local copy.
-/

/-- `Generalizes` (the stage-1 form) quantifies EVERY free variable not in Γ —
so a refined tail that is free in `t` is quantified, which is exactly the
let-laundering hole. The R-LET rule must be strengthened to
`GeneralizesRespectsRefined`. -/
theorem generalizes_quantifies_free_var (Γ : Ctx) (t : Ty) (s : Scheme) (v : Var) :
    Generalizes Γ t s -> fvTy t v -> ¬ fvCtx Γ v -> v ∈ s.quantifiers := by
  intro h hfv hctx
  exact (h.2 v).2 ⟨hfv, hctx⟩

/-- The corrected predicate does exclude refined tails: if ρ is refined in Δ and
`s` generalizes `t` respecting Δ, then ρ is not quantified — the judgment-level
mirror of `H2b_no_quantify_refined_tail`'s conclusion. -/
theorem generalizes_respects_refined_excludes (Δ : Store) (Γ : Ctx) (t : Ty) (s : Scheme)
    (ρ : RowVar) :
    GeneralizesRespectsRefined Δ Γ t s -> RefinedTailVar Δ ρ -> Var.row ρ ∉ s.quantifiers := by
  intro h hρ
  exact h.2.1 ρ hρ

/-- **The new R-LET excludes the let-laundering shape.** With R-LET's BOTH
premises — the unconstrained `Generalizes` (which ALONE would quantify the tail,
see `generalizes_quantifies_free_var`) AND the added `GeneralizesRespectsRefined`
— a refined tail of Δ is NOT in `s.quantifiers`, so the escape check still sees
it. This is the judgment-level mirror of RowGadt's `h2b_let_severs_occurs`,
inverted: there the laundering SEVERS the occurs-link by substituting a fresh
variable; here the respects-refined premise keeps the tail UNquantified so the
link survives generalization. The proof is exactly
`generalizes_respects_refined_excludes` (the `Generalizes` premise is carried so
the "both premises" shape of the corrected rule is explicit, even though it is
the respects-refined premise that does the excluding). -/
theorem letR_excludes_refined_tails (Δ : Store) (Γ : Ctx) (t : Ty) (s : Scheme) (ρ : RowVar) :
    Generalizes Γ t s -> GeneralizesRespectsRefined Δ Γ t s -> RefinedTailVar Δ ρ ->
    Var.row ρ ∉ s.quantifiers := by
  intro _hgen hres hρ
  exact generalizes_respects_refined_excludes Δ Γ t s ρ hres hρ

/-- **The body-tail half, now with its own name.** The mirror of
`generalizes_respects_refined_excludes` for the THIRD conjunct of
`GeneralizesRespectsRefined`: if `s` generalizes `t` respecting Δ and the store
reads `ρ ≐ b` whose body has tail `ρ'`, then `ρ'` is NOT quantified. This is the
half the implementation's `generalizationRigid` comment calls "the crucial one":
the body-tail is where the equation's refined tail actually lives, and it must
survive generalization so the escape check still sees it. (The HEAD half is
`generalizes_respects_refined_excludes`; this is the BODY-TAIL half.) -/
theorem generalizesRespectsRefined_excludes_body_tail (Δ : Store) (Γ : Ctx) (t : Ty) (s : Scheme)
    (ρ : RowVar) (b : Row) (ρ' : RowVar) :
    GeneralizesRespectsRefined Δ Γ t s -> rowEqFor Δ ρ = some b -> tailVar b = some ρ' ->
    Var.row ρ' ∉ s.quantifiers := by
  intro h heq htail
  exact h.2.2 ρ b ρ' heq htail

/-- **The rule-level counterpart for the body-tail channel**, mirroring
`letR_excludes_refined_tails`: consuming R-LET's actual premises (the
unconstrained `Generalizes` AND the added `GeneralizesRespectsRefined`), a
store-read body-tail `ρ'` is NOT in `s.quantifiers`. The `Generalizes` premise is
carried so the "both premises" shape of the corrected rule is explicit, exactly
as in the head-half theorem; it is the respects-refined premise that does the
excluding. -/
theorem letR_excludes_refined_body_tails (Δ : Store) (Γ : Ctx) (t : Ty) (s : Scheme)
    (ρ : RowVar) (b : Row) (ρ' : RowVar) :
    Generalizes Γ t s -> GeneralizesRespectsRefined Δ Γ t s -> rowEqFor Δ ρ = some b ->
    tailVar b = some ρ' -> Var.row ρ' ∉ s.quantifiers := by
  intro _hgen hres heq htail
  exact generalizesRespectsRefined_excludes_body_tail Δ Γ t s ρ b ρ' hres heq htail

--------------------------------------------------------------------------------
-- 6½. The R-VAR θ channel is closed AT THE DEFINITION of `instantiates`
--------------------------------------------------------------------------------

/-
The R-VAR laundering channel was a SECOND, independent hole (FINDING 3): an
unconstrained θ in `instantiates` could rename a free (non-quantified) variable
of `s.body` to a FRESH variable, severing its occurs-link to the store. The fix
made θ the IDENTITY outside `s.quantifiers` (Typing.lean's `instantiates`). The
theorem below states — at the DEFINITION level, NOT about any rule application —
that this identity constraint does its job: a free variable outside the
quantifiers SURVIVES instantiation. It is about the `instantiates` definition
itself; R-VAR (which consumes `instantiates`) inherits the exclusion by reading
this definition, so no separate rule-level statement is needed or wanted.
-/

/- Variable-substitution preserves free occurrences of any variable it FIXES:
if `θ v = v` and `v` is free in `τ` (resp. row `r`), then `v` is free in
`substVarTy θ τ` (resp. `substVarRow θ r`). The identity-outside-quantifiers
constraint of `instantiates` makes `θ v = v` exactly when `v ∉ s.quantifiers`,
which is how the next theorem discharges it. The mutual block mirrors the
`fvTy`/`fvRow`/`fvTyList` recursion (three components: `Ty`, `Row`, `List Ty`)
so the list-element recursion is structural. -/
mutual
  theorem substVarTy_preserves_fv (θ : Var -> Var) (v : Var) (hid : θ v = v) :
      ∀ (τ : Ty), fvTy τ v -> fvTy (substVarTy θ τ) v
    | Ty.tvar a, h =>
        by
          have ha : Var.ty a = v := h
          rw [← ha] at hid
          simpa [substVarTy, fvTy, hid] using h
    | Ty.tcon _ ts, h =>
        by simpa [substVarTy, fvTy] using (substVarTyList_preserves_fv θ v hid ts h)
    | Ty.fn a b, h =>
        by
          simp [substVarTy, fvTy]
          rcases h with ha | hb
          · exact Or.inl (substVarTy_preserves_fv θ v hid a ha)
          · exact Or.inr (substVarTy_preserves_fv θ v hid b hb)
    | Ty.tup ts, h =>
        by simpa [substVarTy, fvTy] using (substVarTyList_preserves_fv θ v hid ts h)
    | Ty.record r, h =>
        by simpa [substVarTy, fvTy] using (substVarRow_preserves_fv θ v hid r h)
    | Ty.poly B t, h =>
        by
          by_cases hfix : B.map θ = B
          · simp [substVarTy, fvTy, hfix] at h ⊢
            exact ⟨substVarTy_preserves_fv θ v hid t h.1, h.2⟩
          · simpa [substVarTy, fvTy, hfix] using h

  theorem substVarRow_preserves_fv (θ : Var -> Var) (v : Var) (hid : θ v = v) :
      ∀ (r : Row), fvRow r v -> fvRow (substVarRow θ r) v
    | Row.empty, h => by cases h
    | Row.field _ t r, h =>
        by
          simp [substVarRow, fvRow]
          rcases h with ht | hr
          · exact Or.inl (substVarTy_preserves_fv θ v hid t ht)
          · exact Or.inr (substVarRow_preserves_fv θ v hid r hr)
    | Row.var ρ, h =>
        by
          have hρ : Var.row ρ = v := h
          rw [← hρ] at hid
          simpa [substVarRow, fvRow, hid] using h

  theorem substVarTyList_preserves_fv (θ : Var -> Var) (v : Var) (hid : θ v = v) :
      ∀ (ts : List Ty), fvTyList ts v -> fvTyList (ts.map (substVarTy θ)) v
    | [], h => by cases h
    | t :: ts, h =>
        by
          rcases h with ht | hts
          · exact Or.inl (substVarTy_preserves_fv θ v hid t ht)
          · exact Or.inr (substVarTyList_preserves_fv θ v hid ts hts)
end

/-- **The R-VAR θ channel is closed AT THE DEFINITION of `instantiates`.**
If `instantiates s t` (i.e. some θ with `substVarTy θ s.body = t`, IDENTITY
outside `s.quantifiers`) and `v ∉ s.quantifiers` is free in `s.body`, then `v` is
free in `t`: the identity constraint means `θ v = v`, and substitution preserves
free occurrences of a fixed variable. So a free non-quantified variable of the
scheme body is NOT silently renamed to a fresh one — its occurs-link survives,
and the escape check still sees it. This is a statement about the DEFINITION
(`instantiates`), not about R-VAR's rule application; R-VAR inherits it by
consuming exactly this definition as its premise. -/
theorem instantiates_preserves_free_outside_quantifiers (s : Scheme) (t : Ty) (v : Var) :
    instantiates s t -> v ∉ s.quantifiers -> fvTy s.body v -> fvTy t v := by
  intro h hnotin hfv
  rcases h with ⟨θ, hθ, hsub⟩
  have hid : θ v = v := hθ v hnotin
  rw [← hsub]
  exact substVarTy_preserves_fv θ v hid s.body hfv

/-- `InsertionRejected Δ (Row.var ρ)` is exactly `RefinedTailVar Δ ρ`: a bare tail
variable `ρ` is "refined" iff the store carries a row equation on it. This is the
bridge between the `ins` guard's negative premise and the R-LET refinement
exclusion — both name the same store fact, once as a rejection, once as a
refinement. -/
theorem refinedTailVar_iff_insertionRejected (Δ : Store) (ρ : RowVar) :
    InsertionRejected Δ (Row.var ρ) ↔ RefinedTailVar Δ ρ := by
  constructor
  · intro h
    cases h with
    | up_ins ρ' b htail heq =>
        have hρ : ρ' = ρ := by
          simp [tailVar] at htail
          exact htail.symm
        subst ρ'
        exact ⟨b, heq⟩
  · intro h
    rcases h with ⟨b, heq⟩
    exact InsertionRejected.up_ins (Row.var ρ) ρ b rfl heq

/-- `RefinedTailVar` decomposes over right-append: a tail refined in `Δ ++ Δ'` is
refined in Δ OR in Δ' (Δ is scanned first, so Δ' only contributes tails Δ leaves
bare). Derived from `insertionRejected_append_right` via the bridge above. -/
theorem refinedTailVar_append_decompose (Δ Δ' : Store) (ρ : RowVar) :
    RefinedTailVar (Δ ++ Δ') ρ -> RefinedTailVar Δ ρ ∨ RefinedTailVar Δ' ρ := by
  intro h
  have hins : InsertionRejected (Δ ++ Δ') (Row.var ρ) :=
    (refinedTailVar_iff_insertionRejected (Δ ++ Δ') ρ).mpr h
  have hdec := (insertionRejected_append_right Δ Δ' (Row.var ρ)).1 hins
  rcases hdec with hL | hR
  · left; exact (refinedTailVar_iff_insertionRejected Δ ρ).mp hL
  · right; exact (refinedTailVar_iff_insertionRejected Δ' ρ).mp hR

/-- `GeneralizesRespectsRefined` is preserved under RIGHT-append, PROVIDED Δ'
refines no tail (the same `hΔ'` side condition the `ins` case of `weakenTy`
carries). Adding equations to the right can only REFINE new tails — making the
predicate HARDER, not easier — so the exclusion is asked only under a Δ' that
introduces no fresh row equation. This is why R-LET is store-SENSITIVE in the
same way `ins` is, and it is the fact `weakenTy`'s `letR` case needs. -/
theorem generalizesRespectsRefined_append_right (Δ Δ' : Store) (Γ : Ctx) (t : Ty) (s : Scheme)
    (hΔ' : ∀ r, ¬ InsertionRejected Δ' r) :
    GeneralizesRespectsRefined Δ Γ t s -> GeneralizesRespectsRefined (Δ ++ Δ') Γ t s := by
  intro h
  -- Δ' refines no tail, so Δ' carries NO row equation at all (via the bridge).
  have hnoeq : ∀ ρ', rowEqFor Δ' ρ' = none := by
    intro ρ'
    cases h : rowEqFor Δ' ρ' with
    | none => rfl
    | some b =>
        exfalso
        have hnot : ¬ RefinedTailVar Δ' ρ' := by
          intro hR
          exact hΔ' (Row.var ρ') ((refinedTailVar_iff_insertionRejected Δ' ρ').mpr hR)
        exact hnot ⟨b, h⟩
  refine ⟨h.1, ?_, ?_⟩
  · intro ρ hρ
    rcases refinedTailVar_append_decompose Δ Δ' ρ hρ with hL | hR
    · exact h.2.1 ρ hL
    · exfalso
      exact hΔ' (Row.var ρ) ((refinedTailVar_iff_insertionRejected Δ' ρ).mpr hR)
  · intro ρ b ρ' heq htail
    have heq' : rowEqFor Δ ρ = some b := by
      rw [rowEqFor_append_right_eq Δ Δ' ρ hnoeq] at heq
      exact heq
    exact h.2.2 ρ b ρ' heq' htail

/-- The judgment-level counterpart of RowGadt's `refinedTails_of_row_eq`: a row
equation `ρ ≐ {ℓ : t | ρ'}` read from the store makes ρ a refined target (and
`ρ'` its tail — the `(head, tail)` pair the escape obligation must keep rigid). -/
theorem refinedTailVar_of_row_eq (Δ : Store) (ρ : RowVar) (ℓ : Label) (t : Ty) (ρ' : RowVar) :
    rowEqFor Δ ρ = some (Row.field ℓ t (Row.var ρ')) -> RefinedTailVar Δ ρ := by
  intro h
  exact ⟨Row.field ℓ t (Row.var ρ'), h⟩

/-- R-RESULT's Tier-R is the judgment-level seat of `H2b_wildcard_leak_shape`
(proved in RowGadtEscape): when a row equation `ρ ≐ r` is in Δ and `ρ` occurs in
the body OR the result, the branch-result check is FORCED to `escape`. The
row-algebra lemma proves the symmetric `escapesDirect` check fires on exactly
this shape; here the judgment says the same shape is a terminal `escape` verdict. -/
theorem tier_R_forces_escape (Δ : Store) (R : Rigid) (t_b t_r : Ty) (ρ : RowVar) (r : Row) :
    rowEqFor Δ ρ = some r -> fvTy t_r (Var.row ρ) ∨ fvTy t_b (Var.row ρ) ->
    Result Δ R t_b t_r Verdict.escape := by
  intro heq hneed
  exact Result.tier_R ρ r heq hneed

--------------------------------------------------------------------------------
-- 5b. The RECORD use-discharge: the freeze, the third class, its necessity
--------------------------------------------------------------------------------

/-
`HasType.appRecordDisch` (Typing.lean) is the record-bodied use-site discharge:
the branch capture `a ≐ { l : t | ρ }` lives in the STORE, and the re-unification
runs under `Rigid.union R (rigidOfFv τ)` — the body's free variables FROZEN — so
it can bind only the WANTED side's fresh variables. What is proved here:

  §5b.1 `rigidOfFv_record_tail` — the freeze does what it says on a record body:
     a tail variable `R` does not rigidify IS rigid under
     `Rigid.union R (rigidOfFv τ)`. (No axioms.)
  §5b.2 `determined_not_rigidified` (and its `.row` twin
     `determined_not_rigidified_row`) — the seed of the THIRD CLASS: R-EXISTS
     rigidifies exactly the quantifiers NOT free in the ctor result (`extsOf`,
     Typing.lean), so a DETERMINED quantifier — free in the result — stays
     flexible. The `.row` half is the one the motivating instance needs: `ρ` in
     `Has l t { l : t | ρ }` is a ROW variable, and the `.ty` half's antecedent
     is unsatisfiable at it. (No axioms.)
  §5b.3 `appRecordDisch_freeze_necessary` — at the ADV7 shape the UNFROZEN
     constraint is satisfiable while the rule's FROZEN one is refutable: the two
     premises are provably DIFFERENT, so "simplifying" the rule to `Unifies R`
     buys a different rule. Its hypotheses are read off the implementation's
     U-RIGID-EXTEND arms (Unify.elm:840-876) and they are NOT symmetric:
     `hrigid` IS the rigid-tail global refusal (:840-862) for EVERY rigid set,
     while `hflex` is the flex-tail absorb (:864-876) only UNDER three side
     conditions ON TOP OF `¬ Q.row ρ` — the wanted tail is flex (`¬ Q.row β`),
     `β ≠ ρ` (:835-838), and `β ∉ fv(t)` (:728). Stated as hypotheses because
     `Unifies` is an axiom parameter (Typing.lean §3); the unconditional `hflex`
     is REFUTED by the concrete unifier at `Q := Rigid.addRow R β`, so no unit
     can discharge it.
  §5b.4 two `example`s on the D4g store shape: a branch store may hold a
     record-bodied `tyEq` on the rigid `env` whose tail is NOT rigid, and the use
     closes under `appRecordDisch` — while `appDisch`'s `¬ isRecordTy τ` is
     refuted there. (An `example`, not a theorem: the `Unifies` premise is an
     axiom, so no concrete instance is closed.)
  §5b.5 two one-line `example`s about the statements above: the `.row` twin at
     the doc's own instance (`ρ` in `Has l t { l : t | ρ }`), and THE FALSIFIER —
     `(Rigid.addRow R β).row β`, i.e. `hflex`'s first side condition fails at
     exactly the rigid set the bare `∀ Q` form would have to be stated at.

THE SPLIT THIS SECTION DOES NOT CROSS. What is proved here is a fact about
CONSTRAINTS: the freeze changes the re-unification's proposition. That the
unfrozen program TRAPS is a RUN-TIME fact, and it lives at the gate
(`labelenv_absorb`: without the freeze the checker accepts `getField (Label "x") r`
under `env ≐ { l : Int | ρ' }` and the well-typed call dies in `Prelude.getField`'s
`// 0`). There is no operational semantics and no type-soundness theorem in this
development (Typing.lean:7-8), so neither half can be restated in the other's
terms.

RESIDUE, named rather than papered over — two divergences of the RULE from the
CHECKER, both permissive (the checker accepts what the calculus does not derive):
(a) `freezeBody`'s marks are PERMANENT for the branch's remainder
(Infer.elm:481-483), while the Lean conclusion keeps `R` unchanged (Typing.lean's
`appRecordDisch` has `R` as an index): after a record use the checker is
STRICTER than the derivation, so a later binding of a body variable is refused by
the checker and permitted by the calculus. (b) `useDischarge`'s one-level
recursion on a DIFFERENT rigid variable (Infer.elm:457-467, inheriting the FROZEN
state) has NO Lean image in either `appDisch` or `appRecordDisch`: a nested
discharge is accepted by the checker and has no derivation. (b) is pre-existing
for `appDisch`; it is the same gap for the record rule, not a new one.
-/

/-- **THE FREEZE COVERS THE RECORD TAIL.** A record body's tail variable is free
in the body (`fvTy (Ty.record r) v = fvRow r v`, and `fvRow` covers the tail), so
`Rigid.union R (rigidOfFv τ)` rigidifies it whatever `R` does — exactly the
variable the ADV7 shape needs frozen. -/
theorem rigidOfFv_record_tail (R : Rigid) (ℓ : Label) (t : Ty) (ρ : RowVar) :
    (Rigid.union R (rigidOfFv (Ty.record (Row.field ℓ t (Row.var ρ))))).row ρ := by
  exact Or.inr (Or.inr rfl)

/-- **A DETERMINED QUANTIFIER IS NOT RIGIDIFIED BY R-EXISTS.** `extsOf` holds
exactly the quantifiers NOT free in the ctor result, so a quantifier free in the
result type `tC` — `ρ` in `Has l t { l : t | ρ }` — never lands in it: its
instantiation stays FLEX, and a later use may bind it. This is the third class of
§2.8 in one definition read.

Injectivity of `θ` is a HYPOTHESIS because `instantiates` (Typing.lean) leaves
freshness to the soundness stage: nothing there forbids `θ` identifying two
quantifiers, and without the hypothesis the conclusion is false. -/
theorem determined_not_rigidified (s : Scheme) (θ : Var -> Var) (tC : Ty) (q : Var)
    (hq : q ∈ s.quantifiers) (hdet : fvTy tC q)
    (hinj : ∀ q q', q ∈ s.quantifiers → q' ∈ s.quantifiers → θ q = θ q' → q = q') :
    ∀ a, Var.ty a = θ q -> ¬ (extsOf s θ tC).ty a := by
  intro a ha ⟨q', hq', hnot, heq⟩
  have : q' = q := hinj q' q hq' hq (by rw [← heq, ← ha])
  exact hnot (this ▸ hdet)

/-- **THE `.row` TWIN — the half the motivating instance actually uses.** The
preceding theorem concludes only the `.ty` half, and at `Has l t { l : t | ρ }`
the determined quantifier `ρ` is a ROW variable: there the `.ty` antecedent
(`Var.ty a = θ (Var.row ρ)`) is unsatisfiable by constructor disjointness, so
that theorem says nothing about the instance it was written for. This is the
same proof on the row side of `extsOf`, with the same hypotheses. -/
theorem determined_not_rigidified_row (s : Scheme) (θ : Var -> Var) (tC : Ty) (q : Var)
    (hq : q ∈ s.quantifiers) (hdet : fvTy tC q)
    (hinj : ∀ q q', q ∈ s.quantifiers → q' ∈ s.quantifiers → θ q = θ q' → q = q') :
    ∀ ρ, Var.row ρ = θ q -> ¬ (extsOf s θ tC).row ρ := by
  intro ρ ha ⟨q', hq', hnot, heq⟩
  have : q' = q := hinj q' q hq' hq (by rw [← heq, ← ha])
  exact hnot (this ▸ hdet)

/-- The twin at the doc's own instance: `ρ` in `Has l t { l : t | ρ }` (the ctor
result is `{ l : Int | ρ }` here) never lands in R-EXISTS's `extsOf`. -/
example (ρ : RowVar) :
    ¬ (extsOf ⟨[Var.row ρ], Ty.record (Row.field "l" (Ty.tcon "Int" []) (Row.var ρ))⟩ id
        (Ty.record (Row.field "l" (Ty.tcon "Int" []) (Row.var ρ)))).row ρ :=
  determined_not_rigidified_row
    ⟨[Var.row ρ], Ty.record (Row.field "l" (Ty.tcon "Int" []) (Row.var ρ))⟩ id
    (Ty.record (Row.field "l" (Ty.tcon "Int" []) (Row.var ρ))) (Var.row ρ)
    (by simp) (by simp [fvTy, fvRow, fvTyList])
    (by intro q q' _ _ heq; simpa using heq) ρ rfl

/-- **THE FREEZE IS NECESSARY AT THE ADV7 SHAPE** — the constraint-level half of
D4b's run-time counterexample. Body `{ ℓ : t | ρ }` (the branch capture, `ρ` not
rigid: the third class), wanted `{ x : t | β }` with `x ≠ ℓ`. The two hypotheses
are read off the implementation's unifier (`Unify.elm`), and they are NOT
symmetric:

* `hrigid` — the RIGID-tail refusal in GLOBAL mode (Unify.elm:840-862:
  `isRigid state a` → `Err (RigidRowE a)`), and this IS the law for EVERY rigid
  set that rigidifies `ρ`: under the frozen set the constraint is REFUTED.
* `hflex` — the FLEX-tail extension (Unify.elm:864-876): the rewrite reaches a
  flex row variable and BINDS it to the wanted field
  (`addSubst st2 a (TRecord { fields = [(name, TVar gamma)], tail = RVar beta })`),
  so the unfrozen constraint is satisfiable and the wanted field leaks into the
  branch's row. The implementation reaches that arm only UNDER THREE SIDE
  CONDITIONS on top of `¬ Q.row ρ`, each of which it checks and refuses on: the
  wanted tail `β` is FLEX under `Q` (`¬ Q.row β` — a rigid `β` reaches
  `bindRowVar`'s `isRigid` guard, :683-695, and is refused), `β ≠ ρ`
  (`forbidden == Just a` → `SharedTailE` :835-838 → CannotUnify :642-643), and
  `β ∉ fv(t)` (`Rep.occurs` :728). They are
  therefore part of the hypothesis, not decoration: the concrete unifier REFUTES
  the unconditional `∀ Q, ¬ Q.row ρ → Unifies Q …` at `Q := Rigid.addRow R β`, so
  the bare form is NOT a law of the implementation and this theorem does not claim
  it.

They are hypotheses, not theorems, because `Unifies` is an axiom parameter
(Typing.lean §3). What a Stage-4 unit that DEFINES `Unifies` owes is therefore the
CONDITIONAL form: `hrigid` as stated, and `hflex` under its three side conditions
— never the bare `∀ Q` form, which the implementation's own unifier falsifies.
What it shows: a reviewer who drops the freeze has, provably, a different rule.
What it does NOT show: that the accepted program traps — that is the gate's
`labelenv_absorb`, and neither half is a type-soundness theorem. -/
theorem appRecordDisch_freeze_necessary
    (R : Rigid) (ℓ x : Label) (t : Ty) (ρ β : RowVar) (hρ : ¬ R.row ρ) (hx : x ≠ ℓ)
    (hβ : ¬ R.row β) (hβρ : β ≠ ρ) (hβt : ¬ fvTy t (Var.row β))
    (hflex : ∀ Q : Rigid, ¬ Q.row ρ → ¬ Q.row β → β ≠ ρ → ¬ fvTy t (Var.row β) →
      Unifies Q (Ty.record (Row.field x t (Row.var β))) (Ty.record (Row.field ℓ t (Row.var ρ))))
    (hrigid : ∀ Q : Rigid, Q.row ρ → x ≠ ℓ →
      ¬ Unifies Q (Ty.record (Row.field x t (Row.var β))) (Ty.record (Row.field ℓ t (Row.var ρ)))) :
    Unifies R (Ty.record (Row.field x t (Row.var β))) (Ty.record (Row.field ℓ t (Row.var ρ)))
    ∧ ¬ Unifies (Rigid.union R (rigidOfFv (Ty.record (Row.field ℓ t (Row.var ρ)))))
        (Ty.record (Row.field x t (Row.var β))) (Ty.record (Row.field ℓ t (Row.var ρ))) := by
  exact ⟨hflex R hρ hβ hβρ hβt, hrigid _ (rigidOfFv_record_tail R ℓ t ρ) hx⟩

/-- **THE FALSIFIER, written down so the docs cannot promise the bare form.** At
`Q := Rigid.addRow R β` the wanted tail `β` is RIGID, so `hflex`'s first side
condition is FALSE at exactly the rigid set that would be needed to state the
unconditional law: the implementation's unifier refuses that instance
(`bindRowVar`'s `isRigid` guard), so no unit can discharge the bare
`∀ Q, ¬ Q.row ρ → Unifies Q …`. -/
example (R : Rigid) (β : RowVar) : (Rigid.addRow R β).row β := Or.inr rfl

/-- **THE THIRD CLASS IS WRITABLE (the D4g store shape).** `Captures` is an axiom,
so a branch store may hold `env ≐ { l : Int | ρ' }` with `env` signature-rigid and
`ρ'` NOT rigid; the use `e₀ e₁` then closes under `appRecordDisch` — given the
frozen `Unifies` premise, which is a hypothesis of every concrete instance. Under
the old rule set the same use is STUCK at `app`: `appDisch` needs
`¬ isRecordTy τ`, refuted below, and `app` would need `Unifies R { l : T | β } env`,
which the unifier refuses by its rigid-variable guard. -/
example (Γ : Ctx) (CEnv : CtorEnv) (env T : TyVar) (ρ' β : RowVar) (hTe : T ≠ env)
    (e₀ e₁ : Expr)
    (h₀ : HasType Γ CEnv [Equation.tyEq env (Ty.record (Row.field "l" (Ty.tcon "Int" []) (Row.var ρ')))]
        (Rigid.addTy Rigid.empty env) e₀
        (Ty.fn (Ty.record (Row.field "l" (Ty.tvar T) (Row.var β))) (Ty.tvar T)))
    (h₁ : HasType Γ CEnv [Equation.tyEq env (Ty.record (Row.field "l" (Ty.tcon "Int" []) (Row.var ρ')))]
        (Rigid.addTy Rigid.empty env) e₁ (Ty.tvar env))
    (hU : Unifies
        (Rigid.union (Rigid.addTy Rigid.empty env)
          (rigidOfFv (Ty.record (Row.field "l" (Ty.tcon "Int" []) (Row.var ρ')))))
        (substTyVar env (Ty.record (Row.field "l" (Ty.tcon "Int" []) (Row.var ρ')))
          (Ty.record (Row.field "l" (Ty.tvar T) (Row.var β))))
        (substTyVar env (Ty.record (Row.field "l" (Ty.tcon "Int" []) (Row.var ρ')))
          (Ty.tvar env))) :
    HasType Γ CEnv [Equation.tyEq env (Ty.record (Row.field "l" (Ty.tcon "Int" []) (Row.var ρ')))]
      (Rigid.addTy Rigid.empty env) (Expr.app e₀ e₁) (Ty.tvar T) := by
  let Δ : Store := [Equation.tyEq env (Ty.record (Row.field "l" (Ty.tcon "Int" []) (Row.var ρ')))]
  let R : Rigid := Rigid.addTy Rigid.empty env
  let τ : Ty := Ty.record (Row.field "l" (Ty.tcon "Int" []) (Row.var ρ'))
  have hlook : tyEqFor Δ env = some τ := by simp [tyEqFor, Δ, τ]
  -- the tail is NOT rigid under R (the third class), and the freeze makes it so
  have hnot : ¬ R.row ρ' := by simp [R, Rigid.addTy, Rigid.empty]
  have hfz : (Rigid.union R (rigidOfFv τ)).row ρ' := rigidOfFv_record_tail R "l" _ ρ'
  -- the occurs-guard holds: `env` does not occur in the body
  have hocc : ¬ fvTy τ (Var.ty env) := by simp [fvTy, fvRow, fvTyList, τ]
  have h := HasType.appRecordDisch Γ CEnv Δ R e₀ e₁ _ _ _ env τ h₀ h₁ hlook
    (by simp [isRecordTy, τ]) hocc (by simpa using hU)
  simpa [substTyVar, hTe, Δ, R, τ] using h

/-- The OLD rule cannot take the same use: `appDisch`'s premise is the NEGATION of
`isRecordTy`, and the D4g body is a record. -/
example : ¬ (¬ isRecordTy (Ty.record Row.empty)) := by
  intro h
  exact h trivial

--------------------------------------------------------------------------------
-- 6. The TRUE monotonicity: RIGHT-append weakening for the whole judgment
--------------------------------------------------------------------------------

/-
The naive left-append weakening is FALSE (Section 1). The TRUE monotone form is
RIGHT-append, and it holds for EVERY rule except `ins` — with the `ins` case
discharged by the hypothesis that Δ' refines no row tail (equivalently, Δ' has
no row equations; see `insertionRejected_append_right`). The proof is a mutual
structural recursion over `HasType`/`HasTypeBranches` (Lean's `induction` tactic
rejects mutual inductives, so the recursion is written as a mutual `def` by
pattern matching). Every store read is discharged by Section 2's lemmas: the
positive lookups by `tyEqFor_append_right`/`rowEqFor_append_right`, the `ins`
guard by `insertionRejected_append_right` + `hΔ'`, and the branch-result check
by `result_weakening_right`; the branch store `Δᵢ ++ (Δ ++ Δ')` is obtained from
`(Δᵢ ++ Δ) ++ Δ'` by list associativity. -/
mutual
  theorem weakenTy {Γ : Ctx} {CEnv : CtorEnv} {Δ : Store} {R : Rigid} {e : Expr} {t : Ty}
      (Δ' : Store) (hΔ' : ∀ r, ¬ InsertionRejected Δ' r) :
      HasType Γ CEnv Δ R e t → HasType Γ CEnv (Δ ++ Δ') R e t
    | HasType.var _ _ _ _ x s _ hlook hinst =>
        HasType.var Γ CEnv (Δ ++ Δ') R x s t hlook hinst
    | HasType.typeBinder _ _ _ _ B e' _ hbody =>
        HasType.typeBinder Γ CEnv (Δ ++ Δ') R B e' t (weakenTy Δ' hΔ' hbody)
    | HasType.app _ _ _ _ e₀ e₁ t₁ t₂ t₁' hf ha hU =>
        HasType.app Γ CEnv (Δ ++ Δ') R e₀ e₁ t₁ t₂ t₁'
          (weakenTy Δ' hΔ' hf) (weakenTy Δ' hΔ' ha) hU
    | HasType.appDisch _ _ _ _ e₀ e₁ t₁ t₂ t₁' a τ hf ha heq hnotrow hocc hU =>
        HasType.appDisch Γ CEnv (Δ ++ Δ') R e₀ e₁ t₁ t₂ t₁' a τ
          (weakenTy Δ' hΔ' hf) (weakenTy Δ' hΔ' ha)
          (tyEqFor_append_right Δ Δ' a τ heq) hnotrow hocc hU
    | HasType.appRecordDisch _ _ _ _ e₀ e₁ t₁ t₂ t₁' a τ hf ha heq hrec hocc hU =>
        HasType.appRecordDisch Γ CEnv (Δ ++ Δ') R e₀ e₁ t₁ t₂ t₁' a τ
          (weakenTy Δ' hΔ' hf) (weakenTy Δ' hΔ' ha)
          (tyEqFor_append_right Δ Δ' a τ heq) hrec hocc hU
    | HasType.sel _ _ _ _ e' ℓ r a β he hU =>
        HasType.sel Γ CEnv (Δ ++ Δ') R e' ℓ r a β (weakenTy Δ' hΔ' he) hU
    | HasType.selDisch _ _ _ _ e' ℓ r ρ ρ'' t' he htail heq hnot =>
        HasType.selDisch Γ CEnv (Δ ++ Δ') R e' ℓ r ρ ρ'' t'
          (weakenTy Δ' hΔ' he) htail
          (rowEqFor_append_right Δ Δ' ρ (Row.field ℓ t' (Row.var ρ'')) heq)
          hnot
    | HasType.upd _ _ _ _ e' v ℓ r r' t_ℓ t_v he hres hv hU =>
        HasType.upd Γ CEnv (Δ ++ Δ') R e' v ℓ r r' t_ℓ t_v
          (weakenTy Δ' hΔ' he) hres (weakenTy Δ' hΔ' hv) hU
    | HasType.updDisch _ _ _ _ e' v ℓ r ρ ρ'' t' t_v he htail heq hnot hv hU =>
        HasType.updDisch Γ CEnv (Δ ++ Δ') R e' v ℓ r ρ ρ'' t' t_v
          (weakenTy Δ' hΔ' he) htail
          (rowEqFor_append_right Δ Δ' ρ (Row.field ℓ t' (Row.var ρ'')) heq)
          hnot (weakenTy Δ' hΔ' hv) hU
    | HasType.ins _ _ _ _ e' v ℓ r t_v he hv hrej =>
        HasType.ins Γ CEnv (Δ ++ Δ') R e' v ℓ r t_v
          (weakenTy Δ' hΔ' he) (weakenTy Δ' hΔ' hv)
          (by intro hIR
              rcases (insertionRejected_append_right Δ Δ' r).1 hIR with h | h
              · exact hrej h
              · exact hΔ' r h)
    | HasType.caseR _ _ _ _ e_scrut branches t_s t_r hscrut hbranches =>
        HasType.caseR Γ CEnv (Δ ++ Δ') R e_scrut branches t_s t_r
          (weakenTy Δ' hΔ' hscrut) (weakenBr Δ' hΔ' hbranches)
    | HasType.letR _ _ _ _ x e₁ e₂ t₁ t₂ s he₁ hgen hgen' he₂ =>
        HasType.letR Γ CEnv (Δ ++ Δ') R x e₁ e₂ t₁ t₂ s
          (weakenTy Δ' hΔ' he₁) hgen
          (generalizesRespectsRefined_append_right Δ Δ' Γ t₁ s hΔ' hgen')
          (weakenTy Δ' hΔ' he₂)
    | HasType.appPoly _ _ _ _ e₀ e₁ B t₁ t₂ hf ha hesc =>
        HasType.appPoly Γ CEnv (Δ ++ Δ') R e₀ e₁ B t₁ t₂
          (weakenTy Δ' hΔ' hf) (weakenTy Δ' hΔ' ha) hesc
    | HasType.lamR _ _ _ _ p e t_p binds exts t_b hpat hbody =>
        HasType.lamR Γ CEnv (Δ ++ Δ') R p e t_p binds exts t_b hpat
          (weakenTy Δ' hΔ' hbody)

  theorem weakenBr {Γ : Ctx} {CEnv : CtorEnv} {Δ : Store} {R : Rigid} {t_s t_r : Ty}
      {branches : List (Pattern × Expr)}
      (Δ' : Store) (hΔ' : ∀ r, ¬ InsertionRejected Δ' r) :
      HasTypeBranches Γ CEnv Δ R t_s t_r branches → HasTypeBranches Γ CEnv (Δ ++ Δ') R t_s t_r branches
    | HasTypeBranches.nil _ _ _ _ _ _ =>
        HasTypeBranches.nil Γ CEnv (Δ ++ Δ') R t_s t_r
    | HasTypeBranches.cons _ _ _ _ _ _ t_p t_b binds exts Δᵢ hpat hcap hbody hresult hrest =>
        HasTypeBranches.cons Γ CEnv (Δ ++ Δ') R t_s t_r t_p t_b binds exts Δᵢ hpat hcap
          (by simpa [List.append_assoc] using weakenTy Δ' hΔ' hbody)
          (by simpa [List.append_assoc] using result_weakening_right (Δᵢ ++ Δ) Δ' R t_b t_r Verdict.ok hresult)
          (weakenBr Δ' hΔ' hrest)
end

/-- **THE TRUE STORE MONOTONICITY.** RIGHT-append (`Δ -> Δ ++ Δ'`) is the
monotone direction: a derivation under Δ survives `Δ ++ Δ'` for EVERY rule
except `ins`, whose negative premise is handled by the hypothesis that Δ'
refines no row tail. Contrast Section 1, where LEFT-append is refuted by the
same `ins` rule. -/
theorem weakening_right_ty {Γ : Ctx} {CEnv : CtorEnv} {Δ Δ' : Store} {R : Rigid} {e : Expr} {t : Ty}
    (hΔ' : ∀ r, ¬ InsertionRejected Δ' r) :
    HasType Γ CEnv Δ R e t -> HasType Γ CEnv (Δ ++ Δ') R e t :=
  weakenTy Δ' hΔ'

theorem weakening_right_br {Γ : Ctx} {CEnv : CtorEnv} {Δ Δ' : Store} {R : Rigid} {t_s t_r : Ty}
    {branches : List (Pattern × Expr)}
    (hΔ' : ∀ r, ¬ InsertionRejected Δ' r) :
    HasTypeBranches Γ CEnv Δ R t_s t_r branches -> HasTypeBranches Γ CEnv (Δ ++ Δ') R t_s t_r branches :=
  weakenBr Δ' hΔ'

end TypingStore
