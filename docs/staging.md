# Compile-time staging (`--stage`) — how to write a generator

H4 of the staging arc (TODOS).  One driver invocation runs a generator AT
COMPILE TIME, splices its output as a source module, and compiles that module
together with your program — so the generated text goes through the ordinary
parser and checker, and a generated module that does not typecheck fails the
build with the checker's own words.

The surface itself is H1a's (`.< … >.` quote, `.~e.` splice, `Staging.Code`);
this note is about the hook that consumes it.

## The command

```
QBE_ENTRY=<Mod>.<fn> node run.js --stage <Gen>.<entry> <gen-src…> -- <src…> <out.ssa>
```

run from `osier-compiler/`, where `<Mod>.<fn>` is the entry of the program you
are BUILDING (exactly as without `--stage`).  Example — the gate's own fixture:

```
cd osier-compiler
QBE_ENTRY=StageHookMain.main node run.js --stage StageHookGen.emit \
    core-libs/Staging.elm ../tests/elm-fixtures/stagehook_gen.elm \
    -- ../tests/elm-fixtures/stagehook_main.elm /tmp/out.ssa
```

What happens, in one process:

1. **Stage 1** interprets `<Gen>.<entry>` over the sources BEFORE the `--` on
   the interpreter lane (`Mid/Interp.elm`, the `--interpret` arm: no emit, no
   qbe, no cc).  The entry must answer a `String` — the TEXT of a module, which
   the generator produces by observing its template with `Staging.render` (the
   raw `Code` is opaque, so `render` is the only way out).  The lane frames a
   String result as `"` text `"` and a newline, with the interior NOT escaped;
   the hook strips that frame positionally, on bytes.
2. The text's own `module <Name> …` header names the module.  The text is
   written as `<Name>.elm` into the staging dir — `$OSIER_STAGE_DIR`, default
   `<out.ssa>.stage` — so the artifact that was compiled can be read after a
   failure.
3. **Stage 2** prepends that file to the sources AFTER the `--` and compiles the
   group in the same invocation.  The generated text is re-parsed and
   re-typechecked like any source.  That re-check IS v1's soundness discipline:
   nothing but bytes crosses the stage boundary (no tree, no store, no equation
   set), so no unsoundness can ride across it.

Every failure that prevents a program — the generator crashing, text that is not
a module, text that does not typecheck — answers in the ordinary `err <msg>`
payload a compile error uses (exit 0), so one convention covers the output file
whether the program or its generated module was refused.

### Why two source lists

Stage 1 typechecks its WHOLE source set before it runs anything (MEASURED), so a
single list that also carries the stage-2 program is refused at the program's own
reference to the generated name (`type error at 16:21: unknown name: classify`).
The `--` split is therefore not a convenience: it is what makes the hook usable
for the case it exists for.

## Writing a generator

A generator is an ordinary module with an entry that answers `String`:

```elm
module MyGen exposing (emit)

import Staging


emit : String
emit =
    Staging.render (.<module MySpec exposing (answer)

answer : Int
answer = .~ Staging.text (String.fromInt (6 * 7)) .
>.)
```

`Staging.Code` is OPAQUE (`type Code = Code String`, constructor not exposed), so
the template's type is `Code` and the entry's is `String`: `Staging.render` is
the one-way observer (`Code -> String`), `Staging.text` is the only
`String -> Code` door (a template's `.~e.` splice takes `Code`, so a computed
String goes through it), and `Staging.quote` composes pieces — which is why
`"(" ++ code ++ ")"` no longer typechecks.  Both ends of the discipline are
refused BY NAME, and the gate pins the MEASURED words: a splice of a bare String
literal (`.~ "foo" .`) answers `cannot unify Staging.Code with String`
(the `stagenostr` row), and `++` on a `Code` value answers
`cannot unify appendable with Staging.Code` (the `stageconcat` row).  Red-first:
on the pre-U1 lib (`type alias Code = String`) both fixtures COMPILE, so those
two rows are what make the rule structural instead of a convention.

Rules the hook depends on:

- **The text must start with a `module <Name> …` header.**  That header is the
  only thing that names the file; text without one is refused by name rather
  than written under a guessed name.
- **The text must be source this compiler accepts.**  It is parsed and
  typechecked from scratch, so a typo in the template is a build failure, not a
  silent no-op — that is the feature.
- **Be deterministic.**  Two runs must answer identical bytes (the gate pins it).
  A generator that reads the clock, the environment or a file makes the build
  unreproducible.
