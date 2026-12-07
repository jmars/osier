# The first-consumer compatibility survey — elm/core vs our core, measured

**Status:** survey (docs + measurement; no `src/` change in this unit).
**Consumer in question:** `elm/parser` 1.1.0 (the generic parser library, not ours).
**Question the owner asked:** *"a first consumer is trying to use elm-parser but our core is far
diverged from elm/core … it shouldn't be; ideally we should take elm packages, swap their JS to Mid-C
and use them mostly unmolested."*

**The answer this survey reaches, in one line:** for `elm/parser` the **name surface is already
complete** (it compiles unmodified and runs), and what is left is **behaviour**: two root causes fix
most of it — the `findSubString` kernel seat returns the match *end* instead of the match *start*, and
our `String` is a **UTF-8 byte string** where elm's is a UTF-16 code-unit string.

---

## 0. What already existed (so this survey does not re-derive it)

The compat lane's **unit 1** landed on 2026-11-22 (`aebaf923`), and this survey is unit 2. What unit 1
left in the tree, re-verified here:

| artifact | where | state at this commit |
|---|---|---|
| the divergence table (presence) | `tools/bench/elm-core-parity.sh` | runs; numbers below are its output |
| elm/parser's name surface | `src/Lower/Resolve.elm:203-313` (dotted rows), `:264-277` (the seven `Elm.Kernel.Parser` rows) | **complete for elm/parser** — see §2 |
| `infix` declarations | `Resolve.infixAliases` (`Resolve.elm:64-100`) | works; precedence is the parser's fixed table (documented there) |
| the kernel bodies | `Prelude.elm` `parser*` functions (`:1690-1870` region) | present; **one contract bug** — see §3.2 |

**Correction to the brief, measured:** the brief says *"upstream elm/core 0.19.1"*. elm/core's
**package version** is **1.0.5** (0.19.1 is the *compiler* version); 1.0.5 is what the corpus carries
and what every number here is against. The corpus is the full registry at
`tools/bench/elm-corpus/` (`elm__core`, `elm__parser` present; 155 MB).

---

## 1. The divergence census — PRESENCE (elm/core 1.0.5, 17 modules, 285 exposed names)

`tools/bench/elm-core-parity.sh` (unchanged; output MEASURED at this commit):

```
Array      core-libs/Array.elm    19   19 same    0 miss   0 extra   PRESENT
Dict       core-libs/Dict.elm     23   23        0         0          PRESENT
Maybe      core-libs/Maybe.elm     8    8        0         0          PRESENT
Result     core-libs/Result.elm   11   11        0         0          PRESENT
Set        core-libs/Set.elm      18   18        0         0          PRESENT
Tuple      core-libs/Tuple.elm     6    6        0         0          PRESENT
Basics     -                      60   47       13         0          ABSENT (6 bare-only)
Bitwise    -                       7    7        0         0          ABSENT (all via dotted rows)
Char       -                      14   10        4         0          ABSENT
Debug      -                       3    0        3         0          ABSENT (nothing serves it)
Elm.JsArray-                      15    0       15         0          ABSENT (renamed: our JsArray, 14/15)
List       -                      37   26       11         0          ABSENT
Platform   -                       7    1        6         0          ABSENT
Platform.Cmd -                     4    0        4         0          ABSENT
Platform.Sub -                     4    0        4         0          ABSENT
Process    -                       4    0        4         0          ABSENT
String     -                      45   23       22         0          ABSENT
```

**Totals: 199/285 names reachable qualified (69.8%); 137 dotted alias rows; 6 verbatim module ports
with zero name drift; `core-libs` modules with no elm/core counterpart: `JsArray`, `Staging`, `Str`.**

The six verbatim ports are the strong part of the story and they are why `elm/parser` (which imports
`Set`, `Char`, `Result`, `Tuple`) gets through: `Set`/`Dict`/`Array`/`Tuple`/`Maybe`/`Result` are
name-for-name the upstream modules.

**Two caveats on the table, both measured, neither is a compat gap in the compiler:**

