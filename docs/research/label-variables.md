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

**One thing this file no longer has to guess at: a label binder's LICENCE is `Γ`, and that
much is mechanized.** The L1d binder (`row-gadt-calculus.md` §9.8) carries its label as the
residual lambda's own name and checks its body at the environment EXTENDED with that label
(`SType.bind`, `THasCode.clam`), so a reference to a bound label is an ordinary variable
lookup and `clam_hygienic` proves every free reference of a binder's body is that binder's
label, an outer environment variable, or a deeper binder's — nothing else. That is the
licence half of the question settled. The **kind** half is NOT: whether a label may be a
type-level VARIABLE (`Label l` with `l` a kind-`Label` variable, the A7a rule) stays open, as
the paragraph above says — the binder's label is a `String` term, and no rule here quantifies
over labels.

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
(§11.2's shape). **SUPERSEDED TWICE — see §14.9, the fix that landed.** This subsection's
claims were measured on the pre-w151 compiler (`785c3e79`), and §14.6 then measured that
on `b0f3cbd` `read` WAS callable at a concrete witness. That is not true of the tree
either: on `main` @ `d3085ef` a row-tail alias applied to a bare variable expands
CONNECTED, so the FSM's alias-spelling `read` is REFUSED at its own declaration (gate row
`aliasrow_readl`), and the INLINE A7b shape compiles clean but has no call at a concrete
record — `read (Label "l") (Here (Label "l")) { l = 7, n = 1 }` errs `missing field l`
(probe `s1`). A read at a concrete record is a SHAPE on this tree, as this subsection said
of its own tree, for a different reason. The `There` arm is the PRE-A7b shape (`read lbl rest rec`, the record passed
unchanged), and it is **DEAD CODE, not a pre-A7b "recorded limit"**: the A7b review
MEASURED (17 program shapes) that `There` cannot be applied to any constructed witness and
`read` cannot be called AT ALL — a `Has l t rho`-typed parameter cannot receive a
constructed witness, because `There`'s `{ k : s | rho }` result index meets a non-empty
record outside branch mode and hits `bindVar`'s `v.kind /= KType` wall (the same wall
`rowgadt_hget_bare` pins). So BOTH arms of `read` are type-checked dead code, the gate's
`open:42` comes from `readFrom`, and a regression in `read`'s RUNTIME cannot be seen by the
gate — only in its typing. Falsifier for anyone who doubts it: any program that calls
`read`; every shape tried is refused (`cannot unify a with {l:a| b}` pre-w151, `missing
field l` on `main` @ `d3085ef` — probe `s1`).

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

---

## 13. D3 and D4 — the two refusals L1b recorded, diagnosed

The L1b unit recorded three compiler refusals as D-items and did not patch any of them
(`handoff-l1b-result`). D2 — `There` cannot be constructed against a concrete row — is
analysed in §1/§11.4 and is referenced here, not redone. This section diagnoses the other
two: **D3**, a `Let`-style constructor over an EXTENDED ROW refused as a kind mismatch, and
**D4**, `getField` unable to sit behind a generic environment. Neither is fixed here; each
gets its mechanism, its smallest fix shape, and the soundness question that fix raises.

Provenance and method. Tree `main` @ `c1013e9`, worktree `w147`. `compiler.js` was rebuilt
from THIS `src/` through the seam (`ELM_HOME` on a /tmp copy of `.elm-cache`) and is
**byte-identical** to the main checkout's (MEASURED: `cmp` → no difference), so the probes
ran on the pristine checker; `vendor/qbe` was built with `make`. Every verdict below is
`QBE=1 QBE_ENTRY=<M>.main node run.js <f>.elm <f>.ssa` run from `osier-compiler/`, and the
**verdict is the `.ssa` PAYLOAD, not the exit code**: `node run.js` exits **0** for a refused
program and writes `err type error at …` into the output file (MEASURED on D3_1: exit 0,
file begins `err type error at 15:5: …`). Probe sources are in `/tmp/d34/`; each is one
module, and the differing line is named in the tables.

### 13.1 D3 — `Let : Label k -> Expr env Int -> Expr ({ k : Int | env }) a -> Expr env a`

#### 13.1.1 The programs

The DSL is L1b's, reduced to what the probes need:

```elm
type Has l t rho
    = Here : Label l -> Has l t { l : t | rho }

type Expr env a
    = Lit : Int -> Expr env Int
    | Var : Label l -> Has l Int env -> Expr env Int
    | Let : Label k -> Expr env Int -> Expr ({ k : Int | env }) a -> Expr env a
```

| probe | what differs | verdict (verbatim) |
|---|---|---|
| `D3decl` | the three declarations only, `main = 0` | **compiles** (`type :val = align 8 { l }`, no `err`) |
| `D3_1` | `prog : Expr {} Int` / `Let (Label "y") (Lit 7) (Lit 3)` | `err type error at 15:5: cannot unify a with a (kind mismatch: a row variable vs a value type variable)` |
| `D3_3` | the same, prefix spelling `Expr ({ env | k : Int }) a` | `err type error at 15:5: cannot unify a with a (kind mismatch: a row variable vs a value type variable)` |
| `D3a` | `Let (Label "y") (Lit 7) (Var (Label "x") (Here (Label "x")))` over `{}` | `err type error at 15:5: cannot unify a with a (kind mismatch: a row variable vs a value type variable)` |
| `D3b` | the same over `{ x : Int }`, body `Add (Var (Label "y") …) (Var (Label "x") …)` | `err type error at 16:5: cannot unify a with a (kind mismatch: a row variable vs a value type variable)` |
| `D3c` | `eval`'s `case e of … Let _ n body -> eval n + eval body` | `err type error at 17:9: cannot unify a with a (kind mismatch: a value type variable vs a row variable)` |
| `D3ctl` | **NO LABEL ANYWHERE**: `type Box rho a = One : a -> Box rho a` and `Two : Box rho a -> Box { k : Int \| rho } a`; `prog : Box {} Int` / `Two (One 5)` | `err type error at 10:5: cannot unify a with a (kind mismatch: a row variable vs a value type variable)` |
| `K3` | **no extended row at all**: `type Expr env a = Lit : Int -> Expr env Int`; `g : Expr rho Int -> Has l Int rho -> Int`; `h w = g (Lit 7) w` | `err type error at 18:5: cannot unify a with a (kind mismatch: a row variable vs a value type variable)` |
| `K1` | `litProg : Expr {} Int` / `Lit 7` (alone) | **compiles** |
| `K2` | `f : { rho | n : Int } -> Expr rho Int -> Int` / `f { n = 1 } (Lit 7)` | **compiles** |

Two controls carry the diagnosis. `D3ctl` removes every `Label` from the program and the
SAME kind mismatch survives, so D3 is **not a label problem**. `K3` removes the extended
row entirely and the SAME mismatch survives, so D3 is **not the extended row either** —
what it needs is one `KRow`-kinded use of the parameter and one `KType`-kinded use of it,
unified as bare variables.

#### 13.1.2 The rule

`ctorScheme` gives each constructor's scheme. Its `ctx0` pre-binds exactly two sets of
names before `convert` runs: the **row-tail** names of THIS constructor's own annotations
(`collectRowTailNames`, `Type/Env.elm:315-327`) at `KRow`, and the **label** names
(`labelNames`, `:337-377`) at `KLabel`. Everything else falls through to first use
(`typeVar`, `Env.elm:2056-2066`), and the DEFAULT result path kinds the ADT's generics
`KType` (`makeGeneric`, `Env.elm:408-415`, called at `:396-404`) [M].

The ADT-level kind table already exists — `collectFileTypeKinds` (`Env.elm:651-…`) walks
EVERY constructor's annotations and records `Expr`'s parameter kinds — and `ctorScheme`
already reads it into `paramKinds` (`:337-338`). But it uses that table for **one** thing:
filtering the generics that are `KLabel` (`fromGenerics`, `:345-360`) [M]. A `KRow`
parameter is never pre-bound from the table; only a record tail spelled in *this*
constructor's own annotation can make it `KRow` [I, on the M read].

#### 13.1.3 The mechanism

For the DSL's `Expr env a`, `collectFileTypeKinds` records `env` as `KRow` — `Let`'s own
result annotation has `{ k : Int | env }`, a record tail [M: `Env.elm:651-…`]. Then:

- `Let`'s scheme: `ctx0` pre-binds `env` `KRow` from `rowTailNames`, so its `Expr env Int`
  and `Expr ({ k : Int | env }) a` are `KRow` [M: `Env.elm:379-392`].
- `Lit`'s scheme: no record tail in `Int -> Expr env Int`, no label; `env` reaches the
  DEFAULT result and `makeGeneric` makes it `KType` [M: `Env.elm:396-415`].

So **one ADT parameter has two kinds across its own constructors**. Applying `Let` to a
`Lit` unifies `Expr env_KRow Int` (the parameter) with `Expr env_KType Int` (the argument),
`unifyGeneral`'s `( TVar, TVar )` arm calls `unifyVarVar`, and `sameKindUnifiable`
(`Type/Unify.elm:412-420`) admits only `KType~KType` and `KLabel~KLabel`; the `KRow~KType`
pair is `CannotUnify`, which `kindNote` (`:1084-1101`) renders
`cannot unify a with a (kind mismatch: a row variable vs a value type variable)` [M].

The failure is **order- and shape-sensitive**, which is what made it look like a row or
label problem:

- `K1` compiles: `Lit 7 : Expr {} Int` binds the `KType` `env` to a `TRecord` — `bindVar`
  refuses a non-`KType` variable a value of the wrong shape (`:515-521`), but a `KType`
  variable may bind a record [M/I].
- `K2` compiles: when a record-typed argument is unified FIRST, the `KRow` variable is
  already zonked to a `TRecord` by the time it meets the `KType` one, so the var-var kind
  test is never reached and `bindVar` binds the `KType` side to the record [M/I].
- `K3` fails: nothing zonks the row first, so the two bare variables meet and the kind test
  fires. That is the minimal reproducer, and it has no `Label`, no extended row, and no
  GADT case.

The extended row is the **trigger**, not the cause: it is the only place in this DSL where
the ADT's row parameter appears at a record-tail position, i.e. the only reason one
constructor's `env` is `KRow` while its siblings' is `KType`.

#### 13.1.4 The fix shape, and its soundness