- **`Staging` is NOT ambient.**  A generator opts in with `import Staging` and
  the compile lists `core-libs/Staging.elm` explicitly (the H1a convention; the
  gate's `stagerow`/`stagehook` rows show the shape).  MEASURED: adding the lib
  to the fixed corpus does NOT move any of the 159 corpus artifacts, so making
  it ambient is permitted — it is simply not done here, because the corpus SET
  belongs to the byte-identity oracle and this unit does not change it.
- **H1a's one syntax limit** carries over: a lower-case letter straight after a
  splice's closing dot reads as a record access (`.~x.y` is `x.y`), so put a
  space or a non-letter after it.
- **Keep Ints in records or `let` bindings, not tuples.**  Stage 1 runs on the
  interpreter lane, which answers a SHIFTED value for an Int carried through a
  tuple: `String.fromInt (Tuple.second ( "b", 2 ) * 10)` answers 160 there and 20
  on the native lane (MEASURED, pre-existing; `Interp.elm` is out of H4's
  scope).  Records are correct on both lanes.

## What the gate pins

`tests/elm-fixtures/run-elm-gate.sh`, one row per property (fixtures
`stagehook_gen.elm` / `stagehook_main.elm` / `stagehookspec.elm`):

| row (as the gate prints it) | property |
| --- | --- |
| `stagehook_main` | end-to-end: one `--stage` invocation, then qbe + cc + run; stdout is the pinned value |
| `stagehook_main` | the HAND-WRITTEN twin pair compiles and answers the same value |
| `stagehook_main` | the module the hook WROTE is byte-identical to the twin |
| `stagehook_main` | two runs write byte-identical text |
| `stagehook_bad` | text that does not typecheck fails with the checker's words |
| `stagehook_nomod` | text that is not a module is refused by name |

## The typed route (`.[ e ].` → `Code ctx τ`)

H2/H3's typed quotes are the same staging discipline with TWO indices (L1d U2):
`.[ e ].` parses its body as an EXPRESSION, the checker types that body at the
AMBIENT store (the store as it was before the nearest enclosing case branch), and
the quote's type is `Code ctx τ` — τ the body's type there, and `ctx` a RECORD
TYPE recording the labels the body's code still needs, `{}` when it needs none.
`Code τ` (one argument) is the sugar for `Code {} τ`, the same
`TRecord { fields = [], tail = REmpty }`, so the two spellings cannot drift.
`Code` is a checker builtin (`TCon "Code" [ ctx; τ ]`) and never unifies with
`String`, so a residual cannot be forged as text and re-indexed.

A hole `.~e.` inside the body is SITE code, and its ZONKED type decides what the
hole means:

| the site expression's type | the hole | the rule |
| --- | --- | --- |
| `Label l` | a LABEL REFERENCE: it stands for the label's TYPE `a` | Q-REF: the quote's context must HAVE the label — `ctx ~ { l : a \| β }` is unified at the body's store, so a flex context is BOUND by the reference, and a concrete or rigid one is CHECKED (a rigid context with a branch equation discharges like a selection) |
| `Code ctx τ'` | a splice: it stands for a `τ'` | Q-SPLICE: the context must be the SAME `ctx` as the quote it is spliced into, which is what carries a spliced quote's free labels into the outer one |

and the LABEL BINDER `.[ .\( lbl ) -> e ].` is the prefix that REMOVES one
label from the context: the body is checked as above with Γ extended by the label
term, and the context is then SPLIT — `ctx ~ { l : a | ctx' }` — at the SITE
store (so a context that only resolves through a branch equation leaves a
branch-local tail in the result, and the existing escape rule refuses it). The
answer is `Code ctx' (a -> τ)`: the function type is REAL (the lowering is a
residual lambda `(\name -> body)`), and the remaining context says which labels
the residual still needs. A label TERM is a literal `Label "x"` or a variable
already in scope at `Label l`; anything else is refused by name — in particular a
binder cannot INTRODUCE a name, because the residual's name is the label's
run-time value (a label is its string, A7b), so a name nothing binds has nothing
to print.

At run time a typed quote's value IS the text `Staging.quote` builds: the parser
desugars `.[ e ].` into `Staging.render (Staging.quote [ … ])` — the raw route's
application under the raw lib's observer, with each splice's typed value lifted
through `Staging.text` (a typed `Code` value is a bare String at run time, while
the raw `Code` is nominal) — and the lowerer sees only that.  The wrap is what
keeps the typed level's runtime value a `String`, and it is added at PARSE time so
the expander and the lowerer see the same node.  Which is why the whole feature
needs one typed runtime function:

| name | scheme | why it is sound |
| --- | --- | --- |
| `render` | `Code {} a -> String` | the identity: the value already IS the text (the parse-time `Staging.render` wrap above is what makes the identity honest). THE ONE-WAY DOOR, and it takes CLOSED code only — an open quote's context cannot unify with `{}`, so open code reaches text only through binders that name every label it holds. There is no `String -> Code τ` in the language, and this note's gate rows pin its absence. |
| `codeOfInt` | `Int -> Code ρ Int` | prints the literal (`Prelude.fromInt`), so the text it answers re-parses as the SAME Int: a template it is spliced into is well-typed by construction. POLY in the context — a printed literal needs no label, so it lives under any context. This is the only value→text lift. |

### The binder position — the reference, and what it buys

A staged interpreter's variable case wants a TOKEN: a `Code` value whose text
names a binder of the emitted module at the type the program's `env` row records
for it. L1c refused that with `codeOfLabel` — a trusted function whose
precondition (the token's SPELLING names a binder of that type) is a run-time
`String` no type mentions, so the checker could not discharge it at the call
site. The binder position replaces the lift with THREE RULES, none of them
trusted:

1. THE REFERENCE `.~lbl.` mints the token, and its licence is the quote's
   context: the reference binds `ctx ~ { l : a | β }`, so the value's type
   records the label it names. The label term's index is the literal itself
   (A7b: tied by construction, no solver).
2. THE BINDER `.[ .\( lbl ) -> e ].` consumes one label from that context, so a
   `Code` value whose context still holds `l` cannot be rendered — only a quote
   inside a binder naming `l` can be. What the rule enforces is that a binder
   must FIND its label in the zonked context, NOT that a label is bound at most
   once: a REFERENCE-established inner context keeps a flex tail, so a second
   binder of the same label is accepted there as a VACUOUS binder (sound — the
   token is bound by the inner lambda and the outer one is unused). A refusal
   fires only when the context no longer HAS the label — `typedquote_binder_dup`
   is that case, its inner context being closed (`{}`).
3. `render` takes `Code {} a`, so text is produced only by a chain of binders
   that removed every label the context held. By induction on the chain, every
   free identifier in the rendered text is bound by a residual lambda of the same
   name, at the type the context recorded for it. THE MECHANISM, because the
   induction's step is a checker rule rather than a comment: the context index is
   FAITHFUL, and what makes it faithful is the branch-result REBUILD test — a
   branch result is accepted as the declared rigid context only when the
   presented row unifies with the branch equation's body FROZEN (its field types
   and its row TAIL marked rigid, the same discipline `unifyUseM` applies to a
   discharge). Unfrozen, the row unifier pushes a foreign label into the
   equation's flex tail, so a reference-established context (`{ x : a | b }`, a
   field and a flex tail) "rebuilt" the declared `env` and
   `render (.[ .\( Label "q" ) -> .~( g (Here (Label "q")) ). ].)` printed
   `(\q -> x)` — a free token from a type-checked program (MEASURED on
   `a432915`; `typedquote_binder_branch` pins the refusal).

