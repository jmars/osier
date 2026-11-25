/-
λρG — THE EMITTED TEXT: `emit`, the composed text of a residual, and DETERMINISM.

THE LAST CLAUSE OF §9.4 ITEM 1. `CodeExpr.lean` (w37) gave the target a code datatype,
made the residual TOTAL, and named the one thing it still did not model: "no reification
of text, no printer, no determinism of emission". This file is that printer and that
determinism theorem — the emitted-text side of the staging arc.

THE NAME-FREE BET, VERIFIED BEFORE ANY DESIGN (the verdict is TRUE, and it is a fact
about the SHAPE of the definitions, not a lemma):

  * Residualization never substitutes. `Reifies`/`ResidualT` have four structural clauses
    each — the fourth is the label BINDER (`bind`), whose node CARRIES the label it binds —
    and the only operation is constructor rearrangement: `base e ↦ CBase τ e` (the
    base fragment is carried VERBATIM, so every binder inside it keeps the source's own
    name), `quote e_b ↦ CQuote σ t` (a node is built around the payload's tree), and
    `splice e_c ↦ CSplice σ t` (the same, the other way). There is no term-level
    substitution anywhere in the residual path — `Typing` has none at all (its
    `substTyVar`/`substRowVar`/`substVarTy` are TYPE-level, and residualization uses none
    of them).
  * Eliminated splices are removed STRUCTURALLY, not by renaming: `Residual.residual?_nested`
    (`splice (quote (splice (quote e))) ↦ e`) is `rfl`, and the tree-level form
    `residualT_splice_quote` builds the run node directly.
  * Open code stays OPEN: a template's hole is a `CHole x τ` node carrying the
    ENVIRONMENT's own name `x` — the translation never invents one. (`ResidualT` never
    produces a hole at all; the constructor exists for trees the implementation builds,
    and §2 covers it because a missing constructor would be a compile error.)
  * Nothing is duplicated: every clause consumes its subterm exactly once, so no binder is
    ever copied next to a name it could capture.

So there is no capture-avoiding substitution, hence no capture to avoid, hence no name
supply to thread: the MetaOCaml gensym problem (a canonical freshener with determinism
conditioned on it) HAS NO CALCULUS ANALOGUE here. Determinism needs no freshener and is
the corollary §4 proves — `Reifies.det` (the tree is unique) plus `emit` (a function)
gives a unique text. Had the bet been false — had any clause freshened a binder or called
a substitution — the route would have been a canonical name supply threaded through
`emit`, with determinism conditioned on it; that route is not taken because it is not
needed, and this paragraph is the record of the CHECK rather than of the conclusion.

WHAT IS IN THE FILE.

  §1  the CENSUS: one definition per sort holding exactly one instance of each of its
      constructors, and a `length` theorem per sort — 12 `Expr`, 6 `Pattern`, 2 `Var`,
      5 `CodeExpr`, 3 `TExpr`. A constructor the printer misses is a LEAN ERROR (the match
      would be incomplete), so the census theorems pin the count and the build pins the
      coverage.
  §2  the printer: 28 clauses — `emitVar` (2), `emitPattern` (6), `emitExpr` (12), `emit`
      (5, on `CodeExpr` — the fifth is the label BINDER, `CLam`), `emitT` (3, on `TExpr`),
      plus a per-constructor coverage lemma each (§2.4).
  §3  the composition: the text of a residual is given constructor by constructor THROUGH
      `ResidualT` (§3), not by unfolding a function.
  §4  DETERMINISM: `Reifies.text_det`, `ResidualT.det`, `residual_text_deterministic` (the
      theorem), `residual_text_exists_unique` (existence from `ResidualT.exists`,
      uniqueness from the theorem — one text per term, so `emitT` composed with
      `ResidualT` IS a function of the source term).
  §5  MODE BLINDNESS: `mode_blind_text` — for EITHER mode the term has exactly one text;
      the naive/clean distinction lives in typing (which derivations exist), not in the
      text (what `emit` produces). Instanced on the counterexample, whose `.clean` mode
      REJECTS the term and which still has one text.

WHAT IS PRINTED, AND WHY TYPES ARE NOT. The census is the grammar the text of a TERM can
contain: `Expr` and its `Pattern` sub-grammar, the `Var` a `typebind` prints, the code
trees `CodeExpr`, and the target terms `TExpr`. `Ty`/`Row` are deliberately NOT printed:
λρG's term grammar carries no type annotations (the same fact that makes the residual a
relation rather than a `def`, `CodeExpr.lean` header), so no type ever appears in a term's
text, and a type printer would be syntax nothing here emits.

