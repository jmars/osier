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

## Not in v1 (recorded, not built)

- **The selfhost/native driver twin** (`NativeMain --stage`) — H4b.  v1 is the
  node driver.
- **`Code τ` as a checker type** (H2) and the AST-building pair translation
  (H3).  v1's discipline is the hook's re-typecheck, which is what the record
  planned.
- **More than one generated module per invocation**, and generated `.mid`
  modules: the hook writes the one module the text names.
