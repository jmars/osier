# Label variables in rows — the A7 design shape

The A7 survey's design half. It answers, against the current tree, the question TODOS A7
leaves open: **what is the minimal mechanism that makes `Has l t rho` constructible with `l`
a VARIABLE, and does it need implicits (A3) or does plain unification with a label/symbol
kind suffice?**

Provenance discipline, as in `row-gadt-calculus.md`: **[M]** measured (a command ran and its
output is quoted, or a `file:line` read in this tree), **[I]** interpretation of code or of a
measurement, **[P]** projection nothing here exercises. The related-work half is
`osier-related-work.md` §2's *Label variables in rows* block; this note cites its primaries by
short name and does not re-quote them.

Tree: `main` @ `9b59d94`, worktree `w83`. Nothing here is implemented; the probe programs are
in `/tmp/a7/p/` and were run against a `compiler.js` built from **this** tree through the
seam (`ELM_HOME=/tmp/elmhome-w83 tools/elm-make-expanded.sh make osier-compiler src/Main.elm
compiler.js` → exit 0) [M].

---

## 0. The answer, in one paragraph

The wall is **not** the GADT, the witness, the rigidity, or the parser. It is one line of
data: a row's field name is a `String` (`Type/Representation.elm:100-103`), so the field
`l` in `Here : Has l t { l : t | rho }` is the **literal label `"l"`**, and a concrete row
`{ x : Int }` can never contain it. **Measured control**: the identical program with the row
`{ l : Int }` type-checks and runs today, answering `"(1 + l)"` — nothing else changes [M].
So the minimal mechanism is a **label kind**: `Kind = KType | KRow | KLabel`, a label term
`LLit String | LVar VarId`, and a row-split rule in `rewrite`. That is **R1**, and for the
concrete-row program it needs **no implicits**: the label is determined by the row, and
ordinary unification binds it. **And the headline is the ONE-FIELD result** — read it that way
everywhere it appears: the motivating L1 environment is multi-field, and multi-field reach is
blocked by a *second*, separate wall (the `There Here` kind/row interaction of §1, probe P7) which
stays blocked regardless of A3. The A3 split below is a statement about the one-field program, not
about the environment. **A3 is needed for a different thing** — tying a *runtime*
label value (the `String` a generator carries) to the type-level `l` — and that tie is not
part of A7a. What R1 must NOT be sold as is *plain, unrestricted* unification: with a label
variable in field position there is no most general unifier (Leijen 2004 §3.2; Gaster &
Jones §6.2 had to restrict unification to non-empty rows), so A7a must adopt an explicit
**commit discipline** and say so. The recommendation is a left-to-right head commit — the
same shape the existing `rewrite` already has — with the ambiguity documented as a
restriction, not papered over.

---

## 1. The wall, measured in this unit

Five programs, one difference each. All run as `node run.js --interpret <Entry>.main <file>`
from `osier-compiler/`, on `compiler.js` built from this tree [M].

| # | program (the differing line) | verdict |
|---|---|---|
| pa1 | `prog : Expr { x : Int } Int` / `prog = Add (Lit 1) (Var "x" Here)` | `err type error at 13:1: missing field l` — **exit 1** |
| pa2 | `prog : Expr rho Int` / `prog = Var "x" Here` | `err type error at 12:1: type variable a is rigid (from the signature) and cannot be unified with {l:a| b}` — **exit 1** |
| pa3 | `prog : Expr { l : Int } Int` / `prog = Add (Lit 1) (Var "l" Here)` | **type-checks**; `--interpret PA3.main` answers `1`, and pa3b (the same program plus a `render` over the GADT) answers `"(1 + l)"` — **exit 0** |
| pa4 | `prog : Expr { k : Bool, l : Int } Bool` / `prog = Var "k" (There Here)` | `err type error at 12:17: cannot unify a with {l:a| b}` — **exit 1** |
| pa7 | `g : Has l Int rho -> Has l Int { k : Bool | rho }` / `g h = There h` | **type-checks** — **exit 0** |

pa1 and pa2 reproduce `handoff-l1-result`'s two refusals (which the L1 unit measured at
`16:1` on its own file layout; the text is identical) [M]. pa3 is the control the L1 unit did
not run and it is the decisive one: **the only difference between pa1 and pa3 is the field
name**. `Here`, the GADT, the witness, `Var "…" Here`, the rigid-index machinery, the parser —
all of it already works. The field name is the wall [M].

pa4/pa6 is a **second, different wall**, and it is NOT the label issue: with literal labels
throughout (`k` and `l` are real field names), composing the two constructors `There Here`
against a concrete two-field row fails with `cannot unify a with {l:a| b}` — a `CannotUnify`
from `bindVar`'s kind guard (`Type/Unify.elm:470-473`), not a `MissingField` — while each
constructor **separately** type-checks (pa7). Renaming the index variable does not change it
(pa9, same message) [M]. **Undiagnosed here and out of A7's scope**: it is a row/kind/zonk
interaction in a two-constructor chain, and A7a's probe list must treat it as a blocker to be
diagnosed *before* any multi-field claim is made (§8.4).

---

## 2. What the checker does today — the exact rules to change

### 2.1 A label is a string, everywhere

```
type alias Row =
    { fields : List ( String, Type )
    , tail : RowTail
    }
```
[M: `Type/Representation.elm:100-103`; the doc comment above it is "fields in INSERTION
order plus a tail. Duplicate labels are legal and retained (scoped labels); the FIRST
occurrence of a label is the one `select`/`restrict` act on" (`:96-99`).]

There is no label former in `Type` (`:88-93`: `TVar | TCon | TFun | TTuple | TRecord`), and
the kinds are two (`:52-54`: `type Kind = KType | KRow`). The calculus document states the
consequence in its own grammar: "`ℓ` ranges over label *strings* (the surface has no
type-level labels)" (`row-gadt-calculus.md` §1.3) [M].

### 2.2 Kinds are assigned by use position, and a field name is never a use

`typeVar kind name ctx` creates or fetches the variable for a generic name, and its comment
says how the kind is chosen: "`kind` is the use position's kind (`KRow` only for a
`GenericRecord` tail); first use wins if a name is somehow used at two kinds" [M:
`Type/Env.elm:1482-1496`]. The record-tail use is pre-bound so first-use order cannot mis-kind
it (`:376-391`), and a bare argument of a row-parameter ADT is kinded from the ADT's own
parameter kinds (`:485-506`) [M].

