/-
λρG — Stage 3: preservation for the record operations.

This file closes the deadline-grade slice of T2: type-preservation for the two
record reductions (SELECT and UPDATE) under branch-local refinement, plus the
soundness of the TWO-TIER result rule's asymmetry (Tier-T coerces and may still
conclude `ok`; Tier-R is terminal and never discharges).

SCOPE, held deliberately tight:
  * a MINIMAL small-step relation `Step` with exactly the two record reductions
    (§3.2 of the calculus doc) — selection by FIRST-OCCURRENCE lookup and update
    by cons-prepend-shadow. No βv, no evaluation contexts, no case dispatch;
    those are out of scope for this stage.
  * `RecordHasType`, the record-literal typing rule the stage-1 skeleton OMITS
    (Typing.lean's header flags it: record literals are in the syntax but have
    no `HasType` constructor). It is declared here as a SEPARATE relation rather
    than added to `HasType`, so this file does not re-emit Typing.lean and does
    not force a new case into TypingStore's `weakenTy`/`weakenBr` total
    functions. This is a FINDING: preservation for selection is not even
    STATEABLE against `HasType` without it. The relation has TWO bases — `nil`
    closes a literal at `Row.empty`, and `openTail` types the literal's EMPTY
    remainder at a row VARIABLE (`Row.var ρ`), the open tail the implementation
    gives a literal (`Type/Infer.elm`:3063-3071, the fresh `KRow` tail). The
    second base is not decoration: with `nil` alone EVERY derivation is closed,
    so a hypothesis `tailVar r = some ρ` has no instance and the discharge
    theorems state nothing (the stage-3 review's F1; §14 below is the
    non-vacuity witness).
  * SELECT preservation (both `sel` and the DISCHARGED `selDisch`), UPDATE
    preservation (`upd`), the DISCHARGED update `updDisch` (R-UPD-DISCH, §11 —
    the record rule that had no preservation theorem), the two-tier soundness
    lemmas, and §12's instantiation of the two store lemmas (right-extension).

CAVEAT (unchanged from stages 1-2): `Unifies`/`Captures` are axioms, and the
plain `sel` case needs ONE more property of the abstract unifier — that unifying
two record types relates the first-occurrence types of a common label
(`unifies_field_projection`, declared as an axiom here). Every theorem touching
the unifier is conditional on that parameter; Stage 4 must instantiate it
alongside `Unifies`/`Captures`.

The discharged `selDisch` case and the update case need NO unifier axiom and NO
`Captures`; the store-read lemmas (`rowEqFor`, `substRowVarRow`, `firstType`)
are reused from Typing.lean at the full `Ty`/`Row` (the drift note in
Typing.lean's header: RowGadt's minimal `Row` is a DIFFERENT object, so its H1
lemmas are re-proven here at the full grammar — `firstType_subst_rowvar` is the
full-`Ty` restatement of `h1_no_shadow`, and `restrict_domain_ty` /
`update_domain_preserving_ty` are the full-`Ty` restatements of Update.lean's
`restrict_domain` / `update_domain_preserving`).
-/

import Typing
import TypingStore

open Typing

namespace Preserve

--------------------------------------------------------------------------------
-- 1. The dynamic record semantics (minimal: the two record reductions only)
--------------------------------------------------------------------------------