THE EMITTED SYNTAX IS A CHOICE, STATED AS ONE. This file defines a concrete syntax for
λρG terms (juxtaposition, `λ p. e`, `{ ℓ = e }`, `e.ℓ`, `{ e | ℓ = v }`, `{ e | ℓ ← v }`,
`{ e − ℓ }`, `case e of { p ↦ e }`, `type x̂. e`, `let x = e₁ in e₂`, `.<e>.` for a code
literal, `.~e.` for a run). It is NOT the implementation's Osier syntax, and nothing here
claims parseability or a roundtrip: those are scoped out, and they would be a different
theorem about a different grammar.

WHAT IS NOT PROVED, stated rather than hidden.

  1. ALPHA-INVARIANCE IS A NON-GOAL, and it is the honest companion of the bet:
     `emit (λ x. x)` and `emit (λ y. y)` are different strings, because the source fixes
     the names and the printer preserves them. Determinism is about ONE term having ONE
     text; it is not about two alpha-equivalent terms agreeing.
  2. No parser, no roundtrip, no injectivity of `emit` (the text is not proved to
     determine the tree), and no correspondence with the implementation's printer. The
     text is a witness that a total, deterministic, name-free emission EXISTS.
  3. `tcode`'s TYPE FIELD is not printed: `emitT (.tcode σ t) = ".<" ++ emit t ++ ">."`.
     The tree alone determines the string.
  4. The opaque-code interpreter is still the runtime's obligation (`CodeExpr.lean` item
     1); `emitT (.tsplice e)` prints a run form, it does not run anything.
-/

import CodeExpr

namespace Target

open Typing Staging

--------------------------------------------------------------------------------
-- 1. THE CENSUS — one instance of every constructor of every sort a term can contain
--------------------------------------------------------------------------------

/-- The census of the VARIABLE sort: one instance of each of `Var`'s two constructors
(the type variable and row variable a `typebind` may bind). -/
def allVarForms : List Var := [.ty ⟨0⟩, .row ⟨0⟩]

/-- The census of `Var` is COMPLETE: two constructors, two entries. -/
theorem allVarForms_census : allVarForms.length = 2 := rfl

/-- The census of the PATTERN sort: one instance of each of `Pattern`'s six constructors,
the two list-carrying ones included. -/
def allPatternForms : List Pattern :=
  [.var "x", .wild, .ctor "C" [.var "x"], .tup [.var "x"], .rpat [("ℓ", .var "x")], .lit 0]

/-- The census of `Pattern` is COMPLETE: six constructors, six entries. -/
theorem allPatternForms_census : allPatternForms.length = 6 := rfl

/-- **The census of the BASE TERM sort**: one instance of each of `Expr`'s twelve
constructors. This is the list the printer has to be total over — every constructor below
appears exactly once, and §2's `emitExpr` has exactly twelve clauses. -/
def allExprForms : List Expr :=
  [.var "x",
   .lam (.var "p") (.var "x"),
   .app (.var "f") (.var "x"),
   .record [("ℓ", .var "x")],
   .sel (.var "r") "ℓ",
   .upd (.var "r") "ℓ" (.var "x"),
   .ins (.var "r") "ℓ" (.var "x"),
   .restr (.var "r") "ℓ",
   .ctor "C" [.var "x"],
   .caseOf (.var "s") [(.var "p", .var "x")],
   .typebind [.ty ⟨0⟩] (.var "x"),
   .letIn "x" (.var "v") (.var "x")]

/-- The census of `Expr` is COMPLETE: twelve constructors, twelve entries. -/
theorem allExprForms_census : allExprForms.length = 12 := rfl

/-- The census of the CODE TREE sort: one instance of each of `CodeExpr`'s five
constructors — a base node, a hole, a nested template, a run inside a template, and a
label BINDER around a body that refers to the bound label. -/
def allTreeForms : List TExpr :=
  [.tcode demoInt (.CBase demoInt (.var "y")),
   .tcode demoInt (.CHole "y" demoInt),
   .tcode (Code demoInt) (.CQuote demoInt (.CBase demoInt (.var "y"))),
   .tcode demoInt (.CSplice demoInt (.CQuote demoInt (.CBase demoInt (.var "y")))),
   .tcode (Ty.fn demoInt demoInt) (.CLam "x" demoInt (.CBase demoInt (.var "x")))]