The label position never consults `typeVar` at all: `convertFields` writes the field name
straight into the row as a `String` —

```elm
( ( nodeString nameNode, t ) :: fs, ctx2 )
```
[M: `Type/Env.elm:1397-1411`, the `TA.Record`/`TA.GenericRecord` arms call it at `:1352-1367`.]

That single line is why `l` in `{ l : t | rho }` cannot be the same `l` as the index. It is
also the line A7a changes (§3.3).

### 2.3 The two failures, traced to their rules

**`missing field l`** (pa1). `unifyRow` takes the left row's head field and asks `rewrite`
to expose that label in the right row [M: `Type/Unify.elm:504-528`]. `rewrite` walks the
right row's fields; at a closed tail with the label absent it returns `MissingFieldE l`
[M: `:653-657`], which `unifyRow` re-wraps as `MissingField` [M: `:509-510`] and `describe`
renders as `"missing field " ++ l` [M: `:856-860`]. In pa1 the left row is `Here`'s declared
`{ l : t | rho }` — literally field `"l"` — and the right row is `{ x : Int }`, so the label
is never found. **Nothing about rigidity is involved**: `l` at the index position is a flex
variable at the use site, and the failure happens before it could matter [I, on the M trace].

**`type variable a is rigid …`** (pa2). Here the signature's row index `rho` is a *rigid*
row variable: `signatureScheme` puts every direct GADT-index variable in `bound` [M:
`Type/Env.elm:402-417`, `gadtIndexVars` at `:420-`], and `instantiatePartial` marks those
rigid [M: `:809-833`]. Unifying `rho` with `Here`'s row then hits `bindRowVar`'s rigid guard
[M: `Type/Unify.elm:559-590`] or `rewrite`'s rigid-tail guard [M: `:665-687`], rendered by
`describe` [M: `:871-872`]. This is **tier_R** in the mechanized sense: "a ROW equation
`ρ ≐ r` NEVER discharges: if `ρ` is needed …, the verdict is forced to `escape`" [M:
`lean/Typing.lean:459-461`, constructor at `:474-477`]. **This failure is correct** and the
label kind does not and must not change it (§6).

---

## 3. The kind Osier needs

### 3.1 The kind and the label term

```
k  ::=  Ty | Row | Label                      -- Type/Representation.elm:52-54 + KLabel
ℓ  ::=  LLit String | LVar VarId              -- a NEW type, two constructors
r  ::=  ε | ℓ : t | r | ρ                     -- Row.fields : List ( Label, Type )
```

`Label` is a *separate* two-constructor type, not a `Type`, and label bindings ride the
existing `Subst` (`Dict Int Type`) with a new `Type` former `TLabel String` as the only value
a `KLabel` variable may be bound to:

```elm
type Label = LLit String | LVar VarId
type Type  = TVar VarId | TCon String (List Type) | TFun Type Type
           | TTuple (List Type) | TRecord Row | TLabel String
```

Why this and not "labels become `Type`" (the GHC `"x" :: Symbol` route): `Row.fields` is read
in ~50 places, most of which only ever want a `String` (record literals, selectors, update,
the lowerer). Keeping the label a two-constructor type means every existing site becomes
`( LLit "x", t )` — mechanical — while `Type` grows one former that only unification and
`zonk` ever see. The alternative (`Row.fields : List ( Type, Type )`) would make every label
a full `Type` at every site and buy nothing: a label literal is never a value type.

**Well-formedness, the analogue of WF-VAR-TAIL** (`row-gadt-calculus.md` §1.3): a `KLabel`
variable may occur **only** in label position; a `KType`/`KRow` variable may not. Enforced at
`bindVar` (`Type/Unify.elm:470-473` already rejects a non-`KType` var being bound to a type —
it needs the same guard spelled for `KLabel`) and in the `unifyVarVar` kind test
(`:411-412`) [I].

### 3.2 Blast radius, measured

`KRow` occurs 50 times and `KType` 83 times across `src/` [M: `rg -o KRow src/ | wc -l` → `50`,
`rg -o KType src/ | wc -l` → `83`], in six files. `KRow` per file, by **occurrence** (`rg -o KRow
src/<file> | wc -l`): `Env.elm` 13, `Unify.elm` 11, `TestMain.elm` 10, `Infer.elm` 9,
`Representation.elm` 6, `Exhaustive.elm` 1 — 50 [M]. Occurrences, not lines: the line counts
(`rg -c KRow src/<file>`) are 13, 10, 9, 8, 6, 1 = **47**, because `Type/Unify.elm:400`,
`TestMain.elm:730` and `Type/Infer.elm:1910` each carry two `KRow` on one line [M]. Most are
*comparisons* (`v.kind == KRow`) and
need no change; the ones that need a new arm are the exhaustive matches on kind and the
guards that test `/= KType` [I]. The concrete list for the unit is §8.1. There is **no
runtime or lowering change**: labels are not stored at run time (a field's offset is computed
at compile time), so a `KLabel` variable is a checker-only notion — after `zonk`, every label
in a type a term's lowering reads is a literal, and an unbound `LVar` at a term type is a
checker bug to assert on, not to guess about [I].

### 3.3 Where a label variable is born: `convertFields`

`convertFields` is the only place a field name becomes a row entry [M: `Type/Env.elm:1397-1411`].
It gains one test:

```elm
label = if isLabelVariable ctx nameNode then LVar (labelVar ctx nameNode) else LLit (nodeString nameNode)
```

where `isLabelVariable` is §5's surface rule and `labelVar` is `typeVar KLabel` — the
existing positional kinding machinery, with a third kind instead of a new mechanism [I].

