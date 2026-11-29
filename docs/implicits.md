# Modular implicits in Osier (A3, v1) — the surface, the resolution rule, the boundaries

A3 adds **modular implicits**: a class-shaped instance table, resolved at each use
site to a UNIQUE instance, elaborated to **dictionary passing** (the dictionary is
an ordinary record/ADT value passed as an ordinary argument). The design and its
ratified decisions are the plan `handoff-a3-plan` (§2–§10); this document is the
reader-facing summary of what is IMPLEMENTED, what is MEASURED, and what is
deliberately absent.

The correctness facts come from the primary, not from folklore: White, Bour &
Yallop, *Modular implicits* (arXiv 1512.01895), as read and quoted in
`docs/research/osier-related-work.md` §"Modular implicits and first-class modules"
(:684–816).

## 1. The surface

Two seats, one marker token, `given`:

```elm
type Show a
    = Show { show : a -> String }

-- (a) THE INSTANCE DECLARATION: the marker makes the declaration a row of the
-- instance table. The signature IS the class constraint; the value stays the
-- ordinary dictionary it names.
given showInt : Show Int
showInt =
    Show { show = \n -> String.fromInt n }

-- (b) THE IMPLICIT PARAMETER: a `(given C τ)` prefix in a function signature's
-- argument position, mirroring rank-2's `type` binder. The constraint is
-- resolved ONCE at the clause, and the clause's pattern list still spells the
-- dictionary binder like any other parameter.
render : (given Show a) -> a -> String
render d x =
    case d of
        Show r ->
            r.show x

main : String
main =
    render 7            -- the resolver inserts `showInt` here (U3)
```

Notes that matter:

- **The dictionary is an ordinary value.** No new runtime construct: a record
  dictionary lowers as the assoc list every other record lowers to, and a GADT
  codec dictionary is the GADT value itself (§4). The insertion is a call-site
  argument insertion, so `Lower`/`FromAst`/the runtime are untouched.
- **Insertion is UNCONDITIONAL at a call site whose callee has a `given` domain.**
  Spelling the dictionary yourself is therefore an OVER-APPLICATION
  (`render showInt 7` → `cannot unify Int with Show Int`), not a no-op. This is
  the loud reading and it is measured (U3's result).
- **`given` is a new keyword**, so a user value named `given` is no longer
  spellable. Zero corpus programs used the token (measured before U1).
- **`src/` does not adopt `given`.** The parser module set is the bootstrap floor
  (the two-grammar rule, TODOS standing rule (ii)), so fixtures and `examples/`
  carry the spelling and the compiler's own source does not.
- The surface is checked at every annotation→scheme site by the Given validator
  (`Env.firstGiven` syntactically, `Env.firstBadGivenPosition` on the CONVERTED
  type, so an alias cannot smuggle a `given` into a position the checker never
  resolves).

## 2. The resolution rule

**The candidate set is the lexical instance table, in a fixed order** — the
current unit's own `given` declarations, then each import's *explicitly
bare-exposed* instances in source order, then the implicit Prelude
(`Infer.instancesInScope`; the order mirrors `Lower/Resolve.elm`'s table order).

**The requirement is uniqueness PER RESOLUTION** — not global uniqueness:

> "In order to maintain coherence, modular implicits require the module returned by
> resolution to be unique. Without a uniqueness requirement the result of
> resolution (and hence the behaviour of the program) might depend on some
> incidental aspect of type-checking." (§2.2, quoted at
> `docs/research/osier-related-work.md:699-701`)

**Canonicity is ABANDONED, and v1 claims nothing about it:**

> "Haskell relies on canonicity to maintain coherence, whereas canonicity cannot
> be preserved by our system due to OCaml's support for modular abstraction." (§4,
> quoted at `docs/research/osier-related-work.md:703-704`)

**Ambiguity refusals are ADMITTED INCOMPLETE** — over-refusal is the documented
price, never a soundness hole:

> "The possibility of non-termination and the interdependence between resolution
> and type inference (Section 5.1) mean that checking uniqueness of solutions is
> incomplete, and can report ambiguity errors in cases which are not actually
> ambiguous." (§2.2, quoted at `docs/research/osier-related-work.md:720-722`)

The search space is unqualified names only — "resolution is restricted to those
modules which are accessible using unqualified names" (§2.2,
`osier-related-work.md:725-726`) — which is exactly why §5's first boundary
exists.

**The four outcomes at a clause**, all by name and all pinned by gate rows:

| outcome | message | row |
| --- | --- | --- |
| exactly one candidate unifies | resolved; the choice is recorded (`CheckedUnit.givenChoices`) and inserted at each call site | `a3_given_show`, `a3_given_decode`, `a3_given_here` |
| more than one unifies | `ambiguous instance for M.C τ: M1, M2` | `a3_given_ambig` |
| no candidate at all | `no instance for M.C τ` | `a3_given_none`, `a3_given_wildcard` |
| candidates exist, none unifies | `no instance for M.C τ matches M.inst : C σ` | `a3_given_wrong`, `given_codec_parametric` |

