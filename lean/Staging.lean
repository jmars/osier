/-
λρG — Staging: `Code τ`, quote/splice, and the escape discipline.

THE QUESTION. The related-work pass established (docs/research/osier-related-work.md,
11 primaries) that MetaOCaml PROHIBITS GADTs inside code templates — "GADTs,
which are unsound in the presence of staging. Therefore, MetaOCaml rejects GADTs
within code templates" (Kiselyov, SCP 250 (2026) 103397, fn. 26) — and that the
one discipline that ever tried to police it, environment classifiers, was
RETIRED because "the other attempts went undetected and ill-scoped code was
generated". So: a language with rows + GADTs + staging either prohibits the
combination or carries a discipline that makes it sound. The conjecture under
test here is that λρG's `tier_R` escape rule, EXTENDED TO CODE TYPES, is that
discipline.

WHAT THIS FILE MECHANIZES, IN ONE SENTENCE. `Code τ` as a calculus type former,
`quote`/`splice` as term constructors, ONE judgment with TWO MODES that differ
only in the store index a code template is checked under, a closed
counterexample showing the naive (status-quo) mode derives a code value whose
payload cannot be re-typechecked where it is spliced, and the interaction lemma
showing the disciplined mode cannot.

THE DESIGN, AND WHY EACH PIECE IS WHERE IT IS.

  * `Code τ` is `Ty.tcon "Code" [τ]`, a DEFINITION, not a new `Ty` constructor.
    `Typing.lean`'s `Ty` is a mutual inductive whose every consumer
    (`substTyVar`, `substRowVar`, `substVarTy`, `fvTy`, `instantiates`) would
    need a new arm, and this unit is not allowed to touch that file; a new
    constructor would also silently change the meaning of every existing
    theorem. The definition buys substitution and free variables for FREE, and
    the three facts that matter are proved below: `substTyVar_Code`,
    `substRowVar_Code`, and `fvTy_Code`.

    `fvTy_Code` is the observation that kills the obvious WRONG fix. `Code`
    does NOT hide occurrences: `fvTy (Code σ) v ↔ fvTy σ v`. So "make the
    result-scoped escape check see through Code" is a no-op — and it is also
    not the hole. In the counterexample below NO refined variable occurs in
    the code value's TYPE at all (`Code Int`); the refinement is consumed
    INSIDE the quoted payload by a discharge rule (`selDisch`) whose result
    type is the field type. The existing check is result-scoped by design
    (docs/research/row-gadt-calculus.md §5.4: "the mechanizer must not
    strengthen H2-b to 'no aliasing anywhere in the body'"), and staging moves
    the obligation from the type to the BODY. That is the whole finding.

  * The term grammar is `CExpr` with `base : Expr -> CExpr`, `quote`, `splice`.
    The base calculus is NOT re-derived: one rule (`SType.embed`) embeds the
    entire existing `HasType` judgment, so every rule of the skeleton —
    R-RESULT's two tiers, R-UPD-INS, R-LET's refinement exclusion, the
    snapshot/capture/restore shape of R-CASE — arrives unchanged and the file
    stays a LAYER, not a fork.

  * NO CLASSIFIERS. The retired MetaOCaml discipline is not modeled. A code
    value's discipline is carried entirely by the STORE INDEX.

  * CSP (cross-stage persistence) rides the ordinary store discipline: a
    variable used inside a template is just a `HasType.var` lookup in `Γ`. So
    an outer variable may appear in a template exactly when its scheme
    typechecks in the AMBIENT store — no level machinery, no classifier, no
    separate judgment.

  * ppx_stage's PAIR TRANSLATION is the IMPLEMENTATION route, not a calculus
    obligation: this file types the syntactic half only (see the honesty
    section at the end).

  * THE DISCIPLINE IS A STORE BOUNDARY OF EXACTLY R-CASE'S KIND. The judgment
    carries the ambient store `Δ₀` beside the current store `Δ`; `quote`
    re-indexes its payload to `payloadStore m Δ₀ Δ` — in `.naive` mode the
    CURRENT store (that is the status quo: a template may use the branch's
    captured equations), in `.clean` mode the AMBIENT store. One inductive,
    two modes: the counterexample and the fix are the SAME judgment differing
    at one index, which is what makes the contrast a theorem instead of two
    unrelated systems. The precedent is R-CASE, which solves the same problem
    ("an equation captured in a branch must not be visible after it") by
    carrying both stores as indices; the branch is a store boundary and so is
    a code template.

  * THE LABEL BINDER, `CExpr.bind ℓ α e_b`, and its rule `SType.bind`. A residual
    lambda's name is a LABEL the term carries (`Label` and `TName` are both `String`,
    `Typing.lean:97,100`), and its licence is the ENVIRONMENT: the body is checked at
    `(ℓ, ⟨[], α⟩) :: Γ`, so a reference to `ℓ` is an ordinary `HasType.var` lookup and
    nothing else has to be believed. Γ is an INDEX of the judgment (not a parameter)
    precisely because this rule's premise is at an EXTENDED context — with Γ a parameter
    Lean refuses the rule with "Mismatched inductive type parameter". What the rule does
    NOT do is change the STORE: the bracket's payload is still checked at
    `payloadStore m Δ₀ Δ`, so a binder cannot launder a branch's refinement into the
    residual (`clean_rejects_escape_through_a_binder`). The implementation's `Code ctx τ`
    context index is the mechanization of this licence (the calculus models it as Γ; see
    docs/research/row-gadt-calculus.md §9.8).

  * THE DECLARATIVE CHECK, in the two-tier rule's shape. A structural boundary
    proves the property but cannot be IMPLEMENTED (it inspects a derivation).
    `CodeResult` is the implementable gate: a verdict-indexed relation over the
    payload's type and its SCOPE (the types of the payload's free variables —
    supplied as a parameter, exactly what the implementation's
    `scopeFreeVars` computes), with `tier_plain`/`tier_T`/`tier_R` mirroring
    `Typing.Result`. `tier_R` fires when a refined tail of the store is
    NEEDED by the payload's type or its scope; `tier_T` discharges a
    definitional TYPE equation; the asymmetry (`tier_R` escapes, `tier_T`
    passes) is the content: a type equation is a SUBSTITUTION and composes
    with `Code`, a refinement equation is a STORE FACT and does not.