1. **The `GAP` column in `--missing` conflates two different things.** `why_served`
   (`elm-core-parity.sh`, the `'bare'` arm) counts a name reachable only through the implicit-prelude
   *bare* spelling as NOT reachable, and the `--missing` printer lists it under `GAP`. For **Basics
   and List that bare spelling is the *correct* Elm spelling** (Elm imports `Basics exposing (..)`),
   so `max`, `min`, `clamp`, `modBy`, `always`, `not` are all *served* — `Resolve.preludeTable`
   (`Resolve.elm:129-146`) rewrites them — while the table calls them gaps. **The 69.8% is a lower
   bound and the `Basics GAP [max, min, not, …, always]` row is wrong as printed.** The fix is one
   line (`why_served` should consult `Resolve.preludeTable`'s bare rows, not only `Prelude`'s
   `exposing` list); it is reported here rather than made, because it is a tool change and this unit
   is measurement-only.
2. **A second spelling class is a REAL gap** (§5, U7): `import Char exposing (isUpper)` — the
   `exposing` spelling of a *virtual* module (`Char`, `String`, `List`, `Basics` have no file) does
   not resolve. `import Set exposing (member)` works (a real module). MEASURED by four probes in §4.

---

## 2. The gap list ranked by what blocks elm/parser

**The whole name surface elm/parser touches, extracted from its sources (`rg` over
`Parser.elm` + `Parser/Advanced.elm`, 2,636 lines): 21 functions + 1 type.**

| module | names used | ours |
|---|---|---|
| `Char` | `isAlphaNum` `isAlpha` `isLower` `isDigit` `isUpper` | all 5 served |
| `String` | `slice` `uncons` `length` `isEmpty` `toFloat` `toList` `fromList` | all 7 served |
| `List` | `reverse` `map` `indexedMap` | all 3 served |
| `Tuple` | `first` `second` `pair` | all 3 served |
| `Set` | `member` `fromList` `Set` (type) | all served (verbatim port) |
| `Result` | `fromMaybe` | served |
| `Elm.Kernel.Parser` | `consumeBase` `consumeBase16` `chompBase10` `findSubString` `isSubString` `isSubChar` `isAsciiCode` | **seven dotted rows + Elm bodies** (`Resolve.elm:264-277`) |

**MEASURED — it compiles unmodified:** the package's own two sources through `run.js` →
**1,971,987 bytes** of `.ssa`, no patch, no shim, `import Elm.Kernel.Parser` included (that import is
never validated — there is no `Elm.Kernel` machinery in this compiler at all — and every call is a
dotted token that resolves through the seven rows).

**So the ranked blocker list for elm/parser is not a name list. It is, in order:**

| # | blocker | severity for elm-parser | evidence |
|---|---|---|---|
| 1 | `chompUntil` **includes its terminator** (the `findSubString` seat returns match-end) | **breaks** the standard `chompUntil "\"" |. symbol "\""` idiom — quoted strings, comments, any delimited content | §3.2: `until-then-symbol` ERR vs OK |
| 2 | `String` is UTF-8 **bytes**: `length`, offsets, `slice` cut characters | any non-ASCII input corrupts; positions/rows are byte-based | §3.1: `utf8-chomp`, `utf8-slice` |
| 3 | `String.fromChar` / `Char.toCode` above U+07FF | astral characters become 4 bytes; `"é" == String.fromChar (Char.fromCode 233)` is **False** | §3.1 |
| 4 | `String.slice` **negative** bounds | small, ASCII-only, a plain bug | §3.3 |
| 5 | `String`'s missing 22 names (`trim`, `split`, `replace`, `toInt`, `indexes`, `contains`, `pad*`, `map`, `filter`, `foldl`, `all`, `words`, `lines`, `left`, `right`, `repeat`, `reverse`) | not needed by elm/parser's own sources, but needed by most *clients* of a parser | §4 |
| 6 | `List.sort`/`sortBy`, `Basics.negate`/`abs`/`remainderBy`, `Char.toUpper`/`toLower`, `Debug.*` | not needed by elm/parser; needed by its clients | §4 |
| 7 | `modBy` uses **truncated** (remainder) semantics | silent wrong answers for negative operands, in any consumer | §3.4 |

---

## 3. The semantics census — 33 of 178 report lines diverge from real elm