**That one test is not enough, and this is the trap the design must name.** A bare generic is
created `KType` the first time `convert` meets it — `TA.GenericType name -> typeVar KType name ctx`
[M: `Type/Env.elm:1328-1333`] — and a constructor's arguments are converted left-to-right, before
the result annotation, which is converted in the same ctx after them (`ctorScheme`, `:331-338`)
[M]. So in `Here : Has l t { l : t | rho }` the `l` of `Has l t` has already become a **`KType`**
variable by the time the record is reached, and `typeVar` is first-use-wins ("first use wins if a
name is somehow used at two kinds", `:1482-1496`) [M]. `labelVar ctx "l"` therefore hands back
that existing `KType` var, the field becomes `LVar` of a `KType`-kinded variable, and §3.1's WF
rule and §4.1(1)'s "`v` must be `KLabel`" both reject it: **`Here`'s own declaration would fail the
kind guard** [I, on the M read]. A second site disagrees the same way: `collectFileTypeKinds`
classifies each ADT generic as `KRow` or `KType` only (`:596`), so a *signature* that mentions
`Has l t rho` (`tests/elm-fixtures/rowgadt_hget.elm:16`) kinds `l` `KType` and disagrees with the
constructor's scheme [M/I].

The remedy is the mechanism the checker already uses for rows: `collectRowTailNames` collects every
generic used at a record-TAIL position anywhere in an annotation [M: `Type/Env.elm:638-663`], and
`ctorScheme` / `signatureScheme` pre-bind those names `typeVar KRow` in `ctx0` **before** `convert`
runs, precisely so first-use order cannot mis-kind them [M: `:315-329`, `:385-391`]. A7a adds the
label-position twin — a `collectLabelNames` over the field-name positions §5.2 says are label
variables — pre-bound `typeVar KLabel` in the same two `ctx0`s, plus a `KLabel` arm in
`collectFileTypeKinds`'s table (`:596`, three-way `KRow`/`KLabel`/`KType`) and in
`collectRowNames`'s ADT-parameter clause (`:491-501`, which today filters for `KRow` only) so
signatures agree with constructor schemes [I]. That is §8.1's sixth change.

---

## 4. The unification rule

### 4.1 The three sub-rules

1. **Label–label.** `LLit a ~ LLit b` succeeds iff `a == b` (today's `l2 == l` comparison,
   `Type/Unify.elm:639-641`). `LVar v ~ LLit a` binds `v := a` — `v` must be `KLabel`, flex, and
   not rigid (§5.2, which is where a prefix name becomes a skolem label). `LVar v ~ LVar w` aliases
   one to the other (the `unifyVarVar` shape, `:395-412`).
2. **Row head, label variable.** In `rewrite`, when the label to expose is a **flex `LVar`**
   and the row being rewritten has a head field, **commit to the head**:
   ```
   LVar v  vs  ( l2, t ) :: rest     ->  bind v := l2 ; hand back (t, {fields=rest,tail})
   ```
   That is the whole mechanism. It is the existing left-to-right algorithm with one new arm
   in front of the `LLit` case [I].
3. **Row head, no fields.** If the row being rewritten has no fields — closed (`REmpty`) or a
   bare tail (`RVar`) — an `LVar` cannot be resolved: refuse with a distinct error
   (`UnboundLabel`, "cannot determine label `l` from a row with no fields"). **Do not**
   extend a bare tail with an unknown label: `RVar`'s row-var rule binds the tail to
   `{ l : γ | β }` for a *concrete* `l` (`:689-701`); with a variable label the tail would
   have to remember "some label `v`", which no `Row` can express. This is exactly Gaster &
   Jones' non-empty-rows restriction, now in one line [I, on the M code].

### 4.2 It is not principal, and the note must say so

`{ l : a | b } ~ { x : Int, y : Bool }` has **two** unifiers — `l := "x", b := {y:Bool}` and
`l := "y", b := {x:Int}` — so there is no most general one. This is not an Osier quirk; it is
the published reason the naive extension does not infer: "there is not always a unique
unifier between rows in the presence of polymorphic labels" (Leijen 2004 §3.2), and G&J's
own extension had to "restrict ourselves to work with non-empty rows" (G&J §6.2) [M, quoted
in the related-work block]. Leijen's answer is a predicate layer (`r ∼ s`, "delayed
unification") plus an improvement algorithm; GHC's and PureScript's is a solver. **A7a
adopts neither** — it adopts a *commit discipline*: the left-to-right head commit of §4.1(2).

What that costs, stated plainly [I]:

- It is **sound** (every binding it makes is one the program's types justify — it only ever
  binds a variable to a label that is actually there).
- It is **not complete**, and the commitment is *order-dependent*: a program whose annotation
  lists the fields in an order that disagrees with the witness chain binds a different label
  than the author meant. With scoped labels the row still unifies; the wrong label is simply
  never caught, because nothing ties the label to a value (§7). This is the same class of
  weakness Leijen names for constantification — "it is possible to invalidate code by adding
  a binding with an identifier that previously only occurred in label positions" (Leijen 2004
  §3.1) — moved from the *name* to the *order* [I].
- It can also **REJECT a program that is unifiable**: with a CLOSED one-field row `{ l : Int }`
  (`l` a label binder) against `{ x : Int, y : Int }`, §4.1(2) commits `l := "x"` and hands back
  `{ y : Int }`, and `unifyRow`'s tail step (a closed tail against a row that still has fields,
  `Type/Unify.elm:504-528`) fails — although the unifier `l := "y"` exists [I, traced on the
  §4.1(2) arm as written]. It does not touch the acceptance program (`Here`'s tail is flex, so
  `rho` absorbs the rest), but "not complete" must name **refusal** as well as wrong-order
  binding, or the owner's choice in §10.1 is made against an incomplete price list.
- The alternative — refuse whenever the commit is not forced (a one-field, closed row) — is
  strictly smaller and would type exactly pa1/pa3 and nothing else. That is a legitimate A7a
  scope decision for the owner; §8 recommends the head commit because the motivating L1
  environment is multi-field, and documents the conservative variant as the fallback.

---

## 5. The surface: how a label variable is spelled

### 5.1 What exists today

- A record field in a type is `Tokens.functionNameNode` — a lowercase name — followed by `:`
  and a type, in `recordFieldDefinition` [M: `Elm/Parser/TypeAnnotation.elm:454-474`], reached
  from `recordFieldsTypeAnnotation` (`:426-451`) and `recordTypeAnnotation` (`:265-`). The AST
  node is `(Node String, Node TypeAnnotation)`; the parser has already thrown away the
  distinction the checker needs, so the decision must be made in the elaborator, not the
  parser.