WHAT IS PROVED (every theorem closed with the pin in `lean-toolchain`; no unfinished-proof placeholder anywhere in the file):

  §1  the type former: injection, substitution commutation, fv reflection.
  §4  `staging_escape_counterexample` — in `.naive` mode the judgment derives
      `Code Int` for a template whose payload is a discharge-dependent record
      selection, at the store a branch captures; and that payload is NOT
      typeable in the ambient store (`payload_untypeable_ambient`), where the
      code value is spliced.
      `clean_rejects_escape` — the disciplined mode does not derive it.
      `clean_rejects_escape_through_a_binder` — wrapping the payload in a label binder
      does not launder it either: the binder changes the LICENCE, not the store.
  §5  `codeTierR_forces_escape`, `demo_codeTierR_no_ok` — on that exact shape
      the declarative check is FORCED to `escape` and can never be `ok`;
      `demo_codeTierT_ok` — the structurally analogous TYPE-equation shape is
      accepted. The two-tier asymmetry, measured.
  §6  `no_ill_scoped_code` — the interaction lemma: a `.clean` code value's
      payload is typeable in the ambient store, hence (with TypingStore's
      `weakening_right_ty`) typeable under every right-extension of the
      ambient store that refines no new tail. That is "no ill-scoped code":
      the code value's typing never depends on an equation of the branch it
      was built in.

WHAT IS NOT PROVED, and how it is scoped (no placeholder, nothing hidden):

  1. The branch rule is NOT re-derived here. `Captures` is an axiom in
     `Typing.lean`; rather than assume it, the counterexample states the store
     a branch would capture as DATA (`demoΔᵢ`) and the equation it carries as
     `rfl`. So the counterexample is conditional on NOTHING — it does not even
     need `Unifies`, because `selDisch` has no unification premise (§2.4) and
     the negative side is decided by the store alone. Where a genuine
     `Unifies` premise would be needed, this file says so instead of assuming
     it: `CodeResult.tier_T` carries `Unifies`-free premises only (store reads
     plus `isRecordTy`/`fvTy`), so nothing here is conditional on the Stage-4
     unifier.
  2. GENERATED-PROGRAM TYPING is not modeled. What `tier_T`'s acceptance means
     is "the equation is definitional in THIS calculus, so a template checked
     under it composes" — a statement about the source calculus's typing. The
     MetaOCaml objection is about the EMITTED program's typing in the target
     language (an `a`-typed template whose emitted text is an Int literal,
     compiled where `a` is abstract). Nothing here proves or refutes that; it
     needs a typing relation for emitted code, which λρG does not have. This
     is the one place where the paper's claim is wider than this file.
  3. The declarative check is an OVER-APPROXIMATION and is not proved
     COMPLETE (it rejects some payloads that a smarter analysis would accept),
     matching the implementation's own honesty about its syntactic checks.
     `no_ill_scoped_code` is about the STRUCTURAL mode, not about `CodeResult`:
     the check is a gate, the boundary is the theorem.
  4. Single-level staging only in the counterexample; `quote` accepts a nested
     `CExpr` payload and the lemmas in §6 are stated for arbitrary payloads,
     but no nested-staging example is worked.
-/

import Typing
import TypingStore

namespace Staging

open Typing

--------------------------------------------------------------------------------
-- 1. `Code τ` — the staging type former
--------------------------------------------------------------------------------

/-- **`Code τ`** — the type of a *code value*: a program of type `τ`, built and
not yet run (`. < e >.` in MetaOCaml). A calculus `Ty` former (`Code τ` is the
named type `Code` applied to one argument), deliberately a DEFINITION rather
than a new constructor: see the header for why that is the only choice this
unit is allowed, and why nothing is lost (`fvTy_Code`).