That is the whole claim, and the gate pins it in both directions: the positives
`typedquote_binder_ok` (the residual `(\x -> x + 1)` from a running program) and
`typedquote_ref_merge` (two references' contexts merge, `(\x -> (\y -> x + y))`);
the refusals `typedquote_openrender`, `typedquote_labelref_rigid`,
`typedquote_binder_wronglabel`, `typedquote_binder_dup`,
`typedquote_binder_open`, `typedquote_binder_escape`,
`typedquote_binder_branch` and `typedquote_binder_badname`, each by name.

**What it does NOT guarantee**, said where the claim is made: the ORDER of two
binders whose types are equal. A context is an unordered ROW, so a program whose
two labels have the same type typechecks in either binder order; the emit writes
the binders in the program's reading order and the residual's BEHAVIOUR is what
pins the result. Two further limits are the parser's, not this rule's: a typed
quote written directly inside another typed quote's BODY (not spliced) has its
source text sliced into the residual and is refused at stage 2 — splice the inner
quote instead — and the reference's spelling is the label's run-time string,
which is exactly what makes it the same name the binder emits.  Nor does it
guarantee anything about the TYPED route's timing or `.ssa` size: those are
UNMEASURED, because the economic numbers (`tools/osier-staged-interp.sh`) are
the RAW route's — that script compiles `StagedGen`/`StagedMain`, never
`StagedTypedGen`.

**The DSL's `Var` carries its token** (`Var : Label l -> Code env Int -> Has l
Int env -> Expr env Int`, L1d U3): a program is a function of the code values it
will be staged with, and `compile`'s `Var` arm answers the token. A reference
INSIDE `compile` cannot work: the quote's fresh context is bound before the
signature's rigid `env` arrives (MEASURED), so the token must be SUPPLIED by the
program, not minted by the compiler.

### Writing a typed generator

Two shape constraints, both MEASURED (`StagedTypedGen`'s module comment carries
the reproducers):

- **A rigid result index must be discharged through `Code` at every branch, and
  a branch may answer a LITERAL.**  `compile : type env a. Expr env a -> Code
  env a` over a two-index GADT CHECKS with `.[ 1 ].` (a flex `number`) in an
  `Int`-indexed branch as well as with `codeOfInt n`.  This used to be the
  binding constraint — a literal was refused, `cannot unify Bool with Int` at a
  later `Bool`-indexed branch — and the gate row `flexlit_flagship` is that
  exact program, now accepted, with the residual it produces.  What a branch may
  NOT answer is a literal at an index the literal cannot have: `number` ranges
  over `Int`/`Float`, so a `String`- or `Bool`-indexed branch still refuses
  (`flexlit_string`, `flexlit_boolnum`).  (Diagnosed in `label-variables.md`
  §15: the refusal was the unifier's `FlexConflict` at the RIGID result index,
  not a staging rule — the `Bool`-vs-`Int` message was the plain path's,
  masking it, and a plain literal at a rigid GADT index refused identically.
  O1 gave the discharge a second door; the marker is still checked, so
  `flexlit_float` accepts and the two refusals above stay red.)
- **The emit is a RAW quote with `render` splices.**  The module text is text,
  so the template stays H1a's `.< … >.` and each body is
  `.~ render (compile p) .`; the text pieces around the holes are the SOURCE
  SLICES, so the bytes match the raw route's exactly when the template is
  written without redundant parentheses (`.~ x . + .~ y .` inside `( … )`, not
  `(.~ x .) + (.~ y .)`).  `StagedTypedOracle` compares the two routes' text
  byte for byte at RUN time, one program at a time.

### The flagship through typed quotes (L1d U3), and what the gate pins

The demo in `examples/research/staged-interp` stages ALL SIX programs through
the typed route — the closed ones directly, and each open one inside the binder
that names its labels, with the token supplied by the program (`Var : Label l ->
Code env Int -> Has l Int env -> Expr env Int`; `StagedTypedGen.ref` is the
ordinary function that builds a token from a label term).  The typed residual is
therefore LAMBDA-SHAPED — `answer5 = (\x -> (\y -> (x + y)))` — which is the
owner's D1: a CHECKED binder cannot live on a raw template's definition LHS, so
the typed route has its own pin and the raw route's pin
(`answer5 x y = (x + y)`) stays untouched as the economic measurement.  The
hygiene sentence the route earns is the binder's: every free identifier in the
typed residual is bound by a residual lambda of the same name, because `render`
takes closed code and only a chain of binders can close a context — and the
context index a binder closes over is faithful because the branch-result REBUILD
test (`rebuildMatches`) freezes the equation body (field types and row tail
rigid), so a foreign label cannot be pushed into its tail (§3 above;
`typedquote_binder_branch` pins the refusal, `typedquote_binder_alias` the
legitimate alias that still unifies).

| row | property |
| --- | --- |
| `stagedtyped` | end to end: the typed generator through `--stage`, qbe + cc + run — the RAW route's FULL line (`3:10:7:104:9:true:512256000`) |
| `stagedtypedtext` | the typed residual module is byte-identical to `expected/stagedtyped.module.txt` (lambda-shaped) |
| `stagedtypeddet` | two `--stage` runs write byte-identical typed residual text |
| `stagedtypedoracle` | `render (typed …)` == the raw text's body under the binder's lambda, byte for byte, for every program, in one native binary (`p1=ok:p2=ok:pb=ok:p3=ok:p4=ok:p5=ok:bench=ok`) |
| `stagedtypedopen` | an open program with NO binder is refused at stage 1 (`open code cannot be rendered: bind x first`) — the licence is the binder, measured |

## The Links boilerplate as staged text (I5)

`examples/research/links-staging` generates trout's **Links record** — one field
per route, each a function from that route's payload to its URL — from the
reified route list, through the same `--stage` seam.  It is the smallest example
of the seam used for a LIBRARY rather than a program, and it is where the
two-layer emission rule is written down as a rule:

- **names-as-text go through the RAW layer only.**  A field's name is
  `labelName lbl` (stage-1 text), and so is the path text the desc walk
  produces.  A computed string CANNOT enter a typed quote: a quote's text is its
  SOURCE SLICE, so `.[ "/" ++ labelName lbl ].` puts the literal words
  `labelName lbl` in the residual and stage 2 refuses it.  The generated name is
  therefore not binder-licensed; its licence is the A7b label tie (generator and
  consumer name the same `Label` term) PLUS the stage-2 re-check.
- **identifiers-as-code go through the BINDER.**  A field's value is `render` of
  a binder-closed typed quote, so the residual is lambda-shaped and every free
  identifier in it is bound by a residual lambda the generator wrote:

  ```elm
  links = { user = ((\path -> (\n -> path ++ String.fromInt n))) "/user/", … }
  ```

  `path` is the route's path text, applied at construction (the raw layer is the
  only place a computed string can live); `n` is the caller's payload, and both
  are `ref`-licensed inside the quote.

The walls the shape is built around, each a gate row:

- **the field-name licence must be FAIL-ABLE.**  A generator emitting `userz`
  where the consumer asks `Label "user"` stops the build at stage 2
  (`err type error at 38:5: missing field user`) — `links_mismatch`.
  **What it does NOT catch (measured, recorded rather than hidden):** a route
  list with two same-labelled alternatives generates a record with a DUPLICATE
  field and stage 2 accepts it (first field wins;
  `tests/elm-fixtures/links_dup.elm` is the reproducer).  The re-check licenses
  a wrong name, not a duplicate one.
- **open code cannot be rendered** — a payload fragment with no binder is
  refused by name (`open code cannot be rendered: bind n first`),
  `links_openrender`.
- **a generic walk cannot consume its payload** — `type a. Desc a -> a ->
  String` is refused (`type variable a is rigid (from the signature) and cannot
  be unified with String`), so the bodies are per-branch at CONCRETE indices and
  the route list's `Alt` carries a concrete `Desc Int`/`Desc String`;
  `links_rigid`.  The same wall is why the example's generic `link` takes its
  payload already rendered.
- **consumption is at LITERAL labels** — a generic `getField` with the Alt
  pattern's existential label inside `apply` is refused
  (`… cannot be unified with {l:Int -> String| a}`, the C3 wall), so the record
  is read at `getField (Label "user") links 42` sites.

| row | property |
| --- | --- |
| `links_main` | end to end through `--stage`: the generated record consumed at a literal label beside the rank-2 `apply` (`/user/42\|user=/user/42=>42;search=/search/q/cat=>cat;`) |
| `links_emit_text` | the module the hook WROTE is byte-identical to `expected/links_emit.module.txt` |
| `links_det` | two `--stage` runs write byte-identical generated text (a pure function of the route-list value) |
| `links_oracle` | every generated field == the hand-written twin == the generic builder, exact String, in one native binary (`user=ok:search=ok:link=ok`) |
| `links_mismatch` | a wrong field name FAILS THE BUILD at stage 2 (`missing field user`) |
| `links_notlist` | a value that is not a route list never reaches the emit (`cannot unify number with`) |
| `links_openrender` | a field body without its binder is refused (`open code cannot be rendered: bind n first`) |
| `links_rigid` | the generic payload-consuming walk is refused (`type variable a is rigid …`) |

## Reading the checker's inferred types (`OSIER_TYPES_OUT=1`, M1 U3)

A generator that wants to render text from the types the CHECKER inferred — the
route generator's case — reads them through the reporting channel, off by
default:

```sh
OSIER_TYPES_OUT=1 QBE_ENTRY=<Mod>.<fn> node run.js --stage <Gen>.<entry> <gen-src…> -- <src…> <out.ssa>
```

With the flag ON, `Main.elm`'s emit payload is `{bundles, types}` instead of the
bare per-group array, `types[i]` being group i's report as JSON TEXT, and the
driver writes, per group, `<out>.ssa.types.json` beside the output — and in the
`--stage` lane also `$OSIER_STAGE_DIR/M1Types.elm`
(`module M1Types exposing (typesJson)`, `typesJson : String`).  The report is
one entry per CLOSED annotation hole (M1's `handle : _ -> String`), in
declaration order:

```json
[
  {
    "name": "M1Stage.handle",
    "range": [24, 10],
    "type": "{user:String, role:String}"
  }
]
```

`range` is the `_` node's own start position and `type` is the closed HOLE type
(the request record), rendered by `Type.Synthesize.renderType` — the renderer
the diagnostics use, so the reported type cannot drift from the checker's.  The
bytes have ONE producer (`HoleReport.json`; run.js writes the text it is handed
rather than re-serializing), which is why the gate's `stagetypes` row can pin
both artifacts byte for byte.

DEFAULT OFF, and the OFF path is byte-identical: the payload stays the array, no
sidecar is written, and the corpus gate (167 artifacts) runs with it off.  A
group that refused carries `[]` — no hole was reported, which is the honest
answer rather than a missing file.  The `--interpret` lane keeps its own payload
shape: the flag is a compile-group lane.

**Reading `M1Types.elm` is a SECOND invocation's business.**  The module is
written after the stage-2 compile of the invocation that produced it, so it is
not in that invocation's source list — a stage-2 source that says
`import M1Types` is refused (`unknown name: M1Types.typesJson`, MEASURED).  The
pattern is: run 1 compiles the handlers with `OSIER_TYPES_OUT=1` (the report
lands in the stage dir), run 2 hands `M1Types.elm` to the generator as one of its
OWN sources.  A same-invocation consumption would need the driver to write the
module before compiling the group — not wired, and not needed by the route
generator, which reads the report to decide what to emit.

## The route dispatch as staged text (M2)

`examples/research/router-staging` generates trout's **route dispatch** — a
`route : String -> String` with one case arm per route, plus the label-keyed
table of per-route builders — from a reified route list, through the same
`--stage` seam.  It is the reporting channel's first consumer: the request
record the dispatch constructs is checked against the record the CHECKER
inferred, not against a type the generator was told.

### The two invocations

Invocation 1 compiles the handlers with the flag ON; the report lands in the
stage dir:

```sh
cd osier-compiler
OSIER_TYPES_OUT=1 QBE_ENTRY=App.main OSIER_STAGE_DIR=/tmp/router-s1 \
  node run.js --stage StageHookGen.emit core-libs/Staging.elm \
    ../tests/elm-fixtures/stagehook_gen.elm \
    -- ../examples/research/router-staging/Routes.elm \
       ../examples/research/router-staging/App.elm /tmp/router.s1.ssa
cat /tmp/router-s1/M1Types.elm
```

Invocation 2 runs the generator over that report with the flag OFF, in its own
stage dir, and stage 2 re-parses and re-typechecks the module it emitted beside
the consumer:

```sh
cd osier-compiler
QBE_ENTRY=RouterMain.main OSIER_STAGE_DIR=/tmp/router-s2 \
  node run.js --stage RouterGen.emit core-libs/Staging.elm \
    /tmp/router-s1/M1Types.elm \
    ../examples/research/router-staging/Routes.elm \
    ../examples/research/router-staging/RouterGen.elm \
    -- ../examples/research/router-staging/Routes.elm \
       ../examples/research/router-staging/App.elm \
       ../examples/research/router-staging/RouterMain.elm /tmp/router.s2.ssa
```

Two invocations, not one, because `M1Types.elm` is written after stage 1 has
already typechecked its source list (the section above; the same-invocation
`import M1Types` is refused).  The flag stays OFF on invocation 2: with it ON
the driver would overwrite the stage dir's `M1Types.elm` from the group's own
report, and stage 1 would read a report about the wrong program.

### The generated module's shape

`module RouterEmit exposing (route, table)`, and the parts a reader should
check against `tests/elm-fixtures/expected/router_emit.module.txt`:

- `import <App> exposing (<handler names…>)` — module and function names split
  from the report's entry name at the FIRST dot (`App.handleUser`), so the
  import is bound by stage 2, not trusted by the generator.
- `route : String -> String` — `case splitPath path of` with one arm per route;
  a param'd arm builds the request record from the segments
  (`handleUser { id = toInt id }`), a static arm calls its handler with no
  argument (a hole whose body demands no field is refused, so a static route's
  handler is an ordinary value), and the fallback is `"404"`.
- `table : { <label> : String -> String, … }` — one field per route label, each
  a closure over `route`, consumed at a LITERAL `Label` term (the C3 wall: a
  generic `getField` over an existential label is refused).
- `splitPath` / `pathSegment` / `toInt` — hand-rolled over resolve-table rows
  only (`String.isEmpty`/`startsWith`/`dropLeft`/`slice`/`length`/`toList`,
  `List.foldl`, `Char.toCode`); no dotted `String.split`, which has no row.

### The licence: every piece of raw text, and the door that would catch it

The generated module is raw template text, so each category of text it carries
is either cross-checked at stage 1 against the checker's own report or left to
a FAIL-ABLE stage-2 refusal.  Both, in fact, for the first two:

- **handler names and their module** — raw text from the route list and from the
  report's entry name.  Stage 1: the handler must BE in the report (a param'd
  route whose handler has no reported hole is refused), and stage 2 refuses a
  name that does not resolve (`unknown name`).  This is the door
  `router_mismatch` pins.
- **request field names and their rendered types** — the route's `Param`s must
  EQUAL the reported record: same names, same rendered types (`PInt` is `Int`,
  `PStr` is `String`; any other rendered type is refused by name at stage 1).
  The comparison is an equality against `Type.Synthesize.renderType`'s output —
  the renderer the diagnostics use — so it cannot drift from the checker.
  Stage 2 re-checks the construction against the handler's closed scheme
  (`missing field` / unify), which is why a route list that lies cannot produce
  a wrong-but-compiling dispatch.  `router_badparam` is the stage-1 half.
- **route labels** (the table's field names) — raw text from the route list.
  The consumer names the same label at a literal `Label` term, and a mismatch is
  `missing field` at stage 2; two routes with ONE label are the duplicate-field
  case below.
- **path segment literals** — raw text; a bad literal is a parse error when
  stage 2 re-parses the module, so the arm cannot compile while meaning
  something else.
- **the generator's own identifiers** (`route`, `table`, `splitPath`,
  `pathSegment`, `toInt`) — generator-fixed literals, and the generator refuses
  a handler of one of those names at stage 1 so the import cannot collide with
  the definitions it emits.  Without the guard the collision is still refused,
  but at stage 2 and by an unnamed class (measured both ways) — one full
  invocation later.

**How a stage-1 refusal surfaces (MEASURED).**  `emit` answers a sentence such
as `router: route params do not match the reported record of <h>` as its TEXT;
it has no `module` header, so the hook refuses to write a module and the build
stops with
`err --stage: the text RouterGen.emit emitted declares no \`module <Name>\` header, so it cannot be written as a module`.
The generator's own sentence is its ANSWER, not the driver's payload — a
`String`-returning generator cannot raise a message of its own through the hook
— so the gate pins the hook's sentence (and, for the stage-1 door, that NO
module was written), never a `router:` substring.

