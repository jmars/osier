/-
λρG — THE TARGET CODE DATATYPE: `CodeExpr : Ty → Type`, the TOTAL residual, and its soundness.

THE TWO BOUNDARIES THIS FILE RETIRES. `Residual.lean` (w35) supplied a target-typing
relation and residual soundness for the fragment that COMPILES, and named two walls in
its own header:

  * BOUNDARY #1 (partial residual). `residual?` returns `none` on an ESCAPING code
    value, "and that is a fact about λρG-as-target, not a simplification: the target has
    no code literal, so no total function `CExpr -> Expr` can commute with
    ->-introduction for `Code`." The remedy it named is this file: "a language whose
    target representation of code values is a real datatype would discharge this with
    that datatype's constructors."
  * BOUNDARY #3 (`Code`-of-`Code` has no image). "`Code`-of-`Code` values have NO
    residual … there is nothing to commute with."

Both are retired below by the ppx_stage move: CODE IS AN ORDINARY DATATYPE. The target
term language `TExpr` gains a code LITERAL (`tcode`) whose payload is an inert,
type-indexed tree `CodeExpr τ`, and `quote` translates to that literal. Nothing is
interpreted and nothing is emitted: `CodeExpr` is DATA, and the whole content of the
discipline is the typing rule of the literal.

