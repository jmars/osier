# Paper plan — Osier / λρG (handoff `rowgadt`, stage `plan`)

Plan for the paper itself: structure, claims, evidence, venue, gaps. Written so that drafting
becomes execution rather than design. Every claim carries its evidence pointer and an
**[M]** measured / **[I]** interpretation / **[P]** projection marker. Pointers verified on the
committed tree (`0207dd2`, branch `main`) on **2026-10-05** by the planning unit itself where
marked ✎; pointers taken from `handoff-rowgadt-meta`'s verified addendum are marked ✎-meta and
must be re-grepped against the paper-frozen commit at drafting time (the `l3ii` lesson: a comment
edit shifted a fixture's error line 20:13 → 24:13; **the byte-identity invariant outranks
comments, and line numbers drift**).

**STATUS AFTER P8 (handoff `osier-delete-zinc`, 2026-10-10; banner appended 2026-10-11).** Every
figure below is the one measured on **2026-10-05** and is kept as the record of what the plan was
built on — but read the ✎ figures as *dated*, not current. The tree has moved: the ZINC
interpreter and the csexp backend were deleted at P8, so the gate now registers **154** checks
(every executable row runs a natively compiled binary, not the interpreter) and the unit suite
passes **95** assertions; the corpus byte anchor is now the compiler's QBE emit,
`tools/osier-corpus-baseline.ssa.sha256` (149 groups, `tools/osier-corpus-ssa.sh`), not the
retired csexp manifest named at C16. The Lean figures (**90** theorems, **3** axiom parameters,
zero `sorry`) are unchanged. The paper's own counts were corrected in place and its superseded
Appendix A correction is banner-ed; `ARTIFACT.md` §9.5 tabulates old against new, and
`todo-osier.md`'s "Current state" table carries the tip's figures.

What this unit re-measured itself (✎, 2026-10-05, tree at `0207dd2`):

- `tests/elm-fixtures/run-elm-gate.sh` → **PASS=152 FAIL=0** [M ✎ 2026-10-05, after the exhaustiveness/refutation work].
- `lake build -q` in `lean/` (ELAN_HOME=/var/data/workspace/lean/elan) → **exit 0, zero output** [M ✎].
- `rg -n '^\s*theorem '` → **90 theorems** in the full tree: RowGadt.lean 28, RowGadtEscape.lean 4,
  Update.lean 11 (= **43**, the row-algebra trio) **plus** TypingStore.lean 29 and Preserve.lean 18
  from the typing-judgment arc [M ✎]. Zero `sorry`/`admit`; **3 `axiom`s** -- the explicit
  parameters `Unifies`/`Captures` (Typing.lean:221,229) and `unifies_field_projection`
  (Preserve.lean:213). (This line previously said 43 and "zero axiom"; both were stale.)
- The 32 rowgadt fixtures registered in the gate (`run-elm-gate.sh:309-450`): 6 `compile_clean`,
  20 `compile_error`, 6 `run` (see the fixture matrix, §7) [M ✎].
- Code seats re-grepped: `Type/Unify.elm` (`dropEqsFrom:101`, `dischargeType:135`,
  `dischargeRow:217`, `unifyBranch:289`); `Type/Infer.elm` (`insertion rejection:975`,
  `dischargeSetterM:1046`, `restrictField:1133`, `generalizationRigid:1258`,
  `unifyClauseResultM:1733`, `tailReachesHead:1818`, `dropIntroduced:1842`, `rebuildMatches:1879`,
  `findEquation:1912`); `Type/Builtins.elm` (`trustedBodies:340`, runTask entry `:392`);
  `Runtime.elm` (`type Task:24`, `TaskExec a : Task x (Int,String,String):33`, `runTask:112`) [M ✎].

Companion inputs (read in full by this unit): `docs/research/row-gadt.md` (565 lines, the paper
seed), `docs/research/row-gadt-calculus.md` (1281 lines, λρG), `docs/research/osier-related-work.md`
(601 lines, the survey), `lean/*.lean`, and the memory chain `handoff-rowgadt-{ctx,meta,lit3,result}`.

---

## 0. The one thing the drafting units must know before anything else

**`row-gadt-calculus.md` §5.3 and §5.4 are STALE, and §8.2 is stale.** [M — read against the
Lean tree by this unit]

- §5.3 says H1 is "argued, not proved" and "the duplicate-label probe was never built"
  (row-gadt-calculus.md §5.3, :928-1006). **Superseded**: H1 is mechanized *including* the duplicate case —
  `h1_find_commutes` (RowGadt.lean:151), `h1_duplicate_shadow` (:172), `h1_no_shadow` (:183),
  `h1_head_only_vs_full` (:195 — the theorem that CORRECTS the spec: the "for every label m" form
  holds only in the rigid-tail regime), `h1_discharge_head_agrees` (:205) — and the duplicate-label
  probes exist as gate fixtures `rowgadt_dup_rebuild` (clean) / `rowgadt_dup_fewer` (the pinned
  false reject) (`run-elm-gate.sh:383-389`).
- §5.4/§8.2 describe `escapeViaTail` as the direct-shape check with the transitive-alias hole
  (row-gadt-calculus.md:1024-1041, 1197-1206). **Superseded twice over**: (a) the adversarial hunt
  found and fixed two *real* unsound accepts (let-laundering; wildcard sibling leak) — mechanized in
  `lean/RowGadtEscape.lean` (`H2b_no_quantify_refined_tail:97`, `H2b_wildcard_leak_shape:124`);
  (b) the check is now **domain-based** (`dropIntroduced`/`tailReachesHead`/`rebuildMatches`,
  `Type/Infer.elm:1818-1907`), and its exactness boundary is *proved*: `h2b_domain_exactness`
  (RowGadt.lean:410) — exact for fresh labels, coarse for duplicates — with the over-approximation
  itself a theorem (`h2b_overapproximation`, RowGadt.lean:614).
- `row-gadt.md` §7.3 inherits the same stale H2 wording (the "coarse … pre-existing false reject
  via occurs" sentence at row-gadt.md:423-427 describes the *syntactic* check; the domain rule
  fixed exactly that false reject, and `rowgadt_shape_rebuild` is the clean fixture that proves it).

**Consequence for the paper**: the metatheory section is written from the **Lean theorem names**
(§C of the claim table below) as ground truth, with the calculus doc as the rule source and the
two stale passages rewritten. The doc updates are gap item **G6** (doc edits only; no code).

The second thing: **the negative-result theorem (§6 of the calculus doc) and the update theorem
(§7) are pencil-only statements**; the update/insertion half is now mechanized
(`lean/Update.lean`), the λρG⁻ unsoundness theorem is not. Do not conflate their statuses.

**2026-11-25 (G15, post-L1b): the staging arc is no longer a placeholder.** The dated ADDENDUM at the
end of this file is revised to the contribution's final form; **§5b** carries its claim → evidence
rows (every number verbatim, with the session it was measured in); **§6** carries its honest limits;
**Appendix A's third block** carries its do-not-claims. The pre-L1 sentences that said the flagship
"MUST land and be measured before the claim is drafted" are corrected in place: it has, twice (the de
Bruijn witness, then the label witness). Drafting order is unchanged (G10), and the staging block
enters §3 as item 6 and §7 through the survey's staging block.

---

## 1. Venue and shape

### 1.1 The call

**Primary target: ICFP 2027, research-track full paper.** [I] — and the reasoning is a venue
calibration the whole plan rests on:

- **It is not a POPL paper as the evidence stands.** [I] POPL expects the metatheory to carry the
  paper, and the load-bearing soundness statements — T1 progress, T2 preservation
  (row-gadt-calculus.md §4) — are **argued, not proved, and not mechanized**. The Lean development
  mechanizes the *row algebra* (rewrite/store/escape/update as standalone statements), not the
  typing judgment. A POPL referee reads "no soundness theorem for the calculus" as a reject
  regardless of how good the implementation story is. Closing that gap is a 2–4-week
  pencil-and-mechanization project (gap G9) — not worth distorting the paper's honest frame into
  a proof claim it cannot back.
- **It is more than a workshop or symposium paper.** [I] The content is a calculus, a novel
  mechanized commutation lemma, a measured principality boundary, an adversarial soundness
  result, and a byte-identity implementation study — above the ML Family Workshop / Haskell
  Symposium weight class, and squarely in ICFP's tradition of "type-system design + honest
  implementation experience" papers. ICFP is also the community that knows Leijen scoped labels,
  Elm-family languages, and OCaml's GADT corner — the paper's related work is *their* literature.
- **OOPSLA 2027 Round 2 (April 2027)** is the fallback if the internal review (G10) finds the
  metatheory presentation too thin for ICFP: OOPSLA's two-round revise model tolerates a
  "discipline + mechanical evidence" framing better, and the extra 6 weeks allow G9-lite (a
  pencil T2 proof sketch). [P]

Measured venue facts (retrieved from the CfPs 2026-10-05): [M]

- ICFP 2026: "limit of **25 pages** for a full paper … adhere to the **ACM Small** format";
  double-blind; submission via HotCRP (icfp26.sigplan.org/track/icfp-2026-icfp-papers).
- **ICFP 2027: papers submission deadline Thu 25 Feb 2027** (icfp27.sigplan.org); page limit for
  2027 **not yet posted — verify when the CfP lands** (gap G1). Assume 25 pp ACM Small, excluding
  bibliography, as in 2026.
- POPL 2027 (for reference): 25 pp acmsmall excluding bibliography, deadline 9 Jul 2026 (passed).
- OOPSLA 2027: Round 1 Oct 14 2026, Round 2 Apr 7 2027 (conf.researchr.org track page).
- Haskell Symposium 2026 (for reference): regular paper 25 pp in a single-column format.
- ML Family Workshop 2026: informal, proposal-selected (no proceedings weight).

**Timeline** [P]: gap list (§10) executed Nov 2026 → drafting Dec 2026–Jan 2027 → internal review
(reviewer preset) + revision early Feb 2027 → submit ICFP, 25 Feb 2027. This leaves ~4.7 months
against ~6 weeks of work; slack is deliberate (single author, hobby cadence).

### 1.2 Shape and page budget

25 pp ACM Small (acmart), excluding bibliography; double-blind (write §6 and the artifact note
without repo URLs; self-reference as "the artifact"). Budget [P]:

| § | content | pp |
|---|---|---|
| 1 | Introduction (tension, motivating example, gap, contributions) | 3.0 |
| 2 | λρG: syntax, kinds, judgment, rules | 4.5 |
| 3 | The two-tier rule and the operation-level answer | 3.0 |
| 4 | Metatheory: mechanized, argued, refuted | 3.0 |
| 5 | The principality boundary | 1.5 |
| 6 | Implementation and measured correspondence | 3.5 |
| 7 | Related work (feature-pair map) | 2.5 |
| 8 | Limitations and future work | 1.0 |
| 9 | Conclusion | 0.25 |
| — | figures/tables beyond inline (F1, F3, F5, F6, T1) | ~2.25 |
| | **total** | **~25** |

**Over-budget cuts, in order** [P]: (1) the encoding subsection (§5.2 — keep one paragraph); (2)
the trusted-body decomposition table (T2 — keep the runTask instance prose); (3) related-work
§7 compress to 2 pp; (4) the operational-semantics figure (state the first-occurrence
correspondence in prose). Never cut: §3's counterexample pair, §4's honesty paragraph, §8.

### 1.3 The workshop version (if the gap list does not close, or as a first outing)

ML Family Workshop or Haskell Symposium, 10–12 pp: keep §1, §3, §6 (the motivation, the rule, the
implementation); compress the calculus to 1.5 pp (judgment + the two-tier rule only); one
paragraph each for metatheory and principality; related work 1 pp. Cut entirely: the Lean theorem
inventory, the encoding, the [U]/[S] correspondence list. The fixture matrix (T1) stays — it is the
evidence spine and it is small. [P]

---

## 2. Title and abstract

### 2.1 Title

**Primary**: *Rows under Refinement: Branch-Local GADT Equations for Extensible Records*

Alternates (decide at drafting; the primary names the phenomenon, which survives double-blind
better than a language name): (a) *Which Record Operations Survive a GADT Refinement?* — the
question form, good for the operation-level contribution; (b) *Osier: Extensible Records under
Branch-Local GADT Refinement* — leads with the language; use only if §1 leans on the artifact
story early.

### 2.2 Abstract (draft; every claim evidence-checked — see §5)

> Extensible records with row polymorphism and GADTs with local type refinement are each well
> understood; no published type system refines a *row variable* by a branch-local GADT equation,
> and the one widely used language that ships both documents the interaction as "not well
> specified" and restricted its first GADT implementation to protect a row-variable invariant. We
> present λρG, a calculus of branch-local row refinement: a scoped equation store *captures*
> rather than solves the equations a pattern match puts on rigid variables, and a two-tier rule
> discharges *type* equations at branch results but never *row* equations, whose discharge would
> move a row's domain out of the branch. The discipline yields an operation-level answer to which
> record operations remain typable under an active refinement: selection is licensed exactly by
> the heads of the branch's equations; update is sound by construction, because scoped-label update
> is domain-preserving; insertion, the shape-changing dual, is rejected. We report a reference
> implementation in an Elm-family checker — the pre-existing corpus compiles byte-identically and
> 152 regression checks pass — an adversarial hunt that found two unsound accepts in the escape
> check (both fixed and pinned by regression fixtures), a measured principality boundary with a
> counterintuitive inversion, and 90 machine-checked Lean theorems covering the row-rewrite
> commutation under duplicate labels, the escape domain rule, the update theorem, and
> record-operation preservation. We do not
> prove general soundness: progress and preservation are argued, and the mechanization targets the
> row algebra rather than the typing judgment. The compiler's own effect interpreter, typed
> honestly branch by branch, leaves four of twenty branches unchecked: the dynamic cast at the
> VM boundary — a representation problem, not a refinement one — a number-literal conflict, a
> deliberately generalized nullary constructor, and a closed-record discharge the rule
> over-approximates.

(~250 words.) Claims vs evidence: every sentence of this abstract appears with its pointer in
§5's table (C1–C5, C6–C9, C15–C18, C20). The "not well specified" quote is octachron, Jan 2024
(osier-related-work.md:310-312); the restriction is Garrigue & Rémy 2012
(osier-related-work.md:64-65) — both verbatim-verified in the survey.

**G10's abstract pass has one outstanding job**: the abstract above predates contribution 6 and says
nothing about staging. It must gain one sentence (~20 words: the pair MetaOCaml prohibits made sound
by the store boundary, plus the ~40× specialization — the spread per the ADDENDUM's §A2) and be
re-checked against §5b's S1/S3/S8 rows. Do not let the staging contribution enter §3 and not the
abstract; the abstract is the one place a referee reads first.

---

## 3. Contributions (6; one sentence each except item 6, the staging paragraph; evidence pointer attached)

1. **The discipline for an unoccupied cell.** λρG is the first designed account of what happens
   when a *row variable* sits under a *branch-local GADT equation*: a scoped equation store that
   snapshots, captures rigid bindings as equations, and truncates on branch exit, plus a two-tier
   result rule — Tier-T discharges type equations, Tier-R never discharges row equations because
   that would move a row's *domain* out of the branch.
   *Evidence*: the rule set (row-gadt-calculus.md §2, seats ✎ `Type/Unify.elm:289-293` `unifyBranch`,
   `:101-103` `dropEqsFrom`, `:135-150` `dischargeType`); fixtures `rowgadt_select`, `rowgadt_eval`
   (clean) vs `rowgadt_escape`, `rowgadt_evalbad` (err) — gate `run-elm-gate.sh:309-450` ✎; the
   survey's empty-cell verdict (osier-related-work.md §3).

2. **The operation-level answer, with the positive row result mechanized.** Under an active
   refinement, selection is licensed exactly by the heads of the branch's equations; update is
   sound *by construction* (scoped-label update is domain-preserving, so the branch result is
   well-typed at the abstract row with no discharge); insertion is the shape-changing dual and is
   rejected — a deliberate position on Rémy's extension dial, not a discovery.
   *Evidence*: `rowgadt_absentfield` (err) / `rowgadt_setx` (clean) / insertion rejection ✎
   `Type/Infer.elm:975`; the update/insertion theorems `update_domain_preserving`,
   `update_reflexive_domain`, `update_accepted_at_rho`, `insertion_rejected_under_refinement`
   (`lean/Update.lean:153,167,180,236` ✎); the trade framing (osier-related-work.md §2
   "Remy 1994 — the must-retrieve answer", :391-465).

3. **A measured principality boundary with an inversion.** Principality is retained when every
   refinement's target is a branch-scoped existential (the witness encoding *infers*, no
   signature needed) and lost exactly when two sibling branches refine the same *signature* row
   variable whose result mentions it (the native form is checkable, not inferable) — the
   encoding does not merely model rows, it *moves the boundary*.
   *Evidence*: the L3 table — `rowgadt_l3i` (witness, clean), `rowgadt_l3ii` (native, err
   "infinite type"), `rowgadt_l3iii` (plain row, clean), plus `rowgadt_hget` (clean; the binder
   form) — all gate-registered ✎ (`run-elm-gate.sh:342-359`); boundary statement
   (row-gadt.md §7.4, :442-455).

4. **Mechanized metatheory, validated by an adversarial hunt.** 90 machine-checked
   Lean theorems (`lake build` clean, no `sorry` ✎) cover the row-rewrite commutation under
   duplicate labels — including the theorem that *corrects the spec* (`h1_head_only_vs_full`: the
   commutation holds only in the rigid-tail regime) — the escape domain rule (exact for fresh
   labels, coarse for duplicates: `h2b_domain_exactness`), and both escape counterexamples; and
   the hunt found two real unsound accepts in the implemented check (let-laundering through
   let-generalization; a wildcard sibling leak), fixed them, and pinned them by regression
   fixtures.
   *Evidence*: `lean/RowGadt.lean:151,172,183,195,205,410,614` ✎, `lean/RowGadtEscape.lean:97,124` ✎,
   `lean/Update.lean:153-255` ✎; fixtures `rowgadt_escape_launder`, `rowgadt_escape_wildcard`,
   `rowgadt_shape_rebuild`, `rowgadt_dup_rebuild`, `rowgadt_dup_fewer` ✎
   (`run-elm-gate.sh:369-389`).

