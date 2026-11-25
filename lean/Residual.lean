/-
λρG — TARGET TYPING: the residual translation, and residual soundness.

THE GAP THIS FILE CLOSES. `Staging.lean` established that the `.clean` discipline
makes a code template's payload typecheck in the AMBIENT store — a statement
about the SOURCE calculus's judgment. It did not say what the staging constructs
COMPILE TO. `docs/research/row-gadt-calculus.md` §9.4 item 1 names that gap: "the
MetaOCaml objection is about the EMITTED program's typing in the target language
… λρG has no typing relation for emitted code." This file supplies one. The
target language is λρG ITSELF (the self-hosted staging story), so the
target-typing relation is `Typing.HasType`, REUSED at the ambient store, and the
whole unit is a translation out of `Staging.CExpr` back into `Typing.Expr` plus
the theorem that the translation preserves typing.

WHAT THE RESIDUAL TRANSLATION IS, AND WHY IT IS PARTIAL. Splices are replaced by
their payloads (`residual (splice (quote e)) = residual e`), and a quote that is
NOT eliminated by a splice has no residual at all. That is not a weakness of the
mechanization: the target language has NO term former for code values (`Code τ`
is `Ty.tcon "Code" [τ]`, and `Typing.Expr` has no code literal), so an ESCAPING
code value has no image in it. A code value that arrives as a VARIABLE does
residualize (`base (Expr.var c)` with `c : Code τ` in Γ) — the target holds code
values as ordinary data supplied by the environment; what λρG does not model is
their REPRESENTATION (no reification, no introspection). So the translation is
delivered as a computable partial function `residual? : CExpr -> Option Expr`
plus the inductive relation `Residual : CExpr -> Expr -> Prop`, which is the
same translation and, more usefully, its INDUCTION PRINCIPLE: the soundness
proof must recurse into a payload reached by DOUBLE inversion (a splice node
whose premise is a quote node), which structural induction on the SType
derivation cannot reach. `Residual.residual?` and `residual?_Residual` prove the
two agree, so nothing is lost by the pair.

WHERE A TIER-T DISCHARGE RIDES. The plan asked for tier-T-discharged equations
"carried as substitutions into the residual". They ride in the base DERIVATION,
not in the residual TERM: `Typing`'s discharge rules (`appDisch`, `updDisch`,
`selDisch`, `Result.tier_T`) already conclude at the SUBSTITUTED type, and λρG
terms carry no type annotations (`typebind` binds variables, not types), so there
is nothing in a term to substitute. `residual? (base e) = some e` for every
`e`: the residual translation is the IDENTITY on the base fragment, and every
type substitution the source made is inherited with the derivation. A zonking
residual would need type-annotated terms, which the target grammar does not have.

