module Mid.RtLang.Parse exposing
    ( expression
    , parseBlock
    , parseDefun
    , parseExp
    , parseModule
    , parseProgram
    )

{-| Mid.RtLang.Parse — the surface-language parser for the runtime
(tier-2 plan, `handoff-osier-tier2-midlang-plan`, THE GRAMMAR).
The Mid-written runtime (`Mid.RtPrims` / `Mid.RtGc`, ~9k lines of
hand-numbered DSL builders) is being migrated onto a small C-like surface
text; this module turns that text into `Mid.RtLang.Ast` — the EXPRESSION
layer (T2) plus, since T3, the CONTAINER layer: statements, blocks,
defuns and the `@flag` guards.  The typechecker (J1-J10) follows with
T4/T5; the lowering with T6.  Nothing outside `TestMain` imports this
module yet — T7 wires the pipeline in, so the compiler's emitted behaviour
is unchanged until then (the corpus is the emit-inert oracle).

BACKEND-NEUTRAL (the `Mid.Rt` contract, Rt.elm:17-21): imports are
`Mid.RtLang.Ast`, the vendored `ParserFast`, and the `Parser` DeadEnd
error-surface stub.  No QBE type and no `Mid.Ir` type appears here.

NO LEXER PASS.  `ParserFast` is char-level, so tokenization and parsing
are one pass.  Its header warns about two things, and the grammar answers
both:

  * whitespace commits — the discipline here is "every token consumes its
    own trailing whitespace" (`spelled`, `atom`, `followedBySkipWhileWhitespace`),
    and every level's OPERATOR step is chosen by PEEKING the source
    (`opStep` reads 3 chars and dispatches on an exact table) instead of
    committing `symbol` attempts, so a non-match never leaves a committed
    state and the operator loops of `loopWhileSucceeds...` back up cleanly;
  * oneOf commit-on-first-match — `atom` dispatches by peeking one
    character, so alternatives are chosen, never raced.

THE PRECEDENCE TABLE (pinned, C convention; rows 1-10 all LEFT-associative,
row 0 RIGHT-associative — the C conditional's own associativity; the DSL
has no precedence because Elm nesting is explicit — this table is the
surface's only grouping rule besides parentheses):

    0  ?:            EIf           cond :val, branches AGREE on a class
    1  ||            EShortOr      val,val -> val
    2  &&            EShortAnd     val,val -> val
    3  |             EWordBin      word
    4  ^             EWordBin      word
    5  &             EWordBin      word
    6  == != f== f!= EWordCmp / EFltCmp
    7  < <= > >= f< f<= f> f>=
    8  << >> >>>     EWordBin      (>> is arithmetic, >>> zero-fill)
    9  + - f+ f-     EWordBin / EFltBin
    10 * / f* f/     EWordBin / EFltBin    (tightest)
    atom literals, names, call/rawcall/aggcall, builtins,
       if (c) {..} else {..}   EIfBlock   (T23 — an ATOM: the block-branch
       if expression, else REQUIRED and always a braced VALUE block; the
       statement/term `if` is a DIFFERENT path — `itemStepAt`'s own arm —
       and it is where C's `else if` chain lives, `elseifChain`)
       (expression), withroots [..] .., *p  (EDeref, prefix — postfix
       `->`/`[]` bind TIGHTER than it, the C convention),
       [T](e)  (ECast, B1 — an ATOM: the bracket in atom position is
       unambiguously a cast), sizeof(S) (ESizeof, B1), 'c' (a word
       byte, B1), &place (EAddrOf, B2 — a prefix in OPERAND position
       only, exactly like *p, so the infix `&` of row 5 is untouched),
       -x  (ENeg, midc-converge S4 — unary minus on a POSTFIX
       expression, so `-x->f` is `-(x->f)`; the `-` must TOUCH its
       operand, and `--` is a loud reject), (T)e  (ECast, midc-converge
       S3 — the C cast spelling, same target grammar as [T](e))
       postfix: ->f and .f (the SAME EField — Terra's alias, B2), [i],
       and the BARE CALL (midc-converge S2): `Mod.f(..)` is ECall
       `"Mod.f"` and `sym(..)` is EBareCall, resolved by the HEAD'S
       SHAPE (Uppercase-headed dotted = a Mid key, plain = a C symbol)

THE STATEMENT LAYER gained two forms in B2 (`itemStepAt`): an
Uppercase-leading statement is a STRUCT-VALUE binder (`S s;` /
`S s = { f = e; };` / `S s = other;`), and `x = e;` is the aggregate COPY
assignment (parsed for any name; Check refuses a non-struct destination,
since whether a name is a struct VALUE is a type judgment).  A DOTTED
token in expression position is read as its first segment plus one
postfix `.`-step per remaining segment (`firstSegment`) — the routing
change that let `.` into the grammar without touching the KEY charset
(`keyTokenAtOff` still reads `Rt.getpid` verbatim in the defun header and
in `call`), and the reason no accepted parse could move: a dotted
expression token was ALWAYS a loud reject before it.

A compare yields a BOOL (B1, plan Q2) — `TBool`, a checker-only class over
the 0/1 word; the parser produces exactly `EWordCmp`/`EFltCmp` and the
lowered `RawCmp`/`RawFltCmp` trees are UNCHANGED (the DSL's
`mkBool (cmpW ...)` boxing discipline is still spelled `mkbool(..)`).

SPELLING DECISIONS pinned here (each is a MEASURED grammar fact or a
deliberate, documented restriction):

  * `true`/`false` are BOOL LITERALS (`EBool`, B1) — at a `:val` position
    they box to the exact tree the old `mkbool(1)`/`mkbool(0)` sugar
    emitted, so nothing that spelled them moves a byte; `mknil` is a
    bare literal keyword (the plan lists it among the literals) — it takes
    no parentheses.
  * Whitespace is space, newline and carriage return ONLY — the vendored
    `skipWhileWhitespace` handles exactly those three; a tab is a loud
    reject.  The surface text (like the rest of this repo) uses spaces.
  * `//` to end of line is a COMMENT (M0), dropped at parse: nothing in
    `Mid.RtLang.Ast`, the checker or the lowerer sees it, and a comment
    never becomes a statement.  A comment IS whitespace — the local
    `skipWsCommentsFollowedBy` / `followedBySkipWsComments` replace the
    vendored whitespace combinators and skip it at EVERY whitespace-legal
    position (before/after a defun, between statements, after a statement,
    at end of file), so a comment also serves as a REQUIRED separator
    between two tokens (`defun //c\nRt.f(..)`).
    THE ONE RESTRICTION: a comment may not ABUT a bare token — a `//`
    whose immediately preceding character is a token character
    (`[A-Za-z0-9_.]`, `isTokenChar`) is NOT a comment.  So `a //c`, `;//c`
    and `)//c` are comments, while `a//b` is `a`, then the `/` operator,
    then `/b` in operand position — a LOUD parse error, never a silent
    truncation of `a` to `a`.  This is what keeps the token readers (whose
    KEY charset includes `/`) authoritative: a `//` inside a would-be key
    is read as part of the token and rejected by key validation, never
    truncated.  A `//` inside a string literal is string content —
    `stringChunkAt` never consults the skipper.  The newline that ends a
    comment stays (it is whitespace the vendored skipper already handles),
    so line/column numbers keep their meaning.
  * Float operators are `f+ f- f* f/`, float compares `f< f<= f> f>= f== f!=`.
    They are recognized ONLY in operator position, and the f itself must
    be AT the operator position — the token reader has already eaten a
    name's leading `f`, so `x f+ y` is a float add while `f+3` lexes as
    the variable `f` plus 3, and `f<3` is `f < 3` (a word compare).
    Spaces decide; a class confusion left over is T4's loud reject.
  * Negative literals (T8b) AND unary minus (midc-converge S4): a `-`
    IMMEDIATELY followed by digits in operand position is one negative
    number literal (`-2` is `EInt -2`, NOT `0 - 2` — `Rt.close` tests a
    result against `Lit (LNumber -2)` and only a literal node is that
    tree).  A `-` in INFIX position is still binary subtraction
    (`x - 2`), and `-` touching anything ELSE is UNARY MINUS on the
    postfix expression to its right (`ENeg`), which the lowerer emits as
    the sub-with-zero of the operand's class.  The adjacency rule is kept
    for both: a `-` that touches nothing (`- 2`, a bare `-`) is a loud
    reject, and that same whitespace rule is what keeps `x -2` (an
    operator followed by a positive literal) and `f-3` (the variable `f`
    minus 3) parsing exactly as before.  `--` is checked BEFORE the token
    read and is a loud reject naming the fix (`x = x - 1`): mid-c has no
    increment/decrement, so a C-prior's `--x` must never read as a double
    negation.
  * Bare calls (midc-converge S2): a name followed by `(` is a CALL, and
    the NAME SHAPE decides which: an Uppercase-headed dotted head
    (`Mod.f(..)`) is the `call Mod.f(..)` key, a plain head (`sym(..)`) is
    the `rawcall sym(..)` symbol.  A lowercase-headed dotted name is NOT a
    call head (`s.f(1)` is a field selection followed by a paren, a loud
    reject), a builtin keeps its own parens (`mknum(x)`), and `aggcall`'s
    fn slot is exempt (`atomNoCall`) because its `(` is the ARGUMENT list.
    The checker adds ONE rule the spelled form must not get: a bare head
    naming a LOCAL BINDER is a loud reject (the surface does not say which
    table it means).  Every one of these shapes was a loud reject before,
    so no accepted parse moves.
  * Bare casts (midc-converge S3): `(T)e` is a cast when the parens hold a
    cast target (`castTargetType` — the SAME grammar `[T](e)` accepts) AND
    an atom starts right after them; otherwise the parens are the grouping
    they always were.  The operand-start gate EXCLUDES `-`, `*`, `&` and
    `[` deliberately: those are also infix operators (or the postfix
    index), so admitting them would re-read the ACCEPTED `(word) - 1` /
    `(word) * p` / `(word) & p` / `(word)[0]` (a variable named `word`) as
    a cast of a negation/deref/address-of/index.  C draws the line the
    same way: `(T)[0]` is not a cast there either.
  * `?:` (T9b) is the VALUE JOIN in expression position — row 0, the
    loosest binding, so `a || b ? c : d` reads `(a || b) ? c : d` and a
    call argument's comma still splits `f(x ? y : z, w)` in two (the
    comma is no operator's token).  It is RIGHT-associative (C
    convention): the THEN branch is parsed at the FULL expression level
    (so `a ? b ? c : d : e` nests in the middle — `?:` consumes its own
    `:`, making the two-colon shape unambiguous) and the ELSE branch
    re-enters the `?:` level (so `a ? b : c ? d : e` nests right).  It is
    deliberately the ONLY surface spelling: no `if (c) { e1 } else { e2 }`
    in expression position — `if` is a legal plain VARIABLE there today,
    the statement `if` keeps its block-position dispatch untouched, and no
    measured Rt body needs a second spelling.  `?` and `:` are neither
    token nor key characters, so the expression lexer is untouched and no
    existing parse moves (a `?` after an expression was a parse error
    before this level existed).
  * Key charset (T8b): keys are read ONLY in key positions — the defun
    header and a `call` name — by `keyTokenAt`, whose charset adds
    `- + = < >` to the general token's `[A-Za-z0-9_.]`, plus `@` (T12 —
    `Rt.@p` is a real key and the guard parser only ever sees `@` BEFORE
    the `defun` keyword, so a key-position `@` is unambiguous), plus
    `* / ?` (T20 — `Rt.*`, `Rt./`, `Rt.f/` and the four `?` tag-predicate
    keys are real keys; `?` is safe because keys are read only in the two
    key positions, both followed by `(`, so the expression lexer — and the
    `?:` join it owns — is untouched).  The nine added characters are
    MEASURED over the real `Rt.*` key set
    (`Rt.write-byte`, `Rt.exec-run`, `Rt.address->`, `Rt.<-address`,
    `Rt.@p`, `Rt.=`, `Rt.+`, `Rt.-`, `Rt.>=`, `Rt.<=`, `Rt.>`, `Rt.<`,
    `Rt.shen.str->bytes`, `Rt.*`, `Rt./`, `Rt.f/`, `Rt.number?`,
    `Rt.string?`, `Rt.cons?`, `Rt.empty?`); the expression
    lexer is UNCHANGED, so a body's `-` is still binary minus and an
    unspaced `x-2` still lexes as subtraction.  The three ambiguities this
    creates are pinned by the rules themselves: a key ending `->` stops at
    the `(` the header requires next (so `defun Rt.address->(..) -> ..`
    keeps its arrow); `=` is a key char but a body's `ty x = e;` bind and
    `==` compare are read by the expression layer, not the key reader; and
    a key never crosses whitespace, so `call Rt.write - byte(..)` is a
    loud `expected (` reject, never a key+subtraction.  `isValidKey`'s
    shape rule accepts every measured shape (segments may be pure symbols,
    start with `<`, end with `>`, carry an inner `->`); resolution is
    still J2's (`Rt.` prefix + the defun/extern tables).
  * String literals are ASCII (32..126, no raw newline) with escapes
    `\n \t \r \0 \" \\`; anything else is a loud reject.  The runtime
    interns bytes, and every DSL string is ASCII today.
  * Integer literals accept decimal and `0x` hex, under the vendored
    parser's exactness rules (<= 2^53, no leading zeros); floats accept
    the vendored float forms (`1.5`, `1e3`, `1.5e-3`).
  * `payload(v)` / `payload32(v)` are shorthand for index 0; the index
    slot of `payload`/`payload32`/`tagis` is an INTEGER LITERAL token,
    because `RawPayload.word` / `RawTagIs.tag` are constants inside the
    lowered node (Ast's header) — a computed index is unrepresentable, so
    the parser rejects it rather than emitting an AST that cannot lower.
  * `call` takes the full dotted Rt key (`call Rt.getpid(..)`); `rawcall`
    a C-style symbol (no dots); `aggcall` a `ret`/`val` shape then a
    primary fn expression then its argument list (0 uses today; shape
    pinned for stage-6).
  * The parser is ARITY-BLIND except for those literal slots: argument
    counts and classes are the T4 checker's judgments (J1/J2/J3), read
    from `Ast.builtinClass` / `Ast.rawcallArity`.
  * `withroots [ids] { block }` — the `[ids]` list (T2) and the block
    body (T3) meet in `withrootsExp`; the form's value is the block's
    terminator.

THE CONTAINER LAYER (T3).  `program := defun*`,
`defun := ['@'flag | '@!'flag]{1+} 'defun' Key '(' [id ':' ty {',' id ':' ty}] ')'
'->' ty block`, `block := stmt* term`, `stmt := ty id '=' exp ';' | exp ';' |
'if' (exp) block ['else' (block | if-chain)]`, `term := 'return' exp ';' |
'recur' '(' [exps] ')' ';' | 'if' (exp) block ['else' (block | if-chain)]`,
where `if-chain` is this same `if` production (C's `else if`; PARSER SUGAR —
`elseifChain` desugars it to `else { if … }`, the nested spelling's exact AST,
so the checker/lowerer never see it) — the plan's
grammar, verbatim, with the guard slot generalized to a CONJUNCTION (T10:
the `{1+}` — RtPrims' eqDefun varies by `rec` AND `eqPtrFast`, so `Rt.=`
needs `@rec @eqPtrFast`; guardsHold folds the list, J8 counts whole-list
holds per key, and a one-guard defun parses exactly as before).  The
mechanism points, each MEASURED off the vendored
parser's commit semantics:

  * A block is a FOLD over `Item = IStmt | ITermEnd`
    (`loopWhileSucceedsOntoResultFromParser`), then `validate`: exactly one
    terminator, and NOTHING after it (a statement smuggled past the term
    would be silently dropped or reordered by the fold — that state is a
    loud reject, never a silent fold).  `return`/`recur` arms produce
    `ITermEnd`; `word/float/val` arms produce `SBind`; any other token
    starts an effect statement.
  * The `if` SIf/TIf ambiguity resolves by PEEKING after the if has
    parsed: if `}` follows, the if was the block's terminator (`TIf`);
    otherwise it was a mid-block statement (`SIf`).  Both peek arms
    SUCCEED — the decision must never be a failed `map2` second slot,
    because `map2` promotes even a non-committed failure to committed
    (that promotion is also how `commit` works, below).
  * Handbacks.  The fold's loop stops only on a NON-committed failure
    (`problem` is exactly that), so the tokens that mean "this block's
    statement list is over" — a stray `else` (the enclosing `if` already
    took its else), the next `defun`, `}`, `@`, end of input — are
    non-committed handbacks, never parse errors.
  * `commit` — after a dispatch has matched (`if` seen, `@` seen), every
    continuation failure is a REAL error and must be reported as one;
    `commit parser = map2 (\\_ r -> r) (succeed ()) parser` uses the map2
    promotion to turn the parser's non-committed failure loud.  `if`
    without parentheses is THE example: without it, the if-arm would
    silently hand back and the block would report a misleading
    missing-terminator error.
  * RESERVED at statement/defun positions: `word float val bool if return
    recur tailcall else defun while do for break continue` (dispatch reads them
    first — a statement cannot START with one of them as an expression).  Inside expressions T2's
    rules are unchanged EXCEPT T23's `if`, which is now the block-branch
    if EXPRESSION's keyword (an `if` token in expression position parses
    `if (c) {..} else {..}` — it is no longer a legal plain variable
    there; a surface BINDER may still be NAMED `if` at declaration but
    cannot be read as an expression).  Binder SPELLING is otherwise
    unchecked here (any plain name) — names are the checker's judgments
    (J5).
  * `recur` is a TERM only, per the plan (L4): a mid-block `recur`
    becomes a second terminator and the exactly-one-terminator reject
    fires; the loop-state-completeness judgment on it is T5's (J4).
  * `tailcall val <target>(words..);` (U1, handoff apply-chain) is a TERM
    of the same kind, and the DSL's SECOND cross-defun tail form (`recur`
    is the self-tail): it produces NO value and ends the block, so
    `itemReduce` refuses anything after it exactly as it does after
    `return`.  Its target is a `rawsym("sym")` extern or a `Mod.name` key,
    its shape keyword is `val`/`ret` (the CHECKER admits `val` only in v1),
    and its arguments are read by the ordinary expression parser — the
    word-class judgment is the checker's J16, not this parser's.

