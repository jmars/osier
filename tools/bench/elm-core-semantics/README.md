# elm-core-semantics — the BEHAVIOUR half of the elm/core compatibility census

`tools/bench/elm-core-parity.sh` answers *"is the name there?"*. This answers *"is the answer the
same?"*, which is the question that decides whether an elm package is droppable in.

**One probe corpus, compiled twice, byte-compared.**

| arm | what it is |
|---|---|
| `src/` + `src/OursMain.elm` | this compiler: `run.js` → `.ssa` → `vendor/qbe/qbe` → `cc` → native |
| `oracle/` (elm 0.19.2 + elm/core 1.0.5 + elm/parser 1.1.0) | real Elm under node: a `Platform.worker` with one `out` port |
| `expected/oracle.txt` | the reference report (178 lines), captured from the oracle arm and committed so the ours arm is comparable offline |

The shared modules are `ProbeBasics` (integer/float arithmetic and float text), `ProbeStrings`
(string functions), `ProbeUnicode` (the character model), `ProbeContainers`
(`List`/`Dict`/`Set`/`Array`/`Tuple`/`Maybe`/`Result`) and `ParserFixture` (**elm/parser's own
`Parser.elm` + `Parser/Advanced.elm` straight from the package sources**, exercised on ASCII and
non-ASCII input).

Every value is rendered **ASCII** — string results as their code lists — so a character-model
difference shows up as numbers rather than as mangled bytes, and the two reports stay diffable.

```
tools/bench/elm-core-semantics/run-semantics.sh            # exit 0 = identical, 3 = the census diff
tools/bench/elm-core-semantics/run-semantics.sh --oracle    # re-derive expected/oracle.txt (elm + network)
```

Needs `osier-compiler/compiler.js` and `vendor/qbe/qbe` (built on demand), and elm/parser's sources
from the package corpus (`tools/bench/fetch-elm-corpus.sh`, or `--parser-dir`).

**State at 2026-12-01 (`2917c78`): 33 of 178 rows diverge.** The survey that reads them, ranks them
and costs the fixes: `docs/research/elm-compat-survey.md`.