THE ONE EXTRA PREMISE, NAMED (never silent). The theorem cannot be stated
outright: `SType.embed` carries the WHOLE base derivation at the CURRENT store
`Δ`, and the calculus has no DOWNWARD store relocation (weakening goes the other
way, `TypingStore.weakening_right_ty`). A base subterm checked at a branch store
therefore has no ambient image in general — exactly the counterexample's payload.
So the theorem carries `Relocates Γ CEnv Δ Δ₀ R : ∀ e t, HasType Γ CEnv Δ R e t
-> HasType Γ CEnv Δ₀ R e t`, and `relocation_fails_for_the_branch_store` proves
it is NECESSARY (the branch store licenses a selection the ambient store does
not). It is DISCHARGED, never assumed, wherever it can be: inside a quote, where
`.clean` mode re-indexes the payload to `Δ₀` (so `Relocates Δ₀ Δ₀` is the
identity — the one and only place the mode is used by this file's proof), at
`Δ = Δ₀` (`residual_sound_closed`, the closed-program corollary), and not at all
for a FULLY STAGED program (`complete_staging_sound`, which is unconditional).

WHAT IS PROVED. §2/§3 the translation and its relation; §4 `splice_inversion`
and the main theorem `residual_sound`; §5 the corollaries (`residual_sound_closed`,
`complete_staging_sound`, the splice-composition identities, `nested_staging_sound`);
§6 THE NAIVE-MODE NEGATIVE — the w34 counterexample's residual is NOT typeable,
which is residual soundness failing exactly one mode over from §5's clean
theorem, on the same term and the same store pair.

WHAT IS NOT PROVED, stated rather than hidden.

  1. The residual translation is PARTIAL (`residual?` returns `none`) on
     ESCAPING code values, and that is a fact about λρG-as-target, not a
     simplification: the target has no code literal, so no total function
     `CExpr -> Expr` can commute with →-introduction for `Code`. A language whose
     target representation of code values is a real datatype would discharge
     this with that datatype's constructors; λρG has no reification (§9.4 item 1
     is retired for the ELIMINABLE fragment only).
  2. `Relocates` is not derived from a stronger calculus property (e.g. a
     store-indexed notion of subsumption for base terms). This file proves it is
     necessary and shows where it is discharged; deriving it in general would be
     a new row-algebra obligation, not a translation lemma.
  3. `Code`-of-`Code` values have NO residual (`no_residual_of_code_value`), so
     "the residual commutes with quote-of-quote" is not a missing lemma — there is
     nothing to commute with. What DOES close, and is proved, is nesting of the
     ELIMINABLE form: `residual (splice (quote (splice (quote e)))) = residual e`
     and the double-nested typing corollary, which is the form the compiler's
     input actually has (a staged program that ends in a base program).
  4. Nothing here is about the EMITTED TEXT: no reification, no pretty-printer,
     no determinism of emission. The claim is about the residual PROGRAM's
     typing, which is what a self-hosting target needs.
-/

import Staging

namespace Target

open Typing Staging

--------------------------------------------------------------------------------
-- 1. The store-relocation premise (explicit, and proved necessary in §6)
--------------------------------------------------------------------------------

/-- **`Relocates Γ CEnv Δ Δ₀ R`** — every BASE judgment at the CURRENT store `Δ`
is also one at the AMBIENT store `Δ₀`: the ambient store is at least as strong as
the store in force. This is the store-indexed premise residual soundness needs,
stated as a NAME rather than silently assumed. It holds trivially at `Δ = Δ₀`
(`Relocates.self`) and fails exactly when a base subterm relies on an equation
the ambient store lacks — the staging counterexample
(`relocation_fails_for_the_branch_store`). -/
def Relocates (Γ : Ctx) (CEnv : CtorEnv) (Δ Δ₀ : Store) (R : Rigid) : Prop :=
  ∀ e t, HasType Γ CEnv Δ R e t → HasType Γ CEnv Δ₀ R e t

/-- Relocation at one and the same store is the identity — the discharge that the
`.clean` mode makes available inside a quote (`payloadStore .clean Δ₀ Δ` is `Δ₀`). -/
theorem Relocates.self (Γ : Ctx) (CEnv : CtorEnv) (Δ : Store) (R : Rigid) :
    Relocates Γ CEnv Δ Δ R := fun _ _ h => h

--------------------------------------------------------------------------------
-- 2. The residual translation
--------------------------------------------------------------------------------

/-- **THE RESIDUAL TRANSLATION** `residual? e` — the program `e` compiles to,
when it has one.

  * `base e ↦ some e` — the base fragment is its own residual (every type
    substitution the source made already sits in the derivation, §header).
  * `quote _ ↦ none` — a code value that is not eliminated has no image in a
    target language without code values.
  * `splice (quote e_b) ↦ residual? e_b` — running a literal template IS its
    payload: this one clause is the splice-composition identity.
  * `splice (base _) ↦ none`, `splice (splice _) ↦ none` — running a code value
    that base code computed (or a code-of-code value) would need an interpreter
    or a reifier the target does not have.
  * `bind _ _ _ ↦ none` (and `splice (bind _ _ _) ↦ none`) — a LABEL BINDER is a
    CODE value (a residual lambda, not a base term), so it has no image in a
    translation out of `CExpr` into the base `Expr` — exactly why `quote` has
    none. The TOTAL residual (`CodeExpr.ResidualT`) has a clause for it (§9.8);
    no theorem in THIS file weakens, because `residual?`'s domain is the fragment
    the base target can express and the binder is not in it. -/