5. **A working reference implementation, measured against itself.** The discipline is implemented
   inside an Elm-family checker; the pre-existing corpus compiles byte-identically after the
   change (the non-regression invariant), the gate passes 152/152, and applying the machinery to
   the compiler's own effect interpreter retires 16 of its 20 branches' type lies — the residue is
   four branches (the dynamic cast at the VM boundary, a number-literal conflict, a deliberate
   nullary-ctor generalization, a closed-record discharge), which the trusted-body comment now
   states precisely, together with a decomposition of the remaining trusted bodies by *kind of lie*.
   *Evidence*: gate PASS=152 FAIL=0 (re-run ✎ 2026-10-05); corpus byte-identity measured across
   every step against the committed manifest (149 groups; orchestrator-verified, and **G2 is now done** — the baseline lives in `tools/osier-corpus-baseline.sha256` and the chain in `tools/osier-numbers.sh`)
   re-run, G2); `Runtime.elm:24-44` ✎ (source-level per-ctor result annotations);
   `Type/Builtins.elm:365-391` ✎ (the trusted comment). The 16-of-20 branch count is independently
   re-measured — **G5 DONE**: `tools/osier-recount-runTask.sh` re-counts by bisection under the
   `type x a.` binder.

6. **Staging × GADT refinement, made sound where the literature prohibits it — and made to pay.**
   The pair MetaOCaml *prohibits* inside code templates ("rejects GADTs within code templates",
   Kiselyov, SCP 250 (2026) 103397, fn. 26) is made sound by the discipline of contributions 1–2: a
   code template is a *store boundary* of R-CASE's kind, checked at the ambient store, so a quoted
   payload can never carry a branch-local equation out of its branch; the residual-typing theorem
   names `Relocates` and *proves it necessary*; the code datatype `CodeExpr : Ty -> Type` has a
   **total** residual, and emission determinism follows as a corollary on `[propext, Quot.sound]`
   only — residualization is name-free, so the MetaOCaml gensym problem has **no analogue in this
   calculus** (which is not to say it is solved for MetaOCaml, and textual determinism is an
   obligation this work *adds*: no primary states it). We do not claim the composition is new: the
   published staging literature we surveyed has no row-polymorphism account and no sound
   GADT-in-template account, so the claim is "**no work above**", never "first ever"; and where that
   literature does type label variables (Gaster & Jones 1996 §6.2 first, with a `lab` kind and a
   `Label l` constant; Leijen 2004 §3.2 for what a label variable in a row costs), Osier's
   contribution is narrower than "label polymorphism": the witness is a GADT the checker *unifies*,
   so no solver is needed — `Label "x"`'s index **is** the literal, tied by construction. On that
   surface we run the flagship: a GADT DSL (lit, var, add, lt, if) with static programs as values and
   a staged interpreter whose residual is emitted at compile time through the driver hook and
   re-parsed and re-typechecked before it is compiled; the same six programs are staged on **two
   routes** — the *raw* one, whose residual names come from the label terms (`answer5 x y = (x + y)`,
   a committed 2,466 B pin), and the *typed* one, where every open program is staged through typed
   quotes inside the binder that licenses its tokens (`compile : type env a. Expr env a -> Code env
   a`, `render : Code {} a -> String`), so its residual is lambda-shaped (`answer5 = (\x -> (\y ->
   (x + y)))`, its own 2,479 B pin) and an oracle compares the two routes' text byte for byte,
   program by program, in one binary. Both routes answer byte-identical output to the generic twin
   over a corpus covering every constructor and both type indices, two runs of each emit
   byte-identical text, and the staged artifact carries **zero** DSL symbols
   (functions 298 vs the twin's 318) while running **~40× faster** — 41.0×, 39.6× and 40.8× across
   three sessions on one host, reported as a spread, never as a single number. Finally,
   **label-typed staged variables**: the DSL's variable witness is the row witness `Has l t rho`,
   `Var` carries a `Label l` term, and the generator emits each residual name from that label, so
   the gate pins `answer5 x y = (x + y)` byte-for-byte — a name that is a function of the *program*,
   not of the generator's position, and two variables can never collide because their labels differ.
   We do not claim that a label variable can be projected through *without* the label as a term, or
   that the runtime representation is row-indexed: a record is an association list keyed by label
   strings, and the generic twin's environment is name-keyed — the environment's *typing* is
   row-indexed, its *runtime* form is not (§6, D4 — fixed and mechanized, so the name-keyed twin is
   now a representation choice, not a checker wall).
   *Evidence*: §5b's rows S1–S16 (each number verbatim, each with the session it was measured in);
   `lean/Staging.lean`, `lean/Residual.lean`, `lean/CodeExpr.lean`, `lean/Emit.lean`; gate rows
   `stagegen`/`stageemit`/`stagewords`/`stagehook_main`/`stagedinterp_main`/`labelname`/`labelget`
   and the typed route's `stagedtyped_main`/`stagedtypedtext`/`stagedtypeddet`/`stagedtypedoracle`/
   `stagedtypedopen` plus the binder rows `typedquote_binder_ok`/`typedquote_ref_merge`/
   `typedquote_binder_alias`/`typedquote_binder_branch`;
   `tools/osier-staged-interp.sh`; `examples/research/staged-interp/`; the survey's staging block
   (osier-related-work.md) and `label-variables.md`.

None of these rests on an item of the do-not-publish list (row-gadt.md §9, :495-565 +
osier-related-work.md §6, :718-758; merged in Appendix A below, whose third block is contribution 6's
staging bans). Contribution 3 states the *measured inversion*, explicitly reversing the banned guess
("witnesses lack principal types"). Contribution 2's insertion clause is worded as a trade, per the
ban. Contribution 6 is scoped by its own bans: "no work above" (never "first ever"), G&J's priority on
label variables, and "unified, not projected through".

---

## 4. Section-by-section outline

### §1 Introduction (3 pp)

**Argues**: the three features target *the same variable* with conflicting treatments (rows want
variables solvable into a global substitution; GADT refinement wants equations local to a branch);
the conflict is documented (the one system that met it legislated around it); the contribution is
the first designed account, and the paper is honest about what is proved.

Contents:
- The tension in one paragraph (row-gadt.md §1, :15-29 — "what a type variable *is*").
- **Figure 1** — the central program: `Has`/`select`/`setX` (row-gadt.md §3, :130-160; live fixture
  `tests/elm-fixtures/rowgadt_select.elm`, `rowgadt_setx.elm`). Necessity walk-through: `Here`
  and `There` impose *conflicting global* row substitutions on ρ; only a rigid ρ plus branch-local
  capture types `select`.
- The gap, with the maintainer record: octachron Jan 2024 "not well specified … nothing is
  guaranteed beyond the fact that the currently implemented interaction is safe" and his
  per-field-object workaround — which *is* a manual membership-witness encoding, i.e. the idiom
  practitioners already reach for (osier-related-work.md:310-322, :441-446); Garrigue & Rémy 2012
  on the first implementation's restriction (:243-245); issue #5724 (poly-variant patterns block
  refinement, :289-292).
- **Second motivating example** — the heterogeneous container (`rowgadt_het`: witness GADT +
  existential wrapper + a two-element list at different witness types, folded to String) — the
  feature the *existential-rigidity* rule unlocks.
- **Third, the payoff example** — the compiler's own effect interpreter: 20 `Task` constructors
  now carrying honest per-ctor result types in source (`Runtime.elm:24-44` ✎); the branch-checking
  result (G5 number); the residue as a representation problem.
- "Why has nobody done it" — compressed to one paragraph: rows and GADTs were adopted by disjoint
  language populations; the one system with all three had secondary rows where the cheap
  workaround costs almost nothing, while here rows are the primary record mechanism so the same
  restriction removes the core feature; three of four implementation blockers were *kinding*
  defects, which both literatures hand-wave. (Memory's six-reason answer, `handoff-rowgadt-result`;
  the honest counter-explanation — "maybe it is not worth much" — is answered in §9 objection O3,
  not hidden in §1.)
- Contributions list (§3 above) and the honest scope sentence: *a discipline with mechanical
  evidence, not a soundness theorem* (this sentence must survive every revision).

Artifact: row-gadt.md §1-§3; osier-related-work.md §3.

### §2 A calculus of branch-local row refinement (4.5 pp)

**Argues**: λρG is a real calculus (not a post-hoc rationalization), and *explicit row kinds are
load-bearing* — the finding the build forced.

Contents:
- **Figure 2** — syntax: kinds `Ty | Row`, variables as `(id, kind, flex)`, types/rows, schemes
  with a bound subset, the judgment `Γ; Δ; R ⊢ e : t` (row-gadt-calculus.md §1-2.2).
- Why kinds are not decorative: three of four build blockers were kinding defects
  (row-gadt-calculus.md:41-48; row-gadt.md §6) — this paragraph is the paper's "why the formal
  model was naive" material and doubles as the §6 setup.
- **Figure 3** — the rule list: R-VAR, R-TYPE (+ the too-general police), R-APP (+ use-discharge),
  R-SEL(-DISCH), R-UPD(-DISCH), R-UPD-INS (rejection), R-RESTR, R-LET, R-CASE
  (snapshot/capture/restore + `refinedTargets`/`refinedTails`), R-RESULT (two-tier), R-EXISTS.
  Source: row-gadt-calculus.md §2.3-2.9, with seats ✎-meta (re-verify at drafting).
- Unification's two modes and the rigid-row-tail inventory ("may be aliased-by-flex, may be
  locally known, may unify with itself; may NEVER be bound — in any mode") — the single most
  quotable paragraph of the design (row-gadt-calculus.md:322-337).
- R-EXISTS as OutsideIn's touchables, row-aware; the flex-marker guard that keeps the prelude
  green (row-gadt-calculus.md §2.8).
- One paragraph: the implementation's two-pass declaration-directed *retry* is an artifact for
  corpus byte-identity; **the declarative calculus has only the declaration-directed rule**
  (row-gadt-calculus.md:714-725, §8.1). State it here so §6 can be honest without a digression.

Artifact: row-gadt-calculus.md §1-§2; code seats listed in the meta node's verified addendum.

### §3 The two-tier rule and the operation-level answer (3 pp)

**Argues**: the *shape* of the rule is the contribution — what may discharge at a branch result
and what may not, and the operation inventory that follows.

Contents:
- Tier-T / Tier-R, named (terminology from the meta node): a type equation discharges via a
  one-way coercion at the re-check (the canonical evaluator types: `rowgadt_eval` clean); a row
  equation never does, because discharge would move the row's **domain** out of the branch
  (`rowgadt_escape`, `rowgadt_hget_escape` err).
- **Figure 4** — the branch-result decision procedure, in order (the seven steps of
  row-gadt-calculus.md §2.7:608-654), updated to the *domain-based* rule of the current
  implementation: DROP (tail identified with head) → REJECT; REBUILD (unifies with the equation
  body, head not free in it) → ACCEPT; CHANGE → REJECT (seats ✎ `Type/Infer.elm:1498-1625`).