/-- The census of `CodeExpr` is COMPLETE: five constructors, five entries (each wrapped in
the literal that prints it, since the tree sort is type-indexed and a `List` is not). -/
theorem allTreeForms_census : allTreeForms.length = 5 := rfl

/-- The census of the TARGET TERM sort: one instance of each of `TExpr`'s three
constructors (`tbase`, a code literal, a run). -/
def allTExprForms : List TExpr :=
  [.tbase (.var "x"),
   .tcode demoInt (.CBase demoInt (.var "y")),
   .tsplice (.tcode demoInt (.CBase demoInt (.var "y")))]

/-- The census of `TExpr` is COMPLETE: three constructors, three entries. -/
theorem allTExprForms_census : allTExprForms.length = 3 := rfl

--------------------------------------------------------------------------------
-- 2. THE PRINTER — 28 clauses, total, name-free
--------------------------------------------------------------------------------

/-! ### 2.0 The termination measure

`emitPattern`/`emitExpr` recurse into the ELEMENTS of their list fields (a constructor's
arguments, a record's fields, a case's arms), and Lean's structural-recursion checker does
not see through a list of PAIRS. They are therefore well-founded on `sizeOf`, and these
five lemmas are the arithmetic the `decreasing_by` goals need: an element of a list is
smaller than the list, the second component of a pair is smaller than the pair, and both
survive a slack `k` for the parent's other fields (`caseOf e arms` is
`1 + sizeOf e + sizeOf arms`, so an arm's goal carries `sizeOf e`).

A CONSEQUENCE WORTH STATING: because these two definitions are well-founded, their
equations are THEOREMS (§2.4, by `simp`) rather than definitional equalities. `emit`,
`emitT` and `emitVar` recurse only into direct fields, are structural, and their equations
are `rfl`. -/

theorem sizeOf_snd_lt {β α : Type} [SizeOf β] [SizeOf α] (b : β) (a : α) :
    sizeOf a < sizeOf (b, a) := by simp_wf; omega

theorem sizeOf_mem_lt {α : Type} [SizeOf α] {x : α} {l : List α} (h : x ∈ l) :
    sizeOf x < 1 + sizeOf l := by
  have := List.sizeOf_lt_of_mem h
  omega

theorem sizeOf_mem_snd_lt {β α : Type} [SizeOf β] [SizeOf α] {fs : List (β × α)} {p : β × α}
    (h : p ∈ fs) : sizeOf p.2 < 1 + sizeOf fs := by
  obtain ⟨b, a⟩ := p
  have h1 : sizeOf (b, a) < 1 + sizeOf fs := sizeOf_mem_lt h
  have h2 : sizeOf a < sizeOf (b, a) := sizeOf_snd_lt b a
  show sizeOf a < 1 + sizeOf fs
  omega

theorem sizeOf_mem_lt_add {α : Type} [SizeOf α] {x : α} {l : List α} (h : x ∈ l) (k : Nat) :
    sizeOf x < 1 + k + sizeOf l := by
  have := sizeOf_mem_lt h
  omega

theorem sizeOf_mem_snd_lt_add {β α : Type} [SizeOf β] [SizeOf α] {fs : List (β × α)}
    {p : β × α} (h : p ∈ fs) (k : Nat) : sizeOf p.2 < 1 + k + sizeOf fs := by
  have := sizeOf_mem_snd_lt h
  omega

/-! ### 2.1 The base fragment: variables and patterns -/

/-- A variable prints as `t<n>` (type) or `ρ<n>` (row). The indices are the syntax's own
(`TyVar.id`/`RowVar.id`), so nothing is renamed and nothing is invented: this is the only
place a name from outside the term can reach the text, and it prints what it was given. -/
def emitVar : Var → String
  | .ty a => "t" ++ toString a.id
  | .row ρ => "ρ" ++ toString ρ.id

/-- **PATTERNS.** Six clauses, one per `Pattern` constructor. The list-carrying ones print
their elements separated by a space (constructor arguments) or `, ` (tuples, record
patterns), and `rpat` prints its labels, so a record pattern is distinguishable from a
tuple at the text level. -/
def emitPattern : Pattern → String
  | .var x => x
  | .wild => "_"
  | .ctor c ps => if ps.isEmpty then c else c ++ " " ++ String.intercalate " " (ps.map emitPattern)
  | .tup ps => "(" ++ String.intercalate ", " (ps.map emitPattern) ++ ")"
  | .rpat fs => "{" ++ String.intercalate ", " (fs.map (fun p => p.1 ++ " = " ++ emitPattern p.2)) ++ "}"
  | .lit n => toString n