**Smallest fix.** In `ctorScheme`, pre-bind EVERY ADT generic at its `paramKinds` kind
before `convert` runs — the same fold `ctx0` already does for `KLabel`/`KRow`, with the
table's `KType`/`KRow`/`KLabel` entries instead of the two hand-built lists
(`Env.elm:337-392`). `paramKinds` is already computed and already padded to the generic
count (`:350-357`); the change is to use it for all kinds, not only the `KLabel` filter.
After that, `makeGeneric`'s `typeVar KType` finds the existing `KRow` variable and first-use
wins returns it (`Env.elm:2056-2066`), so every constructor of an ADT agrees with the ADT's
declared parameter kinds. Roughly three lines, no new abstraction, no new kind.

**Does it accept the sound cases?** For `D3_1`: `Lit`'s `env` becomes `KRow`; `arg2`'s
`Expr env_KRow Int` aliases with `Let`'s `env_KRow`; `arg3`'s `Expr env3_KRow Int` meets
`Expr ({ k : Int | env }) a` as `( TRecord, TVar KRow )`, `bindRowVar` binds `env3` to the
extended row, and the result `Expr env Int` meets `Expr {} Int`, binding `env := {}` — the
construction types, with `k` still a flex label variable committed (if at all) by the
body's actual label, exactly the §4.2 commit discipline [I, on the M rules]. For `K3` the
two sides are then both `KRow` and alias through `bindRowVar`'s `( [], RVar b )` arm [I].

