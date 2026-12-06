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

**State at 2026-12-05 (`7ba4c1f` + the S5 kernel shims): 28 of 255 rows diverge.** The 28 are
the byte-model/float classes (byte vs UTF-16 indexing, `fromFloat` text, the int32 bitwise family);
the S5 rows — every `String.contains/split/lines/words/indexes/trim/trimLeft/trimRight/replace/
repeat/left/right/toInt/all/filter` and `String.indices` edge case, plus `List.sort/sortBy/map3`
— agree with the oracle.

**THE BYTE-VS-UTF-16 HALF OF THAT CLASS IS DECIDED, NOT OPEN.** The dual string API landed (ledger
#1424/#1425, #1452): `String.*` is elm/core's **CODE-POINT** surface — drop-in for elm code — and
`ByteString.*` is the byte layer under a name of its own, so a probe that asks a `String.*` spelling is
compared against a code-point answer and a probe that wants bytes says `ByteString.*`. **One remainder
that cannot close: astral-plane characters** (core counts UTF-16 code units, we count code points, so
`String.length "😀"` is 2 against the oracle and 1 here). The 28 above is the **PRE-SPLIT** census —
this report has not been re-derived since the split, and `run-semantics.sh` is what measures the
current number. The survey that reads them, ranks them and costs the fixes:
`docs/research/elm-compat-survey.md`.
