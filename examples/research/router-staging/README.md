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

**M2 U1-U3 are what this directory holds today**: the route DSL and the
handlers (`Routes.elm`, `App.elm`), the generator (`RouterGen.emit`), the
consumer (`RouterMain`), the hand-written twin (`RouterOracle`), and the nine
gate rows that pin the two ends, the generated module's bytes, the twin
comparison, the determinism of the emit and the three refusals.  U4 finalizes
the write-up; the code here is what those rows prove.

## The files

| file | role |
| --- | --- |
| `Routes.elm` | **the route list as a value**: `Seg` (`Lit` / `Param name PType`), `PType` (`PInt` / `PStr`), `Route` (label, segments, handler name) and `routes` — one static-only route and one route with a single `Param "id" PInt` |
| `App.elm` | **the handlers and the app**: `handleUser : _ -> String` (its request record is the annotation hole, closed by the checker from the body's own demands), `handleIndex : String` (the static route's handler), and `main`, which runs them on literal records |
| `RouterGen.elm` | **the generator** (`emit : String`): walks `Routes.routes` and the checker's report (`M1Types.typesJson`), refuses by name when the two disagree, and answers the text of `module RouterEmit` — the dispatch, the label-keyed table, and the two hand-rolled helpers |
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

The stage-1 generator is the dummy `StageHookGen.emit` (it emits an unrelated
module): this invocation exists for the report, and the second invocation
(`router_main`, `router_emit_text`, `router_oracle`, `router_det` and the three
refusal rows) runs `RouterGen.emit` over `M1Types.typesJson` plus `Routes.routes`
with the flag OFF in its own stage dir.  The reason it is TWO invocations is
MEASURED: `M1Types.elm` is written after stage 1 has already typechecked its
source list, so importing it in the same invocation is refused
(`unknown name: M1Types.typesJson`).

Or through the gate (from the repo root), which owns the rows:

```sh
tests/elm-fixtures/run-elm-gate.sh
```

The rows are `router_app`, `router_types`, `router_main`, `router_emit_text`,
`router_oracle`, `router_det`, `router_mismatch`, `router_badparam` and
`router_duplabel`.  None registers a compile group, so the `.ssa` corpus
baseline does not move.