WHAT IS IN THE FILE.

  §1  `CodeExpr : Ty → Type` — the tree family: the base fragment through one embedding
      (`CBase`, the same layer-not-fork trick `SType.embed` uses), a HOLE node for open
      code (`CHole` — the splice-shaped index whose licence is the environment and
      nothing else), `CQuote : CodeExpr σ → CodeExpr (Code σ)` (the escaping quote
      BECOMES a tree literal — boundary #3's constructor), and
      `CSplice : CodeExpr (Code σ) → CodeExpr σ` (running a code value INSIDE a
      template, the shape `Residual.residual?_nested` shows a body actually has).
  §2  `TExpr` — the target term language: `tbase` (the base fragment), `tcode` (a code
      literal carrying a tree AND its type), `tsplice` (the target's run form).
      `THasCode` is the tree's typing relation, carrying BOTH stores exactly as `SType`
      does; `THasType` is the target term judgment, carrying ONE store (the store the
      emitted program is checked at) and EMBEDDING `HasType` through `tbase`.
  §3  `Reifies` and `ResidualT` — the translation, TOTAL: no `none` anywhere.
  §4  `Reifies.typed` — a derivation's tree typechecks at the stores it was checked at.
  §5  `residualT_sound` — the total soundness theorem, `Relocates` carried exactly as
      w35 carries it, and discharged REFLEXIVELY in the one case that matters.
  §6  the commutation facts: the translation is a HOMOMORPHISM on all three
      constructors, and quote-of-quote has a LEFT SIDE.
  §7  the clean-mode fact: the store boundary ERASES the current store inside an
      escaping template, so open-code trees are built only from ambient-licensed
      indices (`clean_quote_tree_is_ambient`, `holes_ambient_licensed`).
  §8  the contrast with w35 on one and the same term (`escape_has_an_image_now`).
  §9  THE DATA-CASE NEGATIVE, which has content w35's negative does not have: under
      `.naive` mode the code literal's TREE typechecks if the branch store is taken as
      the ambient store, and NOT at the store the literal is actually emitted into.
      w35's `naive_residual_unsound` is a statement about the residual TERM; this is a
      statement about the emitted DATA.

WHY THE TRANSLATION IS A RELATION AND NOT A `def` — a hard constraint of the proof
assistant, MEASURED, not a design preference. `Staging.SType` is a `Prop`-valued
inductive, and Lean's kernel forbids eliminating a `Prop` into a `Type` (large
elimination). Defining `reifyT : SType … → CodeExpr τ` fails with
    `recursor 'Staging.SType.casesOn' can only eliminate into Prop`
so no computable function can build the tree from a derivation. The tree is TYPE-valued
data and the derivation is a PROOF, so the translation is delivered as the relation
`ResidualT`, and its FUNCTIONALITY is a theorem, in two parts: §3's `ResidualT.exists`
(EVERY derivation has an image — the totality claim) and `Reifies.det` (the tree is
unique). Existence plus uniqueness of the tree is what a total function would give;
what is lost is only kernel computation on it, and nothing below needs that. The brief's
literal `residualT : CExpr → TExpr` is impossible for a second, independent reason: a
quote's payload type is NOT IN THE SYNTAX (λρG terms carry no annotations), and the
tree's index is exactly the information the derivation supplies.

WHAT IS NOT PROVED, stated rather than hidden.

  1. The target's `tsplice` rule is POSTULATED. The target language now has code values,
     so it has a run form; running a LITERAL is licensed by the literal's own ambient
     typing (§2's `tcode` premise), but running an OPAQUE code value (`splice (base e)`
     with `e : Code τ` in the environment) is the interpreter's obligation — the
     implementation must re-check the tree it finds. That is a fact about the runtime,
     not about this judgment; w35 recorded the same boundary from the other side
     (`splice (base _) ↦ none`).
  2. Nothing here is about EMITTED TEXT: no reification of text, no printer, no
     determinism of emission. The claim is about the residual PROGRAM's typing and about
     the code literal's DATA typing — the two things a self-hosting target needs
     (w35's item 4).
  3. `Relocates` is still not derived from a general store-subsumption property (w35's
     item 2). It is needed in exactly one place (a `base` node) and the code-literal
     case needs none — that asymmetry is the discipline's content.
  4. `Unifies`/`Captures` remain the Stage-4 parameters; this file introduces none.
-/

import Residual

namespace Target

open Typing Staging

--------------------------------------------------------------------------------
-- 1. `CodeExpr : Ty → Type` — code values as INERT DATA
--------------------------------------------------------------------------------

/-- **THE TARGET CODE DATATYPE.** A code value is a tree, indexed by the type it denotes,
and the index is a REAL index: every constructor's result type is fixed by its
arguments, so a tree cannot be built at the wrong type.

  * `CBase τ e` — the whole base fragment, through ONE embedding (mirroring
    `SType.embed`: a layer, not a fork). Its typing rule is `HasType` itself.
  * `CHole x τ` — an OPEN-CODE index: a variable of type `τ` supplied by the
    environment. Deliberately STORE-FREE — its licence is `Γ` alone — which is what
    makes "open-code trees are built only from ambient-licensed indices" (§7) a
    statement about the environment rather than about a store.
  * `CQuote σ t` — a nested code value: THE constructor boundary #3 needed. A code value
    inside code is data, not a hole, so `Code (Code τ)` has an image now.
  * `CSplice σ t` — running a code value inside a template: the shape a real template
    body has (`Residual.residual?_nested`), so it must be a tree node and not a
    residual-time elimination. -/
inductive CodeExpr : Ty → Type where
  | CBase (τ : Ty) (e : Expr) : CodeExpr τ
  | CHole (x : TName) (τ : Ty) : CodeExpr τ
  | CQuote (σ : Ty) (t : CodeExpr σ) : CodeExpr (Code σ)
  | CSplice (σ : Ty) (t : CodeExpr (Code σ)) : CodeExpr σ
  | CLam {β : Ty} (ℓ : Label) (α : Ty) (t : CodeExpr β) : CodeExpr (Ty.fn α β)

/-- The HOLES of a tree, in order: the environment indices an open-code template needs —
every `CHole` node, bound or not (`CLam` removes no hole); `holes_ambient_licensed`
classifies them. -/
def holes {τ : Ty} (t : CodeExpr τ) : List (TName × Ty) :=
  match t with
  | .CBase _ _ => []
  | .CHole x τ => [(x, τ)]
  | .CQuote _ t => holes t
  | .CSplice _ t => holes t
  | .CLam _ _ t => holes t

--------------------------------------------------------------------------------
-- 2. The target term language and the two judgments
--------------------------------------------------------------------------------

/-- **`TExpr`** — the target term language: the base fragment, a CODE LITERAL carrying
an inert tree, and the run form. This is w35's target plus exactly one thing, and that
one thing is why the residual becomes total. -/
inductive TExpr where
  /-- The base fragment: `Typing.Expr`, unchanged. -/
  | tbase (e : Expr) : TExpr
  /-- A CODE LITERAL: an inert, type-indexed tree, and the type it denotes. The type is
  a FIELD (not only an index) so that a literal records what it is a literal OF — the
  reification analogue of the type annotations the source grammar does not have. -/
  | tcode (σ : Ty) (t : CodeExpr σ) : TExpr
  /-- Run a code value. -/
  | tsplice (e : TExpr) : TExpr

/-- **THE TREE'S TYPING** `THasCode Γ CEnv Δ₀ Δ R τ t` — "the tree `t` denotes a program
of type `τ`, checked with ambient store `Δ₀` and current store `Δ`".

Both stores are carried, exactly as `SType` carries them, and for the same reason: a
tree can be BUILT under a store the emission point does not have, and the discipline is
the statement that this cannot happen for a `.clean` derivation (§7). `quote` RE-INDEXES
its payload to the ambient store — the tree-level form of `SType.quote`'s
`payloadStore` — which is why a `.clean` tree is at `(Δ₀, Δ₀)` throughout; `splice`
keeps the pair, because running a code value inside a template happens at the template's
own store. -/
inductive THasCode : Ctx → CtorEnv → Store → Store → Rigid → (τ : Ty) → CodeExpr τ → Prop where
  | base (Γ : Ctx) (CEnv : CtorEnv) {τ : Ty} {e : Expr} :
      HasType Γ CEnv Δ R e τ → THasCode Γ CEnv Δ₀ Δ R τ (.CBase τ e)
  | hole (Γ : Ctx) (CEnv : CtorEnv) {τ : Ty} {x : TName} {s : Scheme} :
      lookupVar Γ x = some s → instantiates s τ → THasCode Γ CEnv Δ₀ Δ R τ (.CHole x τ)
  | quote (Γ : Ctx) (CEnv : CtorEnv) {σ : Ty} {t : CodeExpr σ} :
      THasCode Γ CEnv Δ₀ Δ₀ R σ t → THasCode Γ CEnv Δ₀ Δ R (Code σ) (.CQuote σ t)
  | splice (Γ : Ctx) (CEnv : CtorEnv) {σ : Ty} {t : CodeExpr (Code σ)} :
      THasCode Γ CEnv Δ₀ Δ R (Code σ) t → THasCode Γ CEnv Δ₀ Δ R σ (.CSplice σ t)
  | clam (Γ : Ctx) (CEnv : CtorEnv) {ℓ : Label} {α β : Ty} {t : CodeExpr β} :
      THasCode ((ℓ, ⟨[], α⟩) :: Γ) CEnv Δ₀ Δ R β t → THasCode Γ CEnv Δ₀ Δ R (Ty.fn α β) (.CLam ℓ α t)

/-- **THE TARGET TYPING JUDGMENT** `THasType Γ CEnv Δ R e τ` — the residual program's
typing at the store `Δ` it is emitted into. It EMBEDS `HasType` through `tbase` (w35's
relation is the base fragment of this one, not a parallel system), and its code-literal
rule is the discipline's teeth at the target:

    `tcode σ t : Code σ` requires `THasCode Γ CEnv Δ Δ R σ t`

— i.e. the tree must typecheck AT THE EMISSION STORE, with ambient = current. A code
literal may therefore never carry an equation from a store that does not exist where it
is emitted. That one premise is the whole answer to boundary #3. -/
inductive THasType (Γ : Ctx) (CEnv : CtorEnv) :
    Store → Rigid → TExpr → Ty → Prop where
  | tbase {e : Expr} {τ : Ty} : HasType Γ CEnv Δ R e τ → THasType Γ CEnv Δ R (.tbase e) τ
  | tcode {σ : Ty} {t : CodeExpr σ} :
      THasCode Γ CEnv Δ Δ R σ t → THasType Γ CEnv Δ R (.tcode σ t) (Code σ)
  | tsplice {σ : Ty} {e : TExpr} :
      THasType Γ CEnv Δ R e (Code σ) → THasType Γ CEnv Δ R (.tsplice e) σ

/-- A target derivation of a BASE term is exactly a base derivation — the embedding is
conservative, so every theorem of `Typing.lean` applies to `THasType` unchanged. -/
theorem THasType.base_inversion {Γ : Ctx} {CEnv : CtorEnv} {Δ : Store} {R : Rigid}
    {e : Expr} {τ : Ty} (h : THasType Γ CEnv Δ R (.tbase e) τ) :
    HasType Γ CEnv Δ R e τ := by
  cases h with
  | tbase hb => exact hb

/-- The tree-typing inversion for a base node — the form the negatives use. -/
theorem THasCode.base_inversion {Γ : Ctx} {CEnv : CtorEnv} {Δ₀ Δ : Store} {R : Rigid}
    {τ : Ty} {e : Expr} (h : THasCode Γ CEnv Δ₀ Δ R τ (.CBase τ e)) :
    HasType Γ CEnv Δ R e τ := by
  cases h with
  | base _ _ hb => exact hb

/-- The tree-typing inversion for a quote node: the payload is typed at the AMBIENT
store, which is the tree-level form of the discipline. -/
theorem THasCode.quote_inversion {Γ : Ctx} {CEnv : CtorEnv} {Δ₀ Δ : Store} {R : Rigid}
    {σ : Ty} {t : CodeExpr σ} (h : THasCode Γ CEnv Δ₀ Δ R (Code σ) (.CQuote σ t)) :
    THasCode Γ CEnv Δ₀ Δ₀ R σ t := by
  cases h with
  | quote _ _ ht => exact ht

--------------------------------------------------------------------------------
-- 3. Reification and the TOTAL residual, as relations (see the header)
--------------------------------------------------------------------------------

/-- **REIFICATION** `Reifies e t` — the tree the code-aware term `e` denotes. TOTAL: no
`none`, and the `quote` clause is the one w35 could not write — an escaping quote becomes
a `CQuote` node instead of vanishing. (Why a relation: the header.) -/
inductive Reifies : CExpr → {τ : Ty} → CodeExpr τ → Prop where
  | base {e : Expr} {τ : Ty} : Reifies (CExpr.base e) (.CBase τ e)
  | quote {e_b : CExpr} {σ : Ty} {t : CodeExpr σ} :
      Reifies e_b t → Reifies (CExpr.quote e_b) (.CQuote σ t)
  | splice {e_c : CExpr} {σ : Ty} {t : CodeExpr (Code σ)} :
      Reifies e_c t → Reifies (CExpr.splice e_c) (.CSplice σ t)
  | bind {e_b : CExpr} (ℓ : Label) (α : Ty) {β : Ty} {t : CodeExpr β} :
      Reifies e_b t → Reifies (CExpr.bind ℓ α e_b) (.CQuote (Ty.fn α β) (.CLam ℓ α t))

/-- **THE TOTAL RESIDUAL** `ResidualT e t` — the target program the code-aware term `e`
compiles to. FOUR structural clauses, no partiality:

  * `base e ↦ tbase e` — the base fragment is its own residual (w35's clause).
  * `quote e_b ↦ tcode σ t` where `Reifies e_b t` — an ESCAPING QUOTE IS A CODE LITERAL.
    This is boundary #1 and #3 retired: there is no term with no image.
  * `splice e_c ↦ tsplice (residual of e_c)` — running a code value is the target's run
    form applied to the residual of the code value.
  * `bind ℓ α e_b ↦ tcode (α → β) (CLam ℓ α t)` where `Reifies e_b t` — a LABEL BINDER
    is a code literal whose tree starts with a lambda node that names the label the term
    carries (§9.8 of docs/research/row-gadt-calculus.md).

The mode does not appear: the translation is the same in both modes (what differs is
which derivations EXIST, which is the discipline's job and §9's subject). -/
inductive ResidualT : CExpr → TExpr → Ty → Prop where
  | base {e : Expr} {τ : Ty} : ResidualT (CExpr.base e) (.tbase e) τ
  | quote {e_b : CExpr} {σ : Ty} {t : CodeExpr σ} :
      Reifies e_b t → ResidualT (CExpr.quote e_b) (.tcode σ t) (Code σ)
  | splice {e_c : CExpr} {t : TExpr} {σ : Ty} :
      ResidualT e_c t (Code σ) → ResidualT (CExpr.splice e_c) (.tsplice t) σ
  | bind {e_b : CExpr} {β : Ty} (ℓ : Label) (α : Ty) {t : CodeExpr β} :
      Reifies e_b t → ResidualT (CExpr.bind ℓ α e_b) (.tcode (Ty.fn α β) (.CLam ℓ α t)) (Code (Ty.fn α β))

/-- **TOTALITY OF REIFICATION** — every code-aware term, in EITHER mode, has a tree.
This is the statement w35 could not make: no case is left without an image. -/
theorem Reifies.exists {Γ : Ctx} {CEnv : CtorEnv} {m : Mode} {Δ₀ Δ : Store} {R : Rigid}
    {e : CExpr} {τ : Ty} (h : SType Γ CEnv m Δ₀ Δ R e τ) :
    ∃ t : CodeExpr τ, Reifies e t := by
  induction h with
  | embed Γ' CEnv' m' Δ₀' Δ' R' e' τ' hb => exact ⟨.CBase _ e', .base⟩
  | quote Γ' CEnv' m' Δ₀' Δ' R' e_b τ' hb ih =>
      obtain ⟨t, ht⟩ := ih
      exact ⟨.CQuote _ t, .quote ht⟩
  | splice Γ' CEnv' m' Δ₀' Δ' R' e_c τ' hc ih =>
      obtain ⟨t, ht⟩ := ih
      exact ⟨.CSplice _ t, .splice ht⟩
  | bind Γ' CEnv' m' Δ₀' Δ' R' ℓ α e_b β hb ih =>
      obtain ⟨t, ht⟩ := ih
      exact ⟨.CQuote _ (.CLam ℓ α t), .bind ℓ α ht⟩

/-- **DETERMINISM OF REIFICATION** — the tree is unique, so `Reifies` IS a function of
the term (existence in `Reifies.exists`, uniqueness here). -/
theorem Reifies.det {e : CExpr} {τ : Ty} {t₁ t₂ : CodeExpr τ} :
    Reifies e t₁ → Reifies e t₂ → t₁ = t₂
  | .base, h₂ => by cases h₂; rfl
  | .quote hr, h₂ => by
      cases h₂ with
      | quote h₂' => rw [Reifies.det hr h₂']
  | .splice hr, h₂ => by
      cases h₂ with
      | splice h₂' => rw [Reifies.det hr h₂']
  | .bind _ _ hr, h₂ => by
      cases h₂ with
      | bind _ _ h₂' => rw [Reifies.det hr h₂']