**Resolution runs ONCE per clause, before the body**, and the chosen instance is
RECORDED — never re-resolved inside a branch or under a frozen-body re-check. The
three frozen-body re-check seats (`unifyUseM`, the use discharge, `rebuildMatches`)
are the reason: a per-recheck resolution would be order-sensitive there, and the
symptom would be a residual typechecked against the wrong dictionary. The marker
is also ERASED from the clause's types (zero `$given` bytes reach a `.ssa`,
measured), so a re-check cannot re-resolve even in principle.

## 3. What the elaborated program is

Elaboration is the call-site half of the plan's §6: the clause's pattern list
already carries the dictionary binder (the source spells it), and
`Infer.spliceGivens` inserts the resolved instance's qualified name as the extra
argument at every call site whose callee has a `given` domain. The same splice
runs twice — once in the checker, so the dictionary's own type meets the erased
`C τ` domain (the soundness seat), and once in the rewrite, so the tree the
lowering sees is the tree the checker typed.

Measured on `examples/research/given-alternative/GivenAlt.elm`, the emitted
`main` calls `$q_GivenAlt_x2ealtFirst()` and passes the result as `choice`'s
first argument — a direct call, no dispatch, no new runtime.

**The TYPE-level seat has landed; the ELABORATION has not.** The WBY target is
first-class FUNCTORS — "`{ M : S } -> t` become first-class functor types"
(§2.3, `osier-related-work.md:736`) — and its two halves are now split cleanly.
The **type-level half landed** as A3f (`main @7c1dbfe`): a functor whose domain
is a one-field record whose field type **contains** a binder
(`{ m : S } -> t`, `S` a record of polytyped fields) is admitted and **checked**,
so an inline package literal is a legal argument and a package may be built as a
clause result — the seat A2b's `isForall` dispatch could not reach, now
dispatched on `containsForall`. Its example is
`examples/research/a3f-functors/` (gate row `a3f_example`), and its accepts are
pinned by `a3f_pkg_named`/`a3f_pkg_inline`/`a3f_pkg_result`/`a3f_pkg_hof`/
`a3f_pkg_direct`. The surface is the ordinary record spelling with a lowercase
field; WBY's capitalised `{ M : S }` does not parse (record fields are
lowercase-only), and v1 is **non-dependent** — a functor's result type may not
mention its package's fields.

What is still parked is the **given re-elaboration**: making the implicit
arguments of A3's `given` resolution BECOME package applications (the splice
inserting `F { m = inst }` instead of a dictionary value). That is
**A3b-functor-reelab**, its own unit, and nothing above needs it. v1 elaboration
of `given` is dictionary passing, ratified as D3, and the two halves **coexist**:
a functor may take a dictionary as an ordinary argument.

## 4. The examples (and what they prove)

- `examples/research/given-alternative/` — the trout `Alternative` shape: an
  `Alt` class with `empty`/`orElse`, one `given` instance, and a PARAMETRIC
  consumer `choice : (given Alt a) -> List a -> a` resolved to it. Prints
  `"7|none"`; gate row `given_alt`.
- `examples/research/given-codec/` — the I7 Tier-2 codec: the dictionary the
  resolver passes IS the Tier-1 `Codec a` GADT value, with TWO instances of one
  class coexisting (the constraints are concrete) and a decode/encode round trip
  (`"42|hi"`); gate row `given_codec`. The same directory carries
  `GivenCodecParametric.elm`, the design's parametric spelling, which is REFUSED
  (see §5); gate row `given_codec_parametric`.