termination_by p => sizeOf p
decreasing_by
  all_goals simp_wf
  all_goals first
    | omega
    | (apply sizeOf_mem_lt; assumption)
    | (apply sizeOf_mem_snd_lt; assumption)
    | (apply sizeOf_mem_lt_add; assumption)
    | (apply sizeOf_mem_snd_lt_add; assumption)

/-! ### 2.2 The base fragment: terms -/

/-- **THE BASE FRAGMENT.** Twelve clauses, one per `Expr` constructor — §1's census in
code. This is what `CodeExpr.CBase` hands its payload to, so a code literal's text is the
source program's text, binders and all.

`typebind` prints its bound variables (`type t0. e`), `caseOf` prints every arm's pattern
AND body, and the three record operations are kept apart (`=` update, `←` insertion, `−`
restriction), so the text is a faithful rendering of the term and not a lossy summary. -/
def emitExpr : Expr → String
  | .var x => x
  | .lam p e => "λ " ++ emitPattern p ++ ". " ++ emitExpr e
  | .app e₀ e₁ => "(" ++ emitExpr e₀ ++ " " ++ emitExpr e₁ ++ ")"
  | .record fs => "{" ++ String.intercalate ", " (fs.map (fun p => p.1 ++ " = " ++ emitExpr p.2)) ++ "}"
  | .sel e l => emitExpr e ++ "." ++ l
  | .upd e l v => "{" ++ emitExpr e ++ " | " ++ l ++ " = " ++ emitExpr v ++ "}"
  | .ins e l v => "{" ++ emitExpr e ++ " | " ++ l ++ " ← " ++ emitExpr v ++ "}"
  | .restr e l => "{" ++ emitExpr e ++ " − " ++ l ++ "}"
  | .ctor c es => if es.isEmpty then c else c ++ " " ++ String.intercalate " " (es.map emitExpr)
  | .caseOf e arms =>
      "case " ++ emitExpr e ++ " of {"
        ++ String.intercalate " | " (arms.map (fun a => emitPattern a.1 ++ " ↦ " ++ emitExpr a.2)) ++ "}"
  | .typebind vs e => "type " ++ String.intercalate " " (vs.map emitVar) ++ ". " ++ emitExpr e
  | .letIn x e₁ e₂ => "let " ++ x ++ " = " ++ emitExpr e₁ ++ " in " ++ emitExpr e₂
termination_by e => sizeOf e
decreasing_by
  all_goals simp_wf
  all_goals first
    | omega
    | (apply sizeOf_mem_lt; assumption)
    | (apply sizeOf_mem_snd_lt; assumption)
    | (apply sizeOf_mem_lt_add; assumption)
    | (apply sizeOf_mem_snd_lt_add; assumption)

/-! ### 2.3 The target's code trees and terms -/

/-- **THE TREE PRINTER** `emit : CodeExpr τ → String` — the reifier. Five clauses, one per
`CodeExpr` constructor:

  * `CBase τ e ↦ emitExpr e` — the base fragment's own text (the payload is CARRIED, not
    copied, so its names are the source's).
  * `CHole x τ ↦ x` — an open-code index prints the ENVIRONMENT's name it was given. This
    is the one clause whose text is not produced by the translation, and it is exactly why
    the text is name-free rather than name-generating: `CHole` is never built by
    `ResidualT` (a residual of a source term has no holes); it is the form the
    implementation supplies for an open template.
  * `CQuote σ t ↦ .<emit t>.` — a nested template prints as a template.
  * `CSplice σ t ↦ .~emit t.` — running a code value inside a template prints as a run.

The type index is NOT printed (§header item 3): the tree alone determines the string. -/
def emit {τ : Ty} : CodeExpr τ → String
  | .CBase _ e => emitExpr e
  | .CHole x _ => x
  | .CQuote _ t => ".<" ++ emit t ++ ">."
  | .CSplice _ t => ".~" ++ emit t ++ "."
  | .CLam ℓ _ t => "(λ " ++ ℓ ++ ". " ++ emit t ++ ")"