/-- **TOTALITY OF THE RESIDUAL** — the theorem that retires boundary #1: every
code-aware term has a residual, in either mode, escaping quotes included. -/
theorem ResidualT.exists {Γ : Ctx} {CEnv : CtorEnv} {m : Mode} {Δ₀ Δ : Store}
    {R : Rigid} {e : CExpr} {τ : Ty} (h : SType Γ CEnv m Δ₀ Δ R e τ) :
    ∃ t : TExpr, ResidualT e t τ := by
  induction h with
  | embed Γ' CEnv' m' Δ₀' Δ' R' e' τ' hb => exact ⟨.tbase e', .base⟩
  | quote Γ' CEnv' m' Δ₀' Δ' R' e_b τ' hb ih =>
      obtain ⟨t, ht⟩ := Reifies.exists hb
      exact ⟨.tcode _ t, .quote ht⟩
  | splice Γ' CEnv' m' Δ₀' Δ' R' e_c τ' hc ih =>
      obtain ⟨t, ht⟩ := ih
      exact ⟨.tsplice t, .splice ht⟩
  | bind Γ' CEnv' m' Δ₀' Δ' R' ℓ α e_b β hb ih =>
      obtain ⟨t, ht⟩ := Reifies.exists hb
      exact ⟨.tcode _ (.CLam ℓ α t), ResidualT.bind ℓ α ht⟩