- The `type <lowerName>+ .` binder prefix is parsed and carried as a list of names [M:
  `Elm/Parser/TypeAnnotation.elm:57-105`, `bound` at `:108-135`], reaching the scheme as
  rigid ids [M: `Type/Env.elm:373-400`, `Scheme.bound : List VarId` at `:74`]. Its own doc
  comment already uses A7's shape as the example: "`select : type rho l t. { rho | l : t } ->
  …`" [M: `Elm/Parser/TypeAnnotation.elm:58`].
- The prefix is used in 38 files across `src/`, `examples/` and `tests/`, mostly once each;
  the largest single use is four (`examples/research/fsm/door.elm`), and 23 of the 38 are the
  `tests/elm-fixtures/rowgadt_*.elm` suite (32 files in all) [M: `rg -l ": type "` over those
  three roots]. Those fixtures are the feature's own gate and they are *already* written in
  A7's shape — see §5.2.

### 5.2 The rule (binder-keyed constantification)

A field name is a **label variable** iff the same name is a type variable of the *same
annotation*, decided by two cases:

- **In a GADT constructor's result annotation** (`Here : Has l t { l : t | rho }` — there is
  no prefix to consult): the name occurs elsewhere in that same annotation as a bare
  type-variable argument of the constructor's own type. This is Leijen's constantification
  ("an identifier that is only used in label positions, is regarded as a constant label",
  §3.1) narrowed to a single annotation [M/I]. **As built in A7a** (`Env.elm`'s
  `fieldLabel`/`labelBinders`, set from the ADT-level kind table for a ctor's result
  annotation).
- **In a signature**: NOT the `type <name>+ .` prefix, as A7a first specified and then
  MEASURED to be unusable. A prefixed field is a **skolem** label, so a body that selects or
  updates it by name cannot be typed at all — with the half in, `rowgadt_select`,
  `rowgadt_setx`, `rowgadt_escape` and `rowgadt_fsm` all go red (4 of 32, so §5.2's "the
  suite should stay green" was false), and without a label TERM there was no way to name the
  field. A7a therefore dropped the half: `signatureScheme` builds `ctx0` with
  `labelBinders = []`, and a prefix name with no annotation occurrence is silently dropped as
  a malformed prefix. **A7b restores it keyed to the label TERM**: a signature's field name is
  a label variable iff the SAME annotation also names that variable as a `Label` term's index
  (`Label l -> { l : t | rho }` — `collectLabelTermNames`). An annotation that mentions no
  `Label` is untouched, so the four fixtures above keep their literal fields and the churn is
  zero. See §11. **A7c NARROWS it to BOTH halves** (`Env.labelTermBinders`): the term alone
  is not enough, because it is non-monotone and refused sound programs — a plain field that
  merely SHARES a name with an unrelated `Label n` argument became a label variable, and a
  same-named field of a NESTED record was re-typed as well. A field is a label variable iff
  the annotation names it with `Label <name>` **and** the signature's `type <name> .`
  prefix binds it; the binder therefore reaches the record's OWN fields only. §11.6.
- **Otherwise** — today's behaviour, unchanged: a literal label.

**The rule re-reads existing programs, and that is the unit's first risk.** The fixture
`tests/elm-fixtures/rowgadt_hget.elm` is already A7's shape [M]:

```elm
type Has l t rho
    = Here : Has l t { l : t | rho }
    | There : Has l t rho -> Has l t { k : s | rho }

