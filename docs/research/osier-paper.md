# Rows under Refinement: Branch-Local GADT Equations for Extensible Records

*Draft, compiled section by section. Target venue: ICFP full paper, 25 pp ACM Small excluding
bibliography. Companion material: the calculus specification
(`docs/research/row-gadt-calculus.md`, λρG), the mechanization (`lean/`, one Lake project),
the reference implementation (`osier-compiler/src/Type/`), the fixture matrix
(`tests/elm-fixtures/run-elm-gate.sh`), the reproducibility chain (`tools/osier-numbers.sh`,
which reprints every number this paper cites), and the survey
(`docs/research/osier-related-work.md`, which is the bibliography's source).*

**Number freeze (2026-11-27, the G10-s5 unit — the M3 / hole-model refresh).** The paper-frozen
hash is **`123f0f1`**. Every count this draft prints was re-measured on it by
`tools/osier-numbers.sh`, in one run from a build inside a worktree (the build's working directory is
load-bearing for the emit — the methods note in Section 8 says what that means), and the verbatim
output is on the project's `handoff-g10s5-result` record node — gate `PASS=597 FAIL=0`; `TestMain`
`All 1502 assertions passed.`; `lake build` exit 0 with zero output, **224** Lean theorems over **3**
axiom parameters, zero `sorry`/`admit`; the runTask recount reproduced at 16 of 20; the corpus step
`BYTE-IDENTICAL (170 artifacts = 170 baseline entries)`. This unit is a docs-and-comments pass: its
commit sits on `123f0f1` and moves no source, so the numbers are identical on it, and it re-froze
nothing. The corpus line was the *previous* freeze's one moving figure, and that move was a *tool*
repair, not compiler drift; at `29dc2cc` the step reported `DIFFERS (168 artifacts vs 168 baseline
entries)` with exactly one mover, `defuncv.ssa`: twelve gate rows register that one output name, the
batch script's dedupe keyed on the whole plan line (which holds no space), so every registration was
its own key and twelve compiles raced on one output path — the artifact was whichever of them wrote
last. The committed baseline then held `Defuncv.rawCap`'s emit (`8a345a4b…`), the run at that hash
produced `Defuncv.multiCap`'s (`a48bd88e…`), and a serial compile of each of the twelve entries
answers twelve distinct hashes (ledger #653; the frozen evidence is on `handoff-g10s4-result`). The
same landing range carries `c6d33b2`, which keys the dedupe on the name field
(`tools/osier-corpus-ssa.sh:84`, `-F'|'`, so the first registration wins), re-pins that one entry to
`102c0bdb…` — the `main` entry's emit — and verified two consecutive `--freeze` runs byte-identical.
At this freeze the step is green on its first run and no artifact moved under it. The theorem count is
the chain's own (`rg -c '^\s*theorem\b'`, which also matches theorems declared inside `mutual` blocks
and four doc-comment sentences that begin with the word); a raw column-0 `^(theorem|lemma)` count
answers **209**, of which one is a doc-comment line at `Preserve.lean:35` beginning with the word
`lemmas`, so the declaration count is **208** — the previous note printed 208 and this note says which
line it is. Both figures are printed here so that a referee's own count matches one of them, and the
paper quotes 224 throughout — the chain's figure, so that the paper and the reproducibility script
cannot drift. Four artifacts of the chain itself are recorded so its output is not misread: its hash
line prints `osier-numbers @ no-git`, because a shell `git` is refused in this environment and the
script cannot read `HEAD` (the hash above comes from the git tool); its `lean axioms` step counts four
*lines* because a doc-comment sentence at `TypingStore.lean:611` begins with the word — the axioms are
three (`Unifies`, `Captures`, `unifies_field_projection`); its `seed status` line reads `none`, which
is correct for a fresh checkout since the seed became a release-time artifact; and its `TestMain` line
is whatever the suite printed last, not a guaranteed summary — the runner exits without draining a
piped stdout, so the chain's line can be a `PASS` row (it was at the previous freeze, whose count came
from a direct `node test-run.js`) or the suite's own summary (it was the summary at this freeze, so the
`All 1502 assertions passed.` above is the runner's last line, not a transcription).

**What moved since the previous freeze, and what did not.** The counts moved from the post-router /
annotation-hole freeze at `e258d15` (552 · 168 · 1460 · 224) to (597 · 170 · 1502 · 224). The Lean
figure did **not** move, again: `git diff e258d15..123f0f1 -- lean/` is empty, which is itself the
check that the hole-model arc added no typing rule (the model proposes a TERM, and the ordinary
re-check types it — Section 6.9's M3 block says why in the checker's terms). The other three moved by
the units between the two hashes: the hole-model arc (M3: U1 the hatch and the two-phase driver, U2
the real runner, U3 the offline distiller/trainer/benchmark and the docs), the affine arc's two rules
(the per-cell and the cons-spine relink), and units this paper does not cite. By the registry the
growth is +10 M3 rows (`m3row`, three `m3reject`, `m3det`, `m3rdet`, `m3k`, `m3seed`, `m3bad`,
`m3bench`), +13 `affinev` and +9 `affince`; the remaining 13 of the 45 new rows belong to units this
paper does not cite, and that figure is by subtraction (597 − 552 − 32), not by reading each row's
commit. The corpus grew by two artifacts (`affinev.ssa`, `affince.ssa`, both NEW) and two existing
artifacts moved (`appendres.ssa`, `strunit.ssa` — the affine arc's cons-spine relink); those changes
were re-frozen by the affine units' own landing commits, and this docs unit re-froze nothing. What
this unit adds is *content*: Section 6.9's M3 block (S21) with the honest benchmark table, the
runner's measured cost, the retracted distillation premise and the GPU-deferred plan; Section 8's M3
bullet; the S21 row in the plan with its reproduce block; and the w302 review's count and byte fixes —
`tools/m3-bench.mjs`'s header (12 shape refusals / 2 bounded-search refusals, 27 bytes),
`docs/staging.md` at two sites, and the gate's M3 preamble at
`tests/elm-fixtures/run-elm-gate.sh:2620`. The counts the previous freeze printed are superseded by
this note only where they appear as *claims about the tree*; its method statements (the theorem
count's figures, the axiom artifact, the no-git artifact, the `TestMain`-line artifact) stand and are
repeated here. Every `file:line` citation in the sections this unit touched was re-grepped at
`123f0f1`, and the two cites the previous pass corrected have MOVED with the M3 landing: the
record-bodied discharge consumer (`case Uni.dischargeRecord …`) is `Type/Infer.elm:668`, not the
`:626` the last note printed, and `useDischarge`'s call for a type equation is still `:659`.
`tools/osier-corpus-ssa.sh:84` and `TypingStore.lean:611` are unchanged. No other stale cite is known
in the touched sections.

---

## Abstract

Row polymorphism and GADTs make opposite demands on the same variable: unification solves an
equation globally; GADT refinement keeps it branch-local. No published type system refines a row
variable by a branch-local GADT equation; the one widely used language that ships both documents
the interaction as "not well specified" and restricted its first GADT implementation. We present
λρG, a calculus of branch-local row refinement: a scoped equation store *captures*, rather than
solves, the equations a match puts on rigid variables, and a two-tier result rule, **directed by
the kind of the equation**, lets a *type* equation coerce at a branch result while a *row*
equation never escapes — its discharge would move the row's domain out of the branch. The
discipline yields an operation-level answer: selection is licensed exactly by the heads of the
branch's equations; scoped-label update is domain-preserving, hence sound by construction;
insertion, the shape-changing dual, is rejected — a deliberate position on Rémy's extension dial,
not a discovery. A measured principality boundary carries an inversion: the witness encoding
*infers* where the native refinement is *checkable, not inferable*. On that discipline we build
the composition the staging literature prohibits: a code template is a store boundary checked at
the ambient store, so a quoted payload cannot carry a branch-local equation out of its branch; the
code datatype has a total residual, emission determinism is a corollary, and every free identifier
of a typed residual is bound by a residual lambda of the same name — a checked property, not an
invariant by fiat: the code type's context index carries it (`clam_hygienic`, §6.7), and the one
place the index could lie (a branch-result rebuild against a captured record body) is itself a
checked rule. On that surface a staged
interpreter over a GADT DSL with label-typed staged variables answers byte-identical output to its
generic twin — staged both as emitted text and through typed quotes — carries zero of the
interpreter's symbols in the emitted artifact, and the raw route runs ~40×
faster (39.6×, 40.8×, 41.0× across three sessions on one host; the typed route's timing is
unmeasured). An Elm-family checker
implements it: the pre-existing corpus compiles byte-identically against a committed manifest (170 of
its 170 artifacts at this freeze; the movers the affine arc's landings recorded are named in the
number freeze note, and the one artifact whose hash an earlier run saw move was a race in the batch
check, repaired at `c6d33b2` — Section 8), 597
regression checks pass, and an external state machine translated from an OCaml thread now has its
impossible match arms refuted at compile time. An adversarial hunt across three passes found five
unsound accepts — two in the first escape check, two in the shipping checks, one in the coercion
surface — all fixed and pinned by gate fixtures, the two escape-check accepts additionally
mechanized as theorems, the last closed by a class-level repair of the equation lifecycle; and
the compiler's own effect
interpreter checks 16 of 20 branches honestly, the four holdouts named and decomposed by kind of
lie. Two hundred and twenty-four Lean theorems (three explicit axioms) mechanize the row-rewrite
commutation under
duplicate labels — one of them corrects our own specification — the escape domain rule, the
update theorem, and the typing judgment's row-specific obligations (the store discipline, the
use-site record discharge and record-operation preservation), with the unifier abstracted as a
parameter; 126 further theorems
carry the staging arc (the prohibition as a counterexample, the store-boundary discipline, the
residual's soundness and its named necessity premise, the total residual, the label binder's
hygiene, and textual
determinism). We do not prove
general soundness: progress and preservation are argued.

---

## 1 Introduction

Extensible records with row polymorphism and GADTs with local type refinement are each well
understood. Row polymorphism [Rémy 1994; Gaster & Jones 1996; Leijen 2005] gives records open
types — `{ n : Int | ρ }` is a record with an `n` field and an arbitrary tail ρ — and unification
over row variables preserves principal types. GADTs give pattern matches that *refine* type
variables branch-locally: matching `IntLit : Expr Int` inside `eval : Expr a → a` learns
`a ≐ Int` for that branch alone. The two mechanisms make opposite demands on the same object.
Row unification wants a type variable to be *solvable*: an equation such as
`ρ ≐ { x : Int | ρ' }` is written back into a single global substitution. GADT refinement wants an
equation to be *local*: two branches of one match may learn conflicting facts about one variable,
so no global substitution can hold them both. Every GADT-inference framework resolves this by
making refined variables rigid — untouchable by the solver [Vytiniotis et al. 2011; Pottier &
Régis-Gianas 2006] — and every row system resolves it by never putting a row variable under an
equation at all. The interaction is genuinely unoccupied: no published type system refines a
*row variable* by a branch-local GADT equation, and no published system therefore says which
record operations remain typable when such an equation is active.

The gap is documented, not merely empty. OCaml ships all three features — GADTs, row-polymorphic
objects and polymorphic variants, and the locally abstract type prefix `type a.` — and its
maintainers describe the interaction precisely. OCaml's first GADT implementation *restricted*
the combination outright: "we had to restrict the use of object types and polymorphic variants in
combination with GADTs, to prevent local equations from breaking the invariant that the same row
variable may only appear in two record types that are equal" [Garrigue & Rémy 2012]. Its
residue is still felt as an undocumented idiom with empirical failure modes: "the interaction
of row variables and GADTs is not well specified. Thus it is common to hit hard to understand
behaviour, and nothing is guaranteed beyond the fact that the currently implemented interaction is
safe" [octachron, OCaml maintainer, Jan 2024]. Pattern matching on a polymorphic variant blocks
refinement entirely ("GADT equations cannot narrow a polymorphic variant constraint"
[octachron 2024]; ocaml/ocaml #5724 records an earlier, stronger 4.00-era restriction — no type
propagation in any match containing a poly-variant pattern — lifted in 4.01 [Garrigue, rev 13221;
4.01 Changes]), and the recommended workaround restructures the program so that no single row
variable is ever refined: model each field as its own one-field object type,
which is a manual membership-witness encoding. Practitioners reach for witness encodings by
necessity. The one system that met the interaction treated the conflict as unsoundness and
legislated around it; the dominant GADT-inference framework cannot even state it — OutsideIn(X)'s
type grammar `τ ::= tv | Int | Bool | [τ] | T τ` has no record type, no row variable, and no
presence [Vytiniotis et al. 2011].

**The contrast this paper turns on: where GADT inference decides solvability by *scope* — a
touchable/untouchable variable set — λρG decides discharge by the *kind* of the equation.** A type
equation coerces at a branch result; a row equation never escapes, because it carries a *domain*
that OutsideIn(X)'s type grammar has no room for.

### 1.1 The motivating example

The smallest program that needs all three features — rows, GADT refinement, and locally abstract
types — is a type-indexed row-membership witness (Figure 1). `Has l t ρ` is a GADT proving that
the row ρ carries a field `l : t`; `select` reads that field through the witness; `setx` replaces
it.

```elm
type Has l t rho
    = Here : Has l t { l : t | rho }
    | There : Has l t rho -> Has l t { k : s | rho }


select : type rho l t. { rho | l : t } -> Has l t rho -> t
select r h =
    case h of
        Here ->
            r.l

        There rest ->
            select r rest

setx : type rho l t. { rho | l : t } -> Has l t rho -> t -> { rho | l : t }
setx r h v =
    case h of
        Here ->
            { r | l = v }

        There rest ->
            setx r rest v
```

**Figure 1.** The central example — the `Has` witness and `select`, verbatim from gate fixture
`tests/elm-fixtures/rowgadt_select.elm` (lines 8–20), and `setx`, verbatim from
`tests/elm-fixtures/rowgadt_setx.elm` (lines 13–20; the `Has` block is identical in both
fixtures); both fixtures compile clean.

Each of the three features is forced:

- **Rows.** `{ rho | l : t }` is an open record; the function must work for every tail ρ, so the
  record's type *is* a row variable.
- **GADT refinement.** Matching `Here` learns the equation `ρ ≐ { l : t | ρ₁ }` — which is
  exactly what makes `r.l` well-typed — and matching `There` learns `ρ ≐ { k : s | ρ₂ }` for
  labels `k ≠ l`. The readable field set must *grow inside a branch* and shrink back at its end.
- **Locally abstract types.** The two branches impose *conflicting global* substitutions on ρ.
  A single substitution cannot hold `ρ ≐ { l : t | ρ₁ }` and `ρ ≐ { k : s | ρ₂ }` for distinct
  `l`, `k`. Only a rigid ρ — abstract within the body, as the `type rho l t.` prefix declares —
  keeps each branch's equation local to that branch.

Without locally-abstract rigidity the two branches conflict and `select` has no type — this is
the necessity of the third feature. (The *measured* rejection is the **signatureless** form, gate
fixture `rowgadt_l3ii`, which reports `cannot unify {k:a| b} with {| a}`; note it measures signaturelessness
wholesale rather than a flexible ρ in isolation, since that fixture carries no signature at all.)
Without refinement capture the `Here` branch's equation has
nowhere to live; without rows the record cannot stay open.

### 1.2 The design in one paragraph

λρG (Section 2) is a calculus of **branch-local row refinement**. A scoped equation store Δ
accompanies the judgment `Γ ; Δ ; R ⊢ e : t`, where R is the set of rigid (skolem) variables.
At a pattern match, the store is *snapshotted*; the pattern-vs-scrutinee unification runs in
*branch mode*, where a unification that would bind a rigid variable is **captured** as an
equation in Δ rather than solved — the global substitution θ gains nothing; at branch end the
store is *truncated* to the snapshot. Inside a branch, the equations *license* operations:
selection `r.l` is licensed exactly when some equation on ρ exposes `l` at its head; update
`{ r | l = v }` is licensed the same way and, crucially, is **domain-preserving** — scoped-label
update replaces the first occurrence of `l` and never extends the row — so the branch result is
well-typed at the abstract ρ with *no discharge at all*. At the branch result, a **two-tier**
rule decides what may leave the branch: a *type* equation (`a ≐ Int`) is discharged by a one-way
coercion of the re-check — the canonical GADT evaluator type-checks — but a *row* equation
(`ρ ≐ { l : t | ρ' }`) never discharges, because that would move the row's *domain* out of the
branch; its escape is an error. Insertion, the shape-changing dual of update, never consults the
store and is rejected under an active equation.

### 1.3 The heterogeneous container

The same discipline unlocks type witnesses — the encoding practitioners use to recover an
element type a container does not mention. `type Witness a = WInt : Witness Int | WString :
Witness String`, an existential wrapper `Some : Witness a -> a -> Any`, and a fold over a list
`[Some WInt 3, Some WString "hi"]` all type-check (gate fixture `rowgadt_het`, run `"hi3"`): the
existential `a` bound by the `Some` pattern is instantiated *rigid* (the "existentials are
skolems" rule every GADT system needs; before it, the `a` was a flexible unification variable, a
nested match bound it globally, and the sibling `WString` branch conflicted — two independently
measured failures), and each nested branch captures `a ≐ Int` / `a ≐ String` locally, discharging
at the use of the payload. This is the feature the witness program generalizes: the *witness encoding* of
row membership is what OCaml's own workaround constructs by hand, and the calculus that makes
`Has` typable also makes the hand encoding unnecessary.

### 1.4 An external program, not a self-referential one

The strongest objection to a paper like this is that its only non-toy evidence is the authors'
own compiler. We answer with a program written by someone else. A discuss.ocaml.org thread
("Unable to refute impossible GADT pattern with polymorphic variants", t/13718) models a door
state machine: states as types, transitions as a GADT-witnessed relation, and a fold over the
chain of events — and there the author hits the wall this paper characterizes, on all three
sides: illegal construction is rejected, but the *impossible arms* of the chain match cannot be
refuted, and the recommended fix is the per-field-object workaround. We retrieved and read the
thread in full and translated the program into the reference implementation — the surface of
λρG (the example lives at
`examples/research/fsm/door.elm`; gate fixtures `rowgadt_fsm`, `rowgadt_fsm_bad`,
`rowgadt_fsm_narrow`, `rowgadt_fsm_nested`, `rowgadt_fsm_nested_bad` pin its behaviour).

States are rows — `Locked = {}`, `Closed = { closed : Int }`, `Open = { open : Int }`,
`Broken = { broken : String }`. A state is its marker plus a shared counter `n : Int`;
the alias `State marker = { marker | n : Int }` names that row extension:

```elm
type alias State marker =
    { marker | n : Int }

type Event from to
    = Unlock : Event {} { closed : Int }
    | Open   : Event { closed : Int } { open : Int }
    | Close  : Event { open : Int } { closed : Int }
    | Lock   : Event { closed : Int } {}
    | Jiggle : Event { closed : Int } { closed : Int }
    | Break  : Event { open : Int } { broken : String }
    | Reset  : Event { broken : String } {}

readFrom : type from to. State from -> Event from to -> String
readFrom rec ev =
    case ev of
        Unlock -> "locked#" ++ String.fromInt rec.n
        Open   -> "closed:" ++ String.fromInt rec.closed
        Close  -> "open:"   ++ String.fromInt rec.open
        ...
```

Where OCaml's equations "cannot narrow a polymorphic variant constraint", the reference
implementation's narrowing is direct and *per-branch*: in the `Open` branch the from-row is
refined to `{ closed : Int }` and
`rec.closed` is well-typed *only there* — in the `Close` branch (from-row `{ open : Int }`) the
read `rec.broken` is rejected with `type variable a is rigid (from the signature) and cannot be
unified with {broken:a| b}` (gate fixture `rowgadt_fsm_narrow`, re-measured), while the *same
field* is legal in the `Reset` branch (from-row `{ broken : String }`): the rejection is
per-branch, not per-field. No per-field restructuring is needed: the states *are* rows, and the
refinement is the mechanism, not the workaround.

The thread's *headline* wall is refutation, and that too is answered. The source author could not
get OCaml to refute the impossible arms of the chain match (its `-> .` mechanism). The reference
implementation now checks *exhaustiveness* — a match omitting a possible arm is a compile error,
not a runtime
raise (fixture `adtgaps`) — and *refutes* impossible arms under the branch equations:
`describeBroken : Step { broken : String } -> String` matching only `Then prev Break` compiles
clean, because `Start : Step {}` and every other event are impossible at that index (fixture
`refutpos`; the negative `refutneg` pins that a *possible* arm, `HNil` at an open `HList ρ`, is
not refuted and must still be matched). Refutation has a stated condition: it fires only where
the scrutinee's index is *concrete or binder-rigid*; a bare flexible index is never concretized
to refute a sibling (fixture `refutbare` — a partial `f : Tag a -> Int` matching only one arm
correctly errors `non-exhaustive case: missing B`).

The translation is honest about three boundaries, stated here rather than hidden. (i) The
transition GADT is *row-inert*: `Event`'s indices are ordinary type parameters, so the row
refinement exercised is on the *record argument's* row variable — the honest claim is "an
external FSM translated to rows where per-state field reads use branch-local row refinement",
not "the FSM expressed directly". (ii) A reducer whose *result* is a record at the refined row is
rejected by the escape rule — including the state-*preserving* `Jiggle` update, because the
refined variable there is the result index; the FSM keeps its state type-level, as the OCaml
original does. (iii) The membership-witness reducer `read` is *not definable through the
row-generic alias*. With `read : type l t rho. Has l t rho -> State rho -> t` and body `rec.l`,
the declaration is refused — `type variable a is rigid (from the signature) and cannot be
unified with {l:a| b}`, gate row `aliasrow_readl`, measured on `main` @ `d3085ef` (gate
`PASS=770 FAIL=0`) — and the refusal is *sound* rather than a gap: a declaration whose body
selects a literal field the witness's label does not name accepts a call at a record lacking
that field and halts there (measured on the same declaration before the fix:
`read Here { n = 1, k = 7 }` compiled and `qbe-rt` halted, rc=1). The only admitted spelling
is the *inline* A7b shape — `Here : Label l -> Has l t { l : t | rho }`, record parameter
`{ l : t | rho }`, body `getField lbl rec`, the gate's `rowgadt_fsm` — which compiles clean
but likewise has no call at a concrete record (`missing field l`, probe `s1`). The example
keeps the witness as the shape `readFrom` reduces to, not as a working reducer. The example
demonstrates capability where it holds and names the boundary where it does not.

### 1.5 Why the cell stayed empty

The empty cell is not an accident of oversight. Rows and GADTs were adopted by disjoint
language populations — ML-family record calculi in the early 1990s, GADT inference in the
mid-2000s — and the frameworks that made GADT inference tractable (OutsideIn(X), stratified
inference, HMG(X)) were built on type grammars without rows. Where the two populations met, rows
were *secondary*: in OCaml, objects and polymorphic variants are not the primary record
mechanism, so restricting their interaction with GADTs costs little and the per-field-object
workaround is cheap. In a language where rows are the primary record mechanism, the same
restriction removes the core feature. And the interaction is a *kinding* problem as much as an
equation problem: three of the four implementation blockers we hit building the reference
implementation were kinding defects (Section 6) — a calculus that does not make row-variable
kinding explicit cannot predict where a real implementation breaks. Generic local-assumption
frameworks could in principle host this: HMG(X) is parameterised over a constraint domain X, but
no published instantiation of it targets a row/record theory, and the two row-specific
obligations our discipline needs (the rewrite/equation commutation under scoped-label duplicates,
and the domain escape rule) do not come out of the generic frame for free (Section 4).

### 1.6 Contributions

This paper's claims are of three kinds — *mechanized* (machine-checked in the Lean development),
*measured* (reproduced by the reference implementation, with fixtures registered in a regression
gate), and *argued* (stated with their mechanism, not proved) — and the text marks each. Each item
below carries its evidence pointers in the planning spine's own numbering: `C`*n* names a row of the
claim→evidence table for the row/GADT arc, `S`*n* a row of the staging arc's table — one row per
claim, each with the gate row, script, theorem or session that carries it — and a claim with no row
is cut rather than hedged. In outline:

1. **A discipline for an unoccupied cell, built on one principle.** λρG is the first designed
   account of what happens when a row variable sits under a branch-local GADT equation. The
   principle is a discharge rule **directed by the kind of the equation**: at a branch result a
   *type* equation coerces, while a *row* equation never discharges — its discharge would move the
   row's domain out of the branch. The machinery is a scoped equation store that snapshots,
   captures would-be rigid bindings as equations, and truncates on branch exit (Sections 2–3).
   The program of Figure 1 type-checks under the discipline; its signatureless form is
   rejected — the measured face of the rigidity requirement (C1, C2, C6).
2. **An operation-level answer, with the positive row result mechanized.** Under an active
   refinement: selection is licensed exactly by the heads of the branch's equations (a field in
   no head is an error inside the branch); update is sound *by construction*, because
   scoped-label update is domain-preserving and the branch result is well-typed at the abstract
   row with no discharge; insertion is rejected — a deliberate position on a dial Rémy set to
   *unconditional* and Gaster & Jones to *strict*, not a discovery (Section 3; mechanized:
   `update_domain_preserving`, `update_reflexive_domain`, `update_accepted_at_rho`,
   `insertion_rejected_under_refinement`; C5, C7, C9, C15).
3. **A measured principality boundary, and its inversion.** Principality is retained where every
   refinement's target is a branch-scoped existential — the *witness encoding infers* with no
   signature — and lost exactly where two sibling branches refine one *signature* row variable
   whose result mentions it: there the native form is *checkable, not inferable*. The inversion
   is the result: the encoding does not merely model rows, it **moves the boundary to the other
   side** of the native form (Section 5, the L3 measurement; C19).
4. **Mechanized metatheory for the row obligations, validated by an adversarial hunt.** Two
   hundred and twenty-four machine-checked Lean theorems (three explicit axiom parameters; clean
   build, zero `sorry`) — 98 for the row and typing arc, 126 for the staging arc of item 6 — cover
the
   row-rewrite commutation under duplicate labels — including the theorem that
   *corrected our own specification* (`h1_head_only_vs_full`: the "for every label" form holds
   only in the rigid-tail regime) — the escape rule as a *domain* rule (exact for fresh labels,
   coarse for duplicates), the update theorems, the use-site record discharge (with the freeze as
   its premise, `appRecordDisch_freeze_necessary`), and both escape counterexamples. An adversarial
   hunt across three passes found five *real unsound accepts* — the first escape check's
   let-laundering through let-generalization and its wildcard sibling leak, two in the shipping
   checks, and one in the coercion surface — all fixed, all pinned by fixtures; the two
   escape-check accepts are additionally mechanized as theorems (`H2b_no_quantify_refined_tail`,
   `H2b_wildcard_leak_shape`), and the coercion-surface one is closed by a class-level repair of
   the equation lifecycle (Section 6.2; C10, C13, C14, C27).