- The operation inventory: selection licensed by equation heads only (`rowgadt_absentfield`:
  a field in no equation's head is an error even inside the branch); update safe *by construction*
  — no discharge, no equation consumed (`rowgadt_setx`); insertion rejected under refinement
  (✎ `Type/Infer.elm:975`).
- **The negative result** (calculus §6): unrestricted global row refinement λρG⁻ is unsound —
  statement + the mechanism measured pre-fix (the single-branch classic case binding `a := Int`
  globally while call sites kept `∀a. Expr a → a`). Marked *stated, not proved* — it is the
  necessity direction; sufficiency is empirical.
- **The insertion trade, positioned**: Rémy's `new_a` types unrestricted extension unconditionally;
  Gaster & Jones dial it strict under a lacks predicate; CORELINKS quantify presence; we restrict
  it *conditionally* — only under an active branch equation — and give the first account of *why*
  (domain escape breaks refinement soundness). Three published positions on one dial, none
  conditional (osier-related-work.md:466-484).
- The update lineage contrast: Rémy update = shadowing-extension (domain may grow);
  Gaster & Jones = restrict-then-extend under lacks; Links = derived remove-then-extend; ours =
  first-occurrence scoped-label replace, domain-preserving by construction — which is why
  discharge is free (osier-related-work.md:388-405).

Artifact: row-gadt-calculus.md §2.4-2.7, §6, §7; fixtures; `lean/Update.lean`.

### §4 Metatheory: mechanized, argued, refuted (3 pp)

**Argues**: the paper knows exactly what is proved, what is argued, and what was *refuted by the
proof* — and the proof and the implementation agree on where the boundary sits, in three places.

Contents:
- **H1 — rewrite/equation commutation under duplicate labels** (the genuinely novel formal
  content; no prior system has the setting). The five theorems: `h1_find_commutes`,
  `h1_duplicate_shadow` (a duplicate before the equation shadows it — both routes expose the
  earlier field), `h1_no_shadow`, `h1_head_only_vs_full` (**the spec corrected by the proof**:
  the "for every label" form holds only in the rigid-tail regime), `h1_discharge_head_agrees`
  (✎ RowGadt.lean:151-218).
- **H2 — escape as a domain rule.** H2-a store truncation (by construction; `h2a_truncation`,
  `h2a_no_survival`, `h2a_snapshot_is_suffix` — nesting safe by construction). H2-b the domain
  rule: `h2b_proper_subdomain`, `h2b_domain_rejects_tail`, `h2b_domain_accepts_rebuild`,
  `h2b_domain_exactness` (**exact for fresh labels, coarse for duplicates**), and
  `h2b_overapproximation` (the check is *provably* sound-but-incomplete — the legitimate
  full-row rebuild fires the syntactic check the domain rule accepts) (✎ RowGadt.lean:246-620).
- **The two counterexamples, mechanized**: let-laundering (`h2b_let_severs_occurs` +
  `h2b_rigid_preserves_occurs` + `H2b_no_quantify_refined_tail` — the let-generalization
  predicate that keeps refined tails unquantified) and the wildcard sibling leak
  (`H2b_wildcard_leak_shape` + `h2b_wildcard_collapses`) (✎ RowGadtEscape.lean:60-127).
  The story: H2 as first conceived was the *wrong shape of lemma* — a statement constraining only
  the branch-result unification cannot see the let-form leak — and the hunt found that before the
  theorem enshrined it.
- **The update theorem** (§7 of the calculus, mechanized): `update_domain_preserving`,
  `update_reflexive_domain`, `update_accepted_at_rho` — update well-typed at the abstract row,
  no discharge; the dual `insertion_rejected_under_refinement`,
  `insertion_shadow_domain_unchanged` (✎ Update.lean:142-258).
- **The three-way agreement paragraph** (the section's payoff): the Lean theorem
  (`h2b_domain_exactness`: exact for fresh, coarse for duplicates), the implementation's honest
  exactness note (the rebuild arm accepts exact field-list matches), and the adversarial battery
  (the duplicate probes: `rowgadt_dup_rebuild` clean, `rowgadt_dup_fewer` the pinned false reject)
  agree on both the rule and its boundary. **Note**: the e1–e7 duplicate battery lives in
  `/tmp/rowgadt/dup-hunt/` — volatile; only the two registered fixtures are durable (G3).
- **The honesty paragraph**: T1/T2 stated (calculus §4), marked argued-not-proved; T1 reduces to
  T2's SELECT clause; T2's two row clauses are exactly what H1 + the update theorem carry; no
  general soundness theorem for λρG exists. The mechanization targets the row algebra, not the
  typing judgment — said plainly, once, here.

Artifact: `lean/*.lean` (theorem names + statements, not proofs); row-gadt-calculus.md §4-5.

### §5 The principality boundary (1.5 pp)

**Argues**: the cost of the discipline is real and *located*, and the location is
counterintuitive.

Contents:
- **Figure 6 / Table** — the L3 table, three presentations of the same access:
  witness-encoded, no signature → **accepted** (infers); native-row witness-style, no signature
  → **rejected** ("infinite type"); plain row access, no GADT → **accepted** (infers
  `{ r | x : a } -> a`). All gate-registered ✎ (`run-elm-gate.sh:342-359`).
- Fragment P / fragment Q, stated precisely (row-gadt.md §7.4): principality retained iff every
  refinement's target is (a) branch-scoped existentially or (b) discharged inside the branch;
  broken when a *signature* variable must be refined differently in two sibling branches AND the
  result mentions it. In Q, no principal monotype exists — the signature is *checkable, not
  inferable*, which is exactly the locally-abstract-types dependency.
- **The inversion** [I, grounded M]: the encoded presentation sits on the P side while its native
  translation sits on the Q side — the encoding *moves the principality boundary*, buying
  inference at the cost of expressible operations (no encoded update, no domain restriction, and
  the absent-field negative is not even *stateable* in it). The pre-measurement guess had the two
  sides swapped; the measurement is the result.
- Optional (cut first if over budget): the encoding faithful-for-access / incomplete-for-recursion
  analysis (meta node §C; the `hget` case needs no equation composition — plan risk R1 refuted).

Artifact: fixtures; row-gadt.md §5 (:243-257), §7.4; meta node's principality observation.

### §6 Implementation and measured correspondence (3.5 pp)

**Argues**: the discipline is implemented, the implementation is measured, and the
correspondence to the calculus is *itemized* — including where the implementation approximates
the spec.

Contents:
- The substrate: an Elm-family checker, HM + Leijen scoped-label rows; the change is contained
  to the pattern path + a store; **the byte-identity invariant**: the pre-existing corpus compiles
  byte-identically after every step (149 groups; the gate at PASS=152 FAIL=0 ✎). The invariant is
  the paper's non-regression evidence, and the retry design (plain path primary, retry on failure,
  historical error reported) is what makes it *by construction*.
- The four pre-existing substrate bugs the build surfaced, three of them *kinding* (row-gadt.md
  §6.1-6.4): forced-KType generics; first-use kind inference order-sensitivity (fixed by the
  row-tail prescans ✎-meta `Type/Env.elm` collectFileTypeKinds/collectRowNames); no
  bare-KRow-vs-TRecord unify path; the flex-alias wrapper bug. Message: *a calculus without
  explicit row kinds cannot predict where a real implementation breaks*.
- **The escape check's evolution** — the section's centrepiece, told as three measurements:
  (1) the first check was syntactic (tail-occurrence, one orientation); (2) the adversarial hunt
  found two unsound accepts (**Figure 5** — the counterexample pair, verbatim excerpts of 21 and
  17 lines, with
  its pre-fix behaviour: `escapeBad Here (HCons 1 HNil)` returned `HNil` at `HList {l:Int|{}}`);
  (3) the domain-based rule (✎ `Type/Infer.elm:1498-1625`) accepts the legitimate rebuild
  (`rowgadt_shape_rebuild` clean) and rejects every escape shape — six must-error probes and
  seven must-error fixtures re-verified after the fix (orchestrator-verified; memory `33c2f4bc`).
- The `type a.` surface (option B): bound ⇒ rigid, unbound ⇒ flexible + the too-general police —
  the feature-3 *no-op* point (rigidity is the mechanism; the prefix is its surface).
- The effect interpreter: per-ctor result annotations migrated into source syntax, proven
  behaviour-preserving by two independent oracles (the --schemes dump 30/30 byte-identical; the
  full corpus batch byte-identical); then the honest typing attempt — **the G5 figure** (16 of 20
  branches check; the `TaskExec` holdout needs `a ~ List a`, a dynamic cast no HM-style typing can
  express; the other three holdouts are `TaskNow`, `TaskQuit`, `TaskStat` — see C17); the honest
  fix for the cast is a surface change to the payload. The three-part empirical claim: a
  documented precondition, a mechanical proof it was met, a refutation that it was the *right*
  precondition (row-gadt.md §6, :327-342).
- The trusted-body decomposition (optional, cut to a paragraph if over budget): remaining trusted
  bodies decompose by *kind of lie* — refinement-blocked (retired), dynamically-typed island
  (retirable at bounded cost), predicate-dispatched comparison, representation-identity
  (Char=String, Int/Float), row-ops over the record representation; only the first two are
  addressable by the type system. **Warning**: this rests on `/tmp` probes (`probeA*`,
  unit rowgadt-11, zero repo edits) — G3/G5 must re-home or the claim is cut to the runTask
  instance.
- The measured correspondence list, compressed from calculus §8 (the [U]/[S] table), *updated to
  the domain rule*: the retry [S]; per-file kinding [U, weakly]; the rebuild arm's duplicate
  coarseness [S, pinned]; surface restrictions [S]; trusted bodies [S]. One sentence each; the
  full list goes to the artifact appendix.

Artifact: row-gadt.md §6; calculus §8; `Type/*.elm` seats; gate + corpus scripts.

### §7 Related work (2.5 pp)

**Argues**: organized by the feature-pair map — the organization itself is the section's
contribution, because it makes the empty cell visible and pre-empts "but X did rows" / "but Y did
GADTs".

Contents (structure = osier-related-work.md §1's table, the 26-work map):
- **Rows-only lineage** (R): Wand 1989 (concatenation costs principality — finite complete sets
  instead; *same casualty as ours, different trigger — do not conflate*); Rémy 1994 (unrestricted
  extension; presence flags as quantification); Gaster & Jones 1996 (strict under lacks); Ohori
  1995 (kinds instead of row variables — cite for the kinding finding); Leijen 2005 (scoped
  labels — the substrate; the eq-swap our H1 commutes with).
- **Presence**: CORELINKS (distinct labels, presence quantified, no equations — the nearest
  neighbour in one dimension, and the contrast case for the duplicate-label coarseness); Castagna
  & Peyrot OOPSLA'25 (refinement "mostly orthogonal" — the live assumption our cell falsifies
  for the product half).
- **GADT-inference lineage** (G): OutsideIn(X) (touchables; *cannot* state the problem — its
  grammar lacks rows, grep-measured); stratified inference (equations at case; the
  annotation-meaning caveat we share); wobbly types; **HMG(X) — the un-walked door**: a
  parameterised local-assumption framework never instantiated with a row/record theory; λρG is
  that instantiation, and the two row-specific obligations (H1 commutation under scoped-label
  duplicates; the domain rule) are what the generic frame does not give for free. (This is the
  strongest positioning sentence available — use it as §7's topic sentence.)
- **The combination cell**: OCaml — the idiom with empirical failure modes (maintainer record;
  issue #5724; the FSM threads as user-demand datapoints); Flix restrictable variants (refines
  the label-set, never the row; GADTs as future work); GHC `HasField` (nominal, class-triggered).
- **Effects rows**: Koka (eliminations unify the effect row, never refine it) — one cite; do not
  claim "rows + effects".
- **The frontier**: omnidirectional inference 2026 (principality-restoration with nominal
  records; GADTs as "would be interested in studying") — the field is active, cite it, land the
  row-side answer next to it.
- The safe headline sentence, verbatim from the survey's verdict (osier-related-work.md:611-617):
  "No published type system refines a row variable by a branch-local GADT equation, and no
  published system therefore says which record operations remain typable when such an equation is
  active…" — with the qualifier that the claim is about *published systems with a designed
  discipline*, never worded as "rows and GADTs have never been combined".

Artifact: osier-related-work.md (quotes verbatim, URLs in the survey; the survey is the
bibliography's source). Do **not** cite Chen & Erwig POPL'16 (unretrieved — survey §5.2).

### §8 Limitations and future work (1 pp)

Drafted bullets in §6 below (the plan's §6 = the paper's §8).

### §9 Conclusion (0.25 pp)

One paragraph: the conflict between rows and GADT refinement is an artifact of eager global
solving, not of the features; the discipline (capture, discharge types never rows, keep domains
branch-local) makes the combination usable and measurable; what remains open is stated, not
hidden.

---

## 5. Claim → evidence table (the spine)

Legend: FIX = gate-registered fixture (`tests/elm-fixtures/rowgadt_*.elm`, registrations at
`run-elm-gate.sh:309-450` ✎); LEAN = theorem in `lean/`; CODE = `osier-compiler/src` seat; DOC =
companion doc with verified pointers; SURVEY = osier-related-work.md. "Thin" = evidence exists but
is volatile (`/tmp`) or reported-not-re-measured — each Thin row names its gap item.

| # | Claim (as the paper will word it) | Evidence | Status |
|---|---|---|---|
| C1 | No published type system refines a row variable by a branch-local GADT equation; none therefore says which record operations remain typable under an active equation | SURVEY §3 (26 works, query list, would-be-breakers table, :492-546); qualifier mandatory | [M] |
| C2 | The one widely used language with all three treats the combination as an idiom with empirical failure modes ("not well specified", 2024); its first GADT implementation restricted objects/poly-variants to protect a row-variable invariant | SURVEY :246-248 (G&R 2012 verbatim), :263-300 (octachron/gasche verbatim), :288-292 (#5724) | [M] |
| C3 | OutsideIn(X) cannot state the problem (grammar lacks rows); HMG(X) could in principle but has never been instantiated with a row/record theory | SURVEY :39, :227-238; "has not been instantiated", never "cannot" unqualified | [M] |
| C4 | Insertion is typable in rows-only systems (Rémy unconditionally; G&J under lacks; CORELINKS by presence quantification); our rejection exists only relative to an active branch equation | SURVEY :313-379 (Rémy verbatim: `new_a`, strict/unrestricted dial) | [M] |
| C5 | Our update is domain-preserving by construction — the property that makes discharge free — unlike Rémy/G&J/Links updates | SURVEY :388-405; FIX `rowgadt_setx`; CODE `Type/Infer.elm:1046-1061` ✎-meta; LEAN `update_domain_preserving` (Update.lean:153 ✎) | [M] |
| C6 | Two branches impose conflicting equations on a rigid ρ; only branch-local capture types `select` | FIX `rowgadt_select` (clean), `rowgadt_l3ii` (err "infinite type"); DOC row-gadt.md §3 | [M] |
| C7 | A type equation discharges at a branch result (the canonical 3-branch evaluator type-checks) | FIX `rowgadt_eval` (clean); CODE `dischargeType` (Unify.elm:135 ✎), tier-1 re-check | [M] |
| C8 | A row equation never discharges at a result; its escape is an error | FIX `rowgadt_escape`, `rowgadt_hget_escape` (err); CODE `unifyClauseResultM` (Infer.elm:1733 ✎) | [M] |
| C9 | Selection is licensed exactly by equation heads; a field in no head is an error even inside the branch | FIX `rowgadt_absentfield` (err); CODE `dischargeRow` (Unify.elm:217 ✎) | [M] |
| C10 | The first (syntactic) escape check accepted two unsound programs; both are fixed and pinned | FIX `rowgadt_escape_launder`, `rowgadt_escape_wildcard`; LEAN `H2b_no_quantify_refined_tail` (RowGadtEscape.lean:97 ✎), `H2b_wildcard_leak_shape` (:124 ✎), `h2b_let_severs_occurs` (RowGadt.lean:533 ✎) | [M] |
| C11 | The escape rule is domain-based: DROP rejected, REBUILD accepted, CHANGE rejected | CODE ✎ Infer.elm:1498-1625 (helpers :1818-1907); FIX `rowgadt_shape_rebuild` (clean) | [M] |
| C12 | The domain rule is exact for fresh labels and coarse for duplicates — proved, implemented, and probed to agree | LEAN `h2b_domain_exactness` (RowGadt.lean:410 ✎), `h2b_overapproximation` (:614 ✎); FIX `rowgadt_dup_rebuild` (clean), `rowgadt_dup_fewer` (err — the pinned false reject); dup battery e1–e7 in `/tmp/rowgadt/dup-hunt/` | [M] — battery volatile → G3 |
| C13 | H1: first-occurrence search commutes with scoped-label substitution, including under duplicate labels; the "for every label" form holds only in the rigid-tail regime (spec corrected by proof) | LEAN `h1_find_commutes`/`h1_duplicate_shadow`/`h1_no_shadow`/`h1_head_only_vs_full`/`h1_discharge_head_agrees` (RowGadt.lean:151-218 ✎) | [M] |
| C14 | Store truncation is exact and nesting-safe by construction | LEAN `h2a_truncation`/`h2a_no_survival`/`h2a_snapshot_is_suffix`/`h2a_inner_snapshot_suffix` (RowGadt.lean:246-268 ✎); CODE `dropEqsFrom` (Unify.elm:101 ✎) | [M] |
| C15 | Update is well-typed at the abstract row with no discharge; insertion is domain-changing and rejected under refinement | LEAN `update_reflexive_domain`/`update_accepted_at_rho`/`insertion_rejected_under_refinement`/`insertion_shadow_domain_unchanged` (Update.lean:167-258 ✎); FIX `rowgadt_setx`; CODE Infer.elm:975 ✎ | [M] |
| C16 | The pre-existing corpus compiles byte-identically; the gate passes 152/152 | Gate re-run ✎ 2026-10-05 (**PASS=152 FAIL=0**); byte-identity against the COMMITTED manifest `tools/osier-corpus-baseline.sha256` (149 artifacts) via `tools/osier-numbers.sh` | [M] — **G2 DONE**: the baseline and the chain are in-repo |
| C17 | ~~29 of the effect interpreter's branches check honestly~~ ~~25 of 30 (pre-split)~~ **CORRECTED: 16 of 20** — the original 29-of-30 figure was FAIL-FAST (removing `runTask` from `trustedBodies` reports one error and stops); the 25-of-30 figure predates osier split Phase 3, when the UI effects left the `Task` type, so the interpreter now has **20** constructors and **four** branches fail: `TaskExec` (existential cast `a ~ List a`), `TaskNow` (`Ok 0` number literal hits FlexConflict before the rigid-var discharge fires), `TaskQuit` (**un-annotated nullary ctor deliberately left generalized — design, not defect**; the `taskCtorResults` docstring that recorded it is deleted from the tree, 0 references), `TaskStat` (closed-record result; `dischargeType` refuses any `TRecord` body — the Tier-R over-approximation costing a legitimate type equation). `TaskGuiPoll`, the pre-split fifth failure, left the `Task` type with the UI | CODE Runtime.elm:24-44 ✎ (annotation), Builtins.elm:365-391 ✎ (comment); **G5 DONE — recounted by bisection** (`tools/osier-recount-runTask.sh`, under the `type x a.` binder) | **[M] corrected** |
| C18 | The trusted-body residue decomposes by kind of lie; only refinement-blocked and dynamically-typed lies are type-system-addressable | The typed-VM experiment (probeA/probeA2/probeA_neg + the `compare` retirement error) — **all in /tmp, zero repo edits** | **Thin** → **G3** (re-home probes) or cut to the runTask instance |
| C19 | The principality boundary sits on the native-row side, not the witness side; the encoding moves it | FIX `rowgadt_l3i` (clean) / `l3ii` (err) / `l3iii` (clean) / `rowgadt_hget` (clean); the plain-signature `hget` rejection is a `/tmp` probe (`hlist2.elm`) | [M] for the fixtures; the hlist2 data point → **G3** |
| C20 | No general soundness theorem exists: T1/T2 argued, not proved; the mechanization targets the row algebra, not the typing judgment | Honest absence; LEAN header states the scope (RowGadt.lean:1-27 ✎) | [M-by-absence] |
| C21 | Rank-2/higher-rank is absent (no `TForall` in the type representation); the general handler signature cannot be stated | CODE `Type/Representation.elm` (Type grammar has no quantifier node — ✎-meta; re-verify) | [M] |
| C22 | ~~No exhaustiveness/refutation checking exists~~ **CORRECTED: both exist and work.** `Type/Exhaustive.elm` rejects a missing POSSIBLE arm at COMPILE time, and REFUTES an impossible arm under branch equations (`eval : Expr Int -> Int` matching only `IntLit` compiles clean, `BoolLit` being impossible at `Expr Int`) — i.e. it does what the external OCaml thread could not (`-> .`) | Gate `adtgaps`/`refutpos`/`refutneg`/`refutbare`; commit 36b93d0 + the over-refutation fix | **[M] corrected** — the old absence claim is now FALSE |
| C23 | ADT generic kinds are collected per file (a cross-file bare row parameter kinds as `KType`) | CODE `Type/Env.elm:134-137` ✎-meta (typeKinds pre-pass); unexercised by corpus/fixtures | [M] — state as [U]; see §6 |
| C24 | The implementation checks declarations with a historical first pass and retries declaration-directed only on failure with a case body; the declarative calculus has only the declaration-directed rule | CODE `Type/Infer.elm:2718-2830` ✎-meta; calculus §8.1; the case-under-let spurious reject is a `/tmp` probe (`gNeg_letcase.elm`) | [M] — probe volatile → G3 if the completeness claim is made |
| C25 | Practitioners hit this boundary today (FSM/reducer modelling; the recommended workaround restructures types so no row is refined) | SURVEY :263-300, :441-446 (discuss.ocaml.org threads, fetched JSON; /tmp copies) | [M] — quotes are in the survey (durable); re-verify URLs render at camera-ready (survey §5.5) |
| C26 | Three of the four implementation blockers were kinding defects | Build history (row-gadt.md §6); the fixed code is the residue (prescans; the KRow-KRow alias path) | [M] as history; fine for §6 prose, not a headline |
| C27 | **90** machine-checked Lean theorems (row-algebra trio 43 + TypingStore 29 + Preserve 18); `lake build` clean, no `sorry`, **3 `axiom`s** (the explicit unifier parameters) | Re-measured ✎ 2026-10-05 (build exit 0, zero output); the 43 figure was stale before the typing arc | [M] |

**Rule for the drafting units**: if a claim is not in this table, it does not go in the paper; if
a row is Thin, either close its gap item first or cut the claim to what the durable evidence
carries.

### 5b. The staging arc's rows (G15, revised 2026-11-25 post-L1b)

Legend: **GATE** = a registered row of `tests/elm-fixtures/run-elm-gate.sh` (the row's own PASS text
is quoted); **SCRIPT** = a re-runnable `tools/` command (not a gate assertion); **LEAN** = a theorem
in `lean/`; **NODE** = a memory node (the session record). Every number below is quoted from the row,
the script's output, or the node — none is recomputed here, and none is rounded.

| # | Claim (as the paper will word it) | Evidence | Verbatim | Session |
|---|---|---|---|---|
| S1 | The MetaOCaml prohibition is a mechanized **unconditional** counterexample in λρG: a quote whose payload consumes the branch equation is *derived* in naive mode, and its payload is untypeable at the ambient store — so a result-scoped escape check provably cannot catch it (`Code Int` hides no occurrences) | LEAN `staging_escape_counterexample` (Staging.lean:373) with `naive_types_the_escape` (:337), `payload_untypeable_ambient` (:348); no unification premises | "`staging_escape_counterexample` — the MetaOCaml failure mode, mechanized" (Staging.lean:343) | w34 (Lean branch 7c34334) |
| S2 | The discipline: a code template is a **store boundary** of R-CASE's kind, checked at the ambient store; `.clean` derives no escape and splices under a refinement | LEAN `no_ill_scoped_code` (Staging.lean:524), `clean_mode_has_no_escapes` (:547), `clean_code_splices_under_refinement` (:563), `clean_rejects_escape` (:384) | "`no_ill_scoped_code` — THE INTERACTION LEMMA" (Staging.lean:512) | w34 |
| S3 | Residual soundness, with the store premise `Relocates` **named and proved necessary**; `complete_staging_sound` unconditional; the naive negative one mode over on the same term | LEAN `residual_sound` (Residual.lean:221), `relocation_fails_for_the_branch_store` (:333), `complete_staging_sound` (:246), `naive_residual_unsound` (:312); `Relocates` defined Residual.lean:104 | "**THE STORE PREMISE IS NECESSARY**, not a proof convenience: the branch store does not relocate to the empty one" (Residual.lean:320-322) | w35 (branch eb3ea5e) |
| S4 | The code datatype: `CodeExpr : Ty -> Type` as inert typed trees, a **total** residual (`ResidualT.exists` + `Reifies.det` — theorems, not defs: Lean forbids large elimination from the Prop-valued `SType`), holes ambient-licensed **or bound by the tree's own binder** (`holes_ambient_licensed` is generalized — a tree induction whose second disjunct is `p.1 ∈ boundLabels t`), the label binder `CLam`, and the data-case negative | LEAN `Reifies.det` (CodeExpr.lean:268), `ResidualT.exists` (:283), `residualT_sound` (:418), `holes_ambient_licensed` (:578), `holes_clam` (:560), `naive_tree_untypeable_where_emitted` (:733) | "a code literal can never carry an equation from a store that does not exist where it is emitted" (the negative's reading, ledger #159) | w37 (branch 890f5b1) |
| S5 | Emission determinism is a **corollary**: residualization is name-free, so the gensym problem has no calculus analogue; the text is mode-blind | LEAN `residual_text_deterministic` (Emit.lean:475), `mode_blind_text` (:504), `naive_escape_has_one_text` (:526), `demo_quote_text_is_unique` (:534), `emit_clam` (:396) | "no name supply, no freshener, no freshness condition" (Emit.lean:471); "**ONE TERM HAS EXACTLY ONE TEXT**" (:479); axiom set `[propext, Quot.sound]` **only** — quoted from w38's `#print axioms`; **this unit did not re-run Lean** | w38 (branch e93052e) |
| S6 | The surface is real: `.< e >.` quote and `.~e.` splice, a parser-direct desugar onto a `Staging` core-lib (`Code = String` in v1), zero new AST constructors, `Type/Infer` untouched; loud refusals for a splice outside a quote, an unterminated quote, and text that does not typecheck | GATE `stagegen`/`stageemit`/`stagewords`/`stagenoq`/`stageopen`/`stagensp` (8 rows); corpus byte-identity | `PASS=229 FAIL=0`; `PASS stagewords (native StageWords.main ) -> "dot.sep 2 and bob"`; `PASS stagenoq: err parse error at row 8 column 10: a splice \`.~e.\` is only valid inside a quote \`.< ... >.\``; corpus `BYTE-IDENTICAL (159 artifacts = 159 baseline entries)` | w64 (landed 87a6bb0) |
| S7 | The compile-time hook: `--stage <Gen>.<entry> <gen-src…> -- <src…> <out.ssa>` runs stage 1 on the interpreter lane, writes its text as a module, and compiles it **with** the hand-written sources in one invocation — re-parse + re-typecheck is v1's whole soundness discipline; two refusals (generated text that does not typecheck fails in the checker's own words; text with no module header fails by name) | GATE rows `stagehook_main` (four: e2e, native twin, generated-text equality, determinism — dispatched by the helpers `stagehook`/`stagehooktwin`/`stagetext`/`stagedet`) and the two refusals `stagehook_bad`, `stagehook_nomod` | `PASS=241 FAIL=0`; `PASS stagehook_main (--stage StageHookGen.emit -> StageHookMain.main) -> "20:30:0"`; `PASS stagehook_bad: err type error at 4:1: cannot unify String with Int`; `PASS stagehook_nomod: err --stage: the text StageHookNomod.emit emitted declares no \`module <Name>\` header` | w78 (landed 69afb49) |
| S8 | **The specialization pays at run time**: the staged residual and the generic interpreter twin do the same work and print the same bytes; staged is ~40× faster | SCRIPT `tools/osier-staged-interp.sh` (exit 0; `OSIER_STAGED_RUNS` sets N); NODE handoff-l1-result, handoff-l1b-result | de Bruijn: `staged median 8.75 ms (range 8454..9486 us) vs twin median 358.59 ms (range 355349..363881 us) over 7 runs a side` → `41.0x`, non-overlapping. Label witness: `median : staged 6.43 ms (6148..7189)  twin 254.87 ms (250413..258911)` / `ratio  : twin/staged = 39.6x` (N=9); landing re-run `6.36 ms vs 259.07 ms = 40.8×` (N=7) | w79 / w122 / main@0b00f20 — **three sessions, one host** |
| S9 | Behavioural equality + determinism: staged and generic answer the **same pinned line** over a corpus covering every constructor and both type indices, and two `--stage` runs write byte-identical residual text | GATE rows `stagedinterp_main` (dispatched by `stagedinterp`, `stagedinterptwin`, `stagedinterpdet`) | `PASS stagedinterp_main (--stage StagedGen.emit -> StagedMain.main) -> "3:10:7:104:9:true:512256000"`; the twin row the same line; `PASS stagedinterp_main: two --stage runs wrote byte-identical StagedEmit.elm`; `PASS=302 FAIL=0` | w122 (gate on the branch tree; cited at landing — main's delta under the branch was inert, `git diff 2764e11..963c15b -- osier-compiler tests` = NO CHANGES) |
| S10 | **Label-typed staged variables, RAW route**: the DSL's witness is the row witness `Has l t rho`, `Var` carries a `Label l` term, and the generator emits each residual name from that label — the residual's variable names ARE the row labels, pinned byte-for-byte | GATE row `stagedinterp_main` via the `stagedinterptext` helper (a row kind created for this) against `tests/elm-fixtures/expected/stagedinterp.module.txt` (2,466 B) | `PASS stagedinterp_main: the hook's StagedEmit.elm is byte-identical to expected/stagedinterp.module.txt (the residual's variable names are the row labels)`; the pinned line `answer5 x y = (x + y)` | w122 |
| S10′ | **The typed route's residual, and why it is a second pin**: the same six programs are staged through typed quotes inside the binder that licenses their tokens (`compile : type env a. Expr env a -> Code env a`, `render : Code {} a -> String`), so the typed residual is LAMBDA-SHAPED and gets its own pin; an ORACLE ties it to the raw route's text byte for byte, program by program, in one native binary (a closed program is identical, an open one is the raw body under exactly the binder's wrapper) | GATE `stagedtyped_main` (three rows: the value, the pin, determinism), `stagedtyped_oracle`, `stagedtyped_open`; fixtures `examples/research/staged-interp/StagedTyped{Gen,Main,Oracle,OpenGen}.elm`; `tests/elm-fixtures/expected/stagedtyped.{main,module,oracle}.txt` | `PASS stagedtyped_main (--stage StagedTypedGen.emit -> StagedTypedMain.main) -> "3:10:7:104:9:true:512256000"`; `PASS stagedtyped_main: the typed residual StagedTypedEmit.elm is byte-identical to expected/stagedtyped.module.txt` (2,479 B; `answer5 = (\x -> (\y -> (x + y)))`); `PASS stagedtyped_main: two --stage runs wrote byte-identical StagedTypedEmit.elm`; `PASS stagedtyped_oracle (native StagedTypedOracle.main ) -> "p1=ok:p2=ok:pb=ok:p3=ok:p4=ok:p5=ok:bench=ok"`; `PASS stagedtyped_open: err --stage: stage 1 refused: type error at 28:14: open code cannot be rendered: bind x first` | w182 (L1d U3), landed 6981004 via w193's reconcile; the rows re-ran green in this unit's gate (PASS=346) |
| S11 | The interpreter machinery is **gone** from the staged artifact (it ran at compile time), and the .ssa delta is small and runtime-dominated — unrolling is *not* a code-size optimisation | SCRIPT `tools/osier-staged-interp.sh` §1–2 | `staged .ssa 1956816 bytes` / `twin .ssa 2051254 bytes` / `delta (staged-twin) -94438 bytes (-4.60%)` / `generated module 2466 bytes`; `staged : StagedDsl=0 StagedPrograms=0 StagedDsl.eval=0 functions=298` vs `twin : StagedDsl=74 StagedPrograms=35 StagedDsl.eval=15 functions=318` | w182's tree, re-measured at 6981004 by this unit; the pre-U3 reading was `1,953,734` / `2,044,872` / `−91,138` (−4.46%) / `298` vs `74/35/15, 317` (w122), and the de Bruijn version's census was `0` vs `98/35/16`, .ssa `2,159,669` vs `2,220,692` B, −2.75% (w79) |
| S12 | Label variables and label terms are implemented and **sound by two independent reviews**: `Kind = KType \| KRow \| KLabel`, `Label = LLit \| LVar`, `Label : KLabel -> KType`, `Label "x"`'s index tied by construction (no solver), `labelName`/`getField` with no new runtime, and the monotone surface rule | GATE `labelget`/`labelname`/`rowgadt_fsm`/`rowgadt_lvar`/`labelrefuse`/`labeluser_type`/`labeluser_ctor`; reviews w94 (A7a) and w98 (A7b), both NO BLOCKER; ledger #318/#320/#343 | `PASS labelget (native LabelGet.main ) -> "7:hi"`; `PASS labelname (--stage LabelGen.emit -> LabelName.main) -> "x"`; `PASS rowgadt_fsm (native RowgadtFsm.main ) -> "open:42"`; `PASS rowgadt_lvar (native RowgadtLvar.main ) -> "(1 + x)"`; `PASS=289 FAIL=0`, corpus `BYTE-IDENTICAL (166 artifacts = 166 baseline entries)`, `All 1224 assertions passed` | w89/w93 (commits 0fc095a/9df04c2), w99+w109 (landed 16a41db) |
| S13 | The self-host **fixed point** holds: the compiler built from its own emit re-emits it byte-for-byte | SCRIPT `tools/qbe-bootstrap.sh --verify` (a checkpoint instrument, ~58 min; reads no seed) | `emit: OK 63884936 B` / `abi: sane — marker bb739cd1…; the local seed marker agrees` / `fixpoint: EXACT 63884936 B — the compiler built from emit₁ re-emits emit₁ byte-for-byte`; timings emit₁ 207.4 s, qbe+cc 33.5 s (elmc 17,402,776 B), emit₂ 3,245.2 s at `QBE_HEAP_MB=32768` | w112, measured on main @ 816078f — **NOT re-run since A7c/L1b moved the selfhost sources** (§6) |
| S14 | Non-regression: the pre-existing corpus compiles byte-identically at every step (the batch check's dedupe key made one artifact's hash run-dependent; measured at `29dc2cc`, repaired at `c6d33b2` — the paper's §8 methods note), and the gate count only grows | SCRIPT `tools/osier-corpus-ssa.sh`; GATE counts; `node test-run.js` | at the G10-s4 freeze: corpus `BYTE-IDENTICAL (168 artifacts = 168 baseline entries)` (the freeze's first cut at `29dc2cc` printed `DIFFERS` with ONE mover, `defuncv.ssa` — the batch check's race, repaired by `c6d33b2`); gate `PASS=552 FAIL=0`; `All 1460 assertions passed.`; Lean 224 (the current tree, `e258d15`, re-measured by G10-s4) | each unit's own session (the count chain: 229 → 241 → 244 → 248 → 289 → 302 → 310 → 318 → 333 → 346 → 381 → 385 → 394 → 404 → 552) |
| S15 | The calculus's **hygiene theorem** for the label binder: every hole of a well-typed code tree is the bound label at an instantiated declared type, OR licensed by the ambient Γ, OR a label bound in the tree itself — non-vacuous at all three disjuncts, honest under shadowing — and the §9.2 counterexample stays refused under a binder | LEAN `clam_hygienic` (CodeExpr.lean:637), `holes_clam` (:560), `clean_rejects_escape_through_a_binder` (Staging.lean:399), `emit_clam` (Emit.lean:396); the binder's typing: `CExpr.bind`/`SType.bind` (Staging.lean), `CodeExpr.CLam`/`THasCode.clam` (CodeExpr.lean), `Reifies.bind`/`ResidualT.bind`, `allTreeForms_census` = 5 (Emit.lean:147) | axiom lists (`lake env lean`, this unit's hash): `clam_hygienic` → `[propext, Quot.sound, Typing.Captures, Typing.Unifies]` (the permitted set); `emit_clam` → `[propext, Quot.sound]`; `holes_clam` → none; `clean_rejects_escape_through_a_binder` → `[propext, Quot.sound, Typing.Captures, Typing.Unifies]` — none grew | w175 (L1d U4), landed ece98f0; reviewed w177 (NO BLOCKER: 1 should-fix, the §9.8 regex label) |
| S16 | The binder at the **surface**, and the result-site hole it exposed: a variable binder must name an in-scope label value, a context is closed only by a chain of binders, and the branch-result REBUILD test runs on the **frozen** equation body — so a context a reference established (`{ x : a \| β }`) cannot escape a branch | GATE `typedquote_binder_ok`/`typedquote_ref_merge`/`typedquote_binder_alias` (positives), `typedquote_binder_branch` (the blocker's shape, refused), `typedquote_openrender`/`typedquote_binder_open`/`typedquote_binder_dup`/`typedquote_binder_wronglabel`/`typedquote_binder_escape`/`typedquote_binder_badname` (refusals by name); CODE `rebuildMatches` (Type/Infer.elm:2399) testing the frozen body, `freezeBody` (:491), the use-site record discharge `dischargeRecord` (Type/Unify.elm:165) at `Type/Infer.elm:433` | `PASS typedquote_binder_ok (native …) -> "(\x -> x + 1)"`; `PASS typedquote_ref_merge (native …) -> "(\x -> (\y -> x + y))"`; `PASS typedquote_binder_alias (native …) -> "(\q -> q)"`; `PASS typedquote_binder_branch: err … escaping row equation` — and before the fix the same shape printed `"(\q -> x)"`, a free token from a type-checked program | w181 (the review: BLOCKER), w184 (the root fix, the freeze), landed 150ed58; the acceptance pin `typedquote_binder_alias` added in w193's reconcile |
| S17 | **Rank-2 in argument position**: one polymorphic parameter used at several instantiations, checked (not inferred) at the skolemized binder, with the escape premise; the position rule refuses every non-domain position BY NAME and the alias route into a record field is closed by re-running the rule on the converted type; **no inference and no first-class polytype** (A2b parked: the two citations that move when it lands are `rank2_aliasfield` + the alias check at TestMain.elm:14748); the trout-shaped handler and the flagship's own `compile` at four uses over three instantiations run natively | GATE `rank2_id`/`rank2_spec`/`rank2_nested`/`rank2_alpha`/`rank2_handler`/`rank2_flagship`/`rank2_render_name` (accepts), `rank2_rigid_neg`/`rank2_branch_neg`/`rank2_escape_neg`/`rank2_posrefuse`/`rank2_aliasfield`/`rank2_shadow`/`rank2_openbinder_neg` (refusals — 14 `rank2_*` rows); LEAN `HasType.appPoly` + `lamR` with `rank2_positive` (Typing.lean:782), `appPoly_escape_forbids` (:804), `lam_identity_types` (:812), `substTyVar_poly_rebind` (:772); CODE `Env.polyPositionsOk` (:1432) + `firstBadPolyPosition`, `Infer.checkPolyArg`; DOC row-gadt-calculus.md §2.4 (R-APP-POLY + the fidelity note) | `PASS rank2_handler -> "/sum=(1 + 2)=>3;/greet=(<hi> ++ <!>)=>hi!;"`; `PASS rank2_flagship -> "(1 + 2)\|(if (1 < 2) then 10 else 20)\|((1 + 2) < 4)\|(\x -> (x + 3))"`; `PASS rank2_id -> "1\|x"`; `rank2_posrefuse` err `a `type` binder is allowed only in a function's argument position`; probes (M, at `c4ebac6`): the rank-1 twin errs `cannot unify Int with String` at 5:36, the unsignatured shape errs `cannot unify number with String` at 3:14 | w212 (U2, 2943aaa) + w217 (the fix, 65c6086) + w221 (U3, bcd7ee1) + w226 (render-name, 92cc43b) + w220 (Lean, 29a76d2); landed 691b12c/2b1e5d5/71f2f36/365fe2e; U0 = w203 (f81e5f6, landed f8a9351) |
| S18 | **A library as staged text**: the trout Links record is generated at stage 1 and re-typechecked at stage 2 — "the Links boilerplate is generated as text the compiler then typechecks", with BOTH qualifiers (field NAMES = label-index + a FAIL-ABLE stage-2 re-check; field VALUES = binder-closed typed quotes, `clam_hygienic` at the surface), the determinism corollary (text is a pure function of the route list; no name supply) and the C3 wall (consumption at literal labels); the duplicate-field gap (#550) was a NAMED LIMITATION at this row's landing and is now closed at three seats with the #588 remainder (see S20 and the paper's §6.9 note) | GATE `links_main`/`links_det`/`links_emit_text`/`links_oracle` (accepts) + `links_mismatch`/`links_notlist`/`links_openrender`/`links_rigid` (8 `links_*` rows); the generated module pinned at `tests/elm-fixtures/expected/links_emit.module.txt` (674 B); DOC docs/staging.md §"The Links boilerplate as staged text (I5)"; LEDGER #550 | `PASS links_oracle -> "user=ok:search=ok:link=ok"`; `PASS links_main -> "/user/42\|user=/user/42=>42;search=/search/q/cat=>cat;"`; `links_mismatch` refuse `missing field user`; the reproducer `tests/elm-fixtures/links_dup.elm` (no green row at this landing; a green REFUSAL row now — `a record field label must be defined once`) | w231 (c801186, landed 00e9563) + w234's reconcile c9527e5; review w235 NO BLOCKER, one pre-existing finding (#550/#547) |
| S19 | **A hole is filled by search, committed, re-checked**: expression-position `_` fills by bounded type-directed search (depth 3; atom defaults 0/0.0/""/' '; ADT ctors pruned by the refutation rule in a rigid-aware sandbox; tuples/records/λ structural; in-scope values last), the synthesized term is RE-INFERRED (no new typing rule, Lean untouched), and failure is a NAMED error listing the candidates — never a bottom, never a loop (termination path-by-path over the depth bound); v1's four limits (PolyTarget defensive; let-generalized body → `undetermined`; branch-refined GADT index → rigid; no OSIER_SHOW_HOLES); the Djinn comparison (cited to its package page, the tool NOT run) | GATE `hole_synth_adt`/`hole_synth_record`/`hole_synth_fun`/`hole_synth_deep`/`hole_synth_value` (accepts) + `hole_unchecked`/`hole_undetermined`/`hole_rigid`/`hole_toodeep`/`hole_never`/`hole_quote` (11 `hole_*` rows); CODE `Type/Synthesize.elm` (the search); SURVEY the fourth adjacent line (Djinn + valid hole fits) | `PASS hole_synth_adt -> "red"`; `PASS hole_synth_deep -> "0\|0"`; `hole_toodeep` err `cannot synthesize a term of type HoleToodeep.L1 after depth 3 - candidates tried: MkL1/1`; `hole_never` err `… candidates tried: (none)` | w232 (U1, a57a61e) + w236 (U2, fd67a9d) + w240's reconcile 735c7a9, landed 743e703 / d02da7c; review w239 NO BLOCKER, 0 should-fix |
| S20 | **A router as staged text, generated against the checker's own inferred records**: "the router dispatch is generated as text the compiler then typechecks against the checker's own inferred request records" — the route list's params are compared at stage 1 for EQUALITY of names and rendered types against the hole report the checker produced (the `renderType` the diagnostics use, one producer), and every record the dispatch CONSTRUCTS is re-checked at stage 2 against the handler's closed scheme (`unknown name` / `missing field` / unify); BOTH qualifiers (the raw text categories — handler and module names, route labels, path segment literals — each with its stage-1 cross-check OR a fail-able stage-2 door; the generator's OWN five identifiers are fixed literals behind a stage-1 reserved-name guard, measured with and without it); the determinism corollary (the text is a pure function of `(routes, typesJson)` — no clock, no environment, no file read); and the duplicate-label case is now FAIL-ABLE at stage 2 through the landed #550 rule rather than a named limitation as it was for Links | GATE `router_app`/`router_types`/`router_main`/`router_emit_text`/`router_oracle`/`router_det` (accepts) + `router_mismatch`/`router_badparam`/`router_duplabel` (9 `router_*` rows); the generated module pinned at `tests/elm-fixtures/expected/router_emit.module.txt` (1648 B); DOC docs/staging.md §"The route dispatch as staged text (M2)"; LEDGER #550 | `PASS router_main (--stage RouterGen.emit -> RouterMain.main) -> "user 42\|404\|user 42"`; `PASS router_oracle (--stage RouterGen.emit -> RouterOracle.main) -> "user=ok:index=ok:miss=ok:table=ok"`; `router_duplabel` refuse `a record field label must be defined once: `user` is defined twice`; `router_badparam` stops at stage 1 (`… declares no `module <Name>` header …`) and writes NO module; gate `PASS=552 FAIL=0`, MATRIX `552`, TestMain `All 1460 assertions passed.`, corpus 168 artifacts = 168 baseline entries at U3's landing and `BYTE-IDENTICAL (168 artifacts = 168 baseline entries)` at the G10-s4 freeze (the freeze's first cut at `29dc2cc` printed `DIFFERS` with ONE mover, `defuncv.ssa` — the batch check's shared-output race, repaired by `c6d33b2`; the paper's §8 methods note) | w282 = G10-s4 (this row); M2's units w276 (U2, the generator + stage-2 wiring), w279 (U2's reconcile), w280 (U3, the oracle, determinism and the three negatives); landed `1b1d5bb`; **w283 = G10-s4's paper pass**, which folded M1 + M2 + the #550 closure into the paper and re-measured every number at `29dc2cc`; **w292 = G10-s4's fix**, which re-pinned that freeze to `e258d15` after `c6d33b2` repaired the corpus dedupe and re-froze `defuncv.ssa` (the corpus step prints `BYTE-IDENTICAL (168 artifacts = 168 baseline entries)` again) |
| S21 | **A hole the deterministic search REFUSES can be filled by a learned filler without a second typing rule**: the hatch is **Djinn-first** — the model is consulted ONLY from the bounded search's own named refusal (never on a `rigid`/`undetermined`/`poly`/quote shape refusal, which are decided before the search runs), every candidate is parsed back by the vendored `Elm.Parser` and RE-INFERRED + unified with the hole's variable (`recheckTerm`, the same function the search's own term goes through), so a bad proposal can only be REFUSED and **false accepts are zero by construction**; hatch OFF is byte-identical to the pre-M3 compiler; the sampler is seeded per request (`mulberry32 ∘ mix32(OSIER_HOLE_SEED, fnv1a(key))`, top-k by logit with a byte-value tie-break, no `Math.random`, no clock) so two compiles agree byte for byte, and determinism is claimed **same-machine only** (the forward's softmax/RMSNorm are the C library's). BOTH QUALIFIERS: the measured coverage does NOT move on the held-out set (the 22 fixtures are 8 filled by the search and 14 refused; 12 of those 14 refusals are shape refusals the model may not see, and the 2 that do consult it cannot be answered — a 27-byte term against the runner's 16-byte answer budget, and an uninhabited target whose `Never` is a concrete empty ADT, so the search runs and refuses), and the accept path with real weights is exercised only IN-DISTRIBUTION (6/6 probes the model trained on; 0/8 on held-out constructor letters) | GATE rows `m3row`/`m3reject`/`m3det` (U1) and `m3rdet`/`m3k`/`m3seed`/`m3bad`/`m3bench` (U2); SCRIPT `tools/m3-bench.mjs` (both arms); SCRIPT `tools/m3-distill.mjs` (the funnel + the data hash); SCRIPT `tools/m3-train.mjs` (`--gradcheck`, the reproducibility `cmp`); NODE `handoff-m3-u1-result`/`handoff-m3-u2-result`/`handoff-m3-u3-result` | `COVERAGE: Djinn alone 8/22, Djinn + model 8/22` / `djinn-first byte-identity 8/8 filled fixtures identical` / `model fills 0` / `proposals printed 16`; `IN-DISTRIBUTION ACCEPTANCE: 6/6 filled by the trained model` / `SYNTHETIC ACCEPTANCE: 0/8`; `PASS m3_refuse: proposals per K = K=3:3 K=1:1`; `PASS m3_refuse: seed 0 -> [8R&s!m! …] / seed 1 -> [!{8R!;AJ …] (same search prefix)`; `PASS m3bench: params=99483648 dim=768 layers=14 heads=12 blob=99483648B load=97.6ms forward=117.8ms reps=3 (first=135.4ms)`; the distill funnel `candidates 278` → `123 prompts` → `121 pairs by bucket {"synthetic":120,"src":1}`, `dataHash 0cf5738726e5fe2319d7ccb849179038f4f395e46840a233a781c876cdc266d7`; the trainer `params=40960 dim=32 layers=2 ctx=128 … int8Loss=0.0588 greedyExact=20/24 runnerExact@8=21/24 wall=74.0s` and two 30-epoch runs `cmp`-identical at `9ee3eb9525eeeaa28e6bf2dc78cab9bcf283e4bdbcd5688453aa4bcc06847dea`; `gradcheck: worst over all 8.90e-6 (a correct backward is < 1e-4)`; the 100M projection `~54 days for 1e5 pairs` from 166 M MAC/s measured | w301 = M3-U3 (the unit that added this row; landed `8c92057`); w302 = its review (NO BLOCKER — every headline claim re-measured, 1 should-fix and 2 nice-to-haves, all counts, none affecting the result); **w308 = G10-s5**, which folded M3 into §6.9 and §8 and re-measured the tree's counts at `123f0f1` (the benchmark arms in this row are quoted from U3's node, not re-run: they need the trained `.m3bin`, which is not committed) |


**Session key**: w34/w35/w37/w38 = the four stacked Lean staging branches; w64 = H1a; w78 = H4;
w79 = L1; w122 = L1b's worker (`cnc/wt/w122-l1b`, commit 821fb33); main@0b00f20 = L1b's landing pass;
w89 = A7a, w93 = A7b, w99 + w109 = A7c and its reconciliation; w112 = the seed unit; w168 = Q1 (the
record rule mechanized); w175 = L1d U4 (the binder); w181/w184 = the U2 review and its root fix;
w182 = L1d U3 (the typed route); w193 = U3's reconcile; **w199 = G10-s2**, the unit that re-measured
every number in this table at `6981004` and rewrote S4/S10/S10′/S11/S14 and added S15/S16;
w203 = U0 (the F0 fix); w212/w217 = rank-2 U2 and its fix; w220 = U4 (Lean); w221 = U3 (the
examples); w226 = the render-name fix; w231 = links-via-staging; w232/w236 = holesynth U1/U2;
**w243 = G10-s3**, the unit that re-measured every number at `c4ebac6` and added S17/S18/S19;
**w282 = G10-s4**, the unit that added S20 (the router) at `1b1d5bb`; **w301 = M3-U3**, the unit that added S21 (the hole model), landed at `8c92057`; **w308 = G10-s5**, the paper pass that folded M3 into §6.9/§8 and re-measured every number at `123f0f1` — S21 is the one row in this table whose headline is a NEGATIVE result on purpose (the coverage does not move; the falsifiable claim is Djinn-first, zero false accepts and the re-check as the only accept path).

**How to read S8** (the honesty rule, expanded in the ADDENDUM's §A2): the three ratios are one
property measured in three sessions on one host, and the paper prints all three — the spread is the
result. The *direction* of the de Bruijn→label change (41.0 → 39.6) is honest; its cause is
INTERPRETATION (the twin's environment lookup became a name walk), not an isolated measurement.
**A fourth reading, printed apart from the spread:** at `6981004` (post-U3) the instrument answers
`median : staged 6.73 ms (6121..7225)  twin 257.62 ms (251377..264456)` / `ratio : twin/staged =
38.3x` over 7 runs a side. It is NOT a fourth point of the spread: since U3 the twin evaluates a
token it ignores once per bench call (functions 317 → 318), so its side of that ratio moved for a
reason that is not the staging discipline. The paper prints it in §6.7/§8 with exactly that caveat.

---

## 6. Honest limitations (drafted as bullets — this is the paper's §8)

Paper-gap vs future-work is marked; "paper-gap" = must be fixed or explicitly stated before
submission.

- **No general soundness theorem.** T1 (progress) and T2 (preservation) are stated and *argued*,
  not proved — the mechanization covers the row algebra (rewrite, store, escape, update, plus the typing-judgment
  arc: 90 theorems) but not the operational semantics and not a full typing soundness proof or the operational semantics. T1's new obligation
  reduces to T2's SELECT clause; T2's two row clauses are what H1 and the update theorem carry.
  *(paper-gap — the wording IS the fix; do not let a later draft upgrade "argued" to "proved")*
- ~~Rank-2 / higher-rank types are absent~~ — **NOW LANDED IN ARGUMENT POSITION ONLY** (A2; landed
  U2 `691b12c`, U4 `2b1e5d5`, U3 `71f2f36`). State exactly what is there: a nested `type` binder as
  a function's argument domain, CHECKED at the skolem with an escape premise, per-use fres
  instantiation, the unifier never decomposing a polytype; the general handler signature can now be
  stated and both examples run natively. State exactly what is NOT: **no inference** (a rank-2 type
  is never a definition's inferred type — the walls are §5.4's), **no first-class polymorphism** —
  field, result and let-bound polytypes are refused BY NAME, parked as A2b (the two citations that
  move when A2b lands: `rank2_aliasfield` + TestMain.elm:14748's alias check), and **no shadowing**
  inside one annotation. Do not let "rank-2" become "higher-rank": there is no System F here.
  *(the A2b parking is the future work; the refusals are sound and over-refusing)*
- **The let-generalization hole was real, pre-existing, and is fixed** — a `let` alias generalized a
  lambda-bound (even rigid) type variable, so an ill-typed program compiled and ran (the `(a -> a)`
  variant increments a String pointer). Fixed as U0 before the rank-2 checker landed, red-first via
  `letgen_rigid_launder`/`letgen_alias_launder`, at the cost of re-freezing 31 of 167 corpus
  artifacts (14 census-comment-only, 17 mono-clones; no pinned value moved). State it as a
  soundness finding the plan's own wall-measurement surfaced — never as a rank-2 consequence, and
  never as "a bug introduced by this work".
- **Hole synthesis is sound but not complete, and has no notion of intent** — the four v1 limits
  (§6.9), re-checked at the G10-s4 freeze and all four still true: PolyTarget refused defensively
  (`Synthesize.elm:124`/`:152`), a hole in a `let`-generalized body is `undetermined`, a
  branch-refined GADT index refuses as rigid, `OSIER_SHOW_HOLES` unwired (named in the docs, in no
  source file). A hole never leaves a
  bottom, but it can leave `0` where a reader wanted another `0`.
- **The Links licence is exactly the checker's licence, and the duplicate-field hole it leaned on is
  now closed at three seats, with a named remainder** — #550: stage 2 licenses a wrong field NAME
  (fail-ably), and a duplicate field now refuses at the record literal, the pattern and a
  concrete-base insertion with one message (``a record field label must be defined once: `user` is
  defined twice``; rows `dupfield`, `dupinsert`, `links_dup`; the closure cost an accounted
  re-freeze of 2 of the 167 artifacts then in the baseline, `fea3326`). The remainder is #588 and
  must be stated: the record TYPE ANNOTATION seat (`f : { x : Int, x : Int } -> Int` still
  typechecks — the conversion is pure, no error channel) and row-polymorphic insertion
  (`upd r = { r | x <- 9 }` on a free row var compiles and dies at run time), which needs a
  lacks-constraint the checker has no mechanism for. The C3 wall (consumption at literal labels) is
  the other stated boundary of that feature, and the router's generated table is its second instance
  (`router_duplabel` is where C3 and #550 meet).

From the annotation-hole / router arc (G10-s4; the rows are S20 and the paper's §6.9 router block
and §6.10):

- **The annotation hole closes only what the body demands** — M1's four limits, stated rather than
  papered over: the GADT retry tail's close is unexercised by any fixture; the multi-clause case is
  handled but pinned by no fixture, only probed; a rigid LABEL variable in the zonked shape is not
  refused (the guard covers type variables), measured to add no power the explicit annotation lacks;
  and the unit door is narrowed to alias/ctor/port holes. A hole never leaves an open row, but it
  closes over fewer fields when the body demands fewer and a wider caller is refused
  (`missing field extra`) — by design, pinned. Do not let "the hole is inferred" stand: it is closed
  from the demands the body makes, and an undemanded hole is a named refusal.
- **The router is a dispatch generator, not a server** — the deliverable is a pure
  `route : String -> String` plus a label-keyed table; HTTP serving, query parameters, a method
  matrix, body decoding, the tiny-model search (M3) and a second Tea example are NOT built. Do not
  claim the generated text is trusted: it is re-parsed and re-typechecked at stage 2, and the driver
  is TWO invocations because the same-invocation `import M1Types` is refused (measured). Do not
  claim cross-machine determinism: `router_det` pins two runs on one host.
- ~~No exhaustiveness or refutation checking~~ — **NOW IMPLEMENTED** (commit 36b93d0). A missing
  POSSIBLE arm is a COMPILE error; an IMPOSSIBLE arm is refuted under the branch equations. This
  **answers** the external thread's wall rather than missing it. Caveats to state: refutation fires
  only where the index is CONCRETE or BINDER-RIGID (a bare flexible index must not be concretised —
  that was the over-refutation bug); GADT-ness is classified per-file, so a hypothetical
  CROSS-MODULE GADT index would degrade to the old flexible behaviour (safe, via the too-general
  police and the refutation guard); and a pre-existing unsignatured-nested false positive remains.
- **The escape check is sound but over-approximate** — *proved*, not hedged
  (`h2b_overapproximation`): the check rejects some legitimate returns. *(paper-gap: state as a
  theorem-backed completeness limitation)*
- **The duplicate-label case is coarse** — *proved* (`h2b_domain_exactness`: exact for fresh
  labels, coarse for duplicates): a rebuild with fewer duplicate occurrences than the equation
  body is a false reject, pinned by `rowgadt_dup_fewer` with a do-not-weaken comment. *(paper-gap:
  state; never "fix" by weakening the check)*
- **Per-file kinding** — ADT generic kinds are collected per file, so a cross-file bare row
  parameter can kind as `KType` (a soundness-relevant approximation, unexercised by the corpus and
  fixtures). *(paper-gap: state as [U]; future work to fix)*
- **The trusted-body residue is a dynamic-representation problem, not a refinement one** — the
  interpreter's holdout is a dynamic cast (`a ~ List a`) at the VM boundary; the remaining
  trusted bodies decompose into kinds of lie of which only two classes are type-system-addressable.
  *(paper-gap: keep this framed as a *finding*; it bounds the effect story honestly)*
- **Fragment Q is checkable, not inferable** — signatureless native row-GADT code with a
  result-mentioning refinement is rejected; the signature is not optional there. *(paper-gap:
  state with the L3 table)*
- **Surface gaps** — no type-level strings; record literals closed (an open row can only be
  *named*); `{ | ρ }` bare-open does not parse; the update base must be a local variable.
  *(paper-gap: one list; all completeness [S])*
- **The two-pass retry is an implementation artifact** — the declarative rule is
  declaration-directed; the retry accepts a subset (e.g. a case under a `let` fails spuriously).
  *(paper-gap: state; soundness-neutral)*
- **Evaluation is self-corpus + designed fixtures** — no comparative user study, no external
  codebase; the adversarial hunt was one pass (two counterexamples; absence of more is evidence,
  not proof). *(paper-gap: say so; future work: the FSM example is the first external datum — G4)*

**The staging arc's limits** (contribution 6; the same list §5b's rows are scoped by — this is what
§8 must state about the staging half):

- **The flagship's walls, as they stand after the wave: ONE stands, TWO were compiler walls the
  work then removed.** Each is recorded as a D-item; the one that stands is not patched:
  - **D2 — `There` cannot be CONSTRUCTED against a concrete row.** `Var (Label "y") (There
    (Label "x") Here)` over `{ x : Int, y : Int }` errs `err type error at 16:22: cannot unify a
    with {a:b| c}` (the second wall already on record: `label-variables.md` §1 pa4/§11.4). The
    constructor's *definition* is fine — `There (Label "k") h` over a parameter witness typechecks —
    so it is construction, not the label term. **The demo therefore builds both witnesses with
    `Here`**: a record row is unordered, so `Here`'s `{ l : t | rho }` splits at whichever field the
    label names. `There` stays declared; no program constructs one.
  - **D3 — a `Let` over an extended row was a KIND MISMATCH — FIXED (D3b).** `Let : Label k ->
    Expr env Int -> Expr ({ k : Int | env }) a -> Expr env a` DECLARED clean while constructing one
    erred `err type error at 21:5: cannot unify a with a (kind mismatch: a row variable vs a value
    type variable)` (and the prefix spelling `{ env | k : Int }` failed the same way), because one
    ADT parameter carried two kinds across its own constructors. The repair is at the DECLARATION:
    `ctorScheme` pre-binds every ADT generic at the kind its own declaration gives it, so a
    parameter that is a row tail in one constructor is `KRow` in all of them; a flexible row
    variable then binds to a record in BOTH operand orders (the mirrored `unifyGeneral` arm). GATE
    `d3row` — a nested extended-row `Let` under a GADT evaluator — now type-checks AND runs → `15`;
    TestMain pins the accepted program, the tightening (`bad : Expr Int Int = Lit 7` now `err …
    cannot unify a with Int`) and the cross-module case. The DSL still has **no `Let`** (the
    program set was not changed), so the shadowing case stays out of the corpus — a completeness
    loss, not a soundness one; the controls that still refuse do so for their own reasons
    (`D3ctl` → `missing field k`; `K3` → the kind mismatch, because its file's ADT declares no
    row-tail use at all).
  - **D4 — `getField` behind a generic environment was REFUSED — FIXED and MECHANIZED (D4b + Q1).**
    `eval … getField lbl env` was refused both generically (`type env a. … -> env -> a`) and over a
    rigid row: `type variable a is rigid (from the signature) and cannot be unified with {l:a| b}`.
    The repair is the use-site RECORD discharge (R-APP-RECORD-DISCH): the one-way re-check with the
    equation's body FROZEN, mechanized as `HasType.appRecordDisch` with the freeze as its `Unifies`
    premise and `appRecordDisch_freeze_necessary` showing the freeze is load-bearing. GATE
    `labelenvget` compiles AND runs → `"52"` (two different labels over one record); the six
    refusals stay by name (`labelenv_noeq`/`_absorb`/`_leak`/`_wildcard`/`_twolabels`/`_krow`).
    The twin STILL reads a variable by its **name** (`labelName lbl` + an association list) — the
    same name the residual carries, and `labelName` works at RUN time, not only on the staged lane
    (MEASURED) — but that is now a REPRESENTATION choice (its environment is a list of name/value
    bindings, not a record), not a checker wall. *(paper-gap: state WHERE THE CLAIM IS MADE — the
    environment's typing is row-indexed, its runtime form is name-keyed; and state the residue: the
    freeze's marks are permanent for the branch's remainder, and `useDischarge`'s one-level
    recursion on a second rigid variable has no Lean image)*
- **`Label Int` is accepted as a phantom signature**, and a user type `Label` reached only through
  `import X exposing (..)` does not shadow the builtin (the M3 wildcard-import limitation). Both are
  documented residual limits (`label-variables.md` §12), both soundness-neutral. *(paper-gap: one
  sentence)*
- **The selfhost lane can compute floats but not print them** — printing a float SIGSEGVs, because
  the recursion is in the printer (`String.fromFloat` → `Rt.floatText` → `Rt.fShortest` → the arm),
  so stage-1 generators run on the **node** lane and the native driver twin (H4b) is not built. The
  flagship is unaffected (its generator is String-valued), but the paper must not imply the staged
  path is self-hosted. *(paper-gap: state as the interpreter's remaining limit)*
- **The interpreter lane's remaining B-items are future work**, and each is named so a referee can
  check the list: B4/B5 (unit patterns — every `Platform`-shaped program dies at `config.init ()`),
  B9 (two fixture divergences: `arraybasic` 20919 vs 20799; `dictstress` 1533355 vs 1533354), B10
  (the interpreter's i64 division is 32-bit, so `String.fromInt` corrupts beyond ~10 digits), and
  `compare` on mixed Int/Float tags. **B6 (the tuple Int shift) and B8 (cons-chain equality) are
  FIXED** and gated. The flagship avoids all of the open ones by carrying records and Ints.
  *(paper-gap: one list; the soundness claim does not rest on the lane's fidelity beyond the corpus
  the gate pins)*
- **The timing spread is single-host and single-shape** — 41.0× (de Bruijn, N=7), 39.6× (label
  witness, N=9) and 40.8× (label witness, N=7, on merged main). Print all three as a spread; the
  *direction* of the de Bruijn→label change is honest, its cause is INTERPRETATION (the twin's
  lookup became a name walk) and was not isolated. One workload (a balanced 511-node tree, 2000
  calls, `benchSum` 512,256,000 unchanged across both versions, so it is like-for-like). The .ssa
  half is runtime-dominated (~2.1 MB of each artifact is the Mid runtime), so **unrolling is not a
  code-size optimisation** — a specialized residual is O(program size) while an interpreter is O(DSL
  size). *(paper-gap: state; `tools/osier-staged-interp.sh` is the re-runnable instrument)*
- **The fixed point is measured on an older tree.** `--verify`'s green 63,884,936 B byte-identical
  result is from main @ 816078f; A7c and L1b moved the selfhost sources afterwards and the check has
  **not** been re-run (a ~58 min checkpoint instrument, ledger #352 — the next checkpoint is queued).
  The artifact note must cite the commit it was measured on. *(paper-gap: re-run before the paper
  freeze; this is the one limit that is a to-do, not a statement)*
- **The `--stage` hook's unpinned branches** (stated so a referee's spot-check does not over-read
  S7): `.mid` sources in either stage are unexercised; the stage-1 onError refusal and the
  generator-exit-non-zero branch are implemented and were measured in development but no gate row
  pins them; `OSIER_STAGE_DIR`'s default (`<out.ssa>.stage`) is unexercised; determinism is pinned
  within one host/session (two runs, `cmp`), not across machines. *(paper-gap: state in the artifact
  note, not in the paper's prose)*
- **The staging surface is v1, and its two halves are at different stages of v1.** The TYPED
  route's `Code ctx τ` IS a checker type former (H2, built: Q-REF, Q-BIND, `render`,
  `codeOfInt`), and its quote boundary implements the calculus's ambient-store rule; the RAW
  route's `Staging.quote` is still `type alias Code = String` (the alias survives in
  `core-libs/Staging.elm` for the desugar target), and the discipline at ITS stage boundary is
  re-parse + re-typecheck of the emitted text. H3's AST-building pair translation
  (`CodeExpr` at the surface) is not built either. That is why the
  paper claims the *calculus* soundness (S1–S5) and the *implementation's* re-check separately, and
  never conflates them. *(paper-gap: state as the gap between §4's calculus and §6's surface)*
- **The surface's v1 syntax limits** (H1a, unchanged): quotes do not nest; `>.` and `.~` cannot
  appear literally in template text; a splice's closing `.` must not be followed by a lower-case
  letter; one generated module per invocation. *(paper-gap: one sentence; all completeness)*

---

## 7. Figures and tables

REQUIRED (the paper fails without them):

- **F1 — the motivating program** (`Has`/`select`/`setX`): from `rowgadt_select.elm`/`rowgadt_setx.elm`
  verbatim. §1.
- **F2 — syntax + kinds + judgment** (`Γ; Δ; R`). §2. Source: calculus §1-2.2.
- **F3 — the typing rules** (the rule list of §2 above; ~1.5 pp, the paper's largest figure).
  Source: calculus §2.3-2.9.
- **F4 — the branch-result decision procedure** (seven steps, domain-based: unify → tail-escape →
  rebuild → Tier-T → existential → refined-target escape → historical error). §3. Source: calculus
  §2.7 + CODE ✎ Infer.elm:1498-1625.
- **F5 — the counterexample pair** (let-laundering; wildcard sibling leak), verbatim excerpts of
  21 and 17 lines, with
  pre-fix behaviour and post-fix error. §6. Source: fixtures `rowgadt_escape_launder`/`_wildcard`.
- **F6 — the L3 principality table** (3 rows: witness / native / plain). §5.
- **T1 — the fixture matrix**: all 32 rowgadt fixtures, expected vs measured (clean or the exact
  error string). The evaluation's spine. Source: `run-elm-gate.sh:309-450` ✎ + fixture files.

OPTIONAL (cut in the order listed if over budget):

- **T2 — the trusted-body decomposition** (kinds of lie). §6. *Depends on G3.*
- **T3 — the Lean theorem inventory** mapped to paper claims (or an artifact appendix). §4.
- **F7 — the λρG⁻ negative-result program** (merge into F1's discussion if space binds). §3.
- **F8 — the feature-pair map** (the 26-work table, compressed to the ~12 load-bearing rows). §7.
- **F9 — the effect-interpreter excerpt** (the `Task` declaration + the `TaskExec` holdout). §6
  or §1.
- **Appendix A — full fixture list with expected/measured outcomes** (artifact-referenced).

---

## 8. The evaluation story

### FIRM now (evidence that survives a referee's spot-check on the committed tree)

- **Gate**: PASS=152 FAIL=0, re-run on the current tree ✎. Includes all 32 `rowgadt_*` fixtures (6 `compile_clean`, 20 `compile_error`, 6 `run`).
- **90 Lean theorems**, `lake build` exit 0, zero output, zero `sorry` — re-run ✎. Build command
  is part of the artifact (`lake build` / `lake env lean <file>` from `lean/`; bare `lean` fails
  on the two importing files — the oracle gotcha is documented in memory and must be in the
  artifact README).
- **The counterexamples found-and-fixed**: two unsound accepts, fixed, pinned by gate-registered
  fixtures; the fixes verified against six must-still-error probes and six must-stay-clean
  fixtures (orchestrator-verified, memory `33c2f4bc`); the false reject fixed by the domain rule
  with no soundness regression (verified on the same battery).
- **Proof/implementation/probe agreement** on the escape boundary in three independent places
  (Lean `h2b_domain_exactness`; the rebuild arm's exact-match acceptance; the duplicate probes).
- **The compiler's own effect interpreter carries per-ctor result types in source**
  (`Runtime.elm:24-44` ✎), and `runTask`'s trusted comment states the precise remaining reason
  (`Builtins.elm:365-391` ✎).
- **The staging flagship, re-runnable** (G15 + L1d; §5b S1–S16): a GADT DSL specialized at compile
  time through the driver hook, staged on TWO routes — staged and generic executions answer the same
  pinned line, two runs of each emit byte-identical residual text, the raw route's variable names
  are the row labels (`answer5 x y = (x + y)`, a gate row) and the typed route's residual is
  lambda-shaped with its own pin (`answer5 = (\x -> (\y -> (x + y)))`, 2,479 B) tied to the raw
  text by an oracle over all six programs, the staged artifact carries zero DSL symbols, and the
  run-time ratio is ~40× (three sessions, one host). Instruments: `tools/osier-staged-interp.sh`
  (sizes, census, timing), the gate rows named in §5b, and the Lean staging stack (`lake build` in
  `lean/`).

### MISSING (and what it costs the paper if not closed)

- **A durable corpus baseline + re-run protocol.** Byte-identity was measured against
  `/tmp/rowgadt-base` (volatile) by the orchestrator at every step; the paper needs one clean
  re-measurement on the paper-frozen commit with the numbers written into the artifact appendix.
  **G2.**
- ~~**An independent re-count of the interpreter branches.**~~ **G5 DONE** — `tools/osier-recount-runTask.sh`
  re-counts by bisection under the `type x a.` binder and reproduces 16 of 20 (four branches
  fail: `TaskExec`, `TaskNow`, `TaskQuit`, `TaskStat`), re-run ✎ 2026-10-07 on `af271da`. A
  referee can check this one line against the artifact.
- **The volatile probes behind C18 (trusted-body decomposition) and parts of C19/C24.** If §6
  keeps the decomposition claim, `probeA*` and the `compare` retirement error must be re-homed
  as fixtures/examples. **G3.**
- **A second real program.** Everything beyond this one program is either a designed fixture or the
  compiler's own internals. The discuss.ocaml.org FSM/reducer pattern is the motivating
  application practitioners already report — encoding it in Osier (it checks: strong §1 datum;
  it fails: the failure is a datum about which operation it needs) is the single best use of a
  spare week. **G4.**
- **A missing negative result**: there is no adversarial battery against the *domain-based* rule
  specifically (the e1–e7 battery targeted the duplicate arm; the six-probe verification targeted
  the drop/rebuild split). A fresh adversarial pass (tail-reaches-head through two zonk steps)
  would strengthen the "sufficiency is empirical" sentence. **G13, optional.**
- Not missing, and do not add: benchmarks/perf numbers. The retry fires only on the failure
  path; any perf claim would be new, thin, and off-thesis. [I] Omit.

### If there were one more week (priority order)

1. **G4** the FSM example (external motivating datum; answers objection O3 with a program).
2. ~~**G2+G5** the durable re-measurement script + the interpreter-branch recount~~ **both done**:
   `tools/osier-numbers.sh` + `tools/osier-recount-runTask.sh` make every number in the paper
   reproducible from the artifact.
3. **G3** re-home `probeA*`, `hlist2`, `gNeg_letcase`, the dup battery.
4. **G13** the fresh adversarial battery against the domain rule.

---

## 9. What is not proved, and what a referee will attack

Not proved (the complete list — §4/§8 state each):

1. **T1 progress, T2 preservation** — argued only. The mechanization is of the row algebra.
2. **The λρG⁻ unsoundness theorem** (the negative result) — stated with a measured mechanism,
   not proved.
3. **Sufficiency of the discipline over all programs** — empirical (corpus + fixtures + hunt),
   explicitly not a claim.
4. **The typing-judge correspondence** — the implementation approximates the declarative rules
   in the listed [U]/[S] places; the two [U] items are per-file kinding and the (now closed)
   escape approximation's exactness boundary.
5. **H1 in the implementation** — the mechanized H1 is about the row-rewrite relation; the
   implementation's discharge needs only the weak form (one zonk commutes with the outer
   substitution). The full-form vs implementation-weak-form relationship is argued.
6. **No completeness claim** for the retry path (case-under-let fails spuriously — probed, in
   /tmp, G3 if cited).

Referee attacks, strongest first, each with the pre-empted answer:

- **O3 (strongest): "The program class is narrow and the paper is self-referential — the only
  non-toy evidence is your own compiler."** Pre-empt: (a) the OCaml maintainer record and the
  FSM threads are *external* evidence practitioners hit this boundary today, and octachron's
  recommended workaround (one row variable per field) is a manual membership-witness encoding —
  the idiom our calculus formalizes is one practitioners already reach for; (b) the effect
  interpreter is 20 constructors of real code, and the machinery retired its type lies on 16 of
  its 20 branches — the residue is one dynamic cast plus three bounded failures; (c) the paper's
  claim is a *boundary characterization* — which operations
  survive — not "use this language"; (d) build G4, and let the FSM example close the loop. Do
  not hide the objection: state it in §1 and answer it in §6.
- **O1: "No soundness theorem — this is an engineering report."** Pre-empt: the necessity
  direction is a theorem-shaped negative result with a measured mechanism; the *load-bearing*
  obligations of T2's row clauses are exactly what is mechanized (H1 commutation, the domain
  rule, the update theorem); and the adversarial hunt means the H2 statement was validated
  against the implementation *before* being mechanized — the two counterexamples are theorems
  too (`H2b_no_quantify_refined_tail`, `H2b_wildcard_leak_shape`). The honest scope sentence in
  §1 costs one sentence; hiding it costs the paper.
- **O2: "The calculus is a rationalization of the implementation."** Pre-empt: the calculus was
  drafted *from* the measured artefact and the build refuted three of its own earlier claims
  (blanket escape; the composition hypothesis R1; the principality sides) — that history is the
  paper's credibility, told in §4/§6; and the [U]/[S] list is published, not buried.
- **O4: "OutsideIn/stratified/wobbly already solve local equations; you instantiated a known
  frame."** Pre-empt: yes — HMG(X) is the frame and nobody walked through it with rows; the
  row-specific content is *not* free from the frame: scoped-label duplicates (H1's hard case)
  and the domain rule (Tier-R's reason) do not exist in the generic settings. Cite the frame as
  the parent, claim the instantiation + the two row obligations.
- **O5: "Rémy/CORELINKS already answer 'which operations are typable'."** Pre-empt: they answer
  it by *quantifying* (presence flags, lacks predicates) — abstraction, the opposite direction
  from branch-local *assumption*; the refinement-relative answer is absent, and the survey's
  would-be-breakers table is the evidence. Never claim presence polymorphism as new.
- **O6: "Wand already lost principality in records."** Pre-empt: same casualty, different
  trigger (concatenation vs refinement-with-mentioning-result); state the contrast explicitly —
  it is on the banned-conflation list.
- **O7: "Duplicate labels are exotic."** Pre-empt: scoped labels are Leijen's design and Koka's
  effect rows inherit them; the duplicate case is where H1 bites and where the domain rule is
  provably coarse — the hard case is the contribution, and its false reject is *pinned* with a
  do-not-weaken comment.
- **O8: "The evaluation is a self-corpus."** Pre-empt: byte-identity is the *non-regression*
  evidence, not a benchmark claim; the accept/reject evidence is the designed fixture matrix
  (T1); and G4 adds the external program. Say "we do not claim user-facing benefit; we claim a
  characterized boundary".

---

## 10. Before-submission gap list (ordered; this is what the next units execute)

| # | Item | Why | Cost | Type |
|---|---|---|---|---|
| G1 | Verify the ICFP 2027 CfP when it posts: page limit (assume 25pp ACM Small from 2026), deadline (25 Feb 2027), double-blind policy, artifact track dates | Calibrates the budget; the 2027 numbers are not yet posted | 1 h (web check at write time) | check |
| G2 | Durable re-measurement: freeze the corpus baseline *inside the repo* (or tag it), write one script that runs gate + batch + corpus diff + `lake build` and prints every number the paper cites; run on the paper-frozen commit; record outputs in the artifact appendix | C16 is currently measured against a volatile `/tmp` baseline; referees (and artifact evaluation) must be able to reproduce | 0.5–1 day | tooling + measure |
| G3 | Re-home the volatile probes whose claims the paper uses: `probeA/probeA2/probeA_neg` (C18, the typed-representation experiment), `hlist2` (C19, plain-signature rejection), `gNeg_letcase` (C24, retry completeness), the dup battery `e1–e7` (C12) — as registered fixtures or an `examples/` dir. **Do not add framing comments to existing fixtures** (the `l3ii` lesson: a comment shifted the error line and broke byte-identity) | C12/C18/C19/C24 currently rest partly on `/tmp` | 1 day | fixtures |
| G4 | Build the FSM/reducer example (discuss.ocaml.org t/13718 pattern) in Osier, probe-first in `/tmp`, then register as an example: row-typed state + a witness GADT for the transition relation | The strongest answer to O3; the missing external program | 1–2 days | example |
| G5 | ~~Independently re-count the interpreter branches on the committed tree~~ **DONE**: `tools/osier-recount-runTask.sh` re-counts by bisection under the `type x a.` binder — **16 of 20** check honestly; four fail: `TaskExec` (existential cast), `TaskNow` (number-literal FlexConflict), `TaskQuit` (deliberate generalization), `TaskStat` (closed-record discharge) | C17 re-measured ✎ 2026-10-07 on `af271da`: VERDICT count reproduced (16/20) | done | measure |
| G6 | Update the stale metatheory wording in the two docs so the drafting units cannot inherit it: calculus §5.3 (H1 now mechanized incl. duplicates; probes exist), §5.4/§8.2 (H2 is the domain rule; both counterexamples mechanized; `escapeViaTail` superseded by `dropIntroduced`/`rebuildMatches`), row-gadt.md §7.3 (the same). **Doc edits only; no code; no fixture edits** | The paper's metatheory must be written from the current state | 0.5–1 day | docs |
| G7 | Try once more to retrieve Chen & Erwig POPL'16 (choice types) via a non-ACM route; cite only if read, else leave uncited (survey §5.2) | An unread citation is a liability | 1 h | lit |
| G8 | Check whether OCaml's 2012 objects/poly-variants+GADT restriction is still current (manual/issue tracker); if unverifiable, keep "restricted in its first implementation" (the defensible wording, survey §5.4) | One sentence in §1/§7 depends on it | 2–4 h | lit |
| G9 | Decide T1/T2 presentation: (a) argued + the reduction note (ICFP frame — recommended); (b) invest 2–4 weeks in a pencil T2 sketch with the two row clauses carried by H1 + the update theorem (OOPSLA-R2 scale). Do NOT attempt full mechanization pre-submission | The venue calibration depends on this decision | 1 h decision; (b) 2–4 weeks | decision |
| G10 | Drafting (the writing units, in order): §1+§2 (design is settled) → §6 (most material exists) → §3+§4 (from the calculus doc + Lean) → §5 → §7 (from the survey) → §8 → abstract last. Run the reviewer preset on the full draft; then a strategist pass on the contribution list and abstract | The paper itself | 2–3 weeks of units | write |
| G11 | ~~Artifact packaging: repo + the G2 verification script + fixture matrix + `lean/` build instructions (note the bare-`lean` gotcha: `lake build` from `lean/`) + the artifact note (the three Lean files are one Lake project, one definition of the row algebra)~~ **DONE**: `docs/artifact/README.md` (prerequisites, the tiers, the `lake` gotcha, the claims it does not verify, the two stale spine rows it reports rather than hides) + `tools/artifact-check.sh` (PASS/FAIL/STALE/SKIP per claim, one `--only` gate run, `--list`/`--check-list` for the generated `docs/artifact/claims.md`); the stray `ARTIFACT.md` is the historical tag note and now points at it | ICFP artifact evaluation; also makes the referee's spot-check trivial | 1 day | packaging |
| G12 | Figures: F1 (verbatim from fixtures), F2/F3 (from the calculus doc), F4 (from the code comments), F5 (counterexamples), F6 (L3 table), T1 (fixture matrix) | The paper's figures are all derivative of existing material | 1–2 days | write |
| G13 | *(optional)* A fresh adversarial battery against the domain-based escape rule (two-step tail-to-head chains through zonk; `dropIntroduced`'s pre/post scoping) | Strengthens the empirical-sufficiency sentence; the hunt found two accepts in the *previous* rule, so this rule deserves its own pass | 0.5 day (pro-coder probe unit) | probe |
| G14 | Line-number refresh pass: re-verify every `file:line` citation in the draft against the paper-frozen commit hash (cite the hash in the artifact note). The ✎-meta seats (from the meta node's addendum) predate the domain fix; the ✎ seats are current as of `0207dd2` | Line drift is a documented failure mode on this project | 0.5 day (fold into G10) | verify |

Execution order: G6 → G2 → G5 → G3 → G4 (probe units first while the tree is stable) → G7/G8 in
parallel → G10 (drafting, with G1/G14 folded in) → G11/G12 → G13 if time.

---

## Appendix A: do-not-publish constraints (hard; both lists merged)

From row-gadt.md §9 (:469-520):

- Escape as a **blanket rejection** (it is two-tier; the blanket version refuses the canonical
  evaluator).
- "**Witnesses lack principal types**" — the measurement is the opposite (§5's inversion).
- The **pre-binder P-probe error strings** as current behaviour (option B changed them; cite the
  binder'd fixtures for rigid-row facts).
- "**The surface has no closed empty row**" — `{}` exists and works.
- "**OCaml forbade** the combination" unqualified — use the idiom-with-failure-modes account.
- The **old `rowgadt_escape` error string** (the fixture was reshaped to the tail-escape wording).
- "**Presence polymorphism is new**" (CORELINKS; Castagna & Peyrot).
- "**No prior work says which row operations are safe**" without "under refinement".
- "**Rows and GADTs are never combined**" unqualified.
- Any claim that our rows have **distinct labels** (scoped duplicates are legal and are H1's source;
  CORELINKS's are distinct — the contrast is the reverse).

From osier-related-work.md §6 (:627-667):

- "**Insertion is untypable in row systems**" / R-UPD-INS as a discovery (Rémy types it
  unconditionally) — the trade framing only.
- "**Record update is nominal-only in prior work**".
- "**Wand's concatenation is the only prior loss of principality in records**" (do not conflate).
- "**No one has considered record operations under local assumptions**" — the accurate form: no
  published *instantiation* of the generic local-assumption frameworks targets a row/record theory.
- "**GADT inference frameworks cannot state the problem**" without naming the framework
  (OutsideIn(X) cannot; HMG(X) has not been instantiated).
- "**The 2025-26 state of the art ignores principality**" (omnidirectional inference exists).
- Using Rémy's Π\* presence variables to claim he "almost had" refinement (they are quantified,
  not assumed — abstraction is the opposite direction).

From the staging arc (G15; the reasons are in the ADDENDUM's §A3, the rows in §5b):

- "**Label variables are new / no one has label polymorphism**" — Gaster & Jones 1996 §6.2 has a
  `lab` kind, a `Label l` constant and the priority claim.
- "**A label kind plus plain unification is enough**" for a label variable in a row — no unique
  unifier (Leijen 2004 §3.2); Osier's head commit is sound, not complete, and order-dependent.
- "**GHC/PureScript show it is cheap**" — both resolve with a solver (`HasField` "given special
  treatment by the constraint solver"; PureScript's `Cons` "automatically solved").
- "**`Here : Has l t { l : t | rho }` is Osier's invention**" — G&J's selection type with the `#`
  premise dropped.
- "**A label variable can be projected through**" — unified, not projected through, without the
  label as a term.
- "**First ever**" of the staging composition — write "no work above": the survey's staging block
  (11 primaries) has zero row-polymorphism mentions and its one GADT encounter is the prohibition.
- "**The gensym problem is solved**" — it has no analogue in this calculus; MetaOCaml is untouched.
- "**Environment classifiers**" as the mechanism — retired (generated ill-scoped code).
- "**Code as a new type-system node**" — ppx_stage's pair translation; no new node.
- "**Textual determinism is standard**" — an ADDED obligation; no primary states it.
- "**The runtime indexes records by label**" — a record is an association list keyed by label
  *strings*, so `getField` matches a string and a label variable is a string at run time: the type
  index and the runtime key are not the same object. (This ban's old reason — "D4 refuses
  `getField` behind a generic environment" — is GONE: D4b accepts it, `labelenvget` → `52`. What
  remains true is the twin's own name-keyed environment, a representation choice.)
- "**The interpreter lane is faithful on the selfhost lane**" — it computes floats but cannot print
  them; stage-1 generators run on the node lane.

From the rank-2 / links / holes arc (G10-s3; the rows are S17–S19, the paper's sections §5.4 and
§6.8–6.9):

- "**Rank-2 / higher-rank types are supported**" without the position and the direction — argument
  position ONLY, CHECKED and never inferred, no first-class polymorphism (A2b parked), no shadowing
  inside one annotation. Never "higher-rank": no System F, no impredicativity, and a flex variable
  is never bound to a polytype.
- "**The checker refuses <position> by name**" for the *unparenthesized* record-field spelling
  `{ f : type a. a -> a }` — that one is a PARSE error (`expected `(``); the named refusal is
  measured on the parenthesized spelling. Cite the spelling you measured.
- "**Rank-2 fixed a soundness bug**" — the let-generalization hole (F0) was PRE-EXISTING, found
  while measuring rank-2's walls, and fixed as its own unit (U0) BEFORE the checker landed.
- "**A hole finds the term you meant**" — it finds *a* term; soundness is ordinary checking
  soundness and intent is not modelled (the `0` where a reader wanted another `0`).
- "**Djinn loops / returns bottoms**" — unmeasured here (the tool was not run). The claim is about
  where the obligation stops: Djinn's co-domain is Haskell (no totality obligation in its own
  description); Osier COMMITS the term and re-infers it, so a failure is a named refusal with the
  candidates attached. Cite the package page, not a remembered paper: there is no peer-reviewed
  Djinn paper to cite.
- "**The Links field name is licensed by the binder**" — it is NOT: a computed name cannot enter a
  typed quote at all. Its licence is the label tie + a FAIL-ABLE stage-2 re-check (`missing field
  user`). The duplicate-field case is no longer a named limitation: a duplicate field now refuses at
  three seats (the literal, the pattern, a concrete-base insertion) and the staging reproducer
  `links_dup` is a green refusal row; what remains is the #588 remainder (the record type-annotation
  seat and row-polymorphic insertion), and it must be stated as a remainder, never as "closed".

Also, from the memory chain (not in the doc lists but enforced): the duplicate-fewer false reject
surfaces to the user as `CannotUnify: 'cannot unify a with {x:Int| a}'` — do not repeat the
corrected-in-memory "infinite type via shared-tail side condition" parenthetical.

## Appendix B: source-material map (what feeds which section)

| Paper § | Primary source | Secondary |
|---|---|---|
| §1 | row-gadt.md §1-§3; osier-related-work.md §3, quote bank | fixtures (select/setx/het); Runtime.elm |
| §2 | row-gadt-calculus.md §1-§2 | meta node's rule seats (✎-meta) |
| §3 | row-gadt-calculus.md §2.4-2.7, §6, §7 | lean/Update.lean; SURVEY §2 (Rémy) |
| §4 | lean/*.lean (theorem statements); row-gadt-calculus.md §4-§5 (status paragraphs REWRITTEN per §0); §4.1's record rule = row-gadt-calculus.md §2.4's "The Lean rule" (`HasType.appRecordDisch`, the SPLIT, the RESIDUE) | meta node B; handoff-q1-lean-result |
| §5 | fixtures l3i/l3ii/l3iii/hget; row-gadt.md §5, §7.4 | meta node principality |
| §6 | row-gadt.md §6; calculus §8; memory (hunt, domain fix); §6.7 = this plan's §5b (S1–S16), `docs/staging.md`, `examples/research/staged-interp/README.md`; §6.8 = S17, `examples/research/rank2-handler/README.md`; §6.9 = S18/S19 + the router half of S20, `docs/staging.md` §Links and §M2, `examples/research/links-staging/README.md`, `examples/research/router-staging/README.md`, the survey's fourth adjacent line (§1/§2); §6.10 = S20's other half (M1's annotation hole), `docs/staging.md` §M1 | gate + corpus scripts; `tools/osier-staged-interp.sh` |
| §5.4 | S17 + the assertion fixtures (the survey's rank-2 rows are NOT used here — no retrieved work measures a row×rank-2 cell) | `tools/osier-numbers.sh`'s gate count; the probes in S17's verbatim cell |
| §7 | osier-related-work.md (whole) | quote bank URLs → bibliography |
| §8 | this plan's §6 | calculus §8.4-8.7 |

## Appendix C: verification protocol for the drafting units

1. Every number in the draft must come from the G2 script's output on the paper-frozen commit
   (gate count, corpus diff, Lean build + theorem count). No number from memory or from this plan
   without a re-run — this plan's own ✎ numbers were re-measured 2026-10-05 and will drift.
2. Every `file:line` citation: re-grep at drafting time (G14); cite the commit hash in the
   artifact note.
3. Every fixture citation: confirm the fixture is still registered in the gate and the gate
   still passes; **never edit a fixture's comments** to improve framing (byte-identity outranks
   comments).
4. Every quote: verbatim from the survey's quote bank (the survey programmatically verified 22
   needles; re-verify URLs render before camera-ready, survey §5.5).
5. Every Lean citation: by theorem name (stable across the refactor; the unique-name set was
   verified byte-identical, memory `0bca1da8`), not by file:line alone.
6. The abstract is re-checked against §5's table at every revision; the honest scope sentence
   ("we do not prove general soundness") is the last thing deleted only if T1/T2 actually get
   proved — which, per G9(a), they will not pre-submission.


---

## ADDENDUM (2026-11-23, post-G14; **REVISED 2026-11-25, post-L1b**): the staging arc — the contribution in final form

**Provenance.** Written 2026-11-23, before L1, L1b, A7a/A7b/A7c and the seed fixed point existed; its
flagship paragraph therefore said the demo "MUST land and be measured before the claim is drafted".
It has landed twice and been measured three times, so the placeholder sentences are corrected **in
place** (§A6 says which, and why), and the deliverables now live where the paper needs them:

| deliverable | where |
|---|---|
| the contribution paragraph, as it stands in §3's list | **§3, item 6** |
| the claim → evidence table (verbatim numbers, the session each was measured in) | **§5b, rows S1–S14** |
| the consolidated do-not-claim list | **Appendix A, third block** (the reasons: §A3 below) |
| the honest limits the paper must state | **§6, "the staging arc's limits"** |
| the reproduce commands | **§A5 below** |

Nothing in this revision is a new claim. Every number is quoted from a gate row, a `tools/` script's
output, a memory node or a ledger row, and every single-session measurement says so. Where the
record carries two versions of a number (the de Bruijn and label-witness timings), **both are
printed** — §A2's rule.

### A1. The contribution text: its licence, sentence by sentence

The text is **§3's item 6 — do not fork it**. What licenses each part of it:

1. "the pair MetaOCaml *prohibits* inside code templates" → the lit pass's verbatim quote
   (Kiselyov, SCP 250 (2026) 103397, fn. 26: "rejects GADTs within code templates"), already in the
   survey's staging block; the calculus half is **S1** (the prohibition mechanized as an
   *unconditional* counterexample — no unification premises).
2. "a code template is a store boundary of R-CASE's kind, checked at the ambient store" → **S2**
   (`no_ill_scoped_code`, `clean_mode_has_no_escapes`, `clean_code_splices_under_refinement`).
3. "the residual-typing theorem names `Relocates` and proves it necessary" → **S3**
   (`residual_sound` + `relocation_fails_for_the_branch_store`; `complete_staging_sound` is the
   unconditional half, and `naive_residual_unsound` is the negative one mode over on the same term).
4. "`CodeExpr : Ty -> Type` with a total residual, determinism as a corollary on
   `[propext, Quot.sound]` only" → **S4**, **S5**.
5. "no work above", the G&J/Leijen scoping and "no solver" → Appendix A's staging block and §A3;
   the survey's staging corpus (11 primaries) has **zero** row-polymorphism mentions and its one
   GADT encounter is the prohibition.
6. "the flagship … byte-identical … ~40× … zero DSL symbols" → **S8–S11**; the spread is §A2's rule.
7. "label-typed staged variables … `answer5 x y = (x + y)` … the runtime is name-keyed, not
   label-indexed" → **S10**, **S10′** (the typed route's own pin and the oracle), **S12**, and §6's
   D4 bullet (now a fixed wall: the name-keyed twin is a representation choice).
8. "every free identifier of a typed residual is bound by a residual lambda of the same name" →
   **S15** (the calculus's `clam_hygienic`) and **S16** (the surface's binder rows, and the
   result-site freeze that makes the context index faithful).

**Cut order if the page budget binds** (cut from the bottom): the .ssa size numbers (S11) first —
S11's *zero-symbol census* carries the same point without the bytes; then the seed fixed point (S13),
which is an implementation datum, not a claim; then the interp-lane B-items (§6) down to one sentence.
Do **not** cut S1 (the prohibition), S3 (residual soundness), S10 (the pinned residual text), S10′
(the typed pin and its oracle — the half that makes the binder claim measured) or §A2's
spread rule: those are what makes the contribution a soundness claim rather than a demo.

### A2. The evidence: how to present it (the honesty rules)

- **The three-session spread IS the result, not noise.** 41.0× (de Bruijn, w79, N=7: staged median
  8.75 ms vs twin 358.59 ms), 39.6× (label witness, w122, N=9: 6.43 ms vs 254.87 ms) and 40.8× (the
  same demo re-measured on merged main, N=7: 6.36 ms vs 259.07 ms). Print all three and write
  "~40× across three sessions on one host"; never print one as *the* number. Both sides ran faster
  in the later sessions, so host load differs; the *direction* of the de Bruijn→label change (down
  1.4×) is honest, and its cause (the twin's lookup became a name walk) is **INTERPRETATION** — it
  was not isolated by measurement.
- **Timing is not a gate assertion.** The gate pins behaviour, determinism and the residual text;
  `tools/osier-staged-interp.sh` prints the sizes, the symbol census and the timing and is
  re-runnable, but a machine's timing is not a pass/fail property and the paper must not present it
  as one.
- **Single-session numbers are labelled.** Every gate count in §5b is one session's run and the
  session is named. The `PASS=302 FAIL=0` at L1b is the worker's run on its branch tree, cited at
  landing because main's delta under the branch was inert — MEASURED by the landing pass:
  `git diff 2764e11..963c15b -- osier-compiler tests` = NO CHANGES. The fixed point (S13) is one
  session on 816078f and has **not** been re-run since A7c/L1b moved the selfhost sources.
- **A gate row outranks a node.** Cite the row name and its expected text; cite the node for the
  session and the raw ranges. Cite a theorem by name (stable across refactors), not by file:line
  alone — §5b gives both.
- **The axiom audit** (`[propext, Quot.sound]` on `residual_text_deterministic`) is quoted from the
  w38 session's `#print axioms`; **this drafting unit did not re-run Lean**. Re-run it at the paper
  freeze (one `lake build` plus `#print axioms` on the Emit theorems).

### A3. The do-not-claims: the reasons behind the ban list

The ban list is **Appendix A's third block**. The five load-bearing reasons:

1. **G&J 1996 §6.2 had first-class labels FIRST** — a new kind `lab`, a type constant `Label l`, the
   selection type `(·l) :: (r # l) ⇒ Rec { l : τ | r } → Label l → τ`, and the priority claim
   itself. So "label variables are new" is false. `Here : Has l t { l : t | rho }` is that selection
   type with the `#` premise dropped — write it as "the shape the literature types with a predicate
   and Osier's checker refuses", never as Osier's invention.
2. **A label kind plus plain unification is NOT enough for a label variable in a row** — Leijen 2004
   §3.2: `f r l m = r.l + r.m` "is not typeable in a naïve extension", and "there is not always a
   unique unifier between rows in the presence of polymorphic labels". Osier adopts an explicit
   head-commit discipline: sound, not complete, order-dependent — and it also *rejects* a unifiable
   program (the closed one-field case). Say "not principal"; never "solved".
3. **GHC and PureScript resolve with a SOLVER** — `HasField` is "given special treatment by the
   constraint solver", with the variable-label-over-a-fielded-type instance **prohibited**;
   PureScript's `Cons` is "automatically solved". The surface is copyable, the mechanism is not.
   Osier's contribution is the GADT-unified witness with **no solver**: `Label "x"`'s index *is* the
   literal, tied by construction — Osier's answer to `KnownSymbol`/`ValueOf` without resolution.
4. **"Unified, not projected through"** — a label variable can be unified but not selected through
   without the label as a term (a `type … .` prefix makes a skolem label). The implementation's
   version of the same limit is **D4**: `getField` behind a generic environment is refused, so the
   flagship's *runtime* lookup is by name, not by label. This must be said where the claim is made
   (§3 item 6 does).
5. **The MetaOCaml gensym problem has no calculus analogue** — residualization is name-free, so
   `residual_text_deterministic` needs no freshness premise and textual determinism is a corollary
   *here*. That is not a fix for MetaOCaml's non-deterministic fresh names and the paper must not
   imply it is; textual determinism is also an obligation no primary states (this work **adds** it).

Plus the wording guards already in force: "no work above", never "first ever"; environment
classifiers retired; `Code` as an ADT needs ppx_stage's pair translation (no new type-system node);
and Appendix A's first block still bans "rows and GADTs are never combined" unqualified.

### A4. The honest limits

They are **§6's "staging arc's limits" bullets**: D2 (no `There` against a concrete row — the one
wall that still stands), D3 and D4 (both FIXED: D3b's declaration-level kinding, D4b+Q1's record
discharge — D4 keeps a residue, and its runtime-lookup consequence is stated in §3's item 6 where
the claim is made), the typed route's lambda-shaped residual and unchecked binder ORDER, `Label Int`
and the M3 wildcard import, the selfhost lane's float printer, the interp lane's remaining B-items,
the single-host single-shape spread, the `--stage` hook's unpinned branches, the v1 surface (the
raw route's `Code = String`, H3 not built), and the v1 syntax limits. The one limit that is a
**to-do rather than a statement**: the fixed point's commit (re-run `--verify` before the freeze).

### A5. Reproduce commands

Every command below is the instrument a §5b row cites. Run from the repo root unless a line says
otherwise; `ulimit -n 16384` first on a busy host.

**Per claim, not per script:** `tools/artifact-check.sh` runs each §5/§5b row's own instrument and
prints PASS/FAIL/STALE/SKIP per claim (`--fast`/`--all` select the cost tier; the claim → command
table is `docs/artifact/claims.md`). The 58-minute `--verify` and the full gate are named there
and not run, and the rows whose evidence is not in the tree are named as SKIP with the reason.

```sh
# ---- prerequisites: a fresh worktree has neither compiler.js nor a qbe binary ----
ELM_HOME=/tmp/elmhome tools/elm-make-expanded.sh make osier-compiler src/Main.elm compiler.js
make -C vendor/qbe -j8

# ---- S8, S11: the economic half (prints .ssa sizes, the symbol census, and the timing) ----
tools/osier-staged-interp.sh                        # 7 runs a side (the default)
OSIER_STAGED_RUNS=9 tools/osier-staged-interp.sh    # the N=9 reading quoted in S8

# ---- S9, S10: the flagship's own compile, by hand — the RAW route (from osier-compiler/) ----
( cd osier-compiler && QBE_ENTRY=StagedMain.main node run.js --stage StagedGen.emit \
    core-libs/Staging.elm \
    ../examples/research/staged-interp/StagedDsl.elm \
    ../examples/research/staged-interp/StagedPrograms.elm \
    ../examples/research/staged-interp/StagedGen.elm \
    -- ../examples/research/staged-interp/StagedMain.elm /tmp/staged.ssa )
#   the staging dir (OSIER_STAGE_DIR, default <out.ssa>.stage) now holds StagedEmit.elm;
#   cmp it against tests/elm-fixtures/expected/stagedinterp.module.txt (2,466 B) — that is S10's row.

# ---- S10′: the same six programs through TYPED quotes (the lambda-shaped pin) ----
( cd osier-compiler && QBE_ENTRY=StagedTypedMain.main node run.js --stage StagedTypedGen.emit \
    core-libs/Staging.elm \
    ../examples/research/staged-interp/StagedDsl.elm \
    ../examples/research/staged-interp/StagedPrograms.elm \
    ../examples/research/staged-interp/StagedTypedGen.elm \
    -- ../examples/research/staged-interp/StagedTypedMain.elm /tmp/stagedtyped.ssa )
#   the staging dir now holds StagedTypedEmit.elm;
#   cmp it against tests/elm-fixtures/expected/stagedtyped.module.txt (2,479 B) — S10′'s pin, and
#   answer5 = (\x -> (\y -> (x + y))) is its line 24 (the raw pin's line 24 is `answer5 x y = (x + y)`).
#   The two routes' agreement is the ORACLE, a native gate row of its own (it compiles
#   StagedTypedOracle.elm through the same driver, then qbe + cc, and prints one line):
#     PASS stagedtyped_oracle (native StagedTypedOracle.main ) -> "p1=ok:p2=ok:pb=ok:p3=ok:p4=ok:p5=ok:bench=ok"

# ---- S6, S7, S9, S10, S10′, S12, S14, S15, S16: the gate rows, by the names they print ----
ulimit -n 16384 && tests/elm-fixtures/run-elm-gate.sh    # ~7 min idle; --serial runs rows one at a time
#   staging surface : stagegen stageemit stagewords stagenoq stageopen stagensp
#   the hook        : stagehook_main (x4) stagehook_bad stagehook_nomod
#   the raw flagship: stagedinterp_main (x4: staged / twin / determinism / residual text)
#   the typed one   : stagedtyped_main (x3: value / pin / determinism) stagedtyped_oracle
#                     stagedtyped_open
#   the binder      : typedquote_binder_ok typedquote_ref_merge typedquote_binder_alias
#                     typedquote_binder_branch typedquote_openrender typedquote_binder_open
#                     typedquote_binder_dup typedquote_binder_wronglabel typedquote_binder_escape
#                     typedquote_binder_badname
#   label variables : labelget labelname rowgadt_fsm rowgadt_lvar rowgadt_lvar_refuse
#                     labelrefuse labeluser_type labeluser_ctor
#   the record rule : labelenvget labelenv_noeq labelenv_absorb labelenv_leak labelenv_wildcard
#                     labelenv_twolabels labelenv_krow labelenv_quote d3row

# ---- S17: rank-2 by hand — the trout-shaped handler and the flagship's own positive ----
#   qbe-mk.sh is the gate's own pipeline (node run.js -> vendor/qbe/qbe -> cc) and prints the binary's
#   path; the binary is run with the MODULE-QUALIFIED entry as its argument. Both lines below were run
#   at c4ebac6 and answered the gate rows' lines verbatim.
tools/qbe/qbe-mk.sh examples/research/rank2-handler/Handler.elm Handler.main /tmp/r2h \
  && /tmp/r2h/Handler Handler.main
#   -> "/sum=(1 + 2)=>3;/greet=(<hi> ++ <!>)=>hi!;"          (gate row rank2_handler)
#   the flagship's rank-2 positive, as the gate compiles it (one source GROUP, five files):
tools/qbe/qbe-mk.sh osier-compiler/core-libs/Staging.elm \
    examples/research/staged-interp/StagedDsl.elm examples/research/staged-interp/StagedPrograms.elm \
    examples/research/staged-interp/StagedTypedGen.elm examples/research/staged-interp/StagedRank2.elm \
    StagedRank2.main /tmp/r2f && /tmp/r2f/StagedRank2 StagedRank2.main
#   -> "(1 + 2)|(if (1 < 2) then 10 else 20)|((1 + 2) < 4)|(\x -> (x + 3))"   (rank2_flagship)

# ---- S18: the Links record as generated text (the `--stage` hook) ----
( cd osier-compiler && QBE_ENTRY=LinksMain.main node run.js --stage LinksGen.emit \
    core-libs/Staging.elm \
    ../examples/research/links-staging/LinksDsl.elm \
    ../examples/research/links-staging/LinksGen.elm \
    -- ../examples/research/links-staging/LinksMain.elm /tmp/links.ssa )
#   the staging dir now holds LinksEmit.elm; cmp it against
#   tests/elm-fixtures/expected/links_emit.module.txt (674 B) — that is S18's pin (links_emit_text).

# ---- S19: a hole, by hand (the search, then a failure) ----
#   the positive, exactly as the gate builds it (run at c4ebac6; printed "red"):
tools/qbe/qbe-mk.sh tests/elm-fixtures/hole_synth_adt.elm HoleSynthAdt.main /tmp/hole \
  && /tmp/hole/hole_synth_adt HoleSynthAdt.main
#   -> "red"                                                 (gate row hole_synth_adt)
#   a FAILURE is visible without building: the checker writes its diagnostic INTO the .ssa argument,
#   so head -c 200 the output file of a refused compile (measured shape, at 5:36 on a rank-1 probe):
#   ( cd osier-compiler && QBE_ENTRY=X.main node run.js /tmp/x.elm /tmp/x.ssa ) ; head -c 200 /tmp/x.ssa
#   -> err type error at L:C: cannot synthesize a term …    (hole_rigid/hole_undetermined/hole_toodeep)

# ---- S20 / §6.10: the annotation hole by hand, and the router end to end ----
#   the gate rows this block reproduces: m1_handler m1_multifield m1_nested
#   m1_undetermined m1_rigid m1_nonrow m1_twohole m1_conflicting m1_extra_field
#   m1_unchecked m1_stage router_app router_types router_main router_emit_text
#   router_oracle router_det router_mismatch router_badparam router_duplabel
#
#   the hole closes over the body's demands and the handler RUNS (run at 29dc2cc):
tools/qbe/qbe-mk.sh tests/elm-fixtures/m1_handler.elm M1Handler.main /tmp/m1h \
  && /tmp/m1h/m1_handler M1Handler.main
#   -> "x"                                                  (gate row m1_handler)
#
#   the router driver is TWO invocations (a same-invocation `import M1Types` is refused, measured).
#   Invocation 1, the report — the flag ON writes <out>.ssa.types.json AND the stage dir's module:
( cd osier-compiler && OSIER_TYPES_OUT=1 QBE_ENTRY=App.main OSIER_STAGE_DIR=/tmp/router-stage \
    node run.js --stage StageHookGen.emit core-libs/Staging.elm \
      ../tests/elm-fixtures/stagehook_gen.elm \
      -- ../examples/research/router-staging/Routes.elm \
         ../examples/research/router-staging/App.elm /tmp/router.ssa )
cat /tmp/router.ssa.types.json    # the report: one entry, name App.handleUser, range [42,14], type {id:Int} — the HOLE's record, pretty-printed and byte-pinned
cat /tmp/router-stage/M1Types.elm # the same text as `typesJson : String`
#   both artifacts are byte-pinned by the router_types row.
#
#   Invocation 2, the generator — flag OFF, its own stage dir, the report as a gen source:
( cd osier-compiler && QBE_ENTRY=RouterMain.main OSIER_STAGE_DIR=/tmp/router-stage2 \
    node run.js --stage RouterGen.emit core-libs/Staging.elm \
      /tmp/router-stage/M1Types.elm \
      ../examples/research/router-staging/Routes.elm \
      ../examples/research/router-staging/RouterGen.elm \
      -- ../examples/research/router-staging/Routes.elm \
         ../examples/research/router-staging/App.elm \
         ../examples/research/router-staging/RouterMain.elm /tmp/router2.ssa )
vendor/qbe/qbe /tmp/router2.ssa > /tmp/router2.s && cc /tmp/router2.s -o /tmp/router2.bin -lc
/tmp/router2.bin RouterMain.main
#   -> "user 42|404|user 42"                                (gate row router_main)
#   and the generated module is /tmp/router-stage2/RouterEmit.elm — cmp it against
#   tests/elm-fixtures/expected/router_emit.module.txt (1,648 B) — that is router_emit_text.

# ---- S21: the hole model's hatch — a fill, an extended refusal, a determinism pair ----
#   the gate rows this block reproduces: m3row hole_toodeep, m3reject m3_refuse, m3det
#   hole_toodeep, m3rdet hole_toodeep, m3k m3_refuse, m3seed m3_refuse, m3bad m3_refuse, m3bench.
#   The fill, the refusal, the determinism pair and the K pair were RUN at 123f0f1 from a build
#   inside a worktree (the cwd rule, §8's methods note); the distiller/trainer/bench trio at the
#   end was NOT re-run by this unit and its output is quoted from handoff-m3-u3-result.
#   OSIER_HOLE_MODEL is a LOCAL PATH — the stub's fixed table (U1) or a `.m3bin`
#   (U2); nothing reaches the network, and with the variable UNSET the compiler is byte-identical
#   to the pre-M3 one (that is the corpus step below and the whole gate).
#
#   THE FILL: `hole_toodeep`'s hole is FOUR constructors deep, past the search's D=3 bound, so the
#   bounded search refuses it every time; the model answers the request key, the re-check accepts
#   the candidate, and the program RUNS:
OSIER_HOLE_MODEL=$PWD/tools/m3-stub.mjs tools/qbe/qbe-mk.sh tests/elm-fixtures/hole_toodeep.elm \
  HoleToodeep.main /tmp/m3fill && /tmp/m3fill/hole_toodeep HoleToodeep.main
#   -> "0"                                                     (gate row m3row hole_toodeep)
#
#   THE EXTENDED REFUSAL needs no build at all — a refused group's diagnostic IS its artifact:
( cd osier-compiler && OSIER_HOLE_MODEL=$PWD/../tools/m3-stub.mjs QBE_ENTRY=M3Refuse.main \
    node run.js ../tests/elm-fixtures/m3_refuse.elm /tmp/m3refuse.ssa ) ; cat /tmp/m3refuse.ssa
#   -> err type error at 45:5: cannot synthesize a term of type M3Refuse.L1 after depth 3 -
#      candidates tried: MkL1/1 + model: 0                     (gate row m3reject m3_refuse)
#   the stub answers this hole with `0`, an Int at a non-Int target: a candidate spliced WITHOUT
#   the re-check would compile the program, and one silently dropped would leave the pre-M3 text.
#
#   THE REAL RUNNER, determinism: no trained artifact is needed or committed — a deterministic
#   random-weight model from `--init` exercises the whole answer path, and two compiles of one
#   fixture must share ONE sha256:
node tools/m3-runner.mjs --init /tmp/m3model.m3bin --params 65536 --seed 7
for i in 1 2; do OSIER_HOLE_MODEL=/tmp/m3model.m3bin tools/qbe/qbe-mk.sh \
  tests/elm-fixtures/hole_toodeep.elm HoleToodeep.main /tmp/m3det$i >/dev/null; done
sha256sum /tmp/m3det1/hole_toodeep.ssa /tmp/m3det2/hole_toodeep.ssa
#   -> one hash for both, ba9a1675…: the artifact is the EXTENDED REFUSAL (an untrained model's
#      candidate does not type), so what these lines pin is byte-identity of the whole path —
#      loader, blob sha256 check, int8 forward, seeded sampler, parse-back, re-check
#      (gate row m3rdet hole_toodeep).  K and the seed move the PROPOSALS, never the refusal's
#      search prefix; the sampler's alphabet excludes `,`, so every `, ` in the tail is a
#      separator and the count is exact:
( cd osier-compiler && for k in 3 1; do OSIER_HOLE_K=$k OSIER_HOLE_MODEL=/tmp/m3model.m3bin \
    QBE_ENTRY=M3Refuse.main node run.js ../tests/elm-fixtures/m3_refuse.elm /tmp/m3k$k.ssa; done )
#   -> K=3: 3 proposals, K=1: 1 proposal                       (gate row m3k m3_refuse)
#
#   THE BENCHMARK (the 8/22 = 8/22 table) needs the DISTILLER'S output, which is NOT in the tree
#   (pairs.jsonl, the probes and any trained `.m3bin` are /tmp artifacts; `*.m3bin` is gitignored).
#   A clean checkout therefore reproduces the ROWS above and the funnel below, not the table's
#   two model-dependent arms — the paper says exactly that:
node tools/m3-distill.mjs --out /tmp/m3d --synthetic 120
node tools/m3-train.mjs --pairs /tmp/m3d/pairs.jsonl --out /tmp/m3.m3bin --dim 32 --layers 2 \
  --ctx 128 --epochs 30 --batch 8 --seed 0
node tools/m3-bench.mjs --model /tmp/m3.m3bin --k 8 --seed 0 --distilled /tmp/m3d --distilled-count 6
#   -> COVERAGE: Djinn alone 8/22, Djinn + model 8/22 ; FALSE ACCEPTS 0 ; djinn-first byte-identity
#      8/8 filled fixtures identical ; model fills 0 ; proposals printed 16 ;
#      IN-DISTRIBUTION ACCEPTANCE: 6/6 filled by the trained model ; SYNTHETIC ACCEPTANCE: 0/8

# ---- S14: the non-regression invariant ----
tools/osier-corpus-ssa.sh          # BYTE-IDENTICAL: 168 artifacts = 168 baseline entries at the G10-s4 freeze
                                   # (the dedupe key was repaired at c6d33b2 and defuncv.ssa re-frozen
                                   #  to 102c0bdb; the race the first cut measured at 29dc2cc is ledger #653, paper §8)
( cd osier-compiler && node test-run.js )        # "All 1460 assertions passed."

# ---- S13: the self-host fixed point — a CHECKPOINT instrument (~58 min), never a gate ----
tools/qbe-bootstrap.sh --verify    # three stdout lines; exit 0 iff emit OK AND fixpoint EXACT

# ---- S1-S5: the metatheory (bare `lean` fails on the importing files — use lake) ----
( cd lean && lake build )
```

### A6. The pre-L1 sentences, corrected in place

- ~~"THE FLAGSHIP EXAMPLE (prerequisite TODOS L1 — **MUST land and be measured before drafting the
  claim**): a staged interpreter over a GADT DSL with a ROW-INDEXED environment — label-typed staged
  variables instead of de Bruijn … residualized through the --interpret lane …"~~ — **DONE, twice.**
  L1 (the de Bruijn witness, landed `d934f6d`: 41.0×, 0 DSL symbols, .ssa −2.75%) and L1b (the label
  witness, landed `0b00f20`: 39.6×/40.8×, the residual text pinned byte-for-byte). The row-indexed
  environment is realized as the **type-level** row witness plus label terms; its runtime form is a
  name-keyed association list (D4).
- ~~"label-typed staged variables instead of de Bruijn (hygiene falls out; §9.7 makes the residual
  text deterministic)"~~ — true as built, with one scoping the paper must keep: the name comes from
  the label term, so it is a function of the *program* (not of the generator's position), and two
  variables cannot collide because their labels differ; the *lookup* is by name.
- The old claim-row 6 ("the in-Elm Mid interpreter … runs stage-1 generators ~30 ms against ~2.4 s
  emit+qbe+cc; the staging spike measured the loop on three lanes") — a **dated implementation
  datum** from the interpreter unit (w41), not the flagship's numbers. Kept as the loop-cost datum;
  for the paper the numbers are S8–S11.
- ~~"L1's economic oracle is the honesty device — the specialization must measurably pay, else it is
  decoration."~~ — **it paid**: ~40× at run time with the interpreter machinery gone. The .ssa half is
  small and runtime-dominated, and the paper says so (§A2, §6); the oracle stays in the paper as the
  instrument that would have refuted the claim.
- The old claim-rows 1–5 (the Lean spine) are unchanged in substance and now carry their theorem
  names, their axiom audit and their sessions as **§5b S1–S5** — cite those, not this section.