/-- **THE TREE OF A TERM IS UNIQUE, HENCE A FUNCTION** — `Reifies.exists` (every
derivation has a tree) and `Reifies.det` (only one) together are the total function the
brief asks for, minus kernel computation (header). -/
theorem reifyT_is_a_function {Γ : Ctx} {CEnv : CtorEnv} {m : Mode} {Δ₀ Δ : Store}
    {R : Rigid} {e : CExpr} {τ : Ty} (h : SType Γ CEnv m Δ₀ Δ R e τ) :
    (∃ t : CodeExpr τ, Reifies e t) ∧
      ∀ t t' : CodeExpr τ, Reifies e t → Reifies e t' → t = t' :=
  ⟨Reifies.exists h, fun _ _ ht ht' => Reifies.det ht ht'⟩

--------------------------------------------------------------------------------
-- 4. Reification preserves typing — at the stores the derivation was checked at
--------------------------------------------------------------------------------

/-- **`Reifies.typed`** — a derivation's tree typechecks with the derivation's own store
pair, PROVIDED the ambient and current stores agree (`Δ₀ = Δ`), which is exactly the
situation a `.clean` quote creates. The base nodes embed `HasType` at the current store,
so no `Relocates` is needed: a tree's typing is its derivation's, node for node. -/
theorem Reifies.typed {Γ : Ctx} {CEnv : CtorEnv} {m : Mode} {R : Rigid} {e : CExpr}
    {τ : Ty} (h : SType Γ CEnv m Δ₀ Δ R e τ) :
    ∀ (t : CodeExpr τ), Reifies e t → Δ₀ = Δ → THasCode Γ CEnv Δ₀ Δ R τ t := by
  induction h with
  | embed Γ' CEnv' m' Δ₀' Δ' R' e' τ' hb =>
      intro t hr _
      cases hr with
      | base => exact THasCode.base _ _ hb
  | quote Γ' CEnv' m' Δ₀' Δ' R' e_b τ' hb ih =>
      intro t hr hΔ
      cases hr with
      | quote hr' =>
          have hΔ' : Δ₀' = payloadStore m' Δ₀' Δ' := by
            rw [hΔ]
            cases m' <;> rfl
          have htree := ih _ hr' hΔ'
          have hstore : payloadStore m' Δ₀' Δ' = Δ₀' := by
            rw [← hΔ]
            cases m' <;> rfl
          rw [hstore] at htree
          exact THasCode.quote _ _ htree
  | splice Γ' CEnv' m' Δ₀' Δ' R' e_c τ' hc ih =>
      intro t hr hΔ
      cases hr with
      | splice hr' => exact THasCode.splice _ _ (ih _ hr' hΔ)
  | bind Γ' CEnv' m' Δ₀' Δ' R' ℓ α e_b β hb ih =>
      intro t hr hΔ
      cases hr with
      | bind _ _ hr' =>
          have hΔ' : Δ₀' = payloadStore m' Δ₀' Δ' := by
            rw [hΔ]
            cases m' <;> rfl
          have hcur : payloadStore m' Δ₀' Δ' = Δ₀' := by
            rw [← hΔ]
            cases m' <;> rfl
          have htree := ih _ hr' hΔ'
          rw [hcur] at htree
          exact THasCode.quote _ _ (THasCode.clam _ _ htree)

/-- The `.clean` specialization: **a disciplined derivation's tree typechecks at the
ambient store**. This is the form §5 uses. -/
theorem Reifies.typed_clean {Γ : Ctx} {CEnv : CtorEnv} {Δ : Store} {R : Rigid}
    {e : CExpr} {τ : Ty} (t : CodeExpr τ) (hr : Reifies e t)
    (h : SType Γ CEnv .clean Δ Δ R e τ) :
    THasCode Γ CEnv Δ Δ R τ t :=
  Reifies.typed h t hr rfl

--------------------------------------------------------------------------------
-- 5. THE MAIN THEOREM — residual soundness, total version
--------------------------------------------------------------------------------