5. **A working reference implementation, measured against itself and an external program.** The
   discipline runs inside an Elm-family checker: the pre-existing corpus compiles
   *byte-identically* after the change — 196 artifacts at the latest number freeze (§8's lens
   bullet names the hash, `ecd6ba7`) — and the committed sha256 manifest holds 196 entries; the
   gate passes its whole registry there (809/809), and what this paper claims across the arcs is
   the *invariant* rather than the number: the check is green on its first run at each freeze,
   while a later unit (VAL-REMOVAL V3, which made the native arm's val representation refuse at
   the driver — the oracle the js backend's rows were pinned against) drops that backend's 234
   registered rows pending re-registration onto the word32 emit (824 → 590; Appendix A's
   correction block records it) without moving an artifact — a coverage gap for one backend, not
   a correctness regression, so a referee who counts the tip's rows gets a smaller number and the
   same corpus. The compiler's own effect interpreter checks 16 of
   its 20 branches honestly (reproducible bisection script; the four holdouts named, one of them
   deliberate) — *(Section 6)*. The external program — a state machine translated from an OCaml
   discussion thread — reads per-state fields under branch-local refinement and has its impossible
   match arms **refuted at compile time**, the thread's headline wall answered under the rigidity
   guard of Section 1.4 (C16, C17, C22).
6. **Staging × GADT refinement: sound where the literature prohibits it, and measured to pay.**
   The pair MetaOCaml *prohibits* inside code templates — "MetaOCaml rejects GADTs within code
   templates" (Kiselyov, *Science of Computer Programming* 250 (2026) 103397, fn. 26) — is made
   sound by the discipline of contributions 1–2: a code template is a *store boundary* of the same
   kind as a case branch, checked at the ambient store, so a quoted payload can never carry a
   branch-local equation out of its branch (S1, S2). The residual-typing theorem names the store
   premise `Relocates` and **proves it necessary**; the code datatype `CodeExpr : Ty → Type` has a
   *total* residual; emission determinism follows as a corollary on `[propext, Quot.sound]` only,
   because residualization is name-free (S3–S5) — so the MetaOCaml gensym problem has no analogue
   in this calculus (which is not to say it is solved for MetaOCaml, and textual determinism is an
   obligation this work *adds*: no primary states it). The composition is claimed as "**no work
   above**", never "first ever": the staging literature we surveyed has no row-polymorphism account
   and no sound GADT-in-template account; where it does type label variables (Gaster & Jones 1996
   §6.2 first, with a `lab` kind and a `Label l` constant), Osier's contribution is narrower than
   "label polymorphism" — the witness is a GADT the checker *unifies*, so no solver is needed,
   `Label "x"`'s index **is** the literal, tied by construction (S1 is the staged-interpreter
   counterexample of §1.6's sixth contribution, mechanized: the payload is untypeable at the
   ambient store, so no result-scoped check can catch it; the survey's staging block, eleven
   primaries, is where the prohibition and the absence are
   both measured). On that surface we run the flagship — write a GADT DSL and programs for it, then
   specialize them at compile time to remove the overhead: a staged interpreter over the DSL (lit,
   var, add, lt, if) with static programs as values, whose residual is emitted at compile time
   through the driver hook and re-parsed and re-typechecked before it is compiled (S6, S7). The
   same six programs are staged on **two routes**, and the paper keeps them apart: the *raw* route,
   where the generator is a text template and the residual's variable names come from the label
   terms (`answer5 x y = (x + y)`, a committed 2,466 B pin; S10), and the *typed* route, where every
   open program is staged through typed quotes inside the binder that licenses its tokens
   (`compile : type env a. Expr env a -> Code env a`, `render : Code {} a -> String`), so the typed
   residual is lambda-shaped (`answer5 = (\x -> (\y -> (x + y)))`, its own 2,479 B pin; S10′) and an
   oracle compares the two routes' text byte for byte, program by program, in one binary. Both
   routes answer byte-identical output to the generic twin over a corpus covering every constructor
   and both type indices, two runs of each emit byte-identical text, and the staged artifact
   carries **zero** DSL symbols (functions 298 vs the twin's 318) while the raw route runs **~40×**
   faster — 41.0× (the de Bruijn witness, N=7, the L1 unit), 39.6× (the label witness, N=9, L1b)
   and 40.8× (the merged landing, N=7), one property measured in three sessions on one host and
   printed as a spread, never as a single number: the cause of the 41.0 → 39.6 direction is an
   interpretation, not a measurement (the twin's environment lookup became a name walk), and the
   typed route's timing is unmeasured (S8, S9, S11). Finally, **label-typed staged variables**: the
   DSL's variable witness is the row witness `Has l t rho`, `Var` carries a `Label l` term, and the
   generator emits each residual name from that label — a name that is a function of the *program*,
   not of the generator's position, and two variables can never collide because their labels
   differ (S10; the label variables and label terms themselves are S12, sound by two independent
   reviews). On the typed route the licence is a binder, and the calculus proves the corresponding
   hygiene theorem (`clam_hygienic`): every free identifier of a typed residual is bound by a
   residual lambda of the same name (S15, S16). What we do **not** claim is that a label variable
   can be projected through *without* the label as a term, or that the runtime representation is
   row-indexed: a record is an association list keyed by label strings, and the twin's environment
   is name-keyed — the environment's *typing* is row-indexed, its *runtime* form is not
   (Sections 6.7, 7.6).

**The surface that arrived after the calculus, at its own scale.** Four mechanisms in the reference
implementation sit at the edges of the claim above, and the paper states each at the scale its
evidence carries rather than folding it into the composition claim.

- **Label terms** (S12). The implementation carries a label kind and label *terms*: `Label "x"`'s
  index **is** the literal, tied by construction, so the witness is a GADT the checker unifies and
  no solver is needed. Two independent reviews found no blocker; what stays refused, and is stated
  above as a do-not-claim, is projecting a label variable through without the label as a term.
- **Rank-2 at the surface** (S17). A nested `type` binder is admitted *and checked* at four
  positions — a function's argument domain, a record field, an arrow's result, and an annotated
  `let` — and refused **by name** everywhere else; it is never the inferred type of a definition,
  there is no first-class polymorphism, and a functor's domain whose field type *contains* a binder
  is checked field by field (the package seat). The measurement is §5.4's table, not a theorem.
- **A resolver, in modular implicits' shape.** Instances are declarations marked `given`; resolution
  walks the lexical instance table and requires **uniqueness per resolution**, with canonicity
  abandoned — the proposal's own requirement, as the survey reads it. This is a *mechanism* the
  rank-2 and lens evidence rests on, not a contribution of this paper: resolution is admitted
  incomplete (a second instance makes a parametric consumer ambiguous), the parametric spelling over
  a GADT index is a pinned refusal, and **no section of this paper reports the resolver** — it is
  named here only because the package seat (§5.4) and the lens dictionary (§8) would otherwise
  appear from nowhere. It is stated at that scale on purpose rather than as a claim no row backs.
- **Higher-kinded and lens fragments.** A class may be parameterised by a type *constructor* and a
  van Laarhoven lens library runs on the trio (rank-2, the resolver, the class) — gate rows
  `hkt_example` and `lens_example` — but their soundness is **gate-level**: this calculus has no
  kind judgement, so the application rule (`f a`) is implemented with its injectivity premise
  *named* and is not mechanized, and §2.5 marks that seat among the others. §8 states both
  fragments as limits, each with the refusal it keeps.

The engineering method is part of the claim, not packaging around it: every mechanism above is
pinned by a registered fixture or a script (S6–S12, S17 — gate rows, or script rows where the
claim is a measured ratio), the compiler's own corpus
is a byte-identity invariant re-checked at every step (S14), the self-host is a fixed point
(S13), and the Lean development's theorem count and axiom set are re-measured at each freeze
(S1–S5, S15). A claim that cannot be traced to a gate row, a theorem name, or a script's printed
line does not enter the paper.

**Scope, stated once.** We do not prove general soundness: progress and preservation are argued,
not proved. What the mechanization *does* prove are exactly the row-specific obligations the
argued soundness rests on — the rewrite/equation commutation (H1), the update domain theorem,
the store discipline and escape rule of the typing judgment (`tier_R_forces_escape` and
companions), and record-operation preservation — plus the escape counterexamples, all with the
unifier abstracted as a parameter (Section 4.1); and, in a separate development over the same
calculus, the staging arc's own spine (Section 6.7) — which is a statement about λρG's typing, not
a strengthening of the argued operational soundness. A paper claim we cannot trace to a theorem
name, a fixture, or a measurement is cut rather than hedged.

### 1.7 The map of the paper

Section 2 presents λρG: syntax with explicit row kinds, the two unification modes, and the rule
set — and, in §2.5, the seats the implementation has beyond that inventory, each marked with
whether it is mechanized. Section 3 gives the two-tier result rule and the operation-level answer:
which record operations survive an active refinement. Section 4 states the metatheory — mechanized,
argued, and refuted — and the negative result that unrestricted global row refinement is unsound.
Section 5 locates the principality boundary and its inversion, and 5.4 adds a second boundary of
the same shape (rank-2: checkable, never inferable). Section 6 reports the
implementation, the measured correspondence, the adversarial hunt, and — in 6.7 — the staging
half: the typed-quote discipline in the checker and the flagship; 6.8 is the rank-2 surface and its
two native examples, 6.9 the djinn-style features (a library and a router generated as text, holes
filled by search), 6.10 the annotation hole — a `_` in a type, closed over the body's demands and
reported for the generator — and 6.11 the provenance of the artifact. Section 7 organizes
related work by the feature-pair map — the organization itself is a contribution, because it
makes the empty cell visible — and closes with the multi-stage line (7.6), the adjacent axis
staging belongs to, and the synthesis line (7.7). Section 8 states the limitations and the
future-work queue; Section 9 concludes.

---

## 2 λρG: a calculus of branch-local row refinement

This section presents the declarative calculus; the full rule set with its implementation seats
is the companion specification (`docs/research/row-gadt-calculus.md`), and the mechanization of
its hard lemmas is Section 4. Here we give syntax, the judgment, the two unification modes, the
store discipline, and the rule inventory (Figures 2 and 3) — and, because the implementation has
grown seats this calculus does not state, §2.5 marks each of those with its verification status
rather than leaving a referee to discover the difference.

### 2.1 Syntax and kinds

```
k    ::=  Ty | Row                            kinds
x̂    ::=  (id, k, φ)                          variables: id, kind, flex marker
φ    ::=  none | number | comparable | appendable
t    ::=  a  |  T t⃗  |  t → t  |  (t⃗)  |  { r }  |  ∀ B. t   types
r    ::=  ε  |  ℓ : t | r  |  ρ                rows: fields in source order + tail
s    ::=  ∀ B; x̂⃗. t                           schemes with a bound subset B
```

**Figure 2.** Syntax and kinds — kinds, variables with flex markers, types and rows,
and schemes with a bound subset. Source: `docs/research/row-gadt-calculus.md` §1.1–1.4
(compressed).

The last type former, `∀ B. t`, is the **rank-2 polytype** (§2.4's R-APP-POLY): `B` is a list of
variables of *either* kind, **bound** in `t` — so `fv(∀ B. t) = fv(t) \ B`, and substitution is
capture-avoiding under a binder that rebinds its target (in the mechanization the constructor is
`Ty.poly`, because `forall` is a Lean keyword; the guard is `substTyVar_poly_rebind`, and with the
naive arm the preservation theorem `substTyVar_fixes` is *unproved*, not merely inelegant). The
implementation admits the form only where the rule can consume it — a function's argument or result
position, a record field, or an annotated `let` (A2b's four positions; §5.4).

Labels ℓ are surface strings (there are no type-level labels) — the calculus's choice; the
implementation adds a label kind and label *terms* on top of it, and §2.5 marks that seat.
Duplicate labels are legal and
retained; the **first occurrence** of a label is the one selection, restriction, and update act
on (Leijen's scoped labels) — this is definitional and load-bearing: the duplicate case is
exactly where the hard lemma bites (Section 4.2). Substitutions θ are kinded and id-keyed; a
`Row` variable's image is always a record value (a row variable never maps to a bare type).

**Kinds are explicit, and the build proved they must be** (Section 6.1): three of the four
implementation blockers were kinding defects. Well-formedness keeps a `Row` variable only in
tail position (by construction: the row grammar's tail is `ε | ρ`, never a type variable). The
implementation's kind set is wider than this figure's — a label kind and kind arrows (`f a`), the
latter with no kind judgement in the calculus at all; §2.5 marks both.

Declarations carry per-constructor **annotated result types** — the GADT form:

```
data Has (l : Ty) (t : Ty) (ρ : Row) where
  Here   : Has l t { l : t | ρ' }             -- ρ' a fresh per-ctor existential
  There  : Has l t ρ₀ -> Has l t { k : s | ρ₀ }
```

A constructor's scheme is `∀` its free variables; the variables *not free in its result* are its
true existentials.

### 2.2 The judgment and the store

```
Γ ; Δ ; R ⊢ e : t
```

**Figure 2 (continued).** The judgment `Γ ; Δ ; R ⊢ e : t`. Source:
`docs/research/row-gadt-calculus.md` §2.1.

Γ types term variables (with schemes); **Δ is the equation store** — a most-recent-first list of
equations `x̂ ≐ t` (either kind, kind-matched); **R is the set of rigid variable ids** (skolems).
The **global substitution θ** — the persistent state of inference — is deliberately *separate*:
equations in Δ are never solved into θ while their target is rigid.

Rigidity has exactly three scoped origins: **signature-bound** (the `type x̂⃗.` prefix, or a
GADT-index position — Section 6.3); **constructor-existential** (a pattern's constructor
quantifiers not free in its result are skolems of that branch — OutsideIn's touchables,
row-aware); and **index-lift** (a signature index free in the scrutinee that a pattern's result
equates to a structured type is lifted rigid for the branch's duration). Everything else is
flex.

### 2.3 Unification's two modes

`unify_δ(θ, R; t₁ ≐ t₂)` with δ ∈ {global, branch} is ordinary unification (decomposition,
occurs check, scoped-label row rewrite) plus one discipline: what happens when unification
*would bind a rigid variable*.

- **U-RIGID-BIND.** `a ≐ t` with `a` rigid: **global** fails (`RigidVar`); **branch** *captures*
  the equation `a ≐ t` into Δ and leaves `a` unbound.
- **U-RIGID-BIND-R.** `ρ ≐ {r}` with `ρ` rigid: same split — with one exception, the **alias
  case**: if the row is a bare flex variable (`ρ ≐ ρ'`, no fields), the flex variable is bound
  *to* `{ ε | ρ }` in both modes, and nothing is captured. (The dual direction — rigid bound to
  flex — never arises: binding direction is always flex-gets-bound.)
- **U-RIGID-EXTEND.** The row rewrite reaching a rigid tail it would extend: **global** fails;
  **branch** captures `ρ ≐ { ℓ : γ | β }` (fresh γ, β) and *proceeds*, handing out the exposed
  field view — the one branch-mode behaviour that continues with a derived fact rather than
  failing.

**What a rigid row tail may be — the inventory, stated once.** A rigid ρ **may**: (a) be
aliased *by* a flex row variable; (b) be *locally known*, inside a branch, to have a shape
`{ ℓ : t | ρ' }` — a captured equation that licenses selection/update discharge within that
branch only; (c) unify with itself. A rigid ρ **may never — in any mode — be bound in θ**: not
to a closed row, not to a fielded row, not to another rigid variable outside branch mode, and no
rewrite may extend it outside branch mode. In branch mode a would-be binding is captured, and
**θ gains nothing**: this is the invariant that makes the exported scheme honest.

### 2.4 The rules

The rule set — compressed here; the full rules, verbatim from the companion spec, are
Figure 3:

- **R-VAR** instantiates a scheme's quantifiers with fresh *flex* variables of matching kind.
- **R-TYPE** checks a signatured declaration's clauses against the declared scheme with the
  `type`-bound quantifiers rigid; unnamed quantifiers stay flexible, restored by the
  **too-general police** after the body (Section 6.3).
- **R-APP** unifies function with argument *globally*; on a rigid failure explained by Δ
  (**R-APP-DISCH**), the *type* equation is applied one-way (zonked both sides, occurs-guarded)
  and the unification re-run. This is the variable-use discharge: `String.fromInt x` with
  `x : a` under `a ≐ Int` succeeds without binding `a`.
- **R-APP-RECORD-DISCH** is the same use-site discharge for a **record-bodied** equation — the
  branch's capture of a generic environment (`env ≐ { l : t | ρ' }`, so the record type lives in
  the store, not in the substitution). The one-way re-check runs under the **frozen** rigid set:
  the body's own free variables are marked rigid for the branch's remainder, so the re-unification
  can bind only the wanted side's fresh variables and the body's flex tail cannot absorb a field
  the branch does not license. This is what makes `getField lbl r` legal with `r : env` under a
  branch's witness (`labelenvget` → `52`), and its sibling refusals are pinned by name
  (`labelenv_noeq`, `labelenv_absorb`, `labelenv_leak`, `labelenv_wildcard`, `labelenv_twolabels`,
  `labelenv_krow`). Nothing is bound, and Δ is unchanged in the conclusion: the equation is read,
  never consumed. **Status: implemented and mechanized** — the Lean constructor
  `HasType.appRecordDisch`, whose `Unifies` premise *is* the freeze, with
  `appRecordDisch_freeze_necessary` refuting the unfrozen form and `determined_not_rigidified`
  plus its `.row` twin carrying the third class of quantifier; the axiom cost is `[Unifies]`, and
  §2.5 tabulates this seat beside the ones the calculus does not state.
- **R-APP-POLY** is the rank-2 application — the argument **checked**, not inferred. A nested
  `type` binder is a type former (§2.1's grammar: `t ::= … | ∀ B. t`), and an application whose
  callee's domain is such a polytype **checks** its
  argument at the skolemized binder: `B`'s variables become rigid for the argument, and the result
  may not mention them (the *escape premise*). Nothing is inferred from the argument's shape and
  nothing is bound, so Δ stays an index and the branch-local discipline is untouched. Its
  implementation is `HasType.appPoly` and the checking mode at the application's argument seat;
  the **fidelity note** is stated with the rule: the implementation is *stricter* than this
  declarative form in two ways — it admits `∀ B. t` only at the positions a signature puts it (a
  function's argument domain, a record field, an arrow's result, or an annotated `let`) and
  refuses every other position **by name**, and it offers **no
  inference** at all: a rank-2 type is checkable where the signature puts it and is never the
  inferred type of a definition (§5.4). **Status: the term rule is implemented and mechanized**
  (`HasType.appPoly`, `rank2_positive`, `appPoly_escape_forbids`); the *type* rule that admits the
  binder at the four positions (R-CHECK-POLY) is implemented and **not** mechanized (§2.5).
- **R-SEL** selects: unify the record with `{ ℓ : a | β }`; on a rigid-tail failure explained by
  Δ (**R-SEL-DISCH**) — some equation on ρ zonks to a row whose *head* is ℓ — the selection is
  licensed and returns the equation's exposed type. **An equation whose head label differs from
  ℓ licenses nothing**: the readable field set inside a refining branch grows exactly by the
  heads of the branch's equations (`rowgadt_absentfield`).
- **R-UPD** updates: restrict the first occurrence of ℓ (requiring it present) and re-prepend;
  when the label is present only through a refinement (**R-UPD-DISCH**), the same discharge
  licenses it and the result is the discharged shape re-prepended. **Nothing is bound**: the
  equation is read, never consumed.
- **R-UPD-INS (rejection).** Insertion `{ e | ℓ ← v }` — which may extend or shadow — *never*
  consults the store; if the base's row tail is refined by this branch, the form is rejected
  outright ("insertion under rigid row refinement").
- **R-RESTR** restricts (`{ e − ℓ }`): first-occurrence removal, no store consultation.
- **R-CASE** is the discipline's heart: **snapshot Δ; unify pattern-vs-scrutinee in branch mode
  (capture); infer the body under Δ ∪ Δᵢ and the branch's lifted rigid set; check the body
  result (R-RESULT); truncate Δ to the snapshot.** Truncation is by construction exact — restore
  assigns the snapshot prefix — so nesting is safe at any depth. Two *memories* survive into the
  clause: the refined targets (every variable a branch of this clause refined) and the refined
  tail pairs (each captured row equation's head and tail) — they are what the result check
  enforces (R-RESULT), not a channel by which equations leak.
- **R-RESULT** is the two-tier rule — Section 3.1.
- **R-EXISTS** instantiates a pattern's constructor scheme with its true existentials rigid
  (branch-scoped); non-GADT constructors have every quantifier free in the result, so ordinary
  ADT patterns are unaffected, and flex-marked quantifiers are never rigidified (this is what
  keeps a `Dict k v` pattern from skolemizing `k` — the prelude stays green).
- **R-LET** generalizes the free variables of the bound type not free in the environment — with
  the refined-tail exclusion that closes the let-laundering hole (Section 4.4).

The implementation's two-pass declaration-directed *retry* is an artifact for corpus
byte-identity (Section 6.5); **the declarative calculus has only the declaration-directed
rule**.

```
──────────────────────── R-VAR
Γ(x) = s
─────────────────────────────
Γ ; Δ ; R ⊢ x : ⟦s⟧

───────────────────────────────────────────── R-TYPE (clause checking)
Γ(f) = ∀ B; qⱼ. t    B = {x̂₁…x̂ₙ}   (the `type`-prefixed names)
instantiatePartial: qⱼ ↦ fresh q̂ⱼ;  q̂ⱼ rigid ⟺ qⱼ ∈ B ∧ flex(qⱼ) = none
Γ ; Δ ; R ∪ {q̂ⱼ | qⱼ ∈ B} ⊢ clauses of f against t[qⱼ := q̂ⱼ]

────────────────────────────────────── R-TYPE-POLICE (annotationNotTooGeneral)
Γ(f) = s_declared        body inferred at fullType (args → result)
s_body  = generalize(zonk(fullType))                  (∀-closure of fv)
skolemize s_declared (ALL none-flex quantifiers rigid), flex-instantiate s_body
unify_global(declared_skolem ≐ body_flex) must SUCCEED
else FAIL: "annotation is too general"

Γ ; Δ ; R ⊢ e₀ : t₀        peel t₀ ≐ t₁ -> t'     (t', fresh result)
Γ ; Δ ; R ⊢ e₁ : t₁'       unify_global(t₁ ≐ t₁') ⊳ θ'
───────────────────────────── R-APP                     (on failure: R-APP-DISCH)
Γ ; Δ' ; R' ⊢ e₀ e₁ : θ'(t')

Γ ; Δ ; R ⊢ e₀ e₁ : t    attempted;   unify_global fails RigidVar(a, t)
a ≐ τ ∈ Δ,  a : Ty,  τ not a row,  a ∉ fv(τ)  (occurs-guard)
──────────────────────────────────── R-APP-DISCH
Γ ; Δ ; R ⊢ e₀ e₁ : θ'[a := τ](t)      (one-way re-check, no binding)

Γ ; Δ ; R ⊢ e₀ e₁ : t    attempted;   unify_global fails RigidVar(a, t)
a ≐ τ ∈ Δ,  a : Ty,  τ = { r }  (a RECORD, zonked once; the store's capture)
──────────────────────────────────── R-APP-RECORD-DISCH
Γ ; Δ ; R ⊢ e₀ e₁ : θ'[a := τ](t)   (re-check under R ∪ fv(τ) — the FREEZE; no binding)

Γ ; Δ ; R ⊢ e₀ : (∀ B. t₁) -> t₂        (§2.1's polytype; ARGUMENT position only)
Γ ; Δ ; R ∪ rigidOfVars(B) ⊢ e₁ : t₁    (the argument is CHECKED at the skolemized binder)
∀ v ∈ B, v ∉ fv(t₂)                     (THE ESCAPE PREMISE)
────────────────────────────────────── R-APP-POLY
Γ ; Δ ; R ⊢ e₀ e₁ : t₂

Γ ; Δ ; R ⊢ e : t       fresh a : Ty, β : Row
unify_global(t ≐ { ℓ : a | β }) ⊳ …
   (on rigid failure: R-SEL-DISCH below)
───────────────────────────── R-SEL
Γ ; Δ' ; R' ⊢ e.ℓ : a

Γ ; Δ ; R ⊢ e : { r | ρ }        ρ rigid
ρ ≐ { ℓ : t' | ρ'' } ∈ Δ  (zonked once; head label is ℓ)
────────────────────────────────────── R-SEL-DISCH
Γ ; Δ ; R ⊢ e.ℓ : t'

Γ ; Δ ; R ⊢ e : { r }              restrict(r, ℓ) = (t_ℓ, r')   (ℓ present, first occurrence)
Γ ; Δ ; R ⊢ v : t_v                unify_global(t_v ≐ t_ℓ) ⊳ θ'
────────────────────────────────────── R-UPD
Γ ; Δ' ; R' ⊢ { e | ℓ = v } : { ℓ : θ'(t_v) | r' }

Γ ; Δ ; R ⊢ e : { known | ρ }       ρ rigid, restrict(known, ℓ) fails
ρ ≐ { ℓ : t' | ρ'' } ∈ Δ  (zonked once)
Γ ; Δ ; R ⊢ v : t_v               unify_global(t_v ≐ t') ⊳ θ'
────────────────────────────────────── R-UPD-DISCH
Γ ; Δ ; R ⊢ { e | ℓ = v } : { ℓ : θ'(t_v) | known ++ ρ''-fields }

Γ ; Δ ; R ⊢ e : { known | ρ }        ρ has an equation in Δ
────────────────────────────────────── R-UPD-INS (REJECT)
escaping-error: "insertion under rigid row refinement"

Γ ; Δ ; R ⊢ e : t        t zonks to { r } with restrict(r, ℓ) = (t_ℓ, r')
────────────────────────────────────── R-RESTR
Γ ; Δ ; R ⊢ { e − ℓ } : { r' }

Γ ; Δ ; R ⊢ e₁ : t₁          s = ∀ (fv(t₁) − fv(Γ) − appendables). t₁
────────────────────────────────────── R-LET
Γ, x : s ; Δ ; R ⊢ let x = e₁ in e₂ : t₂        (where Γ, x : s ; Δ ; R ⊢ e₂ : t₂)

Γ ; Δ ; R ⊢ e : t_s                    (the scrutinee)
For each branch i (pattern pᵢ, body eᵢ):
  Γ ⊢ pᵢ : t_p ⊳ binds_i               (pattern inference; ctor arms via R-EXISTS)
  Δ⁰ = Δ                                (SNAPSHOT the store)
  unify_branch(t_p ≐ t_s) ⊳ Δᵢ          (capture: would-be rigid binds become equations)
  Γ, binds_i ; Δ ∪ Δᵢ ; R ∪ lifted(pᵢ, t_p, t_s) ⊢ eᵢ : t_b
  branch-result check (§3.1) of t_b against t_r
  Δ := Δ⁰                              (TRUNCATE: restore the snapshot)
────────────────────────────────────── R-CASE
Γ ; Δ ; R ⊢ case e of { pᵢ ↦ eᵢ } : t_r

unify_global(t_b ≐ t_r) fails RigidVar(a, t)
a ≐ τ ∈ Δ  with  a : Ty  (a TYPE equation — τ is not a row)
a ∉ fv(τ)  (occurs-guard)
────────────────────────────────────── R-RESULT-Tier-T (discharge)
re-check: unify_global(t_b[a := τ] ≐ t_r[a := τ]) ⊳ θ'  (one-way, both sides)
─ on success: branch result ok; τ's equation still dies at branch end
─ on nested rigid failure on b ≠ a: recurse once (same rule)
─ on any other failure: the historical error

C : ∀ qⱼ. t₁ -> … -> tₙ -> tᶜ          determined = fv(tᶜ) ∩ {qⱼ}
instantiate: qⱼ ↦ fresh q̂ⱼ;  q̂ⱼ rigid ⟺ qⱼ ∉ determined ∧ flex(qⱼ) = none
────────────────────────────────────── R-EXISTS
Γ ⊢ C p₁ … pₙ : tᶜ[qⱼ := q̂ⱼ] ⊳ binds      existentials += {q̂ⱼ rigid, scoped to branch}
```

**Figure 3.** The typing rules of λρG, in the order of the inventory above. Source:
`docs/research/row-gadt-calculus.md` §2.4–2.9, verbatim rule blocks (the prose around them,
with the implementation seats, remains in the companion spec) — the one departure is R-CASE's
internal cross-reference, repointed from the spec's §2.7 to this paper's §3.1, where the
branch-result rule lives.

### 2.5 Fidelity: the seats the implementation has beyond this inventory

The calculus is the declarative system; the implementation is a checker with a front end and
extensions this calculus does not state. Because the difference is exactly where a referee's
spot-check lands, every such seat is marked here — **mechanized** (a Lean theorem carries it),
**implemented** (gate-level evidence only), or **named** (a premise stated, nothing proved) — and
the paper's claim for each follows its mark, not the paragraph's rhetoric.

| seat | what it is | status |
|---|---|---|
| R-APP-RECORD-DISCH | the use-site discharge for a **record-bodied** equation (the branch's capture of a generic environment), with the body frozen for the re-check | **implemented and mechanized**: `HasType.appRecordDisch`, whose `Unifies` premise is the freeze; `appRecordDisch_freeze_necessary` refutes the unfrozen form (axiom cost: `[Unifies]`), and `determined_not_rigidified` with its `.row` twin carry the third quantifier class with no axioms |
| R-APP-POLY | the rank-2 application: the argument checked at the skolemized binder, the escape premise | **implemented and mechanized at the term level**: `HasType.appPoly`, with `rank2_positive` and `appPoly_escape_forbids` |
| R-CHECK-POLY | the *type* rule that admits a nested `type` binder at a function's argument, a record field, an arrow's result, or an annotated `let`, and checks it by skolemisation | **implemented, not mechanized**: `appPoly` is the term-level relative, not the type rule; the four positions are pinned by the gate (§5.4), not carried by a theorem |
| R-KIND-APP | applying a type to a type at a kind arrow (`f a`) — the implementation's `Kind += KArrow`, `Type += TApp`, and the unifier's two application rules | **implemented, not mechanized, with one premise NAMED**: constructor variables range over *injective* type constructors, so a pairing decomposes to its parts; stated as a premise the way the escape premise is, and not proved. This calculus has no kind judgement at all, so the rule is outside it as written |
| the label kind and label *terms* | `Label : KLabel -> KType`, `Label "x"`'s index tied to the literal by construction, so no solver is needed | **implemented, not modeled here**: this calculus keeps labels as surface strings (a `Label` syntactic category is absent from it); the label kind's unifier rule and the term rule live in the implementation and in `docs/research/label-variables.md`. The staging half of it — the binder that licenses a token — *is* mechanized (`clam_hygienic`, S15) |
| the case-projection wall | a projection inside a `case` on a dictionary whose constructor parameter is not a flexible variable is refused | **named, no rule**: a checker limitation with no typing rule in this calculus, stated in §8 with its minimal twin as the red-first row of the next checker unit |

Two consequences are stated rather than hedged. First, the *implemented* seats are **fail-closed**:
an unhandled shape is a refusal by name, so a green gate is evidence of soundness-in-the-fragment,
not of completeness. Second, the missing kind judgement is the single cause of R-KIND-APP and of
the kind-carrying rigid set a mechanized `appPoly` would need, which is why the fragments that lean
on them — higher-kinded application, the lens surface, the label kind — are reported in §8 as
limits with gate-level soundness, never as typing theorems.

---

## 3 The two-tier result rule and the operation-level answer

The contribution this section states is the *shape* of a rule: what may discharge at a branch
result, what may not, and the operation inventory that follows from the difference (`C5`,
`C7`–`C9`, `C15`). The shape is not a local matter. A branch result is one place where a store
must be left behind; a **code template** is another, and the same rule decides it — a template is a
store boundary of R-CASE's kind, checked at the ambient store, so a quoted payload can never carry
a branch-local equation out of its branch. The pair MetaOCaml *prohibits* — GADTs inside code
templates ("rejects GADTs within code templates", Kiselyov, SCP 250 (2026) 103397, fn. 26) — is
made sound rather than refused: `S1` is the mechanized **unconditional**
counterexample (a quote whose payload consumes the branch equation is derivable in naive mode and
its payload is untypeable at the ambient store, so no result-scoped check can catch it), `S2` is
the discipline, and `S3` is residual soundness with the store premise `Relocates` named and
*proved necessary*. Section 6.7 reports the measured surface; this section is the rule it rests
on — the checker's verdict is literally this section's object, a `CodeResult` with the two tiers,
and the quote rule reuses `tier_R` unchanged (the `typedquote_escape` refusal names it).

Every claim below carries the claim → evidence row that backs it (`C`*n* for the row/GADT arc,
`S`*n* for the staging arc), and every count is quoted at the commit it was taken at — Section 6's
number-freeze rule.

### 3.1 The two-tier result rule and the operation inventory

At each branch's result, the body type `t_b` is unified with the expected `t_r`. On a rigid
failure the decision is two-tier — the asymmetry is the paper's central design claim:

**Tier-T (type equations discharge).** If `a ≐ τ` is in Δ with `a : Ty` and τ not a record type
(occurs-guarded), the branch result is re-checked with `a` one-way replaced by τ on *both*
sides — a single pass, never a bind. The equation still dies at branch end. This is the
standard GADT coercion: a branch knowing `a ≐ Int` may return an `Int` *at* type `a`, so the
canonical three-branch evaluator type-checks (`rowgadt_eval`), and a wrong body — a `String`
where the equation says `Int` — still fails the re-check (`rowgadt_evalbad`). `C7`.

**Tier-R (row equations never discharge).** A row equation `ρ ≐ {r}` never discharges at a
result. The reason is *domains*: discharging it would identify the abstract row with one
particular field set, moving a domain change out of the branch — the exported scheme would
promise a domain the signature does not. Its rigid failure surfaces as the explicit
*escaping-row-equation* error (`rowgadt_escape`, `rowgadt_hget_escape`). `C8`.

The full decision procedure at a branch result, in order (Figure 4):

1. Unify (both sides zonked first).
2. On success, three gates before acceptance, in order: the **tail-escape check** — did this
   unification newly identify a refined tail with its head? (`dropIntroduced`: the drop shape)
   → reject; the **flex→rigid alias gate** — did it alias a refined target?
   (`refinedTargetAliasedBy`) → reject; the **branch-end occurs check** — does a pending `KType`
   equation's body now contain its target? (`pendingTypeOccurs`) → reject (*infinite type*).
   All three pass → done.
3. On rigid failure: does the presented type *rebuild* the head's refinement (unifies with the
   equation body, head not free in it)? → **accept without binding** (`rebuildMatches`).
4. Else, is there a usable *type* equation? → Tier-T discharge.
5. Else, is the rigid variable this branch's constructor existential? → reject (*escaping
   existential*).
6. Else, does any equation explain it? → reject (*escaping row equation*).
7. Else: the historical rigid error.

The three gates of step 2 are the hunt's repairs (`C10`–`C12`): `dropIntroduced` is the domain
rule's DROP test, and the rule itself — DROP rejected, REBUILD accepted, CHANGE rejected — is
`C11`; `pendingTypeOccurs` is the equation-lifecycle repair that closed the last accept class
(Section 6.2); and the rule's exactness boundary — exact for fresh labels, coarse for duplicates —
is `C12`, a theorem (Section 4.4).

**Figure 4.** The branch-result decision procedure. Source:
`docs/research/row-gadt-calculus.md` §2.7 and the code — `unifyResultM`
(`osier-compiler/src/Type/Infer.elm:2624`): unify first (`:2635`), then on success the three gates
`dropIntroduced` (`:2637`), `refinedTargetAliasedBy` (`:2641`), `pendingTypeOccurs` (`:2652`);
on rigid failure `rebuildMatches` (`:2660`) and the Tier-T discharge (`:2668`). Helpers:
`tailReachesHead` (`:2986`), `dropIntroduced` (`:3010`), `rebuildMatches` (`:3068`),
`refinedTargetAliasedBy` (`:2877`), `pendingTypeOccurs` (`Type/Unify.elm:198`). The rebuild test of
step 3 is run against the equation's body **frozen** — the body's free variables marked rigid — so
a re-check against a captured record body can bind only the body's own fresh variables
(Section 6.7's record lesson; `typedquote_binder_branch` pins the refusal, `typedquote_binder_alias`
the legitimate alias that still unifies).

**The operation-level answer.** The rules decide, for each record operation, whether it survives
an active refinement `ρ ≐ { ℓ : t | ρ' }` on the base's tail:

| operation | under refinement | why |
|---|---|---|
| select ℓ (the equation's head) | **licensed** | R-SEL-DISCH reads the equation's exposed type |
| select m ∉ equation heads | **rejected** | no equation exposes m (`rowgadt_absentfield`) |
| update ℓ = v | **licensed, no discharge needed** | update is domain-preserving — Section 3.2 |
| insert ℓ ← v | **rejected** | insertion is shape-changing; R-UPD-INS never consults Δ |

Selection is *licensed exactly by the heads of the branch's equations* (`C9`); update is sound *by
construction*; insertion is the shape-changing dual, rejected *conditionally* — a deliberate
position on the extension dial, not a discovery (Section 3.3) — and both directions of the update
claim are mechanized (`C5`, `C15`).

The necessity direction is the paper's negative result: the variant that solves a branch's
equations *globally* (`λρG⁻`) types programs whose exported scheme lies about row domains —
stated, not proved, in Section 4.7 (`C20`), with its mechanism measured in the implementation's own
history. Tier-R is the same argument kept local: a row equation may never move its domain change
out of the branch.

### 3.2 Update is safe by construction

Scoped-label update replaces the **first occurrence** of ℓ and requires it present; it never
extends the row. So under the refinement `ρ ≐ { ℓ : t | ρ' }`:

```
dom({ ℓ : t_v | ρ' })  =  dom({ ℓ : t | ρ' })  =  dom(ρ)   under the equation
```

The branch may return the updated record *at the abstract row* `{ ρ }` — the domains are equal,
no equation is consumed, nothing escapes. Update needs no discharge rule at all: its
compatibility falls out of its semantics, not out of the type system. The dual makes the claim
non-vacuous: insertion *can* change the domain, which is exactly why it may never consult the
store. Both directions are mechanized (`update_reflexive_domain`, `update_accepted_at_rho`,
`insertion_rejected_under_refinement`; Section 4.5, `C5`, `C15`).

### 3.3 Positioning the insertion trade and the update lineage

Insertion is typable in the rows-only world — this paper's rejection exists *only relative to an
active branch equation* (`C4`), and the dial has published settings. **Rémy 1994** types
unrestricted field extension *unconditionally*: `new_a : Π(a:φ;$) → α → Π(a:pre(α);$)`, no lacks
predicate, no presence check; his `with` never requires the field present and imposes "no
constraint between the types of the old and the new values". **Gaster & Jones 1996** dial the same
operation to *strict*: `(l =|) :: (r\l) ⇒ …`, extension under a lacks predicate. **CORELINKS**
types insert by *quantifying presence* over the needed row. Our rule is the fourth position —
*conditional*: unrestricted outside refinement, rejected under an active equation — and the first
account of *why* the condition exists: a discharged insertion is a domain change escaping its
branch. We give up Rémy's expressiveness exactly where it would break refinement soundness.

Record update has the same lineage, and the contrast is the direction that matters (`C5`). Rémy's
update is extension (shadowing; the domain may grow); Gaster & Jones' is restrict-then-extend
under lacks; the Links system derives remove-then-extend — attested in the CORELINKS aside,
not in Links' own FMCO'06 paper, which defines no record update. Ours is first-occurrence
scoped-label replace —
**domain-preserving by construction** — which is what makes update's discharge free. The
novelty is being domain-preserving, not being typable at all.

---

## 4 Metatheory: mechanized, argued, refuted

This section separates what is *proved* (machine-checked in the Lean development: 224 theorems at
`623db03`, by the reproducibility chain's own count — 98 for the row and typing arc this section
is about, 126 for the staging arc of Section 6.7 — zero `sorry`, three explicit axiom parameters —
`Unifies`/`Captures` at `Typing.lean:230,238`, the unifier abstracted as a parameter of the
theory, and `unifies_field_projection` at `Preserve.lean:214`; `lake build` clean at that
commit), what is *measured* (fixtures, re-run in the gate), and what is *argued* (stated with its
mechanism, not proved). The negative result is *stated, not proved*; it is the necessity
direction, and its mechanism is measured.

### 4.1 The architecture: unification as a parameter

The typing judgment is mechanized constraint-based (`Typing.lean`): the rules *emit* unification
constraints against the abstract relation `Unifies R t₁ t₂` and capture equations through the
abstract `Captures R t_p t_s Δᵢ` — no unification algorithm appears inside the rules, and no
substitution is threaded through them. Soundness of the calculus then requires the unifier to be
*sound* (it must not accept inconsistent constraints), not *complete* — which separates the
row-specific obligations from the (undecidable-complete) unifier problem. The store discipline
is visible in the rule shapes: `HasTypeBranches` threads one snapshot Δ; each branch body is
checked under `Δᵢ ++ Δ` with its existentials added to R and its result check run there; the
recursion and the conclusion are back under the bare Δ. The two-tier rule is verdict-indexed
(`Result Δ R t_b t_r v` with `v ∈ {ok, escape}`): Tier-T is a productive case (it re-checks and
may conclude ok); Tier-R is *terminal* — a needed row equation forces escape. The asymmetry is
in the type of the rule, not merely in its premises. Theorems `tier_R_forces_escape`
(`TypingStore.lean`) and `tier_T_ok` (`Preserve.lean`) pin both directions.

**The assumption, named.** The theorems about the typing judgment are conditional on the axiom
parameters — stated, not hidden: the store discipline (`TypingStore.lean`) is conditional on
`Unifies`/`Captures` and on nothing else; the preservation results (`Preserve.lean`) are
conditional on the unifier being *sound* (it must not accept inconsistent constraints) and, for
the plain-selection case, on `unifies_field_projection` (the discharged-selection and update
cases need no unifier axiom). The row-algebra theorems (H1 (`C13`), the domain rule (`C11`/`C12`),
the update theorem (`C14`), both counterexamples (`C10`)) never mention the unifier axioms. The correspondence between the
abstract relation and the implementation's unifier is *measured*, not proved: the gate's registry
(591 checks at `623db03`), the approximation inventory of Section 6.5, and the three-way agreement
of Section 4.7 (`C12`) stand on the same boundary. Mechanizing the concrete row unifier against
these axioms is future work; it would discharge the assumption, not change any theorem's
statement.

**The record rule, and the split it forces.** One rule of the judgment was *implemented* before it
was mechanized: the use-site **record** discharge (`appRecordDisch`, `Typing.lean:671`), the
record-bodied twin of `appDisch`, whose re-unification runs under `Rigid.union R (rigidOfFv τ)`
rather than under bare `R`. The development pins it twice. `appRecordDisch_freeze_necessary`
(`TypingStore.lean:720`) shows the freeze is *load-bearing*: without the union the conclusion
fails, and the falsifier is written down as a checked `example` — the implementation's own unifier
refuses the bare `∀ Q` form at the rigid set that form would need, so no unit can ever discharge
it. And the two readers partition the store exactly: `dischargeType` (`Type/Unify.elm:139`) returns
`Nothing` precisely when the first equation's zonked body is a record, which is `dischargeRecord`'s
(`Type/Unify.elm:167`) case; the one matching site is the rule's only consumer
(`Type/Infer.elm:626`). The **split** the paper must state here, once: the Lean rule is the
*constraint-level* fact, and the gate is the *run-time* fact — `labelenvget` compiles **and runs**
to `52`, so the checker accepts the program and its emitted code reads the right field. Neither is
a type-soundness theorem, because the development has no operational semantics; and what the
theorem does *not* show is that a program the checker wrongly accepted would trap — that half is
the gate's `labelenv_absorb`, the refusal that keeps the freeze honest. Two residues are named
rather than papered over: the freeze's marks are **permanent** for the branch's remainder (a later
binding of a frozen variable is refused, while the Lean conclusion leaves R unchanged — permissive,
and deliberate), and `useDischarge`'s one-level recursion on a *different* rigid variable
(`Type/Infer.elm:659`) has no Lean image in either `appDisch` or `appRecordDisch`, so a nested
discharge has a derivation the calculus does not give it. Both divergences run in the permissive
direction only.

### 4.2 H1 — rewrite/equation commutation, under duplicates

The novel formal content in the surveyed set — no prior system there has the setting (`C1`,
`C13`). A branch's equation `ρ ≐ { ℓ : t | ρ' }` is *consulted* by discharge, which reads the
equation's head; the row rewrite (scoped-label swap) is the operation that exposes a field of a
row. H1 says the two commute, and its hard case is **duplicate labels**: a row may legally carry
a duplicate ℓ *before* the equation's occurrence, in which case the first occurrence — not the
equation's — is what selection must expose.

The five mechanized theorems (`RowGadt.lean`):

- **`h1_find_commutes`** — first-occurrence search commutes with scoped-label substitution:
  discharge-then-rewrite and rewrite-then-discharge agree.
- **`h1_duplicate_shadow`** — a duplicate ℓ before the equation *shadows* it: both routes expose
  the earlier field, never the equation's type. (This case was the open probe; the theorem is
  its confirmation.)
- **`h1_no_shadow`** — with no shadowing duplicate, the equation's head is what is selected
  (the positive counterpart).
- **`h1_head_only_vs_full`** — **the theorem that corrects the spec**: H1 read as "for *every*
  label m" holds only in the **rigid-tail** regime; with a flex tail, the substitution-based
  search recurses into the tail while head-only discharge stops at the head. The weak form is
  what the implementation needs (and what we claim); the strong form is false as originally
  written in the companion spec.
- **`h1_discharge_head_agrees`** — the discharge's head-reading agrees with the full search on
  the equation's own label.

The corresponding probes exist and are pinned: `rowgadt_dup_rebuild` (a full-duplicate rebuild
is *accepted* — the rebuild arm handles duplicate equation bodies) and `rowgadt_dup_fewer`, which
pins the *boundary* of this story rather than H1 itself: it is a rebuild with *fewer* duplicate
occurrences, and it is rejected — the known false reject of the H2-b domain rule, discussed under
the escape coarseness below.

### 4.3 H2-a — store truncation

Truncation is exact and nesting-safe **by construction** — restore assigns the snapshot prefix —
and the construction is mechanized as three theorems (`h2a_truncation`, `h2a_no_survival`,
`h2a_snapshot_is_suffix`, plus `h2a_inner_snapshot_suffix` for the nesting shape: an inner
branch's snapshot is a suffix of the outer store, so restore to a prefix is well-defined at any
depth). `C14`.

### 4.4 H2-b — escape as a domain rule, and the two counterexamples

H2-b is the obligation the adversarial hunt shaped (Section 6.2 states the hunt; here is what it
produced — `C10`–`C12`): *no equation on a variable free in the branch's result type may be
needed to type that result* — including under an alias, which is where the real hole was. The
mechanized results:

- **The domain rule.** `h2b_proper_subdomain` (a refined tail is a proper sub-row of its head),
  `h2b_domain_rejects_tail` (the drop is rejected), `h2b_domain_accepts_rebuild` (the legitimate
  rebuild is accepted), `h2b_domain_shrink`.
- **Exactness, proved.** `h2b_domain_exactness`: the rule is **exact for fresh labels and coarse
  for duplicates** — the boundary is a theorem, not a hedge. The over-approximation is itself a
  theorem: `h2b_overapproximation` proves the *old* syntactic predicate fires on a legitimate
  full-row rebuild — i.e. the old check's false reject was exactly the shape the domain rule
  fixes (`rowgadt_shape_rebuild` now compiles clean).
- **Both counterexamples, mechanized.** The let-laundering hole is closed by
  `h2b_let_severs_occurs` + `h2b_rigid_preserves_occurs` and
  **`H2b_no_quantify_refined_tail`** (a refined tail is never quantified, so its occurrence
  survives generalization — the generalization predicate `GeneralizesRespectsRefined` carries
  the exclusion, and `letR_excludes_refined_tails` / `letR_excludes_refined_body_tails` consume
  R-LET's actual premises). The wildcard sibling leak is
  **`H2b_wildcard_leak_shape`** + `h2b_direct_collapses` (the *symmetric* orientation the old
  check never tested) + `h2b_wildcard_collapses`. `h2b_alias_identifies` covers the
  through-an-intermediate-variable aliasing.
- **The residue is coarseness, not unsoundness.** A rebuild with *fewer* duplicate occurrences
  than the equation body is a false reject (`rowgadt_dup_fewer` errs `cannot unify a with
  {x:Int| a}` — the pinned do-not-weaken fixture). An adversarial battery over duplicate shapes
  (bare tail return, let-laundered tail, wildcard sibling, wrong label, wrong first-occurrence
  type, wrong field type; re-homed in `examples/research/dup-hunt/`) found **no unsound accept**.
  The asymmetry is the useful part: H2 errs safe, and the battery bounds what it is missing.
- **Result-scoping, measured.** The tail-aliasing check is *result-scoped*, and so is the
  obligation: a branch may perform the same flex-tail-aliases-rigid-head identification in its
  body — `select`'s `There` branch does, recursing on the tail — provided the result type does
  not mention the row (`rowgadt_select` stays clean). H2-b as stated is exactly result-scoped;
  strengthening it to "no aliasing anywhere in the body" is refuted by that fixture.

### 4.5 The update theorem and its dual

The positive row result is mechanized (`Update.lean`, reusing `RowGadt`'s row algebra; `C5`, `C15`):
`update_domain_preserving` (update preserves the row's domain: restrict-then-re-prepend of the
existing first occurrence), `update_reflexive_domain`, **`update_accepted_at_rho`** (under
`ρ ≐ { ℓ : t | ρ' }`, update is well-typed at the abstract ρ with no discharge and no binding),
and — the dual — `insertion_fresh_extends`, `insertion_domain_exactness`,
**`insertion_rejected_under_refinement`** (a fresh-label insertion strictly extends the domain,
which is why it may never consult the store), `insertion_shadow_domain_unchanged`. The
restriction side of R-UPD-INS is itself mechanized in the typing arc:
`refinedTailVar_iff_insertionRejected` ties the rejection predicate to the store's refined-tail
lookup, and `insertionRejected_mono_left/right` prove the monotonicity the rule relies on.

### 4.6 Preservation of the record operations

The deadline-grade slice of T2 is mechanized in `Preserve.lean` (`C27`; Appendix B's inventory):
a minimal small-step relation with exactly the two record reductions (selection by
first-occurrence lookup; update by cons-prepend-shadow — the *measured* dynamic semantics:
records lower to association lists and `assoc` is first-match-from-head, the same
first-occurrence discipline the rewrite uses), plus
`record_first_occ` / `record_domain` (the static/dynamic first-occurrence correspondence).
`sel_preserves`, **`selDisch_preserves`** (the *discharged* selection — the refinement-licensed
one — preserves types), `upd_preserves`, and the step-level forms
(`sel_step_preserves`, `selDisch_step_preserves`, `upd_step_preserves`), with
`firstType_subst_rowvar` as the full-grammar restatement of `h1_no_shadow`. The discharged
selection and the update cases need **no** unifier axiom; the plain selection case is conditional
on `unifies_field_projection` (that unifying two record types relates the first-occurrence
types of a common label) — stated as an axiom parameter alongside `Unifies`/`Captures`.

### 4.7 What is argued, and the negative result

**No general soundness theorem exists for λρG** (`C20`). T1 (progress) and T2 (preservation) are
argued, not proved: T1 introduces no new redex shape and its genuinely new obligation — every
selection licensed by R-SEL-DISCH finds its label at runtime — is *carried by* T2's SELECT
clause, which is what `selDisch_preserves` mechanizes; T2's two row clauses are exactly what H1
and the update theorem carry. What the mechanization *does* prove are typing-judgment theorems
— the row algebra, the store discipline (`tier_R_forces_escape` and companions), the escape
rule, and record-operation preservation — conditional on the unifier abstracted as a parameter
(Section 4.1); it does not attempt the whole calculus. We say this once, plainly, and do not
let later sections upgrade "argued" to "proved".

**The negative result (stated, not proved).** Let λρG⁻ be the variant in which branch mode is
replaced by global mode: a branch's would-be capture is solved into θ. Then λρG⁻ types programs
whose exported scheme lies about row domains. For `select` (Figure 1): the `Here` branch's
equation is `ρ ≐ { l : t | ρ₁ }`, the `There` branch's is `ρ ≐ { k : s | ρ₂ }`; sequential
clause checking solves the first into θ, and the second either fails spuriously (the *policy*
shape — today's rigid guard's rejection) or, with the guard removed, silently overwrites — and
the exported scheme `∀ρ l t. Has l t ρ → {ρ} → t` keeps promising nothing about `l`, while the
body's `r.l` was justified by it. The mechanism is measured, twice, in the implementation's own
history: the pre-discharge classic case bound `a := Int` globally at the definition while call
sites kept `∀ a. Expr a → a` — silent wrong code (`evalInt (BoolLit True)` typechecked at `Bool`
and would crash); and the five unsound accepts of Section 6.2 are the same class of defect — a
branch equation that should not survive its branch either escaping it or dying without its occurs
check. So: the discipline
is **necessary** (this theorem-shaped statement, with its mechanism measured) and **sufficient
for every program in the corpus and the designed fixtures** (591 registered checks at `623db03`;
of those, 44 rows carry a staging name — `stage*` and `typedquote_*`, 34 distinct names, some
dispatched by more than one row: the raw hook, the typed quotes, the binder rows
and both flagship routes — and the typing-surface rows are
the fixtures Table 1 in Appendix A names; the three-pass hunt closed
all five unsound accepts (`C10`), and found none
after the final class-level repair) — sufficiency
over *all* programs is **not** proved, and is not claimed.

**Three-way agreement.** The escape boundary is corroborated in three independent places
(`C12`): the
Lean theorem (`h2b_domain_exactness`: exact for fresh labels, coarse for duplicates), the
implementation's own exactness note (the rebuild arm accepts exact field-list matches; the
fewer-duplicate rebuild is a false reject), and the duplicate-shape adversarial battery (no
unsound accept, the one clean accept being the exact full rebuild `e3_swap`). The proof, the implementation, and the
probes agree on both the rule and its boundary — that agreement is the paper's metatheory
story.

---

## 5 The principality boundary

The discipline has a cost, and the cost is *located* — and the location is counterintuitive.

### 5.1 The boundary, stated

Principal types are retained in the fragment we call **P**: programs where every refinement's
target is either (a) a branch-scoped existential — the constructor's own variable, rigid *within*
its branch by R-EXISTS — or (b) discharged inside the branch. Plain row code (no GADT) is the
degenerate case: `f rec = rec.x` infers `∀ r a. { r | x : a } → a`, as Leijen's principality
result says it must.

Principality is lost in the fragment we call **Q**: exactly when two sibling branches refine the
same *signature* row variable and the result type mentions it. In Q there is no principal
monotype. The two clauses of `select` infer monotypes that cannot be unified:

```
select Here  r = r.l              --  Has l t { l : t | ρ₁ } → { l : t | ρ₁ } → t
select There h r = select h r     --  Has l t { k : s | ρ₂ } → { k : s | ρ₂ } → t
```

for distinct `l ≠ k` there is no single row substitution that solves both equations, so the
inferred monotype does not exist — only the *scheme-with-store* reading, which is to say: the
signature `∀ ρ l t. Has l t ρ → {ρ} → t` is **checkable, not inferable**. This is precisely the
locally-abstract-types dependency: rigidity is what makes the signature checkable under
conflicting branch equations, and the signature is not optional in Q.

### 5.2 The measurement, and the inversion

The L3 table (Figure 5): three presentations of the *same access* — read a field justified
by a witness — with the signature *omitted*, all three gate-registered and re-measured:

| presentation | signature omitted | measured |
|---|---|---|
| (i) witness-encoded (`Some w x` + nested witness match) | **inferred** — `Any → String` | `rowgadt_l3i`: run `"3"` |
| (ii) native row + GADT refinement (Figure 1's `select`) | rejected — the sibling equations conflict on the flexible ρ (`cannot unify {k:a\| b} with {\| a}`) | `rowgadt_l3ii`: `err … cannot unify {k:a\| b} with {\| a}` |
| (iii) plain row access (no GADT) | **inferred** — `∀ r a. { r \| x : a } → a` | `rowgadt_l3iii`: run `1` |

**Figure 5.** The L3 principality measurement — three presentations of the same access, the
signature omitted. Source: gate fixtures `rowgadt_l3i`, `rowgadt_l3ii`, `rowgadt_l3iii`
(measured column, re-measured by `tools/osier-numbers.sh`; registered rows in
`tests/elm-fixtures/MATRIX.md`); the P/Q classification is §5.1 above
(`docs/research/row-gadt.md` §5).

The middle row is the boundary of Section 5.1, measured. But the informative comparison is (i)
vs (ii): the *encoded* presentation sits on the **P side** while its *native translation* sits on
the **Q side**. The witness encoding does not merely model rows — **it moves the principality
boundary**. The reason is structural: in the encoded presentation the recovered element type is a
*constructor existential*, rigid within its branch by R-EXISTS, so inference proceeds without a
signature; in the native form the recovered row refines a *signature* variable, which must be
rigid for the sibling branches to agree — and a signature-directed rigidity cannot be recovered
by inference.

We record the history because it is itself evidence: our pre-measurement guess had the two
sides **swapped** (we expected witnesses to lack principal types). The measurement is the
result, and the guess is not published as one.

**The price of the encoding.** The P side is bought at the cost of expressible operations: the
encoded presentation has no update (an HList cons-cell rebuild is not a record update), no
domain restriction, and the absent-field negative — the `rowgadt_absentfield` rejection that
Section 2.4 uses to *bound* what refinement licenses — cannot even be *stated* in it. The
boundary is a trade, not a ranking: the encoding buys inference and loses the operation
inventory.

### 5.3 What position-directed rigidity does and does not move

The rigidity work (Section 6.3) was measured against this boundary and does **not** move it:
`rowgadt_l3ii`'s `select` is *unsignatured*, and a signature-directed rule cannot reach an
unsignatured definition, so the Q-side rejection stands. What the change did flip is the
closely-related bare *HList* form — `hget : Has l t rho → HList rho → t` with no binder, which
conflicted at its recursive `There` call before and now checks clean
(`rowgadt_hget_bare`). The honest reading: the P/Q line sits where it was — a signature is
required exactly where two sibling branches need different equations on a signature variable
whose result mentions it — and the narrow delta (bare `hget` checkable, rigidity systematic
rather than per-branch) is the *structural* value of the change: it closes the
should-be-rigid-treated-as-solvable bug class at its root instead of per case.

### 5.4 A second row of the same shape: rank-2 is checkable, never inferable

The boundary above is about a *row*. The rank-2 surface added since the previous freeze puts a
second row of the same shape beside it, and the paper states it as the same kind of result rather
than as a feature note: **a polytype is checkable where a signature puts it and is never the
inferred type of a definition.** The measurement is four probes, three of them walls, plus the
position set A2b legalized and checked, measured on the landed tree:

| shape | outcome | measured |
|---|---|---|
| one parameter used at two instantiations, the binder supplied by the callee's signature (`use : (type a. a -> a) -> String`, `main = use (\x -> x)`) | **accepted, and it runs** — `g 1` and `g "x"` both type, because each use site instantiates the binder freshly | gate row `rank2_id` → `"1\|x"` |
| the same two uses at rank 1 — `use : (a -> a) -> String`, body `String.fromInt (g 1) ++ "\|" ++ g "x"` | rejected: one monomorphic parameter cannot be both | `err type error at 5:36: cannot unify Int with String` **[M, probe at this draft's hash]** |
| the same, with **no** signature — `f g = ( g 1, g "x" )` | rejected, and by *inference's* own words, not by a rigid guard | `err type error at 3:14: cannot unify number with String` **[M, probe]** |
| a rank-2 argument that selects a record field, at a call made **inside** a GADT branch | refused by the row unifier: the skolem has no equation, and accepting it would let the callee read a field that need not exist | gate row `rank2_branch_neg` → `is rigid (from the signature) and cannot be unified with {x:a\| b}` |
| a **record field** whose type is the binder (`mk : { g : (type a. a -> a) }`, read at `mk.g 1` and `mk.g "x"`) | **accepted, and it runs** — the field's value is checked against the skolemised binder, and each read instantiates it freshly (A2b) | gate row `a2b_fieldpos` → `"1\|x"` |
| the binder at an arrow's **result** (`use : Int -> (type a. a -> a)`, `use n = \x -> x`, used at two types) | accepted — the body is checked against the skolemised result (A2b) | gate row `a2b_resrec` → `"2\|x"`; the flipped `rank2_posrefuse` → `"2\|x"` |
| an annotated **`let`** function (`let f : (type a. a -> a); f = \x -> x`, used at two types) | accepted — the annotation is the binding's scheme, not a comment (A2b) | gate row `a2b_letpos` → `"1\|x"` |
| a record **nested in a tuple** (`use : ( { g : (type a. a -> a) }, Int ) -> String`) | accepted — the tuple arm walks the element into the field seat (A2b) | gate row `a2b_tuplefield` → `"1\|x"` |
| a **package**: a functor's domain whose field type *contains* a binder (`mk : { m : S } -> String` with `S = { twice : type a. (a -> a) -> a -> a }`), applied to an **inline** package literal `{ m = { twice = \f x -> f (f x) } }` | **accepted, and it runs** — the field's value is CHECKED against `S`, so the literal re-enters the record seat one level down and the nested binder is skolemised there; before A3f the same program was `a polymorphic type may not be unified` | gate row `a3f_pkg_inline` → `"3\|x!!"`; the example `a3f_example` → `"3\|x!!\|3\|y/3\|x!!\|3\|y/3\|x!!\|3\|y#3\|x!!\|3\|y"` |
| a **tuple element** that *is* the binder (`( (type a. a -> a), Int )`), a **constructor** argument or result, or a bare **synonym's top** | still refused **by name**, with the reworded position message | ``err …: a `type` binder is allowed only in a function's argument or result position, a record field, or a let annotation`` (`a2b_tuplepos`, `a2b_ctorarg`, `a2b_ctorresult`, `a2b_aliastop`) |
| a `let` that would **infer** a polytype (`f = \x -> x` with no annotation) | refused by name — inference never produces a binder, so no value restriction is needed | `a binding may not be let-generalized to a polytype` (`a2b_letgen`) |

The A2b rows are the gate's own pinned values, re-measured for this unit on the tree cut from
`main @981def5` (the gate's transcript there reads `PASS=748 FAIL=0`; the only source edit is a
comment, and the two bundles are byte-identical before and after it), and the four accepts are
quoted from it verbatim. The package row and the `a3f_*` rows it cites were re-measured on the
A3f-U2 tree cut from `main @7c1dbfe` (that tree's transcript reads `PASS=757 FAIL=0`, corpus
`BYTE-IDENTICAL (170 artifacts = 170 baseline entries)`); its pre-A3f refusal was re-measured on
the same tree by reverting the one dispatch arm in a scratch build — the example refuses
`err type error at 86:5: a polymorphic type may not be unified — annotate the argument ((a -> a) ->
a -> a vs (type a. (a -> a) -> a -> a))`, and the result-seat twin `a3f_pkg_result.elm` refuses the
same message at `26:1`. The pre-A2b refusals in the prose below are quoted at their own hash.

The second and third rows are the honest control: without them, "one parameter at two
instantiations" could be a claim about a program that never *needs* two. The pre-A2 tree could not
even spell the accepted row's signature — `(type a. a -> a) -> String` was `err parse error …
expected '('` (the implementation note's wall P8, measured before the A2 units landed) — and what
survives is the *inference* wall, which is exactly the shape of Section 5's result: a
type-directed rigidity is what makes a program checkable under conflicting demands, and no amount
of inference recovers it. What rank-2 does **not** move is the P/Q line itself: `rowgadt_l3ii` is
still rejected, because a position rule on arrows cannot reach an *unsignatured* definition whose
two sibling branches refine a row. The two boundaries are independent, and both are located.

Position, stated once here because §8 refers to it: since A2b the binder is admitted at **four**
positions — a function's argument domain, a record field, an arrow's result, and an annotated
`let` — and each of the four is a **check**, never an inference. Everything else is refused **by
name**, with the reworded message (``a `type` binder is allowed only in a function's argument or
result position, a record field, or a let annotation``): a tuple element, a constructor argument or
result, and the top of a synonym body (`a2b_tuplepos`, `a2b_ctorarg`, `a2b_ctorresult`,
`a2b_aliastop`), plus a `let` that would infer a polytype (`a2b_letgen`: `a binding may not be
let-generalized to a polytype`). Before A2b the rule was argument-only: that is the state of main
@ab75034, the tip the A2b-U1 landing (9dd9607) replaced, where the same three probes (result,
field, tuple) refused with the then-current argument-only message, and it is what the pre-A2b
`rank2_posrefuse` and `rank2_aliasfield` rows pinned — both are positives now. The remaining
refusals are the parked A2b positions the earlier draft named (§8), not oversights: a first-class
polytype is a different feature, and the checker says so rather than silently dropping the binder
to a monotype.

**The package seat is a second axis on the same table.** The four positions say *where a binder may
be written*. A3f adds the shape where the binder is not written at the position at all but one
level **inside** it: a functor's domain `{ m : S }`, with `S` an ordinary record alias whose fields
carry the binders. `S` is a legal record type since A2b, so nothing in the position rule had to
move — what moved is the checker's **dispatch**: the record seat asked whether a field's type *is*
a `TForall` (`isForall`) and now asks whether it *contains* one (`containsForall`), so a field
whose type is a record of binders is CHECKED rather than inferred-and-unified, and the literal
re-enters the record seat one level down with each nested binder skolemised against its immediate
enclosing record. The measured consequence is one row of the table above and the example
`examples/research/a3f-functors/` (`a3f_example`), whose three applications — a named package, an
inline package literal, and the functor passed as a higher-order argument — print one line, so a
seat that accepted one route and monomorphised another cannot produce it. Two boundaries are
measured with it and stated rather than papered over: WBY's capitalised `{ M : S }` does not parse
(record fields are lowercase-only, so the surface is the ordinary record spelling), and v1 is
**non-dependent** — a functor's result type may not mention its package's fields. The package seat
is the *type-level* half of WBY's functor story; the given re-elaboration that would splice package
applications instead of dictionaries stays parked (`docs/implicits.md` §3/§6).

---

## 6 Implementation and measured correspondence

The discipline is not a paper design with a sketch: it runs inside a real checker. The substrate
is an Elm-family compiler with Hindley–Milner inference over Leijen scoped-label rows (the
pre-existing `osier-compiler/src/Type/*` tree: unification with a row-rewrite, let
generalization, an eight-library corpus and a self-host track). The change is contained to the
pattern path and the unifier state; lowering and codegen are untouched (types are erased) — nor
was the interpreter back end, while it existed.

**How the evidence is produced.** Everything below is *measured*, and every claim names the class
of oracle it rests on; the classes are complementary rather than ranked.

- **The fixture gate is the oracle.** Every designed program the paper cites is a registered
  check of one gate, and the complete registry (`tests/elm-fixtures/MATRIX.md`) is *generated*
  from the gate's own registration calls and staleness-checked
  (`tools/gen-fixture-matrix.sh --check`). The count moves with the tree: **591** registered
  checks at `f6a9d6b`, the tree this section is drafted on (the Number-freeze note at the head of
  this draft is the 2026-11-27 freeze, `123f0f1`; the difference between the two is the freezes
  recorded since, not a regression). A row outranks a session record —
  where a memory node and a gate row disagree, the row wins.
- **The byte-identity corpus invariant** (below), the design's non-regression evidence, plus the
  unit suite that pins the checker's internals by name — **1,753 assertions** at `72daaa3`.
- **The emitted artifact checked decidably** (§6.6): the frame contract is a property of the
  emitted frame, not of the source, so it is decided by a validator over the `.ssa` text and, in
  a pilot, by a Datalog analysis over an exported fact set — the class of check that costs
  seconds per artifact rather than a recompile of the world.

One command reproduces the first two and the Lean build from a clean checkout
(`tools/osier-numbers.sh`: it rebuilds the compiler, runs the gate, checks the corpus
byte-identity, runs the unit suite, builds the Lean project, and re-derives the `runTask` branch
recount of §6.4); the validator and the Datalog pilot have their own harness commands (`tools/midcval/gate-sweep.sh`,
`tools/midcval/souffle/gate.sh`), documented in §6.6. Every number this section prints was produced by one of these instruments on a named
commit, and the planning spine's row numbers (`C`*n* for the row/GADT arc, `S`*n* for the staging
arc) are cited per subsection: they name the evidence, never a measurement.

**The number-freeze rule.** A count that moves with the tree is never the claim; the claim is the
invariant the count measures, and the count is quoted with the commit it was taken at. Two
freezes in this paper therefore differ without a regression between them: the gate registry is
**809** at the lens freeze (`ecd6ba7`, §8's number freeze) and **591** at `f6a9d6b`;
VAL-REMOVAL's V3 deleted the JavaScript backend's value representation and, with it, that
backend's **234** registered rows (the unit's own record: 824 → 590, and 591 at this tree — the
registry's own dump is the authority). A referee who counts the tip's rows gets a smaller number
and the same corpus.

The artifact tag `osier-paper-artifact-1` (annotated; it dereferences to the commit it was made
on) predates the final commits, which touch the documentation, the gate and reproducibility
scripts, the generated fixture registry this paper cites, and the codegen backend, whose ZINC
interpreter was retired; the counts printed here are the current tree's, not the tag's, and the
Appendix A correction records both.
The implementation was split out of the host project that previously contained it: the import
brought the tree across from the host's then-HEAD, eight commits ahead of the freeze tag
marking the pre-adversarial-pass baseline, with two further host-side commits following; the
language was later removed from the host and the UI parked. The arrow-spelling GADT parser fix,
the equation-lifecycle repair, and the lambda-lifting pass all post-date the freeze tag.

**A substrate fact, recorded as an artifact datum.** The substrate's local `let` is
*sequential-only*: a local function cannot see its own name, so a self-recursive local helper
fails `type error … unknown name: f` (raised by the checker, before lowering). The compiler's own
`Type/Exhaustive.elm` (its `resolveScrutinee`) hit this while the compiler's sources were being
made self-hosting; a frontend lambda-lifting pass now hoists recursive local groups to the top
level (`osier-compiler/src/Frontend/Lift.elm`), with the VM substrate untouched —
no new instruction and no collector change, which is why a frontend pass was chosen over a
VM-level `letrec`. It is recorded as a measured datum about what the substrate is and what the
artifact needed, not as a contribution.

**The non-regression invariant.** The corpus — the compiler's own eight core libraries, the
prelude, and the runtime, as compiled artifacts — must be **byte-identical** before and after
the change: the **196** compiled artifacts match a committed sha256 manifest entry-for-entry, and
a re-freeze is attributed rather than waved through (the latest moved 151 of 196, and in every
one of the 151 the only differing defun was the runtime's `gcInit`, whose only semantic delta was
one instruction — the block map's 16-byte reserve; Section 8 records an earlier batch check's
dedupe defect, real when it was measured and repaired before that freeze landed).
This invariant is what makes the discipline's addition safe to *adopt*, and the design pays for
it deliberately: the historical inference path remains primary; the new machinery (branch-local
capture, discharge, the declaration-directed retry) engages only where the historical path fails
— so every pre-existing diagnostic is unchanged by construction. The regression gate passes
**591/591** (the designed-fixture matrix with expected outcomes is Table 1 in
Appendix A, the complete generated registry is `tests/elm-fixtures/MATRIX.md`, and the gate
is `tests/elm-fixtures/run-elm-gate.sh`), and the unit suite **1,753** assertions.

### 6.1 What the build surfaced: kinds

The first four implementation blockers the build hit were all *pre-existing substrate defects*
(`C23`; `C26` records that three of the four were kinding), reproducible without any GADT, and
**three of the four were kinding defects**:

1. ADT generics were forced to `KType`, so a generic used at a row-tail position mis-kinded
   (`Has l t ρ` with ρ used as a record tail). Fixed by kinding generics from their use
   position.
2. Kind inference by first *use* position then broke the other source order — the same
   declaration mis-kinded depending on whether the tail use preceded the index use. Fixed with
   a row-tail **prescan** that binds record-tail names to `KRow` before conversion
   (`collectFileTypeKinds`).
3. The unifier had no path for a bare `KRow` variable against a record type — exactly the shape
   a GADT constructor's result index produces. Routed to the row binder in **branch mode only**
   (the global path keeps its historical behaviour; the bare-`KRow`-vs-record gap is still
   measureable outside branch mode — see the `read` reducer in Section 1.4).
4. A flex-alias wrapper bug: the flex row variable was bound to the record *wrapper* rather
   than to the variable, so a rigid variable meeting its own alias was rejected. Fixed in the
   identity case.

The finding generalizes: **a calculus without explicit row kinds cannot predict where a real
implementation breaks.** The declarative spec states the kind of every declaration; the
implementation *elaborates* it from the surface (because the surface has no kind annotations),
and the elaboration rules were built precisely because first-use inference mis-kinded
order-dependent programs. This is why λρG carries kinds in its syntax (Section 2) rather than
as a periphery.

### 6.2 The escape check's evolution — the section's centrepiece

The branch-result escape rule (Section 3.1's Tier-R) went through three measured stages
(`C10`–`C12`), and the stages are the paper's honesty about its own metatheory.

**(1) The first check was syntactic** — a tail-occurrence test in one orientation: reject when
the refined row's *tail* variable appears in the body's type while the *head* appears in the
expected result. It was sound on the shapes its author considered.

**(2) The first of three adversarial passes found two programs the check accepted that are
unsound** (both are now gate-registered compile errors, `rowgadt_escape_launder` and
`rowgadt_escape_wildcard`; both programs in full, verbatim, are Figure 6):

- **Let-laundering.** The `Here` branch refines `ρ ≐ { l : t | ρ' }`, the scrutinee is an
  `HList ρ`, and the branch returns its tail — laundered through a `let` (Figure 6a).

  `let`-generalization *quantified the refined tail* ρ', so the use of `ys` instantiates a
  fresh variable with no link to the tail; the occurrence test sees nothing; the fresh variable
  then legally aliases the rigid head. The returned list is missing field `l` — an unsound
  accept (the pre-fix checker compiled it clean).

- **Wildcard sibling leak.** The refining branch returns the tail while a wildcard branch
  returns the full row (Figure 6b).

  The shared case-result variable lets the wildcard's full-row result unify *tail := head* — a
  legal flex alias — zonking the tail away before the clause-level check runs. The check had
  been written in one orientation only; the sibling branch smuggled the identification past it.

**(a) Let-laundering** — verbatim from `tests/elm-fixtures/rowgadt_escape_launder.elm`
(lines 11–31):

```elm
type Has l t rho
    = Here : Has l t { l : t | rho }
    | There : Has l t rho -> Has l t { k : s | rho }


type HList rho
    = HNil : HList {}
    | HCons : t -> HList rho -> HList { l : t | rho }


escapeBad : type l t rho. Has l t rho -> HList rho -> HList rho
escapeBad h xs =
    case ( h, xs ) of
        ( Here, HCons _ rest ) ->
            let
                ys = rest
            in
            ys

        ( There h2, HCons _ rest ) ->
            escapeBad h2 rest
```

**(b) Wildcard sibling leak** — verbatim from `tests/elm-fixtures/rowgadt_escape_wildcard.elm`
(lines 11–27):

```elm
type Has l t rho
    = Here : Has l t { l : t | rho }


type HList rho
    = HNil : HList {}
    | HCons : t -> HList rho -> HList { l : t | rho }


escapeBad : type l t rho. Has l t rho -> HList rho -> HList rho
escapeBad h xs =
    case ( h, xs ) of
        ( Here, HCons _ rest ) ->
            rest

        _ ->
            xs
```

**Figure 6.** The two stage-(2) counterexamples. Pre-fix, both compiled clean (unsound
accepts); post-fix, both are gate-registered compile errors, `err escaping row equation …`
(Table 1).

**(3) The rule is now domain-based**, and the domain rule is what the mechanization proves
sound. At a branch result whose unification fails on a refined rigid row head, the check decides
on the *domain*, not on syntactic occurrence: **drop** (the unification newly identified the
tail with the head — `dropIntroduced` compares the tail-reach before and after this step) →
reject; **rebuild** (the presented row unifies with the equation's body, and the head does not
occur in it) → *accept*; anything else → reject (code seats: `tailReachesHead`,
`dropIntroduced`, `rebuildMatches` in `Type/Infer.elm`). The rebuild arm is what makes the rule
*complete enough to be usable*: returning the scrutinee rebuilt — `HCons x rest` at
`HList { l : t | ρ' }`, whose domain equals the head's under the equation — is a *legitimate*
return that the syntactic check false-rejected (`rowgadt_shape_rebuild`, clean). Both fixes and
the rebuild acceptance are pinned; six further must-error escape shapes were re-verified after
the change.

**The two passes after the escape check.** The escape rule was only the *first* adversarial
target. A second pass attacked the checks *as they ship* — the previous pass had only ever
attacked the rule it replaced — and found two more unsound accepts. **CE-1**, a `dropIntroduced`
scoping bypass: the body pre-aliased the refined tail to its head *before* the result unify,
outside the window the check observed (`rowgadt_ce1_prealias`). **CE-2**, a bare-variable
scrutinee over-generalisation that also hit *plain ADTs*: matching a bare scrutinee lifted and
then dropped its index equation, over-generalising to `∀a. a → r` and over-refuting the sibling,
so `f B` compiled clean and crashed at runtime (`rowgadt_ce2_barevar`; the same defect in a
non-GADT form, `rowgadt_ce2_plain`). A third pass attacked the *coercion surface* — the Tier-T
result-unify path the whole two-tier rule rests on, which had been assumed correct rather than
tested — and found the most serious accept so far: a **wrong-typed value**, not a crash.
`MkBox : a -> Box (List a)` with `get b = case b of MkBox v -> v` accepted `get (MkBox 3)` at
`List Int` while its value is the `Int` `3`, because the flex→rigid alias bound the equation
`a ~ List a` without ever occurs-checking it (`rowgadt_ce3_fieldalias`). A per-shape guard
(`refinedTargetAliasedBy`) closed that one shape, but a review found **three bypasses** of it —
the alias forming inside a tuple, before the result unify, and through a `let` — each compiling
clean and printing a wrong-typed value. The real cause was the **equation lifecycle**: a pending
`KType` equation must be occurs-checked before it is discarded or a result accepted; the repair
(`pendingTypeOccurs`) does exactly that, and all three bypasses now error `infinite type`
(`rowgadt_ce3a_tuple`, `rowgadt_ce3b_prealias`, `rowgadt_ce3c_let`). In total: three passes,
five unsound accepts, one class-level repair.

The stage-(2) lesson is methodological and worth stating: the hunt was run *before* the
mechanization, and H2 as first conceived was the wrong shape of lemma — a statement constraining
only the branch-result unification cannot see the let-form leak. Had the theorem been proved
first, it would have enshrined a property the implementation did not enforce. Section 4 gives
the mechanized form of both counterexamples (`H2b_no_quantify_refined_tail`,
`H2b_wildcard_leak_shape`) as part of the metatheory, not as an appendix.

### 6.3 The `type a.` surface and the too-general police

The surface prefix `type x̂₁ … x̂ₙ.` names the signature quantifiers that are **rigid while the
body is checked**; unnamed quantifiers stay flexible, and soundness is restored *after* the body
by the **too-general police** — a re-check that skolemizes the declared scheme and unifies it
against the generalized body type, rejecting "annotation is too general". The measured
asymmetry is exactly the design's prediction: the binder'd `select` checks; the same body
without the binder is rejected — either by the conflicting-equations failure
(`cannot unify {k:a| b} with {| a}`, `rowgadt_l3ii`) or, for classic GADTs, by the police ("annotation is too
general"). Rigidity is the mechanism; the prefix is its surface.

**Position-directed rigidity.** A signature variable at a *direct GADT-index position*
(`Has l t ρ`, `Expr a`) is rigid whether or not the surface binds it: the checker collects the
file's own annotated-result constructors and their index variables
(`collectGadtNames` / `gadtIndexVars`) into the scheme's bound set, so `hget : Has l t rho ->
HList rho -> t` — with **no** binder — now checks identically to its binder'd form (this
specific program flipped from rejected to clean and is pinned: `rowgadt_hget_bare`). The
measurement was honest about its own narrowness: bare `select`/`eval` *already* compiled clean
(the per-branch index lift covered them), and the principality boundary of Section 5 does **not**
move (`rowgadt_l3ii` is an *unsignatured* definition, which a signature-directed rule cannot
reach). The value of the change is structural — it closes the recurring "should-be-rigid variable
treated as solvable" bug class at its root, and it is what makes the refutation guard of
Section 1.4 sound at a *bare* index (`refutbare`).

**The let-generalization hole, found by a probe and fixed before the feature landed.** R-LET as
this paper states it (§2.4) generalizes "the free variables of the bound type not free in the
environment". The checker did not do that, and the gap was *unsound*, not merely imprecise: a
`let` alias laundered a lambda-bound parameter's type variable — **including a rigid
`type a.`-bound one** — out of the environment's free-variable set, so this compiled:

```
use : type a. a -> String
use x = let y = x in String.fromInt (y + 0) ++ "|" ++ y
main = use 7        -- printed "7|7": one rigid `a`, used as a number AND a String
```

and the `(a -> a)` variant printed `"2|94909591433569"` — the `+ 1` applied to a String pointer,
an ill-typed program accepted at native speed. The mechanism was two lines: the let's avoid-set
(`scopeFreeVars`) read each in-scope scheme body **un-zonked**, and a lambda parameter's scheme is
`monoScheme (TVar v)`, whose substitution image hides the signature's variable; and
`generalizeLet` filtered by that list alone, never consulting the unifier's rigid set. The
controls are what made it a finding rather than a guess: the *same* body without the `let` refused
with `cannot unify Int with String`.

The fix was its own unit (U0), landed before the rank-2 checker for a reason the paper can state:
rank-2's skolem-escape argument rests on that same path. Two lines of defence went in — the rigid
set joins the avoid-set, and the avoid-set becomes alias-aware (one zonk level) — with two
red-first negatives (`letgen_rigid_launder` → `cannot unify number with a`;
`letgen_alias_launder` → `cannot unify Int with String`). The honest cost, measured: the
corpus baseline was re-frozen because the fix's own restriction changed **31 of 167** artifacts —
14 census-comment-only (equal body hashes) and 17 *mono-clones* (a formerly over-generalized
`let` is now monomorphic, so the specialiser clones an instruction-identical body under a new
symbol name) — with every one of those 31 rows green and no pinned value moved. This is the one
place in the paper where a *soundness* bug was found in the corpus's own compiler rather than in
a designed fixture, and the discipline that surfaced it was the rank-2 planner's re-measurement of
its own walls.

### 6.4 The compiler's own effect interpreter

**An artifact datum, recorded as such.** The `Task` type now declares only the effects its host
can perform — the ten UI effect constructors and the `Key`/`Mouse` types left the language and
park in the host project pending a UI redesign — and an effect the host does not implement
fails loudly and terminates, pinned by a hand-crafted-bundle gate check (`unhandledtask`). It is
recorded as a datum about what the artifact now is, not as a contribution.

The acid test is not a fixture but the compiler's own `Runtime.runTask` (`C17`) — the free-monad
interpreter for its 20-constructor effect type, historically a *trusted body* (a function the
checker skips, with a lie for a type). The trusted comment stated its own retirement
precondition: kept trusted "until the per-ctor result table can drive a checked interpreter".
The machinery of this paper is that table's typability condition, so we tested it.

**The precondition was met, mechanically.** The 20 per-ctor result annotations
(`TaskExec a : Task x (Int, String, String)` — real source syntax in `Runtime.elm`, migrated
from a hardcoded table) were proven behaviour-preserving by *two independent oracles*: the
inferred constructor schemes were byte-identical before/after the migration (20/20), and the
full corpus compiled byte-identically.

**And it was not sufficient — a fail-fast artifact.** Un-trusting `runTask` (removing it from
the trusted list) reports exactly *one* error, at `TaskExec`, and stops: a checker that halts at
the first error cannot see the branches behind it. Masking each failing branch in source order
to reveal the next (a reproducible bisection script, `tools/osier-recount-runTask.sh`, which
edits only a scratch copy and asserts every step's expected error) gives **four** failing
branches — so the honest count is **16 of 20 branches check honestly**, re-measured at `af271da`
by the recount script, and the earlier "29 of 30" figure was this fail-fast artifact (in the
30-constructor era, before the UI effects left the `Task` type). The four, named:

| branch | failure | class |
|---|---|---|
| `TaskExec` | payload `a` vs `execPlanPrim : List a → List b` needs `a ≐ List a` | **defect**: a dynamic cast |
| `TaskNow` | `Ok 0` number literal hits flex-marker conflict before discharge fires | **defect**: literal handling |
| `TaskQuit` | un-annotated nullary; body `Ok ()` vs abstract index `a` | **design**: deliberate generalization |
| `TaskStat` | result is a *closed record*; the Tier-R over-approximation refuses any record body | **defect (known)**: Section 4's coarseness |

One of the four is *design, not defect*: `TaskQuit` is the one constructor the annotation table
deliberately left generalized, and the bisection's own terminal signal proves the list is closed
— after masking the fourth failure the trivial fixture compiles **clean**, the no-fifth-branch
evidence. The composition of the holdouts moved, and the paper says so rather than reading the
new figure as a code change: `TaskGuiPoll`, the second deliberate holdout of the 30-constructor
era, left the `Task` type with the UI effects — and with it went the old terminal signal (a
`Tea.GuiEv` call-site cascade at a `Task.perform` use), which was the earlier evidence that
annotating the generalized constructors would break their callers' deliberate polymorphism. The
count has one stated condition: it is taken under a `type x a.` binder (the committed signature
has none; without the binder the flexible index is bound by the first concrete-result branch and
the later branches cascade — the discharge being measured requires the rigid index). The
condition is printed by the recount script, not hidden.

**The residue is a representation problem, not a refinement one.** `TaskExec`'s payload is
typed `a` — the constructor's existential, absent from its result — while the runtime value *is*
a tagged list; no refinement of an abstract variable expresses `a ≐ List a`. The honest fix is
a surface change (type the payload `List a`), not more type theory. The rest of the trusted
list decomposes the same way: the remaining trusted bodies are lies of *representation* (the VM
value is uniformly typed; `compare` introspects it), not of refinement. An experiment with an
honest `Value` datatype (`probeA`/`probeA2` in `examples/research/`) confirms it: with honest
constructors, the `compare`/`decode*` bodies type-check clean, and a deliberately wrong body is
still rejected — the checker's discipline is intact; what is missing is an honest datatype, not
an equation.

### 6.5 The measured correspondence to the calculus

Where the implementation approximates the declarative rules (the calculus's own [U]/[S]
inventory, compressed; spine rows `C12` and `C24`):

- **The two-pass retry — [S], soundness-neutral.** The implementation checks a signatured
  declaration's clauses bottom-up, and only on failure with a directly-case body retries
  declaration-directed (each branch against the declared result, each with its own discharges).
  The *declarative calculus has only the declaration-directed rule*. The retry accepts a
  subset: the canonical evaluator wrapped in a `let` is spuriously rejected
  (`gNeg_letcase`, re-homed and re-measured: `cannot unify Bool with Int`). No completeness
  claim is made for the retry path.
- **Per-file kinding — [U, weakly].** ADT generic kinds are collected per file, so a
  cross-file bare row parameter could kind as a type variable (turning a row equation into a
  type equation Tier-T would discharge). Unexercised by the corpus and fixtures; stated as an
  approximation.
- **The duplicate-label coarseness — [S], proved and pinned.** The rebuild arm requires an
  *exact* unification with the equation body, so a body rebuilding with fewer duplicate
  occurrences is a false reject (`rowgadt_dup_fewer`, with a do-not-weaken comment); the
  domain rule's exactness boundary is a theorem (`h2b_domain_exactness`, Section 4).
- **Trusted bodies and surface restrictions — [S].** The fixed trusted list is modelled as an
  escape, not a rule; the surface has no type-level strings; record literals are closed (an
  open row can only be *named*, never constructed); `{ | ρ }` bare-open does not parse; the
  update base must be a local variable.
- **Exhaustiveness and refutation — [S], an addition.** The calculus's case rule now carries a
  compile-time exhaustiveness and refutation check (`Type/Exhaustive.elm`): a missing possible
  arm is an error; an impossible arm under the branch equations is refuted and not required.
  The check's own boundary is measured and pinned: refutation fires only at a concrete or
  binder-rigid index (`refutbare`); a *pre-existing* false positive for unsignatured nested
  patterns (`Just (a, b)` vs `Just _`) remains, and is not a soundness issue.

### 6.6 Runnability, and the emitted artifact as a checkable object

The `compile_clean` gate check asserts only that compilation *succeeds* — it never runs the
result — so a lowering or arity bug in the GADT path was invisible for the whole project, until
one was found: a GADT constructor in the arrow spelling `C : A -> B -> T` parsed with
`arguments = []`, so the lowerer emitted an arity-0 constructor and *applying* it crashed
(`apply non-callable`), while the type checker was happy because the result annotation is a
function type. Seven GADT fixtures were converted from `compile_clean` to real `run` checks with
pinned outputs — `rowgadt_eval` `[cons 1 . true]`, `rowgadt_het` `"hi3"`, `rowgadt_l3i` `"3"`,
`rowgadt_l3iii` `1`, `rowgadt_fsm` `"open:42"`, `rowgadt_fsm_nested` `"open:42"`, `refutpos`
`5` — so the gate now *executes* the GADT path, and this arity class is a regression fixture
rather than an invisible gap.

**The frame contract, decided rather than tested.** A green run still says nothing about a class
of defect the source cannot express: a value live across a collecting call, an unscanned slot
holding a pointer, or a defun that passes a frame-derived address without a frame are properties
of the emitted frame, not of the source. The artifact therefore carries a second checker over the
emitted QBE IL, `midcval`, whose invariants are each decided on the text alone — **R1** every
temp live after a safepoint is rooted in a slot the collector scans, **R2** every scanned slot
holds a value-origin word or the constant zero, never a raw or unboxed one, **R3** a frame-free
defun reaches no safepoint under a deny-by-default call-graph fixpoint, **R5** every slot
reference lies inside its frame's geometry, **R6** enter/leave balance — with **R7** a *warning*
(a defun framed that the fixpoint says cannot collect is a perf finding, not a violation). Its
soundness theorems are proven **once**, in a Lean file that never runs: nothing is proven per
run and nothing is searched for, so the exit code is a decision rather than a proof search. The
trust base is stated with the tool — the input is the `.ssa` text and nothing else
(deterministic, and frozen in the corpus baseline); the frame ABI constants are axioms, and an
emit whose prologue does not match them is **refused** rather than accepted vacuously. It is
width-parameterized (the 24-byte header is the same at both widths; the slot stride is 8 or 4)
and it **sniffs** the width from the emit's own `type :val` line, refusing a caller's flag that
disagrees, so a 4-byte slot store in a file claiming `{ l }` is a refusal rather than a quietly
wrong verdict.

It runs as a phase of the fixture gate — every artifact a gate run emits is judged against a
frozen per-artifact baseline, and a rising count, an unnamed artifact, a refusal, or a verdict
that differs from the baseline fails the phase, while a *falling* count is what the analysis
units are for. The first real run is a dated measurement: at `77e5312`, **256,800 rows over 151
of 196 artifacts** (R1 130,737 / R2 115,946 / R3 10,117 / R5 0 / R6 0), zero refusals, with 45
artifacts tallied non-IL because they are the gate's `err` payloads and have no frame to check.
The triage is part of the result: the R1 rows on a value held in a register across a collecting
call *inside a runtime seat* are a known imprecision (the origin table cannot resolve a `q_*`
word there, so the row ranks rather than convicts); the R2 rows on a slot written by a `blit` out
of a temp are a known gap; and the 10,117 R3 rows are a **pre-existing emitter finding** — an
unscanned defun keeping a value temp live across a call, open in the emitter and not the
validator's to fix. R5 is 0 on the 64-bit corpus and 6 on a 32-bit emit, all real: at word width
4 the emit writes 8-byte `l`-class words 4 bytes past `alloc8 16` regions in two GC array scans.

**The same contract as a Datalog analysis, as a pilot.** A second, opportunistic stage asks
whether that class of check can run over an exported fact set instead of a hand-written walk:
`midcval --facts` writes one relation per fact (per instruction, per slot write with its width
and clearance, per call, per heap-derived temp, per live-word bump) and one Soufflé program
decides the live-prefix contract the lowering pass computes from source — so a disagreement is
the pass's blindness, named per `(defun, block, instruction, slot)`. It is wired as an **optional
stage**: no gate phase calls it, and the Lean invariants are untouched. It is gated two-sided —
the current emit must pass with zero rows and the pre-fix emit must fail — and measured on the
artifact the class was built to catch, `Vecfill.fill` at word width 4: **0 rows** on the current
emit against **2,451** (2,003 of them value-slot writes) on the pre-fix emit at `3d75abd^`;
corpus-wide, **0** against **305,153**. The cost is the honest half of the claim: 5.4 s per
artifact (0.4 s to export the facts, 5.0 s for one `souffle` process), a corpus in about
2 m 15 s at `CHECK_JOBS=8` on a 32-core host (roughly an hour of serial `souffle` CPU; the
numbers are the w32 emit's 129 IL artifacts) — seconds per artifact, not "seconds over the
corpus", which would need one aggregated fact set and one process, and that is not done.

**What neither proves.** The wording guard is stated with both tools and holds here: the
validator checks the frame contract on the emitted text, never the mid-c source, and it does not
check that the lowering is semantically faithful — **a GC-safe miscompile passes**, which is the
differential gate's job. Neither mechanism is a proof that the compiler is correct, and neither
replaces §4's typing development.

### 6.7 The staging half: the typed-quote discipline in the checker, and the flagship

Section 4's mechanization is a statement about λρG; this subsection is where the staging half
becomes *measured* (`S6`–`S11`, with `S10′` the typed route's own pin). Two routes exist, and the
paper keeps them apart deliberately.

**The typed route puts the discipline in the checker.** A template written `.[ e ].` is a
`Code ctx τ` — a builtin arity-2 type former, so `Code Int` and `Int` are different types and
`typedquote_notstring` pins that they never unify, and its *first* index is a record type recording
the labels the body's code still needs (`{}` when it needs none, with `Code τ` as sugar for
`Code {} τ`, one definition, so the two spellings cannot drift). Its body is checked at the
**ambient store** Δ₀: the store as it was before the nearest enclosing GADT branch. A splice `.~e.` inside
the template is *site* code, typed at the site's own store, and must have type `Code τ'`, which
the hole then carries; a splice whose type is `Label l` is a **label reference**, and the quote's
context must have the label (`ctx ~ { l : a | β }`, unified at the body's store) — which is why an
open quote's context is *bound* by its references and closed only by a binder:
`.[ .\( Label "x" ) -> e ].` types the body under `{ x : a | β }` and splits the context at the
site store, answering `Code { | β } (a -> τ)` — the function type is real, because the residual is
a lambda —
and `render : Code {} a -> String` is the only door from code to text. The two-store rule is
exactly the calculus's, not an approximation of it:
the store the branch built is unavailable inside the template, and if the body typechecks *only*
under the branch's store the checker refuses it **by name** —
`this template needs a branch-local refinement: … CodeResult tier_R, the terminal escape`
(gate fixture `typedquote_escape`). That is the calculus's §9.2 counterexample — mechanized as
`staging_escape_counterexample`, with `payload_untypeable_ambient` giving the other half, and
`clean_rejects_escape_through_a_binder` the same refusal under a binder —
stopped at the surface rather than proved untypeable on paper, and the
refusal is *fail-able* in both directions: with the ambient-store swap removed from
`inferTypedQuote`, the same fixture compiles clean and emits a real artifact; restored, it is
refused, and the two payloads differ. The gate also pins the accepting side — a template outside
any branch, over an ambient variable, and inside a branch that does not use the refinement
(`typedquote_clean` → `40 + 2`) — and the splice's type rule (`typedquote_badsplice`).

**What the typed route does not do, stated as measured fact.** It has **no lifting**: `.[ n ].`
yields the *text* `n`, not the value of `n`, because the template's pieces are source slices and
v1 has no printer from values into code. So the mini typed staged interpreter *typechecks* and
prints `(n) + ((n) + (n))` (`typedquote_mini`) — a checker result, honestly pinned as such, not a
correct compiler; a residual carrying a `Code Int` leaf prints `(1) + ((2) + (3))`
(`typedquote_residual`). tier_T has no arm either, so a body needing a branch-local *type*
equation is refused as an ordinary error — **stricter** than the calculus's §9.3, which proves
tier_T admissible; stricter is sound, and we say which direction the gap is. It *can* drive the
`--stage` hook — not by coercing `Code τ` to `String`, which does not exist, but through `render`,
so the typed route's generator is a raw template whose pieces are `.~ render (compile p) .` and the
discipline the hook enforces is still re-parse plus re-typecheck of the emitted text (Section 8).

**The flagship runs on both routes, and the economics are measured on the raw one.** The DSL has
five constructors (lit, var, add, lt, if) with static programs as ordinary values; a generator
walks a program and emits the text of a module, which the driver compiles at build time
(`--stage`), re-parsing and re-typechecking it as any source. Three properties are *gated*, not
asserted: the staged and generic executions of the same program set answer the same pinned line
(`3:10:7:104:9:true:512256000`); two `--stage` runs write byte-identical text; and the module the
hook wrote is byte-identical to a committed 2,466 B expected file. The economy is *re-runnable*,
not gated (`tools/osier-staged-interp.sh`, re-measured at `6981004`): the staged artifact
is 1,956,816 B against the twin's
2,051,254 B (−94,438 B, −4.60%), carries **zero** `StagedDsl` symbols (298 functions, against the
twin's 74/35/15 and 318) — the interpreter machinery ran at compile time and is simply gone — and
runs at 6.73 ms against the twin's 257.62 ms, a 38.3× ratio on that session's seven runs a side.
That fourth reading is printed **with a caveat rather than folded into the spread**: since the
typed route landed, the twin evaluates a token it ignores once per benchmark call (its function
count moved 317 → 318), so its side of this ratio moved for a reason that is not the staging
discipline. The spread the paper claims stays 41.0× (de Bruijn, N=7), 39.6× (label witness, N=9)
and 40.8× (merged main, N=7) — one property measured in three sessions, printed as a spread,
never as a single number.
The .ssa half is *runtime-dominated* (about 2.1 MB of each artifact is the mid-level runtime), so
this is not a code-size optimisation: a specialized residual is O(program size) and an interpreter
is O(DSL size), and the .ssa number is the honest place to see that.

**The typed route's own pin, and why it is a different file.** Staging all six programs through
typed quotes cannot reproduce the raw route's text byte-for-byte, and the difference is structural,
not a defect: a *checked* binder is a `Code ctx τ` value — an expression — while the raw pin's
binders (`answer5 x y = (x + y)`) sit on a definition's left-hand side, inside a text template the
checker never sees. So the typed residual is lambda-shaped, with its own pin
(`expected/stagedtyped.module.txt`, 2,479 B; `answer5 = (\x -> (\y -> (x + y)))`), and the two
routes are tied together by an **oracle** rather than by byte-identity: a native binary compares
the typed route's text with the raw generator's, program by program, and requires exact equality —
for a closed program the two are identical, and for an open one the typed text is the raw text's
*body* under exactly the wrapper the binder emits (`(\x -> … )`, two wrappers for the two-label
program), so no byte *inside* a body may differ. The gate pins the whole set: the typed route's
staged execution answers the raw route's full line (`stagedtyped_main` →
`3:10:7:104:9:true:512256000`), its residual is byte-identical to the 2,479 B pin
(`stagedtypedtext`), two runs emit byte-identical text (`stagedtypeddet`), the oracle answers
`p1=ok:p2=ok:pb=ok:p3=ok:p4=ok:p5=ok:bench=ok` (`stagedtypedoracle`), and an open program with **no
binder** is refused by the *checker* at stage 1 — `open code cannot be rendered: bind x first`
(`stagedtypedopen`) — so the licence is the binder, measured. The typed route's timing and `.ssa`
size are **not** measured: the economic instrument compiles the raw route only, and the paper does
not attribute the ~40× to the typed path.

**The label witness, and the one thing we do not claim.** The DSL's variable witness is the row
witness `Has l t rho`, and `Var` carries a `Label l` term — so the generator's name source is the
*label*, and the residual's variable names are the program's row labels, pinned byte-for-byte:
`answer5 x y = (x + y)` is a line of that 2,466 B file. Names are therefore a function of the
program, not of the generator's position, and two variables cannot collide because their labels
differ. On the typed route the same names come from a binder, and the licence is a *chain* of
binders: `render` takes closed code, so only binders can close a context, and every free identifier
of the typed residual is bound by a residual lambda of the same name — which is the calculus's
`clam_hygienic` read at the surface (every hole of a well-typed code tree is the binder's label at
an instantiated declared type, or ambient, or bound in the tree). That sentence is a claim about
the *typed route's* residual; the raw route's names come from the label term at the splice, not
from a binder. What we do **not** claim: that a label variable can be projected through *without*
the label as a term (`rowgadt_lvar_refuse`), or that the runtime representation is row-indexed. A
record is an association list keyed by label *strings* and `getField` matches one
(`labelget` → `7:hi`; and since the record discharge of Section 4.1, behind a *generic*
environment too — `labelenvget` → `52`), while the twin's environment is a list of name/value
bindings read by the label's own name: the environment's *typing* is row-indexed, its *runtime*
form is name-keyed, and we say which is which.

### 6.8 Rank-2 at the surface: the checker, the examples, and a name-based door

Section 5.4 states the boundary; this subsection is where it is *built* (`S17`). The surface
reuses `type`:
`(type a. a -> a) -> String` is a nested `type` binder inside a parenthesized type (here an
**argument**) — not `forall`, because `forall` is already a keyword of the compiler's other front end
(the Mid runtime language's `otype` grammar) and would suggest an impredicativity the checker does
not offer.
The representation gains one type former (`∀ B. t`, Figure 2), the parser admits the spelling
anywhere a parenthesized type is allowed, and **the checker owns the positions**: A2b admits a
`type`-binder at four positions — a function's argument domain, a record field, an arrow's result
and an annotated `let` — checks it at each, and refuses every other position by name (a tuple
element, a constructor argument or result, a bare synonym's top: §5.4's table), and a nested binder
may not reuse a name from the same annotation (no shadowing; `rank2_shadow`).

The checking discipline is four rules, each with its seat: (i) a **use site** of a polytyped
callee instantiates the binder with fresh flexible variables — that is what makes `g 1` and
`g "x"` legal in one body, and sharing one instantiation instead is exactly the rank-1 wall, so
the accept is the *proof* of per-use freshening; (ii) a **checking seat** checks, rather than
infers, its value at the skolemized binder — the argument position, and A2b's record field, arrow
result and annotated `let` — so a lambda's parameter meets a rigid variable, never
a fresh flex one, and `use (\x -> x + 1)` is refused (`rank2_rigid_neg`: `cannot unify number with
a`) while `use (\x -> x)` checks; (iii) the **escape check** refuses a result or a substitution
entry that mentions the binder (`the polymorphic binder's type variable escapes its position`,
`rank2_escape_neg`, and its A2b twins `a2b_fieldescape`/`a2b_resescape`); (iv) the **unifier never
decomposes a polytype** — a flex variable
is never bound to one, so there is no impredicativity and no silent monotype.

**The examples are the feature's evidence, and each is a gate row.** The trout-shaped handler
(`examples/research/rank2-handler/Handler.elm`) takes a `type a. Desc a -> String` argument and
uses it at `Desc Int` in one alternative and `Desc String` in another, passing it along on the
recursion; the native binary prints `"/sum=(1 + 2)=>3;/greet=(<hi> ++ <!>)=>hi!;"` (`rank2_handler`)
— the two halves are the two differently-typed payloads, `3` an Int sum and `hi!` a String
concatenation, so a checker that picked one instantiation could not produce both. The flagship's own
rank-2 positive (`examples/research/staged-interp/StagedRank2.elm`) calls
`apply : (type env a. Expr env a -> Code env a) -> String` with `StagedTypedGen.compile` at four
uses over three instantiations — `{} Int` twice, `{} Bool`, and the **open** `{ x : Int } Int` row
through its quote binder — and prints `"(1 + 2)|(if (1 < 2) then 10 else 20)|((1 + 2) < 4)|(\x -> (x + 3))"`
(`rank2_flagship`). The last of those four is the important one for this paper: rank-2 did **not**
weaken the staging discipline, so open code is still refused unless a binder closes it
(`rank2_openbinder_neg`: `open code cannot render: bind x first`) — the L1c door is unchanged, and
the row that pins it is a neighbour of the row that celebrates the new type.

A2b's own example is the modules-as-records keystone
(`examples/research/a2b-records/Records.elm`): a record whose fields are polytyped functions —
`{ twice : type a. (a -> a) -> a -> a, pair : type b. b -> ( b, b ) }` — is the module's
**signature**, the record literal is checked field by field against it, and the consumer reads each
field at two instantiations; the native binary prints `"3|x!!|3|y"` (`a2b_modrec`). Its two refusal
neighbours are the two ways to write it wrong: a field that is not as polymorphic as its signature
promises (`a2b_modrec_rigid`: `cannot unify number with a`) and a module signature spelled as a
bare polytype instead of a record (`a2b_modrec_alias`, the position rule's message).

| row | property (measured text) |
|---|---|
| `rank2_id` | one parameter at two instantiations: `"1\|x"` |
| `rank2_spec` | the SPEC shape — a value with its own `type a.` signature passed as the argument: `"1\|x"` |
| `rank2_nested` | a domain that *contains* a polytype (`((type a. a -> a) -> Int)`), so the argument must be checked against it rather than inferred: `2` |
| `rank2_alpha` | two **independent** annotations may use the same binder name (α-equivalence; the no-shadowing rule's false-positive guard): `1` |
| `rank2_rigid_neg` | the argument is checked, not inferred: `cannot unify number with a` |
| `rank2_branch_neg` | a field-select on the skolem inside a GADT branch stays red: `is rigid (from the signature) and cannot be unified with {x:a\| b}` |
| `rank2_escape_neg` | the escape premise: `the polymorphic binder's type variable escapes its position` |
| `rank2_posrefuse` | a result-position polytype, now **checked** (the flipped row): `"2\|x"` |
| `rank2_aliasfield` | the alias route into a record field, now **checked** (the flipped row): `41` |
| `a2b_fieldpos`, `a2b_resrec`, `a2b_letpos`, `a2b_tuplefield` | the A2b positions, checked: `"1\|x"`, `"2\|x"`, `"1\|x"`, `"1\|x"` |
| `a2b_modrec` | the modules-as-records example, native: `"3\|x!!\|3\|y"` (see above) |
| `a2b_letgen` | inference never produces a binder: `a binding may not be let-generalized to a polytype` |
| `a2b_letescape` | the generalized escape premise at the let seat: `the polymorphic binder's type variable escapes its position` |
| `a2b_holepoly` | M1's hole over a polytype: ``an annotation hole `_` cannot be closed over a shape containing a rigid type variable`` |
| `rank2_shadow` | no shadowing inside one annotation: "a nested `type` binder may not reuse a name …" |
| `rank2_handler` | the trout-shaped handler, native: `"/sum=(1 + 2)=>3;/greet=(<hi> ++ <!>)=>hi!;"` |
| `rank2_flagship` | the flagship's `compile` at four instantiations, native: `"(1 + 2)\|(if (1 < 2) then 10 else 20)\|((1 + 2) < 4)\|(\x -> (x + 3))"` |
| `rank2_openbinder_neg` | open code still needs its binder: `open code cannot be rendered: bind x first` |
| `rank2_render_name` | a rank-2 parameter *named* `render` compiles: `"2;1;0\|<hi>"` (see below) |

**What A2b changed, and what is still parked.** A first-class polytype is not this feature: the
positions were the boundary, and A2b has moved it — a record field, an arrow's result and an
annotated `let` are legal and **checked** now (landed in four units: U1 `9dd9607`, U2 `47db45c`,
U3 `9e9f044`, U3-FIX `bfe91a6`), with the four positions measured in §5.4's table. The paragraph
this replaces predicted that **two** citations would move
and nothing else; the landed set is **three**, and saying so is the point of the ledger row:
`rank2_posrefuse` moved as well, because the result position was one of the three A2b positions
(`"2|x"`, the accept `a2b_resrec` pins too). The other two are `rank2_aliasfield` (the alias route
into a record field, now `41`) and the alias check in the unit suite (`TestMain.elm:15415`, which
now asserts the program CHECKS rather than that it is refused). The new rows
(`a2b_fieldpos`, `a2b_resrec`, `a2b_letpos`, `a2b_tuplefield`, and the example `a2b_modrec`) pin the
accepts; the still-refused positions keep their names — a tuple element, a constructor argument or
result, a bare synonym's top, and an inferred `let` polytype — now with the reworded messages. One
honesty note from the review round: the let seat's first cut could generalize a `let` annotation
past its promise; `a2b_letgen_free` pins the refusal (`annotation is too general`) and the fix
re-runs the top level's own check on the let path. The **type-level** half of what was parked — the
functor that consumes these records — landed as A3f (`main @7c1dbfe`): a domain whose field type
**contains** a binder (`{ m : S } -> t`, §5.4) is checked, so an inline package literal is a legal
argument and a package may be a clause result; its example is
`examples/research/a3f-functors/` (row `a3f_example`) and the accepts are pinned by the five
`a3f_pkg_*` rows. What is genuinely still parked is the given **re-elaboration** that would splice
package applications instead of dictionaries (A3b-functor-reelab, `docs/implicits.md` §3/§6), not the
positions and not the package type. Two boundaries ride with it and are measured: WBY's capitalised
`{ M : S }` does not parse (record fields are lowercase-only), and v1 is non-dependent.

**A name-based door, found by an example and fixed.** The flagship's handler initially named its
rank-2 parameter `render` — and was refused. The cause was not rank-2: the checker's "`render` of
open code" door was keyed on the **surface name** (`isRenderRef`), so any local binding called
`render` inherited the builtin's refusal and reached a code path with no polytype arm. The fix
answers by *resolution* — a bare `render` is the builtin only when nothing shadows it and the
alias row names the builtin — and the row `rank2_render_name` pins the accepted program. It is
recorded here because it is a class of defect the paper's own methodology keeps producing: a door
identified by a name instead of a binding is measured wrong by exactly the program that renames it,
and an example, not a fixture, is what surfaced this one.

### 6.9 Djinn-style features: a library and a router as staged text, and holes filled by search

The three features below (`S18`–`S21`) were built for the same practical question — *how much
boilerplate can the checker licence rather than the programmer spell?* — and they are measured
the same way: an oracle
against a hand-written twin, a determinism pin, and a named failure. None adds a typing rule; the
Lean development is untouched by all three.

**A library's boilerplate, generated as text the compiler then typechecks.** The trout route
library's Links record — one field per route, each a function from that route's payload to its URL —
is produced at stage 1 from the reified route list and spliced as a module by the `--stage` hook
(`examples/research/links-staging/`). The sentence the paper claims is exactly this: *the Links
boilerplate is generated as text the compiler then typechecks* — and it carries **two qualifiers**,
because the two layers are licensed differently:

- **Field NAMES are computed text, and their licence is not a binder.** A field's name is
  `labelName lbl`, a stage-1 string; a computed string cannot enter a typed quote at all (a quote's
  text is its source slice, so splicing `labelName lbl` would put the literal words in the
  residual). The name's licence is therefore the label tie (generator and consumer name the same
  `Label` term) **plus a re-check that fails**: a generator emitting `userz` where the consumer
  asks `Label "user"` stops the build at stage 2 with `missing field user` (`links_mismatch`).
- **Field VALUES are binder-closed typed quotes.** Every identifier in a generated value is bound by
  a residual lambda the generator wrote (`links = { user = ((\path -> (\n -> path ++
  String.fromInt n))) "/user/", … }`), which is the `clam_hygienic` discipline read at the surface:
  the licence is the binder, not the name.

Three properties are pinned rather than asserted: the generated module is byte-identical to a
committed 674 B expected file (`links_emit_text`); two runs write byte-identical text
(`links_det`), which is the determinism corollary — the text is a pure function of the route list,
so there is no name supply and no freshener; and an **oracle** compares every generated field with
the hand-written twin *and* a generic builder in one native binary (`links_oracle` →
`user=ok:search=ok:link=ok`), so "the same" is measured per field, not sampled.

Two walls shape the example, and both are gate rows. **C3** — a generic `getField` cannot be handed
the `Alt` pattern's existential label: inside `apply` the label is rigid and `getField` must commit
it, refused (`… cannot be unified with {l:Int -> String| a}`), so consumption happens at **literal**
labels (`getField (Label "user") links 42`). And **the duplicate-field gap (#550)**, which the Links
era had to record as a named limitation and which is now a refusal — at three seats. The checker
refuses a duplicate field at the record literal, at the pattern, and at a concrete-base insertion,
with one message — `a record field label must be defined once: \`user\` is defined twice` — and the
gate carries a row for each: `dupfield`, `dupinsert`, and `links_dup`, the staging reproducer that
used to have no green row. The closure cost a deliberate, accounted re-freeze of 2 of the 167
artifacts then in the corpus baseline (`fea3326`), because a program that used to compile now
answers a refusal. What stays open is a **named remainder, not a silence** (#588): the record **type
annotation** seat (`f : { x : Int, x : Int } -> Int` still typechecks, because the annotation's
conversion is pure and has no error channel) and the **row-polymorphic insertion** route
(`upd r = { r | x <- 9 }` on a free row variable compiles and dies at run time), which would need a
lacks-constraint on the row variable that the checker has no mechanism for. So the feature is still
exactly as sound as the checker it leans on; the difference is that the licence's duplicate-field
door is now fail-able, and the two doors that are not are named.

| row | property (measured text) |
|---|---|
| `links_main` | end to end through `--stage`, consumed at a literal label beside the rank-2 `apply`: `"/user/42\|user=/user/42=>42;search=/search/q/cat=>cat;"` |
| `links_emit_text` | the module the hook WROTE is byte-identical to the 674 B pin |
| `links_det` | two runs write byte-identical generated text |
| `links_oracle` | every generated field == the hand-written twin: `user=ok:search=ok:link=ok` |
| `links_mismatch` | a wrong field name fails the build at stage 2: `missing field user` |
| `links_notlist` | a non-route-list never reaches the emit: `cannot unify number with` |
| `links_openrender` | a field body without its binder: `open code cannot be rendered: bind n first` |
| `links_rigid` | the generic payload-consuming walk: `type variable a is rigid (from the signature) and cannot be unified with String` |

**A router's dispatch, generated against the records the checker inferred.** The trout HTTP API's
route dispatch — a `route : String -> String` with one case arm per route, plus a label-keyed table
of per-route builders — is generated the same way, from a reified route list
(`examples/research/router-staging/`). The claim is one sentence: *the router dispatch is generated
as text the compiler then typechecks against the checker's own inferred request records*. What makes
that literal rather than rhetorical is the input. The record a handler receives is not written by
the generator and not written by the route list; it is the closed type of an annotation hole,
reported by the checker (§6.10) — `handleUser : _ -> String` whose body reads `req.id` is reported
as `{id:Int}` — and the generator refuses at stage 1 unless the route's `Param "id" PInt` says the
same thing, name for name and rendered type for rendered type. The comparison is an equality against
`renderType`, the renderer the diagnostics use, so the two cannot drift. The construction the
generated arm writes, `{ id = toInt seg }`, then meets the handler's closed scheme at stage 2.

Two qualifiers, in the same discipline as the Links block. **Raw text is licensed by a cross-check
that fails.** Every category of text the generated module carries is either compared at stage 1
against the checker's report or left to a fail-able stage-2 refusal: handler and module names (in
the report, and `unknown name` at stage 2 — `router_mismatch`), request field names and their
rendered types (equality at stage 1, `missing field`/unify at stage 2 — `router_badparam` is the
stage-1 half), route labels (the consumer names the same label at a literal `Label` term, `missing
field` otherwise), and path segment literals (a parse error when stage 2 re-parses the module). And
**the generator's own identifiers** — `route`, `table`, `splitPath`, `pathSegment`, `toInt` — are
fixed literals behind a stage-1 reserved-name guard, whose effect was measured both ways: with the
guard, stage 1 stops and writes no module; with that clause removed, stage 1 passes and the
collision is refused one full invocation later at stage 2, by the defined-twice class and unnamed.

**The duplicate-field case is a fail-able door here, not a named limitation.** Two routes with one
label generate a table record with a duplicate field, and stage 2 refuses it —
`a record field label must be defined once: \`user\` is defined twice` (`router_duplabel`). That is
the same checker rule the Links paragraph above had to record as a gap; what closed it is stated
there and in §8.

**Determinism** is a corollary here too: `emit` is a pure function of the route list and the report
text — no clock, no environment, no file read — and `router_det` runs the generating invocation
twice into separate stage directories and compares the two modules byte for byte. The module itself
is pinned byte for byte (1,648 B).

**The driver is two invocations, and that is measured rather than preferred.** The report is written
by the compile that produces it, after stage 1 has already typechecked its source list, so a
generator cannot `import M1Types` in the same invocation — the import is refused
(`unknown name: M1Types.typesJson`). Invocation 1 compiles the handlers with `OSIER_TYPES_OUT=1` and
a stage directory set, which writes `M1Types.elm`; invocation 2 runs the generator over that file
with the flag **off** (with it on, the driver would overwrite the stage directory's report from the
group it is compiling), and stage 2 re-parses and re-typechecks the emitted module beside the
handlers and the consumer. Measured end to end, natively: `router_main` →
`"user 42|404|user 42"`, the oracle `user=ok:index=ok:miss=ok:table=ok`, and the handlers alone
`"user 42|index|2"`.

| row | property (measured text) |
|---|---|
| `router_app` | the handlers and the route list with no staging and no generated code: `"user 42\|index\|2"` |
| `router_types` | the report, both artifacts (`<out>.types.json` and `$OSIER_STAGE_DIR/M1Types.elm`), byte-identical to their pins |
| `router_main` | end to end through `--stage`: the generated dispatch and table, consumed beside the handlers: `"user 42\|404\|user 42"` |
| `router_emit_text` | the module the hook WROTE is byte-identical to the 1,648 B pin |
| `router_oracle` | every generated path answer == the hand-written twin's, and the table at a literal label, in one native binary: `user=ok:index=ok:miss=ok:table=ok` |
| `router_det` | two generating runs write byte-identical text |
| `router_mismatch` | a handler name that does not resolve fails the build at stage 2: `unknown name: handleUserz` |
| `router_badparam` | a param whose type disagrees with the report stops the build at stage 1 (`… declares no \`module <Name>\` header …`) and writes no module |
| `router_duplabel` | two routes with one label fail the build at stage 2: `a record field label must be defined once` |

What the example is **not**, so the claim is not read past its scope: it is not HTTP serving — the
deliverable is the generated pure function and its table, and the socket loop, request parsing off
the wire, query parameters, a method matrix and body decoding are parked; the dispatch is
`String -> String` with a `"404"` sentinel rather than a `Maybe`; the tiny-model hole search is a
separate mechanism (the block below), not part of this router; and a second Tea example is not built.
None of the nine rows registers a compile group, so the corpus artifact set does not move.

**A hole is filled by search, committed, and re-checked.** An expression-position `_` is filled by a
bounded type-directed search in the checker: depth 3; atoms are the default literals `0`/`0.0`/`""`/
`' '` (the owner's scoping decision: a hole yields a *spellable* term, not a proof term); algebraic
constructors are enumerated from the same table the refutation rule uses and pruned by unifying them
on a copy of the live state — so the branch-local rigid set is in force and a skolem is never
satisfied by a constructor it cannot have; tuples, records and lambdas are structural; and in-scope
values are the last resort. The synthesized term is then **re-inferred and unified** like any other
expression: no new typing rule, and the Lean development says nothing about it because it says
nothing new. Failure is a **named** error that lists what was tried — `cannot synthesize a term of
type HoleToodeep.L1 after depth 3 - candidates tried: MkL1/1` — never a bottom and never a loop; the
termination argument is path-by-path over the depth bound, checked by the unit's review rather than
proved.

Measured end to end, natively: `main : Color; main = _` prints `"red"`; a record hole fills to
`{ name = "", age = 0 }`; a two-level one to `Wrap (Pair 0 0)`; and the negatives refuse by name —
an undetermined hole (`hole_undetermined`), a hole at a rigid variable (`hole_rigid`), a hole whose
only term is deeper than the bound (`hole_toodeep`, with candidates), a type with no constructors
(`hole_never`: `candidates tried: (none)`), and a hole inside a typed quote (`hole_quote`). The
documented v1 limits are four, and they are limits rather than defects: a polytype target is refused
defensively (`PolyTarget`); a hole in a `let`-generalized body is honestly `undetermined`; a
branch-refined GADT index refuses as rigid (the same discipline as `rank2_branch_neg`); and
`OSIER_SHOW_HOLES` is not wired, so the candidate list is a diagnostic string only.

**A refused hole can be offered to a tiny local model — and what that buys is a mechanism, not a
capability.** The search above is bounded rather than complete (depth 3, a fixed atom set, the
structural cases), so its refusals come in two kinds and the split is the whole design. A **shape
refusal** is decided before the search runs — a signature skolem (`hole_rigid`), an undetermined
target (`hole_undetermined`), a polytype (parked in v1), a quote's payload — and no model may be
consulted there. A **bounded-search refusal** is the search's own `Nothing`, and that is the single
seat where a learned filler is allowed to propose. The hatch
(`OSIER_HOLE_MODEL=<local path>`, with `OSIER_HOLE_K` defaulting to 8 and `OSIER_HOLE_SEED` to 0) is
therefore **Djinn-first, always**: the search runs exactly as before and its answer, when it
has one, is spliced and re-checked with no model in the path; the model is asked only after the
search has refused by name. Each proposal is surface Elm text, wrapped as a one-declaration module
and parsed by the same vendored `Elm.Parser` the compiler uses, then **re-inferred against the live
unifier and unified with the hole's variable by the same `recheckTerm` the search's own term goes
through**. One accept path means there is no second typing rule to be wrong: a bad proposal can only
be refused, and **false accepts are zero by construction** rather than by measurement. When every
proposal fails, the refusal is *extended* rather than replaced, so the diagnostic still names what
was tried (`… candidates tried: MkL1/1 + model: 0`). Hatch off — the default, and what every corpus
and gate run in this paper uses — is byte-identical: the driver makes one invocation and the checker
never reads a hatch field, which is the corpus's `BYTE-IDENTICAL (196 artifacts = 196 baseline
entries)` with the variable unset (measured at `123f0f1`, 170 artifacts, when the hatch landed). The two-invocation driver is the
price of a pure synchronous
checker: phase 1 compiles with the hatch on and **no candidates**, recording one request per refused
hole and **writing nothing**; the model answers the whole batch in one in-process call; phase 2
recompiles the same sources with the candidates supplied and writes only that invocation's outputs.
If the runner dies, the phase-1 refusal is what lands on disk and the driver exits nonzero — never a
half-filled artifact.

**The benchmark, and why its headline is zero.** `tools/m3-bench.mjs` compiles the 22 `hole_*`/
`m1_*` fixtures twice — hatch off, then hatch on with the trained model at `k=8`, `seed 0` — and the
distiller excludes those 22 from its training pool, so nothing in the table was trained on.

| measurement | value |
|---|---|
| coverage, search alone → search + model | **8/22 → 8/22** |
| false accepts | **0** (by construction: the re-check is the only accept path) |
| Djinn-first byte-identity, the 8 the search solves | **8/8** identical artifacts |
| fills attributable to the model | 0 |
| proposals printed across the set | 16 (8 for `hole_never`, 8 for `hole_toodeep`) |
| accept path with the trained model, in-distribution (6 probes the trainer saw) | **6/6 filled** |
| accept path out of distribution (8 generated chains, unseen letters and literals) | **0/8** |
| training pairs behind the model | 121 (120 synthetic + 1 from the pool), `dataHash 0cf5738…` |

The coverage cannot move on this set, and both reasons are measured. The 22 fixtures are 8 filled and
14 refused, and 12 of those 14 refusals are shape refusals the model may not see. The 2 that do
consult it cannot be answered: `hole_toodeep`'s term is `MkL1 (MkL2 (MkL3 (MkL4 0)))`, **27 bytes
against the runner's 16-byte answer budget**, and `hole_never`'s target is uninhabited — its `Never`
is a concrete empty ADT, so the search runs, refuses with `candidates tried: (none)`, and the model's
proposals are appended and re-checked to no avail. The 6/6 arm is the first end-to-end proof that a
sampled candidate survives the parse-back and the re-check with real weights; the 0/8 arm is why both
are printed — the 40,960-parameter model learned the letter sets it saw, not the copy rule. Neither
number is a claim about term quality: zero false accepts is a soundness property of the re-check, and
it says nothing about whether the term is the one a programmer would have written.

**The runner is plain node, and its cost is the shape of the problem.** `tools/m3-runner.mjs` is
zero-dependency and imported in-process: an `.m3bin` is a JSON header (architecture, dims, seed,
`dataHash`) plus one int8 per parameter, verified against the sha256 of the blob at load; the forward
is an exact int32 int8 matmul with a KV cache; sampling is a per-request
`mulberry32(mix32(OSIER_HOLE_SEED, fnv1a(key)))` seeded top-k by logit with a byte-value tie-break —
no `Math.random`, no clock, no map iteration order, and the sampled alphabet excludes `,` so a
proposal cannot forge the diagnostic's separator. **Determinism is claimed same-machine only**: the
forward's softmax and RMSNorm are `Math.exp`/`Math.sqrt`, so a different libm could sample a
different token at a near-tie. Measured on one forward pass at 99,483,648 parameters (dim 768, 14
layers, 12 heads): **108.1 ms** per position and 79.9 ms to load a 100 MB file — ~920 M int8 MAC/s in
plain JS — so a 16-token candidate costs ~1.7 s and `k=8` about 14 s per refused hole. The gate's own
`m3bench` row re-measures the same shape every run and PRINTS the result rather than asserting a
wall-clock threshold, because a timing threshold in a gate is flaky: its readings on this host are
97.6 / 117.8 ms at one freeze and 122.5 / 150.4 ms at the next (load / forward), the spread of a
shared machine rather than a different model. That is why the gate's model is 65,536 parameters
(~0.5 ms a forward) and why **no gate row may depend on a trained model**: the rows pin the loader,
the forward, `K`, the seed, determinism and the runner-failure fallback, and `m3bench` generates a
100M file once, loads it and runs one forward.

**The distillation premise is retracted at this answer budget.** The arc's own plan targeted 1e5–1e6
pairs from a 153,554-line pool. MEASURED, over the whole pool: 429 modules scanned → 299 compile
standalone → 901 annotations with a one-clause definition → 663 monomorphic → 651 whose body is not
a hole → 278 with a body within the runner's 16-byte budget → 398 probes → 128 refused → **121
pairs**, of which **120 are synthetic**. The cause is the pool's own shape: its short functions are
literals (`valSizeBytes : Int = 8`, `tagNil : Int = 0`) and the search's atom defaults solve those at
depth 0, so exactly **one** natural pair survives — and its prompt is 2,811 bytes of in-scope
bindings, ~25× the model's context. Enlarging the data set is the first thing a bigger model would
have to buy, and it is not a matter of more training time.

**The sizing rationale, and the deferral.** The band the design names is 50–300M parameters in int8
(100–300 MB — a file a compile can read and a CPU forward can serve), sampled top-k and verified; and
the verification is the arc's one structural advantage, because **the checker is the reward model**:
there is no reward model to train, no policy gradient and no acceptance judgement, since a candidate
either re-checks or it does not. What stands in the way is throughput, measured rather than guessed:
4,061 tokens/s at 40,960 MAC/token is ~166 M MAC/s of forward plus backward in plain node, so a
100M-parameter model (~0.6 s/token) needs **~54 days for 1e5 pairs** of 78 tokens (~27 days at 50M,
~162 at 300M) — a PROJECTION from that measured rate, not a measurement, and no 100M model was
trained. The recorded decision is therefore to **defer training to GPU hardware** and to state what
is landed instead: the mechanism — hatch, re-check, two-phase driver, runner, determinism, and the
benchmark above — with the capability named as future work rather than implied by the mechanism.

**The Djinn comparison, and what it is worth.** Djinn (Augustsson's tool; the citable source is its
package page, https://hackage.haskell.org/package/djinn — the synopsis: "Djinn uses an theorem
prover for intuitionistic propositional logic to generate a Haskell expression when given a type")
is the ancestor of this half, and the difference is one step of obligation: Djinn's contract ends
when a proof of the type exists, so a term of the right type may still diverge (the co-domain is
Haskell) and the *programmer* decides whether to keep it. Osier's `_` **commits** the term and
re-infers it in the live constraint state, which is why its failure mode has to be a named refusal
with the candidates attached rather than a ranked suggestion. We did not run Djinn, and the paper
does not claim it loops on these inputs; the comparison is about where each system's obligation
stops, which is a difference in the rules, not in a measurement.

### 6.10 The annotation hole: a `_` in a type, closed over the body's demands

An expression-position `_` is filled by search (§6.9). A `_` in a **type annotation** is the other
half of the same idea (`S20`'s input is this mechanism's report), and it is not a search: it is a
*demand-driven closure*. `handle : _ ->
String` puts a fresh flex type variable in the signature's scheme; the clause's freshening renames
it to a fresh variable per clause; the body's selections constrain that variable through the
ordinary record-access seat (each `req.user` extends the record's row with a field and a fresh flex
tail); and at the clause's tail the row is **closed** over exactly the fields the body demanded —
tail `REmpty` — and that closed record becomes the function's scheme. Measured: `handle : _ ->
String` whose body reads `req.user` closes to `{user:String} -> String` with **zero** quantifiers,
the handler runs (its fixture prints `"x"`), and a *later* SCC sees the narrowed type — a caller
passing `{ user = "x", extra = 1 }` is refused with `missing field extra`, which is the narrowing
made visible rather than asserted.

**Where the close runs, and why there.** At the **clause tail**, immediately after the clause's
result is unified, in *both* tails (the plain one and the GADT retry) — not at the end of the unit.
The reason is a measured code fact: the variable the demands constrain is the per-clause freshening
of the annotation's quantifier, so at end of unit the annotation-side identifier is never bound and
a close there would answer *undetermined* for every hole. The close therefore zonks the clause's
fresh variable and records the annotation-side identifier for the **scheme rewrite**, which runs
once per SCC (drop the hole from the scheme's quantifiers, substitute the closed record, add the
closed record's own free variables) so that every later SCC instantiates the narrowed type. The
close only *inspects*: after the guards, the binding is an ordinary flex unification — no new typing
rule, and no new Lean obligation. That was the plan's third ratification decision (mechanize nothing;
the calculus states nothing new here) and the freeze note's unchanged Lean count is the check that
it was kept.

**The refusals are named, each at the `_`'s own range** — four of them, plus the two the ordinary
unifier supplies:

- ``an annotation hole `_` is not determined by its definition's demands`` — the hole is still a
  bare flex variable when the close looks (`m1_undetermined`);
- ``an annotation hole `_` cannot be closed over a shape containing a rigid type variable`` — a
  rigid type variable anywhere in the zonked shape (`m1_rigid`);
- ``an annotation hole `_` was constrained to a type that is not a record row`` (`m1_nonrow`);
- ``two annotation holes `_` would share a row; the interaction is refused`` (`m1_twohole`) — holes
  close in annotation source order, and a hole occurring inside another's row is refused rather than
  closed over;
- conflicting demands are the ordinary unifier's error, unchanged (`m1_conflicting`:
  `cannot unify Int with String`);
- a caller whose record is wider than the closed one gets the unifier's own words
  (`m1_extra_field`: `missing field extra`).

**The reporting channel is what a generator consumes, and it is off by default.** The checker
reports every closed hole as (name, the `_`'s range, the rendered closed type) — in process as a
field of the checked unit, and at file level as `<output>.types.json` beside the emitted program,
plus `$OSIER_STAGE_DIR/M1Types.elm` (`typesJson : String`) in the `--stage` lane, all behind
`OSIER_TYPES_OUT=1`. With the flag **off** the payload shape and the emitted bytes are untouched,
which is why the corpus runs with it off and why the flag cannot be a non-regression risk. Measured
for `tests/elm-fixtures/m1_stage.elm`: `{"name":"M1Stage.handle","range":[24,10],"type":
"{user:String, role:String}"}`, with both artifacts byte-pinned. The reported type is the **hole's**
closed record, not the function's arrow type — which is what a router needs, and is the interface
§6.9's generator reads.

| row | property (measured text) |
|---|---|
| `m1_handler` | `handle : _ -> String` closes and RUNS: `"x"` (scheme `{user:String} -> String`, 0 quantifiers) |
| `m1_multifield`, `m1_nested` | two selectors close a two-field record (`"ab"`); `req.a.b` closes the nested rows (`"deep"`) |
| `m1_undetermined`, `m1_rigid`, `m1_nonrow`, `m1_twohole` | the four named refusals, each at the `_`'s own range |
| `m1_conflicting`, `m1_extra_field` | the unifier's two: conflicting demands (`cannot unify Int with String`) and a wider caller (`missing field extra`) |
| `m1_unchecked` | the unit door, on a hole the close cannot reach (an alias body): ``an annotation hole `_` is not closed yet (M1 U2)`` |
| `m1_stage` | the report's two artifacts (`<out>.types.json` and `M1Types.elm`) are byte-identical to their pins |

**What this does not do**, stated so the claim is not read past its edge. The retry tail's close is
the same two calls as the plain tail, but no fixture exercises it (no GADT case carries a type
hole); the multi-clause case — two clauses closing the same annotation quantifier — is handled by
unifying the later close with the earlier one, and is pinned by no fixture, only probed (the probe
refuses `missing field title`); a rigid **label** variable in the zonked shape is not refused,
because the close's rigid guard covers type variables only, and the measured consequence is that the
hole adds nothing the explicit annotation lacks (the scheme rewrite quantifies the label rather than
leaking it); the nested close is recursive, which the plan's sketch did not spell out; and the unit
door is narrowed to alias, constructor and port holes, because a *signature* hole must be allowed to
wait for its clause.

### 6.11 Provenance: AI assistance in building this artifact

The ACM Policy on Authorship requires AI use that *conducts the research* — designing the
methodology, implementing, testing, validating, and archiving the artifacts the conclusions
rest on — to be described in detail in the methods section of the work; AI assistance with
the *writing* no longer requires disclosure. This subsection is that description (§6 is this
paper's methods section). It is a statement about process, not about the discipline.

**Where the assistance was.** AI coding agents, working from the author's briefs and reviewed
by the author, produced the project's own code, by area: the compiler implementation — the
Elm-family compiler and its Hindley–Milner checker over scoped-label rows
(`osier-compiler/src/`, including the eight core libraries), the frontend lambda-lifting pass
(`osier-compiler/src/Frontend/Lift.elm`), and the host effect loop (`src/effectloop.zig`); the
research extension itself — the branch-local refinement machinery in `Type/Unify.elm` and
`Type/Infer.elm`, with its surface (the `type a.` binders, exhaustiveness and refutation
checking), the annotation hole and the report it writes, and the staged generators that consume
that report (the Links record and the router dispatch); the Lean mechanization (`lean/`); the
verification harness —
`tools/osier-numbers.sh`, the fixture gate (`tests/elm-fixtures/run-elm-gate.sh`), the corpus
baseline (`tools/osier-corpus-baseline.sha256`), and the recount script
(`tools/osier-recount-runTask.sh`); the adversarial test passes — the three-pass
unsound-accept hunt and the fixtures pinning its findings; and the artifact packaging —
`ARTIFACT.md`, the generated fixture matrix (`tests/elm-fixtures/MATRIX.md`), and the
prerequisite preflights. The compiler substrate is *pre-existing* in §6's sense — it predates
the contribution — but it was built inside this project's sessions, with the same assistance.

**The degree, as the record shows it.** Every commit in this repository's history carries the
author's name (`git log --format='%an' | sort | uniq -c` prints the author's name and nothing
else). The commit record alone therefore says nothing about the assistance: it credits the author
for work that the project's working records show was written by AI coding agents — several
underlying models, dispatched per work unit — with the author directing and committing the
results, and two early commits in the parent repository from which this one was split carry
the coding agents' own sandbox identity. The record does not support a per-line or
per-component percentage. Parts of the artifact are
*ports of third-party code*, not original code by anyone — the vendored elm-syntax parser
(from the Elm compiler), `vendor/osier-rt` (descended from a Zig port of the Shen ZINC VM), and
the elm/core libraries; there, the assistance was in the porting and adaptation.

**The human role.** The author directed the work, made the design decisions (the discipline
itself, the naming, the scope, and what not to claim), constructed the motivating example,
and independently re-verified the headline numbers before they were printed here. No AI
system is an author: under the ACM policy, generative AI tools cannot be listed as authors
under any conditions, and the author is accountable for the content regardless of its
source. The deposit-side note states the same facts for a reader who arrives at the code
first (`ARTIFACT.md` §8).

For completeness, the non-required half: drafting and review of this paper's prose were also
AI-assisted. The policy does not require that to be disclosed; it is stated here because the
boundary between the two halves is this project's actual history.
---

## 7 Related work, organized by the feature-pair map

The organization of this section is itself a contribution. Three features — **R** row
polymorphism, **G** GADT refinement, **A** explicit/locally abstract polymorphism — pick out
cells by the pairs they combine, and the map (28 rows over the R/G/A cells — 26 read from a
primary source, 2 carrying a second-hand entry, Frank and Eff; the survey with verbatim quotes and
URLs is the companion `docs/research/osier-related-work.md`) makes two things visible at once:
*which adjacent cells are occupied* — so "but X did rows" and "but Y did GADTs" are answered
before they are asked — and *that one specific cell is empty*. No published type system refines a
row variable by a branch-local GADT equation, and no published system therefore says which record
operations remain typable when such an equation is active. (The nearest sounding sentence in the
literature — CORELINKS' "our case construct refines variant types" — is examined in §7.2: presence
flip, variant row, no equation.) The claim is about published systems with a
*designed discipline*; it is never worded "rows and GADTs have never been combined" — OCaml
ships the raw combination as an idiom, and its boundary is discovered empirically by its users.

The claim is falsifiable, and the survey that backs it states the method. Every row of the
map is a published system — 26 of the 28 retrieved from a primary source (paper, language
documentation, or maintainer record), 2 carried second-hand — and classified by the feature
pairs it ships; the survey records the query terms run and a would-be-breakers table giving
each candidate examined and why it falls short of the cell. A referee who knows a published
system with a *designed discipline* that refines a
row variable by a branch-local GADT equation is asked to name it: one such system occupies the
cell and refutes the claim. The rows-only side of the map carries the method's clearest
positive control: PureScript ships row-polymorphic records and its core team has argued GADTs
out — "I think we should commit to not adding GADTs" (hdgarrood, 2019) — so the pair cannot
arise there by first-party decision rather than by oversight.

### 7.1 The rows-only lineage (R)

**Wand 1989** types record *concatenation* and loses principality for it — "this calculus does
not have principal types, but does have finite complete sets of types" — compensating with
finite complete sets. Our fragment Q loses principality for a different trigger
(refinement-with-mentioning-result, not concatenation): **the same casualty, a different
mechanism — we do not conflate the two**, and Wand's compensation suggests a question for future
work (does Q admit finite complete sets?). **Rémy 1994** is the reference point for the
operation dial: unrestricted extension unconditionally (`new_a`), presence flags as
quantification (System Π\*), and update-as-extension — the expressiveness maximum our
conditional insertion rejection trades against (Section 3.3). **Gaster & Jones 1996** dial
extension to strict under a lacks predicate and type update as restrict-then-extend — the
second published position on the dial. **Ohori 1995** replaces row variables with *kind
restrictions* on instantiation — worth citing against our kinding findings (Section 6.1): the
kinds are load-bearing, but without a row variable there is nothing to refine — the seat itself
is absent. **Leijen 2005** is the substrate: scoped labels, the eq-swap rewrite, and the
duplicate-label semantics our H1 commutation is stated over; the paper predates GADT inference
and contains no occurrence of refinement. **Paszke & Xie 2023, Spanò 2024, Hubers et al. 2025**
extend the R lineage (infix extension for tabular data, overloading conversion, row-typed
recursion) with zero GADT content — grep-measured on the retrieved texts. **Toohey, Chen,
Jamalzadeh & Xie 2026** occupies the adjacent **rows × type-classes** cell, not the R lineage:
dictionary-passing elaboration of ad-hoc polymorphism over polymorphic rows, with `All` (a
property across all fields), `ind` (a fold over rows), `Split`/`Lift`, and commutativity
annotations over a *parameterised* row theory, all mechanized in Lean 4 — and the grep on its
38-page full text is `GADT` 0, `refine` 0, `refinement` 0, `branch` 0: no equations on rows, so
its delta from us is exactly the refinement interaction. That cell is **out of scope** here: we
claim nothing about rows × type classes, and generic structural dispatch over rows is their
result (`All` + `ind`), not a consequence of our discipline.

### 7.2 Presence: the nearest neighbour in one dimension

**CORELINKS** [Lindley & Cheney 2012] is the closest published system to answering "what must an
operation know about which fields are present?": it types insert/update/delete against
`(label × presence × type)` rows by *quantifying* a presence variable over the needed row —
"presence … is unconstrained as we can infer nothing about it solely from an insert or update
operation". This is **abstraction** — the opposite direction from our *assumption* on a rigid
variable inside a branch — and it has no equations, no rigidity, and no branch-local store.
Its rows also have **distinct labels**, which is precisely the case where our domain rule is
*exact* (Section 4.4): the duplicate-label coarseness is a genuine expressiveness difference
between the systems, in both directions. One sentence in CORELINKS sounds close to our cell: "our
case construct refines variant types, whereas OCaml's equivalent does not" (its §2.1). What that
case construct does is flip a **presence flag** — the CASE rule refines "the type of the value
being matched" so that "the non-matched label is absent" in the type of the variable bound by the
default branch — and it does so on a **variant** row, adopting no equation: the words `GADT`,
`rigid`, `skolem`, and `equation` never occur in the paper (grep-measured). Our cell is none of
these: a branch-local equation `ρ ≐ { ℓ : t | ρ' }` on a record's row variable.
**Castagna & Peyrot 2025** give presence polymorphism
over optional fields in a set-theoretic system and bracket refinement explicitly: "type cases,
guards, or type narrowing … seem mostly orthogonal to the introduction of row polymorphism" —
the live assumption our cell falsifies for the product half.

### 7.3 The GADT-inference lineage (G)

**OutsideIn(X)** [Vytiniotis et al. 2011] is the standard baseline: implication constraints with
*touchables* — variables the solver may unify inside a given constraint. It cannot state our
problem: its type grammar `τ ::= tv | Int | Bool | [τ] | T τ` has no record type, no row
variable, no presence (grep-measured). **Stratified inference** [Pottier & Régis-Gianas 2006]
introduces type equations at case constructs and propagates them through annotations — the
annotation-meaning caveat we share ("moving a type annotation into or out of a case construct
can change its meaning"), with rows never appearing as types. **Wobbly types** [Peyton Jones et
al. 2006] put rigidity in the environment per annotation; the word "row" does not occur in the
paper. **Ambivalent types** [Garrigue & Rémy 2013] formalize OCaml's locally abstract types —
a rigid variable "can be refined by GADT pattern matching" — with scoped equations that may not
leak out of a branch: the closest *mechanism* to ours, on a grammar (`τ ::= α | a | τ→τ | eq(τ,τ)
| int`) that cannot state `ρ ≐ {l:t|ρ'}`. **Choice types** [Chen & Erwig 2016] are the nearest
G-lineage neighbour to our boundary: they carry branch refinements *in the type language* —
choice types `D⟨φ̄⟩`, alternatives synchronised by name, with a separate reconciliation phase
that replaces choices by type index variables — and price it in their own words, "principality
comes at the price of having choice types in the type language". Their grammar
(`τ ::= α | τ→τ | T τ`) has no record type, no row variable, and no presence (grep-measured on
the retrieved text): refinement reaches only GADT type-constructor parameters, never a row —
they stop at the boundary this paper crosses.

**HMG(X) [Simonet & Pottier 2007] is the un-walked door.** It is a parameterised,
constraint-based account of guarded ADTs — every branch checked "under different assumptions
about the type variables in scope" — that could in principle host a row theory: X is a
parameter. But no published instantiation of it (or of OutsideIn's X) targets a row/record
theory — the only Rémy citation in HMG(X) is the *object* calculus — and the two row-specific
obligations our discipline needs, H1's commutation under scoped-label **duplicates** and the
**domain** escape rule, do not come out of the generic frame for free. λρG is that
instantiation, with the two obligations carried explicitly (Section 4). This is the strongest
positioning sentence available: we claim the instantiation and the two row obligations, not a
new frame.

### 7.4 The combination cell and its occupants

**OCaml** is the one widely used system with all three features, and its record is the paper's
strongest single piece of prior-art evidence: restricted in the first implementation (Garrigue &
Rémy 2012, verbatim, on the same row-variable invariant our discipline protects), still "not
well specified" per its maintainers (octachron 2024), with poly-variant patterns blocking
refinement outright ("GADT equations cannot narrow a polymorphic variant constraint"
[octachron 2024]; the earlier, stronger 4.00-era restriction — "types cannot be refined if a
pattern-matching contains polymorphic variant" — was lifted in 4.01 [Garrigue, #5724 rev 13221;
4.01 Changes]), object/GADT invariance ("GADTs are incompatible with object subtyping:
they are always invariant with respect to their type parameters"), and the recommended
workaround — one row variable per field — being a manual membership-witness encoding, the idiom
practitioners already reach for (the discuss.ocaml.org FSM/reducer threads are the
user-demand datapoints, and Section 1.4's program is one of them, translated). **Flix**
restrictable variants [Madsen et al. 2023] refine a *label-set* index under `choose` while the
record row index is only ever extended — refinement never flows into the row — and name GADTs as
"interesting future work". **GHC's `HasField`** on record GADTs is class-triggered unification
over *nominal* records — no row variables. **Koka** uses rows for effects with duplicate labels
inherited from Leijen, and its eliminations *unify* the effect row (`catch` unifies μ with
`(exn|μ')`) — never refine it; we cite it for the effect half of the duality and claim nothing
about rows-and-effects.

### 7.5 The frontier

**Omnidirectional inference** [O'Brien, Rémy & Scherer 2026] restores principality for fragile
features (record-label overloading; semi-explicit polymorphism) by reordering constraint
solving — and names GADTs as the application they "would be interested in studying", over
*nominal* records. The field is actively rebuilding inference around the principality casualty
our boundary measures; our result lands the row-side answer next to it. **Fan, Xu & Xie 2025**
implement touchability as *levels* in production checkers — useful vocabulary for the
implementability of R (our rigid set) — with GADTs explicitly deferred.

### 7.6 The multi-stage line: the adjacent axis, and the pair it prohibits

Staging is not an occupant of the map's cells; it is an adjacent *axis*, and it is the one line in
the survey that reports having **met** branch-local refinement and refused it. We cite it for
exactly that, and we claim "**no work above**" — never "first ever" (Appendix A).

**MetaOCaml is where the pair is prohibited.** Kiselyov's ten-year account states the fact we
start from: GADTs are "unsound in the presence of staging", so "MetaOCaml rejects GADTs within code
templates" (*Science of Computer Programming* 250 (2026) 103397, fn. 26). The prohibition is a
consequence, not a limitation of effort: a template's payload can capture an equation that its
scope no longer justifies. The calculus's §9.2 counterexample is that shape mechanized, and
Section 6.7 is
that shape refused in the checker. Three further properties of this line shape what we had to
say. (i) The MetaOCaml line *compiles at run time* — "the run … invokes the compiler on the
generated code fragment" (Taha & Nielsen, POPL'03) — so build-time execution, which is what our
`--stage` hook does, is not in that line at all. (ii) Its semantics deliberately leaves names
open: "our semantics of gensym picks a name non-deterministically" (Calcagno et al., GPCE'03),
i.e. correctness holds for *any* choice of fresh names, so textual determinism of the emitted
program is outside that semantics by construction. Ours is name-free, which is why determinism is
a corollary here — and *not* a fix for MetaOCaml, whose problem is untouched. (iii) The obligations
that line states explicitly are a **level rule**, a **cross-stage-persistence rule** and a
**fresh-name discipline**; the one it does *not* state is byte-identity of the emitted code, and
that is the obligation this work adds. BER MetaOCaml replaced the classifiers with a dynamic
free-variable check, and Template Haskell's typed variant adds a parameterised `Code m a` with
levels as a typechecker concept while its untyped form "has to be type checked when spliced".
Environment classifiers — a new type-system node — are retired, and we do not use one. `ppx_stage` is the closest *engineering* neighbour and the one we
follow in mechanism: each quote translates into a **pair** (the expression and an AST builder)
"instead of modifying the typechecker", so `Code` needs no new node; Osier's `Code ctx τ` is
likewise an ordinary type former — arity two, its first index a record type recording the labels a
residual's text still needs — so the binder that closes a context is checked by the ordinary rules
and no new type-system node appears, with the discipline in the store rule rather than in the type.

**What we do not claim, and why the label half is Gaster & Jones's.** The published staging
literature we surveyed (eleven primaries) contains **no** row-polymorphism account — "row" occurs
only in the English sense — and no sound GADT-in-template account; that absence is what "no work
above" means, and a referee who names a counterexample refutes it. Where that literature does
type labels, the priority is clear: Gaster & Jones 1996 §6.2 introduces a `lab` kind and a
`Label l` constant and states the priority itself, so our label terms are not a new idea — our
contribution there is narrower, that the witness is a GADT the checker *unifies*, so no solver is
needed. Leijen 2004 §3.2 is the other half of the honesty: a label variable in a row has no
unique unifier in general, so our head-commit discipline is sound and not complete, and we say
"not principal", never "solved". GHC's `HasField` and PureScript's `Cons` reach the same surface
through a *constraint solver*, which is the mechanism we do not have and do not claim.

**The economic half has its own lineage.** Jones, Gomard & Sestoft's partial-evaluation account is
the framing our economic oracle comes from — compilation *is* specializing an interpreter — and it
also states the limit we respect: its correctness equations "state nothing about the quality of
the target program". That is why the timing and the symbol census are reported as measurements of
this artifact, not as a claim about specialization in general.

### 7.7 The synthesis line: Djinn, and where its obligation ends

Two features of Section 6.9 are *type-directed synthesis*, and the prior work there is a single
tool: **Djinn** [Augustsson; package page, M], the ancestor of "generate a program from its type"
in the Haskell world. Its contract is stated in its own synopsis — intuitionistic propositional
logic, a proof, therefore an expression — and that contract ends where the proof does: the co-domain
is Haskell, so nothing in the tool's description obliges the emitted term to terminate. The line
continues in GHC's **valid hole fits** [Gissurarson 2018, SECOND-HAND], where a hole is a
*diagnostic*: candidates are drawn from the environment and ranked, and the programmer decides. Our
two features sit past both ends of that line: the generated Links record is not suggested but
*compiled*, so stage 2 either typechecks it or fails the build; and a hole `_` is not ranked but
*committed* — one synthesized term, re-inferred in the live constraint state, with a named refusal
listing the candidates when no term exists. What this costs us, and what it does not buy: no
metatheory about synthesis (there is nothing new to prove — the term is checked by the ordinary
rules), no claim about intent (Section 8), and no claim about Djinn's behaviour on our inputs,
which we did not run.

**What each area's claim carries.** The qualifier is part of the claim, and it differs by area.
The *empty cell* is a statement about the surveyed set — one published system with a designed
discipline that refines a row variable by a branch-local equation refutes it, which is why the map
prints how many rows were read from a primary source and which two were not. The *dial* claims (7.1)
are about positions a system takes **explicitly** in its own type rules — Rémy's unconditional
extension, Gaster & Jones' strict one, CORELINKS' quantified presence, our conditional restriction —
and never about what an author would have chosen. The *grammar* claims (7.2, 7.3) are grep-measured
on the retrieved texts and say what a system's type grammar can **state**, which is why they name
the absent construct rather than asserting that its authors never considered one; 7.3's positioning
sentence is the narrow claim — the instantiation plus the two row obligations — and explicitly not a
new frame. The *combination* claims (7.4, 7.5) describe an idiom with empirical failure modes and a
frontier that is actively moving, so they are dated at the retrieval and cite the maintainers rather
than paraphrase them. The *adjacent axes* (7.6, 7.7) are claimed as "no work above" — the absence of
a row-polymorphism account in the staging literature and of an obligation in the synthesis line —
never as priority, and the label half of 7.6 is Gaster & Jones's. The wording these sentence shapes
protect is Appendix A's do-not-claim list, and the survey's §6 is that list's source.

---

## 8 Limitations and future work

We state the limitations as first-class results, not as apology: several of them are theorem-
or fixture-backed boundaries (marked), and none is silently hedged.

- **No general soundness theorem** *(paper-gap: the wording is the fix)*. Progress and
  preservation are argued, not proved. The mechanization's 98 row-and-typing theorems — over 3
  axiom parameters, in a development of 224 with the staging arc's 126 (Section 6.7) — are
  typing-judgment theorems: the row algebra, the store discipline, the escape
  rule, the update theorem, and record-operation preservation, conditional on the unifier
  abstracted as a parameter. What they carry are exactly the two row-specific obligations the
  argued soundness rests on; the whole judgment is not covered. Later revisions must not upgrade
  "argued" to "proved".
- **The fidelity marks are limits, and four seats sit behind them** *(the §2.5 table)*. Every seat
  the implementation has beyond the calculus is marked there as mechanized, implemented, or named,
  and this paper's claim for each follows its mark rather than the paragraph's rhetoric. Four are
  **implemented and not mechanized**, so their assurance is gate-level: R-CHECK-POLY (the four
  positions are pinned by rows, not carried by a theorem — `appPoly` is the term-level relative);
  R-KIND-APP, whose injectivity premise is *named* and not proved, and which the calculus cannot
  state at all because it has no kind judgement; the label kind and label *terms*, where the
  calculus keeps labels as surface strings (only the staging binder over them is mechanized,
  `clam_hygienic`); and the case-projection seat, which has no rule and is a checker limitation.
  That is why the features leaning on them — higher-kinded application, the lens surface, the label
  kind — are reported here as fail-closed fragments with a gate behind them, never as typing
  theorems.
- **The escape check is sound but over-approximate — proved, not hedged** (`h2b_overapproximation`):
  it rejects some legitimate returns. The duplicate-label case is *coarse* — proved
  (`h2b_domain_exactness`: exact for fresh labels, coarse for duplicates) — and its false reject
  is pinned by a do-not-weaken fixture (`rowgadt_dup_fewer`). "Fixing" it by weakening the check
  would reintroduce the unsoundness class the hunt closed.
- **Fragment Q is checkable, not inferable.** Signatureless native row-GADT code with a
  result-mentioning refinement is rejected; the signature is not optional there (Section 5).
  The retry path is additionally incomplete: a GADT case nested under a `let` is spuriously
  rejected (`gNeg_letcase`) — soundness-neutral, and no completeness claim is made.
- **Refutation is conditional.** Exhaustiveness and refutation checking exists and is pinned
  (`adtgaps`, `refutpos`, `refutneg`, `refutbare`), but refutation fires only where the
  scrutinee's index is **concrete or binder-rigid**; a bare flexible index never licenses
  refuting a sibling (that condition is itself pinned by `refutbare`, after the check initially
  accepted a partial function through a flexible index — found and fixed during the work).
  GADT-ness is classified per file, so a hypothetical cross-module GADT index degrades to the
  old flexible behaviour (safe, via the too-general police and the refutation guard; unexercised
  by the corpus). One pre-existing false positive for unsignatured nested patterns remains.
- **Per-file kinding** *(stated as an approximation)*. ADT generic kinds are collected per file,
  so a cross-file bare row parameter could kind as a type variable — a soundness-relevant
  approximation, unexercised by the corpus and fixtures. The declarative spec states kinds;
  the elaboration is a front-end concern.
- **Higher-kinded types are a v1 fragment, and their soundness is gate-level** *(A5, four units;
  landed, not mechanized)*. A class may be parameterized by a type **constructor**
  (`type Functor f = Functor { fmap : (a -> b) -> f a -> f b }`), an instance names a bare
  constructor (`given functorList : Functor List`), and a consumer `(given Functor f) -> (a -> b)
  -> f a -> f b` resolves once per callee clause and runs — `examples/research/a5-hkt/`, rows
  `hkt_id` … `hkt_functor_*` … `hkt_example`; the reference is `docs/hkt.md`. What is NOT
  claimed, each refused by name: **kind polymorphism proper** (no kind variables, no `type k.` —
  the body-determined, kind-monomorphic `type f.` binder over a constructor variable LANDED in
  A4 U1, §8's lens bullet), **higher-rank kinds** (`f g a` — `hkt_domain`), **kind-annotation
  syntax** (inference only), and **cross-module classes/kinds** — the kinds table is per FILE,
  so an imported ADT's kind is unknown and the declaration seat refuses *loudly* rather than
  guessing (a pinned false reject; the per-file approximation above, seen from the constructor
  side). Two consequences are stated as limits, not hedges: a constructor-variable application
  must be written on **one line** (the parser's same-line peek; the alternative consumes the
  next declaration — measured), and the unifier's injectivity rule is **implemented and not
  mechanized** — R-KIND-APP is named with its injectivity premise in
  `docs/research/row-gadt-calculus.md` §8 item 12 — so the mode is fail-closed checking with
  gate-level evidence, not a typing theorem.
- **Lenses are a v1 fragment, and their boundary is a pinned red-first row** *(A4, four units;
  landed, not mechanized)*. A van Laarhoven lens is a record of a rank-2 `run` and a `get` —
  `{ run : (type f. Functor f -> (a -> f b) -> s -> f t), get : s -> a }` — with the dictionary an
  explicit argument (A3's D3 elaboration: `Functor f =>` *is* that arrow) and the class in the lens
  module (P19). The library runs `view`/`over`/`set`, a builder, `compose`, a type-changing lens,
  and the seven laws; the gate row `lens_example` prints `"36|7|37|36|jo!|TTTTTTT|n=36"` — a
  String and an Int through the SAME `run`, so a shared instantiation of the field would red it.
  A4 first had to fix two PRE-EXISTING alias defects (U0: an alias whose generic was first used
  under a binder expanded DISCONNECTED — an unsound accept that passed a String through a declared
  Int natively; and every alias shared one sentinel space — a compiler hang on an alias of an
  alias) and land the `type f.` binder itself (U1: body-determined and kind-MONOMORPHIC;
  `hkt_binder` flips to a live program). What is NOT claimed: the checker still refuses a
  **projection inside a `case` on a dictionary whose constructor parameter is not flexible** —
  concrete or skolem (`lens_dict_case`; the minimal twin has no binder, no skolem and no record
  field, so the seat is branch capture meeting the rigid ladder, not the lens) — which is the next
  checker unit's red-first row; `view` cannot be derived through `run` (`f := Const b` is a
  partially applied constructor, refused by `kindAdmitsBinding`; P10); the dictionary is never
  resolved (`given` inside a binder stays parked, U4/P6); and no Lean rule is mechanized. The
  reference is `docs/lenses.md`. **Number freeze** (MEASURED at `ecd6ba7`, the tree this unit's
  docs sit on — the unit moves no `src/` file): the fixture gate `PASS=809 FAIL=0`; `MATRIX.md`
  809 rows; the corpus `BYTE-IDENTICAL (196 artifacts = 196 baseline entries)`; the unit suite
  1700 PASS plus the four pre-existing VAL-REMOVAL reds (R5/R7/R8/VR3b3, ledger #938), 1704
  total (the F9 word-entry landings after `04a24f2` added seven rows to this count); Lean 224
  theorems unchanged (A4 touched no Lean file).
- **Rank-2 types are checkable where a signature puts them, and never inferable** *(A2b's four
  positions, plus A3f's package seat)*. A nested `type` binder is admitted — and **checked** — as a
  function's argument domain, a record field, an arrow's result, and an annotated `let`; it is
  refused **by name** everywhere else (a tuple element, a constructor argument or result, a bare
  synonym's top, and an inferred `let` polytype: §5.4's table; `a2b_tuplepos`, `a2b_ctorarg`,
  `a2b_aliastop`, `a2b_letgen`). The refusal is sound and over-refusing, and it is stated as the
  feature's boundary rather than as a defect: first-class polymorphism is a different feature, and
  the checker says so instead of silently dropping the binder to a monotype. **A2b landed and three
  citations moved** — `rank2_posrefuse`, `rank2_aliasfield`, and the alias check in the unit suite
  (`TestMain.elm:15415`) — one more than the pre-A2b paragraph predicted, and the ledger's
  parked-feature row names all three so the claim cannot outlive the refusal. **A3f then added the
  package seat** — a functor domain `{ m : S }` whose field type *contains* a binder rather than
  being one, checked field-by-field with the nested binder skolemised one level down (§5.4;
  `a3f_pkg_inline`, `a3f_pkg_result`, `a3f_example`) — which moves the checker's dispatch, not the
  position rule: the capitalised `{ M : S }` still does not parse, and v1 is non-dependent. What
  remains parked is the given **re-elaboration** that would consume a record of polytyped fields by
  splicing package applications (`docs/implicits.md` §3/§6, A3b-functor-reelab), not the positions
  and not the package type.
- **A hole may be filled by a term that is sound but not the one you meant** *(holesynth v1's four
  limits, re-checked at this freeze)*. Synthesis is a *search* whose result is re-inferred, so
  soundness is the ordinary checking soundness; what it does not offer is completeness or taste: a
  polytype target is refused defensively (`PolyTarget`, `Synthesize.elm:124`/`:152`), a hole under a
  `let`-generalized body is honestly `undetermined` (`hole_undetermined`), a branch-refined GADT
  index refuses as rigid (`hole_rigid`), and the candidate list is a diagnostic — `OSIER_SHOW_HOLES`
  is named in the documentation and appears in no source file. A hole therefore never leaves a
  bottom in a program, but it can leave `0` where a reader wanted a different `0`.
- **The annotation hole closes only what the body demands** *(M1's limits, each measured)*. The close
  runs at the clause tail and only *inspects* — the binding is an ordinary flex unification, so there
  is no new typing rule to mechanize and the Lean count is unchanged. Four limits bound it: the GADT
  **retry** tail's close is the same two calls as the plain tail but is exercised by no fixture (no
  GADT case carries a type hole); the **multi-clause** case (two clauses closing one annotation
  quantifier) is handled by unifying the later close with the earlier one and is pinned by no
  fixture, only probed (the probe refuses `missing field title`); a rigid **label** variable in the
  zonked shape is not refused, because the close's rigid guard covers type variables only — measured
  to add no power the explicit annotation lacks, since the scheme rewrite quantifies the label; and
  the unit door refuses an unclosable hole by name. A hole never leaves an open row behind, but it
  closes over *fewer* fields when the body demands fewer, and a caller passing a wider record is
  refused (`missing field extra`) — by design, and pinned.
- **The router is a dispatch generator, not a server, and its licence is the re-check** *(M2's
  boundaries)*. The deliverable is a pure `route : String -> String` plus a label-keyed table; HTTP
  serving, query parameters, a method matrix, body decoding, the tiny-model hole search (a separate
  mechanism, the next bullet) and a second Tea example are parked, and the miss is a `"404"` sentinel
  rather than a `Maybe`. The driver
  is two invocations because the report is written after stage 1 has typechecked its source list (the
  same-invocation `import M1Types` is refused, measured). The generated text's licence is a stage-1
  cross-check against the checker's report **plus** a fail-able stage-2 re-check, with the
  generator's own five identifiers fixed literals behind a reserved-name guard whose effect was
  measured with and without it; determinism is pinned within one host and session (two runs, `cmp`),
  not across machines.
- **The hole model is a landed mechanism, not a capability — the coverage lift is ZERO, and that is
  the result** *(M3's boundaries)*. With `OSIER_HOLE_MODEL` unset the compiler is byte-identical to
  the pre-M3 one (the corpus's `BYTE-IDENTICAL (170 artifacts = 170 baseline entries)` with the
  variable unset); the model is consulted only from the bounded search's own named refusal; and every
  candidate it proposes is re-inferred and unified by the same re-check the search's own term goes
  through, so **false accepts are zero by construction** rather than by measurement — which is a
  soundness property, not a claim that the term is the one a programmer would write. On the 22
  held-out fixtures the measured coverage does not move (**8/22 → 8/22**): 12 of the 14 refusals are
  shape refusals the model may not see, and the 2 that do consult it cannot be answered (a 27-byte
  term against a 16-byte answer budget, and an uninhabited target). The accept path with real weights
  is proven in-distribution (**6/6** on probes the trainer saw) and fails out of distribution
  (**0/8** on unseen constructor letters and literals), and the distillation premise of 1e5–1e6 pairs
  is **retracted** at this answer budget: the pool yields one natural pair, whose prompt is ~25× the
  model's context. Training a proper model is **deferred to GPU hardware**, and the cost of not
  deferring it is printed as a PROJECTION rather than a result (~54 days for 1e5 pairs at 100M
  parameters, from a measured 166 M MAC/s in plain node). The named levers, in value order: a bigger
  pool or a wider answer budget (the data wall binds before the runner does); GPU training for the
  50–300M band; and term quality, which no number in this paper claims.
- **The Links licence is the checker's licence, and the duplicate-field hole it leaned on is now
  closed — at three seats, with a named remainder** *(#550 closed; #588 remains)*. Stage 2 licenses a
  wrong field **name** (`missing field user`), and the duplicate one is no longer accepted: a record
  literal, a pattern and a concrete-base insertion all refuse with one message —
  ``a record field label must be defined once: `user` is defined twice`` — and the gate carries a row
  for each (`dupfield`, `dupinsert`, and `links_dup`, the staging reproducer that used to be a named
  limitation). The closure cost an accounted re-freeze of 2 of the 167 artifacts then in the corpus
  baseline (`fea3326`). Two doors stay open, stated as a remainder rather than smoothed into a
  scoping sentence: the record **type annotation** seat (`f : { x : Int, x : Int } -> Int` still
  typechecks — the annotation's conversion is pure and has no error channel), and the
  **row-polymorphic insertion** route (`upd r = { r | x <- 9 }` on a free row variable compiles and
  dies at run time), which would need a lacks-constraint on the row variable that the checker has no
  mechanism for (#588). The feature's soundness is still exactly the checker's — the difference is
  that the licence's duplicate-field door is fail-able now, and the two that are not are named.
- **The label is consumed at literal labels, not through the route pattern** *(C3)*. Inside the
  Links example's `apply`, a generic `getField` cannot be handed the `Alt` pattern's existential
  label — the label is rigid and `getField` must commit it (`… cannot be unified with {l:Int ->
  String| a}`), so the record is read at `getField (Label "user") links 42` sites. That is the same
  one-field discipline the label arc states elsewhere, measured again where a *library* uses it. The
  router's generated `table` is the second instance, and there the wall pays a dividend: the table is
  read at `getField (Label "user") table …`, and because each route's field is written by the
  generator at a literal label, two routes with one label are a duplicate field the checker refuses
  (`router_duplabel`) — the C3 wall and the #550 rule meeting in one row.
- **Surface gaps** *(all completeness, not soundness)*: no type-level strings (labels are
  surface strings; `Has "x" t ρ` is inexpressible, so the example fixes `l` by the record's
  signature instead); record literals are closed (an open row can only be *named*, never
  constructed — and a named open row has only the fields its type spells, so a body that
  reads a literal the row does not name is refused rather than read at run time: gate row
  `aliasrow_readl`); `{ | ρ }` bare-open does not parse; the update base must be a local
  variable.
- **The membership-witness reducer is not definable through a row-generic alias, and its inline
  form has no call** — with `read : type l t rho. Has l t rho -> State rho -> t` and body `rec.l`
  the declaration is refused (`is rigid (from the signature) and cannot be unified with
  {l:a| b}`, gate row `aliasrow_readl`, `main` @ `d3085ef`), and the refusal is *sound*: before
  the fix the same declaration compiled and `qbe-rt` halted at a call whose record lacked the
  witness's field (`read Here { n = 1, k = 7 }`, rc=1). The inline A7b shape compiles clean and
  errs `missing field l` at a concrete call (probe `s1`); the FSM example keeps the witness as a
  shape, not a working reducer (Section 1.4). Relatedly, argument order matters for the
  FSM reducers (record-first checks; the symmetric event-first form is rejected at its call
  site) — an inference-order artifact of the implementation, which we report and do not
  attribute to typing-rule bias.
- **The trusted-body residue is a representation problem** — the interpreter's holdout is a
  dynamic cast at the VM boundary (`a ≐ List a`), and the remaining trusted bodies decompose
  into lies of representation, not of refinement (Section 6.4): the honest fix is a surface
  change or an honest datatype, not more type theory.
- **Evaluation is self-corpus plus designed fixtures** — byte-identity is the *non-regression*
  evidence, not a benchmark claim, and we claim no user-facing benefit; we claim a characterized
  boundary. The one external program (Section 1.4) is a translation with three stated
  boundaries, not a corpus study. The adversarial hunt was three passes: five unsound accepts
  found and fixed (two in the first escape check, two in the shipping checks, one in the coercion
  surface, the last closed by a class-level repair), and one runnability bug the gate could not
  see; absence of more is evidence, not proof. No performance numbers are claimed (the
  retry fires only on the failure path).
- **The validator's assurance is bounded by its trust base, and its pilot's cost is not corpus-wide**
  *(Section 6.6)*. `midcval` reads the emitted `.ssa` text and nothing else: the frame ABI constants
  are **axioms**, an emit whose prologue disagrees with them is *refused* rather than accepted
  vacuously, and the invariants are proven once in Lean rather than searched for per run, so a
  verdict is a decision. Three limits follow and are stated rather than implied. It checks the frame
  contract on the emitted text and never the mid-c source, so **a GC-safe miscompile passes** — that
  is the differential gate's job, and neither mechanism replaces Section 4's typing development. Its
  own rows carry two known imprecisions: R1 rows on a value held in a register across a collecting
  call *inside a runtime seat* rank rather than convict (the origin table cannot resolve a `q_*` word
  there), and R2 rows on a slot written by a `blit` out of a temp are a known gap; the 10,117 R3 rows
  are a pre-existing **emitter** finding, open where it lives and not the validator's to fix. And the
  Datalog pilot is narrower than the validator: it is an optional stage that no gate phase calls, its
  cost was measured **per artifact on the 129 IL artifacts of the 32-bit emit** (5.4 s each, about
  2 m 15 s at `CHECK_JOBS=8`), and an aggregate over one fact set and one process is *not done* — so
  this paper claims seconds per artifact, never "seconds over the corpus". Its correctness half was
  gated two-sided on the artifact it was built to catch: `Vecfill.fill` at word width 4 answers
  **0 rows** on the current emit against **2,451** (2,003 of them value-slot writes) on the pre-fix
  emit.

**The staging half.** Contribution 6 is scoped by these facts, stated verbatim and not hedged:

- **Three DSL walls stood; all three are gone, and one of them was not what it looked like.** Each
  is a named finding with its message, and the demo's program set was never changed to use the
  shapes the walls had refused — it still builds its witnesses with `Here`. **D2 — dissolved, and
  it was a unifier arm.** `There` could not be *constructed* against a concrete row:
  `Var (Label "y") (There (Label "x") Here)` over `{ x : Int, y : Int }` errs `cannot unify a with
  {a:b| c}`. The constructor's *definition* was never the problem, and neither was the label: the
  wall was the unifier's kind guard refusing a **flex** row variable bound to a record outside
  branch mode, and the ADT-level kind fix that removed D3 removed that path with it. In the D2
  diagnosis's own probe table (`docs/research/label-variables.md` §14.2, two compilers built side
  by side for it) the construction, the label-free spelling, a three-deep walk, a consumer with a
  rigid tail, and a two-field environment both of whose fields are read through `There` all
  compile — but that is a *probe* record, not a gate row: the row that would pin it is not written,
  and the shipped flagship still builds its witnesses with `Here`, because a record row is unordered
  and `Here`'s `{ l : t | rho }` splits at whichever field the label names. Dissolving D2 exposed
  the more interesting defect, and it is the bullet above: the same unifier arm *accepted* calls
  whose witness the record cannot satisfy, and the accepted program halted at run time — that hole
  is closed, and the row-tail alias spelling that reached it is now refused at its declaration.
  **D3 — fixed.** A `Let` over an extended row was a kind mismatch: `cannot unify a with a (kind
  mismatch: a row variable vs a value type variable)`, because one ADT parameter carried two kinds
  across its own constructors (diagnosed in `docs/research/label-variables.md` §13.1). The repair
  is at the declaration: `ctorScheme` now pre-binds every ADT generic at the kind its own
  declaration gives it, so a parameter that is a row tail in one constructor is `KRow` in all of
  them, and the extended-row `Let` type-checks and *runs* (`d3row` → `15`, a nested extended-row
  `Let` with a GADT evaluator). The flagship's DSL still has no `Let` — its program set was not
  changed — so the shadowing case remains out of the corpus; the wall itself is gone, and the
  control shapes that still refuse do so for their own reasons (`D3ctl` → `missing field k`: no
  label term exists to commit `k`). **D4 — fixed, and mechanized.** `getField` could not sit behind
  a generic environment: `type variable a is rigid (from the signature) and cannot be unified with
  {l:a| b}`. The repair is the use-site record discharge of Section 4.1
  (`appRecordDisch`, with the freeze as its premise): `labelenvget` now compiles **and runs** to
  `52` — two different labels read over one record, so a wrong-field answer would move the sum —
  while the unlicensed shapes stay refused by name (`labelenv_noeq`, `labelenv_absorb`,
  `labelenv_leak`, `labelenv_wildcard`, `labelenv_twolabels`, `labelenv_krow`). What survives is a
  residue, stated in Section 4.1: the freeze's marks are permanent for the branch's remainder, and
  the one-level recursion on a second rigid variable has no Lean image. The twin still reads a
  variable by its *name* (`labelName` + an association list) — the same name the residual carries —
  because its environment is a list of name/value bindings, not a record: the environment's typing
  is row-indexed, its runtime form is name-keyed (Section 6.7).
- **The typed route's residual is lambda-shaped, and binder ORDER is unchecked.** A checked binder
  is a `Code ctx τ` value, so it cannot sit on a raw template's definition left-hand side: the
  typed route has its own pin (2,479 B) and `answer5 = (\x -> (\y -> (x + y)))` rather than the raw
  route's `answer5 x y = (x + y)`. And a context is an *unordered row*, so a program whose two
  labels have the same type type-checks with the binders in either order; the emit writes them in
  the program's reading order and the residual's *behaviour* is what pins the result — no row
  refuses the other order. Two further limits are the parser's, not the rule's: a typed quote
  written directly inside another typed quote's body (rather than spliced) has its source text
  sliced into the residual, and the reference's spelling is the label's run-time string. The typed
  route's timing and `.ssa` size are unmeasured (Section 6.7).
- **The staging surface is v1, and the two routes carry different disciplines.** The flagship runs
  on *both* routes, and two boundaries must not be conflated: the *hook's* boundary — text written
  by a generator, then compiled — is re-parse plus re-typecheck of the emitted text, not the
  calculus's ambient-store rule, while the *typed quote's* boundary IS the ambient-store rule
  (Section 6.7). The
  *typed* route implements that rule, but it has no lifting
  (`.[ n ].` yields the text `n`) and no `Code τ → String`: it reaches the hook only through
  `render`, so the generator that drives `--stage` is a raw template and the AST-building
  translation (`CodeExpr` at the surface) is not built. That is why the paper claims
  the *calculus* soundness (the staging arc's Lean spine) and the *implementation's* re-check
  separately and never conflates them.
- **`Label Int` is accepted as a phantom signature**, and a user type `Label` reached only through
  `import X exposing (..)` does not shadow the builtin (the wildcard-import limit). Both are
  documented residual limits, both soundness-neutral.
- **The selfhost lane computes floats but cannot print them** (printing a float segfaults, in the
  printer's recursion), so stage-1 generators run on the node lane and the native driver twin is
  not built. The flagship is unaffected (its generator is String-valued), but the paper must not
  imply the staged path is self-hosted.
- **The stage-1 interpreter lane: what was open is now gated, and what is not is named.** The lane
  carried six defects when the staging work started and all six are closed, each by a named
  assertion of its own in `tools/qbe/interp-gate.sh`: the tuple-stride shift (B6) and cons-chain
  equality (B8); unit patterns and the `Platform` shapes that died at `config.init ()` (B4/B5 — a
  hello-world `Platform.worker` now runs interpreted end to end, with `Platform.program`'s init
  asserted interpreted-only because native *drives* the program while this lane prints it); the i64
  division that corrupted `String.fromInt` beyond ~10 digits (B10); and the two fixture divergences,
  `arraybasic` 20919 vs 20799 and `dictstress` 1533355 vs 1533354 (B9), pinned against the same
  expected files the native rows assert. What remains open on the lane is named as it was —
  `compare` on mixed Int/Float tags, and the selfhost lane's float *printing*, the bullet above —
  and the flagship needs neither: it carries records and Ints, which is why its numbers did not move
  when the six closed.
- **The timing spread is single-host and single-shape** — 41.0×, 39.6× and 40.8× are one property
  measured in three sessions on one host, on one workload (a balanced 511-node tree, 2000 calls,
  `benchSum` 512,256,000 unchanged across both DSL versions). The *direction* of the de
  Bruijn→label change is honest; its cause (the twin's lookup became a name walk) is
  **INTERPRETATION**, not isolated by measurement. Timing is not a gate assertion. A fourth
  reading on the current tree — 38.3×, staged 6.73 ms against the twin's 257.62 ms, seven runs a
  side — is printed *apart* from the spread rather than folded into it: since the typed route
  landed, the twin evaluates a token it ignores once per benchmark call (functions 317 → 318), so
  its side of that ratio moved for a reason that is not the staging discipline.
- **The self-host fixed point is measured on an older tree.** The byte-identical `--verify` result
  (63,884,936 B) is from an earlier commit; later units moved the selfhost sources and the check
  (a ~58 min instrument) has **not** been re-run. The artifact note must cite the commit it was
  measured on. This is the one limit that is a to-do, not a statement.
- **The `--stage` hook's unpinned branches**, stated so a referee's spot-check does not over-read
  the gated rows: `.mid` sources in either stage are unexercised; the stage-1 onError refusal and
  the generator-exit-non-zero branch are implemented but no gate row pins them; the
  `OSIER_STAGE_DIR` default is unexercised; determinism is pinned within one host and session (two
  runs, `cmp`), not across machines. The v1 *syntax* limits are the same list as before: quotes do
  not nest; `>.` and `.~` cannot appear literally in template text; a splice's closing `.` must not
  be followed by a lower-case letter; one generated module per invocation.

**Future work, as the parked lists actually have it.** Five queues, each owned by a document rather
than by this paper; the metatheory items Section 9 names are not repeated here, and an entry is
listed only where the queue itself lists it, with the row that flips when it lands.

- **Stages 4 and 5 of the mechanization** *(the Lean typing arc; weeks each)*: stage 4 makes
  unification a relation and proves its soundness and the substitution lemma — the premise every
  "argued" paragraph of Section 4 is conditional on — and stage 5 carries full progress and
  preservation for the core fragment. Beside them, the named premises the paper's own marks point
  at: R-KIND-APP with its injectivity premise, a *kinded* `appPoly` skolem, R-CHECK-POLY's type rule,
  and the `Resolves` relation behind modular implicits, whose v1 soundness is gate-level
  (`docs/research/row-gadt-calculus.md` §8 item 12; `docs/implicits.md` §6). The record-bodied
  discharge is *not* on this list — it landed with its freeze premise (`appRecordDisch`, Section
  4.1) and its refutation of the unfrozen form.
- **Kind and position work** *(`docs/hkt.md` §8, P1–P7)*: cross-module kinds (P1 — the imported-ADT
  false reject `aliasrow_xmodule` is its red-first row), convert-time arity and unknown-name
  validation (P2), kind-annotation syntax (P3), higher-rank and row/label-transformer kinds (P4 —
  `hkt_domain` flips), kind polymorphism proper (P5: kind variables and a `type k.` binder; the
  landed `type f.` binder is body-determined and kind-monomorphic), per-call-site `given` resolution
  (P6 — `a3_given_parked` is the wall it flips), and the Lean statement of the application rule (P7).
  Each refusal these address is fail-closed today, which is why they are a queue and not a hole.
- **The resolver and the record seat** *(`docs/implicits.md` §6)*: superclass and inductive search,
  defaulting, local instances, the functor re-elaboration (`A3b-functor-reelab` — the package *type*
  and its application check landed; what remains is the given re-elaboration that splices package
  applications instead of dictionaries), row-polymorphic signatures (never "1ML-style": 1ML has no
  row polymorphism), the parametric constraint whose argument is a GADT index
  (`given_codec_parametric`), and the `{| r |}` bare-tail-first spelling. (The record-update seat
  the earlier drafts queued was fixed by A3f U3 — `polyFieldOf` dispatches `containsForall`, and
  `a3f_upd_inline`/`a3f_upd_rigid` are the landed rows.) Canonicity is *not* on
  this list: it was abandoned, and the claim is uniqueness per resolution.
- **The staging and label residuals** *(`docs/staging.md`; `docs/research/label-variables.md`
  §15/§16)*: the flex-literal discharge defect — LANDED (fix shape B, `recheckDischarged`; the
  delete-or-invert row inverted and the six `flexlit_*` rows are the pins), the **binder
  order** of two equal-typed contextual binders (a context is an unordered row, so no row refuses
  the other order), a typed quote written directly inside another typed quote's body, the typed
  route's unmeasured timing, and adopting the typed-quote form in the compiler's own sources (each
  adoption owes `--emit-check` plus emit byte-identity). One asymmetry is queued as a defect rather
  than a limit: a rigid row variable meeting a bare `{| b}` is refused in one orientation and
  aliased in the mirrored one.
- **The artifact and the evaluation** *(Section 6.6 and this section)*: the emitter's R3 finding
  (10,117 unscanned defuns keeping a value temp live across a collection point) is open in the
  emitter; the Datalog pilot has no aggregated fact set, so its cost stays per artifact; the
  self-host fixed point has not been re-run since the selfhost sources moved; the `--stage` hook's
  unpinned branches are named above and one of them (`OSIER_STAGE_DIR`'s default) is a one-line
  exercise; and the evaluation's two gaps are what an outside user would close — a second external
  program beyond the FSM translation, and an independent study, since we claim a characterized
  boundary and no user-facing benefit. The adversarial battery now exists (`tools/g13-battery.sh`, 30 probes) and its first pass found
  two unsound accepts in the current rule — nested-case delayed row equations escaping at the
  clause-result unify (row `G13-U1` in the battery's RESULTS.md, fix owed).

**A methods note on where these measurements were taken** *(an artifact of the build, not a
limitation of the language)*. Since the emit was made working-directory sensitive (`7554d0e`), every
build, gate and corpus run the numbers in this paper rest on is performed **inside a git worktree**,
and every corpus freeze is captured from a worktree build; a build at the repository root is scratch
and its `.ssa` bytes are not comparable. Two consequences a referee reproducing the chain should
know. First, the freeze note above was captured that way, and a run from a different directory can
move artifact bytes with no source change; that is a build-provenance rule, not a language
limitation. Second, the corpus check *had* **one racy artifact**, and this is its record rather than
a caveat about the current tree: twelve gate rows register `defuncv.ssa`, the batch script's dedupe
keyed on the whole plan line (which holds no space), so twelve compiles wrote one path and the
artifact was whichever of them wrote last — the committed baseline then held `Defuncv.rawCap`'s emit,
a run at `29dc2cc` produced `Defuncv.multiCap`'s, and the other 167 artifacts were byte-identical
(ledger #653). `c6d33b2`, inside the same landing range, keys the dedupe on the name field
(`tools/osier-corpus-ssa.sh:84`, `-F'|'`, so the first registration wins) and re-froze that one entry
to `102c0bdb…`, the `main` entry's emit; two consecutive `--freeze` runs are byte-identical since, and
at this freeze the step prints `BYTE-IDENTICAL (170 artifacts = 170 baseline entries)`. The defect was
real when it was measured, and it is repaired rather than papered over.

---

## 9 Conclusion

The conflict between row polymorphism and GADT refinement is an artifact of eager global
solving, not of the features: a row variable under a branch-local equation is coherent,
useful, and *characterizable* once the equation is captured rather than solved, type equations
are discharged at results while row equations never are, and the discipline's costs are
located — principality in exactly the fragment that refines a signature variable through two
sibling branches, expressiveness in the insertion the discipline must reject. The discipline
is implemented, measured against a byte-identical corpus, mechanized where it is load-bearing,
and falsifiable where it is not: the fixtures that pin its boundary are the artifact's
regression gate. What remains open — general soundness, the refutation condition's
generalization, the restrictable-variant dual (the calculus is phrased so the dual statement
is a polarity flip), and whether fragment Q admits Wand-style finite complete sets — is
stated, not hidden.

---

## Appendix A: the fixture matrix (the evidence spine)

Every designed program this paper cites, gate-registered and re-measured on the current tree
(`tests/elm-fixtures/run-elm-gate.sh`, PASS=552 FAIL=0; the gate also holds the pre-existing
corpus fixtures). The oracle is the compiler's output artifact, never the process exit code; the
`run` rows execute the fixture natively and diff its printed value against the same pinned
expected output (Section 6.6), while `clean`/`err` rows assert the compile outcome only.

**Table 1.** The fixture matrix (the evidence spine). Source: the gate
`tests/elm-fixtures/run-elm-gate.sh`, whose complete registry is generated as
`tests/elm-fixtures/MATRIX.md` (552 rows, by `tools/gen-fixture-matrix.sh`; staleness check
`tools/gen-fixture-matrix.sh --check`) — this table is the paper-cited subset, with the claim
each row pins; where the two disagree, the registry and the gate win. The `measured` column is
re-derived by `tools/osier-numbers.sh`.

| fixture | claim pinned | measured |
|---|---|---|
| `rowgadt_select` | the Figure 1 program: capture + discharge types `select` | clean |
| `rowgadt_setx` | update under refinement; domain-preserving, no escape | clean |
| `rowgadt_absentfield` | selection licensed only by equation heads | err `type variable a is rigid … {zz:a\| b}` |
| `rowgadt_escape` | a row equation needed at the result escapes | err `escaping row equation …` |
| `rowgadt_eval` | Tier-T discharge; the canonical evaluator | run `[cons 1 . true]` |
| `rowgadt_evalbad` | Tier-T re-check rejects a wrong body | err `escaping row equation … (to String)` |
| `rowgadt_het` | heterogeneous container: rigid existentials + use-discharge | run `"hi3"` |
| `rowgadt_noescape` | a constructor existential may not escape its branch | err `type variable a is rigid … String` |
| `rowgadt_l3i` | L3 row (i): the witness encoding *infers* | run `"3"` |
| `rowgadt_l3ii` | L3 row (ii): the native form is *not inferable* | err `cannot unify {k:a\| b} with {\| a}` |
| `rowgadt_l3iii` | L3 row (iii): plain row access infers | run `1` |
| `rowgadt_hget` | the witness-encoded HList, recursive case | clean |
| `rowgadt_hget_bare` | position-directed rigidity's one genuine flip | clean |
| `rowgadt_hget_escape` | H2-b direct: the tail at the head's type | err `escaping row equation …` |
| `rowgadt_hget_badhead` | wrong body at the recovered index | err `type variable a is rigid … String` |
| `rowgadt_escape_launder` | the let-laundering counterexample, closed | err `escaping row equation …` |
| `rowgadt_escape_wildcard` | the wildcard sibling leak, closed | err `escaping row equation …` |
| `rowgadt_ce1_prealias` | CE-1: the `dropIntroduced` scoping bypass (pre-alias before the result unify) | err `escaping row equation …` |
| `rowgadt_ce2_barevar` | CE-2 (GADT form): a bare scrutinee over-generalises and over-refutes | err `cannot unify Int with String` |
| `rowgadt_ce2_plain` | CE-2 (plain-ADT form, not GADT-specific) | err `cannot unify …Expr with String` |
| `rowgadt_ce3_fieldalias` | CE-3: the flex→rigid alias drops `a ~ List a` unexamined (a wrong-typed value) | err `type variable a is rigid` |
| `rowgadt_ce3a_tuple` | CE-3 class (a): the alias forms inside a tuple | err `infinite type` |
| `rowgadt_ce3b_prealias` | CE-3 class (b): the alias forms before the result unify | err `infinite type` |
| `rowgadt_ce3c_let` | CE-3 class (c): the alias forms through a `let` | err `infinite type` |
| `rowgadt_shape_rebuild` | the domain rule accepts the legitimate rebuild | clean |
| `rowgadt_dup_rebuild` | duplicate-label equation bodies rebuild exactly | clean |
| `rowgadt_dup_fewer` | the *pinned false reject* (do not weaken) | err `cannot unify a with {x:Int\| a}` |
| `rowgadt_fsm` | the external FSM compiles and runs | run `"open:42"` |
| `rowgadt_fsm_bad` | illegal transition rejected at construction | err `missing field closed` |
| `rowgadt_fsm_narrow` | per-branch narrowing: a wrong-field read errs | err `cannot be unified with {broken:a\| b}` |
| `rowgadt_fsm_nested` | the source's nested-chain match shape | run `"open:42"` |
| `rowgadt_fsm_nested_bad` | nested wrong-field read errs | err `cannot be unified with {broken:a\| b}` |
| `adtgaps` | a missing possible arm is a compile error | err `non-exhaustive case` |
| `refutpos` | an impossible arm is refuted, not required | run `5` |
| `refutneg` | a possible arm is NOT refuted | err `non-exhaustive case` |
| `refutbare` | a bare flexible index never licenses refutation | err `non-exhaustive case: missing B` |
| `stagegen` | the raw quote/splice surface: the generator's text IS the emitted module | run `"module StageEmit exposing (main)\n\nmain : String\nmain = "hello, world!"\n"` |
| `stagewords` | a template's text pieces are the parser's, not a regex (dots and spaces survive) | run `"dot.sep 2 and bob"` |
| `stagenoq` | a splice outside a quote is refused by name | err ``a splice `.~e.` is only valid inside a quote`` |
| `stageopen` | an unterminated template is refused by name | err ``unterminated quote: the template must be closed with `>.` `` |
| `stagedinterp_main` (4 rows) | the flagship, raw route: staged and generic executions agree; two `--stage` runs are byte-identical; the residual text is pinned | run `"3:10:7:104:9:true:512256000"` (both) · `StagedEmit` twice · `StagedEmit` = `stagedinterp.module` (2,466 B) |
| `stagedtyped_main` (3 rows) | the flagship, typed route: the same full line, its own lambda-shaped pin, two runs byte-identical | run `"3:10:7:104:9:true:512256000"` · `StagedTypedEmit` twice · `StagedTypedEmit` = `stagedtyped.module` (2,479 B) |
| `stagedtyped_oracle` | the two routes' text agrees byte for byte, program by program, in one native binary | run `"p1=ok:p2=ok:pb=ok:p3=ok:p4=ok:p5=ok:bench=ok"` |
| `stagedtyped_open` | the licence is the binder: open code with no binder is refused by the checker at stage 1 | err `open code cannot be rendered: bind x first` |
| `typedquote_binder_ok`, `typedquote_ref_merge`, `typedquote_binder_alias` | the binder's residuals: a checked binder types its body; two references' contexts merge; a flex alias of the equation body still unifies (the acceptance half) | run `"(\x -> x + 1)"` · `"(\x -> (\y -> x + y))"` · `"(\q -> q)"` |
| `typedquote_binder_branch` | the result-site rebuild runs on the **frozen** body: a reference-established context may not escape a branch | err `escaping row equation` |
| `typedquote_clean` | a typed quote outside any branch, over an ambient variable | run `"40 + 2"` |
| `typedquote_mini` | the typed staged interpreter *typechecks*; no lifting, so the residual is the binder's name | run `"(n) + ((n) + (n))"` |
| `typedquote_residual` | a `Code Int` leaf spliced where its index is expected | run `"(1) + ((2) + (3))"` |
| `typedquote_escape` | the calculus's §9.2 counterexample, refused **in the checker** | err `CodeResult tier_R` |
| `typedquote_notstring` | `Code τ` is not `String` | err `cannot unify Code Int with String` |
| `typedquote_badbody`, `typedquote_badsplice` | the template's body and its hole obey the ordinary rules | err `cannot unify number with String` · `cannot unify number with Code` |
| `labelname` | the generator's name source is the label term, through `--stage` | run `"x"` |
| `labelget` | `getField` with the record's head spelled as the label variable | run `"7:hi"` |
| `rowgadt_lvar` | a label variable in a row, carried to a residual | run `"(1 + x)"` |
| `rowgadt_lvar_refuse` | a label variable cannot be selected through without the label as a term | err `is rigid` |
| `labelrefuse` | the monotone surface rule | err `is a label variable here` |
| `labeluser_type`, `labeluser_ctor` | a user `Label` type shadows the builtin | run `"5"` · `"x:y"` |
| `d3row` | D3's wall, fixed at the declaration: a nested extended-row `Let` under a GADT evaluator type-checks **and runs** | run `15` |
| `labelenvget` | D4's wall, fixed and mechanized: `getField` behind a generic environment, two labels over one record | run `"52"` |
| `labelenv_noeq`, `labelenv_absorb`, `labelenv_leak`, `labelenv_wildcard`, `labelenv_twolabels`, `labelenv_krow` | the record discharge's six refusals, each by name (no equation; the body absorbed; the field leaked; a wildcard; two labels; a row target) | err `is rigid (from the signature) and cannot be unified with {a:b\| c}` · `cannot be unified with {a:Int\| b}` (×4) · `cannot be unified with {y:Int\| a}` |
| `rank2_id`, `rank2_spec`, `rank2_nested` | rank-2's accepts: one parameter at two instantiations; the SPEC shape (a value with its own `type a.` head); a domain that *contains* a polytype | run `"1\|x"` · `"1\|x"` · `2` |
| `rank2_alpha` | α-equivalence: two **independent** annotations may reuse a binder name (the no-shadowing rule's false-positive guard) | run `1` |
| `rank2_handler` | the trout-shaped handler: one polymorphic argument at `Desc Int` and `Desc String`, passed along the recursion | run `"/sum=(1 + 2)=>3;/greet=(<hi> ++ <!>)=>hi!;"` |
| `rank2_flagship` | the flagship's `compile` at four uses over three instantiations, incl. the open row through its quote binder | run `"(1 + 2)\|(if (1 < 2) then 10 else 20)\|((1 + 2) < 4)\|(\\x -> (x + 3))"` |
| `rank2_render_name` | a rank-2 parameter *named* `render` compiles (the resolution-based door) | run `"2;1;0\|<hi>"` |
| `rank2_rigid_neg`, `rank2_branch_neg`, `rank2_escape_neg` | rank-2's three sound refusals: the argument is checked not inferred; a field-select on the skolem inside a GADT branch; the escape premise | err `cannot unify number with a` · `is rigid (from the signature) and cannot be unified with {x:a\| b}` · `the polymorphic binder's type variable escapes its position` |
| `rank2_posrefuse`, `rank2_aliasfield`, `rank2_shadow` | the position rule and its alias closure (result position and the alias-composed record field are now **checked**; a reused binder name stays refused) | run `"2\|x"` · run `41` · err `a nested `type` binder may not reuse a name …` |
| `rank2_openbinder_neg` | the L1c staging door unchanged by rank-2: open code still needs its binder | err `open code cannot be rendered: bind x first` |
| `links_main`, `links_det`, `links_emit_text` | the Links record generated as text the compiler then typechecks: end to end; two runs byte-identical; the generated module == the 674 B pin | run `"/user/42\|user=/user/42=>42;search=/search/q/cat=>cat;"` · `LinksEmit` twice · `LinksEmit` = `links_emit.module` (674 B) |
| `links_oracle` | every generated field == the hand-written twin == the generic builder, exact String, in one native binary | run `"user=ok:search=ok:link=ok"` |
| `links_mismatch`, `links_notlist`, `links_openrender`, `links_rigid` | the licence's fail-ability and the three walls the shape is built around | `missing field user` · `cannot unify number with` · `open code cannot be rendered: bind n first` · `type variable a is rigid (from the signature) and cannot be unified with String` |
| `hole_synth_adt`, `hole_synth_record`, `hole_synth_fun`, `hole_synth_deep`, `hole_synth_value` | hole synthesis's accepts: an ADT ctor, a record with defaults, a function, a two-level type, an in-scope value | run `"red"` · `"\|0"` · `0` · `"0\|0"` · `0` |
| `hole_unchecked`, `hole_undetermined`, `hole_rigid`, `hole_toodeep`, `hole_never`, `hole_quote` | hole synthesis's six refusals, each named: undetermined (two spellings), at a rigid variable, deeper than the bound (candidates listed), no constructors, inside a typed quote | err `cannot synthesize a term for a hole whose type is not determined by its context` (×2) · `cannot synthesize a term at the rigid type variable` · `… after depth 3 - candidates tried: MkL1/1` · `… candidates tried: (none)` · `a synthesis hole inside a quote is not supported yet (holesynth U2)` |
| `letgen_rigid_launder`, `letgen_alias_launder` | the F0 laundering, red-first and now closed: a `let` alias may not generalize a rigid/lambda-bound variable (§6.3) | intreject `cannot unify number with a` · `cannot unify Int with String` |
| `dupfield`, `dupinsert` | the duplicate-field refusal at the record literal and at a concrete-base insertion (§6.9's #550 note) | err ``a record field label must be defined once: `user` is defined twice`` · ``… `x` is defined twice`` |
| `links_dup` | the staging reproducer that used to have no green row: a generated record with a duplicate field now FAILS the build | err ``a record field label must be defined once: `user` is defined twice`` |
| `m1_handler`, `m1_multifield`, `m1_nested` | the annotation hole closed over the body's demands and RUN: one field, two fields, a nested row | run `"x"` · `"ab"` · `"deep"` |
| `m1_undetermined`, `m1_rigid`, `m1_nonrow`, `m1_twohole` | the close's four named refusals, each at the `_`'s own range (§6.10) | err ``an annotation hole `_` is not determined by its definition's demands`` · ``… cannot be closed over a shape containing a rigid type variable`` · ``… was constrained to a type that is not a record row`` · ``two annotation holes `_` would share a row; the interaction is refused`` |
| `m1_conflicting`, `m1_extra_field` | conflicting demands are the ordinary unifier's; a caller wider than the closed record is refused | err `cannot unify Int with String` · `missing field extra` |
| `m1_unchecked` | the unit door: a hole the close cannot reach (an alias body) is refused by name | err ``an annotation hole `_` is not closed yet (M1 U2)`` |
| `m1_stage` | the report: `<out>.types.json` and `$OSIER_STAGE_DIR/M1Types.elm` are byte-identical to their pins | clean |
| `router_app` | the handlers and the route list with no staging and no generated code (§6.9) | run `"user 42\|index\|2"` |
| `router_types` | the report, both artifacts, byte-identical to their pins | clean |
| `router_main` | the generated dispatch and table, consumed beside the handlers through `--stage` | run `"user 42\|404\|user 42"` |
| `router_emit_text` | the module the hook WROTE == the 1,648 B pin | clean |
| `router_oracle` | every generated path answer == the hand-written twin's, and the table at a literal label, in one native binary | run `"user=ok:index=ok:miss=ok:table=ok"` |
| `router_det` | two generating runs write byte-identical text | clean |
| `router_mismatch` | a handler name that does not resolve fails the build at stage 2 | err `unknown name: handleUserz` |
| `router_badparam` | a param type that disagrees with the report stops the build at stage 1 and writes no module | err ``… declares no `module <Name>` header …`` |
| `router_duplabel` | two routes with one label fail the build at stage 2 | err ``a record field label must be defined once: `user` is defined twice`` |
| `hole_toodeep` (hatch ON), `m3row` | a hole the bounded search REFUSES is filled by the model's candidate, re-checked, and RUN (§6.9's M3 block) | run `0` |
| `m3_refuse` (`m3reject`) | the model's proposal is re-checked and refused, and the refusal LISTS it rather than dropping it | err `… after depth 3 - candidates tried: MkL1/1 + model: 0` |
| `m3det`, `m3rdet`, `m3k`, `m3seed`, `m3bad` | determinism with the stub and with the real runner (one sha256 each), `K` respected, the seed moving the proposals only, and a missing model falling back to the phase-1 refusal with a nonzero exit | clean |
| `m3bench` | a 100M-parameter int8 model loads and runs one forward; the timing is PRINTED into the gate log, never asserted | clean |

Re-homed probes the paper cites (not gate-registered; reproducible from
`examples/research/` with the documented one-liner): the typed-representation experiment
`probeA`/`probeA2` (clean) and `probeA_neg` (a wrong `compare` body is rejected,
`cannot unify number with String`) — the trusted-body decomposition of Section 6.4;
`gNeg_letcase.elm` — the retry's completeness boundary (`cannot unify Bool with Int`);
the duplicate-label
battery `dup-hunt/e1–e7` (six must-error escape shapes and the one exact-rebuild accept,
`e3_swap`, clean).

## Appendix B: the mechanization inventory

One Lean project (`lean/`, `lake build` clean; 224 theorems — 98 in the row and typing arc, 126 in
the staging arc — 3 axiom parameters, 0 `sorry`/`admit`; the count is the reproducibility chain's,
and a column-0 `^(theorem|lemma)` count answers 208, see the freeze note). Cited by theorem name
throughout.

| file | theorems | content |
|---|---|---|
| `RowGadt.lean` | 28 | the row algebra; H1 (five theorems, Section 4.2); H2-a truncation; H2-b domain rule, exactness, over-approximation, alias/counterexample lemmas |
| `RowGadtEscape.lean` | 4 | the two hunt counterexamples mechanized: `H2b_no_quantify_refined_tail`, `H2b_wildcard_leak_shape`, plus the generalization lemmas |
| `Update.lean` | 11 | the update theorem and its insertion dual (Section 4.5) |
| `Typing.lean` | 4 | the constraint-based judgment skeleton: the rule set, with `Unifies`/`Captures` as axiom parameters, including `appRecordDisch` (the use-site record discharge, `Rigid.union R (rigidOfFv τ)` as its `Unifies` premise), `rigidOfFv`, the rank-2 pair `appPoly` + `lamR` (§6.8), and its four theorems — `rank2_positive` (the derivation through a *variable* argument, expressible without `lamR`), `appPoly_escape_forbids` (the inverted escape premise), `lam_identity_types` (the λ instance), and `substTyVar_poly_rebind` (the capture guard, Section 2.1) |
| `TypingStore.lean` | 33 | store lemmas: weakening, monotonicity, the R-LET refined-tail exclusions, `tier_R_forces_escape`, `refinedTailVar_iff_insertionRejected`; the record rule's four theorems — `rigidOfFv_record_tail`, `determined_not_rigidified` and its `.row` twin (the third class: R-EXISTS does not rigidify a determined row quantifier), and `appRecordDisch_freeze_necessary` with its falsifier written down as a checked `example` |
| `Preserve.lean` | 18 | record-operation preservation (Section 4.6): `sel`/`selDisch`/`upd` preserves, the two-tier soundness, the first-occurrence correspondence; `unifies_field_projection` as the third axiom parameter |
| `Staging.lean` | 23 | the staging arc's interaction: `staging_escape_counterexample` (the prohibition, unconditional), `naive_types_the_escape`, `payload_untypeable_ambient`, `clean_rejects_escape`, `clean_rejects_escape_through_a_binder` (the same refusal under a binder), and `no_ill_scoped_code` with its clean-mode and splice corollaries (Section 6.7) |
| `Residual.lean` | 19 | residual soundness with the store premise `Relocates` *named and proved necessary* (`relocation_fails_for_the_branch_store`), `complete_staging_sound` unconditional, and `naive_residual_unsound` one mode over on the same term |
| `CodeExpr.lean` | 33 | the code datatype `CodeExpr : Ty -> Type` as inert typed trees; the label binder `CLam` with `clam_hygienic` (every hole is the binder's label at an instantiated declared type, or ambient, or bound in the tree) and `holes_clam`; the **total** residual (`ResidualT.exists`, `Reifies.det` — theorems, since Lean forbids large elimination from the Prop-valued `SType`); `holes_ambient_licensed` (generalized to a tree induction); `naive_tree_untypeable_where_emitted` |
| `Emit.lean` | 51 | emission determinism as a corollary: `residual_text_deterministic` on `[propext, Quot.sound]` only, `mode_blind_text`, `naive_escape_has_one_text`, `demo_quote_text_is_unique`; the binder's clause `emit_clam` and the datatype census (`allTreeForms_census`, 5) |

The three axioms are parameters, not gaps in proofs: `Unifies`/`Captures` are the unifier as a
parameter of the theory (Section 4.1), and `unifies_field_projection` is the one property the
plain-selection preservation case needs of the abstract unifier. Every other theorem closes
against the local Lean binary with no sorry.

---

## References

Provenance follows the companion survey (`docs/research/osier-related-work.md`), which is this
bibliography's source: **[M]** marks a work retrieved and read from its primary source (a URL is
given wherever the survey records one), and **[SECOND-HAND]** marks a work carried exactly as the
survey carries it, not retrieved. The list contains exactly the works this paper cites or names.
Entries are alphabetical by author surname, or by system name where the paper cites a work by its
system name (Koka, PureScript, OCaml, Links, GHC); the OCaml language, its release notes, its
issue tracker, and its maintainers' forum record are grouped under O. Where the survey records no
title for a work, the entry gives the survey's own descriptor of it; where it records no URL, none
is given. A later bibliographic fill-in pass supplied the missing detail — published titles and
canonical URLs where the survey carried a descriptor or no URL, and the thread/issue titles and
dates for the forum and tracker entries. It read nothing the survey had not read, so the
provenance markers are unchanged: a work the survey carries as [SECOND-HAND] stays
[SECOND-HAND] even where its URL was located, because locating a work is not reading it.

- **Augustsson, L. — Djinn.** *Generate Haskell code from a type* (the `djinn` package): an
  intuitionistic-propositional proof search whose proofs are emitted as Haskell expressions.
  BSD-3-Clause; versions 2008.1.18 … 2025.2.21, current release uploaded 2025-02-21; source repo
  github.com/augustss/djinn. https://hackage.haskell.org/package/djinn [M — the package page and
  repo read 2026-11-26; there is no peer-reviewed paper by the author on the tool to cite, and the
  entry says so rather than inventing one]
- **Castagna & Peyrot (2025).** *Polymorphic Records for Dynamic Languages* — presence
  polymorphism over optional fields in a set-theoretic type system. OOPSLA'25 (Proc. ACM Program.
  Lang. 9, OOPSLA1, pp. 1464–1491). arXiv:2404.00338. https://arxiv.org/abs/2404.00338 [M, lit]
- **Chen & Erwig (2016).** *Principal type inference for GADTs* — branch refinements represented
  by choice types `D⟨φ̄⟩`, typing separated from reconciliation. POPL'16. Author's version,
  retrieved 2026-10-06: https://web.engr.oregonstate.edu/~erwig/papers/TypeInfForGADTs_POPL16b.pdf
  (the ACM DL remains CAPTCHA-blocked). [M this pass]
- **Fan, Xu & Xie (2025).** *Practical Type Inference with Levels*. PLDI'25.
  https://sec-r.github.io/papers/pldi25level.pdf [M this pass]
- **Garrigue & Rémy (2012).** *Tracing ambiguity in GADT type inference* (3-page abstract).
  http://gallium.inria.fr/~remy/gadts/Garrigue-Remy:gadts@abs2012.pdf [M, lit]
- **Garrigue & Rémy (2013).** *Ambivalent Types for Principal Type Inference with GADTs* —
  `ν(a).M` introduces a rigid variable, quantified flexible at scope exit; scoped equations may
  not leak out of a branch. APLAS'13.
  http://gallium.inria.fr/~remy/gadts/Garrigue-Remy:gadts@aplas2013.pdf [M, lit]
- **Garrigue (2013).** OCaml compiler revision 13221 (2013-01-29), posted in ocaml/ocaml issue
  #5724: "At long last I have removed this restriction on the presence of polymorphic variants…"
  — the fix that lifted the 4.00-era restriction, shipped in 4.01.
  https://github.com/ocaml/ocaml/issues/5724#issuecomment-472965878 [M — GitHub API]
- **Gaster & Jones (1996).** *A Polymorphic Type System for Extensible Records and Variants*.
  NOTTCS-TR-96-3. http://web.cecs.pdx.edu/~mpj/pubs/96-3.pdf [M this pass]
- **GHC.** User's Guide, the `HasField` extension — class-triggered unification on record GADTs
  (`HasField unGadt (Gadt t) b` reduces by unifying `t ~ [v]` and `b ~ Maybe v`).
  https://downloads.haskell.org/ghc/latest/docs/users_guide/exts/hasfield.html [M, lit]
- **Gissurarson, M. P. (2018).** *Suggesting Valid Hole Fits for Typed-Holes in Haskell* — MSc
  thesis, Chalmers; hole fits as ranked *suggestions* for a typed hole, and its account of Djinn as
  a hole-fit tool. [SECOND-HAND — search snippet only; the PDF did not convert in this
  environment, so nothing is quoted from it]
- **hdgarrood (2019).** Post in the PureScript discussion forum (Discourse), thread 707,
  "Thoughts on future additions of type-level features" (2019-04-03): "I think we should commit
  to not adding GADTs." https://discourse.purescript.org/t/707 [M — quote verified in the survey]
- **Hubers et al. (2025).** *Abstracting Extensible Recursive Functions* — row-typed
  histomorphisms whose results vary with inputs via row constraints on return types.
  arXiv:2410.11742 (v2, July 2025; v1, Oct 2024, was titled *Extensible Recursive Functions,
  Algebraically*). https://arxiv.org/abs/2410.11742 [M, lit]
- **Koka (Leijen 2014).** *Koka: Programming with Row Polymorphic Effect Types* — the Koka
  language: effect rows with duplicate labels (from Leijen 2005); eliminations unify the effect
  row (`catch` unifies μ with `(exn|μ')`), never refine it. MSFP'14 (EPTCS 153, pp. 100–126).
  arXiv:1406.2061. https://arxiv.org/abs/1406.2061 [M, lit2]
- **Leijen (2005).** *Extensible records with scoped labels*. TFP'05.
  https://www.microsoft.com/en-us/research/wp-content/uploads/2016/02/scopedlabels.pdf [M, lit]
- **Links.** Cooper, Lindley, Wadler & Yallop, *Links: Web Programming Without Tiers* — the Links
  language as published in this paper: HM type inference with row variables for records and
  variants; the concurrency calculus types functions by the messages they may accept
  (`Γ;C ⊢ t : A`), not by effects. The paper contains no effect rows, no record update (its
  `update` is the SQL database operation), and no subtyping — the content earlier recorded in
  this entry (effect rows; subtyping via upcasts; record update derived remove-then-extend, or
  CPS + upcast) is attested only in the CORELINKS aside on the later "full version of Links".
  FMCO'06, LNCS 4709, pp. 266–296, 2007.
  https://doi.org/10.1007/978-3-540-74792-5_12 (full text read:
  https://homepages.inf.ed.ac.uk/slindley/papers/links-fmco06.pdf) [M — retrieved and read
  2026-10-07, author-page version "Submitted to FMCO '06"; the effect-row/update/subtyping
  characterisation is credited to CORELINKS, not to this paper [M, lit2]]
- **Lindley & Cheney (2012).** *Row-based Effect Types for Database Integration* (CORELINKS) —
  `(label × presence × type)` rows with distinct labels; insert/update/delete typed by quantifying
  a presence variable over the needed row. TLDI'12 (pp. 91–102).
  https://homepages.inf.ed.ac.uk/slindley/papers/corelinks.pdf [M, lit2]
- **Madsen, Starup & Lutze (2023).** *Restrictable Variants: A Simple and Practical Alternative
  to Extensible Variants* (implemented in the Flix language) — refines a label-set index under
  `choose` while the record row index is only ever extended; GADTs named as "interesting future
  work". ECOOP'23 (LIPIcs.ECOOP.2023.17).
  https://drops.dagstuhl.de/storage/00lipics/lipics-vol263-ecoop2023/LIPIcs.ECOOP.2023.17/LIPIcs.ECOOP.2023.17.pdf
  [M, lit]
- **OCaml (language).** The ML-family language whose GADTs, locally abstract types (`type a.`),
  objects, and polymorphic variants are discussed in §1 and §7.4. Documentation: the OCaml
  manual, ocaml.org/manual/5.3/ (retrieved; it documents GADT equations on non-local abstract
  types and states no objects/poly-variants×GADTs restriction). The paper's behavioural claims
  about the combination are attributed to the maintainer record: octachron (2024), ocaml/ocaml
  #5724, Garrigue (2013, rev 13221), and the OCaml 4.01.0 Changes. [M, lit + this pass]
- **OCaml 4.01.0 Changes (official release notes).** "Propagate type information towards
  pattern-matching, even in the presence of polymorphic variants (discarding only information
  about possibly-present constructors). As a result, matching against absent constructors is no
  longer allowed for exact and fixed polymorphic variant types. (Jacques Garrigue)"
  https://ocaml.org/releases/4.01/notes/Changes [M — verified on the 4.01 branch raw source]
- **ocaml/ocaml issue #5724 (2012).** "Interaction between GADTs and polymorphic variants" —
  "This is a documented limitation of GADTs: types cannot be refined if a pattern-matching
  contains polymorphic variant. This comes from the fact polymorphic variant pattern-matching
  typing is specified in the absence of type propagation and GADT type refinement requires type
  propagation." Filed 2012-08 by yallop; closed as fixed 2015-12-11 by xavierleroy (fixed in
  4.01.0+dev). https://github.com/ocaml/ocaml/issues/5724 [M, lit]
- **octachron (OCaml maintainer) (2024).** "Unable to refute impossible GADT pattern with
  polymorphic variants", discuss.ocaml.org thread 13718, Jan 3 2024 — "the interaction of row
  variables and GADTs is not well specified"; "GADT equations cannot narrow a polymorphic variant
  constraint"; the per-field-object workaround. Cited in the text as [octachron 2024].
  https://discuss.ocaml.org/t/unable-to-refute-impossible-gadt-pattern-with-polymorphic-variants/13718
  [M]
- **octachron (OCaml maintainer) (2024).** "Does using object types in GADTs get you any more
  power?", discuss.ocaml.org thread 14042, Feb 2024 — "GADTs are incompatible with object
  subtyping: they are always invariant with respect to their type parameters" (quoted in §7.4).
  https://discuss.ocaml.org/t/14042 [M, lit]
- **O'Brien, Rémy & Scherer (2026).** *Omnidirectional type inference for ML: principality any
  way*. arXiv:2511.10343, v2 May 2026. https://arxiv.org/abs/2511.10343 [M this pass]
- **Ohori (1995).** *A Polymorphic Record Calculus and its Compilation*. TOPLAS 17(6).
  https://www.cs.tufts.edu/comp/150FP/archive/atsushi-ohori/record-calc.pdf [M this pass]
- **Paszke & Xie (2023).** *Infix-Extensible Record Types for Tabular Data* — a row-polymorphic
  record calculus with infix extension, for tabular data. TyDe'23 (Proc. 8th ACM SIGPLAN Int'l
  Workshop on Type-Driven Development, pp. 29–43). https://dl.acm.org/doi/10.1145/3609027.3609406
  [M this pass]
- **Peyton Jones, Vytiniotis, Weirich & Washburn (2006).** *Simple Unification-based Type
  Inference for GADTs* — wobbly types: rigid vs wobbly annotation modifiers in the environment,
  for GADT inference. ICFP'06.
  https://www.cs.tufts.edu/~nr/cs257/archive/simon-peyton-jones/gadt-icfp.pdf [M this pass]
- **Pottier & Régis-Gianas (2006).** *Stratified Type Inference for Generalized Algebraic Data
  Types* — two-pass type inference: shape inference (rigid information propagated through
  annotations), then constraint solving. POPL'06.
  https://cambium.inria.fr/~fpottier/publis/pottier-regis-gianas-popl06.pdf [M this pass]
- **PureScript (language).** Documentation and issue tracker, retrieved 2026-10-06:
  row-polymorphic records documented first-class (rows are "an unordered collection of named
  types, with duplicates"; open rows via `| r`; kind `Row k`) — the type-system page,
  https://github.com/purescript/documentation/blob/master/language/Types.md; GADTs an
  unimplemented sketch (proposal #1448, "GADTs via Prism/Lens", 2015, closed —
  https://github.com/purescript/purescript/issues/1448) and argued against by the core team
  (hdgarrood, thread 707, 2019 — https://discourse.purescript.org/t/707); existentials open since
  2018 (#3492, "Support for existentials" — https://github.com/purescript/purescript/issues/3492).
  [M this pass]
- **Rémy (1994).** *Type inference for records in a natural extension of ML*. UPenn technical
  report MS-CIS-90-73 (= RR-1431), Oct 1990 — the preprint of the 1994 MIT Press TAOOP chapter.
  https://repository.upenn.edu/bitstreams/82820b99-74b8-4a44-bd03-0de4b3a91030/download
  [M this pass]
- **Simonet & Pottier (2007).** *A constraint-based approach to guarded algebraic data types*
  (HMG(X)). TOPLAS 29(1). http://www.normalesup.org/~simonet/publis/simonet-pottier-hmg-toplas.pdf
  [M this pass]
- **Spanò (2024).** *Flexible and Reversible Conversion between Extensible Records and Overloading
  Constraints for ML* — row polymorphism with overloading (reversible conversion between records
  and overloading constraints). arXiv:2406.11750. https://arxiv.org/abs/2406.11750 [M this pass]
- **Toohey, Chen, Jamalzadeh & Xie (2026).** *Extensible Data Types with Ad-Hoc Polymorphism
  (Extended)*. Proc. ACM Program. Lang. 10, POPL, Article 20, Jan 2026 (38 pp extended version;
  the retrieved artifact). https://xnning.github.io/papers/popl26extensible-appendix.pdf (ACM DL
  landing, CAPTCHA-blocked: https://dl.acm.org/doi/10.1145/3776662) [M — full extended PDF
  retrieved 2026-10-05]
- **Vytiniotis et al. (2011).** *OutsideIn(X): Modular Type Inference with Local Assumptions* —
  implication constraints `∃ᾱ.(Qgiven ~> Cwanted)` with touchable vs untouchable variables; the
  standard GADT-inference framework. J. Funct. Programming 21(4–5), pp. 333–412.
  https://lirias.kuleuven.be/retrieve/237824 [M, lit]
- **Wand (1989).** *Type inference for record concatenation and multiple inheritance*. LICS'89.
  https://www.cs.tufts.edu/comp/150FP/archive/mitch-wand/types-simple-objects.pdf [M this pass]

---

### Appendix A correction (2026-10-10, evidence-chain re-aim)

**SUPERSEDED IN FULL by the 2026-10-11 correction below.** This correction was measured while
the ZINC interpreter still existed: its `PASS=268`/`PASS=156` counts, its `ELM_GATE_NATIVE`
switch and its two "single-engine for now" rows (`rawrun`, `depth`) all describe a tree that
was deleted at P8. It is kept as the record of what was true on 2026-10-10 and must not be
read as a statement about the current tree.

*Appended, not reworded — the paragraph above still describes the tree it was measured on.
Correction:* as of this date the fixture gate no longer runs its executable rows through the
ZINC VM alone. Every `run` / `run2` / `io` / `sigdeath` row (112 rows) now has a **native
twin**: the same sources are compiled through the QBE backend (elm → `.ssa` → vendored qbe →
cc + `rt.o`) and the native binary must print the *same pinned expected output* the VM row
asserts (`PASS=268 FAIL=0` at the tip; `ELM_GATE_NATIVE=0` reproduces the VM-only gate
verbatim, `PASS=156 FAIL=0`). The `run` rows above therefore hold on **both** engines. Two
rows remain single-engine by construction and are stated as losses, not hidden: `rawrun`
(a hand-written csexp bundle no Elm source can produce) has no native twin and dies with the
bundle format; `depth` asserts the interpreter's `CALL_STACK_DEPTH` cap and its native
counterpart is the separate `natdepth` row. The VM-vs-native **differential** that motivated
this appendix's trust story — two backends agreeing byte-for-byte on the same input — is
being retired with the ZINC backend; its replacements (golden outputs harvested from the VM's
last verified run, a frozen `.ssa` corpus baseline, GC-churn reruns, structural counters, and
the whole-compiler `.ssa` fixed point) are a **regression net, not a differential**: a
wrong-but-plausible output on an unpinned shape is no longer caught by construction. The
planned Lua backend would restore a true differential (two backends, two value
representations, Lua's own GC). See `ARTIFACT.md` §9 for the full statement.

---

### Appendix A correction (2026-10-11, P8: the ZINC interpreter is gone)

**This correction SUPERSEDES the whole of the 2026-10-10 correction above.** That one was
measured while the ZINC interpreter still existed; it is kept here, figures and all, as the
record of what was true on 2026-10-10, and nothing in it states anything about the current
tree. What follows is measured on the tip *after* the deletion.

**What left the tree.** The interpreter package `vendor/zinc-vm`, everything that linked it
(the `elmvm` driver, the benchmark driver, `tools/aot/`, the self-host compile and gate
scripts), the csexp backend (`Zinc/Emit.elm`, `Zinc/Csexp.elm`, `Mid/ToZinc.elm` and the
ZINC-only mid-tier passes), the `MIDTIER=0`-vs-`1` differential and its tooling, and the
committed csexp bootstrap seed. What stays is what the earlier correction already named as
the replacement: the frontend, the checker, the Lean mechanization, `vendor/osier-rt`, and the
QBE backend the fixtures now execute through.

**The execution model is native, and only native.** The gate's executable rows (`run`,
`run2`, `run_io`, `sigdeath` — 112 rows) compile the fixture through the QBE backend
(elm → `.ssa` → the vendored qbe → cc + `rt.o`) and run the resulting binary. There is no
interpreter in the tree and no interpreter-only mode, so the previous correction's claim that
the `run` rows hold on both engines no longer has a second engine behind it: the rows hold,
and the bytes they are held against are the *same pinned `expected/*.txt` files*, but the
sentence that said they execute *through the VM* is false and has been corrected in place in
Appendix A rather than reworded here.

**The counts at the tip.** Gate `PASS=154 FAIL=0`. Corpus byte-identity 149 = 149 against the
`.ssa` anchor. `TestMain` 95 assertions. The native slice runner `tools/qbe/qbe-check.sh`
221 PASS / 0 FAIL (104 committed goldens plus the cross-target rows). The whole-compiler
`.ssa` fixed point byte-identical. Seed status `none — retired at P8, pending the Lua
backend`. The environment switch the previous correction's recipe used, `ELM_GATE_NATIVE`,
no longer exists, so that recipe cannot be run at all.

**The two rows the previous correction named as its single-engine losses are themselves
gone.** `rawrun` (a hand-written csexp bundle no Elm source can produce) died with the
format, and `depth` (which asserted the interpreter's call-stack cap) died with the
interpreter; its native counterpart `natdepth` stays, and is registered.

**The paper's own figures, corrected in the body.** The load-bearing numbers this deletion
moved were corrected where they are claimed, not only in this appendix — the counts, the
execution-method sentence, and the reproducibility claim:

| where it is claimed | was | is |
|---|---|---|
| the abstract; the contribution list; the correspondence section; the necessity-and-sufficiency argument | 152 regression checks | 154 |
| the implementation section's unit-suite figure | 114/114 | 95/95 |
| the Appendix A preamble and the Table 1 caption | `PASS=152`; 152 rows | `PASS=154`; 154 rows |
| the Appendix A preamble's method sentence | "the `run` rows execute the fixture through the VM" | they execute through the native backend |
| the provenance disclosure's list of vendored third-party code | "the zinc-vm (a Zig port of the Shen ZINC VM)" | the vendored native runtime, descended from a Zig port of the Shen ZINC VM |

The `necessary`/`sufficient` argument's decomposition moved with the total: the gate registers
154 checks, of which 29 are the frontend lambda-lift fixtures (`MATRIX.md` rows 125–153, the
`lift*` names); the third category that decomposition named, a hand-crafted-bundle run, is
gone with the csexp format.

**What did not change.** The differential loss the previous correction states stands, and
stands unmitigated: there is one backend, so a same-input backend disagreement on a shape no
fixture pins is invisible. The anchors that replaced it — golden outputs, the `.ssa` corpus
baseline, the GC-churn reruns, the structural counters, the whole-compiler `.ssa` fixed point
— are a **regression net, not a differential**. `ARTIFACT.md` sections 9.5 and 9.6 carry the
full statement, including what a golden can and cannot be evidence for now that it has no
second implementation to agree with.

---

### Appendix A correction (2026-11-25, G10-staging: the number refresh)

**This correction supersedes one paragraph of the 2026-10-11 correction — its "The counts at the
tip" — and nothing else.** That paragraph's figures were measured at P8; the tree has since grown
the staging arc, the label-variable surface and the mid-c slices, so every count the draft printed
was stale. All of them were re-measured on the paper-frozen hash **`d0912eb`** by
`tools/osier-numbers.sh`, in one run, and the verbatim output is on the project's record node
`handoff-g10s-result`. Nothing here is recomputed or rounded.

| figure | what the draft printed (P8-era) | measured at `d0912eb` |
|---|---|---|
| the fixture gate | `PASS=154 FAIL=0` | `PASS=309 FAIL=0` |
| the generated registry | `MATRIX.md`, 154 rows | `MATRIX.md`, 309 rows |
| the corpus byte anchor | 149 artifacts = 149 manifest entries | `BYTE-IDENTICAL (166 artifacts = 166 baseline entries)` |
| the unit suite | 95/95 | `All 1268 assertions passed.` |
| Lean theorems | 90 | **212** — 90 in the row and typing arc (`RowGadt` 28, `RowGadtEscape` 4, `Update` 11, `TypingStore` 29, `Preserve` 18), 122 in the staging arc (`Staging` 22, `Residual` 19, `CodeExpr` 31, `Emit` 50) |
| Lean axiom parameters | 3 | 3 (unchanged: `Unifies`, `Captures`, `unifies_field_projection`) |
| Lean `sorry`/`admit` | 0 | 0 |
| the runTask branch recount | 16 of 20 | 16 of 20 (reproduced by bisection) |

**The gate's growth, by category (measured, not inferred).** Of the 309 registered checks, 29 are
the frontend lambda-lift fixtures and 25 are the staging surface (18 raw-route rows — `stagegen`,
`stageemit`, `stagewords` ×2, `stagenoq`, `stageopen`, `stagensp`, the four `stagehook_main` rows,
`labelname`, and the four `stagedinterp_main` rows — plus the 7 `typedquote_*` rows). The rest are
the typing-surface rows this paper's Appendix A names and the language/runtime slices the later
units added. The earlier decomposition (125 typing-surface + 29 lift = 154) was complete at P8 and
is **not** re-stated here as if it still summed to the total.

**One environment artifact, recorded so the chain's own verdict is not misread.** The chain's
`lake build` step counts *any* output as a failure; on this host the first run printed 174 bytes of
elan's toolchain **download** chatter (a fresh toolchain install), which made the chain's final
line read `VERDICT: FAILURES above` with every count already printed above it. `lake build -q`
re-run immediately afterwards answers exit 0 with zero output, and no `sorry`, no axiom and no
theorem count changed between the two runs. The chain's exit code on this host is therefore an
artifact of first-use toolchain installation, not a red check — and it is reported here rather
than smoothed away.

**What did not move.** The corpus is byte-identical (166 = 166) — the number grew from the draft's
149 because units added corpus programs, not because anything moved under them. The axiom set, the
`sorry` count and the recount are unchanged. The 2026-10-11 correction's *method* statements (the
execution model, the retired interpreter, the regression-net-not-differential argument) stand
verbatim; only its "counts at the tip" is superseded by the table above.

---

### Appendix A correction (2026-11-26, G10-s2: the post-wave refresh)

**This correction supersedes the 2026-11-25 correction's count table and nothing else of it.** That
table was measured at `d0912eb`; between it and this unit's freeze four units landed — the ADT
kinding fix (D3), the use-site record discharge with its mechanization (D4 + Q1), and the label
binder with the typed flagship route (L1d U2/U3/U4) — so every count moved again. All were
re-measured on **`6981004`** in one run of `tools/osier-numbers.sh`, whose verbatim output is on the
record node `handoff-g10s2-result`; the staging half's economic figures were re-measured on the same
hash by `tools/osier-staged-interp.sh`.

| figure | printed at `d0912eb` | measured at `6981004` |
|---|---|---|
| the fixture gate | `PASS=309 FAIL=0` | `PASS=346 FAIL=0` |
| the generated registry | `MATRIX.md`, 309 rows | `MATRIX.md`, 346 rows |
| the corpus byte anchor | `BYTE-IDENTICAL (166 artifacts = 166 baseline entries)` | `BYTE-IDENTICAL (167 artifacts = 167 baseline entries)` |
| the unit suite | `All 1268 assertions passed.` | `All 1331 assertions passed.` |
| Lean theorems | **212** — 90 row-and-typing (`RowGadt` 28, `RowGadtEscape` 4, `Update` 11, `TypingStore` 29, `Preserve` 18), 122 staging (`Staging` 22, `Residual` 19, `CodeExpr` 31, `Emit` 50) | **220** — 94 row-and-typing (`TypingStore` 33, the rest unchanged), 126 staging (`Staging` 23, `CodeExpr` 33, `Emit` 51, `Residual` 19) |
| Lean axiom parameters | 3 | 3 (unchanged: `Unifies`, `Captures`, `unifies_field_projection`) |
| Lean `sorry`/`admit` | 0 | 0 |
| the runTask branch recount | 16 of 20 | 16 of 20 (reproduced by bisection) |

**The theorem count's method, said once.** The chain counts `rg -c '^\s*theorem\b'` per file, which
also matches theorems declared inside `mutual` blocks and four doc-comment sentences that begin with
the word; a column-0 `^(theorem|lemma)` count answers 205 on the same tree. The paper quotes 220 (the
chain's figure) and prints both.

**What did not move.** The axiom set, the `sorry` count, the recount and the byte-identity
*invariant* are unchanged — the corpus grew by one artifact because a unit added a program, not
because anything moved under it. The staging half's spread (41.0×, 39.6×, 40.8×) is unchanged as a
claim: the fresh reading on this tree (38.3×) is printed *apart* from it in §6.7 and §8, because the
twin's own workload moved when the typed route landed.

---

### Appendix A correction (2026-11-26, G10-s3: rank-2, links, holes — a refresh that confirms)

**This correction supersedes nothing in the two corrections above; it extends their row lists and
re-measures their counts at a later hash.** Between the G10-s2 freeze (`6981004`) and this unit's
freeze (`c4ebac6`) the rank-2 arc landed end to end (U0 the let-generalization fix, U2 the checker,
U3 the examples, U4 the Lean half, the render-name fix), links-via-staging landed, and
hole-synthesis landed. Every count below was re-measured in one run of `tools/osier-numbers.sh` at
`c4ebac6`; the verbatim output is on the record node `handoff-g10s3-result`.

| figure | printed at `6981004` | measured at `c4ebac6` |
|---|---|---|
| the fixture gate | `PASS=346 FAIL=0` | `PASS=404 FAIL=0` |
| the generated registry | `MATRIX.md`, 346 rows | `MATRIX.md`, 404 rows |
| the corpus byte anchor | `BYTE-IDENTICAL (167 artifacts = 167 baseline entries)` | `BYTE-IDENTICAL (167 artifacts = 167 baseline entries)` |
| the unit suite | `All 1331 assertions passed.` | `All 1423 assertions passed.` |
| Lean theorems | **220** — 94 row-and-typing (`TypingStore` 33), 126 staging | **224** — 98 row-and-typing (`Typing.lean` 4, `TypingStore` 33, `RowGadt` 28, `RowGadtEscape` 4, `Update` 11, `Preserve` 18), 126 staging (`Staging` 23, `Residual` 19, `CodeExpr` 33, `Emit` 51) |
| Lean axiom parameters | 3 | 3 (unchanged: `Unifies`, `Captures`, `unifies_field_projection`) |
| Lean `sorry`/`admit` | 0 | 0 |
| the runTask branch recount | 16 of 20 | 16 of 20 (reproduced by bisection) |

**The gate's growth, by the unit that registered the row (measured from the registry, not inferred).**
+14 `rank2_*` rows (the checker unit's ten — two of them added by its own fix round — the examples
unit's three, the render-name unit's one), +8 `links_*` rows (links-via-staging U1), +11 `hole_*`
rows (holesynth U1's refusal and U2's search), and 25 rows from units between the two freezes that
this paper does not cite — that last figure by subtraction (404 − 346 − 33), not by reading each
row's commit. The corpus did **not** grow: 167 at both
hashes, so nothing in the corpus relied on the F0 over-generalization the U0 fix removed — the
baseline was re-frozen for that fix's *emit* consequence (31 artifacts: 14 census-comment-only, 17
mono-clones), and this refresh is the check that it stayed fixed.

**Table 1's additions** are the rows §6.8/§6.9 cite and §5.4 measures: `rank2_id`/`_spec`/`_nested`/
`_alpha`/`_handler`/`_flagship`/`_render_name` (accepts), `rank2_rigid_neg`/`_branch_neg`/
`_escape_neg`/`_posrefuse`/`_aliasfield`/`_shadow`/`_openbinder_neg` (refusals), `links_main`/
`_det`/`_emit_text`/`_oracle`/`_mismatch`/`_notlist`/`_openrender`/`_rigid`, `hole_synth_*` (five
accepts) and `hole_unchecked`/`_undetermined`/`_rigid`/`_toodeep`/`_never`/`_quote` (six refusals),
plus the two `letgen_*` rows that pin the §6.3 finding red-first.

**What did not move.** The corpus byte-identity *invariant* (167 = 167), the axiom set, the
`sorry` count and the recount are unchanged. The staging half's economic spread is unchanged as a
claim and is not re-measured here: no unit between the freezes touched the raw route's instrument,
and this unit ran no timing.

---

### Appendix A correction (2026-11-27, G10-s4: the annotation hole, the router, and the #550 closure)

**This correction supersedes nothing in the three corrections above; it extends their row lists and
re-measures their counts at a later hash.** Between the G10-s3 freeze (`c4ebac6`) and this unit's
freeze (`e258d15`) the duplicate-field hole (#550) was closed at its three seats, the annotation-hole
arc landed end to end (M1: the surface, the close, the report) and the router arc landed end to end
(M2: the route list and handlers, the generator and its stage-2 wiring, the oracle and the three
negatives). Every count below was re-measured in one run of `tools/osier-numbers.sh` at `e258d15`,
from a build inside a worktree; the verbatim output is on the record node `handoff-g10s4fix-result`.
Between this freeze's first cut (`29dc2cc`) and its landing, `c6d33b2` repaired the batch check's
dedupe key (`-F'|'`, `tools/osier-corpus-ssa.sh:84`) and re-froze `defuncv.ssa` to `102c0bdb`, the
`main` entry's emit; that is the one figure below that differs from the first cut's run.

| figure | printed at `c4ebac6` | measured at `e258d15` |
|---|---|---|
| the fixture gate | `PASS=404 FAIL=0` | `PASS=552 FAIL=0` |
| the generated registry | `MATRIX.md`, 404 rows | `MATRIX.md`, 552 rows |
| the corpus byte anchor | `BYTE-IDENTICAL (167 artifacts = 167 baseline entries)` | `BYTE-IDENTICAL (168 artifacts = 168 baseline entries)` — the first cut at `29dc2cc` printed `DIFFERS` with ONE mover (`defuncv.ssa`, the batch check's shared-output race; methods note in Section 8), repaired by `c6d33b2` before this freeze landed |
| the unit suite | `All 1423 assertions passed.` | `All 1460 assertions passed.` |
| Lean theorems | **224** — 98 row-and-typing, 126 staging | **224** — unchanged (nothing in `lean/` moved; the file-by-file counts are identical) |
| Lean axiom parameters | 3 | 3 (unchanged: `Unifies`, `Captures`, `unifies_field_projection`) |
| Lean `sorry`/`admit` | 0 | 0 |
| the runTask branch recount | 16 of 20 | 16 of 20 (reproduced by bisection) |

**The gate's growth, by the unit that registered the row (measured from the registry, not inferred).**
+11 `m1_*` rows (the annotation hole's three positives, six refusals and the report row — one of them,
`m1_unchecked`, MOVED from the surface unit's shape to the close unit's), +9 `router_*` rows (the
router's six accepts, two stage-2 negatives and the stage-1 one) and +3 duplicate-field rows
(`dupfield`, `dupinsert`, `links_dup`); the remaining 125 of the 148 new rows belong to units between
the two freezes that this paper does not cite — that figure by subtraction (552 − 404 − 23), not by
reading each row's commit. The corpus grew by one artifact (167 → 168) because a unit registered a
program, not because anything moved under it.

**Table 1's additions** are the rows §6.9/§6.10 cite: `dupfield`/`dupinsert`/`links_dup` (the #550
closure), `m1_handler`/`_multifield`/`_nested` (accepts), `m1_undetermined`/`_rigid`/`_nonrow`/
`_twohole`/`_conflicting`/`_extra_field`/`_unchecked` (refusals) and `m1_stage` (the report), and
`router_app`/`_types`/`_main`/`_emit_text`/`_oracle`/`_det`/`_mismatch`/`_badparam`/`_duplabel`.

**What did not move.** The Lean development (theorem count, axiom set, `sorry` count), the recount,
and the corpus byte-identity *invariant* as a claim about the compiler: the single mover the first
cut saw at `29dc2cc` was the batch check's shared-output race, not a compiler output, and `c6d33b2`
repaired the dedupe and re-pinned that one entry to the `main` entry's emit — the check is
byte-identical 168/168 at this freeze, and no compiler source moved. This docs unit re-froze
nothing. The staging half's economic spread is unchanged as a claim and is not re-measured here: no
unit between the freezes touched the raw route's instrument, and this unit ran no timing.

---

### Appendix A correction (2026-11-27, G10-s5: the hole model, and a count refresh)

**This correction supersedes nothing above; it re-measures the counts at a later hash and adds the
hole-model block's rows to Table 1.** Between the G10-s4 freeze (`e258d15`) and this unit's freeze
(`123f0f1`) the hole-model arc landed end to end (M3: U1 the hatch and the two-phase driver, U2 the
real runner, U3 the offline distiller, trainer and benchmark) and the affine arc's two rules landed,
plus units this paper does not cite. Every count below was re-measured in one run of
`tools/osier-numbers.sh` at `123f0f1`, from a build inside a worktree; the verbatim output is on the
record node `handoff-g10s5-result`. This unit changed no source, so no count is a consequence of its
own diff, and it re-froze nothing.

| figure | measured at `e258d15` | measured at `123f0f1` |
|---|---|---|
| the fixture gate | `PASS=552 FAIL=0` | `PASS=597 FAIL=0` |
| the generated registry | `MATRIX.md`, 552 rows | `MATRIX.md`, 597 rows |
| the corpus byte anchor | `BYTE-IDENTICAL (168 artifacts = 168 baseline entries)` | `BYTE-IDENTICAL (170 artifacts = 170 baseline entries)` — two NEW artifacts (`affinev.ssa`, `affince.ssa`) and two movers (`appendres.ssa`, `strunit.ssa`, the affine arc's cons-spine relink), all re-frozen by the affine units' own landing commits |
| the unit suite | `All 1460 assertions passed.` | `All 1502 assertions passed.` |
| Lean theorems | **224** — 98 row-and-typing, 126 staging | **224** — unchanged (`git diff e258d15..123f0f1 -- lean/` is empty) |
| Lean axiom parameters | 3 | 3 (unchanged: `Unifies`, `Captures`, `unifies_field_projection`) |
| Lean `sorry`/`admit` | 0 | 0 |
| the runTask branch recount | 16 of 20 | 16 of 20 (reproduced by bisection) |

**The gate's growth, by the unit that registered the row (measured from the registry, not inferred).**
+10 hole-model rows (`m3row`, three `m3reject`, `m3det`, `m3rdet`, `m3k`, `m3seed`, `m3bad`,
`m3bench`), +13 `affinev` and +9 `affince` (the affine arc's two rules); the remaining 13 of the 45
new rows belong to units between the two freezes that this paper does not cite — that figure by
subtraction (597 − 552 − 32), not by reading each row's commit. The corpus grew by two artifacts
because units registered programs, and the two movers are the affine relink's, not drift.

**Table 1's additions** are the rows §6.9's M3 block cites: `hole_toodeep` under the hatch (a fill
that RUNS), `m3_refuse` (the extended refusal), the determinism/`K`/seed/fallback rows and `m3bench`
(the timing row, printed rather than asserted). The block's own *numbers* — the 8/22 → 8/22 table,
the 6/6 in-distribution and 0/8 out-of-distribution arms, the 121 pairs and the `dataHash` — were
measured by the M3 unit at `8c92057` and are quoted from its record node
(`handoff-m3-u3-result`, reviewed by w302); they are **not** re-measured here, because they need the
trained `.m3bin` and the distiller's pairs file, neither of which is committed (`*.m3bin` is
gitignored and the pairs are `/tmp` artifacts). A clean checkout reproduces the rows above and the
funnel, not those two arms — §6.9 says so in the same words.

**What did not move.** The Lean development (theorem count, axiom set, `sorry` count), the recount,
and the corpus byte-identity *invariant* as a claim about the compiler: the check is green on its
first run at this freeze. The staging half's economic spread is unchanged as a claim and is not
re-measured here. The counts printed inside Appendix A's introduction and in Sections 3 and 6
("`PASS=552`", "552 rows", "the gate's 552 checks") are superseded by this correction and by the
number freeze note, in the same way the previous pass's inline figures were.

---

### Appendix A correction (2026-11-29, A5: higher-kinded types, and a count refresh)

**This correction supersedes nothing above; it re-measures the counts at a later hash and adds the HKT
row to §8.** Between the G10-s5 freeze (`123f0f1`) and this unit's freeze (`fcf2130`) the A5 arc landed
end to end — U1 the parser arm and the representation (`Kind += KArrow`, `Type += TApp`), U2 kind
inference, the unifier's two application rules and the by-name door, U3 the given-Functor composition (a
PROVE unit, zero checker change), U4 the example and `docs/hkt.md` — plus units this paper does not cite.
Every count below was re-measured in one run at `fcf2130`, from a seam-built compiler in a worktree
(ledger #599); the corpus and the gate are the same commands Appendix A names.

| figure | measured at `123f0f1` | measured at `fcf2130` |
|---|---|---|
| the fixture gate | `PASS=597 FAIL=0` | `PASS=791 FAIL=0` |
| the generated registry | `MATRIX.md`, 597 rows | `MATRIX.md`, 791 rows |
| the corpus byte anchor | `BYTE-IDENTICAL (170 artifacts = 170 baseline entries)` | `BYTE-IDENTICAL (189 artifacts = 189 baseline entries)` |
| the unit suite | `All 1502 assertions passed.` | `All 1669 assertions passed.` |
| Lean theorems | **224** — 98 row-and-typing, 126 staging | **224** — unchanged by measurement: the diff of `lean/` between `123f0f1` and `fcf2130` is empty (A5 touched no Lean file) |
| Lean axiom parameters | 3 | 3 (unchanged: `Unifies`, `Captures`, `unifies_field_projection`) |
| Lean `sorry`/`admit` | 0 | 0 |
| the runTask branch recount | 16 of 20 | 16 of 20 — **not re-run** at this freeze; no source it reads moved |

**The gate's growth, by the unit that registered the row (measured from the registry).** A5 registered 21
of the 194 new rows: the 20 `hkt_*` rows (13 in U2 — five positives, eight named refusals — and seven in
U3) plus `hkt_example` in U4, net of U1's `hkt_door` (retired in U2; its fixture became `hkt_id`). The
remaining 173 belong to units between the two freezes that this paper does not cite — that figure by
subtraction (791 − 597 − 21), not by reading each row's commit. The corpus grew by 19 artifacts, and the
attribution is measured: 11 are the alias-row arc's (`aliasrow_*`, 170 → 181 at `d3085ef`), five are A5
U2's positive rows (`181 → 186` at `d0aa1ce`), and three are A5 U3's (`186 → 189` at `6dbd15a`); A5 U4
registers NO compile group (`hkt_example` is the `a3f_example` shape), so the anchor stays 189 and the
check is green on its first run at this freeze. No artifact moved under any of those re-freezes — every
one was a `+`-only hunk.

**The HKT datum this correction adds** (§8's new bullet): `examples/research/a5-hkt/Functor.elm` prints
`"1,2|6,8"` natively and its Maybe twin `"7"` — the class-over-a-constructor composition (A5 × A3) as a
running program, pinned by the single row `hkt_example`. Its artifact is byte-identical across two
compiles (1,871,472 B) and carries no kind byte at all (`rg -c 'KArrow|TApp'` on it = 0), which is the
erasure claim: a constructor application is a type-checker fact and nothing behind it. What is **not**
claimed is the mechanization: R-KIND-APP is named with its injectivity premise in
`docs/research/row-gadt-calculus.md` §8 item 12, so A5's soundness is gate-level, and the v1 fragment
refuses kind polymorphism, higher-rank kinds, kind annotations and cross-module classes by name (rows
`hkt_binder`, `hkt_domain`, the two-instance module, and the imported-ADT false reject).

**What did not move.** The Lean development (theorem count, axiom set, `sorry` count) — empty diff, not a
re-run. The corpus byte-identity *invariant* as a claim about the compiler: green on its first run here.
The staging half's economic spread is unchanged as a claim and is not re-measured. The counts printed
inside Appendix A's introduction and in Sections 3 and 6 are superseded by this correction, in the same
way the previous passes' inline figures were.

---

### Appendix A correction (2026-12-01, G10-s1: Sections 1 and 2 drafted against the spine)

**This unit measured nothing and moved no source; it is the drafting pass for Sections 1 and 2, and
the only figures it prints are the paper's own latest number freeze, quoted.** What it changed:

- **§1.6's six contributions now carry the planning spine's row numbers** (`C`*n* for the row/GADT
  arc's claim→evidence table, `S`*n* for the staging arc's), and §1.6 says so in one sentence. The
  numbers are pointers, not measurements: each names the row that carries the gate row, script,
  theorem or session.
- **§1.6 gained "the surface that arrived after the calculus, at its own scale"** — four mechanisms
  that landed after the six contributions were written, each with its row and its ban: label terms
  (S12), rank-2 at four positions (S17, with A2b's positions and A3f's package seat measured in
  §5.4), the modular-implicits-shaped **resolver** (stated as a *mechanism* the rank-2 and lens
  evidence rests on, not as a contribution — the resolution is admitted incomplete and the paper
  carries no section claiming it, so no row would back a claim), and higher-kinded/lens fragments as
  **gate-level** (rows `hkt_example`, `lens_example`; §8 states both as limits). A closing paragraph
  states the fixture-matrix-backed method as part of the claim (S6–S17).
- **§1.6 item 5's counts were re-anchored**, and this is the one substantive figure change: it
  printed `170 artifacts` and `597/597`, the `123f0f1` freeze; it now prints **196 artifacts** and
  **809/809**, which are the latest number freeze the paper itself records (the A4 lens unit at
  `ecd6ba7`, §8's lens bullet — quoted, not re-measured here). It also states, without printing a
  figure, that the tip's gate registry is *smaller* than 809: VAL-REMOVAL V3 deleted the JavaScript
  backend's value representation and, with it, that backend's 234 registered rows (824 → 590, the
  V3 unit's own record), so a referee who counts the tip's rows gets a smaller number and the same
  corpus. The paper's claim there is the *invariant* — corpus byte-identity, green on its first run
  at every freeze — not the count.
- **§2 gained §2.5, the fidelity table**, which is what this pair of sections owed a referee:
  R-APP-RECORD-DISCH **implemented and mechanized** (`HasType.appRecordDisch`; the freeze is its
  `Unifies` premise, `appRecordDisch_freeze_necessary` refutes the unfrozen form, and
  `determined_not_rigidified` with its `.row` twin carries the third quantifier class); R-APP-POLY
  mechanized **at the term level** (`appPoly`, `rank2_positive`, `appPoly_escape_forbids`);
  R-CHECK-POLY (the four-position *type* rule) **implemented, not mechanized**; R-KIND-APP
  **implemented, not mechanized, with its injectivity premise named** — the calculus has no kind
  judgement, so `f a` is outside it as written; the label kind and label terms **implemented, not
  modeled** by this calculus (labels are surface strings here; the mechanized part is the staging
  binder, `clam_hygienic`); and the case-projection wall **named with no rule**. §2.1's labels and
  kinds paragraphs and §2.4's R-APP-RECORD-DISCH / R-APP-POLY bullets now point at that table, so a
  reader cannot take the inventory as the whole implementation.

**What did not move.** No rule was added to Figures 2 or 3, and no rule the companion specification
does not state was invented: the delta between the calculus and the implementation is *described* in
§2.5 and marked, not legislated. The Lean figures (224 theorems, 3 axiom parameters, zero `sorry`),
the corpus anchor (196 entries) and the 16-of-20 branch recount are unchanged as claims; the staging
spread is unchanged and still printed as a spread. Every `file:line` citation in these sections is
left as it was — the line-number refresh is G14's pass, not this one's.

### Appendix A correction (2026-12-01, G10-s2: Section 6 re-framed against the spine)

**This unit moved no source, fixture, baseline or Lean file; it is the drafting pass for
Section 6, and the only facts it measured itself are the two registry counts named below.** What
it changed:

- **§6's head is now the method rather than a preface.** Three oracle classes are named — the
  fixture gate (the matrix *generated* from the gate's own registration calls and
  staleness-checked; **591** registered checks at `f6a9d6b`, MEASURED in this unit by
  `tools/gen-fixture-matrix.sh --check`, exit 0), the byte-identity corpus invariant together with
  the unit suite (**1,753** assertions at `72daaa3`), and the emitted artifact checked decidably
  (§6.6) — and the spine's row numbers (`C`*n*, `S`*n*) are stated once as a convention and then
  cited per subsection.
- **A number-freeze rule is stated where the numbers begin**: each count is quoted at the commit
  it was taken at, and a count that moves with the tree is never the claim. The two registry
  freezes the paper prints are reconciled rather than left to look like a regression — **809** at
  `ecd6ba7` (§8's lens freeze) and **591** at `f6a9d6b`, the smaller one because VAL-REMOVAL's V3
  deleted the JavaScript backend's value representation and with it that backend's **234**
  registered rows (the unit's own record: 824 → 590).
- **§6's four stale head figures are re-anchored**: 170 → **196** corpus artifacts (MEASURED here
  by `wc -l` on `tools/osier-corpus-baseline.ssa.sha256`), 552/552 → **591/591** gate checks,
  1460 → **1,753** unit assertions; and the corpus re-freeze is *attributed* (151 of 196 moved,
  one differing defun, one semantic delta) instead of the old "zero moved" assertion. The head's
  unclosed parenthesis, which ran across two paragraphs, is closed.
- **§6.6 gains the frame-contract half** that no earlier draft of the section carried: the
  `midcval` validator (its invariants R1/R2/R3/R5/R6 with R7 as a warning, its trust base, its
  width sniffing, its phase in the fixture gate against a frozen per-artifact baseline) and the
  Soufflé pilot (one analysis over an exported fact set, an optional stage, gated two-sided). The
  figures are quoted from the tools' own dated measurements at `77e5312` and `3d75abd^` —
  256,800 rows over 151 of 196 artifacts; 0 rows against 2,451 on the 4-byte `Vecfill.fill`
  artifact and 0 against 305,153 corpus-wide; 5.4 s per artifact — and a wording guard follows
  them so neither mechanism is read as a proof of the compiler.
- **Hashes added where a number had none**: the 16-of-20 branch census at `af271da`, the staging
  instrument's fourth reading at `6981004`, the M3 corpus freeze at `123f0f1`, and the C1
  block-map re-freeze (the w64 `+ 16`, 151 movers = one defun) at `687f374`.

**What this unit did NOT do.** No figure in §6 was re-measured: the fixture gate, the unit suite,
the validator and the Datalog pilot were all *not* run here (the first two are tens of minutes
each, and the validator's phase already runs inside the gate), so every count is quoted from the
landed record named beside it, at the commit that record names. No `file:line` citation was added
or refreshed — that is G14's pass. Subsections 6.7-6.11 were touched only where a figure or a
spine pointer needed re-anchoring; their prose is the G10-s3/s4/s5 refreshes' and stands as
written. The Lean figures (224 theorems, 3 axiom parameters) and the staging spread
(41.0× / 39.6× / 40.8×) are unchanged as claims.

### Appendix A correction (2026-12-01, G10-s3: Sections 3 and 4 drafted against the spine)

**This unit (`w536`) moved no source, fixture, baseline or Lean file; it is the drafting pass for
Sections 3 and 4, and the facts it measured itself are listed below and nowhere else.** What it
changed:

- **§3 now opens with the contribution claim it carries** — the *shape* of the rule (`C5`, `C7`–`C9`,
  `C15`) and its non-local consequence: a code template is a store boundary of R-CASE's kind, checked
  at the ambient store, so the pair MetaOCaml prohibits is made sound rather than refused —
  `S1` (the mechanized unconditional counterexample), `S2` (the discipline) and `S3`
  (residual soundness with `Relocates` named and proved necessary) are cited once, and the measured
  surface stays in §6.7, unrewritten.
- **Every claim in §3 and §4 now carries its spine row** (`C`*n*, `S`*n*), with the convention stated
  once at §3's head — the same shape §6's head uses for the same rows. §3.1 also names the negative
  result (`C20`) where the tiers are stated and points at §4.7 for the statement, so §3 no longer
  lacks an item its outline requires; §4's subsections each name the row that backs them.
- **The two stale counts inside §4 are re-anchored**: the gate's "552 checks" (§4.1, §4.7) is now
  **591** at `623db03`, and "43 carry a staging name" is now **44 rows** (34 distinct names) at the
  same commit. Both were the 552 freeze's figures: the earlier correction block above declared 552
  superseded, but the two occurrences inside §4 survived it.
- **§4's counts name their hash and their method**: the theorem count is printed as 224 at
  `623db03`, with the regex that produces it (below); §4.6's preservation slice cites `C27` and
  Appendix B's inventory instead of standing as an uncited block.
- **§4.2's novelty sentence is scoped**: "no prior system has the setting" is now "no prior system
  *in the surveyed set*" (`C1`, `C13`) — the qualifier Appendix A's first block requires.

**Measured here.** `tools/gen-fixture-matrix.sh --check` → exit 0, "MATRIX.md is up to date with the
gate registry (591 checks)" at `623db03`; the matrix's own rows: 591 registered checks, **44** of
them staging-named (`stage*`/`typedquote_*`, 34 distinct names — some are dispatched by more than one
row); `rg '^\s*theorem\b' lean/*.lean` → **224** (98 row/typing, 126 staging), matching Appendix B's
table file by file; `rg '^\s*axiom\b' lean/*.lean` → **3**; `rg '\b(sorry|admit)\b'` → the only hit
is `RowGadt.lean`'s comment saying there is none; and `lake build -q` in `lean/` → **exit 0, zero
output**. The count's method matters: the narrower `^\s*theorem ` regex answers 221, because three
theorems carry no space after the keyword — which is why the figure is printed with the chain's own
regex rather than a plausible-looking one.

**What this pass did NOT do.** No `file:line` citation was added or refreshed — that is G14's pass —
and the ones already in §3/§4 stand as they were. No rule was added, removed or reworded: Figures 2–4
are the companion specification's, and §2.5's marks (implemented / implemented-and-mechanized /
named-with-no-rule) are cited, not restated. No gate run, no corpus run, no unit suite, no fixture
edit, and no re-measurement of any figure already in the file: every other count §3/§4 print is
quoted at the commit named beside it.

### Appendix A correction (2026-12-01, G10-s4: Section 7 reconciled, Section 8 completed)

**This unit (`w540`) moves no source, fixture, baseline or Lean file; it is the drafting pass for
the related work and for the limitations-plus-future-work section.** Section 7 already existed as a
drafted section (an earlier refresh wrote it), so this pass *reconciled* it against the survey
rather than rewriting it; Section 8 gained the future-work queue the plan's outline requires and
lost two stale claims. What it changed:

- **§7's map count is re-measured and corrected**: "26 rows — 24 retrieved, 2 second-hand" is now
  **28 rows over the R/G/A cells, 26 read from a primary source, 2 carrying a second-hand entry
  (Frank; Eff)**, in both places the figure appears. The map grew after the plan's figure was taken
  (the 2026-11-22 implicits/optics pass added two rows to the R/G/A table and the Chen & Erwig
  retrieval upgraded one from second-hand), and the plan's own "26-work" phrasing (§4's §7 outline,
  spine row `C1`) is the older figure — the paper now prints what the survey's table holds.
- **§7 closes with the per-area qualifier paragraph** ("What each area's claim carries"): the
  empty-cell claim is about the surveyed set, the dial claims are about positions a system takes
  explicitly, the grammar claims are about what a grammar can *state*, the combination claims are
  dated at the retrieval and cite maintainers, and the adjacent axes are "no work above". It names
  Appendix A as the wording list and the survey's §6 as that list's source — so a reader of §7 can
  see which kind of claim each area makes without opening the survey.
- **§8 is retitled "Limitations and future work"** (the plan's title for it) and §1.7's map sentence
  says so.
- **Two stale §8 claims are corrected, each against the document that owns the fact.** (i) The
  staging half's "**D2 — still a wall, unpatched**" is wrong on this tree: D2 was the unifier's kind
  guard on a flex row variable meeting a record, and the ADT-level kind fix that removed D3 removed
  it (`docs/research/label-variables.md` §14.1–§14.2). The bullet now states that, states what
  dissolving it exposed (the accepted-calls-that-halt hole, closed at `d3085ef`), and states the
  honest remainder: the positive is a *probe* record, no gate row pins it, and the shipped flagship
  still builds its witnesses with `Here`. (ii) "The stage-1 interpreter lane's remaining B-items"
  listed B4/B5/B9/B10 as open; all four are closed and each is now asserted by the interp gate
  (its `Units`, `HelloWorker`, `Div` subjects and the B9 byte-pins at the end), so the bullet says
  what is gated and leaves only `compare` on mixed Int/Float tags and the selfhost float-print limit
  named as open.
- **§8 gains two limits it lacked.** (i) A bullet on the §2.5 fidelity marks: the four seats marked
  *implemented and not mechanized* are why the higher-kinded, lens and label fragments are reported
  at gate-level strength. (ii) A bullet on `midcval`'s trust base and its pilot: the frame ABI
  constants are axioms, a GC-safe miscompile passes, the R1/R2 row imprecisions and the 10,117 R3
  emitter rows are named, and the Datalog pilot's cost is per artifact on the **129 IL artifacts of
  the 32-bit emit** — an aggregate over one fact set and one process is not done, which is the
  "129-IL-artifact sweep gap" stated rather than implied.
- **§8 gains the future-work queue** ("Future work, as the parked lists actually have it"): five
  queues, each attributed to the document that owns it — stage 4/5 plus the named Lean premises;
  `docs/hkt.md` §8's P1–P7; `docs/implicits.md` §6's resolver items plus the package seat's own
  follow-up; the staging and label residuals (`docs/staging.md`, `label-variables.md` §15/§16); and
  the artifact/evaluation queue. Each entry carries the row that flips where the source names one
  (`aliasrow_xmodule`, `hkt_domain`, `a3_given_parked`, `given_codec_parametric`).

**Measured here.** The survey's map counted row by row: **28** rows in the R/G/A table (lines
71–101 of `docs/research/osier-related-work.md`), of which **2** carry a second-hand entry (Frank;
Eff) and the other 26 were read from a primary source; the staging block is **11** primaries (the
figure §7 already printed), the optics block 4, the synthesis block 2. The interp gate's own text
names the closed defects: subjects `Tuples`, `Eqchains`, `Units`, `HelloWorker`, `Div`, `Floatmix`,
`Join` and the `arraybasic`/`dictstress` byte-pins against `tests/elm-fixtures/expected/`. The
`There` evidence is §14.2's probe table (two compilers, current tree vs `d0912eb`), *not* a gate
row; `rg 'There \('` over `tests/elm-fixtures/` finds only the HList witness's uses.

**What this pass did NOT do.** No `file:line` citation was added or refreshed (that is G14's pass),
and none of the paper's frozen counts (gate, corpus, TestMain, Lean) was re-measured or moved: they
are quoted at the commits named beside them. The compat lane's policy question (converge vs
document) is **omitted** from the future-work queue on purpose: the owner has not answered it —
`ledger` records the survey as in review with the call still the owner's — and a queue entry that
presupposes an answer would be a claim the record does not support. §7's plan-mandated "use HMG(X)
as the topic sentence" is likewise not applied: the landed §7 opens with the map-as-contribution
(which §1.7 and the plan's §7 *Argues* paragraph both endorse) and puts HMG(X) at §7.3 as the
positioning sentence; re-ordering would have moved every cross-reference §1.7 and §6 make to the
section's shape, so the divergence is reported here rather than taken.
