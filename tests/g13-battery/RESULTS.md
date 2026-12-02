# G13 — the fresh adversarial battery against the DOMAIN-BASED escape rule

**Status: GREEN — the 2 UNSOUND ACCEPTS this battery found are now REFUSED
(fix row G13-U1, closed; see §G13-U1 below).** The battery reproduces its record
(`tools/g13-battery.sh` → exit 0), and the record now demands the refusal on both
chain rows: `30 probes — 22 refused, 8 accepted (30 sound, 0 unsound holes)`.

- Probe unit (the discovery): tree `cnc/wt/w537`, cut from `main` @ `623db03`.
- Fix unit (G13-U1): tree `cnc/wt/w541`, cut from `main` @ `4b76ecc`.
- Compiler bundle the ORIGINAL table below was measured on:
  `osier-compiler/compiler.js` md5 `44fda9aa82f091fc6a2ef3832771fd86`
  (a pristine rebuild — the same digest w529's green full-suite run recorded; the
  probe unit changed no compiler source). The §G13-U1 numbers were measured on
  `46169d0530c2e926bfde3a35d859b5a7`, the bundle this unit's seat change produces.
- Probes: `tests/g13-battery/*.elm` (30). Runner: `tools/g13-battery.sh`
  (standalone; it registers nothing in `tests/elm-fixtures/run-elm-gate.sh`).

```sh
tools/g13-battery.sh            # exit 0 = every probe reproduces the record
tools/g13-battery.sh --only chain
tools/g13-battery.sh --keep     # leave the scratch .ssa/.s/binary for inspection
```

Every probe is classified against what its TYPES claim:

| class | meaning |
|---|---|
| `refuse <substring>` | must be refused, and the refusal must name the seat (substring appears in the error) |
| `run <value>` | must be ACCEPTED and, built natively and run, print the value the types claim (a sound accept) |
| `hole <value>` | ACCEPTED and prints a value that CONTRADICTS the types — an unsound accept; `<value>` is the sound value, so a later fix flips this row loudly |
| `clean` | must be ACCEPTED (compile-only; a sound positive whose runnable form a concrete label-variable row cannot spell — see each probe's comment) |

## The results table (MEASURED, this tree, this bundle)

`refused by name` / `prints` are the runner's own lines; `sound` is the verdict.

| # | probe | shape (what it tries) | class | observed | sound? |
|--:|---|---|---|---|---|
| 1 | `g13_tail_direct` | the bare drop: the Here branch returns the refined tail `rest : HList rho'` where `HList rho` is expected | refuse `escaping row equation` | refused, "returned only its tail where the full row is expected" | sound |
| 2 | `g13_tail_let2` | two-`let` laundering of the same tail | refuse | refused, same message | sound |
| 3 | `g13_tail_annot` | a `let` SIGNATURE in the branch names the head row (`ys : HList rho; ys = rest`) — an alias through a different binder | refuse | refused, same message | sound |
| 4 | `g13_tail_tuple` | the tail hidden in a pair and projected (`Tuple.first ( rest, 0 )`) | refuse | refused, same message | sound |
| 5 | `g13_tail_inner_nested` | the drop hidden inside an INNER case that does not refine the row | refuse | refused, same message | sound |
| 6 | `g13_tail_localhelper` | the alias forced through a `let`-bound helper's SIGNATURE (`keep : HList rho -> HList rho; ys = keep rest`) | refuse | refused, same message | sound |
| 7 | `g13_tail_two_pattern` | TWO refinements in ONE pattern (`HCons _ (HCons _ rest2)`) — a two-link chain, both equations live in the same branch | refuse | refused, same message | sound |
| 8 | `g13_tail_innercase` | one-step drop through an inner case | refuse | refused, same message | sound |
| 9 | `g13_tail_lambda_destructure` | **THE CONTROL**: the chain shape with the second destructure by a LAMBDA pattern (a global unify, so the middle link is in the substitution) | refuse | refused, same message | sound |
| 10 | `g13_rebuild_foreign` | rebuild arm with a FOREIGN label; unfrozen it would absorb it into the equation's flex tail | refuse `escaping row equation` | refused | sound |
| 11 | `g13_rebuild_field` | rebuild arm that would DETERMINE the equation's unconstrained field type | refuse `cannot unify` | refused (`cannot unify ... W {a:b| c} with ... W a b`) | sound |
| 12 | `g13_rebuild_labelvar` | rebuild arm whose equation field label is a VARIABLE and the presented row a literal label | refuse `escaping row equation` | refused | sound |
| 13 | `g13_rebuild_nested` | rebuild arm whose equation FIELD TYPE is a row with a free tail; the presented inner row would extend it | refuse `escaping row equation` | refused | sound |
| 14 | `g13_rebuild_dup_swap` | duplicate-label equation body with the two occurrences' TYPES swapped | refuse `cannot unify Int with String` | refused | sound |
| 15 | `g13_quote_refined` | template body reads the branch-refined field of an ambient record | refuse `CodeResult tier_R` | refused, the full tier_R message | sound |
| 16 | `g13_quote_lambda` | the same read inside a LAMBDA in the template (a refined head reaching the result through a lambda captured in a quote) | refuse `CodeResult tier_R` | refused | sound |
| 17 | `g13_discharge_wrong` | type equation `a ~ Int`, branch returns a `String` at `a` | refuse `escaping row equation` | refused ("this branch's refinement of a (to String)") | sound |
| 18 | `g13_discharge_occurs` | the `a ~ List a` equation escaped by returning the field | refuse `is rigid` | refused | sound |
| 19 | `g13_discharge_tuple` | tuple equation `a ~ (a1,b1)`, branch returns one component | refuse `is rigid` | refused | sound |
| 20 | `g13_existential` | a constructor's existential reaching the result (`Some v -> v : Int`) | refuse `is rigid` | refused | sound |
| 21 | **`g13_chain_two_case`** | **the two-step tail-to-head chain: the Here branch refines `rho`, an INNER case on the tail refines `rho'`, the branch returns `rho''` at `HList rho`** | **refuse `escaping row equation`** (was `hole 1`) | refused, "returned only its tail where the full row is expected" (was: ACCEPTED, printed `3`) | sound — **closed by G13-U1** |
| 22 | **`g13_chain_three_case`** | the same chain at depth 3 | **refuse `escaping row equation`** (was `hole 1`) | refused, same message (was: ACCEPTED, printed `4`) | sound — **closed by G13-U1** |
| 23 | `g13_pos_rebuild` | the domain-preserving REBUILD inside a branch (an `HCons lbl x rest` rebuild at the full row) | run `42` | accepted, prints `42` | sound accept |
| 24 | `g13_pos_quote_ambient` | a template over an AMBIENT record field the signature names | run `"r.y + 1"` | accepted, residual text `r.y + 1` | sound accept |
| 25 | `g13_pos_quote_nested` | a template that reads the OUTER branch's refined field, inside an INNER branch (the ambient store is "before the NEAREST branch") | run `"r.x"` | accepted, residual text `r.x` | sound accept (see the note) |
| 26 | `g13_pos_binder` | the label binder removes the label a reference established | run `"(\x -> x + 1)"` | accepted, residual text | sound accept |
| 27 | `g13_pos_eval` | the classic GADT evaluator (per-ctor type equations discharged at the branch result) | run `42` | accepted, prints `42` | sound accept |
| 28 | `g13_pos_lvar` | the witness path at a CONCRETE row (`Expr { x : Int } Int`, `Here`'s label committed by the row) | run `"(1 + x)"` | accepted, prints the residual | sound accept |
| 29 | `g13_pos_select` | the crux selection under a branch-local row refinement | clean | accepted | sound accept |
| 30 | `g13_pos_splice_labelvar` | a spliced `Code env Int` whose context is established by a LABEL VARIABLE's reference, returned at the branch-refined `env` | clean | accepted | sound accept |

Summary line the runner printed BEFORE the fix:
`30 probes — 20 refused, 10 accepted (28 sound, 2 unsound holes)`; it now prints
`30 probes — 22 refused, 8 accepted (30 sound, 0 unsound holes)`.

## HOLE 1 (CLOSED by `G13-U1`, below) — the chained-refinement drop (two rows: `g13_chain_two_case`, `g13_chain_three_case`)

**What the types claim.** `bad : type l t rho. Has l t rho -> HList rho -> HList rho`.
The `Here` witness refines `rho ~ { l : t | rho' }`; `HCons _ _ rest` is the tail
`rho'`. The program destructures the tail AGAIN with an inner `case`
(`rho' ~ { k : s | rho'' }`), and returns `rest2 : HList rho''` where `HList rho`
is expected. `rho = { l, k, rho'' }`, so the returned value is one (or two) cells
SHORTER than its type says. `hget (Here (Label "l"))` on the result must read the
first cell (`1` in the probe's list); it reads `3` (two-step) / `4` (three-step).
**MEASURED**: the built binary prints `3` / `4` (exit 0), no crash, no diagnostic.

**Why it is unsound.** The runtime representation of `HList rho` is the cons chain;
a two-cell-shorter chain at the full row type makes every witness-indexed read
return a value from a DIFFERENT position — silent wrong answers, the exact class
of the two previous-rule counterexamples the hunt found (let-laundering and the
wildcard leak), reached by a different route.

**Which seat, and why it misses it** (the control in row 9 is the discriminator):

1. The inner `case`'s pattern unification runs in BRANCH mode: `rho' ~ { k : s | rho'' }`
   is pushed as a DELAYED EQUATION on the store (`unifyBranchM`,
   `Type/Infer.elm:4391`), not bound in the substitution.
2. `inferCaseClause` (`Type/Infer.elm:3556`) snapshots the store before the
   branch and calls `restoreEqsM` (`:4382`) at branch end, so **the middle link
   `rho' ~ { k | rho'' }` is DROPPED when the inner case returns**. `rho'` stays
   an unbound variable.
3. `InferState.refinedTails` (`:427`) records only the PAIR of ids `(rho, rho')`
   (`unifyBranchM`'s `newTails`, `:4430-4459`) — the equation BODY is not
   retained (unlike the KType equations, whose bodies survive in
   `refinedTypeEqs` precisely so the clause-level occurs check can run — the
   row analogue is missing).
4. The alias that drops the value is made at the ENCLOSING clause's result unify
   (`unifyResultM :3781` / `unifyClauseResultM :4091`), after the inner branch's
   equations are gone. There `dropIntroduced` (`:4200`) asks `tailReachesHead`
   (`:4176`) whether the recorded tail `rho'` reaches `rho` — and `rho'` no
   longer names `rho''` anywhere, because that link lived only in the dropped
   store. The unify binds the INNER tail `rho'' := rho`; no recorded pair has it
   as a head. `resultIsTail` (`:4221`) zonks `postPattern`, where `rho''` is
   still unbound, so the direct arm's third conjunct is false too.
5. **The control** (`g13_tail_lambda_destructure`): the SAME program with the
   second destructure written as a LAMBDA pattern — a non-branch unify, so the
   middle link is BOUND in the substitution — is REFUSED with the same tail
   message. So the hole is not "the rule is blind to chains"; it is that the
   chain's middle link is branch-store state that does not survive to the unify
   that is checked. `g13_tail_two_pattern` (both links in ONE branch) is also
   refused, which isolates the cause to the store's lifetime, not to the chain
   shape per se.

**Fixed by `G13-U1`** — see the next section, which supersedes this one's
"not fixed here" status. The red-first fixture it named is the two chain rows
flipped in `tools/g13-battery.sh`; the two `run` rows (`g13_pos_*`) and the
existing `rowgadt_escape{,_launder,_wildcard}`, `rowgadt_shape_rebuild`,
`typedquote_binder_alias` rows stayed as they were.

## G13-U1 — the chain composes: the fix (MEASURED, tree `cnc/wt/w541` @ `4b76ecc`)

**The cause is the one §HOLE 1 names, and the shape of the fix is its step 3**: a
row equation's TAIL survives its branch (`refinedTails`, head+tail ids) but its
BODY does not, so the link between two tails of a chain is gone by the time the
enclosing result unify asks the question.

**The seat.** `InferState.refinedRowEqs : List (VarId, Type)` — the ROW mirror of
`refinedTypeEqs`, populated in `unifyBranchM` for every pushed equation whose body
is a `TRecord` (first equation per target wins, like the KType list). It is a
recording, never a live store: the discharge sites still read `uni.eqs` only, so
branch semantics are unchanged, and `restoreEqsM` still drops the store at branch
end exactly as before.

**The check.** `tailReachesHeadThrough` (and its one-link helper `rowTailOf`):
`tailReachesHead` on a var's ZONKED substitution, else follow ONE tail link
through the retained body, up to a 16-link fuel bound. `dropIntroduced` reads it
for all three baselines (post-pattern, pre-result, post-result), so the existing
"this unify NEWLY made the tail reach its head" discipline is unchanged; a chain
that was already closed before this unify still does not fire. It walks only the
TAIL SPINE, never a zonked-and-occurred field type, because a field type may name
an unrelated row (`HList rho`).

**Why it is the sound direction on both sides** (the battery is the oracle; the
argument is why it should hold):
- The UNSOUND direction: a chain `rho ~ {l|rho'}` / `rho' ~ {k|rho''}` refined in
  NESTED branches, with this unify binding `rho'' := rho`, IS the drop — the
  returned value is 2 (3 at depth 3) cells shorter than `HList rho` claims. Both
  hole rows now refuse with the seat's own words.
- The SOUND direction: the retained bodies are consulted only from a recorded
  TAIL, and only for a link that exists in a branch that actually refined it. A
  domain-preserving REBUILD never binds the tail, so its chain stops at the first
  hop (`rebuildMatches` still decides that arm) — `g13_pos_rebuild` still prints
  `42`, and the six other `g13_pos_*` accepts are unchanged.

MEASURED on the fixed bundle (`compiler.js` md5 `46169d05…`):

```sh
tools/g13-battery.sh                    # exit 0
#   g13-battery: 30 probes — 22 refused, 8 accepted (30 sound, 0 unsound holes)
#   g13-battery: GREEN — every probe reproduces its recorded behaviour
tools/g13-battery.sh --only chain       # both rows: refused by name (escaping row equation)
```

RED-FIRST, measured BEFORE the compiler change (pristine `Type/Infer.elm`, manifest
already flipped): `FAIL g13_chain_two_case ACCEPTED but the record refuses it` and
the same for `g13_chain_three_case` — `g13-battery: RED — 2 probe(s) diverged`.

The unchanged-direction gates for this unit (all MEASURED on these bytes):
`tests/elm-fixtures/run-elm-gate.sh --only 'rowgadt|lens|hkt|a2b|rank2|aliassador|labelget'`
→ `PASS=121 FAIL=0`; full TestMain; the corpus byte-identity anchor
`tools/osier-corpus-ssa.sh` → `196 artifacts = 196 baseline entries`, BYTE-IDENTICAL;
`tools/qbe-bootstrap.sh --emit-check` → OK. The numbers that matter are in the
unit's handoff, since they are re-measured at landing.

## Sound-accept notes

- `g13_pos_quote_nested` is the one probe whose acceptance depends on a SCOPING
  reading: the typed quote's ambient store is "the store as it was before the
  NEAREST enclosing branch" (`Type/Infer.elm:1961-1963`), so an OUTER branch's
  row equation is AMBIENT at an INNER branch and the template may read the
  outer-refined field. It is sound because the GADT constructor cannot build a
  value whose row lacks the field: every value the branch can see really has it.
  It is recorded so a future narrowing of the ambient store to "before the
  outermost branch" is a deliberate change, not an accident.
- `g13_pos_select` / `g13_pos_splice_labelvar` are compile-only: a CONCRETE
  record row cannot commit a label VARIABLE in a select/access position on this
  tree (MEASURED while building the positives: `missing field l` / `missing field
  x` at the call, and the named refusal `record field \`l\` is a label variable
  here, not a literal field` for `r.l`), so the runnable forms of those two
  positives could not be written. That is a pre-existing, sound-direction
  over-refusal (out of scope; reported, not fixed).

## What this battery does NOT show

- It is a probe battery, not a proof: 0 unsound accepts on THESE shapes is not
  "the rule is sound". The record's own claim is the same one the paper makes
  (§"sufficiency is empirical"): the rule was attacked on the shapes the A7/A4/A3
  arcs and the previous hunt name, and one hole was found.
- The two HOLE rows are measured on the NATIVE path only (`elm -> .ssa -> qbe ->
  cc`); no second backend exists to cross-check (VAL-REMOVAL V3 deleted the val
  arm).
- The probe set does not exercise: an FSM-style chained index (the D1 doc's
  over-refusals), duplicate LABEL variables, rank-2 binders at a branch result,
  or a quote whose SPLICE is itself a quote (only the single splice and the
  binder were probed).
- `g13_pos_*` proves the acceptance direction for the shapes it writes; a
  seat-by-seat mutation test (flip `freezeBody`, `rebuildMatches`, the tier gate
  one at a time and watch rows flip) was NOT run — it needs compiler rebuilds and
  is the fix units' job.