- `examples/research/a5-hkt/` — the `Functor` class over a type CONSTRUCTOR: the
  second class shape after §1's `Show a` (the first is a class over a type, this
  is a class over a constructor). `type Functor f = Functor { fmap : (a -> b) ->
  f a -> f b }` with `f : Type -> Type`, one instance `given functorList :
  Functor List`, the parametric consumer `fmap : (given Functor f) -> (a -> b) ->
  f a -> f b`, and a program reading it at two element types (`"1,2|6,8"`); the
  Maybe twin is a separate module because resolution runs once per callee clause
  (§5.7's rule); gate row `hkt_example`. The kind machinery behind it is A5's and
  is documented in `docs/hkt.md`.

## 5. The boundaries (each MEASURED, none of them a soundness hole)

1. **Wildcard imports drop instances.** An instance reachable only through
   `import X exposing (..)` is not a candidate — the table is built from
   explicitly bare-exposed names. The refusal is `no instance for …`, the SOUND
   direction, pinned by `a3_given_wildcard`. This is the M3 wildcard-import
   limitation (TODOS 2026-11-24 (9)), not an A3 rule.
2. **A constraint over a GADT INDEX is refused.** `(given Codec a)` where `a` is a
   direct index of a GADT type constructor is RIGID in the signature
   (`Env.gadtIndexVars`), so no candidate can unify and the wrong-type refusal
   fires with a near-miss candidate quoted. Pinned by `given_codec_parametric`;
   this is the first thing the I7 Tier-2 story needs next.
3. **Cross-unit insertion is not implemented.** The table is the unit's: a caller
   in another module must still pass the dictionary explicitly, and omitting it is
   a type error (pinned by TestMain's cross-unit row). A U3b would merge the table
   into `Env` the way schemes already merge.
4. **A `given` consumer cannot call another `given` function at its own
   constraint type.** Inside a clause whose constraint is `(given C a)` with
   flexible `a`, a call to any function with a `given C τ` domain inserts the
   resolved dictionary, and the checker unifies that dictionary's type with the
   domain — which commits `a` to the instance's type. The definition then
   specializes a variable its annotation promises to keep general:
   `annotation is too general: the definition specializes a type variable the
   annotation promises to keep general`. MEASURED three ways: the RECURSIVE
   consumer (`choice` calling `choice rest`) refuses; a NON-recursive one calling
   a trivial `identity : (given Alt a) -> a -> a` refuses identically; and the
   same recursion with a CONCRETE constraint (`(given Alt (First Int))`)
   compiles. So it is the inserted dictionary, not recursion. The working shapes
   are an ordinary-argument helper (`foldAlt`, what the example uses) or a
   concrete constraint.
5. **A `given` function used as a VALUE** (`f = render`, no application node) takes
   no dictionary; its type is the erased `C a -> …` and the dictionary leaks as an
   explicit parameter at that use. Not refused, not pinned.
6. **A `given` in a `let`-bound function's signature** is not walked by the
   validator (it walks top-level declarations). Harmless — such a clause resolves
   nothing — but the marker there means nothing.
7. **Two instances of one class make a PARAMETRIC consumer ambiguous**
   (`Alt (First Int)` + `Alt (Last Int)` → `ambiguous instance for … .Alt a`).
   Concrete constraints stay precise; this is the §2 incompleteness measured on
   the trout shape (`examples/research/given-alternative/GivenAltTwoInstances.elm`
   is the in-tree reproducer).

## 6. The parked list (plan §9, unchanged)

Superclass search; inductive search (an instance whose premise needs another
resolution — WBY's point-wise strictly-smaller termination rule belongs here);
defaulting; LOCAL instances (let-bound dictionaries — the table is top-level
only); the functor **elaboration** over the package seat — A2b landed the
positions and checks, A3f landed the functor TYPE and its application check
(`{ m : S } -> t`, §3), and what remains is the given re-elaboration that would
splice package applications instead of dictionaries (**A3b-functor-reelab**);
row-polymorphic signatures (never claim "1ML-style": 1ML has no row
polymorphism); global uniqueness/canonicity (abandoned, §2); the Lean
`Resolves` relation (stage 4/5 — v1's soundness is GATE-level, not mechanized);
the `{| r |}` bare-tail-first spelling (a parser gap).

v1 has **no search**: one table pass, so the termination restriction is vacuous
here and belongs to the inductive-search item above.

**The `given` inside a polymorphic `type` binder stays parked (A4's U4 / P6).** A4 spelled
every dictionary EXPLICITLY — `{ run : (type f. Functor f -> (a -> f b) -> s -> f t) }` passes
`functorIdentity` by hand, which is A3's D3 elaboration (`Functor f =>` *is* that arrow after
dictionary passing; `docs/lenses.md`). Resolving a `$given` domain of a freshly instantiated
polytype at an application is its own unit with its own red-first rows. Both walls are pinned
now, verbatim on the A4 tree (`ecd6ba7`):

```
PASS a3_given_parked: err type error at 26:16: a `given` constraint inside a polymorphic `type` binder is parked (A2b)
PASS a3_given_rank2: err type error at 24:19: a `type` binder is allowed only in a function's argument or result position, a record field, or a let annotation
```

They are two different walls: the first is the `given` INSIDE a binder (U4 flips it); the second
is a binder inside the constraint's class argument (it stays).

## 7. Reproduce

```sh
cd vendor/qbe && make                       # once per checkout
node osier-compiler/run.js examples/research/given-alternative/GivenAlt.elm /tmp/a.ssa
cat /tmp/a.ssa                              # a bundle = accepted; "err …" = refused

tools/qbe/qbe-mk.sh examples/research/given-alternative/GivenAlt.elm \
    GivenAlt.main /tmp/alt && /tmp/alt/GivenAlt GivenAlt.main     # -> "7|none"

tests/elm-fixtures/run-elm-gate.sh          # the rows: a3_given_*, given_alt, given_codec, given_codec_parametric
```

The gate rows are the register of what is pinned: `a3_given_show`,
`a3_given_decode`, `a3_given_here` (positives), `a3_given_ambig`,
`a3_given_none`, `a3_given_wrong`, `a3_given_parked`, `a3_given_rank2`,
`a3_given_wildcard` (refusals), plus `given_alt`, `given_codec` and
`given_codec_parametric` for the two examples. TestMain's `a3GivenU2Rows` /
`a3GivenU3Rows` pin the table, the recorded choice, the insertion and the
clause-shape invariants that a fixture cannot read.