/-- `residualT_sound` in the shape its proof needs: the trailing `t` and the relocation
premise stay INSIDE the conclusion, so induction on the derivation generalizes the term
and type indices and each case `intro`s its own witness — the same shape w35 recorded
for its store arguments. -/
theorem residualT_sound_aux {Γ : Ctx} {CEnv : CtorEnv} {R : Rigid} {e : CExpr} {τ : Ty}
    (h : SType Γ CEnv .clean Δ₀ Δ R e τ) :
    ∀ (t : TExpr), ResidualT e t τ → Relocates Γ CEnv Δ Δ₀ R →
      THasType Γ CEnv Δ₀ R t τ := by
  -- The mode is a LITERAL index in the statement, and an induction over a literal
  -- index is refused ("Index in target's type is not a variable"), so the mode is
  -- generalized first and each case discharges the equation it carries.
  generalize hm : (Mode.clean : Mode) = m at h
  induction h with
  | embed Γ' CEnv' m' Δ₀' Δ' R' e' τ' hb =>
      intro t hr hrel
      cases hr with
      | base => exact THasType.tbase (hrel _ _ hb)
  | quote Γ' CEnv' m' Δ₀' Δ' R' e_b τ' hb ih =>
      intro t hr _
      cases hr with
      | quote hr' =>
          have hm' : m' = .clean := hm.symm
          subst hm'
          have hb' : SType Γ' CEnv' .clean Δ₀' Δ₀' R' e_b τ' := by
            simpa [payloadStore] using hb
          exact THasType.tcode (Reifies.typed_clean _ hr' hb')
  | splice Γ' CEnv' m' Δ₀' Δ' R' e_c τ' hc ih =>
      intro t hr hrel
      cases hr with
      | splice hr' => exact THasType.tsplice (ih hm _ hr' hrel)
  | bind Γ' CEnv' m' Δ₀' Δ' R' ℓ α e_b β hb ih =>
      intro t hr _
      cases hr with
      | bind _ _ hr' =>
          have hm' : m' = .clean := hm.symm
          subst hm'
          have hb' : SType ((ℓ, ⟨[], α⟩) :: Γ') CEnv' .clean Δ₀' Δ₀' R' e_b β := by
            simpa [payloadStore] using hb
          exact THasType.tcode (THasCode.clam _ _ (Reifies.typed_clean _ hr' hb'))

/-- **RESIDUAL SOUNDNESS, TOTAL VERSION — THE MAIN THEOREM.** If a `.clean`-mode
expression `e` has the residual `t`, then `t` is a target program of the SAME type at
the AMBIENT store.

There is no partiality and no case left out: the translation is total, so the theorem
covers EVERY code-aware term. The named store premise `Relocates` is carried exactly as
w35 carries it, and the proof uses it in exactly one case — a `base` node, i.e. a base
subterm checked at the current store. The CODE-LITERAL case needs NO premise at all:
`.clean` re-indexes the payload to `payloadStore .clean Δ₀ Δ`, which is `Δ₀`
DEFINITIONALLY, so the literal's tree is typed at `(Δ₀, Δ₀)` and `tcode`'s premise is
discharged reflexively. That asymmetry is the whole content of the discipline at the
target. -/
theorem residualT_sound {Γ : Ctx} {CEnv : CtorEnv} {R : Rigid} {e : CExpr} {τ : Ty}
    {t : TExpr} (hr : ResidualT e t τ) {Δ₀ Δ : Store}
    (h : SType Γ CEnv .clean Δ₀ Δ R e τ) (hrel : Relocates Γ CEnv Δ Δ₀ R) :
    THasType Γ CEnv Δ₀ R t τ :=
  residualT_sound_aux h t hr hrel

/-- **THE CLOSED-PROGRAM COROLLARY.** At the empty store no relocation premise is
needed: ambient and current are the same object. -/
theorem residualT_sound_closed {CEnv : CtorEnv} {R : Rigid} {e : CExpr} {τ : Ty}
    {t : TExpr} (hr : ResidualT e t τ) (h : SType [] CEnv .clean [] [] R e τ) :
    THasType [] CEnv [] R t τ :=
  residualT_sound hr h (Relocates.self [] CEnv [] R)

/-- **A FULLY STAGED PROGRAM RESIDUALIZES SOUNDLY, UNCONDITIONALLY.** The staged program
`splice (quote (base e))` compiles to `tsplice (tcode τ (CBase τ e))`, and that target
term typechecks at the AMBIENT store with no store premise: the payload sits under a
quote, which `.clean` re-indexes to `Δ₀`. w35 proved the typing half for the residual
TERM; here the residual is a code literal and the theorem is about the target program's
typing, with the literal's premise discharged by the same re-indexing. -/
theorem complete_staging_soundT {Γ : Ctx} {CEnv : CtorEnv} {Δ₀ Δ : Store} {R : Rigid}
    {e : Expr} {τ : Ty}
    (h : SType Γ CEnv .clean Δ₀ Δ R (CExpr.splice (CExpr.quote (CExpr.base e))) τ) :
    ∀ t : TExpr, ResidualT (CExpr.splice (CExpr.quote (CExpr.base e))) t τ →
      THasType Γ CEnv Δ₀ R t τ := by
  intro t hr
  cases hr with
  | splice =>
      rename_i hr'
      cases hr' with
      | quote =>
          rename_i hre
          cases hre with
          | base =>
              cases h with
              | splice =>
                  rename_i hc
                  cases hc with
                  | quote =>
                      rename_i hb
                      cases hb with
                      | embed =>
                          rename_i hbase
                          exact THasType.tsplice
                            (THasType.tcode (THasCode.base _ _ hbase))

--------------------------------------------------------------------------------
-- 6. THE COMMUTATION THAT HOLDS NOW
--------------------------------------------------------------------------------

/-- The residual of a base term is a `tbase` node, and nothing else: the translation is
a HOMOMORPHISM on the first constructor. -/
theorem residualT_base {e : Expr} {t : TExpr} {τ : Ty} (h : ResidualT (CExpr.base e) t τ) :
    t = TExpr.tbase e := by
  cases h; rfl

