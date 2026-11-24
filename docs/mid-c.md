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

Citations: `TestMain.elm:5267` (`*` binds tighter than `+`), `:5271` (`-` is
left-associative), `:5275` (shifts left-associative and distinct), `:5281` (compares chain
left), `:5301` (float ops at mul-level precedence), `:11137` and `:11148` (`?:` binds
looser than `||` and tighter than a call argument's comma; right-associative).

A compare yields a **`bool`**, not a word — `bool` is a checker-only class over the 0/1
word, so `if (a < b)` branches on the raw word with no box
(`TestMain.elm:11521`, `:11603`).

### 1.2 Statements and blocks

`if (c) { .. } else { .. }`, `while (c) { .. }`, `do { .. } while (c);`,
`for (init; c; step) { .. }`, `break;`, `continue;` — all C's shapes.
Citations: `TestMain.elm:12331` (`while`), `:12354` (`do`/`while`, condition kept on the
statement for C's continue-evaluates-the-condition rule), `:12377` (`for`, both head
statements, `;` optional), `:12404` (`break`/`continue` are terminators).

Two differences you must internalise:

- **`break;` and `continue;` are TERMINATORS**, like `return`. They end the block; they
  are not mid-block statements. `if (c) { break; }` is the ordinary mid-block `if` whose
  branch diverges.
- **Every block has exactly one terminator**, and nothing may follow it. A loop body is
  the one relaxation: its fall-through means "next iteration", so
  `while (c) { x = x + 1; }` is legal and the parser synthesizes the `continue`
  (`Parse.elm:255-262`).

### 1.3 Declarations

- A module header is `module Name` (one plain identifier, no dots).
  `TestMain.elm:8470`. The header is **optional** for a bare defun list, but a `.mid`
  file should always have one — the module name is the namespace every key lives in.
- `defun Mod.key(a : word, b : val) -> val { .. }` — one spelling only. There is no C
  function-header form: a C identifier cannot contain `.`, and a module-qualified key is
  the namespace rule (`TestMain.elm:9226`: a defun keyed without a namespace is a reject).
- `struct S { f : i32; g : u16; tab : word[3]; }` — real C layout, declaration order,
  per-field alignment from the declared width. A struct **value** binder is `S s;`
  (frame memory, memset to zero) and assignment between two struct values is a copy.
  Citations: fixture `tools/qbe/fixtures/ffim-mem.mid:73-105` (width-typed fields, layout
  pinned against `/usr/include` and against the kernel as an independent authority),
  `TestMain.elm:11829` (a struct binder is `alloc8` + `memset`, not `malloc`),
  `TestMain.elm:11896`.
- **Width spellings exist only in struct fields**: `i8 u8 i16 u16 i32 u32 i64 u64` are
  field widths, never a local binder, a parameter, a `sizeof` operand or an `extern`
  (`Parse.elm:2062-2072`). An `extern` line uses the **FFI width table** —
  `i32 u32 i64 u64 ptr f64 void` (`Parse.elm:1872-1909`) — which is a *different* table.
  So `i32` means "a 4-byte field" in a struct and "a sign-extended 32-bit C `int`" in an
  `extern`, and neither is a variable type.
- `extern poll(fds : ptr, nfds : i64, timeout : i32) -> i32;` — a C prototype, which is
  the sanctioned way to call a C symbol with a typed signature (width and float
  behaviour come from the declaration). `extern srand(n : i32) -> void;` is legal and the
  result types as the dead word (`TestMain.elm:6309`). Varargs are `...`
  (`TestMain.elm:6231`). Citations: `TestMain.elm:6121` (an extern declaration checks and
  contributes no runtime row), fixture `tools/qbe/fixtures/ffiw-i32.mid:30`,
  `ffid-f64.mid:28`.
- A type is: `word`, `int` (the same class, two spellings — `TestMain.elm:11502`),
  `bool`, `val`, `float`, `*T` (any of those, or a struct name), a struct name, or an
  array `T[N]` / `T[N][M]` (leftmost group is the outer dimension, C's rule —
  `Parse.elm:2841-2860`, fixture `tools/qbe/fixtures/Whost.mid:38-41`).

### 1.4 Expressions

| spelling | meaning | citation |
|---|---|---|
| `*p` | deref, `*word` only, `:word` | `TestMain.elm:5877` |
| `p->f`, `p.f` | the SAME `EField` (Terra's alias), chains | `TestMain.elm:11752` |
| `p[i]` | word/val/struct-scaled index | `TestMain.elm:5873`, `:8267` |
| `&x`, `&p->f` | address-of, prefix in operand position only | `TestMain.elm:11759` |
| `[T](e)` | cast, an ATOM (the bracket disambiguates) | `TestMain.elm:11552`, `:11563` |
| `(T)e` | the C cast spelling — the SAME tree `[T](e)` builds (one `castTargetType` grammar) | `TestMain` row ``S3 bare cast: `(word)x` `(int)x` `(float)x` `(val)x` `(bool)x` `(*word)p` are the SAME trees `[T](e)` builds — the target grammar is `castTargetType` in both spellings`` |
| `-x` | unary minus, `ENeg` — postfix binds tighter than the `-` | `TestMain` row ``S4 unary minus: `-x` IS `ENeg (EVar "x")`, and postfix binds TIGHTER (C's rule): `-x->f` is `-(x->f)`, `-a * b` is `(-a) * b` `` |
| `sizeof(S)`, `sizeof(word[5])` | compile-time word constant | `TestMain.elm:11569` |
| `'c'` | a word byte literal | `TestMain.elm:11576` |
| `"..."` | ASCII string, escapes `\n \t \r \0 \" \\` | `Parse.elm:168-172` |
| `true` / `false` | bool literals | `TestMain.elm:5248` |
| `mknil` | the nil value literal (no parentheses) | `TestMain.elm:5248`, `Parse.elm:86-96` |
| `-2`, `-2.5` | ONE negative literal node, not `0 - 2` | `TestMain` row `parse: -2 is ONE negative literal (the Rt.close wall -- not 0 - 2, whose tree is a RawBin RSub)`, row `parse: -2.5 is one negative float literal (same rule, the float form)` |
| `if (c) { .. } else { .. }` | an ATOM in expression position (else required) | `Parse.elm:55-61` |
| `withroots [a, b] { .. }` | root these `val`s across the block | `TestMain.elm:5598`, `:9277` |
| `?:` | the value join | `TestMain.elm:11137` |

`sizeof` is the only compile-time operator and it returns a **word**: `word`, `int`, `*T`
are 1, `val` is 5 on the val arm and 1 on the word arm (do not write code that depends
on which), a struct is its declared size in words.

### 1.5 Calls — three forms, and the name shape decides

| spelling | target | GC meaning | citation |
|---|---|---|---|
| `call Rt.cons(a, b)` | a mid-c defun key (`Rt.*` or `Mod.*`) | **may allocate**: a safepoint | `TestMain.elm:5329` |
| `rawcall getpid()` | a C symbol, no dots | **cannot allocate**: not a safepoint | `TestMain.elm:5333`, `:9174` |
| `aggcall val f(x)` | a computed code pointer, sret-shaped | (0 uses today; shape pinned) | `TestMain.elm:5347` |

`rawcall` symbols are the ones in the fixed `rawcallArity` table plus anything you
`extern`-declare. The arity is checked (J3), every argument and the result are `:word`
(`Check.elm:5129`). `call` keys are checked against the defun table UNION the typed
extern table, arity and parameter classes (J2, `Check.elm:5023`).

**The keyword is optional: a bare call, by name shape.** `Mod.name(args)` means
`call Mod.name(args)` (a Mid defun that may collect) and `name(args)` means
`rawcall name(args)` (a C symbol that cannot). The
discriminator is total — a Mid key is module-dotted, a C symbol is plain, and the two
tables cannot overlap (J15 refuses an `extern` declaration for a symbol that is
also a `rawcallArity` row — two tables for one symbol, `TestMain.elm:6215`).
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
| 7 | the `export` block, written in Osier type syntax at the module boundary | a header file | It is the *only* thing Osier can see of your module: a defun not exported is module-private, and an Osier `import` resolves only against the block. One line per exported defun. The grammar takes both the opaque class atoms (`val`, `word`, `float` — what the fixtures spell) and the Osier-style constructors and quantifiers (`Val Int`, `Word`, `Ref s`, `forall s. …`, `TestMain.elm:8494`); the projection to a mid-c class is `Check.elm:5100-5119`, and an unprojectable type reads as `:val`. |
| 8 | `defun` / `module` / `@flag` | `int f(..) { }` | `defun` takes a dotted key (a C identifier cannot contain `.`), and `module` names the namespace. `@flag`/`@!flag` are **checked** `#ifdef`s: two defuns with the same key and complementary guards, one active per flag set (J8), and every build arm is tested. |
| 9 | no `++` / `--` | `i++`, `--i` | Not a design stance, just absent: write `i = i + 1;`. `--x` is a loud reject that says so. (Removing the *spelling* costs nothing; the semantics it hides — an extra load/store and a result value — are worth seeing.) |
| 10 | **J12: no pointer arithmetic** | `p + 1`, `p[i]` scaling | Address math must happen on a `word` binder, so no context-dependent scaling exists anywhere. See §2.1 for the exact rule. |
| 11 | `val` is not let-bindable as a `float` | `double x = ...` | A float word is not a nameable value in the lowering: `float x = ..;` is a J1 reject ("recompute the float expression at each use, or bind it boxed with `mkflt`"). A float **parameter** is fine. |
| 12 | spaces, never tabs | tabs are fine | The whitespace set is space, `\n`, `\r`; a tab is a loud parse reject. |

### 2.1 The J12 pointer rule, exactly as the checker states it

From `osier-compiler/src/Mid/RtLang/Check.elm:217-232` (the J-rule summary) and `:5793`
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

Rows: `TestMain.elm:6364` (the arithmetic firewall), `:6374`/`:6376`/`:6378` (the three
reject directions).

So the C idiom `p + 1` becomes:

```
word w = [word](p);      // *T -> word, legal
word w2 = w + 8;         // word math
*St q = [*St](w2);       // word -> *T, the source-spelled view
```

or, for a real array, `p[i]`.

---

## 3. The three contracts (and the fourth that is designed, not enforced)

A type check cannot carry these. They are `plan.md` §2.5's interface contracts, and they
are what makes handing an Osier value to a `.mid` module sound.

**1. ROOTING.** A `val` argument is a GC reference. It must survive the callee's
allocations, and it must not be stashed where the collector cannot see it. The mid-c frame
machinery roots what is in a `val` binder or a `withroots` list; a `val` copied into a
`word` or a `rawcall`-allocated buffer is **not** rooted and may move. If you keep one
across an allocating `call`, root it.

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
effects stay contained. The grammar carries the marker (`TestMain.elm:8523`); the Osier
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
| a `rawAbi` (all-word-class) defun whose tail is an `if` joining two word branches | `qbe: raw-abi defun tail If joins two word-returning branches (a word-valued join is not lowered — one branch must be a self-tail recur)` (`Mid/Qbe/Lower.elm:3901`) | give one arm a `recur` self-tail, or make the defun value-ABI by having one `val` in its signature |
| an Osier call to a key your `.mid` did not export | `err type error at 4:5: unknown name: T8.priv` | add the `export T8.priv : val -> val` line — an unexported defun is module-private |
| an export naming a key with no defun | `key 'T7.pub' names no defun in the module` + hint `every export must name an existing defun — fix the key, or add the defun it claims` / `-- EXPORT` | fix the key or add the defun |
| an export whose arrow count disagrees with the defun | `key 'X.f' declares arity 2 but the defun has arity 1` | make the arrow list match the parameters |
| `--x` | `` `mid-c has no `--`: write `x = x - 1` `` | `x = x - 1;` — and `-x` alone IS unary minus now (`TestMain` row ``S4 `--x` REJECTS naming the fix (`x = x - 1`): the guard runs BEFORE the token read, so a C-prior's decrement can never silently read as a double negation``) |
| `x++` | a syntax problem at the `+` (there is no `++` token; `+` is a binary operator) | `x = x + 1;` |
| `p + 1` on a pointer | `J12: pointer arithmetic on '+': address math must happen on a word binder` + hint `bind word w = p; first — struct-scaled math happens only through p[i]` | `word w = [word](p); ... w + 1` or `p[i]` |
| a `call` to a key that is no defun and no extern of this program | `call target 'Rt.noSuchKey' resolves to no defun and no extern` + hint "spell an existing key, or declare the callee/`extern` in this module" / `-- Dang.f: J2` | check the module name, the export block, and the spelling |
| `rawcall` with the wrong number of arguments | a J3 arity reject naming the symbol and the expected count | match the `rawcallArity` row or your `extern` declaration |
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
(`TestMain.elm:6215`).

Citations for the shapes in the example: `rawcall getpid()` — `TestMain.elm:5333`,
`:5496`, fixture `tools/qbe/fixtures/user-mid-rtcall.mid`; the `extern` prototype and its
width table — `TestMain.elm:6121`, fixture `tools/qbe/fixtures/ffiw-i32.mid:30`;
`payload`/`mknum` —
`TestMain.elm:9100` (the J1 builtin-class row) and fixture `tools/qbe/fixtures/Wsum.mid:57-65`; a word
loop with a reassigned binder — `osier-compiler/runtime.mid:10416-10421`; the export
block — `TestMain.elm:8470`, `:8560`; the Osier `import` of a `.mid` — fixture
`tools/qbe/fixtures/importmid.elm` and `tools/qbe/fixtures/user-mid.elm` (which resolves
`UserMid` with no `import` line at all, because a `.mid` passed as an explicit source is
globally visible).

---

## 6. What is NOT in the language

Do not write these; each is a loud reject, and each is here so that "the model tried it"
is a one-line answer rather than a mystery:

- **`+ - * / < >` on floats.** `f+ f- f* f/ f< f<= f> f>= f== f!=` only. No promotion, no
  overloading.
- **Tabs.** Space, `\n`, `\r` only.
- **`++` / `--`.**
- **A C function-header spelling for `defun`.** There is no valid C spelling for a
  module-qualified key.
- **Implicit conversion between `val`, `word`, `float`, `bool`.** One explicit step
  (`mknum`/`payload`/`[word](..)`/`[val](..)`).
- **Pointer arithmetic.** `word` binder first, or `p[i]`.
- **`goto`.** Break/continue have exactly two targets and the IL gives them structurally
  (`Parse.elm:263-272`).
- **A `float` struct field or a `float` array.** No raw-memory f64 load node exists
  (`TestMain.elm:12018`).
- **A narrow (`u8[256]`) array element.** Field widths only; a narrow array element is a
  loud reject (`Parse.elm:2070-2072`).
- **`i32`/`i64` as a variable type.** They are field widths and `extern` FFI widths; a
  local is `word`/`int`.

---

## 7. Where to look

| you want | read |
|---|---|
| the grammar, as the parser states it | `osier-compiler/src/Mid/RtLang/Parse.elm:1-330` |
| the judgments J1-J16 | `osier-compiler/src/Mid/RtLang/Check.elm:1-260` (J16, the `tailcall` terminator, is at `:3810`) |
| a real user module, smallest | `tools/qbe/fixtures/user-mid.mid` (14 lines) |
| a struct at the C boundary | `tools/qbe/fixtures/ffim-mem.mid` |
| the word ABI derived from a signature | `tools/qbe/fixtures/Wsum.mid` |
| rooting across a real collection | `tools/qbe/fixtures/Whost.mid` |
| the interface contracts | `plan.md` §2.5 |
| the runtime itself, 12.8k lines of mid-c | `osier-compiler/runtime.mid` |