/-- **THE TARGET TERM PRINTER** `emitT : TExpr → String` — the composed text of a residual
program. Three clauses, one per `TExpr` constructor, and each is `emit` applied to the
literal's tree: the composition is these three lines. -/
def emitT : TExpr → String
  | .tbase e => emitExpr e
  | .tcode _ t => ".<" ++ emit t ++ ">."
  | .tsplice e => ".~" ++ emitT e ++ "."

/-! ### 2.4 Coverage, constructor by constructor

One lemma per constructor of the two sorts `emit` must cover, plus one per `Var`/`Pattern`
constructor (the sub-grammar the base fragment carries). A constructor missing from a `def`
above would have failed the build before these could be stated — the match would be
incomplete — so the lemmas CHECK the clauses rather than substitute for the totality. -/

theorem emitVar_ty (a : TyVar) : emitVar (.ty a) = "t" ++ toString a.id := rfl

theorem emitVar_row (ρ : RowVar) : emitVar (.row ρ) = "ρ" ++ toString ρ.id := rfl

theorem emitPattern_var (x : TName) : emitPattern (.var x) = x := by simp [emitPattern]

theorem emitPattern_wild : emitPattern .wild = "_" := by simp [emitPattern]

theorem emitPattern_ctor (c : TName) (ps : List Pattern) :
    emitPattern (.ctor c ps) =
      (if ps.isEmpty then c else c ++ " " ++ String.intercalate " " (ps.map emitPattern)) := by
  simp [emitPattern]

theorem emitPattern_tup (ps : List Pattern) :
    emitPattern (.tup ps) = "(" ++ String.intercalate ", " (ps.map emitPattern) ++ ")" := by
  simp [emitPattern]

theorem emitPattern_rpat (fs : List (Label × Pattern)) :
    emitPattern (.rpat fs) =
      "{" ++ String.intercalate ", " (fs.map (fun p => p.1 ++ " = " ++ emitPattern p.2)) ++ "}" := by
  simp [emitPattern]

theorem emitPattern_lit (n : Nat) : emitPattern (.lit n) = toString n := by simp [emitPattern]

theorem emitExpr_var (x : TName) : emitExpr (.var x) = x := by simp [emitExpr]

theorem emitExpr_lam (p : Pattern) (e : Expr) :
    emitExpr (.lam p e) = "λ " ++ emitPattern p ++ ". " ++ emitExpr e := by simp [emitExpr]

theorem emitExpr_app (e₀ e₁ : Expr) :
    emitExpr (.app e₀ e₁) = "(" ++ emitExpr e₀ ++ " " ++ emitExpr e₁ ++ ")" := by simp [emitExpr]

theorem emitExpr_record (fs : List (Label × Expr)) :
    emitExpr (.record fs) =
      "{" ++ String.intercalate ", " (fs.map (fun p => p.1 ++ " = " ++ emitExpr p.2)) ++ "}" := by
  simp [emitExpr]

theorem emitExpr_sel (e : Expr) (l : Label) : emitExpr (.sel e l) = emitExpr e ++ "." ++ l := by
  simp [emitExpr]

theorem emitExpr_upd (e : Expr) (l : Label) (v : Expr) :
    emitExpr (.upd e l v) = "{" ++ emitExpr e ++ " | " ++ l ++ " = " ++ emitExpr v ++ "}" := by
  simp [emitExpr]

theorem emitExpr_ins (e : Expr) (l : Label) (v : Expr) :
    emitExpr (.ins e l v) = "{" ++ emitExpr e ++ " | " ++ l ++ " ← " ++ emitExpr v ++ "}" := by
  simp [emitExpr]

theorem emitExpr_restr (e : Expr) (l : Label) :
    emitExpr (.restr e l) = "{" ++ emitExpr e ++ " − " ++ l ++ "}" := by simp [emitExpr]

theorem emitExpr_ctor (c : TName) (es : List Expr) :
    emitExpr (.ctor c es) =
      (if es.isEmpty then c else c ++ " " ++ String.intercalate " " (es.map emitExpr)) := by
  simp [emitExpr]

theorem emitExpr_caseOf (e : Expr) (arms : List (Pattern × Expr)) :
    emitExpr (.caseOf e arms) =
      "case " ++ emitExpr e ++ " of {"
        ++ String.intercalate " | "
            (arms.map (fun a => emitPattern a.1 ++ " ↦ " ++ emitExpr a.2)) ++ "}" := by
  simp [emitExpr]