/-- **THE RESIDUAL OF A QUOTE IS A CODE LITERAL, AND EVERY CODE LITERAL IS THE RESIDUAL
OF A QUOTE.** w35 had no such clause: `quote` was destroyed by its translation. This is
the homomorphism on the constructor boundary #1 was about. -/
theorem residualT_quote_iff {e_b : CExpr} {t : TExpr} {τ : Ty} :
    ResidualT (CExpr.quote e_b) t τ ↔
      ∃ (σ : Ty) (t' : CodeExpr σ), τ = Code σ ∧ t = TExpr.tcode σ t' ∧ Reifies e_b t' := by
  constructor
  · intro h
    cases h with
    | quote hr => exact ⟨_, _, rfl, rfl, hr⟩
  · intro ⟨σ, t', hτ, ht, hr⟩
    subst hτ
    subst ht
    exact ResidualT.quote hr

/-- The residual of a splice is a `tsplice` node over a residual: the homomorphism on
the third constructor. -/
theorem residualT_splice_iff {e_c : CExpr} {t : TExpr} {τ : Ty} :
    ResidualT (CExpr.splice e_c) t τ ↔ ∃ t', t = TExpr.tsplice t' ∧ ResidualT e_c t' (Code τ) := by
  constructor
  · intro h
    cases h with
    | splice hr => exact ⟨_, rfl, hr⟩
  · intro ⟨t', ht, hr⟩
    subst ht
    exact ResidualT.splice hr

/-- **QUOTE-OF-QUOTE HAS A LEFT SIDE NOW.** `quote (quote e) : Code (Code τ)` — the term
boundary #3 said had no image — residualizes to a code literal whose TREE is a quote node
whose payload is the inner template's tree. This is the commutation that holds: the
translation commutes with quote at EVERY level, because the target's `CQuote` is a
CONSTRUCTOR and not an elimination. -/
theorem residualT_quote_of_quote {e : CExpr} {τ : Ty} {t : CodeExpr τ}
    (hr : Reifies e t) :
    ResidualT (CExpr.quote (CExpr.quote e))
      (.tcode (Code τ) (.CQuote τ t)) (Code (Code τ)) :=
  ResidualT.quote (Reifies.quote hr)

/-- The tree of a quote is a quote node: reification commutes with quote structurally. -/
theorem Reifies.quote_iff {e_b : CExpr} {σ : Ty} {t : CodeExpr σ} :
    Reifies (CExpr.quote e_b) (.CQuote σ t) ↔ Reifies e_b t := by
  constructor
  · intro h; cases h; assumption
  · intro h; exact Reifies.quote h

/-- **A SPLICE OF A LITERAL IS A RUN OF A LITERAL**: `splice (quote e_b)` residualizes to
`tsplice (tcode σ ...)`. w35's `residual?_splice_quote` was the syntactic shadow of this;
here the payload's TREE is the object, and §5's theorem is what licenses the run. -/
theorem residualT_splice_quote {e_b : CExpr} {σ : Ty} {t : CodeExpr σ}
    (hr : Reifies e_b t) :
    ResidualT (CExpr.splice (CExpr.quote e_b)) (.tsplice (.tcode σ t)) σ :=
  ResidualT.splice (ResidualT.quote hr)

--------------------------------------------------------------------------------
-- 7. THE CLEAN-MODE FACT — the boundary erases the current store
--------------------------------------------------------------------------------

/-- **THE STORE BOUNDARY MAKES AN ESCAPING TEMPLATE'S TREE AMBIENT-TYPED.** For a
`.clean` code value at AMBIENT `Δ₀` and ARBITRARY current store `Δ`, the payload's tree
typechecks at `(Δ₀, Δ₀)`: the current store — the branch store a naive mode would leak —
does not appear in the tree's typing at all. That is `no_ill_scoped_code` carried to the
target's data, and it is what makes `tcode`'s premise (ambient = current) dischargeable
at every emission point. -/
theorem clean_quote_tree_is_ambient {Γ : Ctx} {CEnv : CtorEnv} {Δ₀ Δ : Store}
    {R : Rigid} {e_b : CExpr} {σ : Ty} {t : CodeExpr σ}
    (h : SType Γ CEnv .clean Δ₀ Δ R (CExpr.quote e_b) (Code σ)) (hr : Reifies e_b t) :
    THasCode Γ CEnv Δ₀ Δ₀ R σ t := by
  cases h with
  | quote _ _ _ _ _ _ _ _ hb => exact Reifies.typed_clean t hr hb

/-- The binders a tree's own `CLam` nodes introduce, outermost first: the tree's binder
context, the target-level counterpart of the source's `Γ`. -/
def bindersOf {τ : Ty} : CodeExpr τ → List (Label × Ty)
  | .CBase _ _ => []
  | .CHole _ _ => []
  | .CQuote _ t => bindersOf t
  | .CSplice _ t => bindersOf t
  | .CLam ℓ α t => (ℓ, α) :: bindersOf t

/-- The LABELS of `bindersOf` — the names a tree's own binders introduce, which is what a
hole's licence is checked against. (The type component of `bindersOf` is the binder's own
type; the licence lemmas below state the type agreement in `instantiates` form, which is
the form the derivation carries.) -/
def boundLabels {τ : Ty} (t : CodeExpr τ) : List Label := (bindersOf t).map Prod.fst

/-- `holes` of a binder node: a binder LICENSES its body's holes, it removes none, so
the holes of a `CLam` are its body's. -/
theorem holes_clam {ℓ : Label} {α β : Ty} {t : CodeExpr β} :
    holes (.CLam ℓ α t) = holes t := rfl

/-- **OPEN-CODE TREES ARE BUILT ONLY FROM AMBIENT-LICENSED INDICES.** Every hole of a
typeable tree is either a variable of the environment at the type the hole is used at,
or one of the labels a `CLam` node of the tree itself introduces — the licence is `Γ`
EXTENDED BY THE BINDERS the hole sits under, not any store, so no store fact can be
smuggled through a hole and no branch equation can be carried out of a template by one.
(The store-indexed part of the discipline is the `CBase` node, whose premise is
`HasType` at the tree's current store; §7's theorem above is what pins that store to
`Δ₀` under `.clean`.)