**The duplicate-label guard (#550).**  Two routes with one label generate a
table record with a duplicate field, and stage 2 refuses it:
`a record field label must be defined once: \`user\` is defined twice`
(`router_duplabel`).  This is the row that closes the gap the Links era had to
record as a named limitation: the duplicate-field rule is a landed checker
refusal, and the router's generated table is a fail-able instance of it.

**Determinism.**  `emit` is a pure function of (`Routes.routes`,
`M1Types.typesJson`): it reads no clock, no environment and no file.  The
`router_det` row runs invocation 2 twice into separate stage dirs and compares
the two generated modules byte for byte.

| row | property |
| --- | --- |
| `router_app` | the handlers with no staging and no generated code (`"user 42\|index\|2"`) |
| `router_types` | the sidecar AND `$OSIER_STAGE_DIR/M1Types.elm` are byte-identical to `expected/router_types.*` |
| `router_main` | end to end through `--stage`: the generated dispatch and table, consumed beside the handlers (`"user 42\|404\|user 42"`) |
| `router_emit_text` | the module the hook WROTE is byte-identical to `expected/router_emit.module.txt` |
| `router_oracle` | every generated path answer == the hand-written twin's, and the table at a literal label, in one native binary (`user=ok:index=ok:miss=ok:table=ok`) |
| `router_det` | two `--stage` runs write byte-identical generated text |
| `router_mismatch` | a handler name that does not resolve FAILS THE BUILD at stage 2 (`unknown name: handleUserz`) |
| `router_badparam` | a param whose type disagrees with the report stops the build at STAGE 1 (`… declares no \`module <Name>\` header …`) and writes no module |
| `router_duplabel` | two routes with one label FAIL THE BUILD at stage 2 (`a record field label must be defined once`) |

None of the nine registers a compile group, so the `.ssa` corpus baseline does
not move.

## The hole model as an offline hatch (M3)

M3 adds one thing to the checker, and only on a refusal: when the bounded search
of §"A hole is filled by search" refuses a hole **and** `OSIER_HOLE_MODEL` names
a local model file, a tiny local transformer proposes up to `OSIER_HOLE_K`
(default 8) surface-syntax candidates; each is parsed back by the vendored
`Elm.Parser` and run through the **same** re-check the search's own term goes
through.  Nothing about the search changes, and with the variable unset the
compiler is byte-identical to the pre-M3 one.

Three files are the whole of it: `Type/HoleModel.elm` (the hatch's state, the
request, the prompt renderer and the parse-back), `Type/Infer.elm`'s
`modelSeat`/`tryModelCandidates` (the one call site and the only accept path),
and `osier-compiler/run.js`'s two-phase driver.  `tools/m3-runner.mjs` is the
model (an `.m3bin` loader, an int8 forward, a seeded sampler);
`tools/m3-distill.mjs`, `tools/m3-train.mjs` and `tools/m3-bench.mjs` are
offline and **no gate row depends on any of them** — the gate's model is
generated by `m3-runner.mjs --init`, a deterministic random-weight file, and the
gate rows pin the loader, the sampler, `K`, the seed and determinism, never a
fill.

### Djinn first, always — and the one seat the model is consulted from

`Type.Infer.fillOne` decides a hole's fate in a fixed order, and the model sits
behind exactly one of the branches:

| branch | when | consults the model? |
| --- | --- | --- |
| `Synth.RigidTarget` | the target is a signature skolem (a `type`-bound name, a GADT index) | **no** |
| `Synth.Undetermined` | the hole's type is still flexible after the clause | **no** |
| `Synth.PolyTarget` | the target is a `TForall` (parked in v1) | **no** |
| a quote's payload | the hole is inside a typed quote | **no** |
| `Synth.search … found = Just` | the bounded search **solved** it | **no** — the term is spliced and re-checked |
| `Synth.search … found = Nothing` | the bounded search **refused** | **yes**, and only here |

So the shape refusals stay refusals with the hatch ON, and the gate pins two of
them directly: `hole_rigid` and `hole_undetermined` answer the same named error
with `OSIER_HOLE_MODEL` set as without it.  (`hole_never` is a DIFFERENT case and
must not be read as one of these: `Never` has no constructors, so the search RUNS
and refuses, and the model IS consulted there — its refusal is extended with the
proposals, which is the right behaviour for a hole no term can inhabit.)

**The re-check is the only accept path.**  A candidate becomes a term only
through `HoleModel.parseCandidate` (the text wrapped as a one-declaration module
and parsed) and then `recheckTerm` — `inferExpr` on the LIVE unifier state, then
`unifyM` with the hole's variable, the term wrapped in the hole's own range so a
diagnostic points at the programmer's `_`.  The search's term and a model's
candidate share that function, so there is no second typing rule to be wrong:
**a bad proposal can only be refused**, and the refusal lists what the model
proposed (`… candidates tried: MkL1/1 + model: 0`), never a bare "no".  A
candidate that does not parse, or that declares arguments, is a failed proposal
and never reaches the checker.

**Hatch off is byte-identical.**  With `OSIER_HOLE_MODEL` unset the driver makes
ONE invocation, the checker's hatch is `noHatch`, and the payload is the bare
per-group array it always was — `tools/osier-corpus-ssa.sh` reads
`BYTE-IDENTICAL (168 artifacts = 168 baseline entries)` and the gate count is
unchanged.  Nothing in `tools/` or `tests/elm-fixtures` sets the variable.

### The driver: two invocations, and phase 1 writes nothing

The checker is a pure synchronous fold (no ports), so it cannot call a model
mid-compile.  The driver splits the compile instead:

1. **phase 1** — compile with the hatch on and **no candidates**.  Every hole the
   search refused records a `HoleRequest {key, clause, range, prompt}` and the
   group still returns (`ssa = "err …"`), so one pass collects every request in
   the program.  **Nothing is written to disk**: a refused group's artifact is
   the named refusal, and writing it before the model answered would leave a
   stale `err …` beside a hole phase 2 is about to fill.
2. **phase 2** — ONE batched call to the runner (`answer(requests, {k, seed,
   model})`, imported in-process; no subprocess, no network), then a second
   compile of the SAME sources with `holeCandidatesJson` set.  Only that
   invocation's outputs are written.

The request's key is `"<row>:<col>@<clause>"` — a POSITION and a name, both from
the same parse in both invocations, so the two phases cannot disagree about it
(they never see the type or the prompt, which phase 2 could render differently).

If the runner throws (a missing or corrupt model file), the driver writes the
phase-1 refusals, names the failure, and exits nonzero — the artifact on disk
stays the named refusal and never a half-filled `.ssa`.  The `m3bad` gate row is
that path.

### Determinism, and exactly how far it reaches

Every source of nondeterminism in the answer path is named and removed: the
sampler is `mulberry32` seeded **per request** with `mix32(OSIER_HOLE_SEED,
fnv1a(key))` (so a hole's candidates do not depend on how many other holes were
asked first), the top-k is by logit with a **byte-value tie-break**, there is no
`Math.random`, no clock, no `Set`/`Map` iteration order, and the candidate list
is tried in the order it was sent.  The sampled alphabet is printable ASCII
**minus `,`**, so a proposal cannot forge the refusal's `, ` separator.

The gate pins the consequence twice: `m3det` (the stub) and `m3rdet` (the real
runner) compile one fixture twice with the hatch on and require **one sha256**;
`m3seed` requires the search's own refusal to be IDENTICAL up to ` + model: `
while the proposal lists DIFFER between seed 0 and seed 1.

**The scope is same-machine, same-node-build.**  The forward's softmax and
RMSNorm use `Math.exp`/`Math.sqrt`, whose last bits are the C library's, so no
cross-platform byte-identity is claimed — a different libm could sample a
different token at a near-tie.  If that ever matters the fix is integer-only
sampling on a quantized logit, not a tolerance.

### What a candidate costs

`tools/m3-runner.mjs --init` writes a deterministic random-weight `.m3bin`, and
`--bench` times one forward pass of it (MEASURED, this host, one run):

| | value |
| --- | --- |
| params | 99,483,648 (`dim 768`, `layers 14`, `heads 12`, vocab 256) |
| blob | 99,483,648 B (one int8 per parameter) |
| load (`readFileSync` + sha256 verify + `Int8Array` view, no copy) | 79.9 ms |
| ONE forward pass, one position | 108.1 ms (first call 120.9 ms) |
| int8 MAC rate implied | ~920 M MAC/s in plain JS (1 MAC per parameter per position) |

Generation keeps a per-layer KV cache, so a candidate costs one pass per token
rather than a re-run of its prefix: a 16-token candidate is ~1.7 s and k=8 is
~14 s per refused hole.  That is the price of the hatch and it is why the gate's
model is 65,536 params (~0.5 ms a forward) and the 100M file exists only in the
`m3bench` row, which generates it, loads it, runs one forward and deletes it.

### The benchmark: 22 held-out fixtures, and what it measures

`tools/m3-bench.mjs` compiles the 22 `hole_*`/`m1_*` fixtures twice — hatch OFF
(the compiler as it lands) and hatch ON with the trained model at `K=8`,
`SEED=0` — and the distiller EXCLUDES those 22 from its pool, so nothing in the
table was trained on.

The verdict per fixture is the artifact: the QBE lane writes `err <msg>` for a
refused group, so "filled" is "the group built".

**The table (MEASURED, one run, `--k 8 --seed 0`, the model below):**

| fixture | Djinn alone | Djinn + model | same bytes | model fills | proposals |
| --- | --- | --- | --- | --- | --- |
| `hole_never` | refused | refused | — | no | 8 |
| `hole_quote` | refused | refused | — | no | — |
| `hole_rigid` | refused | refused | — | no | — |
| `hole_synth_adt` | filled | filled | yes | no | — |
| `hole_synth_deep` | filled | filled | yes | no | — |
| `hole_synth_fun` | filled | filled | yes | no | — |
| `hole_synth_record` | filled | filled | yes | no | — |
| `hole_synth_value` | filled | filled | yes | no | — |
| `hole_toodeep` | refused | refused | — | no | 8 |
| `hole_unchecked` | refused | refused | — | no | — |
| `hole_undetermined` | refused | refused | — | no | — |
| `m1_conflicting` | refused | refused | — | no | — |
| `m1_extra_field` | refused | refused | — | no | — |
| `m1_handler` | filled | filled | yes | no | — |
| `m1_multifield` | filled | filled | yes | no | — |
| `m1_nested` | filled | filled | yes | no | — |
| `m1_nonrow` | refused | refused | — | no | — |
| `m1_rigid` | refused | refused | — | no | — |
| `m1_stage` | refused | refused | — | no | — |
| `m1_twohole` | refused | refused | — | no | — |
| `m1_unchecked` | refused | refused | — | no | — |
| `m1_undetermined` | refused | refused | — | no | — |

`COVERAGE: Djinn alone 8/22, Djinn + model 8/22`; `djinn-first byte-identity 8/8
filled fixtures identical`; `model fills 0`; `proposals printed 16`.

**Why the coverage cannot move on this set, stated as two measurements rather
than a shrug:** the 22 fixtures are 8 filled by the search and 14 refused, and
12 of those 14 refusals are SHAPE refusals (`hole_rigid`, `hole_undetermined`,
`hole_quote`, `hole_unchecked`, the `m1_*` annotation holes) which never consult
the model at all — the semantics table above is why — while the 2 that DO
consult it cannot be answered: `hole_toodeep`'s term is
`MkL1 (MkL2 (MkL3 (MkL4 0)))`, **27 bytes against the runner's 16-byte answer
budget**, and `hole_never`'s target is uninhabited (`Never` is a concrete empty
ADT, so `Synth.blockOf` answers Nothing, the search runs and refuses with
`candidates tried: (none)`), so no candidate can ever be right.  The benchmark's
value is therefore the two properties it does pin —
Djinn-first byte-identity on every fixture the search already solves, and zero
false accepts — plus the arms below.

