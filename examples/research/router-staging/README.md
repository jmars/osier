# RouterGen: the route table's dispatch as generated text

trout's route table is boilerplate: every route repeats its path segments, its
parameter names and their types, and the dispatch that reads them is one case
arm per route.  This directory **generates** that dispatch — a stage-1 function
walks the reified route list, the `--stage` hook writes its answer as a module,
and the compiler **re-parses and re-typechecks** that text against the handlers'
own inferred request records before it is compiled.

The claim is the CODE GENERATION (a pure `String -> String` router), not HTTP
serving.  No compiler source is involved: the whole feature is the `Code` quote
surface plus the hook, the same seam `examples/research/links-staging` uses one
level down (there the generated value is a record of URL builders; here it is
the router itself).

**This directory is complete**: the route DSL and the handlers (`Routes.elm`,
`App.elm`), the generator (`RouterGen.emit`), the consumer (`RouterMain`), the
hand-written twin (`RouterOracle`), and the nine gate rows that pin the two
ends, the generated module's bytes, the twin comparison, the determinism of the
emit and the three refusals.  Every claim below is one of those rows' PASS text
or a line the rows measure, except the last section, which lists the boundaries
those rows do NOT exercise.

## The files

| file | role |
| --- | --- |
| `Routes.elm` | **the route list as a value**: `Seg` (`Lit` / `Param name PType`), `PType` (`PInt` / `PStr`), `Route` (label, segments, handler name) and `routes` — one static-only route and one route with a single `Param "id" PInt` |
| `App.elm` | **the handlers and the app**: `handleUser : _ -> String` (its request record is the annotation hole, closed by the checker from the body's own demands), `handleIndex : String` (the static route's handler), and `main`, which runs them on literal records |
| `RouterGen.elm` | **the generator** (`emit : String`, `Staging.render` of the raw template, whose four holes are `Staging.text (…)` — `Code` is nominal since `code-opaque` U1): walks `Routes.routes` and the checker's report (`M1Types.typesJson`), refuses by name when the two disagree, and answers the text of `module RouterEmit` — the dispatch, the label-keyed table, and the two hand-rolled helpers |
| `RouterMain.elm` | **the consumer** (stage 2): the generated `route` on a param'd path and on a miss, and the generated `table` read at a literal `Label` — the re-parse/re-typecheck of the generated text is part of every row that compiles it |
| `RouterOracle.elm` | **the oracle** (stage 2): the hand-written twin router beside the generated one, compared per path as exact Strings (`verdict got want`) |

## The two ends U1 pins

A handler writes its request type as an annotation **hole** (`_`).  M1's
reporting channel (`OSIER_TYPES_OUT=1`) closes that hole from the body —
`req.id` demands `id` — and writes the CLOSED RECORD as JSON, twice:

- `<out>.ssa.types.json`, the sidecar;
- `$OSIER_STAGE_DIR/M1Types.elm`, `module M1Types exposing (typesJson)`, for a
  stage-1 generator to read as text in a LATER invocation.

For `handleUser` the entry is, verbatim (`expected/router_types.types.json`):

```json
[
  {
    "name": "App.handleUser",
    "range": [
      42,
      14
    ],
    "type": "{id:Int}"
  }
]
```

That is the **hole's record**, not the function's scheme — the router is
generated against the record the checker inferred, and `Routes.routes` says the
same thing in its own vocabulary (`Param "id" PInt`).  A generator that finds
the two disagreeing refuses at stage 1; a construction that slips through is
refused at stage 2 by `missing field` / `unify`, which is the licence.

## The measured lines

`main` compiles and runs with **no generated code and no staging** (the
`router_app` row, `expected/router_app.txt`), and prints verbatim:

```
"user 42|index|2"
```

three independent facts in one line: the handler applied to a literal record
(`user 42`), the static route's handler (a plain `String` value), and the route
list's length (so `Routes.elm` is typechecked by the same build that runs the
handlers).

The `router_types` row runs the reporting invocation and requires the sidecar
AND `$OSIER_STAGE_DIR/M1Types.elm` to be byte-identical to
`expected/router_types.*` — so an empty report (`[]`, which a refused group
carries), a report rendered from the scheme rather than the hole, or a second
renderer on the JS side each reds there instead of inside a later generator.

The generated module, compiled beside its consumer, answers verbatim (the
`router_main` row, `expected/router_main.txt`):

```
"user 42|404|user 42"
```