hget : type l t rho. Has l t rho -> HList rho -> t
```

`Here`'s annotation has no prefix, so the constructor rule applies: `l` occurs as a bare
argument of `Has`, so its field `l` becomes a **label variable**. `There`'s `k` occurs only as
a label, so it stays **literal**, and `HCons : t -> HList rho -> HList { l : t | rho }` keeps
a literal `l` as well [M, same file]. Consequences, both of which the unit must measure:

- The change **relaxes** the fixtures rather than breaking them: a label variable unifies with
  the literal `"l"` wherever the chain meets `HCons`, so the suite should stay green — but
  "should" is not "did", and the 32 `rowgadt_*.elm` fixtures are A7a's first gate (P8).
- The **`There` asymmetry is a real design boundary**: the extension label is a literal `k`,
  so a witness chain can only extend a row whose next field happens to be named `k`. Making
  `There` generic over the label it extends with is *not* a kind question — G&J's extension
  constructor takes the label as a **value** (`{·:·|·} :: lab → τ → row → row`, §6.2) — i.e.
  it is the singleton/A3 door again. A7a does not open it, and any claim about
  "label-polymorphic rows" that leans on `There` must say so (§8.4).

**What the prefix buys, and what it does not: a SKOLEM label.** `signatureScheme` puts every
prefix name in `bound`, and `boundIds` is exactly those names looked up among the annotation's own
variables [M: `Type/Env.elm:373-374`, `:399-400`]; `rigidIds` is that set unioned with the GADT
index variables [M: `:405-415`], and `instantiatePartial` marks every one of them RIGID (a skolem,
unchanged from `instantiateRigid`) in the body [M: `:809-833`]. Selection is row unification against
a one-field LITERAL row [M: `Type/Infer.elm:888-904` builds
`TRecord { fields = [ ( field, TVar a ) ], tail = RVar beta }`], which reaches the head compare [M:
`Type/Unify.elm:639-641`] where §4.1(1) refuses `LVar rigid ~ LLit`. So a prefixed label is good for
**stating a shape** (`hget`'s `type l t rho. Has l t rho -> …`, `tests/elm-fixtures/rowgadt_hget.elm:16`)
and cannot be projected by name in the body: `f : type l t rho. { l : t | rho } -> t` with
`f r = r.l` must go RED after A7a. That is the correct reading of `type` (a locally abstract label is
not a value), and it is why Gaster & Jones carry `Label l` as a TERM — their selection is
`(·l) : (r # l) ⇒ Rec { l : τ | r } → Label l → τ` [M, related-work block]. **Do not claim
otherwise: a label variable can be unified but not projected through without the label as a term
(G&J's `Label l`) — the `type` prefix yields a skolem label.**

**Why not implicit quantification.** Osier quantifies lowercase type variables implicitly
(Elm-style). If "the name is an in-scope type variable" decided label-hood, then `{ a : Int }`
in a signature that also mentions `a` as a type would silently become a label *variable* —
a breaking change for every single-letter field name. The explicit prefix (signatures) and
the same-annotation test (constructors) are the two places where the author has said which
they mean [I].

**Rejected alternatives**, for the record: a sigil in the field position (`{ $l : t | rho }`)
needs a parser change and a new token; a string literal in type position (`{ "x" : t }`,
GHC's `Symbol` syntax) needs the parser to accept a literal where a name goes *and* would
change the surface of every record type to reach parity. The binder route needs neither [I].

### 5.3 What reaches `convertFields`

`signatureScheme` holds `bound : List (Node String)` [M: `Type/Env.elm:373-374`] but does not
put it in `Ctx`; `convertFields` therefore cannot see it. The unit threads it — one field on
`Ctx` (`labelBinders : List String`), populated in `signatureScheme` and by the constructor
path for the same-annotation case [I].

---

## 6. The tier_R interplay

**Does a label variable in a row index hit the same wall the L1 probe measured?** For the
concrete-row program: **no** — it was never a tier_R case. pa1's failure is `MissingField`
(a unification failure, `Type/Unify.elm:653-657`), not an escape; the index `l` is flex at the
use site and there is no rigid equation anywhere [M, §2.3]. The kind change turns that
failure into a success without touching a single rigidity rule [I].

For the bare-row program: **yes, and it must keep hitting it.** pa2's failure is the rigid
row variable (`bindRowVar`/`rewrite` rigid guards → `RigidVar`), i.e. λρG's `tier_R` — "a ROW
equation `ρ ≐ r` NEVER discharges … the verdict is forced to `escape`" [M: `lean/Typing.lean:459-461`].
That is *correct behaviour*: a row index that a later argument must supply cannot be
specialized by unification, and no label kind changes it. Making pa2 type-check is the
**A3** question (§7), not the label question [I].

**Consequence for the typing-judgment arc (stages 3–5), noted without Lean work.** The
mechanized calculus has no place to put a label variable: `abbrev Label := String` with the
comment "Labels are strings (the surface has no type-level labels, §1.3)" [M:
`lean/Typing.lean:96-97`], `Row.field : Label -> Ty -> Row` [M: `:122-126`], and `Var` has
exactly two constructors, `ty` and `row` [M: `:102-107`]. To state A7a's rule the judgment
would need: a `Label` syntactic category (`lit | var`), a third `Var` constructor for label
quantifiers, `Row.field` taking a label *term*, a label-unification/row-split rule, and a
decision about how a row equation whose head label is a variable interacts with `tier_R` (it
is still a row equation, so still terminal — the label kind does not open the discharge door)
[I]. That is a real extension of the calculus, not a re-reading of it; `row-gadt-calculus.md`
§1.3's "`ℓ` ranges over label strings" is the sentence that would change.

---

## 7. The A3-dependence verdict

Two different needs are often conflated; separating them is the survey's main deliverable.

| need | what it takes | depends on A3? |
|---|---|---|
| **The type error.** `Here : Has l t { l : t \| rho }` constructible at `Has "x" Int {x:Int}`; pa1 type-checks | a `KLabel` kind + the row-split rule (§3, §4) | **No** — R1 alone |
| **The row supplied by a later argument.** pa2's bare `rho` | the row must come from somewhere that is not the signature: an implicit/instance argument, or a different program shape | **Yes** — that *is* A3 |
| **The carried name.** `Var : String -> Has l a rho -> …`: the runtime `String` "x" agreeing with the type-level `l` | a type→value direction: a singleton type with a checker-provided value, or an implicit witness | **Yes** — the L1 note's "no singleton type to tie a carried label to `l`" |

The third row is the one the L1 unit measured the absence of, and every primary that solves
it solves it with an implicit or a solver: Scala 3's `ValueOf[T]` "provides the unique value
of the type `T` where `T` is a type which has a single inhabitant", the compiler provides the
instances, and the runtime value arrives "via the implicit argument `m` of type `ValueOf[M]`"
[M, related-work block]; GHC's `HasField` is "given special treatment by the constraint
solver" and a user instance with a variable label over a fielded type is **prohibited** [M];
PureScript's `Cons` is an "automatically solved type class" [M].

**R2 (class/family resolution) is not needed for A7a**, and this is the survey's practical
point: Osier writes the witness as a **GADT**, so the checker never has to *derive* evidence —
it only has to *unify* the witness's type. That is precisely why A7 can precede A3 in the
owner's sequence [I]. R2 becomes relevant only if the language later wants the checker to
synthesize witnesses (a `Has` constraint discharged without a user-written `Here`), which is
A3's own machinery.

**Verdict.** R1 alone discharges the *concrete-row* half of A7 with no implicits. A3 is
required for the *tie* and for the *bare-row* shape, and A7a should be scoped to the half
that does not need it — with the boundary written down, because a reader who takes "label
variables work" to mean the carried string is checked will be misled. **And the half R1
discharges is the ONE-FIELD half**: the motivating environment is multi-field, and multi-field
reach is blocked by §1's *second* wall (probe P7, `There Here` over a concrete two-field row,
which fails today with literal labels) — that wall stays blocked **regardless of A3**, so the
label question and the multi-field question are independent and must not be sold as one result.

---

## 8. The smallest first unit: A7a

### 8.1 Scope (six changes, no new abstraction)

1. `Kind += KLabel` — `Type/Representation.elm:52-54`; the doc comment at `:48-50` gains the
   label clause, and WF-VAR-TAIL's analogue is enforced at the binding guards.
2. `type Label = LLit String | LVar VarId`; `Row.fields : List ( Label, Type )`
   (`:100-103`); `Type += TLabel String` (`:88-93`).
3. `zonkLabel` beside `zonkRow`; label bindings ride the existing `Subst`.
4. `rewrite`/`unifyRow` (`Type/Unify.elm:504-548`, `:632-701`): the label argument becomes a
   `Label`; the two new arms of §4.1; `unifyLabel`; a new `UnboundLabel` error in
   `RewriteError`/`UnifyError` and in `describe` (`:856-872`).
5. `convertFields` (`Type/Env.elm:1397-1411`) + the `Ctx.labelBinders` field + §5.2's rule.
6. The label-position PRE-SCAN, without which change 5 is inert: `collectLabelNames`, the label
   twin of `collectRowTailNames` (`:638-663`), pre-bound `typeVar KLabel` in `ctorScheme`'s and
   `signatureScheme`'s `ctx0` (`:326-329`, `:388-391`) — exactly the KRow prescan that exists so
   first-use order cannot mis-kind a name — plus a `KLabel` arm in `collectFileTypeKinds`'s kind
   table (`:596`) and in `collectRowNames`'s ADT-parameter clause (`:491-501`). **Skip it and
   `Here`'s own declaration fails the kind guard**: the `l` of `Has l t` is already a `KType` var
   when `convertFields` asks for a `KLabel` one (§3.3, [M/I]).

Every other `String`-label site (`LLit`-only) is a mechanical `LLit "x"` wrap; the lowerer
needs no change (§3.2).

### 8.2 The proof program — the exact program L1 could not write

```elm
type Has l t rho
    = Here : Has l t { l : t | rho }
    | There : Has l t rho -> Has l t { k : s | rho }

type Expr rho a
    = Lit : Int -> Expr rho Int
    | Var : String -> Has l a rho -> Expr rho a
    | Add : Expr rho Int -> Expr rho Int -> Expr rho Int

prog : Expr { x : Int } Int
prog = Add (Lit 1) (Var "x" Here)
```

Today: `missing field l` (pa1) [M]. After A7a: it type-checks, and a `render` over the GADT
answers `"(1 + x)"`. Note that this is *exactly* pa3 with one name changed — which is the
cleanest possible statement of the acceptance criterion, because pa3's expected output is
already measured [M].

### 8.3 The probe list (each is one run — `node run.js --interpret` — or one gate row; the expected verdict is named)

| probe | program | expected after A7a |
|---|---|---|
| P1 | pa1 (row `{ x : Int }`, `Here`) | **types**; `render prog` = `"(1 + x)"`. This is also the probe that catches §8.1 change 6 being skipped: without the pre-scan `Here`'s own declaration fails the kind guard, so P1 fails at the DECLARATION, not at `missing field l` |
| P2 | pa3 (row `{ l : Int }`, `Here`) | **still types**, `"(1 + l)"` — the regression pin (today's success must not break) |
| P3 | pa2 (bare row `rho`) | **still refused**, same rigid message — tier_R is not touched |
| P4 | two programs, both named. (a) `f : type l t rho. { l : t \| rho } -> t` with `f r = r.l` | **TYPES** as built (`f { l = 5 }` answers 5): the prefix name has no annotation occurrence, so A7a drops it as a malformed prefix and the field stays the LITERAL `l` — a sound literal-field function. The spec's original REFUSED verdict was never the code's. **A7b's RED case is the witness-refinement shape instead**: `read : type l t rho. Has l t rho -> { rho \| n : Int } -> t` with `rec.l` — refused `is rigid`, pinned as `rowgadt_lvar_refuse` |
| P4b | (b) `hget : type l t rho. Has l t rho -> HList rho -> t` — `tests/elm-fixtures/rowgadt_hget.elm:16`, whole file | **still types** — a prefixed label may STATE a shape; this is the green half that keeps P4 honest |
| P5 | `p : { a : Int } -> a` (a field named like a type var, no prefix) | **still a literal field** — the non-breaking rule; if this regresses, §5.2's rule is wrong |
| P6 | a program with two fields where the annotation order disagrees with the chain | types, but binds the *head* label — the documented commitment (§4.2), recorded as a known limit, **not** asserted as correct |
| P7 | pa4/pa6 (the `There Here` chain) | **currently red for an unrelated reason** (§1); A7a cannot claim the chain until it is diagnosed |
| P8 | the 32 `tests/elm-fixtures/rowgadt_*.elm` fixtures (23 of them use the `type` prefix) | **still green** — `run-elm-gate.sh`'s rowgadt group. §5.2 re-reads `Here`'s `l` as a label variable, so this is the unit's regression gate, not a formality |

P1–P3, P5 and P8 are the gate: one success, one regression pin, one deliberate refusal, one
non-breaking pin, and the feature's own fixture suite. P4 is the surface rule's **two halves** —
the program that must go RED (a prefixed label cannot be selected through) and the one that must
stay GREEN (a prefixed label can state a shape); the earlier form of P4 tested nothing, because a
prefix name with no annotation occurrence is silently dropped (`Type/Env.elm:396-398`, "a malformed
prefix") and a body that does not select passes on the old rule too. P6 and P7 are recorded, not
gated.

### 8.4 What A7a does NOT deliver

- Not the bare-row program (P3 stays red: A3).
- Not the carried-name tie: `Var "x" Here` type-checks even when the string says something
  else. **A7a makes the witness constructible; it does not make the environment checked.**
  That sentence belongs in any report of the unit.
- Not selection through a prefixed label BY NAME: a `type l t rho.` binder is a SKOLEM in the
  body, so a body that spells the field literally cannot be tied to it — `read … = rec.l` over
  the witness refinement is refused (P4, pinned as `rowgadt_lvar_refuse`). Selection through a
  label variable needs the label as a TERM; A7b adds exactly that (§11), and the term is the
  only door. **A label variable can be unified but not projected through by NAME.**
- Not multi-field claims until P7's second wall is diagnosed.
- Not a *generic* `There`: its extension label is a literal, so the chain reaches only rows
  whose next field is spelled that way. A label-polymorphic extension needs the label as a
  term (G&J's `{·:·|·} :: lab → τ → row → row`), which is the A3 door (§5.2).
- Not Lean: §6's list is the consequence for stages 3–5, nothing here is proved.

---

## 9. The rejected alternative, described not proposed

PureScript's `RowList`/`RowToList` route is the mature way to do *computed* row operations:
reify a row's labels into a type-level list, define a class over the list, and let instance
resolution walk it (the `Cons` class of `Prim.Row` is the same idea at one field). It is
**rejected here by owner decision J (ledger #220)**: Osier's staging is the codegen route,
and a `RowToList` layer means generics-rep machinery, a type-level list kind, and instance
resolution — i.e. it presupposes A3 and is strictly larger than A7a. It is recorded because a
reader who knows PureScript will ask, and because the honest comparison is: `RowToList` gives
*derived* evidence (R2), A7a gives *user-written* evidence that the checker can unify (R1) [I].

---

## 10. Open questions for the owner

1. **Commit discipline vs conservatism** (§4.2): head commit (types multi-field programs,
   order-dependent, documented) or the conservative one-field rule (smaller, honest, does not
   reach the motivating environment)? The survey recommends head commit *with* P6 recorded.
2. **P7's second wall** (§1): `There Here` over a concrete two-field row fails today with
   literal labels. Diagnose before A7a claims multi-field reach — it may be a prerequisite
   unit, and it may be cheap (a zonk/kind interaction, not a design question).
3. **The constructor surface rule** (§5.2): the same-annotation test is a usage heuristic with
   Leijen's admitted weakness. If the owner prefers explicitness, the alternative is a kind
   ascription on the binder (`type l :: Label.`), which needs a parser change but no
   heuristic.

---

## 11. A7b — label TERMS, as built

A7a made a label variable **unifiable**; it could not be **named**. §8.4 said so in one
sentence: *a label variable can be unified but not projected through without the label as a
term*. A7b adds the term — Gaster & Jones §6.2's `Label l`, and the two functions that are
its whole surface. This section is the as-built design; the tree is the authority.

### 11.1 The type and the term

- `Label : KLabel -> KType` is a BUILTIN type constructor (`Env.convert`'s `Label` arm): its
  argument converts at `KLabel`, so a bare generic there is a label variable and
  `collectLabelArgNames` pre-binds it (the same first-use-order discipline `Has l t rho`
  needs). `Label` is deliberately not a user ADT: it has no constructors, and `TLabel` is the
  only value a `KLabel` variable can be bound to. **The ARITY is the discriminator**: only
  `Label <one arg>` is the builtin; a bare `Label` is somebody else's nullary type — the
  checker's own `type alias Label = LLit | LVar` is one, and treating it as builtin broke
  `src/Type/Representation.elm`'s `zonkLabel` on the first build (MEASURED: the selfhost emit
  reported `cannot unify Type.Representation.Label with Label` at `zonkLabel`'s case). **A
  user type named `Label` SHADOWS the builtin for its whole module** (`Env.labelBuiltinIn`:
  the module's own type names plus its exposed imports), so `type Label a = Mk a` with `f :
  Label a -> a` is the USER's type — A7b silently read it as the builtin and failed the call
  `f (Mk 5)` with `cannot unify LabelUserType.Label a with Label a`. Same rule on the term
  side (`Ctx.labelBuiltin` / `isLabelLiteral`): a module that declares a CONSTRUCTOR named
  `Label` keeps `Label "x"` as that constructor, in the checker AND in the phase-2 rewrite.
- **The label TERM is `Label "x"`** — the constructor name applied to a string literal
  (`Infer`'s `isLabelLiteral`). Its type is `TCon "Label" [TLabel "x"]`, i.e. `Label "x"`: the
  index IS the literal, so the term and its type are tied **by construction** and no solver,
  implicit or instance is involved. That is the one thing this design buys over GHC's
  `KnownSymbol`, Scala's `ValueOf` and PureScript's `Cons` (all solver-provided).
- NO PARSER CHANGE. The plan's two candidates (a backtick form, or a string literal in label
  position) both need the tokenizer/parser touched; `Label "x"` is an ordinary application of
  an ordinary identifier, so the dual-grammar rule (§5.1) is not even in play. It is
  recognized in the checker like the existing magic surface `Record.remove`, and the phase-2
  rewrite lowers it to the plain `String` literal it already carries.

### 11.2 The two functions, and the runtime

| surface | scheme (Type.Builtins, a `KLabel` quantifier HM cannot write in source) | at run time |
|---|---|---|
| `labelName : Label l -> String` | `poly [l:KLabel] (Label l -> String)` | the IDENTITY — a label value IS its string |
| `getField : Label l -> { l : t \| rho } -> t` | `poly [l:KLabel,t:KType,rho:KRow] …` | the existing assoc-by-label read (`Prelude.getField`: `recToChain`, `intern`, `==`) — **no new runtime** |

Both bodies live in `Prelude.elm` and are TRUSTED (`Type.Builtins.trustedBodies`), exactly
like `removeFieldImpl`: they pattern-match a record as a raw assoc chain, which the
`TRecord`-typed checker must never see. The bare names resolve through `Lower/Resolve.elm`'s
`preludeTable`, so the checker's answer and the lowerer's resolution agree on the name and
nothing else has to know about labels. **No `Mid/Qbe/Lower.elm` change at all** — the
representation of a label value is settled in the checker's rewrite (a `String` literal), so
the parallel arc's file is untouched.

`getField`'s typing is the interesting half, and the precondition is WEAKER than "the
branch refinement gives it": the record's row must have a label that unifies with the
label's index — a LABEL VARIABLE at its head (`{ l : t | rho }`), which is exactly what
`Here`'s branch refinement captures, but ALSO a plain literal (`getField (Label "n") { n =
7, s = "hi" }` types and runs, and the field need not be at the head — the assoc read finds
it). So a witness-driven read types with **no change to the unifier**:

```elm
read : type l t rho. Label l -> Has l t rho -> { l : t | rho } -> t
read lbl w rec =
    case w of
        Here _ -> getField lbl rec
```

### 11.3 The `Here` census and the churn, measured

`rg '\bHere\b'` over `tests/elm-fixtures` + `examples/`: **16 files write `Here` as a VALUE**
(patterns in 15 of them, and `rowgadt_lvar.elm:41`'s `Var "x" Here` the one construction);
the rest of the 40-odd occurrences are GADT declarations, comments and prose. A7b changes
**exactly one** fixture's `Here` (`rowgadt_fsm.elm`, which now carries the label term) and
`rowgadt_lvar.elm` not at all — its `Here` has no argument, so `Var "x" Here` still types. The
plan's "every existing `Here` gains its label literal argument" was NOT done: a witness that
never carries a term needs no term, and rewriting 16 fixtures would move 16 corpus artifacts
for no behavioural gain (a deliberate divergence, reported).

### 11.4 The FSM, restored — and the `There` wall, measured

`rowgadt_fsm` is GREEN again with the SAME stdout (`"open:42"`), its read now witness-driven
(§11.2's shape). The `There` arm is the PRE-A7b shape (`read lbl rest rec`, the record passed
unchanged), and it is **DEAD CODE, not a pre-A7b "recorded limit"**: the A7b review
MEASURED (17 program shapes) that `There` cannot be applied to any constructed witness and
`read` cannot be called AT ALL — a `Has l t rho`-typed parameter cannot receive a
constructed witness, because `There`'s `{ k : s | rho }` result index meets a non-empty
record outside branch mode and hits `bindVar`'s `v.kind /= KType` wall (the same wall
`rowgadt_hget_bare` pins). So BOTH arms of `read` are type-checked dead code, the gate's
`open:42` comes from `readFrom`, and a regression in `read`'s RUNTIME cannot be seen by the
gate — only in its typing. Falsifier for anyone who doubts it: any program that calls
`read`; every shape tried is refused `cannot unify a with {l:a| b}`.

Why the arm was not rewritten anyway: dropping the head field to recurse needs record-REMOVE
through the branch's refined rigid row tail. `Record.remove` EXISTS as an expression
(`Infer.inferRecordRemove`, `restrictField`) but it reads the ZONKED row, and a
branch-captured equation is not spliced into it — MEASURED, two probes: `read rest
(Record.remove "k" rec)` → `record does not have field k`, and `f : type rho. { rho | k :
Int } -> …` with `Record.remove "k" r` → the same refusal.

`rowgadt_escape` settles as a **sound negative** one step earlier than before: a field named
by a `type … .` prefix binder cannot be UPDATED by name without a label term (A7b's rule
keys the binder to a `Label` term), so the fixture errs `record does not have field l` at
17:19 and never reaches the escaping-equation check. That check keeps its coverage —
`rowgadt_escape_launder` and `rowgadt_escape_wildcard` both still reach it and PASS.

### 11.5 What A7b still does not deliver

- Not `There`'s row-tail removal (§11.4) — that is the D2-adjacent wall.
- Not an update-by-term (`setField`): selection is the half the FSM needed; an update needs
  the same treatment and is not in this unit.
- Not the carried-name TIE beyond the literal: `Var "y" Here (Label "x")` still type-checks
  (A7a's carried-string limit is untouched — the label term ties the LABEL, not an
  independent `String` argument).
- Not L1b: converting `examples/research/staged-interp` to the label witness is a follow-up;
  A7b proves the name can come from a witness (`labelname`'s `--stage` row) without moving
  the flagship.

---

## 12. A7c — the A7b review's fixes, as built

Three should-fixes and four nice-to-haves from the read-only review of A7b (ledger's A7c
brief). All are SURFACE and RECORD: no soundness bug was found at run time, and no
inference rule changed.

### 12.1 The surface rule is narrow and names its binder (F1)

A7b's rule was "a signature's field is a label variable iff the same annotation names it as a
`Label` term's index". MEASURED, that is not monotone and it refused two SOUND programs:

```elm
outer : Label l -> { inner : { l : Int } } -> Int
outer lbl r = r.inner.l                      -- refused: "annotation is too general"

f : Label n -> { n : Int } -> Int
f lbl r = r.n + 1                            -- refused: the same
```

Both now compile and run (`labelnarrow`'s `7:42`). The rule is BOTH halves
(`Env.labelTermBinders`): the annotation must name the field with `Label <name>` **and** the
signature's `type <name> .` prefix must bind it — A7a's original field-position half,
gated on the term. That is not just narrower, it is the case where the binder is needed: a
prefix name is RIGID, so the record's field must be the label variable for `getField` to
type, while a flexible label can bind to the literal field instead. And a binder reaches the
record's OWN fields only (`Env.convertFields` clears the binder set for a field's type), so a
nested record's same-named field stays literal.

The refusal that remains NAMES its binder (`Infer.labelFieldError`): selecting a
label-variable field by name now says
`record field `l` is a label variable here, not a literal field` with a detail naming the
`Label l` term and the prefix, instead of the unifier's `type variable a is rigid (from the
signature) and cannot be unified with {l:a| b}` — a message that names nothing the programmer
wrote. `labelrefuse` pins it; `rowgadt_lvar_refuse` keeps `is rigid` (its record has a rigid
row TAIL, not a label field, so the new diagnostic correctly does not fire there).

### 12.2 User declarations shadow the builtins (F2)

The builtin `Label` is now a FALLBACK, not a name lock:

- **The type** (`Env.labelBuiltinIn`): the builtin `Label <one arg>` applies only while no
  type `Label` is in scope — the module's own declarations (`ownTypes` in the `TypeTable`)
  or one it imports exposed. `type Label a = Mk a ; f : Label a -> a ; f (Mk 5)` prints
  `5` (`labeluser_type`); before the fix the signature compiled as the BUILTIN and the call
  failed `cannot unify … with Label a`.
- **The term** (`Infer.Ctx.labelBuiltin`): a module declaring a constructor named `Label`
  keeps `Label "x"` as that constructor, in the checker AND in the phase-2 rewrite (which
  carries the flag in the `SiteMap`). `type Tag = Label String` now reads `"x:y"`
  (`labeluser_ctor`) where A7b had one constructor with two meanings by
  literal-vs-variable — and the rewrite would have turned the value into a bare String.

The stated limits: a bare `Label` (no argument) is never the builtin (arity is still the
discriminator, which is what keeps the checker's own nullary `type Label`), and a type
`Label` reached ONLY through `import X exposing (..)` is not seen (a wildcard import does not
populate the bare-type table — the same limitation the alias table has).

### 12.3 A live guard is recorded as live (F3)

`Unify.bindVar`'s `isLabelValue` arm is REACHABLE from source — `f : Label a -> Box a -> Int`
applied to `Box 5` errors `cannot unify number with x` through that exact arm — so the
comment in `Unify.elm`, the `TestMain` row's comment and A7b's result node are corrected:
deleting that guard would let a `KType` variable be BOUND to a label value.

### 12.4 The four nice-to-haves

- The dead `Label expects a string literal` arm is GONE rather than reachable: the shape test
  and the extraction are now one function (`Infer.labelLiteralName` returning `Maybe String`),
  so no arm can be unreachable.
- `getField`'s claim is corrected (§11.2): the record's head label must UNIFY with the
  label's index — a plain literal works, and the field need not be at the head.
- `Env.convertLabelType`'s claim that a malformed `Label Int` is refused by `bindVar`'s kind
  guard is FALSE and now says what is true: the signature is ACCEPTED as a phantom and only
  a USE is refused (`cannot unify Int with x`).
- The `KLabel`/`KType` clash now names the kinds: `cannot unify a with a` became
  `cannot unify a with a (kind mismatch: a value type variable vs a label variable)`.
- `Prelude.getField`'s `[] -> []` arm is now a LOUD trap (`1 // 0`) instead of a wrong-typed
  value: unreachable while `getFieldScheme` requires the head label, and silent corruption if
  that precondition is ever relaxed.
- §11.4's `There` "recorded limit" is corrected to what the review measured: DEAD CODE, and
  `read` is uncallable (see §11.4).