**The accept path with a TRAINED model** (U2's named gap: "no `.m3bin` row fills
a hole, because an untrained model cannot produce a term that parses AND types").
The bench recompiles six of the distiller's own probes with the trained model —
prompts the model was trained on, holes the search REFUSED — and all six fill:
`IN-DISTRIBUTION ACCEPTANCE: 6/6`.  That is the first end-to-end proof that a
sampled candidate survives `parseCandidate` + `recheckTerm` and reaches the
lowering with real weights.

**And it does not generalise**: eight generated chains whose constructor letters
and literals are OUTSIDE the training set (`W (X (Y (Z 100)))` and friends)
answer `SYNTHETIC ACCEPTANCE: 0/8` — the 40,960-parameter model learned the
SHAPE and the letter sets it saw, not the copy rule.  Both arms are reported
because either one alone would mislead.

### The data: what the pool actually contains

`tools/m3-distill.mjs` harvests `(prompt, term)` pairs.  The prompt is the
COMPILER'S OWN bytes (`Type.HoleModel.prompt` through the request dump — there
is no second renderer in `tools/` to drift from `Rep.pretty`), and the term is
the pool's own body.  A pair is kept only if the compiler's own re-check accepts
that body at that hole, i.e. it went through `recheckTerm` exactly as a sampled
candidate does.