the generated `route` on a param'd path (`user 42`, the handler applied to the
record the dispatch CONSTRUCTED from the path segment), the same `route` on a
path no route matches (`404`, the fallback), and the generated `table` read at a
literal `Label` (`user 42` again — the table entry and the dispatch agreeing,
which is the A7b label tie at the consumer's own site).

The hand-written twin and the generated module answer the same thing, per path
and for the table, in one native binary (the `router_oracle` row,
`expected/router_oracle.txt`):

```
"user=ok:index=ok:miss=ok:table=ok"
```

so the oracle is a comparison, not a second copy of the expectation: each
component is `ok` only where `verdict got want` found the twin's answer and the
generated answer equal as exact Strings.

## The generated module's shape

`RouterGen.emit` answers the text of `module RouterEmit exposing (route,
table)`; the pinned bytes are `expected/router_emit.module.txt`.  Its parts:

- `import <App> exposing (<handler names…>)` — the module and the names come
  from the report's entry name (`App.handleUser` splits at the FIRST dot) and
  from the route list, raw text, bound by the stage-2 import.
- `route : String -> String` — one `case splitPath path of` arm per route; a
  param'd arm constructs the request record from the segments and calls the
  handler (`handleUser { id = toInt id }`), a static arm calls its handler with
  no argument, and the fallback is `"404"`.
- `table : { <label> : String -> String, … }` — one field per route label, each
  a per-route closure over `route`, consumed at a literal `Label`.
- `splitPath`, `pathSegment`, `toInt` — hand-rolled helpers over the names the
  lowering resolves (`String.isEmpty`/`startsWith`/`dropLeft`/`slice`/`length`/
  `toList`, `List.foldl`, `Char.toCode`); no dotted `String.split`, which has no
  resolve row.

The module is the residual of the route list: the dispatch a hand-written trout
router would spell out, one case arm per route.

## Why the static route's handler is a value, not a record function

A **MEASURED** consequence, and the one shape decision a reader should check:
a hole whose body demands no field is REFUSED —

```
err type error at 4:15: an annotation hole `_` is not determined by its
definition's demands
```

— so a static route (no path params, hence the EMPTY request record) cannot
have a request-record handler at all.  `handleIndex` is therefore an ordinary
`String` value and the dispatch calls it with no argument.  A route WITH params
gets its record from the hole exactly as above.

## The subset the example stays inside

Stage-1 code and generated code use only the names the lowering resolves:
`String`'s `append`/`fromInt`/`slice`/`uncons`/`toList`/…, `List`'s
`map`/`foldl`/`length`/…, no dotted `String.split` (there is no resolve row for
it), no floats, no `Platform` shapes.  `Routes.elm` and `App.elm` need none of
that — they are ordinary Osier.

## The refusals

Three rows pin a REFUSAL, and each one pins which door refused, not just the
words: `refuse1` (the stage-1 door) requires the driver's sentence AND the
ABSENCE of the generated module; `refuse` (the stage-2 door) requires the
sentence AND the module's PRESENCE.  Verbatim, as the rows print them:

```
PASS router_mismatch: err type error at 21:13: unknown name: handleUserz
PASS router_badparam: err --stage: the text RouterGen.emit emitted declares no `module <Name>` header, so it cannot be written as a module
PASS router_duplabel: err type error at 34:7: a record field label must be defined once: `user` is defined twice
```

- `router_mismatch` names a handler that does not exist (`handleUserz`) on a
  STATIC route, so stage 1 has no record to look up and emits the module; STAGE
  2 then refuses it in the checker's own words (`unknown name`) — the re-check,
  not a generator pre-check, is what catches a name the report cannot bind.  It
  is on a static route on purpose: a param'd route with an unknown handler
  refuses one door earlier (the generator cannot find its reported hole), so it
  would never reach the stage-2 refusal this row exists to pin.
- `router_badparam` declares `Param "id" PStr` where the checker's report says
  `Int`: the generator answers a SENTENCE instead of a module, so the hook
  refuses to write one and stage 2 never runs.  **That sentence is the
  generator's ANSWER, not the driver's payload** — a `String`-returning
  generator cannot raise a message of its own through the hook, whose channel
  carries the compiler's or the interpreter's words (MEASURED).  What the
  licence needs is what this gives: no module is emitted and the build stops
  before anything is compiled.
- `router_duplabel` gives two routes the label `user`: stage 2 refuses the
  generated table record through the landed duplicate-field rule (the #550
  guard) — so the table's label-keyed shape is fail-able at exactly the place
  the Links era had a hole.

The generator also refuses at stage 1 on the names it defines itself: `route`,
`table`, `splitPath`, `pathSegment` and `toInt` are reserved, so a handler of
one of those names cannot collide with the generated module's own definitions.
The reserved-name SENTENCE travels the same unreachable channel as
`router_badparam`'s, so it is pinned by that shared stage-1 message rather than
by a sixth row — and the guard's effect was measured both ways: with the guard
stage 1 stops before writing a module; without it stage 1 emits and stage 2
refuses an import/definition collision (`the name … is both a top-level
definition and imported via exposing`), i.e. one full invocation later.

## Build and run

```sh
cd osier-compiler && ./build.sh              # compiler.js, once per checkout
cd ../vendor/qbe && make                     # the qbe binary, once per checkout
```

The plain run (what the `router_app` row does):

```sh
cd osier-compiler
QBE_ENTRY=App.main node run.js \
  ../examples/research/router-staging/Routes.elm \
  ../examples/research/router-staging/App.elm /tmp/router.ssa
../vendor/qbe/qbe /tmp/router.ssa > /tmp/router.s
cc /tmp/router.s -o /tmp/router.bin -lc
/tmp/router.bin App.main                      # "user 42|index|2"
```

The reporting invocation (what the `router_types` row does — invocation 1 of the
two-invocation driver):

```sh
cd osier-compiler
OSIER_TYPES_OUT=1 QBE_ENTRY=App.main OSIER_STAGE_DIR=/tmp/router-stage \
  node run.js --stage StageHookGen.emit core-libs/Staging.elm \
    ../tests/elm-fixtures/stagehook_gen.elm \
    -- ../examples/research/router-staging/Routes.elm \
       ../examples/research/router-staging/App.elm /tmp/router.ssa
cat /tmp/router.ssa.types.json                # the report
cat /tmp/router-stage/M1Types.elm             # the same text, as a module
```

The generating invocation (what the `router_main`, `router_emit_text`,
`router_oracle` and `router_det` rows do — invocation 2 of the driver), with the
flag OFF and its own stage dir:

```sh
cd osier-compiler
QBE_ENTRY=RouterMain.main OSIER_STAGE_DIR=/tmp/router-stage2 \
  node run.js --stage RouterGen.emit core-libs/Staging.elm \
    /tmp/router-stage/M1Types.elm \
    ../examples/research/router-staging/Routes.elm \
    ../examples/research/router-staging/RouterGen.elm \
    -- ../examples/research/router-staging/Routes.elm \
       ../examples/research/router-staging/App.elm \
       ../examples/research/router-staging/RouterMain.elm /tmp/router2.ssa
cat /tmp/router-stage2/RouterEmit.elm         # the generated module
../vendor/qbe/qbe /tmp/router2.ssa > /tmp/router2.s
cc /tmp/router2.s -o /tmp/router2.bin -lc
/tmp/router2.bin RouterMain.main              # "user 42|404|user 42"
```

`RouterGen.emit` reads the report as text and `Routes.routes` as a value, and
its answer is written as `/tmp/router-stage2/RouterEmit.elm` and compiled WITH
`App.elm` and `RouterMain.elm` — that compile is the re-parse and the
re-typecheck, and it is part of every row that runs it.

The stage-1 generator of the REPORTING invocation is the dummy
`StageHookGen.emit` (it emits an unrelated module): that invocation exists for
the report, and the second invocation runs `RouterGen.emit` over
`M1Types.typesJson` plus `Routes.routes` with the flag OFF in its own stage dir.
The reason it is TWO invocations is MEASURED: `M1Types.elm` is written after
stage 1 has already typechecked its source list, so importing it in the same
invocation is refused (`unknown name: M1Types.typesJson`).

Or through the gate (from the repo root), which owns the rows:

```sh
tests/elm-fixtures/run-elm-gate.sh
```

The rows are `router_app`, `router_types`, `router_main`, `router_emit_text`,
`router_oracle`, `router_det`, `router_mismatch`, `router_badparam` and
`router_duplabel`.  None registers a compile group, so the `.ssa` corpus
baseline does not move.

## Boundaries (parked, not built)

- **No HTTP serving.**  The generated code is a pure `route : String -> String`
  plus the label table; the server loop, the sockets and the request parsing off
  the wire are out of scope.  The claim here is the CODE GENERATION.
- **No query params, no methods matrix, no body decoding.**  Path params are the
  only source of request-record fields; a `Codec`-shaped body decoder is a
  separate arc.
- **One app module per route list.**  The import module comes from the report's
  first entry, so every handler is exposed from that one module; a second
  module is refused at stage 2 (`unknown name`) rather than supported.
- **A multi-param table entry** (`String -> String -> String`) is emitted by the
  code but the example's route list has at most one param, so that shape is
  UNEXERCISED by these rows.
- **A route label or param named one of the five reserved names** is not
  covered: the guard is on handler names, and this shape is untested.
- **No escaping in the raw template.**  A `Lit` carrying a quote, a backslash or
  a newline emits syntactically broken text, which stage 2 refuses as a parse
  error — fail-able, but the refusal is not a named sentence.
- **The selfhost/native driver twin** is not exercised: these rows are the node
  driver, like every other `--stage` row.
