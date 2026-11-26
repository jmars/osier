# Osier — related-work survey (the feature-pair map)

Full literature survey for the Osier paper, consolidating passes `handoff-rowgadt-lit` (8 works +
neighbours), `handoff-rowgadt-lit2` (CORELINKS + Koka), and this pass (`handoff-rowgadt-lit3`),
plus a targeted retrieval (2026-10-05, no handoff slug) that read the **full extended text** of
Toohey et al POPL'26 and upgraded its entry (§1 row, §2 quote entry, §3 table row, §4 item 6,
§6 bullet; §2 line numbers below the entry shifted by that insertion),
and a further retrieval (2026-10-06, `handoff-withe-lit`, gap G7) that read the author's PDF of
Chen & Erwig POPL'16 and upgraded its entry (§1 row, §2 quote entry, §3 table row; §5 item 2
resolved; line numbers below the §2 insertion shifted accordingly).
and the G8 retrieval (2026-10-06, `handoff-withe-lit`) that established the currency of the
OCaml objects/poly-variants+GADT restriction: the 4.00-era block was **lifted in 4.01** (Garrigue,
rev 13221), the row-level limit is still current (octachron 2024), and no manual section
documents either (§2, §5 item 4 — resolved; the paper's #5724 citations need the fix recorded
there, NOT applied here — paper untouched, see the G8 report),
and the PureScript retrieval (2026-10-06, `handoff-paper-purescript`, abstract check) that
dispatched the previously-unexamined PureScript row (§1 map + §3 table): row-polymorphic records
are documented first-class, GADTs are unimplemented and first-party argued against, so the R×G
empty cell is unaffected.
and the implicits/optics retrieval (2026-11-22, `handoff-lit-implicits-optics`) that fills the two
neighbouring holes this survey had measured (**zero** coverage of either before this pass, grep-checked):
**line A** — modular implicits (White/Bour/Yallop's *Modular Implicits* proposal, arXiv 1512.01895,
full text read), 1ML (Rossberg
ICFP'15 + extended version, full text read), the OCaml status (measured, not assumed), and the
omnidirectional paper's own "missing piece to unlock modular implicits" sentence; **line B** — van
Laarhoven's CPS references (2009 post + its comment thread, read), Kmett's `lens` type (Hackage
haddock, read), profunctor optics (Pickering/Gibbons/Wu, arXiv 1703.10857, full text read), and the
prior for monomorphic get/set lenses. Neither line touches the R×G empty cell — both were checked
against it (§3 table, two rows added). They are recorded because the paper's future-work arc names
them and because the claims this survey *cannot* make about them (§6) are load-bearing. §1 gains two
rows plus a separate optics block, §2 two quote subsections, §3 two non-breaking rows, §5 four parked
items, §6 six do-not-claim bullets.
and the multi-stage / typed-staging retrieval (2026-11-23, `handoff-lit-staging`) that opens a
**third adjacent line** — staging — from eleven primaries read in their own text: MetaML (Taha &
Sheard, PEPM'97), environment classifiers (Taha & Nielsen, POPL'03, *extended abstract*), the
MetaOCaml implementation (Calcagno, Taha, Huang & Leroy, GPCE'03), BER MetaOCaml (Kiselyov,
FLOPS'14), the current MetaOCaml system description (Kiselyov, *Science of Computer Programming*
250, 2026), `ppx_stage` (Stephen Dolan's repo README), Template Haskell (Sheard & Peyton Jones,
Haskell Workshop 2002), typed Template Haskell (GHC user's guide), Racket/MzScheme phases (Flatt,
ICFP'02), Scala 3 staging (Scala 3 reference 3.10.1), and the partial-evaluation line (Jones,
Gomard & Sestoft 1993). It is *not* an R/G/A feature-pair line, so it takes a separate §1 block (the
optics precedent). It does not move the R×G empty cell — the staging corpus mentions **row
polymorphism zero times** — but it supplies the datum the cell's nearest neighbour needs: staging
and GADTs are **known unsound together and are prohibited, not disciplined** (§2, §3). §2 gains four
subsections, §3 one row plus the grep table, §4 one item, §5 three parked items, §6 six
do-not-claim bullets.
and the Djinn / type-directed-synthesis retrieval (2026-11-26, this pass, `handoff-g10s3-ctx`) that
opens a **fourth adjacent line** — synthesis — because the artifact now carries two djinn-style
features: **Djinn itself** (Augustsson's tool; its canonical citable source is the Hackage package
page, read this pass, since no peer-reviewed paper by its author on the tool exists to cite) and GHC's
**valid hole fits** (Gissurarson 2018, **[SECOND-HAND, snippet only** — the PDF did not convert in this
environment**]**). It is not an R/G/A line (no synthesis work has a row variable) and it moves no
cell; it is retrieved because the paper's §6.9 measures against it. §1 gains one row plus a "what
this line touches" paragraph, §2 one quote entry carrying the tool's own synopsis verbatim.
Organised by **which pair of features is combined** — that organisation is itself the paper's
contribution to related work. Claims are marked **[M]** measured (read from the primary source,
URL given) / **[I]** interpretation / **[P]** projection. Second-hand items are flagged
**[SECOND-HAND]**; unretrieved items are listed in §5 with what each would settle.

Working notes; not a bibliography yet. Companion files: `row-gadt.md` (§1.1 positioning, §9 claims),
`row-gadt-calculus.md` (§7 metatheory).

---

## 1. The feature-pair map

Three features: **R** = row polymorphism (extensible records/variants), **G** = GADTs
(branch-local type refinement), **A** = locally abstract types / explicit polymorphism
(`type a.`, rigid vs flexible variables). Cells list the works that combine the pairs.

| Work | Pairs combined | Mechanism | What it omits about the third feature |
|---|---|---|---|
| **Remy 1994** (RR-1431/MS-CIS-90-73; MIT Press TAOOP ch.) **[M this pass]** | R (+presence flags) | Sorted equational theory; record extension of a free algebra; `pre(t)`/`abs` field types; `new_a : Π(a:φ;$) → α → Π(a:pre(α);$)` types **unrestricted extension** always | **No G, no A-seat**: no equations at branches, no rigid variables; GADTs did not exist yet. Strictness of extension is a *parameter* of the primitive's type, not a discipline |
| **Wand 1989** (LICS; concatenation) **[M this pass]** | R (concatenation!) | Records as partial functions over finite label set; concatenation typed by a **disjunction of equations**; **no principal types** — finite complete sets instead; kind `Extension` with only extension vars + `empty` | **No G** (1989); no `A` beyond ordinary ML polymorphism. Concatenation costs principality — the first measured instance of that trade |
| **Gaster & Jones 1996** (NOTTCS-TR-96-3) **[M this pass]** | R (+variants) | Qualified types over rows; **lacks predicates `r\l`** on every extension/update; ops: select, restrict, extend, update, rename, first-class labels | **No G**; extension is **strict** (requires `r\l`) — Remy's *unrestricted* variant is deliberately given up for simple inference + compilation |
| **Ohori 1995** (TOPLAS) **[M this pass]** | R | **Kind restrictions instead of row variables**: "instead of using row variables, we base our development on … placing restrictions on possible instantiations of type variables"; kinded quantification `∀t::k.τ`; `modify(e1,l,e2)` polymorphic update | **No G**; explicitly *not* a row-variable system, so there is no row variable to refine — the seat itself is absent |
| **Leijen 2005** (TFP, scoped labels) **[M, lit]** | R (+HM, MLF, qualified) | New type equality `~=` with `eq-swap` for **distinct** labels → duplicate labels legal and retained; row-unification with termination side-condition; sound+complete | **No G, no refinement, no local equations anywhere** — the paper predates the GADT-inference era; omission is total (no future-work sentence exists) |
| **CORELINKS** (Lindley & Cheney TLDI'12) **[M, lit2]** | R + presence polymorphism (+effects) | `(label × presence × type)` rows with **distinct** labels; presence **variables** `θ`; insert/update/delete typed by quantifying over presence in the *needed row*: "presence … is unconstrained as we can infer nothing about it solely from an insert or update operation" | **No G**: no equations on rows, no rigid row variables, no branch-local store. Its branch rule *flips a presence flag* on a variant's default branch — nearest published neighbour in one dimension, different mechanism |
| **Koka** (Leijen MSFP'14) **[M, lit2]** | R for **effects** | Effect rows with **duplicate labels** (from Leijen'05); eliminations **unify** the effect row variable (`catch` unifies `μ` with `(exn|μ′)`), never refine | **No G, no A**: pure HM rules; no type equalities, no existentials, no `type a.` binder, no skolems; paper never mentions GADTs |
| **PureScript** (language, docs + issue tracker, retrieved 2026-10-06) **[M this pass]** | R (records) | Row-polymorphic records as a documented language feature, Leijen'05-shaped [I]: rows are "an unordered collection of named types, with duplicates", duplicate labels have their types "collected together in order", as if in a `NonEmptyList`; open rows via pipe `| r`, kind `Row k`; the branch constructs are constructor matches on nominal tagged unions — nothing in the row grammar is refined at a branch (grep-measured: 0 `refine`/`narrow` on the type-system page) | **No G — the pair cannot arise, by first-party decision**: GADTs are an unimplemented sketch (#1448, 2015, closed) and the core team argues to *rule them out*: "I think we should commit to not adding GADTs" (hdgarrood, discourse t/707, 2019); "I would love to have GADTs too, but I also have worries about the complexity of implementation" (garyb, same thread); "I can count on one hand the number of times I've wanted GADTs over the course of about four years" (paf31, the language's author, [I]); existentials likewise absent (#3492, open since 2018, milestone Ideas; users fall back to "ad-hoc unsafe existential coercions" or CPS `Exists`, natefaubion there); grep-measured: the type-system page (Types.md) has 0 `GADT`/`existential` occurrences, 12 `row` — URLs: Types.md https://github.com/purescript/documentation/blob/master/language/Types.md; #1448 https://github.com/purescript/purescript/issues/1448; t/707 https://discourse.purescript.org/t/707; #3492 https://github.com/purescript/purescript/issues/3492 |
| **Castagna & Peyrot OOPSLA'25** **[M, lit]** | R + presence + set-theoretic types | Semantic subtyping + tallying; field-type variables over `t ⊔ ⊥` give presence polymorphism ("first to allow presence polymorphism over optional fields"); **explicit** polymorphism | **No G**: "type cases, guards, or type narrowing … seem mostly orthogonal to the introduction of row polymorphism" — refinement explicitly bracketed |
| **Paszke & Xie TyDe'23** (infix-extensible records) **[M this pass]** | R (records for tabular data) | Row-polymorphic record calculus with infix extension; equality constraints over types, rows, labels | **No G**: zero GADT/refinement/equation-at-branch mentions (grep-measured on the retrieved PDF) |
| **Spanò 2024** (arXiv 2406.11750) **[M this pass]** | R + overloading | Reversible conversion records ↔ overloading constraints | **No G**: zero GADT/refinement mentions (grep-measured) |
| **Toohey, Chen, Jamalzadeh & Xie POPL'26** (extensible data types + classes; full extended text read 2026-10-05) **[M, lit + retrieval]** | R + ad-hoc polymorphism | Row types + **dictionary-passing elaboration** of type classes; `All` constraints (a property across all fields), `ind` (**fold over rows**), `Split`, `Lift`, **row commutativity annotations** + a commutativity hierarchy; row theory **parameterised** (validity check / commutativity predicate / constraint solver, per Morris & McKinna) — i.e. a plug-in door; target `F⊗⊕ω`; **proofs mechanized in Lean 4** | **No G, and no refinement**: zero occurrences of `GADT`/`GADTs`/`refine`/`refinement`/`branch` in the full 38-page extended text (grep-measured). But the omission is *specifically* refinement — `All` + `ind` already deliver **generic operations across any row**, so structural dispatch over rows is theirs, not ours |
| **Hubers et al 2025** (extensible recursive functions) **[M, lit]** | R (variants) | Row-typed histomorphisms; results vary with inputs via row constraints on return types | **No G**: zero GADT mentions |
| **Kennedy & Russo MSFP'05** (GADTs meet OO) **[M, lit]** | G + OO | GADT ctor as subclass refining the class type parameter; equational constraints as method pre-conditions | **Rows entirely**: no row variable, no record extension, no presence; refinement vocabulary is nominal class-parameter instantiation |
| **OutsideIn(X)** (JFP'11) **[M, lit]** | G + classes/families (+local let) | Implication constraints `∃ᾱ.(Qgiven ~> Cwanted)`; **touchable vs untouchable** variables; outside-in solving | **Cannot state the problem**: type grammar `τ ::= tv \| Int \| Bool \| [τ] \| T τ` — no record type, no row variable, no presence. X is first-order equalities only |
| **Stratified inference** (Pottier & Régis-Gianas POPL'06) **[M this pass — was SECOND-HAND]** | G | Two-pass: **shape inference** (rigid info propagated through annotations) then constraint solving; rigid `ᾱβ̄` vs flexible `γ̄` convention; annotations' meaning can depend on equation set E | **Rows never appear as types**: "row" occurs only as English ("error …", table rows); equations are first-order tree equalities; no record/presence machinery |
| **Wobbly types** (PJS+Vytiniotis+Weirich+Washburn ICFP'06) **[M this pass — was SECOND-HAND]** | G | **Rigid vs wobbly** annotation modifiers in the environment; lexically scoped type variables; unification with per-annotation rigidity; "exploit programmer-supplied type annotations to make the type inference task almost embarrassingly easy" | **Rows absent**: `σ ::= ∀a.τ`, monotypes "entirely conventional"; "row" does not occur in the paper (grep-measured); no records as types |
| **Simonet & Pottier 2007** (HMG(X), TOPLAS) **[M this pass — was SECOND-HAND]** | G (generic framework) | Constraint-based HM(X) extended with guarded ADTs; every branch typechecked "under different assumptions about the type variables in scope"; tractable-constraint restriction; soundness proved | **Rows not instantiateable**: types are `→` + algebraic data constructors `ε(τ̄)`; the only Rémy cite is ML-ART (objects), not the record theory; no row/presence instantiation of X is given |
| **Ambivalent types** (Garrigue & Rémy APLAS'13) **[M, lit]** | G + A | `ν(a).M` introduces rigid var → quantified flexible at scope exit (the formal `type a.`); ambivalent types `ψ_α` = set of raw types sharing one flexible label; **scoped equations**: `a ~ int` may not leak out of branch | **No R**: source types `τ ::= α \| a \| τ→τ \| eq(τ,τ) \| int` — the grammar cannot state `ρ = {l:t\|ρ′}`. Their 2012 abstract records the OCaml restriction of rows+GADTs (see §2) |
| **Chen & Erwig POPL'16** ("Chore", choice types) **[M this pass — was SECOND-HAND]** | G | Branch refinements represented by **choice types** `D⟨φ̄⟩` (dimension-name-synchronised alternatives); typing separated from **reconciliation**, which replaces choices by *type index variables*; "Principality comes at the price of having choice types in the type language" | **No row seat at all**: grammar `τ ::= α \| τ→τ \| T τ`, `φ ::= τ \| D⟨φ̄⟩ \| φ→φ \| T φ` — no record type, no row variable, no presence; "record"/"field"/"label" never occur, "row" only inside "arrow" (grep-measured) |
| **OCaml** (`type a.` + GADTs + objects/poly-variants) **[M, lit + this pass]** | G + A + R-as-idiom | Locally abstract types are rigid inside, flexible at exit; GADT match adds equations to non-local abstract types too; **but**: GADT invariance on object type parameters; GADT equations cannot narrow a poly-variant constraint (octachron 2024 — *not* the stronger 4.00-era "no refinement in any match containing a poly-variant pattern", which was lifted in 4.01; §2 #5724) | **The combination is an undocumented idiom with failure modes**, not a discipline: "the interaction of row variables and GADTs is not well specified" (octachron 2024, §2); no published account of which record operations are safe under an active equation |
| **Garrigue & Rémy 1999** (semi-explicit polymorphism) **[M this pass]** | A | Polytypes `[σ]` with **label variables ε**; unification distinguishes user-provided from guessed polytypes; `#point` = `⟨x:int;y:int;ρ⟩` "contains a **hidden row variable that is polymorphic**" | **No G** (1999); but the mechanism that *protects* a row variable from unification (label-quantified polytypes) existed in the same authors' toolbox — the seat for `type ρ.`-style protection predates GADT inference |
| **Leijen HMF 2008 / HML 2009** **[M this pass]** | A (first-class/higher-rank) | Conservative extension of HM with first-class polymorphism; regular System F types | **No R, no G**: zero row/record occurrences in HMF (grep-measured); GADTs untouched |
| **Scherer-line: Omnidirectional inference** (O'Brien, Rémy, Scherer, arXiv 2511.10343, v2 2026) **[M this pass]** | A + principality-restoration | **Suspended match constraints**: solving may proceed in any order, suspending until information arrives; applied to record-label overloading and semi-explicit polymorphism; "more expressive than OCaml's current typechecker" | **G = explicit future work**: "our omnidirectional recipe could provide a declarative specification: one capable of being principal and complete for GADTs, and we would be interested in studying this application." **Rows**: only as discussion of SML's structural-record overloading; the formalization uses **nominal records** `rcd T τ̄` — no row variables |
| **Frank** (Lindley et al JFP) **[SECOND-HAND, lit2's Links/CORELINKS context]** | effects + (row-typed) | Effect polymorphism without mentioning effect variables in source; do-blocks | **No G**; records/effects machinery without refinement |
| **Eff** **[SECOND-HAND]** / **Links** **[M — retrieved and read 2026-10-07]** | effects + rows | Effect rows; Links' full language adds subtyping via upcasts; record update **derived** (remove+extend or CPS+upcast), per CORELINKS aside | **No G** in any of them |
| **White, Bour & Yallop, *Modular implicits*** (ML Family/OCaml Workshops 2014; EPTCS 198, 2015; arXiv 1512.01895, full text read 2026-11-22) **[M this pass]** | A/qualified + ad-hoc polymorphism | Implicit **module** parameters, resolved by type-directed search over a lexical search space; elaborated into OCaml's **first-class functors** (`{M:S} -> t` becomes `module functor (M:S) -> sig val value : t end`); coherence kept by **uniqueness per resolution** while **canonicity is explicitly abandoned**; termination by a point-wise "strictly smaller" condition between successive applications of one functor | **No R, no G**: instances are modules, and a candidate is accepted by **OCaml signature matching**, not by a row; nothing in the paper refines a type at a branch. Its row content is zero — which is why it does not disturb the empty cell |
| **Rossberg, *1ML — Core and Modules United*** (ICFP 2015 + extended version, both read 2026-11-22) **[M this pass]** | first-class modules = **dependent records** + universes | "no distinction is made between structures, records, or tuples"; a signature *is* a record type ("The record type `EQ` amounts to a module signature, since it contains an abstract type component `t`"); sealing `X :> T` "opaquely ascribes a type (i.e., signature) to a value"; abstract types are **existentials** ("`SHAPE` can either be read as a module signature or an existential type, both are indistinguishable"); predicativity recovered by a **small/large universe** distinction instead of syntactic stratification | **No R**: 1ML's records are matched by **width subtyping**, not row polymorphism, and the author names rows as *future work* (§2 quote) — so "modules as row-typed records" is a delta **against** 1ML, not an instance of it. **No G** |

**Two adjacent lines, tabled separately (2026-11-22, `handoff-lit-implicits-optics`).** The rows
above are R/G/A combinations. The lines below are *not*: optics typing is not a feature-pair work in
this survey's sense at all — it is a type-level *encoding technique*, and the rows record only what
that encoding demands of a type system. They are kept out of the table above so the feature-pair
organisation is not blurred: a reader looking for "which pair is combined" must not find optics in it.

| Work | What it combines | Mechanism | What it demands / omits |
|---|---|---|---|
| **van Laarhoven 2009** (CPS functional references) **[M this pass]** | rank-2 + `Functor` (no rows, no G) | `type RefF a b = forall f. Functor f => (b -> f b) -> (a -> f a)`; `get`/`set` recovered by instantiating `f` at `Const`/`Identity`; composition **is** `(.)` | Demands a **rank-2 quantifier over a type variable used at kind `Type -> Type`** (HKT). Replaces a get/set record "for elegance", not because the record cannot compose — see §2's correction |
| **Kmett, `lens`** **[M this pass]** | as above, generalised | `type Lens s t a b = forall (f :: Type -> Type). Functor f => (a -> f b) -> s -> f t`, plus `Lens' s a = Lens s s a a` | The **four-parameter, type-changing** lens; the kind annotation in the quantifier is the HKT requirement made explicit |
| **Pickering, Gibbons & Wu, *Profunctor Optics*** (arXiv 1703.10857) **[M this pass]** | rank-2 + HKT + a class hierarchy | `type LensP a b s t = ∀p. Cartesian p ⇒ Optic p a b s t`; concrete lenses shown to *be* cartesian profunctors | "higher-order functions, parametrized types … of higher kind, and some mechanism for separating interfaces from implementations" — the paper's own list. Buys composition **across optic varieties** (lens×prism), which the record form does not give |
| **Monomorphic get/set (prior art)** **[M this pass]** | — | The **original** lens presentation: `view :: S → A`, `update :: A × S → S`; also van Laarhoven's own preferred practical form, `newtype Ref a b = Ref (a -> (b, a -> b))` | Composes monomorphically by function composition; cannot do **type-changing update** or **reuse one definition at several instantiations**. This is the tier Osier runs today (measured, `/tmp/lens-simple.elm`) |

**A third adjacent line, tabled separately (2026-11-23, `handoff-lit-staging`).** Staging is not a
feature-pair work in this survey's sense either: it is a *compilation discipline* — when code is
built, and what may cross between stages — so its rows record what the discipline demands of a type
system and of an implementation, not which two features it combines. It is kept out of the R/G/A
table for the optics block's reason: a reader looking for "which pair is combined" must not find
staging in it.

| Work | What it combines | Mechanism | What it demands / omits |
|---|---|---|---|
| **MetaML** (Taha & Sheard, PEPM'97) **[M this pass]** | staging annotations over an HM calculus | Four annotations — brackets, escape, `lift`, `run` — over a call-by-value λ-calculus; type checking is **once, before the first stage**; CSP is a *typing rule* (`Var<n`/`Var=n`: "there is no rule for m > n") | **No rows, no G, no refinement**: zero GADT / refinement / row-polymorphism occurrences (grep-measured). No classifier, so `run` is guarded only by a free-variable side condition; the paper states **no determinism obligation** on emitted code |
| **Environment classifiers** (Taha & Nielsen, POPL'03 — *extended abstract*, 6pp) **[M this pass]** | staging + a **new type-system node** | `('c, t) code` with a classifier `'c` naming the origin environment; `run` needs a generalizable (closed) classifier; CSP made explicit | **Explicitly rejects the datatype encoding** of code ("representing future stage computations by strings or even datatypes does not provide the programmer with any help …"); no rows/G. **Retired** in BER MetaOCaml (below) |
| **MetaOCaml implementation** (Calcagno, Taha, Huang & Leroy, GPCE'03) **[M this pass]** | staging + ASTs + gensym + reflection | Brackets build ASTs; gensym names future-stage binders; reflection lets the generator inspect code; `run` "invokes the compiler on the generated code fragment" | **Runtime codegen, not build-time native run.** No rows/G; hygiene by gensym plus a name environment |
| **BER MetaOCaml** (Kiselyov, FLOPS'14 system description) **[M this pass]** | staging + a *dynamic* scope-extrusion check | Classifiers **replaced** by a check on the free variables of code values; `Runcode` compiles and links back; user-level `genlet` | No rows/G; **names GADTs as a theory gap**: "poses questions for the staging theory, of accounting for user-defined data types, objects, modules and GADTs" |
| **MetaOCaml: ten years later** (Kiselyov, *Science of Computer Programming* 250, 2026, 103397) **[M this pass]** | staging + let-insertion + CSP at all types | `letl` / `genlet` + `with_locus` for let-insertion; CSP split into **globals by name** vs **locals by lift**; extrusion-check-guided let-insertion | **GADTs prohibited inside templates** as *unsound*: "MetaOCaml rejects GADTs within code templates" (fn. 26); **row polymorphism never mentioned**; CSP of closures resolved only by the online/offline distinction |
| **`ppx_stage`** (Stephen Dolan, `github.com/stedolan/ppx_stage`, README read 2026-11-23) **[M this pass]** | staging as a PPX + the *host* typechecker | `'a Ppx_stage.code` is an ordinary OCaml type; each `[%code e]` is translated into a **pair** (the expression itself, plus an AST-builder); `[%e]` splices | **No new type-system node at all** — "Instead of modifying the typechecker, this is accomplished by translating each `[%code ...]` block into a pair of expressions"; no rows/G; polymorphism restricted (nested code monomorphic, splices under the relaxed value restriction) |
| **Template Haskell** (Sheard & Peyton Jones, Haskell Workshop 2002) **[M this pass]** | staging + monadic quotation inside a real compiler | `Q Exp` quotation, `$` splice, `gensym :: String -> Q String`, arbitrary effects in the generator | **Unhygienic and untyped at construction** — the constructed code "has to be type checked when spliced"; no rows/G |
| **Typed TH** (GHC user's guide, `Code m a` / typed splices) **[M — first-party doc]** | staging + a *parameterized code type* + levels | `Code Q a`; `$$x` typed splice; **levels are a typechecker concept, stages operational**; CSP path-based (globals both ways) or serialisation (`Lift`) | **No new type-system node**: `Code` is a data type and the discipline is a level rule; no rows/G; "it must be assumed that a module will be available at all stages. This is a strong requirement" |
| **Racket / MzScheme phases** (Flatt, ICFP'02) **[M this pass]** | compilation phases + phase-distinguishing binding | Module dependencies explicit; `require-for-syntax`; phase-specific binding of imports; phases separated by lexical scope | **The corpus's clearest determinism obligation**: "code should execute the same if it is compiled all in advance, if it is compiled with interleaved execution, or if half the code is compiled today and the rest is compiled on a different machine tomorrow". Untyped; no rows/G |
| **Scala 3 staging** (`scala.quoted.staging`, Scala 3 reference 3.10.1) **[M — first-party doc]** | quotes/splices + `Expr[T]` + level consistency | `'{…}` / `${…}`; level = quotes − splices; local variables only at their own level; `Type[T]` evidence where erasure would lose a type; scope extrusion via mutable state | **The compile-time stage runs by *interpretation*** — "Providing an interpreter for the full language is quite difficult … So we currently impose the following restrictions on the use of splices"; `run` needs a `Compiler` (runtime codegen). No rows/G |
| **Partial evaluation / Futamura** (Jones, Gomard & Sestoft, *Partial Evaluation and Automatic Program Generation*, 1993) **[M this pass]** | staging = binding-time separation; self-application | The `mix` equation and the three Futamura projections; compilation *is* specializing an interpreter | **Correctness is an equation on meanings, never on emitted bytes** — "These equations state nothing about the quality of the target program"; the second projection **requires self-application and S = L**; no rows/G |

**What this line does and does not touch.** It does not touch the R×G cell: in the eleven primaries
above, "row" occurs only in the English sense (a matrix row, a table row — grep-verified per file,
§3), and no staging paper refines a row by a branch-local equation. It touches the cell from the
*other* side, and the survey should say so plainly: **staging and GADTs are a known-unsound pair in
the one system that reports having tried it**, and the answer taken was prohibition, not a discipline.
If Osier ever
stages, it inherits three obligations this line states explicitly — a level rule, a CSP rule, and a
fresh-name discipline — and one it does not: byte-identity of emitted code (§2, §6).

**A fourth adjacent line, tabled separately (2026-11-26, this pass, G10-s3).** Type-directed term
synthesis from a type — the line Djinn opened and GHC's hole fits continued — is also not an R/G/A
pair, and it is in this survey for one reason: the Osier artifact now has two djinn-style features
(a library whose boilerplate is generated as text and re-typechecked, and an expression hole `_`
filled by bounded search), so the paper's comparison needs the prior work *retrieved*, not
remembered. The line is kept out of the R/G/A table for the optics and staging blocks' reason.

| Work | What it combines | Mechanism | What it demands / omits |
|---|---|---|---|
| **Djinn** (Lennart Augustsson; Haskell program, Hackage package `djinn`, BSD-3-Clause; versions 2008.1.18 → 2025.2.21, the current release uploaded 2025-02-21; source repo `github.com/augustss/djinn`) **[M this pass — package page and repo read]** | a type → a Haskell term, by proof search | The package's own synopsis, verbatim: "Djinn uses an theorem prover for intuitionistic propositional logic to generate a Haskell expression when given a type." A type is read as a logic formula; a proof of it *is* the program; the search is bounded by the logic, not by the term's evaluation | **Totality is not one of its obligations**: the co-domain is Haskell, so an emitted term of the right type may diverge (and a proof of an inconsistent context is a term of any type). **No rows, no G, no refinement**: a row variable is not a propositional connective, and there is no branch-local store — the Djinn row is adjacent by *method* (type-directed synthesis) and empty on the R×G axis. The **citation form** the paper uses is the package page (§2), because no peer-reviewed paper by the author on Djinn was found in retrieval [M-by-absence: two searches, no paper hit] |
| **Valid hole fits** (GHC's typed holes; Gissurarson, *Suggesting Valid Hole Fits for Typed-Holes in Haskell*, MSc thesis, Chalmers, 2018) **[SECOND-HAND — search snippet only; the PDF did not convert in this environment]** | a *hole* in a real program → candidate expressions | Candidates are drawn from the program's own environment and ranked, then reported to the programmer — the hole is a diagnostic, not a hole-filling checker | The difference that matters for Osier: the fit is **suggested**, never committed, so no soundness obligation follows; Osier's `_` commits one synthesized term and re-infers it, which is why its failure must be a named error with the candidate list rather than a ranking |

**What this line does and does not touch.** It does not touch the R×G cell (no synthesis paper in
this line has a row variable, let alone a branch-local equation on one). It supplies the *bar* the
paper's §6.9 comparison is measured against: Djinn's obligation stops at "a term of this type
exists as a proof", Osier's stops one step later — the term is committed, re-inferred in the live
constraint state, and a failure is a NAMED refusal listing the candidates tried, never a bottom
and never a loop (the termination argument is path-by-path over the depth-3 search, §6.9).

**The empty cell.** No work above — and §3 documents the search — puts a **row variable under a
branch-local GADT equation**. The nearest occupants of adjacent cells, in decreasing proximity:

1. **OCaml** — has all three features in one compiler; the combination *works as an idiom* but is
   "not well specified" (octachron 2024 [M]) and was *restricted* in its first implementation
   (Garrigue & Rémy 2012 [M]); refinement of a poly-variant row is impossible in a match, and
   object row variables must be kept "far away from GADT equations" [M, lit].
2. **CORELINKS** — asks the adjacent question (what must an operation know about which fields are
   present?) and answers by **quantifying presence**; no equations, no rigidity, no branch-local
   anything [M, lit2].
3. **Flix restrictable variants** — refines a *label-set* index `s` under `choose` while the record
   row index `r` is only ever extended; "interesting future work to explore possible connections
   between restrictable variants and GADTs" [M, lit].
4. **GHC `HasField` on record GADTs** — class-triggered unification; nominal records; no row
   variables [M, lit].
5. **Omnidirectional inference (2025-26)** — restores principality for fragile features and names
   GADTs as the application they'd like to study; nominal records only [M, this pass].
6. **The staging line** — not an occupant of an R/G cell but an adjacent *axis*, and the only line in
   this survey that reports having **met** branch-local refinement and refused it: GADTs are "unsound
   in the presence of staging", so MetaOCaml "rejects GADTs within code templates" [M, Kiselyov SCP
   250 (2026) 103397, fn. 26]; no staging type grammar has a row at all (§3 grep table). Cite it as
   the line that has already ruled the interaction out, not as a competitor in the cell.

---

## 2. Quote bank (verbatim, with URLs)

Load-bearing sentences only; each was read in the retrieved full text unless marked
[SECOND-HAND]. Glyph normalisations (`’`→`'`, ligatures) noted where applied; no wording invented.

### The rows literature on GADTs — the omission sentences

- **Leijen 2005**, *Extensible records with scoped labels*, TFP'05.
  https://www.microsoft.com/en-us/research/wp-content/uploads/2016/02/scopedlabels.pdf
  The paper contains **no occurrence of "GADT", "refinement", or any future-work sentence about
  type indices** [M — grep-measured on the retrieved PDF, lit pass]. The omission is total, which
  is itself the positioning datum. Closest formal statement of scope:
  > "We only define a new notion of equality between (mono) types and present an extended
  > unification algorithm. This is all completely independent of a particular set of type rules."

- **Remy 1994**, *Type inference for records in a natural extension of ML* (UPenn MS-CIS-90-73
  copy = RR-1431).
  https://repository.upenn.edu/bitstreams/82820b99-74b8-4a44-bd03-0de4b3a91030/download
  No GADT/refinement sentences exist (the paper predates them); the load-bearing content is the
  **operation set** (§2-Remy below). On what the solution does **not** give:
  > "But we do not provide an and construction." (sec 3.1, on record concatenation)

  and on the deliberate flexibility of strictness:
  > "asserting that new_a has the principal type [with `abs` in place of `pre(α)` in the argument]
  > will make the extension of a record with a new field possible only if the field was previously
  > undefined. This slight change gives exactly the strong restriction that appears in both
  > attempts to solve Wand's system [JM88, OB88]."

  and on the known weakness:
  > "This is really a weakness, for the program #(choice car truck).name;; … may actually be
  > useful. We will give a partial solution to this problem, and suggest a full but expensive
  > one." (sec 3.2)

- **Wand 1989**, *Type inference for record concatenation and multiple inheritance*, LICS'89.
  https://www.cs.tufts.edu/comp/150FP/archive/mitch-wand/types-simple-objects.pdf
  > "We show that this calculus does not have principal types, but does have finite complete sets
  > of types." (abstract)

  > "In this system it is impossible to assign a principal type to the concatenation operator."
  > (sec on Dealing with Concatenation)

  > "It is not possible to state a typing rule for concatenation as an equation in this style,
  > since concatenation has no principal type, but it is possible to express a sound typing rule
  > for concatenation using a disjunction of equations." (ibid.)

- **Gaster & Jones 1996**, *A Polymorphic Type System for Extensible Records and Variants*.
  http://web.cecs.pdx.edu/~mpj/pubs/96-3.pdf
  > "The type system is an application of qualified types, extended to deal with a general concept
  > of rows. Positive information about the fields in a given row is captured in the type language
  > using row extension, while negative information is reflected by the use of predicates."
  > (intro; hyphenation normalised from the PDF's "lan-guage")

  Operation types, verbatim from §3 (their layout, my transcription of the row syntax):
  > "Extension: to add a field l to an existing record: `(l =|) :: (r\l) ⇒ α → Rec r → Rec {|l:α|r|}`"

  > "Update/replace: to update the value in a particular field, possibly with a value of a
  > different type: `(l :=|) :: (r\l) ⇒ α → Rec {|l:β|r|} → Rec {|l:α|r|}`"

  > "Again, it is convenient to introduce abbreviations … `(l1=e1,...,ln=en | r)` …"
  On what update desugars to:
  > `(l := x | r) = (l = x | r − l)` (their equation 2 region)

- **Ohori 1995**, *A Polymorphic Record Calculus and its Compilation*, TOPLAS 17(6).
  https://www.cs.tufts.edu/comp/150FP/archive/atsushi-ohori/record-calc.pdf
  > "Here, instead of using row variables, we base our development on the idea presented in Ohori
  > and Buneman [1988] of placing restrictions on possible instantiations of type variables. We
  > formalize this idea as a kind system of types and refine the ordinary type quantification to
  > kinded quantification of the form ∀t::k.τ where type variable t is constrained to range only
  > over the set of types denoted by a kind k." (intro)

  > "In addition to labeled-field access, kinded abstraction can also be used to represent
  > polymorphic record modification (update) operations modify(e1,l,e2), which creates a new
  > record …" (intro)

- **CORELINKS** (Lindley & Cheney, TLDI'12) — full quote bank in `handoff-rowgadt-lit2`;
  https://homepages.inf.ed.ac.uk/slindley/papers/corelinks.pdf
  > "Unlike most other row type systems, but like Remy's PiML' [22], the type of a label is
  > independent of whether or not it is present. We make essential use of this feature in typing
  > the database update operations."

  > "The presence information is, on the other hand, unconstrained as we can infer nothing about
  > it solely from an insert or update operation."

  > "Dually, the CASE rule refines the type of the value being matched so that in the type of the
  > variable bound by the default branch, the non-matched label is absent."

  > "Our variants are similar to OCaml's polymorphic variants. The main differences are that we
  > use explicit row variables, whereas OCaml uses constraints; we support negative presence
  > information, whereas OCaml does not; and our case construct refines variant types, whereas
  > OCaml's equivalent does not." (§2.1, variants paragraph; "constraints" dehyphenated from the
  > PDF render. Grep on the full retrieved text 2026-10-07: `GADT`/`rigid`/`skolem`/`equation` 0
  > occurrences.)

  > "The basis for our row type system is Remy's PiML' [22]."

- **Koka** (Leijen, MSFP'14) — full quote bank in `handoff-rowgadt-lit2`;
  https://arxiv.org/abs/1406.2061
  > "Our effect rows differ in an important way from the usual approaches in that effect labels
  > can be duplicated … This was first described by Leijen [17] where this was used to enable
  > scoped labels in record types."

  > "the [row variable] will unify with a type of the form (exn | μ′) giving action the effect
  > (exn | exn | μ′) where exn occurs duplicated" — **unification**, not refinement [M].

- **Castagna & Peyrot OOPSLA'25** — https://arxiv.org/abs/2404.00338 [M, lit]
  > "any type system for a dynamic language needs to account for features like pattern matching,
  > type cases, guards, or type narrowing. At first sight, these features seem mostly orthogonal to
  > the introduction of row polymorphism."

  > "To our knowledge, our work is the first to allow presence polymorphism over optional
  > fields."

- **Castagna, Petrucciani, Nguyen ICFP'16** — https://www.irif.fr/~gc/papers/icfp16.pdf [M, lit]
  > "we want to explore the addition of intersection types to OCaml (or Haskell) in order to allow
  > the programmer to define refinement types and check how such an integration blends with
  > existing features, notably GADTs."

- **Flix / Madsen, Starup, Lutze ECOOP'23** —
  https://drops.dagstuhl.de/storage/00lipics/lipics-vol263-ecoop2023/LIPIcs.ECOOP.2023.17/LIPIcs.ECOOP.2023.17.pdf
  [M, lit]
  > "We think it would be interesting future work to explore possible connections between
  > restrictable variants and GADTs."

### The GADT literature on rows — the omission sentences

- **OutsideIn(X)** 2011 — https://lirias.kuleuven.be/retrieve/237824 [M, lit]
  > "An implication constraint is of the form ∃ᾱ.(Q ~> C) where we call the ᾱ variables the
  > touchables of the constraint. These are the variables that we are allowed to unify when
  > solving the implication constraint."

  The word "row" appears only in the operational sense (bullet lists); the type grammar has no
  record type, no row variable, no presence [M — grep-measured, lit].

- **Stratified inference** (Pottier & Régis-Gianas POPL'06).
  https://cambium.inria.fr/~fpottier/publis/pottier-regis-gianas-popl06.pdf **[M this pass]**
  On the mechanism:
  > "A key mechanism is the introduction, at case constructs, of type equations into the typing
  > context. For instance, in the first branch of eval, the variable t, which has type term α, is
  > known to match the pattern Lit i, which, according to the declaration of Lit, has type
  > term int. As a result, the equation α = int must hold within that branch."

  On the price of stratification (a principality-relevant honest gap):
  > "When one writes (x : α), the shape inference systems Wob and Ibis behave exactly as if one
  > had written (x : int). Some valuable information is discarded: perhaps the programmer really
  > intended to tell the system that x is being used at type α, not int. This behavior makes the
  > meaning of a type annotation dependent upon E. As a result, moving a type annotation into or
  > out of a case construct can change its meaning! Yet, it is not entirely clear how to avoid
  > this shortcoming." (§8, discussion)

  **No "row" as a type anywhere**; equations are between first-order trees [M — grep-measured].

- **Wobbly types** (Peyton Jones, Vytiniotis, Weirich, Washburn ICFP'06).
  https://www.cs.tufts.edu/~nr/cs257/archive/simon-peyton-jones/gadt-icfp.pdf **[M this pass]**
  > "Our main technical innovation is wobbly types, which express in a declarative way the
  > uncertainty caused by the incremental nature of typical type-inference algorithms." (abstract)

  > "The language of types is also entirely conventional, stratified into polytypes σ and
  > quantifier-free monotypes τ." (§4)

  > "Types of constructors are always closed and rigid." (§4, on the environment modifiers)

  **Zero "row" occurrences** [M — grep-measured]; no records as types.

- **Simonet & Pottier 2007**, *A constraint-based approach to guarded algebraic data types*,
  TOPLAS 29(1). http://www.normalesup.org/~simonet/publis/simonet-pottier-hmg-toplas.pdf
  **[M this pass — was flagged SECOND-HAND]**
  > "Guarded algebraic data types … have the distinguishing feature that, when typechecking a
  > function defined by cases, every branch may be checked under different assumptions about the
  > type variables in scope." (abstract region)

  > "To the best of our knowledge, this is the first generic and comprehensive account of type
  > inference in the presence of guarded algebraic data types." (intro region, RR version)

  No row/presence instantiation of X; types are arrows + algebraic data constructors
  `ε(τ̄)` [M — read]. The only Rémy citation is ML-ART 1994 (objects) [M — reference list read].

- **Chen & Erwig**, *Principal type inference for GADTs*, POPL'16.
  https://web.engr.oregonstate.edu/~erwig/papers/TypeInfForGADTs_POPL16b.pdf
  **[M this pass — was SECOND-HAND]** (author's version, retrieved 2026-10-06 from Erwig's
  publications page; ACM DL remains CAPTCHA-blocked). Glyph normalisations: PDF-extraction
  hyphenations joined ("sys-tematically"→"systematically"), arrows/brackets render as `→`/`⟨⟩`,
  the bar over `φ` in Fig. 2 is lost by extraction; no wording invented.
  On the mechanism:
  > "Our method is based on the idea to represent type refinements in pattern-matching branches
  > by choice types, which facilitate a separation of the typing and reconciliation phases and
  > thus support case expressions." (abstract)

  > "Here D gives a name to control the variation between two types. All variations under the
  > same name are synchronized in the sense that the same decision should be made about
  > choosing variants." (§1)

  The type grammar (Fig. 2): `Monotypes τ ::= α | τ → τ | T τ`; `Variational types φ ::= τ |
  D⟨φ̄⟩ | φ → φ | T φ`; `Type schemas σ ::= φ | ∀α.φ`.

  **It cannot express a row refinement**: the grammar has no record type, no row variable, no
  presence; "record", "field", "label" never occur, and "row" occurs only as a substring of
  "arrow" (grep-measured on the retrieved PDF). Refinement is carried entirely by ordinary GADT
  type-constructor parameters — reconciliation's replacement targets must live inside them:
  > "The overall idea is to systematically replace choices by type variables. However, such type
  > variables must at least appear inside of GADT type constructors, which in turn must be used
  > as function arguments." (§3.4)

  And the principality price, stated by the authors:
  > "Principality comes at the price of having choice types in the type language. If we want to
  > get rid of choice types, we lose principality during reconciliation that converts variational
  > types to plain types." (§5)

  Whether the choice mechanism would transfer to a grammar *extended* with rows is undiscussed
  in the paper [I].

- **Ambivalent types** (Garrigue & Rémy APLAS'13) —
  http://gallium.inria.fr/~remy/gadts/Garrigue-Remy:gadts@aplas2013.pdf [M, lit]
  > "a rigid variable, treated in a special way in OCaml as it can be refined by GADT pattern
  > matching."

  > "Surprisingly, GADTs may not play well with other features of the language: in our first
  > implementation of GADT in OCaml [1], we had to restrict the use of object types and
  > polymorphic variants in combination with GADTs, to prevent local equations from breaking the
  > invariant that the same row variable may only appear in two record types that are equal."
  (their 2012 3-page abstract, *Tracing ambiguity in GADT type inference*,
  http://gallium.inria.fr/~remy/gadts/Garrigue-Remy:gadts@abs2012.pdf [M, lit])

- **Kennedy & Russo MSFP'05** —
  https://www.microsoft.com/en-us/research/wp-content/uploads/2016/02/gadtoop.pdf [M, lit]
  > "adding the constraint where T=Pair<C,D> to the signature of TupleEq would allow us to
  > restrict its callers" — equational constraints as method pre-conditions; **rows never appear**
  [M, lit].

- **GHC `HasField`** on record GADTs —
  https://downloads.haskell.org/ghc/latest/docs/users_guide/exts/hasfield.html [M, lit]
  > "the solver will reduce the constraint HasField unGadt (Gadt t) b by unifying t ~ [v] and
  > b ~ Maybe v for some fresh metavariable v, rather as if we had an instance."

### OCaml on the combination — the maintainer record [M, this pass + lit]

- **octachron** (OCaml maintainer), discuss.ocaml.org, thread 13718, Jan 3 2024.
  https://discuss.ocaml.org/t/unable-to-refute-impossible-gadt-pattern-with-polymorphic-variants/13718
  > "First, as a general remark, the interaction of row variables and GADTs is not well specified.
  > Thus it is common to hit hard to understand behaviour, and nothing is guaranteed beyond the
  > fact that the currently implemented interaction is safe."

  > "The issue is that GADTs work by adding equations, and those equations interact poorly with
  > polymorphic variant constraints. In particular, GADT equations cannot narrow a polymorphic
  > variant constraint."

  The workaround he sketches uses **object types as type-level records** — each *field* of the
  object gets its own row variable (`<tag:[`initial]; initial:yes; terminal:no> as 'a`), so no
  single row variable is ever refined. That is the exact shape of the gap: OCaml practitioners
  route *around* row refinement by per-field rows, exactly what our `Has` witness does *inside*
  one row [I].

- **gasche** (OCaml maintainer), same thread, Dec 27 2023:
  > "Matching on a GADT adds type equalities to the typing environment. Those equalities can be
  > used in the right-hand-side of the pattern, and also 'to the right' of the pattern where they
  > were introduced. You are right that this is a left-to-right bias in the type-checker, but note
  > that this is not related to type inference per se (guessing types), it is part of the typing
  > rules that even a fully-explicit version of OCaml would respect."

- **ocaml/ocaml issue #5724** [M, lit]:
  > "This is a documented limitation of GADTs: types cannot be refined if a pattern-matching
  > contains polymorphic variant. This comes from the fact polymorphic variant pattern-matching
  > typing is specified in the absence of type propagation and GADT type refinement requires type
  > propagation."

  **[CORRECTED 2026-10-06, G8: that 2012 comment is HISTORICAL — superseded by Garrigue himself
  in the same thread.]** The issue (filed 2012-08, yallop; "propagation was disabled as soon as a
  pattern contained polymorphic variants") is **closed as fixed**, fixed in 4.01.0+dev, closed by
  xavierleroy 2015-12-11. Garrigue, same thread, 2013-01-29 [M — GitHub API]:
  > "At long last I have removed this restriction on the presence of polymorphic variants, but
  > this has some consequences on typing: … while type information is now propagated, information
  > about possibly present constructors still has to be discarded. … the propagation of type
  > information may lead to failure in some cases that where typable before"

  (sic "where"). Shipped in the **4.01.0 Changes** (official release notes, verified on the 4.01
  branch raw source) [M]:
  > "* Propagate type information towards pattern-matching, even in the presence of polymorphic
  > variants (discarding only information about possibly-present constructors). As a result,
  > matching against absent constructors is no longer allowed for exact and fixed polymorphic
  > variant types. (Jacques Garrigue)"

  Consequence for our citations: **#5724 may only be cited for the 2012–4.00 history**, never for
  present-tense behaviour. The current row-level fact is octachron's — "GADT equations cannot
  narrow a polymorphic variant constraint" (t/13718, Jan 2024) — which is consistent with the
  4.01 fix: post-4.01, a GADT match refines the GADT's own type index even in a branch containing
  a poly-variant pattern, but an equation still never narrows the poly-variant row itself.

- **[G8] The interaction is still described as murky in late 2024** — the opener of
  discuss.ocaml.org/t/15604 (2024-11-13): "I know the interactions between GADTs and polymorphic
  variants are not very well understood" [M]. Thread content is about `as`-patterns, not our
  restriction; recorded only as a currency datapoint.

- **octachron**, thread 14042 [M, lit]:
  > "GADTs are incompatible with object subtyping: they are always invariant with respect to their
  > type parameters."

  > "the brittleness of the last point is the reason why using object type is often better than
  > polymorphic variant for this use case, since object types makes it easier to not introduce
  > long-lived row type variable that will clash later with a GADT equation."

- **The OCaml manual** (`type a.`, GADTs) [M, lit]:
  > "GADT pattern-matching may also add type equations to non-local abstract types. The behaviour
  > is the same as with local abstract types."

  > "Namely, builtin types (those defined by the compiler itself, such as int or array), and
  > abstract types defined by the local module, are non-instantiable, and as such cause a type
  > error rather than introduce an equation."

  [RESOLVED 2026-10-06, G8: **no such section exists** — confirmed, not merely unfound.] The 5.3
  manual was swept at both the rendered pages (ocaml.org/manual/5.3/: gadts.html — a syntax-only
  stub pointing at the tutorial, gadtexamples/polyvariant/objectexamples/polymorphism.html) and
  the .etex sources on the `5.3` branch (manual/src/tutorials/{gadtexamples,polyvariant,
  objectexamples,polymorphism}.etex, manual/src/refman/{patterns,expr,types,typedecl}.etex,
  manual/src/refman/extensions/locallyabstract.etex): zero restriction statements (grep-measured).
  The manual documents equations on non-local abstract types and the non-instantiable-type
  limitation, and nothing about objects/poly-variants×GADTs. The restriction's authority therefore
  remains: Garrigue & Rémy 2012 (historical), #5724 (2012, lifted 4.01), and the maintainer
  record (current).

### Remy 1994 — the must-retrieve answer (the R-UPD-INS trade)

**[M] Primary source retrieved this pass** (UPenn bitstream = MS-CIS-90-73, Oct 1990, the
preprint of the 1994 MIT Press chapter; content matches the abstract both CORELINKS and Koka
cite). Two typing systems in the paper:

- **System Π** (finite labels, §1): record types as `Π(field₁, …, fieldₙ)` over the *whole* label
  universe, `field ::= pre(τ) | abs`; primitives
  `null : Π(abs,…,abs)`, `extract_a : Π(γ,…,pre(a),…,γₙ) → a`,
  `new_a : Π(γ,…,γᵢ,…,γₙ) → a → Π(γ,…,pre(a),…,γₙ)`.
- **System Π′** (denumerable labels, §2): the same primitives over the record extension of a
  sorted free algebra; §3.3's **System Π\*** adds presence *variables*: `abs(α)` with α quantified,
  giving every field a distinct flag variable — this is the presence polymorphism CORELINKS
  inherits ("like Remy's PiML'" [M, CORELINKS]).

**The question the retrieval had to decide: does PiML′ support UNRESTRICTED field extension /
is insertion always typable? — YES. [M]**

The abstract says it outright:
> "All operations on records introduced by Wand in [Wan87] are supported, in particular the
> **unrestricted extension of a field**, and other operations such as renaming of fields are
> added."

The body defines the two extension kinds:
> "To distinguish between the two kinds of extensions of a record with a new field, we will say
> that the extension is **strict** when the new field could not be previously defined and
> **unrestricted** otherwise." (§1)

and demonstrates both directions with the running example [M]:
> `let driver = {person with vehicle = car};;` — field previously undefined
> `let truck-driver = {driver with vehicle = truck};;` — "As above, the operation is not a
> physical replacement of the vehicle field by a new value. We do not wish any constraint
> between the types of the old and the new values of the vehicle field."

i.e. Remy's `with` is **shadowing-style insertion**: it never requires the field present (that
would be strict), and it imposes **no constraint between old and new field types**. The
primitive `new_a`'s scheme `Π(a:φ;$) → α → Π(a:pre(α);$)` types extension **unconditionally** —
there is no lacks predicate, no presence constraint, nothing to check. (Contrast Gaster & Jones'
`(l =|) :: (r\l) ⇒ …`, which makes the same operation *strict* by fiat [M, this pass].)

Remy explicitly notes strictness is a **dial, not a discovery** [M]:
> "asserting that new_a has the principal type [with `abs` in place of `pre(α)` in the argument]
> will make the extension of a record with a new field possible only if the field was previously
> undefined. This slight change gives exactly the strong restriction that appears in both
> attempts to solve Wand's system [JM88, OB88]. Weakening the type of this primitive may be
> interesting in some cases, because the restricted construction may be easier to implement, and
> more efficient."

**And record concatenation (`and`) is NOT provided** [M]:
> "But we do not provide an and construction." (§3.1)

— so Remy types unrestricted *single-field extension* but not concatenation; Wand 1989 types
concatenation at the cost of principality ("does not have principal types, but … finite complete
sets of types" [M]).

**What this settles for the paper (the R-UPD-INS framing):**

- **Our R-UPD-INS rejection is a DELIBERATE TRADE, not a discovery. [I, now grounded [M]]**
  Unconstrained insertion is typable in the rows-only world — Remy's Π/Π′ types it always,
  Gaster & Jones type it under a lacks predicate, CORELINKS types it by quantifying presence
  over the needed row. Our rule rejects insertion *only when a branch-local equation is active
  on the base's row tail* (`row-gadt-calculus.md` R-UPD-INS: "insertion … never consults the
  store … rejected outright"). The trade is: soundness of refinement (an insertion can change
  the domain, letting a domain change escape the branch) vs the expressiveness Remy gives for
  free. Section 1.1 and §7 of the calculus must state this as "we give up Remy's unrestricted
  extension **under an active equation**, to keep refinement sound", and must NOT present
  "insertion is rejected" as a novel boundary — the boundary exists only relative to refinement.
- **The deeper symmetry [I]: Remy's own system already shows principality forcing his hand.**
  His stated weakness is `#choice car truck` failing on a `Pre`/`Abs` collision — merging
  records with different field sets breaks under ML generic polymorphism, and his remedy is
  presence *variables* (System Π\*), i.e. more quantification, never equation-scoping. The
  rows-only literature answers every "what may this field be?" question with **quantify**
  (presence flags, lacks predicates, kind restrictions) — there is no branch-local assumption
  anywhere in the lineage, which is exactly why our cell stayed empty.

### Two-tier update lineage [M, this pass — fills the lit gap on "how do others type update?"]

The three published treatments of record update, all rows-only, all different from ours:

1. **Remy Π/Π′**: `{r with a = x} = new_a r x` — extension is unrestricted; update is just
   extension (shadowing; "no constraint between the types of the old and the new values").
2. **Gaster & Jones**: `(l :=|) :: (r\l) ⇒ α → Rec {|l:β|r|} → Rec {|l:α|r|}`, defined as
   `(l = x | r − l)` — restrict-then-extend under a lacks predicate; update is polymorphic in
   the new type α. Their rows have **no duplicates** (an invariant), so restrict+extend is exact.
3. **CORELINKS/Links**: record update is a **derived** operation ("The full version of Links also
   includes an operation to remove labels from a record, which allows one to define a record
   update operation that does not require the label to be absent"), or CPS + upcast [M, lit2].

Our R-UPD differs from all three in the *direction that matters under refinement*: it is
**domain-preserving by construction** (scoped-label first-occurrence replace, §4 of
`row-gadt.md` [M]), so under an active equation `ρ̂ ~ {l:t|ρ′}` it discharges **without touching
the domain** — no lacks predicate, no presence variable, no quantifier. That is the positive row
result, and it is now positioned against three named alternatives rather than a vacuum.

### 2025-26 additions [M, this pass]

- **O'Brien, Rémy & Scherer, *Omnidirectional type inference for ML: principality any way***
  (arXiv 2511.10343, v2 May 2026). https://arxiv.org/abs/2511.10343
  > "We present omnidirectionality as a general framework for inference in the presence of
  > fragile features. While this paper instantiates our framework for two concrete features in
  > OCaml [static overloading of record labels and datatype constructors; semi-explicit
  > first-class polymorphism] …" (abstract region)

  > "We believe that our omnidirectional recipe could provide a declarative specification: one
  > capable of being principal and complete for GADTs, and we would be interested in studying
  > this application." (§7, related work on OutsideIn)

  On records/rows:
  > "SML employs row variables to support overloaded fields for structural records, while GHC
  > uses qualified types to allow overloading of nominal record fields" (§Discussion)

  but their own formalization uses **nominal records** `rcd T τ̄` — no row variables in the
  calculus [M]. **Threat assessment: none to the headline; one to a lazy sentence.** It does not
  refine anything (it *restores principality* by reordering constraint solving); but if §1.1
  says "GADT inference frameworks cannot accommodate records", this paper shows people are
  actively building the neighbouring infrastructure (suspended constraints that could host row
  equations). Cite as: the 2026 frontier knows principality is the casualty and is rebuilding
  inference around it — without rows.

- **Fan, Xu & Xie, *Practical Type Inference with Levels*** (PLDI'25).
  https://sec-r.github.io/papers/pldi25level.pdf
  > "Other advanced datatype features (e.g. GADTs) would require further extensions (§8)."

  Levels implement touchability/untouchability in GHC and OCaml; GADTs explicitly deferred.
  Useful to us as: the *implementation* vocabulary (levels) for what our calculus calls R
  (rigid ids) and OutsideIn calls touchables — cite when discussing the discharge discipline's
  implementability.

- **Practitioner demand, 2023-24 [M]:** the discuss.ocaml.org threads (13718 FSM modelling,
  11573 constrained locally abstract types) show users *currently* hitting the row×GADT
  boundary and receiving workarounds ("the fix is simply to swap the order of the arguments to
  the constructor" — zbaylin's accidental discovery of the left-to-right equation bias; octachron's
  object-type encoding). This is the "undocumented idiom with empirical failure modes" account of
  `row-gadt.md` §1.1, now with fresh primary evidence and URLs.

- **Toohey, Chen, Jamalzadeh & Xie, *Extensible Data Types with Ad-Hoc Polymorphism (Extended)***
  (POPL'26; Proc. ACM Program. Lang. 10, POPL, Article 20, Jan 2026; 38pp extended version).
  https://xnning.github.io/papers/popl26extensible-appendix.pdf
  **[M — full extended PDF retrieved 2026-10-05]**. Retrieval note: the ACM DL landing page
  (`https://dl.acm.org/doi/10.1145/3776662`) is CAPTCHA-blocked; the author's extended version is
  the retrieved artifact, so any wording quoted here is the *extended* text. This is the nearest
  neighbour to the **rows + type-classes** cell, and it is the paper that must be cited *against*
  any future claim of that cell:
  > "This paper proposes a novel language design that combines extensible data types, implemented
  > through row types and row polymorphism, with ad-hoc polymorphism, implemented through type
  > classes. … We formalize our design in a source calculus λ⇒ρ, which elaborates into a target
  > calculus F⊗⊕ω. We prove that the target calculus is type-safe and that the elaboration is
  > sound, thus establishing the soundness of λ⇒ρ. All proofs are mechanized in the Lean 4 proof
  > assistant." (abstract; the elision is one B2T2-evaluation sentence)

  Contribution bullets, verbatim: a design "which allows us to express type class constraints
  over polymorphic rows (§2)"; "a new form of `All` constraints, where a specific property holds
  across all fields"; "`ind`, a new language construct for folding over rows"; "row commutativity
  annotations, allowing for strict row ordering when necessary"; "`Lift`, a type-level mapping of
  rows"; "a novel unlifting constraint, `Split`, which is useful for splitting rows based on
  their type information".

  On the row theory being a **parameter** — the plug-in door a row theory of ours could use:
  > "we leave the details of which labels can appear together in a row abstract for now, as
  > different row theories exist [Morris and McKinna 2019]"

  > "we rely on the row theory to specify: (1) a validity check for labels within a row (e.g.
  > row in Fig. 2); (2) a predicate which can restrict reordering for commutative rows (e.g.
  > comm in Fig. 4); and (3) a constraint solver (e.g. qalE in Fig. 3), allowing for varied
  > interpretations of row constraints."

  **Grep measurement on the retrieved 38-page full text: `GADT` 0, `GADTs` 0, `refine` 0,
  `refinement` 0, `branch` 0.** The omission is *specifically refinement* — and note what is
  **not** omitted. `All` + `ind` already give generic operations across an unknown row:
  > "we would prefer a general `eq` function that can compare fields within any given record
  > type." (§2.1 region, on `Eq` under row polymorphism)

  So **type-level structural dispatch over rows is theirs, not ours**; our delta against them is
  narrow and must be stated as such — *resolution of a row constraint under a branch-local
  GADT equation*. Smaller point in our favour: their Table 2 (B2T2) marks `orderBy` as requiring
  **existential types**, which their formalism does not have.

### Modular implicits and first-class modules — the resolution discipline [new, this pass]

Retrieved and read in full 2026-11-22; page numbers are the arXiv PDF's.

- **Modular implicits** (White, Bour & Yallop; ML Family/OCaml Workshops 2014, EPTCS 198, 2015).
  https://arxiv.org/abs/1512.01895
  (Citation note: the paper's title is printed "Modular implicits", lowercase; it is cited elsewhere,
  including in this survey's header, as *Modular Implicits*.)
  Coherence, stated as the obligation the design is built around:
  > "Every different valid typing derivation for a program leads to a resulting program that has the
  > same dynamic semantics." … "This property is called coherence and is a fundamental property that
  > must hold in a system for ad-hoc polymorphism." (§1.1)

  **The coherence policy is uniqueness *per resolution*, and canonicity is given up** — this is the
  sentence the survey's own framing needs to be precise about:
  > "In order to maintain coherence, modular implicits require the module returned by resolution to be
  > unique. Without a uniqueness requirement the result of resolution (and hence the behaviour of the
  > program) might depend on some incidental aspect of type-checking." (§2.2)

  > "Haskell relies on canonicity to maintain coherence, whereas canonicity cannot be preserved by our
  > system due to OCaml's support for modular abstraction." (§4)

  with the worked reason at §4.2 — `type t = int` can be made abstract, so two modules can each
  provide a `Show` for what is the same type, and no global uniqueness check can exist.

  Termination — the restriction, and why it must be an error rather than a skipped candidate:
  > "To check uniqueness all possible solutions to a resolution must be considered. This requires that
  > the search for possible resolutions terminate: if the resolution procedure does not terminate then
  > we do not know whether there may be multiple solutions." (§2.2)

  > "the system checks that the constraints that each application of the functor must meet are strictly
  > smaller than the previous application of the functor. 'Strictly smaller' is defined point-wise: all
  > constraints must be smaller, and at least one constraint must be strictly smaller." (§2.2)

  The price, stated by the authors — **ambiguity errors are incomplete**, so resolution can reject
  well-typed programs:
  > "The possibility of non-termination and the interdependence between resolution and type inference
  > (Section 5.1) mean that checking uniqueness of solutions is incomplete, and can report ambiguity
  > errors in cases which are not actually ambiguous." (§2.2)

  Ambiguity is rejected at the **use site**, over the lexical search space:
  > "in order to avoid unnecessary ambiguity, resolution is restricted to those modules which are
  > accessible using unqualified names." (§2.2)

  > "the resolution procedure will fail with an ambiguity error if there are multiple implicit modules
  > in scope matching Show." (§3.1)

  **What it demands of the underlying type system: first-class modules, not a new qualified-type
  calculus.** The elaboration is the load-bearing fact:
  > "The elaboration makes use of OCaml's first-class modules (packages), turning functions with
  > implicit arguments into first-class functors," (§2.3)

  > "`{ M : S } -> t` become first-class functor types
  > `( module functor ( M : S ) -> sig val value : t end )`" (§2.3)

  Candidates are accepted by **OCaml's own signature matching** — "Matching of candidate implicit
  arguments against signatures is defined in terms of OCaml's signature matching relation" (§2.2) —
  so the system is not a qualified-type system at all; it is module matching plus a search order.

- **OCaml status, measured rather than assumed [M, 2026-11-22].** The proposal never landed in a
  released compiler, and the primary text's own status sentence is still the 2014 one:
  > "A prototype implementation of our proposal based on OCaml 4.02.0 has been created and is available
  > through the OPAM package manager (Section 6)." (§1)

  > "Although it is not yet in a production ready state, the prototype has allowed us to experiment with
  > the design and to construct examples like those in Section 3." (§6)

  Three measurements this pass, none of which found a later status document: `github.com/ocamllabs/
  implicits` → **404**; `opam.ocaml.org/packages/implicits/` → **404**; a `github.com/ocaml/RFCs`
  issue search for `implicit` → 17 results, **none** about implicits (they are "Implicit source
  positions" and similar) [M — curl-measured, HTTP codes recorded in the result node]. The 2026
  currency statement is therefore indirect but strong, from the omnidirectional paper below: modular
  implicits is still "a long-anticipated feature within the OCaml community".

- **1ML** (Rossberg, *1ML — Core and Modules United*, ICFP 2015; extended version read too).
  https://people.mpi-sws.org/~rossberg/1ml/1ml.pdf
  The unification, in the abstract:
  > "we propose a redesign of ML in which modules are truly first-class values, and core and module
  > layer are unified into one language. In this '1ML', functions, functors, and even type constructors
  > are one and the same construct; likewise, no distinction is made between structures, records, or
  > tuples."

  **A signature is a record type, and an abstract type is an existential** — the two sentences a
  rows-as-signatures direction must reckon with:
  > "The record type `EQ` amounts to a module signature, since it contains an abstract type component
  > `t`. It is referred to in the type of `eq`, which shows that record types are seemingly 'dependent':
  > like for terms, earlier components are in scope for later components – the key insight of the
  > F-ing approach is that this dependency is benign, however, and can be translated away" (§1.2)

  > "`SHAPE` can either be read as a module signature or an existential type, both are
  > indistinguishable. The function `volume` is agnostic about the actual type of the shape it is
  > given." (§1.2)

  Sealing, and the predicativity device:
  > "'`X :> T`' is the usual sealing operator that opaquely ascribes a type (i.e., signature) to a
  > value (a.k.a. module)." (§1.2)

  > "It is enough to employ a simple universe distinction between small and large types (reminiscent of
  > Harper & Mitchell's XML [10]), and limit the equivalent of the FORGET rule shown earlier to only
  > allow small types for substitution, which serves to exclude problematic quantifiers." (§1)

  **What 1ML says about ROWS — it does not have them, and says so as future work.** This is the
  correction the rows-as-signatures framing needs: 1ML's records are closed and matched by *width
  subtyping*, not by row polymorphism.
  > "Subtyping like `υ ≤ {l:σ}` does not determine the shape of the record type `υ`: the set of labels
  > can still vary. Consequently, the Resolution judgement has no rule for structures – instead a
  > structure type must be determined by the previous context." (§5.2)

  > "The real solution of course would be to incorporate not just row inference but row polymorphism
  > [21], so that width subtyping on structures can be recast as universal and existential
  > quantification. We leave investigating such an extension for future work (though we note that
  > `include` would still represent a challenge)." (§5.2)

  with the same point in the future-work section: "Replacing more of subtyping with polymorphism might
  lead to better inference: row polymorphism [21] could express width subtyping" (§7).

- **The omnidirectional line does not yet cover implicits — it names them as the next application
  [M this pass].** This answers the survey's own open question about arXiv 2511.10343 directly; the
  paper's abstract lists exactly two instantiated features ("static overloading of record labels and
  datatype constructors and semi-explicit first-class polymorphism"), and then:
  > "we believe omnidirectionality is the missing piece to unlock modular implicits [White, Bour and
  > Yallop 2014]—an approach to generalized overloading and a long-anticipated feature within the OCaml
  > community." (§7, on paying off the complexity)

  Its author-contributions note puts the connection in the paper's prehistory:
  > "Didier Rémy started working on suspended constraints in Winter 2024–2025, coming from questions of
  > principal type inference in the presence of modular implicits, in collaboration with Samuel Vivien."
  > (author contributions)

  So: **implicits principality is named future work, not covered work.** The survey's existing row for
  this paper stands unchanged; this is the citation that links the two lines, and it makes the
  omnidirectional recipe the named candidate answer to the principality wall (see the ledger's
  type-additions finding, item 4).

### Optics — the lens encodings, and what each demands [new, this pass]

- **van Laarhoven 2009**, *CPS based functional references*.
  https://www.twanvl.nl/blog/haskell/cps-functional-references (post + comment thread read 2026-11-22;
  the post's own typos kept)
  The type, verbatim:
  > "type RefF a b = forall f. Functor f => (b -> f b) -> (a -> f a)"

  > "With different functors you get different behaviors. With the constant functor we can get the field
  > pointed to: … While the identity functor allows a function us to modify the field"

  What it replaced — and note the *stated* reason, which is elegance, not a composition failure:
  > "Previous representations relied on a record that contained the get and set or the get an modify
  > functions. But there is a much nicer looking representation possible using Functors." (sic "get an
  > modify")

  Composition, which is the point of the encoding:
  > "compose :: RefF b c -> RefF a b -> RefF a c"
  > "compose r s = s . r"

  > "One of the things that I like about the cps/functor based representation is that composition is
  > quite beautiful and symmetric"

  The author's own later preference, in the same thread — the practical monomorphic pair:
  > "I also don't think these Functor based references are the best choice in practice. Something like
  > `newtype Ref a b = Ref (a -> (b, a -> b))` would have less overhead." (author comment)

- **Kmett, `lens`** — `Control.Lens.Type`, Hackage haddock (read 2026-11-22).
  https://hackage.haskell.org/package/lens/docs/Control-Lens-Type.html
  > "type Lens s t a b = forall (f :: Type -> Type). Functor f => (a -> f b) -> s -> f t"

  > "type Lens' s a = Lens s s a a"

  i.e. van Laarhoven's encoding generalised to a **four-parameter, type-changing** lens with a
  monomorphic synonym. The quantifier is over a **kind-annotated** variable (`f :: Type -> Type`): the
  higher-kinded requirement is visible in the type itself, not an implementation detail.

- **Pickering, Gibbons & Wu**, *Profunctor Optics: Modular Data Accessors* (arXiv 1703.10857, full
  text read 2026-11-22). https://arxiv.org/abs/1703.10857
  The **original** lens presentation, and it is monomorphic:
  > "In the original presentation, a lens onto a component of type A within a larger data structure of
  > type S consists of a function `view :: S → A` that extracts the component from its context, and a
  > function `update :: A × S → S` that takes a new component of type A and an old data structure of
  > type S and yields a new data structure with the component updated." (§1)

  The composition claim, in the paper's own hedged words — this is the closest primary statement to
  "get/set records do not compose", and it is weaker than that:
  > "Individual data accessors for simple data structures are easy to write, for example as pairs of
  > 'getter' and 'setter' methods. However, it is not obvious how to combine data accessors, in such a
  > way that data accessors for a compound data structure are composed out of smaller data accessors
  > for the parts of that structure." (abstract)

  > "concrete representations of optics do not support composition well. Things are, happily, much
  > better with the profunctor representation." (§5)

  What the profunctor form buys, and the concrete-vs-profunctor pair of types:
  > "lenses become easily combinable with lenses, and lenses become combinable at all with prisms—hence
  > modular data accessors. Moreover, the profunctor representation reveals a lattice structure among
  > varieties of optics—structure that remains hidden with the concrete representations." (§1)

  > "`data Lens a b s t = Lens {view :: s → a, update :: b × s → t}`" (§1) — the record form, with
  > **four** parameters, so type-changing update is available even here

  > "`type LensP a b s t = ∀p . Cartesian p ⇒ Optic p a b s t`" (§4.2)

  and the feature list the encoding demands:
  > "The language features required are higher-order functions ('lambdas' or 'closures'), parametrized
  > types ('generics' or 'abstract types') of higher kind, and some mechanism for separating interfaces
  > from implementations ('abstract classes' or 'modules')." (abstract)

**[I] The "records do not compose" claim, corrected against the primaries.** The brief for this pass
assumed a known result that naive polymorphic get/set records do not compose, quotable from primary
text. No retrieved primary says that, and one retrieved primary says something that cuts against it:
concrete lenses are themselves cartesian profunctors (§4.2 of Pickering et al.), i.e. they *do* compose.
What the primaries actually support is narrower and still sufficient: (a) the **original** presentation
is monomorphic (`view :: S → A`, `update :: A × S → S`); (b) concrete representations "do not support
composition **well**", and the modularity gain of the profunctor form is composition **across optic
varieties**; (c) van Laarhoven replaced the get/set record for elegance, not because it fails to compose.
A monomorphic `{view, update}` record composes by ordinary function composition — which is precisely the
tier Osier runs today (measured, `/tmp/lens-simple.elm`). The real limitation of the record form is
therefore **type-changing update across an intermediate type** and **reuse of one definition at several
instantiations**, both of which need the quantifier. That — not "composition" alone — is what justifies
the rank-2 + HKT + class trio for *proper* lenses, and the survey should say it that way.

### The multi-stage line — execution models, splice typing, the three traps [new, this pass]

Retrieved and read in full 2026-11-23. Two extraction notes that apply throughout: Taha's PEPM'97
PDF has **no usable text layer** (Type-3 fonts; every extractor returns glyph noise), so the MetaML
quotes come from the PostScript of the same paper (`pepm97.ps`, ghostscript → PDF → `pdftotext
-layout`) with the `fi`/`ffi` ligatures restored (`rst`→`first`, `sucient`→`sufficient`,
`ecient`→`efficient`); and the MetaOCaml PDFs carry `fi`/`fl` ligatures that extraction silently
drops (`classifiers`, `file`, `verifies`, `Definition`), restored here the same way. Hyphenated
line-breaks are joined; no wording invented.

**URLs — every artifact below was fetched 2026-11-23 (HTTP 200) and its text extracted from the
artifact itself.** Retrieval reality: `cs.rice.edu/~taha/*` answers **403 to this container on every
path, including the homepage** (and through a text-extraction proxy), so the three Rice-hosted papers
come from Wayback snapshots; `pdftotext` was **not installed** and was added with `pacman -Sy poppler`
(plus `ghostscript` for the PostScript), and `pypdf` 7.1.1 was the fallback extractor.

- MetaML, PEPM'97 — `https://www.cs.rice.edu/~taha/publications/conference/pepm97.ps` via
  `http://web.archive.org/web/20060830074133id_/…` (the sibling `pepm97.pdf` has no text layer).
- Environment classifiers, POPL'03 — `http://web.archive.org/web/20170829204159id_/http://www.cs.rice.edu/~taha/publications/conference/popl03.pdf`
- MetaOCaml implementation, GPCE'03 — `http://web.archive.org/web/20060630182750id_/http://www.cs.rice.edu/%7Etaha/publications/conference/gpce03b.pdf`
- BER MetaOCaml, FLOPS'14 — `https://okmij.org/ftp/meta-programming/ber-design.pdf`
- *MetaOCaml: ten years later*, SCP 250 (2026) 103397 — `https://okmij.org/ftp/meta-programming/design-10.pdf`
- Kiselyov's MetaOCaml page (BER notes, "ten years later" blurb) — `https://okmij.org/ftp/ML/MetaOCaml.html`
- `ppx_stage` — `https://raw.githubusercontent.com/stedolan/ppx_stage/master/README.md`
- Template Haskell, Haskell Workshop 2002 — `https://www.microsoft.com/en-us/research/wp-content/uploads/2016/02/meta-haskell.pdf`
- Typed TH — `https://downloads.haskell.org/ghc/latest/docs/users_guide/exts/template_haskell.html`
- Racket / MzScheme phases, ICFP'02 — `https://www.cs.utah.edu/plt/publications/macromod.pdf`
- Scala 3 staging — `https://docs.scala-lang.org/scala3/reference/metaprogramming/staging.html` and
  `…/macros.html` (its "Safety / Cross-Stage Safety" section)
- Partial evaluation / Futamura — `http://web.archive.org/web/20240105215100id_/http://itu.dk/people/sestoft/pebook/jonesgomardsestoft.pdf`
  (424pp; the live `itu.dk/people/sestoft/pebook/` path now 404s)

#### (a) Stage-1 execution models, and the determinism obligation each one carries

Six systems, and their execution models are not interchangeable.

- **MetaML — a calculus, no execution model prescribed.** The abstract states the typing discipline
  and the one semantic novelty:
  > "We give a static semantics in which type checking is done once and for all before the first
  > stage, and a dynamic semantics which introduces a new concept of cross-stage persistence, which
  > requires that variables available in any stage are also available in all future stages."

  and on what staging *is*:
  > "We illustrate that staging is a manual form of binding time analysis."

  **[M]**. The paper states **no determinism obligation at all** on whatever a stage emits — `run`
  is a rule with a free-variable side condition, and the semantics is "broken into two sets of rules,
  reduction and rebuilding" [M].

- **MetaOCaml — runtime code generation, compile-and-link-back.** The MetaOCaml line never runs a
  stage at build time; it *compiles at run time*:
  > "The run on the last line invokes the compiler on the generated code fragment, and incorporates
  > the result of compilation into the runtime system." (Taha & Nielsen POPL'03, §1.1) [M]

  > "The generated code can be printed, stored in a file – or compiled and linked-back to the running
  > program, thus implementing run-time code optimization." (BER, §1) [M]

  and the same code may leave the process entirely:
  > "Since the generated code is ordinary OCaml, it can be compiled with ordinary OCaml compilers,
  > even ocamlopt, and later linked into various ordinary OCaml applications." (BER, §2) [M]

  Crucially, the *operational semantics itself* leaves the names open:
  > "We have chosen to use a "weak gensym" instead of one where a name-state is threaded through the
  > semantics. Our semantics of gensym picks a name non-deterministically. It is weak in the sense
  > that it does not restrict the set of names that can be picked as much as the name-state gensym
  > would. It is nevertheless sufficient to prove the correctness result presented here." (GPCE'03, §3)
  > [M]

  i.e. the correctness theorem holds for **any** choice of fresh names — textual determinism of the
  emitted program is outside the semantics, by construction.

  BER's `Runcode` is the runtime-compile door; `-fno-code`-style build-time execution is not in this
  line at all [I, on M].

- **Scala 3 — the compile-time stage runs by *interpretation*.** This is the model closest to "run
  stage 1 during the build", and the doc is explicit about its price:
  > "Providing an interpreter for the full language is quite difficult, and it is even more difficult
  > to make that interpreter run efficiently. So we currently impose the following restrictions on
  > the use of splices." [M]

  The restrictions are then listed as three syntactic conditions (a top-level splice must appear in
  an `inline` method; the splice must call a previously compiled method; "Splices inside splices (but
  no intervening quotes) are not allowed" [M]). `run` — the *runtime* door — "provides a `Quotes`"
  but requires a `Compiler` in scope [M], i.e. codegen at run time, not at build time.

- **Template Haskell — compile-time evaluation by the compiler itself**, with the level/stage split
  stated as two different things:
  > "Levels are a concept the typechecker uses to ensure that code is well-staged - that is, the
  > compiler can execute compile-time operations before runtime operations. Stages are the actual
  > moments when code is compiled and executed. Levels are a semantic concept used by the
  > typechecker, whilst stages are operational, a property of evaluation." [M — GHC user's guide]

  and the build consequence:
  > "The compiler may need to compile code differently depending on the stage. For example, if you
  > are using -fno-code, no code is needed for the R stage but code generation will be needed for the
  > C stage." [M]

- **Racket / MzScheme — the only primary that states determinism as a *requirement*.** Flatt derives
  it from the tooling problem (a tool must parse code without executing it):
  > "The phases may be interleaved for interactive evaluation, but compiling new code must not affect
  > the execution of previously compiled code. Similarly, the amount of interleaving should not
  > matter: code should execute the same if it is compiled all in advance, if it is compiled with
  > interleaved execution, or if half the code is compiled today and the rest is compiled on a
  > different machine tomorrow." [M]

  Note what it is and is not: **semantic** invariance under interleaving, not textual identity of
  emitted code. No primary in this line states a byte-identity obligation [M — searched, §5 item 13].

- **Partial evaluation — correctness is an equation on meanings.** The Futamura setup proves
  compilation-as-specialization *semantically* and says nothing about the artifact:
  > "Compiling by partial evaluation always yields correct target programs, verified as follows:" [M]

  > "These equations state nothing about the quality of the target program, but in practice it can be
  > quite good." [M]

  The self-application requirement is stated as a side condition, and it is the one that bears on a
  self-hosted compiler:
  > "Remark. This way of doing compiler generation requires that mix be written in its own input
  > language, e.g. that S = L." [M]

**[I] What this means for Osier's shape.** Osier's intended shape — compile and run stage 1
**natively during the build**, with **byte-identity gates on emit** — is none of the models above:
MetaML has no execution model, MetaOCaml and Scala's `run` compile at *run* time, Scala's
build-time door interprets, TH evaluates inside the compiler. The corpus also supplies the reason a
byte-identity gate is not free, and it is stronger than a naming convention: the MetaOCaml semantics
**deliberately** picks fresh names non-deterministically and proves correctness for any choice
(§(a) above), and the two implementations that print what they generate both name future-stage
binders with a **counter**, so the text depends on how many names the generator had already allocated
— BER prints `x_4`, `t_7`, `sum_2`, `sum_3`; `ppx_stage` prints `x''1` [M, their own examples]. A
byte-identity gate is therefore a constraint on the **gensym discipline** (deterministic,
content-derived names), and no primary in this line imposes or even discusses one. That is a real
delta for Osier, but it must be written as *an obligation Osier takes on*, never as a property staging
systems have.

#### (b) The minimal typing discipline for safe splices — and the corpus's answer to "no new type-system nodes"

Four disciplines, in increasing distance from the typechecker.

1. **Environment classifiers — a new node, and its authors' own argument against the datatype
   encoding.** `('c, t) code` carries a classifier naming the origin environment; `run` needs a
   generalizable one.
   > "Classification is less restrictive than the previously proposed notions of closedness, and allows
   > for both a more expressive typing of the "run" construct and for a unifying account of typed
   > multi-stage programming." (abstract) [M]

   > "The proposed approach to typing requires making cross-stage persistence (CSP) explicit in the
   > language." (abstract) [M]

   > "Code is open if fully evaluated runtime value of this type can contain free variables. Code is
   > closed otherwise." (§1) [M]

   The sentence Osier's *"`Code a` as a parameterized ADT"* proposal has to answer is in the same
   paper's §1.3, and it is an argument **against** the ADT encoding:
   > "For example, representing future stage computations by strings or even datatypes does not provide
   > the programmer with any help in avoiding the inadvertent construction of syntactically incorrect
   > or ill-typed programs. … More importantly, it does not provide any immediate support for avoiding
   > inadvertent variable capture problems, unless we also have access to FreshML types [55, 43], which
   > have not yet been studied in the dependent type setting." [M]

2. **Classifiers were retired — the strongest negative datum in this line.**
   > "The current BER MetaOCaml is a complete re-implementation of the original MetaOCaml by Taha,
   > Calcagno and collaborators. Besides the new organization, new algorithms, new code, BER MetaOCaml
   > adds a scope extrusion check superseding environment classifiers." [M]

   and the reason, in Kiselyov's own account of the change:
   > "Previous versions of MetaOCaml used type system, so-called environment classifiers, to prevent
   > some, rarely occurring, attempts to run open code. Alas, the other attempts went undetected and
   > ill-scoped code was generated. Not any more." [M — MetaOCaml page, BER notes]

   > "absence of environment classifiers: The scope extrusion check has made it possible to retire
   > environment classifiers while still preserving the static guarantee: if the generator finishes
   > successfully, the generated code is well-typed and well-scoped." [M — ibid.]

   So the classifier discipline is *not* a live answer: it was a type-level approximation to a
   property that the 2014 implementation decided to check **dynamically**. [I]

3. **`ppx_stage` — the ADT with the host typechecker, and no compiler change.** This is the exact
   shape the brief asks about, and its mechanism is the **pair**:
   > "First, all `[%code ...]` and `[%e ...]` blocks are statically typed: a value of type `'a code` is
   > the source code of a program producing `'a`, and if the original program passes the OCaml
   > typechecker, then it cannot generate ill-typed code. Instead of modifying the typechecker, this is
   > accomplished by translating each `[%code ...]` block into a pair of expressions: the first is the
   > body (the `...`), unmodified except for `[%e ...]` escapes, and the second is code that produces a
   > syntax tree for the body given syntax trees for the escapes. This translation is untyped, but by
   > ensuring both half of the pair represent the same code, we know that if the first passes the OCaml
   > typechecker then the second generates type-correct code." (sic "both half") [M]

   > "`ppx_stage` doesn't need a special compiler switch - it's compatible with any recent version of
   > OCaml." [M]

   Note precisely *how* the POPL'03 objection is answered: not by making the ADT typed, but by
   keeping a **second, ordinary-OCaml half** of every quotation so that the host typechecker still
   sees a real expression. The ADT alone is still, by Taha & Nielsen's argument, unhelpful. [I]

4. **Scala 3 and typed TH — a parameterized code type plus a *level* rule, no new node.** Scala's
   `Expr[T]`, TH's `Code Q a`; the discipline is arithmetic on the surrounding quotes/splices:
   > "We define the staging level of some code as the number of quotes minus the number of splices
   > surrounding said code. Local variables must be defined and used in the same staging level." [M]

   > "A top-level typed expression splice can occur in place of an expression; the spliced expression
   > must have type Code Q a" [M — GHC user's guide]

   Scala 3 states the two rules as a summary, and adds an erasure-driven obligation that no other
   system in this line has:
   > "Local variables can be used only at the same staging level as their definition" / "Global
   > variables can be used at any staging level" [M]

   > "As Scala uses type erasure, generic types will be erased at run-time and hence in any following
   > stage. To ensure any quoted expression that refers to a generic type T does not lose the
   > information it needs, we require a given Type[T] in scope." [M]

**CSP rules, side by side [M].** The corpus agrees on the *shape* of the CSP rule and disagrees on
its generosity:

| System | Globals | Locals |
|---|---|---|
| MetaML | usable at any future stage (the CSP rule) | usable at any future stage — "the programmer can use a variable bound in any stage in an expression executed in any future stage" [M] |
| MetaOCaml (2026) | "Globally-bound CSPs are hence named references into the libraries available at the present stage and assumed available at a future stage: the 'common knowledge' so to speak" [M] | "have to be incorporated into the generated code – 'by value', so to speak", via `lift_t` [M] |
| Template Haskell | "An imported identifier can be used at an earlier level (i.e. in a splice)" — gated by `ImplicitStagePersistence` [M] | via `Lift` serialisation, inserted automatically on a level error [M] |
| Scala 3 | "Global variables can be used at any staging level" [M] | **refused**: "we cannot support cross-stage persistence of local variables" [M] |
| `ppx_stage` | n/a (no stage-crossing globals; a staged module must be exported) | **explicit lifting only**: "`ppx_stage` does not automatically let `'a` be turned into `'a code`" [M] |

#### (c) The three traps — let-insertion, fresh names, CSP of closures

- **Let-insertion: why it exists.** Sharing, and not duplicating code:
  > "let-insertion (particularly, `genlet`) is useful for effecting sharing and avoiding code
  > duplication. The importance of let-insertion has been recognized early on in partial evaluation
  > [27, Section 5.5.4]." [M]

  **What it costs** — the binding floats, so its scope is not the generator's scope:
  > "Since .⟨ref 0⟩. has no free variables, its binding to `sum_2` happens at the very top, outside the
  > function. All invocations of the function share (and accumulate to) the same sum, which is probably
  > not intended." [M]

  hence an explicit delimitation (`with_locus`) whose guarantee is one-sided — it bounds the float
  *upward* only: "with_locus specifies the upper bound for a let-insertion: genlet with that locus
  shall not float above the corresponding with_locus point" [M]. And in BER's own words the operation
  is dangerous: "The operation `genlet` is powerful but dangerous" [M].

- **Fresh names / hygiene.** Two mechanisms, and one of them is a *dynamic* check because a static
  one was not enough. BER:
  > "Definition At any point during the evaluation, an occurrence of open-code value with a free
  > variable whose name is not dynamically bound is called scope extrusion." [M]

  with the implementation note that "Each code value carries the list (heap actually, for ease of
  merging) of its free variables. Every code-generating combinator verifies that every free variable of
  the argument code value is currently dynamically bound." [M] — a *runtime* cost, linear in the
  number of free variables [M]. Scala 3 takes the other route, hygiene by representation:
  > "All identifier names are interpreted as symbolic references to the corresponding variable in the
  > context of the quote. Therefore, while evaluating the quote, it is not possible to accidentally
  > rebind a reference to a new variable with the same textual name." [M]

  `ppx_stage` renames when it must, and says so: "under certain circumstances, `ppx_stage` may need to
  rename variables to prevent undesired shadowing", giving `fun x  -> let x''1 = x  in fun x  -> x''1`
  for the classic `const`-capture example [M]. Template Haskell's answer is the plain gensym, with the
  paper's own admission that "we need some way to generate fresh names" [M].

- **CSP of closures.** This is where the 2026 primary is sharpest, and its answer is a *split*, not a
  rule:
  > "For example, if by code we mean source code, then how exactly one converts an opaque closure to
  > the source code that evaluates to the same (intentionally equal or only extensional equal?)
  > closure." [M]

  and for reference cells / channels: "It would be bizarre if running `mutcode` tried to resurrect the
  generator process." [M]. The resolution is online vs offline code generation — a value may be lifted
  only when the generated code runs in the generator's world [M]. GHC's version of the same
  assumption is stated as a cost:
  > "The cross-stage persistence rules admitted by a language arise from assumptions made about the
  > stage structure. For GHC, with ImplicitStagePersistence, it must be assumed that a module will be
  > available at all stages. This is a strong requirement." [M]

  Scala 3 buys portability by giving up local CSP outright, and says which way it paid:
  > "In the context of macros and cross-platform portability, that is, macros compiled on one machine
  > but potentially executed on another, we cannot support cross-stage persistence of local variables.
  > Therefore, local variables can only be accessed at precisely the same staging level in our
  > system." [M]

#### (d) Staging inside a self-hosted compiler, or staged bootstrapping — nothing found

**[M negative, 2026-11-23.]** Queried: OpenAlex searches for "staged compilation self-hosted compiler
bootstrapping" and "staged interpreter is a compiler"; the eleven primaries' own related-work and
future-work sections. The only self-application statement in the corpus is the PE book's
second-projection side condition ("requires that `mix` be written in its own input language, e.g.
that S = L" [M]), which is about a *specializer*, not a compiler that stages itself. No primary
describes a compiler that emits and then natively executes its own next stage under a determinism
gate. §5 item 12 records what a retrieval would have to settle.

### Label variables in rows — the first-class-label line, and what it costs [new, this pass]

Retrieved and read 2026-11-24. **Retrieval reality, stated because it bounds every claim
below.** Nine artefacts, each fetched from the artefact itself (HTTP 200) and its text
extracted locally (`pdftotext -layout`, `pypdf` 7.1.1 as the fallback). Two needed Wayback:
Gaster & Jones' technical report (CiteSeerX's PDF through
`web.archive.org/web/2015id_/…`, because the only live copy OpenAlex lists sits behind a
network block — `userpages.uni-koblenz.de` answers "Zugang verweigert" to this container),
and Leijen's first-class-labels report (MSR's `…/wp-content/uploads/2016/02/fclabels.pdf`
answers **403** to this container; the snapshot serves the same bytes). One extraction
note, as in the staging block: G&J's PDF drops the `fi`/`fl` ligatures (`rst`→`first`,
`exible`→`flexible`, `diculty`→`difficulty`, `eld`→`field`) and its symbol font mangles
`#`→`n`, `⇒`→`)`, `{…}`→`fj…jg`; restorations are marked in place and no wording is
invented. The `web` tool refused every op in this build (`cnc: bad_request: unknown op` —
`search` three times, `outline`, `read`), so retrieval ran through the sandbox's own
network; each locator below is the URL that was fetched.

**URLs.**

- Gaster & Jones, *A Polymorphic Type System for Extensible Records and Variants*,
  NOTTCS-TR-96-3, Nottingham, November 1996 —
  `http://web.archive.org/web/2015id_/http://citeseerx.ist.psu.edu/viewdoc/download?doi=10.1.1.21.6627&rep=rep1&type=pdf`
- Leijen, *First-class labels for extensible rows*, UU-CS-2004-051, Utrecht, 2004 —
  `http://web.archive.org/web/2020id_/https://www.microsoft.com/en-us/research/wp-content/uploads/2016/02/fclabels.pdf`
- Leijen, *Extensible records with scoped labels*, draft rev. 76, 23 July 2005 —
  `http://web.archive.org/web/2016id_/http://research.microsoft.com/en-us/um/people/daan/download/papers/scopedlabels.pdf`
- Leijen, *Koka: Programming with Row-polymorphic Effect Types*, arXiv 1406.2061 —
  `https://arxiv.org/pdf/1406.2061`
- GHC 9.14.1 User's Guide, §6.5.9 *HasField* —
  `https://downloads.haskell.org/ghc/latest/docs/users_guide/exts/hasfield.html`
- GHC 9.14.1 User's Guide, §6.4.16 *Type-Level Literals* —
  `https://downloads.haskell.org/ghc/latest/docs/users_guide/exts/type_literals.html`
- PureScript `Prim` and `Prim.Row`/`Prim.Symbol` (the compiler's builtin modules) —
  `https://pursuit.purescript.org/builtins/docs/Prim`, `…/Prim.Row`, `…/Prim.Symbol`
- Scala 3 `scala.ValueOf` API doc —
  `https://scala-lang.org/api/3.x/scala/ValueOf.html`
- TypeScript handbook, *Mapped Types* —
  `https://www.typescriptlang.org/docs/handbook/2/mapped-types.html`

#### (a) The theory has label variables, and each system pays a specific price for them

- **Gaster & Jones 1996** is the origin of the shape Osier cannot write, and its §6.2 is
  titled *First-class labels*. The mechanism is named exactly as the A7 question names it —
  **a new kind, plus a `Label` type indexed by it**:
  > "This requires an extension of the kind system in Section 3.1 with a new kind `lab`,
  > and also a new type constant `Label` of kind `lab → ∗`. Intuitively, each type of the
  > form `Label l` contains a unique label value. The `l` parameter is important because it
  > establishes a connection between types and label values; a nullary `Label` type would
  > not have provided any way for us to express the necessary typing constraints." (§6.2,
  > p. 10)

  and the predicate that comes with it, generalised from `lacks` to take a label
  *variable*:
  > "we need to generalize the lacks predicate from Section 3.3 to a two place relation
  > `r # l` which takes both a row `r` and a label `l` of kind `lab`." (§6.2, p. 10)

  Selection then has the label variable *inside the row*, with the predicate as a premise
  (symbol-font mangling restored, §6.2 p. 10):
  > "(·`l`) :: (`r # l`) ⇒ `Rec {l : τ | r}` → `Label l` → `τ`"

  **The cost, in their own words, is unification** — and it is a *restriction*, not a
  repair:
  > "One technical difficulty that we face with this approach is in extending the treatment
  > of unification to deal with uses of the `from` and `to` constructs. This turns out to be
  > straightforward, except for potential complications caused by the presence of empty
  > rows. … More precisely, to obtain most general unifiers for `from` and `to` constructs,
  > we need to restrict ourselves to work with non-empty rows." (§6.2, p. 10)

  and they claim the priority explicitly:
  > "To our knowledge, this is the first work — in either implicitly or explicitly typed
  > record and variant calculi — to consider a type system in which labels can be treated
  > as first-class values." (§6.2, p. 10)

- **Leijen 2004** is the paper that says G&J's extension does not infer, and it is the
  sharpest statement in the corpus of *why plain unification is not enough*:
  > "This paper describes a type system for extensible records and variants with first-class
  > labels; labels are polymorphic and can be passed as arguments." (abstract, p. 1)

  > "One of the earliest works on first-class labels was done by Gaster and Jones [5, 4]. …
  > Unfortunately, as we show later in this article, type inference for their proposed
  > extension is incomplete." (§1, p. 1)

  The failing program is one line long, and it is the same *lookup two different labels*
  shape any row-indexed environment needs:
  > "First class labels seem an innocent extension at first. Indeed the thesis of Gaster [4]
  > describes first-class labels as a straightforward extension of extensible records.
  > However, first-class labels require a new predicate to enjoy completeness of type
  > inference. For example, the following program is not typeable in a naïve extension:
  > `f r l m = r.l + r.m`" (§3.2, p. 4)

  The reason is principality, and it is the sentence to quote in any Osier argument:
  > "As we show later, there is not always a unique unifier between rows in the presence of
  > polymorphic labels, and row equality predicates can be viewed as a delayed
  > unification." (§3.2, p. 4)

  > "As is apparent from the row unification rule, `has` constraints alone lose information;
  > namely `r ∼ (s − l)`." (§3.2, p. 4)

  What it takes instead: the **row language moves into the predicate language** —
  > "we introduce row equality predicates to express required type constraints in the
  > presence of polymorphic labels, and we move the language of rows into the predicate
  > language to ensure completeness of type inference." (§1, p. 1)

  and the surface question — *how does the reader tell a label variable from a literal
  label?* — is answered by a **usage-based constantification** rule, with its cost admitted:
  > "an identifier that is only used in label positions, is regarded as a constant label. An
  > identifier is in a label position when it is used as a label in a row or as a selector."
  > (§3.1, p. 4)

  > "The weakness of constantification is that it is possible to invalidate code by adding a
  > binding with an identifier that previously only occurred in label positions." (§3.1,
  > p. 4)

  A label variable in a row, in their syntax (`Lab l` is the singleton label type):
  > "`f :: ∀l. ((|i :: Int|)\l) ⇒ Lab l → {l :: Int, i :: Int}`" (§3.1, p. 4)

- **Leijen 2005, scoped labels** — the system Osier's `Type/*` implements — is
  **label-monomorphic by construction**, and the paper says so in the one place that
  matters, the unification algorithm:
  > "Figure 3 gives the algorithm for rewriting rows where the expression `r ≃ (|l :: τ |
  > s|) : θ` asserts that `r` can be rewritten to the form `(|l :: τ | s|)` under
  > substitution θ. Note that `r` and `l` are input parameters while `τ`, `s`, and `θ` are
  > synthesized." (§7.1, p. 6)

  That is exactly `Type/Unify.elm`'s `rewrite : … -> Row -> String -> …` [M]: the label is
  a **String input**, so there is no label term to unify. Theorem 2 (completeness) is
  proved *for that algorithm*; label variables are outside its scope, which is why the
  paper can be simultaneously the right primary for Osier's rows and silent on A7.

- **Koka (Leijen 2014)** explains which of the two classic row ambiguities duplicate
  labels *do* discharge — and, by omission, which they do not:
  > "Enabling duplicate labels fits our approach well: first of all, it enables principal
  > unification without needing extra constraints" (§2.4, p. 4)

  > "during unification we may end up with constraints of the form `⟨exn | µ⟩ ∼ ⟨exn⟩`.
  > With regular row-polymorphism which are sets of labels, such constraint can have
  > multiple solutions, namely `µ = ⟨⟩` or `µ = ⟨exn⟩`. This was first observed by Wand
  > [43] in the context of records." (§2.4, p. 4)

  Read precisely: the constraint whose solutions are enumerated is on the **tail** `µ`,
  not on a label. Scoped labels (which Osier has [M: `Type/Representation.elm:96-99`])
  therefore make the *tail* choice principal, and do **not** touch the label choice.

#### (b) The industrial systems: label variables exist, and every one of them resolves by a solver, not by unification

- **GHC** — `HasField` with a `Symbol`-kinded label *variable* is real, and its doc states
  the mechanism and the limitation in consecutive sections:
  > "`class HasField (x :: k) r a | x r -> a where getField :: r -> a`" (§6.5.9)

  > "`HasField` is a magic built-in typeclass (similar to `Coercible`, for example). It is
  > given special treatment by the constraint solver" (§6.5.9)

  > "If the constraint solver encounters a constraint `HasField x r a` where `r` is a
  > concrete datatype with a field `x` in scope, it will automatically solve the constraint
  > using the field selector as the dictionary, unifying `a` with the type of the field if
  > necessary." (§6.5.9.1)

  And the door that is **closed** — the one A7 would have to open:
  > "`HasField x (T ...) _` if `x` is a variable and `T` has any fields at all (but this
  > instance is permitted if `T` has no fields)" — listed among the user-defined instances
  > that are *prohibited* (§6.5.9.2)

  i.e. "for all labels `x`" over a record that has fields cannot be written by a user; it
  is only reachable by enumerating instances or by the built-in solver. The type-level
  literal section shows the same shape without the class sugar, and states the discharge
  condition:
  > "`data Label (l :: Symbol) = Get`" / "`class Has a l b | a l -> b where from :: a ->
  > Label l -> b`" (§6.4.16)

  > "GHC discharges the constraint as soon as it knows what concrete type-level literal is
  > being used in the program." (§6.4.16.1)

- **PureScript** — the `Has l t rho` shape exists *verbatim* as a compiler-solved class:
  > "`class Cons (label :: Symbol) (a :: k) (tail :: Row k) (row :: Row k) | label a tail ->
  > row, label row -> a tail` — The `Cons` type class is a 4-way relation which asserts that
  > one row of types can be obtained from another by inserting a new label/type pair on the
  > left." (`Prim.Row`, §Cons)

  and the module's own header says what does the work:
  > "It contains automatically solved type classes for working with row types."
  > (`Prim.Row`, header)

  `Symbol` is a kind with literal types — "`data Symbol :: Type` — `Symbol` is the kind of
  type-level strings" (`Prim`, §Symbol) — and `Prim.Symbol`'s own `Cons` is "Compiler
  solved type class for either splitting up a symbol into its …" (`Prim.Symbol`, §Cons).

- **Scala 3** — the singleton-type answer to "no singleton type to tie a carried label to
  `l`", and it is an *implicit argument*:
  > "`ValueOf[T]` provides the unique value of the type `T` where `T` is a type which has a
  > single inhabitant. Eligible types are singleton types of the form `stablePath.type`,
  > `Unit` and singleton types corresponding to value literals." (`scala.ValueOf`)

  > "The compiler provides instances of `ValueOf[T]` for all eligible types." (`scala.ValueOf`)

  > "When a runtime value of the modulus is required in the implementation of `+` it is
  > provided at the call site via the implicit argument `m` of type `ValueOf[M]`."
  > (`scala.ValueOf`)

- **TypeScript** — the most-used key-variable system in practice, and it is *iteration over
  the keys of a known type*, not a label-typed parameter:
  > "Mapped types build on the syntax for index signatures, which are used to declare the
  > types of properties which have not been declared ahead of time" (§Mapped Types)

  > "In TypeScript 4.1 and onwards, you can re-map keys in mapped types with an `as` clause
  > in a mapped type" (§Key Remapping via `as`)

  > "`type MappedTypeWithNewProperties<Type> = { [Properties in keyof Type as NewKeyType]:
  > Type[Properties] }`" (§Key Remapping via `as`)

  `Properties` is bound by the mapped type over `keyof Type`; it cannot be a standalone
  parameter that unifies with a key.

#### (c) The empty cell [M — established by the nine reads above plus the searches below]

**No retrieved primary has a label variable resolved by plain unification against a
concrete row.** Every system that lets a label be a variable resolves it by one of three
other means, and each names the price:

| System | label variable | resolved by | stated price |
|---|---|---|---|
| Gaster & Jones 1996 | yes, kind `lab` + `Label l` | `#` (lacks) predicate + entailment | unification "restrict[ed] … to work with non-empty rows" |
| Leijen 2004 | yes, `Lab l` | row-equality predicates = "delayed unification" + improvement | "there is not always a unique unifier"; inference exponential in the worst case |
| Leijen 2005 (Osier's rows) | **no** — `l` is an input parameter of `rewrite` | — | — |
| GHC `HasField` | yes, `x :: Symbol` | built-in constraint solver; user instances with `x` a variable over a fielded type are *prohibited* | one instance per field otherwise |
| PureScript `Prim.Row.Cons` | yes, `label :: Symbol` | compiler-solved class | — |
| Scala 3 `ValueOf[M]` | yes | implicit/given instance | an implicit parameter |
| TypeScript mapped types | key variable | iteration over `keyof T` | no standalone label parameter |

The searches that established the negative: OpenAlex for "first-class labels extensible
rows" / "polymorphic label" / "label polymorphism" (returned Leijen 2004, Sulzmann's HM(X)
`REC_l`, Shields & Meijer's λtir — the first is read above, the other two are *described
only by Leijen 2004* and are **not** cited as read); the nine primaries' own related-work
sections; and the GHC/PureScript/Scala/TypeScript user documentation for a label-kinded
variable. **The one cell that is empty in every primary is the one Osier would occupy if it
implemented a label kind with no predicate layer**: a label variable that unifies with a
label literal by ordinary first-order unification, with no solver, no instance, no
predicate, and no ambiguity. G&J are the closest, and they had to add `#` and restrict
unification; Leijen 2004 is the proof that the naive version does not infer.

**Do not claim.**

- **"Label variables are new / no one has done this."** Gaster & Jones 1996 §6.2 is
  explicitly first-class labels with a `lab` kind, and they say so: "this is the first
  work … to consider a type system in which labels can be treated as first-class
  values" [M]. Osier's claim can only ever be about *its* combination (rows-as-scoped-labels
  + GADT refinement + no class layer), never about label variables.
- **"A label kind plus plain unification is enough."** Not for a label variable *in a row*.
  Leijen 2004's `f r l m = r.l + r.m` "is not typeable in a naïve extension" and "there is
  not always a unique unifier between rows in the presence of polymorphic labels" [M]. Any
  Osier proposal that puts `l` in field position must say which of the two it does: restrict
  (G&J's non-empty-rows route, or a deterministic commit), or add a predicate layer.
- **"Scoped labels already solve the label problem."** They solve the **tail** ambiguity
  (`⟨exn | µ⟩ ∼ ⟨exn⟩`) [M, Koka §2.4]; the label-choice ambiguity is untouched by them
  (Koka's sentence is about `µ`, not about a label).
- **"GHC/PureScript do it with unification, so it is cheap."** Both do it with a *solver*:
  GHC's `HasField` is "given special treatment by the constraint solver" and the
  variable-label instance over a fielded type is **prohibited** [M]; PureScript's `Cons` is
  an "automatically solved type class" [M]. Copying the surface without the solver copies
  the syntax and not the mechanism.
- **"Osier's `Has l t rho` is a new idea."** It is G&J's selection type with the predicate
  dropped: `(·l) :: (r # l) ⇒ Rec {l : τ | r} → Label l → τ` [M]. The accurate sentence is
  that Osier *writes the GADT that the literature types with a predicate, and the checker
  refuses it* — a measurement about Osier, not a novelty claim about records.
- **"A7a gives label-polymorphic projection."** It gives label variables that can be
  *unified* (the witness is a GADT the checker unifies — the A3-split result, a ONE-FIELD
  result), not *projected through*: selection would need the label as a term (G&J's
  `Label l`), and the `type <name>+ .` prefix yields a rigid skolem, so `f : type l t rho.
  { l : t | rho } -> t; f r = r.l` must stay refused while `hget`-style witness selection
  stays green (label-variables.md §5.2, with the file:line chain; the review's F2).

### The synthesis line — the tool's own description [new, this pass, G10-s3]

The paper's §6.9 needs one citation and one honest comparison, so this subsection records exactly
what was retrieved and in what form. The canonical citable source for **Djinn** is the package
itself — there is no peer-reviewed paper by its author on the tool that this pass could find
[M-by-absence: two web searches for a Djinn paper/venue returned only citing works, never a Djinn
paper].

- **Djinn** — Lennart Augustsson, package `djinn` on Hackage, BSD-3-Clause, versions
  `2008.1.18` … `2025.2.21`, the current release uploaded 2025-02-21, source repo
  `github.com/augustss/djinn`. https://hackage.haskell.org/package/djinn (package page read
  2026-11-26; repo page read the same day). Synopsis, verbatim:
  > "Djinn uses an theorem prover for intuitionistic propositional logic to generate a Haskell
  > expression when given a type."
  What it *does not* state is as load-bearing as what it does: there is **no totality
  obligation** in the description, because the target is Haskell (a term of the right type is a
  Haskell term, and Haskell's is a partial language). [M for the synopsis and the metadata;
  INTERPRETATION for the totality sentence, which follows from the co-domain.]

- **GHC's valid hole fits** — Gissurarson, *Suggesting Valid Hole Fits for Typed-Holes in
  Haskell*, MSc thesis, Chalmers, 2018. **[SECOND-HAND — a search snippet only**: the thesis PDF
  did not convert in this environment (`mpg.is` and `research.chalmers.se` copies both came back
  as a fetch with no text), so nothing here is quoted from it; the one fact used is that it
  documents Djinn as a command-line tool that "generates Haskell code from a type", and that hole
  fits are *suggestions* shown to the programmer.]** Do not quote the thesis in the paper
  without a full-text read; the paper cites it only as the line's continuation, and the
  comparison it makes (§6.9) rests on Osier's own measured behaviour.

**The comparison the paper makes, its licence.** Djinn's contract ends where a proof ends; Osier's
synthesizer (`_`, §6.9) *commits* the term and re-infers it in the live unifier state, so its
failure is a named error listing the candidates tried — `cannot synthesize a term of type
HoleToodeep.L1 after depth 3 - candidates tried: MkL1/1` — never a bottom and never a loop. That
sentence is a claim about Osier's implementation, gated by `hole_toodeep`/`hole_never`, plus the
review's path-by-path termination check; it is **not** a claim that Djinn loops on these inputs
(unmeasured here, and the tool was not run).

---

## 3. The verdict on the headline claim

**Claim under test (row-gadt.md §1.1):** *"No published work puts a row variable under
branch-local GADT refinement."*

**VERDICT: SAFE, with one qualifier that §1.1 already (correctly) carries. [I]**

**How this pass checked.** Beyond re-verifying the lit/lit2 corpora, this pass: (a) retrieved the
five previously second-hand or unretrieved primary sources (Remy 1994, Wand 1989, Gaster & Jones
1996, Ohori 1995, Pottier & Régis-Gianas 2006, wobbly types 2006, Simonet & Pottier 2007,
Garrigue & Rémy 1999) and grep-measured each for rows-under-equations; (b) ran the brief's C-cell
query terms and variants ("GADT row polymorphism", "extensible records refinement GADT", "row
variable refinement", "polymorphic variants GADTs", "records GADT refinement", "structural
records type refinement", "extensible records type equality refinement", "record update row
variable rigid skolem", "presence polymorphism 2025", "row types GADTs combination"); (c)
checked every 2024-2026 hit that any search surfaced (omnidirectional inference, levels, Paszke &
Xie TyDe'23, Spanò 2024, Toohey POPL'26, haskellforall's Wand mechanization, osa1's presence
post, the two discuss.ocaml.org threads).

**What would break it, and why nothing found does:**

| Candidate | Why it does not break the claim |
|---|---|
| OCaml (objects/poly-variants + GADTs) | Combination exists; GADT equations cannot **narrow a poly-variant constraint** (octachron 2024, t/13718 — current); object rows must be kept "far away from GADT equations" (octachron, t/14042 — current); the 4.00-era stronger block (no type propagation in any poly-variant-containing match, #5724) was **lifted in 4.01** (Garrigue, rev 13221 — historical); the first implementation **restricted** the combination (Garrigue & Rémy 2012). Idiom, not discipline [M — corrected by G8] |
| CORELINKS | No equations on rows; presence is quantified, not assumed; the branch rule flips a presence flag on a **variant**, and the row variable R is never equated [M] |
| Flix restrictable variants | Refines the label-set index `s`; the record row index `r` is only extended, never equated; GADTs named as future work [M] |
| GHC HasField/record GADTs | Nominal records; class-triggered unification; no row variables [M] |
| Omnidirectional inference 2026 | Restores principality by reordering; nominal records `rcd T τ̄`; GADTs explicitly "would be interested in studying" [M] |
| Toohey et al POPL'26 (rows + type classes) | `All` / `ind` / `Split` / `Lift` constraints over polymorphic rows, dictionary-passing elaboration, Lean 4 mechanized — but **no equations on rows**: zero `GADT`/`refine`/`refinement`/`branch` occurrences in the full 38pp text [M — 2026-10-05] |
| **Chen & Erwig POPL'16** (choice types) | Branch refinement via choice types over GADT type-constructor parameters only; type grammar has no record/row/presence construct; "row" never occurs as a word, "record"/"field"/"label" never occur (grep-measured) [M — 2026-10-06] |
| Koka; Links [M]; Frank; Eff [SECOND-HAND] | Effect rows unified, never refined; no GADTs — [M] for Koka and Links (Links FMCO'06 retrieved and read 2026-10-07); Frank and Eff carried second-hand via the lit2 Links/CORELINKS context, not retrieved |
| PureScript (language) | Rows only: row-polymorphic records documented first-class [M]; GADTs unimplemented and first-party argued against (proposal #1448 closed; "commit to not adding GADTs", hdgarrood, t/707 2019 — quote verified in the §1 row); existentials open since 2018 (#3492, milestone Ideas); no GADT exists, so no branch can refine a row — the empty cell stands, and the map now carries the row [M this pass] |
| Castagna line (2016, 2025) | Subtyping/tallying; refinement declared "mostly orthogonal"; GADTs named as future work [M] |
| Wand/Gaster/Ohori/Remy | Rows only; no GADTs, no branch-local anything; several predate GADTs entirely [M] |
| HMF/HML; Garrigue & Rémy 1999 | Explicit polymorphism; HMF has no rows; G&R 1999 *protects* a row variable with a label-quantified polytype but has no equations [M] |
| **Modular implicits** (White/Bour/Yallop, 2014) | Checked this pass: instances are modules, candidates are matched by **OCaml signature matching**, and the search space is lexical; no row is refined, no equation is introduced at any branch [M — full text read 2026-11-22] |
| **1ML** (Rossberg ICFP'15) | Checked this pass: records *are* signatures, but 1ML has **no row polymorphism** — width subtyping plus a small/large universe — and the author names row polymorphism as future work; nothing is refined at a branch [M — §2 quote] |
| **Staging line** (MetaML, MetaOCaml/BER, `ppx_stage`, TH, Racket, Scala 3, PE — §1 block, §2) | Checked this pass: **zero** row-polymorphism mentions in all eleven primaries, and its one encounter with GADT refinement is a **prohibition**, not a discipline — "GADTs, which are unsound in the presence of staging. Therefore, MetaOCaml rejects GADTs within code templates" (Kiselyov, SCP 250 (2026) 103397, fn. 26); BER lists GADTs among the questions "for the staging theory" [M]. Nothing is refined at a branch, and no staging paper has a row in its type grammar |

**Staging-line grep measurement (2026-11-23, `handoff-lit-staging`) — the R×G discipline applied to
a line that is not R/G at all.** Case-insensitive occurrence counts on the retrieved full text;
`row` is counted as a **word** and then inspected, because a substring count would be inflated by
"arrow".

| Primary (text actually read) | `GADT` | refine / refinement | row-polymorphism / row variable / row type | "row" (word) |
|---|---|---|---|---|
| MetaML, PEPM'97 (`pepm97.ps` → text) | 0 | 0 | 0 | 3 — matrix row, matrix row, "In this row" |
| Environment classifiers, POPL'03 (extended abstract) | 0 | 0 | 0 | 0 |
| MetaOCaml implementation, GPCE'03 | 0 | 0 | 0 | 1 — "rows in the table" |
| BER MetaOCaml, FLOPS'14 | 1 — "poses questions for the staging theory … and GADTs" | 0 | 0 | 0 |
| MetaOCaml: ten years later, SCP 2026 | 5 — 4 as `GADTs` (fn. 26 prohibition + the future-work sentence), 1 inside the test filename `tgadt.ml` | 0 | 0 | 0 |
| `ppx_stage` README | 0 | 0 | 0 | 0 |
| Template Haskell, HW'02 | 0 | 0 | 0 | 0 |
| Typed TH, GHC user's guide | 0 | 0 | 0 | 0 |
| Racket / MzScheme phases, ICFP'02 | 0 | 0 | 0 | 0 |
| Scala 3 staging, reference 3.10.1 | 0 | 0 | 0 | 0 |
| PE / Futamura, Jones-Gomard-Sestoft 1993 (424pp) | 0 | 0 | 0 | 0 |

**Reading the table.** Two zeros are load-bearing and one is a *hit* that matters more than a zero.
(a) **Zero row-polymorphism mentions** across eleven primaries — one of them a 424-page book on
program generation: the staging line has never had a row in its type grammar, so no work above can
combine staging with branch-local row refinement. (b) **Zero refinement mentions**: nothing in this
line has a branch-local equation mechanism to combine with anything. (c) The GADT hits are the
opposite of an omission — MetaOCaml **rejects** GADTs inside code templates as unsound, and both BER
and the 2026 paper name GADTs as an unsolved theory problem. So the honest sentence is not "staging
has not considered GADTs" but **"the one system that met staging × GADT refinement legislated it
away"** — which is the same shape as OCaml's response to rows × GADTs (§2), one level stronger.

**The qualifier (already in §1.1, keep it):** the claim is about **published type systems with a
designed discipline**. OCaml ships the raw combination as an idiom whose boundary is discovered
empirically; the claim must never be worded "rows and GADTs have never been combined" (the
result node's own correction, and §9 already lists it). The safe wording, which §1.1 now
approaches and this pass confirms against the full landscape:

> No published type system refines a **row variable** by a **branch-local GADT equation**, and no
> published system therefore says which record operations remain typable when such an equation is
> active. The adjacent cells are occupied — presence *quantification* (Remy, CORELINKS,
> Castagna & Peyrot), presence *subtyping* (tallying), label-set *refinement* (Flix, on the
> variant side), class-triggered *nominal* record unification (GHC) — but the refinement-side
> answer for extensible records is absent, and the one system that met the interaction
> legislated around it.

**Negative results worth recording [M]:** (a) no paper titled or abstracted around "row
refinement under GADTs" was found by any query; (b) the Haskell row-polymorphism ecosystem
(CTRex, HList-based records, Thoralf) encodes rows as type-level lists + classes — library
encodings with no inference-discipline claims, not competitors; (c) the strongest *formal*
neighbour, Simonet & Pottier's HMG(X), is a parameterised framework whose instances in the paper
never instantiate X with a record/row theory — the parameterisation is exactly the door nobody
walked through [I].

---

## 4. The feature-pair contributions our paper makes against this map

**[I]** Reading the map as a referee will:

1. **The empty cell is real and load-bearing** (§3). The paper's first contribution is the
   *discipline* for that cell: scoped equation store + two-tier discharge
   (`row-gadt-calculus.md` §3-4), with measured evidence.
2. **Remy 1994 is the reference point for the trade, not a threat.** Our insertion rejection
   must be presented as: Remy's unrestricted `new` is the expressiveness maximum; Gaster & Jones
   dial it to strict; CORELINKS quantify it; we restrict it *conditionally* — only under an
   active branch equation — and give the first account of **why** (domain escape breaks
   refinement soundness). Three published positions on the same dial, none of them conditional
   on an equation [I, grounded M].
3. **Update is the positive result precisely because everyone else's update is not
   domain-preserving by construction.** Remy's is shadowing-extension (domain may grow), G&J's is
   restrict+extend under lacks, Links' is remove+extend. Ours is first-occurrence replace on
   scoped labels — domain-preserving *semantically*, which is what makes the discharge free.
   That contrast (§2 above) should be in the calculus doc's §7 positioning paragraph.
4. **The OCaml maintainer record is the strongest single piece of prior-art evidence**: the
   combination is "not well specified" (2024, current), "hard to understand behaviour" is the
   documented experience, and the recommended workaround restructures types to avoid refining
   any row. We do the opposite: we characterise the safe fragment. The discuss threads are the
   user-demand datapoints.
5. **Timing/novelty context**: omnidirectional inference (2026) shows the community treating
   GADT principality as *the* open inference problem and rebuilding constraint solving around
   it — with nominal records. Our paper lands in that conversation with the row-side answer.
6. **The rows+classes cell is now occupied — cite it, do not enter it.** Toohey et al POPL'26
   mechanizes exactly the rows + type-classes combination (dictionary passing, target `F⊗⊕ω`,
   Lean 4) and, by grep measurement on the full text, contains **no refinement anywhere**. Two
   consequences. (a) No claim of ours may ever be "rows + type classes" as such — that cell is
   taken, by a paper with our own method (Lean mechanization) and our own row theory's ancestor
   (Leijen's first-class labels). (b) The refinement *interaction* is thereby sharpened into the
   delta: the neighbour supplies the row-constraint machinery (`All`, `ind`, `Split`, a
   pluggable constraint solver over a **parameterised row theory**) and conspicuously stops at
   the branch. Positioning, should the class-over-rows extension ever be published: *resolution
   of constraints under branch-local row refinement* — and their parameterised row theory is the
   door to framing our discipline **as a row theory of theirs** rather than a rival calculus.
   [I, grounded M]

7. **The staging line is a third adjacent cell — and it is the one Osier would have to *enter*, not
   merely cite.** Three consequences, each grounded in §2. (a) If Osier ever stages, the discipline it
   must adopt is the one this line converged on — a **level rule** (quotes minus splices) plus a **CSP
   rule** plus a **fresh-name discipline** — and *not* environment classifiers, which were retired
   because they missed cases: "the other attempts went undetected and ill-scoped code was generated"
   [M]. (b) Osier's `Code a`-as-ADT plan has a direct primary objection to answer — Taha & Nielsen's
   "representing future stage computations by strings or even datatypes does not provide the programmer
   with any help in avoiding the inadvertent construction of syntactically incorrect or ill-typed
   programs" [M] — and the retrieved answer to it is `ppx_stage`'s **pair translation**, which keeps a
   host-typed half beside the syntactic half so the host typechecker still checks the real expression
   [M]. That, not the ADT alone, is the mechanism to copy. (c) The byte-identity gate is Osier's own
   invention: no primary imposes or discusses textual determinism of emitted code, and the printed
   outputs of BER and `ppx_stage` show why it is not free (counter-suffixed fresh names) [M/I]. State
   it as an obligation taken on, never as a property staging systems have.

---

## 5. UNRETRIEVED list

Per item: what it is, what was tried, and what it would settle.

1. **Remy 1994, the MIT Press TAOOP chapter as printed (pp 67-95).** — RESOLVED this pass via the
   UPenn MS-CIS-90-73 preprint (the RR-1431 content; same abstract, same systems Π/Π′/Π\*).
   Remaining doubt is editorial only (page numbers of the MIT Press printing for citation
   formatting); **no technical question remains open** — the unrestricted-extension question is
   answered [M]. If exact chapter pagination is needed for the bibliography, fetch the printed
   chapter via a library; settles nothing else.
2. **Chen & Erwig, *Principal type inference for GADTs* (POPL'16).** — RESOLVED this pass
   (2026-10-06): retrieved the **author's version** from Erwig's publications page
   (https://web.engr.oregonstate.edu/~erwig/papers/TypeInfForGADTs_POPL16b.pdf, found via
   `abstracts.html` on the same site). ACM DL remains CAPTCHA-blocked (not retried); arXiv /
   CiteSeerX / Semantic Scholar were not needed — the author page was the first route that
   worked. What it settled: choice types **cannot express a row refinement** — the type grammar
   is `τ ::= α | τ→τ | T τ` plus choices, with no record/row/presence construct; "record",
   "field", "label" never occur and "row" occurs only inside "arrow" (grep-measured). Entry
   added (§1 G-row, §2, §3 table); the [SECOND-HAND] markers are upgraded there. No residual
   doubt: the earlier snippets ("interact with other types …") were about choice-vs-union-type
   expressiveness in their §9 related work, not about rows.
3. **Simonet & Pottier's RR-5462 full version (2005)** — superseded by the TOPLAS version
   retrieved this pass; nothing further needed.
4. **A manual section documenting OCaml's objects/poly-variants+GADT restriction** — RESOLVED
   (2026-10-06, G8): **no manual section exists** (swept, see §2's resolution note), and the
   currency question is answered separately: the restriction is **two-tiered**. (a) The 4.00-era
   block on type propagation in any match containing a poly-variant pattern (#5724's 2012
   comment) was **lifted in 4.01** — Garrigue, same thread, 2013-01-29, rev 13221; official 4.01.0
   Changes entry quoted in §2. (b) The row-level limit is **current**: "GADT equations cannot
   narrow a polymorphic variant constraint" (octachron, t/13718, Jan 2024, verbatim re-verified
   this pass), objects invariant under GADT (t/14042, Feb 2024, verbatim re-verified), interaction
   "not well specified" (same post), still described as "not very well understood" Nov 2024
   (t/15604). Verdict for wording: cite octachron 2024 for the present, Garrigue & Rémy 2012 +
   #5724 only for the 4.00 history; the defensible sentence stays "restricted in its first
   implementation", but **#5724 must never again be cited for present-tense behaviour**. The
   paper's §1 and §7.4 cite it in the present tense — flagged to the orchestrator, paper NOT
   rewritten here (G8 STOP clause).
5. **octachron's discuss.ocaml.org t/14042 post body** — fetched in the earlier pass (quotes
   recorded in `handoff-rowgadt-result`); re-verified rendering 2026-10-06 (G8): both recorded
   quotes confirmed verbatim on the live page. Re-verify again before camera-ready
   (discuss.ocaml.org sometimes rate-limits). t/13718 likewise re-verified verbatim (G8).
6. **Frank (Lindley, Morris, Cheney JFP) full text** — treated second-hand via CORELINKS and
   Koka. What it would settle: whether Frank's effect rows interact with any equation mechanism
   (they don't, per the CORELINKS lineage's design; risk low). Not worth a retrieval pass unless
   the paper makes a claim about Frank specifically.
7. **A primary statement that a naive polymorphic get/set record *cannot* compose** — **NOT FOUND**
   (2026-11-22). Tried and read: van Laarhoven's post *and its full comment thread*, Kmett's
   `Control.Lens.Type` haddock, Pickering/Gibbons/Wu §1 and §5. The strongest retrieved statement is
   the hedged "concrete representations of optics do not support composition **well**", and the same
   paper shows concrete lenses *are* cartesian profunctors (i.e. they compose). What it would settle:
   whether the paper may write "records do not compose" (**it may not, on this evidence**) or must
   write "records compose monomorphically, and do not compose across optic varieties" — only the
   second is supported. §2 carries the corrected reading; the paper should adopt it verbatim in
   preference to the stronger claim.
8. **An authoritative status document for OCaml modular implicits** — **NOT FOUND** (2026-11-22).
   Tried: the paper's §6 (2014 prototype on 4.02.0); `github.com/ocamllabs/implicits` → HTTP 404;
   `opam.ocaml.org/packages/implicits/` → HTTP 404; `github.com/ocaml/RFCs` issue search `implicit`
   → 17 results, none about implicits [M — curl-measured this pass]. What it would settle: a dated
   first-party sentence that the proposal never landed. What stands in for it: the 2026
   omnidirectional paper's "a long-anticipated feature within the OCaml community" [M]. For a dated
   status claim, ask an OCaml maintainer or cite the 2026 paper — never infer a date.
9. **1ML, JFP 28 (2018) revised version** — not read; the ICFP'15 paper and its extended version were
   (both full text, 2026-11-22). What it would settle: whether the revision adds rows or softens the
   §5.2 future-work sentence the survey now quotes. Risk low — the sentence appears in both versions
   read here. Retrieve only if the paper cites 1ML's JFP version rather than ICFP'15.
10. **1ML Technical Appendix** (the pure-sealing / applicative-functor details the paper defers to,
   its reference [23]) — not retrieved. What it would settle: nothing about rows or optics; only
   whether the "sealing = existential introduction" reading survives the applicative extension.
   Risk low. Do not cite it without reading it.
11. **Taha & Nielsen, *Environment classifiers* (POPL'03) — the FULL paper, not the extended abstract.**
   Retrieved 2026-11-23 is the 6-page **extended abstract** (title page says so), which is what the
   Wayback snapshot of `cs.rice.edu/~taha/publications/conference/popl03.pdf` holds; Rice returns 403
   to this container on every path (measured), so the ACM DL version could not be reached. What it
   would settle: the full classifier **typing rules** and the HM integration the abstract promises
   ("As a first step toward introducing classifiers to the Hindley-Milner setting, we propose an
   approach to integrating the two, and prove type preservation in this setting" [M, abstract]). Not
   needed for the survey's claims — the retirement of classifiers is documented by BER, which is a
   later primary — but needed before quoting a *rule* rather than a *motivation*.
12. **Staging inside a self-hosted compiler / staged bootstrapping — NOT FOUND (2026-11-23).** Tried:
   OpenAlex searches for "staged compilation self-hosted compiler bootstrapping" and "staged
   interpreter is a compiler"; the eleven primaries' related-work and future-work sections. What it
   would settle: whether a compiler that emits and natively executes its own next stage exists as
   prior art — i.e. whether Osier's "stage 1 = the compiler running itself, natively, at build time"
   is a delta or an instance. **Do not claim novelty in that cell on this evidence**; the honest
   statement is "no work above does it". The nearest retrieved datum is the PE book's second-projection
   side condition ("requires that `mix` be written in its own input language, e.g. that S = L" [M]).
13. **Any primary imposing textual determinism / byte-identity on emitted staged code — NOT FOUND
   (2026-11-23).** Tried: grep for `determinis|reproducib|byte-identical|bit-identical` across all
   eleven primaries — the hits are the MetaOCaml semantics' *deliberate* non-deterministic gensym
   ("Our semantics of gensym picks a name non-deterministically … It is nevertheless sufficient to prove
   the correctness result presented here" [M, GPCE'03 §3]) and the PE book's "deterministic languages"
   / "deterministic finite automaton" (unrelated). The only determinism *requirement* in the corpus is
   Racket's **semantic** interleaving-invariance ("code should execute the same if it is compiled all
   in advance …" [M]), and the only textual evidence is counter-suffixed fresh names in BER's and
   `ppx_stage`'s own printed output [M]. What it would settle: whether Osier's byte-identity gate is a
   strengthening of a known obligation or a new one. On this evidence it is **new**, so it must be
   stated as an obligation Osier takes on.

---

## 6. Claims not to publish (additions for `row-gadt.md` §9)

Building on §9's existing list (which already bans "presence polymorphism is new", the
unqualified "no prior work says which row operations are safe", and the unqualified
"rows and GADTs are never combined"):

- **"Insertion is untypable in row systems" / any implication that R-UPD-INS's rejection is a
  discovery.** Remy 1994 types unrestricted extension **unconditionally** [M]; Gaster & Jones
  type it under a lacks predicate [M]; CORELINKS types insert by quantifying presence [M]. Our
  rejection exists *only* relative to an active branch-local equation. The correct framing is a
  deliberate trade: soundness under refinement vs Remy's expressiveness.
- **"Record update is nominal-only in prior work"** — no: Remy types update-as-extension, G&J
  type restrict+extend, Links derives remove+extend [M]. Our update's novelty is being
  *domain-preserving by construction* (scoped-label replace), not being typable at all.
- **"Wand's concatenation is the only prior loss of principality in records"** — careful: Wand
  1989 loses principality for concatenation and compensates with finite complete sets [M]; our
  fragment Q loses it for refinement-with-mentioning-result. Same casualty, different trigger;
  do not conflate the two when citing the principality boundary.
- **"No one has considered record operations under local assumptions"** — OutsideIn(X)'s
  implication constraints and Simonet & Pottier's HMG(X) are *generic* local-assumption
  frameworks; the accurate statement is that **no published instantiation of either targets a
  row/record theory** [M — verified this pass against both papers' type grammars].
- **"GADT inference frameworks cannot state the problem" without naming the framework.**
  OutsideIn(X) cannot (its grammar lacks rows [M]); HMG(X) *could in principle* — it is
  parameterised over X — but never instantiates X with rows in the paper [M]. Say "has not
  been instantiated", not "cannot".
- **"The 2025-26 state of the art ignores principality"** — omnidirectional inference (2026)
  is precisely about restoring principality for fragile features (with nominal records, GADTs
  as future work) [M]. Cite it; don't imply the field is standing still.
- **Any use of Remy's System Π\* presence variables to claim Remy "almost had" refinement.**
  Π\*'s flag variables are quantified (∀), not assumed-by-branch [M]; presence polymorphism is
  abstraction, the opposite direction from our refinement (lit2's verdict, now grounded in the
  primary text).
- **"Rows + type classes" as a novelty claim.** Occupied: Toohey, Chen, Jamalzadeh & Xie (POPL'26)
  mechanize rows + type classes with dictionary-passing elaboration and a parameterised row
  theory (`All`, `ind`, `Split`, `Lift`, commutativity annotations), all proofs in Lean 4 [M —
  retrieved 2026-10-05]. The claimable delta is exactly the refinement interaction — constraints
  *resolved under a branch-local equation* — and nothing broader. Corollary, same source: do not
  present "generic / type-level structural dispatch over rows" as a consequence of the
  refinement discipline; `All` + `ind` already provide generic operations across any row, so
  that capability is prior art [M].

**Additions 2026-11-22 (`handoff-lit-implicits-optics`) — the two adjacent lines:**

- **"Modular implicits need no uniqueness / have no coherence obligation."** False as stated. The
  system requires the module returned by **resolution** to be *unique* — "modular implicits require
  the module returned by resolution to be unique" [M] — and gives up only **canonicity** (one instance
  per type *globally*): "canonicity cannot be preserved by our system due to OCaml's support for
  modular abstraction" [M]. The accurate contrast with Haskell is canonicity, never uniqueness. A
  related ban: do not present the use-site ambiguity rejection as a *choice* made for convenience —
  the authors derive it from coherence and admit it is incomplete ("can report ambiguity errors in
  cases which are not actually ambiguous") [M].
- **"1ML is a row-typed module system" / "1ML closes the row to seal".** No. 1ML's modules are
  **dependent records matched by width subtyping**, with abstract types as existentials and
  predicativity from a small/large **universe** distinction; it has **no row polymorphism at all**, and
  its author names row polymorphism as *future work* ("The real solution of course would be to
  incorporate not just row inference but row polymorphism [21] … We leave investigating such an
  extension for future work") [M]. Consequence: any Osier claim of the form "modules as row-typed
  records, sealing as row closing" is a **delta against** 1ML — an extension the author did not make
  and flagged as open — and must be worded as such, never as an instance of 1ML's design. Note also
  the author's own warning that `include` "would still represent a challenge" for that extension [M].
- **"Rows × optics" is an empty cell / "no one has combined rows with optics".** **NOT ESTABLISHED.**
  This pass surveyed optics *typing* (van Laarhoven, Kmett, profunctor optics) and did not query the
  record-optics or rows-with-optics literature at all (§5 item 7 is the nearest measurement). No claim
  of ours may enter that cell until a retrieval pass has searched it. [I, on a measured gap]
- **"Osier's monomorphic get/set lenses are novel."** No. Monomorphic `view`/`update` is the
  **original** lens presentation ("`view :: S → A` … `update :: A × S → S`" [M]), and van Laarhoven
  himself proposes the pair form `newtype Ref a b = Ref (a -> (b, a -> b))` as the practical choice
  over the functor encoding [M, author comment]. Our today-tier is **prior art working** — claim the
  discipline and the measured use (`/tmp/lens-simple.elm`), never the encoding.
- **"Polymorphic lenses are what make composition possible."** Careful: a monomorphic `{view, update}`
  record composes by ordinary function composition, and concrete lenses are themselves cartesian
  profunctors [M]. What the rank-2 + HKT + class trio buys is **type-changing update**, **reuse of one
  definition at several instantiations**, and **composition across optic varieties** (lens × prism)
  [I, on M]. Do not write "records do not compose" — write the narrower claim (§2's correction, §5
  item 7).
- **"Implicits × rows is ours."** Occupied from both sides: modular implicits make instances *modules*
  with type-directed search [M], and rows + type classes is Toohey POPL'26 (the bullet above). The only
  claimable cell remains **instance resolution under branch-local row refinement** — the *same* delta
  §4 item 6 already names, not a new one. [I]

**Additions 2026-11-23 (`handoff-lit-staging`) — the staging line:**

- **"Typed staging needs a new type-system node (classifiers)."** No. Two of the four retrieved
  disciplines add nothing to the typechecker: `ppx_stage`'s `'a code` is an ordinary OCaml type and
  "Instead of modifying the typechecker, this is accomplished by translating each `[%code ...]` block
  into a pair of expressions" [M]; typed TH's `Code Q a` is a data type plus a **level** rule (quotes
  minus splices) [M]. Classifiers were a node and were **retired** [M]. Corollary for Osier: if
  `Code a` is presented as the minimal discipline, the missing half must be named — the **pair
  translation**, a host-typed half beside the syntactic half — because without it Taha & Nielsen's
  objection stands [M/I].
- **"Environment classifiers are the way to make `run` safe."** Superseded, and by their own line:
  "BER MetaOCaml adds a scope extrusion check superseding environment classifiers" [M]; classifiers
  "prevent some, rarely occurring, attempts to run open code. Alas, the other attempts went undetected
  and ill-scoped code was generated" [M]. Cite classifiers as history and motivation, never as the
  current discipline.
- **"`Code a` as an ADT gives type-safe splices."** False on its own. Taha & Nielsen, §1.3:
  "representing future stage computations by strings or even datatypes does not provide the programmer
  with any help in avoiding the inadvertent construction of syntactically incorrect or ill-typed
  programs … More importantly, it does not provide any immediate support for avoiding inadvertent
  variable capture problems" [M]. What buys the safety is the **elaboration**, not the type
  constructor.
- **"Staging and GADTs are simply unrelated."** No — they are a **known-unsound** pair: "GADTs, which
  are unsound in the presence of staging. Therefore, MetaOCaml rejects GADTs within code templates"
  [M, Kiselyov SCP 250 (2026) 103397, fn. 26], and both BER and the 2026 paper list GADTs as an open
  theory problem [M]. Consequence: a staging × refinement claim must answer an **unsoundness** result,
  not a silence. Never write "no one has combined staging with GADTs" — one system did, and legislated
  it away.
- **"Staged code emission is deterministic, so a byte-identity gate is just hygiene."** No primary
  supports it. The MetaOCaml semantics picks fresh names non-deterministically *on purpose* and proves
  correctness for any choice [M, GPCE'03 §3]; printed output in BER and `ppx_stage` carries counter
  suffixes (`x_4`, `t_7`, `x''1`) [M]. A byte-identity gate is an **added** obligation on the gensym
  discipline; say so (§2(a), §5 item 13). Related ban: do not describe Osier's stage-1 as partial
  evaluation — PE's correctness statement is an equation on **meanings** ("These equations state
  nothing about the quality of the target program" [M]), which is a weaker obligation than the one
  Osier's gates impose.
- **"MetaML and MetaOCaml are the same system" / attribution of `ppx_stage`.** MetaML is a calculus
  (Taha & Sheard, PEPM'97); MetaOCaml is its OCaml implementation lineage (GPCE'03 → BER FLOPS'14 →
  SCP 2026), which **retired** the classifier-era typing discipline and runs code by compile-and-link
  at run time. Separately: the artifact this pass's brief called "Stefanesco's `ppx_stage`" is
  **Stephen Dolan's** repository — `github.com/stedolan`, repo created 2017-11-05, README read
  2026-11-23 — and no retrieved source contains the string "Stefanesco". Attribute it to Stephen Dolan
  or to the repository URL, nothing else.

**Additions 2026-11-24 (`handoff-a7-survey`) — the label-variable line** (the primaries,
quotes and the empty-cell analysis are §2's label-variable block):

- **"Label variables are new" / "no prior system has label polymorphism."** False. Gaster &
  Jones 1996 §6.2 is first-class labels with a `lab` kind and a `Label l` type, and claims
  the priority itself [M]. A7 is an Osier *measurement* (its checker has no label kind), never
  a research contribution.
- **"A label kind plus ordinary unification is enough."** Not for a label variable in a row.
  Leijen 2004 §3.2: "first-class labels require a new predicate to enjoy completeness of type
  inference", `f r l m = r.l + r.m` "is not typeable in a naïve extension", and "there is not
  always a unique unifier between rows in the presence of polymorphic labels" [M]. G&J had to
  add `#` and restrict unification to non-empty rows [M]. Any Osier design must say which of
  the two it chooses: **restrict** (a deterministic commit / a one-field rule) or **add a
  predicate layer**.
- **"Scoped labels solve the label problem too."** They solve the **tail** ambiguity
  (`⟨exn | µ⟩ ∼ ⟨exn⟩`) and Koka says so [M]; the label-choice ambiguity is a different
  constraint and is untouched by duplicates.
- **"GHC / PureScript show it is cheap."** Both resolve labels with a **solver**: `HasField`
  is "given special treatment by the constraint solver", and a user instance with `x` a
  variable over a fielded type is *prohibited* [M]; PureScript's `Cons` is an "automatically
  solved type class" [M]. The surface is copyable; the mechanism is not.
- **"The `Here : Has l t { l : t | rho }` shape is Osier's invention."** It is G&J's selection
  type with the `#` premise dropped: `(·l) :: (r # l) ⇒ Rec {l : τ | r} → Label l → τ` [M].
  Write it as "the shape the literature types with a predicate and Osier's checker refuses".