The measured funnel, over the whole pool (MEASURED, one run; the pool is 450
`.elm` files across `src`/`selfhost`/`tests/elm-fixtures`/`examples`/`.elm-cache`
— the 153,554 Elm-line count is `handoff-m3-plan`'s measurement of the same
directories, not this run's):

| stage | count |
| --- | --- |
| modules scanned | 429 (the pool's 450 `.elm` files, minus the 22 held-out fixtures, plus M2's generated module as text) |
| … that compile standalone (a group is ONE file plus the compiler's own corpus) | 299 (130 dropped — they import the compiler's own modules) |
| annotations with a one-clause definition | 901 |
| … that have a definition at all | 895 (6 dropped) |
| … with a MONOMORPHIC type (a hole at a skolem is refused by shape, never searched) | 663 (232 dropped) |
| … whose body is not itself a hole | 651 (12 dropped: `pick = _`) |
| … and is at most 16 bytes (the runner's answer budget) | 278 (373 dropped) |
| probes: the search SOLVED it | 217 |
| probes: the search REFUSED (a request exists) | 128 |
| … of the 123 prompts (2 probe keys collided), the re-check ACCEPTED the body | 121 |
| pairs kept: `synthetic` bucket / `src` bucket | 120 / 1 |

**The pool's short functions are literals** — `valSizeBytes : Int = 8`,
`tagNil : Int = 0`, `empty : Scope = …` — and the search's atom defaults solve
those at depth 0, so the search refuses almost none of them: **one** natural pair
survives (`emptySubst = Dict.empty` in `Type/Representation.elm`), and its prompt
is 2,811 bytes of in-scope list, ~25× the model's context.  That is the wall, and
it is a property of the ANSWER BUDGET and the pool, not of the pipeline: the
model's real job is the `hole_toodeep` SHAPE (a constructor chain deeper than
`Synth.depthLimit`), which the pool does not contain.

So the distiller GENERATES that shape (`--synthetic N`): a four-constructor chain
with single-letter constructors and a leaf literal, varied by letter set and
literal so a 16-byte term exists.  Every prompt is still the compiler's and every
term is still re-checked — only the shape is generated, and the pairs carry
`"bucket": "synthetic"` so nobody can mistake them for the pool's.

**The distillation idea, sized.**  The brief's plan (ledger #584) was 1e5–1e6
pairs from a 153,554-line pool.  MEASURED: at a 16-byte answer the pool yields
**1** natural pair.  Reaching 1e5 pairs needs a different pool (or a different
answer budget), and that is the first thing a bigger model would have to buy.

### The trainer, and what a 100M model would cost

`tools/m3-train.mjs` trains the runner's `toy-transformer-1` exactly — token
embedding, pre-norm attention (`Wqkv`, `Wo`), pre-norm MLP (`W1`, `W2`), final
projection, parameterless RMSNorm, so `params = 2·vocab·dim + layers·12·dim²` —
in fp32 with Adam, then quantizes per tensor (symmetric int8, `scale =
maxAbs/127`) and writes the `.m3bin` the runner loads, with `trainDataHash` and
the pair/epoch counts in the header beside the runner's own fields.

Three things about it are measurements rather than claims:

- **the backward pass is finite-difference checked.** `node tools/m3-train.mjs
  --gradcheck` compares the analytic gradient to a central difference over
  sampled weights in every tensor class, at 1, 2 and 3 layers: worst relative
  error **8.9e-6** (`< 1e-4`).  It found two real bugs while this unit was
  written (a cached residual that aliased the next position's input, and a
  double-counted residual path) — both are why the check exists as a mode.
- **it is reproducible.** Same pairs file + same `--seed` → byte-identical model:
  two independent 30-epoch runs `cmp` equal, sha256
  `9ee3eb9525eeeaa28e6bf2dc78cab9bcf283e4bdbcd5688453aa4bcc06847dea`.  The
  wall-clock time is deliberately NOT in the header for that reason.
- **the post-quantization number is the deployed forward's**, not an fp32
  estimate: the trainer re-runs the loss through the runner's own int8 matmul
  (per-row activation quantization, exact int32 accumulation) and then loads the
  written file back through `tools/m3-runner.mjs` and samples from it.

The model trained here is small **on purpose and it is not the 100M config**:
40,960 params (`dim 32`, `layers 2`, `heads 1`, `ctx 128`), 120 synthetic pairs,
30 epochs, batch 8, lr 3e-3, seed 0 — **74.0 s of wall clock**, fp32 loss 3.853 →
0.0594, int8 loss 0.0588 (quantization is free at this size), greedy exact match
20/24, and **21/24 exact through the runner's own sampler at k=8**.  That is a
proof of run on a synthetic task, and the result node says so in those words.

**The 100M config's projected cost** (PROJECTION, from the measured throughput —
not a measurement): 4,061 tokens/s at 40,960 MAC/token is ~166 M MAC/s of
fwd+bwd in plain node, so a 100M-parameter model (~99.5 M MAC/token) runs at
~0.6 s/token: **~54 days for 1e5 pairs** of 78 tokens, ~540 days for 1e6 (50M:
27 days; 300M: 162 days).  Pure-node training of the 50–300M band in the sizing
rationale is therefore a months-long proposition on this host, which is why this
unit's gate never touches it and why the trained artifact here is the small one.