**Soundness.** (a) *No label escape*: `KLabel` handling is untouched — the table's `KLabel`
entries are what `fromGenerics` already used, and `bindVar`'s `KLabel` arm (`Unify.elm:493-513`)
still refuses a rigid label and still refuses any non-`TLabel` value. (b) *No read through an
unrefined row*: `KRow` is a RESTRICTION, not a licence — a `KRow` variable may only be bound
to a `TRecord` (`bindVar`'s `v.kind /= KType` guard, `:519-521`), a rigid row tail still
refuses specialization (`bindRowVar`, `:654-…`; `rewriteLiteral`'s rigid-tail arm,
`:808-…`), and the kind change adds no new way to discharge a row equation, so tier_R's
"a ROW equation never discharges" (`lean/Typing.lean:459-461`) is untouched. (c) *The real
risk is the other direction*: the change is a **tightening**. An ADT whose parameter is used
at a record-tail position in ANY constructor now has that parameter `KRow` in ALL of them,
so an instantiation at a non-record type (`Expr Int Int`) becomes a kind error where today
it type-checks by binding a `KType` variable to `Int`. That is the correct reading, but it
is a behaviour change over the corpus and the fix unit must gate it, not assume it.

**Warning for the fix unit.** Do not "fix" the probe by changing the constructors' row
shapes. `D3ctl3` — the same DSL with `Lit : Int -> Expr ({ m : Int | env }) Int`, i.e. both
constructors extending the row — moves the failure to row unification instead
(`err type error at 15:5: cannot unify a with {m:Int| a}`) and is NOT evidence about the
kind fix; the oracle is the ORIGINAL shapes (`D3_1`, `D3a`, `K3`).

### 13.2 D4 — `getField : Label l -> { l : t | rho } -> t` behind a generic environment

#### 13.2.1 The programs

`getField`'s scheme is `poly [l:KLabel, t:KType, rho:KRow] (Label l -> { l : t | rho } -> t)`
(`Type/Builtins.elm:134-142`): the record's HEAD field is the SAME label variable as the
argument [M].

| probe | program (the differing line) | verdict (verbatim) |
|---|---|---|
| `D4h` | `f : type l rho. Label l -> { l : Int | rho } -> Int` / `f lbl r = getField lbl r` | **compiles** |
| `D4Q` | `f : type l. Label l -> { l : Int } -> Int` / `f lbl r = getField lbl r` | **compiles** |
| `R2` | `read : type l t rho. Label l -> Has l t rho -> { l : t | rho } -> t` / `read lbl w e = getField lbl e` (§11.2) | **compiles** |
| `D4P` | `f : type l. Label l -> { m : Int } -> Int` / `f lbl r = getField lbl r` — record head is a LITERAL | `err type error at 5:5: type variable a is rigid (from the signature) and cannot be unified with {m:Int}` |
| `D4R` | the same without the `type l.` binder: `f : Label l -> { m : Int } -> Int` | `err type error at 4:1: annotation is too general: the definition specializes a type variable the annotation promises to keep general` |
| `D4L` | the DSL with a CLOSED row: `eval : Expr { l : Int } Int -> { l : Int } -> Int` / `Var lbl _ -> getField lbl r` | `err type error at 19:13: type variable a is rigid (from the signature) and cannot be unified with {l:Int}` |
| `D4M` | the same with a rigid tail: `{ l : Int | rho }` (free `rho`) | `err type error at 19:13: … cannot be unified with {l:Int| a}` |
| `D4D` | the same as D4M but `getField (Label "l") r` — a LITERAL label | **compiles** |
| `D4A`/`D4B` | `getField (Label "l") r` with no case / in a case | **compile** |
| `D4d` | the twin's shape: `eval : type env a. Expr env a -> env -> a` / `Var lbl _ -> getField lbl r` | `err type error at 19:13: type variable a is rigid (from the signature) and cannot be unified with {a:b| c}` |
| `D4g` | the witness-cased twin: `eval : type env. Expr env Int -> env -> Int` / `Var lbl w -> case w of Here _ -> getField lbl r` | `err type error at 21:21: … cannot be unified with {a:b| c}` |
| `D4e` | `read : type env. Label l -> Has l Int env -> env -> Int` / `read lbl w e = getField lbl e` | `err type error at 8:1: cannot unify a with a (kind mismatch: a value type variable vs a row variable)` |
| `D4b` | the same with `rho` instead of `env` and result `t` | `err type error at 8:1: cannot unify a with a (kind mismatch: a value type variable vs a row variable)` |

#### 13.2.2 The rules

1. **The builtin's scheme** (`Type/Builtins.elm:134-142`) makes the record's head label the
   SAME variable as the label argument. Unifying it with a concrete record whose head field
   is a LITERAL therefore asks `rewrite` to expose a label VARIABLE in that row
   (`Unify.elm:764-800`), whose `LVar` arm COMMITS the variable to the head field's label
   (`bindLabel`, `:564-580`) — the §4.2 commit discipline [M].
2. **A rigid label may not be committed**: `bindVar`'s `KLabel` arm returns `RigidVar` when
   the variable is rigid (`Unify.elm:493-513`). `rewrite` turns that into `RigidLabelE`, and
   `unifyRow` re-wraps it as `RigidVar v (TRecord r2)` (`:611-612`), which `describe`
   renders `type variable a is rigid (from the signature) and cannot be unified with {m:Int}`
   — the record, not the label, is what the message names [M].
3. **A rigid non-record variable may not become a record**: when the record argument's type
   is a bare variable, `bindVar`'s rigid guard (`:529-543`) refuses, producing the same
   message with the variable's name (`{a:b| c}` in D4d/D4g) [M].
4. **The branch's captured row equation is not consulted at an application.** Inside a
   `case` branch, matching `Here` captures `env ~ { l : Int | rho }` as a delayed equation
   (`Unify.unifyBranch`, `:290-294`, capturing through `pushEq`, `:94-98`). Record SELECTION reads that store
   (`Infer.unifyMOrDischarge`, `Infer.elm:447-473`, via `Unify.dischargeRow`, `:218-240`).
   An APPLICATION did not: `inferApp` unifies through `unifyUseM`
   (`Infer.elm:1079`, `:393-440`), whose `RigidVar` recovery called `dischargeType` only —
   and `dischargeType` deliberately returns `Nothing` for a `TRecord` body, because a row
   equation must not discharge at a RESULT (`Unify.elm:136-160`) [M]. **D4's fix (this unit)
   adds the USE-site reader**: on `dischargeType = Nothing`, `unifyUseM` tries
   `Uni.dischargeRecord` (`Unify.elm:165-186` — the first equation on a KTYPE variable whose
   zonked body is a `TRecord`) and re-checks the two sides with that body one-way substituted
   (`useDischarge`, `Infer.elm:447-479`), after `freezeBody` (`:485-487`) has marked every
   free variable of the body rigid. The RESULT rule is untouched — that is what keeps
   `tier_R`'s seat.

**Update (A5 U2, `main` @ `e28f9c1`).** The kind guard these rules cite
(`Type/Unify.elm:470-473` in this section's numbering) is `bindVar`'s
`kindAdmitsBinding` test at `Type/Unify.elm:711`, with the predicate at `:767-781`:
A5 added a **`KArrow` branch** — a `Type -> Type` variable binds ONLY a bare
`TCon _ []` or a same-kind variable — and the `KRow`/`KLabel` branches are unchanged,
so rules 2-3 read as written. The constructor-variable surface that branch serves is
`docs/hkt.md`.

#### 13.2.3 The mechanism

D4 is **the builtin's selection precondition meeting rigidity**, in two measured variants,
plus one shape that only LOOKS like D4.

**(i) The record's type is a bare rigid variable** (`D4d`, `D4g`; the twin's shape). `env`
is `Expr`'s index, and `Expr`'s `env` parameter is `KType` in this DSL (`Var : Label l ->
Has l Int env -> Expr env Int` never puts `env` at a record tail, so
`collectFileTypeKinds` records no `KRow` for it). `getField` needs `{ l : t | rho }`; the
argument is `TVar env` and `env` is rigid (a `type … .` binder), so `bindVar` refuses to
turn it into a record (rule 3). The witness `Has l Int env` is a VALUE, and in the
un-cased form (`D4d`) nothing refines `env` at all; in the cased form (`D4g`) the `Here`
branch DOES capture `env ~ { l'' : Int | rho'' }`, but the application path never reads the
store (rule 4). **This is the mechanism the L1b twin hit**, and it is why the twin keyed its
run-time environment by NAME: a name is a `String` the term carries, while a field read
needs the checker to know the row.

**(ii) The record's head is a LITERAL and the label is a VARIABLE** (`D4P`, `D4L`, `D4M`,
`D4f`). Even with a record in hand, the commit goes the wrong way: the label term's index is
a variable (a constructor's existential, rigid inside its branch — `inferCaseClause`'s
skolemization — or a signature's `type l.` binder) and the record's field is a literal, so
`rewrite` must bind the rigid label to that literal, which rule 2 refuses. `D4L` shows the
row TAIL is irrelevant (a CLOSED record fails identically), and `D4D`/`D4A` show a literal
label is fine: the crux is the variable-vs-literal direction. With a FLEX label the commit
succeeds but the checker then refuses the signature as `annotation is too general`
(`D4R`) — the body specialized a variable the annotation promised to keep general.

**(iii) The shape that works, and why.** `D4h`/`D4Q`/`R2` compile because the record's head
field IS the same label variable as the argument: the §12.1 surface rule makes `{ l : Int |
rho }`'s field a label variable when the annotation names `Label l` AND the prefix binds
`l` (`Env.labelTermBinders`, `:924-935`; applied in `signatureScheme`, `:470-483`). Nothing
is committed, so no rigidity is touched. §11.2's `read` is exactly this shape.

**(iv) The kind mismatch at the signature** (`D4e`, `D4b`) is a SEPARATE wall and is not D4:
a function parameter whose type is a bare `KRow` variable is refused at the declaration
(`cannot unify a with a (kind mismatch: a value type variable vs a row variable)`, at the
signature line), because the parameter's fresh variable is `KType` and the signature's is
`KRow`. `f : type rho. rho -> Int` compiles when `rho` is `KType` (nothing in the annotation
makes it a row); the moment `Has l Int env` kinds it `KRow`, the parameter cannot be
written. A D4 fix that wants `env -> a` spelled at a row position must fix this too (see
13.2.5).

#### 13.2.4 The fix shapes, and their soundness

**A. Discharge at the application — IMPLEMENTED as `R-APP-RECORD-DISCH`, and MECHANIZED
(Q1) as `HasType.appRecordDisch`.** The rule is
stated in `row-gadt-calculus.md` §2.4 as IMPLEMENTED + MECHANIZED; this paragraph
records the shape as BUILT and corrects what this section originally said about it.

`unifyUseM`'s `RigidVar` recovery (`Infer.elm:415-432`) tries `Uni.dischargeRecord`
(`Unify.elm:165-184`): the FIRST equation on a **KType** variable whose zonked body is a
`TRecord`; the use is re-checked with the argument one-way replaced by that body
(`useDischarge`, `Infer.elm:447-467`), the same `replaceVar` coercion the type-equation path
already uses. Nothing is bound and no equation is pushed.

**The crux this section originally stated is WRONG, corrected by measurement** (D4g's store,
instrumented copy of main @ d0912eb; the verdict unchanged, `err type error at 21:21`):
`D4B.target: "v0T!"`, `D4B.eqs: [("v0T!","{L7!:Int|v11R}")]`, `D4B.rigid: [0,7]`,
`D4B.reunify: "OK"` — the store holds ONE equation, target `env` (KType), body a RECORD whose
head label `l` is rigid and whose tail `rho'` is FLEX (Here's `rho` is a DETERMINED
quantifier the capture left free), and the wanted label IS that same variable (the first
argument aliased `getField`'s fresh `L` to it). The forced re-unify of the two zonked sides
is `OK` with no further obstacle. So there is NO label equation in D4g, "the label compared
modulo the store" is NOT needed, and no label rule was added: the two-DISTINCT-rigid-labels
shape (`ADV5`) stays refused, correctly, because nothing equates `l` and `l2`.

**The bare rule is UNSOUND, and the FREEZE is what makes it sound.** Run on a global
unifier over the equation's body, the body's FLEX tail absorbs a wanted field the branch
does not license: `ADV7` (`getField (Label "x") r` under `env ~ { l : Int | rho' }`) was
ACCEPTED and the well-typed call `eval (Var (Label "l") (Here (Label "l"))) { l = 1 }`
TRAPPED at run time (`qbe-rt: division by zero: `// 0` has no i64 value`, `Prelude.getField`'s
loud missing-field arm). The fix is `freezeBody` (`Infer.elm:485-487`): every variable free
in the body — head label, field types, row tail (`Env.freeVars`, `Env.elm:1616`) — is marked
RIGID before the re-unify, so only the wanted side's own fresh variables bind and the
flex-tail extension is refused. With the freeze `ADV7` is `err … cannot be unified with
{a:Int| b}`. The marks are PERMANENT for the branch's remainder (the ids are pattern-fresh
and occur only in the equation).

**Why the calculus does not have this shape** (`row-gadt-calculus.md` §2.8's third class):
the captured body's tail is a DETERMINED quantifier that the capture could not determine —
Here's `rho` is free in the constructor's result `{ l : t | rho }`, so R-EXISTS does not
rigidify it, but the capture's determining position is the bare KType variable `env`, which
it cannot bind. "determined ⇒ flexible" assumes the capture CAN determine.

**Does A accept the sound cases?** MEASURED, all 35 `/tmp/d34/*.elm` probes before/after: the
ONLY verdict that moves is `D4g` (refused -> compiles); `D4d` stays refused (no `Here` case,
no equation), `D4P`/`D4L`/`D4M`/`D4f`/`D4f2`/`D4j`/`D4k`/`D4N` stay refused on the LABEL,
`D4R` stays `annotation is too general`, `D4b`/`D4e`/`D4c` stay the signature kind mismatch,
`D4h`/`D4Q`/`R2`/`D4D`/`D4A`/`D4B`/`D4f1`/`K1`/`K2` still compile — every other probe
BYTE-IDENTICAL.

**Soundness of A.** The equation it reads is the branch's own GADT refinement, established
by the constructor the `case` matched; the discharge is branch-local (the store is dropped at
branch end, `dropEqsFrom`), it binds nothing globally, and it can only be used where the
branch's equation, with its free variables FROZEN, still re-unifies with the wanted type — a
wanted field the body does not name is refused (`ADV7`), and a wanted label the body does not
carry is refused (`ADV5`). *No read through an unrefined row*: no equation -> the call still
fails. *No result escape*: this is not a RESULT discharge — the row-body exclusion in
`dischargeType` and `unifyResultM`'s steps are untouched, so the refined record returned at a
signature row variable (`ADV3`) or through a wildcard sibling (`ADV4`) is still refused.
*tier_R*: the use-discharge sits BEHIND the ambient-store boundary of §9.3 — the typed
quote's body is checked with `uni.eqs` swapped to the ambient store (`inferTypedQuote`,
`Infer.elm:983-1004`), so the branch's equation is not visible inside a template and `ADV1`
is refused BY NAME (`CodeResult tier_R`).

**B. No compiler change: spell the row.** `D4h`/`D4Q`/`R2` are the same call with the
record's type written `{ l : t | rho }` and the label a signature binder. For the twin that
is a design constraint, not a workaround: the environment index would have to be a record
type with a NAMED head label (so the label is a signature binder), rather than a bare row
variable with the label existentially quantified by the ADT. L1b's name-keyed twin is the
honest consequence of keeping `Expr env a` row-indexed.

**C. Rejected: a bare-row scheme.** `getField : Label l -> rho -> t` with the side
condition "`rho` exposes `l`" is not expressible in this HM: the obligation would have to
be deferred to a predicate/solver layer, and implementing it as plain unification would
bind the row variable to *a* record containing the label at every call — the guess the
equation store exists to avoid, and a way to read a field the value may not have. That is
A3/R2's terrain (§7), not a small fix.

#### 13.2.5 A related finding (D4'): a bare row-variable parameter

`D4e`/`D4b` measure a wall that is independent of `getField`: a function parameter whose
type is a bare `KRow` variable is refused at the signature with a kind mismatch, because
`Infer` gives the pattern variable a fresh `KType` variable and unifies it with the
signature's `KRow` one. The sound shape is to convert a bare `KRow` variable in a VALUE
position as `{ | rho }` — the record whose row is that variable, which is what a row
variable denotes in value position. It restricts nothing (`bindRowVar`'s guards are
unchanged) and it makes `D4b`'s signature well-kinded; the body would then report the
honest `RigidVar`/`UnboundLabel` (the record's row has no fields), which is fix A's
business. Worth its own unit, and not needed by D4g's shape (whose `env` is `KType`).

### 13.3 The oracle list a fix unit inherits

Each row is one run of `QBE=1 QBE_ENTRY=<M>.main node run.js <f>.elm <f>.ssa`, verdict read
from the `.ssa` payload.

**Status 2026-11-25, main @ 7d4a109: D3's fix landed as 785c3e7 and D4's fix A landed as
`R-APP-RECORD-DISCH` (this unit). The D3 rows below are CORRECTED from the landing's own
measurement (handoff-d3b-result) — two of them were projections that the measurement
refutes — and the D4 rows are this unit's before/after run over all 35 `/tmp/d34/*.elm`
probes.**

| for | probe | verdict (MEASURED at 7d4a109) |
|---|---|---|
| D3 | `D3_1` | compiles ✓ (the extended-row `Let` with a `Lit` body) |
| D3 | `D3a` | **still REFUSED: `err type error at 14:1: missing field x`**, for a kind-INDEPENDENT reason — the body reads label "x" under a `Let (Label "y")` (a committed-literal clash). The y-spelling of the same shape compiles. The old "compiles" was a PROJECTION. |
| D3 | `K3` | **still REFUSED: `err type error at 18:5: cannot unify a with a (kind mismatch: a row variable vs a value type variable)`** — K3's own file declares `Expr env a` with NO row-tail use of `env`, so the ADT table kinds it `KType`; its `KRow` comes only from the signature. The old "compiles" assumed the full DSL's table. |
| D3 | `K1`, `K2` | still compile ✓ |
| D3 | `D3c` | now COMPILES (the GADT `eval`) |
| D3 | `D3ctl` | `err … missing field k` (no label term exists to commit `k` — correct) |
| D3 | the `KLabel`/`KType` unit row (`src/TestMain.elm:1178-1188`) and a source probe `f : Label l -> l -> Int` | unchanged: `cannot unify a with a (kind mismatch: a value type variable vs a label variable)` — the fix did not weaken the kind test |
| D3 | `D3decl` + the whole elm-fixture gate | green at the landing: `PASS=310 FAIL=0`, corpus 166/166 byte-identical |
| D4 | `D4g` | COMPILES ✓ (the witness-cased read through the branch's row equation — the one probe whose verdict moves) |
| D4 | `D4d` | STILL refused `is rigid (from the signature) … {a:b| c}` (no `Here` case, no equation) |
| D4 | `D4P` | STILL refused `… {m:Int}` (a rigid label cannot be committed to a literal head) |
| D4 | `D4L`, `D4M`, `D4N`, `D4f`, `D4f2`, `D4j`, `D4k` | STILL refused on the LABEL (`… {l:Int}`, `… {l:Int| a}`, `… {m:Int| a}`) — unchanged |
| D4 | `D4Q`, `D4h`, `R2`, `D4A`, `D4D`, `D4B`, `D4f1`, `K1`, `K2` | still compile ✓ |
| D4 | `D4R` | STILL refused `annotation is too general: the definition specializes a type variable the annotation promises to keep general` |
| D4 | `ADV7` (the absorb) | STILL refused, message MOVES: `… cannot be unified with {a:Int| b}` — the freeze's refusal (§13.2.4); without the freeze the program COMPILES and TRAPS |
| D4 | `ADV3`/`ADV4`/`ADV5` | STILL refused; messages move `{x:Int| a}`/`{a:b| c}` -> `{a:Int| b}` |
| D4 | `ADV1` | refused BY NAME: `CodeResult tier_R` (the ambient-store boundary, §9.3) |
| D4 | `ADV6` (the KRow twin) | unchanged `… {y:Int| a}` — the KType restriction |
| D4' | `D4b`, `D4e`, `D4c` | still refused `cannot unify a with a (kind mismatch: a value type variable vs a row variable)` — the `{ | rho }` conversion is a separate unit |

### 13.4 What this section does not settle

- **Both fixes are now implemented** — D3's as 785c3e7, D4's fix A as this unit
  (`R-APP-RECORD-DISCH`, doc-stated in `row-gadt-calculus.md` §2.4, NOT mechanized). The
  soundness paragraphs above are still arguments from the code plus the measured oracle
  rows, not proofs; the calculus needs a new `HasType` constructor (and a `Label` syntactic
  category) before the record-bodied use-discharge is a theorem. The freeze (§13.2.4) is the
  implementation's side condition and the ADV7 row is its guard.
- **The commit discipline's non-principality is unchanged.** D3's fix does not make label
  variables principal; `D4R`'s `annotation is too general` is the same ambiguity seen from
  the signature side, and a fix unit must decide whether that message should name the label
  commit instead.
- **`--interpret` and the QBE path disagreed on one probe file** (MEASURED: an earlier
  `D3a` whose `Here` lacked its label argument printed `0` under `--interpret` while the
  QBE path wrote `err type error at 15:30: cannot unify D3a.Has x Int a with Label a -> Has
  a b {a:b| c}`). The corrected file reports the same error on both. Nothing here depends
  on that difference, but the lesson is on record: **the QBE path is the authority**, and
  `node run.js`'s exit code is not a verdict.

---

## 14. D2 — the `There` second wall, diagnosed: it was `bindVar`'s kind guard on a
FLEX row variable, and w151 dissolved it

§1/§11.4/§13 left D2 open: "composing `There Here` against a concrete two-field row
refuses `cannot unify a with {l:a| b}`, undiagnosed". This section closes it, and the
answer is that **the wall is no longer live on this tree**: it was the `bindVar` kind
guard refusing a FLEX `KRow` variable bound to a `TRecord` OUTSIDE branch mode, and
**w151 (785c3e79, "D3b: the ADT-level kind fix", 2026-11-25) removed that path
incidentally** while fixing D3. D2 was never fixed by name and no record updated
§1/§11.4/§13's pointer. One part of D2 did NOT dissolve and is now the more important
finding: the same arm accepts calls whose witness the record cannot satisfy, and the
accepted program halts at run time (§14.7). **THAT HOLE IS NOW CLOSED** — the row-tail
alias fix landed on `main` @ `d3085ef`; §14.7 keeps the measurement, §14.8 the rows, and
§14.9 the mechanism, the soundness enumeration and what is still open.

Provenance and method. Tree `main` @ `b0f3cbd`, worktree `w407`. Two compilers were
built, each from its own tree, through the seam (`ELM_HOME` on a copy of `.elm-cache`
on the workspace fs): the CURRENT tree (`compiler.js` 3,273,360 B) and **pre-D3b**
`d0912eb` = `785c3e79^` in a scratch worktree (`compiler.js` 2,509,585 B). Every
verdict is `QBE_ENTRY=<M>.<e> node run.js <f>.elm <f>.ssa` from `osier-compiler/`, and
**the verdict is the `.ssa` PAYLOAD** (`err type error at …`), never the exit code
(which is 0 for a refusal). Probes are in `/tmp/d2o1/`; the DSL is the §1/§11.4 one,
with `Label` as the BUILTIN (`Label : KLabel -> KType`) — a local `type Label l` shadows
it and changes the verdict (MEASURED: both probes then refuse with a label-vs-value kind
mismatch, which is the A7c F2 rule doing its job).

### 14.1 The verdict in one paragraph

The wall was one unifier arm. `unifyGeneral`'s `( TVar v, TRecord row )` case asked
`bindVar` outside branch mode, and `bindVar`'s first kind guard refuses ANY non-`KType`
variable bound to a value type — records included — so a FLEX row variable meeting a
record was `CannotUnify`. w151 changed the arm to route a FLEX row variable to
`bindRowVar` in BOTH modes (the mirror of the `( t, TVar v )` arm, which already did
it), keeping the `bindVar` refusal for a RIGID row variable. After that, `There Here`
against a concrete row types; before it, it was the recorded refusal. **No label, no
`There` arm shape, and no record-remove was involved**: the same program with every
label LITERAL (`d2_p3`, `d2_p6`) failed identically on the pre-D3b compiler, which is
§1's own reading of the wall, now confirmed at the unifier step.

### 14.2 The probe table, both compilers, verbatim

| probe | what it is | pre-D3b (`d0912eb`) | this tree (`b0f3cbd`) |
|---|---|---|---|
| `d2_p1` | the §1 pa4 shape: `Var (Label "l") (There (Label "k") (Here (Label "l")))` at `Expr { k : Int, l : Int } Int` | `err type error at 19:22: cannot unify a with {l:a\| b}` | **compiles** |
| `d2_p3` | the LABEL-FREE declaration (`There : Has l t rho -> Has l t { k : s \| rho }`), `Var (There Here)`, same row | `err type error at 20:10: cannot unify a with {a:b\| c}` | **compiles** |
| `d2_p6` | rowgadt_lvar's DSL: `Var : String -> Has l a rho -> Expr rho a`, `Var "k" (There Here)`, row `{ k : Int, l : Int }` | `err type error at 19:14: cannot unify a with {a:b\| c}` | **compiles** |
| `d2_p11` | three-deep walk `There (Label "k") (There (Label "l") (Here (Label "m")))` at a three-field row | `err type error at 17:41: cannot unify a with {m:a\| b}` | **compiles** |
| `d2_p12` | a CONSUMER with a rigid tail (`pick : type l t rho. Has l t rho -> Int`) called with a constructed witness | `err type error at 23:11: cannot unify a with {l:a\| b}` | **compiles** |
| `d2_p13` | THE FLAGSHIP'S MISSING HALF: a two-field `{ k : Int, l : Int }` environment, both fields read through `There`, the residual naming them off their label terms | `err type error at 33:27: cannot unify a with {k:a\| b}` | **compiles**, and the js arm RUNS it: `"k+l"`, rc=0 |
| `d2_p14` | the record's own Bool-valued shape, well-typed: read the Bool field `k` out of `{ k : Bool, l : Int }` past `l` | `err type error at 19:22: cannot unify a with {k:a\| b}` | **compiles** |
| `d2_p4` | §1's pa7 control: `g : Has l Int rho -> Has l Int { k : Bool \| rho }`, `g h = There (Label "k") h` | compiles | compiles |
| `d2_p9` | pa7 with the explicit `type rho.` binder | compiles | compiles |
| `d2_p5` | two `Here` reads, no `There` | compiles | compiles |
| `d2_p7` | `Var "k" (There Here)` at `{ k : Bool, l : Int }` with `Var : String -> Has l a rho -> Expr rho a` — genuinely ill-typed (the witness says the row has `l : Bool`, the target says `l : Int`) | `err type error at 17:14: cannot unify a with {a:b\| c}` (the wall, so it does not reach the real error) | `err type error at 16:1: cannot unify Int with Bool` — a REAL type error, not the wall |

The last row matters: the one shape in this set that still refuses on this tree is
refused for a type-correctness reason, and the message names the two field types. It is
not a kind/row artifact.

### 14.3 The exact unifier step, at file:line on this tree

The failing pair, on the pre-D3b compiler, is a **FLEX `KRow` variable against a
`TRecord`**, outside branch mode:

- `Type/Unify.elm:345-377` — `unifyGeneral`'s `( TVar v, TRecord row )` arm.
  - `:346-352` the `rho ~ { | rho }` identity;
  - `:354-374` **w151's arm**: `v.kind == KRow && not (isRigid state v)` -> `bindRowVar`;
  - `:377` the fall-through: `bindVar branch state v (TRecord row)`.
- `Type/Unify.elm:643` `bindVar`; `:661-662` the kind guard
  `else if v.kind /= KType then Err (CannotUnify (TVar v) t)` — the recorded refusal,
  which on the pre-D3b compiler was reached for a FLEX row variable because `:354`'s
  test was `branch && v.kind == KRow`, so any non-branch pair fell to `:377`.
- `Type/Unify.elm:562-566` `sameKindUnifiable` (`KType~KType`, `KLabel~KLabel`) is not
  reached for this pair: the failure is the KIND GUARD, not the var-var test — which is
  why the message has no `(kind mismatch: …)` note.

The pair is produced by the `There`-over-`Here` composition itself: instantiating
`There : Has l t rho -> Has l t { k : s | rho }` at the use gives a FLEX `KRow` `rho`;
the argument `Here : Has l t { l : t | rho }` then meets it as
`( TVar rho, TRecord { l : t | rho' } )`. On this tree that is `bindRowVar` (`:374`) and
the composition types. The pre-D3b refusal's printed row is `{l:a| b}` — Here's own
`{ l : t | rho }` — which is exactly what the message names.

### 14.4 The fix that landed, and what it did not touch

w151's own message says why the arm moved: *"the `( TVar v, TRecord row )` arm called
`bindVar` outside a branch, and bindVar refuses a KRow var bound to ANY value type,
records included — while the mirrored `( t, TVar v )` arm already bound a KRow var to a
TRecord. The fix makes the pair order-independent for FLEX row variables … a RIGID row
var keeps today's `bindVar` refusal and message, which `rowgadt_dup_fewer` pins."*
Three consequences for this diagnosis:

1. D2's wall and D3's wall are the SAME commit's work, seen from two sides: D3's
   ADT-level kind pre-binding made `env`/`rho` `KRow` in every constructor, which is
   what put a row variable into that arm in the first place, and the arm's repair is
   what lets the `There` composition through.
2. The fix is a **relaxation in one direction only** (FLEX), and the rigid case keeps
   its refusal BY DESIGN — so §11.4's "the There arm keeps the pre-A7b shape" is not a
   dead-code artifact of a kind guard any more (see §14.6).
3. **Nothing in §1/§11.4/§13.3 was updated.** §1 still says "undiagnosed … out of A7's
   scope", §11.4 still says the `There` construction wall blocks the FSM's `read`, and
   §13.3's D3 oracle table has no D2 row. This section is the correction.

### 14.5 Is a flex row variable bound to a record SOUND?

The relaxation is the mirror of an arm that already existed, and it carries the same
discipline: `bindRowVar` (`Type/Unify.elm:784`) binds a FLEX row variable to a
`TRecord` and keeps the rigid/flex rules for the TAIL it introduces; a RIGID row
variable still cannot be bound (`:368-373`'s comment and `rowgadt_dup_fewer`'s pinned
message). The kind restriction is unchanged: a row variable's only value is a record
(`bindVar`'s guard still says so for every other path). What the relaxation buys is
**order-independence** — the pair `( TVar v, TRecord row )` and its mirror now agree —
which is a well-formedness property, not a new typing power.

**But the relaxation's neighbourhood is not sound (MEASURED, §14.7; CLOSED, §14.9).** The soundness
question the brief asks for is not "does binding a flex row var to a record admit an
unsound program" — it is "does the row comparison SEE the fields of a row variable that
has been bound to a record, when that variable is used as a row TAIL". It does not, and
that is the one thing in this section that outranks the doc work.

### 14.6 The residual wall, and why §11.4's "dead code" claim is now stale

- **The RIGID row variable bound to a record still refuses**, deliberately, and
  `rowgadt_dup_fewer` pins its message (`cannot unify a with {x:Int| a}`). That is the
  documented FALSE REJECT of the duplicate-label rebuild, not a D2 residue.
- **§11.4's "`read` cannot be called AT ALL" is FALSE on this tree.** MEASURED: the
  FSM's own `read : type l t rho. Has l t rho -> State rho -> t` with
  `State marker = { marker | n : Int }` now ACCEPTS `read Here { n = 1 }` and
  `read (There Here) { n = 3, closed = 42 }` (pre-D3b: `cannot unify a with {a:b| c}` at
  the call, the recorded refusal). Both arms of `read` are therefore reachable and
  typechecked on this tree. What §11.4 measured was the pre-w151 compiler.
  **AND SUPERSEDED AGAIN by §14.9:** on `main` @ `d3085ef` both of those calls are
  REFUSED — the declaration itself is refused first (`aliasrow_readl`), because its body
  reads a literal field the witness's label does not name. The paragraph above is true of
  `b0f3cbd`; the refusal is the fix working, not a regression.
- **The record-REMOVE blind spot (§11.4's second half) is untouched** and is a
  different mechanism (`Record.remove` reads the ZONKED row, so a branch-captured
  equation is not spliced into it). w151 did not change it; this section did not
  re-measure it.
- The three stale claims above live in `examples/research/fsm/door.elm:84-115` (the
  "DEFINABLE and CALLABLE … prints 7" comment), §11.4, and `examples/research/README.md`'s
  FSM section. All three are corrected by U2 (§14.9's landing): `door.elm`'s `read` is now
  the A7b inline shape with the measured truth in its comment, and §11.4 carries a
  pointer here.

### 14.7 THE FINDING THAT OUTRANKS THE DOC WORK: the accepted call can halt

Three calls, one difference each, native pipeline (`vendor/qbe/qbe f.ssa > f.s`,
`cc f.s -o f.bin -lc`, `./f.bin <Entry.main>`), probes `p16`/`p18`/`p19`/`r3`/`r4`,
measured on the PRE-FIX compiler (`main` @ `b0f3cbd`):

| probe | call | typecheck | native run |
|---|---|---|---|
| `p18`/`r4` | `read Here { n = 3, closed = 42, l = 7 }` | accepted | **`"7"`, rc=0** — sound: the record HAS the field the witness names, and `rec.l` is a run-time name lookup that works |
| `r3` | `read Here { n = 1 }` with a body that reads only the KNOWN field `rec.n` | accepted | `"1"`, rc=0 — the witness `Here : Has l t { l : t \| rho }` is NOT a witness for the row `{}`, and the call is accepted anyway: harmless only because nothing reads through it |
| `p16`/`p19` | `read Here { n = 3, closed = 42 }` / `read Here { n = 1 }` with the real body (`rec.l`) | accepted | **`qbe-rt: halt (a Mid prim reached its halt arm)`, rc=1**; the js arm traps (`memory access out of bounds`) |

A well-typed program that halts is the soundness question, MEASURED rather than
projected. The controls that REFUSE (so the accept is not "everything goes"): `r5`
`f : type l t. Has l t {} -> Int` + `f Here` -> `err type error at 14:5: missing field
$8`; `r6` the same at `{ y : Int }` -> `missing field $8`; `r7` (the row fully
polymorphic) compiles, which is sound because the callee cannot read a field it does
not have.

**THE FALSIFIER THIS SECTION CUT WAS WRONG, and `k1` is the measurement that shows it.**
The section closed by telling the D2 fix unit to "keep `p18`/`r4` green (`"7"`), and turn
`r3`, `p16`, `p19` RED". `k1` is `r4`'s DECLARATION verbatim, called at a record whose
extra field is named `k` instead of `l`:

    read Here { n = 1, k = 7 }

On the PRISTINE compiler that COMPILES and the binary HALTS (`qbe-rt: halt`, rc=1). `r4`
prints `"7"` only because its one call happens to spell the extra field `l`: the
declaration is unsound as a FUNCTION, and no reference-site checking can repair it.
Mechanism (INTERPRETATION over the measured verdicts and `Type/Unify.elm:874-892`): at
the call the witness `Here : Has l' t' { l' : t' | rho' }` meets the record
`{ n : number, k : number | b }`, and `rewrite`'s `LVar` arm COMMITS the label variable
`l'` to the record's next literal field — `k` — so the body's `rec.l` runs with its
abstract label instantiated to `k` while the record has no `l` at all. Under the
CONNECTED scheme `forall l t rho. Has l t rho -> { n : Int | rho } -> t`, `k1`'s call is
CORRECT (`l := "k"`, `rho := { k : Int | {} }`, and `Has "k" Int { k : Int | {} }` is
true) — so any fix that keeps `r4`'s body ACCEPTED admits `k1`'s call. "Keep r4 green" is
therefore not a hard requirement but an impossible one: it contradicts the fix's own
soundness.

**THE CORRECTED ORACLE**, the one the fix is held to and every row in §14.8 pins: *the
ALIAS spelling's verdict must EQUAL the INLINE spelling's* — `State rho` must behave
exactly like `{ rho | n : Int }`, on every probe. `r4`-REFUSED is part of it (its inline
twin `i3` is refused); `r4`-green is not.

The diagnosis as it stood, SUPERSEDED BY §14.9's MECHANISM: the difference is the
row-TAIL position. In `r5`/`r6` the witness's row meets a record DIRECTLY (`Has l t {}`),
and the comparison sees the missing field. In `r3`/`p19` the row reaches the comparison
as the TAIL of `{ rho | n : Int }` after `rho` has been bound to the record
`{ l : t | rho' }`; a bound record in a tail position does not splice its fields into the
enclosing row's field list, so the enclosing row compares as `{ n : Int }` and the
witness's field is invisible. That reading is right about WHERE the fields are lost and
wrong about the repair: the splice-at-comparison seat is unreachable (w410, ledger #865),
and the fix never forms an unconnected tail in the first place.

### 14.8 Which rows move

MEASURED on `main` @ `d3085ef` — the fix landed by w415 (`e21086c` the mechanism,
`df9e6df` the rows, `277b298` the corpus freeze) and reconciled there; the gate's own
run on that tree is `PASS=770 FAIL=0` (base 759) and the corpus is 181 = 181
BYTE-IDENTICAL. ELEVEN rows, all `aliasrow_*`, registered in
`tests/elm-fixtures/run-elm-gate.sh:1449-1473`. Five are RED-FIRST: the PRISTINE
verdict is quoted beside each, because a refusal only counts as a fix where the pristine
compiler ACCEPTED.

| row | pins | pristine verdict |
|---|---|---|
| `aliasrow_readl` | the FSM's alias-spelling `read` (`type l t rho. Has l t rho -> State rho -> t`, body `rec.l`) refused at its DECLARATION: `is rigid (from the signature) and cannot be unified with {l:a\| b}` (22:13) | COMPILED, `"7"` |
| `aliasrow_tailread` | the same hole with NO witness: `f : type rho. State rho -> Int`, body `rec.l` — the same `is rigid … {l:a\| b}` message (15:5), the inline twin `i1`'s | COMPILED, HALT rc=1 |
| `aliasrow_plainread` | the same hole with a PLAIN signature (no binder): `annotation is too general: the definition specializes a type variable the annotation promises to keep general` (13:1) — the HM rule; no inline twin, because a plain signature has no binder to keep the tail abstract | COMPILED, HALT rc=1 |
| `aliasrow_boguswitness` | a SATISFIABLE body (reads `n`) at an UNSATISFIABLE witness: `cannot determine label a from a row with no fields` (30:21) | COMPILED, `"1"` |
| `aliasrow_twocalls` | one declaration at two row shapes, the second missing the witness's field: `missing field l` (25:21) | COMPILED, `"4"` |

Four STAY-GREEN positives run natively at their pins — the body reads only what the type
spells, and connecting the tail must not CLOSE it: `aliasrow_known` `"7"` (its second
call `{ n = 4, l = 7 }` proves the tail is still an open row), `aliasrow_fsm`
`"open:42|open:42"` (the FSM's own `readFrom`/`readCurrent` — the in-tree idiom the fix
must keep; its `readCurrent` call was a PROJECTION in the plan and is MEASURED to agree),
`aliasrow_witnessok` `"1"` (`k2`: `k1`'s `k`-call with a body that reads `n` — sound, and
it prints), `aliasrow_twook` `"4"` (both calls carry the witness's field).

Two further rows are the invariant rather than the fix. `aliasrow_inline_twin` is the
`twocalls` program written inline — PRE-EXISTING red on BOTH compilers with the same
`missing field l`, the pair that makes the oracle a gate check and not a sentence.
`aliasrow_xmodule` (`compile_error2`, two modules) is a KNOWN FALSE REJECT pinned for
A5's cross-module-kinds unit P1: an alias IMPORTED from another module has no kinds entry
(`typeKinds` is per-file), so its row generic stays `KType` and the connected tail is
ill-kinded — `cannot unify a with {| a}`, a LOUD refusal of a sound program. The pristine
compiler COMPILED it loosely, i.e. it was the same hole, cross-module.

Also moved: `tests/elm-fixtures/MATRIX.md` regenerated 759 -> 770;
`tools/osier-corpus-baseline.ssa.sha256` re-frozen 170 -> 181 (eleven `+` lines, ZERO `-`
lines, so no pre-existing emit moved); `TestMain.elm` +5 assertions (t1-t5, t2 the
connection test, which was RED before the `zonkRow` arm: 1637 -> 1642). No `rowgadt_*`
row moved, and `rowgadt_dup_fewer` keeps its pinned message (the rigid case is
untouched).

### 14.9 What this section does not settle — and what the landed fix settled

The question left open here was "REFUSE `p19` (the pre-w151 behaviour) or make the tail
splice the fields". The answer is NEITHER: **CONNECT the alias**. The tail was not losing
fields at the comparison; it was never connected to the argument, and the
splice-at-comparison seat is unreachable (w410, ledger #865). Two hunks, `main` @
`d3085ef`:

- `Type/Env.elm:899-925` — `collectTypeKind` gains an `AliasDeclaration` arm: a type
  alias's generics are kinded like an ADT's, `KRow` iff the name is a row TAIL in the
  alias body (`collectRowTailNames`, `:911`), keyed `self ++ "." ++ name` like the ADT
  arm. That is what makes a signature's `State rho` convert `rho` as `KRow`
  (`collectRowNames`) instead of `KType`.
- `Type/Representation.elm:329-337` — `zonkRow`'s tail arm follows a VAR-TO-VAR binding:
  `Just (TVar w) -> { fields = fields, tail = RVar w }`. `Env.expandAliasBody` (`:3146`)
  is the only writer of such a binding (every unifier row bind wraps a `TRecord`), and
  `freshenSentinels` (`:3220`) then has no sentinel to freshen.

After them `State rho` IS `{ rho | n : Int }` at every expansion, so the alias spelling
and the inline spelling are checked by the same rules.

**THE SOUNDNESS ENUMERATION, AS BUILT** — every way a value reaches the body, and why
each is checked CONNECTED. The probes are the reviewer's independent ones (w419 on
`277b298`, each with an inline twin built beside it) plus the gate rows:

| how a value reaches the body | why it is checked | probe (pristine -> tip) |
|---|---|---|
| the declaration, under `instantiatePartial` with the alias generic RIGID (a `type rho.` binder) | the body's literal field must be licensed by the equation store, whose head is the WITNESS's label variable, and a literal cannot discharge it (`Unify.dischargeRow`) | `k1`/`d4`/`p16`/`p19`: COMPILED + HALT -> `is rigid … {l:a\| b}`; `r4` `"7"` -> refused |
| the declaration with NO binder (flex generic) | `annotationNotTooGeneral` refuses a definition that specializes the variable the annotation promises to keep general | `d4b`: COMPILED + HALT -> `annotation is too general` |
| a DIRECT call | the caller is checked against the scheme (`instantiate`), so the witness's equation must be satisfiable by the record | `r3`: `"1"` -> `cannot determine label a from a row with no fields`; `k2`: `"1"` -> `"1"` (sound, kept) |
| a higher-order pass-through / partial application | the same scheme at the use site; no re-expansion with a free marker | `hof_pair`: `"5"` -> `"5"` (tip == inline twin) |
| a LET-BOUND alias of the function | a let-bound name gets the instantiated type's scheme (`monoScheme`/generalize), never a fresh expansion | `vi_letbound`: `"1"` -> refused, same message as its inline twin |
| RECURSION inside the declaration's own body, at a locally-built record | the recursive occurrence is the same scheme, so it carries the same equation | `vi_recurse`: COMPILED and the binary **HANGS (timeout rc=124)** -> refused, same message as its inline twin |
| a FROZEN-BODY re-check (`unifyUseM`'s recovery, `useDischarge`, `freezeBody`) | the store holds the branch's `rho ~ { l : t \| rho' }`, not the alias — a connected tail enters it exactly as the inline spelling does | gate rows `rowgadt_escape`, `escape_launder`, `escape_wildcard`, `noescape`, `hget_escape` all PASS with their pinned messages |

What the body CANNOT do is reach a record of type `{ n : Int | rho }` whose tail lacks the
witness's field: every value of that type is either built at a reference (checked against
the scheme) or is the parameter itself. REMAINING LOOSENESS, named and not this unit's:
`rewrite`'s label-variable COMMIT (`Type/Unify.elm:874-892`) picks the record's next
field while the witness's label is still a variable — `k2` runs with `l := "k"`, soundly,
because the body reads `n`; and the sound WITNESS read has no admitted spelling through
the alias at all (`f2` = `f2i`: the witness's field sits in the record's TAIL behind
`n`, where `getField`'s commit discipline cannot reach it — §11.4), so the A7b inline
shape is the shape — and it too has no call at a concrete record (§11.4's `s1`).

Still unsettled, and out of scope here: the CROSS-MODULE repair (an alias's kinds do not
cross a module boundary — `aliasrow_xmodule` pins the over-refusal for A5's P1); an
ill-kinded alias application (`Named Int`) still silently freshens (§11.4's second half
is untouched); O1's flex-literal discharge (§15).

---

## 15. O1 — the flex-literal discharge defect, diagnosed: it is not about quotes and
nothing "survives" the branch; it is `FlexConflict` at the rigid result index

O1 (`TestMain.elm`'s `typedLiftRows` row 8, `staging.md`'s "two shape constraints",
`StagedTypedGen`'s module comment, `LANE-TROUT` O1): *a FLEX `number` literal in a typed
quote `.[ 1 ].` under one Int-indexed GADT branch poisons a later Bool-indexed branch's
discharge — `cannot unify Bool with Int` at the `Lt` arm; with `.[ n ].` it compiles.*
This section diagnoses it, and the measurement corrects the framing twice:

1. **The defect is not specific to typed quotes and nothing "survives the branch".** A
   PLAIN integer literal at a rigid GADT result index is refused identically, with no
   quote and no staging in the program (`y6`, `y4` below). The typed quote merely
   INHERITS it, because a quote's result type is its body's type.
2. **The refusal is the unifier's `FlexConflict`, not the discharge's escape rule** —
   and in the multi-index shape the message the user sees is a THIRD error, the plain
   path's, which MASKS the real one. `cannot unify Bool with Int` is not the defect's
   message; it is the masking.

The same root cause is already on record one file over: `row-gadt.md:594` —
*"`TaskNow` — `Ok 0` is a number literal that hits `FlexConflict` (`number` vs rigid
`a`) **before** the rigid-var discharge can fire"* — where it is one of the Task
interpreter's four honest branch failures. A fix unit should serve both.

Provenance and method. Tree `main` @ `b0f3cbd`, worktree `w407`, `compiler.js`
3,273,360 B. Verdicts are `.ssa` payloads from `node run.js` with `Staging` IN THE
SOURCE LIST (`node run.js core-libs/Staging.elm <f>.elm <f>.ssa` — a stagereject row's
own recipe; without the lib the desugar's `Staging.text` is `unknown name` and masks the
type error, MEASURED). Probes in `/tmp/o1/`.

### 15.1 The probe table, verbatim

| probe | program (the differing line) | verdict |
|---|---|---|
| `o1_a` | the flagship shape: `compile : type env a. Expr env a -> Code a`, the `Var` arm answering `.[ 1 ].` | `err type error at 31:13: cannot unify Bool with Int` (the `Lt` arm) |
| `o1_b` | the same with `codeOfInt 1` in that arm | **compiles** |
| `y1` | **the minimal reproducer**: `type E a = I : E Int \| J : E Int`; `f : type a. E a -> Code a`; `I -> .[ 1 ].`, `J -> .[ 2 ].` | `err type error at 12:1: cannot unify number with a` |
| `y2` | `y1` with `codeOfInt 1` / `codeOfInt 2` | **compiles** |
| `y5` | `y1` with `.[ 1 + 2 ].` / `.[ 3 + 4 ].` (`+` is a `number` too) | `cannot unify number with a` |
| `y3` | `y1` with `B : E Bool` and `.[ 1 ].` on the Int side, `codeOfInt 0` on the Bool side | `escaping row equation: this branch's refinement of a (to Int) is needed to type the result` — the OTHER mask |
| `x1` | NO BRANCH AT ALL: `f : type a. a -> Code a`, `f x = .[ 1 ].` | `cannot unify number with a` |
| `x4` | a ONE-constructor GADT: `type E a = I : E Int`, `f : type a. E a -> Code a`, `I -> .[ 1 ].` | `cannot unify number with a` |
| `y6` | NO QUOTE AT ALL: `type E a = I : E Int \| J : E Int`, `f : type a. E a -> a`, `I -> 1`, `J -> 2` | `cannot unify number with a` |
| `y4` | NO QUOTE: `I : E Int \| B : E Bool`, `f : type a. E a -> a`, `I -> 1`, `B -> True` | `cannot unify number with Bool` (at the `True`) |
| `z3` | NO QUOTE, the SOUND twin: `I : E Int \| S : E String`, `f : type a. E a -> a`, `I -> 1`, `S -> "x"` | `cannot unify number with String` (the plain path's mask; the retry never runs because the plain path is what is reported) |
| `z2` | NO QUOTE, the NEGATIVE: the same, `S -> 2` (a `number` answer at a `String` index) | `cannot unify number with a` — must STAY red after any fix, with the message moving to `number with String` |
| `m2` | the flagship shape with a flex literal in BOTH arms | `cannot unify number with a` |
| `x3` | `q : Code Int`, `q = .[ 1 ].` (no rigid index) | **compiles** |
| `x2` | `f : type a. a -> Code a`, `f x = codeOfInt 1` (no branch to discharge) | `type variable a is rigid (from the signature) and cannot be unified with Int` — the OTHER side of the same coin: a concrete `Int` needs a branch equation to discharge |

`y1`/`y2` are the minimal pair: one program, one token changed, accept vs refuse.
`x1`/`x3` locate the trigger at the RIGID RESULT, not at the quote; `y6`/`y4` show the
quote is not even needed.

### 15.2 The mechanism, at file:line on this tree

1. **A literal's type is a FLEX `number` variable.** `inferExprGo`'s `Integer _` arm is
   `fresh KType FNumber |> map TVar` (`Type/Infer.elm:1246-1247`). Nothing in the quote
   rule defaults it.
2. **A typed quote's type is `Code Λ τ` with τ the BODY's type**, Λ a fresh context
   variable (`inferTypedQuote`, `Type/Infer.elm:1951-1958`), and the body is inferred at
   the AMBIENT store (`inferQuoteBody`, `:1987-2008`) — the store as it was before the
   nearest branch. So `.[ 1 ].` is `Code Λ number` at the quote site. (This is the
   "flex binding" the brief looks for: there is none. The variable is created at the
   quote and never bound.)
3. **The branch's result unify meets `τ ~ a`** where `a` is the branch's LIFTED index:
   `inferCaseClause` (`:3520-3563`) lifts a signature index that the ctor result fixes
   to a concrete type (`liftRefinedIndicesM`, `:3628-3699` — note `:3670` lifts only a
   `FNone` variable), then calls `unifyResultM` (`:3733-3860`).
4. **`unifyVarVar` refuses the pair by design.** A FLEX-marked variable against a RIGID
   one is `FlexConflict` (`Type/Unify.elm:597-614`; the message is `:1155-1156`,
   `"cannot unify " ++ flexName flex ++ " with " ++ …`). This is the SAME rule that
   makes `f : a -> a / f x = x + 1` red — it is not an accident, and that is why the
   fix is not "drop the marker".
5. **The discharge never sees the pair.** `R-RESULT-DISCHARGE` — the rule that exists
   to make a branch knowing `a ~ Int` return an `Int` at type `a` — is keyed on
   `Err (Uni.RigidVar a t)` (`Type/Infer.elm:3777`), and only that arm re-checks with
   `replaceVar target.id body` on both sides (`:3802-3824`). A `FlexConflict` falls to
   the generic `Err err` (`:3859-3860`). **That is the defect in one sentence: the
   discharge's door is shaped for `RigidVar`, and a literal arrives as `FlexConflict`.**
   A CONCRETE `Int` (from `codeOfInt`, or from `.[ n ].` with `n : Int`) meets the rigid
   as `RigidVar a Int`, so the discharge fires and the program compiles — which is why
   the brief's `.[ n ].` works.
6. **The flagship's `Bool with Int` is the plain path's error, reported instead.** A
   multi-index GADT case cannot be joined bottom-up: the plain path
   (`CaseExpression`, `:1353-1359`) unifies every branch against ONE fresh `resultVar`,
   so the first Int-indexed branch fixes it (`Code {} Int`) and the Bool-indexed branch
   fails `Bool ~ Int`. The declaration-directed RETRY (`:5649-5661`, each branch
   checked against the declared `Code env a` with its own equation discharged) is the
   path that makes such a case work — and when the retry ALSO fails (the FlexConflict
   above), `orElse (\_ -> fail plainErr)` (`:5699`) reports the PLAIN path's error. So
   the user sees `cannot unify Bool with Int` at the `Lt` arm and the real refusal is
   invisible. `y3` shows the same masking with the other message.

### 15.3 The smallest fix shape, and the semantic choice each makes

**(B) — the general fix, and the one this section recommends.** In `unifyResultM`, add
one arm beside the `RigidVar` one: on `Err (Uni.FlexConflict flex (TVar rigid))` where
`rigid` has a dischargeable TYPE equation in scope, run the SAME discharge —
`replaceVar target.id body` into both sides and re-unify (`:3802-3824`'s shape, reused,
not copied). Then `number ~ a` becomes `number ~ Int`: the flex variable is BOUND to the
equation's concrete body and `propagate` validates the marker, so a branch whose
equation says `a ~ String` still refuses (`cannot unify number with String`) — the
marker is not dropped, it is checked against the body it meets. ~6 lines at one seat.
*Semantic choice:* none about defaulting — a literal's type becomes the branch's index,
which is exactly what the equation says. `.[ 1 ].` in a Float-indexed branch would
still refuse, correctly. **[CORRECTED by the landed fix, §15.7: it does NOT refuse.
`number ~ Float` is legal — a literal IS a `Float` in a Float context — and the
acceptance is the marker being checked against the equation's body, which is the
property this paragraph wanted; see the `flexlit_float` row.]**

**(A) — the quote-local fix.** Default a bare flex class variable at the quote's τ
(`number -> Int`) in `inferTypedQuote`. Three lines, quotes only. *Semantic choice:*
this is REAL defaulting — it decides that an integer literal inside a typed quote is an
`Int` regardless of the branch's index (so a Float-indexed quote would silently be an
Int). It also does NOT fix `y6`/`y4`, i.e. it fixes the symptom the brief names and
leaves the cause.

**(C) — the brief's "zonk/default flex class vars at branch exit".** This is (B) with a
wider blast radius: it would change every flex variable live in the branch, not only the
one the result unify meets. More rows move, and the `f : a -> a / f x = x + 1` rule is
the thing that could be weakened by accident. Not recommended.

### 15.4 Soundness

(B) reuses the discharge that already exists and whose soundness argument is §13.1.4's:
a ONE-WAY coercion at the branch result, the equation still dying at branch end
(`restoreEqsM`, `:3557`). The new part is that the flex MARKER must survive the
coercion: `bindVar`'s `propagate flex t` (`Type/Unify.elm:700`, `propagate` at `:980`) is what refuses
`number ~ String`, so the fix must let the pair reach `bindVar`/`propagate` (bind the
flex var to the equation body) rather than shortcutting to `addSubst`. The unit's
oracle must include BOTH directions, and they are easy to confuse:
`z2` (`S -> 2`, a `number` answer at a `String` index) must stay RED — today it is
`cannot unify number with a`, and after (B) it must be `cannot unify number with String`
(the marker meeting the equation's body). **[CORRECTED by the landed fix, §15.7: it
stays RED, but the REPORTED message does not move — `orElse` reports the abandoned
plain path, so the user still sees `cannot unify number with a`. The marker's refusal
is real (the discharge produces `number ~ String` and `propagate` rejects it) and
invisible in the message; the masking is §15.6's follow-up.]** While `y4` (`I -> 1`,
`B -> True`) and `z3`
(`I -> 1`, `S -> "x"`) are SOUND programs that (B) turns GREEN — today both refuse with
the plain path's mask. A fix that leaves `y4`/`z3` red has not reached the retry; a fix
that turns `z2` green has dropped the marker.

### 15.5 Which rows move

- `src/TestMain.elm:16578-16579` — `typedLiftRows`' row 8 is the DELETE-OR-INVERT
  boundary ("DELETE OR INVERT this row when the discharge handles a flex literal"). A
  fix unit INVERTS it (`inferPasses flexLitSrc`), and its comment's "a `number` literal
  in an `Int`-indexed branch poisons a later `Bool`-indexed branch" sentence becomes
  false as written.
- `docs/staging.md:255-260` — the bullet "every branch must answer a CONCRETE `Code τ`
  … Answer `codeOfInt n`, not `.[ 1 ].`" is true TODAY and becomes false after the fix;
  it should point at this section in the meantime (a one-line pointer is added in this
  unit).
- `examples/research/staged-interp/StagedTypedGen.elm:28-31` — the module comment's
  "THE TWO SHAPE CONSTRAINTS L1c MEASURED STILL HOLD … `.[ 1 ].`, whose flex `number`
  poisons a later `Bool` branch" is the same claim, same fate.
- `docs/research/row-gadt.md:594` — `TaskNow`'s `Ok 0` is this defect, and the fix
  should move that failure: the interpreter's honest-branch count (4 failing) becomes
  3, and that doc's paragraph must be re-measured with it.
- **No GATE row pins the refusal.** The `cannot unify number with a` rows in
  `run-elm-gate.sh` (`rank2_rigid_neg`, `a2b_fieldrigid`, `a3f_pkg_rigid`,
  `a3f_upd_rigid`, `letgen_rigid_launder`) are all rank-2/A2b RIGIDITY refusals — a
  different rule (a skolem may not be specialized). A fix unit should ADD rows
  (`y1`/`y2` as a TestMain pair, plus a gate row if the shape is worth a fixture).

### 15.6 What this section does not settle

- **The masking is a second, independent defect.** `fail plainErr` (`:5699`) reports an
  error from a path that was abandoned, so a fix unit debugging the retry will see the
  wrong message. Whether the retry's error should be reported when it is more specific
  is a diagnostics decision, and it is why O1's message is about `Bool`/`Int` rather
  than about `number`/`a`.
- **The fix turns SOUND programs green, and that is the point:** `y4` and `z3` (a
  `number`/Int answer on one index and a `Bool`/String answer on the other) compile
  after (B) and refuse today, with only the plain path's message to show for it.
- **`.[ 1 ].`'s τ is not the only flex source.** `.[ 1 + 2 ].` (`y5`) and any other
  `number`-returning body behave identically; a fix should be keyed on the RIGID
  result, not on the literal.
- Whether `number` defaulting (A) is wanted ANYWHERE is a language question this
  section does not answer; (B) avoids it.
- The `x2` shape (`codeOfInt 1` at `Code a` with no branch) refuses — a concrete type
  at a rigid index with no equation to discharge it. That is the SAME door from the
  other side and (B) does not change it; a unit that wants `f : type a. a -> Code a`
  to accept a concrete answer would be a different (and unsound-looking) decision.

### 15.7 As built — O1 landed (fix shape B, one arm, no `Unify.elm` change)

Tree: the O1 unit's branch off `main` @ `e28f9c1`; `compiler.js` 3,340,525 B (the
seam bundle). Probes in `.cnc/tmp-w427/probe/` (nothing in-tree).

**The seat.** `unifyResultM`'s `RigidVar` arm already owned the discharge's
re-check; it is now factored out as `recheckDischarged`
(`osier-compiler/src/Type/Infer.elm:3900`) — `replaceVar target.id body` into
BOTH sides, then `unify`, with the one-step recursion for a nested rigid
failure on another refined variable — and TWO arms call it: the original
`RigidVar` one (`:3797`) and the new `Err (Uni.FlexConflict flex (TVar rigid))`
one (`:3870`), which consults `Uni.dischargeType state.uni rigid` and, when a
dischargeable TYPE equation is in scope, runs the same re-check. `Unify.elm` is
untouched: `unifyVarVar`'s `FlexConflict` rule (`Type/Unify.elm:656-664`) stays
exactly as it was, and so does `bindVar`'s `propagate`
(`Type/Unify.elm:766-770` → `propagate` at `:980`).

**The probe table, MEASURED both sides** (`.ssa` payload from `node run.js`;
`Staging` in the source list where the probe quotes):

| probe | before | after |
|---|---|---|
| `y1` (`.[ 1 ].`/`.[ 2 ].` at `type a. E a -> Code a`) | `err type error at 13:1: cannot unify number with a` | **compiles** |
| `y5` (`.[ 1 + 2 ].`/`.[ 3 + 4 ].`) | same | **compiles** |
| `y6` (no quote, `I -> 1`, `J -> 2`) | `err type error at 10:1: cannot unify number with a` | **compiles** |
| `y4` (no quote, `I -> 1`, `B -> True`) | `err type error at 16:13: cannot unify number with Bool` | **compiles** |
| `z3` (no quote, `I -> 1`, `S -> "x"`) | `err type error at 16:13: cannot unify number with String` | **compiles** |
| `o1_a` (the flagship twin, `.[ 1 ].` in `Var`) | `err type error at 32:13: cannot unify Bool with Int` | **compiles** |
| `m2` (the twin, flex literal in both literal arms) | `err type error at 32:13: cannot unify Bool with Int` | **compiles** |
| `z2` (`S -> 2`, a `number` at a String index) | `err type error at 10:1: cannot unify number with a` | **still refused, SAME message** |
| `y4n` (`B -> 2`, a `number` at a Bool index) | `err type error at 10:1: cannot unify number with a` | **still refused, SAME message** |
| `x2` (`codeOfInt 1` at `Code a`, no branch) | `type variable a is rigid (from the signature) and cannot be unified with Int` | **unchanged** |
| `f : a -> a / f x = x + 1` | `annotation is too general: the definition specializes a type variable the annotation promises to keep general` | **unchanged** |

**Two corrections to §15.3/§15.4, both MEASURED, both stated rather than
smoothed over.**

1. **§15.4's "`z2` … must be `cannot unify number with String`" is FALSE.** `z2`
   (and `y4n`) stay red, but the message does not move: it is still the PLAIN
   path's `cannot unify number with a`. That is §15.6's masking, measured
   directly — even a ONE-constructor String-indexed GADT reports it, so it is
   not a multi-index artefact. The retry's own refusal IS `number with String`
   (that is what the discharge produces), but `orElse (\_ -> fail plainErr)`
   reports the abandoned path. The rows therefore pin "still refused", and the
   follow-up is the diagnostics decision §15.6 already names: report the retry's
   error when it is more specific.
2. **§15.3's "`.[ 1 ].` in a Float-indexed branch would still refuse, correctly"
   is FALSE — and the truth is the sound one.** `number ~ Float` is legal (a
   literal IS a `Float` in a Float context: `q : Float / q = 1` compiles on the
   unfixed tree, and the value is a real float — `1 + 0.5` prints `1.5`). So a
   Float-indexed branch ACCEPTS the literal, and that is the marker being
   CHECKED against the equation's body rather than defaulted to `Int`.

**What proves the marker is not dropped** (the soundness question, since a fix
that merely bound the flex variable would be unsound). The four-way split is the
witness, and all four are gate rows: Int accepts (`flexlit_int`,
`flexlit_quote`, `flexlit_flagship`), Float accepts (`flexlit_float`), String
refuses (`flexlit_string`), Bool refuses (`flexlit_boolnum`). A marker-dropping
fix accepts the last two; a defaulting fix refuses `flexlit_float`. The `x + 1`
rule is untouched in three places (`TestMain.elm:2236`, `:16544`, `:16606`) and
re-pinned in this unit's own row group as the no-equation case.

**Rows.** Gate: `flexlit_int`, `flexlit_float`, `flexlit_quote`,
`flexlit_flagship`, `flexlit_string`, `flexlit_boolnum` (MATRIX 790 → 796; none
registers a compile group, so the corpus artifact set is unchanged).
`TestMain`'s `typedLiftRows` row 8 is INVERTED into the accept, and three rows
join it (no-equation unchanged, String refusal, Float accept). The Task
interpreter's `TaskNow` branch checks honestly now: the recount
(`tools/osier-recount-runTask.sh`) moves 16/20 → 17/20 with three remaining
failures, and `row-gadt.md` §4b is re-measured to match.

---

## 16. D1 — a row-GADT-refined index in a LATER argument: the shape the brief names COMPILES; the wall one seat down is the RIGID ROW-EXTENSION guard (`tier_R`), not an argument-order rule

D1 was dispatched as a PROBE-ONLY unit: "a row-GADT-refined index supplied by a LATER
argument (`Event from to -> { to | n : Int } -> String`) is refused at the call — write the
probe, identify which rule fires (file:line), NO behaviour change." The measurement
corrects the premise, so this section records what is actually true on this tree.

Provenance: `main` @ `2917c78`, worktree `w510`, `compiler.js` built through the seam
(3,392,155 B). Probes live OUTSIDE the tree in `.cnc/tmp-w510/probe/d1/` (nothing in-tree);
verdicts are the `.ssa` payloads of `QBE_ENTRY=<Mod>.main node run.js <f>.elm <f>.ssa` [M].

### 16.1 The probe table, verbatim

| probe | shape (the differing part) | verdict |
|---|---|---|
| `d1a` | **the brief's shape**: `readFrom : type from to. Event from to -> { to \| n : Int } -> String`, called `readFrom Unlock { closed = 0, n = 1 }` | **compiles** |
| `d1b` | the same with the record FIRST: `{ to \| n : Int } -> Event from to -> String` | **compiles** (the index is refined by the LATER ctor, exactly the order the brief names) |
| `d1c` | `Event to` (one index) -> `{ to \| n : Int }` | **compiles** |
| `d1d` | the record param is the FSM's `State to` alias (`type alias State marker = { marker \| n : Int }`) | **compiles** |
| `d1e` | the call passes an annotated top-level record `s : { closed : Int, n : Int }` | **compiles** |
| `d1f` | the reader is passed IN at rank-2 (`use : (type from to. Event from to -> { to \| n : Int } -> String) -> String`), i.e. the binder is SKOLEMISED | **compiles** |
| `d1g` | the call sits inside a body whose own signature makes `from`/`to` RIGID (`run : type from to. Event from to -> { to \| n : Int } -> String`) | **compiles** |
| `d1i` | the refined index is used by the later argument's row AND the result (`-> { to \| n : Int }`) | **compiles** |
| `d1k` | the call sits inside an outer `case` that has ALREADY refined the index | **compiles** |
| `d1l` | **NO GADT, NO branch**: `f : type to. { to \| n : Int } -> Int`, body `st.open` | `err ... type variable a is rigid (from the signature) and cannot be unified with {open:a\| b}` |
| `d1h` | the row is supplied by the CALLER: `caller : type r. { r \| n : Int } -> String`, body `readFrom Unlock st` | `err ... type variable a is rigid (from the signature) and cannot be unified with {\| a}` |
| `d1j` | **the CHAIN**: `chain : type from mid to. Event from mid -> Event mid to -> { to \| n : Int } -> String`, arms `Unlock -> case b of Unlock -> …` | `err type error at 15:13: non-exhaustive case: missing Open` |
| `d1j2` | the same chain with every inner arm written out | `err type error at 28:45: type variable a is rigid (from the signature) and cannot be unified with {open:a\| b}` |

So there is no call-site rule about the ORDER of arguments: `to` refined by a ctor and
consumed by an argument to its right — the brief's own signature — checks in nine
arrangements, including the rank-2 and the already-refined-call-body ones. What refuses is
the two shapes where the row must come from somewhere the SIGNATURE does not contain
(`d1h`: the caller's bare `r`; `d1j`/`d1j2`: a CHAINED index, the later event's `mid`).

### 16.2 The rule that fires, at file:line

Both refusals are the same guard, in its two arms.

1. **The rigid row-EXTENSION guard** (`d1j2`, `d1l`). `rewrite` must expose a field the
   row variable does not know, so it EXTENDS the tail — allowed only when the tail is not
   rigid: `Type/Unify.elm:1096-1119`, `Err (RigidRowE a)` at `:1117`. `unifyRow` turns it
   into `Err (RigidVar a (TRecord r2))` (`:900-901`) and `describe` prints
   `"type variable … is rigid (from the signature) and cannot be unified with …"` at
   `:1316-1317`. `d1l` is the discriminator: the SAME bytes come out of a program with no
   GADT and no branch, so the message identifies this seat and not a refinement rule. The
   `{open:a| b}` the message prints is the OTHER operand of that unification — the access
   row `st.open` infers — not the signature's row (`{n:Int| a}`); the guard's own
   fresh-field view (`{fields = [], tail = RVar beta}`) is what the branch arm hands out
   instead, `:1099-1116` [I, from the code and the two operand shapes].
2. **The rigid tail with no fields at all** (`d1h`): `bindRowVar`'s non-branch arm,
   `Type/Unify.elm:975-981`.

**And the door that makes `d1a` work is the same seat's BRANCH arm**: in branch mode the
extension is not refused, it is CAPTURED as the branch's local row equation
(`pushEq` at `:1104-1115` in `rewriteLiteral` — the call at `:1113`; `:962`/`:969` in
`bindRowVar`), the fresh-field view is handed out, and the equation dies at branch end. That is why the one-event shapes
check and the chained ones do not: the equation is per BRANCH, and `d1j`'s second argument
needs the OUTER branch's `mid` inside an INNER `case` of its own.

`d1j`'s symptom is one seat later still: `requireExhaustive` (`Type/Infer.elm:4607-4646`)
takes the ZONKED scrutinee as the authority and refuses to refute on a flexible one, and
the later event's scrutinee arrives with the chained index still rigid, so `Exhaustive.check`
reports `missing Open` (`Type/Infer.elm:4696`) for an arm that cannot occur. That is an
OVER-refusal (sound direction): the program is well typed, the checker cannot see it.

### 16.3 Why this is `tier_R`, and why no unification tweak opens it

The refused pair is a ROW equation (`mid ≐ {}`, `to ≐ { open : Int }`) whose target is a
rigid (signature) row variable. §6's reading of the calculus is the verdict here:
"a ROW equation `ρ ≐ r` NEVER discharges … the verdict is forced to `escape`"; the label
kind does not open it either. The branch-local capture is the one place the checker bends
that rule, and only inside the branch that owns the equation. What D1 sets is therefore
§7's third column: a row supplied from OUTSIDE the signature is **A3** (an
implicit/instance argument), not a label or refinement change — `d1h` is that wall reached
from a call, `d1j` is it reached through a chain.

### 16.4 What this section does not settle

- Whether the CHAIN shape is worth a fix at all: the sound direction is "refuse", so
  nothing unsafe is accepted; the cost is a sound program refused with a message about
  exhaustiveness that names the wrong wall (`d1j`). A unit that wanted it would have to
  thread the outer branch's row equation into the inner scrutinee's type — an
  `Exhaustive`/`inferCaseClause` change, not a unifier one.
- `d1j2`'s arm is IMPOSSIBLE, so the refusal there is the mask rather than the defect: the
  ctor unification that fails first (`Event {open:Int} to` against `Unlock : Event {}
  {closed:Int}`) is not reported; the row-extension guard is.
- No gate row pins any of this: the probes are outside the tree by design (D1 was
  probe-only). Turning `d1j` into a fixture would pin an over-refusal, which is a
  decision about the chain shape, not a measurement.