**The instrument** (new in this unit): `tools/bench/elm-core-semantics/run-semantics.sh`. One shared
probe corpus (5 modules, 412 lines: `ProbeBasics`, `ProbeStrings`, `ProbeUnicode`, `ProbeContainers`,
`ParserFixture`) is compiled **twice** — native through `run.js` → `vendor/qbe` → `cc`, and through
**real elm 0.19.2 + elm/core 1.0.5 + elm/parser 1.1.0 under node** (`oracle/drive.js`, a port) — and
the two reports are byte-compared. Every value is rendered ASCII (string results as code lists), so a
character-model difference shows up as *numbers*, not as mangled bytes. Reference:
`expected/oracle.txt` (178 lines, captured from real Elm).

**RESULT: 33 of 178 lines diverge (18.5%). The 145 that agree include every ASCII case of
`String.slice`/`dropLeft`/`dropRight`/`uncons`/`toList`/`fromList`/`join`/`cons`/`any`/`foldr`, every
list op probed (`range` `take` `drop` `indexedMap` `filterMap` `map2` `partition` `concat`
`concatMap` `member` `all` `any` `sum` `foldl` `foldr` `reverse` `head` `length`), all of
`Dict`/`Set`/`Array`/`Tuple`/`Maybe`/`Result`, and 30 of elm/parser's 34 rows.**

### 3.1 The String/Char model: ours are UTF-8 byte strings, elm's are UTF-16 code units (14 rows)

| probe | real elm | ours |
|---|---|---|
| `String.length "héllo"` (literal) | `5` | `6` |
| `String.toList "héllo"` (codes) | `104,233,108,108,111` | `104,195,169,108,108,111` |
| `"é" == String.fromChar (Char.fromCode 233)` | `T` | **`F`** |
| `String.slice 0 2 "héllo"` (codes) | `104,233` | `104,195` ← **cuts a character in half** |
| `String.length (String.fromChar (Char.fromCode 128512))` | `2` (surrogates) | `4` |
| `String.toList` of that | `128512` (1 char) | `240,159,152,128` (4 byte-chars) |
| `String.toUpper (Char.fromCode 1072)` (Cyrillic а) | `1040` | `208,176` (the UTF-8 bytes of U+0410) |
| `String.toLower (Char.fromCode 193)` (Á) | `225` | `193` (unchanged) |

The single sentence: **storage is bytes** (a literal's bytes are the value; `String.length` is
`c-strlen`, byte length — the comment at `Resolve.elm:128` says so), `Char` is a byte, and
`Char.fromCode`/`toUpper` emit UTF-8 for the non-ASCII range while `String.fromChar` of a codepoint
≤ 0xFF passes through. `String.toUpper`/`toLower` map ASCII and some Unicode, and their non-ASCII
results are *encoded* rather than kept as code points — hence `208,176`, which is neither elm's answer
nor a byte-for-byte of the input.

**Why it matters more for elm/parser than for anything else:** a parser's whole business is offsets,
rows and columns. Two of its four diverging rows are exactly this (`utf8-chomp`, `utf8-slice`), and
any `String.slice` a consumer does over parsed regions inherits it.

### 3.2 `findSubString` returns the match END; elm's kernel returns the match START (5 rows, ONE cause)

The package's own doc comment for `findSubString`
(`elm-corpus/elm__parser/src/Parser/Advanced.elm:1125-1133`) is the specification:

```
findSubString "42" offset row col "Is 42 the answer?"
If `offset = 0` we would get `(3, 1, 4)`      -- index 3 = where "42" STARTS
```

`parserFindHelp` (`Prelude.elm:1825-1839`, the return is line 1839) returns `( i + n, … )` — the
offset **past** the match.
`chompUntil` then sets `offset = newOffset` (`Advanced.elm:888-900`), so our chomped region runs
*through* the terminator. MEASURED end to end:

| probe | real elm | ours |
|---|---|---|
| `getChompedString (chompUntil "-")` on `"ab-cd"` | `97,98` (`ab`) | `97,98,45` (`ab-`) |
| `getChompedString (chompUntil "b")` on `"abc"` | `97` (`a`) | `97,98` (`ab`) |
| `getChompedString (chompUntil "cd")` on `"abcd"` | `97,98` (`ab`) | `97,98,99,100` (`abcd`) |
| `chompUntil "\|" \|. symbol "\|"` on `"abc\|"` | `OK` | **`ERR`** |
| `getOffset` after `chompUntil "\|"` on `"abc\|"` | `3` | `4` |