theorem emitExpr_typebind (vs : List Var) (e : Expr) :
    emitExpr (.typebind vs e) =
      "type " ++ String.intercalate " " (vs.map emitVar) ++ ". " ++ emitExpr e := by
  simp [emitExpr]

theorem emitExpr_letIn (x : TName) (e₁ e₂ : Expr) :
    emitExpr (.letIn x e₁ e₂) = "let " ++ x ++ " = " ++ emitExpr e₁ ++ " in " ++ emitExpr e₂ := by
  simp [emitExpr]

/-- **`CBase` — the base fragment's text is the base term's text.** The residual carries
the payload; the printer does not touch it. -/
theorem emit_base (τ : Ty) (e : Expr) : emit (.CBase τ e) = emitExpr e := rfl

/-- **`CHole` — an open-code node prints the environment's own name**, unchanged. -/
theorem emit_hole (x : TName) (τ : Ty) : emit (.CHole x τ) = x := rfl

/-- **`CQuote` — a nested template prints as a template.** -/
theorem emit_quote (σ : Ty) (t : CodeExpr σ) : emit (.CQuote σ t) = ".<" ++ emit t ++ ">." := rfl

/-- **`CSplice` — a run inside a template prints as a run.** -/
theorem emit_splice (σ : Ty) (t : CodeExpr (Code σ)) :
    emit (.CSplice σ t) = ".~" ++ emit t ++ "." := rfl

/-- **`CLam` — a label binder prints as a lambda that NAMES THE LABEL IT CARRIES.** The
`α` in `(λ ℓ. …)` is not printed: the binder's type is the node's index, and the label is
the name, so the printed text is a function of the label the source wrote and nothing
else — this is the fifth clause the hygiene theorem's rendered side rests on. -/
theorem emit_clam (ℓ : Label) (α β : Ty) (t : CodeExpr β) :
    emit (.CLam ℓ α t) = "(λ " ++ ℓ ++ ". " ++ emit t ++ ")" := rfl

/-- `tbase` — a base target term prints as the base term. -/
theorem emitT_base (e : Expr) : emitT (.tbase e) = emitExpr e := rfl

/-- `tcode` — a code literal prints as a template around its tree. -/
theorem emitT_code (σ : Ty) (t : CodeExpr σ) : emitT (.tcode σ t) = ".<" ++ emit t ++ ">." := rfl

/-- `tsplice` — the target's run form prints as a run. -/
theorem emitT_splice (e : TExpr) : emitT (.tsplice e) = ".~" ++ emitT e ++ "." := rfl

--------------------------------------------------------------------------------
-- 3. THE COMPOSITION — the text of a residual, through `ResidualT`
--------------------------------------------------------------------------------

/-- **THE TEXT OF A BASE RESIDUAL IS THE SOURCE TERM'S TEXT.** A base term residualizes to
`tbase e` (`residualT_base`, `CodeExpr.lean`), so its text is `emitExpr e`: the composition
is the identity on the base fragment, exactly as the residual is. -/
theorem residual_text_of_base {e : Expr} {τ : Ty} {t : TExpr}
    (h : ResidualT (CExpr.base e) t τ) : emitT t = emitExpr e := by
  rw [residualT_base h]
  exact emitT_base e