def residual? : CExpr → Option Expr
  | .base e => some e
  | .quote _ => none
  | .splice (.quote e_b) => residual? e_b
  | .splice (.base _) => none
  | .splice (.splice _) => none
  | .splice (.bind _ _ _) => none
  | .bind _ _ _ => none

--------------------------------------------------------------------------------
-- 3. The translation as a relation: the induction principle the proof needs
--------------------------------------------------------------------------------

/-- **`Residual e e'`** — the same translation, as a relation. It exists because
the soundness proof must recurse into the payload of a code value reached by
double inversion (splice node → quote node → payload); `Residual`'s `run`
constructor carries exactly that smaller premise, so induction on `Residual`
is structural where induction on `SType` is not. -/
inductive Residual : CExpr → Expr → Prop where
  /-- The base fragment is its own residual. -/
  | base (e : Expr) : Residual (CExpr.base e) e
  /-- A splice of a literal template residualizes to the payload's residual. -/
  | run {e_b : CExpr} {e' : Expr} :
      Residual e_b e' → Residual (CExpr.splice (CExpr.quote e_b)) e'

/-- Every `Residual` step agrees with the computable translation. -/
theorem Residual.residual? {e : CExpr} {e' : Expr} (h : Residual e e') :
    residual? e = some e' := by
  induction h with
  | base e => rfl
  | run _ ih => exact ih

/-- ... and the computable translation is complete for the relation: the two are
ONE translation, so the corollaries may use whichever form computes. -/
theorem residual?_Residual : ∀ (e : CExpr) (e' : Expr), residual? e = some e' → Residual e e'
  | .base e, e', h => by
      simp only [residual?, Option.some.injEq] at h
      subst h
      exact Residual.base e
  | .quote _, _, h => by simp [residual?] at h
  | .splice (.quote e_b), e', h => Residual.run (residual?_Residual e_b e' h)
  | .splice (.base _), _, h => by simp [residual?] at h
  | .splice (.splice _), _, h => by simp [residual?] at h
  | .splice (.bind _ _ _), _, h => by simp [residual?] at h
  | .bind _ _ _, _, h => by simp [residual?] at h

--------------------------------------------------------------------------------
-- 4. Inversion and THE MAIN THEOREM
--------------------------------------------------------------------------------

/-- Only the `splice` rule concludes a spliced term, so a spliced term's judgment
is its code value's judgment at `Code τ` — the inversion the main theorem needs,
at an arbitrary mode and store pair. -/
theorem splice_inversion {Γ : Ctx} {CEnv : CtorEnv} {m : Mode} {Δ₀ Δ : Store} {R : Rigid}
    {e_c : CExpr} {τ : Ty} (h : SType Γ CEnv m Δ₀ Δ R (CExpr.splice e_c) τ) :
    SType Γ CEnv m Δ₀ Δ R e_c (Code τ) := by
  cases h with
  | splice => assumption

/-- `residual_sound` broken into the shape its proof needs: the trailing store
arguments stay inside the conclusion, so induction on `Residual` generalizes `e`
and `e'` only, and each case `intro`s the store pair it is given. -/
theorem residual_sound_aux {Γ : Ctx} {CEnv : CtorEnv} {R : Rigid} (e : CExpr) (e' : Expr)
    (hres : Residual e e') :
    ∀ (Δ₀ Δ : Store) (τ : Ty), SType Γ CEnv .clean Δ₀ Δ R e τ →
      Relocates Γ CEnv Δ Δ₀ R → HasType Γ CEnv Δ₀ R e' τ := by
  induction hres with
  | base e =>
      intro Δ₀ Δ τ hst hrel
      exact hrel e τ (base_inversion hst)
  | run _ ih =>
      intro Δ₀ Δ τ hst hrel
      have hq := splice_inversion hst
      have hb := no_ill_scoped_code hq
      exact ih Δ₀ Δ₀ τ hb (Relocates.self Γ CEnv Δ₀ R)

/-- **RESIDUAL SOUNDNESS — THE MAIN THEOREM.** If a `.clean`-mode expression `e`
residualizes to the base expression `e'`, then `e'` has the SAME type in the
target language at the AMBIENT store.

The three hypotheses are exactly what the calculus gives: the translation (as
`Residual`), the derivation, and the named store premise `Relocates`. The proof
touches the mode ONCE, in the `run` case: `.clean` mode checks the template's
payload in the ambient store (`payloadStore .clean Δ₀ Δ = Δ₀`), so the payload's
recursive call is discharged at `Relocates Δ₀ Δ₀`, which is the identity. That is
the whole content of the discipline at the target: it turns the ambient-store
obligation into a reflexive one. -/
theorem residual_sound {Γ : Ctx} {CEnv : CtorEnv} {R : Rigid} {e : CExpr} {e' : Expr}
    (hres : Residual e e') {Δ₀ Δ : Store} {τ : Ty}
    (hst : SType Γ CEnv .clean Δ₀ Δ R e τ) (hrel : Relocates Γ CEnv Δ Δ₀ R) :
    HasType Γ CEnv Δ₀ R e' τ :=
  residual_sound_aux e e' hres Δ₀ Δ τ hst hrel

--------------------------------------------------------------------------------
-- 5. Corollaries: closed programs, complete staging, splice composition
--------------------------------------------------------------------------------

/-- **THE CLOSED-PROGRAM COROLLARY.** At the empty store a residual needs no
relocation premise at all: the ambient and current stores are the same object, so
`Relocates` is the identity. A closed staged program's residual is a closed
target program of the same type. -/
theorem residual_sound_closed {CEnv : CtorEnv} {R : Rigid} {e : CExpr} {e' : Expr} {τ : Ty}
    (hres : Residual e e') (h : SType [] CEnv .clean [] [] R e τ) :
    HasType [] CEnv [] R e' τ :=
  residual_sound hres h (Relocates.self [] CEnv [] R)

/-- **COMPLETE STAGING RESIDUALIZES SOUNDLY, UNCONDITIONALLY.** A staged program
whose final artifact is the base program `e` (`splice (quote (base e))`) compiles
to `e`, and `e` is typed at the AMBIENT store — with no store premise, because
the payload sits under a quote, which `.clean` mode re-indexes to `Δ₀`. In
`.naive` mode the same statement is FALSE, and §6's negative is its refutation.
This is the sharp form of "the pair with (2)". -/
theorem complete_staging_sound {Γ : Ctx} {CEnv : CtorEnv} {Δ₀ Δ : Store} {R : Rigid}
    {e : Expr} {τ : Ty}
    (h : SType Γ CEnv .clean Δ₀ Δ R (CExpr.splice (CExpr.quote (CExpr.base e))) τ) :
    HasType Γ CEnv Δ₀ R e τ :=
  base_inversion (no_ill_scoped_code (splice_inversion h))

/-- **SPLICE COMPOSITION (the residual form).** Running a literal template has
the payload's residual: substituting splices walks straight through. -/
theorem residual?_splice_quote (e_b : CExpr) :
    residual? (CExpr.splice (CExpr.quote e_b)) = residual? e_b := rfl

/-- The complete-staged-program instance of splice composition: the residual of
`splice (quote (base e))` is exactly `e`. -/
theorem residual?_complete_staging (e : Expr) :
    residual? (CExpr.splice (CExpr.quote (CExpr.base e))) = some e := rfl

/-- **NESTED STAGING CLOSES, for the eliminable form.** Two levels of
`splice ∘ quote` around a payload residualize exactly as the payload does — the
translation commutes with nesting, which retires §9.4 item 4 in the form it can
be retired (a `Code (Code τ)` value has no residual at all:
`no_residual_of_code_value`). -/
theorem residual?_nested (e : CExpr) :
    residual? (CExpr.splice (CExpr.quote (CExpr.splice (CExpr.quote e)))) = residual? e := rfl

/-- A code value has NO residual: `quote` is not an elimination. -/
theorem no_residual_of_code_value {e_b : CExpr} {e' : Expr} :
    ¬ Residual (CExpr.quote e_b) e' := by
  intro h
  have := Residual.residual? h
  simp [residual?] at this

/-- **NESTED STAGING, TYPING.** The double-nested complete staged program
residualizes to its payload, typed at the store it was checked at. -/
theorem nested_staging_sound {Γ : Ctx} {CEnv : CtorEnv} {Δ : Store} {R : Rigid}
    {e : Expr} {τ : Ty}
    (h : SType Γ CEnv .clean Δ Δ R
        (CExpr.splice (CExpr.quote (CExpr.splice (CExpr.quote (CExpr.base e))))) τ) :
    HasType Γ CEnv Δ R e τ :=
  residual_sound (Residual.run (Residual.run (Residual.base e))) h
    (Relocates.self Γ CEnv Δ R)

--------------------------------------------------------------------------------
-- 6. THE NAIVE-MODE NEGATIVE — the counterexample's residual is not typeable
--------------------------------------------------------------------------------

/-- The counterexample's use site: the code value of §4 of `Staging.lean`
(``. < r.ℓ >. : Code Int`` at the branch's captured store) spliced into a program
whose AMBIENT store is empty. `.naive` mode types the splice, because its `quote`
premise is checked at the CURRENT store — the branch store. -/
theorem naive_types_the_splice_escape :
    SType demoΓ [] .naive [] demoΔᵢ Rigid.empty
      (CExpr.splice (CExpr.quote demoPayload)) demoInt :=
  SType.splice demoΓ [] .naive [] demoΔᵢ Rigid.empty (CExpr.quote demoPayload) demoInt
    naive_types_the_escape

/-- The spliced program's residual: the payload itself, `r.ℓ`. -/
theorem residual?_the_escape :
    residual? (CExpr.splice (CExpr.quote demoPayload)) =
      some (Expr.sel (Expr.var "r") demoℓ) := rfl

/-- **THE NAIVE-MODE NEGATIVE — residual soundness FAILS one mode over.** There is
a spliced program that `.naive` mode derives at the ambient store `[]`, whose
residual is `r.ℓ`, and that residual is NOT typeable at `[]`: the equation
licensing the selection belongs to the branch store, and nothing in the naive
rule set carries it to where the code is run. Compare
`complete_staging_sound`, whose `.clean` instance is the very same shape. -/
theorem naive_residual_unsound :
    SType demoΓ [] .naive [] demoΔᵢ Rigid.empty
        (CExpr.splice (CExpr.quote demoPayload)) demoInt ∧
      residual? (CExpr.splice (CExpr.quote demoPayload)) =
        some (Expr.sel (Expr.var "r") demoℓ) ∧
      ¬ HasType demoΓ [] [] Rigid.empty (Expr.sel (Expr.var "r") demoℓ) demoInt :=
  ⟨naive_types_the_splice_escape, rfl, payload_untypeable_ambient⟩

/-- The SAME spliced program at the SAME store pair is REJECTED by `.clean` mode:
the template's payload must type at the ambient store, and it does not. So the
main theorem and the negative are one term, one store pair, one mode apart. -/
theorem clean_rejects_the_splice_escape :
    ¬ SType demoΓ [] .clean [] demoΔᵢ Rigid.empty
        (CExpr.splice (CExpr.quote demoPayload)) demoInt := by
  intro h
  exact clean_rejects_escape (splice_inversion h)

/-- **THE STORE PREMISE IS NECESSARY**, not a proof convenience: the branch store
does not relocate to the empty one — it licenses a selection the empty store does
not. So no statement of residual soundness at a general store pair can drop
`Relocates`, and `.clean` mode's job is precisely to make it dischargeable. -/
theorem relocation_fails_for_the_branch_store :
    ¬ Relocates demoΓ [] demoΔᵢ [] Rigid.empty := by
  intro hrel
  exact payload_untypeable_ambient
    (hrel (Expr.sel (Expr.var "r") demoℓ) demoInt demoPayload_at_branch_store)

--------------------------------------------------------------------------------
-- 7. Sanity: the translation is not restricted to code-free programs
--------------------------------------------------------------------------------

/-- A code-typed ENVIRONMENT variable residualizes to itself: the target holds
code values as ordinary data, it merely cannot build them from a quote. -/
example : residual? (CExpr.base (Expr.var "c")) = some (Expr.var "c") := rfl

/-- Running a code value that base code computed has no residual — the target has
no interpreter for it. -/
example (e : Expr) : residual? (CExpr.splice (CExpr.base e)) = none := rfl

end Target