**The last row is the consumer-breaking one:** the idiom every real parser uses for delimited
content — chomp up to a character, then consume it — **does not parse at all on ours**, because the
delimiter is already consumed. This is not a Unicode problem; it fires on pure ASCII.

The sibling `parserIsSubString` (`Prelude.elm:1797-1816`, whose comment at :1797 states *that* contract) returns `offset + n` too, but *its* callers
(`chompWhileHelp`, `Advanced.elm:860-880`) expect the past-match offset, so it is consistent — the
asymmetry between the two kernel functions is exactly what unit 1's port missed.

### 3.3 `String.slice` with negative bounds (2 rows)

| probe | real elm | ours |
|---|---|---|
| `String.slice -2 -1 "hello"` | `l` | `h` |
| `String.slice -3 100 "hello"` | `llo` | `hello` |

A negative start is not interpreted from the end. (`dropLeft -1` → `abc`, `take -1` → `[]`,
`drop -1` → the whole list all agree — the bug is in the slice bounds only.)

### 3.4 Integers, floats, and float text (12 of the 33 rows, plus the one death)

| probe | real elm | ours | class |
|---|---|---|---|
| `modBy 3 -7` | `2` | **`-1`** | **`modBy` is truncated remainder, not floored mod** (elm: `2`) |
| `modBy -3 7` | `-2` | **`1`** | same cause |
| `7 // 0` | `0` | **runtime death** (`qbe-rt: division by zero: '// 0' has no i64 value`) | our runtime refuses; elm's JS `|0` gives 0 |
| `toFloat 9007199254740993` | `9007199254740992` (double) | `9007199254740993` (exact i64) | i64-vs-double model |
| `2 ^ 62` | `4611686018427388000` (double) | `4611686018427387904` (exact) | same |
| `2 ^ 70` | `1.1805916207174113e+21` | `0` (wraps at 64 bits) | same |
| `truncate 1.0e18` | `-1486618624` (JS `|0`) | `-2147483648` | both are garbage; ours differs |
| `String.fromFloat 1.0e300` | `1e+300` | **`1e+63`** | **float-text exponent is capped at 63 — a bug** |
| `String.fromFloat 5.0e-324` | `5e-324` | `0` | subnormals flush |
| `String.fromFloat -0.0` | `0` | `-0` | padded sign |
| `String.toFloat "1."` | `Just 1` | `Nothing` | parser accepts less than elm's |
| `String.toFloat "Infinity"` | `Just Infinity` | `Nothing` | same |

`String.toFloat "6.022e23"` **agrees** (`6.022e+23`) — the exponent path unit 1 recorded as broken
*has since been fixed*; `fromFloat`'s high-exponent path is the one that is still wrong.

---

## 4. Names REFUSED by name (measured), and two mis-bindings

Sixteen probes, one per name, each a 5-line program through `run.js`; every one answers
`err type error … unknown name: <name>`:

`negate` `abs` `String.all` `String.filter` `String.trim` `String.split` `String.replace`
`String.toInt` `String.repeat` `List.sort` `List.sortBy` `List.maximum` `List.intersperse`
`List.map3` `Char.toUpper` `Debug.toString`

**Two names that are present but WRONG** — worse than absent, because the table counts them as served:

| spelling | binds to | consequence |
|---|---|---|
| `String.concat` | `Prelude.concat` = **List.concat** (`Resolve.elm:231`) — there is no string-concat function in the tree | `String.concat [ "a", "b" ]` → `cannot unify List a with String`; a program that flattens a `List String` fails to compile, and no `String.concat` exists to replace it |
| `List.tail` | `Prelude.tail`, typed `List a -> List a` (`Prelude.elm:499`) | Elm's is `List a -> Maybe (List a)`; `case List.tail xs of Just t -> …` → `cannot unify Prelude.Maybe a with List number`. Loud, but it changes a *type* in the surface |

**The `exposing` spelling of a virtual module fails** (4 probes): `import Char exposing (isUpper)` →
`unknown name: isUpper`; `import String exposing (slice)` → `unknown name: slice`; `import List
exposing (sort)` → `unknown name: sort`; but `import Set exposing (member)` **works**. `Char`, `String`,
`List`, `Basics` have no module file — their surface is dotted rows (`Resolve.preludeTable`) — and the
import-alias path (`Resolve.importAliases`) produces `isUpper -> Char.isUpper`, which is not a row
*name* and is not re-resolved. Packages do write this spelling.