/-- **THE TEXT OF A QUOTE'S RESIDUAL IS A TEMPLATE AROUND ITS TREE.** Read off
`residualT_quote_iff`: the residual of a quote is a code literal, and a literal's text is
`.<` tree `>.`. This is the clause w35's partial translation could not reach — there was
no literal to print. -/
theorem residual_text_of_quote {e_b : CExpr} {τ : Ty} {t : TExpr}
    (h : ResidualT (CExpr.quote e_b) t τ) :
    ∃ (σ : Ty) (t' : CodeExpr σ), t = TExpr.tcode σ t' ∧ emitT t = ".<" ++ emit t' ++ ">." := by
  obtain ⟨σ, t', _, rfl, _⟩ := residualT_quote_iff.1 h
  exact ⟨σ, t', rfl, rfl⟩

/-- **THE TEXT OF A SPLICE'S RESIDUAL IS A RUN AROUND THE CODE VALUE'S TEXT.** Read off
`residualT_splice_iff`; the inner text is the code value's residual's text, so the
composition is structural at every level. -/
theorem residual_text_of_splice {e_c : CExpr} {τ : Ty} {t : TExpr}
    (h : ResidualT (CExpr.splice e_c) t τ) :
    ∃ t' : TExpr, t = TExpr.tsplice t' ∧ emitT t = ".~" ++ emitT t' ++ "." := by
  obtain ⟨t', rfl, _⟩ := residualT_splice_iff.1 h
  exact ⟨t', rfl, rfl⟩

--------------------------------------------------------------------------------
-- 4. DETERMINISM — the corollary of uniqueness
--------------------------------------------------------------------------------

/-- **THE TREE'S TEXT IS UNIQUE** — `Reifies.det` (the tree of a term is unique,
`CodeExpr.lean`) and `emit` (a function) give the text for free. No freshness premise:
this is what the name-free bet cashes out to. -/
theorem Reifies.text_det {e : CExpr} {τ : Ty} {t₁ t₂ : CodeExpr τ}
    (h₁ : Reifies e t₁) (h₂ : Reifies e t₂) : emit t₁ = emit t₂ := by
  rw [Reifies.det h₁ h₂]

/-- **THE RESIDUAL IS A FUNCTION OF THE TERM.** `ResidualT`'s four clauses are determined
by the term (`Reifies.det` for the literal's tree, the induction hypothesis for the run
form), so the residual program is unique. This is `ResidualT.exists`'s counterpart:
existence there, uniqueness here. -/
theorem ResidualT.det {e : CExpr} {τ : Ty} {t₁ t₂ : TExpr} :
    ResidualT e t₁ τ → ResidualT e t₂ τ → t₁ = t₂
  | .base, h₂ => by cases h₂; rfl
  | .quote hr, h₂ => by
      cases h₂ with
      | quote h₂' => rw [Reifies.det hr h₂']
  | .splice hr, h₂ => by
      cases h₂ with
      | splice h₂' => rw [ResidualT.det hr h₂']
  | .bind _ _ hr, h₂ => by
      cases h₂ with
      | bind _ _ h₂' => rw [Reifies.det hr h₂']

/-- **THE DETERMINISM THEOREM — `residual_text_deterministic`.** Two residual programs of
the same term at the same type have the SAME TEXT. `emitT` is a function and the residual
is unique, so the text is a function of the source term: this is emission determinism in
the only form the calculus can state it, and it is a corollary of uniqueness already proved
— no name supply, no freshener, no freshness condition.

Note what is NOT assumed: no `SType` derivation, no mode, no store. The text does not
depend on them. -/
theorem residual_text_deterministic {e : CExpr} {τ : Ty} {t₁ t₂ : TExpr}
    (h₁ : ResidualT e t₁ τ) (h₂ : ResidualT e t₂ τ) : emitT t₁ = emitT t₂ := by
  rw [ResidualT.det h₁ h₂]