The second disjunct is what a binder node adds, and it is not optional: as stated
before `CLam` existed (every hole is `Γ`-licensed) the claim is FALSE under `CLam`,
because a binder's body may refer to the label the binder introduced. The induction is
on the TREE, so each case inverts the derivation it is given and the hypothesis at a
`CLam` is the body's derivation at the EXTENDED `Γ` — which is exactly the hygiene
argument. The one-binder form of it is `clam_hygienic` below. -/
theorem holes_ambient_licensed {τ : Ty} (t : CodeExpr τ) :
    ∀ {Γ : Ctx} {CEnv : CtorEnv} {Δ₀ Δ : Store} {R : Rigid}
      (_h : THasCode Γ CEnv Δ₀ Δ R τ t),
      ∀ p ∈ holes t,
        (∃ s : Scheme, lookupVar Γ p.1 = some s ∧ instantiates s p.2) ∨
          p.1 ∈ boundLabels t := by
  induction t with
  | CBase τ e =>
      intro Γ CEnv Δ₀ Δ R h p hp
      cases h with
      | base _ _ _ => simp [holes] at hp
  | CHole x τ =>
      intro Γ CEnv Δ₀ Δ R h p hp
      cases h with
      | hole _ _ hlook hinst =>
          simp only [holes, List.mem_singleton] at hp
          obtain ⟨rfl, rfl⟩ := hp
          exact Or.inl ⟨_, hlook, hinst⟩
  | CQuote σ t ih =>
      intro Γ CEnv Δ₀ Δ R h p hp
      cases h with
      | quote _ _ hb => exact ih hb p hp
  | CSplice σ t ih =>
      intro Γ CEnv Δ₀ Δ R h p hp
      cases h with
      | splice _ _ hb => exact ih hb p hp
  | CLam ℓ α t ih =>
      intro Γ CEnv Δ₀ Δ R h p hp
      cases h with
      | clam _ _ hb =>
          rcases ih hb p hp with ⟨s, hlook, hinst⟩ | hbound
          · by_cases hℓ : p.1 = ℓ
            · -- the hole names the binder: its label is one the tree itself introduces
              refine Or.inr ?_
              rw [hℓ]
              exact List.mem_map.mpr ⟨(ℓ, α), List.mem_cons_self .., rfl⟩
            · have hne : ¬ (ℓ = p.1) := fun h => hℓ h.symm
              exact Or.inl ⟨s, by
                simpa [lookupVar, List.find?, hne] using hlook, hinst⟩
          · -- a binder further in: already a label of the body's binder context
            obtain ⟨q, hq, hfst⟩ := List.mem_map.mp hbound
            exact Or.inr (List.mem_map.mpr ⟨q, List.mem_cons_of_mem _ hq, hfst⟩)