B4 — the LOOP FORMS (`while`/`do`-`while`/`for`/`break`/`continue`) — and
the ONE grammar relaxation they took:

  * `while (c) B`, `do B while (c);` and `for (init; c; step) B` are
    STATEMENTS (control falls through them into the rest of the block);
    `break;`/`continue;` are TERMS (they end the block, like `return`).
  * A LOOP BODY MAY OMIT ITS TERMINATOR: `while (c) { x = x + 1; }` is a
    loop body whose fall-through means "next iteration".  Everywhere else
    the exactly-one-terminator rule stands (`blockInner`'s `validate`); the
    loop-body variant (`loopInner`) accepts a MISSING terminator and
    synthesizes `TContinue` for it, so the invariant the checker and
    lowerer read — every `Block` HAS a terminator — is untouched.  Without
    this the language would demand a trailing `continue;` in every loop,
    which is not C and reads as a wart.
  * `goto` is NOT in this grammar and will not be added: break/continue need
    exactly two targets (loop top, loop exit) and `Mid.Ir`'s `Loop` node
    gives them structurally; a general `goto` would need label-addressable
    blocks across an arbitrary defun, a second block namespace in the IL,
    and the term-discipline (J7) would have to admit it — for zero measured
    customer (plan Q6).  The argument is recorded HERE so a later port
    cannot smuggle it in as a "small addition".

MID-LANE HAZARD (MEASURED, Rt.elm:531-545): the selfhost front end
resolves let binders strictly in order, so every helper here — including
the mutually recursive ones (`atom` ⇄ `expression` through `parenExp`) —
is a TOP-LEVEL definition, never let-bound.  The recursion closes through
`atomAt`'s function body, which Elm accepts for top-level definitions;
T3's cycles (`block` ⇄ `itemStep` ⇄ `ifTail`, `defun` ⇄ `block`) close the
same way, through top-level function bodies only.
The selfhost's CORE surface is also narrower than elm/core (MEASURED,
Lower/Resolve.elm's dotted rows): this module uses only `String.slice /
toList / any / startsWith / length / fromInt / join`, `Char.isAlpha /
isDigit / isAlphaNum / isUpper / isLower / toCode`, `List.map / singleton /
reverse`, `Dict.get / fromList` — no `String.uncons / left / split / contains`,
and — per the O(n) invariant in the token-plumbing section — NO
`dropLeft` anywhere (the pre-fix form, an O(n^2) scanner).

-}

import Dict exposing (Dict)
import Mid.RtLang.Ast exposing (AggShape(..), ArrayInit(..), Block, Builtin(..), Decl(..), Defun, Effect(..), EnumEntry, Exp(..), Export, ExportSig, FfiParam, FfiSig, FfiTy(..), Field, Flag(..), FlagGuard(..), FltBinOp(..), FltCmpOp(..), Header, Located, Module, OTy(..), PTy(..), Param, Program, SizeTarget(..), Stmt(..), StructInit(..), StructMember(..), TailTarget(..), Term(..), Type(..), WordBinOp(..), WordCmpOp(..), builtinName, splitLines)
import Mid.RtLang.Error as Error
import Parser exposing (DeadEnd, Problem(..))
import ParserFast



-- ============================ entry points ============================


{-| Parse one surface expression and require it to be the whole input.
The error is the lane's RENDERED `SYNTAX PROBLEM` (`Mid.RtLang.Error`) —
loud, with position, as the checker's errors are.
-}
parseExp : String -> Result String Exp
parseExp src =
    resultOfRun parseTarget src


{-| The shared whole-input run for every `parse*` entry: the value on a
full match, otherwise the RENDERED `SYNTAX PROBLEM` — banner, the rule
naming what the parser expected, a snippet with the position, the machine
footer (`parseError` builds it, `Mid.RtLang.Error.render` prints it).

The result stays a `String`: every `parse*` caller (`Mid.Rt`'s two lanes,
TestMain's rows) takes the rendered message and frames it itself — the lane
exits prefix `"err "`, which is the contract `run.js`/`qbe-mk.sh` read.
-}
resultOfRun : ParserFast.Parser res -> String -> Result String res
resultOfRun parser src =
    case ParserFast.run parser src of
        Ok res ->
            Ok res

        Err deadEnds ->
            Err
                (Error.render
                    { source = src, path = deadEndLabel deadEnds }
                    (parseError src deadEnds)
                )


{-| Parse a WHOLE PROGRAM (`defun*`) — `Mid.RtLang.Ast.Program`.
-}
parseProgram : String -> Result String Program
parseProgram src =
    resultOfRun programTarget src


{-| Parse a WHOLE `.mid` MODULE: the OPTIONAL header (module name + export
block) followed by `defun*` — `Mid.RtLang.Ast.Module`.  `load` uses this;
`parseProgram` stays the headerless defun-list form the checker/lowerer
rows feed.
-}
parseModule : String -> Result String Module
parseModule src =
    resultOfRun moduleTarget src


parseDefun : String -> Result String Defun
parseDefun src =
    resultOfRun defunTarget src


parseBlock : String -> Result String Block
parseBlock src =
    resultOfRun blockTarget src


{-| The whole-input parser behind `parseExp`: leading whitespace, the
expression, trailing whitespace; `ParserFast.run` enforces EOF.
-}
parseTarget : ParserFast.Parser Exp
parseTarget =
    followedBySkipWsComments expression


{-| The expression grammar's root (the `?:` value join — row 0, loosest:
see `ifExpLevel`), skipping leading whitespace.  Exported for T3, which
embeds expressions inside statements and blocks — everything here is
re-enterable at any position because the entry skip and the per-token
trailing skip compose.
-}
expression : ParserFast.Parser Exp
expression =
    skipWsCommentsFollowedBy ifExpLevel



-- ============================ precedence chain ============================


{-| Row 0 — the `?:` value join, binding LOOSER than `||` and TIGHTER than
a call argument's comma (which is no operator's token).  The level parses
its test at the `||` level, then PEEKS: a `?` commits the conditional
(then-branch = a full expression, `:` required, else-branch = this level
again — right-associative, C convention); no `?` and the test stands
alone.  The peek is `offsetSourceAndThen` on the position AFTER the test
(the `ifItem` pattern), so a non-match never leaves a committed state.
-}
ifExpLevel : ParserFast.Parser Exp
ifExpLevel =
    ParserFast.map2
        (\test tail -> tail test)
        orLevel
        ifExpTail


ifExpTail : ParserFast.Parser (Exp -> Exp)
ifExpTail =
    ParserFast.offsetSourceAndThen ifExpTailAt


ifExpTailAt : Int -> String -> ParserFast.Parser (Exp -> Exp)
ifExpTailAt offset src =
    if ByteString.slice offset (offset + 1) src == "?" then
        spelled "?"
            (ParserFast.map2
                (\thn els test -> EIf test thn els)
                expression
                (spelled ":" ifExpLevel)
            )

    else
        succeed identity


{-| `binaryLeft step operand` — a LEFT-associative operator loop: parse
`operand`, then while an operator of this level matches, fold
`mk lhs rhs` over the accumulated left side.  A non-matching step ends
the loop without consuming (the peek dispatch fails non-committed); a
step that MATCHED its operator but then lost its operand is a hard
committed error (`1 +` never silently re-associates).
-}
binaryLeft : ParserFast.Parser (Exp -> Exp) -> ParserFast.Parser Exp -> ParserFast.Parser Exp
binaryLeft step operand =
    ParserFast.loopWhileSucceedsOntoResultFromParser
        step
        operand
        applyLeft
        identity


applyLeft : (Exp -> Exp) -> Exp -> Exp
applyLeft f lhs =
    f lhs


{-| One operator level's step: peek 3 chars (the longest operator is 3:
`>>>`, `f<=`, `f==`), dispatch on an exact longest-first table, and on a
match consume the operator, the whitespace after it, and the (tighter)
right operand.  The third table field is a banned continuation char for
the cross-level maximal-munch pairs: `&` must not eat the first `&` of
`&&`, `|` of `||`, `<` of `<<`, `>` of `>>`/`>>>` (within one level the
longest-first table order already handles `<=`/`<`, `f<=`/`f<`, `>>>`/`>>`).
-}
opStep : List ( String, Exp -> Exp -> Exp, String ) -> ParserFast.Parser Exp -> ParserFast.Parser (Exp -> Exp)
opStep table operand =
    -- runs for EVERY operand at EVERY precedence level (the binaryLeft
    -- chain is ~11 levels deep), so the peek must be O(1): a 3-char slice
    -- at the offset, never a `dropLeft` of the tail (that would copy the
    -- remaining input once per level per token -> O(n^2) over the file)
    ParserFast.offsetSourceAndThen
        (\offset src -> opAt table operand (ByteString.slice offset (offset + 3) src))


opAt : List ( String, Exp -> Exp -> Exp, String ) -> ParserFast.Parser Exp -> String -> ParserFast.Parser (Exp -> Exp)
opAt table operand peek3 =
    case table of
        [] ->
            -- a non-operator ends the loop without consuming; this problem
            -- is discarded by `loopWhileSucceeds...` and never reported
            ParserFast.problem "expected an operator"

        ( sym, mk, banned ) :: rest ->
            if
                ByteString.startsWith sym peek3
                    && not (banned /= "" && ByteString.startsWith banned (ByteString.slice (ByteString.length sym) 3 peek3))
            then
                opStepArm mk sym operand

            else
                opAt rest operand peek3


opStepArm : (Exp -> Exp -> Exp) -> String -> ParserFast.Parser Exp -> ParserFast.Parser (Exp -> Exp)
opStepArm mk sym operand =
    ParserFast.symbolFollowedBy sym
        (skipWsCommentsFollowedBy
            (ParserFast.map (\rhs lhs -> mk lhs rhs) operand)
        )


orLevel : ParserFast.Parser Exp
orLevel =
    binaryLeft (opStep shortOrTable andLevel) andLevel


andLevel : ParserFast.Parser Exp
andLevel =
    binaryLeft (opStep shortAndTable bitOrLevel) bitOrLevel


bitOrLevel : ParserFast.Parser Exp
bitOrLevel =
    binaryLeft (opStep bitOrTable bitXorLevel) bitXorLevel


bitXorLevel : ParserFast.Parser Exp
bitXorLevel =
    binaryLeft (opStep bitXorTable bitAndLevel) bitAndLevel


bitAndLevel : ParserFast.Parser Exp
bitAndLevel =
    binaryLeft (opStep bitAndTable eqLevel) eqLevel


eqLevel : ParserFast.Parser Exp
eqLevel =
    binaryLeft (opStep eqTable relLevel) relLevel


relLevel : ParserFast.Parser Exp
relLevel =
    binaryLeft (opStep relTable shiftLevel) shiftLevel


shiftLevel : ParserFast.Parser Exp
shiftLevel =
    binaryLeft (opStep shiftTable addLevel) addLevel


addLevel : ParserFast.Parser Exp
addLevel =
    binaryLeft (opStep addTable mulLevel) mulLevel


mulLevel : ParserFast.Parser Exp
mulLevel =
    binaryLeft (opStep mulTable postfixLevel) postfixLevel


{-| The POSTFIX level (U1, midlang-u1): `atom` then zero or more postfix
operators — `->f` (field read, `EField`) and `[i]` (index read,
`EIndex`).  It sits BELOW every binary operator (it is `mulLevel`'s
operand), so `p->f + 1` reads `(p->f) + 1`, `p[i] * q` reads `(p[i]) *
q`, and a `p[i]` inside an argument list or a `p->f` in an initializer
slot composes without swallowing anything.  The step PEEKS two chars
(`offset` is already at the next non-whitespace char — each token
consumes its trailing whitespace), so a non-postfix `-`/`[` never leaves
a committed state and the enclosing `binaryLeft` ends cleanly.

THE `->` TRAP (the plan's named risk): `->` lexes as `-` then `>` in
expression position (the expression token reader's charset has no `-`),
and is recognized HERE, in POSTFIX position only.  Keys keep their own
`->` (`Rt.address->`) because keys are read ONLY in key positions
(`keyTokenAtOff` — the defun header and `call`), never through this
level; the defun header's `-> ty` arrow is consumed by `defunTail` after
the params, also never here.  A `-` NOT followed by `>` (a subtraction,
`x - 2` / `x -2`) hands back non-committed and the `addLevel` operator
consumes it exactly as before.

THE `.` STEP (B2, plan Q3/R2) — Terra's field selection, an ALIAS of the
landed `->`: `p.f` on a `*S` derefs once (the same `EField` node, so the
same `wload(p, off)` tree), `s.f` on a struct VALUE is the value case, and
`p->f` keeps its own arm byte-for-byte.  The routing is the plan's named
non-additive change and it is confined to NON-KEY positions: keys are read
by `keyTokenAtOff` (dots kept verbatim — `call Rt.getpid(..)`), and in
expression position a dotted token is now read as its FIRST SEGMENT by
`nameAtom` plus one `.`-step per remaining segment (`Chase.firstSegment`
below).  Nothing that parsed before moves: a dotted name in expression
position was ALWAYS a loud reject ("a dotted name is only valid as a
`call` key"), so no accepted parse can contain one — the corpus
byte-identity gate (`tools/osier-corpus-ssa.sh`) is the proof and the
exact-AST rows pin the key side.
-}
postfixLevel : ParserFast.Parser Exp
postfixLevel =
    binaryLeft postfixStep atom


postfixStep : ParserFast.Parser (Exp -> Exp)
postfixStep =
    ParserFast.offsetSourceAndThen postfixStepAt


postfixStepAt : Int -> String -> ParserFast.Parser (Exp -> Exp)
postfixStepAt offset src =
    case ByteString.slice offset (offset + 2) src of
        "->" ->
            spelled "->" (ParserFast.map (\f lhs -> EField lhs f) postfixFieldName)

        _ ->
            case ByteString.slice offset (offset + 1) src of
                "." ->
                    spelled "." (ParserFast.map (\f lhs -> EField lhs f) postfixFieldName)

                "[" ->
                    spelled "["
                        (ParserFast.map2
                            (\idx _ lhs -> EIndex lhs idx)
                            expression
                            (spelled "]" (succeed ()))
                        )

                "(" ->
                    -- midc-converge S2: the CALL spelling is decided at the
                    -- ATOM (a plain name or an Uppercase-headed dotted name
                    -- followed by `(`), so a `(` that reaches this level
                    -- follows a VALUE — a field selection (`s.f(1)`), a
                    -- literal, a parenthesized expression.  mid-c has no
                    -- first-class functions, so that is a loud reject with
                    -- the two spellings a reader can use.  COMMITTED: a bare
                    -- `problem` here is the loop's terminator (the step's
                    -- non-committed failure is how `1 + 2` ends at the `+`),
                    -- which would silently end the expression and report the
                    -- leftover `(` instead.
                    commit
                        (ParserFast.problem
                            "a value is not callable — a call's head is a plain name (`sym(..)`, a C symbol) or an Uppercase module head (`Mod.f(..)`)"
                        )

                _ ->
                    ParserFast.problem "expected a postfix operator (`->`, `.` or `[`)"


{-| The FIELD NAME after a postfix operator: the first segment of the
token at the offset, consumed alone so a following `.g` is the NEXT
postfix step (`p->f.g`, `s.inner.f`).  The last segment's spelling is
consumed by the step after it — which is why the reader stops at the dot
instead of demanding a dot-free token: `surfaceName` (which does demand
one) stays the reader for binder/field DECLARATION positions, where a dot
is still a syntax error.
-}
postfixFieldName : ParserFast.Parser String
postfixFieldName =
    ParserFast.offsetSourceAndThen postfixFieldNameAt


postfixFieldNameAt : Int -> String -> ParserFast.Parser String
postfixFieldNameAt offset src =
    case tokenAtOff offset src of
        Just ( tok, _ ) ->
            case firstSegment tok of
                Just seg ->
                    spelled seg (succeed seg)

                Nothing ->
                    ParserFast.problem ("expected a field name, found `" ++ tok ++ "`")

        Nothing ->
            ParserFast.problem ("expected a field name, found `" ++ ByteString.slice offset (offset + 1) src ++ "`")


{-| The part of a token BEFORE its first dot — a peek, no state advance
(the caller re-consumes it with `spelled`).  `Nothing` when the token
starts with the dot (no name to select from).  O(n) in 1-char slices, the
module's stated cost discipline; `String.split` is deliberately NOT used
(the selfhost front end rejects it — MEASURED, the S2 freeze).
-}
firstSegment : String -> Maybe String
firstSegment tok =
    let
        n =
            dotIndex 0 tok
    in
    if n < 0 then
        Just tok

    else if n == 0 then
        Nothing

    else
        Just (ByteString.slice 0 n tok)


dotIndex : Int -> String -> Int
dotIndex i s =
    case ByteString.slice i (i + 1) s of
        "" ->
            -1

        "." ->
            i

        _ ->
            dotIndex (i + 1) s


{-| The operator tables, longest-first within a level.  Every row is 1:1
with an `Ast` constructor (word binops / word compares / float binops /
float compares / the two short-circuit forms).
-}
shortOrTable : List ( String, Exp -> Exp -> Exp, String )
shortOrTable =
    [ ( "||", EShortOr, "" ) ]


shortAndTable : List ( String, Exp -> Exp -> Exp, String )
shortAndTable =
    [ ( "&&", EShortAnd, "" ) ]


bitOrTable : List ( String, Exp -> Exp -> Exp, String )
bitOrTable =
    [ ( "|", EWordBin WBitOr, "|" ) ]


bitXorTable : List ( String, Exp -> Exp -> Exp, String )
bitXorTable =
    [ ( "^", EWordBin WBitXor, "" ) ]


bitAndTable : List ( String, Exp -> Exp -> Exp, String )
bitAndTable =
    [ ( "&", EWordBin WBitAnd, "&" ) ]


eqTable : List ( String, Exp -> Exp -> Exp, String )
eqTable =
    [ ( "f==", EFltCmp FEq, "" )
    , ( "f!=", EFltCmp FNe, "" )
    , ( "==", EWordCmp WCeq, "" )
    , ( "!=", EWordCmp WCne, "" )
    ]


relTable : List ( String, Exp -> Exp -> Exp, String )
relTable =
    [ ( "f<=", EFltCmp FLe, "" )
    , ( "f>=", EFltCmp FGe, "" )
    , ( "f<", EFltCmp FLt, "" )
    , ( "f>", EFltCmp FGt, "" )
    , ( "<=", EWordCmp WCles, "" )
    , ( ">=", EWordCmp WCges, "" )
    , ( "<", EWordCmp WClts, "<" )
    , ( ">", EWordCmp WCgts, ">" )
    ]


shiftTable : List ( String, Exp -> Exp -> Exp, String )
shiftTable =
    [ ( ">>>", EWordBin WShR, "" )
    , ( ">>", EWordBin WShAr, "" )
    , ( "<<", EWordBin WShl, "" )
    ]


addTable : List ( String, Exp -> Exp -> Exp, String )
addTable =
    [ ( "f+", EFltBin FAdd, "" )
    , ( "f-", EFltBin FSub, "" )
    , ( "+", EWordBin WAdd, "" )
    , ( "-", EWordBin WSub, "" )
    ]


mulTable : List ( String, Exp -> Exp -> Exp, String )
mulTable =
    [ ( "f*", EFltBin FMul, "" )
    , ( "f/", EFltBin FDiv, "" )
    , ( "*", EWordBin WMul, "" )
    , ( "/", EWordBin WDiv, "" )
    ]



-- ============================ atoms ============================


{-| An atom, entered at a non-whitespace character (every token before it
consumed its trailing whitespace).  Dispatches by peeking one character:
deterministic, no oneOf races.
-}
atom : ParserFast.Parser Exp
atom =
    ParserFast.offsetSourceAndThen (atomAt True)


{-| The atom WITHOUT the bare-call arm — `aggcall`'s fn slot, whose `(` is
the ARGUMENT list and not a call.  `aggcall ret f(a)` parsed as
`EAggCall ret (EVar "f") [a]` before the bare-call spelling existed and
still does; only the rest of the grammar gained `f(a)`.
-}
atomNoCall : ParserFast.Parser Exp
atomNoCall =
    ParserFast.offsetSourceAndThen (atomAt False)


atomAt : Bool -> Int -> String -> ParserFast.Parser Exp
atomAt allowCall offset src =
    case ByteString.slice offset (offset + 1) src of
        "(" ->
            -- midc-converge S3: `(T)e` is a CAST when the parens hold a
            -- cast target and an atom follows; otherwise this is the
            -- grouping paren it always was.
            parenOrCastExp

        "\"" ->
            stringLit

        "'" ->
            charLit

        "[" ->
            castExp

        "-" ->
            negAtom offset src

        "*" ->
            derefExp

        "&" ->
            addrOfExp

        "" ->
            ParserFast.problem "expected an expression, found end of input"

        c ->
            if isTokenStart c then
                tokenAtom allowCall offset src

            else
                ParserFast.problem ("expected an expression, found `" ++ c ++ "`")


{-| `*p` — the prefix DEREF (U1, midlang-u1).  Entered at the `*` peeked
by `atomAt`, so it appears ONLY in operand position (an infix `*` is the
`mulLevel` operator, never this arm — `a * *p` is multiply-by-deref, the
operator then a fresh operand).  It applies to a POSTFIX expression (the
C convention: postfix binds tighter than the prefix `*`), so `*p->f` is
`*(p->f)`, `*p[i]` is `*(p[i])`, and `**p` nests.  `*p` reads `*word`
only (`wload(p,0)` at U3); any other pointee is U2's J13 reject.
-}
derefExp : ParserFast.Parser Exp
derefExp =
    ParserFast.map EDeref (spelled "*" postfixLevel)


{-| `&place` — the prefix ADDRESS-OF (B2, plan Q3).  Entered at the `&`
peeked by `atomAt`, so — exactly like the prefix `*` — it appears ONLY in
operand position: an infix `&` (`a & b`, bitwise and) is the
`bitAndLevel` operator and never reaches here, so `a & &b` is and-by-
address-of and `a & b` is unchanged.  It applies to a POSTFIX expression
(the C convention, same as `*p`), so `&s.f` is `&(s.f)` and `&p->f` is
`&(p->f)` — `&s.f.g` is `&((s.f).g)`.

What `&` is LEGAL on is `Check`'s judgment (the storage question, not a
grammar question): a struct value, or a struct field that is a word, a
pointer or a nested struct.  A scalar local, a parameter and a temporary
are loud rejects — see `Ast`'s `EAddrOf` note for the reasons.
-}
addrOfExp : ParserFast.Parser Exp
addrOfExp =
    ParserFast.map EAddrOf (spelled "&" postfixLevel)


{-| `(e)` — the grouping paren.  Entered at the `(` peeked by `atomAt`;
`expression` skips the whitespace after it, and its last token has already
consumed the whitespace before the `)`.
-}
parenExp : ParserFast.Parser Exp
parenExp =
    ParserFast.symbolFollowedBy "("
        (ParserFast.map2 (\e _ -> e)
            expression
            (spelled ")" (succeed ()))
        )


{-| THE `(` IN ATOM POSITION (midc-converge S3): a BARE CAST `(T)e` when
the parens hold a cast target and an atom starts right after them,
otherwise the grouping paren it always was.

The lookahead is NON-consuming and complete — `(`, the target, `)`, and
the operand's first character — so a `(word)` that is a grouped VARIABLE
(a binder may be named `word`) never commits to the cast arm and then
fails: the decision is made before anything is consumed, and `parenExp`
owns the other branch.  The operand-start gate is what makes that true:
`(word) + 1` is grouping (`+` starts no atom), `(word)x` is a cast.

The target is `castTargetType` — the SAME grammar `[T](e)` accepts — so
the two spellings cannot drift; the operand is a POSTFIX expression (the
C rule: `(word)x->f` is `(word)(x->f)`), exactly like the prefix `*`/`&`.
-}
parenOrCastExp : ParserFast.Parser Exp
parenOrCastExp =
    ParserFast.offsetSourceAndThen
        (\offset src ->
            case castParenAt offset src of
                Just _ ->
                    bareCastExp

                Nothing ->
                    parenExp
        )


{-| The lookahead's probe: `(` castTargetType `)` and then ONE peeked
character (past the whitespace the closing paren's `spelled` skips).  Run
over a BOUNDED slice of the source at the paren, so the scan is O(1)-ish
per paren (the module's O(n) discipline — no `dropLeft` of the tail) and
the answer is the parser's own, not a second transcription of the type
grammar.
-}
castParenProbe : ParserFast.Parser ( Type, String )
castParenProbe =
    spelled "("
        (ParserFast.map2 (\ty next -> ( ty, next ))
            castTargetType
            (spelled ")"
                (ParserFast.offsetSourceAndThen
                    (\o s ->
                        -- the peeked character IS the answer; the rest of the
                        -- BOUNDED slice is then consumed, because
                        -- `ParserFast.run` refuses a parser that leaves input
                        -- (it is a whole-string runner, MEASURED: an
                        -- unconsumed tail answers `ExpectingEnd`).
                        ParserFast.symbol (ByteString.slice o (ByteString.length s) s)
                            (ByteString.slice o (o + 1) s)
                    )
                )
            )
        )


castParenAt : Int -> String -> Maybe Type
castParenAt offset src =
    case ParserFast.run castParenProbe (ByteString.slice offset (offset + 64) src) of
        Ok ( ty, next ) ->
            if isCastOperandStart next then
                Just ty

            else
                Nothing

        Err _ ->
            Nothing


{-| The operand-start gate: the characters `atomAt` dispatches an atom on,
MINUS the four that are ALSO operators/selectors in a position after `)`
(`-`, `*`, `&`, `[`).  That exclusion is deliberate: `(word) - 1`,
`(word) * p`, `(word) & p` and `(word)[0]` are ACCEPTED parses today (a
variable named `word`, subtracted/multiplied/and-ed/indexed), and a gate
that admitted them would re-read those trees as a cast of a
negation/deref/address-of/index — a silent change of meaning the corpus
cannot see (no such site exists in `runtime.mid`).  Spell the cast of one
of those operands `(word)(-1)` / `(word)(*p)` / `(word)(x[0])` /
`[word](...)`.  C agrees: `(T)[0]` is not a cast there either.
-}
isCastOperandStart : String -> Bool
isCastOperandStart s =
    case s of
        "-" ->
            False

        "*" ->
            False

        "&" ->
            False

        "[" ->
            False

        "" ->
            False

        c ->
            c == "(" || c == "\"" || c == "'" || isTokenStart c


{-| `(T)e` — the bare cast, committed only after `castParenAt` said yes.
-}
bareCastExp : ParserFast.Parser Exp
bareCastExp =
    ParserFast.map2 (\ty inner -> ECast ty inner)
        (spelled "(" (ParserFast.map2 (\ty _ -> ty) castTargetType (spelled ")" (succeed ()))))
        postfixLevel


{-| A token-shaped atom: number literal or name.  The token read is pure
(`tokenAtOff` — a peek, no state advance); the chosen continuation
re-consumes it with an exact `symbol` match, so the state advance stays
inside the library.

midc-converge S2: a name followed by `(` is the BARE CALL spelling, and
the shape of the NAME decides which call it is — `Mod.f(..)` (an
Uppercase-headed dotted key) is `call Mod.f(..)`, a plain `sym(..)` is
`rawcall sym(..)`.  A lowercase-headed dotted name is NOT a call head
(`s.f(1)` is a field selection followed by a paren — a loud reject), and
the words `nameAtomBase` owns keep their precedence: a builtin consumes
its own parens (`mknum(x)`), a keyword takes none (`mknil`) or its own
(`sizeof`, `if`, `call`/`rawcall`/`aggcall`/`withroots`).
-}
tokenAtom : Bool -> Int -> String -> ParserFast.Parser Exp
tokenAtom allowCall offset src =
    case tokenAtOff offset src of
        Nothing ->
            -- unreachable: `atomAt` only gets here after a token-start peek
            ParserFast.problem "expected an expression"

        Just ( tok, _ ) ->
            if isNumberToken tok then
                numberAtom tok

            else if allowCall && isBareCallHead tok && followedByParen offset tok src then
                bareCallExp tok

            else
                nameAtom tok


{-| Is this token, followed by `(`, a BARE CALL head (S2)?  Two shapes: a
PLAIN name (a C symbol) and an UPPERCASE-HEADED dotted name (a module
key).  The words `nameAtomBase` dispatches by name keep their precedence —
they either take no parens or consume their own, so a `(` after one of
them is never this arm.
-}
isBareCallHead : String -> Bool
isBareCallHead tok =
    if hasDot tok then
        case firstSegment tok of
            Just base ->
                isUpperName base

            Nothing ->
                False

    else
        isPlainName tok && not (Dict.member tok builtinTable) && not (isNonCallWord tok)


{-| The words `nameAtomBase` owns: not call heads, whatever follows them.
-}
isNonCallWord : String -> Bool
isNonCallWord tok =
    tok
        == "true"
        || tok
        == "false"
        || tok
        == "mknil"
        || tok
        == "sizeof"
        || tok
        == "call"
        || tok
        == "rawcall"
        || tok
        == "aggcall"
        || tok
        == "withroots"
        || tok
        == "if"


{-| Does the token at `offset` (length `String.length tok`) have a `(`
after it — past the whitespace and comments every token consumes?  The
bare-call spelling's ONE lookahead.  `getpid ()` is a call too: the `(` is
the next token, and every token before it consumed its own trailing
whitespace.
-}
followedByParen : Int -> String -> String -> Bool
followedByParen offset tok src =
    let
        at =
            skipWsCommentsAt (offset + ByteString.length tok) src
    in
    ByteString.slice at (at + 1) src == "("


{-| `sym(args)` / `Mod.name(args)` — the C call spelling (S2), committed
after `isBareCallHead` said yes.  The argument list is the EXISTING
`argsInParens`, so arity and classes are J2/J3's judgment, not a second
grammar.
-}
bareCallExp : String -> ParserFast.Parser Exp
bareCallExp tok =
    if hasDot tok then
        spelled tok (ParserFast.map (ECall tok) argsInParens)

    else
        spelled tok (ParserFast.map (EBareCall tok) argsInParens)


numberAtom : String -> ParserFast.Parser Exp
numberAtom tok =
    -- the vendored number parser owns literal semantics: decimal/hex ints
    -- (exactness-checked, no leading zeros) and the float forms
    case ParserFast.run numberLitParser tok of
        Ok exp ->
            spelled tok (succeed exp)

        Err deadEnds ->
            ParserFast.problem ("malformed number literal `" ++ tok ++ "`: " ++ firstProblem deadEnds)


numberLitParser : ParserFast.Parser Exp
numberLitParser =
    ParserFast.floatOrIntegerDecimalOrHexadecimalMapWithRange
        (\_ f -> EFlt f)
        (\_ n -> EInt n)
        (\_ n -> EInt n)


{-| A `-` in OPERAND position (midc-converge S4).  Three shapes, decided in
this order — the ORDER is the correctness surface, not a style choice:

  1. `--` is a LOUD reject, checked BEFORE any token read.  Without the
     guard, `--x` would silently parse as a double negation
     (`ENeg (ENeg x)`), which is exactly the C-prior trap the plan names
     (C has `--`, mid-c has no increment/decrement at all).
  2. `-` immediately followed by digits is ONE negative literal (T8b,
     unchanged: `Rt.close` compares against `Lit (LNumber -2)`, and only
     a literal node is that tree).
  3. `-` touching anything else is UNARY MINUS on the postfix expression
     to its right (C's rule: postfix binds tighter, so `-x->f` is
     `-(x->f)`).

A `-` that touches NOTHING (a space, a newline, end of input) starts no
expression and says so: the adjacency rule the negative literal always had
is kept for the operator too, so `- 2` stays the loud reject it was (the
spelling is `-2` for a literal, `-x` for an operator).
-}
negAtom : Int -> String -> ParserFast.Parser Exp
negAtom offset src =
    case ByteString.slice offset (offset + 2) src of
        "--" ->
            ParserFast.problem noDoubleMinusMsg

        _ ->
            case ByteString.slice (offset + 1) (offset + 2) src of
                "" ->
                    ParserFast.problem noUnaryMinusMsg

                c ->
                    if c == " " || c == "\n" || c == "\r" then
                        ParserFast.problem noUnaryMinusMsg

                    else
                        case tokenAtOff (offset + 1) src of
                            Just ( tok, _ ) ->
                                if isNumberToken tok then
                                    negNumberAtom tok

                                else
                                    ParserFast.map ENeg (spelled "-" postfixLevel)

                            Nothing ->
                                ParserFast.map ENeg (spelled "-" postfixLevel)


noUnaryMinusMsg : String
noUnaryMinusMsg =
    "`-` starts no expression here — it must touch its operand: `-2` is a negative literal, `-x` is unary minus, and a subtraction is written `x = x - 1`"


{-| The `--` guard's message: mid-c has no increment/decrement operators,
so a C-prior's `--x` must be told what to write instead, not handed a
double negation.
-}
noDoubleMinusMsg : String
noDoubleMinusMsg =
    "mid-c has no `--`: write `x = x - 1`"


negNumberAtom : String -> ParserFast.Parser Exp
negNumberAtom tok =
    -- `tok` is the DIGITS token — the `-` was peeked by `atomAt`, never
    -- consumed — so the vendored number parser owns it directly (same
    -- decimal/hex/float forms and exactness rules; the old form parsed
    -- `dropLeft 1 ("-" ++ tok)`, which is exactly `tok`).  The
    -- `spelled` re-consumes `-<tok>` and its trailing whitespace in one
    -- exact match.
    case ParserFast.run negNumberLitParser tok of
        Ok exp ->
            spelled ("-" ++ tok) (succeed exp)

        Err deadEnds ->
            ParserFast.problem ("malformed number literal `-" ++ tok ++ "`: " ++ firstProblem deadEnds)


{-| `numberLitParser` with every result negated — written as `0 - n`
(the repo's selfhost-safe negation style, Prelude.elm:1262), so a `-2`
in operand position lowers to the single `Lit (LNumber -2)` node
`Rt.close`'s comparison needs, not a `RawBin RSub`.

THE FLOAT ARM IS `f * -1.0`, NOT `0 - f`, because `0 - 0.0` is +0.0: the
subtraction rule for zeros is (+0) - (+0) = +0, so `0 - f` DROPPED the sign of
a `-0.0` literal and the item was a positive zero (MEASURED: `1.0 f/ -0.0`
printed `Infinity`, and the literal's data item read `d_0.0`).  Multiplication
by -1.0 is EXACT negation for every f64 — it flips the sign bit and nothing
else, so `-0.0` stays -0.0 and `0.0 * -1.0` is -0.0 — and it is the same
arithmetic in both lanes (`-1.0` here is an ordinary non-zero literal).
Integers have no -0, so their `0 - n` is unchanged.
-}
negNumberLitParser : ParserFast.Parser Exp
negNumberLitParser =
    ParserFast.floatOrIntegerDecimalOrHexadecimalMapWithRange
        (\_ f -> EFlt (f * -1.0))
        (\_ n -> EInt (0 - n))
        (\_ n -> EInt (0 - n))


{-| A name-shaped token: `true`/`false`/`mknil` literals, the three call
forms, `withroots`, `sizeof`, a builtin (read from `Ast.builtinName` — one
spelling, one place), or a plain variable.  Full-token matching, so `truex`
and `callx` are ordinary variables, never prefixes.

`true`/`false` are BOOL literals (B1, plan Q2/Q8) — `EBool`, not the old
`mkbool(1)`/`mkbool(0)` sugar tree.  The two spell the SAME emitted bytes:
the bool literal boxes to `RawMkValue tagBoolean [Lit 1|0]` at a `:val`
position, which is exactly what the sugar's `mkbool` row emitted.

B2: a dotted token reads as its FIRST SEGMENT (the rest is the postfix
`.`-chain `postfixFieldName` consumes), which is what makes `s.f` /
`p.f` / `s.inner.f` parse without touching the token charset — the
charset keeps the dot because `isTokenChar` is also the comment-rule's
"is the char before `//` part of a token" probe (`tokenCharBefore`) and
the key charset's base (`isKeyChar`).  A dotted token in expression
position was ALWAYS a loud reject before this (`hasDot`), so no accepted
parse moves; the reject survives for the shapes that are still not a
field chain (a leading dot, an empty segment).
-}
nameAtom : String -> ParserFast.Parser Exp
nameAtom tok =
    case firstSegment tok of
        Nothing ->
            ParserFast.problem
                ("`" ++ tok ++ "` — a dotted name is not an expression: a key is only valid as a `call` target, and a field selection needs a plain name before the dot")

        Just base ->
            nameAtomBase base


nameAtomBase : String -> ParserFast.Parser Exp
nameAtomBase tok =
    case tok of
        "true" ->
            spelled tok (succeed (EBool True))

        "false" ->
            spelled tok (succeed (EBool False))

        "mknil" ->
            spelled tok (succeed (EBuiltin MkNil []))

        "mknum" ->
            -- THE ASSERTED FIXNUM, `mknum!(w)` (perf payload u1).  `!` is not
            -- a name character in this grammar — it opens an effect marker
            -- (`!io`, `@!rec`) and it is half of the `!=` operator — so the
            -- token read stops at `mknum` and the spelling's `!` is matched
            -- as the literal symbol it is.  `spelled "mknum!"` fails at the
            -- offset when the source says plain `mknum`, so the ordered pair
            -- below is a two-way choice, not a commit: `mknum(x)` keeps the
            -- builtin it always had.
            ParserFast.oneOf2
                (spelled "mknum!" (builtinCall MkNumAssert))
                (spelled "mknum" (builtinCall MkNum))

        "sizeof" ->
            spelled tok sizeofExp

        "call" ->
            spelled tok callExp

        "rawcall" ->
            spelled tok rawcallExp

        "aggcall" ->
            spelled tok aggcallExp

        "withroots" ->
            spelled tok withrootsExp

        "if" ->
            -- T23: the BLOCK-BRANCH if EXPRESSION (`if (c) {..} else {..}`
            -- in any value slot).  Statement-position `if` never reaches
            -- this arm — `itemStepAt` dispatches it to SIf/TIf first; the
            -- `?:` join is a different token (`?`) and keeps its own level.
            spelled tok ifBlockExp

        _ ->
            case Dict.get tok builtinTable of
                Just b ->
                    spelled tok (builtinCall b)

                Nothing ->
                    spelled tok (succeed (EVar tok))



-- ============================ string literals ============================


{-| `"..."` — ASCII only, no raw newline, escapes `\n \t \r \0 \" \\`.
Entered at the opening quote (peeked).  `loopUntil` tries the closing
quote BEFORE each chunk, so the chunk reader never sees one.
-}
stringLit : ParserFast.Parser Exp
stringLit =
    followedBySkipWsComments
        (ParserFast.symbolFollowedBy "\""
            (ParserFast.map EStr
                (ParserFast.loopUntil endQuote stringChunk "" (\chunk acc -> acc ++ chunk) identity)
            )
        )


endQuote : ParserFast.Parser ()
endQuote =
    ParserFast.symbol "\"" ()


stringChunk : ParserFast.Parser String
stringChunk =
    ParserFast.offsetSourceAndThen stringChunkAt


stringChunkAt : Int -> String -> ParserFast.Parser String
stringChunkAt offset src =
    case ByteString.slice offset (offset + 1) src of
        "" ->
            ParserFast.problem "unterminated string literal"

        "\n" ->
            ParserFast.problem "string literals must not contain a raw newline"

        "\\" ->
            ParserFast.symbolFollowedBy "\\" (ParserFast.offsetSourceAndThen escapeAt)

        c ->
            if isSurfaceChar c then
                ParserFast.symbolFollowedBy c (succeed c)

            else
                ParserFast.problem
                    ("string literals are ASCII (printable, no raw newline) on the surface — found"
                        ++ surfaceCharReport c
                    )


{-| The one character after a backslash.  Unknown escapes are a loud
reject, never a silent pass-through.
-}
escapeAt : Int -> String -> ParserFast.Parser String
escapeAt offset src =
    case ByteString.slice offset (offset + 1) src of
        "n" ->
            spelled "n" (succeed "\n")

        "t" ->
            spelled "t" (succeed "\t")

        "r" ->
            spelled "r" (succeed "\r")

        "0" ->
            spelled "0" (succeed "\u{0000}")

        "\"" ->
            spelled "\"" (succeed "\"")

        "\\" ->
            spelled "\\" (succeed "\\")

        "" ->
            ParserFast.problem "unterminated string literal (input ends after a backslash)"

        c ->
            ParserFast.problem
                ("unknown string escape `\\"
                    ++ c
                    ++ "` — supported: \\n \\t \\r \\0 \\\" \\\\"
                )



-- ============================ casts, sizeof, char literals (B1) ============================


{-| `[T](e)` — Terra's mechanical cast (B1, plan Q10).  Entered at the `[`
peeked by `atomAt`: `[` never started an expression before (postfix `[i]`
is consumed by `postfixStep`, and `withroots [ids]` owns its own bracket
list), so the bracket in ATOM position is unambiguously a cast.

The TARGET is the surface type grammar plus `bool` (`castTargetType`) —
`word`/`int`/`bool`/`float`/`val`/`*S`/`*word`/`*val`.  A struct-by-value
target is not spellable (no `TStruct`, exactly as in type position) and the
CHECKER owns the whole matrix (`Check.castClass`), so a target outside it is
a loud reject there with the row named, never a silent identity.
-}
castExp : ParserFast.Parser Exp
castExp =
    ParserFast.symbolFollowedBy "["
        (ParserFast.map2 ECast
            castTargetType
            (spelled "]" parenExp)
        )


{-| The cast target: the surface type grammar, plus `bool` (which is NOT a
type annotation — bool binds only — so it is spelled here rather than in
`surfaceTypeAt`).
-}
castTargetType : ParserFast.Parser Type
castTargetType =
    ParserFast.offsetSourceAndThen castTargetAt


castTargetAt : Int -> String -> ParserFast.Parser Type
castTargetAt offset src =
    case tokenAtOff offset src of
        Just ( "bool", _ ) ->
            spelled "bool" (succeed TBool)

        _ ->
            surfaceTypeAt offset src


{-| `sizeof(S)` / `sizeof(T)` (B1, plan Q9): a compile-time WORD constant.
The operand is a struct NAME (resolved in the file's ONE layout table at
check time — `Check.sizeofStruct`) or a type (`word`/`int` = 1, `val` = 5,
`*T` = 1).  Uppercase vs keyword decides which, the same `isUpperName` split
the pointer grammar uses.
-}
sizeofExp : ParserFast.Parser Exp
sizeofExp =
    ParserFast.symbolFollowedBy "("
        (ParserFast.map2 (\t _ -> ESizeof t)
            sizeTarget
            (spelled ")" (succeed ()))
        )


sizeTarget : ParserFast.Parser SizeTarget
sizeTarget =
    ParserFast.offsetSourceAndThen sizeTargetAt


sizeTargetAt : Int -> String -> ParserFast.Parser SizeTarget
sizeTargetAt offset src =
    case tokenAtOff offset src of
        Just ( tok, _ ) ->
            if isUpperName tok then
                spelled tok (succeed (SizeStruct tok))

            else
                ParserFast.map SizeType (surfaceTypeAt offset src)

        Nothing ->
            -- a `*T` operand: `*` starts no token, so the type grammar reads it
            ParserFast.map SizeType (surfaceTypeAt offset src)


{-| `'c'` — a CHARACTER literal (B1, plan Q8): a word BYTE (0..255), the
`strbyte`/`byteload` spelling.  ASCII only, exactly like `stringLit`
(`isSurfaceChar`), and exactly ONE character — `'ab'` is a loud reject, not
a two-byte surprise.  The escape set is the string set plus the quote itself
(`'\''`), and an unknown escape is a loud reject here too.

The result is an ordinary `EInt` (the code): there is deliberately no char
CLASS — Q8 settles it as a word, so `'a' == 97` compares and `[bool]('a')`
is a cast like any other, with no second representation to lose.
-}
charLit : ParserFast.Parser Exp
charLit =
    ParserFast.symbolFollowedBy "'"
        (ParserFast.map2 (\code _ -> EInt code)
            charCode
            (spelled "'" (succeed ()))
        )


charCode : ParserFast.Parser Int
charCode =
    ParserFast.offsetSourceAndThen charCodeAt


charCodeAt : Int -> String -> ParserFast.Parser Int
charCodeAt offset src =
    case ByteString.slice offset (offset + 1) src of
        "" ->
            ParserFast.problem "unterminated character literal"

        "\\" ->
            ParserFast.symbolFollowedBy "\\" (ParserFast.offsetSourceAndThen charEscapeAt)

        c ->
            if isSurfaceChar c then
                ParserFast.symbolFollowedBy c (succeed (Char.toCode (charOf c)))

            else
                ParserFast.problem
                    ("character literals are ASCII (printable, no raw newline) on the surface — found"
                        ++ surfaceCharReport c
                    )


{-| The one character of a 1-char slice.  `\u{FFFD}` cannot occur: the
caller has already checked `isSurfaceChar` (ASCII 32..126), so the slice is
exactly one character.
-}
charOf : String -> Char
charOf s =
    case ByteString.toList s of
        c :: _ ->
            c

        [] ->
            '\u{0000}'


{-| The one character after a backslash in a CHAR literal: the string
escapes plus `'` (which a string has no need to escape).
-}
charEscapeAt : Int -> String -> ParserFast.Parser Int
charEscapeAt offset src =
    case ByteString.slice offset (offset + 1) src of
        "n" ->
            spelled "n" (succeed 10)

        "t" ->
            spelled "t" (succeed 9)

        "r" ->
            spelled "r" (succeed 13)

        "0" ->
            spelled "0" (succeed 0)

        "\\" ->
            spelled "\\" (succeed 92)

        "'" ->
            spelled "'" (succeed 39)

        "" ->
            ParserFast.problem "unterminated character literal (input ends after a backslash)"

        c ->
            ParserFast.problem
                ("unknown character escape `\\"
                    ++ c
                    ++ "` — supported: \\n \\t \\r \\0 \\\\ \\'"
                )



-- ============================ calls ============================


{-| `call Key(..)` — the Key is the full Rt name, dotted, verbatim
(`Rt.getpid`).  Key resolution and arity are J2 (T4); the parser takes
any dotted-or-plain name.
-}
callExp : ParserFast.Parser Exp
callExp =
    ParserFast.offsetSourceAndThen callAt


callAt : Int -> String -> ParserFast.Parser Exp
callAt offset src =
    case keyTokenAtOff offset src of
        Just ( tok, _ ) ->
            if isValidKey tok then
                spelled tok (ParserFast.map (ECall tok) argsInParens)

            else
                ParserFast.problem
                    ("expected a Rt key after `call` (dotted, e.g. Rt.getpid), found `" ++ tok ++ "`")

        Nothing ->
            ParserFast.problem "expected a Rt key after `call`"


{-| `rawcall sym(..)` — sym is a C-style name (letters, digits,
underscores; no dots).  Symbol membership and arity are J3 + `Ast.rawcallArity`
(T4).
-}
rawcallExp : ParserFast.Parser Exp
rawcallExp =
    ParserFast.offsetSourceAndThen rawcallAt


rawcallAt : Int -> String -> ParserFast.Parser Exp
rawcallAt offset src =
    case tokenAtOff offset src of
        Just ( tok, _ ) ->
            if isPlainName tok then
                spelled tok (ParserFast.map (ERawCall tok) argsInParens)

            else
                ParserFast.problem
                    ("expected a C-style symbol after `rawcall` (no dots), found `" ++ tok ++ "`")

        Nothing ->
            ParserFast.problem "expected a C-style symbol after `rawcall`"


{-| `aggcall ret|val f(..)` — the fn is a primary expression (so a
computed code pointer spells `(wload p 0)`); fn, args and result are all
words (Ast's EAggCall contract).  0 uses today; shape pinned for stage-6.
-}
aggcallExp : ParserFast.Parser Exp
aggcallExp =
    ParserFast.offsetSourceAndThen aggcallAt


aggcallAt : Int -> String -> ParserFast.Parser Exp
aggcallAt offset src =
    case tokenAtOff offset src of
        Just ( "ret", _ ) ->
            spelled "ret" (aggTail AggRet)

        Just ( "val", _ ) ->
            spelled "val" (aggTail AggVal)

        Just ( tok, _ ) ->
            ParserFast.problem
                ("expected `ret` or `val` after `aggcall`, found `" ++ tok ++ "`")

        Nothing ->
            ParserFast.problem "expected `ret` or `val` after `aggcall`"


aggTail : AggShape -> ParserFast.Parser Exp
aggTail shape =
    ParserFast.map2 (\fn args -> EAggCall shape fn args)
        atomNoCall
        argsInParens


{-| `withroots [ids] { block }` — the ids list is T2's (`withrootsIds`);
the block body is the T3 statement layer's (`block`).  The form's value
is the block's terminator (Ast's EWithRoots contract); the ids' `:val`
in-scope judgment is J10 (T5).
-}
withrootsExp : ParserFast.Parser Exp
withrootsExp =
    ParserFast.map2 EWithRoots withrootsIds block


withrootsIds : ParserFast.Parser (List String)
withrootsIds =
    spelled "["
        (ParserFast.oneOf2
            (spelled "]" (succeed []))
            (ParserFast.map2 (\ids _ -> ids)
                (ParserFast.map2 (::)
                    surfaceName
                    (ParserFast.loopWhileSucceeds (spelled "," surfaceName) [] (\x acc -> acc ++ [ x ]) identity)
                )
                (spelled "]" (succeed ()))
            )
        )


{-| A plain binder name (the ids of `withroots`, and the general
name-shaped token reader for keys/syms).
-}
surfaceName : ParserFast.Parser String
surfaceName =
    ParserFast.offsetSourceAndThen surfaceNameAt


surfaceNameAt : Int -> String -> ParserFast.Parser String
surfaceNameAt offset src =
    case tokenAtOff offset src of
        Just ( tok, _ ) ->
            if isPlainName tok then
                spelled tok (succeed tok)

            else
                ParserFast.problem ("expected a plain name, found `" ++ tok ++ "`")

        Nothing ->
            ParserFast.problem "expected a name"



-- ============================ builtins ============================


{-| Dispatch a builtin's argument grammar.  Everything but the
literal-slot builtins is a generic parenthesized argument list; the
parser is arity-blind (T4's J1 checks counts and classes against
`Ast.builtinClass`).
-}
builtinCall : Builtin -> ParserFast.Parser Exp
builtinCall b =
    case b of
        Payload ->
            payloadCall Payload

        Payload32 ->
            payloadCall Payload32

        TagIs ->
            tagIsCall

        RawStr ->
            rawStrCall

        RawSym ->
            rawSymCall

        WidthConst _ ->
            -- (phase 1 sub-phase 2) A ZERO-ARGUMENT CONSTANT: the spelling IS
            -- the whole expression, so there is no `(` to consume.  A member
            -- written as a call (`VALBYTES(3)`) therefore fails at the `(`,
            -- which is right — the family has one spelling per member.
            succeed (EBuiltin b [])

        _ ->
            ParserFast.map (EBuiltin b) argsInParens


{-| `payload(v)` / `payload(v, idx)` — the shorthand is index 0; the
index slot is an INTEGER LITERAL token because `RawPayload.word` is a
constant inside the lowered node (Ast's header).  A non-literal index is
unrepresentable in the AST's contract, so it is a parse reject.  The
`(` is consumed HERE (not by the argument's `expression`): grouping
parentheses and an argument list are the same characters, and the
builtin owns the paren it dispatched on.
-}
payloadCall : Builtin -> ParserFast.Parser Exp
payloadCall b =
    spelled "("
        (ParserFast.map3 (\v idx _ -> EBuiltin b [ v, EInt idx ])
            expression
            (ParserFast.oneOf2
                (spelled "," intLitArg)
                (succeed 0)
            )
            (spelled ")" (succeed ()))
        )


{-| `tagis(v, tag)` — always two arguments, the tag an integer literal
(`RawTagIs.tag` is a constant; the DSL's tag tests are literal-tagged).
Owns its `(` for the same reason as `payloadCall`.
-}
tagIsCall : ParserFast.Parser Exp
tagIsCall =
    spelled "("
        (ParserFast.map3 (\v tag _ -> EBuiltin TagIs [ v, EInt tag ])
            expression
            (spelled "," intLitArg)
            (spelled ")" (succeed ()))
        )


{-| `rawstr("...")` — a static C-string address (stage 6 U2).  The ONE
argument is a STRING LITERAL token (reusing `stringLit`, which owns the
opening quote) — a computed string is unrepresentable (the content is a
static data def), so the parser rejects anything else loud, the same
literal-slot discipline as `payloadCall`/`tagIsCall`.  Owns its `(`.
-}
rawStrCall : ParserFast.Parser Exp
rawStrCall =
    spelled "("
        (ParserFast.map2 (\s _ -> EBuiltin RawStr [ s ]) stringLit (spelled ")" (succeed ())))


{-| `rawsym("...")` — a FUNCTION-symbol address (stage 6 A1b).  The ONE
argument is a STRING LITERAL token naming a function (a code label:
rt_bounce/rt_callN/a q_Rt_* defun) — the same literal-slot discipline as
`rawStrCall` (a computed name is unrepresentable: the symbol is baked into
the lowered `RawSym` node).  Owns its `(`.
-}
rawSymCall : ParserFast.Parser Exp
rawSymCall =
    spelled "("
        (ParserFast.map2 (\s _ -> EBuiltin RawSym [ s ]) stringLit (spelled ")" (succeed ())))


{-| The integer-literal token reader for index/tag slots: decimal or hex
under the vendored exactness rules; no sign (indexes and tags are
non-negative by construction).
-}
intLitArg : ParserFast.Parser Int
intLitArg =
    ParserFast.offsetSourceAndThen intLitAt


intLitAt : Int -> String -> ParserFast.Parser Int
intLitAt offset src =
    case tokenAtOff offset src of
        Just ( tok, _ ) ->
            if isNumberToken tok then
                case ParserFast.run intLitParser tok of
                    Ok n ->
                        spelled tok (succeed n)

                    Err deadEnds ->
                        ParserFast.problem
                            ("malformed integer literal `" ++ tok ++ "`: " ++ firstProblem deadEnds)

            else
                ParserFast.problem
                    ("expected an integer literal (the index/tag), found `" ++ tok ++ "`")

        Nothing ->
            ParserFast.problem "expected an integer literal (the index/tag)"


intLitParser : ParserFast.Parser Int
intLitParser =
    ParserFast.integerDecimalOrHexadecimalMapWithRange (\_ n -> n) (\_ n -> n)


{-| Every builtin spelling — the LIST now lives in `Ast` (cffi U2 moved it
there so the checker's extern judgment, R-07, can refuse a C symbol that
collides with a builtin spelling without importing this module).  One table:
this is the parser's view of it.  (`mknil` is dispatched as a bare literal in
`nameAtom` before this table is consulted; its row keeps the table a faithful
reverse of `builtinName`.)
-}
allBuiltins : List Builtin
allBuiltins =
    Mid.RtLang.Ast.allBuiltins


builtinTable : Dict String Builtin
builtinTable =
    Dict.fromList (List.map (\b -> ( builtinName b, b )) allBuiltins)



-- ============================ argument lists ============================


{-| `( a, b, .. )` — possibly empty (arity is the checker's judgment);
a trailing comma is a reject (C89 style, pinned).
-}
argsInParens : ParserFast.Parser (List Exp)
argsInParens =
    spelled "("
        (ParserFast.oneOf2
            (spelled ")" (succeed []))
            (ParserFast.map2 (\args _ -> args)
                (ParserFast.loopWhileSucceedsOntoResultFromParser
                    (spelled "," expression)
                    (ParserFast.map List.singleton expression)
                    (\e acc -> acc ++ [ e ])
                    identity
                )
                (spelled ")" (succeed ()))
            )
        )



-- ============================ programs, defuns, blocks ============================


{-| The program layer: `defun*`, each defun entered by dispatch (peek)
so the loop's end is a NON-committed handback, never a failed match.
-}
programTarget : ParserFast.Parser Program
programTarget =
    followedBySkipWsComments programDefuns


programDefuns : ParserFast.Parser Program
programDefuns =
    ParserFast.loopWhileSucceeds defun [] (\d acc -> acc ++ [ d ]) identity



-- ============================ the module header (M2) ============================


{-| The whole-module layer: an OPTIONAL header (the `module` name line and
the `export` block) then `defun*`.  Each header item is entered by the
same NON-committed peek dispatch as `defun` (`moduleNameLine` peeks for
`module`, `exportLine` for `export`), so a headerless module — and a
header followed by defuns — both back up cleanly and the defun loop owns
the `defun`/`@` dispatch.
-}
moduleTarget : ParserFast.Parser Module
moduleTarget =
    followedBySkipWsComments
        -- `src` is not in scope inside the `map3` below, so the module text
        -- the AST was parsed from is captured here (offsetSourceAndThen reads
        -- the current offset/source WITHOUT consuming, so it cannot shift the
        -- header/decl/defun dispatch).
        (ParserFast.offsetSourceAndThen
            (\_ src ->
                ParserFast.map3
                    (\( hdr, typeNames ) declarations defs ->
                        { header = hdr
                        , typeExports = typeNames
                        , typeModules = Dict.empty
                        , decls = declarations
                        , defuns = defs
                        , source = src
                        }
                    )
                    header
                    decls
                    programDefuns
            )
        )


{-| The header: `module Name` (optional, at most one, first), then a
`type`-export/`export` block.  Both halves hand back their empty form without
committing when the next line is not theirs, so the whole header is OPTIONAL.

The block hands back TWO lists (`Header, List String`): the defun export
entries and the TYPE-export names (`export type <Mod>.<Name>`, carried on
`Module.typeExports`; see `exportLine`).  `typeModules` is NOT the parser's —
it is the group context the loader's resolver fills.
-}
header : ParserFast.Parser ( Header, List String )
header =
    ParserFast.map2
        (\mname lines ->
            ( { name = mname, exports = List.filterMap exportEntry lines }
            , List.filterMap exportTypeOf lines
            )
        )
        moduleNameLine
        (ParserFast.loopWhileSucceeds exportLine [] (\line acc -> acc ++ [ line ]) identity)


{-| One line of the export block: a defun export ENTRY, or a TYPE export's
qualified name.  Two shapes because they are two different declarations — a
defun export is `{ key, sig }` (the typed extern table's row), while a type
export is a NAME the loader resolves into an injected declaration, never an
`Export` (see `exportLine`).
-}
type ExportLine
    = ExportEntry Export
    | ExportTypeName String


exportEntry : ExportLine -> Maybe Export
exportEntry line =
    case line of
        ExportEntry e ->
            Just e

        ExportTypeName _ ->
            Nothing


exportTypeOf : ExportLine -> Maybe String
exportTypeOf line =
    case line of
        ExportEntry _ ->
            Nothing

        ExportTypeName name ->
            Just name


-- ============================ file-scoped declarations (U1) ============================


{-| The file-scoped `struct`/`enum`/`extern` declaration loop (U1,
midlang-u1; `extern` added by cffi U1), after the header's export block
and before the defuns — the top-of-file position the plan's worked
examples put `struct Region { ... }` / `enum RootKind { ... }` /
`extern openat(dirfd : i32, path : ptr, flags : i32, mode : i32) -> i32;`.
Each declaration is entered by the SAME non-committed peek dispatch as
`defun`/`exportLine`: a non-`struct`/`enum`/`extern` token hands back what
has, so a declaration-less module (today's `runtime.mid`) parses with
`decls == []` and every existing parse is untouched.  The declarations are
CARRIED on the module record — the checker builds the struct/enum tables
from them and the lowerer lays fields out from the SAME table; an
`extern` is carried and NOT YET consulted (the typed call boundary is
cffi U2), so nothing here emits a byte.
-}
decls : ParserFast.Parser (List Decl)
decls =
    ParserFast.loopWhileSucceeds decl [] (\d acc -> acc ++ [ d ]) identity


{-| One declaration, entered by a committed peek for one of the three
declaration keywords (`struct`/`enum`/`extern`).  Anything else is the
non-committed handback the loop stops on.
-}
decl : ParserFast.Parser Decl
decl =
    ParserFast.offsetSourceAndThen declAt


declAt : Int -> String -> ParserFast.Parser Decl
declAt offset src =
    let
        at =
            skipWsCommentsAt offset src
    in
    case tokenAtOff at src of
        Just ( "struct", _ ) ->
            skipWsCommentsFollowedBy structDecl

        Just ( "enum", _ ) ->
            skipWsCommentsFollowedBy enumDecl

        Just ( "extern", _ ) ->
            skipWsCommentsFollowedBy externDecl

        _ ->
            ParserFast.problem "expected a `struct`/`enum`/`extern` declaration or a defun (or the end of the program)"


{-| `struct S { f : ty; ... }` — each field `name : type` REQUIRES its
trailing `;` (the plan's §1.2 spelling; the last field too, so a dropped
separator is loud, never a silent re-grouping).  Fields are DECLARATION
ORDER (the layout rule is order-preserving).  B5: a body item may also be
an ANONYMOUS UNION BLOCK, `union { n : word; p : *Msg; }`, same `;`-per-
member discipline inside it (Ast's `StructMember` note carries the rule).
-}
structDecl : ParserFast.Parser Decl
structDecl =
    ParserFast.map2
        (\name members -> StructDecl { name = name, members = members })
        (spelled "struct" structName)
        (spelled "{"
            (ParserFast.map2
                (\fields _ -> fields)
                fieldList
                (spelled "}" (succeed ()))
            )
        )


{-| `enum E { A = 1; B = 2; }` — the plan's §1.3 spelling: each entry
`name = value` (the value an INTEGER LITERAL, C-style named word
constants) REQUIRES its trailing `;`.  NOT tagged unions — the entry is
a name-to-word mapping, carried whole; the `E.entry` EXPRESSION form is
U2's J14, not this unit's grammar.
-}
enumDecl : ParserFast.Parser Decl
enumDecl =
    ParserFast.map2
        (\name entries -> EnumDecl { name = name, entries = entries })
        (spelled "enum" structName)
        (spelled "{"
            (ParserFast.map2
                (\entries _ -> entries)
                entryList
                (spelled "}" (succeed ()))
            )
        )


{-| The C FFI boundary (cffi plan §2 — mid-c's THIRD file-scoped
declaration):

    extern <plainname> ( [ <name> : <width> { , <name> : <width> } ] [ , ... ] ) -> <width> ;

CARRIED, NOT CONSULTED.  This parser builds the `FfiSig`; nothing in the
checker or the lowerer reads it in this unit, so a declaration emits no
byte and every `.mid` that does not declare a symbol parses and lowers
exactly as before (the corpus is the oracle).  The typed call boundary
that turns a declaration into an emitted width is the plan's U2.

`;`-terminated like a struct field ("the last one too, so a dropped
separator is loud").  The symbol is the SAME `isPlainName` a `rawcall`
names (no dots) and a Mid defun key must be DOTTED (`isQualifiedKey`, J2),
so the two namespaces are disjoint by grammar — the checker assertion that
the tables agree is U2's R-08, not this unit's.

NOTE ON THE `->`: it is special ONLY in this position (between the closed
parameter list and the result width).  In expression grammar `->` is a
postfix field access, and that is untouched: a declaration is never parsed
through the expression parser.
-}
externDecl : ParserFast.Parser Decl
externDecl =
    ParserFast.map3
        (\name sig_ _ -> ExternDecl { name = name, sig = sig_ })
        (spelled "extern" externSym)
        ffiSig
        (spelled ";" (succeed ()))


{-| The declaration's C symbol: a plain name, the same shape `rawcall`
takes (`openat`, `fstatat`, `__errno_location`).  A DOTTED token is
rejected by name: a dotted key is a Mid defun (`Rt.open`), and letting one
through here would make a C symbol out of a Mid namespace.
-}
externSym : ParserFast.Parser String
externSym =
    ParserFast.offsetSourceAndThen externSymAt


externSymAt : Int -> String -> ParserFast.Parser String
externSymAt offset src =
    case tokenAtOff offset src of
        Just ( tok, _ ) ->
            if isPlainName tok then
                spelled tok (succeed tok)

            else
                ParserFast.problem
                    ("expected a plain `extern` symbol (letters, digits, `_`; a dotted name is a Mid defun key), found `" ++ tok ++ "`")

        Nothing ->
            ParserFast.problem "expected an `extern` symbol"


{-| `( ... ) -> width` — the parameter list (with its own `)`) then the
result width.  The whitespace-commit discipline is the one `argsInParens`
records: the EMPTY list is chosen by peeking for `)` first, never by racing
an optional parameter parser against the close.
-}
ffiSig : ParserFast.Parser FfiSig
ffiSig =
    ParserFast.map2
        (\( params, varargs ) result ->
            { params = params, varargs = varargs, result = result }
        )
        ffiParams
        (spelled "->" ffiTy)


{-| `( )` or `( p : width { , p : width } [ , ... ] )` — the WHOLE list,
closing `)` included (so the `...`-last rule can look at what follows it).
The ONE vararg form v1 allows is the trailing `...`: a variadic CALL is
unchecked by construction (C's own contract), the marker is carried for
U4, and nothing here gives it a meaning.
-}
ffiParams : ParserFast.Parser ( List FfiParam, Bool )
ffiParams =
    spelled "("
        (ParserFast.oneOf2
            (spelled ")" (succeed ( [], False )))
            (ParserFast.map2
                (\p rest -> ( p :: Tuple.first rest, Tuple.second rest ))
                ffiParam
                ffiParamTail
            )
        )


{-| After one parameter: the closing `)`, or `,` and then either another
`name : width` or the trailing `...` (chosen by a PEEK at the token, so a
name is never raced against the ellipsis).
-}
ffiParamTail : ParserFast.Parser ( List FfiParam, Bool )
ffiParamTail =
    ParserFast.oneOf2
        (spelled ")" (succeed ( [], False )))
        (spelled "," ffiItem)


ffiItem : ParserFast.Parser ( List FfiParam, Bool )
ffiItem =
    ParserFast.offsetSourceAndThen ffiItemAt


ffiItemAt : Int -> String -> ParserFast.Parser ( List FfiParam, Bool )
ffiItemAt offset src =
    case tokenAtOff offset src of
        Just ( "...", _ ) ->
            spelled "..." ffiAfterEllipsis

        _ ->
            ParserFast.map2
                (\p rest -> ( p :: Tuple.first rest, Tuple.second rest ))
                ffiParam
                ffiParamTail


{-| After a trailing `...`: the parameter list may only CLOSE here.  R-10
(otherwise "expected `)`", which would name the wrong thing): the
`spelled ","` above already committed the parse, so this `problem` is a
loud parse error rather than the non-committed handback that would end the
list silently.
-}
ffiAfterEllipsis : ParserFast.Parser ( List FfiParam, Bool )
ffiAfterEllipsis =
    ParserFast.oneOf2
        (spelled ")" (succeed ( [], True )))
        (ParserFast.problem "'...' must be the last parameter")


ffiParam : ParserFast.Parser FfiParam
ffiParam =
    ParserFast.map2
        (\name ty -> { name = name, ty = ty })
        surfaceName
        (spelled ":" ffiParamTy)


{-| A PARAMETER width: the width table minus `void`, which is a RESULT-only
width (R-05) — a C parameter that takes no register is not a parameter.
The plan files this under the extern judgment (J15, U2); the position is
known here, so the grammar refuses it here and U2 inherits the message.
-}
ffiParamTy : ParserFast.Parser FfiTy
ffiParamTy =
    ParserFast.offsetSourceAndThen ffiParamTyAt


ffiParamTyAt : Int -> String -> ParserFast.Parser FfiTy
ffiParamTyAt offset src =
    case tokenAtOff offset src of
        Just ( "void", _ ) ->
            ParserFast.problem "'void' is a RESULT-only width — a parameter must name an actual register class"

        _ ->
            ffiTyAt offset src


ffiTy : ParserFast.Parser FfiTy
ffiTy =
    ParserFast.offsetSourceAndThen ffiTyAt


{-| The width ATOM TABLE (`i32 u32 i64 u64 ptr f64 void`).  One table, one
message: anything else — `u8`, `i16`, `int`, `long`, `char` (the `*` of
`char*` is a separate token), `float32` — is R-01/R-02's parse reject
naming the found token AND the whole admissible set, so the failure says
what to write instead.

cffi U6 NOTE — this is the CALL-BOUNDARY table and it deliberately still
refuses `i8`/`u8`/`i16`/`u16`: those are MEMORY widths (a field's byte count
and sign rule), spelled in a struct-FIELD position only, through
`fieldWidthOf` below.  Keeping them out of THIS table is what makes
`FfiTy`'s four sub-word constructors unreachable from an `extern` line, so
the call lowering has no sub-word argument class to get wrong.  A reader who
tries `extern f(x : u16) -> i32;` gets R-01's message, which now says so.
-}
ffiTyAt : Int -> String -> ParserFast.Parser FfiTy
ffiTyAt offset src =
    case tokenAtOff offset src of
        Just ( tok, _ ) ->
            case ffiTyOf tok of
                Just ty ->
                    spelled tok (succeed ty)

                Nothing ->
                    ParserFast.problem
                        ("expected an FFI width (i32, u32, i64, u64, ptr, f64, void), found `"
                            ++ tok
                            ++ "`"
                            ++ (case fieldWidthOf tok of
                                    Just _ ->
                                        " — `" ++ tok ++ "` is a MEMORY width: it is spellable as a struct FIELD type (cffi U6), not as a call-boundary width"

                                    Nothing ->
                                        ""
                               )
                        )

        Nothing ->
            ParserFast.problem "expected an FFI width (i32, u32, i64, u64, ptr, f64, void)"


ffiTyOf : String -> Maybe FfiTy
ffiTyOf tok =
    case tok of
        "i32" ->
            Just FI32

        "u32" ->
            Just FU32

        "i64" ->
            Just FI64

        "u64" ->
            Just FU64

        "ptr" ->
            Just FPtr

        "f64" ->
            Just FF64

        "void" ->
            Just FVoid

        _ ->
            Nothing


{-| A struct/enum NAME: an Uppercase identifier (`Region`, `Hdr`,
`RootKind`) — the same `isUpperName` convention the export-block type
grammar and the `*S` pointee share, so a declaration name and its pointer
spelling can never disagree on case.  U2's J11 owns the duplicate-name/
unknown-name judgments.
-}
structName : ParserFast.Parser String
structName =
    ParserFast.offsetSourceAndThen structNameAt


structNameAt : Int -> String -> ParserFast.Parser String
structNameAt offset src =
    case tokenAtOff offset src of
        Just ( tok, _ ) ->
            if isUpperName tok then
                spelled tok (succeed tok)

            else
                ParserFast.problem ("expected an Uppercase struct/enum name, found `" ++ tok ++ "`")

        Nothing ->
            ParserFast.problem "expected an Uppercase struct/enum name"


{-| `(member ;)*` — the struct body, entered after `{` (which consumed the
trailing whitespace).  Each ELEMENT is a `member` FOLLOWED by its required
`;` (the plan's §1.2 spelling — the last one too), so the loop stops
cleanly when `member` hands back non-committed at the `}` (a dropped `;`
inside is a committed `spelled` failure, loud).
-}
fieldList : ParserFast.Parser (List StructMember)
fieldList =
    ParserFast.loopWhileSucceeds
        (ParserFast.map2 (\f _ -> f) member (spelled ";" (succeed ())))
        []
        (\f acc -> acc ++ [ f ])
        identity


{-| `(f : ty ;)*` — a union block's body: PLAIN fields only (there is no
nested block — a block inside a block would be a second overlap at the same
offset with no name to tell the two apart, and v1 has no such spelling).
-}
plainFieldList : ParserFast.Parser (List Field)
plainFieldList =
    ParserFast.loopWhileSucceeds
        (ParserFast.map2 (\f _ -> f) field (spelled ";" (succeed ())))
        []
        (\f acc -> acc ++ [ f ])
        identity


{-| One struct-body item: `name : ty` (a field) or `union { ... }` (B5's
anonymous union block).  Dispatched by a PEEK at the two tokens — the block
keyword `union` must be followed by `{` — so a field that happens to be
NAMED `union` (`union : word;`) still parses as a field: after `union` comes
`:` there, not `{`.  The handback is non-committed, so the body loop's stop
at `}` is unchanged.
-}
member : ParserFast.Parser StructMember
member =
    ParserFast.offsetSourceAndThen memberAt


memberAt : Int -> String -> ParserFast.Parser StructMember
memberAt offset src =
    let
        at =
            skipWsCommentsAt offset src
    in
    case tokenAtOff at src of
        Just ( "union", len ) ->
            let
                after =
                    skipWsCommentsAt (at + len) src
            in
            if ByteString.slice after (after + 1) src == "{" then
                skipWsCommentsFollowedBy unionBlock

            else
                fieldMember

        _ ->
            fieldMember


{-| `union { f : ty; ... }` — B5's ANONYMOUS union block inside a struct.
The members are carried in declaration order; the SHARED-offset/max-size
rule is the checker's layout judgment (`Check.layoutOf`), not the grammar's,
and the block has no name (its members are promoted into the struct's own
field namespace).  The block ITSELF is `;`-terminated like every other body
item (`tag : word; union { n : word; };`) — C's own struct-body rule, and
the same "last one too" discipline the fields keep.
-}
unionBlock : ParserFast.Parser StructMember
unionBlock =
    ParserFast.map MUnion
        (spelled "union"
            (spelled "{"
                (ParserFast.map2
                    (\fields _ -> fields)
                    plainFieldList
                    (spelled "}" (succeed ()))
                )
            )
        )


fieldMember : ParserFast.Parser StructMember
fieldMember =
    ParserFast.map MField field


field : ParserFast.Parser Field
field =
    ParserFast.map2
        (\name fty -> { name = name, ty = fty.ty, width = fty.width })
        surfaceName
        (spelled ":" fieldType)


{-| (cffi U6) A FIELD TYPE: the ordinary `Type` (`word`, `val`, a struct, the
three pointer families, an array) with NO declared width, or one of the
integer-width spellings (`i8 u8 i16 u16 i32 u32 i64 u64`) which is a `TWord`
field with a declared MEMORY width.

The width spellings exist in this position and in no other — a local binder,
a parameter, a `sizeof` operand and an `extern` line all keep `surfaceType`,
so `u16` never becomes an expression class.  A narrow ARRAY element is the
one spelling this rejects LOUDLY rather than silently: `u8[256]` would need a
narrow element type in `TArray`, which this unit does not add (the `struct
dirent` name tail is the shape that would want it).
-}
fieldType : ParserFast.Parser { ty : Type, width : Maybe FfiTy }
fieldType =
    ParserFast.offsetSourceAndThen fieldTypeAt


fieldTypeAt : Int -> String -> ParserFast.Parser { ty : Type, width : Maybe FfiTy }
fieldTypeAt offset src =
    let
        plain =
            ParserFast.map (\ty -> { ty = ty, width = Nothing }) surfaceType
    in
    case tokenAtOff offset src of
        Just ( tok, len ) ->
            case fieldWidthOf tok of
                Just w ->
                    let
                        after =
                            skipWsCommentsAt (offset + len) src
                    in
                    if ByteString.slice after (after + 1) src == "[" then
                        ParserFast.problem
                            ("`"
                                ++ tok
                                ++ "` is a MEMORY width, and an ARRAY of one is not expressible yet — a narrow array element (`u8[256]`, the `struct dirent` name tail) would need a narrow element type in `TArray`, which cffi U6 does not add: spell a `word` array and read the bytes with `byteload`"
                            )

                    else
                        spelled tok (succeed { ty = TWord, width = Just w })

                Nothing ->
                    plain

        Nothing ->
            plain


{-| (cffi U6) THE FIELD-WIDTH TABLE.  `i32 u32 i64 u64` are here because a
libc struct declares `mode_t`/`off_t`-sized integer fields and a field's
declared width is the whole point of the unit; the sub-word four are the ones
`ffiTyOf` does NOT admit.  `ptr`/`f64`/`void` are absent: a field spelling
those is `*T`/`float` in the `Type` grammar, and a `void` field has no size.
-}
fieldWidthOf : String -> Maybe FfiTy
fieldWidthOf tok =
    case tok of
        "i8" ->
            Just FI8

        "u8" ->
            Just FU8

        "i16" ->
            Just FI16

        "u16" ->
            Just FU16

        "i32" ->
            Just FI32

        "u32" ->
            Just FU32

        "i64" ->
            Just FI64

        "u64" ->
            Just FU64

        _ ->
            Nothing


entryList : ParserFast.Parser (List EnumEntry)
entryList =
    ParserFast.loopWhileSucceeds
        (ParserFast.map2 (\e _ -> e) entry (spelled ";" (succeed ())))
        []
        (\e acc -> acc ++ [ e ])
        identity


entry : ParserFast.Parser EnumEntry
entry =
    ParserFast.map2
        (\name value -> { name = name, value = value })
        surfaceName
        (spelled "=" intLitArg)


{-| `module Name` — the OPTIONAL name line.  `Just name` when the next
token is exactly `module` (peek, then commit); `Nothing` otherwise (the
non-committed handback the optional header needs).
-}
moduleNameLine : ParserFast.Parser (Maybe String)
moduleNameLine =
    ParserFast.offsetSourceAndThen moduleNameLineAt


moduleNameLineAt : Int -> String -> ParserFast.Parser (Maybe String)
moduleNameLineAt offset src =
    let
        at =
            skipWsCommentsAt offset src
    in
    case tokenAtOff at src of
        Just ( "module", _ ) ->
            skipWsCommentsFollowedBy (spelled "module" (ParserFast.map Just moduleName))

        _ ->
            succeed Nothing


{-| The module name: a plain identifier (`Rt`, later `Foo.Bar` would grow
the charset — not a type-syntax concern).  Reuses `surfaceName` (no dots,
starts alpha/underscore).
-}
moduleName : ParserFast.Parser String
moduleName =
    surfaceName


{-| One export-block line, entered by peeking for the `export` token exactly
(the key is read verbatim by `keyName` — the same reader as the defun header,
so the two can never disagree on a key's spelling).

TWO LINES LIVE HERE (handoff-midc-xmod-types P1/P2):

  * `export key : ty markers` — an export ENTRY, `ExportEntry`.
  * `export type <Mod>.<Name>` — a TYPE EXPORT, `ExportTypeName`. The `type`
    keyword is peeked AFTER `export` and the peek is NON-COMMITTED, so a defun
    export's line is read exactly as before (the `export` dispatch above
    already committed on the keyword; the second dispatch commits only when
    the next token is `type`).

WHY TWO SHAPES AND NOT ONE: `Header.exports : List Export` is `{ key, sig }`,
and `Check.checkExportsMidc` refuses any entry whose key names no defun
("names no defun in the module") — so a type export smuggled in there would
refuse every legal module. The two lists are separated at the header
(`header`) and the type names ride `Module.typeExports`, which is where the
loader's resolver reads them.

WHAT IS VALIDATED HERE: the exported name is the KEY grammar's (`keyName`
reads the dotted token — `isTokenChar` already includes `.`, which is why
`Foo.S` needs no lexer change) and it must be QUALIFIED (`hasDot`): the
identity being declared is (module name, bare name), so a bare spelling is a
loud reject here rather than a silent no-op. Ownership (the prefix must be the
module's OWN name) and "the name is a declaration of this module" need the
module's name and its decls, which this parser does not have — they are the
resolver's judgments (P2).
-}
exportLine : ParserFast.Parser ExportLine
exportLine =
    ParserFast.offsetSourceAndThen exportLineAt


exportLineAt : Int -> String -> ParserFast.Parser ExportLine
exportLineAt offset src =
    let
        at =
            skipWsCommentsAt offset src
    in
    case tokenAtOff at src of
        Just ( "export", _ ) ->
            skipWsCommentsFollowedBy
                (spelled "export"
                    (ParserFast.offsetSourceAndThen
                        (\afterExport src2 ->
                            case typeTokenAtOff (skipWsCommentsAt afterExport src2) src2 of
                                Just ( "type", _ ) ->
                                    spelled "type" (ParserFast.map ExportTypeName exportTypeName)

                                _ ->
                                    ParserFast.map ExportEntry
                                        (ParserFast.map2
                                            (\key sig -> { key = key, sig = sig })
                                            keyName
                                            (spelled ":" exportSig)
                                        )
                        )
                    )
                )

        _ ->
            ParserFast.problem "expected `export` or `defun` (or the end of the program)"


{-| The exported type's name: `<Mod>.<Name>`, read with the KEY token reader so
the spelling is the key grammar's, and REFUSED when unqualified (see
`exportLine`). The value is discarded — the carrier is the resolver's.
-}
exportTypeName : ParserFast.Parser String
exportTypeName =
    ParserFast.offsetSourceAndThen
        (\offset src ->
            case keyTokenAtOff offset src of
                Just ( tok, _ ) ->
                    if not (isValidKey tok) then
                        ParserFast.problem
                            ("expected an exported type name (a dotted `Mod.Name`, e.g. Shapes.Pt), found `" ++ tok ++ "`")

                    else if not (hasDot tok) then
                        ParserFast.problem
                            ("an exported type is declared by its module: write `<Mod>.<Name>`, found `" ++ tok ++ "`")

                    else
                        spelled tok (succeed tok)

                Nothing ->
                    ParserFast.problem "expected an exported type name (`<Mod>.<Name>`)"
        )


{-| `ty markers` — the declared type expression plus the postfix marker
list (`!io`, `!taint`).  The type is the FULL forward-compatible grammar
(`otype`); the markers attach to the RESULT position (the whole line's
tail) and are carried on the signature, never inside the type.
-}
exportSig : ParserFast.Parser ExportSig
exportSig =
    ParserFast.map2
        (\ty marks -> { ty = ty, effects = marks.effects, taint = marks.taint })
        otype
        markerList


{-| The postfix marker list: zero or more `!ident` (currently exactly
`!io` and `!taint`; anything else rejects loudly — a typo'd marker must
never pass silently).  Folded into `{ effects, taint }`.
-}
markerList : ParserFast.Parser { effects : List Effect, taint : Bool }
markerList =
    ParserFast.loopWhileSucceeds marker { effects = [], taint = False } addMarker identity


{-| One marker's contribution, for the fold.
-}
addMarker : Marker -> { effects : List Effect, taint : Bool } -> { effects : List Effect, taint : Bool }
addMarker m acc =
    case m of
        MIo ->
            { acc | effects = acc.effects ++ [ Io ] }

        MTaint ->
            { acc | taint = True }


type Marker
    = MIo
    | MTaint


marker : ParserFast.Parser Marker
marker =
    ParserFast.offsetSourceAndThen markerAt


markerAt : Int -> String -> ParserFast.Parser Marker
markerAt offset src =
    let
        at =
            skipWsCommentsAt offset src
    in
    if ByteString.slice at (at + 1) src == "!" then
        -- `spelled "!"` COMMITS (a `!` in marker position is a marker, so an
        -- unknown name must be a LOUD reject, never a silent hand-back that
        -- leaves `!bogus` as trailing junk).
        spelled "!" markerName

    else
        ParserFast.problem "expected a marker (`!io`/`!taint`) or the end of the export line"


{-| The marker NAME after the committed `!` — exactly `io` or `taint`
(`Effect.Io` / the contract-4 taint); anything else rejects loudly.
-}
markerName : ParserFast.Parser Marker
markerName =
    ParserFast.offsetSourceAndThen markerNameAt


markerNameAt : Int -> String -> ParserFast.Parser Marker
markerNameAt offset src =
    case typeTokenAtOff offset src of
        Just ( "io", _ ) ->
            spelled "io" (succeed MIo)

        Just ( "taint", _ ) ->
            spelled "taint" (succeed MTaint)

        Just ( tok, _ ) ->
            ParserFast.problem ("unknown export marker `!" ++ tok ++ "` — the markers are exactly `!io` and `!taint`")

        Nothing ->
            ParserFast.problem "expected a marker name after `!` (`io` or `taint`)"


{-| The export-block TYPE grammar (the forward-compatible whole):
`forall`/`exists` quantifiers over a type variable, then a RIGHT-
associative arrow chain, then atoms.  See `Ast.OTy`'s header for why this
is not pinned to monomorphic types — a quantifier, a `Ref s`-style
application, and a polymorphic arrow argument all parse HERE, unchanged.
-}
otype : ParserFast.Parser OTy
otype =
    ParserFast.offsetSourceAndThen otypeAt


otypeAt : Int -> String -> ParserFast.Parser OTy
otypeAt offset src =
    let
        at =
            skipWsCommentsAt offset src
    in
    case typeTokenAtOff at src of
        Just ( "forall", _ ) ->
            spelled "forall" (ParserFast.map2 OForall typeVar (spelled "." otype))

        Just ( "exists", _ ) ->
            spelled "exists" (ParserFast.map2 OExists typeVar (spelled "." otype))

        _ ->
            oarrow


{-| A quantified variable: a lowercase identifier (`s`, `a`) — the bound
variable of `forall s.` / `exists s.`.  `val`/`float`/`word` are reserved
atoms, never variables.
-}
typeVar : ParserFast.Parser String
typeVar =
    ParserFast.offsetSourceAndThen typeVarAt


typeVarAt : Int -> String -> ParserFast.Parser String
typeVarAt offset src =
    case typeTokenAtOff offset src of
        Just ( tok, _ ) ->
            if isLowerName tok && not (isTypeKeyword tok) then
                spelled tok (succeed tok)

            else
                ParserFast.problem ("expected a lowercase type variable, found `" ++ tok ++ "`")

        Nothing ->
            ParserFast.problem "expected a type variable"


{-| `atom ('->' type)?` — the RIGHT-associative arrow (the recursive
`otype` in the tail makes `A -> B -> C` read `A -> (B -> C)`).
-}
oarrow : ParserFast.Parser OTy
oarrow =
    ParserFast.map2 (\a tail -> tail a) oatom oarrowTail


oarrowTail : ParserFast.Parser (OTy -> OTy)
oarrowTail =
    ParserFast.offsetSourceAndThen oarrowTailAt


oarrowTailAt : Int -> String -> ParserFast.Parser (OTy -> OTy)
oarrowTailAt offset src =
    let
        at =
            skipWsCommentsAt offset src
    in
    if ByteString.slice at (at + 2) src == "->" then
        spelled "->" (ParserFast.map (\b a -> OArrow a b) otype)

    else
        succeed identity


{-| A type atom: `val`/`float`/`word` (the opaque class atoms), a
parenthesized full type (so an arrow argument can itself be polymorphic:
`(forall s. Ref s -> Int) -> Int`), `*<Mod>.<Name>` (an exported struct's
pointer — `OPtr`, see `otypePtrName`), an UPPERCASE constructor (bare or
applied — `Word`, `Val Int`, `Ref s`), or a lowercase type VARIABLE (`s`,
`a`).  A digit-starting token is a loud reject (a type is a name).
-}
oatom : ParserFast.Parser OTy
oatom =
    ParserFast.offsetSourceAndThen oatomAt


oatomAt : Int -> String -> ParserFast.Parser OTy
oatomAt offset src =
    let
        at =
            skipWsCommentsAt offset src
    in
    case ByteString.slice at (at + 1) src of
        "(" ->
            spelled "(" (ParserFast.map2 (\ty _ -> ty) otype (spelled ")" (succeed ())))

        "*" ->
            -- `OPtr` (handoff-midc-xmod-types B6): the ONLY struct shape an
            -- export signature may spell.  The name reader is the KEY token
            -- reader (dots included, `isTokenChar` has `.`) and the spelling is
            -- REFUSED when unqualified — an import always names its exporter,
            -- and the exporter's own bare `*S` is a DEFUN type (the checker's
            -- `PStruct`), never an export atom.
            spelled "*" (ParserFast.map OPtr otypePtrName)

        "" ->
            ParserFast.problem "expected a type, found end of input"

        c ->
            if isTokenStart c then
                otypeNameAt at src

            else
                ParserFast.problem ("expected a type, found `" ++ c ++ "`")


otypeNameAt : Int -> String -> ParserFast.Parser OTy
otypeNameAt at src =
    case typeTokenAtOff at src of
        Just ( "val", _ ) ->
            spelled "val" (succeed OVal)

        Just ( "float", _ ) ->
            spelled "float" (succeed OFloat)

        Just ( "word", _ ) ->
            spelled "word" (succeed OWord)

        Just ( tok, _ ) ->
            if isUpperName tok then
                conApp tok

            else if isLowerName tok && not (isTypeKeyword tok) then
                spelled tok (succeed (OVar tok))

            else
                ParserFast.problem ("expected a type (a name), found `" ++ tok ++ "`")

        Nothing ->
            ParserFast.problem "expected a type"


{-| The surface keywords that are NEVER type names (variable or
constructor): the top-level `defun`/`export`/`module` delimiters, the
type-level `forall`/`exists`/`val`/`float`/`word` atoms, and the two
MARKER names `io`/`taint`.  Excluding the delimiters here is what lets a
constructor-application loop (`Ref s`) STOP cleanly at the next defun
instead of greedily reading `defun` as a type variable.  `io`/`taint`
are excluded because they are reserved in marker position: without them a
DROPPED `!` is silent — `Val Int io` would parse as a type APPLICATION to
a type variable `io`, with no effect marker and no error, turning a typo
into a wrong answer the moment M4 enforces `!io`.
-}
isTypeKeyword : String -> Bool
isTypeKeyword tok =
    tok == "defun"
        || tok == "export"
        || tok == "module"
        || tok == "forall"
        || tok == "exists"
        || tok == "val"
        || tok == "float"
        || tok == "word"
        || tok == "io"
        || tok == "taint"


{-| The exported pointer type's name: `*<Mod>.<Name>`, read with the KEY
token reader so the spelling is the key grammar's, and REFUSED when
unqualified (`*Pt` names no module of the group — the exporter writes that
spelling in its DEFUNS, where the checker resolves it as a bare `PStruct`).
-}
otypePtrName : ParserFast.Parser String
otypePtrName =
    ParserFast.offsetSourceAndThen
        (\offset src ->
            case keyTokenAtOff offset src of
                Just ( tok, _ ) ->
                    if not (isValidKey tok) then
                        ParserFast.problem
                            ("expected a pointer type (a dotted `*Mod.Name`, e.g. *Shapes.Pt), found `*" ++ tok ++ "`")

                    else if not (hasDot tok) then
                        ParserFast.problem
                            ("a pointer type in an export is named by its module: write `*<Mod>.<Name>`, found `*" ++ tok ++ "`")

                    else
                        spelled tok (succeed tok)

                Nothing ->
                    ParserFast.problem "expected a pointer type name after `*` (`*<Mod>.<Name>`)"
        )


{-| `Name` / `Name atom atom ...` — a type constructor, bare (`OCon name
[]`) or applied to a sequence of atoms (`Val Int`, `Ref s`).  Application
arguments are ATOMS (not arrows), so `Ref s -> Int` groups as
`(Ref s) -> Int` and a deeper argument parenthesizes: `List (Ref s)`.
-}
conApp : String -> ParserFast.Parser OTy
conApp name =
    ParserFast.map2
        (\_ args -> OCon name args)
        (spelled name (succeed ()))
        (ParserFast.loopWhileSucceeds oatom [] (\a acc -> acc ++ [ a ]) identity)


{-| Starts with an UPPERCASE letter (a type constructor: `Val`, `Word`,
`Ref`, `Int`).  Lowercase is the variable space (and the three reserved
atoms `val`/`float`/`word`); digits are rejected at the call site.
-}
isUpperName : String -> Bool
isUpperName tok =
    case ByteString.toList (ByteString.slice 0 1 tok) of
        c :: _ ->
            Char.isUpper c

        [] ->
            False


{-| Starts with a lowercase letter or underscore (a type variable `s`,
`a`, `_x`).
-}
isLowerName : String -> Bool
isLowerName tok =
    case ByteString.toList (ByteString.slice 0 1 tok) of
        c :: _ ->
            Char.isLower c || c == '_'

        [] ->
            False


defunTarget : ParserFast.Parser Defun
defunTarget =
    followedBySkipWsComments defun


{-| One defun, including its leading whitespace.  Dispatch first (peek
past the whitespace for `@` or the exact token `defun`), and only then
skip whitespace inside the library (which commits): with no defun here,
the program loop must back up cleanly.
-}
defun : ParserFast.Parser Defun
defun =
    ParserFast.offsetSourceAndThen defunAt


defunAt : Int -> String -> ParserFast.Parser Defun
defunAt offset src =
    -- peek WITHOUT dropping the tail (the O(n) invariant): `skipWsCommentsAt`
    -- threads an offset, and the `@` / token checks read at that offset
    let
        at =
            skipWsCommentsAt offset src
    in
    if ByteString.slice at (at + 1) src == "@" then
        skipWsCommentsFollowedBy defunCore

    else
        case tokenAtOff at src of
            Just ( "defun", _ ) ->
                skipWsCommentsFollowedBy defunCore

            _ ->
                ParserFast.problem "expected a defun (or the end of the program)"


{-| How far the whitespace (space, newline, CR — the vendored skipper's
exact set) AND the `//` comments extend from `n`: a pure scan used only
for PEEKING; the real consumption stays inside the library
(`skipWsCommentsFollowedBy`).  A comment ends at (and keeps) its newline.
-}
skipWsCommentsAt : Int -> String -> Int
skipWsCommentsAt n src =
    let
        afterWs =
            skipSpaces n src
    in
    case commentAt afterWs src of
        Just comment ->
            skipWsCommentsAt (afterWs + ByteString.length comment) src

        Nothing ->
            afterWs


skipSpaces : Int -> String -> Int
skipSpaces n src =
    case ByteString.slice n (n + 1) src of
        " " ->
            skipSpaces (n + 1) src

        "\n" ->
            skipSpaces (n + 1) src

        "\u{000D}" ->
            skipSpaces (n + 1) src

        _ ->
            n


{-| The comment starting at `offset`, if there is one: `Just "// ..."` up
to (not including) the newline that ends it, or `Nothing`.  The ABUT
rule (module header): a `//` whose immediately preceding character is a
token character is NOT a comment — that is what keeps `a//b` (and a `//`
inside a would-be key, whose charset includes `/`) from silently
truncating the token, and what makes the token readers authoritative.
The single source of truth for both the pure peek (`skipWsCommentsAt`)
and the parser (`commentOr`), so the two can never disagree.
-}
commentAt : Int -> String -> Maybe String
commentAt offset src =
    if ByteString.slice offset (offset + 2) src == "//" && not (tokenCharBefore offset src) then
        Just (ByteString.slice offset (commentEnd offset src) src)

    else
        Nothing


tokenCharBefore : Int -> String -> Bool
tokenCharBefore offset src =
    offset > 0 && ByteString.any isTokenChar (ByteString.slice (offset - 1) offset src)


{-| The offset of the newline (or CR, or the end of input) that ends the
comment starting at `n` — the comment's newline is NOT part of it (it is
whitespace the vendored skipper owns, so row/column stay correct).
-}
commentEnd : Int -> String -> Int
commentEnd n src =
    case ByteString.slice n (n + 1) src of
        "\n" ->
            n

        "\u{000D}" ->
            n

        "" ->
            n

        _ ->
            commentEnd (n + 1) src


{-| The dispatch-committed defun body: the optional `@flag` guard, then
`defun Key(params) -> ty block`.
-}
defunCore : ParserFast.Parser Defun
defunCore =
    ParserFast.offsetSourceAndThen defunCoreAt


defunCoreAt : Int -> String -> ParserFast.Parser Defun
defunCoreAt offset src =
    case ByteString.slice offset (offset + 1) src of
        "@" ->
            ParserFast.map2
                (\guards defunOf -> defunOf guards)
                (ParserFast.map2 (::) flagGuard moreFlagGuards)
                defunTail

        _ ->
            ParserFast.map (\defunOf -> defunOf []) defunTail


{-| The guards AFTER the first: PEEK for another `@` (whitespace skipped by
the `defunAt` scan; a second `@` commits the next guard via the same
committed dispatch the head used), anything else hands back what has — so
a one-guard defun parses exactly as before and no existing parse moves.
T10 (handoff-osier-tier2-t10): `Rt.=` is MEASURED to vary by TWO switches
(`rec` and `eqPtrFast` — RtPrims' eqDefun takes both), so one defun needs a
CONJUNCTION of guards (`@rec @eqPtrFast` = both on).  The AST's `flags` was
always a List and Check.guardsHold already folds it — this loop only makes
the conjunction SPELLABLE.
-}
moreFlagGuards : ParserFast.Parser (List FlagGuard)
moreFlagGuards =
    ParserFast.offsetSourceAndThen moreFlagGuardsAt


moreFlagGuardsAt : Int -> String -> ParserFast.Parser (List FlagGuard)
moreFlagGuardsAt offset src =
    let
        at =
            skipSpaces offset src
    in
    if ByteString.slice at (at + 1) src == "@" then
        skipWsCommentsFollowedBy
            (ParserFast.map2 (::) flagGuard moreFlagGuards)

    else
        succeed []


{-| `@flag` / `@!flag` — the flag spellings are exactly `Ast.Flag`'s
five constructors (a new build switch is a new emission axis: Ast and this
dispatch both grow, never a String; `w32`/`w64` are the WIDTH axis, selected
from the driver's `QBE_WORDWIDTH`, not a build switch).
-}
flagGuard : ParserFast.Parser FlagGuard
flagGuard =
    spelled "@"
        (ParserFast.offsetSourceAndThen
            (\offset src ->
                case ByteString.slice offset (offset + 1) src of
                    "!" ->
                        spelled "!" (ParserFast.map GuardNot flagName)

                    _ ->
                        ParserFast.map Guard flagName
            )
        )


flagName : ParserFast.Parser Flag
flagName =
    ParserFast.offsetSourceAndThen flagNameAt


flagNameAt : Int -> String -> ParserFast.Parser Flag
flagNameAt offset src =
    case tokenAtOff offset src of
        Just ( "consArr", _ ) ->
            spelled "consArr" (succeed ConsArr)

        Just ( "rec", _ ) ->
            spelled "rec" (succeed Rec)

        Just ( "eqPtrFast", _ ) ->
            spelled "eqPtrFast" (succeed EqPtrFast)

        Just ( "w32", _ ) ->
            spelled "w32" (succeed W32)

        Just ( "w64", _ ) ->
            spelled "w64" (succeed W64)

        Just ( tok, _ ) ->
            ParserFast.problem
                ("unknown flag `" ++ tok ++ "` — the defun flags are exactly consArr, rec, eqPtrFast, w32, w64 (Ast.Flag)")

        Nothing ->
            ParserFast.problem "expected a flag name after `@`"


{-| `defun Key(params) -> ty block` — everything after the guard slot.
Builds a `List FlagGuard -> Defun` function so the guard arm (which sees
its guard first, in source order) can hand `[guard]` in.

The defun's HEADER span is measured here: `start` is this parser's entry
offset — the `defun` keyword (a guarded defun enters `defunTail` after its
guards, so the guards are NOT in the span) — and `end` is one past the body's
opening `{` (see `defunBody`).  The body itself is not in the span; its errors
carry their own statements' spans.
-}
defunTail : ParserFast.Parser (List FlagGuard -> Defun)
defunTail =
    ParserFast.offsetSourceAndThen
        (\headerStart _ ->
            ParserFast.map4
                (\key params ty ( body, headerEnd ) flags ->
                    { key = key
                    , flags = flags
                    , params = params
                    , ret = ty
                    , body = body
                    , span = { start = headerStart, end = headerEnd }
                    }
                )
                (spelled "defun" keyName)
                (spelled "(" paramList)
                (spelled ")" (spelled "->" surfaceType))
                defunBody
        )


{-| The body, with the offset just PAST its opening `{` — the end of the
defun's header span.  The offset read is the position `block` is entered at,
which is the `{` itself: every token reader consumes its own trailing
whitespace and comments (`spelled`, Parse.elm:3770-3773), so `-> ty` has left
the position on the brace.
-}
defunBody : ParserFast.Parser ( Block, Int )
defunBody =
    ParserFast.offsetSourceAndThen (\braceAt _ -> ParserFast.map (\b -> ( b, braceAt + 1 )) block)


{-| The defun's key: a full dotted Rt name (`Rt.getpid`), VERBATIM — the
leading `Rt.` is part of the name and is never stripped.  Resolution is
the checker's (J2); the parser takes any dotted key shape, exactly like
`call`.
-}
keyName : ParserFast.Parser String
keyName =
    ParserFast.offsetSourceAndThen keyNameAt


keyNameAt : Int -> String -> ParserFast.Parser String
keyNameAt offset src =
    case keyTokenAtOff offset src of
        Just ( tok, _ ) ->
            if isValidKey tok then
                spelled tok (succeed tok)

            else
                ParserFast.problem
                    ("expected a defun key (a dotted Rt name, e.g. Rt.getpid), found `" ++ tok ++ "`")

        Nothing ->
            ParserFast.problem "expected a defun key (a dotted Rt name, e.g. Rt.getpid)"


{-| `[id ':' ty {',' id ':' ty}]` — possibly empty (arity is the
checker's judgment); a trailing comma is a loud reject (the committed
`spelled` chain).
-}
paramList : ParserFast.Parser (List Param)
paramList =
    ParserFast.offsetSourceAndThen paramListAt


paramListAt : Int -> String -> ParserFast.Parser (List Param)
paramListAt offset src =
    -- entered right after `(` (spelled consumed its trailing whitespace)
    if ByteString.slice offset (offset + 1) src == ")" then
        succeed []

    else
        ParserFast.map2 (::)
            param
            (ParserFast.loopWhileSucceeds (spelled "," param) [] (\p acc -> acc ++ [ p ]) identity)


param : ParserFast.Parser Param
param =
    ParserFast.map2
        (\name ty -> { name = name, ty = ty })
        surfaceName
        (spelled ":" surfaceType)


{-| `word | int | float | val | *S | *word | *val` — the whole type grammar;
anything else is a loud reject (a malformed type must never lex as
something else).  `*` starts a POINTER annotation (U1, midlang-u1): the
pointee is a struct name (`*S`, an Uppercase identifier) or the two raw
families (`*word`, `*val`).  A bare struct name in type position — the
plan's struct-BY-VALUE field nesting (`f : B`) — is NOT in the U1 grammar
(the brief's U1 AST list adds only the pointer `Type` constructor, not a
struct-value one; none of the named structs uses inline nesting), so it
rejects here loudly, to be added by U2 if the layout rule needs it.

`int` is a second SPELLING of `word` (B1, plan Q1) and parses wherever a
type does — one class, two spellings, so there is no int↔word cast to get
wrong.  `bool` is deliberately ABSENT here: it is a binder class only
(`itemStepAt`), because a `bool` parameter or return would need the
word-ABI generalization (B6) and a `bool` field is layout work nobody
funded.

B2 adds the STRUCT VALUE type: a bare Uppercase identifier (`f : B;`,
`defun F.g(x : S)`) parses to `TStruct name` — the same `isUpperName`
split the `*S` pointee and the export grammar use, so a struct's value
spelling and its pointer spelling can never disagree on case.  A `TStruct`
PARAMETER or RETURN is a CHECK-level reject (B6's word-ABI flattening /
plan Q7's no-struct-returns), never a parse failure: the message is worth
more than the earlier error.
-}
surfaceType : ParserFast.Parser Type
surfaceType =
    ParserFast.offsetSourceAndThen surfaceTypeAt


{-| The type grammar WITH B3's array suffix: `T` followed by zero or more
`[N]` groups is `T[N]` (one group) or `T[N][M]` (two, i.e. `TArray (TArray
T M) N` — the LEFTMOST group is the OUTER dimension, as in C, and the
layout is row-major flat).  This is a TYPE rule, not a declarator rule: the
suffix belongs to the type (`word[3][4] a;` binds `a : word[3][4]`), so it
composes with every type position — a field (`tab : word[3];`), a `sizeof`
operand (`sizeof(word[5])` = 5) and the array binder's own spelling.  C's
`word a[3][4]` declarator form is deliberately NOT the grammar.
-}
surfaceTypeAt : Int -> String -> ParserFast.Parser Type
surfaceTypeAt offset src =
    ParserFast.map2 applyDims (baseTypeAt offset src) dimsSuffix


{-| Wrap a base type in its dimension groups.  `List.foldr` is what makes
the LEFTMOST group the OUTER type: `[3][4]` on `word` is
`TArray (TArray TWord 4) 3` = three rows of four words (12 contiguous
words, row-major).
-}
applyDims : Type -> List Int -> Type
applyDims ty dims =
    List.foldr (\d acc -> TArray acc d) ty dims


{-| `[N]` / `[N][M]` — the dimension groups after a base type.  A
non-committed `succeed []` when the next character is not `[`, so the
suffix is invisible in every existing position; once a `[` is seen the
group is COMMITTED (`spelled "["`), so `word[x]` is a loud parse error
rather than an `word` followed by a stray bracket.
-}
dimsSuffix : ParserFast.Parser (List Int)
dimsSuffix =
    ParserFast.offsetSourceAndThen
        (\offset src ->
            if ByteString.slice offset (offset + 1) src == "[" then
                ParserFast.loopWhileSucceeds dimGroup [] (\d acc -> acc ++ [ d ]) identity

            else
                succeed []
        )


{-| One `[N]` group.  `spelled "["` fails WITHOUT consuming when the next
character is not a bracket, which is what ends `dimsSuffix`'s loop — the
same non-committed-handback shape every list parser in this file uses.
-}
dimGroup : ParserFast.Parser Int
dimGroup =
    spelled "["
        (ParserFast.map2 (\n _ -> n)
            intLitParser
            (spelled "]" (succeed ()))
        )


{-| The base type: everything `surfaceType` was before B3.
-}
baseTypeAt : Int -> String -> ParserFast.Parser Type
baseTypeAt offset src =
    if ByteString.slice offset (offset + 1) src == "*" then
        ParserFast.map TPtr (spelled "*" ptrPointee)

    else
        case tokenAtOff offset src of
            Just ( "word", _ ) ->
                spelled "word" (succeed TWord)

            Just ( "int", _ ) ->
                spelled "int" (succeed TWord)

            Just ( "float", _ ) ->
                spelled "float" (succeed TFloat)

            Just ( "val", _ ) ->
                spelled "val" (succeed TVal)

            Just ( "bool", _ ) ->
                -- B6: `bool` becomes a spellable SIGNATURE type (a parameter
                -- or the result), which it could not be before — B1 made it a
                -- BINDER class only.  It is a `TBool` parameter, i.e. the 0/1
                -- word in a register; Check refuses it in a value-ABI
                -- signature (where a bool would land in a 40-byte slot).
                spelled "bool" (succeed TBool)

            Just ( tok, _ ) ->
                if isUpperName tok then
                    spelled tok (succeed (TStruct tok))

                else
                    ParserFast.problem ("expected a type (`word`, `int`, `bool`, `float`, `val`, `*S`, `*word`, `*val` or a struct name), found `" ++ tok ++ "`")

            Nothing ->
                ParserFast.problem "expected a type (`word`, `int`, `bool`, `float`, `val`, `*S`, `*word`, `*val` or a struct name)"


{-| The pointee after `*` in a pointer annotation: `word` (`PWord`), `int`
(the same `PWord` — the alias, B1), `val` (`PVal`), or an Uppercase struct
name (`PStruct`).  Uppercase is how the pointer grammar knows a struct from
a raw family — the same `isUpperName` split the export-block type grammar
uses for type constructors, so a `*S` pointee is a NAME, never confused with
a keyword.
-}
ptrPointee : ParserFast.Parser PTy
ptrPointee =
    ParserFast.offsetSourceAndThen ptrPointeeAt


ptrPointeeAt : Int -> String -> ParserFast.Parser PTy
ptrPointeeAt offset src =
    case tokenAtOff offset src of
        Just ( "word", _ ) ->
            spelled "word" (succeed PWord)

        Just ( "int", _ ) ->
            spelled "int" (succeed PWord)

        Just ( "val", _ ) ->
            spelled "val" (succeed PVal)

        Just ( tok, _ ) ->
            if isUpperName tok then
                spelled tok (succeed (PStruct tok))

            else
                ParserFast.problem ("expected a pointer pointee (`word`, `int`, `val` or an Uppercase struct name), found `" ++ tok ++ "`")

        Nothing ->
            ParserFast.problem "expected a pointer pointee (`word`, `int`, `val` or an Uppercase struct name)"


blockTarget : ParserFast.Parser Block
blockTarget =
    followedBySkipWsComments (skipWsCommentsFollowedBy block)


{-| `{ stmt* term }`.  The fold sees every item; the closing `}` is
consumed AFTER the fold, so a block that never reached a terminator
reports against the `}` (or the end of input) that exposed it.

The `}`'s own offset is captured here, BEFORE it is consumed, and handed to the
fold: it is the span of any node the fold had to SYNTHESIZE (`blockOfFold`'s
unreachable fall-through term), so a synthesized node points at the `}` that
ended the block — never at a user token it did not come from.
-}
block : ParserFast.Parser Block
block =
    spelled "{"
        (ParserFast.map2
            (\folded closeBrace -> blockOfFold closeBrace folded)
            blockInner
            (ParserFast.offsetSourceAndThen (\braceAt _ -> spelled "}" (succeed braceAt)))
        )


{-| The `stmt* term` fold: items until a handback, then `validate` —
exactly one terminator and nothing after it (the module header has the
mechanism).  Statements accumulate REVERSED (prepend is O(1)); the
terminator arms consume only themselves — `block` owns the `}`.
-}
blockInner : ParserFast.Parser ( List (Located Stmt), Maybe (Located Term), Bool )
blockInner =
    ParserFast.validate
        (\( _, mterm, stray ) -> not stray && mterm /= Nothing)
        "a block has exactly one terminator — `return e;`, `recur(..);`, `tailcall ..;` or a final `if (..) ..` — and nothing may follow it (Mid has no fall-through and no join)"
        (ParserFast.loopWhileSucceedsOntoResultFromParser
            itemStep
            (succeed ( [], Nothing, False ))
            itemReduce
            identity
        )


{-| B4 — a LOOP BODY: `{ stmt* [term] }`.  Identical to `block` except that a
MISSING terminator is legal, and means "next iteration" — the fold
synthesizes `TContinue`, so the `Block` handed to the checker and the lowerer
still always HAS a terminator (the invariant they read is untouched).  This
is the ONLY relaxation of the exactly-one-terminator rule, and it is safe
because a fall-through block is legal exactly where the enclosing construct
gives it a meaning — a loop body.  (`if`'s branches cannot use it: a
mid-block if with a falling-through branch is already J7's reject.)
-}
loopBlock : ParserFast.Parser Block
loopBlock =
    spelled "{"
        (ParserFast.map2
            (\folded closeBrace -> loopBlockOfFold closeBrace folded)
            loopInner
            (ParserFast.offsetSourceAndThen (\braceAt _ -> spelled "}" (succeed braceAt)))
        )


{-| The loop body's fold: the SAME `itemStep`/`itemReduce` machinery, with
`validate` refusing only a stray item AFTER the terminator.
-}
loopInner : ParserFast.Parser ( List (Located Stmt), Maybe (Located Term), Bool )
loopInner =
    ParserFast.validate
        (\( _, _, stray ) -> not stray)
        "nothing may follow the terminator of a loop body (`}` ends a body that has none)"
        (ParserFast.loopWhileSucceedsOntoResultFromParser
            itemStep
            (succeed ( [], Nothing, False ))
            itemReduce
            identity
        )


{-| `closeBrace` is the block's `}` offset, captured by `loopBlock` before it
consumed the brace.  A body that reached no terminator is the fall-through —
"next iteration" — so the fold SYNTHESIZES `continue` and gives it that `}`
as its span: the synthesized node stands where the block ended, and pointing it
at the user's `}` is the honest position (there is no `continue` token to point
at, and inventing one would be a lie about the source).
-}
loopBlockOfFold : Int -> ( List (Located Stmt), Maybe (Located Term), Bool ) -> Block
loopBlockOfFold closeBrace ( revStmts, mterm, _ ) =
    case mterm of
        Just term ->
            { stmts = List.reverse revStmts, term = term }

        Nothing ->
            -- the fall-through: this body's next iteration
            { stmts = List.reverse revStmts
            , term = { node = TContinue, span = { start = closeBrace, end = closeBrace + 1 } }
            }


{-| One folded item: a statement, or the block's terminator (the `End`
marks that nothing may follow it, not that it consumed the `}`).

The node is BARE here and the span rides the `Located` wrapper `itemStep`
returns — so the arms of `itemStepAt` (the grammar) stay exactly as they were
and there is ONE place, `itemReduce`, where an item's span is put on the
statement or terminator it came from.
-}
type Item
    = IStmt Stmt
    | ITermEnd Term


itemReduce : Located Item -> ( List (Located Stmt), Maybe (Located Term), Bool ) -> ( List (Located Stmt), Maybe (Located Term), Bool )
itemReduce item ( revStmts, mterm, stray ) =
    case item.node of
        IStmt stmt ->
            case mterm of
                Nothing ->
                    ( { node = stmt, span = item.span } :: revStmts, Nothing, stray )

                Just _ ->
                    -- a statement AFTER the terminator: the fold must not
                    -- silently drop or reorder it, so the fold is poisoned
                    -- and `validate` rejects
                    ( revStmts, mterm, True )

        ITermEnd term ->
            case mterm of
                Nothing ->
                    ( revStmts, Just { node = term, span = item.span }, stray )

                Just _ ->
                    -- a second terminator (e.g. a mid-block `return` or `recur`)
                    ( revStmts, mterm, True )


{-| `closeBrace` is the block's `}` offset (see `loopBlockOfFold`); the
UNREACHABLE arm is the only synthesized node here and gets it — a documented
point span on the `}` rather than a `{0, 0}` that would render as row 1.
-}
blockOfFold : Int -> ( List (Located Stmt), Maybe (Located Term), Bool ) -> Block
blockOfFold closeBrace ( revStmts, mterm, _ ) =
    case mterm of
        Just term ->
            { stmts = List.reverse revStmts
            , term = term
            }

        Nothing ->
            -- unreachable: `validate` in blockInner rejects a fold that saw no terminator
            { stmts = List.reverse revStmts
            , term = { node = TRet (EInt 0), span = { start = closeBrace, end = closeBrace + 1 } }
            }


{-| Dispatch one item by peeking its first token (the reserved-word
table and the handback set are in the module header).
-}
itemStep : ParserFast.Parser (Located Item)
itemStep =
    spanned (ParserFast.offsetSourceAndThen itemStepAt)


itemStepAt : Int -> String -> ParserFast.Parser Item
itemStepAt offset src =
    case tokenAtOff offset src of
        Just ( "if", _ ) ->
            spelled "if" ifItem

        Just ( "return", _ ) ->
            ParserFast.map (\e -> ITermEnd (TRet e)) (spelled "return" expSemi)

        Just ( "recur", _ ) ->
            ParserFast.map ITermEnd (spelled "recur" recurTail)

        -- U1 (handoff apply-chain): the TAIL CALL, a terminator like `return`
        -- — it ends the block, so `itemReduce` refuses anything after it with
        -- the same message every other terminator gets.
        Just ( "tailcall", _ ) ->
            ParserFast.map ITermEnd (spelled "tailcall" tailCallTerm)

        -- B4: the loop STATEMENTS and the two loop LEAVES.
        Just ( "while", _ ) ->
            ParserFast.map IStmt (spelled "while" whileStmt)

        Just ( "do", _ ) ->
            ParserFast.map IStmt (spelled "do" doWhileStmt)

        Just ( "for", _ ) ->
            ParserFast.map IStmt (spelled "for" forStmt)

        Just ( "break", _ ) ->
            ParserFast.map (\_ -> ITermEnd TBreak) (spelled "break" (spelled ";" (succeed ())))

        Just ( "goto", _ ) ->
            -- plan Q6: `goto` is REJECTED, and it is worth a message of its
            -- own rather than a stray "expected `;`" — the argument has to be
            -- visible where someone would try it.  A bare `problem` (the
            -- `else`/`defun` arms' shape): the fold hands back and the block
            -- reports against the token.  COMMITTED (`spelled`), because a
            -- non-committed problem is indistinguishable from the end of the
            -- statement list and the block's own "exactly one terminator"
            -- message would win instead of this one.
            spelled "goto" (ParserFast.problem "`goto` is not in this language and will not be added (plan Q6): break/continue need exactly TWO targets — the loop's top and its exit — and `Mid.Ir`'s Loop node gives them structurally, with no labels in the tree.  A general goto would need label-addressable blocks across an arbitrary defun, a second block namespace in the IL, and the term discipline (J7) would have to admit it.  Spell the control flow with while/for/break/continue, or restructure with `recur`")

        Just ( "continue", _ ) ->
            ParserFast.map (\_ -> ITermEnd TContinue) (spelled "continue" (spelled ";" (succeed ())))

        Just ( "word", _ ) ->
            ParserFast.map IStmt (spelled "word" (bindOrArray TWord))

        Just ( "int", _ ) ->
            ParserFast.map IStmt (spelled "int" (bindOrArray TWord))

        Just ( "bool", _ ) ->
            -- B1: `bool x = <bool temp>;` — the binder class is spelled ONLY
            -- here (never in `surfaceType`), so a bool parameter/return/field
            -- stays a loud parse reject until the word ABI (B6) exists.
            ParserFast.map IStmt (spelled "bool" (bindOrArray TBool))

        Just ( "float", _ ) ->
            ParserFast.map IStmt (spelled "float" (bindOrArray TFloat))

        Just ( "val", _ ) ->
            ParserFast.map IStmt (spelled "val" (bindOrArray TVal))

        Just ( "defun", _ ) ->
            -- the next defun begins: this block's statement list is over
            ParserFast.problem "the block's terminator must come before the next `defun`"

        Just ( "else", _ ) ->
            -- the enclosing `if` already took its else (or this is stray)
            ParserFast.problem "`else` does not start a statement"

        Just ( tok, _ ) ->
            -- B2: an Uppercase-leading statement is a STRUCT-VALUE binder
            -- (`S s;` / `S s = ...;`).  No other statement form can start
            -- with an Uppercase token — every keyword-led form is handled
            -- above, and a bare `EVar`-headed effect statement in this
            -- language is lowercase by convention (and by the corpus: not
            -- one statement in runtime.mid starts uppercase).
            if isUpperName tok then
                ParserFast.map IStmt structBindStmt

            else
                -- any other token starts an effect statement OR a field/index
                -- store; the expression parser reads the token itself (it may be
                -- a keyword-led form like `call`/`rawcall`/`withroots` — never
                -- pre-consume it), and `stmtExp` peeks the `=` that turns a
                -- `p->f`/`p[i]`/`s` into a store
                ParserFast.map IStmt stmtExp

        Nothing ->
            -- not a token character: `}` / `@` / end of input end the
            -- block; anything else (a `(`-grouped expression, a string
            -- literal) may still start an effect statement or store.  `*`
            -- starts a POINTER-TYPED BIND (`*S r = e;` — the plan's
            -- view-cast spelling), never a deref statement (a deref-discard
            -- is meaningless, and v1 has no `*p = e;`).
            case ByteString.slice offset (offset + 1) src of
                "}" ->
                    ParserFast.problem "end of block"

                "@" ->
                    ParserFast.problem "end of block (the next defun is guarded)"

                "" ->
                    ParserFast.problem "end of block (input ends)"

                "*" ->
                    ParserFast.map IStmt ptrBindStmt

                _ ->
                    ParserFast.map IStmt stmtExp


{-| `recur`'s tail: `( [exp {',' exp}] ) ;` — the ONLY loop form (L4);
saturation (arity == own params) is J4, the checker's judgment.
-}
recurTail : ParserFast.Parser Term
recurTail =
    ParserFast.map2
        (\args _ -> TRecur args)
        argsInParens
        (spelled ";" (succeed ()))


{-| `tailcall val target(args);` — U1's TAIL CALL (Ast's `TTailCall`), a
TERMINATOR: the `;` closes the statement and `itemReduce` refuses any item
after it.  The shape is read exactly as `aggcall`'s is (`val`/`ret`; the
CHECKER refuses `ret` by name in v1), and the target is a `TailTarget` —
`rawsym("sym")` for an external code symbol or a dotted `Mod.name` key for a
program defun.
-}
tailCallTerm : ParserFast.Parser Term
tailCallTerm =
    ParserFast.map2
        (\shape ( target, args ) ->
            TTailCall { target = target, shape = shape, args = args }
        )
        tailShape
        (ParserFast.map2 Tuple.pair
            tailTarget
            (ParserFast.map2 (\args _ -> args)
                argsInParens
                (spelled ";" (succeed ()))
            )
        )


{-| The `val`/`ret` keyword after `tailcall` — `aggcall`'s shape reader,
same two words and same message shape.  Both spellings PARSE so the checker
can refuse `ret` with a message that names the class rule (C4) rather than
the parser saying "expected `val`".
-}
tailShape : ParserFast.Parser AggShape
tailShape =
    ParserFast.offsetSourceAndThen tailShapeAt


tailShapeAt : Int -> String -> ParserFast.Parser AggShape
tailShapeAt offset src =
    case tokenAtOff offset src of
        Just ( "val", _ ) ->
            spelled "val" (succeed AggVal)

        Just ( "ret", _ ) ->
            spelled "ret" (succeed AggRet)

        Just ( tok, _ ) ->
            ParserFast.problem
                ("expected `val` or `ret` after `tailcall`, found `" ++ tok ++ "`")

        Nothing ->
            ParserFast.problem "expected `val` or `ret` after `tailcall`"


{-| The target: `rawsym("sym")` (an EXTERNAL code symbol, verbatim — the same
literal slot the builtin takes, read here so the target can never be a
computed value expression) or a dotted/plain KEY naming a program defun.
-}
tailTarget : ParserFast.Parser TailTarget
tailTarget =
    ParserFast.offsetSourceAndThen tailTargetAt


tailTargetAt : Int -> String -> ParserFast.Parser TailTarget
tailTargetAt offset src =
    case tokenAtOff offset src of
        Just ( "rawsym", _ ) ->
            spelled "rawsym"
                (ParserFast.map
                    (\e ->
                        case e of
                            EBuiltin RawSym [ EStr s ] ->
                                TailExtern s

                            _ ->
                                -- unreachable: `rawSymCall` builds exactly
                                -- `EBuiltin RawSym [ EStr s ]` from a string
                                -- literal.  An empty symbol is REFUSED by the
                                -- checker by name, so this arm cannot become a
                                -- silent `$` target.
                                TailExtern ""
                    )
                    rawSymCall
                )

        Just ( tok, _ ) ->
            if isValidKey tok then
                spelled tok (succeed (TailDefun tok))

            else
                ParserFast.problem
                    ("expected a `rawsym(\"sym\")` extern or a `Mod.name` defun key after `tailcall`, found `"
                        ++ tok
                        ++ "`"
                    )

        Nothing ->
            ParserFast.problem
                "expected a `rawsym(\"sym\")` extern or a `Mod.name` defun key after `tailcall`"


{-| `exp ;` — an expression and its REQUIRED semicolon (`spelled`'s
committed continuation makes a missing one loud).  Shared by the effect
statements and `return`.
-}
expSemi : ParserFast.Parser Exp
expSemi =
    ParserFast.map2
        (\e _ -> e)
        expression
        (spelled ";" (succeed ()))


{-| `exp ;` OR `exp = e ;` — the STATEMENT-level expression (U1,
midlang-u1): the effect statement's fallthrough arm, extended with the
two STORE forms the plan's §1.1 spells (`p->f = e;`, `p[i] = e;`).  The
LHS is parsed as a whole `expression` — so a chained place like
`a->b->c` lands as `EField (EField a "b") "c"` and stores to `c` — then
the tail PEEKS: a `=` commits the store (`= value ;`), anything else is
the REQUIRED `;` of a plain effect.  The one-way door is `stmtOk`'s
`validate`: a `=` whose LHS is NOT a field or an index (`x = e;`, `*p =
e;` — v1 has no `*p = e`) is a LOUD reject, never a silent rewrite to an
effect statement (which would drop the store).
-}
stmtExp : ParserFast.Parser Stmt
stmtExp =
    ParserFast.map
        stmtOf
        (ParserFast.validate
            stmtOk
            "a store needs a field or index on its left — write `p->f = e;` or `p[i] = e;`"
            (ParserFast.map2 (\e tail -> ( e, tail )) expression stmtTail)
        )


type StmtTail
    = TailEffect
    | TailStore Exp


stmtTail : ParserFast.Parser StmtTail
stmtTail =
    ParserFast.offsetSourceAndThen
        (\offset src ->
            if ByteString.slice offset (offset + 1) src == "=" then
                spelled "=" (ParserFast.map TailStore expSemi)

            else
                spelled ";" (succeed TailEffect)
        )


stmtOk : ( Exp, StmtTail ) -> Bool
stmtOk ( e, tail ) =
    case tail of
        TailEffect ->
            True

        TailStore _ ->
            case e of
                EField _ _ ->
                    True

                EIndex _ _ ->
                    True

                EVar _ ->
                    -- B2: `s = other;` — the aggregate COPY assignment.  The
                    -- parser cannot know whether `s` names a struct VALUE
                    -- (that is a type judgment), so the form is admitted here
                    -- and `Check` rejects every non-struct destination
                    -- loudly: Mid binders are single-assignment, so a scalar
                    -- rebind is not a form this language has.
                    True

                _ ->
                    False


stmtOf : ( Exp, StmtTail ) -> Stmt
stmtOf ( e, tail ) =
    case tail of
        TailEffect ->
            SEffect e

        TailStore v ->
            case e of
                EField p f ->
                    SFieldStore p f v

                EIndex p i ->
                    SIndexStore p i v

                EVar name ->
                    SVarStore name v

                _ ->
                    -- unreachable: `stmtOk` rejects a store whose LHS is
                    -- neither a field, an index nor a name (same shape as
                    -- `blockOfFold`'s validate-guarded default)
                    SEffect e


{-| `id = exp ;` — the SBind tail after the type token.  A NEW binder
only (rebinding-as-shadowing is T6's lowering concern); the declared
class is J5's.
-}
bindTail : Type -> ParserFast.Parser Stmt
bindTail ty =
    ParserFast.map2
        (SBind ty)
        surfaceName
        (spelled "=" expSemi)


{-| After a `word`/`int`/`bool`/`float`/`val` token: `[N]` turns the
statement into an ARRAY BINDER (`word[5] a;`), anything else into the
ordinary `ty id = e;` binder.  The peek is one character wide and both arms
are committed, so no accepted parse moves (the corpus has no bracket after a
type token — the 159/159 byte-identity gate is the proof).
-}
bindOrArray : Type -> ParserFast.Parser Stmt
bindOrArray ty =
    ParserFast.offsetSourceAndThen
        (\offset src ->
            if ByteString.slice offset (offset + 1) src == "[" then
                ParserFast.map3
                    (\dims name init ->
                        SArrayBind { aty = applyDims ty dims, name = name, init = init }
                    )
                    dimsSuffix
                    surfaceName
                    arrayInitTail

            else
                bindTail ty
        )


{-| The `;` / `= { .. };` tail of an ARRAY binder (B3).  Two arms only —
ZEROED or the FULL list.  An array-to-array COPY (`word[N] b = a;`) is a
parse reject naming why (it needs N unrolled element stores, a form nobody
asked for), and it is refused HERE rather than at check time so the message
can say what to write instead.
-}
arrayInitTail : ParserFast.Parser ArrayInit
arrayInitTail =
    ParserFast.offsetSourceAndThen
        (\offset src ->
            case ByteString.slice offset (offset + 1) src of
                ";" ->
                    spelled ";" (succeed AInitZero)

                "=" ->
                    spelled "=" arrayInit

                c ->
                    ParserFast.problem
                        ("expected `;` (zeroed storage) or `= { e1, e2, .. };` (the FULL element list), found `" ++ c ++ "`")
        )


{-| `{ e1, e2, .. };` — the FULL initialiser, comma-separated inside the
braces and closed by the statement's `;`.  A SHORT list is admitted here and
refused by `Check` (the count is a type fact), where the message can explain
the garbage-tag reason; C's `{0}` shorthand is exactly a short list, so it is
refused there too.
-}
arrayInit : ParserFast.Parser ArrayInit
arrayInit =
    ParserFast.offsetSourceAndThen
        (\offset src ->
            if ByteString.slice offset (offset + 1) src == "{" then
                ParserFast.map2
                    (\els _ -> AInitFull els)
                    (spelled "{" arrayElemList)
                    (spelled ";" (succeed ()))

            else
                ParserFast.problem
                    "an array initialiser is the FULL brace list `{ e1, e2, .. };` — a partial list (including C's `{0}`) is refused because zero-filling the elements you did not spell manufactures garbage-tag `val` handles (zero the whole array with the bare declaration, or `rawcall memset(base, 0, 40*N)`), and an array-to-array copy is not in v1"
        )


{-| `e1, e2, .. }` — the element list, entered after the `{` and closed by
`}` (the same `argsInParens` shape, so a dropped comma inside is a COMMITTED
failure and the empty list is a real (check-refused) list).
-}
arrayElemList : ParserFast.Parser (List Exp)
arrayElemList =
    ParserFast.oneOf2
        (spelled "}" (succeed []))
        (ParserFast.map2
            (\els _ -> els)
            (ParserFast.loopWhileSucceedsOntoResultFromParser
                (spelled "," expression)
                (ParserFast.map List.singleton expression)
                (\e acc -> acc ++ [ e ])
                identity
            )
            (spelled "}" (succeed ()))
        )


{-| `S s;` / `S s = { f = e; .. };` / `S s = other;` — the STRUCT-VALUE
BINDER (B2, plan Q4), entered from `itemStepAt`'s Uppercase arm.  One
statement, three initialisers (`Ast.StructInit`): the storage ALWAYS comes
into being here (that is why this is not an `SBind`), and the tail says
what fills it.  The middle form is `{ f = e; .. }` and NOT a
general-expression struct literal on purpose: a literal-as-expression would
have to allocate its own storage, so `S s = S { .. };` would allocate
twice, and `Mid` has no way to free the temporary.
-}
structBindStmt : ParserFast.Parser Stmt
structBindStmt =
    ParserFast.map2
        (\sname mk -> mk sname)
        structName
        (ParserFast.offsetSourceAndThen afterStructNameAt)


{-| After the Uppercase token: `[N]` means an ARRAY of that struct
(`S[4] tab;` / `S[4] tab = { .. };`), anything else the struct-VALUE binder
B2 landed.  One peek, two committed arms — the token was already consumed by
`structName`, so neither arm can be reached by accident.
-}
afterStructNameAt : Int -> String -> ParserFast.Parser (String -> Stmt)
afterStructNameAt offset src =
    if ByteString.slice offset (offset + 1) src == "[" then
        ParserFast.map3
            (\dims name init sname ->
                SArrayBind { aty = applyDims (TStruct sname) dims, name = name, init = init }
            )
            dimsSuffix
            surfaceName
            arrayInitTail

    else
        ParserFast.map2
            (\name init sname -> SStructBind { sname = sname, name = name, init = init })
            surfaceName
            structInitTail


{-| The `;` / `= ...` tail of a struct binder.  Peeking (rather than
raced alternation) so each arm commits to its own spelling: `;` is the
zeroed storage, `= {` the field-wise initialiser, `= <exp>;` the copy.
-}
structInitTail : ParserFast.Parser StructInit
structInitTail =
    ParserFast.offsetSourceAndThen
        (\offset src ->
            case ByteString.slice offset (offset + 1) src of
                ";" ->
                    spelled ";" (succeed InitZero)

                "=" ->
                    spelled "=" structInit

                c ->
                    ParserFast.problem
                        ("expected `;` (zeroed storage), `= { field = value; .. }` (field-wise) or `= <struct value>;` (copy), found `" ++ c ++ "`")
        )


structInit : ParserFast.Parser StructInit
structInit =
    ParserFast.offsetSourceAndThen
        (\offset src ->
            if ByteString.slice offset (offset + 1) src == "{" then
                -- the brace list is a STATEMENT's operand, so it carries the
                -- statement's `;` — `S s = { a = 1; };` (the `}` closes the
                -- list, the `;` closes the statement)
                ParserFast.map InitFields
                    (spelled "{"
                        (ParserFast.map3 (\fs _ _ -> fs)
                            structFieldInits
                            (spelled "}" (succeed ()))
                            (spelled ";" (succeed ()))
                        )
                    )

            else
                ParserFast.map InitCopy expSemi
        )


{-| `f = e; g = e; }` — the field-wise initialiser list, entered AFTER the
`{` (which `structInit` consumes, exactly as `fieldList` is entered after
its own `{`).  Each element is a field name, `=`, an expression and its
REQUIRED `;`, so the loop stops cleanly (non-committed) at the `}` and a
dropped `;` inside is a committed failure.  A repeated field is Check's
reject, and every field is optional (the rest are the zeroed storage).
-}
structFieldInits : ParserFast.Parser (List ( String, Exp ))
structFieldInits =
    ParserFast.loopWhileSucceeds
        (ParserFast.map2 (\f _ -> f) fieldInit (spelled ";" (succeed ())))
        []
        (\f acc -> acc ++ [ f ])
        identity


fieldInit : ParserFast.Parser ( String, Exp )
fieldInit =
    ParserFast.map2
        (\name e -> ( name, e ))
        surfaceName
        (spelled "=" expression)


{-| `*S r = e;` / `*word p = e;` / `*val v = e;` — the POINTER-TYPED BIND
(U1, midlang-u1), the plan's view-cast spelling: a `*S` annotation on a
NEW binder is the ONE source-spelled direction of the J12 coercion (word →
`*T`), so every real site gets its typed view at the `payload(v,0)`/
`malloc`/`rt_glob_addr` boundary by naming the binder `*S`.  It parses to
the SAME `SBind` shape as `word x = e;`, with a `TPtr` declared type —
U1's checker rejects it today (the J1 class check sees the initializer's
`word` against the declared `*S`, exactly the loud wall U2's J12 coercion
replaces).  Entered from `itemStepAt`'s `*` arm: at statement start a `*`
is ALWAYS this bind, never a deref (`*p` as a discard-statement is
meaningless; `*p = e;` is not in v1).
-}
ptrBindStmt : ParserFast.Parser Stmt
ptrBindStmt =
    ParserFast.map3
        (\pty name e -> SBind (TPtr pty) name e)
        (spelled "*" ptrPointee)
        surfaceName
        (spelled "=" expSemi)


{-| B4 — `(cond) block` for the loop forms: the condition's parentheses are
REQUIRED, exactly as `if`'s are (`parenCond`'s message family), and the body
is a `loopBlock` — a block that MAY omit its terminator (fall-through means
"next iteration").
-}
loopHead : ParserFast.Parser ( Exp, Block )
loopHead =
    ParserFast.map2 (\c b -> ( c, b ))
        (commit parenCond)
        (spelled ")" loopBlock)


{-| `while (c) { .. }` after its keyword.
-}
whileStmt : ParserFast.Parser Stmt
whileStmt =
    ParserFast.map (\( c, b ) -> SWhile c b) loopHead


{-| `{ .. } while (c);` after its `do` keyword.  The trailing semicolon is
REQUIRED (the form is a statement, and every statement in this grammar ends
with one).
-}
doWhileStmt : ParserFast.Parser Stmt
doWhileStmt =
    ParserFast.map3 (\b c _ -> SDoWhile b c)
        loopBlock
        (spelled "while" (commit parenCond))
        (spelled ")" (spelled ";" (succeed ())))


{-| `for (init; cond; step) { .. }` after its keyword.  `init` and `step` are
optional STATEMENTS; each carries its OWN `;`, which doubles as the
separator, so `for (word i = 0; i < 3; i = i + 1)` reads as written.  The
condition is required (C's `for(;;)` is spelled `while (1)` here, where the
condition is visible rather than elided).
-}
forStmt : ParserFast.Parser Stmt
forStmt =
    ParserFast.map4
        (\mi c ms b -> SFor { init = mi, cond = c, step = ms, body = b })
        (spelled "(" forInit)
        (commit expression)
        (spelled ";" forStep)
        (spelled ")" loopBlock)


{-| `init` in a `for` head: absent (`for (; ..)`) or one statement — a typed
bind, a pointer bind, a struct bind or a store/effect statement.  A
TERMINATOR (`return`/`recur`/`break`/`continue`/a final `if`) is not an
initialiser, so those keyword arms are absent by construction.
-}
forInit : ParserFast.Parser (Maybe (Located Stmt))
forInit =
    ParserFast.offsetSourceAndThen
        (\offset src ->
            if ByteString.slice offset (offset + 1) src == ";" then
                -- an EMPTY init: `for (; c; step)` — the separator is still
                -- the head's, so consume it here
                spelled ";" (succeed Nothing)

            else
                -- the init is a statement in its own right and carries its OWN
                -- span (distinct from the `for` statement's) — U3's row
                ParserFast.map Just (spanned forHeadStmt)
        )


{-| `step` in a `for` head: absent, or ONE store/effect expression.  A
DECLARATION in the step is refused by the grammar — C's step is an
expression, and a declaration there would shadow a binder once per
iteration.  The step's own `;` is OPTIONAL (C has no separator after the
step): `for (k = 0; k < 6; k = k + 1)` and `... k = k + 1;)` both parse.
-}
forStep : ParserFast.Parser (Maybe (Located Stmt))
forStep =
    ParserFast.offsetSourceAndThen
        (\offset src ->
            if ByteString.slice offset (offset + 1) src == ")" then
                succeed Nothing

            else
                ParserFast.map Just
                    (spanned
                        (ParserFast.map stmtOf
                            (ParserFast.validate
                                stmtOk
                                "a store needs a field or index on its left — write `p->f = e;` or `p[i] = e;`"
                                (ParserFast.map2 (\e tail -> ( e, tail )) expression forStepTail)
                            )
                        )
                    )
        )


{-| The `for` step's tail: `= value` (then an optional `;`) or nothing at
all (a bare effect or an empty step, with `)` next).
-}
forStepTail : ParserFast.Parser StmtTail
forStepTail =
    ParserFast.offsetSourceAndThen
        (\offset src ->
            if ByteString.slice offset (offset + 1) src == "=" then
                spelled "="
                    (ParserFast.map TailStore
                        (ParserFast.map2 (\e _ -> e) expression forStepEnd)
                    )

            else
                succeed TailEffect
        )


forStepEnd : ParserFast.Parser ()
forStepEnd =
    ParserFast.offsetSourceAndThen
        (\offset src ->
            if ByteString.slice offset (offset + 1) src == ")" then
                succeed ()

            else
                spelled ";" (succeed ())
        )


{-| A `for`-head statement: the statement forms that may appear in the head.
-}
forHeadStmt : ParserFast.Parser Stmt
forHeadStmt =
    ParserFast.offsetSourceAndThen
        (\offset src ->
            case tokenAtOff offset src of
                Just ( "word", _ ) ->
                    spelled "word" (bindOrArray TWord)

                Just ( "int", _ ) ->
                    spelled "int" (bindOrArray TWord)

                Just ( "bool", _ ) ->
                    spelled "bool" (bindOrArray TBool)

                Just ( "float", _ ) ->
                    spelled "float" (bindOrArray TFloat)

                Just ( "val", _ ) ->
                    spelled "val" (bindOrArray TVal)

                Just ( tok, _ ) ->
                    if isUpperName tok then
                        structBindStmt

                    else
                        stmtExp

                Nothing ->
                    if ByteString.slice offset (offset + 1) src == "*" then
                        ptrBindStmt

                    else
                        stmtExp
        )


{-| The ambiguous `if`, after its keyword: parse it whole (`ifTail`),
then peek — a following `}` means it was the block's terminator (`TIf`),
anything else a mid-block statement (`SIf`).  BOTH peek arms SUCCEED:
the decision must never be a failed `map2` second slot (that would
promote to committed and kill the parse).  An `if` handed back as a
statement in a block that then lacks a terminator is caught by
`validate` — a missing terminator, loudly.
-}
ifItem : ParserFast.Parser Item
ifItem =
    ParserFast.map2
        (\parts continuation -> continuation parts)
        ifTail
        (ParserFast.offsetSourceAndThen
            (\offset src ->
                if ByteString.slice offset (offset + 1) src == "}" then
                    succeed
                        (\( cond, thn, els ) -> ITermEnd (TIf cond thn els))

                else
                    succeed
                        (\( cond, thn, els ) -> IStmt (SIf cond thn els))
            )
        )


{-| `if (cond) block ['else' (block | if-chain)]` — the condition's
parentheses are REQUIRED (`commit`: the `if` keyword was matched, so a
malformed continuation is a real error, never a handback); the else binds to
THIS if (blocks are braced, so an inner if never sees the outer's else).

C's `else if` is PARSER SUGAR (`elseTail`/`elseifChain`): after the `else`, a
braced block is tried first, then a recursive if-tail wrapped as the block the
NESTED spelling builds — `else { if (c2) {..} else {..} }` — which is exactly
`{ stmts = [], term = TIf .. }`.  The checker and the lowerer never see the
difference, and the two spellings emit the same bytes (TestMain's ELSEIF rows).
-}
ifTail : ParserFast.Parser ( Exp, Block, Maybe Block )
ifTail =
    ParserFast.map3
        (\cond thn els -> ( cond, thn, els ))
        (commit parenCond)
        (spelled ")" block)
        elseTail


{-| `['else' (block | if-chain)]` — no `else` at all is the `Nothing` handback.
A PRESENT `else` whose continuation is illegal stays LOUD: `spelled` commits
whatever `elseBody` says, so `else` + garbage is a parse error with a message
naming the two spellings, never a missing-else.  The one-sided chain's own
`Nothing` (an inner if with no else) comes from the recursive `ifTail`, not
from here.

The token is PEEKED first, and only an EXACT `else` token is an else: the
literal match `spelled` performs has no token boundary, so `elseif (c) {..}`
would otherwise read as `else` + `if` — a spelling the grammar does not have
(C rejects it) and this unit must not add.  A token that merely STARTS with
`else` is refused BY NAME at the token's own position, which keeps the failure
where the user wrote it (a handback there would leave the fold to report a
token it cannot use).
-}
elseTail : ParserFast.Parser (Maybe Block)
elseTail =
    ParserFast.offsetSourceAndThen
        (\offset src ->
            case tokenAtOff offset src of
                Just ( "else", _ ) ->
                    ParserFast.map Just (spelled "else" elseBody)

                Just ( tok, _ ) ->
                    if ByteString.startsWith "else" tok then
                        commit
                            (ParserFast.problem
                                ("`" ++ tok ++ "` is not a keyword — write `else if (cond) {..}` with a space, or `else {..}`")
                            )

                    else
                        succeed Nothing

                Nothing ->
                    succeed Nothing
        )


{-| The `else`'s continuation: a braced block (the nested spelling) or an
`if`-tail (C's `else if`).  The peek decides, so the `if` arm never leaves a
committed failure behind for the block arm; the third possibility — neither a
`{` nor an `if` — is `problem` with the grammar named (it is still non-committed
here; `spelled` promotes it, which is what makes it loud).
-}
elseBody : ParserFast.Parser Block
elseBody =
    ParserFast.offsetSourceAndThen
        (\offset src ->
            case tokenAtOff offset src of
                Just ( "if", _ ) ->
                    elseifChain offset

                _ ->
                    if ByteString.slice offset (offset + 1) src == "{" then
                        block

                    else
                        ParserFast.problem "an `else` must be followed by a braced block `{..}` or an `if (cond) {..}` chain"
        )


{-| `if (cond) block [else ..]` as the ELSE arm's sugar.  `ifOffset` is the
inner `if` KEYWORD's offset — the start of the synthesized term's span, which
is the position the nested spelling's own item span has too.  `end` is the
offset the recursive tail stopped at (the next token), the same convention
every `Located` node follows.
-}
elseifChain : Int -> ParserFast.Parser Block
elseifChain ifOffset =
    spelled "if"
        (ParserFast.map2
            (\( cond, thn, els ) end ->
                { stmts = []
                , term =
                    { node = TIf cond thn els
                    , span = { start = ifOffset, end = end }
                    }
                }
            )
            ifTail
            currentOffset
        )


{-| The committed `( cond` head of an `if` — peek-confirm: at the `(`,
parse; not at one, name the grammar (the message the reject row pins).
-}
parenCond : ParserFast.Parser Exp
parenCond =
    ParserFast.offsetSourceAndThen
        (\offset src ->
            if ByteString.slice offset (offset + 1) src == "(" then
                spelled "(" expression

            else
                ParserFast.problem "`if` needs its condition in parentheses — `if (cond) {..}`"
        )


{-| T23 — the BLOCK-BRANCH if EXPRESSION: `if (cond) { block } else {
block }` in any EXPRESSION position (an initializer slot, a call
argument, a nested arm).  Same tokens as the statement/term `if` but
reached only through the expression atom path (`nameAtom`) — the
statement dispatch (`itemStepAt`) keeps its own `if` arm, so SIf/TIf
parse exactly as before.  The cond parser (`parenCond`) and the branch
parser (`block`) are the statement if's OWN, reused verbatim; the else
block is REQUIRED — an expression needs a value from both arms (the
missing-else is the loud `expected `else`` symbol failure, pinned by a
TestMain reject row).  The lowering and the class judgment live in
LowerToIr (the TERM if's `mkIf` over two lowered blocks) and Check
(`checkCond` + branch-class agreement).
-}
ifBlockExp : ParserFast.Parser Exp
ifBlockExp =
    ParserFast.map3
        EIfBlock
        (commit parenCond)
        (spelled ")" block)
        (spelled "else" block)


{-| Force a committed failure for `parser`: `map2` promotes its SECOND
parser's failure to committed even when that failure was a
non-committed `problem`, and `succeed ()` never fails, so `parser`'s
failure arrives loud.  The one-way door from "dispatched" to "committed".
-}
commit : ParserFast.Parser res -> ParserFast.Parser res
commit parser =
    ParserFast.map2 (\_ res -> res) (succeed ()) parser



-- ============================ token plumbing ============================


{-| Match the literal `tok` (exactly, at the current position — callers
have just peeked it), then the whitespace AND `//` comments after it,
then `parser`.  The skip is `skipWsCommentsFollowedBy` (a committing
leading-skip), which is safe here: the `symbol` has already matched, so
the parse is committed either way.
-}
spelled : String -> ParserFast.Parser res -> ParserFast.Parser res
spelled tok parser =
    ParserFast.symbolFollowedBy tok (skipWsCommentsFollowedBy parser)


{-| The vendored `skipWhileWhitespaceFollowedBy`, extended with `//` line
comments (M0, module header): skip whitespace and comments, then `parser`.
Whitespace is skipped by the vendored skip (so row/column advance
correctly across newlines) and each comment by an exact `symbol` match on
the comment TEXT — which never contains a newline — so both the state
advance and the error positions stay the library's.  The recursion is
guarded by a consumed comment, so it terminates.
-}
skipWsCommentsFollowedBy : ParserFast.Parser a -> ParserFast.Parser a
skipWsCommentsFollowedBy parser =
    ParserFast.skipWhileWhitespaceFollowedBy (commentOr parser)


commentOr : ParserFast.Parser a -> ParserFast.Parser a
commentOr parser =
    ParserFast.offsetSourceAndThen
        (\offset src ->
            case commentAt offset src of
                Just comment ->
                    ParserFast.symbolFollowedBy comment (skipWsCommentsFollowedBy parser)

                Nothing ->
                    parser
        )


{-| The vendored `followedBySkipWhileWhitespace`, extended with `//`
comments: parse `parser`, then skip the whitespace AND comments after it.
Never fails (`skipWsCommentsFollowedBy (succeed ())` can only succeed),
so it adds no commit state a caller did not already have.
-}
followedBySkipWsComments : ParserFast.Parser a -> ParserFast.Parser a
followedBySkipWsComments parser =
    ParserFast.map2 (\res _ -> res) parser (skipWsCommentsFollowedBy (succeed ()))


{-| The vendored library exposes no `succeed`; a zero-length `symbol`
match is exactly it: always Good, consumes nothing.
-}
succeed : res -> ParserFast.Parser res
succeed res =
    ParserFast.symbol "" res


{-| `parser`, wrapped with the SOURCE SPAN it was parsed from: `start` is the
offset `parser` is entered at, `end` the offset it stopped at.

The wrapper CONSUMES NOTHING of its own (`offsetSourceAndThen` only reads
`state.offset`, ParserFast.elm:383-392, and `succeed` above is a zero-length
symbol), so the grammar's one whitespace discipline is untouched by
construction: every token reader still consumes its own trailing whitespace and
comments, and `end` is therefore the NEXT TOKEN's offset — overhanging trailing
space and comments (Ast's `Span` doc pins that convention and `renderSpan`
trims it).

Applied from OUTSIDE the parser it wraps, never inside a constructor arm: the
arms of `itemStepAt` are the grammar and stay span-free, so there is exactly
one place per node kind where a span is attached.
-}
spanned : ParserFast.Parser a -> ParserFast.Parser (Located a)
spanned parser =
    ParserFast.offsetSourceAndThen
        (\start _ ->
            ParserFast.map2
                (\node end -> { node = node, span = { start = start, end = end } })
                parser
                currentOffset
        )


{-| The offset the parser is at right now — a peek, consuming nothing.
-}
currentOffset : ParserFast.Parser Int
currentOffset =
    ParserFast.offsetSourceAndThen (\offset _ -> succeed offset)


{-| The longest token starting at offset `start` of `src`:
`[A-Za-z0-9_.]` characters.  The dot is a token character so a `call`
key (`Rt.getpid`) and a float (`1.5`) read as one token each; a dot
anywhere else is rejected by name (`nameAtom`), which is the loud shape
the grammar wants.

THE O(n) INVARIANT (performance-only contract; parse results must not
move).  `ParserFast` threads `{ src, offset, row, col }` and NEVER
re-slices its source; every scan and peek here follows the same model:
read ONE character with `String.slice n (n + 1) src` (O(1)) and thread
the offset.  BANNED on the hot path: `dropLeft` and
`String.toList` OF A TAIL — each walks and copies every character of
the remaining input, so per-token or per-character use is O(n^2) over
the file (MEASURED: the pre-fix scanners burned ~12s of user CPU per
trivial fixture compile, 85% of it in this module).  What remains is
O(1) per step: 1-3 char slices at the offset, and `String.toList` /
`String.any` only on ALREADY-EXTRACTED SHORT strings (1-char slices and
token texts — O(token length), which sums to O(n)).
-}
tokenAtOff : Int -> String -> Maybe ( String, Int )
tokenAtOff start src =
    tokenAtHelp start start src


tokenAtHelp : Int -> Int -> String -> Maybe ( String, Int )
tokenAtHelp start n src =
    -- O(n): ONE char per step via an O(1) slice, offset threaded forward
    -- (a `toList` of the tail here — the pre-fix form — walks and copies
    -- the whole remaining input per character, O(n^2) over the file)
    case ByteString.slice n (n + 1) src of
        "" ->
            finishedToken start n src

        c ->
            if ByteString.any isTokenChar c then
                tokenAtHelp start (n + 1) src

            else
                finishedToken start n src


finishedToken : Int -> Int -> String -> Maybe ( String, Int )
finishedToken start n src =
    if n == start then
        Nothing

    else
        Just ( ByteString.slice start n src, n - start )


{-| Does the (1-char slice) start a token?  List-shaped because a slice
can carry half a 2-part UTF-16 unit.
-}
isTokenStart : String -> Bool
isTokenStart s =
    case ByteString.toList s of
        [ c ] ->
            Char.isAlpha c || Char.isDigit c || c == '_'

        _ ->
            False


isTokenChar : Char -> Bool
isTokenChar c =
    Char.isAlpha c || Char.isDigit c || c == '_' || c == '.'


{-| The longest TYPE token starting at offset `start` of `src`:
`[A-Za-z0-9_]` — deliberately WITHOUT the dot, so the export-block type
grammar's `.` (the `forall s.` / `exists s.` separator) is NOT swallowed
into a name token.  The general `tokenAtOff` keeps the dot (it is how
`Rt.getpid` reads as one token); the type grammar uses THIS reader so
`s.` splits into the variable `s` and the separator `.`.
-}
typeTokenAtOff : Int -> String -> Maybe ( String, Int )
typeTokenAtOff start src =
    typeTokenHelp start start src


typeTokenHelp : Int -> Int -> String -> Maybe ( String, Int )
typeTokenHelp start n src =
    case ByteString.slice n (n + 1) src of
        "" ->
            finishedToken start n src

        c ->
            if ByteString.any isTypeChar c then
                typeTokenHelp start (n + 1) src

            else
                finishedToken start n src


isTypeChar : Char -> Bool
isTypeChar c =
    Char.isAlphaNum c || c == '_'


{-| The longest KEY token starting at offset `start` of `src`: the general
token charset plus the characters the measured `Rt.*` key set needs beyond
it (`- + = < >` — see the module header's key-charset note — and `@`, T12's
`Rt.@p`, and `* / ?`, T20's arithmetic/tag-predicate keys).
Used ONLY in key positions (`callAt`, `keyNameAt`) — never by the
expression lexer, whose tokens stay `[A-Za-z0-9_.]` so a body's
unspaced `x-2` still lexes as `x`, `-`, `2` and every existing parse is
preserved.  The key still never crosses whitespace or a `(`, which is
what disambiguates it from the operators sharing its characters.
Offset-threaded like `tokenAtOff` (the O(n) invariant above).
-}
keyTokenAtOff : Int -> String -> Maybe ( String, Int )
keyTokenAtOff start src =
    keyTokenHelp start start src


keyTokenHelp : Int -> Int -> String -> Maybe ( String, Int )
keyTokenHelp start n src =
    case ByteString.slice n (n + 1) src of
        "" ->
            finishedToken start n src

        c ->
            if ByteString.any isKeyChar c then
                keyTokenHelp start (n + 1) src

            else
                finishedToken start n src


isKeyChar : Char -> Bool
isKeyChar c =
    isTokenChar c || c == '-' || c == '+' || c == '=' || c == '<' || c == '>' || c == '@' || c == '*' || c == '/' || c == '?'


{-| Does the token start with a digit (number) rather than a name?
The first character only, via an O(1) 1-char slice (`String.toList` of a
WHOLE token here would be O(token length) — allowed but pointless).
-}
isNumberToken : String -> Bool
isNumberToken tok =
    case ByteString.toList (ByteString.slice 0 1 tok) of
        c :: _ ->
            Char.isDigit c

        [] ->
            False


hasDot : String -> Bool
hasDot s =
    ByteString.any (\c -> c == '.') s


{-| A plain name: starts alpha/underscore, no dots (C-style symbols,
binder names).
-}
isPlainName : String -> Bool
isPlainName tok =
    case ByteString.toList tok of
        c :: _ ->
            isNameStartChar c && not (hasDot tok)

        [] ->
            False


isNameStartChar : Char -> Bool
isNameStartChar c =
    Char.isAlpha c || c == '_'


{-| A `call`/defun key: dot-separated segments, each a NON-EMPTY run of
key body chars that does not START with a digit (the one exclusion kept
from the old `[A-Za-z0-9_.]` rule — a key is a name, not a number, so
`call 5x(..)` still rejects).  The rule deliberately accepts every
MEASURED key shape verbatim — a segment may be pure symbols (`Rt.=`,
`Rt.>=`, `Rt.-`), start with `<` (`Rt.<-address`), start with `@`
(`Rt.@p`), end with `>`
(`Rt.address->`), or carry an inner `->` (`Rt.shen.str->bytes`); a
well-formed but unresolvable key is J2's reject, not the lexer's.
-}
isValidKey : String -> Bool
isValidKey tok =
    keySeg (ByteString.toList tok)


{-| One segment — a non-empty `keySegRun` — then either the end of the
key or `.` + another segment.  (Written as a scan over the characters —
the selfhost's String surface has no `split`.)
-}
keySeg : List Char -> Bool
keySeg cs =
    case keySegRun True cs of
        Just rest ->
            case rest of
                [] ->
                    True

                '.' :: after ->
                    keySeg after

                _ ->
                    False

        Nothing ->
            False


{-| The longest run of key body chars (`.` is NOT one — it separates
segments): `Just` the unconsumed remainder, `Nothing` when the run would
be empty.  `first` is the segment-start position, where a digit may not
lead.
-}
keySegRun : Bool -> List Char -> Maybe (List Char)
keySegRun first cs =
    case cs of
        c :: rest ->
            if isKeyBodyChar c && not (first && Char.isDigit c) then
                keySegRun False rest

            else if first then
                Nothing

            else
                Just cs

        [] ->
            if first then
                Nothing

            else
                Just []


isKeyBodyChar : Char -> Bool
isKeyBodyChar c =
    Char.isAlphaNum c || c == '_' || c == '-' || c == '+' || c == '=' || c == '<' || c == '>' || c == '@' || c == '*' || c == '/' || c == '?'


{-| Surface string content is one ASCII printable/space character.
(The 1-char `String` slices here can carry half a 2-part UTF-16 unit,
which is exactly why the check is list-shaped.)
-}
isSurfaceChar : String -> Bool
isSurfaceChar s =
    case ByteString.toList s of
        [ c ] ->
            let
                code =
                    Char.toCode c
            in
            code >= 32 && code <= 126

        _ ->
            False


surfaceCharReport : String -> String
surfaceCharReport s =
    case ByteString.toList s of
        [ c ] ->
            " code " ++ ByteString.fromInt (Char.toCode c)

        _ ->
            " a 2-part UTF-16 unit"



-- ============================ error rendering ============================


{-| The lane's ONE `PARSE` error: ParserFast's dead ends as a `MidcError`.

TAG `PARSE`, no KEY (a syntax error has no defun scope to name — the header or
the defun it would name may be exactly what failed to parse), no HINT (the fix
is "spell what the rule says is expected"; a syntax error has no alternative
spelling to suggest). The SPAN is a POINT at the position the parser gave up
at: `DeadEnd.row`/`DeadEnd.col` are already 1-based in ParserFast's own
convention (ParserFast.elm:202), so `offsetOfRowCol` inverts `Ast.rowColOf`
against the same source and `Ast.renderSpan` resolves the point back to that
exact row/col — one caret, at the reported column. The reported position is
RENDERED here, never re-derived.

WHY THE RULE CARRIES EVERY DEAD END AND THE SPAN ONLY THE FIRST: ParserFast
collects all the alternatives that failed at the FURTHEST position
(`ExpectingOneOf`'s rope, ParserFast.elm:214-241), so several dead ends are
several spellings that would have been accepted AT THAT ONE POSITION — they
share the span by construction, and dropping all but the head would lose
information the previous `"; "` join carried. `problemText`'s 14 `Problem`
shapes stay distinct (this is a re-housing, not a collapse): each still names
what the parser expected.

The `[]` arm is unreachable through `ParserFast.run` (a `Bad` always carries at
least one dead end) and exists so the type is total; it degrades to a `Nothing`
span and says so, rather than inventing a position.
-}
parseError : String -> List DeadEnd -> Error.MidcError
parseError src deadEnds =
    case deadEnds of
        de :: _ ->
            let
                at =
                    offsetOfRowCol src de.row de.col
            in
            { tag = "PARSE"
            , title = Error.titleFor "PARSE"
            , rule = ByteString.join "; " (List.map (\d -> problemText d.problem) deadEnds)
            , hint = Nothing
            , key = Nothing
            , span = Just { start = at, end = at }
            }

        [] ->
            { tag = "PARSE"
            , title = Error.titleFor "PARSE"
            , rule = "unknown parse error"
            , hint = Nothing
            , key = Nothing
            , span = Nothing
            }


{-| The position as the banner's PATH slot: `"row:col"`.

WHY NOT A FILE NAME: `Parse` is text-only — it is handed a `String` and never
a path (the lanes that know `runtime.mid` vs `<Name>.mid` are `Mid.Rt`'s, and
they frame this rendered string rather than re-rendering it). Rather than
invent a name, the banner's path slot carries the one thing the parse lane
does know, so the payload's FIRST line is self-locating — which is what a
reader of a `cat`'d `.ssa` sees before the snippet.
-}
deadEndLabel : List DeadEnd -> String
deadEndLabel deadEnds =
    case deadEnds of
        de :: _ ->
            ByteString.fromInt de.row ++ ":" ++ ByteString.fromInt de.col

        [] ->
            ""


{-| The UTF-16 offset of a 1-based `(row, col)` in `src` — the inverse of
`Ast.rowColOf`, i.e. the number a point span needs so that `Ast.renderSpan`
prints the position the parser reported.

Only `\n` ends a row (ParserFast's own accounting: `skipWhileHelp` and
`skipWhileWhitespaceHelp` step `row + 1, col = 1` on `\n` and count a `\r` as
a COLUMN, ParserFast.elm:3079/:3177 — the same rule `rowColOf` uses), and a
column past the end of its line clamps to the end of the text, because the
parser can report one position past the last character.
-}
offsetOfRowCol : String -> Int -> Int -> Int
offsetOfRowCol src row col =
    let
        lineStart =
            ByteString.length
                (ByteString.join "\n" (List.take (max 0 (row - 1)) (splitLines src)))
                + (if row <= 1 then
                    0

                   else
                    1
                  )
    in
    min (ByteString.length src) (lineStart + max 0 (col - 1))


{-| One dead end as the COMPACT `row:col: message` fragment. NOT the lane's
error surface (that is `parseError`): this form is for a position that has to
ride INSIDE a `ParserFast.problem` message — the number-literal rejects below
build `"malformed number literal `1.5.2`: <this>"`, where the position belongs
in the sentence and a banner would nest a second render inside the rule.
-}
deadEndToString : DeadEnd -> String
deadEndToString de =
    ByteString.fromInt de.row ++ ":" ++ ByteString.fromInt de.col ++ ": " ++ problemText de.problem


{-| What the parser expected, per `Problem` shape — all 14 kept distinct, so a
`SYNTAX PROBLEM`'s rule names the token (``expected `]` ``) rather than saying
"parse failed". `Problem msg` passes our own custom rejections through
verbatim (Parse.elm's `ParserFast.problem` sites, e.g. `"expected an FFI width
(i32, u32, i64, u64, ptr, f64, void), found `u8`"`).
-}
problemText : Problem -> String
problemText p =
    case p of
        Expecting s ->
            "expected " ++ s

        ExpectingInt ->
            "expected an integer"

        ExpectingHex ->
            "expected hexadecimal digits"

        ExpectingOctal ->
            "expected octal digits"

        ExpectingBinary ->
            "expected binary digits"

        ExpectingFloat ->
            "expected a float"

        ExpectingNumber ->
            "expected a number"

        ExpectingVariable ->
            "expected a variable"

        ExpectingSymbol s ->
            "expected `" ++ s ++ "`"

        ExpectingKeyword k ->
            "expected keyword `" ++ k ++ "`"

        ExpectingEnd ->
            "unexpected input after the expression"

        UnexpectedChar ->
            "unexpected character"

        Problem msg ->
            msg

        BadRepeat ->
            "repetition"


firstProblem : List DeadEnd -> String
firstProblem deadEnds =
    case deadEnds of
        de :: _ ->
            deadEndToString de

        [] ->
            "unknown parse error"