### What this does not claim

- **No completeness, and no "it fills holes" claim.** The measured benchmark
  coverage does not move: the fixtures' refusals are either shape refusals the
  model may not see or the two bounded-search refusals it cannot answer (a
  27-byte term against a 16-byte budget, and an uninhabited target).
- **No correctness claim about the accepted TERM.** Zero false accepts is a
  soundness property of the re-check (a candidate is accepted only if the
  ordinary rules re-infer it against the hole's variable); it says nothing about
  whether the term is the one the programmer would have written.
- **No cross-platform determinism** (above), no GPU path, no network at compile
  time (`OSIER_HOLE_MODEL` is a local path), and no `.m3bin` in the tree
  (`*.m3bin` is gitignored; the model is an artifact of a run).

## Not in v1 (recorded, not built)

- **The selfhost/native driver twin** (`NativeMain --stage`) — H4b.  v1 is the
  node driver.
- **A `Code τ`-typed GENERATOR ENTRY.**  `Code τ` IS a checker type now (H2) and
  the expander expands a typed quote (H3), but the hook's stage 1 takes the
  generator's result as TEXT, so a generator's entry is still `String`/`Code`
  and a typed quote reaches stage 2 only through `render` — which is exactly
  what the typed route above does.
- **A label lift** (`codeOfLabel`) — still absent on purpose: the REFERENCE is a checker rule on a splice, not a trusted function; see "the binder position".
- **More than one generated module per invocation**, and generated `.mid`
  modules: the hook writes the one module the text names.
