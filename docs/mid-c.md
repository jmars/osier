# mid-c for C programmers (and the models that write for them)

mid-c is the C-like surface language the Osier runtime, the primitives and (since the
foreign-module mechanism, `plan.md` §2.5) **user `.mid` modules** are written in. It is
compiled by the Osier compiler itself: `Parse.elm` → `Check.elm` → `LowerToIr.elm`, and
then lowered to QBE IL like any other part of the program.

The point of this document is narrow and practical: **you already know C, so here is
exactly how far that gets you, and what you must not write.** About 90% of the surface
is C's. The other 10% is not decoration — it is where the language answers the question
C has no spelling for: *is this word a pointer the collector must see?*

**Status of this document.** Every spelling below is marked either with a citation (a
`TestMain` row name, or a fixture path you can read) or with **`[not yet]`**. `[not yet]`
means the spelling is designed and landing in a parallel change, but on the tree you are
reading it is still a loud parse reject — do not write it. The rule is deliberate: a
documented spelling that rejects is worse than no document, so nothing here claims to be
accepted without a row or a fixture behind it.

---

## 0. The one-page version

If you read nothing else:

```
module Mymod
export Mymod.addboxed : val -> val -> val

extern isatty(fd : i32) -> i32;

defun Mymod.addboxed(a : val, b : val) -> val {
  word t = rawcall isatty(1);
  word x = payload(a, 0);
  word y = payload(b, 0);
  return mknum(t + x + y);
}
```

Four things in that module are not C, and each one is load-bearing:

1. `val` is a **boxed** value (a GC reference), `word` is a raw 64-bit word (int *or*
   pointer). They never convert implicitly. `payload(v, 0)` is how you get the int out of
   a box; `mknum(w)` is how you put it back.
2. `rawcall` vs `call`: a **plain name** (`getpid`) is a C symbol and cannot allocate; a
   **dotted name** (`Mymod.f`, `Rt.cons`) is a mid-c defun and may allocate — which means
   it is a GC safepoint and your live `val`s must be rooted.
3. Float arithmetic is spelled `f+ f- f* f/` (and `f< f<= f> f>= f== f!=`). There is no
   overloading and no promotion, so the class is visible at the site.
4. Every block ends in a **terminator** (`return`, `recur`, `tailcall`, or an `if` whose
   both arms terminate). There is no fall-through.

---

## 1. The C subset that holds

### 1.1 Precedence and associativity