/-- **ONE TERM HAS EXACTLY ONE TEXT.** Existence is `ResidualT.exists` (every derivation,
either mode, has a residual — `CodeExpr.lean`), uniqueness is
`residual_text_deterministic`. Together: `emitT` composed with `ResidualT` IS a total
function from a well-typed source term to a string, which is what a reifier owes its
caller. (Written as `∃ txt, … ∧ ∀ …`, the `∃!` shape without the notation.) -/
theorem residual_text_exists_unique {Γ : Ctx} {CEnv : CtorEnv} {m : Mode} {Δ₀ Δ : Store}
    {R : Rigid} {e : CExpr} {τ : Ty} (h : SType Γ CEnv m Δ₀ Δ R e τ) :
    ∃ txt : String, (∃ t : TExpr, ResidualT e t τ ∧ emitT t = txt) ∧
      ∀ txt' : String, (∃ t : TExpr, ResidualT e t τ ∧ emitT t = txt') → txt' = txt := by
  obtain ⟨t, ht⟩ := ResidualT.exists h
  refine ⟨emitT t, ⟨t, ht, rfl⟩, ?_⟩
  rintro txt' ⟨t', ht', rfl⟩
  rw [ResidualT.det ht' ht]

--------------------------------------------------------------------------------
-- 5. MODE BLINDNESS — the text is the same in both modes
--------------------------------------------------------------------------------

/-- **`mode_blind_text` — the naive/clean distinction is not in the text.** For EITHER mode,
a well-typed term has exactly one text, and every residual of it (from either mode, since
`ResidualT` carries no mode at all) has that text. This is the honest companion of §4: the
discipline changes WHICH derivations exist (`clean_rejects_escape`), never what a term
prints. There is no lemma to prove about the mode inside `emit` because the mode is not an
input to it — and that is a fact about the signature, stated here as the theorem that
quantifies over `m`. -/
theorem mode_blind_text {Γ : Ctx} {CEnv : CtorEnv} {m : Mode} {Δ₀ Δ : Store} {R : Rigid}
    {e : CExpr} {τ : Ty} (h : SType Γ CEnv m Δ₀ Δ R e τ) :
    ∃ txt : String, ∀ t : TExpr, ResidualT e t τ → emitT t = txt := by
  obtain ⟨t, ht⟩ := ResidualT.exists h
  exact ⟨emitT t, fun t' ht' => residual_text_deterministic ht' ht⟩

/-- **A FULLY STAGED PROGRAM'S TEXT IS UNIQUE, AND THE MODE DOES NOT APPEAR.** The
`complete_staging_soundT` program (`splice (quote (base e))`, `CodeExpr.lean`) has one text
in either mode — the mode-blindness claim on the shape the compiler actually emits. -/
theorem complete_staging_text_is_unique {Γ : Ctx} {CEnv : CtorEnv} {m : Mode}
    {Δ₀ Δ : Store} {R : Rigid} {e : Expr} {τ : Ty}
    (h : SType Γ CEnv m Δ₀ Δ R (CExpr.splice (CExpr.quote (CExpr.base e))) τ) :
    ∃ txt : String, ∀ t : TExpr,
      ResidualT (CExpr.splice (CExpr.quote (CExpr.base e))) t τ → emitT t = txt :=
  mode_blind_text h

/-- **THE COUNTEREXAMPLE STILL HAS A TEXT — and `.clean` mode still rejects the term.**
`naive_types_the_splice_escape` derives the escaping template in `.naive` mode only
(`clean_rejects_escape` refutes the `.clean` derivation), and its residual has ONE text. So
the printer is not a discipline and the discipline is not a printer: the text of a program
says nothing about whether it should have been built. That is the mode-blindness statement
with content, on the term the whole arc is about. -/
theorem naive_escape_has_one_text :
    (∃ txt : String, ∀ t : TExpr,
        ResidualT (CExpr.splice (CExpr.quote demoPayload)) t demoInt → emitT t = txt) ∧
      ¬ SType demoΓ [] .clean [] demoΔᵢ Rigid.empty (CExpr.quote demoPayload) (Code demoInt) :=
  ⟨mode_blind_text naive_types_the_splice_escape, clean_rejects_escape⟩

/-- The disciplined positive has a text too — `demoQuoteOk` is the legitimate escaping quote
of `CodeExpr.lean` §8, and it prints. Both modes, one text, as above. -/
theorem demo_quote_text_is_unique :
    ∃ txt : String, ∀ t : TExpr,
      ResidualT (CExpr.quote (CExpr.base (Expr.var "y"))) t (Code demoInt) → emitT t = txt :=
  mode_blind_text demoQuoteOk

--------------------------------------------------------------------------------
-- 6. Sanity: the printer runs (the census, evaluated)
--------------------------------------------------------------------------------

/-- A hole is printable and prints the environment's name — the open-code case, which
`ResidualT` never produces but a target tree may contain. -/
example : emit (CodeExpr.CHole "y" demoInt) = "y" := rfl

/-- A closed tree has no hole to print, and its text is its base term's text. -/
example (e : Expr) : emit (CodeExpr.CBase demoInt e) = emitExpr e := rfl

-- The census, PRINTED: one text per constructor of every sort (§1's lists, through §2's
-- printers). These are the definitions' own computations, so a missing clause or a wrong
-- separator shows up here as text rather than as a proof obligation.
#eval allVarForms.map emitVar
#eval allPatternForms.map emitPattern
#eval allExprForms.map emitExpr
#eval allTreeForms.map emitT
#eval allTExprForms.map emitT
#eval emit (CodeExpr.CQuote demoInt (CodeExpr.CBase demoInt (Expr.var "y")))
#eval emit (CodeExpr.CSplice demoInt (CodeExpr.CQuote demoInt (CodeExpr.CBase demoInt (Expr.var "y"))))
#eval emit (CodeExpr.CLam "y" demoInt (CodeExpr.CHole "y" demoInt))

end Target