---

## 5. The plan — the smallest sequence of units that closes the elm-parser-blocking gap

"Swap their JS to Mid-C" is already true in the only sense it can be: there is no JS. The package's
Elm source compiles and runs on the native arm; what is left is **fidelity**. Units in dependency
order, each sized to one worker-unit, each with a measured oracle:

| # | unit | what it changes | size | oracle |
|---|---|---|---|---|
| **U1** | `findSubString` returns the match START | `Prelude.parserFindHelp` (`Prelude.elm:1825-1839`): return `i`, not `i+n`; re-derive the row/col walk (it must walk to `i`, not `i+n`) | **S** (one function + its two callers) | `run-semantics.sh`: the 5 rows `chompUntil`, `chompUntil-b`, `chompUntil-cd`, `until-then-symbol`, `until-offset` go green; corpus byte-identity may move (Prelude is a corpus module) → attribute + re-freeze in-unit |
| **U2** | `String.slice` negative bounds | `Prelude.stringSlice` | **S** | the 2 rows `slice-2_-1`, `slice-3_100` |
| **U3** | `modBy` floor semantics (+ `remainderBy` exist, or the pair is one unit) | `Prelude.modBy`; `Resolve` row for `remainderBy` | **S** | rows `modBy3_-7` = 2, `modBy-3_7` = -2, plus `remainderBy` rows |
| **U4** | float text at the edges | `runtime.mid`'s float text: exponent ≥ 64 (`1e+63` bug), subnormals, `-0` | **M** (`runtime.mid` is a hot file owned by the mid-c lane — coordinate) | 4 rows: `fromFloat1e300`, `fromFloat5e-324`, `fromFloat-0.0`, `toFloat-str-0`; plus the existing float fixtures |
| **U5** | **the String model — DECIDED AND LANDED** (see §6): `String.*` is elm/core's CODE-POINT surface (so `Char.fromCode`/`fromChar`/`toList` round-trip on code points), and the byte layer lives under `ByteString.*` | `Prelude`'s char/string seats + `runtime.mid`'s `cp-*` prims | **LANDED** — dual-string, ledger #1424/#1425, #1452; the ASTRAL row is the part that cannot converge | the `strings` gate row pins both layers on one literal (`"héllo"` → 5 code points, 6 bytes) |
| **U6** | `String`'s missing 22 names | `Prelude` (+ `Resolve` rows) | **M** (2 workers: the easy 12, then `split`/`replace`/`indexes`/`toInt`) | new probe rows in `run-semantics.sh` + `elm-core-parity.sh` coverage rising |
| **U7** | the `exposing` spelling of virtual modules | `Resolve.importAliases` / the bare-name lookup: re-resolve an alias whose target is itself a dotted row | **S** | 4 probes in §4 |
| **U8** | `String.concat` and `List.tail` | `Resolve.elm:231` (add a real string concat), `Resolve.elm:213` (`List.tail` → a `Maybe`-returning seat; this is a **breaking** type change for the tree — needs a migration pass over `tests/`, `examples/`, `osier-compiler/`) | **S** for concat; **M** for `List.tail` | the two type-error probes; TestMain filtered for the tail users |
| **U9** | `List.sort`/`sortBy`/`maximum`/`minimum`/`product`/`map3-5`/`unzip`/`intersperse`, `Basics.negate`/`abs`, `Char.toUpper`/`toLower`, `Debug.toString` | `Prelude` + rows | **M** | probe rows |

**The oracle for the whole lane is `run-semantics.sh`** — 33 rows today, and each unit above is
defined by the rows it turns green. That is the "parser fixture running native + byte-compare vs node
running real elm-parser" the plan asked for; it exists now and needs no network once
`expected/oracle.txt` is committed.

**What U1 alone buys:** the delimited-content idiom starts working, which is the difference between
"elm-parser compiles" and "elm-parser is usable".

---

## 6. THE POLICY QUESTION (stated, not decided)

**Diverged-but-document** (our core is its own stdlib; elm packages get ported) **vs**
**converge-to-elm** (names *and* semantics match, so packages compile unmolested).