The table is C's, verbatim, and it is pinned as the parser's header
(`osier-compiler/src/Mid/RtLang/Parse.elm:38-61`). Rows 1-10 are left-associative; row 0
is right-associative (C's own rule for `?:`).

| row | operators | notes |
|---|---|---|
| 0 | `?:` | right-assoc, loosest |
| 1 | `\|\|` | `val,val -> val` only |
| 2 | `&&` | `val,val -> val` only |
| 3 | `\|` | word |
| 4 | `^` | word |
| 5 | `&` | word (bitand) |
| 6 | `== !=` `f== f!=` | word compare / float compare |
| 7 | `< <= > >=` `f< f<= f> f>=` | word compare / float compare |
| 8 | `<< >> >>>` | `>>` arithmetic, `>>>` zero-fill |
| 9 | `+ -` `f+ f-` | word / float |
| 10 | `* /` `f* f/` | word / float, tightest |

Citations — `TestMain` rows, by name (a row is the `check "…"` string in
`osier-compiler/src/TestMain.elm`; see §8): `parse: * binds tighter than +`,
`parse: - is LEFT-associative (a - b - c is (a - b) - c)`, `parse: shifts are LEFT-associative and distinct (<< then >>; >>> is the zero-fill one)`, `parse: compares chain LEFT-associatively (a < b < c is (a < b) < c)`, `parse: float binops, mul-level precedence (x f+ y f* z is x f+ (y f* z))`, `parse: ?: binds LOOSER than || ((a || b) ? c : d) and TIGHTER than a call argument's comma (f(x ? y : z, w) is TWO args)`, and `parse: ?: is RIGHT-associative and nests in BOTH slots (each ?: consumes its own :, so both two-colon shapes are unambiguous)` (`?:` binds looser than `||` and tighter than a call argument's
comma; right-associative).

A compare yields a **`bool`**, not a word — `bool` is a checker-only class over the 0/1
word, so `if (a < b)` branches on the raw word with no box
(`TestMain` rows ``B1 parse: `bool b = (a == b);` is SBind TBool over an EWordCmp (the binder class, spelled ONLY in binder position)`` and ``B1 check accept: a BOOL BINDER is branchable — `bool c = (a == b); if (c) {..}` (the seam closer: its representation is the class's)``).

### 1.2 Statements and blocks

`if (c) { .. } else { .. }`, `while (c) { .. }`, `do { .. } while (c);`,
`for (init; c; step) { .. }`, `break;`, `continue;` — all C's shapes.
Citations — `TestMain` rows: ``B4 PARSE (exact AST): `while (c) {..}` is an `SWhile` STATEMENT whose body's fall-through is synthesized as `TContinue` — the relaxation is in the PARSER, so every Block the checker and lowerer read still has a terminator``
(`while`), ``B4 PARSE (exact AST): `do {..} while (c);` keeps its CONDITION on the statement (`SDoWhile`) — C's continue-evaluates-the-condition rule needs it, so it is not desugared away in the parser`` (`do`/`while`, condition kept on the statement for C's
continue-evaluates-the-condition rule), ``B4 PARSE (exact AST): `for (init; c; step) {..}` carries BOTH head statements — `init` (`i = 0;`) and `step` (`i = i + 1`, its `;` optional as in C) — and an EMPTY body is `TContinue` `` (`for`, both head statements, `;` optional), ``B4 PARSE (exact AST): `break;`/`continue;` are TERMS (they end the block, like `return`), so `if (c) { break; }` parses as the ordinary mid-block if with a diverging branch`` (`break`/`continue` are terminators).

**`else if` chains are C's.** `if (a) { .. } else if (b) { .. } else { .. }` — and the
one-sided `if (a) { .. } else if (b) { .. }` with no final `else` — parse in BOTH
statement position and terminator position (`SIf` and `TIf`). The chain is PARSER SUGAR:
`ifTail` desugars it into exactly the AST the nested spelling `else { if (b) { .. } }`
builds (an else block with no statements whose terminator is the inner `if`, the
synthesized node's span at the inner `if` keyword), so the checker and the lowerer never
see a chain and the two spellings emit the same bytes. Citations — `TestMain` rows
`ELSEIF (a)` (the whole parsed tree equals the nested spelling's), `(c)` (three deep),
`(d)` (one-sided), `(b)` (the synthesized span points at the inner `if`), `(e)`/`(f)`
(the two spellings' `.ssa` is the same string on the word arm AND the val arm),
`(g)`/`(h)`/`(i)` (the rejects stay loud: a stray `else`, an `else` followed by
something that is neither a block nor an `if` — the message names both spellings — and
`else if` without the condition's parentheses), and fixture
`tools/qbe/fixtures/user-mid-elseif.mid`, whose printed 517 takes every arm of a
term-position chain, a one-sided chain and a statement-position chain. The block-branch
`if` EXPRESSION (`EIfBlock`, §1.4) is NOT extended: its else is a braced VALUE block on
both arms, so `if (c) { .. } else if (..) { .. }` in an expression slot stays a loud
reject (row `ELSEIF (j)`). The keyword boundary is enforced: `elseif` (glued) is not a
keyword and is refused by name (row `ELSEIF (k)`), because the literal `else` match has
no token boundary of its own.

Two differences you must internalise:

- **`break;` and `continue;` are TERMINATORS**, like `return`. They end the block; they
  are not mid-block statements. `if (c) { break; }` is the ordinary mid-block `if` whose
  branch diverges.
- **Every block has exactly one terminator**, and nothing may follow it. A loop body is
  the one relaxation: its fall-through means "next iteration", so
  `while (c) { x = x + 1; }` is legal and the parser synthesizes the `continue`
  (`Parse.elm:289-295`). A `return`/`recur` whose VALUE WOULD BE DISCARDED inside a loop
  body is a J17 reject (`RETURN INSIDE A LOOP`): the loop discards the body's own value
  and continues, so a statement-position early exit there would be silently ignored.
  That is the body's own terminator, an arm of a statement-position `if`, and an
  effect-position block (`withroots [a] { ..; return a; };` as a statement) — but NOT a
  `return` inside a VALUE block: `val v = if (c) { return mknum(1); } else { return
  mknum(2); };` and `val v = withroots [a] { return a; };` are legal inside a loop,
  because there the `return` IS the block's value and the binder consumes it. A real
  early exit is a flag + `break;` and a result returned after the loop — the J17 row in
  §4 names the shape for both ABIs.

**Scope is the BLOCK's, at every arm boundary.** A name declared inside an `if` arm (or
a loop body) is visible only to the REST of that arm: the sibling arm, the continuation
after the whole construct, and the continuation spliced into a falling arm all see the
OUTER binder of that name, and a read there is judged against the outer one. That is
what the checker does — `checkIf` deliberates the condition and BOTH arms from the
PRE-statement context and threads neither arm's environment, and a block's statements
accumulate only within the block — and since the arm-boundary unit the LOWERER matches it
exactly: the name tables are restored at every arm boundary and the spliced continuation
is lowered under the enclosing block's names (only the binder-id/label counters flow out
of an arm). Before that fix the lowerer threaded ONE name-keyed state through an arm, so
an arm's re-declaration LEAKED: MEASURED, `if (c == 1) { val x = mkbool(1); if (c == 9) {
return 3; } } else { return 5; } if (x) { return 22; } return 11;` — with `x` a `bool`
PARAMETER — printed `22` for `x = false`, and the `word x = 5;` twin printed `11` for the
SAME `x = true` source (one representation, two spellings; the val arm these numbers were
once contrasted across is DELETED, VAL-REMOVAL 0.3). `TestMain`
rows `ARMBIND (a)`…`(e)` pin the shapes on BOTH arms: `(a)` the `val` re-declaration,
`(b)` the `word` twin, `(c)` the LOOP-BODY control (`lowerLoopStmt` already restored —
it must stay green), `(d)` arm-internal visibility (a name IS visible in its own arm),
`(e)` the two-copy splice (a both-arms-falling terminator lowers the continuation twice
and EACH copy must read the parameter), `(f)` the EIfBlock/EIf EXPRESSION arm (a
block-branch `if` expression whose arm re-declares the name — it emits on both arms, so
it is a reachable path). The end-to-end row is `user-mid-shadow` (word arm) over
`tools/qbe/fixtures/user-mid-shadow.{mid,elm}` — its val-arm twin `user-mid-shadow-val`
was DELETED with the val arm by VAL-REMOVAL V3 (`QBE_VALREP=val` is refused by name, exit
2), so an arm-dependent answer is no longer a two-golden differential: the same applies to
every `*-val` row this document names (`user-mid-paramcell-val`, `-wordparam-val`,
`-elseif-val`, `-fltlit-val`, `-negzero-val`, `-dparam-val`, `err-f9-val-*`).

**A `withroots` EXPRESSION's block is a scope too (F6).** `EWithRoots` was the last
expression boundary the lowerer did not restore: `Check` checks the block from a ctx it
does not thread out (so a name the block DECLARES dies with it), but the lowering returned
the state the block left, so those binders stayed in `scope`/`types` for the rest of the
defun. A block LOCAL read after the expression never reached the lowerer (J5: `unbound
name 'z'`), so the leak showed only through a **shadow** — a rebind of an outer name,
which J5 allows — and there it was silent: `val k = mknum(1); val r = withroots [v] {
val k = mknum(7); return v; }; return k;` CHECKS and the checker judges the last `k` the
OUTER one, while the pre-fix emit copied the SHADOW's slot (val arm: `blit %s3, %s0, 40`
before, `blit %s1, %s0, 40` after; word arm: `storel 56, %s2` before, `storel 56, %s3`
after — the coalescer had reused the outer `k`'s slot because the leak left it unread) and
printed `7424242` instead of `1424242` (the `7` is the shadow's, the `1` the outer `k`'s).
The fix is the ARMBIND line at that boundary (`restoreScope st st2`, keeping the
defun-wide `cells`); the ROOTS are unaffected — they are PRE-EXISTING binders (J10
requires them in scope already), so only the block's own declarations are scoped out.
`TestMain` rows `WSCOPE (a)` (the block-local after-use is a J5 reject), `(b)` (the shadow
CHECKS — why the bug was silent), `(c)`/`(d)` the leak's emit on the val and word arms,
`(e)` the control (an ordinary `withroots` program: byte-identical emit before and after,
MEASURED with `cmp` on two control modules) and `(f)` the boundary (a root name read after
its own block still checks).

**A condition's class.** `if`, the `?:`, and `while`/`do`/`for` share ONE condition
judgment: a `word` PRODUCER (a compare, `tagis`, a word builtin/`rawcall`) branches
directly on the word, a `bool` branches on its 0/1 temp, and a `val` condition must be
a **KNOWN BOOL** — one of five admitted origins:

- a `mkbool(..)`;
- a value-transparent join (`if (..) { return mkbool(1); } else { return mkbool(0); }`)
  whose every branch value is known;
- a `&&`/`||` whose BOTH operands are known (`if (mkbool(a == 1) && mkbool(b == 2))`:
  its value is the right operand's or a boolean literal, and the left operand's own test
  must be the boolean test too);
- a `val` binder whose EVERY declaration in the defun is known (the set is per defun and
  flow-insensitive: a shadowing re-declaration of the name demotes it);
- a **`bool` origin** — a `bool` binder, a `bool` PARAMETER, or one of the bool SHAPES
  the lowering BOXES at a `:val` slot (`boolToVal`): the `true`/`false` literal,
  `[val](b)`, `[bool](w)`, and a `val b = <bool expr>` binder
  (`val b = t;` with `bool t`, `val b = t && v;`).

A **value block's** known-ness is read from its TERMINATOR **and** from BOTH arms of
every mid-block `if` STATEMENT inside it — each arm judged by its own TERMINATOR SPINE,
not by whether the arm diverges. Every block ends in a terminator, so a FALLING arm ends
in a one-sided (or two-armed) `TIf`, and L6 else-nesting threads the continuation only
at that terminator's FALL-THROUGH points: a DIVERGING sub-arm of it still hands its own
value out as the value of the `if` that owns it. So `val b = if (c == 1) { if (c == 2) {
return mknum(5); } return mkbool(0); } else { return mkbool(0); };` is NOT a known bool,
and neither is its falling-arm twin `val b = if (c == 1) { if (c == 1) { if (c == 1) {
return mknum(5); } } else { return mkbool(0); } return mkbool(0); } else { return
mkbool(0); };` (rows `(n)`/`(o)`/`(p)`/`(q)` and `(y)`…`(ad)`). A `val` PARAMETER is
unknown by construction, and it stays unknown even when a local of the same name is
`mkbool`-bound — a parameter is one more declaration of the name. A `bool` PARAMETER is
the opposite: it is one more declaration too, so it JOINS the known set before the
per-defun fixed point runs (which is what makes the one-step alias `val b = a;` over a
`bool` parameter provable), and a re-declaration of its name with a non-bool class
DEMOTES it — and the demotion also refuses a `bool`-typed read of that name. That second
half was written when the LOWERING's binder table was keyed by name and a declaration
inside a diverging arm reached the continuation (rows `(ae)`…`(ag)`; MEASURED then: the
demoted spelling printed `2222` under one reading and `1111` under the other); the arm
boundary now restores those tables (`ARMBIND (a)`…`(f)`, which is the fix this sentence's
reason named), so the demotion is retained as a checker rule while the miscompile it
guarded against is gone — it is now conservative rather than load-bearing. Anything else
— a `val` binder holding `mknum(..)`, a `val` PARAMETER, a `call` returning `-> val`, a
bare `payload(..)` — is a J1 reject (`BAD CONDITION`), because the tag test and the
payload test disagreed about a non-boolean when both representations existed: the word arm
tests `tag == tagTrue` (a non-boolean is FALSY) and the deleted val arm jumped on
`isBool && payload == 0` (TRUTHY), so `val x = mknum(5); if (x)
{ return 11; } return 22;` printed `22` on one and `11` on the other. The val arm is
gone (VAL-REMOVAL 0.3) and the reject is KEPT: it is the rule that keeps the surface
from ever spelling a condition whose meaning depended on that disagreement. Citations:
`TestMain` rows `BOOLCOND (a)` (the reject names the binder), `(b)` (a `mkbool` binder
compiles), `(c)` (a shadowing re-declaration demotes the name), `(d)` (a `val`
parameter is unknown), `(e)` (an alias chain is transitive), `(f)` (a join of known
bools), `(g)` (a `-> val` call is unknown), `(h)` (`while` takes the same door), `(i)`
(the runtime path and the string door keep the old rule), `(j)` (the rendered message),
`(k)` (no emit moves — the shipped `mkbool` fixture still compiles on both arms), `(l)`
(`&&` of two known bools compiles), `(m)` (`&&` does not launder an unknown operand —
its LEFT operand's test is the same arm-dependent one), `(n)` (a nested mid-block `if`
arm inside a value block is NOT known — the shape that printed `22`/`11` before the
fix), `(o)` (the same inside a `withroots` block), `(p)` (the same as the condition of a
block-`if`), `(q)` (a `call`-return arm), `(r)` (a `val` parameter shadowed by a known
local is still a rejection, and the message calls it the PARAMETER), `(s)`/`(t)`
(`bool && val` and `bool && bool` compile), `(u)` (a `bool` parameter `&&` a known val
compiles), `(v)` (`val b = <bool binder>` compiles), `(w)` (`val b = true;` compiles),
`(x)` (`val b = [val](a);` compiles), `(y)`…`(ad)` (a FALLING arm's terminator spine is
a value path — the six spellings of the L6 hole: one-sided and two-armed terminators, an
inner both-diverging `if`, the `withroots` twin, the block-`if`-as-condition twin, and
the hole in the ELSE position), `(ae)`…`(ag)` (a `bool` parameter demoted by a later
`val x = mknum(..)` — the re-declaration in the body, in an arm, and in a loop body),
`(ah)` (`val b = a;` over a `bool` parameter compiles), `(ai)`/`(aj)` (the `[bool](..)`
origin). The
RUNTIME (`runtime.mid`'s own 21 `if (<val binder>)` sites) and the string door are
deliberately exempt: the rule is the USER-module path's, and no "this val is a bool"
spelling exists yet to rewrite the runtime with.

### 1.3 Declarations

- A module header is `module Name` (one plain identifier, no dots).
  `TestMain` row `M2 header: module name + export block parse, and a headerless module is an EMPTY header (the header is OPTIONAL)`. The header is **optional** for a bare defun
  list, but a `.mid`
  file should always have one — the module name is the namespace every key lives in.
- `defun Mod.key(a : word, b : val) -> val { .. }` — one spelling only. There is no C
  function-header form: a C identifier cannot contain `.`, and a module-qualified key is
  the namespace rule (row `check: REJECT — a defun keyed without a namespace (uncallable, unlowerable)`).
- **`export type <Mod>.<Name>`** — the line that lets a STRUCT or ENUM type cross a module
  boundary (§2.2 is the whole mechanism; `handoff-midc-xmod-types`). The EXPORTER writes it
  beside its defun exports and keeps the declaration BARE; the IMPORTER spells `Mod.Name`
  in every type position and there is **no import line**: `*Shapes.Pt p =
  [*Shapes.Pt](call Shapes.mk(3, 4)); p->x`. `Mod.Name` is ONE token (`.` is a token
  character, `Parse.elm:4746`), the export name must be dotted (`Parse.elm:2640-2660`
  refuses a bare one by name) and a DOTTED DECLARATION is the `NS` reject. A `.mid` cannot
  `import` anything (MEASURED: the line is a `SYNTAX PROBLEM`); the GROUP is the Osier
  driver's `import X` lines, each resolved to `<dir>/X.mid`, plus the `.mid` paths a command
  line names (`run.js:403-446`), and a `.mid`'s module header must agree with its import
  name (MEASURED: `err import UseRt: … declares module Other (a .mid's module header must
  match the import name)`). In an export SIGNATURE a struct is `*Mod.S` (§2.2).
- **`-> float`**: a defun whose parameters are word-class-or-`float` may declare `-> float` —
  C's `double f(double x, long y)`. The word-class parameters are `l` registers, a
  `float` parameter is a `d` register, and the result is a `d` register, so the defun is
  still WORD-ABI (register parameters, a one-word tail) and its signature spells the
  class: `function d $q_M_x2ehalf(l %a0)`. A caller may put the result anywhere a float
  word is legal — an `f64` extern argument, `mkflt(..)`, an operand of
  `f+ f- f* f/` — and a final `if` may have a float branch on each side (the branches
  join through one reserved result slot; the word tail has no phi). Citation: fixture
  `tools/qbe/fixtures/user-mid-flt.mid`, whose printed value (1.625) is the proof the
  register class is right — a `d` read out of the wrong register prints garbage. An
  exported `-> float` defun stays unbuilt and is a loud reject (§6).
- **A `float` PARAMETER** — a MIXED class parameter list, C's
  `double f(double x, long y)`: `defun M.f(x : float, n : word) -> float { return x f+
  [float](n); }` emits `function d $q_M_x2ef(d %a0, l %a1)`. The `float` parameter is a
  `d` REGISTER: it is not stored to a frame slot, it is not a GC root (it lives in an
  `xmm` register across a safepoint, which the churn row is what proves), and the call
  site passes it as a `d` argument (`=d call $q_M_x2ef(d %t0, l %a1)`) while word
  arguments stay `l`. ONE table entry decides both ends: `Mid.Rt.paramWords` encodes
  the class as a per-parameter width (0 = `d`), and the callee's signature and every
  call site read it (`Lower.paramWidthAt`), so an argument cannot be passed in a
  register its parameter is not. A `float` parameter is admitted only where the
  signature is WORD-ABI: a `val` anywhere in the signature keeps the value ABI, whose
  frame slots have no `d` class, and that stays a J11 (§4, §6). Citations — `TestMain`
  rows `DPARAM (a)`…`(f)` and fixture `tools/qbe/fixtures/user-mid-dparam.mid`, whose
  printed 32.5 is the behavioural proof on both arms.
- **A float LITERAL in a float-word position**: `x f/ 2.0`, `2.0 f* y`, `x f== 2.0`,
  a one-sided `x f< 2.5`, and a literal as a declared `f64` extern's argument are all
  legal — the literal is materialized as a `d` temp loaded from the shared `flt:`
  static data item (one item per VALUE, so two uses of `2.0` in one defun share it),
  which is exactly the `floatData` key the val arm's heap-boxed literal path uses, so
  the two paths cannot disagree about a value's representation. A `-> float` defun's
  TAIL (`return 2.0;`) takes the same route because the tail dispatches through the
  same float-word classifier. Citations — `TestMain` rows `FLTLIT (a)` (the `flt:` item
  and the `loadd` temp feeding `div d`), `(b)` (one data item for two uses), `(c)`
  (the literal as the LEFT operand), `(d)` (`ceqd`), `(e)` (`cltd`), `(f)` (the `f64`
  extern argument, the `rawFfiArg` FF64 route), `(g)` (the tail), `(h)` (the val arm),
  and fixture `tools/qbe/fixtures/user-mid-fltlit.mid`, whose printed 33.5 is the
  behavioural proof on both arms. **The negative zero is a distinct, bit-exact item**
  (F5): `-0.0` used to emit as `d d_0.0` and dedup onto `0.0`'s static, so the sign was
  gone twice over — the `.mid` PARSER negated every negative literal as `0 - f`, and
  `(+0) - (+0)` is `+0`, so `-0.0` was a POSITIVE zero before any backend saw it; and the
  data item was rendered by `String.fromFloat`, whose `-0.0` is `"0"`. The float arm of
  `negNumberLitParser` is `f * -1.0` now (exact negation: it flips the sign bit and
  nothing else; integers keep `0 - n` because they have no `-0`), `printFloat` spells
  `-0.0` explicitly, and `floatData` keys the item on that spelling, so the two zeros are
  two statics and equal values still share one. The spelling is bit-exact because QBE's
  data lexer reads it through C's `strtod`, which keeps the sign bit — MEASURED
  `d d_-0.0` -> `.quad -9223372036854775808` (= `0x8000000000000000`), and the same probe
  round-trips `5e-324` (`.quad 1`), `1.7976931348623157e+308` (`.quad 0x7FEFFFFFFFFFFFFF`)
  and the signed-exponent decimals `1.5e-7` / `-1e-400` (the latter is `-0.0`). Citations — `TestMain` rows `FZERO (a)` (two items for `-0.0 f+ 0.0`),
  `(b)` (the signed zero as a RAW `d` operand, `rawFloatOf`'s Lit arm), `(c)` (the val
  arm emits the same two), `(d)` (dedup unchanged for equal values, only the zeros
  split), fixture `tools/qbe/fixtures/user-mid-negzero.mid` — whose printed `-Infinity`
  from `1.0 f/ -0.0` is the behavioural proof on both arms (`user-mid-negzero` and its
  `-val` twin, same golden bytes) — and fixture entry `Flt.negZeroLit` in
  `tools/qbe/fixtures/float.elm` for the ELM front end's literal path. *(The `FLTLIT` and
  `FZERO` row names cited in this bullet no longer resolve on this tree — see §8's dead-row
  list; the property's live observers are the `qbe-check` rows `user-mid-fltlit` and
  `user-mid-negzero`, each a golden plus the churn arm.)*
- **A conditional tail on `-> word`**: a defun whose parameters are all word-class may
  end in a conditional — C's early return `if (c) { return a; } return b;`, the
  two-armed final `if`, and `return c ? a : b;`. The word tail has no phi, so each
  ret-bound leaf STORES its word into ONE frame slot reserved at the defun's start and
  `@ret` loads it; the slot is reserved only when the tail can actually produce such a
  join, so a flat `return a;` and a `(return, self-tail recur)` loop keep their exact old
  emission. Citations: fixture `tools/qbe/fixtures/user-mid-join.mid`, whose printed 139
  takes every branch of four such defuns (a stale slot or a wrong-branch word moves it),
  `TestMain` row ``WORDTAIL (a) C's EARLY RETURN on a `-> word` defun — `if (c == 1) { return 11; } return 22;` (L6 nests the trailing return into the If's else, so the tail is a two-ret join) — now EMITS on BOTH arms: the val layout and the word layout.  Before this unit the shape was a loud word-join refusal on both``, and the
  precision row ``WORDTAIL (d) THE PRECISION: a FLAT `return a;` defun and a ONE-SIDED SELF-TAIL join (`if (c == 1) { recur(c); } return 22; }` — a (ret, body) join, which needs no phi) reserve NO slot, so neither gains a `storel` and the flat one still `ret`s its param.  This is the row that protects every word-tail defun in runtime.mid: a slot there would move the whole corpus's emission``. A `val`-class **condition**
  (`if (mkbool(c == 1)) { return 11; } return 22;`) lowers on BOTH arms too: on the
  word arm a boolean is an IMMEDIATE, so the condition's slot holds the value itself
  and there is no payload word to read — the test is the tag compare alone. Citations:
  fixture `tools/qbe/fixtures/user-mid-valcond.mid`, whose printed 33 needs the
  then-branch (11) AND the else-branch (22) of a `mkbool` condition, `TestMain` row
  `VALTEST (a)` (the word arm has no payload read and ONE tag compare), row
  `VALTEST (b)` (the val arm still reads the payload and compares twice — the fork is
  `wordArm`-gated), and row `VALTEST (c)` (the one-sided `recur` twin). `mkbool(..)` is
  also a KNOWN BOOL under §1.2's condition rule, so this fixture keeps compiling on
  both arms (row `BOOLCOND (k)`); a `val` binder holding `mknum(..)` in the same place
  is the J1 reject `BOOLCOND (a)` pins. *(Cut in VAL-REMOVAL 0.2: `WORDTAIL (a)`/`(b)` and
  `BOOLCOND (k)` no longer resolve; the survivors are `WORDTAIL (c)` (the shape, read off the
  word arm), `(d)` (the precision) and `(e)` (the nested join) — §8.)*
- **A parameter is a MUTABLE local, C-style**: assigning a raw-word (`word`/`int`/`bool`/`*T`)
  parameter anywhere in its defun is legal and lowers through the same auto-cell a declared
  local gets — a cell allocated and initialised from the parameter register in the defun's
  prologue, so the register is only the initialiser and `x = x + 1` in a loop never stores
  through it (before this unit it did: reads and writes went through `%a0` as a pointer and
  the program segfaulted, rc=139 on both arms). Citations: `TestMain` row ``PARAMCELL (a) THE SHAPE, on BOTH arms: a `-> word` param assigned in a loop is an AUTO-CELL allocated in the defun's prologue — `alloc8 8`, exactly ONE `storel %a0` (the param register is only the INITIALISER), reads back through `loadl`, and NOT ONE `add %a0`, so no read and no write goes through the param register as a pointer``, the precision row ``PARAMCELL (d)`` (an UNASSIGNED param stays a plain register — `ret %a0`, no cell), and the gate rows `user-mid-paramcell` / `user-mid-paramcell-val` (fixture `tools/qbe/fixtures/user-mid-paramcell.mid`, both arms, same golden). A `recur(..)` whose argument is an assigned param is a loud emit-time refusal (the word loop's constant-param rule), not a miscompile. *(The `PARAMCELL (a)`…`(d)` row names above were cut in VAL-REMOVAL 0.2 — §8. The property's live observers are the `qbe-check` row `user-mid-paramcell` (its `-val` twin went with the arm) and the `TestMain` row `F7 RAW WORD-PARAM (an ASSIGNED parameter`, which pins the auto-cell INITIALISER at the IR.)*
- **A `word` parameter in a VALUE-ABI signature** (F7): `defun M.f(w : word) -> val { return
  mknum(w); }` is legal AND works. `word` is the one scalar class the checker admits in a
  signature that is not all-word (J11 refuses `bool`/`float`/a struct VALUE/an array there by
  name — §4 — and lets `word` and `*T` through), the value ABI carries it as an ordinary
  frame slot, and the CALLER boxes it, so a raw use of the parameter reads its **payload**:
  `loadl slot + 8` on the val arm (through the incoming `%a<i>` pointer when the body is a
  ptrRead one and owns no slot), and the untag of the tagged Value word on the word arm
  (`sar` — a word can only be boxed as a fixnum on that arm, and `mknum`'s assert is the
  caller's bound). The read is emitted **at the use**, not hoisted into the prologue: a
  self-tail (`recur`) rebinds the parameter slots and an assignment rewrites them (the
  auto-cell's INITIALISER is exactly this read — the PARAMCELL interaction). Before F7 the
  first raw use died at emit with ``qbe: binder id N is not a raw word``. Citations —
  `TestMain` rows `F7 RAW WORD-PARAM (both arms)` (`mknum(w)`), `F7 RAW WORD-PARAM (an
  ASSIGNED parameter`, `F7 THE SELF-TAIL BASE (a non-ptrRead body)` (the slot base),
  `F7 THE OTHER SCALAR CLASS` (`*word`, emission-only), `F7 THE CONTROL — an ALL-WORD
  signature is UNTOUCHED`, `F7 THE BACKSTOP SURVIVES` (cut in VAL-REMOVAL 0.2, §8; a genuine VALUE binder is still the
  loud error), and fixture `tools/qbe/fixtures/user-mid-wordparam.mid`, whose printed
  `41 42 77 100 82 43 8` is the behavioural proof on both arms (`qbe-check` rows
  `user-mid-wordparam` and its `-val` twin, same golden bytes). **The caller's half (F11) BOXES ON
  THE WORD ARM and REFUSES ON THE VAL ARM** (row `F7 THE CALLER'S HALF — BOXES ON THE WORD
  ARM, REFUSES ON THE VAL ARM`, the val-arm text byte-identical to F7's). On the word arm a
  raw word PRODUCER can be passed: a call site stages its arguments through
  `lowerArgsToSlots`, and when an argument is a binder in `rawWord` the staging seat writes
  `wordToValue`'s shape — the SAME function the `mknum` cell uses (the fixnum fit test, then
  `Rt.boxInt`), so the callee receives exactly the value `mknum(k)` would have made and the
  `QBE_LOWCENSUS` box column distinguishes only the writer (`argstage` against `dyn`). This
  covers every value-ABI call path, the TAIL-call stager included (`directCall`'s tcall arm
  shares `lowerArgsToSlots`). Two measured consequences worth stating: a POINTER-shaped word
  (a vec body address) passes the 8-byte fit test — the `shl`/`sar` round trip — so it
  crosses as the same fixnum wrap `mknum(p)` makes (pin: `user-mid-wordarg`'s slot 2 compares
  the two payloads and prints 100), and that wrap is NOT a GC root, exactly like `mknum(p)`
  today; and an ARRAY/`*T` address (a `rawWord` temp too) became spellable at a value-ABI
  call site, which it never was (slot 5 dereferences what the callee receives: 11). The VAL
  arm cannot box — a Value there is a 40-byte cell, not a word — so `word k = payload(a, 0);
  f(k)` is still a loud "raw word binder read in a VALUE position" at the CALLER, and the
  `*T`/array spelling refuses with it. Fixture `user-mid-wordarg.mid` + its golden
  `42 82 100 42 42 11` (qbe-check rows `user-mid-wordarg` and `user-mid-wordarg-val`). The
  positions that would reach `lowerVal` with a raw binder are CHECKER refusals before any
  lowering (MEASURED, one probe each: `val v = k;` J1, `return k;` J6, `withroots [k]` J10,
  a struct `val`-field store J13) — the call argument is the only admitted one, which is why
  the staging seat is the whole fix.
- `struct S { f : i32; g : u16; tab : word[3]; }` — real C layout, declaration order,
  per-field alignment from the declared width. A struct **value** binder is `S s;`
  (frame memory, memset to zero) and assignment between two struct values is a copy.
  Citations: fixture `tools/qbe/fixtures/ffim-mem.mid:73-105` (width-typed fields, layout
  pinned against `/usr/include` and against the kernel as an independent authority),
  `TestMain` row ``B2 LOWER (re-seated by B4b): a struct binder ALLOCATES off the ONE layout table — `Outer o;` binds `RawAllocN 7` (SEVEN words of QBE stack memory = `alloc8 56`, no `malloc` call at all) for a 7-word struct, then `memset(addr, 0, 56)`, which is a memset over the frame block`` (a struct binder is `alloc8` + `memset`, not
  `malloc`),
  `TestMain` row ``B2 .ssa (re-seated by B4b): the WORKED EXAMPLE's shapes are in the emitted text — `alloc8 56` (FRAME memory, never `malloc`), memset, the nested field store at offset 8, and the val field addressed at +16 through the barrier seat``. *(That row name was cut in
VAL-REMOVAL 0.2 — §8. The live neighbours are `B2 LOWER (re-seated by B4b)` above (the
`alloc8 56`, the memset) and the separate `B2 .ssa:` row that pins `.` IS `->`.)*
- **Width spellings exist only in struct fields**: `i8 u8 i16 u16 i32 u32 i64 u64` are
  field widths, never a local binder, a parameter, a `sizeof` operand or an `extern`
  (`Parse.elm:2360-2367`). An `extern` line uses the **FFI width table** —
  `i32 u32 i64 u64 ptr f64 void` (`Parse.elm:2168-2180`) — which is a *different* table.
  So `i32` means "a 4-byte field" in a struct and "a sign-extended 32-bit C `int`" in an
  `extern`, and neither is a variable type.
- `extern poll(fds : ptr, nfds : i64, timeout : i32) -> i32;` — a C prototype, which is
  the sanctioned way to call a C symbol with a typed signature (width and float
  behaviour come from the declaration). `extern srand(n : i32) -> void;` is legal and the
  result types as the dead word (row ``check cffi U3 R-09 (ACCEPTED, and the hazard is stated not enforced): a `-> void` extern's result types as the dead WORD, so `word r = rawcall srand(1)` binds it — reading it is undefined data, exactly as `rawcall free(..)` is today``). Varargs are `...`
  (row ``check cffi U3/U4 ACCEPT: a call to a `...` extern with WORD arguments is accepted (the refusal row that stood here in U2 named this unit)``). Citations: row ``check cffi U1 INERT: a module carrying an extern declaration CHECKS (the five decl folds have their arm, and the declaration contributes no table row — no J15 in this unit)`` (an extern
  declaration checks and
  contributes no runtime row), fixture `tools/qbe/fixtures/ffiw-i32.mid:30`,
  `ffid-f64.mid:28`. **A symbol the RUNTIME already declares needs no declaration of your
  own** (S4c): `runtime.mid`'s 51 `extern` lines are part of the group, so a `.mid` may write
  `rawcall sqrt(81.0)` and it checks against the runtime's `extern sqrt(x : f64) -> f64;` —
  with its WIDTHS, which is what the gate row's `f64` argument proves (`xmod-rtext` prints
  909). A module that declares a symbol itself keeps its own declaration (J3: the
  declaration wins); the injection only fills in what the module does not say.
- A type is: `word`, `int` (the same class, two spellings — row ``B1 parse: `int` IS `word` — a binder, a parameter and the result all parse to TWord (one class, two spellings)``),
  `bool`, `val`, `float`, `*T` (any of those, or a struct name), a struct name, or an
  array `T[N]` / `T[N][M]` (leftmost group is the outer dimension, C's rule —
  `Parse.elm:3139-3145`, fixture `tools/qbe/fixtures/Whost.mid:38-41`).

### 1.4 Expressions

| spelling | meaning | citation |
|---|---|---|
| `*p` | deref, `*word` only, `:word` | `TestMain` row `parse U1: prefix deref *p (EDeref) and postfix binds tighter than * (*p->f is *(p->f))` |
| `p->f`, `p.f` | the SAME `EField` (Terra's alias), chains | `TestMain` row ``B2 parse: `.` IS `->` — `p.f` and `p->f` parse to the SAME AST (`EField`), and both chain (`s.inner.f`, `p->f.g`): Terra's alias, not a second form`` |
| `p[i]` | word/val/struct-scaled index | `TestMain` row `parse U1: postfix index read p[i] (EIndex) and a field-then-index chain a->tab[i]`, row ``A2 PIN index in `*word`: `p[i]` ≡ `wload(p, i)` — the index IS the word offset`` |
| `&x`, `&p->f` | address-of, prefix in operand position only | `TestMain` row ``B2 parse: `&place` is the PREFIX address-of (`EAddrOf`) and never eats the infix `&` — `x & &y` is bitand-by-address-of`` |
| `[T](e)` | cast, an ATOM (the bracket disambiguates) | `TestMain` row ``B1 parse: `[T](e)` casts — [bool] of a word, [word] of a bool, [*S] of a word, [val], [int]``, row ``B1 parse: a cast COMPOSES as an atom — [word](a) + 1 is a sum, and p[[word](a)] is an index (the bracket in atom position is a cast, never the postfix [i])`` |
| `(T)e` | the C cast spelling — the SAME tree `[T](e)` builds (one `castTargetType` grammar) | `TestMain` row ``S3 bare cast: `(word)x` `(int)x` `(float)x` `(val)x` `(bool)x` `(*word)p` are the SAME trees `[T](e)` builds — the target grammar is `castTargetType` in both spellings`` |
| `-x` | unary minus, `ENeg` — postfix binds tighter than the `-` | `TestMain` row ``S4 unary minus: `-x` IS `ENeg (EVar "x")`, and postfix binds TIGHTER (C's rule): `-x->f` is `-(x->f)`, `-a * b` is `(-a) * b` `` |
| `-x` on a FLOAT | a SIGN FLIP: `x f* -1.0`, not `0.0 f- x` — exact for `±0`/`±inf`/`NaN` (the sign bit flips and nothing else), the SAME arithmetic F5's literal arm uses, so `1.0 f/ (-x)` with x = +0.0 prints `-Infinity` exactly as `1.0 f/ -0.0` does. Integer `-n` keeps `0 - n` (integers have no `-0`) | `TestMain` rows `FNEG (a)` (the `mul d` against the `-1.0` data item, old spelling gone), `(c)` (identity with `x f* -1.0`), `(d)` (integer control), `(e)` (double flip), and fixture `tools/qbe/fixtures/user-mid-floatneg.mid`, whose printed `-Infinity` is the behavioural proof on the word arm |
| `Mod.f(x)` — a CALL to a `-> float` defun, in a float position | a FLOAT word, wherever a float is expected: `-(Mod.f(x))` is the same sign flip `x f* -1.0` (NOT the integer `0 - n`, which died loudly), a call passes as a `float` argument in a `d` register, and `mkflt(Mod.f(x))` stores it 8 bytes (`stored`). The classification reads the module's `-> float` set — one rule mirrored from the QBE side's `Mid.Rt.floatRetTable`, keyed by the dotted `Mod.f` spelling `Parse` builds — so a `-> word` defun call still classifies as a word | `TestMain` rows `FCALL (a)` (the `mul d` against the `-1.0` item, call is `=d call`, no `sub`), `(b)` (`Mod.f(x) f* -1.0`, the hand-written twin), `(c)` (`mkflt` stores `stored`), `(d)` (float ARGUMENT seat), `(e)` (the `-> word` control), and fixture `tools/qbe/fixtures/user-mid-floatcall.{mid,elm}` + golden `-Infinity` (word arm only) |
| `sizeof(S)`, `sizeof(word[5])` | compile-time word constant | `TestMain` row ``B1 parse: `sizeof(R)` is a STRUCT target and `sizeof(*word)` a TYPE target (the two spellings Q9 names)`` |
| `'c'` | a word byte literal | `TestMain` row ``B1 parse: `'c'` is a WORD byte literal with the string escape table plus \' — and `'ab'`/an unknown escape are loud rejects`` |
| `"..."` | ASCII string, escapes `\n \t \r \0 \" \\` | `Parse.elm:1300` |
| `true` / `false` | bool literals | `TestMain` row `parse: true/false are BOOL literals (B1: EBool, no longer the mkbool(1)/mkbool(0) sugar tree) and mknil is the bare nil literal` |
| `E.c`, `Owner.E.c` | an ENUM CONSTANT: the entry's word, read from the enum table — a local `enum E { c = k; .. }` or an exported one (`export type Owner.E`), in the SAME `EField` shape a field read has (the tables decide; a binder named `E` shadows it) | `TestMain` row `check A1: an enum declaration builds its table (no use site yet)` (the declaration half) and gate rows `enumconst` (1801 = `big * 2 + value`), `xmod-enum` (453, the imported three-segment spelling passed as an argument), `enum-noconst` (the refusal: `enum 'RootKind' has no constant 'pt'`) |
| `mknil` | the nil value literal (no parentheses) | row `parse: true/false are BOOL literals (B1: EBool, no longer the mkbool(1)/mkbool(0) sugar tree) and mknil is the bare nil literal`, `Parse.elm:86-96` |
| `-2`, `-2.5` | ONE negative literal node, not `0 - 2` | `TestMain` row `parse: -2 is ONE negative literal (the Rt.close wall -- not 0 - 2, whose tree is a RawBin RSub)`, row `parse: -2.5 is one negative float literal (same rule, the float form)` |
| `if (c) { .. } else { .. }` | an ATOM in expression position (else required) | `Parse.elm:55-61` |
| `withroots [a, b] { .. }` | root these `val`s across the block | `TestMain` row `parse: withroots [ids] { block } end-to-end (the T2 deferral completed)`, row `check: J10 accept — withroots [x] where x is a :val parameter` |
| `?:` | the value join — and it TERMINATES a `-> word` defun (`return c ? a : b;`) | `TestMain` row `parse: ?: binds LOOSER than || ((a || b) ? c : d) and TIGHTER than a call argument's comma (f(x ? y : z, w) is TWO args)`, row ``WORDTAIL (b) the `?:` TERMINATOR on `-> word` — `return hit == 1 ? 11 : 22;` — EMITS on both arms: it is the same two-ret join spelled as the value form, so it needs no second mechanism`` |

`sizeof` is the only compile-time operator and it returns a **word**: `word`, `int`, `*T`
are 1, `val` is 5 on the val arm and 1 on the word arm (do not write code that depends
on which), a struct is its declared size in words.

### 1.5 Calls — three forms, and the name shape decides

| spelling | target | GC meaning | citation |
|---|---|---|---|
| `call Rt.cons(a, b)` | a mid-c defun key (`Rt.*` or `Mod.*`) | **may allocate**: a safepoint | `TestMain` row `parse: call with the full dotted Rt key` |
| `rawcall getpid()` | a C symbol, no dots | **cannot allocate**: not a safepoint | `TestMain` row `parse: rawcall with 6 word args (the measured mmap site)`, row `check: J3 accept — a tabled rawcall with word args (write/3)` |
| `aggcall val f(x)` | a computed code pointer, sret-shaped | (0 uses today; shape pinned) | `TestMain` row `parse: aggcall ret/val, fn a primary expression (the computed code-pointer shape)` |

`rawcall` symbols are the ones in the fixed `rawcallArity` table, plus anything you
`extern`-declare, plus (S4c) anything the RUNTIME declares `extern` — its declarations join
every user module of the group, so it is the C surface you do not restate. The arity is
checked (J3), and a DECLARED symbol is checked against the declaration's widths; an
undeclared one takes the all-word `rawcallArity` shape (`Check.elm:5262-5278`). `call` keys are checked against the defun table UNION the typed
extern table, arity and parameter classes (J2, `Check.elm:5156-5166`).

**The keyword is optional: a bare call, by name shape.** `Mod.name(args)` means
`call Mod.name(args)` (a Mid defun that may collect) and `name(args)` means
`rawcall name(args)` (a C symbol that cannot). The
discriminator is total — a Mid key is module-dotted, a C symbol is plain, and the two
tables cannot overlap (J15 refuses an `extern` declaration for a symbol that is
also a `rawcallArity` row — two tables for one symbol, `TestMain` row `check cffi U2 J15 R-08: a symbol that is ALSO a rawcallArity row is refused — two tables for one symbol is the skew this repo keeps paying for`).
`TestMain` rows: ``S2 bare call: `getpid()` IS `EBareCall "getpid" []` — a PLAIN head is the C symbol, exactly what `rawcall getpid()` names``
and ``S2 bare call: `Rt.f(1)` IS `ECall "Rt.f" [EInt 1]` — an UPPERCASE-headed dotted head is the Mid key, exactly what `call Rt.f(1)` names``,
with the emit pinned identical either way (``S2 .ssa IDENTITY (module key): `Bare.f(a)` emits the SAME text as `call Bare.f(a)` — the ECall path is the same node it always was``).

Two rules a C-prior will hit, both loud. A bare head that names a **local binder** is a
reject (``S2 bare call SHADOW reject: a bare head naming a LOCAL BINDER is loud — the surface does not say which table it means, so it must not silently pick one``) —
the surface never silently means "the extern, not the local". And a bare symbol that is
undeclared and untabled keeps J3's table, exactly as `rawcall` does
(``S2 bare call keeps J3's table: an UNDECLARED, untabled bare symbol is the same loud reject `rawcall` gives (the bare form bypasses no rule)``).

The other two C spellings are additive too: `(T)e` casts
(``S3 bare cast: the paren and bracket spellings parse to the SAME tree, so the two spellings cannot drift``)
and unary minus `-x`
(``S4 .ssa IDENTITY (word): `-b` emits the SAME text as `0 - b` — ENeg is the sub-with-zero of the operand's class, not a parallel lowering``).
`[T](e)` and `0 - x` keep working, and `(T)e` cannot re-read a grouped variable — `(word) + 1`
is still the variable `word` plus one
(``S3 GROUPING IS PRESERVED: `(word) + 1` is still the grouped VARIABLE `word` plus one (binders may be named `word`) — the atom-start gate is what tells the two apart``).

### 1.6 The by-name driver's entry class — `val -> val`, or it is refused

A native binary built through `tools/qbe/qbe-mk.sh` takes its **entry name on the
command line** (`./prog Mod.f 4`). That driver (`Rt.main`) looks the name up in the
`qbe_meta` table and dispatches by the entry's ABI **class** in the row. Class 0 is the
driver's own class — a **value-ABI** (`val` parameters, `val` result) defun, called
through `rt_callN`, which passes the caller's argument **Values** in `l` registers and
reads a `:val` result; that is what an Osier `main` is, and class 0 is *exactly* that —
a word-ABI signature is class 2 or class 3, never 0. Class 2 is the **word ABI**
(every parameter *one* raw word, the result one raw word), supported on the word arm —
see below; class 3 is a **word result beside a struct-VALUE parameter**, which no
by-name route can build, and is refused (below); class 1 is a `d` register somewhere,
and is refused.

An entry whose *signature* uses a `d` register — a `float` parameter (the DPARAM class)
or a `float` result — is a different ABI, and calling it that way is a **silent
miscompile**, not an error. Measured on the pre-fix tree (base `981def5`, real driver
path): `UserMidFlt.half 4` printed `0` where `2` was meant, `UserMidDparam.add 1.0 2`
printed `0` where `3` was meant, and `UserMidDparam.lt 1.0` **segfaulted** (rc=139).
The meta row now carries the entry's ABI class in the 4-byte pad it always had
(offset 20 — the stride is still 24 bytes, so `Rt.metaGo`'s `base + i * 24` and every
offset above it are untouched), the emitter writes it from the *signature it emits*
(`Lower.entryAbiClass` reads the same `paramWidths` and return class the prologue and
every call site read, so the row cannot disagree with the `function` line), and the
driver refuses before any dispatch, naming the entry and the cause:

```
qbe-rt: entry 'UserMidFlt.half' takes or returns a float (d register) - the by-name driver passes l registers only
```

exit 2, no binary output. **The way out is to call the defun from `.mid` code** (a
direct `call Mod.half(n)` is correct — that is what DPARAM fixed), or to export it and
call it through a `val` wrapper.

The third class is the **word ABI** (F9): a `defun f(.. : word) -> word` whose every
parameter is *one* raw word and whose result is one machine word. The row says `2`,
derived from `rawAbi` — the same `Mid.Rt.abiTable` membership the emitted `function`
line comes from — with a width-one parameter list and a word result class. Two
exclusions keep it honest: a `d` result is class 1, and a **width>1 parameter — a
STRUCT VALUE — beside a word result is class 3**, refused by name rather than
misdispatched (below). On the **word arm** the driver untags each argument with
the arm's own `payload(v, 0)`, dispatches through the generated `rt_callw0..16` family
(raw `l` arguments passed through untouched, the raw result handed back through a
caller cell — a Mid `aggcall val` yields an aggregate *address*, not a word) and boxes
the result with `mknum` into the slot the print path already reads. Measured through
the real driver: `UserMidElseif.chain 3` -> `40` (was `5`), `chain 0` -> `10` (was
`[]`), `onesided 1` -> `22` (was rc=139), `UserMidWordEntry.zero` -> `7`, `add2 5 7` ->
`12`, `neg 5` -> `-5`, `neg -5` -> `5`, and `big` (2^61, outside the i61 fixnum range)
-> `2305843009213693952` — `mknum` takes its box arm rather than truncating, and that
box is the documented bound of a word-ABI entry's result.

Two arms do **not** support class 2 and say so by name rather than misdispatching. The
**value arm** (its test is `class >= 2`, so class 3 is refused there too):

```
qbe-rt: entry 'UserMidWordEntry.neg' has a raw-word signature - the by-name driver passes Values (word arm: supported); export a val wrapper
```

(exit 2; F1's `d` refuse above is unchanged beside it), and a **4-byte value word**
(`a word-ABI entry is not dispatchable at a 4-byte value word`) — that path is not
ported, so it refuses instead of reading a 4-byte word through an 8-byte load.

**Class 3** is refused by name on **both** arms, because the by-name driver cannot
build its argument on either: the callee reads a block *address* for the struct
parameter, while the driver holds only parsed argument words (`rt_callwN` would pass a
word where the address belongs) or Values (`rt_callN` a Value where the word belongs).
Before the fix round the row said `0` — the value ladder — and the call was a silent
miscompile: **measured** on `c789891`, `UserMidWordStruct.take 5` (a `defun
take(p : Pair) -> word`) **SIGSEGVed**, rc=139. On the word arm:

```
qbe-rt: entry 'UserMidWordStruct.take' takes a struct or value parameter with a word result - the by-name driver cannot pass it (word arm: supported for all-word signatures); export a val wrapper
```

exit 2, and nothing is dispatched. A `val` **parameter** beside a word result is *not*
this class and needs no refuse: a `val` keeps the value ABI (`wordAbiSig`), so the
value boundary tags the returned word (`return 7` stores `56`) and the driver's `:val`
read is right — measured with `valw` as the entry, `UserMidWordStruct.valw 5` -> `7`,
exit 0. Such a body cannot
read a raw word of its `val` parameter, though: the lowering refuses it loudly
(`qbe: raw WORD node in a value position — word producers …`), so the shape is admitted
only where the result is a value-boundary word.

**The shift family, as built** (W8; the lift that made this section's old "Mid's
`word` shift is 32-bit" clause false). `<<`/`>>`/`>>>` are WORD ops: the lowering
emits them at QBE's `l` class (and the wasm arm as `i64.shl`/`i64.shr_s`/
`i64.shr_u`), so the OPERAND is the whole 64-bit word and the COUNT is the
hardware's — taken modulo 64, not modulo 32. Inside that class `>>` is the
ARITHMETIC shift (sign-filling, `sar`) and `>>>` the ZERO-FILL one (`shr`); that
distinction is what `sh64sign` pins in one number. The bitwise
`and`/`or`/`xor`/`not` prims (`Rt.bitwise-*`) stay at 32 bits: the `w` class
truncates the operand to i32 and sign-extends the result back — the JS/Elm
contract, not the machine's. The `Bitwise` SHIFT prims are that same contract
at a different spelling: `Rt.bitwise-shift-*` sit on the 64-bit family above,
so they narrow explicitly — the operand through `Rt.toI32`, the count `& 31`,
and the result back with `<< 32 >> 32` (sign) or `<< 32 >>> 32` (zero-fill) —
because `&` is itself `w`-class and cannot zero-extend a word for a `>>>`.
Reading a word's HIGH half is therefore
still a 64-bit COMPARE against `2^32`, and not a `>>> 32`: the compare does not
depend on the shift family's width (the shift spelling was the one that read the
ARITY back while the family was 32-bit). One `w` shift does survive on purpose:
the emitter's own HEADER-KIND read spells `%t =w shr %t7, heapKindShift` beside
`%t =w and %t, heapKindMask` (`Lower.elm`'s `wordKindCode`) because that shift
reads a FIELD of the header's low word, not the program's `>>` — so a `=w shr`
in an emit is not by itself evidence that the family is still 32-bit
(`TestMain`'s VR3b3 AREA C pin asserts exactly that spelling and is correct).

Citations: `TestMain` rows ``F1 (a) THE META ROW CARRIES THE ENTRY'S ABI CLASS…``,
``F1 (b) THE DRIVER REFUSES A `d`-CLASS ENTRY BY NAME…`` (the class test is the
64-bit compare against `2^32` above), ``F1 (c) THE CLASS
CANNOT DRIFT FROM THE SIGNATURE…``; F9's ``F9 (a) THE META ROW'S CLASS IS 2 FOR A
WORD-ABI ENTRY…``, ``F9 (b) THE WORD ARM DISPATCHES A CLASS-2 ENTRY THROUGH
`rt_callwN`…``, ``F9 (c) THE CLASS CANNOT DRIFT FROM THE SIGNATURE…``, ``F9 (d) THE
VALUE ARM REFUSES A CLASS-2 ENTRY BY NAME…``, ``F9 (e) AT A 4-BYTE VALUE WORD THE
CLASS-2 PATH DIES BY NAME…``, and the fix round's ``F9 (f) A STRUCT-VALUE PARAMETER
BESIDE A WORD RESULT IS CLASS 3…`` and ``F9 (g) A `val` PARAMETER BESIDE A WORD RESULT
STAYS CLASS 0…``. *(Row status — §8: `F1 (b)`, `F9 (b)` and `F9 (e)` resolve; `F1 (a)`/`(c)`
and `F9 (a)`/`(c)`/`(d)`/`(f)`/`(g)` were cut in VAL-REMOVAL 0.2 with the val-arm rows, so the
surviving pins for the class test, the word-arm dispatch and the 4-byte die are those three
plus the `qbe-check` rows next.)* `qbe-check.sh` rows `err-f1-flt`, `err-f1-dparam`,
`err-f1-add` (golden + exit 2), `f1-wordentry-notrefused` (the narrowness row — registered,
but one of the 7 the rows file could not carry, so it runs only under `qbe-check-legacy.sh`),
the F9 by-name rows
`user-mid-wordentry` (the value-ABI control), `f9-word-ar0`, `f9-word-ar2`,
`f9-word-ar1-neg`, `f9-word-negarg`, `f9-word-big`, `f9-word-elseif-chain`,
`f9-word-elseif-onesided`, and the fix round's `user-mid-wordstruct` (control),
`f9-word-structparam` (class 3, rc=2) and `f9-word-valparam` (class 0, prints 7 with `valw`
as the entry). The two `err-f9-val-*` rows this list used to name were the VAL arm's class-3
refuses and went with the arm (VAL-REMOVAL 0.2 — §8). The **4-byte** class-2 die (`rc=1`, measured by hand) has no by-name row
on purpose: the 4-byte reservation before it is address-space luck on this host
(29/30 runs reached the die, the rest died in `gcInit` on an identical `.ssa`), so the
refuse is pinned by the emit text — `TestMain` row ``F9 (e)…`` — rather than by a flaky
row.

---

## 2. The delta list — every place mid-c is not C, and why

Each line is the *reason*, because the reason is what tells you which mistakes are loud
and which are the kind that corrupts the heap.

| # | mid-c | C | WHY |
|---|---|---|---|
| 1 | `val` / `word` / `float` / `bool` are **classes with no implicit conversion** | one integer type, implicit promotion | The GC is *precise and moving*. It can only move what it can see, so "this word is a reference" must be a compile-time fact — `val` is a root, `word` is not. A `val` is boxed (a tagged value); `word` is a raw 64-bit int-or-pointer. `payload(v, 0)` unboxes, `mknum(w)` boxes. Nothing converts silently; a class confusion is a loud checker reject. |
| 2 | float ops are `f+ f- f* f/ f< f<= f> f>= f== f!=` | `+ - * / < <= > >= == !=` | There is no overloading, so the operator *is* the class: `a f+ b` says "these are floats" at the site, and `a + b` on floats is a loud reject. The message says `operator '+' needs word operands, got float`, carries a `payload`/`[word]` hint, and **names `f+`** — the spelling to write instead (`TestMain` row ``S5 teaching reject (float at a word operator): the message NAMES `f+` and the class — the cold-start cost of the no-overloading rule is one reject-to-green, and only if the reject teaches``). |
| 3 | `&& \|\|` are `val,val -> val` only | any scalar | They short-circuit through the boxed boolean representation, which is a `val`. A word condition is written inline (`if (a < b)`) or nested as word `if`s. 161 sites in the runtime do exactly that. |
| 4 | boxing is **visible**: `mknum` / `payload` / `mkstr` / `mkbool` / `mkflt` / `mkvec` / `mkval` | no boxing | An allocation you can see is an allocation you can count (and root). The perf arc's wins were literally "kill one boxed call". |
| 5 | a call's GC meaning is read off the **name shape**: dotted = a Mid defun (may collect), plain = a C symbol (cannot) | every call is opaque | Safepoint placement. `call` is a safepoint; `rawcall` is not. If you get this backwards, a live `val` is not in a frame slot at the safepoint and the collector moves it out from under you — a *silent* wrong answer, the expensive class. |
| 6 | `withroots [a, b] { .. }` | nothing (or a conservative scan) | A `val` held only in a `word` or a raw buffer is invisible to the collector. `withroots` is a checked `HandleScope`: the listed `val`s are roots for the block's extent (J10: each id must be an in-scope `:val` binder). 11 blocks in the runtime; use it around any raw storage that survives a `call`. |
| 7 | the `export` block, written in Osier type syntax at the module boundary | a header file | It is the *only* thing Osier can see of your module: a defun not exported is module-private, and an Osier `import` resolves only against the block. One line per exported defun. The grammar takes both the opaque class atoms (`val`, `word`, `float` — what the fixtures spell) and the Osier-style constructors and quantifiers (`Val Int`, `Word`, `Ref s`, `forall s. …`, `TestMain` row ``M2 export type: quantifiers, a `Ref s` application, and a polymorphic arrow argument all parse (the forward-compat grammar — no grammar change needed later)``); the projection to a mid-c class is `Check.elm:5222-5256`, and an unprojectable type reads as `:val`. |
| 8 | `defun` / `module` / `@flag` | `int f(..) { }` | `defun` takes a dotted key (a C identifier cannot contain `.`), and `module` names the namespace. `@flag`/`@!flag` are **checked** `#ifdef`s: two defuns with the same key and complementary guards, one active per flag set (J8), and every build arm is tested. |
| 9 | no `++` / `--` | `i++`, `--i` | Not a design stance, just absent: write `i = i + 1;`. `--x` is a loud reject that says so. (Removing the *spelling* costs nothing; the semantics it hides — an extra load/store and a result value — are worth seeing.) |
| 10 | **J12: no pointer arithmetic** | `p + 1`, `p[i]` scaling | Address math must happen on a `word` binder, so no context-dependent scaling exists anywhere. See §2.1 for the exact rule. |
| 11 | `val` is not let-bindable as a `float` | `double x = ...` | A float word is not a nameable value in the lowering: `float x = ..;` is a J1 reject ("recompute the float expression at each use, or bind it boxed with `mkflt`"). A float **parameter** IS fine on the WORD ABI — it is a `d` register beside the `l` ones (DPARAM, §1.3) — but a `val` anywhere in the signature keeps the value ABI, whose slots have no `d` class, so that shape is still a J11 reject. |
| 12 | spaces, never tabs | tabs are fine | The whitespace set is space, `\n`, `\r`; a tab is a loud parse reject. |
| 13 | a `val` **condition** must be a KNOWN BOOL | `if (x)` on any scalar | The two arms disagree about a non-boolean: the word arm tests `tag == tagTrue` (a non-boolean is falsy) and the val arm jumps on `isBool && payload == 0` (truthy), so the same source branches differently per arm — silently. The checker therefore admits only a `mkbool(..)`, a join whose branches are all known, a `&&`/`||` whose both operands are known, a `val` binder whose every declaration is known (including BOTH arms of every statement-`if` in a value block, each by its terminator spine), or a `bool` origin (a `bool` binder/parameter and the bool shapes the lowering boxes: `true`/`false`, `[val](b)`, `[bool](w)`), and rejects the rest (`BAD CONDITION`, naming the binder). §1.2 states the rule; `TestMain` rows `BOOLCOND (a)`…`(aj)` pin it — `(n)`/`(o)`/`(p)`/`(q)` are the nested-statement-arm rejects and `(y)`…`(ad)` the FALLING-arm (terminator-spine) twins of them, `(r)`/`(ae)`/`(af)`/`(ag)` the parameter cases (`val` shadowed, `bool` demoted in the body / in an arm / in a loop body), `(s)`/`(t)`/`(u)`/`(v)`/`(w)`/`(x)`/`(ah)`/`(ai)`/`(aj)` the bool origins. The runtime's own 21 `if (<val binder>)` sites are exempt (the rule is the user-module path's). There is no cast from a `val` to anything branchable: `[bool]` takes a WORD or a bool, and `[val](b)` only BOXES a bool. The SCOPE half of the same arm-dependence — a name re-declared inside an arm leaking to the sibling arm and to the continuation — is §1.2's **Scope is the BLOCK's** rule, fixed in the LOWERER and pinned by `TestMain` rows `ARMBIND (a)`…`(f)` on both arms (the checker was already block-scoped, so no check changed). |
| 14 | a type crosses a MODULE through `export type <Mod>.<Name>`, spelled `Mod.Name` at the importer and with NO import line | `#include "x.h"`, one header per module | The group is the compilation unit (`plan.md` §2.5), so a header file would be a second copy of a declaration — the thing that skews. The export line carries a NAME, and the resolver INJECTS the exporter's own declaration into each importer, so the checker, the lowerer and the rooting tables all re-derive one layout from one input. Nominal identity is (header name, bare name): two `struct S` in two modules are two types (§2.2). |

### 2.1 The J12 pointer rule, exactly as the checker states it

From `osier-compiler/src/Mid/RtLang/Check.elm:217-232` (the J-rule summary) and `:5926-5933`
(the firewall's own doc comment), quoted:

> **J12** — POINTER COERCIONS, the one-way matrix (round-1 §2, the design's
> load-bearing part). `word -> *T` (any T) is legal at a
> typed binder — the view-cast, the direction the source spells. `*T -> word` is legal
> wherever a word is expected (a pointer IS a word: binders, returns, rawcall/word
> builtin slots, comparisons). `*S -> *word` is legal (the universal raw view — the
> mark-stack/freelist overlap sites). EVERYTHING
> ELSE — `*S1 -> *S2` (cross-struct), `*word -> *S`, `*val -> *S` — is a REJECT: go
> through a `word` binder, one named line. The only unchecked direction is `word -> *T`,
> which is exactly the source-spelled one. The FIREWALL sits on top: a pointer operand in
> ARITHMETIC (`p + 1`, `p - 1`, `p & 3` — any `EWordBin`) is a J12 REJECT even though
> `*T -> word` otherwise holds, because byte/word address math must happen on a `word`
> binder (bind `word w = p;` first) — no context-dependent scaling exists anywhere;
> struct-scaled math happens only through `p[i]`. Pointer COMPARISON (`p == 0`, `p != 0`,
> `p < q`) is legal — it is address comparison, no scaling.

Rows: `TestMain` row `check A1 reject: *S pointer arithmetic (p + 1 — the off-by-one firewall) is a J12 reject` (the arithmetic firewall), rows `check A1 reject: cross-struct cast *A -> *B is a J12 reject (go through a word binder)`, `check A1 reject: *word -> *S is a J12 reject (go through a word binder)` and `check A1 reject: *val -> *S is a J12 reject (go through a word binder)` (the three
reject directions).

So the C idiom `p + 1` becomes:

```
word w = [word](p);      // *T -> word, legal
word w2 = w + 8;         // word math
*St q = [*St](w2);       // word -> *T, the source-spelled view
```

or, for a real array, `p[i]`.

### 2.2 Cross-module types — `export type Mod.Name`, as built

A `.mid` is not a compilation unit on its own. The modules a program compiles together are
ONE group, and a struct or enum declared in one of them crosses into the others only through
an `export type` line. This is the answer to C's header file that keeps the one-table
property, and it is what the fixtures `tools/qbe/fixtures/xmod-*` pin.

**The grammar, in two files.** The exporter keeps the declaration bare and *claims* it
(`tools/qbe/fixtures/xmod-shapes.mid`):

```
module Shapes
export type Shapes.Pt
export Shapes.mk : word -> word -> word
struct Pt { x : word; y : word; }
```

and the importer spells it dotted and imports nothing (`tools/qbe/fixtures/xmod-use.mid`):

```
module Use
export Use.go : val -> val
defun Use.go(dummy : val) -> val {
  *Shapes.Pt p = [*Shapes.Pt](call Shapes.mk(3, 4));
  return mknum((p->x * 10) + p->y);
}
```

`exportLine`/`exportLineAt` (`Parse.elm:2600-2638`) read a NON-COMMITTED `type` peek after
`export`; `exportTypeName` (`:2640-2660`) reads the name with the KEY token reader and
refuses a bare one by name (`an exported type is declared by its module: write
<Mod>.<Name>`, MEASURED). The names ride `Module.typeExports` (`Ast.elm:486-494`; the
parser fills it at `Parse.elm:1924` and leaves `typeModules` for the resolver, `:1925`);
`Mod.Name` is one token because `.` is a token character (`Parse.elm:4746`). There is no
`import` in the language: a `.mid` writing one is a `SYNTAX PROBLEM` (MEASURED), and the
GROUP is the Osier driver's `import X` lines resolved to `<dir>/X.mid` plus the `.mid`
paths a command line names (`run.js:403-446`), with the header-must-match-the-import rule
enforced there (MEASURED). A dotted DECLARATION name is the `NS` reject — a struct is
declared bare and qualified by its module header.

**Nominal identity is (the exporter's header name, the bare declaration name).** Two
modules each declaring `struct Link` are TWO types that share a spelling. The imported one
is `LinkBase.Link`; a bare `*Link` elsewhere is a different type; and a call across them is
refused NOMINALLY by the checker's own argument predicate — `argOk`'s `expected == actual`
(`Check.elm:7466-7472`) — as `call 'LinkBase.first' argument 1 needs *LinkBase.Link, got
*Link` (gate row `xmod-mismatch`). The row that pins the SILENT direction is `xmod-shadow`
→ 12: a bare-name injection would print 4 and nothing would complain.

**The declaration is INJECTED, so the layout is DERIVED — never carried.**
`resolveTypeImports` (`QbeModule.elm:562-597`) runs inside `loadUserMids` (`:499`) BEFORE
any module is checked or lowered: it validates the group, then `augmentModule`
(`QbeModule.elm:972-986`) sets each module's `decls := own ++ every OTHER module's exported
declaration`, renamed `<Owner>.<Bare>` with every field type re-qualified into the
EXPORTER's namespace (`renameDecl`, `:1018`). The importer therefore never holds a copy of
the exporter's LAYOUT: it holds the exporter's DECLARATION, and every consumer — the
checker's struct table, `fieldOffset`/`sizeofStruct`, `abiTable`, and the four QBE rooting
tables — re-derives the same numbers from the same input with the same pure functions in
one process. The proofs are behavioural: `xmod-use` prints 34 through the exporter's
offsets (0 and 8), and `xmod-valslocal` prints 1 only because the rooting tables read the
EFFECTIVE decls (it is run at the default heap and again at `QBE_HEAP_MB=16`).

**The five judgments, in order, each fail-closed and rendered in the file that owns the
fix.** `typeImportError` (`QbeModule.elm:1135-1146`) renders them in the lane's own shape,
naming the exporter's `.mid`:

| # | judgment | message |
|---|---|---|
| 1 | a DECLARATION name may not be dotted (`:603-635`) | `declaration name 'Foo.S' is dotted` (row `xmod-dotted`) |
| 2 | an `export type M.N` must name THIS module and a declaration of THIS file (`:655-695`) | `exported type 'Bm.S' names module 'Bm', but this module is 'Am'` / `exported type 'Am.S' names no struct or enum declared in module Am` (MEASURED by hand — no gate row) |
| 3 | one name, one exporter (`:728-743`) | `type 'Dup.S' is exported by two modules` (row `xmod-dup`) |
| 4 | the EXPORT CLOSURE: every type an exported struct names — by pointer OR by value, at any depth — must be exported by ITS OWNER (`:749-815`) | `type 'Unex.Outer' names 'Unex.Secret', which module Unex does not export` (row `xmod-unexp`); `… names 'X.Y', and no module 'X' is in this compile` |
| 5 | an exported SIGNATURE may only spell a type the module EXPORTS (`:864-915`) | ``key 'Privsig.get' is exported with `*Privsig.Secret`, but module Privsig does not export that type`` (row `xmod-privsig`) |

A type name that resolves to nothing has THREE causes and the J11 message splits them
(`Check.elm:3297-3330`): no such module (`… and no module 'X' is in this compile`), a
module that keeps it private (`… which module X does not export`, row `xmod-private`), or
a bare name not declared here (`… names no declared struct`). The split exists because
`groupTypeModules` (`QbeModule.elm:994-1012`) records every module of the group, including
one that exports nothing (an empty list) — so "private" is distinguishable from "absent".

**Recursion across modules.** The pass is HEADER-FIRST (every module of the group is parsed
before any is checked), so no module has to come first and a module-graph CYCLE resolves:
`xmod-mutual`'s `struct A { b : *Mb.B; }` beside `struct B { a : *Ma.A; }` walks the ring and
prints 7. A cycle BY VALUE is refused by the same `seen` walk a single file's is
(`structSizeOf`, `Check.elm:2201-2218`) over the effective decls — `struct 'A' contains
itself BY VALUE (A -> CycB.B -> A)` (row `xmod-mutual-byvalue`). One rule, one level up: a
recursive struct recurses through a pointer.

**In an export SIGNATURE a struct is `*Mod.S`** (`Ast.elm:381-390` and `OPtr String` at
`:406`): a struct RESULT and a struct PARAMETER are not in the ABI, and the pointer is what
the word ABI already carries. The exporter's own defun spells its struct BARE (`*Pt`), and
the export's qualified name is DE-QUALIFIED before the two are compared
(`dequalifyPtr`, `Check.elm:1092-1106`), so `export Geo.getx : *Geo.Pt -> word` agrees with
`defun Geo.getx(p : *Pt)`. To the Osier side an `OPtr` is the opaque `Word` (`otyToElm`);
at a call it is `TPtr (PStruct "Geo.Pt")` (`project`'s `OPtr` arm, `Check.elm:6834-6836`) and the
comparison is the same nominal one — which is what makes `xmod-pass` (`*Geo.Pt` in the
signature) print 3 and a mistyped namespace a `TYPE MISMATCH`.

**The runtime is a member of the group too** (S2). `loadUserMids` prepends the runtime to
the resolver's input as an ordinary parsed module named `Rt` (`QbeModule.elm:499-516`,
`runtimeTypeModule`) and strips it from the head again before the user lane checks anything —
it is checked on its own lane, where its `if (<val binder>)` conditions are legal. So
`runtime.mid`'s header claims types the way a user module does, and today it claims exactly
one: `export type Rt.Region` (`runtime.mid:53-68`). A user `.mid` may therefore spell
`*Rt.Region` in any type position, and the value proves the source of the layout: gate row
`xmod-rt` prints 741 = `magic * 100 + cursor` read through the RUNTIME's field order, at
both word widths (`xmod-rt-w32`), while `xmod-rtpriv` pins the boundary's other half — a
runtime declaration that is not exported refuses `which module Rt does not export`, not the
`no module 'Rt' is in this compile` a pre-S2 compile produced. ONE struct is exported on
purpose: an `export type` line is a promise about a LAYOUT, so the set stays the smallest a
program has reason to walk, and adding another is a product decision per struct.

**What `export type` does NOT do** (each is a planned or absent feature, not a bug):

- **No by-value struct in an export signature**, and **no type synonym** (mid-c has none at
  all). Two entries that stood here are now features: an enum constant is an expression
  (§1.4 — `E.c`, and the imported `Owner.E.c`, both reading the injected declaration's
  table), and a `.mid` no longer re-declares the C symbols the runtime already declares
  (§1.3/§1.5 — the group's extern table).
- **Nothing is cached or separately compiled.** The group is compiled as one program; the
  declaration import moves no byte of any emit.

---

## 3. The three contracts (and the fourth that is designed, not enforced)

A type check cannot carry these. They are `plan.md` §2.5's interface contracts, and they
are what makes handing an Osier value to a `.mid` module sound.

**1. ROOTING.** A `val` argument is a GC reference. It must survive the callee's
allocations, and it must not be stashed where the collector cannot see it. The mid-c frame
machinery roots what is in a `val` binder or a `withroots` list; a `val` copied into a
`word` or a `rawcall`-allocated buffer is **not** rooted and may move. If you keep one
across an allocating `call`, root it.

**A FRAME-FREE DEFUN MAY NOT HOLD A REFERENCE ACROSS AN ALLOCATION.** A defun whose
signature is all-word (`-> word`, `-> *T`, word parameters only) takes the frame-free
`PAlloc` shape: its frame is a plain scratch block the collector never scans. That is
sound only while nothing is live across a safepoint, so a local that is read AFTER an
allocating `call` is a copy nothing updates when the collector moves the referent — a
stale pointer, and only when a collection happens to run. The compiler now refuses it by
name: ``frame-free (PAlloc) defun 'M.f' holds a live reference across an allocating call —
slot 2 live at body:5``, with the hint that a frame-free defun cannot hold a reference
across an allocation and you should move the reference into a rooted (`val`-ABI) defun or
re-read it after the call. Reading the local BEFORE the allocation, or not allocating at
all, still compiles — the check is the live set at the safepoint, not "this defun
allocates". Fixture `tools/qbe/fixtures/user-mid-rootref.mid` (refusal row `pallocroot`),
`TestMain` rows `PALLOC (a)`–`PALLOC (e)` *(all five cut in VAL-REMOVAL 0.2 — §8; the live
neighbours are `PALLOC (d)` and `PALLOC (iii)`)*.

**`allocraw(n)` IS AN ALLOCATION.** The one spelling that reaches the compiler's raw
allocation node lowers to a `call` to the runtime's allocation seat
(`q_Rt_x2eallocRaw`), so it is a safepoint exactly like any other `call` — a frame-free
defun holding a reference across it is refused by the rule above, naming the seat call's
site. There is no separate "raw allocation" exemption to remember: if the local is read
after `allocraw`, root it or read it first. Fixture
`tools/qbe/fixtures/user-mid-seatroot.mid` (its gate row `pallocseat` pinned the VAL arm and
went with it; `TestMain`'s `PALLOC (f)`/`PALLOC (f2)` are gone too — §8. What remains is the
rule itself, unchanged: a frame-free defun reading across `allocraw` is the refuse above.

**A VALUE STAGED FOR A POINTER-READING CALLEE.** A callee that is called only directly,
has a `val` parameter and no self-tail does not copy its parameter into its own frame at
entry: it reads it through the caller's slot, lazily, across its own safepoints (VR1).
That is sound only while the CALLER's slot is rooted — and a frame-free caller's slot is
not scanned, so a `val` staged there and handed to such a callee is read after the
collector has moved the referent. The compiler refuses that shape by name, and the key is
the live-**IN** set at the call (the callee consumes the argument, so it is not live
*across* it — the across-check above cannot see this one). The remedy is a rooted caller:
move the call into a `val`-ABI defun, or pass a `word`. Fixture
`tools/qbe/fixtures/user-mid-ptrread.mid` (its row `pallocptrread` and `TestMain`'s
`PALLOC (g)`/`PALLOC (g2)` were VAL-arm rows and were cut — §8), and note the arm:
pointer-reading is the value arm's, so the
word arm (where a `val` parameter IS its word) is unchanged.

**A STRUCT PARAMETER'S ENTRY COPY IS ROOTED (mid-c G2 — the F2b refuse narrowed).** A
struct passed BY VALUE crosses as the address of the caller's storage, and the callee
copies it into an `alloc8` block at entry. That copy is (i) outside the frame's rooted slot
range and (ii) invisible to the liveness analysis (which resolves only `frame + k` slot
addresses) — and a struct parameter is admissible only in an all-word signature (J11), so
the callee is the frame-free `PAlloc` shape and nothing roots the copy. From F2b until G2
the compiler REFUSED that shape by name (`its entry copy is never scanned`); G2 roots it
instead:

  * **which words.**  `Mid.Rt.structValFieldWords` computes, per struct type, the WORD
    INDICES that hold a `val`-class value: a `val` field is its own word (offset / 8, the
    four padding words are NOT roots), a nested struct contributes its words at the
    NESTED offset, an array contributes each element at its own stride (so `val[2]` is
    words 0 and 5 — the inline 5-word layout), and `word`/`int`/`bool`/`*T` contribute
    nothing. Every offset comes from `Check.structFields`, the same `layoutOf` table the
    checker lays out with — there is no second layout rule.
  * **the emit.**  AFTER the entry copy, one `call $q_Rt_x2erootPushValue(<copy> + 8*k)`
    per such word, against the COPY's block (`%bx<reg>`), never the caller's `%a<reg>`;
    between the copy and the pushes the entry-time registry depth is snapshotted into a
    temp (`%rwg = add $rt_glob, 40` / `%rwm = loadl %rwg`); at EVERY exit (the `@ret`
    block and every `TailCall`) the depth is restored with
    `call $q_Rt_x2erootPopTo(l %rwm)`. The copied block is still never scanned — only its
    val words are registered — which is exactly what keeps a RAW `word` field out of the
    frame walk (`o.n = 7` stays legal).
  * **the root kind is 1 (`Rt.rootPushValue`), not 0.**  A `val` field's word is a TAGGED
    value word, and kind 1's walker is `Rt.gcScavValue` (tag 1 relocates `v-1` in place and
    re-tags, tag 7 is the loud poison die, anything else is an immediate) — each arm's own
    value walk. Kind 0 (`rootPushPtr`) hands the slot's word to `gcScavPtr` as a RAW
    pointer and reads a block header one byte off for a tagged value; the plan named kind 0
    and the measurement overruled it.
  * **the refuse that stays.**  Rooting cannot cover a reference inside a `union` block:
    its members share one word and differ in class, so that word can hold a RAW `word` at
    run time. Those structs (`Mid.Rt.structUnrooted`, computed from the same table — two
    fields at one offset IS the union tell) keep the loud refuse, now worded for what is
    actually wrong: `takes struct 'U' whose reference field cannot be rooted ... cannot be
    registered as a value root`. The refusal is still keyed on the struct's field classes
    AND an alloc-capable site, and it is still arm-blind.

MEASURED: `tools/qbe/fixtures/user-mid-structref.mid`'s `read` (the F2b reproducer, one
allocating churn then `payload(s.v, 0)`) now prints `1` at the default 64 MB heap and at
`QBE_HEAP_MB=16`; pre-G2 it printed `0` there after `midgc: scavenge s=1 copied=64
bodies=1`. The controls are unchanged and pinned: `struct W { a : word; b : word; }` by
value with the same allocating call compiles, prints 3, and carries NO registry traffic;
the `val`-carrying struct with no allocating call compiles and STILL emits the push and
the pop (a callee that gains an allocating call later stays correct — the emit does not
consult the alloc-site conjunct). Fixture `tools/qbe/fixtures/user-mid-structref.mid`
(gate row `f2bstructrefword`, now a RUN with golden `1` on both heaps), `TestMain` rows
`PALLOC (F2b-e)`/`PALLOC (F2b-i)` (the three tables; the `(F2b-a)`…`(F2b-h)` both-arms rows
were cut in VAL-REMOVAL 0.2 — §8 — so the emit shape and the controls are pinned by the
fixture rather than by a row), the nested and array offsets, the union refusals, the seed
gate).

**WHY THE COPY CANNOT MOVE INTO THE FRAME'S SLOTS (mid-c F13, MEASURED — the design G2
did not take).** The other successor is to reserve `width` frame slots for the struct
parameter, copy its words into them and bind the binder to the slot address, so the
liveness analysis sees the range and the rooted frame's scan keeps the copy fresh. All of
that was built and measured on the word arm: the emit is `%f =l alloc8 104` + `add %f,
24` + the chain link, the copy is `storel %cv0_k, %s<1+k>`, the bump before the allocating
call covers the copy (`storel 9, %lp`), the defun is `PFrame` — and the reproducer still
DIES. The reason is the SCAN's shape, not the lowering's:

  * a `.mid` struct's storage is a **mixed block**: `struct S { v : val; n : word; }` is
    six words (`Check.sizeofStruct`), a `val` field being 5 words INLINE (one Value word
    plus four padding words) while a `word` field is a RAW word at byte 40
    (`o.n = 7` emits `storel 7`);
  * the word arm's frame walk scans EVERY slot of the live prefix as a Value
    (`Rt.gcScavRoots` → `gcScavValueArray(f + 24, live)`), and `Rt.gcScavValue` decides by
    the low three bits: `tag == 1` relocates a heap word, `tag == 7` is the
    forwarded-young POISON sentinel, everything else is an immediate;
  * MEASURED, the same binary with ONE constant changed at `QBE_HEAP_MB=16`: `o.n = 7`
    dies with `qbe-rt: midgc: scavenge read a POISONED (forwarded young) body`, while
    `o.n = 0`, `= 1` and `= 8` print the correct `1`.

So the prerequisite WAS a per-word scan map (the frame header is `{live, next, wm}` and
`live` is a contiguous prefix, so a raw word between two Value words cannot be skipped) —
and BOTH write surfaces that needed the job done now do it WITHOUT one: G2 registers a
struct PARAMETER copy's VAL words individually, and the scan-map unit (below) does the
same for a struct LOCAL at its declaration. **F13 IS RETIRED — DO NOT RE-TRY THE SLOT
COPY.** The two alternatives a per-word map would have required (a frame-header bitmap
that changes the frame contract for every defun; a per-alloca class map as a new registry
kind, four new walker arms) were evaluated and DECLINED for their write surface, not
deferred: they buy nothing the individual roots do not. `TestMain` row `PALLOC (F13-a)`
still pins the layout numbers that rule the slot design out.

**A STRUCT LOCAL'S `val` FIELD WORDS ARE ROOTED AT THE DECLARATION (mid-c scan-map).** The
same hazard one seat over: a struct LOCAL lowers to its own `alloc8` block (B2's
`RawAllocN`), which is a QBE temp — not a slot of the frame, so the chain walk cannot
reach it, and not an entry copy, so G2's prologue roots do not cover it either. A `val`
field word in it was an unrooted AND UNREFUSED handle. Now the SURFACE emits, at the
declaration and in this order:

    zero the whole block  ->  one `Rt.rootPushValue` per `val`-class word  ->  the init stores

and the backend snapshots the registry depth (`%rwm`, from the globals block) in the
prologue and splices `Rt.rootPopTo(%rwm)` before every exit (`Ret` and every `TailCall`,
skipping the pre-frame guard's frameless `preframe_fast` return, which never ran the
prologue). The order is load-bearing twice over: the ZERO comes first for EVERY init form
(`InitFields` used to emit none, so an un-named word was stack garbage — and a push before
the zero would register garbage, whose low bits `...111` are the collector's poison
sentinel), and the pushes come BEFORE the init stores (a later field's allocating
initialiser is a safepoint between an earlier `val` store and any push-after-inits).

  * **files.** `Mid.RtLang/Check.elm` (the field-class tables moved here — see below — and
    rule **J18**), `Mid.RtLang/LowerToIr.elm` (`structInitNodes`/`structRootPushes`),
    `Mid/Qbe/Lower.elm` (`Cold`/`PendingFunc`'s `bodyRootPush`, set by the `Rt.rootPushValue`
    RawCall arm for a NON-`Rt.*` body, the widened `structRootPro` gate and the splice),
    `Mid/Rt.elm` (the five public table names became one-line wrappers over `Check`).
  * **the table lives in `Check` now.** `Mid.Rt` imports `Mid.RtLang.LowerToIr`, so the
    surface cannot call `Rt.structValFieldWords` — the reverse import would be a cycle.
    `structRefTable`/`structValFieldWords`/`structUnrooted`/`structUnrootedMerge`/
    `structParamRoots` moved down beside `structFields`/`fieldWidth` (the ONE layout table
    they walk) and `Mid.Rt` keeps the names as forwarders, so QbeModule and TestMain keep
    their spellings and there is still ONE walk.
  * **J18 — UNROOTABLE LOCAL.** A reference inside a UNION block makes its word's class
    dynamic (the members share it), so no offset-based root is sound: such a struct LOCAL
    is refused at its declaration, alloc-BLIND (the shape is refused even in a defun that
    never allocates). This is the local's twin of the struct-PARAMETER union refuse, which
    stays (no static mechanism covers a dynamic word class).
  * **MEASURED, red-first.** `tools/qbe/fixtures/user-mid-structlocal.mid` (gate row
    `slstructlocal`, golden `1`): pre-fix 0 at the DEFAULT heap and at 16 MB, 1 at 2048 MB
    on the same source; post-fix 1 at both, with `%rwm` in the prologue and
    `rootPopTo(%rwm)` before `ret` in the emit. `user-mid-wordstruct`'s control gets NO
    registry traffic. `f2bstructrefword` is unchanged (`1`/`1`).
  * **THE REFUSE RECURSES (F1/F4).** J18 asks `structUnrootableRefs` — the recursive
    `valWordsOf`/`valWordsAt` walk the struct-PARAMETER refuse reads (`structRefTable &&
    structUnrooted`), carried in `Env.unrootable` — never a scan of the struct's own
    top-level fields. So a union `val` one level down (`Outer { leaf : Leaf }` over
    `Leaf { union { n : word; v : val; }; }`) and one inside an array of structs
    (`Holder { xs : Leaf[2] }`) are refused like the flat shape; MEASURED pre-fix, both
    COMPILED with zero registry traffic and answered 0 at the default heap and at 16 MB
    versus 1 at 2048 MB. A nested PLAIN `val` keeps ROOTING (byte 8; the `SL-*` rows named here
were cut in VAL-REMOVAL 0.2 — §8 — and the live seat is the `slstructlocal` gate row),
    it is not refused. (The `SL-i`/`SL-j` row names went with VAL-REMOVAL 0.2 — §8.)
  * **J18'S ARRAY SEAT (fix round 2, w593's F2).** A BARE array-of-struct binder
    (`Leaf[2] xs;`) is a J18 seat of its own: the array block owns the element
    storage, so `structRootPushes` — which walks ONE struct type's field words at
    a struct LOCAL's declaration — never sees it, and before this seat the binder
    compiled UNROOTED and unrefused. MEASURED pre-fix: `xs[0].v = q[0]`, a
    300000-allocation churn, then the read back -> `0` at the default heap and at
    `QBE_HEAP_MB=16` versus `1` at 2048 MB, with zero registry traffic in the
    emit. The seat is `arrayElemUnrootable` in `checkArrayBind`'s `TArray` arm,
    keyed on the SAME `Env.unrootable` conjunction the struct-bind seat asks and
    recursing through nested array dimensions (`Leaf[2][3] xs;`); a `val[1] a;`
    binder and a word-only union's array stay LEGAL (their classes are static).
    The row that pinned it was `SL-k` (cut — §8); the refusal text is unchanged.
  * **MOVEMENT-CHURN COVERAGE IS IN LIEU, NOT AN ORACLE (F3, ledger #1101).** The
    movement probe `tools/qbe/probe-midgc-young.sh` (arms 1-2, the 10001/10011 pair) is
    DEAD at both value reps: it still spells `QBE_VALREP=val`, which `run.js` refuses
    since VAL-REMOVAL V3, and the default word arm answers "QBE_VALREP=word is NOT
    IMPLEMENTED (perf VR3b2)". `slstructlocal` is therefore this unit's only
    movement-churn row, and the class is covered by the gate's own churn contract: every
    `run_mid` row (it included) is re-run at `QBE_HEAP_MB=16` and must print the identical
    golden, and the `lap-apply` row sweeps ""/`YOUNG_MB=1`/`VERIFY=1`/`YOUNG=0`. Nothing
    currently pins RELOCATION itself — a future lane that needs that must re-seat the
    oracle.
  * **WHAT IT DOES NOT DO.** No `runtime.mid` line (no new registry kind, no walker change);
    no new Ir node; a struct local in a LOOP body still `subq`s the machine stack per
    iteration (PD1 — follow-up H1 hoists constant allocs to the start block, which would
    also let these roots move to the prologue). The cffi door (`rawcall` + `wstore` into a
    struct block's bytes) stays uncovered and is pinned as such.

**THE RUNTIME'S OWN SEATS ARE ROOTED, NOT REFUSED (mid-c F3).** The `Rt.*` namespace is
the runtime lane's, so the three refusals above stop at its boundary — a runtime defun
that holds a reference across an allocation is not an author's error message. It is
instead **rooted**: the frame class is decided by the SAME liveness analysis the refusals
read (`allAcrossEmpty` over the per-safepoint live sets), so a runtime defun with a slot
live across a safepoint emits a ROOTED, SCANNED frame (the native linked block on the
word arm, the pooled `frame-enter` block on the value arm) instead of the frame-free
scratch block, and a defun with nothing live across a safepoint is untouched.
**AND THE SAFEPOINT SET IS THE REAL ONE (mid-c F12).** The analysis counts a call as a
safepoint unless its target is in `libcNoCollect`; F12 widened that set from `free` alone
to the whole classified non-collecting class — runtime.mid's 51 `extern`s, the 8 libc
symbols the runtime rawcalls without a declaration (`malloc`/`free`/`write`/`mmap`-class
leaves), and the generated `rt_glob_addr` accessor — because a C-library call never calls
back into Mid and the ONLY collector runs inside Mid's allocation seats. Measured over
the corpus (same probe, both arms): the across-set census fell **17 -> 4** on the word arm
and **53 -> 0** on the value arm. The four that keep a rooted frame are exactly the ones
whose site is the REAL seat `Rt.boxInt` — `Rt.main` (the boxed `argvInstall` arguments),
`Rt.applyTailGo` (the closure across its `boxInt` staging call), `Rt.apply`, `Rt.cStrEq` —
while the six lean allocation seats, the census seats and
`Rt.gcGrow`/`gcClearClasses`/`gcNumOut`/`hostDirIsDir` are FRAME-FREE again (their sites
were `rt_glob_addr`/`memset`/`write`). A defun with no allocation-capable call at all
(`Rt.address->`) stays frame-free on both arms. A defun the analysis roots AFTER its body
was lowered cannot have spelled its own `tailcall` exit, so the emitter inserts it at
every `tailcall` of that body (`Rt.applyTailGo`'s two). Nothing here changes what a
`.mid` author writes: the refusals above, their messages and their fixtures are
unchanged, and the corpus `.ssa` baseline was re-frozen in the same unit. `TestMain` rows
`MID-C F3 (a)`–`MID-C F3 (b)`, with `(a)` live and `(b)`/`(c)` cut in VAL-REMOVAL 0.2 (§8).

**2. IMMUTABILITY.** Osier values are immutable; mid-c has `wstore`, `vecstore` and struct
stores. Mutation must be reachable **only through `word`/raw, never through `val`** —
otherwise handing an Osier value to mid-c breaks the language's core assumption. (Reading
a `val` is free; writing one is not a thing you should be able to express, and if you can,
it is a bug to report, not a technique.)

**3. EFFECTS.** An impure export carries the `!io` marker on its export line. Unexported
defuns are private; an exported impure one is visible as impure. Osier's purity discipline
must not be silently violated. `!io` is **carried, not enforced** today (fixture
`tools/qbe/fixtures/Iopin.mid`), which is the honest present tense.

**4 (designed, carried, not enforced): EFFECT CONTAINMENT / TAINT.** The `!taint` marker
exists for it. An Osier function may call into mid-c and use the result freely *inside*
itself, but the result may not reach the enclosing function's `return` — that is how side
effects stay contained. The grammar carries the marker (`TestMain` row ``M2 export markers: `!io` and `!taint` parse and are CARRIED on the signature (enforcement is M4)``); the Osier
side check is M4's and is not built. Treat a `.mid` call's result as something you may
compute with and print, not something you return upward.

---

## 4. ERROR → FIX

Every entry is a real message from this tree, quoted from a run, with the fix. The
principle behind all of them: **mid-c's rejects are supposed to be loud and to name the
idiom** — that is what makes a cold author's loop converge in one or two passes.

| what you wrote | what you get | the fix |
|---|---|---|
| `return a + b;` on two `float`s | `TYPE MISMATCH` / ``operator '+' needs word operands, got float — mid-c spells float arithmetic `f+ f- f* f/` (no overloading: the class is visible at the site)`` + hint ``write the `f` spelling (`f+` `f-` `f*` `f/` for arithmetic, `f<` `f<=` `f>` `f>=` `f==` `f!=` for compares), or convert with `[word](..)`` / `-- Bad3.f: J1` | `a f+ b`. The reject names the spelling to write — the operands are already floats, so there is nothing to convert. |
| `return a < b;` on two `float`s | `TYPE MISMATCH` / ``operator '<' argument 1 needs word, got float — mid-c spells float compares `f< f<= f> f>= f== f!=` (no overloading: the class is visible at the site)`` + hint ``write the `f` spelling (`f<` `f<=` `f>` `f>=` `f==` `f!=` for compares), or convert with `[word](..)`` / `-- Bad4.f: J1` | `a f< b`. The compare path teaches the same way the arithmetic path does. |
| `x f< y` on two `word`s (the mirror mistake) | `TYPE MISMATCH` / `operator 'f<' argument 1 needs float, got word` + hint ``these operands are `word` — mid-c spells word compares `<` (no overloading: the class is visible at the site)`` / `-- Bad5.f: J1` | `x < y` — the `f` prefix IS the class, so an `f` operator on words is the same confusion in reverse. |
| `float x = mkflt(1);` | `binder 'x' declares float, but a float word cannot be bound to a name` + hint `recompute the float expression at each use, or bind it boxed with mkflt` | recompute the float expression at the use site, or `val x = mkflt(..);` |
| a `-> val` defun returning `1`, or a `-> word` defun returning `mknil` | `J6` return-class mismatch | box it (`mknum(1)`) or unbox it (`payload(v, 0)`), or fix the declared result class |
| a `return`/`recur` whose value would be DISCARDED inside a loop body (`while (c) { if (x) { return 7; } }`, the body's own terminator, `for`/`do` bodies too, and an effect-position `withroots`/block-if statement) | banner `RETURN INSIDE A LOOP`, rule ``'return' inside a loop body — the loop DISCARDS the body's value and CONTINUES, so this 'return' would be silently ignored (mid-c has no early return from a loop yet)`` + hint ``set a flag and `break;`, then return the result AFTER the loop: on `-> val` a final `if (flag) { return a; } else { return b; }` (or `return flag == 1 ? a : b;`); on `-> word` assign the result to a `word` variable where the early `return` was and `return` that variable (a tail `if`/`?:` join lowers on the word ABI too, through the defun's reserved result slot, but the variable is one store fewer).  The same for `recur` `` / `-- M.f: J17` | set a flag, `break;` out of the loop, then return the result after it: on `-> val` a final `if (flag) { .. } else { .. }` (or the `?:`); on `-> word` either store the result in a `word` variable inside the loop and `return` that variable (one store fewer), or end the defun with a final `if`/`?:` — both lower (`TestMain` rows ``WORDTAIL (c)``/``(d)``/``(e)``; `(a)`/`(b)` were cut in VAL-REMOVAL 0.2, §8). `TestMain` rows ``LOOPRET (j)`` (the value block review F1 measured as a false refusal now CHECKS and EMITS), ``LOOPRET (p)`` (an effect-position `withroots` statement still rejects), ``LOOPRET (r)`` (a loop nested inside a value block still rejects), ``LOOPRET (s)``/``(t)``/``(u)`` (the hint's two routes, MEASURED). A `return` inside a VALUE block is NOT this row: `val v = if (c) { return mknum(1); } else { return mknum(2); };` inside a loop is legal |
| an Osier call to a key your `.mid` did not export | `err type error at 4:5: unknown name: T8.priv` | add the `export T8.priv : val -> val` line — an unexported defun is module-private |
| `struct Foo.S { .. }` — a DOTTED DECLARATION name | banner `NAMING PROBLEM`, rule ``declaration name 'Foo.S' is dotted`` + hint ``a declaration is named BARE and qualified by its module header — write `struct S` and let `export type <Module>.S` name it to the group`` / `-- NS` (gate row `xmod-dotted`) | declare it `struct S` and export it with `export type Foo.S` (§2.2) |
| `export type Bar.S` in module `Foo`, or `export type Foo.S` with no `struct S` in the file | banner `BAD SIGNATURE`, rule ``exported type 'Bar.S' names module 'Bar', but this module is 'Foo'`` / ``exported type 'Foo.S' names no struct or enum declared in module Foo`` / `-- EXPORT` (MEASURED by hand — no gate row) | export only your OWN declarations: `export type Foo.S`, over a `struct S` this file declares |
| `export type S` (unqualified) | banner `SYNTAX PROBLEM`, ``an exported type is declared by its module: write `<Mod>.<Name>`, found `S` `` / `-- PARSE` | spell the module prefix |
| two `.mid` modules of one group both `export type M.S` | banner `NAMING PROBLEM`, rule ``type 'Dup.S' is exported by two modules`` + hint `one name, one exporter …` / `-- NS` (gate row `xmod-dup`) | one name, one exporter — two files cannot claim one module header either; check the two headers |
| a struct field (or an export signature) naming a type its owner does NOT export | banner `BAD SIGNATURE`, ``type 'Unex.Outer' names 'Unex.Secret', which module Unex does not export`` / ``key 'Privsig.get' is exported with `*Privsig.Secret`, but module Privsig does not export that type`` + hint to add the `export type` at the OWNER (gate rows `xmod-unexp`, `xmod-privsig`) | add `export type Unex.Secret` in the owner, or replace the field with a pointer to a type it exports |
| `*Priv.Secret` in a body, or a type name whose module is not in the group | banner `UNKNOWN STRUCT`, ``pointer type '*Priv.Secret' names 'Priv.Secret', which module Priv does not export``, ``… names 'Rt.FrameHdr', which module Rt does not export`` (gate rows `xmod-private`, `xmod-rtpriv`) or ``… and no module 'X' is in this compile`` for a module that is not in the group at all | add the export line at the owner, or fix the HEADER-name spelling; a runtime type is nameable exactly for the structs `runtime.mid` exports — `Rt.Region` today (§2.2) |
| a struct field naming another module's struct BY VALUE in a cycle (`struct A { b : *CycB.B; }` beside `struct B { a : *CycA.A; }`, both by value) | banner `BAD LAYOUT`, rule ``struct 'A' contains itself BY VALUE (A -> CycB.B -> A)`` + hint ``a recursive struct must recurse through a pointer (`next : *S`)`` (gate row `xmod-mutual-byvalue`) | make the edge a POINTER — a by-POINTER cycle across modules is legal and needs no ordering |
| a struct LOCAL of an IMPORTED struct whose reference field sits in a union block | banner `UNROOTABLE LOCAL`, rule ``'U.Box b' — a struct local whose reference field sits in a union block cannot be rooted`` (gate rows `xmod-union-param`, `xmod-union-local` — the imported NAME, the ordinary J18 rule) | the J18 fix: pass a `*S` and root the reference yourself, or keep the field out of a `union` block |
| an export naming a key with no defun | `key 'T7.pub' names no defun in the module` + hint `every export must name an existing defun — fix the key, or add the defun it claims` / `-- EXPORT` | fix the key or add the defun |
| an export whose arrow count disagrees with the defun | `key 'X.f' declares arity 2 but the defun has arity 1` | make the arrow list match the parameters |
| `defun M.f(k : float, v : val) -> word` | banner `BAD SIGNATURE`, rule ``parameter 'k' is a `float` in a defun whose signature is not all word-class — the value ABI has no `d` register to carry it`` + hint ``make every parameter and the result word-class (a float parameter is a `d` register there), or pass it through a declared `f64` extern`` / `-- M.f: J11` | make the signature word-class (a `float` parameter is a `d` register on the WORD ABI — DPARAM, §1.3 — so `defun M.f(k : float, n : word) -> word` is legal), or declare the `f64` extern that takes it |
| `export M.f : float -> val` on a defun with a `float` parameter | banner `BAD SIGNATURE`, rule ``key 'M.f' is exported with a `float` parameter, and the import boundary has no `Float` -> `d` unboxing yet`` + hint ``export a `val` wrapper that takes the number and converts: `defun M.fv(n : val) -> val { return M.f([float](payload(n, 0))); }``` / `-- EXPORT` | export the `val` wrapper. The `.mid` defun itself is fine — it is the IMPORT boundary that has no `Float` -> `d` step, so the Osier side would hand the callee a boxed `:val` where it reads a `d` register (the mirror of the `-> float` export reject below) |
| `export M.half : word -> float` on a `-> float` defun | banner `BAD SIGNATURE`, rule ``key 'M.half' is exported with a `float` result, and the import boundary has no `d` -> `Float` boxing yet`` + hint ``export a `val` wrapper: `defun M.halfv(n : val) -> val { return mkflt(M.half(payload(n, 0))); }``` / `-- EXPORT` | export the `val` wrapper. The `.mid` defun itself is fine — it is the IMPORT boundary that has no `d` -> `Float` step, so an Osier caller would read the `d` as a `:val` |
| `val x = mknum(5); if (x) { return 11; } return 22;` — and the same shape as a `while`/`do-while`/`for`/`?:` condition, a `val` PARAMETER, a `call` returning `-> val`, or a value block whose nested mid-block `if` arm yields a non-bool | banner ``BAD CONDITION``, rule ``'if' condition is the `val` binder 'x', which the checker cannot establish as a BOOLEAN`` (the rule names the DOOR: ``'while' condition``, ``'do-while' condition``, ``'for' condition``; the parameter form says ``the `val` PARAMETER 'flag'``; a call says ``the result of `call M.g` ``; a demoted name says ``the `val` binder 'x' (a re-declaration of 'x' elsewhere in this defun is not a known bool)``) + hint ``bind it from `mkbool(..)` and never reassign it, declare the binder (or the parameter) `bool`, or write the compare inline`` / `-- M.f: J1`, caret under the condition. The source was arm-dependent and SILENT before the rule: `22` on the word arm, `11` on the val arm — and a value block with a non-bool statement-`if` arm printed `22` vs `11` too | bind it from `mkbool(..)` and never reassign it (`val x = mkbool(n == 5);`), declare the binder/parameter `bool`, or write the compare inline (`if (n == 5) { .. }`). Those are the only three: a `val` local cannot be reassigned at all (`'x' is a val, and a `val` local cannot be assigned`), and no cast makes a `val` branchable (`[bool]` takes a WORD or a bool; `[val](b)` only boxes a bool). Rows: `BOOLCOND (a)`/`(j)` (the message and the hint), `(h)` (the loop door names itself), `(b)`/`(e)`/`(f)`/`(l)`/`(s)`/`(t)`/`(u)`/`(v)`/`(w)`/`(x)` (the admitted origins), `(c)`/`(d)`/`(g)`/`(m)`/`(n)`/`(o)`/`(p)`/`(q)`/`(r)` (the rejects) |
| `--x` | `` `mid-c has no `--`: write `x = x - 1` `` | `x = x - 1;` — and `-x` alone IS unary minus now (`TestMain` row ``S4 `--x` REJECTS naming the fix (`x = x - 1`): the guard runs BEFORE the token read, so a C-prior's decrement can never silently read as a double negation``) |
| `x++` | a syntax problem at the `+` (there is no `++` token; `+` is a binary operator) | `x = x + 1;` |
| `p + 1` on a pointer | `J12: pointer arithmetic on '+': address math must happen on a word binder` + hint `bind word w = p; first — struct-scaled math happens only through p[i]` | `word w = [word](p); ... w + 1` or `p[i]` |
| a `call` to a key that is no defun and no extern of this program | `call target 'Rt.noSuchKey' resolves to no defun and no extern` + hint "spell an existing key, or declare the callee/`extern` in this module" / `-- Dang.f: J2` | check the module name, the export block, and the spelling |
| `allocraw(n)` in an all-word defun with a `val` read AFTER it | `frame-free (PAlloc) defun 'M.f' holds a live reference across an allocating call — slot 2 live at allocslow_0:1` + hint | the raw allocation is a `call` to the runtime's allocation seat, so it is a safepoint: read the local BEFORE it, or root it (a `val`-ABI defun / `withroots`) |
| an all-word defun staging a `val` and passing it to a direct-only `val`-parameter callee | `frame-free (PAlloc) defun 'M.f' passes a value staged in its UNSCANNED frame to a pointer-reading callee — slot 2 staged for the call to 'M.read' at body:3` + hint | that callee reads its argument through YOUR slot instead of copying it into its own rooted frame: move the call into a rooted (`val`-ABI) defun, or pass a `word` instead of a `val` |
| a struct parameter whose fields may hold a reference **inside a `union` block**, in a defun that also allocates (`struct U { union { n : word; v : val; }; }` + one allocating `call`) | `defun 'M.f' takes struct 'U' whose reference field cannot be rooted ... cannot be registered as a value root` + hint | the entry copy is an `alloc8` block nothing roots or scans (a struct parameter forces the word ABI), so a reference in it is stale after the first collection: pass the reference as its own `val` parameter (staged and rooted by the caller) or make the struct's fields all scalar. ROOTING THE FRAME IS NOT A FIX: a struct's storage mixes `val` words with RAW `word` fields and the frame walk scans every slot as a Value (mid-c F13, measured — §3's F13 paragraph) A word-only struct with the same allocating call is legal, and so is a `val`-carrying struct with no allocating call |
| a struct **LOCAL** whose fields put a reference inside a `union` block — at ANY DEPTH, i.e. also one inside a nested by-value struct or an array of structs (`struct U { tag : word; union { n : word; v : val; }; }` then `U o;`, `struct Outer { w : word; leaf : U; }` then `Outer o;`, or the ELEMENT of a bare array binder, `Leaf[2] xs;` — rule ``'Leaf[2] xs' — an array local whose reference field sits in a union block cannot be rooted``) | banner `UNROOTABLE LOCAL`, rule ``'U o' — a struct local whose reference field sits in a union block cannot be rooted`` + hint ``pass the struct as a `*S` and root the reference yourself, or keep the union's words word-class`` | a struct local's `val` words are ROOTED BY OFFSET at the declaration (mid-c scan-map), and a union block's members share one word, so its class is dynamic — registering it would make the collector read a raw word as tag+1. Keep the union word-class, or hold the reference in a `val` binder/`*val` seat of its own |
| `rawcall` with the wrong number of arguments | a J3 arity reject naming the symbol and the expected count | match the `rawcallArity` row or your `extern` declaration |
| `RootKind.pt` where the enum declares `ptr` | banner `UNKNOWN CONSTANT`, rule `enum 'RootKind' has no constant 'pt'` + hint `spell a constant this enum declares, or fix the enum's name` / `-- Nc.go: J14` (gate row `enum-noconst`) | spell a declared constant. A site whose enum NAME is unknown is a different message: `unbound name 'X'` (J5) |
| `rawcall sqrt(81.0)` with no declaration in your module | **accepted** (S4c): the runtime declares `sqrt` and its declaration is in the group, so the `f64` argument checks (`rawcall symbol '…' is in no signature table` is what a symbol NOBODY declares gets) | nothing — or declare it yourself if you want a different prototype (your declaration wins) |
| a bare call `getpid()` | accepted: the plain head IS the C symbol (`TestMain` row ``S2 bare call: `getpid()` IS `EBareCall "getpid" []` — a PLAIN head is the C symbol, exactly what `rawcall getpid()` names``) | nothing to fix — it means `rawcall getpid()` |
| a local named like a C symbol, then a bare call to it | a **reject**: a bare head naming a local binder is loud (`TestMain` row ``S2 bare call SHADOW reject: a bare head naming a LOCAL BINDER is loud — the surface does not say which table it means, so it must not silently pick one``), because a bare head must never silently mean "the extern, not the local" | rename the local, or spell `rawcall` |

---

## 5. One worked example

The `.mid` module (this is `tools/midc-coldstart/example.mid`, the same file the
cold-start instrument gives every model):

```c
// A user .mid module: an export block, an extern C prototype, a rawcall to a
// C symbol, a boxed value, and a word loop.
module Example

export Example.sumTo : val -> val
export Example.pidv : val -> val

extern isatty(fd : i32) -> i32;

defun Example.sumTo(n : val) -> val {
  word limit = payload(n, 0);
  word i = 0;
  word acc = 0;
  while (i < limit) {
    acc = acc + i;
    i = i + 1;
  }
  return mknum(acc);
}

defun Example.pidv(u : val) -> val {
  word p = rawcall getpid();
  word t = rawcall isatty(1);
  return mknum(p + t + payload(u, 0));
}
```

And the Osier side that uses it — a `.elm` source beside the `.mid`, importing it by
name. `run.js` resolves `import Example` to `Example.mid` next to the importing file; the
`.mid` is not passed on the command line:

```elm
module UseExample exposing (main)

-- `import Example` resolves to Example.mid in this file's directory.
import Example

main =
    Example.sumTo 5
```

Compile and run:

```sh
cd osier-compiler
RUN_STACK_KB=131072 QBE=1 QBE_ENTRY=UseExample.main \
  node run.js ../UseExample.elm /tmp/out.ssa
```

A `.ssa` whose first four bytes are `err ` is a refusal — the message is the payload.
The full native path (qbe + cc) is `tools/qbe/qbe-mk.sh <srcs..> <Entry.key> <outdir>`.

Note the two ways to reach a C symbol: `getpid` is one the compiler already knows (a
`rawcallArity` row, so `rawcall getpid()` needs no declaration), while `isatty` is
declared — and a symbol that is BOTH a row and declared is a loud J15 reject
(`TestMain` row `check cffi U2 J15 R-08: a symbol that is ALSO a rawcallArity row is refused — two tables for one symbol is the skew this repo keeps paying for`).

Citations for the shapes in the example: `rawcall getpid()` — `TestMain` rows `parse: rawcall with 6 word args (the measured mmap site)` and `parse: an empty-param defun (the getpid shape) with a rawcall and mknum`,
fixture `tools/qbe/fixtures/user-mid-rtcall.mid`; the `extern` prototype and its
width table — row ``check cffi U1 INERT: a module carrying an extern declaration CHECKS (the five decl folds have their arm, and the declaration contributes no table row — no J15 in this unit)``, fixture `tools/qbe/fixtures/ffiw-i32.mid:30`;
`payload`/`mknum` —
row `check: J1 accept — operator/builtin classes (word ops, boxed cmp, && ||, itof/mkflt, vecstore)` (the J1 builtin-class row) and fixture `tools/qbe/fixtures/Wsum.mid:57-65`; a word
loop with a reassigned binder — `osier-compiler/runtime-apply.mid:570-575` (the
`word i = nargs; while (i != 0) { ..; i = i - 1; }` cell copy; the pre-split citation said
`runtime.mid:10578-10583`, which is an `aggcall` arity chain — the row numbers had already
drifted before the split, so this one was re-aimed to its CONTENT, not by arithmetic); the export
block — rows `M2 header: module name + export block parse, and a headerless module is an EMPTY header (the header is OPTIONAL)` and `M2 key agreement: exports naming existing defuns with agreeing arities ACCEPT`; the Osier `import` of a `.mid` — fixture
`tools/qbe/fixtures/importmid.elm` and `tools/qbe/fixtures/user-mid.elm` (which resolves
`UserMid` with no `import` line at all, because a `.mid` passed as an explicit source is
globally visible).

---

## 6. What is NOT in the language

Do not write these; each is a loud reject, and each is here so that "the model tried it"
is a one-line answer rather than a mystery:

- **`+ - * / < >` on floats.** `f+ f- f* f/ f< f<= f> f>= f== f!=` only. No promotion, no
  overloading — and the reject NAMES the spelling to write (`TestMain` row
  `S5 teaching reject (float at a word operator)`).
- **Tabs.** Space, `\n`, `\r` only — `skipWhileWhitespace` handles exactly those three
  (`Parse.elm:99-101`).
- **`++` / `--`.** There is no `++` token at all; `--x` is refused BY NAME with the fix
  (`x = x - 1`, `TestMain` row ``S4 `--x` REJECTS naming the fix``).
- **A C function-header spelling for `defun`.** There is no valid C spelling for a
  module-qualified key (`TestMain` row `check: REJECT — a defun keyed without a namespace`).
- **Implicit conversion between `val`, `word`, `float`, `bool`.** One explicit step
  (`mknum`/`payload`/`[word](..)`/`[val](..)`).
- **Pointer arithmetic.** `word` binder first, or `p[i]` — `p + 1` is a J12 reject
  (`TestMain` row `check A1 reject: *S pointer arithmetic`).
- **`goto`.** Break/continue have exactly two targets and the IL gives them structurally
  (`Parse.elm:301-305`), and the keyword is refused by name with the whole reason
  (`Parse.elm:3477-3486`).
- **Early return from a loop.** A `return`/`recur` whose value would be DISCARDED inside
  a loop body is a J17 reject (`RETURN INSIDE A LOOP`), not a lowered early exit: the
  loop stores the body's value in a scratch slot and takes the back edge, so a
  statement-position return (the body's own terminator, an arm of a statement-position
  `if`, an effect-position block) would be silently ignored. A `return` inside a VALUE
  block is not discarded — `val v = if (c) { return a; } else { return b; };` and
  `val v = withroots [xs] { return a; };` are legal inside a loop. Use a flag + `break;`
  and return the result after the loop. `TestMain` rows `LOOPRET (a)` (the body
  terminator), `LOOPRET (b)` (a nested `if` arm — the rule sees through the nesting),
  `LOOPRET (c)` (`recur` is the same reject), `LOOPRET (d1)`/`LOOPRET (d2)`
  (`for`/`do-while` bodies) and `LOOPRET (e1)`/`LOOPRET (e2)` (the controls: an early
  return OUTSIDE a loop is untouched).
- **A `float` in a VALUE-ABI position.** A `float` is a `d` register class, and on the
  WORD ABI that is a legal second class — a `float` PARAMETER is a `d` register beside
  the `l` ones (`defun M.f(x : float, n : word) -> float` emits `function d
  $q_M_x2ef(d %a0, l %a1)`, the DPARAM class) and a `float` RESULT is the same `d` class
  (FLTRET). ONE table entry decides both ends: `Mid.Rt.paramWords` encodes the class as a
  per-parameter width (0 = `d`) and the callee's signature and every call site read it,
  so an argument cannot be passed in a register its parameter is not (§1.3; fixture
  `tools/qbe/fixtures/user-mid-dparam.mid`, whose printed 32.5 is the behavioural proof
  on both arms; `TestMain` rows `DPARAM (a)`…`(f)`). What is still J11 is a `float` in a
  signature the VALUE ABI owns — any `val` parameter or a `val` result keeps the value
  ABI, whose frame slots have no `d` class, so `defun M.f(k : float, v : val) -> word` is
  a `BAD SIGNATURE` reject naming the parameter and the class (`TestMain` rows
  `FLTRET (b)`, `DPARAM (e)`). A float LOCAL is the separate J1 (`float x = ..;` is not
  let-bindable — row `check: J1 REJECT — a float binder`), and a float struct FIELD or
  ARRAY element is the J11 of the bullet below. Take a `word` and convert
  (`[float](n)`), or call a declared `f64` extern.
- **An exported `-> float` defun.** The import boundary has no `d` -> `Float` boxing, so
  an Osier caller would read the `d` as a `:val`. Export a `val` wrapper:
  `defun M.fv(n : val) -> val { return mkflt(M.f(payload(n, 0))); }`. A correctly-spelled
  `float` export is refused at the same judgment (the mirror case is a `float`
  PARAMETER, whose import has no `Float` -> `d` unboxing) — `TestMain` rows
  `FLTRET (c) an exported` and `DPARAM (f)`.
- **An export whose declared types disagree with the defun's own signature.** The Osier
  side classifies every argument and the result from the export's DECLARED types, while
  the callee's registers come from ITS signature, so a disagreement is a silent ABI
  clash: `export Pla.f : val -> val` over `defun Pla.f(x : float) -> word` used to
  compile and SEGFAULT (rc=139), and `export Plb.h : val -> val` over `defun Plb.h(n :
  word) -> float` printed `0` where 4.0 was meant. It is now a `BAD SIGNATURE` reject AT
  the declaration (`Mid.RtLang.Check.exportMismatch`, `Check.elm:932`, called at `:834`),
  naming both whole signatures and every mismatched position: ``key 'Pla.f' declares `val
  -> val` but the defun's signature is `float -> word`: parameter 1 is `float` where the
  export declares `val` — a `d` register, which the value-ABI import cannot pass; the
  result is `word` where the export declares `val` — a different representation, so the
  callee would read the other class``. The comparison is EXACT after the import's own
  projection, not merely the register class, so a `val` where the defun says `word` is
  refused too (`TestMain` rows `EXPORT-SIG (a)` the parameter lie, `EXPORT-SIG (b)` the
  result lie, `EXPORT-SIG (c)` the control). And a defun whose signature uses a `d`
  register cannot be the by-name DRIVER's entry either: `qbe-rt: entry '<name>' takes or
  returns a float (d register) - the by-name driver passes l registers only`, exit 2
  (§1.6; `qbe-check` rows `err-f1-flt`/`err-f1-dparam`/`err-f1-add`).
- **A `float` struct field or a `float` array.** No raw-memory f64 load node exists — the
  field reject names it (`TestMain` row `check A1 reject: a float struct field`), and so
  does the array reject (`TestMain` row ``B3 check REJECT: a FLOAT array — no raw-memory f64 seat (the J11 float-field rule, same reason); U13: its hint offers ONLY spellings that typecheck — the dropped `float f = itof(n);` is the float-BINDER J1 reject, pinned by the 'a float binder' row above``).
- **A narrow (`u8[256]`) array element.** Field widths only; a narrow array element is a
  loud reject that spells the way out (`word` array + `byteload`) — `Parse.elm:2382-2384`,
  message at `Parse.elm:2405-2410`.
- **`i32`/`i64` as a variable type.** They are field widths and `extern` FFI widths; a
  local is `word`/`int`, so `i32 x = 5;` is the parser's own type reject naming the
  admissible set (`Parse.elm:3244`).
- **An `import` line in a `.mid`, and a bare (unqualified) `export type`.** There is no
  import statement in mid-c — the group is what the Osier driver imports (§2.2) — and an
  `import` in a `.mid` is a `SYNTAX PROBLEM`. `export type S` is refused by name: the
  exported name must be `<Mod>.<Name>`.
- **A dotted DECLARATION name** (`struct Foo.S`). A declaration is named bare and
  qualified by its module header, so the dotted form is the `NS` reject (§2.2, gate row
  `xmod-dotted`).
- **A `union` reference field reached through an imported type.** J18 is not weakened by
  the type having crossed a module: `xmod-union-param`/`xmod-union-local` pin the same
  `UNROOTABLE LOCAL` refuse, keyed on the imported NAME.
- **A runtime type the runtime does not export** (`*Rt.FrameHdr`, `*Rt.ApplyState`, …). The
  runtime IS a member of the type-import group, so the refusal is the membership one — `which
  module Rt does not export` (row `xmod-rtpriv`) — and it names the one struct the header
  claims: `Rt.Region` (§2.2). The fix for any other runtime type is an `export type` line at
  the OWNER, which is a product decision about the runtime's layout, never a local copy.
- **Two modules each declaring `struct S` and expecting one type.** They are two types that
  share a spelling; the mismatch is a `TYPE MISMATCH` at the call (`xmod-mismatch`), not a
  coercion.

### 6.1 A four-byte-word native build has ONE link rule

`QBE_WORDWIDTH=32` makes a Value word four bytes, and a raw heap/static address then
travels as an i29 fixnum — so the program's static data must sit below 2^28. A PIE link
puts `.data` at `0x55…`, above 2^32: every `mknum!` of a static pointer fails its assert,
and if the diagnostic path itself boxes that pointer the failure cannot be reported.
**Link a four-byte-word module with `-no-pie`**; every cc site in this tree does
(`tools/qbe/qbe-mk.sh:95-98`, `tools/test-runner/runner.js:1003`,
`tools/qbe/qbe-selfhost.sh:266-269`, and — since the D11 sweep — every other
`tools/` link script, `tools/qbe-bootstrap.sh` included).

The runtime is the backstop and it now works: `Rt.gcInit` refuses static data ≥ 256 MiB
by name and `Rt.main` refuses a driver block above 2^32 by name, and `Rt.die`/`Rt.halt`
compute their message length with `strlen` on the raw word instead of boxing the message
pointer — before that fix a PIE-linked four-byte-word build died `rc 139` inside
`q_Rt_x2edie` (infinite recursion: the assert's own failure arm calls `Rt.die`, which
asserted the same pointer) with no message at all. MEASURED on a `main = 100 // 7`
module: before, SIGSEGV rc 139; after, `qbe-rt: the driver's entry block is above 2^32 …
raise MALLOC_MMAP_THRESHOLD_ (or unset it) or run the 8-byte arm`, rc 1.

---

## 7. Runtime splitting

The runtime is ONE module `Rt` — 406 `defun` declarations over 376 keys (a guard variant
shares its key), 46 top-level `// =====` section banners, both re-counted on the parts — and
since S3 it is delivered to the compiler as a LIST OF FILES rather than one text. The
section banners are the natural cut points; the `export type` mechanism of §2.2 is what lets
a user module name a RUNTIME type. `handoff-midc-modules-plan` (§D5/§D6/§D8) is the staged
queue. S0-S3 are LANDED, and so are S4's three leftovers (the S4 note below: the citation
re-aim is partial BY SCOPE — this document and `TestMain` — while the enum-constant and
extern-import forms are features now).

- **S0 — docs.** This document. No `src/` change, no byte moved.
- **S1 — cross-module types.** LANDED (`handoff-midc-xmod-types`); §2.2 is the as-built.
  Its gate is the 16 `xmod-*` rows (6 `midrun`/`midrun32` + 10 `midrefuse`).
- **S2 — runtime types for user modules.** LANDED. The same mechanism with `Rt` as a member
  of the group: `runtime.mid`'s header claims ONE struct (`export type Rt.Region`, a PRODUCT
  decision per struct — an export exposes the runtime's layout), `Runtime` carries
  `typeExports`/`decls` (`Rt.elm:120-130`), and `loadUserMids` prepends the runtime's parsed
  shape to the resolver's input and drops it from the head before the user lane checks.
  `*Rt.Region` resolves, a PRIVATE runtime struct says `which module Rt does not export`
  (§2.2), and the runtime's own check is untouched — it never imports. Its gate is the three
  `xmod-rt*` rows (`midrun xmod-rt` 741, `midrun32 xmod-rt-w32` 741, `midrefuse xmod-rtpriv`)
  plus the corpus, which must not move: the header is never lowered.
- **S3a — the MECHANISM, on a two-part cut. LANDED.** N files, ONE module `Rt`, unioned in
  Elm — not sub-modules. THE AS-BUILT, so a reader can check it against the code:
  - **The parts.** TEN files, `osier-compiler/runtime.mid` (part 1) plus `runtime-literals.mid`
    … `runtime-effect.mid` (named for what each holds; the RENAME unit moved no byte — the
    old `runtime-2.mid` … `runtime-10.mid` are these files, one for one), 15,200 rows and 406
    `defun` declarations between them — the same rows
    and the same defuns the one-file `runtime.mid` held, because the cut moved no byte, only
    file boundaries (S3b, below). Part 1 carries the header and the parts after it are
    HEADERLESS fragments of the same module (the `apply-census.mid` idiom): the union must BE
    the module text — one header, first — so a second `module Rt` line would be a parse error.
    The ten files concatenated are the old one-file text, byte for byte, which is why a
    part-1 row is still a row of `runtime.mid`, and a part-`N` row `r` is old row
    `<first row of part N> + r - 1` (the table below is the map).
  - **The loader.** `Rt.loadArmParts : Int -> List RuntimePart -> Result String Runtime`
    (`Rt.elm`), with `RuntimePart = { name, text }`. `loadArm width text` is the same door
    with ONE part named `runtime.mid`, so every one-text caller (TestMain's rows, the two
    drivers' old shape) keeps its arity and its banner. Per part: `spliceArm` (a width region
    may not span a cut — an unterminated one is `spliceArm`'s existing refusal, now naming the
    part), then `parseModule` (a parse refusal is `<part>:<row>:<col>`), then the merge into
    one `Module` whose header name every part that carries one must agree with.
  - **Where the judgments split.** The UNION sees `checkExportsMidc`'s shapes, `keyCheck`,
    `guardCheck` (a `@x`/`@!x` pair in two different parts still has exactly one active
    variant), `declCheck` (a defun in part 2 may name a struct declared in part 1),
    `floatRetTable`, `abiTable` and the four rooting tables. The PARTS see the body check and
    the lower, with the union's `Env`/decls/float-return set — so a cross-part call typechecks
    while every rejection's span is a row of the PART, and `Check.checkModulePartsMidc`
    (`Check.elm`) hands the lane the part a rejection is in. The lane renders with THAT part's
    text: a J-rule planted in part 2 prints `-- TYPE MISMATCH ---- runtime-literals.mid` and part 2's
    own row (TestMain `S3 (i)`, which pins the same plant in part 1 printing `runtime.mid`).
  - **Why the emit cannot move.** `activeSurf` pairs the concatenated (ast, lowered) lists
    positionally — both in PART ORDER — and `spliceSurface` emits in the DSL lists' order with
    the appends in key order, neither of which is the file's order. The corpus (199/199 at
    both widths) is the proof; TestMain `S3 (v)` pins "the union is the concatenation" — the
    two-part load and the one-text load answer the same defun key list.
  - **The drivers.** `run.js` (`RUNTIME_PARTS`) and `selfhost/NativeMain.elm`
    (`runtimeParts`) each carry the ORDERED list, because the two lanes must load the same
    files in the same order or their emits diverge; no Elm type ties a JS array to an Elm
    list, so `tools/qbe/selfhost-refusals.sh` compares the two spellings as TEXT and checks
    every named file exists. Every per-part text rewrite the drivers do (the nursery's
    `QBE_MIDGC_YOUNG` splice, `QBE_NOMKASSERT`'s `mknum!(` rollback) runs PER PART, and the
    apply-census fragment rides the LAST part on both lanes. The selfhost refuses a missing or
    empty part BY NAME, for EVERY part — a guard that checked part 1 only would compile half a
    runtime and report success.
  - **What it does NOT buy.** A smaller unit of compilation, parallelism, or caching. The
    whole-program fixed points (the allocating seeds, the guard law, `rtDeps`, the taint
    check) still run over the union.
- **S3b — the full cut. LANDED: ten parts at the area seams.** THE MAP, and the cut is
  `tools/rt-split.py`'s table (`--map` prints it, `--check` re-verifies it, no argument
  re-cuts; the rows are the OLD one-file rows, so the table is a partition and
  `cat` of the ten parts reproduces the old file's bytes):

  | part | rows | what it holds |
  |---|---|---|
  | `runtime.mid` | 1–1,068 | `module Rt`, the export block, `export type Rt.Region`, the FFI boundary's externs, all 28 declarations, the stage-7A–7E declaration seats |
  | `runtime-literals.mid` | 1,069–2,678 | the oversized-literal spelling, the float parse/text, the printer |
  | `runtime-registry.mid` | 2,679–3,527 | the string-stream registry, boxed integers, the intern and values tables, the entry-arg parser, `*argv*` |
  | `runtime-boot.mid` | 3,528–5,942 | the boot (`Rt.boot` and its 2,400 lines of driver contract) |
  | `runtime-alloc.mid` | 5,943–7,194 | the js lane's region seat, the word arm's allocation seats, the GC-header kind contract, the allocation census, the vec-store seam |
  | `runtime-nursery.mid` | 7,195–8,671 | the nursery (its `QBE_MIDGC_YOUNG` regions start the part) and the verifier |
  | `runtime-float.mid` | 8,672–9,785 | the `Basics` float kernel, the comparison family, the code-point string seats |
  | `runtime-roots.mid` | 9,786–11,630 | the mid-owned root registry and the stage-6 B0 frame machinery |
  | `runtime-apply.mid` | 11,631–12,551 | the stage-6 B1 apply family, the Q1b staging seat, the deleted-trampoline note |
  | `runtime-effect.mid` | 12,552–15,200 | the CEK effect host (7A–7E), the state/applier/eval tables, the CEK core, the driver |

  A part is a day's reading, not a section. Every `// >>>` region — 51 `QBE_W32-ONLY`, 41
  `QBE_W64-ONLY`, 3 `QBE_MIDGC_YOUNG-ONLY` — lies WHOLE inside one part (the seams fall on
  section banners, and `tools/rt-split.py --check` refuses a seam inside a region), so each
  part's splice is legal on its own; parts 1 and 10 carry no region at all. The citation
  re-aim (`runtime.mid:N` → `<part>:M`) is mechanical from the table: `tools/rt-split.py
  --map` prints it, and `new row = old row - <first row of the part> + 1`.
- **S4 — the leftovers.** (a) THE CITATION RE-AIM, PARTLY LANDED: this document's
  non-part-1 citation and `TestMain`'s three are re-aimed (two of the four had drifted from
  their content by the time the cut happened — the drift is named at each site). The ~60
  remaining `runtime.mid:NNNN` sites — `tools/qbe/WORD-ARM-FRONTIER.md`, `lean/Midcval/*`,
  `docs/js-backend.md`, comments in `src/` — are still old one-file rows; a part-1 citation
  (old row ≤ 1,068) is already right, and every later one needs the map. (b) ENUM CONSTANTS
  **LANDED**: `E.c` and the imported `Owner.E.c` are expressions (§1.4), the checker's J14
  and the lowerer read ONE rule (`Check.enumConstant`, over the enum table), and the rows
  are `enumconst` 1801, `xmod-enum` 453, `enum-noconst`. (c) `extern` IMPORTS **LANDED**:
  the runtime's 51 `extern` declarations join every user module's `decls`, so a `.mid` calls
  `sqrt`/`memcpy` without restating a prototype and still checks against the runtime's
  widths (§1.3/§1.5, row `xmod-rtext` 909). (d) §6's rejects are updated for both.

Two constraints hold across all of them. A cut may not straddle a `// >>> QBE_W32-ONLY` /
`// <<<` region — `spliceArm` refuses an unterminated or unbalanced one loudly, per part — and
the width TEXT REGIONS are not this plan's to remove: converting them to `@w32`/`@w64` twin
defuns is a separate unit with its own oracle and a corpus-visible emit. This cut needs no
rule-checking at all: a seam is a section banner, and `tools/rt-split.py --check` refuses a
seam that falls inside a region — so every region belongs whole to one part and each part
splices independently.

THE ONE-FILE-ORACLE note, so the next unit is not surprised: `TestMain` still reads ONE text
(`test-run.js` hands it the ten parts' concatenation, which is the old bytes, so its 1,478
rows keep their meaning), and a `runtime.mid:N` citation is now a PART-1 row — right only
for N ≤ 1,068. A citation into any later old row is `<part>:N - <first row of that part> + 1`
by the table above (S4a has re-aimed this document's and `TestMain`'s; the rest are named in
the S4 note above). `tools/test-runner/runner.js` hashes every
part as a compiler input, so a cached unit key still means one runtime.

## 8. Where to look

| you want | read |
|---|---|
| the grammar, as the parser states it | `osier-compiler/src/Mid/RtLang/Parse.elm:1-330` |
| the judgments J1-J16 | `osier-compiler/src/Mid/RtLang/Check.elm:1-260` (J16, the `tailcall` terminator, is at `:3857`) |
| a real user module, smallest | `tools/qbe/fixtures/user-mid.mid` (14 lines) |
| a struct at the C boundary | `tools/qbe/fixtures/ffim-mem.mid` |
| a struct parameter BY VALUE, and the entry-copy refuse it earns | `tools/qbe/fixtures/user-mid-structref.mid` |
| the word ABI derived from a signature | `tools/qbe/fixtures/Wsum.mid` |
| a `-> float` defun result on the word ABI | `tools/qbe/fixtures/user-mid-flt.mid` |
| a `word` parameter in a VALUE-ABI signature, used raw | `tools/qbe/fixtures/user-mid-wordparam.mid` |
| a `float` PARAMETER on the word ABI (a mixed class list, `d` beside `l`) | `tools/qbe/fixtures/user-mid-dparam.mid` |
| a conditional tail on a `-> word` defun | `tools/qbe/fixtures/user-mid-join.mid` |
| rooting across a real collection | `tools/qbe/fixtures/Whost.mid` |
| the interface contracts | `plan.md` §2.5 |
| a type crossing a module: the exporter, the importer, the by-POINTER cycle | `tools/qbe/fixtures/xmod-shapes.mid`, `xmod-use.mid`, `xmod-ma.mid`/`xmod-mb.mid` |
| a type crossing a module: the by-VALUE cycle that is refused | `tools/qbe/fixtures/xmod-cyc-a.mid`/`xmod-cyc-b.mid` |
| the runtime itself, 15.2k lines of mid-c in TEN parts (§7) | `osier-compiler/runtime.mid` (part 1, the front) … `runtime-effect.mid` (the effect host); the cut is `tools/rt-split.py`'s table |

**Re-verifying a citation.** A `TestMain` citation here is a row NAME, not a line, so a
landing cannot rot it: `rg -nF '<row name>' osier-compiler/src/TestMain.elm` must answer
exactly ONE line — the `check …` row carrying that string — and zero hits mean the doc
is stale, never that the claim is wrong. (A row name containing a `"` is written here
rendered and in `TestMain.elm` escaped — search for the source form, `EVar \"x\"`.)
Every `file:line` citation is re-aimed the same
way: `sed -n '<a>,<b>p' <file>` has to show the claim's own words, and a span that has
moved is re-aimed (or replaced by the row/definition it names), never re-cited blind.

**The rows that no longer resolve — audited 2026-12-07, `main` @ `6e81182`.** Running the
rule above over EVERY row name this document cites leaves these answering zero hits. The
cause is one unit, not drift: `f805b428` (VAL-REMOVAL 0.2, "the suite's base is the word arm
— cut the 325 val-arm rows") deleted every row whose subject was a property asserted *on both
arms* (or on the val arm only), and the claims those rows pinned are word-arm claims too — so
the CLAIMS stand (each refusal message below is still in `Check.elm`/`QbeModule.elm`) while
the row that OBSERVED it is gone. `git blame osier-compiler/src/TestMain.elm:28516-28520`
names that commit on the now-empty `PARAMCELL` row list.

Dead names, by family: `FLTLIT (a)`…`(h)`; `FZERO (a)`…`(d)`; `WORDTAIL (a)`, `(b)`;
`PARAMCELL (a)`…`(d)`; `BOOLCOND (k)`; `SL-d`, `SL-i`, `SL-j`, `SL-k`; `LOOPRET (e1)`, `(e2)`;
`F1 (a)`, `(c)`; `F9 (a)`, `(c)`, `(d)`, `(f)`, `(g)`; `MID-C F3 (b)`, `(c)`; `PALLOC (a)`,
`(b)`, `(c)`, `(e)`, `(f)`, `(f2)`, `(g)`, `(g2)`, `(F2b-b)`…`(F2b-h)`; `B2 .ssa (re-seated by
B4b)`; `F7 RAW WORD-PARAM (both arms)`, `F7 THE BACKSTOP SURVIVES`. The `qbe-check` side lost
names the same way: `pallocseat` and `pallocptrread` (both pinned the VAL arm's hatches — the
word arm's `allocraw`/ptrRead refuses are the ordinary PAlloc rule), `err-f9-val-wordentry`,
`err-f9-val-wordstruct`; and `f1-wordentry-notrefused` survives only in
`tools/qbe/qbe-check-legacy.sh`, because it is one of the 7 registrations
`tools/test-runner/qbe-check.rows.json` could not carry (its `notPorted` list).

Where a LIVE observer of the same property exists, the text cites it instead:
`user-mid-paramcell`, `user-mid-fltlit`, `user-mid-negzero`, `user-mid-wordparam`,
`user-mid-dparam`, `user-mid-join`, `user-mid-valcond` (all `qbe-check` rows with a golden AND
the churn arm), and `pallocroot`, `f2bstructrefword`, `slstructlocal`, `user-mid-structref`.
**Repointing the rest is an OPEN UNIT**: it needs each property RE-DERIVED against the word
arm (one row per property), which is a code unit and not this document's to invent.