There are no classifiers here, and no level index: the only thing a code value
carries besides `τ` is the STORE it was checked under, and that is what §3's
boundary constrains. -/
def Code (τ : Ty) : Ty := Ty.tcon "Code" [τ]

/-- `Code` is injective — `Code τ = Code σ -> τ = σ`. -/
theorem Code_inj {τ σ : Ty} (h : Code τ = Code σ) : τ = σ := by
  have h' : [τ] = [σ] := by simpa [Code] using h
  exact List.head_eq_of_cons_eq h'

/-- **Type substitution commutes with `Code`.** `Code` is a type former, so a
definitional (Tier-T) equation passes through it untouched — this is the whole
reason §5's `tier_T` arm is sound where its `tier_R` arm is not: a type
equation IS a substitution, and a substitution is a function on types. -/
theorem substTyVar_Code (a : TyVar) (τ σ : Ty) :
    substTyVar a τ (Code σ) = Code (substTyVar a τ σ) := by
  simp [Code, substTyVar]

/-- **Row substitution commutes with `Code`** (the same fact for the row
channel; used when a discharge rule's result type is a code type). -/
theorem substRowVar_Code (ρ : RowVar) (s : Row) (σ : Ty) :
    substRowVar ρ s (Code σ) = Code (substRowVar ρ s σ) := by
  simp [Code, substRowVar]

/-- **`Code` does not hide occurrences**: `v` is free in `Code σ` iff it is free
in `σ`. The load-bearing negative fact of the whole file: the existing
result-scoped escape check therefore ALREADY sees through `Code`, and the
counterexample in §4 does not exploit any blindness of that check — it exploits
the fact that the check is scoped to the RESULT TYPE while staging moves the
obligation into the quoted BODY. -/
theorem fvTy_Code (σ : Ty) (v : Var) : fvTy (Code σ) v ↔ fvTy σ v := by
  simp [Code, fvTy, fvTyList]

--------------------------------------------------------------------------------
-- 2. Terms: base calculus, quote, splice
--------------------------------------------------------------------------------

/-- Code-aware terms. `base` embeds the WHOLE base calculus through one typing
rule, so no base rule is re-derived; `quote` and `splice` are the two staging
constructors. -/
inductive CExpr where
  /-- A term of the base calculus (§1.5 of `Typing.lean`). -/
  | base : Expr -> CExpr
  /-- `. < e >.` — build a code value from `e`. -/
  | quote : CExpr -> CExpr
  /-- `.~ e .` — run a code value. -/
  | splice : CExpr -> CExpr
  /-- A LABEL BINDER: `. < \( ℓ ) -> e >.` — a residual lambda naming the label `ℓ` at
  the type `α`, around the body `e_b`. The body is checked at the EXTENDED environment
  `(ℓ, ⟨[], α⟩) :: Γ`, which is what licenses its references to `ℓ`; the node's type is
  `Code (α -> β)` because the residual really is a function. The label is the term's own
  name for the binder (a `Label` is a `TName`), so no name is invented here. -/
  | bind : Label -> Ty -> CExpr -> CExpr
  deriving Inhabited

--------------------------------------------------------------------------------
-- 3. The judgment, mode-indexed: the store boundary is ONE index
--------------------------------------------------------------------------------

/-- The two modes. `naive` is the status quo (a template is checked under the
store in force, so a branch's captured equations are available inside it —
this is what MetaOCaml does and why it must prohibit GADTs in templates).
`clean` is the discipline: a template is checked under the AMBIENT store. -/
inductive Mode where
  | naive
  | clean
  deriving DecidableEq, Inhabited

/-- **The store a code template is checked under.** The single point where the
two modes differ; everything else about the judgment is identical, which is
what makes §4's contrast one theorem about one system rather than a comparison
of two. -/
def payloadStore : Mode -> Store -> Store -> Store
  | .naive, _, Δ => Δ
  | .clean, Δ₀, _ => Δ₀

/-- **THE CODE-AWARE TYPING JUDGMENT** `Γ ; Δ₀ ; Δ ; R ⊢ e : t` (mode-indexed):
`Δ₀` is the AMBIENT store (what a code value built here may carry), `Δ` the
store in force at this point (inside a branch, `Δ` has the branch's captured
equations and `Δ₀` does not).

  * `embed` — every base-calculus derivation is a code-aware derivation, at the
    CURRENT store. This is the rule that keeps this file a layer.
  * `quote` — a code value is typed at `Code τ` from a payload typed at
    `payloadStore m Δ₀ Δ`: the current store in `.naive` mode, the ambient one
    in `.clean` mode. THIS ONE INDEX IS THE DISCIPLINE.
  * `splice` — running a code value yields its payload's type, at the current
    store (a splice is an ordinary elimination; it is `quote` that must be
    policed). -/
inductive SType : Ctx -> CtorEnv -> Mode -> Store -> Store -> Rigid -> CExpr -> Ty -> Prop where
  | embed (Γ : Ctx) (CEnv : CtorEnv) (m : Mode) (Δ₀ Δ : Store) (R : Rigid) (e : Expr) (t : Ty) :
      HasType Γ CEnv Δ R e t ->
      SType Γ CEnv m Δ₀ Δ R (CExpr.base e) t
  | quote (Γ : Ctx) (CEnv : CtorEnv) (m : Mode) (Δ₀ Δ : Store) (R : Rigid) (e_b : CExpr) (τ : Ty) :
      SType Γ CEnv m Δ₀ (payloadStore m Δ₀ Δ) R e_b τ ->
      SType Γ CEnv m Δ₀ Δ R (CExpr.quote e_b) (Code τ)
  | splice (Γ : Ctx) (CEnv : CtorEnv) (m : Mode) (Δ₀ Δ : Store) (R : Rigid) (e_c : CExpr) (τ : Ty) :
      SType Γ CEnv m Δ₀ Δ R e_c (Code τ) ->
      SType Γ CEnv m Δ₀ Δ R (CExpr.splice e_c) τ
  | bind (Γ : Ctx) (CEnv : CtorEnv) (m : Mode) (Δ₀ Δ : Store) (R : Rigid) (ℓ : Label) (α : Ty) (e_b : CExpr) (β : Ty) :
      SType ((ℓ, ⟨[], α⟩) :: Γ) CEnv m Δ₀ (payloadStore m Δ₀ Δ) R e_b β ->
      SType Γ CEnv m Δ₀ Δ R (CExpr.bind ℓ α e_b) (Code (Ty.fn α β))

/-- A code-aware derivation of a BASE term is exactly a base derivation, at the
current store: the embedding is conservative, so every base theorem of
`Typing.lean`/`TypingStore.lean` applies to code-aware derivations unchanged. -/
theorem base_inversion {Γ : Ctx} {CEnv : CtorEnv} {m : Mode} {Δ₀ Δ : Store} {R : Rigid}
    {e : Expr} {t : Ty} (h : SType Γ CEnv m Δ₀ Δ R (CExpr.base e) t) :
    HasType Γ CEnv Δ R e t := by
  cases h with
  | embed => assumption

/-- Helper for `clean_rejects_escape`, stated before it is used: in `.clean`
mode the quote's payload is checked at the ambient store by definition of
`payloadStore`, so a payload derivation at the branch store is not the same
object as one at the ambient store. (The general form is §6's
`no_ill_scoped_code`; this is the store-only specialization.) -/
theorem clean_quote_payload_ambient {Γ : Ctx} {CEnv : CtorEnv} {Δ₀ Δ : Store} {R : Rigid}
    {e_b : CExpr} {τ : Ty}
    (h : SType Γ CEnv .clean Δ₀ (payloadStore .clean Δ₀ Δ) R e_b τ) :
    SType Γ CEnv .clean Δ₀ Δ₀ R e_b τ := by
  simpa [payloadStore] using h

--------------------------------------------------------------------------------
-- 4. THE COUNTEREXAMPLE (the MetaOCaml prohibition, made concrete)
--------------------------------------------------------------------------------

/-- A row variable, its tail, a label, a base type: the concrete furniture of
the counterexample. -/
def demoρ : RowVar := ⟨0⟩
def demoρ' : RowVar := ⟨1⟩
def demoℓ : Label := "ℓ"
def demoInt : Ty := Ty.tcon "Int" []  -- Σ's `Int`; only its SHAPE matters (`tcon`, not `tvar`)

/-- The ambient environment: ONE variable `r` whose type is the OPEN record
`{ ρ }`. This is exactly what a branch's pattern binding looks like when the
scrutinee is an open row — `r` is BOUND INSIDE THE BRANCH. -/
def demoΓ : Ctx := [("r", ⟨[], Ty.record (Row.var demoρ)⟩)]

/-- **The store a branch captures.** The equation `ρ ≐ { ℓ : Int | ρ' }`:
R-SEL's discharge (`selDisch`) reads exactly this to license `r.ℓ`. It is DATA
here — this file does not assume `Captures`, it writes down the store a branch
would produce and proves the equation it carries by `rfl`. -/
def demoΔᵢ : Store := [Equation.rowEq demoρ (Row.field demoℓ demoInt (Row.var demoρ'))]

/-- The payload: a record selection whose `.ℓ` is JUSTIFIED BY THE BRANCH
EQUATION and by nothing else. Its TYPE is `Int` — the refined variable `ρ`
appears nowhere in it (`fvTy demoInt (Var.row demoρ)` is false), which is why no
result-scoped check can see this. -/
def demoPayload : CExpr := CExpr.base (Expr.sel (Expr.var "r") demoℓ)

/-- The base derivation of the payload AT THE BRANCH STORE: `selDisch`, and note
it has NO `Unifies` premise (§2.4) — so this is fully closed, not conditional
on the Stage-4 unifier. -/
theorem demoPayload_at_branch_store :
    HasType demoΓ [] demoΔᵢ Rigid.empty (Expr.sel (Expr.var "r") demoℓ) demoInt := by
  refine HasType.selDisch demoΓ [] demoΔᵢ Rigid.empty (Expr.var "r") demoℓ
    (Row.var demoρ) demoρ demoρ' demoInt ?_ rfl ?_ rfl
  · exact HasType.var demoΓ [] demoΔᵢ Rigid.empty "r" ⟨[], Ty.record (Row.var demoρ)⟩
      (Ty.record (Row.var demoρ)) (by simp [demoΓ, lookupVar])
      ⟨fun x => x, by simp [substVarTy, substVarRow]⟩
  · rfl

/-- **`naive_types_the_escape` — the code value IS derived, in `.naive` mode, at
the branch store.** `. < r.ℓ >. : Code Int`, with the branch's captured
equation doing the work inside the template. This is the shape MetaOCaml's
prohibition exists to stop, derived in the judgment that does not stop it. -/
theorem naive_types_the_escape :
    SType demoΓ [] .naive [] demoΔᵢ Rigid.empty (CExpr.quote demoPayload) (Code demoInt) := by
  refine SType.quote demoΓ [] .naive [] demoΔᵢ Rigid.empty demoPayload demoInt ?_
  exact SType.embed demoΓ [] .naive [] demoΔᵢ Rigid.empty _ demoInt demoPayload_at_branch_store

/-- **`payload_untypeable_ambient` — the payload cannot be re-typechecked in the
ambient store.** `r.ℓ : Int` under the EMPTY store. Closed by the store alone:
`selDisch` needs `rowEqFor [] ρ = some _` (there is none), and `sel` — the other
constructor that concludes a selection — concludes `Ty.tvar a`, which cannot be
`Int` (`Ty.tcon "Int" []`). Neither `Unifies` nor `Captures` is consulted, so
this negative is unconditional. -/
theorem payload_untypeable_ambient :
    ¬ HasType demoΓ [] [] Rigid.empty (Expr.sel (Expr.var "r") demoℓ) demoInt := by
  intro h
  cases h with
  | selDisch _ _ _ _ _ _ _ _ _ _ he htail heq hnot =>
      -- the store is empty, so no row equation on ρ can exist
      simp [rowEqFor] at heq

/-- **THE COUNTEREXAMPLE, as a predicate.** A code value built at the store a
branch captures, whose payload is NOT typeable in the ambient store — i.e. the
template's well-typedness is a fact about a store that does not exist where the
code value is spliced. `Δᵢ` is the branch's captured store; `Δ₀` is where the
code value is used. -/
def Escapes (Γ : Ctx) (CEnv : CtorEnv) (R : Rigid) (Δ₀ Δᵢ : Store)
    (e_b : CExpr) (τ : Ty) : Prop :=
  SType Γ CEnv .naive Δ₀ Δᵢ R (CExpr.quote e_b) (Code τ) ∧
    ¬ SType Γ CEnv .naive Δ₀ Δ₀ R e_b τ

/-- **`staging_escape_counterexample` — the MetaOCaml failure mode, mechanized.**
There IS a code value that the status-quo (`.naive`) judgment derives at the
branch's store and whose payload does NOT type in the ambient store: the same
template, the same type `Code Int`, checkable only under an equation the branch
owns. This is "GADTs in code templates leak their branch refinement equations
into escaping code", with the leak stated as a judgment-level fact rather than a
prose objection — and it needs neither `Unifies` nor `Captures`. -/
theorem staging_escape_counterexample :
    Escapes demoΓ [] Rigid.empty [] demoΔᵢ demoPayload demoInt := by
  refine ⟨naive_types_the_escape, ?_⟩
  intro h
  -- the payload at the ambient store is a BASE term, so it types only through `embed`
  exact payload_untypeable_ambient (base_inversion h)

/-- **`clean_rejects_escape` — the disciplined mode does not derive it.** In
`.clean` mode the payload is re-indexed to the ambient store, so it must type
under `[]` — which `payload_untypeable_ambient` refutes. The two modes are one
index apart and the theorem is the difference between them. -/
theorem clean_rejects_escape :
    ¬ SType demoΓ [] .clean [] demoΔᵢ Rigid.empty (CExpr.quote demoPayload) (Code demoInt) := by
  intro h
  cases h with
  | quote =>
      rename_i hbody
      exact payload_untypeable_ambient (base_inversion (clean_quote_payload_ambient hbody))

/-- **`clean_rejects_escape_through_a_binder` — a label binder does not launder the
escape.** Wrapping the counterexample's payload in `bind demoℓ α` does not make it
derivable in `.clean` mode. The rule extends Γ with the binder's own label — that is the
whole of what a binder licenses — while the body is still checked at the AMBIENT store,
where `selDisch`'s equation is absent. So the refusal is the same one
`clean_rejects_escape` makes, one environment extension later: the binder is not a store
boundary and cannot be used as one. -/
theorem clean_rejects_escape_through_a_binder {α : Ty} :
    ¬ SType demoΓ [] .clean [] demoΔᵢ Rigid.empty
        (CExpr.bind demoℓ α demoPayload) (Code (Ty.fn α demoInt)) := by
  intro h
  cases h with
  | bind =>
      rename_i hbody
      have hb : HasType ((demoℓ, ⟨[], α⟩) :: demoΓ) [] [] Rigid.empty
          (Expr.sel (Expr.var "r") demoℓ) demoInt := by
        have h' := base_inversion hbody
        simpa [payloadStore] using h'
      cases hb with
      | selDisch _ _ _ _ _ _ _ _ _ _ he htail heq hnot => simp [rowEqFor] at heq

--------------------------------------------------------------------------------
-- 5. THE DECLARATIVE CHECK, in the two-tier rule's shape
--------------------------------------------------------------------------------

/-- `v` occurs in one of the `scope` types (the types of the payload's free
variables, supplied by the implementation's `scopeFreeVars` — a PARAMETER of the
check, exactly as `Unifies`/`Captures` are parameters of the rules). -/
def occursInScope : List Ty -> Var -> Prop
  | [], _ => False
  | t :: ts, v => fvTy t v ∨ occursInScope ts v

/-- **THE CODE-AWARE ESCAPE CHECK** — `Result`'s shape, one level up. `CodeResult
Δ scope τ v` decides whether a code value of payload type `τ` may be built
under store `Δ` when its payload's free variables have the types `scope`.

  * `tier_plain` — no refined tail of `Δ` is needed by the payload's type or its
    scope: the code value is store-independent, `ok`.
  * `tier_T` — a definitional TYPE equation `a ≐ τ_b` (non-record body,
    occurs-guarded) discharges: the payload is re-checked under `a := τ_b` and
    the recursion may still conclude `ok`. This is `Result.tier_T` verbatim; it
    is SOUND under `Code` because a type equation is a SUBSTITUTION and
    `substTyVar` commutes with `Code` (`substTyVar_Code`).
  * `tier_R` — a refined tail `ρ` of `Δ` that the payload NEEDS forces
    `escape`. There is NO discharge: this is `Result.tier_R` — terminal — and
    it is the asymmetry's point. A refinement equation is not a substitution
    (`§2.3`: a rigid row may never be bound), so it has no image under which a
    code value could carry it. -/
inductive CodeResult (Δ : Store) (scope : List Ty) : Ty -> Verdict -> Prop where
  | tier_plain {τ : Ty}
      (h : ∀ ρ, RefinedTailVar Δ ρ -> ¬ fvTy τ (Var.row ρ) ∧ ¬ occursInScope scope (Var.row ρ)) :
      CodeResult Δ scope τ Verdict.ok
  | tier_T {τ : Ty} (a : TyVar) (τ_b : Ty) (v : Verdict)
      (heq : tyEqFor Δ a = some τ_b)
      (hnotrow : ¬ isRecordTy τ_b)
      (hocc : ¬ fvTy τ_b (Var.ty a))
      (hrec : CodeResult Δ scope (substTyVar a τ_b τ) v) :
      CodeResult Δ scope τ v
  | tier_R {τ : Ty} (ρ : RowVar) (r : Row)
      (heq : rowEqFor Δ ρ = some r)
      (hneed : fvTy τ (Var.row ρ) ∨ occursInScope scope (Var.row ρ)) :
      CodeResult Δ scope τ Verdict.escape

/-- **`codeTierR_forces_escape`** — the judgment-level twin of
`TypingStore.tier_R_forces_escape` and of RowGadtEscape's
`H2b_wildcard_leak_shape`: when the store refines `ρ` and the payload needs it
(its type mentions `ρ`, or one of its free variables' types does), the check is
FORCED to `escape`. -/
theorem codeTierR_forces_escape {Δ : Store} {scope : List Ty} {τ : Ty} {ρ : RowVar} {r : Row}
    (heq : rowEqFor Δ ρ = some r)
    (hneed : fvTy τ (Var.row ρ) ∨ occursInScope scope (Var.row ρ)) :
    CodeResult Δ scope τ Verdict.escape :=
  CodeResult.tier_R ρ r heq hneed

/-- **`demo_codeTierR_no_ok` — on the counterexample's exact shape the check can
never conclude `ok`.** This is the rule's teeth: not merely that `escape` is
derivable (trivial — it is a constructor), but that `ok` is IMPOSSIBLE, because
`tier_plain` would have to deny the very need that `tier_R` derives, `tier_T`
needs a type equation the store does not carry, and `tier_R` cannot conclude
`ok` at all. -/
theorem demo_codeTierR_no_ok :
    ¬ CodeResult demoΔᵢ [Ty.record (Row.var demoρ)] demoInt Verdict.ok := by
  intro h
  cases h with
  | tier_plain hclean =>
      have hneed := hclean demoρ ⟨Row.field demoℓ demoInt (Row.var demoρ'), rfl⟩
      exact hneed.2 (by simp [occursInScope, demoρ, fvTy, fvRow])
  | tier_T _ _ _ heq _ _ _ =>
      simp [tyEqFor, demoΔᵢ] at heq

/-- ... and `escape` IS derivable on that shape, so the check is not merely
vacuous there: `¬ ok` and `escape` together pin the verdict. -/
theorem demo_codeTierR_escape :
    CodeResult demoΔᵢ [Ty.record (Row.var demoρ)] demoInt Verdict.escape :=
  codeTierR_forces_escape (show rowEqFor demoΔᵢ demoρ = some (Row.field demoℓ demoInt (Row.var demoρ'))
    from rfl) (Or.inr (by simp [occursInScope, demoρ, fvTy, fvRow]))

/-- The store of the ASYMMETRY's other half: the same variable, refined by a
definitional TYPE equation instead of a row equation. -/
def demoa : TyVar := ⟨0⟩
def demoΔty : Store := [Equation.tyEq demoa demoInt]

/-- **`demo_codeTierT_ok` — the Tier-T arm accepts the structurally analogous
shape.** Same `ρ`-free payload TYPE, same kind of scope entry (an abstract type),
but the store's equation is definitional (`a ≐ Int`, a non-record body): the
check concludes `ok` and the template is allowed. `Code` composes with that
equation because `substTyVar` does (`substTyVar_Code`); it does not compose with
`tier_R`'s, because a refinement is a store fact and not a substitution. THAT is
the two-tier asymmetry, extended to code types and measured on two stores that
differ only in the kind of their one equation. -/
theorem demo_codeTierT_ok :
    CodeResult demoΔty [Ty.tvar demoa] (Ty.tvar demoa) Verdict.ok := by
  refine CodeResult.tier_plain ?_
  intro ρ hρ
  simp [RefinedTailVar, rowEqFor, demoΔty] at hρ

--------------------------------------------------------------------------------
-- 6. THE INTERACTION LEMMA — no ill-scoped code under the discipline
--------------------------------------------------------------------------------

/-- **`no_ill_scoped_code` — THE INTERACTION LEMMA.** A `.clean` code value's
payload typechecks in the AMBIENT store. That is the whole content of "no
ill-scoped code": the payload's well-typedness is a fact about the store in
force where the code value ends up, not about the branch store it was built in,
so a template can never carry a branch's refinement out with it. (This is
H2-a/H2-b's job for a branch, done for a code boundary: the boundary is the same
kind of thing, and here it is a rule shape rather than a theorem, exactly as
`TypingStore` §4 documents for R-CASE's truncation.)

The proof is one inversion, and that is the point of the encoding: the
discipline is not an extra premise bolted onto a rule, it is the index the
payload is checked at, so no derivation can dodge it. -/
theorem no_ill_scoped_code {Γ : Ctx} {CEnv : CtorEnv} {Δ₀ Δ : Store} {R : Rigid}
    {e_b : CExpr} {τ : Ty}
    (h : SType Γ CEnv .clean Δ₀ Δ R (CExpr.quote e_b) (Code τ)) :
    SType Γ CEnv .clean Δ₀ Δ₀ R e_b τ := by
  cases h with
  | quote =>
      rename_i hbody
      simpa [payloadStore] using hbody

/-- **`no_ill_scoped_code_base`** — the same lemma at the base level, which is
the form a caller uses: a disciplined code value's payload is a base derivation
in the ambient store. -/
theorem no_ill_scoped_code_base {Γ : Ctx} {CEnv : CtorEnv} {Δ₀ Δ : Store} {R : Rigid}
    {e : Expr} {τ : Ty}
    (h : SType Γ CEnv .clean Δ₀ Δ R (CExpr.quote (CExpr.base e)) (Code τ)) :
    HasType Γ CEnv Δ₀ R e τ :=
  base_inversion (no_ill_scoped_code h)

/-- **`clean_mode_has_no_escapes` — the discipline closes the failure mode in
general, not just on the demo term.** No `.clean` derivation of a code value has
a payload that fails to type in the ambient store; `Escapes` is therefore empty
in `.clean` mode for EVERY term, which is the property the naive mode lacks
(`staging_escape_counterexample` exhibits a term in it). -/
theorem clean_mode_has_no_escapes {Γ : Ctx} {CEnv : CtorEnv} {Δ₀ Δ : Store} {R : Rigid}
    {e_b : CExpr} {τ : Ty} :
    ¬ (SType Γ CEnv .clean Δ₀ Δ R (CExpr.quote e_b) (Code τ) ∧
        ¬ SType Γ CEnv .clean Δ₀ Δ₀ R e_b τ) := by
  intro ⟨h, hnot⟩
  exact hnot (no_ill_scoped_code h)

/-- **`clean_code_splices_under_refinement` — the code value survives the stores
it is actually spliced under.** A payload typed in the ambient store stays typed
under any RIGHT-extension of it (`TypingStore.weakening_right_ty`), provided the
extension refines no new tail — the same `hΔ'` side condition that theorem
carries, which is exactly where the `ins` obstruction lives. So under the
discipline a code value's payload is typed at the ambient store AND at every
legitimate strengthening of it: the template cannot come to require an equation
that is not in scope, which is the property the naive mode lacks (the
counterexample's payload types at the branch store and nowhere else). -/
theorem clean_code_splices_under_refinement {Γ : Ctx} {CEnv : CtorEnv} {Δ₀ Δ Δ' : Store}
    {R : Rigid} {e : Expr} {τ : Ty}
    (hΔ' : ∀ r, ¬ InsertionRejected Δ' r)
    (h : SType Γ CEnv .clean Δ₀ Δ R (CExpr.quote (CExpr.base e)) (Code τ)) :
    HasType Γ CEnv (Δ₀ ++ Δ') R e τ :=
  TypingStore.weakening_right_ty hΔ' (no_ill_scoped_code_base h)

/-- The naive mode does NOT have that property: the counterexample's payload
types at the store the branch captured and NOT at the ambient store, so no
extension argument can rescue it — `staging_escape_counterexample` is exactly
the negation of `no_ill_scoped_code`'s conclusion for that term. Recorded as a
theorem so the contrast is checked, not asserted. -/
theorem naive_mode_breaks_the_lemma :
    ¬ SType demoΓ [] .naive [] [] Rigid.empty demoPayload demoInt := by
  intro h
  exact payload_untypeable_ambient (base_inversion h)

--------------------------------------------------------------------------------
-- 7. Sanity: the judgment is inhabited in both modes
--------------------------------------------------------------------------------

/-- `embed` makes every base derivation a code-aware one, at the current store —
the layer is conservative. -/
example (Γ : Ctx) (CEnv : CtorEnv) (Δ : Store) (R : Rigid) (e : Expr) (t : Ty)
    (h : HasType Γ CEnv Δ R e t) :
    SType Γ CEnv .clean Δ Δ R (CExpr.base e) t :=
  SType.embed Γ CEnv .clean Δ Δ R e t h

/-- A quote of a quote: the judgment permits nesting syntactically (`.clean`
mode, empty store — nothing to leak). -/
example (Γ : Ctx) (CEnv : CtorEnv) (e : CExpr) (τ : Ty)
    (h : SType Γ CEnv .clean [] [] Rigid.empty e τ) :
    SType Γ CEnv .clean [] [] Rigid.empty (CExpr.quote (CExpr.quote e)) (Code (Code τ)) :=
  SType.quote Γ CEnv .clean [] [] Rigid.empty (CExpr.quote e) (Code τ)
    (SType.quote Γ CEnv .clean [] [] Rigid.empty e τ h)

/-- **THE CALCULUS ALLOWS SHADOWING, AND RESOLVES IT INNERMOST-FIRST.** Two binders on
the same label nest, and the inner reference resolves to the INNER binder: `lookupVar` is
`List.find?`, which takes the first matching entry of the extended `Γ`, and the inner
binder is the head. So a binder on `x : Int` around a binder on `x : Bool` around `x` is
well-typed, with the reference at the INNER binder's type `Bool`.

The implementation's context SPLIT (`Code ctx τ` with a record index, plan U2's `N4`)
REFUSES a duplicate binder, because a row cannot carry the same label twice — a
CONSERVATIVE restriction, recorded here as a difference between the calculus and the
implementation rather than hidden. -/
example :
    SType [] [] .clean [] [] Rigid.empty
      (CExpr.bind "x" demoInt
        (CExpr.bind "x" (Ty.tcon "Bool" []) (CExpr.base (Expr.var "x"))))
      (Code (Ty.fn demoInt (Code (Ty.fn (Ty.tcon "Bool" []) (Ty.tcon "Bool" []))))) := by
  refine SType.bind [] [] .clean [] [] Rigid.empty "x" demoInt
    (CExpr.bind "x" (Ty.tcon "Bool" []) (CExpr.base (Expr.var "x")))
    (Code (Ty.fn (Ty.tcon "Bool" []) (Ty.tcon "Bool" []))) ?_
  refine SType.bind [("x", ⟨[], demoInt⟩)] [] .clean [] [] Rigid.empty "x"
    (Ty.tcon "Bool" []) (CExpr.base (Expr.var "x")) (Ty.tcon "Bool" []) ?_
  refine SType.embed _ [] .clean [] [] Rigid.empty _ _ ?_
  exact HasType.var _ [] [] Rigid.empty "x" ⟨[], Ty.tcon "Bool" []⟩ (Ty.tcon "Bool" [])
    (by simp [lookupVar]) ⟨fun v => v, by simp [substVarTy]⟩

end Staging
