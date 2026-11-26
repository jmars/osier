# The rank-2 handler: a trout-shaped handler run natively

Rank-2 types (A2, U3) made **one polymorphic parameter usable at several
instantiations**.  This example is the trout shape that unlock is for, in the
smallest program that shows it running natively.

`Handler.elm` is:

- a **route grammar** `Desc a` — the payload a route description yields, with
  the trout kernel probe's constructors reduced to four
  (`Lit`/`Add` over `Int`, `Txt`/`Cat` over `String`);
- a small **GADT of alternatives** `Alt r`, indexed by the handler's answer
  type: an `IntAlt` carries a `Desc Int` and an `Int -> r`, a `StrAlt` a
  `Desc String` and a `String -> r`;
- the **handler combinator**:

  ```elm
  apply : (type a. Desc a -> String) -> List (Alt String) -> String
  ```

  whose first argument is a nested `type` binder **in argument position** —
  the one position A2's checker admits (field/result/let polytypes are refused
  by name and parked as A2b).

Inside `apply` the parameter is used at **two different `Desc` instantiations**:
`Desc Int` in the `IntAlt` branch and `Desc String` in the `StrAlt` branch.
Each use site instantiates the binder with fresh flexible variables, so the two
branches need not agree — which is exactly what a rank-1 signature cannot do
(`(Desc Int -> String)` refuses the `StrAlt` branch with `cannot unify Int with
String`, P5's wall).

The argument itself (`show`, a `type a.` head-binder function, so it is
polymorphic on its own) is **checked, not inferred**: it meets the skolemized
binder, and the checker proves it works at every `Desc` index.  The recursion
also **passes the parameter along** (`apply renderAt rest`), the plan's §8-(vi)
shape: a rank-2 pattern variable is itself a polytype, so it is
flex-instantiated before the next call's skolems.

## The measured line

Built through the ordinary native path (`tools/qbe/qbe-mk.sh` over
`Handler.elm`), `Handler.main` prints, verbatim:

```
"/sum=(1 + 2)=>3;/greet=(<hi> ++ <!>)=>hi!;"
```

The two halves are the two differently-typed payloads: `(1 + 2)` rendered as
`Desc Int` and summed to `3`; `<hi> ++ <!>` rendered as `Desc String` and
concatenated to `hi!`.  The gate row `rank2_handler` pins that line
(`tests/elm-fixtures/expected/rank2_handler.txt`).

## A measured compiler finding, since fixed

The handler's parameter is named `renderAt` rather than `render`.  When this
example was written that name mattered: the Application arm routed every call
whose head was *syntactically* named `render` through the plain application path
(`isRenderRef`), and `applyTypesPlain` has no rank-2 head arm, so the same
program with the parameter named `render` was refused:

```
err type error at 109:29: apply non-function
cannot apply (type a. Handler.Desc a -> String) to an argument
```

while the renamed parameter compiled.  The check asked the SURFACE name, so a
local binding inherited the builtin `render`'s door.  `isRenderRef` now answers
by RESOLUTION — a local or top-level binding named `render` is an ordinary
variable, and only the BUILTIN `Prelude.render` takes the plain path —
`tests/elm-fixtures/rank2_render_name.elm` pins the `render` spelling compiling
and running natively (gate row `rank2_render_name`), and the builtin's
open-code door is still pinned red by `rank2_openbinder_neg` and
`typedquote_openrender`.  This example keeps `renderAt` so the row above it is
the only thing standing on the rule.

## Build and run

```sh
cd vendor/qbe && make                     # once per checkout
tools/qbe/qbe-mk.sh examples/research/rank2-handler/Handler.elm \
    Handler.main /tmp/handler            # elm -> .ssa -> qbe -> cc
/tmp/handler Handler.main
```

Or through the gate (from the repo root):

```sh
tests/elm-fixtures/run-elm-gate.sh
```
