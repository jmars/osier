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
   qbe, no cc).  The entry must answer a `Code` — a String whose value is the
   TEXT of a module.  The lane frames a String result as `"` text `"` and a
   newline, with the interior NOT escaped; the hook strips that frame
   positionally, on bytes.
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

A generator is an ordinary module with an entry that answers `Code`:

```elm
module MyGen exposing (emit)

import Staging exposing (Code)


emit : Code
emit =
    .<module MySpec exposing (answer)

answer : Int
answer = .~ String.fromInt (6 * 7) .
>.
```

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

| row | property |
| --- | --- |
| `stagehook` | end-to-end: one `--stage` invocation, then qbe + cc + run; stdout is the pinned value |
| `stagehooktwin` | the HAND-WRITTEN twin pair compiles and answers the same value |
| `stagetext` | the module the hook WROTE is byte-identical to the twin |
| `stagedet` | two runs write byte-identical text |
| `stagerefuse` | text that does not typecheck fails with the checker's words |
| `stagerefuse` | text that is not a module is refused by name |

## The typed route (`.[ e ].` → `Code τ`)

H2/H3's typed quotes are the same staging discipline with an INDEX: `.[ e ].`
parses its body as an EXPRESSION, the checker types that body at the AMBIENT
store (the store as it was before the nearest enclosing case branch), and the
quote's type is `Code τ` with τ the body's type there.  A hole `.~e.` inside it
is SITE code and must have type `Code τ'`; the hole then stands for a `τ'`.
`Code τ` is a checker builtin (`TCon "Code" [τ]`): it never unifies with
`String`, so a residual cannot be forged as text and re-indexed.

At run time a typed quote's value IS the text `Staging.quote` builds (the parser
desugars `.[ e ].` into exactly the raw route's application, and the lowerer
sees only that), which is why the whole feature needs one runtime function:

| name | scheme | why it is sound |
| --- | --- | --- |
| `render` | `Code a -> String` | the identity: the value already IS the text. THE ONE-WAY DOOR — there is no `String -> Code τ` in the language, and this note's gate rows pin its absence. |
| `codeOfInt` | `Int -> Code Int` | prints the literal (`Prelude.fromInt`), so the text it answers re-parses as the SAME Int: a template it is spliced into is well-typed by construction. This is the only value→text lift. |

### The Var position — NO label lift, and why

A staged interpreter's variable case wants a lift
`codeOfLabel : Label l -> Has l a env -> Code a` whose body is `labelName lbl`.
It is NOT in the language, by the rule that a trusted constructor must carry a
precondition the CHECKER enforces at every call (the bar `getField` sets: its
scheme requires the record's row to have the label's index at its head, which
the unifier discharges at the call site).

- The FIRST half holds: the `Has l a env` witness proves, by unification at
  every call, that the label is a field of the row `env` at type `a` — the
  token's TYPE.
- The SECOND half does not: `Code a` also claims the token's SPELLING names a
  binder of the emitted module at that type, and the spelling is a run-time
  `String` that no type mentions. The checker cannot discharge it at the call
  site. The best available enforcement is the hook's stage-2 re-typecheck,
  which catches an UNBOUND token but distinguishes neither a token bound at a
  different type where the residual's context is polymorphic, nor a token
  naming the WRONG binder of the right type (an emit written `answer5 y x = …`
  against a row `{ x, y }` compiles and computes something else).

So the typed route stages the CLOSED fragment and REFUSES a variable loudly:
`StagedTypedGen`'s `Var` arm traps at stage 1 (the Prelude idiom `getField`
already uses for an arm its scheme makes unreachable), and the gate's
`stagedtypedopen` row pins the refusal:

```
err --stage: the generator StagedTypedOpenGen.emit exited 1: qbe-rt: division by zero: `// 0` has no i64 value
```

**What a sound label lift would need.** A BINDER-WITH-LABEL syntax —
`.[ \ (lbl) -> … ].` — where the template's own text carries the binder, so
the token and its binding come from ONE source expression and the checker sees
both halves; the spelling then becomes a source-level fact instead of a run-time
string, and the lift's precondition is as strong as `getField`'s.  (The cheaper
alternative is to put the code in the DSL: `Var : Code Int -> …`, H2's
`typedquote_residual` shape, which moves the obligation onto the program author
and makes the program name its own variables in text.)

### Writing a typed generator

Two shape constraints, both MEASURED (`StagedTypedGen`'s module comment carries
the reproducers):

- **A rigid result index must be discharged through `Code` at every branch, so
  every branch must answer a CONCRETE `Code τ`.**  `compile : type env a. Expr
  env a -> Code a` over a two-index GADT CHECKS — provided no branch answers a
  literal whose type is a flex var: with `.[ 1 ].` (a `number`) in an
  `Int`-indexed branch, the same function is refused `cannot unify Bool with
  Int` at a later `Bool`-indexed branch.  Answer `codeOfInt n`, not `.[ 1 ].`.
- **The emit is a RAW quote with `render` splices.**  The module text is text,
  so the template stays H1a's `.< … >.` and each body is
  `.~ render (compile p) .`; the text pieces around the holes are the SOURCE
  SLICES, so the bytes match the raw route's exactly when the template is
  written without redundant parentheses (`.~ x . + .~ y .` inside `( … )`, not
  `(.~ x .) + (.~ y .)`).  `StagedTypedOracle` compares the two routes' text
  byte for byte at RUN time, one program at a time.

### What the gate pins (L1c)

| row | property |
| --- | --- |
| `stagedtyped` | end to end: the typed generator through `--stage`, qbe + cc + run, values equal to the raw route's first three fields |
| `stagedtypedtext` | the typed residual module is byte-identical to `expected/stagedtyped.module.txt` |
| `stagedtypedoracle` | `render (typed compile p)` == `raw compile p` byte for byte, for p1/p2/pb, in one native binary |
| `stagedtypedopen` | an OPEN program is refused at stage 1 with the generator's own words (the Var decision, measured) |

## Not in v1 (recorded, not built)

- **The selfhost/native driver twin** (`NativeMain --stage`) — H4b.  v1 is the
  node driver.
- **A `Code τ`-typed GENERATOR ENTRY.**  `Code τ` IS a checker type now (H2) and
  the expander expands a typed quote (H3), but the hook's stage 1 takes the
  generator's result as TEXT, so a generator's entry is still `String`/`Code`
  and a typed quote reaches stage 2 only through `render` — which is exactly
  what the typed route above does.
- **A label lift** (`codeOfLabel`) — refused on purpose; see "the Var position".
- **More than one generated module per invocation**, and generated `.mid`
  modules: the hook writes the one module the text names.