The measured cost of each, from this census:

> **THE STRING-MODEL LEG IS NO LONGER OPEN.** The owner decided it (dual API, ledger #1424/#1425) and
> it LANDED (#1452) — see the "expensive part" bullet below, which is now a record of the decision
> rather than an estimate of its cost. What is still open in this section is the policy for the
> *name surface* and the *i64-vs-double* class.

**Converge-to-elm.**
* *Cheap part (≈5 units, S/M):* the name surface — U1, U2, U3, U6, U7, U8, U9 above. This is mostly
  additive work behind an already-complete row table, and `run-semantics.sh` pins each step.
* *The String model — DECIDED AND LANDED (it was "the expensive part, L, and the whole question").*
  Converging used to mean UTF-16 code units (or at least code-point-exact
  `length`/`slice`/`indexOf`/`toList`/`fromChar`/case) on a compiler that **compiles itself** with
  these prims, with `String.length` a `c-strlen` and `Lower/Resolve.elm:128` documenting the byte
  choice as deliberate. The owner's decision (ledger #1424/#1425) resolves it with TWO namespaces
  instead of one model change:
  + `String.*` is **true elm/core: the CODE-POINT surface**, drop-in for elm code — converging the
    behaviour without paying for it in our own hot paths;
  + `ByteString.*` is the **byte layer** (byte-indexed `length`/`slice`/`indexOf`/… over the existing
    byte prims) under a name of our own, so both answers are reachable and neither is a lie;
  + the compiler's own text handling is `ByteString.*` **EXCLUSIVELY** — it never pays a UTF-8 walk on
    its own text. The real-elm build is the seam (`tools/byte-namespace-rewrite.py` rewrites
    `ByteString.` back to `String.` in the copy elm sees), so the bootstrap `compiler.js` is the bytes
    it always was.
  LANDED as #1452 (the `strings` gate row pins both layers on one non-ASCII literal: 5 code points,
  6 bytes). **ONE KNOWN REMAINDER that cannot reach zero: astral-plane characters.** elm/core counts
  UTF-16 CODE UNITS and this tree counts code points, so `String.length "😀"` is 2 in core and 1 here —
  that is the code-point model, not a defect to fix.

  > **THE ASTRAL DIVERGENCE, STATED FOR SOMEONE WRITING OSIER CODE** (owner decision, ledger #1424;
  > landed #1452). `String.*` is elm/core's surface, and elm/core indexes by **UTF-16 code unit**;
  > this tree indexes by **code point** (`Rt.cp-length` walks the UTF-8 lead/continuation widths —
  > one count per code point, with the malformed-byte fallback the `strings` row pins — and
  > `Rt.cp-index`/`Rt.cp-slice` walk the identical widths, so an offset and a count cannot
  > disagree). Every BMP code point agrees (one unit = one point), so the difference is visible on
  > exactly one shape: a character at or above U+10000 — an emoji, a musical symbol, a mathematical
  > alphanumeric — is **2** in real Elm and **1** here, so every seat that TAKES or RETURNS a length
  > or an index answers one lower on such text:
  > `String.length`, `String.slice`, `dropLeft`/`dropRight`/`left`/`right` and `indexes`, and every
  > index past the character shifts by one. The code-point WALKS agree, because they agree in real Elm
  > too: `String.toList`, `String.uncons`, `String.split ""`, `String.replace`, and
  > `Char.toCode`/`fromCode`, so a Char round trip is exact. This is a decision consequence, not a
  > defect — there is nothing to fix short of choosing UTF-16 units for `String.*`, which #1424 refused.
  > THE EXECUTABLE EVIDENCE, both lanes: `tests/elm-fixtures/wasm2string.elm` pins BOTH layers on one
  > non-ASCII literal (`"héllo"` = 6 for `ByteString.length`, 5 for `String.length`, printed as
  > `"6:5"`) on the native arm and the js/wasm arm, and the `strings` gate row pins the code-point
  > seats (`slice`/`dropLeft`/`right`/`toList`/`indexes`/`split ""`/`replace`/`uncons` on the same
  > literal, plus the malformed-UTF-8 agreement rows). NEITHER pins the ASTRAL length itself: the
  > bench's `ProbeUnicode.elm` does, and it is the one row of that probe the oracle can never match —
  > `len-fromCharAstral` answers **2** in real Elm (`expected/oracle.txt:199`) against **1** here,
  > while its neighbour `len-toList-fromCharAstral` agrees at 1. That bench needs elm-parser's
  > sources and is not part of the gate.
* *The i64-vs-double rows (4)* are the same shape of decision but smaller: our `Int` is a real i64
  where elm's is a JS double. Converging *down* to double semantics would lose exactness everywhere;
  the honest options are "keep i64 and document" or "keep i64 and fix only the *text* rendering"
  (`fromInt` of a value above 2^53 differs from elm's).

**Diverged-but-document.**
* ~2-4 units: write the deviation list (this document is the start), add the missing *names* that
  cost nothing to match (U6/U9 are semantics-free), and port each consumer's Elm on top.
* The cost is permanent and silent: **any** elm package that touches non-ASCII text, or relies on
  floored `modBy`, or on `String.slice` bounds, is *wrong without failing*. That is the class of bug
  that kills a "drop packages in" story quietly, and it is exactly what the elm-parser byte-compare
  exposed (4 rows, all ASCII-neutral until the input is not).

**The measurement that decides it, if the owner wants one number:** 33/178 rows diverge today, and
they split exactly three ways — **15 are the cheap bug class** (U1's `chompUntil`×5, U2's `slice`×2,
U3's `modBy`×2, U4's float text/parse×6), **14 are the String model** (U5), and **4 are the
i64-vs-double class**. So "converge" is a cheap 15, an expensive 14, and a 4-row decision that is
arguably not worth converging at all.

THAT CENSUS IS THE PRE-SPLIT ONE, and the 14 is the number the dual API was decided against: `String.*`
now answers code points, so the byte-vs-UTF-16 rows of that class are the ones that can move, and the
astral-row decision above is why the class cannot empty. The report has NOT been re-derived since the
split landed, so `run-semantics.sh`'s current count is unmeasured here — read this paragraph as the
census that motivated the decision, not as its result.

---

## 7. Reproduce

```
# presence (needs the corpus: tools/bench/fetch-elm-corpus.sh, ~3.5 min)
tools/bench/elm-core-parity.sh --missing

# behaviour — compiles the probe corpus native and diffs against real elm's report
tools/bench/elm-core-semantics/run-semantics.sh           # exit 0 identical, 3 = the census diff
tools/bench/elm-core-semantics/run-semantics.sh --oracle   # re-derive the reference (elm + network)
```

`run-semantics.sh` needs `osier-compiler/compiler.js` (build.sh) and `vendor/qbe/qbe`
(`make -C vendor/qbe`); it builds both if absent. The elm/parser sources come from the corpus
(`tools/bench/elm-corpus/elm__parser/src`) or `--parser-dir`.

---

## 8. What is NOT measured (limits of this survey)

* **The oracle is elm 0.19.2's *DEV* build under node**, not an optimised build and not a browser.
  DEV mode is what the `elm make` default gives; `--optimize` changes nothing in these pure functions
  except that `Debug.toString` would be gone.
* **One probe row is a deliberate non-oracle:** `modBy 0` **crashes real Elm** (`ERR: Cannot perform
  mod 0`), so it was removed from the corpus rather than pinned; `7 // 0` is likewise only
  half-measured (elm gives `0`, ours dies at runtime — the oracle for "what should 7 // 0 be" is not
  Elm's JS accident).
* **The probe corpus is 178 rows of *selected* behaviour, not a spec.** It covers the functions
  elm/parser and its clients use, plus the classic divergence classes (integer division, float text,
  Unicode). A function not in it may still diverge.
* **The parity table's 69.8% is a lower bound** and its `GAP` column is misleading for bare-served
  names (§1, caveat 1) — measured by reading the tool, not by fixing it.
* **The elm-parser byte-compare is over a 34-row fixture**, ASCII except two rows. It proves the
  *shape* of fidelity; it is not the package's own test suite (elm/parser has none in its sources).
* **`String.toUpper`/`toLower`'s exact rule is not characterised** beyond two rows: it maps ASCII, it
  maps at least Cyrillic, it does not map Latin-1 `Á` in the *down* direction, and its non-ASCII
  results are UTF-8 encoded. U5/U9 will need a proper table.