/-- **`clam_hygienic` — THE HYGIENE THEOREM.** The residual of a label-binder body has
its references CLOSED UNDER THE BINDER: every hole in the body of a well-typed
`CLam ℓ α t` is either

  * the BOUND LABEL `ℓ`, at a type the binder's own scheme `⟨[], α⟩` instantiates to —
    the binder introduces this one licence, at the type it declares, and no other;
  * or a variable licensed by the OUTER environment `Γ` (the lookup falls through the
    binder's entry in the extended `Γ`); or
  * a label a DEEPER `CLam` inside the body binds — the body's own binder context.

So nothing else can be a free reference of the body: not a store fact, not a name the
residual invents, not a label the binder does not declare. The type agreement is stated
as `instantiates ⟨[], α⟩ p.2` (the scheme form the derivation carries) rather than
syntactic equality with `α`.

The proof is the binder case of `holes_ambient_licensed`, read at the extended `Γ`. -/
theorem clam_hygienic {Γ : Ctx} {CEnv : CtorEnv} {Δ₀ Δ : Store} {R : Rigid}
    {ℓ : Label} {α β : Ty} {t : CodeExpr β}
    (h : THasCode Γ CEnv Δ₀ Δ R (Ty.fn α β) (.CLam ℓ α t)) :
    ∀ p ∈ holes t, (p.1 = ℓ ∧ instantiates ⟨[], α⟩ p.2) ∨
      (∃ s : Scheme, lookupVar Γ p.1 = some s ∧ instantiates s p.2) ∨
        p.1 ∈ boundLabels t := by
  cases h with
  | clam _ _ hb =>
      intro p hp
      rcases holes_ambient_licensed t hb p hp with ⟨s, hlook, hinst⟩ | hbound
      · by_cases hℓ : p.1 = ℓ
        · -- the extension's own entry: the binder, at the scheme it declares
          left
          refine ⟨hℓ, ?_⟩
          rw [lookupVar, List.find?] at hlook
          simp only [hℓ] at hlook
          obtain rfl : s = ⟨[], α⟩ := (Option.some.inj hlook).symm
          exact hinst
        · have hne : ¬ (ℓ = p.1) := fun h => hℓ h.symm
          right; left
          exact ⟨s, by
            simpa [lookupVar, List.find?, hne] using hlook, hinst⟩
      · exact Or.inr (Or.inr hbound)


--------------------------------------------------------------------------------
-- 8. The contrast with w35, on one and the same term
--------------------------------------------------------------------------------

/-- The environment of the positive demo: ONE variable `y : Int`. -/
def demoΓy : Ctx := [("y", ⟨[], demoInt⟩)]

/-- The payload: `y`, typeable in the ambient store (an ordinary variable). -/
theorem demoPayloadOk_at_ambient :
    HasType demoΓy [] [] Rigid.empty (Expr.var "y") demoInt :=
  HasType.var demoΓy [] [] Rigid.empty "y" ⟨[], demoInt⟩ demoInt
    (by simp [demoΓy, lookupVar])
    ⟨fun x => x, by simp [substVarTy, demoInt]⟩

/-- A LEGITIMATE escaping quote: a code value whose payload typechecks where it is built.
`.clean` mode derives it, so it is exactly the case boundary #1 was about. -/
theorem demoQuoteOk :
    SType demoΓy [] .clean [] [] Rigid.empty (CExpr.quote (CExpr.base (Expr.var "y")))
      (Code demoInt) :=
  SType.quote demoΓy [] .clean [] [] Rigid.empty (CExpr.base (Expr.var "y")) demoInt
    (SType.embed demoΓy [] .clean [] [] Rigid.empty _ demoInt demoPayloadOk_at_ambient)

/-- The residual of the legitimate escape: a code literal holding the payload's tree. -/
theorem demoQuoteOk_residual :
    ResidualT (CExpr.quote (CExpr.base (Expr.var "y")))
      (TExpr.tcode demoInt (CodeExpr.CBase demoInt (Expr.var "y"))) (Code demoInt) :=
  ResidualT.quote Reifies.base

/-- **BOUNDARY #1, RETIRED ON A WITNESS — the same term, both translations.** w35's
`residual?` has NO image for the escaping quote (`none`); the total residual has one, and
it TYPECHECKS: a code literal at `Code Int` in the target. The conjuncts are about the
identical term, so this is the sharpest form of the contrast. -/
theorem escape_has_an_image_now :
    residual? (CExpr.quote (CExpr.base (Expr.var "y"))) = none ∧
      THasType demoΓy [] [] Rigid.empty
        (TExpr.tcode demoInt (CodeExpr.CBase demoInt (Expr.var "y"))) (Code demoInt) :=
  ⟨rfl, residualT_sound demoQuoteOk_residual demoQuoteOk
    (Relocates.self demoΓy [] [] Rigid.empty)⟩

--------------------------------------------------------------------------------
-- 9. THE DATA-CASE NEGATIVE — the emitted literal does not typecheck where it lands
--------------------------------------------------------------------------------

/-- The payload of the counterexample, as the `Expr` `demoPayload` denotes. -/
def demoPayloadX : Expr := Expr.sel (Expr.var "r") demoℓ

/-- The tree of the escaping template: `. < r.ℓ >.` reified. Its single base node is the
payload, and its type is the code type. -/
def demoTrees : CodeExpr (Code demoInt) :=
  CodeExpr.CQuote demoInt (CodeExpr.CBase demoInt demoPayloadX)

/-- The counterexample's tree as a `Reifies` fact: the code value reifies to `demoTrees`.
(Stated as a relation rather than computed, for §3's reason.) -/
theorem naive_escape_reifies :
    Reifies (CExpr.quote demoPayload) demoTrees :=
  Reifies.quote Reifies.base

/-- **THE NAIVE TREE IS TYPED IF THE BRANCH STORE IS TAKEN AS THE AMBIENT STORE** — and
that is the leak, visible in the DATA: the base node's premise is `HasType` at `demoΔᵢ`,
the store the branch captured. The code value is emitted into `[]`, not into `demoΔᵢ`. -/
theorem naive_tree_typed_at_the_branch_store :
    THasCode demoΓ [] demoΔᵢ demoΔᵢ Rigid.empty (Code demoInt) demoTrees :=
  THasCode.quote _ _ (THasCode.base _ _ demoPayload_at_branch_store)

/-- **THE DATA-CASE NEGATIVE — THE EMITTED LITERAL DOES NOT TYPECHECK WHERE IT IS
EMITTED.** At the ambient store `[]` the tree has no typing: its base node would have to
embed `HasType demoΓ [] [] …`, which `payload_untypeable_ambient` refutes. So in
`.naive` mode a code literal is BUILT whose tree is ill-typed at the store the emitted
program is checked at — the MetaOCaml objection ("an `a`-typed template whose emitted
text is an `Int` literal, compiled where `a` is abstract") stated as a fact about the
emitted DATA. -/
theorem naive_tree_untypeable_where_emitted :
    ¬ THasCode demoΓ [] [] [] Rigid.empty (Code demoInt) demoTrees := by
  intro hc
  exact payload_untypeable_ambient
    (THasCode.base_inversion (THasCode.quote_inversion hc))

/-- **WHY THIS IS NOT w35's NEGATIVE.** w35's `naive_residual_unsound` says the residual
TERM `r.ℓ` is not typeable at the ambient store; that statement's translation-level
premise still HOLDS here (the partial translation does produce `r.ℓ`). What fails is new:
the code literal's TREE has no typing at the emission store, while it does have one when
the branch store is taken as ambient. The two facts together pin the failure to the DATA,
which is where the discipline has to act — a term-level statement cannot distinguish a
tree built at the branch store from one built at the ambient store. -/
theorem data_case_negative_is_about_the_data :
    residual? (CExpr.splice (CExpr.quote demoPayload)) =
        some (Expr.sel (Expr.var "r") demoℓ) ∧
      THasCode demoΓ [] demoΔᵢ demoΔᵢ Rigid.empty (Code demoInt) demoTrees ∧
      ¬ THasCode demoΓ [] [] [] Rigid.empty (Code demoInt) demoTrees :=
  ⟨rfl, naive_tree_typed_at_the_branch_store, naive_tree_untypeable_where_emitted⟩

/-- The discipline's answer on the same shape: `.clean` mode does not derive the code
value at all (`clean_rejects_escape`), so no tree is ever built — the negative is not
patched at the target, it is prevented at the source. -/
theorem no_naive_tree_under_the_discipline :
    ¬ SType demoΓ [] .clean [] demoΔᵢ Rigid.empty (CExpr.quote demoPayload) (Code demoInt) :=
  clean_rejects_escape

--------------------------------------------------------------------------------
-- 10. Sanity: the translation is total, and the target judgment is inhabited
--------------------------------------------------------------------------------

/-- Totality, restated for the residual: no term is left without an image, in either
mode. (The statement is deliberately weak — the point is that there is no `none` to
exclude, which is what w35 could not say.) -/
theorem residualT_total {Γ : Ctx} {CEnv : CtorEnv} {m : Mode} {Δ₀ Δ : Store} {R : Rigid}
    {e : CExpr} {τ : Ty} (h : SType Γ CEnv m Δ₀ Δ R e τ) :
    ∃ t : TExpr, ResidualT e t τ :=
  ResidualT.exists h

/-- A hole is a legal open-code node: its typing is the environment's, and it needs no
store at all. -/
example (Γ : Ctx) (CEnv : CtorEnv) (Δ₀ Δ : Store) (R : Rigid) (x : TName) (s : Scheme)
    (τ : Ty) (hlook : lookupVar Γ x = some s) (hinst : instantiates s τ) :
    THasCode Γ CEnv Δ₀ Δ R τ (.CHole x τ) :=
  THasCode.hole _ _ hlook hinst

/-- A closed tree needs no environment licence: its holes list is empty. -/
example : holes (CodeExpr.CBase demoInt (Expr.var "y")) = [] := rfl

/-- The residual of a base term is the base term — and it typechecks exactly when the
base term does. -/
example {Γ : Ctx} {CEnv : CtorEnv} {Δ : Store} {R : Rigid} {e : Expr} {τ : Ty}
    (hb : HasType Γ CEnv Δ R e τ) :
    THasType Γ CEnv Δ R (TExpr.tbase e) τ :=
  THasType.tbase hb

end Target