/-- Dynamic first occurrence: the value at the FIRST `ℓ` in the field list,
head-first (the doc's §3.1 `assoc` first-match-wins, and §3.2 SEL). -/
def firstOccurrence : List (Label × Expr) -> Label -> Option Expr
  | [], _ => none
  | (l, v) :: rest, m => if l = m then some v else firstOccurrence rest m

/-- The dynamic first-occurrence label set: `ℓ` is in the record's field
sequence iff `firstOccurrence` finds it. This is `dom₀` of the VALUE. -/
def containsLabel : List (Label × Expr) -> Label -> Prop
  | [], _ => False
  | (l, _) :: rest, m => m = l ∨ containsLabel rest m

/-- **The minimal small-step relation** (§3.2). Two constructors, no more:
  * `sel` — `{ (ℓ₁,v₁) :: … :: (ℓₙ,vₙ) }.ℓ → vᵢ` where `i` is the FIRST `ℓⱼ = ℓ`
    (first-occurrence lookup; stuck if absent — no `Step` in that case);
  * `upd` — `{ v | ℓ = v' } → { (ℓ,v') :: v }` (cons-prepend-shadow).
These are exactly the two record reductions stage 3 is about. -/
inductive Step : Expr -> Expr -> Prop where
  | sel (fs : List (Label × Expr)) (ℓ : Label) (v : Expr) :
      firstOccurrence fs ℓ = some v ->
      Step (Expr.sel (Expr.record fs) ℓ) v
  | upd (fs : List (Label × Expr)) (ℓ : Label) (v : Expr) :
      Step (Expr.upd (Expr.record fs) ℓ v) (Expr.record ((ℓ, v) :: fs))

--------------------------------------------------------------------------------
-- 2. Static first-occurrence type (at the FULL `Row` of Typing.lean)
--------------------------------------------------------------------------------

/- `firstType` (the type at the FIRST `ℓ` in a row's KNOWN prefix) now lives in
Typing.lean's row algebra, beside `restrict` whose walk it mirrors: the
absent-label guard of `HasType.selDisch`/`updDisch` is stated with it, and the
rules cannot mention a definition this file owns. Section uses are unchanged
(`open Typing` brings it in). -/

--------------------------------------------------------------------------------
-- 3. Record-literal typing (the rule the skeleton omits)
--------------------------------------------------------------------------------

/-- **R-REC** (the missing rule). A record literal `{ (ℓ₁,v₁) :: … }` types
against a row whose field prefix is exactly `(ℓ₁,t₁) :: …` — head-field to
head-field. Declared as a SEPARATE relation (not a `HasType` constructor) so
Typing.lean and TypingStore.lean are untouched; see the header's finding.

The TWO bases: `nil` is the CLOSED literal (`{} : {}`), `openTail` is the literal
whose remainder is an UNKNOWN tail (`{ (ℓ,v) :: … } : { ℓ : t | ρ }`). The
implementation gives a literal a fresh ROW VARIABLE as its tail
(`Type/Infer.elm`:3063-3071), so `openTail` is the faithful base and `nil` is its
closed instance. Without `openTail` the relation types only closed rows, and a
discharge theorem (which needs `tailVar r = some ρ`) has no derivation to be
about — §14. -/
inductive RecordHasType (Γ : Ctx) (CEnv : CtorEnv) (Δ : Store) (R : Rigid) :
    List (Label × Expr) -> Row -> Prop where
  | nil : RecordHasType Γ CEnv Δ R [] Row.empty
  | openTail (ρ : RowVar) : RecordHasType Γ CEnv Δ R [] (Row.var ρ)
  | cons {ℓ : Label} {v : Expr} {t : Ty} {fs : List (Label × Expr)} {r : Row} :
      HasType Γ CEnv Δ R v t ->
      RecordHasType Γ CEnv Δ R fs r ->
      RecordHasType Γ CEnv Δ R ((ℓ, v) :: fs) (Row.field ℓ t r)

--------------------------------------------------------------------------------
-- 4. The static/dynamic first-occurrence correspondence (the bridge)
--------------------------------------------------------------------------------

/-- **The static and dynamic first-occurrence disciplines are the same
relation** (§3 "Erasure and the theorems"): a record value whose field list is
typed against a row selects, at the first `ℓ`, the value whose type is the row's
first-occurrence type of `ℓ`. This is the judgment-level version of the §5.3
identity, before any equation discharge. -/
theorem record_first_occ {Γ : Ctx} {CEnv : CtorEnv} {Δ : Store} {R : Rigid}
    {fs : List (Label × Expr)} {r : Row} :
    RecordHasType Γ CEnv Δ R fs r ->
    ∀ (ℓ : Label) (v : Expr) (t : Ty),
      firstOccurrence fs ℓ = some v -> firstType r ℓ = some t -> HasType Γ CEnv Δ R v t := by
  intro h
  induction h with
  | nil =>
      intro ℓ v t hf ht
      cases hf
  | openTail ρ =>
      intro ℓ v t hf ht
      cases hf
  | cons hv hrest ih =>
      rename_i hℓ hv' ht' hfs hr'
      intro ℓ v t hf ht
      by_cases hℓe : hℓ = ℓ
      · subst hℓ
        have hv'' : hv' = v := by simpa [firstOccurrence] using hf
        have ht'' : ht' = t := by simpa [firstType] using ht
        rw [← hv'', ← ht'']
        exact hv
      · have hf' : firstOccurrence hfs ℓ = some v := by simpa [firstOccurrence, hℓe] using hf
        have ht'' : firstType hr' ℓ = some t := by simpa [firstType, hℓe] using ht
        exact ih ℓ v t hf' ht''

/-- The dynamic first-occurrence label set equals the static row domain (the
`contains` relation Typing.lean already has). This is the domain-level bridge the
UPDATE case needs. -/
theorem record_domain {Γ : Ctx} {CEnv : CtorEnv} {Δ : Store} {R : Rigid}
    {fs : List (Label × Expr)} {r : Row} :
    RecordHasType Γ CEnv Δ R fs r -> ∀ x, containsLabel fs x ↔ contains x r := by
  intro h
  induction h with
  | nil => intro x; simp [containsLabel, contains]
  | openTail ρ => intro x; simp [containsLabel, contains]
  | cons hv hrest ih =>
      intro x
      unfold containsLabel contains
      have ihx := ih x
      constructor
      · intro hx
        rcases hx with hx | hx
        · left; exact hx
        · right; exact ihx.mp hx
      · intro hx
        rcases hx with hx | hx
        · left; exact hx
        · right; exact ihx.mpr hx

--------------------------------------------------------------------------------
-- 5. H1 at the full grammar: the equation's head is the first occurrence
--------------------------------------------------------------------------------

/-- **H1 (no-shadow), restated at the FULL `Row`.** If the known prefix `r`
reaches its tail `ρ` without `ℓ` (so `firstType r ℓ = none`) and `ρ` is expanded
through the equation `{ ℓ : t' | ρ'' }`, then the FIRST occurrence of `ℓ` in the
expanded row is exactly the equation's head, of type `t'`. This is the full-`Ty`
counterpart of RowGadt's `h1_no_shadow` (RowGadt's minimal `Row` is a different
object — the drift note in Typing.lean's header). -/
theorem firstType_subst_rowvar (r : Row) (ρ : RowVar) (ℓ : Label) (t' : Ty) (ρ'' : RowVar) :
    tailVar r = some ρ -> firstType r ℓ = none ->
    firstType (substRowVarRow ρ (Row.field ℓ t' (Row.var ρ'')) r) ℓ = some t' := by
  exact (Row.rec (motive_1 := fun _ => True)
      (motive_2 := fun r =>
        ∀ (ρ : RowVar) (ℓ : Label) (t' : Ty) (ρ'' : RowVar),
          tailVar r = some ρ -> firstType r ℓ = none ->
          firstType (substRowVarRow ρ (Row.field ℓ t' (Row.var ρ'')) r) ℓ = some t')
      (motive_3 := fun _ => True)
      (fun a => by trivial)
      (fun n ts ih => by trivial)
      (fun a b iha ihb => by trivial)
      (fun ts ih => by trivial)
      (fun r' ih => by trivial)
      (fun B t iht => by trivial)
      (fun ρ ℓ t' ρ'' htail hnot => by simp [tailVar] at htail)
      (fun l t r' ihTy ihRow => by
        intro ρ ℓ t' ρ'' htail hnot
        by_cases hℓ : l = ℓ
        · have : firstType (Row.field l t r') ℓ = some t := by simp [firstType, hℓ]
          rw [this] at hnot
          cases hnot
        · have htail' : tailVar r' = some ρ := by simpa [tailVar] using htail
          have hnot' : firstType r' ℓ = none := by simpa [firstType, hℓ] using hnot
          have ih' := ihRow ρ ℓ t' ρ'' htail' hnot'
          simp [substRowVarRow, firstType, hℓ, ih'])
      (fun ρv => by
        intro ρ ℓ t' ρ'' htail hnot
        have hρ : ρv = ρ := by simpa [tailVar] using htail
        subst ρv
        simp [substRowVarRow, firstType])
      (by trivial)
      (fun h tl ihh iht => by trivial)
      r) ρ ℓ t' ρ''

--------------------------------------------------------------------------------
-- 6. SELECT preservation
--------------------------------------------------------------------------------

/-- **Field-projection soundness of the abstract unifier** (Stage-4 obligation,
alongside `Unifies`/`Captures`). Unifying `{ r }` with `{ ℓ : a | β }` relates
`a` to the type of `r`'s FIRST occurrence of `ℓ` — the row-rewrite soundness
property of Leijen's unifier (expose the head, unify the exposed type). The plain
R-SEL preservation case needs exactly this; the discharged `selDisch` case and
update do NOT (their result types are read syntactically). -/
axiom unifies_field_projection (R : Rigid) (r : Row) (ℓ : Label) (a : TyVar) (β : RowVar) (tᵢ : Ty) :
    Unifies R (Ty.record r) (Ty.record (Row.field ℓ (Ty.tvar a) (Row.var β))) ->
    firstType r ℓ = some tᵢ ->
    Unifies R (Ty.tvar a) tᵢ

/-- **R-SEL preserves (plain, no discharge).** If the record value's first `ℓ`
is `v` and its static row has first-occurrence type `tᵢ` at `ℓ`, then `v : tᵢ`;
the syntactic result type `a` is the unifier-identified field type
(`Unifies R a tᵢ`, via the field-projection obligation). The result is typed by
the SELECTED FIELD'S TYPE, and the `a`-connection is exactly the constraint the
unifier records (this is the constraint-based reading of T2's `t' = θ(t)`). -/
theorem sel_preserves {Γ : Ctx} {CEnv : CtorEnv} {Δ : Store} {R : Rigid}
    {fs : List (Label × Expr)} {r : Row} {ℓ : Label} {v : Expr}
    {a : TyVar} {β : RowVar} {tᵢ : Ty} :
    RecordHasType Γ CEnv Δ R fs r ->
    firstType r ℓ = some tᵢ ->
    firstOccurrence fs ℓ = some v ->
    Unifies R (Ty.record r) (Ty.record (Row.field ℓ (Ty.tvar a) (Row.var β))) ->
    HasType Γ CEnv Δ R v tᵢ ∧ Unifies R (Ty.tvar a) tᵢ := by
  intro hrec hft hocc hU
  constructor
  · exact record_first_occ hrec ℓ v tᵢ hocc hft
  · exact unifies_field_projection R r ℓ a β tᵢ hU hft

/-- **R-SEL-DISCH preserves (the DISCHARGED case — the heart of the refinement).**
A selection licensed by the branch equation `ρ ≐ { ℓ : t' | ρ'' } ∈ Δ` (read via
`rowEqFor`, i.e. the discharge) reduces by FIRST-OCCURRENCE lookup; when `ℓ` is
not shadowed in the known prefix `r` and the record's closed type is the
expansion of `r` through the equation, the dynamic first occurrence has EXACTLY
the equation's head type `t'` — no unifier axiom, the result type is read
syntactically off the discharge. This is the selection half of §4's "the
equation's head is the first occurrence under the swap-preserving rewrite". -/
theorem selDisch_preserves {Γ : Ctx} {CEnv : CtorEnv} {Δ : Store} {R : Rigid}
    {fs : List (Label × Expr)} {r : Row} {ℓ : Label} {ρ ρ'' : RowVar} {t' : Ty} {v : Expr} :
    rowEqFor Δ ρ = some (Row.field ℓ t' (Row.var ρ'')) ->
    tailVar r = some ρ ->
    firstType r ℓ = none ->
    RecordHasType Γ CEnv Δ R fs (substRowVarRow ρ (Row.field ℓ t' (Row.var ρ'')) r) ->
    firstOccurrence fs ℓ = some v ->
    HasType Γ CEnv Δ R v t' := by
  intro heq htail hnot hrec hocc
  have hft : firstType (substRowVarRow ρ (Row.field ℓ t' (Row.var ρ'')) r) ℓ = some t' :=
    firstType_subst_rowvar r ρ ℓ t' ρ'' htail hnot
  exact record_first_occ hrec ℓ v t' hocc hft

--------------------------------------------------------------------------------
-- 7. UPDATE preservation (the easy, discharge-free case)
--------------------------------------------------------------------------------

/-- **Restrict removes exactly the first occurrence, domain-wise** — the full-`Ty`
restatement of Update.lean's `restrict_domain`. If `restrict r ℓ = some (t₀, r')`
then `r`'s domain is exactly `{ℓ} ∪ dom(r')` (first occurrence removed; duplicate
`ℓ`s retained). -/
theorem restrict_domain_ty (r : Row) (ℓ : Label) :
    ∀ t₀ r', restrict r ℓ = some (t₀, r') → ∀ x, contains x r ↔ (x = ℓ ∨ contains x r') := by
  exact (Row.rec (motive_1 := fun _ => True)
      (motive_2 := fun r =>
        ∀ t₀ r', restrict r ℓ = some (t₀, r') → ∀ x, contains x r ↔ (x = ℓ ∨ contains x r'))
      (motive_3 := fun _ => True)
      (fun a => by trivial)
      (fun n ts ih => by trivial)
      (fun a b iha ihb => by trivial)
      (fun ts ih => by trivial)
      (fun r' ih => by trivial)
      (fun B t iht => by trivial)
      (by intro t₀ r' h; simp [restrict] at h)
      (fun l t rtail ihTy ihRow => by
        intro t₀ r' h
        unfold restrict at h
        by_cases hl : l = ℓ
        · subst l
          simp at h
          rcases h with ⟨rfl, rfl⟩
          intro x
          simp [contains]
        · simp [hl] at h
          cases hrestrict : restrict rtail ℓ with
          | none => simp [hrestrict] at h
          | some p =>
              rcases p with ⟨t'', r''⟩
              simp [hrestrict] at h
              rcases h with ⟨rfl, rfl⟩
              intro x
              have ih' : contains x rtail ↔ (x = ℓ ∨ contains x r'') := ihRow t'' r'' hrestrict x
              simp [contains]
              constructor
              · intro hx
                rcases hx with hx | hx
                · exact Or.inr (Or.inl hx)
                · rcases (ih'.mp hx) with hx | hx
                  · exact Or.inl hx
                  · exact Or.inr (Or.inr hx)
              · intro hx
                rcases hx with hx | hx
                · exact Or.inr (ih'.mpr (Or.inl hx))
                · rcases hx with hx | hx
                  · exact Or.inl hx
                  · exact Or.inr (ih'.mpr (Or.inr hx)))
      (fun a => by intro t₀ r' h; simp [restrict] at h)
      (by trivial)
      (fun h tl ihh iht => by trivial)
      r)

/-- **UPDATE IS DOMAIN-PRESERVING** (the paper's §7 headline, at the full `Ty`).
When `ℓ` is present (`restrict r ℓ = some (t₀, r')`), the update result
`{ ℓ : t_v | r' }` has EXACTLY the same domain as the argument row `r` —
restrict-then-re-prepend never extends the domain. This is Update.lean's
`update_domain_preserving` restated for the full grammar. -/
theorem update_domain_preserving_ty (r : Row) (ℓ : Label) (t_v t₀ : Ty) (r' : Row)
    (h : restrict r ℓ = some (t₀, r')) :
    ∀ x, contains x (Row.field ℓ t_v r') ↔ contains x r := by
  intro x
  have hd := restrict_domain_ty r ℓ t₀ r' h x
  simp [contains]
  exact hd.symm

/-- **R-UPD preserves (no discharge at all — the paper's key-5 claim, dynamic
half).** The reduction `{ v | ℓ = v' } → { (ℓ,v') :: v }` (cons-prepend-shadow)
produces a record whose first-occurrence DOMAIN equals the static result row
`{ ℓ : t_v | r' }` — and therefore (by `update_domain_preserving_ty`) equals the
original domain `r`. No `rowEqFor` read, no `substRowVarRow`, no `Unifies`
field-projection obligation: update never consults the store and never changes
the domain, so it is sound under refinement with nothing discharged. The static
(dynamic) correspondence is `record_domain` + `restrict_domain_ty`. The new head
value's type `t_v` is a carried premise (`HasType … v t_v`), unchanged by the
step. -/
theorem upd_preserves {Γ : Ctx} {CEnv : CtorEnv} {Δ : Store} {R : Rigid}
    {fs : List (Label × Expr)} {r : Row} {ℓ : Label} {v : Expr} {t_ℓ t_v : Ty} {r' : Row} :
    RecordHasType Γ CEnv Δ R fs r ->
    restrict r ℓ = some (t_ℓ, r') ->
    HasType Γ CEnv Δ R v t_v ->
    ∀ x, containsLabel ((ℓ, v) :: fs) x ↔ contains x (Row.field ℓ t_v r') := by
  intro hrec hrest hv x
  unfold containsLabel contains
  have hd1 : containsLabel fs x ↔ contains x r := record_domain hrec x
  have hd2 : contains x r ↔ (x = ℓ ∨ contains x r') := restrict_domain_ty r ℓ t_ℓ r' hrest x
  constructor
  · intro hx
    rcases hx with hx | hx
    · exact Or.inl hx
    · exact hd2.mp (hd1.mp hx)
  · intro hx
    rcases hx with hx | hx
    · exact Or.inl hx
    · exact Or.inr (hd1.mpr (hd2.mpr (Or.inr hx)))

--------------------------------------------------------------------------------
-- 8. The two-tier rule: Tier-T coerces (soundly), Tier-R is terminal
--------------------------------------------------------------------------------

mutual
  /-- **Substitution fixes a type that does not mention the substituted
  variable.** `a := τ` is the identity on any `t` that has no free `a` (the
  general form; the occurs-guard `¬ fvTy τ (Var.ty a)` is the `t := τ` instance
  below). Proved by mutual induction over `Ty` / `Row` / `List Ty` (the three-way
  recursion of the full grammar). -/
  theorem substTyVar_fixes (a : TyVar) (τ : Ty) (t : Ty) :
      ¬ fvTy t (Var.ty a) -> substTyVar a τ t = t := by
    cases t with
    | tvar b =>
        intro h
        by_cases hba : b = a
        · subst b
          have : fvTy (Ty.tvar a) (Var.ty a) := by simp [fvTy]
          exact False.elim (h this)
        · simp [substTyVar, hba]
    | tcon n ts =>
        intro h
        have hts : ¬ fvTyList ts (Var.ty a) := by intro htl; exact h htl
        simp [substTyVar, substTyVarList_fixes a τ ts hts]
    | fn s t' =>
        intro h
        have hs : ¬ fvTy s (Var.ty a) := by intro hsv; exact h (Or.inl hsv)
        have ht' : ¬ fvTy t' (Var.ty a) := by intro htv; exact h (Or.inr htv)
        simp [substTyVar, substTyVar_fixes a τ s hs, substTyVar_fixes a τ t' ht']
    | tup ts =>
        intro h
        have hts : ¬ fvTyList ts (Var.ty a) := by intro htl; exact h htl
        simp [substTyVar, substTyVarList_fixes a τ ts hts]
    | record r =>
        intro h
        simp [substTyVar, substTyVarRow_fixes a τ r h]
    | poly B t =>
        intro h
        by_cases hb : Var.ty a ∈ B
        · simp [substTyVar, hb]
        · have ht : ¬ fvTy t (Var.ty a) := fun hf => h ⟨hf, hb⟩
          simp [substTyVar, hb, substTyVar_fixes a τ t ht]
  theorem substTyVarRow_fixes (a : TyVar) (τ : Ty) (r : Row) :
      ¬ fvRow r (Var.ty a) -> substTyVarRow a τ r = r := by
    cases r with
    | empty => intro h; simp [substTyVarRow]
    | field l t r' =>
        intro h
        have ht : ¬ fvTy t (Var.ty a) := by intro htv; exact h (Or.inl htv)
        have hr' : ¬ fvRow r' (Var.ty a) := by intro hrv; exact h (Or.inr hrv)
        simp [substTyVarRow, substTyVar_fixes a τ t ht, substTyVarRow_fixes a τ r' hr']
    | var ρ => intro h; simp [substTyVarRow]
  theorem substTyVarList_fixes (a : TyVar) (τ : Ty) (ts : List Ty) :
      ¬ fvTyList ts (Var.ty a) -> ts.map (substTyVar a τ) = ts := by
    cases ts with
    | nil => intro h; rfl
    | cons h tl =>
        intro h'
        have hh : ¬ fvTy h (Var.ty a) := by intro hhv; exact h' (Or.inl hhv)
        have htl : ¬ fvTyList tl (Var.ty a) := by intro hlv; exact h' (Or.inr hlv)
        simp [List.map_cons, substTyVar_fixes a τ h hh, substTyVarList_fixes a τ tl htl]
end

/-- **The occurs-guard makes the coercion a fixpoint on its image.** With
`¬ fvTy τ (Var.ty a)`, substituting `a := τ` into `τ` is the identity — the
coercion does not loop (`a` cannot occur in its own replacement). This is the
soundness content of Tier-T's occurs-guard (the doc's `a ∉ fv(τ)`). -/
theorem substTyVar_occurs_guard (a : TyVar) (τ : Ty) :
    ¬ fvTy τ (Var.ty a) -> substTyVar a τ τ = τ :=
  substTyVar_fixes a τ τ

/-- **The coercion reads the refined variable as its value.** `a := τ` maps the
variable `a` to `τ` (definitional). This is "Tier-T coerces the genuinely SAME
value at the refined type": under the equation `a ≐ τ`, a value of type `a` IS a
value of type `τ`, and `substTyVar a τ` is exactly that re-reading, extended
structurally by `substTyVar_fixes`. -/
theorem substTyVar_var_eq (a : TyVar) (τ : Ty) : substTyVar a τ (Ty.tvar a) = τ := by
  simp [substTyVar]

/-- **The verdict asymmetry, made a theorem.** A branch-result derivation
concluding `ok` has its last rule `tier_plain` (a plain unification) or `tier_T`
(the recursing TYPE coercion) — NEVER `tier_R`. Inversion on `Result … ok` exposes
no row equation, so a ROW equation can never discharge a result to `ok`: Tier-R is
terminal. (The `tier_R` constructor concludes `Verdict.escape`, which the index
`Verdict.ok` structurally excludes — the asymmetry is in the verdict INDEX.) -/
theorem ok_reachable_only_via_ty {Δ : Store} {R : Rigid} {t_b t_r : Ty} :
    Result Δ R t_b t_r Verdict.ok ->
    (Unifies R t_b t_r) ∨
    (∃ a τ, tyEqFor Δ a = some τ ∧ ¬ isRecordTy τ ∧ ¬ fvTy τ (Var.ty a) ∧
       Result Δ R (substTyVar a τ t_b) (substTyVar a τ t_r) Verdict.ok) := by
  intro h
  cases h with
  | tier_plain hU => exact Or.inl hU
  | tier_T a τ heq hnotrow hocc hrec => exact Or.inr ⟨a, τ, heq, hnotrow, hocc, hrec⟩

/-- **Tier-T is productive: the recursing case can still conclude `ok`.** If the
coerced re-check (`t_b[a:=τ]` vs `t_r[a:=τ]`) concludes `ok`, so does the original
result — the coercion (a genuine retyping, `substTyVar_var_eq` + the occurs-guard)
never turns an `ok` into anything else. This is the PRESERVED (recursing) tier. -/
theorem tier_T_ok {Δ : Store} {R : Rigid} {t_b t_r : Ty} (a : TyVar) (τ : Ty) :
    tyEqFor Δ a = some τ -> ¬ isRecordTy τ -> ¬ fvTy τ (Var.ty a) ->
    Result Δ R (substTyVar a τ t_b) (substTyVar a τ t_r) Verdict.ok ->
    Result Δ R t_b t_r Verdict.ok := by
  intro heq hnotrow hocc hrec
  exact Result.tier_T a τ heq hnotrow hocc hrec

--------------------------------------------------------------------------------
-- 9. Stage-2 carryover, honestly accounted
--------------------------------------------------------------------------------

/-
WHAT THIS STAGE USES FROM STAGE 2, AND WHAT IT DOES NOT:

  * `rowEqFor` / `substRowVarRow` / `tailVar` / `equationBody` (Typing.lean) are
    USED by `selDisch_preserves` via `firstType_subst_rowvar` — the discharge is
    read syntactically off the store, not re-derived.
  * The store weakening (`weakening_right_ty` / `weakening_right_br`,
    TypingStore) and `result_weakening_right` enter ONLY through §12, in the one
    form they are true: RIGHT-append by a `Δ'` that refines no row tail
    (`hΔ'`). Every reduction in `Step` is STORE-INVARIANT (no `Step` constructor
    introduces a new equation or crosses a branch boundary), so no weakening is
    needed for a record step itself. NOTE the direction, because it bounds what
    the instantiation can buy: a branch's captured store is PREPENDED
    (`Δᵢ ++ Δ`), LEFT-append is FALSE (TypingStore §1), and `hΔ'` fails outright
    for a `Δ'` carrying row equations — so weakening cannot transport a record
    derivation OUT of a branch that refined a row tail. That asymmetry is why
    R-CASE's "no escape" is a rule SHAPE, not a theorem (TypingStore §4).
  * `GeneralizesRespectsRefined` is NOT used here, because no `Step` reduction
    touches `let`. R-LET has now been FIXED: Typing.lean's `letR` carries the
    `GeneralizesRespectsRefined` premise, so a refined tail of Δ is never
    quantified (the let-laundering hole stage 2 PROVED is closed at the rule).
    This stage still neither uses nor needs it; a full T2 touching `let` must
    preserve the corrected premise, not prove preservation around the
    known-unsound rule.
  * `Unifies` / `Captures` are the stage-1 axioms; `unifies_field_projection`
    (this file) is the ONE new parameter the plain R-SEL case needs. Stage 4 must
    instantiate all three with SOUND relations. The discharged `selDisch`, the
    update case, and the two-tier lemmas depend on NO unifier axiom.
-/

--------------------------------------------------------------------------------
-- 10. The Step-wired preservation statements (if `e → e'`, then …)
--------------------------------------------------------------------------------

/-- **R-SEL preservation, wired to the reduction.** If the selection reduces by
FIRST-OCCURRENCE lookup (`Step.sel`), the reduced value is typed at the selected
field's type `tᵢ`, and `a` is the unifier-identified result (the field-projection
obligation). -/
theorem sel_step_preserves {Γ : Ctx} {CEnv : CtorEnv} {Δ : Store} {R : Rigid}
    {fs : List (Label × Expr)} {r : Row} {ℓ : Label} {v : Expr} {a : TyVar} {β : RowVar} {tᵢ : Ty} :
    Step (Expr.sel (Expr.record fs) ℓ) v ->
    RecordHasType Γ CEnv Δ R fs r ->
    firstType r ℓ = some tᵢ ->
    Unifies R (Ty.record r) (Ty.record (Row.field ℓ (Ty.tvar a) (Row.var β))) ->
    HasType Γ CEnv Δ R v tᵢ ∧ Unifies R (Ty.tvar a) tᵢ := by
  intro hstep hrec hft hU
  cases hstep with
  | sel fs' ℓ' v' hocc => exact sel_preserves hrec hft hocc hU

/-- **R-SEL-DISCH preservation, wired to the reduction.** If the discharged
selection reduces, the reduced value is typed at EXACTLY the equation's head type
`t'` (no unifier axiom — the result type is read off the discharge). -/
theorem selDisch_step_preserves {Γ : Ctx} {CEnv : CtorEnv} {Δ : Store} {R : Rigid}
    {fs : List (Label × Expr)} {r : Row} {ℓ : Label} {ρ ρ'' : RowVar} {t' : Ty} {v : Expr} :
    Step (Expr.sel (Expr.record fs) ℓ) v ->
    rowEqFor Δ ρ = some (Row.field ℓ t' (Row.var ρ'')) ->
    tailVar r = some ρ ->
    firstType r ℓ = none ->
    RecordHasType Γ CEnv Δ R fs (substRowVarRow ρ (Row.field ℓ t' (Row.var ρ'')) r) ->
    HasType Γ CEnv Δ R v t' := by
  intro hstep heq htail hnot hrec
  cases hstep with
  | sel fs' ℓ' v' hocc => exact selDisch_preserves heq htail hnot hrec hocc

/-- **R-UPD preservation, wired to the reduction.** If the update reduces by
cons-prepend-shadow (`Step.upd`), the result record's first-occurrence DOMAIN
equals the static result row `{ ℓ : t_v | r' }` — with no discharge and no
unifier obligation. -/
theorem upd_step_preserves {Γ : Ctx} {CEnv : CtorEnv} {Δ : Store} {R : Rigid}
    {fs : List (Label × Expr)} {r : Row} {ℓ : Label} {v : Expr} {t_ℓ t_v : Ty} {r' : Row} :
    Step (Expr.upd (Expr.record fs) ℓ v) (Expr.record ((ℓ, v) :: fs)) ->
    RecordHasType Γ CEnv Δ R fs r ->
    restrict r ℓ = some (t_ℓ, r') ->
    HasType Γ CEnv Δ R v t_v ->
    ∀ x, containsLabel ((ℓ, v) :: fs) x ↔ contains x (Row.field ℓ t_v r') := by
  intro hstep hrec hrest hv
  cases hstep with
  | upd fs' ℓ' v' => exact upd_preserves hrec hrest hv

--------------------------------------------------------------------------------
-- 11. R-UPD-DISCH preservation (the DISCHARGED update)
--------------------------------------------------------------------------------

/-- **The prepend law: update's reduced record is typed at the prepended row.**
`Step.upd` is cons-prepend-shadow, so the reduced record is typed against
`{ ℓ : t_v | r }` — head to head — whenever the base record is typed at `r` and
the new value at `t_v`. This is `RecordHasType`'s `cons` rule read dynamically;
it consults NO store and NO equation, which is precisely the update-is-safe
half of the paper's §7 (update consumes nothing). -/
theorem upd_prepend_preserves {Γ : Ctx} {CEnv : CtorEnv} {Δ : Store} {R : Rigid}
    {fs : List (Label × Expr)} {r : Row} {ℓ : Label} {v : Expr} {t_v : Ty} :
    RecordHasType Γ CEnv Δ R fs r ->
    HasType Γ CEnv Δ R v t_v ->
    ∀ (x : Label) (w : Expr) (t : Ty),
      firstOccurrence ((ℓ, v) :: fs) x = some w ->
      firstType (Row.field ℓ t_v r) x = some t -> HasType Γ CEnv Δ R w t := by
  intro hrec hv x w t hocc hft
  by_cases hx : ℓ = x
  · have hocc' : firstOccurrence ((ℓ, v) :: fs) ℓ = some w := by simpa [hx] using hocc
    have hft' : firstType (Row.field ℓ t_v r) ℓ = some t := by simpa [hx] using hft
    have hw : v = w := by simpa [firstOccurrence] using hocc'
    have ht : t_v = t := by simpa [firstType] using hft'
    rw [← hw, ← ht]
    exact hv
  · have hocc' : firstOccurrence fs x = some w := by
      simpa [firstOccurrence, hx] using hocc
    have hft' : firstType r x = some t := by simpa [firstType, hx] using hft
    exact record_first_occ hrec x w t hocc' hft'

/-- **Substitution moves the equation's labels, not the row's own.** Under
`tailVar r = some ρ`, the label set of `r[ρ := { ℓ : t | ρ'' }]` is exactly the
label set of `r` plus `ℓ`: the substitution rewrites the KNOWN prefix's field
TYPES only, and its body carries `ℓ` as its sole field. (This is the domain half
of §11 — no field type is compared, so no substitution lemma is needed.) -/
theorem contains_substRowVarRow (r : Row) (ρ : RowVar) (ℓ : Label) (t : Ty)
    (ρ'' : RowVar) :
    tailVar r = some ρ ->
    ∀ x, contains x (substRowVarRow ρ (Row.field ℓ t (Row.var ρ'')) r)
          ↔ (contains x r ∨ x = ℓ) := by
  refine Row.rec (motive_1 := fun _ => True)
      (motive_2 := fun r => tailVar r = some ρ ->
        ∀ x, contains x (substRowVarRow ρ (Row.field ℓ t (Row.var ρ'')) r)
              ↔ (contains x r ∨ x = ℓ))
      (motive_3 := fun _ => True)
      (fun a => by trivial)
      (fun n ts ih => by trivial)
      (fun a b iha ihb => by trivial)
      (fun ts ih => by trivial)
      (fun r' ih => by trivial)
      (fun B t' iht => by trivial)
      (fun htail => by simp [tailVar] at htail)
      (fun l t' r' ihTy ihRow => by
        intro htail x
        have htail' : tailVar r' = some ρ := by simpa [tailVar] using htail
        have ih := ihRow htail' x
        simp [substRowVarRow, contains, ih, or_assoc])
      (fun ρv => by
        intro htail x
        have hρ : ρv = ρ := by simpa [tailVar] using htail
        subst hρ
        simp [substRowVarRow, contains])
      (by trivial)
      (fun h tl ihh iht => by trivial)
      r

/-- **R-UPD-DISCH preserves (the DISCHARGED update — the record rule that had
no preservation theorem).** A record UPDATE whose label is not in the KNOWN
prefix but whose base row's tail `ρ` is refined by the branch equation
`ρ ≐ { ℓ : t' | ρ'' }` reduces by cons-prepend-shadow (`Step.upd`), and the
reduced record agrees with the discharged result row
`r[ρ := { ℓ : t_v | ρ'' }]` on the two facts a discharge can state without a
substitution lemma:

  * the FIRST occurrence of `ℓ` in the discharged row is the NEW head, at the
    new value's own type `t_v` — the value does not have to match the equation's
    STORED head type `t'` (compare R-UPD's `Unifies t_v t_ℓ`; the stored `t'`
    is the abstract row's reading, and the equation is read, never consumed);
  * the dispatched row's DOMAIN is the prepended row's domain — i.e. update
    under the refinement EXTENDS the abstract `ρ`'s domain by exactly `ℓ` and
    changes nothing else.

THE HYPOTHESIS THAT MATTERS: `firstType r ℓ = none`. It is the implementation's
`restrictField`-fails precondition (`Type/Infer.elm` `dischargeSetterM` :3083,
reached only where `restrictField` :3168 fails — measured on this tree; the
calculus doc's R-UPD-DISCH prints the same as `restrict(known, ℓ) fails`, §2.4),
and it is now the RULE's own premise too: `HasType.updDisch` carries it (the
stage-3 fix round; `HasType.selDisch` likewise). The theorem repeats it because
its record premise is stated separately from the rule application. WITHOUT it
the conclusion is FALSE: with `ℓ` already in the known prefix the rule's result
row's first `ℓ` is the PREFIX occurrence's type, while the runtime's first `ℓ`
is the new value (§13 pins the divergence).

WHAT THE PROOF RESTS ON, named because a previous round's commit message got it
wrong: `firstType_subst_rowvar` (the equation's head is the expanded row's first
`ℓ`), `contains_substRowVarRow` (substitution's label set) and `record_domain`
(static domain = dynamic label set). It does NOT use `upd_prepend_preserves` —
that is R-UPD's prepend law, used by §12.

RESIDUE (named, not papered over): for a label `x ≠ ℓ` that `r`'s prefix
already carries, the discharged row's field type is the SUBSTITUTED one
(`substRowVar ρ … t_x`), so lifting that field's value to the discharged row is
exactly Stage 4's substitution lemma; §11 proves the un-substituted version
(`upd_prepend_preserves`, at `{ ℓ : t_v | r }`). -/
theorem updDisch_preserves {Γ : Ctx} {CEnv : CtorEnv} {Δ : Store} {R : Rigid}
    {fs : List (Label × Expr)} {r : Row} {ℓ : Label} {ρ ρ'' : RowVar} {t' : Ty}
    {v : Expr} {t_v : Ty} :
    rowEqFor Δ ρ = some (Row.field ℓ t' (Row.var ρ'')) ->
    tailVar r = some ρ ->
    firstType r ℓ = none ->
    RecordHasType Γ CEnv Δ R fs r ->
    HasType Γ CEnv Δ R v t_v ->
    firstType (substRowVarRow ρ (Row.field ℓ t_v (Row.var ρ'')) r) ℓ = some t_v ∧
    (∀ x, contains x (substRowVarRow ρ (Row.field ℓ t_v (Row.var ρ'')) r)
          ↔ contains x (Row.field ℓ t_v r)) ∧
    (∀ x, containsLabel ((ℓ, v) :: fs) x
          ↔ contains x (substRowVarRow ρ (Row.field ℓ t_v (Row.var ρ'')) r)) := by
  intro _heq htail hnot hrec _hv
  refine ⟨?_, ?_, ?_⟩
  · exact firstType_subst_rowvar r ρ ℓ t_v ρ'' htail hnot
  · intro x
    have hsub := contains_substRowVarRow r ρ ℓ t_v ρ'' htail x
    have hpre : contains x (Row.field ℓ t_v r) ↔ (contains x r ∨ x = ℓ) := by
      simp [contains, Or.comm]
    exact hsub.trans hpre.symm
  · intro x
    have hd := record_domain hrec x
    have hsub := contains_substRowVarRow r ρ ℓ t_v ρ'' htail x
    unfold containsLabel
    rw [hd, hsub]
    exact Or.comm

/-- **R-UPD-DISCH preservation, wired to the reduction.** If the discharged
update reduces by cons-prepend-shadow (`Step.upd`), §11's correspondence holds
for the reduced record. -/
theorem updDisch_step_preserves {Γ : Ctx} {CEnv : CtorEnv} {Δ : Store} {R : Rigid}
    {fs : List (Label × Expr)} {r : Row} {ℓ : Label} {ρ ρ'' : RowVar} {t' : Ty}
    {v : Expr} {t_v : Ty} :
    Step (Expr.upd (Expr.record fs) ℓ v) (Expr.record ((ℓ, v) :: fs)) ->
    rowEqFor Δ ρ = some (Row.field ℓ t' (Row.var ρ'')) ->
    tailVar r = some ρ ->
    firstType r ℓ = none ->
    RecordHasType Γ CEnv Δ R fs r ->
    HasType Γ CEnv Δ R v t_v ->
    firstType (substRowVarRow ρ (Row.field ℓ t_v (Row.var ρ'')) r) ℓ = some t_v ∧
    (∀ x, contains x (substRowVarRow ρ (Row.field ℓ t_v (Row.var ρ'')) r)
          ↔ contains x (Row.field ℓ t_v r)) ∧
    (∀ x, containsLabel ((ℓ, v) :: fs) x
          ↔ contains x (substRowVarRow ρ (Row.field ℓ t_v (Row.var ρ'')) r)) := by
  intro hstep heq htail hnot hrec hv
  cases hstep with
  | upd fs' ℓ' v' => exact updDisch_preserves heq htail hnot hrec hv

--------------------------------------------------------------------------------
-- 12. The store lemmas, instantiated: RIGHT-extension of the store
--------------------------------------------------------------------------------

/- WHY THIS IS THE ONLY FORM AVAILABLE (and what it does NOT buy).
`weakening_right_ty`/`weakening_right_br` are RIGHT-append lemmas with a
side condition — `hΔ' : ∀ r, ¬ InsertionRejected Δ' r`, i.e. Δ' refines no row
tail — and `result_weakening_right` is the unconditional twin for R-RESULT. The
record reductions in `Step` are STORE-INVARIANT, so a record step needs neither;
what they buy is the shape a branch BODY has when the enclosing store is
extended: the body's typing and its branch-result check must both survive
`Δ ++ Δ'`. `record_weakening_right` is the record-literal relation's arm of
`weakening_right_ty` (the relation `HasType` has no constructor for, §3's
finding), and §12's theorem composes the two lemmas at the same Δ'.

THE LIMIT, stated because the brief for this stage named branch-local
refinement: a branch's captured store is PREPENDED (`Δᵢ ++ Δ`, TypingStore's
`HasTypeBranches.cons`), and left append is FALSE (TypingStore §1), while `hΔ'`
is unsatisfiable for a Δ' that carries ROW equations. So this instantiation
covers a Δ' of TYPE equations only (a GADT index branch), and it can never
carry a record derivation OUT of a branch that refined a row tail. -/

/-- **The record-literal relation weakens on the right** — `RecordHasType`'s arm
of `weakening_right_ty`: each field's value weakens with the same `hΔ'`. -/
theorem record_weakening_right {Γ : Ctx} {CEnv : CtorEnv} {Δ : Store} {R : Rigid}
    {fs : List (Label × Expr)} {r : Row} (Δ' : Store)
    (hΔ' : ∀ r, ¬ InsertionRejected Δ' r) :
    RecordHasType Γ CEnv Δ R fs r -> RecordHasType Γ CEnv (Δ ++ Δ') R fs r := by
  intro h
  induction h with
  | nil => exact RecordHasType.nil
  | openTail ρ => exact RecordHasType.openTail ρ
  | cons hv _ ih => exact RecordHasType.cons (TypingStore.weakening_right_ty hΔ' hv) ih

/-- **The SELECT half of §12.** The discharged selection, checked at a store
extension: the field's value is typed at the equation's head type at `Δ ++ Δ'`
— the record's derivation weakens with `hΔ'` and the discharge is read
syntactically, so no unifier and no result check enters. INHABITED, not vacuous:
`r = Row.var ρ` with `fs = [(ℓ, v)]` at the substituted row `{ ℓ : t' | ρ'' }`
is a derivation (`cons hv (openTail ρ'')`), and §14's witness uses it. -/
theorem selDisch_preserves_under_extension {Γ : Ctx} {CEnv : CtorEnv} {Δ Δ' : Store}
    {R : Rigid} {fs : List (Label × Expr)} {r : Row} {ℓ : Label} {ρ ρ'' : RowVar}
    {t' : Ty} {v : Expr}
    (hΔ' : ∀ r, ¬ InsertionRejected Δ' r) :
    rowEqFor Δ ρ = some (Row.field ℓ t' (Row.var ρ'')) ->
    tailVar r = some ρ ->
    firstType r ℓ = none ->
    RecordHasType Γ CEnv Δ R fs (substRowVarRow ρ (Row.field ℓ t' (Row.var ρ'')) r) ->
    firstOccurrence fs ℓ = some v ->
    HasType Γ CEnv (Δ ++ Δ') R v t' := by
  intro _heq htail hnot hrec hocc
  have hft : firstType (substRowVarRow ρ (Row.field ℓ t' (Row.var ρ'')) r) ℓ = some t' :=
    firstType_subst_rowvar r ρ ℓ t' ρ'' htail hnot
  exact record_first_occ (record_weakening_right Δ' hΔ' hrec) ℓ v t' hocc hft

/-- **Update's prepend law and the branch-result check, under a store
extension.** `upd_prepend_preserves`'s statement (the record is typed at the
PREPENDED row `{ ℓ : t_v | r }`) survives `Δ ++ Δ'`, and the branch-result check
`Result Δ R t_b t_r Verdict.ok` survives it too. The record half needs `hΔ'`
(through `record_weakening_right` and `weakening_right_ty`); the result half is
UNCONDITIONAL (`result_weakening_right`) — the asymmetry stage 2 recorded.

NAMED FOR WHAT IT PROVES (a previous round called it
`upd_preserves_under_extension`, which reads as `upd_preserves`'s domain
statement at `Δ ++ Δ'`; it is not that — the first conjunct is the PREPEND law,
the convergence point of `Step.upd`). -/
theorem prepend_typing_and_result_preserve_under_extension {Γ : Ctx} {CEnv : CtorEnv} {Δ Δ' : Store}
    {R : Rigid} {fs : List (Label × Expr)} {r : Row} {ℓ : Label} {v : Expr}
    {t_v t_b t_r : Ty}
    (hΔ' : ∀ r, ¬ InsertionRejected Δ' r)
    (hrec : RecordHasType Γ CEnv Δ R fs r)
    (hv : HasType Γ CEnv Δ R v t_v)
    (hres : Result Δ R t_b t_r Verdict.ok) :
    (∀ (x : Label) (w : Expr) (t : Ty),
        firstOccurrence ((ℓ, v) :: fs) x = some w ->
        firstType (Row.field ℓ t_v r) x = some t ->
        HasType Γ CEnv (Δ ++ Δ') R w t) ∧
    Result (Δ ++ Δ') R t_b t_r Verdict.ok := by
  constructor
  · intro x w t hocc hft
    exact upd_prepend_preserves (record_weakening_right Δ' hΔ' hrec)
      (TypingStore.weakening_right_ty hΔ' hv) x w t hocc hft
  · exact TypingStore.result_weakening_right Δ Δ' R t_b t_r Verdict.ok hres

--------------------------------------------------------------------------------
-- 13. Statement vs implementation: the fidelity note, BOTH directions
--------------------------------------------------------------------------------

/-
THE SKELETON IS STRICTER THAN THE IMPLEMENTATION (safe, not faithful).
`Result` has no "rebuild" arm: `tier_R` fires on a refined head in EITHER type,
so a branch result that re-establishes the refined head's own row concludes
`escape` here, while the implementation ACCEPTS it legitimately via
`rebuildMatches` (`Type/Infer.elm` :4258 on this tree, the domain-preserving
rebuild, reached from `unifyResultM` :3781). No typing of the skeleton is
unsound because of the omission — nothing that should be refused is accepted —
but that ACCEPT is untypeable, so the record theorems above are stated for
derivations and never for a rebuild-accepted branch result. Keep the same honesty in the paper: the
mechanization is the safe direction, not the faithful one.

THE LOOSER DIRECTION IS CLOSED AT THE RULE (the stage-3 fix round). The two
DISCHARGED record rules originally omitted the implementation's absent-label
guard, and §11 had to carry it as a theorem hypothesis. `HasType.selDisch` and
`HasType.updDisch` now carry `firstType r ℓ = none` as a RULE premise
(Typing.lean; the pass-through in TypingStore's weakening arms is premise-only —
the guard mentions neither Δ nor R). That premise is exactly the printed
R-UPD-DISCH's `restrict(known, ℓ) fails` (§2.4) and exactly the implementation's
seat: `restrictField` fails, then `dischargeSetterM`
(`Type/Infer.elm`:3046 -> :3083; `restrictField` :3168). So the rules, the lemma
set and the paper now agree, and the guard is no longer an extra assumption
that a theorem has to carry.

WITHOUT IT THE RULE OVER-ACCEPTS, and concretely: let `r = { x : Int | ρ }` and
`ρ ≐ { x : Bool | ρ'' } ∈ Δ` (the label `x` in the known prefix AND in the
equation's head). The rule's result row is `r[ρ := { x : t_v | ρ'' }]`, whose
FIRST `x` is the prefix's `Int` — but the runtime's first `x` after
cons-prepend-shadow is the NEW value `v`, and the rule only requires
`Unifies t_v Bool`, so it would type a record whose first `x` is a `Bool` as one
whose first `x` is an `Int`. The guard removes the step: on this row
`firstType r "x" = some Int`, so the premise FAILS; the implementation takes the
R-UPD path (restrict SUCCEEDS) and `unifyM tv Int` REFUSES the Bool value. The
four facts below are machine-checked on that exact shape.

THE THIRD DIRECTION — update's pre-existing fields. §11 proves the discharged
update's NEW head and its DOMAIN; for a label `x ≠ ℓ` already in the known
prefix the discharged row's field type is the substituted one, so typing that
field's value at it is Stage 4's substitution lemma, not a record obligation.
`upd_prepend_preserves` states the same fact at the un-substituted prepended row
`{ ℓ : t_v | r }`, where it is complete.
-/


/-- **The rule's premise IS the implementation's precondition**: `firstType r ℓ`
walks exactly the KNOWN prefix that `restrict` walks, so "the prefix does not
carry `ℓ`" says the same thing in either spelling — and `restrictField`
(`Type/Infer.elm`:3168) is the `restrict` spelling. This is what licenses the
guard on `HasType.selDisch`/`updDisch` as the implementation's own condition. -/
theorem firstType_none_iff_restrict_none (r : Row) (ℓ : Label) :
    firstType r ℓ = none ↔ restrict r ℓ = none := by
  refine Row.rec (motive_1 := fun _ => True)
      (motive_2 := fun r => firstType r ℓ = none ↔ restrict r ℓ = none)
      (motive_3 := fun _ => True)
      (fun a => by trivial)
      (fun n ts ih => by trivial)
      (fun a b iha ihb => by trivial)
      (fun ts ih => by trivial)
      (fun r' ih => by trivial)
      (fun B t iht => by trivial)
      (by simp [firstType, restrict])
      (fun l t r' ihTy ihRow => by
        by_cases hl : l = ℓ
        · subst hl
          simp [firstType, restrict]
        · simp only [firstType, restrict, hl, ite_false]
          cases hres : restrict r' ℓ with
          | none =>
              have hf : firstType r' ℓ = none := ihRow.mpr hres
              simp [hf]
          | some p =>
              rcases p with ⟨t'', r''⟩
              have hf : ¬ firstType r' ℓ = none := fun h => by
                rw [ihRow.mp h] at hres
                cases hres
              simp [hf])
      (by simp [firstType, restrict])
      (by trivial)
      (fun h tl ihh iht => by trivial)
      r

/-- **The guard fails on §13's base row**: `r = { x : Int | ρ }` already carries
`x`, so `firstType r "x = none` is FALSE and the guarded discharge rule cannot
take the step. -/
example (ρ : RowVar) :
    firstType (Row.field "x" (Ty.tcon "Int" []) (Row.var ρ)) "x" = some (Ty.tcon "Int" []) := by
  simp [firstType]

/-- **And the implementation takes the OTHER path**: `restrict` SUCCEEDS on the
same row, exactly as `restrictField` does at `Infer.elm:3168`, so the update is
checked by R-UPD (`unifyM tv Int` then refuses a `Bool` value). -/
example (ρ : RowVar) :
    restrict (Row.field "x" (Ty.tcon "Int" []) (Row.var ρ)) "x"
      = some (Ty.tcon "Int" [], Row.var ρ) := by
  simp [restrict]

/-- What the UNGUARDED rule would have read: `r[ρ := { x : Bool | ρ'' }]`'s first
`x` is the known prefix's `Int` — the substituted body's `Bool` is shadowed by
the prefix, exactly as `firstType`'s first-match rule says. -/
example (ρ ρ'' : RowVar) :
    firstType (substRowVarRow ρ (Row.field "x" (Ty.tcon "Bool" []) (Row.var ρ''))
      (Row.field "x" (Ty.tcon "Int" []) (Row.var ρ))) "x" = some (Ty.tcon "Int" []) := by
  simp [firstType, substRowVarRow, substRowVar]

/-- The other side: at the PREPENDED row (what the reduction actually builds,
`{ x = v } :: fs`), the first `x` is the NEW field's type — the divergence the
guard removes. -/
example (r : Row) (t_v : Ty) :
    firstType (Row.field "x" t_v r) "x" = some t_v := by
  simp [firstType]

--------------------------------------------------------------------------------
-- 14. NON-VACUITY: an open-tail derivation and the theorems that consume it
--------------------------------------------------------------------------------

/- The review's F1 was that §11's theorems had ZERO instances: with `nil` as the
only base, every `RecordHasType` derivation was at a CLOSED row, so no
derivation could satisfy `tailVar r = some ρ`. `RecordHasType.openTail` is the
missing base; the two witnesses below DERIVE the hypotheses and apply the
theorems, so the statements are inhabited. `hv : HasType … v t_v` is the one
premise left as a parameter (a value's typing is orthogonal — the arm adds no
rule about values); it is itself inhabited (`HasType.var`). -/

/-- **The open-tail derivation `{ } : { ρ }`** — the base the closed-only
relation was missing. It is what makes `tailVar r = some ρ` and
`firstType r ℓ = none` simultaneously satisfiable. -/
theorem record_open (Γ : Ctx) (CEnv : CtorEnv) (Δ : Store) (R : Rigid) (ρ : RowVar) :
    RecordHasType Γ CEnv Δ R [] (Row.var ρ) :=
  RecordHasType.openTail ρ

/-- **NON-VACUITY OF §11.** With `fs = []` and `r = Row.var ρ` — the
open-tail derivation above — `updDisch_preserves`'s hypotheses hold and its
conclusion follows for a REAL instance: `firstType (substRowVarRow ρ
{ ℓ : t_v | ρ'' } (Row.var ρ)) ℓ = some t_v` and the dynamic label set is the
discharged row's. This is the instance the review demanded: the step below
names the consuming theorem on its first line. -/
theorem updDisch_preserves_open_tail {Γ : Ctx} {CEnv : CtorEnv} {Δ : Store} {R : Rigid}
    {ℓ : Label} {ρ ρ'' : RowVar} {t' : Ty} {v : Expr} {t_v : Ty}
    (heq : rowEqFor Δ ρ = some (Row.field ℓ t' (Row.var ρ'')))
    (hv : HasType Γ CEnv Δ R v t_v) :
    firstType (substRowVarRow ρ (Row.field ℓ t_v (Row.var ρ'')) (Row.var ρ)) ℓ = some t_v ∧
    (∀ x, containsLabel [(ℓ, v)] x
          ↔ contains x (substRowVarRow ρ (Row.field ℓ t_v (Row.var ρ'')) (Row.var ρ))) := by
  have h := updDisch_preserves (r := Row.var ρ) (fs := [])
    heq rfl rfl (record_open Γ CEnv Δ R ρ) hv
  exact ⟨h.1, h.2.2⟩

/-- **NON-VACUITY OF THE PRE-EXISTING `selDisch_preserves`** (the review found it
shared the vacuity): `fs = [(ℓ, v)]` at the substituted row `{ ℓ : t' | ρ'' }`
is `cons hv (open ρ'')`, and the selection at its first `ℓ` is exactly `v` — so
the values to the left have an instance, and `selDisch_preserves` reads `v : t'`.
The open tail is what the record premise needed: the substituted row's tail is
`ρ''`, not `Row.empty`. -/
theorem selDisch_preserves_open_tail {Γ : Ctx} {CEnv : CtorEnv} {Δ : Store} {R : Rigid}
    {ℓ : Label} {ρ ρ'' : RowVar} {t' : Ty} {v : Expr}
    (heq : rowEqFor Δ ρ = some (Row.field ℓ t' (Row.var ρ'')))
    (hv : HasType Γ CEnv Δ R v t') :
    HasType Γ CEnv Δ R v t' := by
  have hrec : RecordHasType Γ CEnv Δ R [(ℓ, v)] (Row.field ℓ t' (Row.var ρ'')) :=
    RecordHasType.cons hv (record_open Γ CEnv Δ R ρ'')
  have hocc : firstOccurrence [(ℓ, v)] ℓ = some v := by simp [firstOccurrence]
  refine selDisch_preserves (r := Row.var ρ) (fs := [(ℓ, v)]) heq rfl rfl ?_ hocc
  simpa [substRowVarRow] using hrec

end Preserve
