module Mid.RtLang.Check exposing
    ( DefunSig
    , EnumTable
    , PartCheck
    , StructTable
    , checkExports
    , checkExportsMidc
    , checkModule
    , checkModuleMidc
    , checkModulePartsMidc
    , checkProgram
    , enumConstant
    , enumsOf
    , externSig
    , ffiTable
    , fieldOffset
    , fieldOffsetInTable
    , fieldWidth
    , guardsHold
    , sizeofStruct
    , sizeofStructInTable
    , structAlign
    , structFields
    , structParamRoots
    , structRefTable
    , structSizeBytes
    , structSizeBytesInTable
    , structTable
    , structUnrooted
    , structUnrootedMerge
    , structValFieldWords
    )

{-| Mid.RtLang.Check — the surface language's TYPECHECKER, judgments
J1-J14 of the tier-2 plan (`handoff-osier-tier2-midlang-plan`, THE
TYPECHECKER).  It runs when the compiler builds the Rt program — on EVERY
compile — and its `Err` is a compile error that fails the compile through
the existing `Err` plumbing (T7 wires the call: after
`Parse.parseModule`, call
`Check.checkExports exports arities` then
`Check.checkModule externTypes activeFlags module` —
`Check.checkProgram` is the decl-less delegate for the defun-only rows);
`Err msg` propagates exactly like `QbeLower.lower`'s).

NO INFERENCE, BY DESIGN.  Every binder declares its class (`word x = ..;`
/ parameters `x: val`) and every `EVar` resolves to the DECLARED class;
the checker only validates, it never deduces.  Inference would LAUNDER
class confusion, and class confusion IS the hazard this module exists
for: a `val` silently accepted into a `word` slot is precisely the bug
Lower catches late-and-cryptic (its "raw word binder" / "not a raw word"
errors, Lower.elm:1293/:1846) — here it is a loud reject with the defun
named.  An expression's class is always FIXED by its shape: literals
(int `:word`, float `:float`, string `:val`, `true`/`false` `:bool` (B1 —
`EBool`; the old `mkbool` sugar's tree is what the box still emits),
`mknil` `:val`, `'c'` `:word`), operators (the four families + `&& ||` via
`Ast`'s signature constants), builtins (`Ast.builtinClass`), `sizeof`
`:word`, a cast the TARGET's class, the three call forms, or a scope
lookup.

THE BOOL CLASS (B1, plan Q2 — the P1c seam's structural close).  `bool`
is over the 0/1 word and every bool expression lowers to a raw 0/1 TEMP
or a constant: comparisons, `[bool](w)`, a `bool` binder, `true`/`false`.
That closure is what makes a bool BINDER branchable where a `word` binder
is not: `word i = ..; if (i)` is rejected because the binder's
REPRESENTATION is the lowering's (a raw temp if its initializer was a
producer, a number-boxed SLOT otherwise — and the slot case is the
always-then misread the P1c review measured), while a bool binder's
representation is the CLASS's (a raw 0/1 temp, by the initializer rule
below), so `jnz` on it is exactly right.  Three consequences, each a loud
reject here rather than a QBE-layer surprise:
  * a `bool` BINDER's initializer must be a bool TEMP — a WORD compare
    (`EWordCmp`), a `[bool](w)` cast, or another bool binder.  Three
    shapes are rejected, each for the representation it would get: a
    LITERAL (`bool b = true;` — Lower's raw-Int binder reboxes as a
    NUMBER and a value test then reads tag 0: the always-then misread),
    a FLOAT compare (`RawFltCmp` is a word 0/1 that Lower's raw-word
    BINDER set deliberately excludes, so the binder would take the value
    path and fail there), and a bool JOIN (`If` is not a temp at all).
    A float compare is still branchable INLINE (`if (f < g)`) — it is
    only the binder that has no representation;
  * a constant bool CONDITION is rejected like `if (1)` (a constant
    branch is not a test);
  * `bool` as a PARAMETER or RESULT was B6's seat and B6 took it: the type
    grammar now spells `bool`, and THIS module is what refuses it in a
    value-ABI signature (`validateParams`/`validateSig`) — a bool is a 0/1
    word REGISTER, and a value-ABI parameter is a 40-byte Value slot.  A bool
    FIELD is still unspellable (a field is raw memory; the word ABI does not
    reach into the layout table).

THE JUDGMENTS ENFORCED HERE (T5 adds J7-J10):

  * **J1** — fixed operand/result classes everywhere: the four operator
    families (word ops/compares `:word`; float ops `:float`; `&& ||`
    `:val`), the builtin table, and the binder form `ty x = e;` (the
    initializer's class must BE the declared class — the DSL's
    never-bind-across-classes discipline).  Also two class facts the
    grammar pins but the parser cannot see:
      - an `if`/`SIf`/`?:` CONDITION is `:val` OR `:word`.  A bare
        `x == 1` is a WORD PRODUCER and is a legal condition AS-IS (the
        lowering jumps on the word directly — no box, no slot); the old
        spelling `mkbool(x == 1)` still works and lowers EXACTLY as it
        always did (the compatibility seat).  The OLD rule — condition
        must be `:val` — existed because the DSL's `jmpf` tested a
        boolean VALUE slot, so a raw word there was a runtime lie; the
        new word form tests the word directly.  The domain is a CONDITION
        that is a word PRODUCER — a compare, `tagis`, a word builtin, a
        rawcall — i.e. exactly the forms the lowering computes into a raw
        temp and `jnz`es on.  Three word SHAPES are rejected as
        conditions, each for a MEASURED reason: (a) a word-VALUED join
        (`(a == b) ? 1 : 0`, an `EIf`/`EIfBlock` whose branches agree on
        `:word`) — its value is a join, which needs a slot; (b) a word
        LITERAL (`if (1)`) — it lowers to `jnz 1` and the vendored qbe
        refuses a constant jump condition; (c) a bare word VARIABLE
        (`if (x)` for a `word x = ..` binder) — a binder whose
        initializer is not a raw-word producer is slot-boxed as a NUMBER
        and the checker cannot see the lowering's representation, so the
        branch would silently read as always-true.  Write the compare
        inline, or box a `:val`.  A `:float` word is still a reject (it
        is not a branchable word);
      - (B7) a `:val` CONDITION must be a BOXED BOOL — the existing
        val-cond path (`mkbool(..)`, `&&`/`||`, a `val` binder or call that
        holds one), which the runtime's own `if (isDup)`/`if (lessB)` sites
        need.  What B7 ENFORCES is the provable sliver: the fixed-tag `mk*`
        builders and a string literal can never hold a boolean, and the
        value test is false only for a boolean with payload 0 and TRUE for
        every other tag — so `if (mknum(0))` takes the then-branch.  See
        `unboxedValCond` and Ast's `val`-bridge rules (plan Q11);
      - (BOOLCOND) on the USER-MODULE path (`strictValCond`, True only from
        `Rt.checkLowerUserModule`) that sliver is not enough: a `val` binder
        or call whose bool-ness the checker cannot establish is
        ARM-DEPENDENT (word arm: `tag == tagTrue`, a non-boolean is falsy;
        val arm: `isBool && payload == 0`, truthy), so it is a J1 reject.
        The known set is per defun and flow-insensitive — see `valBoolSet`
        and `knownBool`; it counts a `bool` binder/PARAMETER and every bool
        shape the lowering BOXES at a `:val` slot (`mkbool`, `true`/`false`,
        `[val](b)`, `[bool](w)`, a `&&`/`||` of knowns, a join of knowns),
        and it reads a value BLOCK's diverging statement-`if` arms as well as
        its terminator (`knownBoolBlockWith`).  The runtime lane and the
        string door keep B7's rule (runtime.mid has 21 `if (<val binder>)`
        sites);
      - a LOCAL binder may not declare `:float` — float words are not
        let-bindable (MEASURED, Lower's rawFltArg: "A Var never appears —
        recompute"), so `float x = ..;` is a J1 reject: recompute the
        float expression at each use or bind it boxed via `mkflt`.
        (Parameters MAY declare `:float` — those exist for stage-6's
        rawAbi seats — this restriction is the SBind form only.)  This
        is the T4 decision Ast's header delegates here.
  * **J2** — `call Key`: `Key` must be a full `Rt.*` key and resolve in
    the surface defun set (order-independent — Rt bodies are mutually
    recursive) UNION the extern table; arity must match; arguments are
    checked against the callee's DECLARED parameter classes — for a TYPED
    extern seat (an exported key) the declared Osier types, projected to
    mid-c classes; for an unexported key the arity-only fallback (all
    `:val`, today's behaviour) — and the result is the callee's declared
    return class.
  * **J3** — `rawcall sym`: `sym` must be in `Ast.rawcallArity`, the
    arity must match, every argument and the result are `:word`.  This
    per-symbol table is the enforcement seat for the rawAbi caveat: the
    plan MEASURED that "rawcall caps at 3 usable args" is NOT in the tree
    today (mmap passes 6), so stage-6's future `rawAbi` defuns must JOIN
    `Ast.rawcallArity` when they land, and any per-symbol cap is enforced
    THERE — not here, not in Lower.
  * **J4** — `recur` arity must EQUAL the enclosing defun's parameter
    count, and each argument must match the parameter's declared class.
    An unsaturated `recur` would be demoted by the classifier to a plain
    call — the loop silently stops being a loop — so it is caught here,
    statically.
  * **J5** — scope discipline: unbound names, duplicate parameters, and
    USE-BEFORE-BIND.  Locals are STRICTLY ORDERED (the selfhost front
    end's own lesson, Rt.elm:531-545): an `SBind`'s initializer is
    checked BEFORE the binder enters scope, and a later statement cannot
    see an earlier statement's name until it is bound — exactly the shape
    the lowering produces (each statement becomes one nested `Let`).
    Shadowing IS allowed (a rebind is a fresh id, like the DSL's distinct
    b's); a shadowing initializer still sees the OUTER binding.
  * **J6** — every `return e` class-matches the defun's declared `-> ty`.
  * **J7** — the DIVERGENCE RULE (plan L6, the honest floor): a MID-BLOCK
    `if` (an `SIf` statement) is legal ONLY when at least one branch
    DIVERGES — `diverges` reads the block's terminator alone (`return`/
    `recur` always; a terminating `if` only when BOTH branches diverge).
    With both branches falling through, the block could only be lowered
    by continuation duplication (exponential in a chain) or a Case node
    (forbidden — the `Rt.=` regress), so it is REJECTED with the plan's
    exact floor: "bind through ?: or make it the last statement".  No
    join is invented.  Two further pins, stated so the rule is total:
      - a TERMINATING `if` (`TIf`) is not subject to the both-branches
        rule — its fall-through is the value join (L5) — but a `TIf` with
        a MISSING `else` needs a diverging then-branch (L5: "else is
        REQUIRED except when the then-branch diverges": the false path
        is the block's fall-through, and a falling then-branch leaves it
        with no value);
      - `diverges` ignores statements: dead code after a both-diverging
        mid-block `if` is not chased (its statements keep their own J7
        obligations), and a deeper one-sided divergent `if` does NOT make
        an enclosing branch diverge — the branch can still fall through
        its inner `if`'s false path.
    THE REMAINING HOLE, flagged for T6: a defun-level terminating `if (c)
    { return a; }` (else-less, diverging then — the early-exit guard)
    passes here; its false path has no value, and only T6's else-nesting
    knows whether a continuation exists to fill the else slot.  If T6
    cannot merge, ITS error fires there — nothing passes silently.
  * **J8** — the `@flag` guards.  The flag environment is a PARAMETER
    (`List Flag`, the ACTIVE set — `Ast.Flag` is Rt.elm's three build
    switches `consArr`/`rec`/`eqPtrFast` — T7 derives the list from
    `Rt.program`'s three Bools — plus the WIDTH pair `W32`/`W64`, which
    `Rt.activeFlags` provides from `Flags.wordWidth`), so the module stays
    pure.  A defun is
    ACTIVE iff every one of its guards holds.  Every key must have
    EXACTLY ONE active defun: two or more active → reject (variants
    sharing one logical key must be mutually exclusive); zero active →
    reject (a key with no active definition is a silent hole — rtDeps
    still routes to it).  The MEASURED use is complementary variant pairs
    (the consArr/rec/eqPtrFast variation — 4 keys plus helperDefuns' rec
    emission), where exactly one arm holds per flag combination; guards
    deliberately do NOT conditionally omit a defun.  `surfacesOf`
    therefore resolves each key to its ONE active signature — the T4
    "last defun wins" note is closed loudly: duplicate unguarded keys
    are two active variants, a J8 reject.
  * **J9** — NOT CHECKED, DELIBERATELY.  Allocating/safepoint is DERIVED
    from the produced tree by `Mid.Rt.allocating`'s fixed point (plan
    fact F3); the existing TestMain partition rows are the enforcement.
    A checker-side J9 here could only disagree with the derived truth, so
    this module adds nothing for it.
  * **J10** — every `withroots` id must name a `:val` binder IN SCOPE at
    that point (a parameter or an earlier binder).  WithRoots roots
    EXISTING values for the block's duration; it does not create them.
    Inside the block the ids are re-bound `:val` — T4's half (what the
    roots ARE); the outer-scope check is this unit's.
  * **J11** — the STRUCT TABLE (round-1 §2, midlang-a1).  The file-scoped
    `struct`/`enum` declarations build two tables carried in `Env`: the
    struct table (`name -> ordered fields with computed word offsets` plus
    the struct's SIZE in words) and the enum table (`name -> constant name
    -> value`).  Rejections: a duplicate declaration name (struct AND enum
    names share ONE file-scoped namespace — `*S` and `Enum.c` must never
    be ambiguous); a duplicate field name inside one struct; a `float`
    field (Mid.Ir has no raw-memory f64 load node — a float field cannot
    lower, named, never silently word-typed); a pointer-to-unknown-struct
    field type (`f : *Nope` — the name must resolve in the table, looked
    up ORDER-INDEPENDENTLY so `struct A { b : *B; } struct B { .. }`
    forward pointers work); self-reference BY VALUE (`next : S`) would be
    infinite size and is REJECTED — but the U1 grammar has no struct-value
    `Type` constructor, so the rejection is STRUCTURAL today (a bare
    Uppercase field name is a parse reject, "expected a type"); the
    judgment's seat lands with B2's nested-struct unit.  Self-reference BY
    POINTER (`next : *S`) is the only recursion and is legal (one word).
    Layout is declaration-order, word-granular: `word`/`*T` = 1 word,
    `val` = 5 words inline.  The SAME table is the one the lowerer (A2)
    consumes — no second copy to skew.
  * **J12** — POINTER COERCIONS, the one-way matrix (round-1 §2, the
    design's load-bearing part).  `word -> *T` (any T) is legal at a typed
    binder — the view-cast, the direction the source spells.  `*T -> word`
    is legal wherever a word is expected (a pointer IS a word: binders,
    returns, rawcall/word builtin slots, comparisons).  `*S -> *word` is
    legal (the universal raw view — the mark-stack/freelist overlap
    sites).  EVERYTHING ELSE — `*S1 -> *S2` (cross-struct), `*word -> *S`,
    `*val -> *S` — is a REJECT: go through a `word` binder, one named
    line.  The only unchecked direction is `word -> *T`, which is exactly
    the source-spelled one.  The FIREWALL sits on top: a pointer operand
    in ARITHMETIC (`p + 1`, `p - 1`, `p & 3` — any `EWordBin`) is a J12
    REJECT even though `*T -> word` otherwise holds, because byte/word
    address math must happen on a `word` binder (bind `word w = p;`
    first) — no context-dependent scaling exists anywhere; struct-scaled
    math happens only through `p[i]`.  Pointer COMPARISON (`p == 0`,
    `p != 0`, `p < q`) is legal — it is address comparison, no scaling.
  * **J13** — FIELD/INDEX/DEREF rules (round-1 §2).  `p->f` / `p->f = e`:
    `p : *S`, `f` a field of `S`; the expression's class is the FIELD's
    declared class; a store class-checks `e` against the field class (a
    `val` into a `word` field is a J13 reject — never less checked than
    today's `wstore`).  `p[i]` / `p[i] = e`: `p : *word` (word element,
    `wload` stride), `p : *val` (val element, `vecload` stride), or
    `p : *S` (struct-scaled — the element read is the WORD at the element
    base, `RawWordLoad { index = i * sizeofS , unit = UnitMachine}` per round-1 §3; v1 has no
    struct values to yield); the index is a word offset.  `*p`: `*word`
    only, `:word`.  Chains `a->b->c` / `a->tab[i]` compose through the
    field/index classes.
  * **J14** — the ENUM table (round-1 §2).  Duplicate enum name (with any
    declaration) and duplicate constant name INSIDE one enum are rejects.
    An enum constant is an `EInt` alias (C-style named word constant) for
    every subsequent judgment — the `Enum.c` EXPRESSION form is not in the
    U1 grammar, so at A1 the table is built and validated and the alias
    rule is the seat the constant-expression grammar lands into.

POSITIONS — THE SEAT IS HERE, THE SENTENCE IS NOT.  The plan asks every
rejection to carry `defun:line:col`.  MEASURED (before the span retype):
the T1 AST carried NO source positions — no `Exp`/`Stmt`/`Term`
constructor had one — so a rejection could only name the DEFUN KEY, the
judgment number and the nearest NAMED construct (binder name,
builtin/symbol/key spelling, operand classes).  Every message in this
module still says exactly that, and this unit changes none of them.

The spans have since landed in `Ast` (`Span` on `Defun.span`, a `Located
Stmt`/`Located Term` at every point of a `Block`, and `Module.source`
carrying the module text verbatim), and the checking context now carries
the two values a position needs:

  * `ctx.cur` — the span of the ENCLOSING located node being walked (the
    `Located Stmt` or `Located Term` in hand, and `Defun.span` at the
    defun walk).  STATEMENT-LEVEL BY DESIGN: a nested walk (a binder's
    initialiser, a call's argument) keeps the enclosing statement's span,
    so the caret underlines the STATEMENT LINE and the prose names the
    operand.  `Exp` carries no span, so there is no subexpression caret
    to offer — that is a stated gap, not an oversight.
  * `ctx.src` — the module source text, so a rejection can quote the
    offending line.

NOTHING READS EITHER FIELD YET.  This is a DEAD SEAT, deliberately: it
lands BEFORE the message migration so that each error site is touched
once, in the unit that rewrites its message, rather than twice.  A dead
seat is not a shipped feature — until that migration lands, a rejection
still carries no position and no row in this tree can tell the
difference.  Do not mistake the field's presence for the capability.

The span is never SYNTHESIZED here: `cur` is threaded from the caller
that HAS the `Located` node (`stmtsFold`, `checkBlock`, `forInit`,
`checkForStep`), and `src` from `Module.source` down the walk
(`checkModule` -> `checkAll` -> `checkDefun` -> `ctxOf`).  The decl-less
`checkProgram` lane has no module text to thread; the value it carries
and WHY that value is honest are stated at its construction site.

SELFHOST DISCIPLINE (the mid-lane hazard, Rt.elm:531-545): every helper
is a TOP-LEVEL definition — the mutually recursive walk
(`checkExp` ⇄ `checkArgs` ⇄ `checkBlock` ⇄ `checkStmt` ⇄ `checkTerm`)
closes through top-level bodies, never let-bound, because the selfhost
front end resolves let binders strictly in order.  The module uses only
`Dict`/`List`/`String` functions MEASURED in the selfhost's merged global
table (Resolve.elm's dotted rows + core-libs): no `String.uncons`, no
`Debug`, and all `Maybe`/`Result` handling goes through `case`.

BACKEND-NEUTRAL (the `Mid.Rt` contract): imports are `Dict` and
`Mid.RtLang.Ast` only — no `Mid.Ir`, no QBE type.

-}

import Dict exposing (Dict)
import Mid.RtLang.Ast
import Mid.RtLang.Ast as Ast
    exposing
        ( AggShape(..)
        , ArrayInit(..)
        , Block
        , Builtin(..)
        , Decl(..)
        , Defun
        , EnumEntry
        , Exp(..)
        , Export
        , ExportSig
        , FfiParam
        , FfiSig
        , FfiTy(..)
        , Field
        , Flag(..)
        , FlagGuard(..)
        , FltBinOp(..)
        , FltCmpOp(..)
        , Key
        , Located
        , Module
        , OTy(..)
        , PTy(..)
        , Param
        , Program
        , Sig(..)
        , SizeTarget(..)
        , Stmt(..)
        , StructInit(..)
        , StructMember(..)
        , Sym
        , TailTarget(..)
        , Term(..)
        , Type(..)
        , WordBinOp(..)
        , WordCmpOp(..)
        , allBuiltins
        , builtinClass
        , builtinName
        , fltBinSig
        , fltCmpSig
        , rawcallArity
        , splitArrow
        , wordCmpSig
        )

import Mid.RtLang.Error as MidErr



-- ============================ the environment ============================


{-| What J2 resolves `call` targets against, supplied by the caller so the
module stays pure and testable: the surface signatures are derived from
the program itself; `externs` maps an extern `Rt.*` key to its DECLARED
signature (M2's typed extern table, the old arity-only table grown).  An
EXPORTED key carries its Osier types (`ExportSig`, projected to mid-c
classes); an unexported key carries the arity-only fallback (`valArity n`
— all-`:val` in, `:val` out, today's behaviour).  A surface defun's own
word/float params are honoured from its declared signature.
-}
type alias Env =
    { surfaces : Dict Key ( List Type, Type )
    , externs : Dict Key ExportSig
    , structs : StructTable
    , unrootable : Dict String Bool
    , enums : EnumTable
    , ffi : Dict Sym FfiSig

    -- The group's EXPORTED TYPE NAMES (module name -> bare names), empty for a
    -- standalone module.  It answers one question `structs` cannot: when a
    -- dotted name is absent from `structs`, is it because no module of that name
    -- is in the compile, or because that module keeps the type PRIVATE?
    -- (`validateTypeAt`'s J11 message split, handoff-midc-xmod-types §S10.)
    , typeModules : Dict String (List String)
    }


{-| One struct field with its computed BYTE offset (declaration order, the
`Field` plus the offset `layoutOf` derived — cffi U6 made the unit bytes, so
`events` in a `{ i32; u16; u16 }` is at byte 4).  The LOWERER (A2) consumes
this SAME shape — name -> ordered fields -> (type, width, offset) — the
one-table property: no second copy to skew (plan risk R2).  `width` rides
along from the declaration because the ACCESS needs it (which load/store
mnemonic and sign rule), and taking it from the table the layout came from is
what makes a field laid out at one width and accessed at another
unrepresentable rather than merely tested.
-}
type alias StructField =
    { name : String
    , ty : Type
    , width : Maybe FfiTy
    , offset : Int
    }


{-| One struct's layout: the ordered fields (byte offsets derived), the
struct's SIZE in BYTES (the last field's end rounded up to `align`), and that
alignment (the widest field's, 1..8 — so `sizeof` is a multiple of it, exactly
as C's rule says).
-}
type alias StructInfo =
    { fields : List StructField
    , size : Int
    , align : Int
    }


{-| The struct table: name -> layout.  Built from the file-scoped `struct`
declarations; field/pointer resolution reads THIS table.
-}
type alias StructTable =
    Dict String StructInfo


{-| The enum table: name -> (constant name -> value).  C-style named word
constants; the `Enum.c` expression form is `enumConstant`'s (S4b) — it reads
THIS table, so an imported enum (`export type Owner.E`, injected by the
resolver) is usable exactly like a local one.
-}
type alias EnumTable =
    Dict String (Dict String Int)


{-| One defun's walking context: the program-wide env, the enclosing defun
(for J4's arity and J6's return class) and the binder scope (J5).
-}
type alias Ctx =
    { env : Env
    , key : Key
    , params : List Param
    , ret : Type
    , scope : Dict String Type
    , loops : Int -- (B4) the ENCLOSING loop depth: a break/continue needs one
    , abiWord : Bool -- (B4) is this defun's signature the WORD ABI (Ast.wordAbiSig)?
    , tailPos : Bool
      -- (U1) is the block being checked the defun's TAIL position?  TRUE for
      -- the body and inherited by an `if` arm that is itself in tail
      -- position; FALSE inside a loop body, a value block (`?:`/`withroots`)
      -- and a MID-BLOCK `if` arm.  Only `tailcall` reads it: a tail call is
      -- legal exactly where control leaves the defun, and nothing else in the
      -- grammar can tell the two apart (a `return` is legal anywhere).
    , valuePos : Bool
      -- (J17) is the VALUE of the block/expression being checked USED by its
      -- consumer?  TRUE for the defun's body and for any OPERAND (every
      -- `checkExp` door sets it), FALSE where a value is DISCARDED: a loop
      -- body's own value (the loop stores it into a scratch slot and takes
      -- the back edge) and an effect statement's expression (bound to a dead
      -- `_eff`).  The value-transparent forms — `EIfBlock`'s arms, `EWithRoots`'s
      -- block and the `?:` branches, whose value IS the sub-block's — pass it
      -- down through `checkBlock`/`checkExpAt`.  Only J17 reads it.
    , frameAddr : Dict String String
      -- (B4b) J13's provenance set: binder name -> the frame PLACE whose
      -- address it holds (`*S p = &s` -> p |-> "&s").  Populated at a bind
      -- whose initialiser is a frame address, and any assignment to the name
      -- REMOVES it (a `word`/`*T` binder may be reassigned by the auto-cell,
      -- so an alias cannot be assumed to survive a store).  Read only by the
      -- escape rule — it never affects typing.
    , strictValCond : Bool
      -- (BOOLCOND) is the USER-MODULE path's KNOWN-BOOL condition rule on?
      -- TRUE only from `Rt.checkLowerUserModule` (Rt.elm:993); the runtime lane
      -- (`Rt`'s `surf`, Rt.elm:437) and the string door (`checkModule`,
      -- `checkProgram`, TestMain's `chkModuleFlagsMidc`) pass FALSE and keep
      -- today's rule — runtime.mid's own 21 `if (<val binder>)` sites depend on
      -- it and no "this val is a bool" spelling exists to rewrite them with.
      -- Read only by `checkCond`'s `Ok TVal` arm.
    , knownBools : Dict String ()
      -- (BOOLCOND) the defun's KNOWN-BOOL binder set — every NAME whose every
      -- declaration in this defun is a known bool: a `val` binder whose
      -- initialiser is known, a `bool` binder (a raw 0/1 temp), a `bool`
      -- PARAMETER (a greatest fixed point, computed ONCE in `ctxOf` before the
      -- walk, so a condition sees the same answer wherever it stands).  Keyed
      -- by NAME because this language's scope is one flat Dict per defun: a
      -- shadowing re-declaration replaces the name, so it must demote it too.
      -- Read only by `knownBool`, and only when `strictValCond` is on.
    , demotedBools : Dict String ()
      -- (BOOLCOND FIX ROUND) the DEMOTED names: a name with at least one
      -- known-bool declaration AND at least one that is not, so the flat scope
      -- made it unknown (the fixed point dropped it).  Read only by
      -- `valCondWhat`, so the reject can say WHY an `mkbool`-bound name is
      -- refused — a re-declaration of it elsewhere in the defun.
    , cur : Ast.Span
      -- THE POSITION SEAT (see the POSITIONS note in the header): the span
      -- of the ENCLOSING located node — the `Located Stmt` or `Located Term`
      -- being walked, and `Defun.span` at the defun walk.  Statement-level
      -- on purpose: a nested walk keeps the enclosing statement's span.
      -- DEAD SEAT: no error site reads it yet, and it never affects typing.
    , src : String
      -- The module source text, verbatim (`Ast.Module.source`), so a
      -- rejection can quote the line `cur` points at.  Carried, not
      -- consulted; the decl-less lane carries the empty source for the
      -- reason stated at that construction site.  Also a dead seat.
    }



-- ============================ rejections ============================


{-| The lane's ONE error record (`Mid.RtLang.Error`), aliased so every
signature below reads `Result MidcError a` instead of a qualified name: this
module CONSTRUCTS rejections, it does not define their shape.  The renderer and
the tag-to-title table live there for the same reason the offset-to-position
arithmetic lives in `Ast` — one implementation, not one per caller.
-}
type alias MidcError =
    MidErr.MidcError


{-| ONE rejection: the judgment tag, the ONE-SENTENCE rule, the FIX when there
is one, the defun and the span.  Every message site in the walk below builds
its error through these three constructors, so the record's shape — and the
tag-to-title table that goes with it — is decided in ONE place.

`span` is `ctx.cur`, the seat `Ctx` documents: the enclosing `Located Stmt` or
`Located Term`, or `Defun.span` at the defun walk.  A site therefore never
invents a position — the caller that HAS the located node supplies it — and the
sentence names the operand, because D1 put the caret under the STATEMENT line
and gave no `Exp` a span.  `key` is `Just ctx.key`: the defun is the locator in
a file that holds hundreds of them (runtime.mid has ~358).

THE RATIONALE IS NOT IN THE STRING.  Why a law exists — what the lowering does,
which binder node reads back as what, which walker would misread it — lives in
a source comment beside the judgment and cites the same J-tag.  The reader gets
the law and the fix; the maintainer keeps the reason.
-}
reject : Ctx -> String -> String -> MidcError
reject ctx tag rule =
    { tag = tag
    , title = MidErr.titleFor tag
    , rule = rule
    , hint = Nothing
    , key = Just ctx.key
    , span = Just ctx.cur
    }


{-| Attach the FIX, which the renderer prints as the `Hint:` line: the
sentence a reader can ACT on, never the rationale (see `reject`).  Used as
`reject ctx tag rule |> withHint "..."` so a site states the law first and the
next move second, in that order on the page as in the message.
-}
withHint : String -> MidcError -> MidcError
withHint hint e =
    { e | hint = Just hint }


{-| OVERRIDE the banner title, for a site whose failure KIND is not the one its
tag is named for.  `reject` takes `title` from `MidErr.titleFor`, i.e. from the
TAG, and a tag can carry more than one kind: J2 is resolution AND arity AND
argument classes (Check.elm:118-125), J13 is the field/index/deref classes AND
the frame-escape rule (Check.elm:200-215).  A tag is a MACHINE field — pinned
by TestMain's tag rows and by `tools/qbe/qbe-check.sh`'s `grep -q` rows — so
the split happens HERE, in the human-facing title, never by inventing a tag.

MEASURED before this unit: every one of the 120 sites took the tag's default,
so `call 'X' takes 2 argument(s), got 1` rendered under `-- UNKNOWN NAME` and a
mid-block divergence-rule reject rendered under `-- BAD LAYOUT`.  Both banners
were false, and the banner is the loudest line in the message.
-}
withTitle : String -> MidcError -> MidcError
withTitle title e =
    { e | title = title }


{-| A rejection at the DEFUN walk, where the node in hand is the `Defun`
itself rather than a walk context: the same record `reject` builds, with the
defun's own header span (`Defun.span`) as the position.  This is the seat the
signature judgments report against — the header line is what a duplicate
parameter or an illegal parameter class is about.
-}
rejectDefun : Defun -> String -> String -> MidcError
rejectDefun d tag rule =
    { tag = tag
    , title = MidErr.titleFor tag
    , rule = rule
    , hint = Nothing
    , key = Just d.key
    , span = Just d.span
    }


{-| A rejection from a MODULE-LEVEL judgment — the declaration and extern
tables, which have no defun and no position: `key` and `span` are both
`Nothing`, which is what the renderer's no-snippet path exists for.

The `rule` is kept VERBATIM: this lane's sites pass the sentence itself, not a
`"RtLang: <tag>: ..."` string, so there is no prefix to strip and nothing is
ever truncated.  U8 moved the last of those welded strings into rule + hint;
the drop-the-prefix tolerance U7 carried is gone with them.
-}
bare : String -> String -> MidcError
bare tag msg =
    { tag = tag
    , title = MidErr.titleFor tag
    , rule = msg
    , hint = Nothing
    , key = Nothing
    , span = Nothing
    }


-- ============================ entry point ============================


{-| Check a whole parsed program (J1-J8, J10).  `externs` is J2's typed
extern table (M2); `flags` is J8's ACTIVE flag set (T7 derives it from
`Rt.program`'s three Bools).  `Ok ()` means every defun passed; `Err e` is a
loud compile error — the structured record, fail-fast on the first rejection.

The record, not a string: a caller that has the module text renders it with
`Mid.RtLang.Error.render` (which is what `checkModule` below does), and a
caller that needs the tag as a machine field — TestMain's row drivers read
`oneLine` — never has to parse prose.
-}
checkProgram : Dict Key ExportSig -> List Flag -> Program -> Result MidcError ()
checkProgram externs flags program =
    checkModuleMidc externs flags False
        { header = { name = Nothing, exports = [] }
        , typeExports = []
        , typeModules = Dict.empty
        , decls = []
        , defuns = program

        -- `checkProgram` is handed a bare `Program`, not a `.mid` file: no
        -- source text reaches this function at all, and the AST it checks was
        -- itself carved out of a larger document by the caller.  Empty is the
        -- honest value here (there IS no module text), not a stand-in for one
        -- — a caller that wants a snippet must use the decl-carrying
        -- `parseModule` lane, whose Module carries the real text.
        --
        -- THE TRAP THIS VALUE SETS (a named gap, not a fix): the records this
        -- door produces can still carry `span = Just ...` — the defuns' spans
        -- were measured against the CALLER's document — while `source` here is
        -- "".  Every current caller of `checkProgram` reads `oneLine`, which
        -- never touches the span, so nothing renders a bogus snippet TODAY.
        -- A caller that feeds one of these records to `Mid.RtLang.Error.render`
        -- prints a gutter of row 1 over an empty line: the span is a real
        -- offset into a text this record does not hold.  Render only the
        -- decl-carrying lane's records (`checkModule`/`checkModuleMidc`), or
        -- render with the caller's own `{ source = ..., path = ... }`.
        , source = ""
        }


{-| Check a whole parsed MODULE (J1-J8, J10-J14) and hand back the RENDERED
rejection — the banner / rule / snippet / hint / footer form `Mid.RtLang.Error`
prints.  This is the door every existing caller uses (`Rt`'s two lanes
propagate the string straight into the `.ssa` payload, which is why the arc's
payoff arrives through THIS function and not only at a lane exit), and it is
`checkModuleMidc` plus the two facts only a `Module` has: its text, for the
snippet, and the name in its header, for the banner.

A caller that wants the RECORD — to choose its own banner path, or to prepend
the own-runtime note — calls `checkModuleMidc` and renders it itself.
-}
checkModule : Dict Key ExportSig -> List Flag -> Module -> Result String ()
checkModule externs flags module_ =
    Result.mapError
        (MidErr.render { source = module_.source, path = modulePath module_ })
        (checkModuleMidc externs flags False module_)


{-| The banner's path slot: `<HeaderName>.mid`, the plan's spelling for a user
module (its header name is MANDATORY — Rt.elm:590-592 — so the spelling is
unambiguous).  A module with no header name is not a file this lane can name,
so it gets the LANE's name rather than an invented filename.

NAMED GAP: the runtime lane's `runtime.mid` also carries a header (`module
Rt`), so a rejection in osier's OWN runtime reads `Rt.mid` here.  This function
cannot tell the two lanes apart — that is the lanes' knowledge, not the
checker's — and U10 renders those two lanes itself with the real path and the
own-runtime note.  A plausible-looking wrong filename would be worse than the
module name the checker actually knows.
-}
modulePath : Module -> String
modulePath module_ =
    case module_.header.name of
        Just name ->
            name ++ ".mid"

        Nothing ->
            "mid-c"


{-| Check a whole parsed MODULE and hand back the RECORD — the decl-carrying
pipeline `Rt.load` runs (the runtime.mid lane).  The file-scoped `decls` build
the struct/enum tables (J11/J14) BEFORE the defuns walk, and the tables ride in
`Env` for the field/index/deref/store and coercion judgments.  `checkProgram`
is the headerless, decl-less delegate the defun-only rows call.

`strictValCond` (BOOLCOND) is the USER-MODULE path's KNOWN-BOOL condition rule:
True from `Rt.checkLowerUserModule` only, False from the runtime lane
(`Rt`'s `surf`), `checkModule`/`checkProgram` and TestMain's string-door
helpers, which must behave exactly as they did before the rule existed.
-}
checkModuleMidc : Dict Key ExportSig -> List Flag -> Bool -> Module -> Result MidcError ()
checkModuleMidc externs flags strictValCond module_ =
    -- ONE PART, the module's own text: the parts door below is the only
    -- implementation, so a one-part check and an N-part check cannot drift.
    Result.mapError Tuple.second
        (checkModulePartsMidc externs flags strictValCond
            [ { name = modulePath module_, text = module_.source, defuns = module_.defuns } ]
            module_
        )


{-| ONE PART of a module split across files: the text its AST was parsed from
(the SPLICED text — see `Mid.Rt.spliceArm`) and that text's defuns.

The AST is per part, so every body-level rejection's `span` is a row of
`text`; that is what makes a multi-file runtime's diagnostics name the file an
editor opens (u12), instead of a row of a merged text no file has.
-}
type alias PartCheck =
    { name : String
    , text : String
    , defuns : Program
    }


{-| Check a module that arrived as PARTS, and say WHICH PART a rejection is in.

The judgments split by LEVEL, and the split is the whole point:

  * GROUP-LEVEL, over the UNION — `keyCheck` (a key's shape), `guardCheck`
    (exactly one active variant per key: a `@consArr`/`@!consArr` pair split
    across two parts is still a violation), `declCheck` (J11/J14/J15 over the
    union's decls, so a defun in part B may name a struct declared in part A).
    These see the whole module because the module IS the union.
  * PER-PART — `checkAll`, with the union's `Env` (so a part's body resolves
    the union's surfaces, externs, struct AND enum tables and type modules)
    and the PART's own text.  The `Env` carrying the union is what makes a
    cross-part CALL typecheck; the per-part text is what keeps the span
    honest.

A rejection names its part: the group-level ones by the defun `key` they carry
(a `key`-less one — the declaration tables, which have no position — names the
FIRST part, where the grammar puts the declared file's `decls`).  The lane
renders with that part's name and text.
-}
checkModulePartsMidc : Dict Key ExportSig -> List Flag -> Bool -> List PartCheck -> Module -> Result ( String, MidcError ) ()
checkModulePartsMidc externs flags strictValCond parts module_ =
    case keyCheck module_.defuns of
        Err e ->
            Err (partOfError parts e)

        Ok () ->
            case guardCheck flags module_.defuns of
                Err e ->
                    Err (partOfError parts e)

                Ok () ->
                    case declCheck module_.decls of
                        Err e ->
                            Err (firstPart parts e)

                        Ok tables ->
                            checkParts
                                (envOf externs flags module_.defuns module_.decls tables module_.typeModules)
                                strictValCond
                                parts


checkParts : Env -> Bool -> List PartCheck -> Result ( String, MidcError ) ()
checkParts env strictValCond parts =
    case parts of
        [] ->
            Ok ()

        p :: rest ->
            case checkAll env p.text strictValCond p.defuns of
                Err e ->
                    Err ( p.name, e )

                Ok () ->
                    checkParts env strictValCond rest


-- The part a group-level rejection belongs to: the part declaring the defun
-- its `key` names.  `firstPart` is the honest fallback (a key-less rejection,
-- or a key no part declares — which `checkExportsMidc` already refuses).
partOfError : List PartCheck -> MidcError -> ( String, MidcError )
partOfError parts e =
    case e.key of
        Nothing ->
            firstPart parts e

        Just key ->
            case List.filter (\p -> List.any (\d -> d.key == key) p.defuns) parts of
                p :: _ ->
                    ( p.name, e )

                [] ->
                    firstPart parts e


firstPart : List PartCheck -> MidcError -> ( String, MidcError )
firstPart parts e =
    case parts of
        p :: _ ->
            ( p.name, e )

        [] ->
            ( "mid-c", e )


{-| THE KEY AGREEMENT (M2, plan.md §2.5) — the FORWARD half, loud now.
`exports` is the module's export block; `decls` is the module's key -> DECLARED
shape map (surface defuns UNION DSL seats — `load` supplies it).  FOUR
rejections, each an `Err` that fails the load:

  * a DUPLICATE export for one key (two declared types for one name);
  * an export key naming NO defun in the module (a typo'd or renamed key
    — the declared type would sit in the typed table with nothing behind
    it);
  * an export whose DECLARED arity (`splitArrow`'s param count) disagrees
    with the defun's actual arity — the declared type is wrong, and J2
    would then check surface calls against a lying signature;
  * an export whose declared types project to a DIFFERENT class than the
    defun's own signature (`exportMismatch`) — the Osier-side import
    classifies every argument and the result from the DECLARED types, so a
    disagreement is a silent ABI clash at the one boundary the language
    cannot check afterwards (a `float` parameter is a `d` register the
    import can only fill with an `l` word: MEASURED, that shape segfaults).

The REVERSE half — "a defun intended to be reachable has an export" — is
DESIGNED here, not enforced here: an UNEXPORTED defun is MODULE-PRIVATE,
and the Osier import (M4) resolves ONLY against the export block, so a
private key named in an Osier `import`/call is rejected THERE.  In M2
nothing imports, so the reverse check is vacuous by construction.
-}
checkExports : List Export -> Dict Key DefunSig -> Result String ()
checkExports exports decls =
    Result.mapError MidErr.oneLine (checkExportsMidc exports decls)


{-| ONE KEY'S DECLARED SHAPE, as the export judgment sees it: the ARITY every
seat has, and — for a SURFACE defun — the mid-c parameter classes and result
its emitted signature is built from.  `types = Nothing` for a DSL-built seat:
`Mid.Ir`'s `Lam` binders carry no class, so the type comparison is skipped
there while the arity judgment still runs.  (`lamArity` is the seat's arity
source — the same reader the typed extern table's fallback uses.)
-}
type alias DefunSig =
    { arity : Int
    , types : Maybe ( List Type, Type )
    }


{-| The export judgment as a RECORD — the door `checkExports` renders, in the
same shape `checkModule` renders `checkModuleMidc` (the callers of both
propagate a `String` into the `.ssa` payload, so the string surface stays a
RENDERING adapter, not a second judgment).

EXPOSED since U13: `Mid.Rt`'s two lanes render THIS record with their own
banner path (`runtime.mid` + the own-runtime note, `<Name>.mid` for a user
module).  Before that they could only propagate `checkExports`'s string, so the
one family a user meets directly was the one rendered as a bare
`EXPORT: <rule>` line — no file, and U8's hint discarded.

MODULE-LEVEL, hence `bare`: the walk has an `Export` and neither a defun nor a
`Located` node, so `key` and `span` are both `Nothing` — the RULE carries the
key itself, and these render with no snippet.  NAMED GAP: `Export` has no span
in this arc (the plan's span table leaves it out), so the position half of
these two judgments arrives with the AST work that adds it.
-}
checkExportsMidc : List Export -> Dict Key DefunSig -> Result MidcError ()
checkExportsMidc exports decls =
    case exports of
        [] ->
            Ok ()

        e :: rest ->
            if List.any (\e2 -> e2.key == e.key) rest then
                Err
                    (bare "EXPORT"
                        ("key '" ++ e.key ++ "' is exported more than once") |> withTitle "NAMING PROBLEM"
                        |> withHint "one declared type per defun — delete the second export"
                    )

            else
                case Dict.get e.key decls of
                    Nothing ->
                        Err
                            (bare "EXPORT"
                                ("key '" ++ e.key ++ "' names no defun in the module") |> withTitle "UNKNOWN NAME"
                                |> withHint "every export must name an existing defun — fix the key, or add the defun it claims"
                            )

                    Just decl ->
                        let
                            ( declaredParams, declaredResult ) =
                                splitArrow e.sig.ty

                            -- THE EXPORT'S OWN NAMESPACE (handoff-midc-xmod-types
                            -- B6 revision): an `OPtr` in an export must name a
                            -- type of THIS module, and the defun spells it BARE,
                            -- so the projected name is de-qualified before the
                            -- comparison.  The prefix is the export KEY's own —
                            -- `parseUserModule` guarantees the key's prefix is
                            -- the module name, so no caller has to pass it.
                            prefix =
                                keyPrefix e.key

                            projectedParams =
                                List.map (\t -> dequalifyPtr prefix (project t)) declaredParams

                            projectedResult =
                                dequalifyPtr prefix (project declaredResult)
                        in
                        case firstForeignPtr prefix e.sig.ty of
                            Just bad ->
                                -- §S2/R10: an `OPtr` naming ANOTHER module is a
                                -- re-export by the back door — a private layout
                                -- crossing through a signature.  The closure rule
                                -- refuses the declaration side (QbeModule); this
                                -- is the signature side.
                                Err
                                    (bare "EXPORT"
                                        ("key '" ++ e.key ++ "' is exported with `*" ++ bad ++ "`, which is not a type of module '" ++ prefix ++ "'") |> withTitle "BAD SIGNATURE"
                                        |> withHint ("an export may only spell its own module's exported types — write `*" ++ prefix ++ ".<Name>`, or re-declare the type here")
                                    )

                            Nothing ->
                                if List.length declaredParams /= decl.arity then
                                    Err
                                        (bare "EXPORT"
                                            ("key '"
                                                ++ e.key
                                                ++ "' declares arity "
                                                ++ ByteString.fromInt (List.length declaredParams)
                                                ++ " but the defun has arity "
                                                ++ ByteString.fromInt decl.arity
                                            )
                                            |> withHint "make the export's arrow list match the defun's parameters"
                                        )

                                else
                                case decl.types of
                                    Just ( actualParams, actualResult ) ->
                                        case exportMismatch e.key projectedParams projectedResult actualParams actualResult of
                                            Just msg ->
                                                -- THE SHOULD-FIX OF THE REVIEW ROUND:
                                                -- the declared types are what the
                                                -- Osier-side import classifies
                                                -- arguments and the result from, while
                                                -- the callee's registers come from ITS
                                                -- signature.  A disagreement is a
                                                -- silent ABI clash — MEASURED before
                                                -- this check: `val -> val` over
                                                -- `float -> word` emitted
                                                -- `call $q_f(l %t0)` against
                                                -- `function l $q_f(d %a0)` and
                                                -- segfaulted (rc=139); `val -> val`
                                                -- over `word -> float` printed 0
                                                -- where 4.0 was meant.
                                                Err
                                                    (bare "EXPORT" msg |> withTitle "BAD SIGNATURE"
                                                        |> withHint "write the export's types to match the defun's signature exactly — the Osier-side import classifies every argument and the result from the DECLARED types, and the callee's registers come from the defun's own"
                                                    )

                                            Nothing ->
                                                checkFloatBoundary e rest decls

                                    Nothing ->
                                        checkFloatBoundary e rest decls


{-| The `float` half of the same boundary, unchanged by the fix round: the
import has no `d` -> `Float` boxing and no `Float` -> `d` unboxing, so a
correctly-spelled `float` position is still refused at the declaration, with
the wrapper it needs.
-}
checkFloatBoundary : Export -> List Export -> Dict Key DefunSig -> Result MidcError ()
checkFloatBoundary e rest decls =
    let
        ( declaredParams, declaredResult ) =
            splitArrow e.sig.ty
    in
    if project declaredResult == TFloat then
        -- THIS UNIT: the import boundary has no `d` -> `Float` boxing.
        -- `project` maps the opaque `float` atom to TFloat and every
        -- Osier-side `Float` to `:val`, so an export written `-> float`
        -- declares a callee that returns a `d` register while the Osier side
        -- reads the value as a `:val` — a silent ABI clash, and the only
        -- thing between it and the caller is the lowering's value-position
        -- error.  Refused here, at the declaration.
        Err
            (bare "EXPORT"
                ("key '" ++ e.key ++ "' is exported with a `float` result, and the import boundary has no `d` -> `Float` boxing yet") |> withTitle "BAD SIGNATURE"
                |> withHint ("export a `val` wrapper: `defun "
                                ++ e.key
                                ++ "v(n : val) -> val { return mkflt("
                                ++ e.key
                                ++ "(payload(n, 0))); }`"
                           )
            )

    else if List.any (\t -> t == TFloat) (List.map project declaredParams) then
        -- DPARAM: the PARAMETER half of the same boundary gap.  `project`
        -- maps the opaque `float` atom to TFloat, so an export written
        -- `float -> val` declares a callee that reads a `d` register while
        -- the Osier side hands it a BOXED `:val` pointer — the mirror
        -- image of the `d` -> `Float` case above, and refused at the same
        -- declaration for the same reason: the only thing between the two
        -- would be a silent ABI clash.
        Err
            (bare "EXPORT"
                ("key '" ++ e.key ++ "' is exported with a `float` parameter, and the import boundary has no `Float` -> `d` unboxing yet") |> withTitle "BAD SIGNATURE"
                |> withHint ("export a `val` wrapper that takes the number and converts: `defun "
                                ++ e.key
                                ++ "v(n : val) -> val { return "
                                ++ e.key
                                ++ "([float](payload(n, 0))); }`"
                           )
            )

    else
        checkExportsMidc rest decls


{-| THE DECLARED-VS-ACTUAL COMPARISON (the review round's should-fix): every
position where the export's projected classes disagree with the defun's own
signature, as the message body the reject carries (`Nothing` = they agree).
Parameters are compared in order, then the result — the order the reader reads
the signature — and the message names BOTH whole signatures so a reader sees
which side is wrong without opening the defun.

WHY A REJECT AND NOT A WARNING: the Osier-side import call site classifies each
argument and the result from the export's DECLARED types, while the callee's
registers come from the defun's own signature.  When the two disagree the
caller writes one class and the callee reads another — and for a `float`
parameter that is not a wrong number but a segfault (a `d` register read where
an `l` word was passed; MEASURED rc=139 on the pre-fix tree).  The comparison
is EXACT `Type` equality after `project`, not merely the register class: a
`val` where the defun declares `word` is a tagged word read as a raw one, the
same silent break one class over.
-}
exportMismatch : String -> List Type -> Type -> List Type -> Type -> Maybe String
exportMismatch key declaredParams declaredResult actualParams actualResult =
    let
        paramNotes =
            paramMismatches 1 declaredParams actualParams

        resultNotes =
            if declaredResult == actualResult then
                []

            else
                [ "the result is `"
                    ++ typeStr actualResult
                    ++ "` where the export declares `"
                    ++ typeStr declaredResult
                    ++ "`"
                    ++ classNote declaredResult actualResult
                ]
    in
    case paramNotes ++ resultNotes of
        [] ->
            Nothing

        notes ->
            Just
                ("key '"
                    ++ key
                    ++ "' declares `"
                    ++ arrowStr declaredParams declaredResult
                    ++ "` but the defun's signature is `"
                    ++ arrowStr actualParams actualResult
                    ++ "`: "
                    ++ ByteString.join "; " notes
                )


paramMismatches : Int -> List Type -> List Type -> List String
paramMismatches i declared actual =
    case ( declared, actual ) of
        ( d :: ds, a :: as_ ) ->
            let
                here =
                    if d == a then
                        []

                    else
                        [ "parameter "
                            ++ ByteString.fromInt i
                            ++ " is `"
                            ++ typeStr a
                            ++ "` where the export declares `"
                            ++ typeStr d
                            ++ "`"
                            ++ classNote d a
                        ]
            in
            here ++ paramMismatches (i + 1) ds as_

        _ ->
            []


arrowStr : List Type -> Type -> String
arrowStr params result =
    ByteString.join " -> " (List.map typeStr params ++ [ typeStr result ])


{-| The register-class consequence appended to a mismatch note: a `float` is the
only `d` class, so a `d` on the defun's side is the crossing the import cannot
make at all (it has no unboxing, only `l` words); every other disagreement is a
representation break one class over (a tagged `val` word read as a raw word,
and back).
-}
classNote : Type -> Type -> String
classNote declared actual =
    if actual == TFloat then
        " — a `d` register, which the value-ABI import cannot pass"

    else if declared == TFloat then
        " — the import has no `Float` -> `d` unboxing"

    else
        " — a different representation, so the callee would read the other class"


{-| The MODULE half of a key (`Geo.getx` -> `Geo`) — the namespace an export
line's `OPtr` must be spelled in (handoff-midc-xmod-types B6 revision).  Built by
`String.slice` walking rather than `String.split`/`String.toList`: this module is
in the selfhost seed, and the split/replace family is OUT of the subset.
-}
keyPrefix : String -> String
keyPrefix key =
    keyPrefixFrom 0 key


keyPrefixFrom : Int -> String -> String
keyPrefixFrom i key =
    if i >= ByteString.length key then
        key

    else if ByteString.slice i (i + 1) key == "." then
        ByteString.slice 0 i key

    else
        keyPrefixFrom (i + 1) key


{-| De-qualify the export's own pointer names for the `exportMismatch`
comparison: `*Geo.Pt` (the export line) and `*Pt` (the defun's signature) are the
SAME type, because the exporter declares `Pt` in its own module.  This is the
mirror of the importer-side rename (`Mid.QbeModule`), and both are view-dependent
for the same reason: a name is written in the namespace of the file.
-}
dequalifyPtr : String -> Type -> Type
dequalifyPtr prefix ty =
    case ty of
        TPtr (PStruct sname) ->
            if ByteString.startsWith (prefix ++ ".") sname then
                TPtr (PStruct (ByteString.slice (ByteString.length prefix + 1) (ByteString.length sname) sname))

            else
                ty

        _ ->
            ty


{-| The first `OPtr` in an export type that does NOT name the export key's own
module (§S2/R10: a signature may not re-export another module's type).
-}
firstForeignPtr : String -> OTy -> Maybe String
firstForeignPtr prefix ty =
    case ty of
        OPtr sname ->
            if ByteString.startsWith (prefix ++ ".") sname then
                Nothing

            else
                Just sname

        OArrow a b ->
            firstForeignPtrList prefix [ a, b ]

        OCon _ args ->
            firstForeignPtrList prefix args

        OForall _ t ->
            firstForeignPtr prefix t

        OExists _ t ->
            firstForeignPtr prefix t

        _ ->
            Nothing


firstForeignPtrList : String -> List OTy -> Maybe String
firstForeignPtrList prefix tys =
    case tys of
        [] ->
            Nothing

        t :: rest ->
            case firstForeignPtr prefix t of
                Just bad ->
                    Just bad

                Nothing ->
                    firstForeignPtrList prefix rest


{-| The one program-shape check this unit owns: a defun's key must be a
namespace-QUALIFIED key (a dotted `Mod.name`).  The `Rt.*`-only rule M2
landed generalized to this: since M3 the surface also defines USER `.mid`
modules, whose defun keys are qualified by THEIR module name (`Foo.bar`),
so the checker can no longer assume the `Rt.` prefix (a stray bare
`defun getpid()` would be uncallable and unlowerable).  The namespace
OWNERSHIP — a user key must not be `Rt.*`, a key must not collide with
another module's — is the CALLER's collision rule (QbeModule, M3), not a
shape judgment here.  Guard exclusivity is J8, right below.
-}
keyCheck : Program -> Result MidcError ()
keyCheck program =
    case program of
        [] ->
            Ok ()

        d :: rest ->
            if isQualifiedKey d.key then
                keyCheck rest

            else
                -- NS RATIONALE: the runtime's keys are `Rt.*` and a user
                -- module's are qualified by ITS module name, so a stray bare
                -- `defun getpid()` is uncallable (nothing can spell its key)
                -- and unlowerable.  NAMESPACE OWNERSHIP — a user key must not
                -- be `Rt.*`, two modules must not collide — is the caller's
                -- rule (QbeModule); this is only the SHAPE.
                Err
                    (rejectDefun d "NS"
                        ("defun key '" ++ d.key ++ "' must be namespace-qualified (a dotted 'Mod.name')")
                        |> withHint "qualify it with its module name (`Rt.` for the runtime, its own name for a user module)"
                    )


{-| A key is namespace-qualified when it carries at least one `.` (a
`Mod.name` key).  The runtime's are `Rt.*`; a user module's are qualified
by ITS module name (M3).  `String.toList` + `List.any` rather than
`String.contains` (absent from the selfhost Prelude).
-}
isQualifiedKey : String -> Bool
isQualifiedKey key =
    List.any (\c -> c == '.') (ByteString.toList key)


{-| J8 — the `@flag` guard exclusivity walk: every key must have EXACTLY
ONE active defun under the flag environment (see the header).  Walked
per defun, counting the active variants of ITS key across the WHOLE
program — the first defun of an offending key names the error, and the
count doubles as the "how many" in the too-many message.  The whole
program is carried through the recursion (`guardWalk`): counting a
key-group's SECOND member against the already-walked tail would drop its
active sibling and report a phantom "no active defun".
-}
guardCheck : List Flag -> Program -> Result MidcError ()
guardCheck flags program =
    guardWalk flags program program


guardWalk : List Flag -> Program -> Program -> Result MidcError ()
guardWalk flags whole program =
    case program of
        [] ->
            Ok ()

        d :: rest ->
            case activeVariants flags whole d.key of
                0 ->
                    -- J8 RATIONALE: with no active variant the Rt program
                    -- silently LOSES the key while `rtDeps` still routes to
                    -- it — a call to nothing, discovered at link time or
                    -- never.
                    --
                    -- THE BANNER'S ONE OPEN READING, SETTLED (U16; the final
                    -- review raised it and left the keep as INTERPRETATION).
                    -- The complaint: this seat can be read as UNKNOWN NAME —
                    -- "this key names nothing" — while the banner says NAMING
                    -- PROBLEM.  The sentence that is true in EVERY case this
                    -- arm fires: the key is KNOWN — `d` is a defun of it and
                    -- `rejectDefun` spans that defun — and what it lacks is an
                    -- ACTIVE variant, so the fault is the key's mapping to a
                    -- defun (J8's subject) in both readings, and the reader's
                    -- move is the one the hint states.  The rule text cannot
                    -- mislead either: "under the active flag set" names the
                    -- state that made the count 0, and a key with any
                    -- UNGUARDED variant never reaches here (`activeVariants`
                    -- counts an unguarded defun as active, `guardsHold []`), so
                    -- a fired banner always has guards to look at.
                    Err
                        (rejectDefun d "J8"
                            ("no active defun for key '" ++ d.key ++ "' under the active flag set")
                            |> withHint "every key needs exactly one active definition — check the `@flag` guards on its variants"
                        )

                1 ->
                    guardWalk flags whole rest

                n ->
                    Err
                        -- The count is of ACTIVE variants, and `activeVariants`
                        -- counts an UNGUARDED defun as active (`guardsHold []`
                        -- holds), so the sentence must not claim the guards are
                        -- what collided: two unguarded same-key defuns reach
                        -- this arm with no flag-guard between them.
                        (rejectDefun d "J8"
                            (ByteString.fromInt n
                                ++ " defuns are active at once for key '"
                                ++ d.key
                                ++ "'"
                            )
                            |> withHint "variants sharing one logical key must be mutually exclusive — delete one, or put each behind a distinct `@flag`"
                        )


{-| How many defuns of exactly this key are ACTIVE (all guards hold) —
unguarded defuns are always active, so duplicate unguarded keys count as
two and reject.
-}
activeVariants : List Flag -> Program -> Key -> Int
activeVariants flags program key =
    List.foldl
        (\d acc ->
            if d.key == key && guardsHold flags d.flags then
                acc + 1

            else
                acc
        )
        0
        program


{-| A defun's guard list holds against the ACTIVE flag set.  `@flag`
holds iff the flag is on, `@!flag` iff it is off; an empty list (an
unguarded defun) always holds.  Membership is by hand (`sameFlag`), NOT
`List.member`: MEASURED, the selfhost's `List.member` demands
`comparable` elements and rejects a user ADT like `Ast.Flag` (real Elm
derives comparable for ADTs; the selfhost's core-libs table does not —
the bootstrap emit failed on exactly this before the swap).

EXPOSED for T7 (the one change to this module's surface): Mid.Rt's splice
selects the ACTIVE surface defuns with THIS predicate — the same function
the checker enforces J8 with, so the two selection sites cannot skew.
-}
guardsHold : List Flag -> List FlagGuard -> Bool
guardsHold flags guards =
    case guards of
        [] ->
            True

        Guard f :: rest ->
            flagActive flags f && guardsHold flags rest

        GuardNot f :: rest ->
            not (flagActive flags f) && guardsHold flags rest


flagActive : List Flag -> Flag -> Bool
flagActive flags f =
    case flags of
        [] ->
            False

        g :: rest ->
            if sameFlag g f then
                True

            else
                flagActive rest f


sameFlag : Flag -> Flag -> Bool
sameFlag a b =
    case a of
        ConsArr ->
            case b of
                ConsArr ->
                    True

                _ ->
                    False

        Rec ->
            case b of
                Rec ->
                    True

                _ ->
                    False

        EqPtrFast ->
            case b of
                EqPtrFast ->
                    True

                _ ->
                    False

        W32 ->
            case b of
                W32 ->
                    True

                _ ->
                    False

        W64 ->
            case b of
                W64 ->
                    True

                _ ->
                    False


checkAll : Env -> String -> Bool -> Program -> Result MidcError ()
checkAll env src strictValCond program =
    case program of
        [] ->
            Ok ()

        d :: rest ->
            case checkDefun env src strictValCond d of
                Err msg ->
                    Err msg

                Ok () ->
                    checkAll env src strictValCond rest


envOf : Dict Key ExportSig -> List Flag -> Program -> List Decl -> ( StructTable, EnumTable ) -> Dict String (List String) -> Env
envOf externs flags program decls tables typeModules =
    { surfaces = surfacesOf flags program
    , externs = externs
    , structs = Tuple.first tables
    , unrootable = structUnrootableRefs decls
    , enums = Tuple.second tables
    , ffi = ffiTable decls
    , typeModules = typeModules
    }


-- ============================ J11/J14: the declaration tables ============================


{-| Build and validate the struct and enum tables from the file-scoped
declarations (J11/J14).  Fail-fast: the first bad declaration names the
judgment.  The two tables are the ones `Env` carries into every defun walk
and the ones the lowerer (A2) consumes — one table, one layout truth.
-}
declCheck : List Decl -> Result MidcError ( StructTable, EnumTable )
declCheck decls =
    case externCheck decls of
        Err e ->
            Err e

        Ok () ->
            declTables decls


{-| J15 — the `extern` declarations' judgment (cffi plan §4's R-03..R-08
family), run BEFORE the layout tables so a bad C signature is reported
before anything reads a struct offset.  Each rejection is a distinct
message, and the ones here are exactly the ones this unit owns (plus the
runtime-seat prefix rule the post-U6 review added):

  * **R-06** a symbol declared twice in one file.  THE DUPLICATE-TABLE SEAT:
    U1 deliberately kept externs OUT of the struct/enum namespace
    (`declName` returns `Nothing` for them) and left the symbol namespace
    with no owner, so two declarations of one symbol were accepted and
    SILENTLY DUPLICATED — harmless while nothing read them, and an
    ambiguous table the moment this unit made the symbol load-bearing.
  * **R-07** a symbol that is also a BUILTIN spelling: the call site
    `wload(..)` can never reach a C symbol of that name — the parser
    resolves the builtin first — so the declaration would be a silent no-op
    for every site it claims to type.
  * **R-08** a symbol that is ALSO an `Ast.rawcallArity` row.  Two tables
    describing one symbol is the skew this repo keeps paying for; the
    declaration is authoritative, so the fix is to delete the row (cffi U5
    does that for the runtime's libc surface, one symbol per commit).
  * **THE RUNTIME-SEAT PREFIX** `rt_`/`q_Rt_`: the lowerer's own symbols
    (`rt_vec_alloc`, `rt_raw_alloc`, `rt_string`, …) are not builtins and not
    `rawcallArity` rows, so without this rule a declaration could claim one —
    and `Rt.unsafeSafepoint` classifies a `RawCallExtern` as NON-safepoint, so
    an EXTERN declaration of an ALLOCATING seat would be treated as
    allocation-free by the frame-free walker.  That is the one route by which
    the `unsafeSafepoint = False` claim can be made unsound.

R-03 (`val` in any extern position) and R-05 (`void` as a parameter) are
UNREACHABLE here BY GRAMMAR: `FfiTy` has no `val`, `void` is a result-only
atom the parameter parser refuses, and `ffiParamTy`'s message is the
documented one.  They stay listed in the plan as the J15 wording should a
future route (an imported/AST-built signature) reach this judgment.
-}
externCheck : List Decl -> Result MidcError ()
externCheck decls =
    case decls of
        [] ->
            Ok ()

        d :: rest ->
            case d of
                ExternDecl e ->
                    let
                        sig =
                            e.sig

                        symbolProblem =
                            firstSymbolProblem decls e.name
                    in
                    case symbolProblem of
                        Just msg ->
                            Err msg

                        Nothing ->
                            case externParamProblem e.name sig of
                                Just msg ->
                                    Err msg

                                Nothing ->
                                    externCheck rest

                _ ->
                    externCheck rest


{-| The FIRST problem with one extern symbol, in the order the plan lists the
rejections (duplicate, then the three name collisions — a name collision is
true of the symbol wherever it is declared, so it must not depend on which
declaration the walk reaches first).  The third collision is a PREFIX rule
(`rt_`/`q_Rt_`) rather than a list: a list of the runtime's own seats would
rot the moment a seat is renamed.
-}
firstSymbolProblem : List Decl -> Sym -> Maybe MidcError
firstSymbolProblem decls sym =
    if List.length (List.filter (\d -> externNameOf d == Just sym) decls) > 1 then
        Just
            (bare "J15"
                ("extern symbol '" ++ sym ++ "' is declared twice in this file")
                |> withHint "one symbol, one signature — delete the second declaration"
            )

    else if List.member sym (List.map builtinName allBuiltins) then
        Just
            (bare "J15"
                ("extern symbol '" ++ sym ++ "' is a BUILTIN")
                |> withHint "the call site resolves to the builtin, never to your symbol — rename the declaration or the C symbol"
            )

    else if Dict.member sym rawcallArity then
        Just
            (bare "J15"
                ("extern symbol '" ++ sym ++ "' is declared here AND is a `rawcallArity` row")
                |> withHint "the declaration is authoritative — delete the table row"
            )

    else if ByteString.startsWith "rt_" sym || ByteString.startsWith "q_Rt_" sym then
        Just
            (bare "J15"
                ("extern symbol '" ++ sym ++ "' names a MID RUNTIME seat (the 'rt_'/'q_Rt_' prefix)")
                |> withHint "a C declaration cannot claim the lowering's own symbol — declare the seat under a name without that prefix"
            )

    else
        Nothing


externNameOf : Decl -> Maybe Sym
externNameOf d =
    case d of
        ExternDecl e ->
            Just e.name

        _ ->
            Nothing


{-| R-05 re-stated where the SIGNATURE is judged rather than only where it is
parsed: a `void` parameter is not a register class.  Total and cheap — the
grammar already refuses it, so this is the J15 half of the plan's §4 row (and
the reason it can never fire is stated in `externCheck`'s doc).
-}
externParamProblem : Sym -> FfiSig -> Maybe MidcError
externParamProblem sym sig =
    case List.filter (\p -> p.ty == FVoid) sig.params of
        [] ->
            Nothing

        _ ->
            Just
                (bare "J15"
                    ("'" ++ sym ++ "': 'void' is a RESULT-only width") |> withTitle "BAD SIGNATURE"
                    |> withHint "a parameter must name an actual register class"
                )


{-| The extern table as `Env` carries it (and as the LOWERER reads it — the
one-table property: `LowerToIr` calls `externSig`, so the checker's arity and
the emitter's widths cannot come from two copies).

FIRST DECLARATION WINS — the same rule `externSig` (the lowerer's reader) has
walked with all along, so the two readers of the file's declarations cannot
disagree even for a caller that lowers without `declCheck` (a test helper, a
`--no-check` lane).

MEASURED, and worth stating because the post-U6 review read it backwards: the
previous recursive `Dict.insert e.name e.sig (ffiTable rest)` inserted each
declaration AFTER its successors' entries, so the HEAD declaration won there
too — the review's "last-wins" claim was wrong, and NO BEHAVIOUR CHANGED here.
What changed is that the order is now the one the source is read in
(`List.foldl` over the file) instead of an emergent property of a right-fold's
insert nesting.  `externCheck` rejects a duplicate symbol (R-06) anyway; this
seat keeps the answer independent of that judgment.
-}
ffiTable : List Decl -> Dict Sym FfiSig
ffiTable decls =
    List.foldl
        (\d acc ->
            case d of
                ExternDecl e ->
                    if Dict.member e.name acc then
                        acc

                    else
                        Dict.insert e.name e.sig acc

                _ ->
                    acc
        )
        Dict.empty
        decls


{-| The FILE's declared signature for one symbol, or `Nothing` (an undeclared
`rawcall` keeps the all-word `RawCallRaw` shape, unchanged).  The two readers
(`checkRawCall` and `LowerToIr`'s `ERawCall` arm) both call THIS.
-}
externSig : List Decl -> Sym -> Maybe FfiSig
externSig decls sym =
    case decls of
        [] ->
            Nothing

        d :: rest ->
            case d of
                ExternDecl e ->
                    if e.name == sym then
                        Just e.sig

                    else
                        externSig rest sym

                _ ->
                    externSig rest sym


declTables : List Decl -> Result MidcError ( StructTable, EnumTable )
declTables decls =
    case duplicateDeclName decls of
        Just name ->
            -- Tagged J11: the DECLARATION NAMESPACE judgment.  A name clash
            -- here is between two struct names, two enum names, or one of
            -- each, and `duplicateDeclName` hands back only the NAME — so a
            -- tag that claimed J14 for an enum pair would be a guess.  The
            -- rule names both families instead.
            --
            -- J11 RATIONALE (why one namespace): a struct name is also a
            -- TYPE spelling (`*S`, `S x`) and an enum name is also the stem
            -- of its constants (`E.c`), so two declarations of one name make
            -- `*S` and `S.c` ambiguous at the use site, not at the
            -- declaration.  The judgment therefore lives in the table build.
            Err
                (bare "J11"
                    ("declaration name '" ++ name ++ "' is declared more than once") |> withTitle "NAMING PROBLEM"
                    |> withHint "struct and enum names share ONE file-scoped namespace — rename one of the two"
                )

        Nothing ->
            case structsOf decls of
                Err e ->
                    Err e

                Ok structs ->
                    case enumsOf decls of
                        Err e ->
                            Err e

                        Ok enums ->
                            Ok ( structs, enums )


{-| The first declaration name used twice (struct/enum names in one
namespace), or `Nothing`.  An `extern` is deliberately NOT in this
namespace: its symbol is a C name in the declarations' own table, and the
duplicate-SYMBOL judgment belongs to the extern table (cffi U2's R-06).
Folding it in here would (a) reject two externs as a struct-name clash and
(b) let a struct and a C symbol collide under a message about `*S`
pointers.
-}
duplicateDeclName : List Decl -> Maybe String
duplicateDeclName decls =
    case decls of
        [] ->
            Nothing

        d :: rest ->
            case declName d of
                Nothing ->
                    duplicateDeclName rest

                Just name ->
                    if List.member name (List.filterMap declName rest) then
                        Just name

                    else
                        duplicateDeclName rest


declName : Decl -> Maybe String
declName d =
    case d of
        StructDecl s ->
            Just s.name

        EnumDecl e ->
            Just e.name

        ExternDecl _ ->
            Nothing


{-| The struct table: walk the `struct` declarations (ignoring enums),
resolving pointer targets against the FULL struct-name set (order-
independent forward references) and deriving each field's word offset and
the struct's size.
-}
structsOf : List Decl -> Result MidcError StructTable
structsOf decls =
    structsFoldAll decls decls Dict.empty


{-| The walk keeps the WHOLE declaration list beside the remaining one: a
nested-struct field resolves its SIZE by re-reading the declarations, so
`layoutOf` must see every declaration, not just the ones after the struct
being laid out (MEASURED — passing the case scrutinee type-checked and
then rejected every nested struct as "names no declared struct").
-}
structsFoldAll : List Decl -> List Decl -> StructTable -> Result MidcError StructTable
structsFoldAll all remaining acc =
    case remaining of
        [] ->
            Ok acc

        d :: rest ->
            case d of
                EnumDecl _ ->
                    structsFoldAll all rest acc

                ExternDecl _ ->
                    structsFoldAll all rest acc

                StructDecl s ->
                    case layoutOf all s.name s.members of
                        Err msg ->
                            Err msg

                        Ok ( fields, size, align ) ->
                            structsFoldAll all rest (Dict.insert s.name { fields = fields, size = size, align = align } acc)


{-| One struct's layout — cffi U6: BYTE offsets with PER-FIELD ALIGNMENT, and
the struct's own size rounded up to its widest field's alignment.  Each
field's size and alignment come from `fieldSizeOf`: the declared MEMORY width
when the field carries one (`u8`/`i8` = 1 byte align 1, `u16`/`i16` = 2 align
2, `u32`/`i32` = 4 align 4, `u64`/`i64` = 8 align 8), else the `Type`'s own
(the word classes are 8, `val` is 40 bytes inline, a nested struct is its own
size and alignment, an array is its element's size times the count).

THE RULE, in one place (this function): `offset = alignUp cursor fieldAlign`,
then `cursor = offset + fieldSize`; the size is `alignUp cursor structAlign`
and `structAlign` is the max field alignment.  That is C's layout rule for the
x86_64 SysV classes this language can spell, and the census fixture pins it
against the real headers (`struct pollfd` = 8 bytes with `events` at 4 and
`revents` at 6; `struct stat` = 144 with `st_mode` at 24).

WHY BYTES AND NOT WORDS: every libc struct the effect-loop port needs is
SUB-WORD (`short events` at a 4-byte boundary).  A word-granular table cannot
place it at all, and — worse — a table that ROUNDED to words would place
`st_uid` at 32 instead of 28 and read the right struct's wrong bytes.  The
word-count surfaces the language already exposes (`sizeof`, the word-copy
walk) are DERIVED from these byte numbers, not the other way round.

Rejections, all J11: a duplicate field name; a width on a field whose `Type`
is not `TWord`; a `float` field (no raw f64 load node); a pointer field naming
an unknown struct; a struct field naming an unknown struct; a BY-VALUE CYCLE
(`struct S { s : S; }`, or `S { b : B }` beside `B { s : S }`); and a struct
whose BYTE SIZE is not a whole number of 8-byte words (a Mid struct VALUE is
a word-quantised block — the frame cell, the word-for-word copy and `sizeof`
all are — so a 2-byte or 12-byte layout would copy past its own end into the
next field; the remedy is a `_pad` field, and the message says so); and a
WORD-ADDRESSED field at a non-multiple-of-8 byte offset (the lowerer addresses
such a field as `offset / 8`, so the division would truncate — see
`wordIndexed`; a sub-word-width field is exempt because its access is
byte-addressed).

B5 — THE UNION RULE, and it is the ONLY place it is written: the members of
an `MUnion` block ALL take the block's offset (the block is aligned by its
WIDEST member's alignment, read through `fieldSizeOf` — the SAME table that
places each field and advances the cursor, so a block's offset and its
members' accesses cannot disagree), and the block advances the cursor by the
MAX of
its members' sizes (so the next field starts after the max, aligned like every
field).  A member is then PROMOTED into the struct's field list — `m.n`,
`m.p`, `m.pair` all resolve here, through `fieldOffset`, to one offset.
Nothing else in the pipeline knows what a union is: the lowerer reads the same
table and a union member lowers to the ordinary `RawWordLoad`/address at the
shared offset.
-}
layoutOf : List Decl -> String -> List StructMember -> Result MidcError ( List StructField, Int, Int )
layoutOf decls structName members =
    case duplicateMemberName members of
        Just f ->
            -- J11 RATIONALE: the field namespace is the FLATTENED one — a
            -- union block's members are promoted into it — so a duplicate is
            -- either a repeated field or a union member colliding with a
            -- sibling.  One name must mean one offset, or the lowerer's
            -- `fieldOffset` lookup answers with whichever it meets first.
            Err
                (bare "J11"
                    ("struct '" ++ structName ++ "' declares field '" ++ f ++ "' more than once") |> withTitle "NAMING PROBLEM"
                    |> withHint "one name, one offset — rename one of them (a union block's members share this namespace)"
                )

        Nothing ->
            case layoutOfSeen decls [ structName ] structName members of
                Err msg ->
                    Err msg

                Ok ( fields, size, align ) ->
                    if modBy 8 size /= 0 then
                        -- J11 RATIONALE: a Mid struct VALUE is a WORD-QUANTISED
                        -- block — the frame cell, the word-for-word copy and
                        -- `sizeof` all speak words — so a 12-byte layout would
                        -- be copied past its own end into whatever follows it.
                        -- The byte table stays honest; this judgment is what
                        -- makes the `/ 8` in `sizeofWords` exact.
                        Err
                            (bare "J11"
                                ("struct '"
                                    ++ structName
                                    ++ "' is "
                                    ++ ByteString.fromInt size
                                    ++ " bytes, which is not a whole number of 8-byte words"
                                )
                                |> withHint "add a `_pad` field (or widen the tail) so the size is a multiple of 8"
                            )

                    else
                        case List.filter (\f -> wordIndexed f.width && modBy 8 f.offset /= 0) fields of
                            bad :: _ ->
                                -- J11 RATIONALE: a word-class field is
                                -- ADDRESSED as `offset / 8` — the word-index
                                -- form the word load/store, the word-for-word
                                -- struct copy and `fieldLoad`/`fieldStore` all
                                -- speak — so a field at byte 4 would silently
                                -- be accessed at word 0 and truncate.  Only a
                                -- field declaring a SUB-WORD width
                                -- (`subWordWidthOf` -> `RawMemLoad`/
                                -- `RawMemStore`) is byte-addressed, which is
                                -- why the fix below is one of exactly two.
                                -- The `_pad` half of the fix MOVES the field
                                -- off the byte offset a C header would give
                                -- it: a C layout that puts a word-class field
                                -- at a sub-word boundary is not yet
                                -- expressible byte-exactly, and that is the
                                -- cost the hint's second option names.
                                Err
                                    (bare "J11"
                                        ("struct '"
                                            ++ structName
                                            ++ "' places field '"
                                            ++ bad.name
                                            ++ "' at byte "
                                            ++ ByteString.fromInt bad.offset
                                            ++ ", which is not word-aligned"
                                        )
                                        |> withHint "give the field an explicit sub-word width (i8/u8/i16/u16/i32/u32), or pad before it with a `_pad` field so it lands on an 8-byte boundary"
                                    )

                            [] ->
                                Ok ( fields, size, align )


layoutOfSeen : List Decl -> List String -> String -> List StructMember -> Result MidcError ( List StructField, Int, Int )
layoutOfSeen decls seen structName members =
    membersWalk decls seen structName members 0 1 []


{-| The layout cursor walk: `cursor` is the BYTE offset the next field starts
at (before alignment), `alignSoFar` the widest field alignment seen.  Each
field is placed at `alignUp cursor fieldAlign` and the cursor moves to the end
of the field's bytes.
-}
membersWalk : List Decl -> List String -> String -> List StructMember -> Int -> Int -> List StructField -> Result MidcError ( List StructField, Int, Int )
membersWalk decls seen structName members cursor alignSoFar acc =
    case members of
        [] ->
            Ok
                ( List.reverse acc
                , alignUp cursor alignSoFar
                , alignSoFar
                )

        m :: rest ->
            case m of
                MField f ->
                    case fieldSizeOf decls seen structName f of
                        Err msg ->
                            Err msg

                        Ok ( sz, al ) ->
                            let
                                off =
                                    alignUp cursor al
                            in
                            membersWalk decls seen structName rest (off + sz) (max alignSoFar al) ({ name = f.name, ty = f.ty, width = f.width, offset = off } :: acc)

                MUnion ms ->
                    case unionAlignOf decls seen structName ms of
                        Err msg ->
                            Err msg

                        Ok blockAlign ->
                            case unionAt decls seen structName ms (alignUp cursor blockAlign) of
                                Err msg ->
                                    Err msg

                                Ok ( placed, sz, al ) ->
                                    -- the block's members were laid out in
                                    -- declaration order, so prepending them REVERSED keeps `acc`
                                    -- (the reversed accumulator) in field order.
                                    membersWalk decls seen structName rest (alignUp cursor al + sz) (max alignSoFar al) (List.reverse placed ++ acc)


{-| The alignment of a union block: its widest member's, read through
`fieldSizeOf` — the SAME table the block's PLACEMENT and the walk's CURSOR
ADVANCE both read.  (cffi fix: the review's should-fix.)

WHY THIS IS NOT A SEPARATE RULE.  The first version folded `widthAlign`, i.e.
the DECLARED WIDTHS only, and answered 1 for a member whose alignment comes
from its TYPE (`word`, `*T`, `bool`, a nested struct, an array) — while the
walk advanced the cursor by the FULL alignment (`al`, which `unionWalk` reads
from `fieldSizeOf`).  So a block that followed a sub-word field was placed at
a byte offset nothing aligned and its word-class members' accesses
(`offset / 8`) truncated SILENTLY: MEASURED, `struct S { a : u8; union { p :
*word; }; tail : word; }` placed `p` at byte 1 and stored it at WORD 0,
overwriting the byte just stored.  One table, one answer: the offset the block
is placed at and the offset its members are accessed at now come from the same
call.

A member whose size/alignment cannot be computed is REPORTED (hence `Result`),
never skipped — skipping is what let the weaker rule look total.  (The walk
reports the same error a moment later via `unionWalk`; doing it here means the
block's OFFSET is never derived from a partial table.)
-}
unionAlignOf : List Decl -> List String -> String -> List Field -> Result MidcError Int
unionAlignOf decls seen structName ms =
    case ms of
        [] ->
            Ok 1

        f :: rest ->
            case fieldSizeOf decls seen structName f of
                Err msg ->
                    Err msg

                Ok ( _, al ) ->
                    case unionAlignOf decls seen structName rest of
                        Err msg ->
                            Err msg

                        Ok acc ->
                            Ok (max acc al)


{-| A declared MEMORY width's (bytes, alignment).  `i64`/`u64` are 8 — the
same size and alignment as a word, but spelled by the width so a `mode_t`-like
field reads as what C calls it.  `ptr`/`f64`/`void` are not memory widths
(they are `Type` spellings here, and `void` has no size): `Nothing`.
-}
widthSizeAlign : FfiTy -> Maybe ( Int, Int )
widthSizeAlign w =
    case w of
        FI8 ->
            Just ( 1, 1 )

        FU8 ->
            Just ( 1, 1 )

        FI16 ->
            Just ( 2, 2 )

        FU16 ->
            Just ( 2, 2 )

        FI32 ->
            Just ( 4, 4 )

        FU32 ->
            Just ( 4, 4 )

        FI64 ->
            Just ( 8, 8 )

        FU64 ->
            Just ( 8, 8 )

        FPtr ->
            Nothing

        FF64 ->
            Nothing

        FVoid ->
            Nothing


{-| B5 — one union block's members at the SHARED offset `off`, the block's
size (`max` of the member sizes; members are ≥ 1 byte, so the max is the
block's reach) and its alignment.  An EMPTY block is a reject: it has no
member to place and no size, and silently contributing 0 would let a later
field sit at an offset nothing declares.
-}
unionAt : List Decl -> List String -> String -> List Field -> Int -> Result MidcError ( List StructField, Int, Int )
unionAt decls seen structName ms off =
    case ms of
        [] ->
            Err
                (bare "J11"
                    ("struct '" ++ structName ++ "' has an EMPTY union block (`union { }`)")
                    |> withHint "a block with no members has no size and no offset to share — declare at least one member"
                )

        _ ->
            unionWalk decls seen structName ms off 0 1 []


unionWalk : List Decl -> List String -> String -> List Field -> Int -> Int -> Int -> List StructField -> Result MidcError ( List StructField, Int, Int )
unionWalk decls seen structName ms off widest alignSoFar placed =
    case ms of
        [] ->
            Ok ( List.reverse placed, widest, alignSoFar )

        f :: rest ->
            case fieldSizeOf decls seen structName f of
                Err msg ->
                    Err msg

                Ok ( sz, al ) ->
                    unionWalk decls seen structName rest off (max widest sz) (max alignSoFar al) ({ name = f.name, ty = f.ty, width = f.width, offset = off } :: placed)


{-| `alignUp n a` — `n` rounded up to the next multiple of `a` (a power of two
by construction: 1, 2, 4, 8).
-}
alignUp : Int -> Int -> Int
alignUp n a =
    if a <= 1 then
        n

    else
        a * ((n + a - 1) // a)


{-| (cffi fix) Is a field's ACCESS addressed in WORDS?  `fieldLoad`/`fieldStore`
(`offset / 8`) and the word-for-word struct copy do that for every field whose
width is a WORD (`word`, `*T`, `bool`, `i64`/`u64`, `val`, a nested struct, an
array); the only fields whose access is BYTE-addressed are the ones declaring a
sub-word width (1/2/4 bytes), which is exactly what `subWordWidthOf` lowers to
`RawMemLoad`/`RawMemStore`.  So a field at a non-multiple-of-8 offset MUST be a
sub-word one, and this predicate is the half of that rule the layout pass can
decide — `layoutOf` turns it into a J11 REJECT, which is what makes the
`off / 8` in the lowerer a CHECKED invariant rather than a comment.

It reads the WIDTH, not the whole `Field`, because `StructField` (this
module's four-field record) is not an `Ast.Field`: Elm records are structural
but not subtyped.
-}
wordIndexed : Maybe FfiTy -> Bool
wordIndexed mw =
    case mw of
        Just w ->
            case widthSizeAlign w of
                Just ( sz, _ ) ->
                    sz == 8

                Nothing ->
                    True

        Nothing ->
            True


{-| A field's size in BYTES and its alignment, with the J11 field-type
rejections.  A declared MEMORY WIDTH wins (`u16` = 2 bytes align 2) and the
field's `Type` must then be `TWord` — the widened read lands in a word
register, so any other class would make the declaration a lie (that arm is
unreachable from the grammar, which spells a width as `TWord` + width; it is
here because the table must be TOTAL, and a future spelling that reaches it
must fail loudly instead of being silently word-sized).

Otherwise the `Type` decides: `word`/pointer/bool = 1 word (8 bytes, align 8);
`val` = 40 bytes inline, align 8; a nested struct = its own (size, align); an
array = element bytes × count, its element's alignment; `float` is the
existing J11 reject (Mid.Ir has no raw-memory f64 load node).
-}
fieldSizeOf : List Decl -> List String -> String -> Field -> Result MidcError ( Int, Int )
fieldSizeOf decls seen structName f =
    case f.width of
        Just w ->
            case widthSizeAlign w of
                Just sa ->
                    if f.ty == TWord then
                        Ok sa

                    else
                        -- J11 RATIONALE: a sub-word load WIDENS into a word
                        -- register, so a narrow field's class is still `word`
                        -- — a width narrows a field's bytes, it does not
                        -- retype it.  (Unreachable from the grammar, which
                        -- spells a width as `TWord` + width; the arm exists
                        -- because the table must be TOTAL.)
                        Err
                            (bare "J11"
                                ("struct '"
                                    ++ structName
                                    ++ "' declares field '"
                                    ++ f.name
                                    ++ "' with a memory width AND a non-word type ("
                                    ++ typeStr f.ty
                                    ++ ")"
                                )
                                |> withHint "a width narrows a `word` field — declare the field's type as `word`"
                            )

                Nothing ->
                    Err
                        (bare "J11"
                            ("struct '"
                                ++ structName
                                ++ "' declares field '"
                                ++ f.name
                                ++ "' with a width that is not a MEMORY width"
                            )
                            |> withHint "a field width is one of i8 u8 i16 u16 i32 u32 i64 u64 — write `*T` for a pointer field and `float` for f64"
                        )

        Nothing ->
            fieldTySize decls seen structName f.ty


{-| A field TYPE's (bytes, alignment) — the `width = Nothing` half of
`fieldSizeOf`, with the J11 type rejections.
-}
fieldTySize : List Decl -> List String -> String -> Type -> Result MidcError ( Int, Int )
fieldTySize decls seen structName ty =
    case ty of
        TWord ->
            Ok ( 8, 8 )

        TBool ->
            -- UNREACHABLE from the grammar (B1: `bool` is a BINDER class
            -- only — `surfaceType` does not spell it, so no field can carry
            -- it; the word ABI/B6 is what a bool field would need).  The arm
            -- exists because the layout table must be TOTAL over `Type`, and
            -- a bool IS a 0/1 word, so if the grammar ever admits it the
            -- honest size is one word.
            Ok ( 8, 8 )

        TPtr (PStruct sname) ->
            case membersOfDecl decls sname of
                Just _ ->
                    Ok ( 8, 8 )

                Nothing ->
                    Err
                        (bare "J11"
                            ("struct '" ++ structName ++ "' field type '*" ++ sname ++ "' names no declared struct") |> withTitle "UNKNOWN STRUCT"
                            |> withHint ("a pointer field must resolve in the file's struct table — declare `struct " ++ sname ++ "`")
                        )

        TPtr _ ->
            Ok ( 8, 8 )

        TVal ->
            Ok ( 40, 8 )

        TStruct sname ->
            structSizeOf decls seen sname

        TArray elem n ->
            -- B3: an array field is `n` contiguous copies of its element
            -- (row-major flat, so a nested array is just its element's size
            -- times its count).  `seen` rides through, so `struct S { t :
            -- S[2]; }` is the same BY-VALUE CYCLE reject a direct field is.
            -- cffi U6: the alignment is the ELEMENT's (C's array rule), and a
            -- narrow element type is not spellable (see `Ast.Field`'s note),
            -- so this is the word-scaled case it always was.
            if n <= 0 then
                Err
                    (bare "J11"
                        ("struct '"
                            ++ structName
                            ++ "' has an array field of length "
                            ++ ByteString.fromInt n
                        )
                        |> withHint "a fixed array's length is at least 1 — a zero-length array has no storage and no address"
                    )

            else
                case fieldTySize decls seen structName elem of
                    Err msg ->
                        Err msg

                    Ok ( w, al ) ->
                        Ok ( w * n, al )

        TFloat ->
            -- J11 RATIONALE: Mid.Ir has no raw-memory f64 load/store node, so
            -- a float field has no width to be given — NAMED rather than
            -- silently word-typed, because a word-typed float field would
            -- read the wrong bytes.
            Err
                (bare "J11"
                    ("struct '" ++ structName ++ "' has a float field") |> withTitle "TYPE MISMATCH"
                    |> withHint "store it boxed in a `val` field (`mkflt`), or as a raw `word`"
                )


{-| A struct's (size in BYTES, alignment), computed from the declarations with
`seen` carrying the enclosing names: the BY-VALUE CYCLE reject lives here (one
table, one rule).  An unknown struct is the same J11 reject the pointer arm
spells.  B5: the size is read off the SAME `layoutOfSeen` walk the top-level
table uses — there is no second size rule, so a union block's `max`
contribution is a fact in exactly one place.
-}
structSizeOf : List Decl -> List String -> String -> Result MidcError ( Int, Int )
structSizeOf decls seen sname =
    if List.member sname seen then
        Err
            (bare "J11"
                ("struct '"
                    ++ sname
                    ++ "' contains itself BY VALUE ("
                    ++ ByteString.join " -> " (List.reverse (sname :: seen))
                    ++ ")"
                )
                |> withHint ("infinite size — a recursive struct must recurse through a pointer (`next : *" ++ sname ++ "`)")
            )

    else
        case membersOfDecl decls sname of
            Nothing ->
                Err
                    (bare "J11"
                        ("field type '" ++ sname ++ "' names no declared struct") |> withTitle "UNKNOWN STRUCT"
                        |> withHint ("a struct-value field must resolve in the file's struct table — declare `struct " ++ sname ++ "`")
                    )

            Just members ->
                case layoutOfSeen decls (sname :: seen) sname members of
                    Err msg ->
                        Err msg

                    Ok ( _, size, align ) ->
                        Ok ( size, align )


{-| A struct declaration's BODY (the same `.members` the layout walk reads).
`Nothing` when no such struct is declared.
-}
membersOfDecl : List Decl -> String -> Maybe (List StructMember)
membersOfDecl decls sname =
    case decls of
        [] ->
            Nothing

        d :: rest ->
            case d of
                StructDecl s ->
                    if s.name == sname then
                        Just s.members

                    else
                        membersOfDecl rest sname

                EnumDecl _ ->
                    membersOfDecl rest sname

                ExternDecl _ ->
                    membersOfDecl rest sname


{-| The first field name used twice in one struct, or `Nothing`.  B5: a union
block's member names are PROMOTED into the struct's field namespace, so the
names checked here are the FLATTENED ones — a duplicate inside one block, and
a union member colliding with a sibling field, are the same reject.
-}
duplicateMemberName : List StructMember -> Maybe String
duplicateMemberName members =
    firstRepeat Dict.empty members


{-| The FLATTENED member walk behind `duplicateMemberName`: the first name that
has ALREADY been seen, in declaration order (a union block's members in their
own order, in place of the block).  `seen` is a `Dict`-keyed set (this module imports `Dict` only — the `Mid.Rt`
contract's backend-neutral import list), so the judgment costs
O(n log n) name comparisons and allocates nothing per name — the earlier
spelling built the flattened `List String` and asked `List.member` for every
element, which is O(n^2) comparisons AND a list allocation per lookup, and it
was 27% of a one-source compile (w648's anatomy: `firstRepeat` 16.8% +
`duplicateMemberName` 10.2%).
-}
firstRepeat : Dict String () -> List StructMember -> Maybe String
firstRepeat seen members =
    case members of
        [] ->
            Nothing

        m :: rest ->
            case m of
                MField f ->
                    if Dict.member f.name seen then
                        Just f.name

                    else
                        firstRepeat (Dict.insert f.name () seen) rest

                MUnion ms ->
                    case firstRepeatFields seen ms of
                        ( seen1, Just dup ) ->
                            Just dup

                        ( seen1, Nothing ) ->
                            firstRepeat seen1 rest


{-| One union block's members, in the SAME flattened order — the block's names
join the struct's own `seen` set, so a member colliding with a sibling FIELD
and a repeat inside one block are the same answer the flattened walk gave.
-}
firstRepeatFields : Dict String () -> List Field -> ( Dict String (), Maybe String )
firstRepeatFields seen fields =
    case fields of
        [] ->
            ( seen, Nothing )

        f :: rest ->
            if Dict.member f.name seen then
                ( seen, Just f.name )

            else
                firstRepeatFields (Dict.insert f.name () seen) rest


{-| The enum table: name -> (constant name -> value), rejecting a
duplicate constant name INSIDE one enum (constants are scoped per enum;
two enums may each name a constant `ptr`).
-}
enumsOf : List Decl -> Result MidcError EnumTable
enumsOf decls =
    enumsFold decls Dict.empty


enumsFold : List Decl -> EnumTable -> Result MidcError EnumTable
enumsFold decls acc =
    case decls of
        [] ->
            Ok acc

        d :: rest ->
            case d of
                StructDecl _ ->
                    enumsFold rest acc

                ExternDecl _ ->
                    enumsFold rest acc

                EnumDecl e ->
                    case duplicateConstantName e.entries of
                        Just c ->
                            -- J14: constants are scoped PER ENUM (two enums
                            -- may each name one `ptr`), so this is a clash
                            -- inside one declaration only.
                            Err
                                (bare "J14"
                                    ("enum '" ++ e.name ++ "' declares constant '" ++ c ++ "' more than once")
                                    |> withHint "one name, one value — rename one of the two"
                                )

                        Nothing ->
                            enumsFold rest
                                (Dict.insert e.name
                                    (Dict.fromList (List.map (\en -> ( en.name, en.value )) e.entries))
                                    acc
                                )


duplicateConstantName : List EnumEntry -> Maybe String
duplicateConstantName entries =
    case entries of
        [] ->
            Nothing

        e :: rest ->
            if List.member e.name (List.map .name rest) then
                Just e.name

            else
                duplicateConstantName rest


{-| (S4b) THE ENUM-CONSTANT FORM, as a value: `E.c` reads the entry's word, and
`Owner.E.c` reads an enum another module exports (`export type Owner.E` — the
resolver injects the declaration, so `enums` holds the dotted name).

WHY A CANDIDATE, NOT A NODE.  The parser already reads a dotted token as its
first segment plus one `EField` step per remaining segment (`Parse.firstSegment`,
the B2 routing), so `E.c` arrives as `EField (EVar "E") "c"` — the SAME shape a
struct field read has.  Which one it IS is a table question (J14 vs J13), and it
is settled here so the checker and the lowerer cannot answer it differently:
both call this function with their own `isBound` (a binder shadows the enum,
exactly as it shadows a field).  A dotted chain whose HEAD is a binder is a
field chain (`p.inner.f`) and answers `Nothing`.

`Nothing` is also the answer for an unknown enum or entry, so the checker can
tell the two apart by asking its OWN table (`enumAim`) and print the reason that
is true: "enum 'E' has no constant 'c'" rather than "unbound name 'E'".
-}
enumConstant : EnumTable -> (String -> Bool) -> Exp -> Maybe Int
enumConstant table isBound e =
    case enumAim isBound e of
        Just ( en, c ) ->
            Maybe.andThen (Dict.get c) (Dict.get en table)

        Nothing ->
            Nothing


{-| The SHAPE half of `enumConstant`: the candidate (enum name, constant name)
an expression could be, or `Nothing` when the head is a BINDER (the ordinary
field reading) or the chain is not a two-segment name with one entry.

The enum name is built by append (`owner ++ "." ++ en`) because mid-c's
selfhost subset has no `String.join`; a module name is one identifier, so an
imported enum's name has exactly one dot and the two cases below are the whole
grammar.
-}
enumAim : (String -> Bool) -> Exp -> Maybe ( String, String )
enumAim isBound e =
    case e of
        EField (EVar en) c ->
            if isBound en then
                Nothing

            else
                Just ( en, c )

        EField (EField (EVar owner) en) c ->
            if isBound owner then
                Nothing

            else
                Just ( owner ++ "." ++ en, c )

        _ ->
            Nothing


{-| A struct's size in WORDS, from the table — the unit the LANGUAGE's
`sizeof` and the word-quantised copy machinery speak, DERIVED from the byte
table (`(bytes + 7) / 8`), never a second rule.  For every struct whose fields
are word-class (which is every struct in `runtime.mid`, so every existing pin
and every emitted `.ssa`) the byte size is a multiple of 8 and this is exactly
the old number.  `structSizeBytes` is the honest byte answer and the one the
census asserts.

The rounding is not a fudge: `layoutOf` REJECTS a layout whose byte size is
not word-quantised (J11), so `bytes` is always a multiple of 8 here — the
round-up is the arithmetic, and a struct that needed it cannot exist.
-}
sizeofStruct : List Decl -> String -> Maybe Int
sizeofStruct decls name =
    Maybe.map (\bytes -> bytes // 8) (structSizeBytes decls name)


{-| (cffi U6) A struct's size in BYTES, from the ONE layout table — the
number the census fixture and `structZero`/`structAlloc` need.  `Nothing` when
the struct is undeclared or the table rejects.
-}
structSizeBytes : List Decl -> String -> Maybe Int
structSizeBytes decls name =
    Maybe.map .size (structInfo decls name)


{-| (cffi U6) A struct's ALIGNMENT in bytes (its widest field's) — `1..8`.
Exposed because the census asserts it (`struct pollfd` aligns 4, not 8: its
widest field is an `int`) and because a reader of the offset table needs the
number the size was rounded to.
-}
structAlign : List Decl -> String -> Maybe Int
structAlign decls name =
    Maybe.map .align (structInfo decls name)


{-| (mid-c G2) A struct's ORDERED FIELD TABLE — name, type, width and the BYTE
offset `layoutOf` derived — for a consumer that needs EVERY field at once rather
than one name at a time (`fieldOffset`/`fieldWidth` go through the same table,
one lookup per call).  `Nothing` when the struct is undeclared or the table
rejects it, the same failure mode as its two single-field siblings.  A union
block's members are in here at the block's own offset, in declaration order,
which is what lets `Mid.Rt.structValFieldWords` see which words SHARE a slot.
-}
structFields : List Decl -> String -> Maybe (List StructField)
structFields decls name =
    Maybe.map .fields (structInfo decls name)


{-| One struct's layout — the READER half of the table, and the reason a
lookup is cheap.

PER-DECL, NOT PER-FILE (w652, the measured 81%-of-compile mass).  This used to
build the WHOLE table (`structsOf`) and `Dict.get` the one name, so every field
access — `fieldOffset`, `fieldWidth`, `sizeofStruct`, `structSizeBytes`,
`structFields`, and through them the lowerer's twelve read sites over
`runtime.mid`'s ~1,000 field accesses — paid a full 28-struct layout build
(node lane: `structsOf` 41.5% responsible + `firstRepeat` 16.1% +
`duplicateMemberName` 12.7%, w652's before-anatomy).  It now lays out the ONE
struct the caller asked for.

WHY THE ANSWER IS THE SAME.  `layoutOf` derives a struct's layout from THAT
struct's members and the declaration list alone — a nested field's size is
recomputed by `structSizeOf`, never read from another struct's table entry —
so the per-struct result is identical to its entry in the whole-table build.
The whole-table build is still what the CHECKER runs (`declTables` ->
`structsOf`), so a J11 reject anywhere still fails the compile with the same
text and the same accept/reject set.  The single observable difference is a
reader asked about a VALID struct in a file whose OTHER struct is invalid: the
table build answered `Nothing` for every name, this answers `Just`.  No
pipeline caller can see it (the checker rejects such a file before anything
lowers), and `LowerToIr`'s reads are on a module the checker already passed.

ONE TABLE, ONE LAYOUT RULE, still: every reader funnels through here and
`layoutOf`, so `fieldOffset`'s value is still what the lowerer emits.
-}
structInfo : List Decl -> String -> Maybe StructInfo
structInfo decls name =
    case membersOfDecl decls name of
        Nothing ->
            Nothing

        Just members ->
            case layoutOf decls name members of
                Err _ ->
                    Nothing

                Ok ( fields, size, align ) ->
                    Just { fields = fields, size = size, align = align }


{-| THE FILE'S STRUCT TABLE, built ONCE for a consumer that reads many layouts
(the lowerer's `St.structTable`, w659).  Every entry is `structInfo`'s, i.e.
`layoutOf`'s — the SAME judgment the whole-table `structsOf` makes, entry for
entry — but this build is TOTAL per name (`structInfo` lays out the one struct
and answers `Nothing` for a name the rule rejects), so a file holding one
invalid struct does not empty the table: w652's documented per-struct answer
(valid beside invalid -> `Just`) is preserved.  `structsOf` stays the CHECKER's
table (`declTables`) and remains the one place a rejection becomes an `Err`.

WHY IT EXISTS.  A reader that goes through `st.decls` re-derives the layout of
the struct it names on EVERY access (`structInfo`: `membersOfDecl` + `layoutOf`
with `duplicateMemberName` and the per-field size walk).  `lowerAll` reads the
same dozen layouts over `runtime.mid`'s ~1,000 field accesses, so the derivation
belongs to the FILE, not to the access: build it here once, read it from `St`.
-}
structTable : List Decl -> StructTable
structTable decls =
    List.foldl
        (\d acc ->
            case d of
                StructDecl s ->
                    case structInfo decls s.name of
                        Just info ->
                            Dict.insert s.name info acc

                        Nothing ->
                            acc

                _ ->
                    acc
        )
        Dict.empty
        decls


{-| A struct field's BYTE offset, from a table already built (`structTable`) —
`fieldOffset` without the per-call layout.  Same answer: the entry is the
layout `fieldOffset` would derive.
-}
fieldOffsetInTable : StructTable -> String -> String -> Maybe Int
fieldOffsetInTable table structName fieldName =
    Maybe.andThen (\info -> fieldOffsetIn info.fields fieldName) (Dict.get structName table)


{-| `sizeofStruct` over a table already built.
-}
sizeofStructInTable : StructTable -> String -> Maybe Int
sizeofStructInTable table name =
    Maybe.map (\info -> info.size // 8) (Dict.get name table)


{-| `structSizeBytes` over a table already built.
-}
structSizeBytesInTable : StructTable -> String -> Maybe Int
structSizeBytesInTable table name =
    Maybe.map .size (Dict.get name table)


{-| A struct field's BYTE offset, from the table — cffi U6 made the unit bytes
(the pad-hole pin is now `Region._pad` at byte 56, still word 7; `struct
pollfd`'s `events` is at byte 4, which a word-granular table could not say at
all).  `Nothing` when the struct or field is unknown or the table rejects.
-}
fieldOffset : List Decl -> String -> String -> Maybe Int
fieldOffset decls structName fieldName =
    Maybe.andThen (\info -> fieldOffsetIn info.fields fieldName) (structInfo decls structName)


fieldOffsetIn : List StructField -> String -> Maybe Int
fieldOffsetIn fields name =
    case fields of
        [] ->
            Nothing

        f :: rest ->
            if f.name == name then
                Just f.offset

            else
                fieldOffsetIn rest name


{-| A struct field's WIDTH in words, from the table — the B2 copy lowering's
read of the ONE layout rule (`fieldSize`, the function `layoutOf` lays out
with; this is a wrapper, not a second copy).  `Nothing` when the struct or
field is unknown or the table rejects.
-}
fieldWidth : List Decl -> String -> String -> Maybe Int
fieldWidth decls structName fieldName =
    case fieldOfInfo decls structName fieldName of
        Nothing ->
            Nothing

        Just f ->
            case fieldSizeOf decls [ structName ] structName f of
                Ok ( bytes, _ ) ->
                    Just (wordsOf bytes)

                Err _ ->
                    Nothing


{-| (mid-c F2b) THE STRUCT-FIELD-CLASS TABLE: a struct TYPE's name -> "its
storage may hold a heap REFERENCE".

WHY IT EXISTS.  A `.mid` defun that takes a struct parameter BY VALUE lowers
with the word ABI (`abiTable`'s `wordAbiSig`; a struct parameter is legal only
where the whole signature is word-class), so `proKind` is `PAlloc` and the
callee's entry copy (`Mid.Qbe.Lower`'s `structParamCopies`) is an `alloc8`
block that is neither inside the frame's rooted slot range nor visible to
`Liveness.analyze` (whose `slotOf` resolves only `f + k`).  Any reference the
copy holds is therefore stale after the callee's first scavenge — MEASURED
(both arms, default heap) as a silent wrong answer.  The refuse in
`pallocSlotRefusal` keys on exactly one question about the struct: CAN it hold
a reference?  `valParams` cannot answer it (it says `True` for the whole struct,
whatever its fields), so the field TYPES come from the `.mid` AST's
`StructDecl`s, through the SAME classifier `isValClass` states for a parameter.

THE RULES, in the order they apply:
  * `val` -> a reference.  This is the field the measured hazard used.
  * `word`/`int`/`bool`/`float`/`*T` -> NOT a reference (a `*T` is a word the
    author roots explicitly; the collector never rewrites the pointer VALUE).
  * `T[n]` -> the ELEMENT's class (a `word[3]` field holds no handle, a
    `val[3]` does), which is finer than `isValClass`'s parameter-level answer
    and is what keeps an all-scalar array field out of the refuse.
  * a nested STRUCT by value -> ITS fields' classes, transitively.  A by-value
    cycle is a J11 reject, but the walk still NAMES one (`seen`) and answers
    `True` there: a table that fails closed cannot mis-refuse a legal program
    into stale pointers, only into a loud error.  An UNKNOWN struct name (a
    decl this module does not carry) is `True` for the same reason.
  * a UNION block (`MUnion`) -> any member's class.  Union members share the
    block's offsets, so one reference member is enough.
-}
structRefTable : List Decl -> Dict String Bool
structRefTable decls =
    let
        fields =
            structFieldTypes decls
    in
    Dict.map (\_ tys -> List.any (refType fields []) tys) fields


{-| The struct declarations' field TYPES, flattened: a union block contributes
its members' types (see `structRefTable`'s union rule).  Unions are flattened
here rather than in the consumer because the block's SHAPE is irrelevant to the
one question asked — may any word in the struct hold a reference.
-}
structFieldTypes : List Decl -> Dict String (List Type)
structFieldTypes decls =
    List.foldl
        (\d acc ->
            case d of
                StructDecl sd ->
                    Dict.insert sd.name
                        (List.concatMap
                            (\m ->
                                case m of
                                    MField f ->
                                        [ f.ty ]

                                    MUnion fs ->
                                        List.map .ty fs
                            )
                            sd.members
                        )
                        acc

                _ ->
                    acc
        )
        Dict.empty
        decls


refType : Dict String (List Type) -> List String -> Type -> Bool
refType fields seen ty =
    refTypeIn (\n -> Dict.get n fields) seen ty


{-| The ONE "may this type hold a heap reference" rule, over a LOOKUP rather than
a `Dict` — so a caller holding a table (rather than the declarations' `Dict`) can
ask exactly the same question.  Its consumer today is `refType`, the `.mid`
declarations' field-class rule that `structRefTable` and the union arms of
`valWordsOf` read.
-}
refTypeIn : (String -> Maybe (List Type)) -> List String -> Type -> Bool
refTypeIn lookupTys seen ty =
    case ty of
        TVal ->
            True

        TArray elem _ ->
            refTypeIn lookupTys seen elem

        TStruct name ->
            if List.member name seen then
                True

            else
                case lookupTys name of
                    Nothing ->
                        True

                    Just tys ->
                        List.any (refTypeIn lookupTys (name :: seen)) tys

        _ ->
            False


{-| (mid-c scan-map J18) CAN THIS STRUCT TYPE BE A LOCAL AT ALL — i.e. does it
put a heap reference in a word the lowering cannot root by OFFSET?

The lowering registers one kind-1 registry root per `val`-class word of a struct
LOCAL (`Check.structValFieldWords`), which is sound exactly because the class of
each of those words is STATIC.  A UNION block is where that stops being true:
its members share one word and may differ in class, so the same word can hold a
`val` in one variant and a raw `word` in another.  Registering it would make the
collector read a raw word as tag+1 — the F13 poison class one level down, which
is also why `structUnrooted` keeps the struct PARAM's refuse.  A local has no
copy to refuse, so the declaration itself is the seat.

ONE WALK, BOTH REFUSES.  The answer comes from `structUnrootableRefs`, i.e. the
SAME recursive `valWordsOf`/`valWordsAt` walk the parameter-side
`structCopyRefusal` reads (`structRefTable` && `structUnrooted`) — never from a
top-level scan of the struct's own fields, which sees a union block one level up
but not one inside a nested by-value struct or an array of structs.  MEASURED
(handoff-midc-scanmap-result, F1): with the top-level scan, `struct Outer { w :
word; leaf : Leaf; }` for `Leaf { tag : word; union { n : word; v : val; }; }`
compiled and answered 0 at the default heap and at 16 MB versus 1 at 2048 MB —
the exact silent-stale class this rule exists to kill, one nesting level down.

The walk is over the DECLARATIONS (the layout the field stores address — a union
block's members carry the block's offset, which is the tell), the same source
the parameter refuse reads; a struct that is not in the table at all is `False`
here because `checkStructBind` has already refused it by name (J11).
-}
structLocalRefusal : Dict String Bool -> String -> Bool
structLocalRefusal unrootable sname =
    Maybe.withDefault False (Dict.get sname unrootable)


{-| (mid-c scan-map J18) THE UNROOTABLE-REFERENCE SET, AS BOTH REFUSES ASK IT:
"this struct MAY hold a reference (`structRefTable`) AND that reference is NOT
in the rootable word list (`structUnrooted`)" — so no offset-based root covers
it.  The struct PARAMETER's refuse (`Mid.Qbe.Lower.structCopyRefusal`) asks this
same conjunction of its merged tables; the struct LOCAL's J18 asks it of this
module's, through `Env.unrootable`.  One walk, one answer: the nested and array
shapes that the recursive walk finds are refused on BOTH sides instead of one.
-}
structUnrootableRefs : List Decl -> Dict String Bool
structUnrootableRefs decls =
    let
        refs =
            structRefTable decls
    in
    Dict.foldl
        (\name bad acc ->
            Dict.insert name (bad && Maybe.withDefault False (Dict.get name refs)) acc
        )
        Dict.empty
        (structUnrooted decls)


{-| (mid-c G2) THE VAL-CLASS FIELD WORDS OF EACH STRUCT TYPE: struct name ->
the WORD INDICES (0-based, from the struct's start) that hold a `val`-class
field's value word — the words a callee's entry copy must REGISTER as roots.

WHY THIS TABLE EXISTS.  F2b's `structRefTable` answers only "may this struct
hold a reference"; the rooting design needs to know WHICH words, because a
`.mid` struct is a MIXED block (a `val` field is 5 words inline, one Value word
+ four padding; a `word` field is a RAW word) and the frame walk reads every
slot it sees as a Value.  Registering one root per val word is exactly what
lets the mixed block stay unscanned.

THE LAYOUT IS THE CHECKER'S, NOT A SECOND COPY: every offset comes from
`structFields` (the `layoutOf` table the `.mid` checker itself lays out
with) and every field's width from `Check.fieldWidth`, so a word index here is
the same word the access rules emit.

THE RULES, in the order they apply:
  * `val` -> that word (offset / 8; the four padding words are NOT roots).
  * `word`/`int`/`bool`/`*T` -> no word.  A `*T` is a word the author roots
    explicitly; the collector never rewrites a pointer VALUE.
  * a nested STRUCT by value -> ITS words, at the nested field's offset
    (transitive; a by-value cycle is a J11 reject and answers NOTHING rootable).
  * `T[n]` -> each element, at `n` element-strides from the field's base.  The
    element stride comes from the field's own width divided by its count, so
    `val[2]` roots words 0 and 5 (a `val` field is 5 words), which is the
    inline layout `sizeofStruct` reports.
  * a UNION BLOCK's members -> NOT rootable, and the struct is reported
    unrootable instead (`structUnrooted`): union members share one word and the
    members can differ in class, so the word could hold a RAW `word` at run
    time.  Registering it as a value root would read that raw word as tag+1 (a
    pointer) — the F13 poison-class hazard, one level down.  MEASURED that the
    offsets ARE the tell: `Check` places every union member at the block's
    offset, so two fields sharing an offset is exactly a union block.
  * an UNKNOWN struct name or a rejected layout -> nothing rootable, and the
    struct is reported unrootable (fail closed, the `structRefTable` rule).
-}
structValFieldWords : List Decl -> Dict String (List Int)
structValFieldWords decls =
    let
        fields =
            structFieldTypes decls
    in
    Dict.map (\name _ -> Tuple.first (valWordsOf decls fields [] name)) fields


{-| (mid-c G2) THE UNROOTABLE-REFERENCE SET: struct name -> "this struct may
hold a reference that `structValFieldWords` does NOT list", i.e. one inside a
UNION block, or behind a layout the checker rejects.  The entry-copy refuse
keys on this plus `structRefTable`: a struct that MAY hold a reference and is
NOT fully rootable has no sound rooting, so it stays refused by name instead of
shipping a stale pointer.
-}
structUnrooted : List Decl -> Dict String Bool
structUnrooted decls =
    let
        fields =
            structFieldTypes decls
    in
    Dict.map (\name _ -> Tuple.second (valWordsOf decls fields [] name)) fields


{-| The OR-UNION of two unrootable tables (the `structRefMerge` rule: a name
either side calls unrootable stays unrootable, so two `.mid` modules of one
group cannot DROP a refusal by colliding on a struct name).
-}
structUnrootedMerge : Dict String Bool -> Dict String Bool -> Dict String Bool
structUnrootedMerge a b =
    Dict.foldl
        (\name bad acc ->
            Dict.insert name (bad || Maybe.withDefault False (Dict.get name acc)) acc
        )
        a
        b


{-| (mid-c G2) THE PER-DEFUN PARAM ROOT TABLE: defun key -> one entry per
PARAMETER, in declaration order, holding that parameter's rootable val-class
WORD INDICES (empty for a non-struct parameter and for a word-only struct).

The INDEX IS THE PARAMETER'S ORDINAL, which is what the emitter needs and what
`structParamTable` cannot give: that table lists the STRUCT parameter names in
order, so a mixed signature (`f(s : S, n : word)`) would lose the ordinal, and
the register a parameter arrives in (`%a<i>`) IS its ordinal.
-}
structParamRoots : List Decl -> Program -> Dict String (List (List Int))
structParamRoots decls defuns =
    let
        words =
            structValFieldWords decls
    in
    List.foldl
        (\d acc ->
            Dict.insert d.key
                (List.map
                    (\p ->
                        case p.ty of
                            TStruct name ->
                                Maybe.withDefault [] (Dict.get name words)

                            _ ->
                                []
                    )
                    d.params
                )
                acc
        )
        Dict.empty
        defuns


{-| (mid-c G2) THE VAL-FIELD WORD WALK behind `structValFieldWords` and
`structUnrooted`: (the rootable word indices relative to the struct's start,
"may hold a reference that is not in that list").  `seen` names a by-value
cycle (a J11 reject, answered unrootable — fail closed).
-}
valWordsOf : List Decl -> Dict String (List Type) -> List String -> String -> ( List Int, Bool )
valWordsOf decls fields seen name =
    if List.member name seen then
        ( [], True )

    else
        case structFields decls name of
            Nothing ->
                ( [], True )

            Just fs ->
                List.foldl
                    (\f ( acc, bad ) ->
                        if isUnionMember f fs then
                            -- SHARED WORD: not rootable, and a reference here
                            -- makes the struct unrootable.
                            ( acc, bad || refType fields (name :: seen) f.ty )

                        else
                            -- The field's OWN word width, without `fieldWidth`'s
                            -- per-field re-layout: `fieldWidth` finds this very
                            -- `StructField` (through `structInfo`/`fieldOfInfo`)
                            -- and then asks `fieldSizeOf` the same question, so
                            -- both halves it needs are already in `f` (w659).
                            case fieldSizeOf decls [ name ] name { name = f.name, ty = f.ty, width = f.width } of
                                Err _ ->
                                    ( acc, True )

                                Ok ( bytes, _ ) ->
                                    let
                                        ( ws, b ) =
                                            valWordsAt decls fields (name :: seen) (f.offset // 8) (wordsOf bytes) f.ty
                                    in
                                    ( acc ++ ws, bad || b )
                    )
                    ( [], False )
                    fs


isUnionMember : { a | offset : Int } -> List { a | offset : Int } -> Bool
isUnionMember f fs =
    List.length (List.filter (\g -> g.offset == f.offset) fs) > 1


{-| One field's val words, given its base word index and its TOTAL width in
words (the array walk's element stride is that width divided by the count).
-}
valWordsAt : List Decl -> Dict String (List Type) -> List String -> Int -> Int -> Type -> ( List Int, Bool )
valWordsAt decls fields seen base words ty =
    case ty of
        TVal ->
            ( [ base ], False )

        TWord ->
            ( [], False )

        TBool ->
            ( [], False )

        TPtr _ ->
            ( [], False )

        TFloat ->
            -- A float field is a J11 reject; fail closed if one ever arrives.
            ( [], True )

        TStruct inner ->
            let
                ( ws, bad ) =
                    valWordsOf decls fields seen inner
            in
            ( List.map (\w -> base + w) ws, bad )

        TArray elem n ->
            if n <= 0 then
                ( [], True )

            else
                List.foldl
                    (\k ( acc, bad ) ->
                        let
                            ( ws, b ) =
                                valWordsAt decls fields seen (base + k * (words // n)) (words // n) elem
                        in
                        ( acc ++ ws, bad || b )
                    )
                    ( [], False )
                    (List.range 0 (n - 1))




{-| (cffi U6) BYTES -> the whole WORDS they occupy, rounded up.  Every field
is `align >= size`-placed, so a field never straddles a word boundary and this
round-up is the count of words it touches; a word-class field's byte size is a
multiple of 8 and this is its plain count.
-}
wordsOf : Int -> Int
wordsOf bytes =
    (bytes + 7) // 8


{-| The declaration's `Field` for one struct/field pair — the record the
layout's size/alignment rule reads (name, type, and the declared width), taken
from the ONE table so a caller cannot see a field the layout did not place.
-}
fieldOfInfo : List Decl -> String -> String -> Maybe Field
fieldOfInfo decls structName fieldName =
    case structInfo decls structName of
        Nothing ->
            Nothing

        Just info ->
            Maybe.map (\f -> { name = f.name, ty = f.ty, width = f.width }) (structFieldIn info.fields fieldName)


structFieldIn : List StructField -> String -> Maybe StructField
structFieldIn fields name =
    case fields of
        [] ->
            Nothing

        f :: rest ->
            if f.name == name then
                Just f

            else
                structFieldIn rest name


{-| The surface signature set, straight from the parsed program — so
`call` resolution is order-independent (a body may call a defun defined
later; Rt bodies are mutually recursive).  Only ACTIVE defuns
(guardsHold under the flag set) contribute a signature: J8 has already
guaranteed exactly one active defun per key, so the T4 "last defun wins"
note cannot fire silently.
-}
surfacesOf : List Flag -> Program -> Dict Key ( List Type, Type )
surfacesOf flags program =
    List.foldl
        (\d acc ->
            if guardsHold flags d.flags then
                Dict.insert d.key ( List.map .ty d.params, d.ret ) acc

            else
                acc
        )
        Dict.empty
        program


checkDefun : Env -> String -> Bool -> Defun -> Result MidcError ()
checkDefun env src strictValCond d =
    case duplicateParam d.params of
        Just name ->
            -- J5: `paramScope` is a Dict, so a repeated name would silently
            -- bind ONE of the two types and the second parameter would be
            -- checked against the first's class.  The header line is the
            -- position (both parameters are on it).
            Err
                (rejectDefun d "J5"
                    ("parameter '" ++ name ++ "' is declared twice in this signature") |> withTitle "NAMING PROBLEM"
                    |> withHint "rename one of the two parameters"
                )

        Nothing ->
            case validateSig (ctxOf env src strictValCond d) d.params d.ret of
                Err msg ->
                    Err msg

                Ok () ->
                    case checkBlock (ctxOf env src strictValCond d) d.body of
                        Err msg ->
                            Err msg

                        Ok _ ->
                            Ok ()


{-| J11 — every declared parameter/return type must name declared structs
(a `*S` whose `S` is absent is an unknown-struct reject at the defun's
SIGNATURE, before any use).  Raw pointees (`*word`/`*val`) and the
non-pointer classes need nothing.
-}
validateSig : Ctx -> List Param -> Type -> Result MidcError ()
validateSig ctx params ret =
    let
        -- B6: the defun's ABI class, by the ONE rule (Ast.wordAbiSig), which
        -- is what decides whether a struct/bool parameter has a register to
        -- live in at all.  A `-> float` result does not change the class (it
        -- is a `d` register on the word tail), so it must not make a bool or
        -- struct parameter illegal either.
        wordAbi =
            Ast.wordAbiSig (List.map .ty params) ret
    in
    case ret of
        TStruct sname ->
            -- plan Q7: the ret path is ONE word, so a struct VALUE cannot
            -- come back (a ret buffer is new ABI machinery — named v2).
            -- B6 changed nothing here and the reason is unchanged: the WORD
            -- ABI's tail is one register, and a struct return needs either a
            -- hidden ret buffer (new ABI) or N registers (a multi-value
            -- return Mid does not have).
            -- J11 RATIONALE (plan Q7): the ret path is ONE word, so a
            -- struct VALUE cannot come back — it would need a hidden ret
            -- buffer (new ABI machinery, named v2) or N registers (a
            -- multi-value return Mid does not have).
            Err
                (reject ctx "J11" ("'-> " ++ sname ++ "' — a struct RETURN is not supported") |> withTitle "BAD SIGNATURE"
                    |> withHint ("return it through a caller-supplied '*" ++ sname ++ "' out-parameter")
                )

        TArray _ _ ->
            -- J11 RATIONALE: the same one-word ret path as the struct
            -- return above.
            Err
                (reject ctx "J11" ("'-> " ++ typeStr ret ++ "' — an ARRAY RETURN is not supported") |> withTitle "BAD SIGNATURE"
                    |> withHint "return a `*word` to its base, or write through a caller-supplied out-parameter"
                )

        _ ->
            case validateType ctx ret of
                Err msg ->
                    Err msg

                Ok () ->
                    if ret == TBool && not wordAbi then
                        -- J11 RATIONALE: a bool RESULT is a 0/1 word
                        -- register, so it needs the WORD ABI; a `val` (or
                        -- `float`) anywhere in the signature forces the value
                        -- ABI, whose tail is one 40-byte `:val` slot.
                        Err
                            (reject ctx "J11"
                                "'-> bool' needs the WORD ABI, and this defun's signature has a `val` (or `float`) in it" |> withTitle "BAD SIGNATURE"
                                |> withHint "make every parameter and the result word-class — a bool is a 0/1 word register"
                            )

                    else
                        validateParams ctx wordAbi params


validateParams : Ctx -> Bool -> List Param -> Result MidcError ()
validateParams ctx wordAbi params =
    case params of
        [] ->
            Ok ()

        p :: rest ->
            case p.ty of
                TStruct sname ->
                    if wordAbi then
                        -- B6: a struct parameter BY VALUE.  The defun's whole
                        -- signature is word-class, so it takes the word ABI and
                        -- the caller passes the struct's ADDRESS as one `l`
                        -- register; the callee copies it into its own storage
                        -- at entry (by-value semantics: the callee's writes
                        -- never escape).  Every field read/`&x`/field store then
                        -- goes through the ordinary struct-value rules.
                        Ok ()

                    else
                        -- J11 RATIONALE (plan Q7): a struct parameter is
                        -- legal only in a WORD-ABI defun, where the caller
                        -- passes the struct's ADDRESS in one `l` register and
                        -- the callee copies it into its own storage at entry
                        -- (by-value semantics: the callee's writes never
                        -- escape).  The value ABI has no register to carry it.
                        Err
                            (reject ctx "J11"
                                ("parameter '"
                                    ++ p.name
                                    ++ "' is a struct VALUE ("
                                    ++ sname
                                    ++ ") in a defun whose signature is not all word-class"
                                ) |> withTitle "BAD SIGNATURE"
                                |> withHint ("make the signature all-word, or pass a '*" ++ sname ++ "'")
                            )

                TFloat ->
                    -- DPARAM: a `float` PARAMETER is a `d` register on the
                    -- WORD ABI — C's `double f(double x, long y)` — so it is
                    -- admitted exactly where the signature is word-ABI (which
                    -- `Ast.wordAbiSig` now answers, mixed parameter list and
                    -- all).  The VALUE ABI has no register class for it: its
                    -- parameters are 40-byte frame slots and its result is a
                    -- `:val`, so a `d` would have nowhere to live and the
                    -- callee would read a `:val` pointer as a float.  That is
                    -- the one remaining shape of the old J11, and it is still
                    -- loud, naming the parameter and both ways out.
                    --
                    -- HISTORY (why the old row was wrong, and this one is
                    -- measured): before DPARAM every float parameter was
                    -- refused here, because the signature was ADMITTED and the
                    -- declared class was a lie in both ABIs (MEASURED, the B6
                    -- row that used to stand at TestMain's "float -> NOT a
                    -- WORD": `defun f(f : float) -> word` lowered as a
                    -- VALUE-ABI defun that treated the `float` parameter as an
                    -- `l` pointer to the caller's 40-byte Value), and a body
                    -- that then USED the parameter as a float died later at the
                    -- AREA 5 emit site with a message about raw nodes — naming
                    -- neither the parameter nor the fix.
                    if wordAbi then
                        Ok ()

                    else
                        Err
                            (reject ctx "J11"
                                ("parameter '" ++ p.name ++ "' is a `float` in a defun whose signature is not all word-class — the value ABI has no `d` register to carry it")
                                |> withTitle "BAD SIGNATURE"
                                |> withHint "make every parameter and the result word-class (a float parameter is a `d` register there), or pass it through a declared `f64` extern"
                            )

                TArray _ _ ->
                    -- J11 RATIONALE: B6's word ABI does not open this one —
                    -- the question for an array BY VALUE is its ELEMENT
                    -- COUNT, not its register class, and flattening a
                    -- variable-length block into a fixed parameter list is
                    -- not something the ABI can express.
                    Err
                        (reject ctx "J11"
                            ("parameter '" ++ p.name ++ "' is an ARRAY VALUE (" ++ typeStr p.ty ++ ")") |> withTitle "BAD SIGNATURE"
                            |> withHint "pass a `*word`/`*S` view of its base instead"
                        )

                _ ->
                    if p.ty == TBool && not wordAbi then
                        -- J11 RATIONALE: a bool is a 0/1 word register; the
                        -- value ABI would hand it a 40-byte Value slot, which
                        -- is not a bool.
                        Err
                            (reject ctx "J11"
                                ("parameter '"
                                    ++ p.name
                                    ++ "' is a bool in a defun whose signature is not all word-class"
                                ) |> withTitle "BAD SIGNATURE"
                                |> withHint "make the signature all-word — a bool is a 0/1 word register, not a value slot"
                            )

                    else
                        case validateType ctx p.ty of
                            Err msg ->
                                Err msg

                            Ok () ->
                                validateParams ctx wordAbi rest


{-| WHERE a declared type is written — the one thing the float-ARRAY reject's
hint depends on (U16).

The boxed spelling that hint prescribes (`val[N] fa = { mkflt(..), .. }`) is
MEASURED LEGAL in exactly two positions: a local BINDER (`float[2] fa;`,
`checkStmt`'s SBind arm) and an ARRAY-BIND (`checkArrayBind`).  `validateType`
also runs in positions where NO spelling of a float array compiles — a CAST
TARGET (`castClass`, where `[val[2]]` hits J10's cast matrix) and a
NESTED-ELEMENT position (`validateType`'s own recursion, `checkIndexStore`,
`EIndex`'s element) — so the hint is chosen by SITE rather than widened for
everyone: the legal positions keep the actionable spelling, and the others say
what is true there.

Two constructors, not a Bool: the arc's own lesson about `ArityCounts` — a
raw `Bool` at a call site is a transposition waiting to compile.
-}
type TypeSite
    = LocalTypeSite
    | OtherTypeSite


{-| The struct-name check inside a declared type (J11): a `*S` must
resolve in the struct table.  Binders, params and returns all run this, so
an unknown struct is caught at its declaration site, not only its first
use.

`validateType` is the POSITION-LESS door (it renders the honest caveat); the
two positions where the boxed spelling is legal call `validateTypeAt` with
`LocalTypeSite`.
-}
validateType : Ctx -> Type -> Result MidcError ()
validateType ctx ty =
    validateTypeAt ctx OtherTypeSite ty


{-| `validateType` with the position in hand (see `TypeSite`).
-}
validateTypeAt : Ctx -> TypeSite -> Type -> Result MidcError ()
validateTypeAt ctx site ty =
    case ty of
        TPtr (PStruct sname) ->
            case Dict.get sname ctx.env.structs of
                Just _ ->
                    Ok ()

                Nothing ->
                    Err (unknownStruct ctx ("pointer type '*" ++ sname ++ "'") sname)

        TStruct sname ->
            case Dict.get sname ctx.env.structs of
                Just _ ->
                    Ok ()

                Nothing ->
                    Err (unknownStruct ctx ("type '" ++ sname ++ "'") sname)

        TArray elem n ->
            if n <= 0 then
                Err
                    (reject ctx "J11" ("'" ++ typeStr (TArray elem n) ++ "' — a fixed array's length is at least 1")
                        |> withHint "declare at least one element — a zero-length array has no storage, so no address and no elements"
                    )

            else if elem == TFloat then
                Err
                    -- J1/J11: a float ARRAY has no seat for the same reason a
                    -- float FIELD does not (J11's layout rule): Mid.Ir has no
                    -- raw f64 load/store node, so there is no width to give an
                    -- element.  The rationale is the J11 float-field rule's.
                    --
                    -- The hint names ONLY spellings that typecheck, and it is
                    -- chosen by POSITION (`floatArrayHint`): this arm fires
                    -- from a local binder, an array-bind, a CAST TARGET and
                    -- nested-element positions, and the boxed array spelling is
                    -- established only in the first two.  It used to offer
                    -- `float f = itof(n);` as well, which is `SBind TFloat` and
                    -- is rejected unconditionally by the float-BINDER arm below
                    -- (`a float word cannot be bound to a name`) — a hint that
                    -- sends the reader into a second error.
                    (reject ctx "J1"
                        ("'" ++ typeStr (TArray elem n) ++ "' is a float array, which has no raw-memory seat")
                        |> withHint (floatArrayHint site)
                    )

            else
                -- A nested array: its ELEMENT is a nested-element position,
                -- not a local one, so the recursion keeps the position-less
                -- door (see `TypeSite`).
                validateType ctx elem

        _ ->
            Ok ()


{-| THE J11 MESSAGE SPLIT (handoff-midc-xmod-types §S10): a dotted struct name
that resolves to nothing has THREE different causes, and the reader's fix
depends on which one held.  `env.typeModules` is the group's export table —
`Nothing` for the module means no module of that name is in this compile at all
(the typo case), a `Just` list WITHOUT the bare name means the module exists and
keeps the type PRIVATE (the visibility case: add an `export type` line to the
owner).  A BARE name keeps the old message, because a bare name is this module's
own namespace and its only cause is "not declared here".
-}
unknownStruct : Ctx -> String -> String -> MidcError
unknownStruct ctx what sname =
    case dottedParts sname of
        Just ( owner, declNameBare ) ->
            case Dict.get owner ctx.env.typeModules of
                Just exported ->
                    if List.member declNameBare exported then
                        -- Exported but not in the struct table: the resolver
                        -- injected it and `declCheck` refused the layout, so this
                        -- name is a symptom whose cause is a sibling error.
                        reject ctx "J11" (what ++ " names no declared struct") |> withTitle "UNKNOWN STRUCT"
                            |> withHint ("declare `struct " ++ sname ++ "` in this module")

                    else
                        reject ctx "J11"
                            (what ++ " names '" ++ sname ++ "', which module " ++ owner ++ " does not export")
                            |> withTitle "UNKNOWN STRUCT"
                            |> withHint ("a type crosses a module only when its owner exports it — add `export type " ++ sname ++ "` to module " ++ owner ++ ", or keep the type internal")

                Nothing ->
                    reject ctx "J11"
                        (what ++ " names '" ++ sname ++ "', and no module '" ++ owner ++ "' is in this compile")
                        |> withTitle "UNKNOWN STRUCT"
                        |> withHint ("a qualified type names its exporter's HEADER name — check the spelling, or bring module " ++ owner ++ " into the group")

        Nothing ->
            reject ctx "J11" (what ++ " names no declared struct") |> withTitle "UNKNOWN STRUCT"
                |> withHint ("declare `struct " ++ sname ++ "` in this module")


{-| `Mod.Name` split into its two halves; `Nothing` for a bare name.  The first
`.` is the separator (a module name has none — `Parse.moduleName` reads a plain
identifier, so a dotted prefix is the exporter's name and the rest is the decl's).
-}
dottedParts : String -> Maybe ( String, String )
dottedParts sname =
    dottedPartsFrom 0 sname


dottedPartsFrom : Int -> String -> Maybe ( String, String )
dottedPartsFrom i sname =
    if i >= ByteString.length sname then
        Nothing

    else if ByteString.slice i (i + 1) sname == "." then
        Just ( ByteString.slice 0 i sname, ByteString.slice (i + 1) (ByteString.length sname) sname )

    else
        dottedPartsFrom (i + 1) sname


{-| The float-ARRAY reject's hint, chosen by POSITION (`TypeSite`) — see that
type for why the choice exists.

THE LOCAL HINT IS UNCHANGED and its two spellings are measured: `mkflt(x)` is
the box the float-BINDER hint itself prescribes, and the boxed array-bind is
U13's own end-to-end probe (`val[2] fa = { mkflt(..), .. };`, EXIT 0 through
qbe + cc).  It is not weakened here.

THE OTHER HINT IS THE HONEST ONE where no boxed spelling compiles — a CAST
TARGET (`[float[2]]`; following the local advice to `[val[2]]` then hits J10's
cast matrix, a SECOND error) and a NESTED-ELEMENT position.  It prescribes only
what typechecks there: boxing each float in its own `val` local (the
float-BINDER arm's own remedy, MEASURED legal) or recomputing at each use, and
it says plainly that the ARRAY has no spelling in that position rather than
offering one that does not exist.

`recompute each float at its use` is real advice for a scalar binder; for an
INDEXED array the boxed-array spelling is the local advice above, which is
exactly why the two positions do not share one sentence.
-}
floatArrayHint : TypeSite -> String
floatArrayHint site =
    case site of
        LocalTypeSite ->
            "hold the floats boxed in a `val` array — `mkflt(x)` is the box — or recompute each float at its use"

        OtherTypeSite ->
            "no spelling of a float ARRAY compiles in this position (a `val` cast target is not in the cast matrix, and a nested `val` array element is not established) — box each float in its own `val` local with `mkflt(x)`, or recompute each float at its use"


{-| The initial context for one defun's walk.  `cur` starts at `d.span` — the
defun HEADER span — which is what the signature judgments (J5's duplicate
parameter, `validateSig`, `validateParams`) report against; the body walk
retargets it per statement (see `checkBlock`/`stmtsFold`).
-}
ctxOf : Env -> String -> Bool -> Defun -> Ctx
ctxOf env src strictValCond d =
    let
        -- (BOOLCOND FIX ROUND 2, delta review blocker 2) the PARAMETERS are fed
        -- to `valBoolSet` so they are part of the fixed point's SEED — a `val`
        -- parameter removes its name (nothing in the defun says what the caller
        -- passes) and a `bool` parameter joins it (a raw 0/1 temp).  Folding
        -- them in AFTER the iteration, as the first fix round did, resurrected a
        -- name the body had demoted (`bool x` param + `val x = mknum(c)` and
        -- `if (x)` was admitted: 2222 word / 1111 val) and demoted a name it
        -- should have kept (`bool a` param + `val b = a` was rejected).
        bools =
            valBoolSet d.params d.body
    in
    { env = env
    , key = d.key
    , params = d.params
    , ret = d.ret
    , scope = paramScope d.params
    , loops = 0
    , abiWord = Ast.wordAbiSig (List.map .ty d.params) d.ret
    , tailPos = True
    , valuePos = True
    , frameAddr = Dict.empty
    , strictValCond = strictValCond
    , knownBools = bools.known
    , demotedBools = bools.demoted
    , cur = d.span
    , src = src
    }


paramScope : List Param -> Dict String Type
paramScope params =
    List.foldl (\p acc -> Dict.insert p.name p.ty acc) Dict.empty params


duplicateParam : List Param -> Maybe String
duplicateParam params =
    case params of
        p :: rest ->
            if List.member p.name (List.map .name rest) then
                Just p.name

            else
                duplicateParam rest

        [] ->
            Nothing



-- ============================ statements and blocks ============================


{-| Check a block: statements left to right (scope threading — J5's
strict order), then the terminator.  Returns the terminator's class (the
block's value — `EWithRoots`'s value is its block's).

`cur` is retargeted here to the node about to be judged — each statement's
own span in `stmtsFold`, the terminator's own in the `checkTerm` call — so a
rejection raised inside the block points at the line it is about.  A `Block`
itself carries no span (only its points do), so there is nothing to set on
entry.
-}
checkBlock : Ctx -> Block -> Result MidcError Type
checkBlock ctx b =
    case stmtsFold ctx b.stmts of
        Err msg ->
            Err msg

        Ok ctx2 ->
            checkTerm { ctx2 | cur = b.term.span } b.term.node


stmtsFold : Ctx -> List (Located Stmt) -> Result MidcError Ctx
stmtsFold ctx stmts =
    case stmts of
        [] ->
            Ok ctx

        s :: rest ->
            case checkStmt { ctx | cur = s.span } s.node of
                Err msg ->
                    Err msg

                Ok ctx2 ->
                    stmtsFold ctx2 rest


{-| Walk ONE statement.  Setting `cur` is the CALLER's job: every caller holds
the `Located Stmt` and hands down the context with `cur` already set to that
statement's span (`stmtsFold`, `forInit`, `checkForStep`), so this body — and
every nested walk it starts — sees the enclosing STATEMENT, never a
subexpression.
-}
checkStmt : Ctx -> Stmt -> Result MidcError Ctx
checkStmt ctx stmt =
    case stmt of
        SBind ty name e ->
            if ty == TFloat then
                Err
                    -- J1: MEASURED — Lower's `rawFltArg` never yields a `Var`,
                    -- so a float is a raw register word with no storage seat:
                    -- there is nothing for a binder to name.
                    (reject ctx "J1"
                        ("binder '" ++ name ++ "' declares float, but a float word cannot be bound to a name")
                        |> withHint "recompute the float expression at each use, or bind it boxed with `mkflt`"
                    )

            else if ty == TBool then
                bindBool ctx name e

            else
                case validateTypeAt ctx LocalTypeSite ty of
                    Err msg ->
                        Err msg

                    Ok () ->
                        case checkExp ctx e of
                            Err msg ->
                                Err msg

                            Ok cls ->
                                if coerce ty cls then
                                    Ok (bindProvenance ctx name e ty)

                                else
                                    Err
                                        -- J1: `coerce` is the whole matrix
                                        -- (J12); a binder whose declared class
                                        -- and initialiser class disagree is
                                        -- the class confusion this module
                                        -- exists to refuse.
                                        (reject ctx "J1"
                                            ("binder '"
                                                ++ name
                                                ++ "' declares "
                                                ++ typeStr ty
                                                ++ " but its initializer is "
                                                ++ typeStr cls
                                            )
                                            |> withHint "give the initializer the declared class, or declare the class it has"
                                        )

        SEffect e ->
            -- J17: an effect statement DISCARDS its expression's value
            -- (`lowerStmt` binds it to a dead `_eff`), so a `return` reached
            -- through a value block here is discarded too — the mark is
            -- passed down through the block, not reset by the operand door.
            case checkExpAt { ctx | valuePos = False } e of
                Err msg ->
                    Err msg

                Ok _ ->
                    Ok ctx

        SIf c t me ->
            -- U1: a mid-block `if`'s arms are NOT the defun's tail position —
            -- control can fall out of the if into the continuation, so a
            -- `tailcall` there would be a terminator in a non-final arm
            -- (Check.checkTailCall's J16 refuses it).
            case checkIf { ctx | tailPos = False } c t me of
                Err msg ->
                    Err msg

                Ok _ ->
                    if diverges t || divergesMaybe me then
                        Ok ctx

                    else
                        Err
                            -- J7: Mid has no join and `Case` is forbidden, so
                            -- a mid-block `if` whose two arms both fall
                            -- through leaves the continuation with no value
                            -- path the lowering can express.
                            (reject ctx "J7"
                                "a mid-block 'if' with both branches falling through has no join"
                                |> withHint "bind through `?:`, or make the `if` the last statement"
                            )

        SFieldStore p f e ->
            checkFieldStore ctx p f e

        SIndexStore p i e ->
            checkIndexStore ctx p i e

        SStructBind rec ->
            checkStructBind ctx rec.sname rec.name rec.init

        SArrayBind rec ->
            checkArrayBind ctx rec.aty rec.name rec.init

        SVarStore name e ->
            checkVarStore ctx name e

        -- B4 — the loop STATEMENTS.  Each checks its condition with the ONE
        -- condition judgment (J1's `checkCond`: a word 0/1 or a boolean
        -- Value, never a constant), then checks its body in a context one
        -- loop DEEPER, which is what makes a `break`/`continue` inside legal
        -- and one outside a reject.  A body's class is not the loop's: a
        -- loop is a statement, so it produces no value — hence
        -- `valuePos = False` here (J17: the body's value is DISCARDED, so a
        -- `return`/`recur` reached in statement position is ignored).
        SWhile c b ->
            case checkCond ctx "while" c of
                Err msg ->
                    Err msg

                Ok _ ->
                    case checkBlock { ctx | loops = ctx.loops + 1, tailPos = False, valuePos = False } b of
                        Err msg ->
                            Err msg

                        Ok _ ->
                            Ok ctx

        SDoWhile b c ->
            case checkBlock { ctx | loops = ctx.loops + 1, tailPos = False, valuePos = False } b of
                Err msg ->
                    Err msg

                Ok _ ->
                    case checkCond ctx "do-while" c of
                        Err msg ->
                            Err msg

                        Ok _ ->
                            Ok ctx

        SFor rec ->
            case forInit ctx rec of
                Err msg ->
                    Err msg

                Ok ctx1 ->
                    case checkCond ctx1 "for" rec.cond of
                        Err msg ->
                            Err msg

                        Ok _ ->
                            case checkForStep ctx1 rec.step of
                                Err msg ->
                                    Err msg

                                Ok () ->
                                    case checkBlock { ctx1 | loops = ctx1.loops + 1, tailPos = False, valuePos = False } rec.body of
                                        Err msg ->
                                            Err msg

                                        Ok _ ->
                                            Ok ctx


{-| The `for` head's init statement (a declaration or a store/effect) — checked
against the enclosing context so a binder it declares is visible to the
condition, the body and the continuation (the flat-scope rule stated in
Ast's `SFor` note).  `cur` becomes the init statement's OWN span (the parser
gives the head statements their own `Located` spans, distinct from the
`for`'s), so a rejection inside the init points at the init.
-}
forInit : Ctx -> { init : Maybe (Located Stmt), cond : Exp, step : Maybe (Located Stmt), body : Block } -> Result MidcError Ctx
forInit ctx rec =
    case rec.init of
        Nothing ->
            Ok ctx

        Just stmt ->
            checkStmt { ctx | cur = stmt.span } stmt.node


{-| The `for` STEP: absent, or ONE store/effect statement — checked like any
other statement.  A DECLARATION is refused by this rule (the parser's
`forStep` refuses it too, so this is the checker's half of the same
judgment, and a hand-built tree cannot smuggle one in): a binder declared in
the step would be shadowed once per iteration, and a struct/array
declaration there would allocate a block per iteration for no reason.

`cur` becomes the step's own span for the recursive statement walk.  The
SHAPE rejection below keeps the context the caller handed in — the enclosing
`for` statement — which is honest rather than sloppy: the step is part of
that statement, the caret underlines the `for` line, and the prose names the
step.
-}
checkForStep : Ctx -> Maybe (Located Stmt) -> Result MidcError ()
checkForStep ctx step =
    case step of
        Nothing ->
            Ok ()

        Just stmt ->
            if isStepShape stmt.node then
                checkStmt { ctx | cur = stmt.span } stmt.node
                    |> Result.map (\_ -> ())

            else
                Err
                    -- J1: a binder declared in the step would be re-declared
                    -- once per iteration and shadowed by the next one, so the
                    -- step is a store/effect only (Parse.forStep refuses a
                    -- declaration too — this is the checker's half).
                    (reject ctx "J1"
                        "the `for` STEP must be a store or an effect statement" |> withTitle "BAD CONTROL FLOW"
                        |> withHint "move the declaration above the `for`, or into the body"
                    )

isStepShape : Stmt -> Bool
isStepShape stmt =
    case stmt of
        SEffect _ ->
            True

        SFieldStore _ _ _ ->
            True

        SIndexStore _ _ _ ->
            True

        SVarStore _ _ ->
            True

        _ ->
            False


{-| J1 (B1) — the `bool` BINDER rule: the class exists for the 0/1 word,
and a binder must carry a value whose representation is fixed by the CLASS
(a raw 0/1 TEMP) — that is the property that lets a bool binder be a
condition.  So the initializer must be a bool TEMP (`isBoolTemp`); a
literal, a float compare or a bool join are the three shapes whose values
are NOT temps, and each is a loud reject here rather than a misread (or a
QBE-layer failure) later.  See the module header for each reason.
-}
bindBool : Ctx -> String -> Exp -> Result MidcError Ctx
bindBool ctx name e =
    case checkExp ctx e of
        Err msg ->
            Err msg

        Ok cls ->
            if cls /= TBool then
                Err
                    (reject ctx "J1"
                        ("binder '"
                            ++ name
                            ++ "' declares bool but its initializer is "
                            ++ typeStr cls
                        )
                        |> withHint "a bool binder needs a bool value: a comparison, a `[bool](w)` cast, or another bool binder"
                    )

            else if isBoolTemp e then
                Ok { ctx | scope = Dict.insert name TBool ctx.scope }

            else
                Err
                    -- J1: a bool binder is branchable PRECISELY because every
                    -- bool value is a raw 0/1 temp — a comparison, a
                    -- `[bool](w)` cast, or another bool binder.  The three
                    -- shapes refused here have no such representation, and
                    -- each would be misread rather than rejected later: a
                    -- LITERAL (Lower's raw-Int binder reboxes as a NUMBER, and
                    -- a value test then reads tag 0 — the always-then misread),
                    -- a FLOAT compare (`RawFltCmp` is a word 0/1 but is not a
                    -- raw-word binder node), and a `?:` JOIN (`If` is a slot,
                    -- not a temp).
                    (reject ctx "J1"
                        ("binder '"
                            ++ name
                            ++ "' declares bool, but its initializer is not a bool TEMP"
                        )
                        |> withHint "branch the comparison inline (`if (a == b)`), or bind it `val`"
                    )


{-| The bool TEMP forms — exactly the shapes that lower to a raw 0/1 temp
AND are raw-word/word-cond nodes in the backend: a word compare
(`RawCmp`), a `[bool](w)` cast (`RawCmp`), and a bool binder variable (a
temp by induction, since it was admitted by this same rule).  Deliberately
ABSENT: `EBool` (a `Lit`), `EFltCmp` (`RawFltCmp` is a word 0/1 but not a
raw-word BINDER node) and the joins (`If` — a slot).
-}
isBoolTemp : Exp -> Bool
isBoolTemp e =
    case e of
        EWordCmp _ _ _ ->
            True

        ECast ty _ ->
            ty == TBool

        EVar _ ->
            True

        _ ->
            False


{-| B2 — the struct-VALUE binder `S s;` / `S s = { .. };` / `S s = other;`.
Three judgments, all fail-fast and all loud:

  1. `S` must be a declared struct (J11) — and the same walk runs
     `validateType`, so an unknown name is caught at the BINDER, not at its
     first use.
  2. `name` must be NEW (J5's strict-order shadowing rule: a binder is a
     fresh id, so re-declaring one is a mistake, never an overwrite).
  3. the initialiser must fit the struct: `InitFields` names real fields,
     once each, and each value COERCES to its field's class; `InitCopy`
     needs an expression of the SAME struct value class (`TStruct S` — a
     `*S` is deliberately NOT accepted: the copy reads the VALUE's words,
     and a pointer would need a `*p` deref spelling this grammar lacks).
-}
checkStructBind : Ctx -> String -> String -> StructInit -> Result MidcError Ctx
checkStructBind ctx sname name init =
    case Dict.get sname ctx.env.structs of
        Nothing ->
            Err
                (reject ctx "J11" ("'" ++ sname ++ " " ++ name ++ "' — no such struct is declared in this module") |> withTitle "UNKNOWN STRUCT"
                    |> withHint ("declare `struct " ++ sname ++ "` above this statement")
                )

        Just info ->
            if Dict.member name ctx.scope then
                Err
                    -- J5: a binder is a NEW id (shadowing is a rename), and a
                    -- struct binder OWNS fresh storage — re-declaring one is
                    -- a mistake, never an overwrite.
                    (reject ctx "J5"
                        ("'" ++ name ++ "' is already a binder in scope") |> withTitle "NAMING PROBLEM"
                        |> withHint "rename the new binder, or assign to the existing one"
                    )

            else if structLocalRefusal ctx.env.unrootable sname then
                Err
                    -- J18 (mid-c scan-map): a struct LOCAL's `val` field words
                    -- are ROOTED BY OFFSET, so the class of every one of them
                    -- must be static.  A reference inside a UNION block is not,
                    -- and no rooting can cover it.
                    (reject ctx "J18"
                        ("'" ++ sname ++ " " ++ name ++ "' — a struct local whose reference field sits in a union block cannot be rooted")
                        |> withTitle "UNROOTABLE LOCAL"
                        |> withHint "pass the struct as a `*S` and root the reference yourself, or keep the union's words word-class"
                    )

            else
                case checkStructInit ctx sname info name init of
                    Err msg ->
                        Err msg

                    Ok () ->
                        Ok { ctx | scope = Dict.insert name (TStruct sname) ctx.scope }


checkStructInit : Ctx -> String -> StructInfo -> String -> StructInit -> Result MidcError ()
checkStructInit ctx sname info name init =
    case init of
        InitZero ->
            Ok ()

        InitFields fields ->
            initFieldsWalk ctx sname info name fields []

        InitCopy e ->
            case checkExp ctx e of
                Err msg ->
                    Err msg

                Ok (TStruct other) ->
                    if other == sname then
                        Ok ()

                    else
                        Err
                            (reject ctx "J1"
                                ("'"
                                    ++ name
                                    ++ "' is a "
                                    ++ sname
                                    ++ " but its initializer is a "
                                    ++ other
                                    ++ " value"
                                )
                                |> withHint "a struct copy needs the SAME struct — copy the fields across instead"
                            )

                Ok cls ->
                    Err
                        (reject ctx "J1"
                            ("'"
                                ++ name
                                ++ "' is a "
                                ++ sname
                                ++ " but its initializer is "
                                ++ typeStr cls
                            )
                            |> withHint ("a struct copy needs a struct VALUE of the same type — a '*" ++ sname ++ "' is a pointer, not one")
                        )


initFieldsWalk : Ctx -> String -> StructInfo -> String -> List ( String, Exp ) -> List String -> Result MidcError ()
initFieldsWalk ctx sname info name fields seen =
    case fields of
        [] ->
            Ok ()

        ( f, e ) :: rest ->
            if List.member f seen then
                Err
                    (reject ctx "J13" ("field '" ++ f ++ "' is initialised twice in '" ++ name ++ "'") |> withTitle "NAMING PROBLEM"
                        |> withHint "one field, one initialiser — delete the second"
                    )

            else
                case fieldTypeIn info.fields f of
                    Nothing ->
                        Err
                            (reject ctx "J13" ("struct '" ++ sname ++ "' has no field '" ++ f ++ "'") |> withTitle "UNKNOWN FIELD"
                                |> withHint "spell a declared field, or drop the initialiser"
                            )

                    Just fty ->
                        case checkExp ctx e of
                            Err msg ->
                                Err msg

                            Ok vcls ->
                                if coerce fty vcls then
                                    initFieldsWalk ctx sname info name rest (f :: seen)

                                else
                                    Err
                                        (reject ctx "J1"
                                            ("initialiser for field '"
                                                ++ sname
                                                ++ "."
                                                ++ f
                                                ++ "' needs "
                                                ++ typeStr fty
                                                ++ ", got "
                                                ++ typeStr vcls
                                            )
                                            |> withHint "give the field's class to the value, or declare the field with the class the value has"
                                        )


{-| B3 (plan Q5) — the ARRAY BINDER `word[N] a;` / `word[N] a = { e1, ..,
eN };`.  Five judgments, all loud:

  1. the type must be an ARRAY (`TArray`) — the arm is only reachable that
     way, so a non-array here is a lowerer/parser drift, reported as such;
  2. the type must VALIDATE (an unknown struct element, a zero length, a
     float element — `validateType`'s arms);
  3. `name` must be NEW (J5's strict-order rule: an array binder OWNS fresh
     storage, so re-declaring one is a mistake, never an overwrite);
  4. a FULL initialiser must have EXACTLY `n` elements, and each must COERCE
     to the element class.  A SHORT (or long) list is the plan's PARTIAL
     reject, with the reason in the message: zero-filling the elements the
     program did not spell would put tag-0 handles in the `val` elements it
     skipped — a garbage-tag trap manufactured by the compiler, which is
     exactly what the bare declaration (a `memset`) does NOT do (it zeroes
     all of them, visibly);
  5. the ELEMENT struct's reference field must not sit in a UNION block (J18,
     fix round 2).  The array block owns the element storage, so no rooting
     covers a dynamic-class word in it — the same refuse the struct-BIND seat
     makes, reached through the only binder a `Leaf[2] xs;` can spell.

A nested-array element cannot be initialised from a value (`{{1,2},{3,4}}` is
not in this grammar): the reject names the leaves' spelling.
-}
checkArrayBind : Ctx -> Type -> String -> ArrayInit -> Result MidcError Ctx
checkArrayBind ctx aty name init =
    case aty of
        TArray elem n ->
            case validateTypeAt ctx LocalTypeSite aty of
                Err msg ->
                    Err msg

                Ok () ->
                    if Dict.member name ctx.scope then
                        Err
                            -- J5: as for a struct binder — the name must be
                            -- NEW, and an array binder owns fresh storage.
                            (reject ctx "J5"
                                ("'" ++ name ++ "' is already a binder in scope") |> withTitle "NAMING PROBLEM"
                                |> withHint "rename the new binder, or store into the existing array's elements"
                            )

                    else if arrayElemUnrootable ctx elem then
                        Err
                            -- J18 (mid-c scan-map, fix round 2): the BARE
                            -- array-of-struct binder is J18's array seat.  Its
                            -- element struct's storage is the array block, and
                            -- no rooting covers a union-block word there either
                            -- (`structRootPushes` roots a struct LOCAL's words
                            -- by the ONE table, which lists nothing for a union
                            -- word) — so a `Leaf[2] xs;` whose `Leaf` carries a
                            -- union `val` used to compile unrooted and go
                            -- silently stale at the first collection.
                            (reject ctx "J18"
                                ("'" ++ typeStr aty ++ " " ++ name ++ "' — an array local whose reference field sits in a union block cannot be rooted")
                                |> withTitle "UNROOTABLE LOCAL"
                                |> withHint "keep the union's words word-class, or hold the elements behind a `*S` you root yourself"
                            )

                    else
                        case init of
                            AInitZero ->
                                Ok { ctx | scope = Dict.insert name aty ctx.scope }

                            AInitFull es ->
                                if List.length es /= n then
                                    Err
                                        -- J11 RATIONALE: a PARTIAL initialiser (C's `{0}` included) is
                                        -- refused because zero-filling the elements you did
                                        -- not spell would put tag-0 handles in the `val`
                                        -- elements it skipped — a garbage-tag trap
                                        -- manufactured by the compiler.  The bare
                                        -- declaration is the zeroing form.
                                        (reject ctx "J11"
                                            ("'"
                                                ++ name
                                                ++ "' is a "
                                                ++ typeStr aty
                                                ++ " but the initialiser has "
                                                ++ ByteString.fromInt (List.length es)
                                                ++ " element(s)"
                                            ) |> withTitle "TYPE MISMATCH"
                                            |> withHint
                                                ("spell every element, or zero the WHOLE array with the bare declaration (`"
                                                    ++ typeStr aty
                                                    ++ " "
                                                    ++ name
                                                    ++ ";` — a memset) or `rawcall memset(base, 0, 40*N)`"
                                                )
                                        )

                                else
                                    case arrayElemWalk ctx elem name es 0 of
                                        Err msg ->
                                            Err msg

                                        Ok () ->
                                            Ok { ctx | scope = Dict.insert name aty ctx.scope }

        _ ->
            Err
                -- INTERNAL RATIONALE: the parser only produces this statement
                -- from `T[N] id`, so reaching here is a lowering/checker
                -- drift, not a user mistake.
                (reject ctx "INTERNAL"
                    ("an ARRAY binder needs an array type, got " ++ typeStr aty)
                )


{-| (mid-c scan-map, fix round 2) J18's ARRAY SEAT: `True` when a bare array
binder's ELEMENT type puts a reference in a union block, at any depth.

WHY THE BINDER NEEDS ITS OWN SEAT: `Leaf[2] xs;` allocates its element block
itself (`arrayAlloc`/`arrayZero`), so `structRootPushes` — which walks ONE
struct type's field words at a struct LOCAL's declaration — never sees it, and
`structLocalRefusal` was never asked.  MEASURED pre-fix: writing a `val` into
`xs[0].v`, churning 300000 allocations, then reading it back printed 0 at the
DEFAULT heap and at 16 MB versus 1 at 2048 MB, with zero registry traffic in
the emit (handoff-midc-scanmap-result, w593's F2).

The walk mirrors `valWordsAt`'s own shapes: `TStruct` asks the SAME
`Env.unrootable` conjunction the struct-bind seat asks, and a nested array
(`Leaf[2][3] xs`) recurses because the element stride covers the whole run —
there is one answer per element struct, not one per dimension.  A `val` ARRAY
element is deliberately not refused here: its handles are rootable by offset
and the shape is legal (`val[1] a;` in the user-mid fixtures).
-}
arrayElemUnrootable : Ctx -> Type -> Bool
arrayElemUnrootable ctx elem =
    case elem of
        TStruct sname ->
            structLocalRefusal ctx.env.unrootable sname

        TArray inner _ ->
            arrayElemUnrootable ctx inner

        _ ->
            False


arrayElemWalk : Ctx -> Type -> String -> List Exp -> Int -> Result MidcError ()
arrayElemWalk ctx elem name es i =
    case es of
        [] ->
            Ok ()

        e :: rest ->
            if elem == TFloat then
                -- J1: the same seat question as a float binder (Lower's
                -- `rawFltArg`) and as a float field (J11's layout rule) —
                -- there is no raw f64 element width to store.
                Err
                    (reject ctx "J1"
                        ("element "
                            ++ ByteString.fromInt i
                            ++ " of '"
                            ++ name
                            ++ "' is a float, which has no raw-memory seat"
                        )
                        |> withHint "hold the floats in a boxed `val` array, or convert to word/int"
                    )

            else if isArrayTy elem then
                Err
                    (reject ctx "J11"
                        ("element "
                            ++ ByteString.fromInt i
                            ++ " of '"
                            ++ name
                            ++ "' cannot be initialised from a value ("
                            ++ typeStr elem
                            ++ " is itself an array)"
                        ) |> withTitle "TYPE MISMATCH"
                        |> withHint "declare the array bare (zeroed) and store the leaves (`a[i][j] = e;`)"
                    )

            else
                case checkExp ctx e of
                    Err msg ->
                        Err msg

                    Ok cls ->
                        if coerce elem cls then
                            arrayElemWalk ctx elem name rest (i + 1)

                        else
                            Err
                                (reject ctx "J1"
                                    ("element "
                                        ++ ByteString.fromInt i
                                        ++ " of '"
                                        ++ name
                                        ++ "' needs "
                                        ++ typeStr elem
                                        ++ ", got "
                                        ++ typeStr cls
                                    )
                                    |> withHint "convert the element, or declare the array with the element class it holds"
                                )


isArrayTy : Type -> Bool
isArrayTy t =
    case t of
        TArray _ _ ->
            True

        _ ->
            False


{-| B2 — `s = other;` the aggregate COPY statement.  Only a struct-VALUE
binder may be assigned (Mid binders are single-assignment: a `word`/`val`/
pointer destination is a loud reject naming the rule), and the source must
be the SAME struct value class — this is a word-for-word copy into storage
that already exists.
-}
checkVarStore : Ctx -> String -> Exp -> Result MidcError Ctx
checkVarStore ctx name e =
    case Dict.get name ctx.scope of
        Nothing ->
            Err
                (reject ctx "J5" ("unbound name '" ++ name ++ "' in an assignment")
                    |> withHint "declare the binder above this statement (scope is strict order)"
                )

        Just (TStruct sname) ->
            case checkExp ctx e of
                Err msg ->
                    Err msg

                Ok (TStruct other) ->
                    if other == sname then
                        Ok ctx

                    else
                        Err
                            (reject ctx "J1"
                                ("'"
                                    ++ name
                                    ++ "' is a "
                                    ++ sname
                                    ++ " but the assigned value is a "
                                    ++ other
                                )
                                |> withHint "a struct copy needs the SAME struct — copy the fields across instead"
                            )

                Ok cls ->
                    Err
                        (reject ctx "J1"
                            ("'"
                                ++ name
                                ++ "' is a "
                                ++ sname
                                ++ " but the assigned value is "
                                ++ typeStr cls
                            )
                            |> withHint "a struct copy needs a struct VALUE of the same type"
                        )

        Just (TArray _ _) ->
            Err
                -- J1: assigning an array whole would be an element-wise copy,
                -- which is not in v1 — the elements are the seat.
                (reject ctx "J1"
                    ("'" ++ name ++ "' is an ARRAY VALUE, which cannot be assigned whole")
                    |> withHint "store the elements one at a time (`a[i] = e;`)"
                )

        Just TVal ->
            -- B4: a loop-carried `val` is the ONE shape this tier cannot
            -- lower, and the reject says exactly why instead of lowering a
            -- store that does not exist.  Mid.Ir has NO node that stores a
            -- Value into a binder's frame slot — a `recur`'s argument blit is
            -- the backend's own staging, derived from the `App` node, not a
            -- node a `Loop` can carry — so a val loop-carried across a back
            -- edge would silently keep its OLD value.
            Err
                (reject ctx "J1"
                    ("'" ++ name ++ "' is a val, and a `val` local cannot be assigned")
                    |> withHint "carry the changing state as a `recur` PARAMETER (`recur(v2);` at the tail of the body), or keep it in raw memory (`val[N]` under the Q11 rooting rules)"
                )

        Just TFloat ->
            Err
                -- J1's float rule, from the store side: there is no storage
                -- seat for a float word, so there is nothing to assign.
                (reject ctx "J1"
                    ("'" ++ name ++ "' is float, and a float binder has no storage to assign")
                    |> withHint "recompute the float at each use, or bind it boxed with `mkflt`"
                )

        Just cls ->
            -- B4: the WORD-class scalar assignment.  The binder becomes an
            -- `allocN` CELL in the lowering (auto-cell), so `x = e;` is a
            -- store and every read is a load — the state a back edge needs.
            -- The class agreement is the same `coerce` the binder's own
            -- initializer uses, so no new matrix exists.
            case checkExp ctx e of
                Err msg ->
                    Err msg

                Ok cls2 ->
                    if cls == TBool then
                        -- a bool binder's value must be a bool TEMP (J1's
                        -- closure: that is what makes it branchable)
                        if cls2 == TBool && isBoolTemp e then
                            Ok ctx

                        else
                            Err
                                -- J1's bool closure, from the store side: the
                                -- binder is branchable only while its value is
                                -- a raw 0/1 temp (see `isBoolTemp`).
                                (reject ctx "J1"
                                    ("'"
                                        ++ name
                                        ++ "' is a bool, so it can only be assigned a bool TEMP, got "
                                        ++ typeStr cls2
                                    )
                                    |> withHint "assign a comparison, a `[bool](w)` cast, or another bool binder"
                                )

                    else if coerce cls cls2 then
                        -- B4b: an assignment re-decides what the name holds.
                        -- `frameAddr` loses the stale provenance first and
                        -- regains it only if the new value IS a frame address
                        -- (`w = &a;` -> w |-> "&a", `w = 0;` -> w dropped).
                        Ok (rebindProvenance ctx name e)

                    else
                        Err
                            (reject ctx "J1"
                                ("'"
                                    ++ name
                                    ++ "' is "
                                    ++ typeStr cls
                                    ++ " but the assigned value is "
                                    ++ typeStr cls2
                                )
                                |> withHint "convert the value, or declare the binder with the class it holds"
                            )


{-| B2 — `&place`: the ADDRESS of a memory-backed place, as `*T`.  Legal on
exactly two shapes, both of which have storage in this lowering:

  * a struct VALUE expression — `&s`, `&s.inner`, `&(p[i] on a *S)`: its
    value IS its address, so this is the IDENTITY (`*S`);
  * a struct FIELD whose type is one word or a nested struct — `&s.f`,
    `&p->f`, `&s.inner`: base address + the field's constant offset
    (`*word` for a word/pointer field, `*B` for a nested struct field).

Everything else is refused with the reason: a `word`/`int`/`bool`/`float`
LOCAL or a PARAMETER (a binder is a temp or a Value slot — no address; a
scalar spill to memory is the named v2), a temporary/call/literal (no
place at all), and a `val` FIELD (`&s.v` — a GC-interior address exposed
as a raw word is the unrooted-view hazard; `vecaddr`/`payload` are the
sanctioned reads, plan Q11).
-}
checkAddrOf : Ctx -> Exp -> Result MidcError Type
checkAddrOf ctx e =
    case e of
        EField base f ->
            case structPointer ctx base of
                Err msg ->
                    Err msg

                Ok ( sname, info ) ->
                    case fieldIn info.fields f of
                        Nothing ->
                            Err
                                (reject ctx "J13" ("struct '" ++ sname ++ "' has no field '" ++ f ++ "'") |> withTitle "UNKNOWN FIELD"
                                    |> withHint "take the address of a declared field"
                                )

                        Just sf ->
                            checkAddrOfField ctx sname f sf

        _ ->
            case checkExp ctx e of
                Err msg ->
                    Err msg

                Ok (TStruct sname) ->
                    Ok (TPtr (PStruct sname))

                Ok (TPtr _) ->
                    Err
                        (reject ctx "J13" "'&' of a pointer — a pointer IS an address" |> withTitle "NOT ADDRESSABLE"
                            |> withHint "use the pointer itself (`p`, not `&p`)"
                        )

                Ok cls ->
                    case decayTo cls of
                        Just pty2 ->
                            -- B3: `&a` on an ARRAY value is the IDENTITY — the
                            -- value already IS the address of its storage, so
                            -- the address-of node emits nothing (the same
                            -- treatment `&s` gets, for the same reason).
                            Ok pty2

                        Nothing ->
                            Err
                                (reject ctx "J13"
                                    ("'&' needs a struct value, an array value or a struct field with storage, got " ++ typeStr cls) |> withTitle "NOT ADDRESSABLE"
                                    |> withHint "back it with a struct local (`S s;`), an array local (`word[N] a;`) or a struct field"
                                )


{-| (cffi U6) The FIELD half of `&place`, split out so the narrow-width
reject reads as its own judgment.  The reject is real and it is the one the
byte table creates: a NARROW field is 1/2/4 bytes, and the only pointer
family this language has is `*word`, whose every read is 8 bytes wide — so
`&p->events` typed `*word` would be a licence to read and WRITE four bytes
past the field's end into its neighbour.  There is no `*u16` family and this
unit does not add one; the field is read and written through `p->f`, which
carries the width.
-}
checkAddrOfField : Ctx -> String -> String -> StructField -> Result MidcError Type
checkAddrOfField ctx sname f sf =
    case sf.width of
        Just width ->
            Err
                -- J13 RATIONALE: the only pointer family here is `*word`, whose
            -- reads and writes are 8 bytes wide — a pointer to a 2-byte field
            -- would licence overwriting its neighbours.  The field's own
            -- access carries the width instead.
                (reject ctx "J13"
                    ("'&"
                        ++ sname
                        ++ "."
                        ++ f
                        ++ "' — a narrow field ("
                        ++ ffiFieldWidthName width
                        ++ ", "
                        ++ ByteString.fromInt (Maybe.withDefault 4 (Maybe.map Tuple.first (widthSizeAlign width)))
                        ++ " bytes) has no address"
                    ) |> withTitle "NOT ADDRESSABLE"
                    |> withHint
                        ("read and write the field itself (`"
                            ++ sname
                            ++ "."
                            ++ f
                            ++ "` / `p->"
                            ++ f
                            ++ "`), which carries the width"
                        )
                )

        Nothing ->
            case sf.ty of
                TStruct inner ->
                    Ok (TPtr (PStruct inner))

                TVal ->
                    Err
                        (reject ctx "J13" ("'&" ++ sname ++ "." ++ f ++ "' — a val field has no raw address") |> withTitle "NOT ADDRESSABLE"
                            |> withHint "use `vecaddr`/`payload` (plan Q11)"
                        )

                ty2 ->
                    -- B3: an ARRAY field is a location too, and it
                    -- decays to the pointer spelling of its element
                    -- (`&s.tab` on `word[3]` is `*word`), exactly as
                    -- the array value itself does.  Everything else is
                    -- one word -> `*word` (B2's rule, unchanged).
                    case decayTo ty2 of
                        Just pty2 ->
                            Ok pty2

                        Nothing ->
                            Ok (TPtr PWord)


{-| (cffi U6) A field width as this module's messages spell it.
-}
ffiFieldWidthName : FfiTy -> String
ffiFieldWidthName w =
    case w of
        FI8 ->
            "i8"

        FU8 ->
            "u8"

        FI16 ->
            "i16"

        FU16 ->
            "u16"

        FI32 ->
            "i32"

        FU32 ->
            "u32"

        FI64 ->
            "i64"

        FU64 ->
            "u64"

        FPtr ->
            "ptr"

        FF64 ->
            "f64"

        FVoid ->
            "void"


{-| J13 — `p->f = e;`: `p` must be a struct pointer, `f` a field of its
struct, and `e`'s class must COERCE to the field's (the J12 matrix — a
`val` into a `word` field is the pinned reject; a pointer into a word
field is a word, so it stores).  A bool into a `val` field is the ONE
implicit coercion (`coerce`'s bool→val row, boxed at lowering).
-}
checkFieldStore : Ctx -> Exp -> String -> Exp -> Result MidcError Ctx
checkFieldStore ctx p f e =
    case structPointer ctx p of
        Err msg ->
            Err msg

        Ok ( sname, info ) ->
            case fieldTypeIn info.fields f of
                Nothing ->
                    Err
                        (reject ctx "J13" ("struct '" ++ sname ++ "' has no field '" ++ f ++ "'") |> withTitle "UNKNOWN FIELD"
                            |> withHint "store to a declared field"
                        )

                Just fty ->
                    -- B4b/J13: the ESCAPE rule, before the class matrix — a
                    -- store THROUGH A POINTER lands in memory this frame does
                    -- not own (a heap block, a caller's frame), so storing a
                    -- frame address there is the dangling-pointer shape.  A
                    -- struct VALUE base is this frame's own block and is
                    -- allowed (`structPointer`'s TStruct arm).
                    case ( frameValueAddr ctx e, structBaseIsPointer ctx p ) of
                        ( Just why, True ) ->
                            Err (frameEscapeMsg ctx ("'" ++ fieldSiteText p f ++ " = " ++ why ++ "'") why)

                        _ ->
                            case checkExp ctx e of
                                Err msg ->
                                    Err msg

                                Ok vcls ->
                                    if coerce fty vcls then
                                        Ok ctx

                                    else
                                        Err
                                            (reject ctx "J13"
                                                ("store to field '"
                                                ++ sname
                                                ++ "."
                                                ++ f
                                                ++ "' needs "
                                                ++ typeStr fty
                                                ++ ", got "
                                                ++ typeStr vcls
                                                )
                                                |> withHint "convert the value, or declare the field with the class it has"
                                            )


{-| J13 — `p[i] = e;`: the element class comes from the pointer's pointee
family (word/val/struct-scaled word), the index is a word offset, and `e`
coerces to the element class (a `val` into a `*word` slot is the pinned
reject).
-}
checkIndexStore : Ctx -> Exp -> Exp -> Exp -> Result MidcError Ctx
checkIndexStore ctx p i e =
    case checkExp ctx p of
        Err msg ->
            Err msg

        Ok (TArray elem _) ->
            -- B3: the same element judgment as `p[i] = e` on a pointer, over
            -- the ARRAY's element type.  A nested-array element is the one
            -- shape the store cannot express (`a[i] = b;` would need the N
            -- unrolled element copies an array copy would need) — refused with
            -- the leaves' spelling.
            case validateType ctx elem of
                Err msg ->
                    Err msg

                Ok () ->
                    case wordIndex ctx i of
                        Err msg ->
                            Err msg

                        Ok () ->
                            case elem of
                                TArray _ _ ->
                                    Err
                                        (reject ctx "J13"
                                            ("an ARRAY element cannot be stored whole ("
                                            ++ typeStr elem
                                            ++ " is itself an array)"
                                            )
                                            |> withHint "store the leaves (`a[i][j] = e;`)"
                                        )

                                _ ->
                                    case checkExp ctx e of
                                        Err msg ->
                                            Err msg

                                        Ok vcls ->
                                            if coerce elem vcls then
                                                Ok ctx

                                            else
                                                Err
                                                    (reject ctx "J13"
                                                        ("store to an array element needs " ++ typeStr elem ++ ", got " ++ typeStr vcls)
                                                        |> withHint "convert the value, or declare the array with the element class it holds"
                                                    )

        Ok (TPtr pty) ->
            case wordIndex ctx i of
                Err msg ->
                    Err msg

                Ok () ->
                    case indexClass ctx pty of
                        Err msg ->
                            Err msg

                        Ok elemTy ->
                            -- B4b/J13: the ESCAPE rule on the POINTER arm
                            -- (`p[i] = &s`): `p` may point at a heap block or
                            -- a caller's frame, so a frame address stored
                            -- through it can outlive this frame.  The ARRAY
                            -- arm above is a same-frame block and is allowed.
                            case frameValueAddr ctx e of
                                Just why ->
                                    Err (frameEscapeMsg ctx ("'" ++ indexSiteText p i ++ " = " ++ why ++ "'") why)

                                Nothing ->
                                    case checkExp ctx e of
                                        Err msg ->
                                            Err msg

                                        Ok vcls ->
                                            if coerce elemTy vcls then
                                                Ok ctx

                                            else
                                                Err
                                                    (reject ctx "J13"
                                                        ("store to '"
                                                        ++ typeStr (TPtr pty)
                                                        ++ "' element needs "
                                                        ++ typeStr elemTy
                                                        ++ ", got "
                                                        ++ typeStr vcls
                                                        )
                                                        |> withHint "convert the value"
                                                    )

        Ok cls ->
            Err
                (reject ctx "J13" ("index store needs a pointer target, got " ++ typeStr cls)
                    |> withHint "store through a pointer (`p[i] = e;`)"
                )


{-| J13's READ half — `p->f` / `p.f`: the field's class from the pointee struct's
layout.  Extracted (S4b) so the enum-constant arm can fall through to it
unchanged; the judgment is the one it always was.
-}
fieldReadAt : Ctx -> Exp -> String -> Result MidcError Type
fieldReadAt ctx p f =
    case structPointer ctx p of
        Err msg ->
            Err msg

        Ok ( sname, info ) ->
            case fieldTypeIn info.fields f of
                Just fty ->
                    Ok fty

                Nothing ->
                    Err
                        (reject ctx "J13" ("struct '" ++ sname ++ "' has no field '" ++ f ++ "'") |> withTitle "UNKNOWN FIELD"
                            |> withHint "spell a declared field"
                        )


{-| J13 — `p->f` / `p->f = e`: resolve the pointer expression to a struct
pointer and return `(struct name, its layout)`.  Anything else is a loud
reject (field access on a `*word`/`*val`/non-pointer).
-}
structPointer : Ctx -> Exp -> Result MidcError ( String, StructInfo )
structPointer ctx p =
    case checkExp ctx p of
        Err msg ->
            Err msg

        Ok (TPtr (PStruct sname)) ->
            structAt ctx sname ("*" ++ sname)

        Ok (TStruct sname) ->
            -- B2: a struct VALUE is memory too, and its VALUE is its
            -- address — so `s.f` resolves exactly as `p->f`/`p.f` does.
            -- This ONE arm is what makes the `.`-auto-deref rule (Terra's:
            -- `p.f` on a `*S` derefs once) cost no new judgment.
            structAt ctx sname sname

        Ok (TPtr pty) ->
            Err
                (reject ctx "J13"
                    ("field access needs a struct pointer or a struct value, got " ++ typeStr (TPtr pty))
                    |> withHint "dereference to the struct value first, or hold the struct as a `*S`"
                )

        Ok cls ->
            Err
                (reject ctx "J13"
                    ("field access needs a struct pointer or a struct value, got " ++ typeStr cls)
                    |> withHint "a scalar has no fields — spell the struct value or a `*S` pointer"
                )


structAt : Ctx -> String -> String -> Result MidcError ( String, StructInfo )
structAt ctx sname what =
    case Dict.get sname ctx.env.structs of
        Just info ->
            Ok ( sname, info )

        Nothing ->
            Err
                (reject ctx "J11" ("field access on '" ++ what ++ "' — no such struct is declared") |> withTitle "UNKNOWN STRUCT"
                    |> withHint "declare the struct above this statement"
                )


{-| (cffi U6) The table's field RECORD — offset, type AND declared width.  The
class rules that only need the type use `fieldTypeIn` below; the ones that must
know the width (`&place`) use this.
-}
fieldIn : List StructField -> String -> Maybe StructField
fieldIn fields name =
    case fields of
        [] ->
            Nothing

        f :: rest ->
            if f.name == name then
                Just f

            else
                fieldIn rest name


fieldTypeIn : List StructField -> String -> Maybe Type
fieldTypeIn fields name =
    case fields of
        [] ->
            Nothing

        f :: rest ->
            if f.name == name then
                Just f.ty

            else
                fieldTypeIn rest name


{-| J13 — the element class of a pointer's pointee, for `p[i]` /
`p[i] = e`: `*word` -> word (`wload` stride), `*val` -> val (`vecload`
stride), `*S` -> word (struct-scaled — the WORD at the element base,
`RawWordLoad { index = i * sizeofS , unit = UnitMachine}` per round-1 §3; v1 has no struct
values to yield).
-}
indexClass : Ctx -> PTy -> Result MidcError Type
indexClass ctx pty =
    case pty of
        PWord ->
            Ok TWord

        PVal ->
            Ok TVal

        PStruct sname ->
            case Dict.get sname ctx.env.structs of
                Just _ ->
                    Ok TWord

                Nothing ->
                    Err
                        (reject ctx "J11" ("index access on '*" ++ sname ++ "' — no such struct is declared") |> withTitle "UNKNOWN STRUCT"
                            |> withHint ("declare `struct " ++ sname ++ "` above this statement")
                    )


{-| J13 — the index of `p[i]` is a word offset (the `wload`/`vecload`
contract; the struct-scaled `*S` index is still a WORD element index, the
`sizeofS` multiply happens at lowering).
-}
wordIndex : Ctx -> Exp -> Result MidcError ()
wordIndex ctx i =
    case checkExp ctx i of
        Err msg ->
            Err msg

        Ok TWord ->
            Ok ()

        Ok cls ->
            Err
                (reject ctx "J13" ("index must be a word offset, got " ++ typeStr cls)
                    |> withHint "convert the index with `[word](..)` or `int`"
                )


checkTerm : Ctx -> Term -> Result MidcError Type
checkTerm ctx term =
    case term of
        TRet e ->
            -- J17 (mid-c correctness): a `return` whose value is DISCARDED —
            -- the loop stores the body's value into a scratch slot and takes
            -- the back edge, and Mid.Ir has no early-return node.  The
            -- `valuePos` conjunct is what makes the rule statement-position
            -- only: a return inside a VALUE block (`if` expression arms,
            -- `withroots`) inside a loop body is the block's value and lowers
            -- correctly (the binder consumes it).
            if ctx.loops > 0 && not ctx.valuePos then
                loopReturnErr ctx "return"

            else
                -- B4/J13: a pointer INTO THIS FRAME must not be returned.  Every
                -- struct/array local (and every struct parameter's entry copy) is
                -- now an `allocN` block the frame owns, so a returned `&place`
                -- would name dead storage the moment the defun returned — where
                -- the malloc block it replaced was merely leaked.
                case frameAddrOf ctx e of
                    Just why ->
                        Err
                            -- J13 RATIONALE: a struct/array local lives in an `allocN` block
                                -- the frame reclaims at exit, so the caller would hold a
                                -- DANGLING pointer — and the runtime is free to reuse
                                -- those bytes.
                                (reject ctx "J13" ("'return " ++ why ++ "' returns the ADDRESS of this frame's own storage") |> withTitle "DANGLING POINTER"
                                    |> withHint "return a heap block (`rawcall malloc(..)`), write the result through an OUT-PARAMETER, or return the value by copy"
                                )

                    Nothing ->
                        case checkExp ctx e of
                            Err msg ->
                                Err msg

                            Ok cls ->
                                if coerce ctx.ret cls then
                                    Ok ctx.ret

                                else
                                    Err
                                        (reject ctx "J6"
                                            ("return is "
                                                ++ typeStr cls
                                                ++ " but '-> "
                                                ++ typeStr ctx.ret
                                                ++ "' is declared"
                                            )
                                            |> withHint "return the declared class, or change the signature"
                                        )

        TRecur args ->
            -- J17: `recur` leaves the defun exactly as `return` does, so a
            -- `recur` whose value is discarded by a loop body's back edge is
            -- ignored the same way.
            if ctx.loops > 0 && not ctx.valuePos then
                loopReturnErr ctx "recur"

            else
                checkRecur ctx args

        TTailCall tc ->
            checkTailCall ctx tc.target tc.shape tc.args

        TBreak ->
            breakLike ctx "break"

        TContinue ->
            breakLike ctx "continue"

        TIf c t me ->
            case me of
                Just _ ->
                    checkIf ctx c t me

                Nothing ->
                    if diverges t then
                        checkIf ctx c t me

                    else
                        Err
                            -- J7: without an `else` the FALSE path is the
                            -- block's fall-through, so the then-branch must
                            -- diverge or that path leaves with no value.
                            (reject ctx "J7"
                                "a terminating 'if' without 'else' needs a diverging then-branch"
                                |> withHint "add the `else`, or make the then-branch `return`/`recur`"
                            )


{-| J17 — a `return`/`recur` whose VALUE IS DISCARDED inside a loop body.
Outside a loop the one-sided early return `if (c) { return a; } rest..` is
CORRECT: LowerToIr's `SIf` arm nests the continuation into the `If`'s else
branch (the L6 shape), so the `If` IS the block's value and the defun
returns `a` on the true path.  A loop body's value, by contrast, is
DISCARDED — `Lower.lowerLoop` lowers it into a scratch slot, stores nil
into the loop's dest and jumps back to the top.  The IR has no
early-return node (`Ir` has `If`/`Loop`/`Break`/`Continue`), so a `return`/
`recur` reached there would silently CONTINUE the loop instead of leaving
the defun: a wrong answer, not a slow one.

STATEMENT POSITION, not "anywhere in a loop".  A `return` is also the
spelling of a VALUE BLOCK's value: `EIfBlock`'s arms and `EWithRoots`'s
block lower to the `If` join / the block's value, which the BINDER
consumes (`LowerToIr`'s `EIfBlock` arm is position-free by construction),
so `val v = if (c) { return mknum(1); } else { return mknum(2); };` inside
a loop is correct code — refusing it was this rule's first, over-broad
form (review F1).  `Ctx.valuePos` is the discriminator: FALSE for a loop
body's own value and for an effect statement's expression (both
discarded), inherited by the value-transparent wrappers, TRUE at every
operand door.  So the guards fire on `loops > 0 && not valuePos`, which
keeps an effect-position `withroots [a] { ..; return a; }` STATEMENT in a
loop a true positive and a `while` nested inside a value block a reject
for its own body.

The call sites are the two guards in `checkTerm`; the message is built
here so `return` and `recur` cannot drift apart.  The runtime has ZERO
such sites (MEASURED), so refusing the shape moves no existing emit; the
hint is the surface idiom until a lowering unit gives loops a real early
exit.
-}
loopReturnErr : Ctx -> String -> Result MidcError Type
loopReturnErr ctx what =
    Err
        (reject ctx "J17"
            ("'" ++ what ++ "' inside a loop body — the loop DISCARDS the body's value and CONTINUES, so this '"
                ++ what
                ++ "' would be silently ignored (mid-c has no early return from a loop yet)"
            )
            |> withTitle "RETURN INSIDE A LOOP"
            |> withHint "set a flag and `break;`, then return the result AFTER the loop: on `-> val` a final `if (flag) { return a; } else { return b; }` (or `return flag == 1 ? a : b;`); on `-> word` assign the result to a `word` variable where the early `return` was and `return` that variable (a tail `if`/`?:` join lowers on the word ABI too, through the defun's reserved result slot, but the variable is one store fewer).  The same for `recur`"
        )


{-| J7's divergence predicate: a block DIVERGES iff control can never
fall past its end — decided by the block's TERMINATOR alone.  `return`
and `recur` diverge unconditionally; a terminating `if` diverges only
when BOTH of its branch blocks diverge (a missing else can fall
through).  Two stated non-facts, pinned in the header: statements never
contribute (dead code after a both-diverging mid-block `if` is not
chased), and a deeper one-sided divergent `if` does not make an
enclosing branch diverge — the branch can still fall through the inner
`if`'s false path.
-}
diverges : Block -> Bool
diverges b =
    case b.term.node of
        TRet _ ->
            True

        TRecur _ ->
            True

        -- U1: a tail call leaves the defun — control never falls past it — so
        -- it diverges exactly as `return` does, which is what lets the J7
        -- "a mid-block if needs one diverging branch" rule read an arm ending
        -- in `tailcall` as the dead end it is.
        TTailCall _ ->
            True

        -- B4: a loop LEAF ends the block — control leaves it for the loop's
        -- exit (`break`) or its next iteration (`continue`), never by falling
        -- past the block's end.  Without this arm a mid-block
        -- `if (c) { break; }` would be J7's "both branches fall through".
        TBreak ->
            True

        TContinue ->
            True

        TIf _ t me ->
            case me of
                Just e ->
                    diverges t && diverges e

                Nothing ->
                    False


divergesMaybe : Maybe Block -> Bool
divergesMaybe me =
    case me of
        Just e ->
            diverges e

        Nothing ->
            False


{-| B4 — `break`/`continue` are legal only INSIDE a loop.  The check is the
loop depth the statement walk threads (`Ctx.loops`), so a leaf in a loop's
condition, in a defun body with no loop, or in a `for` head is a loud reject
here rather than a backend error at emit time.
-}
breakLike : Ctx -> String -> Result MidcError Type
breakLike ctx what =
    if ctx.loops > 0 then
        Ok ctx.ret

    else
        Err
            -- J7: `break`/`continue` leave a loop, so one must enclose them.
            -- The NEAREST loop is the one they leave, so nesting needs no
            -- labels.
            (reject ctx "J7"
                ("'" ++ what ++ ";' outside any loop")
                |> withHint "move it inside the loop's body (the nearest loop is the one it leaves)"
            )


{-| U1 (handoff apply-chain) — J16, the `tailcall` TERMINATOR's judgments.

WHY THIS EXISTS AT ALL.  `Lower` learned to emit a real cross-defun tail call
(Q1b stage 1: `Il.TailCall`), but the DSL had NO spelling for one: `lowerTail`'s
`RawCall` arm handles only the SELF-tail, and everything else lowers to an
ordinary call plus `jmp @ret`.  The generic-apply chain needs the cross-defun
form (a relay that keeps its own frame per hop is a silent stack regression),
so the construct is built here — and used NOWHERE yet (zero runtime.mid uses,
corpus byte-identical).  Its value at this commit is this list of refusals.

THE RULES, each a loud named error and never a silent fallback:

  1. TAIL POSITION ONLY.  A tail call transfers control out of this defun; a
     `return` is legal anywhere, so the checker threads the one fact the
     grammar cannot: `Ctx.tailPos`.  TRUE for the body and inherited by an `if`
     arm that is itself in tail position; FALSE inside a loop body, a value
     block (`?:`, `withroots`) and a MID-BLOCK `if` arm — there the block's
     value is read by the continuation, and a `tailcall` has no value.
  2. SHAPE `val` ONLY (v1).  The shape is the CALLEE's return class.  A
     `ret`-class tail call is not expressible today: abi1's C4 check requires
     the callee's class to equal the caller's, and the caller here is a
     `:val`-returning body (`RtLeanRooted`/`RtLeanFree`, or a rawAbi key whose
     recorded class is `Agg "val"`).  The `ret` spelling is refused BY NAME so
     the reason is at the site, not in a backend err().
  3. THE CALLER must declare `-> val` — the same rule from the other side.  A
     `-> word` body lowers through `lowerTailWord`, which has no tcall seat at
     all.
  4. THE TARGET must RESOLVE (a `TailDefun` key is looked up in the program's
     surfaces ∪ externs, exactly like a `call`), must declare `-> val` (THE C4
     FACE — a word-result defun is refused by name), and must take WORD-CLASS
     parameters.
  5. THE ARGUMENTS must be WORD-CLASS.  A `val` argument cannot cross a tcall
     in v1: QBE's teardown frees the dynalloc/scratch region BEFORE the `jmp`,
     so a `val` living in an `alloc8`/scratch cell (or in a frame slot the
     terminator's own `frame-leave` has already released) is freed storage by
     the time the callee reads it — MEASURED in U0: the relay cannot be
     `return bounce(...)` or an inline `rt_call2r`, both of which segfault at
     n=1 needing the 80-byte descriptor.  Boxing into a 40-byte staged cell is
     therefore NOT a v1 fallback; it is refused.
  6. ARITY <= 5 raw words.  The ABI spends rdi on the hidden sret pointer and
     rax on a closure's env, leaving rsi/rdx/rcx/r8/r9 — five integer argument
     registers — and the saturated `rt_call2r` site passes exactly five
     (`fn, env, napp, args, rem`).  More is REFUSED, not packed.

Every limit is exercised by a TestMain row that FAILS if the refusal stops
refusing (`U1 T1..T8`).
-}
checkTailCall : Ctx -> TailTarget -> AggShape -> List Exp -> Result MidcError Type
checkTailCall ctx target shape args =
    if not ctx.tailPos then
        Err
            (reject ctx "J16" <|
                    "'tailcall' is a TERMINATOR and stands only in TAIL position — the body's own terminator, or an arm of an 'if' that is itself in tail position.  It produces NO value, so it cannot appear in a value block ('?:'/'withroots'), inside a loop body, or in a mid-block 'if' arm whose continuation would read a value it never produces"
            )

    else if shape /= AggVal then
        Err
            (reject ctx "J16" <|
                    "'tailcall ret ..' — v1 spells only `tailcall val ..`.  The shape is the CALLEE's return class and abi1's C4 check requires it to equal the caller's; a `:val`-returning body can only tail-call a `:val`-returning callee, and the `:ret` -> `:val` collapse that would let a `ret`-class body do this is a later unit's, not a spelling this one may accept"
            )

    else if ctx.ret /= TVal then
        Err
            (reject ctx "J16" <|
                    "a 'tailcall' needs a `-> val` defun and this one declares '-> "
                ++ typeStr ctx.ret
                ++ "' — a word-result body lowers through the raw-WORD tail path, which has no tail-call seat, and the callee would have to return the same word class to satisfy C4"
            )

    else if List.length args > tailCallWordBudget then
        Err
            (reject ctx "J16" <|
                    "'tailcall' takes at most "
                ++ ByteString.fromInt tailCallWordBudget
                ++ " raw word arguments and this one passes "
                ++ ByteString.fromInt (List.length args)
                ++ " — the ABI spends rdi on the hidden sret pointer and rax on a closure's env, leaving five integer argument registers.  More arguments are REFUSED, not packed into a staged block"
            )

    else
        case target of
            TailExtern sym ->
                if sym == "" then
                    Err (reject ctx "J16" ("'tailcall rawsym(\"..\") ' — the extern symbol is empty, so the emitted call would target `$` (a symbol the assembler cannot resolve)"))

                else
                    checkTailCallArgs ctx target args

            TailDefun key ->
                case resolveCall ctx.env key of
                    Nothing ->
                        Err
                            (reject ctx "J16" <|
                                "tailcall target '"
                                    ++ key
                                    ++ "' resolves to no surface defun and no extern seat (unseeded key) — a tail call is a real call edge, so its target must be one the program actually defines"
                            )

                    Just ( paramTys, retTy ) ->
                        if retTy /= TVal then
                            Err
                                (reject ctx "J16" <|
                                    "tailcall target '"
                                        ++ key
                                        ++ "' declares '-> "
                                        ++ typeStr retTy
                                        ++ "', and a 'tailcall val' requires a `:val`-returning callee — abi1's C4 check re-refuses a class mismatch, and the 80-byte `:ret` result could not be forwarded through this body's 40-byte `:val` return area anyway"
                                )

                        else if List.any (\t -> t /= TWord) paramTys then
                            Err
                                (reject ctx "J16" <|
                                    "tailcall target '"
                                        ++ key
                                        ++ "' takes a non-word parameter — a `val` argument cannot cross a tcall (the dynalloc/scratch region is freed before the `jmp`, and this terminator's own frame-leave has already released the frame slots), so v1 admits word-class parameters only"
                                )

                        else if List.length paramTys /= List.length args then
                            Err
                                (reject ctx "J16" <|
                                    "tailcall to '"
                                        ++ key
                                        ++ "' passes "
                                        ++ ByteString.fromInt (List.length args)
                                        ++ " argument(s) but it declares "
                                        ++ ByteString.fromInt (List.length paramTys)
                                        ++ " parameter(s)"
                                )

                        else
                            checkTailCallArgs ctx target args


{-| The ABI's five-register budget for a `tailcall` (rule 6 above).  Named
here rather than spelled at the comparison so the TestMain arity row and the
checker cannot drift apart.
-}
tailCallWordBudget : Int
tailCallWordBudget =
    5


{-| Rule 5: every argument is a `:word`.  The classes come from the ONE
expression checker, so a `val` argument (a binder, `mknil`, a `call`, a
`?:` join) is refused by the class it actually has rather than by a
hand-written shape list.
-}
checkTailCallArgs : Ctx -> TailTarget -> List Exp -> Result MidcError Type
checkTailCallArgs ctx target args =
    case
        checkArgs argOk
            ctx
            "J16"
            ("tailcall to " ++ tailTargetName target)
            (List.repeat (List.length args) TWord)
            args
    of
        Ok () ->
            -- the terminator's class: the defun's own (it produces no value
            -- of its own — every term's class is the declared result, which
            -- is how `TRet`/`TRecur`/`TIf` already read).
            Ok ctx.ret

        Err msg ->
            Err msg


tailTargetName : TailTarget -> String
tailTargetName target =
    case target of
        TailDefun key ->
            "'" ++ key ++ "'"

        TailExtern sym ->
            "rawsym(\"" ++ sym ++ "\")"


{-| B4b — the WRITE side of J13's provenance set, at a DECLARATION: insert
the name, and record the frame place whose address it holds when its
initialiser is one (`*S p = &s`, `*T q = p`, `word w = &a`, `Outer c = o`).
A name being re-declared is dropped first, so a shadowed name cannot inherit
the outer binder's provenance.
-}
bindProvenance : Ctx -> String -> Exp -> Type -> Ctx
bindProvenance ctx name e ty =
    let
        base =
            { ctx
                | scope = Dict.insert name ty ctx.scope
                , frameAddr = Dict.remove name ctx.frameAddr
            }
    in
    case frameValueAddr ctx e of
        Just why ->
            { base | frameAddr = Dict.insert name why base.frameAddr }

        Nothing ->
            base


{-| B4b — the WRITE side at an ASSIGNMENT: the old provenance is gone (the
binder now holds whatever was stored), and the new value's provenance, if any,
takes its place.
-}
rebindProvenance : Ctx -> String -> Exp -> Ctx
rebindProvenance ctx name e =
    let
        base =
            { ctx | frameAddr = Dict.remove name ctx.frameAddr }
    in
    case frameValueAddr ctx e of
        Just why ->
            { base | frameAddr = Dict.insert name why base.frameAddr }

        Nothing ->
            base


{-| B4b — is the store's base reached through a POINTER?  `structPointer`
resolves a field store's base either as a `*S` (some block this frame does not
own) or as a struct VALUE (this frame's block, so an address stored into it
dies with the frame).  The distinction is exactly `TPtr` vs `TStruct`; the
expression was already checked by `structPointer`, so this re-read cannot
change the outcome.
-}
structBaseIsPointer : Ctx -> Exp -> Bool
structBaseIsPointer ctx p =
    case checkExp ctx p of
        Ok (TPtr _) ->
            True

        _ ->
            False


{-| B4b/J13 — the shared reject for an address that outlives its frame.  ONE
message, so the three sites (`return`, a field store through a pointer, an
index store through a pointer) cannot drift apart.
-}
frameEscapeMsg : Ctx -> String -> String -> MidcError
frameEscapeMsg ctx site why =
    reject ctx "J13"
        (site
            ++ " — "
            ++ why
            ++ " is the ADDRESS of this frame's own storage, and it is being put somewhere that outlives the frame"
        ) |> withTitle "DANGLING POINTER"
        |> withHint "take the address of a HEAP block instead (`*T p = rawcall malloc(..)`), store into a SAME-FRAME aggregate (`s.f = &t`, `a[0] = &t`), or pass it as a CALL ARGUMENT while the owner is still live"


{-| B4b/J13 — THE ESCAPE RULE: does `e` hand back the ADDRESS of THIS
frame's storage?  Every struct/array local and every struct parameter's entry
copy is an `allocN` block the frame owns (B4b moved them off `malloc`), so an
address that outlives the frame is a DANGLING POINTER — where the `malloc`
block it replaced was merely leaked.  That inversion is why the storage swap
and this rule are one unit.

The shapes, as built:

  * `&s` / `&a` / `&s.f` / `&a[i]` — the address of a frame place (or one of
    its interior words);
  * a BINDER whose value is a frame address — `*S p = &s`, `word w = &a`,
    and transitively `*S q = p`.  The provenance set is `Ctx.frameAddr`, and
    a name is REMOVED from it by any assignment to that name (a `word`/`*T`
    binder may be reassigned — the auto-cell — so an alias cannot be assumed
    to survive a store);
  * a bare struct/array BINDER used as a VALUE — its value IS its address
    (decay), so `return a;` in a `-> *word` defun hands back the block.

WHERE IT IS ENFORCED: `return` (any frame address), a FIELD store through a
POINTER (`p->f = ...`), and an INDEX store through a POINTER (`p[i] = ...`) —
the three places an address can outlive the frame without a callee's help.

WHERE IT IS NOT, stated rather than implied (the checker cannot see these):

  * a CALLEE that retains the address it is handed (`f(&s)`, `f(a)`,
    `f(p)` where `p` aliases a frame block) — the call itself is legal and
    must stay so (it is the ordinary out-parameter idiom); RETENTION is a
    documented obligation, and the fixture `Wesc.mid`/`wescprobe.elm` makes
    its consequence visible (a read through a retained frame address after the
    owner returned answers 0 — the reusing frame's own memset — not the 7 that
    was written; MEASURED);
  * laundering through a builtin: `mknum(&s)` is a plain `val` to this walk,
    so `return mknum(&a)` and `rawcall free(mknum(&a))` are not caught;
  * a store into a SAME-FRAME aggregate (`s.f = &t`, `a[0] = &t` on a local
    `word[N]`): the block and the address die together, so it is sound and
    allowed — the rule rejects only a target reached through a POINTER, which
    may be heap or a caller's frame.

`Nothing` when the operand is none of these shapes (the overwhelming
majority).
-}
frameAddrOf : Ctx -> Exp -> Maybe String
frameAddrOf ctx e =
    case frameAddrScalar ctx e of
        Just why ->
            Just why

        Nothing ->
            -- an aggregate VALUE is its own address, EXCEPT when the declared
            -- return is that same aggregate: a struct/array return has its
            -- own reject with a better message (J6's class mismatch, or the
            -- array-return cut), and this rule must not shadow it.
            case e of
                EVar name ->
                    if aggregateBinder ctx name && not (aggregateTy ctx.ret) then
                        Just ("&" ++ name)

                    else
                        Nothing

                _ ->
                    Nothing


{-| The store-position form: no return-class exception, because a store has
no declared class to excuse it (`p[0] = a;` writes the block's address into
whatever `p` points at, which may be a heap block or another frame).
-}
frameValueAddr : Ctx -> Exp -> Maybe String
frameValueAddr ctx e =
    case frameAddrScalar ctx e of
        Just why ->
            Just why

        Nothing ->
            case e of
                EVar name ->
                    if aggregateBinder ctx name then
                        Just ("&" ++ name)

                    else
                        Nothing

                _ ->
                    Nothing


{-| `&framePlace` (or interior), or a binder the provenance set says holds a
frame address.  This is the half both positions share.
-}
frameAddrScalar : Ctx -> Exp -> Maybe String
frameAddrScalar ctx e =
    case e of
        EAddrOf inner ->
            if isFramePlace ctx inner then
                Just (addrOfText inner)

            else
                Nothing

        EVar name ->
            -- name the binder the address ARRIVED through, so a `return p`
            -- reject says which alias it followed
            case Dict.get name ctx.frameAddr of
                Just why ->
                    Just (why ++ " (via " ++ name ++ ")")

                Nothing ->
                    Nothing

        _ ->
            Nothing


aggregateBinder : Ctx -> String -> Bool
aggregateBinder ctx name =
    case Dict.get name ctx.scope of
        Just ty ->
            aggregateTy ty

        Nothing ->
            False


aggregateTy : Type -> Bool
aggregateTy ty =
    case ty of
        TStruct _ ->
            True

        TArray _ _ ->
            True

        _ ->
            False


isFramePlace : Ctx -> Exp -> Bool
isFramePlace ctx inner =
    case inner of
        EVar name ->
            aggregateBinder ctx name

        EField base _ ->
            -- `&s.f` — interior storage of a struct VALUE binder (a nested
            -- struct or an array field).  `&p->f` on a POINTER base is that
            -- block's interior, not this frame's.
            case base of
                EVar name ->
                    case Dict.get name ctx.scope of
                        Just (TStruct _) ->
                            True

                        _ ->
                            False

                EField _ _ ->
                    isFramePlace ctx base

                _ ->
                    False

        EIndex base _ ->
            -- B4b: `&a[i]` on a frame ARRAY is interior to this frame's block
            -- (the array's own value is its base, so the index only moves
            -- WITHIN it).  A pointer base moves outside — `&p[i]` is the
            -- pointee's interior, the same rule `&p->f` gets.
            case base of
                EVar name ->
                    case Dict.get name ctx.scope of
                        Just (TArray _ _) ->
                            True

                        _ ->
                            False

                _ ->
                    isFramePlace ctx base

        _ ->
            False


{-| B4b — the store SITE as the source spelled it, for the escape reject.
-}
fieldSiteText : Exp -> String -> String
fieldSiteText p f =
    exprText p ++ "->" ++ f


indexSiteText : Exp -> Exp -> String
indexSiteText p i =
    exprText p ++ "[" ++ exprText i ++ "]"


exprText : Exp -> String
exprText e =
    case e of
        EVar name ->
            name

        EField base f ->
            exprText base ++ "." ++ f

        EIndex base i ->
            exprText base ++ "[" ++ exprText i ++ "]"

        EInt n ->
            ByteString.fromInt n

        EAddrOf inner ->
            addrOfText inner

        _ ->
            "<expr>"


{-| The operand as the source spelled it, for the reject message.
-}
addrOfText : Exp -> String
addrOfText inner =
    case inner of
        EVar name ->
            "&" ++ name

        EField base f ->
            addrOfText base ++ "->" ++ f

        EIndex base i ->
            addrOfText base ++ "[..]"

        _ ->
            "&<place>"


{-| J4 — the loop's saturation contract.  `recur` lowers to
`App{fn=GRef own-key, force=False}`; the classifier grants the
edge-not-safepoint edge to a SATURATED self-app, so a recur with the
wrong arity would silently stop being a loop (a plain call + bounce).
The class check on each argument is the same contract as `call` (J2):
the callee's declared parameter classes.
-}
checkRecur : Ctx -> List Exp -> Result MidcError Type
checkRecur ctx args =
    if List.length args == List.length ctx.params then
        case
            checkArgs argOk
                ctx
                "J4"
                ("recur in '" ++ ctx.key ++ "'")
                (List.map .ty ctx.params)
                args
        of
            Ok () ->
                Ok ctx.ret

            Err msg ->
                Err msg

    else
        Err
            (reject ctx "J4"
                ("recur passes "
                    ++ ByteString.fromInt (List.length args)
                    ++ " argument(s) but '"
                    ++ ctx.key
                    ++ "' declares "
                    ++ ByteString.fromInt (List.length ctx.params)
                    ++ " parameter(s)"
                )
                |> withHint "pass exactly the parameters: a recur of the wrong arity is demoted to a plain call, so the loop stops being a loop"
            )


{-| The shared if walk (`SIf` statement and `TIf` term).  J1: the
condition is `:val` OR a word PRODUCER (`:word` — a bare word compare/
tagis/builtin/rawcall branches directly on the word, no `mkbool` needed;
the old boxed spelling stays legal and byte-identical).  A word LITERAL,
a bare word VARIABLE and a word-VALUED join are rejects — see
`checkCond`.
A `val` condition is B7's sliver plus, on the USER-MODULE path only
(`strictValCond`), BOOLCOND's known-bool rule — see `checkCond`'s `Ok TVal`
arm and `knownBool`.
The divergence rules around it are J7's — checked by the SIf arm of
`checkStmt` and the `TIf` arm of `checkTerm`, not here.
-}
checkIf : Ctx -> Exp -> Block -> Maybe Block -> Result MidcError Type
checkIf ctx c t me =
    case checkCond ctx "if" c of
        Err msg ->
            Err msg

        Ok _ ->
            case checkBlock ctx t of
                Err msg ->
                    Err msg

                Ok tCls ->
                    case me of
                        Just e ->
                            case checkBlock ctx e of
                                Err msg ->
                                    Err msg

                                Ok _ ->
                                    Ok tCls

                        Nothing ->
                            Ok tCls


{-| The ONE condition judgment, for every door: `if` (statement and term), the
`?:` and the block-if (`"if"`), `while`, `do-while`, `for`.  `door` is the
keyword the rejects NAME, so a loop head does not report itself as an `'if'`
(review finding 3c) — pass the construct, never a generic word.
-}
checkCond : Ctx -> String -> Exp -> Result MidcError Type
checkCond ctx door c =
    case checkExp ctx c of
        Err msg ->
            Err msg

        Ok TVal ->
            -- B7 (plan Q11, Ast's `val` bridge rules): a `val` condition is
            -- legal ONLY as a BOXED BOOL — the existing val-cond path, which
            -- the runtime depends on (twenty-odd `if (isDup)`/`if (lessB)`
            -- sites over `val` binders and calls).  What is ENFORCED here is
            -- the sliver the checker can PROVE: the fixed-tag `mk*`
            -- builders and a string literal never hold a boolean, and the
            -- value test (`jmpf`) is FALSE only for a boolean with payload 0
            -- while every other tag FALLS THROUGH as true — so such a
            -- condition is always taken (`mknum(0)` included), a silent
            -- wrong branch rather than a test.
            case unboxedValCond c of
                Just what ->
                    Err
                        -- J1/B7: the value test (`jmpf`) is FALSE only for a
                        -- boolean with payload 0 and TRUE for every other tag,
                        -- so one of these conditions is ALWAYS taken — a
                        -- silent wrong branch, not a test.  `unboxedValCond`
                        -- is the provable sliver (the fixed-tag `mk*`
                        -- builders, a string literal).
                        (reject ctx "J1"
                            ("'"
                                ++ door
                                ++ "' condition is "
                                ++ what
                                ++ ", which is not a BOXED BOOL"
                            )
                            |> withHint "write `if (mkbool(a == b))`, `if (x && y)`, or branch on a `val` binder that holds a bool"
                        )

                Nothing ->
                    if ctx.strictValCond && not (knownBool ctx c) then
                        Err
                            -- BOOLCOND (D-a): a `val` condition whose origin the
                            -- checker cannot establish is ARM-DEPENDENT — the
                            -- word arm tests `tag == tagTrue` (a non-boolean is
                            -- falsy) and the val arm jumps on `isBool &&
                            -- payload == 0` (truthy) — so it is a silent wrong
                            -- branch, not a test.  USER-MODULE path only
                            -- (`strictValCond`): the runtime's own 21 sites.
                            (reject ctx "J1"
                                ("'"
                                    ++ door
                                    ++ "' condition is "
                                    ++ valCondWhat ctx c
                                    ++ ", which the checker cannot establish as a BOOLEAN"
                                )
                                |> withTitle "BAD CONDITION"
                                |> withHint "bind it from `mkbool(..)` and never reassign it, declare the binder (or the parameter) `bool`, or write the compare inline"
                            )

                    else
                        Ok TVal

        Ok TBool ->
            -- B1: a BOOL condition is branchable — a bool expression IS a
            -- raw 0/1 TEMP (the header's closure), so `jnz` on it is right
            -- and NO representation is left to the lowering.  That is
            -- exactly what a bare `word` VARIABLE cannot promise (below),
            -- which is the P1c seam this closes.
            --
            -- ONE form is refused: a CONSTANT (`if (true)`) — a constant
            -- branch is not a test, the same rule `if (1)` has had since
            -- P1c.
            if isConstExp c then
                Err
                    (reject ctx "J1"
                        "'if' condition is a CONSTANT bool" |> withTitle "BAD CONDITION"
                        |> withHint "a constant branch is not a test — write the compare inline"
                    )

            else if ctx.strictValCond && demotedCondVar ctx c then
                Err
                    -- BOOLCOND (FIX ROUND 2, delta review blocker 2's arm/loop
                    -- twins B2b/B2c).  A `bool`-typed name is branchable, but
                    -- only while its class is unambiguous: the LOWERING's binder
                    -- table is keyed by NAME and threads one state through an
                    -- `if` statement's arms, so a declaration inside a DIVERGING
                    -- arm reaches the continuation and changes how every later
                    -- read of the name is lowered.  MEASURED: `bool t = c == 1;
                    -- if (c == 0) { val t = mknum(5); return 0; } if (t) { .. }`
                    -- lowers the second test as a TAG test and prints 22 on the
                    -- word arm and 11 on the val arm.  The name-keyed set
                    -- already demotes such a name (`demotedBools`); this arm is
                    -- where a `bool`-typed read consults it.
                    (reject ctx "J1"
                        ("'"
                            ++ door
                            ++ "' condition is "
                            ++ valCondWhat ctx c
                            ++ ", so the lowering cannot keep its class fixed"
                        )
                        |> withTitle "BAD CONDITION"
                        |> withHint "rename one of the two declarations — the lowering's binder table is keyed by NAME, so a re-declaration with another class changes every later read of it"
                    )

            else
                Ok TBool

        Ok TWord ->
            -- A WORD condition is legal only as a BARE word PRODUCER (a
            -- compare/tagis/word-builtin/rawcall — the forms the lowering
            -- computes into a raw TEMP and jumps on directly).  Four word
            -- shapes must NOT be admitted, each for a MEASURED reason (the
            -- P1c review):
            --   * a word-VALUED join — `(a == b) ? 1 : 0`, an `EIf`/
            --     `EIfBlock` whose branches agree on `:word` — has no bare
            --     test: its value needs a slot, and admitting it would box
            --     the 0/1 as a NUMBER that jmpf silently misreads (always
            --     truthy: tag 0 /= tagBoolean);
            --   * a word VARIABLE — same silent misread: a binder whose
            --     initializer is not a raw-word producer (a literal, or a
            --     word-valued join) is slot-boxed as a number and the
            --     checker cannot see the lowering's representation.  (A
            --     raw-word binder `word i = wload(..); if (i)` WOULD lower
            --     correctly — rejecting it is a deliberate over-strictness
            --     until the checker tracks raw binders; write the compare
            --     inline, which is the form the feature exists for.  A
            --     `bool` binder IS branchable because its representation is
            --     the CLASS's — see the TBool arm above.)
            --   * a word LITERAL — `if (1)`.  CORRECTION (B1, MEASURED on
            --     this tree's `vendor/qbe/qbe`): that binary ACCEPTS `jnz 1`
            --     and folds it (`movl $1, %eax; ret`), so the reason is NOT
            --     an assembler refusal — it is that a constant branch is not
            --     a test, and a constant condition in a source language hides
            --     the compare the reader meant to write.  The rule is
            --     unchanged; only the stated reason is now the measured one.
            -- B1 extends the LITERAL rule (not the vocabulary): `sizeof(S)`
            -- and a cast of a constant are constants too, and would emit
            -- exactly the same constant condition.
            case c of
                EIf _ _ _ ->
                    Err
                        (reject ctx "J1"
                            "'if' condition is a word-valued '?:' join" |> withTitle "BAD CONDITION"
                            |> withHint "box it with `mkbool(..)`, or restructure so the condition is the compare itself"
                        )

                EIfBlock _ _ _ ->
                    Err
                        (reject ctx "J1"
                            "'if' condition is a word-valued 'if' join" |> withTitle "BAD CONDITION"
                            |> withHint "box it with `mkbool(..)`, or restructure so the condition is the compare itself"
                        )

                EVar _ ->
                    Err
                        -- J1: a word-VALUED join or a word VARIABLE has no
                        -- bare test — admitting one would box the 0/1 as a
                        -- NUMBER that `jmpf` silently misreads (tag 0 /=
                        -- tagBoolean, so always truthy).  A binder whose
                        -- initialiser is not a raw-word producer is slot-boxed
                        -- as a number, and the checker cannot see the
                        -- lowering's representation — a `bool` binder IS
                        -- branchable because its representation is the
                        -- CLASS's (see the TBool arm).
                        (reject ctx "J1"
                            "'if' condition is a bare word variable" |> withTitle "BAD CONDITION"
                            |> withHint "only a word PRODUCER (a compare, tagis, a word builtin/rawcall) jumps directly — write the compare inline, or bind it `bool` and branch on that"
                        )

                _ ->
                    if isConstExp c then
                        Err
                            (reject ctx "J1"
                                "'if' condition is a CONSTANT word" |> withTitle "BAD CONDITION"
                                |> withHint "a constant branch is not a test — write the compare inline"
                            )

                    else
                        Ok TWord

        Ok cls ->
            Err
                -- The rule and the hint are CLASS-NEUTRAL on purpose: this arm
                -- receives every class that is neither `val`, `bool` nor
                -- `word` — float, pointer, struct, array — and the hint used
                -- to name only the float remedy, which is no remedy for the
                -- other three.  The general rule is that a branch needs a
                -- TEST, and the classes above have no bare test.
                (reject ctx "J1"
                    ("'if' condition must be val or word, got " ++ typeStr cls)
                    |> withHint "only a `val`, a `bool`, or a word PRODUCER can branch — write the compare (`mkbool(a < b)`); a float must also be boxed (`mkflt`)"
                )


{-| B1 — does this expression FOLD TO A CONSTANT, i.e. would it lower to a
bare `Lit`?  Only the forms whose lowering is exactly one `Lit`: an int, a
float, a string, a bool literal, a `sizeof`, and a cast of one of those
through a row that emits no node (`[word]`/`[int]`/`[bool]`/`[*T]`).  Used
ONLY by `checkCond`'s constant-branch rejects, which is why it can be this
narrow: a form it misses is a form whose cond the lowering computes into a
temp (the thing such a cond is supposed to be).
-}
isConstExp : Exp -> Bool
isConstExp c =
    case c of
        EInt _ ->
            True

        EFlt _ ->
            True

        EStr _ ->
            True

        EBool _ ->
            True

        ESizeof _ ->
            True

        ECast target inner ->
            (target == TWord || target == TBool || isPtr target) && isConstExp inner

        _ ->
            False


{-| B7 — the `val` conditions the checker can PROVE are not boxed bools: the
fixed-tag `mk*` builders (nil / number / string / vector / float — none of
them can carry the boolean tag) and a string literal.  `mkval(tag, ..)` is
deliberately ABSENT and that is a stated boundary, not an oversight: its tag
is an arbitrary expression, so deciding it would mean reading tag constants
this module does not own (plan Q11's documented edge).  A `val` binder or a
`call` is absent for the same reason from the other side — it MAY hold
`mkbool(..)`, and `runtime.mid`'s own `if (isDup)` sites are exactly that.
-}
unboxedValCond : Exp -> Maybe String
unboxedValCond c =
    case c of
        EBuiltin MkNil _ ->
            Just "mknil"

        EBuiltin MkNum _ ->
            Just "a mknum(..) value"

        EBuiltin MkStr _ ->
            Just "a mkstr(..) value"

        EBuiltin MkVec _ ->
            Just "a mkvec(..) value"

        EBuiltin MkFlt _ ->
            Just "a mkflt(..) value"

        EStr _ ->
            Just "a string literal"

        _ ->
            Nothing


{-| BOOLCOND — the USER-MODULE path's KNOWN-BOOL rule (plan `handoff-midc-
boolcond-plan` D-a).  A `val` condition is legal there only when its origin is
a STATIC fact this checker can establish, because the two arms disagree about
everything else (see `checkCond`'s reject).  Four admitted origins:

  * `mkbool(..)` — the boolean builder itself;
  * a VALUE-TRANSPARENT JOIN (`EIf`'s branches, an `EIfBlock`'s branch blocks,
    an `EWithRoots` block) whose every branch value is known;
  * `a && b` / `a || b` whose BOTH operands are known (the value is the
    right operand's or a boolean literal, and the left operand's own test
    must not be arm-dependent either);
  * a KNOWN-BOOL NAME — a `val` binder in the defun's known set
    (`valBoolSet`), a `bool` binder, or a `bool` PARAMETER — plus the bool
    SHAPES the lowering BOXES at a `:val` slot (`isBoolExp` ->
    `boolToVal`/`lowerCast`): the `true`/`false` literal, `[val](b)` and
    `[bool](w)`.

Everything else answers False — a `call`/`rawcall`/bare-call result, `payload`,
any other builtin, a `val` PARAMETER, `mkval(..)` (its tag is an arbitrary
expression).  DENY BY DEFAULT is the point: `knownBool` is the rule's only
oracle, so a constructor nobody thought about is refused rather than admitted.

The join arms read the branch VALUE, not the condition — a join's own condition
is a separate judgment `checkCond` makes when it walks that expression.
-}
knownBool : Ctx -> Exp -> Bool
knownBool ctx e =
    knownBoolWith ctx.knownBools e


knownBoolWith : Dict String () -> Exp -> Bool
knownBoolWith set e =
    case e of
        EBuiltin MkBool _ ->
            True

        EBool _ ->
            -- (FIX ROUND, review finding 3) a bool LITERAL at a `:val` slot is
            -- BOXED by the lowering: `isBoolExp` is True for it, so `boolToVal`
            -- wraps it (LowerToIr.elm:820 for an `SBind TVal`, :1931 for a
            -- `?:` arm, :1418 for a `return`), and the value is a real boolean.
            True

        ECast TVal _ ->
            -- `[val](b)` IS the box (`lowerCast`'s TVal arm is `boolToVal`) and
            -- the cast matrix admits only a BOOL source — the same value
            -- `mkbool(..)` builds.
            True

        ECast TBool _ ->
            -- `[bool](w)` is `RawCmp WCne w 0` — a raw 0/1, which the same
            -- `isBoolExp` boxes at a `:val` slot.
            True

        EVar x ->
            Dict.member x set

        EIf _ thn els ->
            knownBoolWith set thn && knownBoolWith set els

        EShortAnd a b ->
            -- `a && b` evaluates `a` into a slot, jumps on its truthiness, and
            -- its VALUE is either the literal `false` or `b`'s value
            -- (Lower.elm's `lowerShortAnd`: `lowerVal block.right dest` on the
            -- true edge).  So the result is a boolean iff `b` is one — AND `a`'s
            -- own test is arm-dependent unless `a` is one too, which is the
            -- whole reason this rule exists.  Both, or neither.
            knownBoolWith set a && knownBoolWith set b

        EShortOr a b ->
            -- The mirror: the value is the literal `true` or `b`'s value
            -- (`lowerShortOr`), and the left test must not be arm-dependent.
            knownBoolWith set a && knownBoolWith set b

        EIfBlock _ thn els ->
            knownBoolBlockWith set thn && knownBoolBlockWith set els

        EWithRoots _ block ->
            knownBoolBlockWith set block

        _ ->
            False


{-| A value block's value is its TERMINATOR's — a `return` of a known bool, or an
`if` whose both arms are (a one-sided term `if` falls through, so it is not a
value here — deny) — AND the value paths of every mid-block `if` STATEMENT in
the block: BOTH arms, each judged by its own terminator spine (`armValueKnown`),
not only the arms that diverge.
-}
knownBoolBlockWith : Dict String () -> Block -> Bool
knownBoolBlockWith set b =
    knownBoolTermWith set b.term.node
        && List.all (\s -> knownBoolStmtWith set s.node) b.stmts


knownBoolTermWith : Dict String () -> Term -> Bool
knownBoolTermWith set term =
    case term of
        TRet e ->
            knownBoolWith set e

        TIf _ thn (Just els) ->
            knownBoolBlockWith set thn && knownBoolBlockWith set els

        _ ->
            False


{-| (BOOLCOND FIX ROUND, review finding 1 — the BLOCKER; ROUND 2 reworded it) a
mid-block `if` STATEMENT is a VALUE PATH out of the block: L6 else-nesting lowers
a DIVERGING arm with the enclosing continuation and makes that arm's value the
`if`'s value (`LowerToIr.elm:895-925`, `mkIf c t1 e1`), and when BOTH arms
diverge the taken arm's value is the block's.  A falling arm hands the
CONTINUATION out instead — but only at its FALL-THROUGH points, so its own
terminator spine and statements are value paths too (`armValueKnown`, which is
why the first fix round's `diverges`-only reading was unsound).  Any statement
that is not an `SIf` contributes no value path.

MEASURED before this arm existed: `val b = if (c == 1) { if (c == 2) {
return mknum(5); } return mkbool(0); } else { return mkbool(0); }; if (b)`
printed 22 on the word arm and 11 on the val arm — the terminator alone said
"known bool" while the statement's arm handed out a number.
-}
knownBoolStmtWith : Dict String () -> Stmt -> Bool
knownBoolStmtWith set stmt =
    case stmt of
        SIf _ thn me ->
            armValueKnown set thn
                && (case me of
                        Nothing ->
                            True

                        Just e ->
                            armValueKnown set e
                   )

        _ ->
            True


{-| (BOOLCOND FIX ROUND 2, delta review BLOCKER 1) An arm's VALUE PATHS, given
that the block's CONTINUATION is itself a known bool (that half is the enclosing
block's own terminator, judged separately).

The first fix round asked `diverges arm` and skipped a falling arm.  That is
wrong because every block ENDS IN A TERMINATOR: a falling arm's terminator is a
one-sided (or two-armed, one side falling) `TIf`, and `lowerBranchTerm` threads
the continuation only at the FALL-THROUGH points — so a DIVERGING sub-arm of
that terminator hands its own value out as the value of the `if` that owns it,
and from there out of the block.  MEASURED (review, probes A6/A7/A8/A13): an arm
falling into `if (c == 1) { return mknum(5); }` printed 2222 on the word arm and
2211 on the val arm.

So an arm is judged by its whole TERMINATOR SPINE: its statements (a nested
statement `if`'s arms, recursively) and, recursively, every sub-arm of its own
terminator.  `TRet` IS the value; a falling sub-arm hands the continuation out
(known by assumption) but its own statements and sub-arms are still walked; any
other terminator (`recur`, `tailcall`, `break`, `continue`) hands out no boolean
value, so it stays denied (deny by default).
-}
armValueKnown : Dict String () -> Block -> Bool
armValueKnown set arm =
    List.all (\s -> knownBoolStmtWith set s.node) arm.stmts
        && armTermKnown set arm.term.node


armTermKnown : Dict String () -> Term -> Bool
armTermKnown set term =
    case term of
        TRet e ->
            knownBoolWith set e

        TIf _ thn me ->
            armValueKnown set thn
                && (case me of
                        Nothing ->
                            True

                        Just els ->
                            armValueKnown set els
                   )

        _ ->
            False


{-| BOOLCOND — THE PER-DEFUN KNOWN SET: every NAME whose every DECLARATION in
the defun is a known bool, as a GREATEST fixed point (start from every declared
name, drop the ones whose initialisers are not known under the set being
computed, repeat until it stops shrinking).  A `bool` binder is a raw 0/1 temp
by `bindBool`'s judgment, so its declaration is known whatever its initialiser;
a `val` binder's is known iff its initialiser is (`knownBoolWith`).

WHY A FIXED POINT AND NOT A SINGLE PASS.  The set must not depend on the order
the walk happens to visit declarations in: `val b = mkbool(..); val d = b;` is
known either way, and `val d = b; val b = mknum(1);` (a shadowing re-declaration
LATER in the defun) must demote `b` even though the earlier `if (b)` was walked
first.  A greatest fixed point is the conservative reading of "every assignment
is known": dropping a name can only make another name's initialiser less known,
so the iteration is monotone and terminates in at most one pass per name.

`val` REASSIGNMENT does not exist (`checkVarStore`'s `TVal` arm is a J1 reject),
so the "every assignment" half of D-a collapses to "every DECLARATION", and the
only way one name holds two initialisers is a shadowing re-declaration — which
is exactly the case the name-keyed set demotes.

`demoted` is the OTHER half of the same walk: a name with at least one known
declaration AND at least one that is not.  It changes no judgment — it exists so
`valCondWhat` can tell the user that a re-declaration of the name, not the
declaration they are looking at, is what made it unknown (review finding 3b).

THE COLLECTOR WALKS STATEMENT BLOCKS ONLY.  A block inside an EXPRESSION
(`EIfBlock`'s arms, `EWithRoots`' block) is checked against the enclosing `Ctx`
and its binders never enter the defun's `scope` (a `checkExp` returns a Type,
not a `Ctx`), so a declaration in one cannot be the binder a condition outside
it reads; collecting it would merge two scopes and demote a name the user never
shadowed.  Mid has no closure form, so there is no third scope to merge either.
-}
valBoolSet : List Param -> Block -> { known : Dict String (), demoted : Dict String () }
valBoolSet params body =
    let
        decls =
            boolDeclsInBlock body

        -- (FIX ROUND 2, delta review blocker 2) A PARAMETER is one more
        -- DECLARATION of its name, so it belongs in the SEED, before the
        -- iteration: a `val` parameter is unknown by construction and REMOVES
        -- the name from the greatest set (the step below only ever removes, so
        -- taking it out of the seed is permanent), and a `bool` parameter is a
        -- raw 0/1 temp that JOINS it.  Folding the parameters in after the
        -- fixed point, as the first fix round did, ran the body's `val x =
        -- mknum(c)` against a set that had no `x` yet and then re-inserted the
        -- name from the parameter (B2) — and the same ordering made `val b = a`
        -- over a `bool` parameter unprovable (C15).
        seed =
            List.foldl seedParam
                (List.foldl (\( name, _ ) acc -> Dict.insert name () acc) Dict.empty decls)
                params

        step set =
            List.foldl
                (\( name, init ) acc ->
                    case init of
                        Nothing ->
                            -- a `bool` binder: a raw 0/1 temp, never demoted by
                            -- its own initialiser.
                            acc

                        Just e ->
                            if knownBoolWith set e then
                                acc

                            else
                                Dict.remove name acc
                )
                set
                decls

        fix set =
            let
                next =
                    step set
            in
            if Dict.size next == Dict.size set then
                set

            else
                fix next

        known =
            fix seed

        demoted =
            List.foldl
                (\( name, init ) acc ->
                    if Dict.member name known then
                        acc

                    else
                        case init of
                            Nothing ->
                                Dict.insert name () acc

                            Just e ->
                                if knownBoolWith known e then
                                    Dict.insert name () acc

                                else
                                    acc
                )
                Dict.empty
                decls
                |> \acc ->
                    -- a PARAMETER that did not survive is a declaration the
                    -- re-declaration demoted, so the message can say so (B2's
                    -- `bool x` parameter is unknown only because of the
                    -- `val x = mknum(c)`).
                    List.foldl
                        (\p a ->
                            if (p.ty == TBool || p.ty == TVal) && not (Dict.member p.name known) then
                                Dict.insert p.name () a

                            else
                                a
                        )
                        acc
                        params
    in
    { known = known, demoted = demoted }


seedParam : Param -> Dict String () -> Dict String ()
seedParam p acc =
    if p.ty == TBool then
        Dict.insert p.name () acc

    else if p.ty == TVal then
        Dict.remove p.name acc

    else
        acc


{-| Every declaration that can make a NAME a known bool, in walk order: a `val`
binder carries its initialiser (`Just e` — known iff that expression is), a
`bool` binder carries `Nothing` (always a known bool).  Any other declaration of
the same name (`word`, a pointer, a struct) is NOT collected: it cannot promote
a name, and a name with no known declaration simply stays out of the set (deny
by default).
-}
boolDeclsInBlock : Block -> List ( String, Maybe Exp )
boolDeclsInBlock b =
    List.concatMap (\s -> boolDeclsInStmt s.node) b.stmts


boolDeclsInStmt : Stmt -> List ( String, Maybe Exp )
boolDeclsInStmt stmt =
    case stmt of
        SBind TVal name e ->
            [ ( name, Just e ) ]

        SBind TBool name _ ->
            [ ( name, Nothing ) ]

        SIf _ thn els ->
            boolDeclsInBlock thn ++ Maybe.withDefault [] (Maybe.map boolDeclsInBlock els)

        SWhile _ b ->
            boolDeclsInBlock b

        SDoWhile b _ ->
            boolDeclsInBlock b

        SFor rec ->
            Maybe.withDefault [] (Maybe.map (\s -> boolDeclsInStmt s.node) rec.init)
                ++ boolDeclsInBlock rec.body
                ++ Maybe.withDefault [] (Maybe.map (\s -> boolDeclsInStmt s.node) rec.step)

        _ ->
            []


{-| (FIX ROUND 2) the ONE shape the `TBool` arm has to consult the known set
for: a bare NAME whose every declaration is not a known bool.  Only the name
matters — a compound bool expression (`a && b`, a compare) has no binder table
entry of its own.
-}
demotedCondVar : Ctx -> Exp -> Bool
demotedCondVar ctx c =
    case c of
        EVar x ->
            Dict.member x ctx.demotedBools

        _ ->
            False


{-| What the reject CALLS the condition: the binder (or parameter) by name when
there is one, so the reader is pointed at the declaration to fix, and the form
otherwise.  A DEMOTED name (`demotedBools`) says what made it unknown — a
re-declaration of it elsewhere in the defun — because the declaration the user
is looking at may well be an `mkbool(..)` (review finding 3b: P19's outer
`val x = mkbool(..)` is refused because an INNER block re-declares `x`).
-}
valCondWhat : Ctx -> Exp -> String
valCondWhat ctx c =
    case c of
        EVar x ->
            if List.any (\p -> p.name == x && p.ty == TVal) ctx.params then
                "the `val` PARAMETER '" ++ x ++ "'"

            else if Dict.member x ctx.demotedBools then
                (if List.any (\p -> p.name == x && p.ty == TBool) ctx.params then
                    "the `bool` PARAMETER '"

                 else
                    "the `val` binder '"
                )
                    ++ x
                    ++ "' (a re-declaration of '"
                    ++ x
                    ++ "' elsewhere in this defun is not a known bool)"

            else
                "the `val` binder '" ++ x ++ "'"

        ECall key _ ->
            "the result of `call " ++ key ++ "`"

        ERawCall sym _ ->
            "the result of `rawcall " ++ sym ++ "`"

        EBareCall sym _ ->
            "the result of the bare call `" ++ sym ++ "`"

        EAggCall _ _ _ ->
            "an `aggcall` result"

        _ ->
            "a `val` expression"



-- ============================ J1/J2/J3: expressions ============================


{-| The expression walk: every case returns the expression's FIXED class.
Nothing is inferred — an `EVar` IS its declared class, a literal its
family's, a form its table row's.  The forms whose class is COMPUTED are
`EIf` and `EIfBlock` (T23): their branches must agree (checked right
here) and the agreed class is the form's.

This is the OPERAND door: an operand's value is USED by its operator, so
the J17 `valuePos` mark stops here.  The two callers that reach a block
whose value is NOT used — an effect statement (`SEffect`, which discards
its expression) — come in through `checkExpAt` instead, and the
value-transparent forms (`EIfBlock`'s arms, `EWithRoots`'s block, `?:`'s
branches) pass the incoming mark down rather than resetting it.
-}
checkExp : Ctx -> Exp -> Result MidcError Type
checkExp ctx e =
    checkExpAt { ctx | valuePos = True } e


checkExpAt : Ctx -> Exp -> Result MidcError Type
checkExpAt ctx e =
    case e of
        EInt _ ->
            Ok TWord

        EFlt _ ->
            Ok TFloat

        EStr _ ->
            Ok TVal

        EBool _ ->
            Ok TBool

        ESizeof target ->
            case sizeofWords ctx target of
                Err msg ->
                    Err msg

                Ok _ ->
                    Ok TWord

        ECast ty inner ->
            castClass ctx ty inner

        EVar name ->
            case Dict.get name ctx.scope of
                Just ty ->
                    Ok ty

                Nothing ->
                    Err
                        (reject ctx "J5"
                            ("unbound name '" ++ name ++ "'")
                            |> withHint "declare the binder above this use (scope is strict order), or check the spelling"
                        )

        EAddrOf inner ->
            checkAddrOf ctx inner

        EWordBin op a b ->
            checkWordBin ctx op a b

        EWordCmp op a b ->
            checkWordCmp ctx op a b

        EFltBin op a b ->
            -- midc-converge S5's counterpart: a `word` operand at a float
            -- operator names the WORD spelling, so a C-prior who wrote
            -- `itof(x) f+ y` on integers is told what to write instead.
            case checkSig ctx ("operator '" ++ fltBinName op ++ "'") fltBinSig [ a, b ] of
                Err msg ->
                    Err
                        (if isWordClassOperand ctx a || isWordClassOperand ctx b then
                            { msg
                                | hint =
                                    Just
                                        ("these operands are `word` — mid-c spells word arithmetic `"
                                            ++ wordSpellingOf (fltBinName op)
                                            ++ "` (no overloading: the class is visible at the site)"
                                        )
                            }

                         else
                            msg
                        )

                Ok cls ->
                    Ok cls

        EFltCmp op a b ->
            -- midc-converge S5's counterpart for COMPARES: a `word` operand
            -- at a float compare names the WORD spelling, the mirror of the
            -- EFltBin arm above.
            case checkSig ctx ("operator '" ++ fltCmpName op ++ "'") fltCmpSig [ a, b ] of
                Err msg ->
                    Err
                        (if isWordClassOperand ctx a || isWordClassOperand ctx b then
                            { msg
                                | hint =
                                    Just
                                        ("these operands are `word` — mid-c spells word compares `"
                                            ++ wordSpellingOf (fltCmpName op)
                                            ++ "` (no overloading: the class is visible at the site)"
                                        )
                            }

                         else
                            msg
                        )

                Ok cls ->
                    Ok cls

        EShortAnd a b ->
            checkSig ctx "operator '&&'" shortSigOf [ a, b ]

        EShortOr a b ->
            checkSig ctx "operator '||'" shortSigOf [ a, b ]

        EIf c thn els ->
            -- `?:` is VALUE-TRANSPARENT: the form's value IS the chosen
            -- branch's, so the J17 `valuePos` mark passes down unchanged.
            case checkCond ctx "?:" c of
                Err msg ->
                    Err msg

                Ok _ ->
                    case checkExpAt ctx thn of
                        Err msg ->
                            Err msg

                        Ok thnCls ->
                            case checkExpAt ctx els of
                                Err msg ->
                                    Err msg

                                Ok elsCls ->
                                    joinClass ctx "?:" thnCls elsCls

        EIfBlock c thn els ->
            -- T23: the block-branch if EXPRESSION.  Same cond judgment as
            -- every if (`checkCond`); each BRANCH's class is its block's
            -- VALUE class (`checkBlock` — the block's terminator's class),
            -- the two must AGREE, and the agreed class is the form's, so
            -- it composes in a word or val slot.  Each block is checked
            -- against the ENCLOSING ctx — a branch's binders end at its
            -- own `}` and cannot leak into the other branch or the
            -- continuation.  (MEASURED note: every TERM's class is the
            -- defun's `-> ty` — J6 pins each `return`, TRecur returns
            -- ctx.ret, TIf recurses on blocks — so through the existing
            -- term grammar the two branch classes always agree once both
            -- blocks check; the agreement arm states the judgment the
            -- form's contract needs and stays correct if the term grammar
            -- ever gains a value-introducing term.)
            case checkCond ctx "if" c of
                Err msg ->
                    Err msg

                Ok _ ->
                    -- U1: a VALUE block is not tail position — its terminator's
                    -- value is the form's value, so a `tailcall` (which has
                    -- none) is refused here by Check.checkTailCall's J16.
                    case checkBlock { ctx | tailPos = False } thn of
                        Err msg ->
                            Err msg

                        Ok thnCls ->
                            case checkBlock { ctx | tailPos = False } els of
                                Err msg ->
                                    Err msg

                                Ok elsCls ->
                                    joinClass ctx "block-if" thnCls elsCls

        ECall key args ->
            checkCall ctx key args

        ERawCall sym args ->
            checkRawCall ctx sym args

        EBareCall sym args ->
            -- midc-converge S2: the BARE spelling of `rawcall sym(..)`.  The
            -- judgment is J3's, unchanged (two tables, declaration first) —
            -- plus the ONE rule the bare form needs and the spelled form
            -- must not get: a bare head may not name a LOCAL BINDER.  The
            -- surface does not say which table a bare name means, so a
            -- binder that shadows a C symbol would silently change meaning;
            -- `rawcall` sites in runtime.mid bind same-named locals
            -- (`word write = ..`), which is why the node is separate and
            -- this check is not on ERawCall.
            if Dict.member sym ctx.scope then
                Err
                    (reject ctx "J3"
                        ("bare call '" ++ sym ++ "(..)' names a local binder of this module, not a C symbol")
                        |> withTitle "SHADOWED SYMBOL"
                        |> withHint ("write `rawcall " ++ sym ++ "(..)` to name the C symbol, or rename the binder")
                    )

            else
                checkRawCall ctx sym args

        EAggCall shape fnExp args ->
            checkAggCall ctx shape fnExp args

        EBuiltin b args ->
            checkSig ctx ("builtin '" ++ builtinName b ++ "'") (builtinClass b) args

        EWithRoots ids block ->
            case checkRoots ctx ids of
                Err msg ->
                    Err msg

                Ok () ->
                    checkBlock { ctx | scope = bindRoots ids ctx.scope, tailPos = False } block

        EField p f ->
            -- (S4b) J14's EXPRESSION form: `E.c` / `Owner.E.c`.  The shape is
            -- the one a field read has, so the TABLES decide — and this arm is
            -- first because the ordinary reading of an enum constant would
            -- refuse the head as an unbound name.
            case enumAim (\n -> Dict.member n ctx.scope) (EField p f) of
                Just ( en, c ) ->
                    case Dict.get en ctx.env.enums of
                        Nothing ->
                            fieldReadAt ctx p f

                        Just entries ->
                            case Dict.get c entries of
                                Just _ ->
                                    Ok TWord

                                Nothing ->
                                    Err
                                        (reject ctx "J14" ("enum '" ++ en ++ "' has no constant '" ++ c ++ "'")
                                            |> withTitle "UNKNOWN CONSTANT"
                                            |> withHint "spell a constant this enum declares, or fix the enum's name"
                                        )

                Nothing ->
                    fieldReadAt ctx p f

        EIndex p i ->
            case checkExp ctx p of
                Err msg ->
                    Err msg

                Ok (TArray elem _) ->
                    -- B3: `a[i]` on an ARRAY VALUE.  The array's value IS its
                    -- address (decay is free), the index is the same one
                    -- integer class `wload` takes, and the READ's class is the
                    -- ELEMENT type — which is what makes `a[i].f` (a struct
                    -- element) and `m[i][j]` (a nested array element) compose
                    -- through the ordinary field/index rules, no second
                    -- judgment.
                    case validateType ctx elem of
                        Err msg ->
                            Err msg

                        Ok () ->
                            case wordIndex ctx i of
                                Err msg ->
                                    Err msg

                                Ok () ->
                                    Ok elem

                Ok (TPtr pty) ->
                    case wordIndex ctx i of
                        Err msg ->
                            Err msg

                        Ok () ->
                            indexClass ctx pty

                Ok cls ->
                    Err
                        (reject ctx "J13" ("index access needs a pointer, got " ++ typeStr cls)
                            |> withHint "index through a pointer (`p[i]`)"
                        )

        EDeref p ->
            case checkExp ctx p of
                Err msg ->
                    Err msg

                Ok (TPtr PWord) ->
                    Ok TWord

                Ok (TPtr pty) ->
                    Err
                        (reject ctx "J13" ("deref '*p' is '*word' only, got " ++ typeStr (TPtr pty))
                            |> withHint "read the field instead (`p->f`)"
                        )

                Ok cls ->
                    Err
                        (reject ctx "J13" ("deref needs a '*word' pointer, got " ++ typeStr cls)
                            |> withHint "take the pointer from a `*word` binder"
                        )

        ENeg inner ->
            -- midc-converge S4: the class is the OPERAND's, word or float
            -- only.  `-` is a register-class operation with no boxing row:
            -- a `val` would have to be unboxed first, a `bool` is a 0/1
            -- TEMP (never a binder), and a pointer has no negation (that is
            -- J12's arithmetic firewall, one message away).
            case checkExp ctx inner of
                Err msg ->
                    Err msg

                Ok TWord ->
                    Ok TWord

                Ok TFloat ->
                    Ok TFloat

                Ok cls ->
                    Err
                        (reject ctx "J1"
                            ("unary '-' needs a word or float operand, got " ++ typeStr cls)
                            |> withHint "negate a `word`/`int`/`float`; a `val` has no `-` (unbox it first with `payload(..)`)"
                        )


{-| The two branch classes must AGREE, with exactly ONE coercion admitted
(B1): bool→val.  Everything else is the J1 reject it always was — the
matrix is NOT `coerce`'s (a pointer branch against a word branch is still
the loud reject; the join has no view-cast).

A `bool`-agreed join is itself a REJECT: a join needs a SLOT, and a bool
value's whole contract is that it is a raw 0/1 TEMP (see the header) — a
bool-valued `If` would put a raw word where the lowering expects a value
(the `?.`-binder shape the P1c review MEASURED as always-then).  Write the
two compares where they are branched or let the join be a `:val`
(`mkbool(..)`), which is the shape the corpus already uses.
-}
joinClass : Ctx -> String -> Type -> Type -> Result MidcError Type
joinClass ctx what thnCls elsCls =
    if thnCls == elsCls then
        if thnCls == TBool then
            Err
                -- J1: a bool VALUE is a raw 0/1 TEMP and a join needs a
                -- slot, so the joined bool would be read back as a NUMBER.
                (reject ctx "J1"
                    (what ++ " branches agree on bool")
                    |> withHint "branch each compare where it is written, or make the join a `:val` with `mkbool(..)`"
                )

        else
            Ok thnCls

    else if thnCls == TVal && elsCls == TBool then
        -- the ONE implicit coercion (plan Q2): bool->val BOXES to
        -- RawMkValue tagBoolean — the tree the true/false sugar emitted.
        Ok TVal

    else if thnCls == TBool && elsCls == TVal then
        Ok TVal

    else
        Err
            (reject ctx "J1"
                (what
                    ++ " branches disagree — then is "
                    ++ typeStr thnCls
                    ++ ", else is "
                    ++ typeStr elsCls
                )
                |> withHint "a value join needs ONE class — convert one branch, or split the join"
            )


{-| J1 (B1, plan Q10) — the CAST matrix: `[T](e)`.  `expected` is the
target class; each row is a checker judgment AND a lowering:
`c' stands for the target's class, `src` the operand's.

  * `[word](e)` / `[int](e)` — word|pointer|bool -> word: the IDENTITY
    (a pointer is a word; a bool is its 0/1 word), no node at all.
  * `[bool](e)` — word -> bool: a nonzero compare (`RawCmp WCne e 0`).
  * `[bool](b)` — bool -> bool: identity.
  * `[*T](e)` — word -> any pointer: the J12 view-cast, made explicit,
    NOTHING emitted.
  * `[float](e)` — word -> float: `RawIToF` (the existing itof).
  * `[word](f)` / `[int](f)` — float -> word: `RawUn RFToI32` (the
    existing ftoi32, an i32 result — Q10's row, stated as it is).  It stays
    ToInt32 BY DESIGN even though `ftoi64` now exists: the Elm surface's
    `[word](f)` cast is the Bitwise family's semantics, while the wide node
    is the Int-returning float kernel's (`round`/`floor`/`ceiling`/
    `truncate` in runtime.mid).
  * `[val](b)` — bool -> val: the ONE box, explicit (`RawMkValue
    tagBoolean`).

Everything else is a LOUD reject, and the two families that matter most
are named in their message: a `val` cast in EITHER direction (`[val]` of
anything but a bool, `[word](v)`) because `val` is the opaque handle —
`payload`/`tagis` are the sanctioned reads (plan Q11) — and a POINTER->
POINTER cast (`[*T2](p)`), which is J12's matrix spelled as a cast: go
through a `word` binder, one named line.  A FLOAT<->INT conversion is the
two explicit rows above, never implicit.
-}
castClass : Ctx -> Type -> Exp -> Result MidcError Type
castClass ctx target inner =
    case validateType ctx target of
        Err msg ->
            Err msg

        Ok () ->
            case checkExp ctx inner of
                Err msg ->
                    Err msg

                Ok src ->
                    if target == TWord && (src == TWord || isPtr src || src == TBool) then
                        Ok TWord

                    else if target == TBool && (src == TWord || src == TBool) then
                        Ok TBool

                    else if isPtr target && src == TWord then
                        Ok target

                    else if target == TFloat && src == TWord then
                        Ok TFloat

                    else if target == TWord && src == TFloat then
                        Ok TWord

                    else if target == TVal && src == TBool then
                        Ok TVal

                    else
                        Err
                            -- J10 RATIONALE: the matrix is the set of casts whose emitted
                            -- node exists — there is no `val` <-> word cast
                            -- (boxing is `mkval`/`payload`) and no
                            -- pointer->pointer cast (that is a `word` binder
                            -- away), so listing the legal rows IS the law.
                            (reject ctx "J10"
                                ("cast to " ++ typeStr target ++ " from " ++ typeStr src ++ " is not in the cast matrix") |> withTitle "TYPE MISMATCH"
                                |> withHint "legal: [word]/[int] of word|pointer|bool, [bool] of word|bool, [*T] of word, [float]/[word] of the other, [val] of bool"
                            )


{-| J1/Q9 — `sizeof`'s value in WORDS (the unit the language exposes: every
field is a whole number of 8-byte words, and cffi U6's byte table is divided
back by 8 here — exactly, because `layoutOf` rejects a size that is not
word-quantised).  A struct reads the ONE table the checker already built
(`Env.structs` — the A1 layout, no second copy); a type reads its class width.  `float` is a reject for the reason J11 rejects
a float FIELD: Mid.Ir has no raw-memory f64 load node, so a float's raw
width is a number this language cannot honour.
-}
sizeofWords : Ctx -> SizeTarget -> Result MidcError Int
sizeofWords ctx target =
    case target of
        SizeStruct name ->
            case Dict.get name ctx.env.structs of
                Just info ->
                    Ok (info.size // 8)

                Nothing ->
                    Err
                        (reject ctx "J11" ("sizeof(" ++ name ++ ") — no such struct is declared in this module") |> withTitle "UNKNOWN STRUCT"
                            |> withHint ("declare `struct " ++ name ++ "` in this module")
                        )

        SizeType ty ->
            case ty of
                TStruct sname ->
                    case Dict.get sname ctx.env.structs of
                        Just info ->
                            Ok (info.size // 8)

                        Nothing ->
                            Err
                                (reject ctx "J11" ("sizeof(" ++ sname ++ ") — no such struct is declared in this module") |> withTitle "UNKNOWN STRUCT"
                                    |> withHint ("declare `struct " ++ sname ++ "` in this module")
                                )

                TWord ->
                    Ok 1

                TBool ->
                    Ok 1

                TPtr _ ->
                    Ok 1

                TArray elem n ->
                    -- B3: `sizeof(word[5])` = 5, `sizeof(word[3][4])` = 12 —
                    -- the element's width times the count, recursively.  This
                    -- is the heap-array spelling (`rawcall malloc(8 *
                    -- sizeof(word[N]))`), which is why it is here.
                    case sizeofWords ctx (SizeType elem) of
                        Err msg ->
                            Err msg

                        Ok w ->
                            Ok (w * n)

                TVal ->
                    Ok 5

                TFloat ->
                    Err
                        -- J1: Mid.Ir has no raw-memory f64 seat (the J11
                        -- float-field rule, same reason), so a float's WORD
                        -- width is not a thing this language can promise.
                        (reject ctx "J1"
                            "sizeof(float) has no answer"
                            |> withHint "a float is a raw register word with no storage width — ask sizeof of a word/int/struct/pointer instead"
                        )


{-| J10 — every `withroots` id must ALREADY name a `:val` binder in scope
at that point (a parameter or an earlier binder): WithRoots roots
EXISTING values for the block's duration, it does not create them.  A
`:word` binder is a reject (roots hold Values, not raw words) and an
unknown id is a reject.  Inside the block the ids are re-bound `:val` by
`bindRoots` — T4's half, what the roots ARE.
-}
checkRoots : Ctx -> List String -> Result MidcError ()
checkRoots ctx ids =
    case ids of
        [] ->
            Ok ()

        id :: rest ->
            case Dict.get id ctx.scope of
                Just TVal ->
                    checkRoots ctx rest

                Just cls ->
                    Err
                        (reject ctx "J10"
                            ("withroots id '" ++ id ++ "' is a " ++ typeStr cls ++ " binder") |> withTitle "TYPE MISMATCH"
                            |> withHint "only val binders can be rooted"
                        )

                Nothing ->
                    Err
                        (reject ctx "J10" ("withroots id '" ++ id ++ "' is not a binder in scope")
                            |> withHint "declare the val binder above this statement"
                        )


{-| `&& ||` — `val,val -> val` (Ast.shortSig; deepEq returns `and2(..)` as
a value).  A local constant so the two operator rows read like the rest.
-}
shortSigOf : Sig
shortSigOf =
    Sig [ TVal, TVal ] TVal


{-| J2 — `call Key`: a namespace-qualified key (the `Rt.*`-only rule,
generalized for user `.mid` modules in M3), resolved against surfaces
UNION externs, arity and per-argument classes against the callee's
declared signature (extern seats: all-`:val`, matching today's Rt
surface).
-}
checkCall : Ctx -> Key -> List Exp -> Result MidcError Type
checkCall ctx key args =
    if isQualifiedKey key then
        case resolveCall ctx.env key of
            Just ( paramTys, retTy ) ->
                case checkArgs argOk ctx "J2" ("call '" ++ key ++ "'") paramTys args of
                    Ok () ->
                        Ok retTy

                    Err msg ->
                        Err msg

            Nothing ->
                Err
                    (reject ctx "J2"
                        ("call target '" ++ key ++ "' resolves to no defun and no extern")
                        |> withHint "spell an existing key, or declare the callee/`extern` in this module"
                    )

    else
        Err
            (reject ctx "J2"
                ("call target '" ++ key ++ "' must be a namespace-qualified 'Mod.name' key") |> withTitle "NAMING PROBLEM"
                |> withHint "qualify the callee with its module name (`Rt.` for the runtime)"
            )


resolveCall : Env -> Key -> Maybe ( List Type, Type )
resolveCall env key =
    case Dict.get key env.surfaces of
        Just sig ->
            Just sig

        Nothing ->
            case Dict.get key env.externs of
                Just sig ->
                    Just (projectSig sig)

                Nothing ->
                    Nothing


{-| The typed extern table's J2 view: flatten the declared type's
top-level arrows into `(params, result)` and project each Osier type to
its mid-c class.  An exported key's declared types win; an unexported key
carries the `valArity n` fallback and projects to exactly today's
all-`:val` seat.  `project` is TOTAL — an unprojectable type (a type
variable, a quantifier, an unknown constructor like `Ref`) reads as
`:val`, the conservative default, so M2 never rejects a call it cannot
classify; M4 owns the real Osier-side mapping.
-}
projectSig : ExportSig -> ( List Type, Type )
projectSig sig =
    let
        ( params, result ) =
            splitArrow sig.ty
    in
    ( List.map project params, project result )


{-| Osier type -> mid-c class (the §2.5 three-class mapping): the opaque
atoms map to themselves; `Word` is the opaque word; `Val`/`Int` and every
other boxed Osier type map to `:val` (`Float` included — §2.5: a Float
parameter is BOXED, never trusted for unboxing); `float` is the raw f64
word.  Anything else (a bound variable, a quantifier, an unknown
constructor) is the conservative `:val`.  M4 refines this — it is the
placeholder that keeps M2 total.
-}
project : OTy -> Type
project ty =
    case ty of
        OVal ->
            TVal

        OFloat ->
            TFloat

        OWord ->
            TWord

        OCon name _ ->
            if name == "Word" then
                TWord

            else
                TVal

        -- handoff-midc-xmod-types B6: an exported `*Mod.S` is a pointer CLASS,
        -- never a value.  The name stays QUALIFIED here (the importer spells
        -- the same thing, and `argOk`'s `expected == actual` is then nominal by
        -- construction); the EXPORTER side de-qualifies its own prefix before
        -- this comparison (`exportMismatch`'s caller).
        OPtr sname ->
            TPtr (PStruct sname)

        OVar _ ->
            TVal

        OArrow _ _ ->
            TVal

        OForall _ _ ->
            TVal

        OExists _ _ ->
            TVal


{-| J3 — `rawcall sym`.  TWO tables, and the DECLARATION WINS:

  1. a symbol the FILE DECLARES `extern` is checked against that
     declaration (`checkExternCall`) — its arity, its per-argument class
     and its result class are the declaration's, and the lowerer reads the
     same table (`Check.externSig`), so the checker and the emitter cannot
     disagree about a width (cffi U2's one-table property);
  2. otherwise the symbol must be in `Ast.rawcallArity` (the per-symbol
     SIGNATURE TABLE — the enforcement seat for stage-6's rawAbi defuns:
     when those land they JOIN the table, and any cap on directly-passed
     args is enforced per-symbol THERE), arity must match, and every
     argument is a `:word` (Lower lowers each through rawWordArg); the
     result is `:word` (result-void seats still yield the dead word the
     caller must ignore, exactly as the DSL does today).

R-08 (J15) forbids a symbol being in BOTH tables, so the order here is a
defence, not a precedence rule; R-15's existing message is arm 2's.
-}
checkRawCall : Ctx -> Sym -> List Exp -> Result MidcError Type
checkRawCall ctx sym args =
    case Dict.get sym ctx.env.ffi of
        Just sig ->
            checkExternCall ctx sym sig args

        Nothing ->
            checkRawCallTable ctx sym args


{-| The UNDECLARED arm — byte-for-byte the judgment it always was, moved out
so the declared arm reads as the new rule and the old one stays visibly
unchanged.
-}
checkRawCallTable : Ctx -> Sym -> List Exp -> Result MidcError Type
checkRawCallTable ctx sym args =
    case Dict.get sym rawcallArity of
        Nothing ->
            Err
                (reject ctx "J3"
                    ("rawcall symbol '" ++ sym ++ "' is in no signature table")
                    |> withHint "declare it `extern` in this module, or add it to `Ast.rawcallArity`"
                )

        Just n ->
            if List.length args == n then
                case
                    checkArgs argOk
                        ctx
                        "J3"
                        ("rawcall '" ++ sym ++ "'")
                        (List.repeat n TWord)
                        args
                of
                    Ok () ->
                        Ok TWord

                    Err msg ->
                        Err msg

            else
                Err
                    (reject ctx "J3"
                        ("rawcall '"
                            ++ sym
                            ++ "' takes "
                            ++ ByteString.fromInt n
                            ++ " word argument(s), got "
                            ++ ByteString.fromInt (List.length args)
                        ) |> withTitle "BAD ARITY"
                        |> withHint "pass exactly the arguments the table row declares"
                    )


{-| J3/J15 — a `rawcall` to a DECLARED `extern`: the declaration supplies
everything (plan §3.1/§3.2's tables).

  * ARITY (R-11/R-12): at least the declared FIXED parameters.  A `...`
    declaration takes any number of extra arguments; without `...` the count
    is exactly the fixed one.  The message counts the fixed parameters, so
    "declared extern with 2 parameter(s)" stays the number a reader can see
    in the declaration.
  * VARIADIC ARGUMENTS (R-13, cffi U4): every argument past the fixed ones
    must be WORD-class — plan §5's v1 restriction, and it is deliberate: a
    `double` among them would change QBE's vector-register count (`%al`), and
    that count is the one thing on this path nothing else verifies.  The
    rejection says so and names the version; it is a HOLE, not an oversight.
  * ARGUMENT CLASS (§3.2): `i32`/`u32`/`i64`/`u64`/`ptr` are word-class —
    any `TWord` expression, which is exactly what `argOk` accepts there;
    `f64` is `TFloat`, the one float class, and a word at an `f64` slot (or
    the reverse) is the EXISTING `needs word/float, got ...` wording (R-14:
    no new text).  `void` cannot appear (the grammar refuses it); the arm
    exists so a hand-built signature cannot slip through.
  * RESULT CLASS: `word` for every WORD width this path types — INCLUDING
    `void`, whose dead word is the shape `rawcall free(..)` already binds
    (plan §3.1; R-09 names the read hazard).  `f64` is `TFloat` and is
    lowered as a `d` temp (cffi U3), so R-16 is the existing word-binder
    wording — the checker never lets a `d` result into a word slot.
-}
checkExternCall : Ctx -> Sym -> FfiSig -> List Exp -> Result MidcError Type
checkExternCall ctx sym sig args =
    let
        fixed =
            List.length sig.params

        got =
            List.length args
    in
    if got < fixed then
        Err
            (reject ctx "J3"
                ("rawcall '"
                    ++ sym
                    ++ "' is declared extern with "
                    ++ ByteString.fromInt fixed
                    ++ " fixed parameter(s), got "
                    ++ ByteString.fromInt got
                ) |> withTitle "BAD ARITY"
                |> withHint "pass every declared parameter — `...` does not make the fixed half optional"
            )

    else if got > fixed && not sig.varargs then
        -- R-12: too MANY arguments, and the declaration has no `...` to
        -- absorb them.
        Err
            (reject ctx "J3"
                ("rawcall '"
                    ++ sym
                    ++ "' is declared extern with "
                    ++ ByteString.fromInt fixed
                    ++ " parameter(s) and no '...', got "
                    ++ ByteString.fromInt got
                ) |> withTitle "BAD ARITY"
                |> withHint "drop the extra arguments, or declare the extern with `...`"
            )

    else
        let
            ( fixedArgs, variadicArgs ) =
                splitArgs fixed args
        in
        case
            checkArgs argOk
                ctx
                "J3"
                ("rawcall '" ++ sym ++ "'")
                (List.map ffiParamClass sig.params)
                fixedArgs
        of
            Err msg ->
                Err msg

            Ok () ->
                -- R-13: the variadic half is checked SEPARATELY, not by
                -- folding `TWord` slots into the zip above — folded in, the
                -- f64 arm would be unreachable (argOk would answer its own
                -- generic "needs word, got float" first) and R-13's own
                -- message, with the reason and the version, would be a seat
                -- nothing calls.
                case firstVariadicProblem ctx sym variadicArgs of
                    Just msg ->
                        Err msg

                    Nothing ->
                        Ok (ffiResultClass sig.result)


{-| (cffi U4 / R-13) The first VARIADIC argument that cannot be passed, as the
rejection message; `Nothing` means the whole tail is word-class.

The `f64` arm is the plan's DELIBERATE HOLE (§5): QBE would handle a `double`
among the variadic arguments, but it derives the vector-register count (`%al`)
from exactly those `d`-class arguments, and that count is the one thing on this
path nothing on our side verifies.  The message says so and names the version,
so a future reader sees a decision rather than an accident.
-}
firstVariadicProblem : Ctx -> Sym -> List Exp -> Maybe MidcError
firstVariadicProblem ctx sym args =
    case args of
        [] ->
            Nothing

        a :: rest ->
            case checkExp ctx a of
                Err msg ->
                    Just msg

                Ok TFloat ->
                    -- J3: a `double` among the `...` arguments would change
                    -- QBE's vector-register count (`%al`), and that count is
                    -- the one thing on this path nothing on our side verifies
                    -- (cffi U4's v1 hole, stated as a decision).
                    Just
                        (reject ctx "J3"
                            ("rawcall '" ++ sym ++ "' — a variadic argument must be word-class in this version, got float") |> withTitle "TYPE MISMATCH"
                            |> withHint "pass a pointer to the double, or declare a non-variadic extern"
                        )

                Ok cls ->
                    if argOk TWord cls then
                        firstVariadicProblem ctx sym rest

                    else
                        Just
                            (reject ctx "J3"
                                ("rawcall '"
                                    ++ sym
                                    ++ "' takes word-class variadic arguments, got "
                                    ++ typeStr cls
                                ) |> withTitle "TYPE MISMATCH"
                                |> withHint "pass a word/int/pointer, or unbox the value first"
                            )


{-| Split the argument list at the declaration's FIXED parameter count, so the
fixed half is zipped positionally and the variadic tail is walked on its own.
-}
splitArgs : Int -> List a -> ( List a, List a )
splitArgs n xs =
    if n <= 0 then
        ( [], xs )

    else
        case xs of
            [] ->
                ( [], [] )

            x :: rest ->
                let
                    ( a, b ) =
                        splitArgs (n - 1) rest
                in
                ( x :: a, b )


{-| One declared parameter's mid-c class (§3.2).  `FVoid` is unreachable
(the grammar and J15 both refuse it) and reads as `TWord` so the function
stays total without pretending a void parameter exists.
-}
ffiParamClass : FfiParam -> Type
ffiParamClass p =
    case p.ty of
        FF64 ->
            TFloat

        _ ->
            TWord


{-| The declared result's class (§3.1): `word` for the integer/pointer family
AND for `void` (the dead word), `float` for `f64`.
-}
ffiResultClass : FfiTy -> Type
ffiResultClass t =
    case t of
        FF64 ->
            TFloat

        _ ->
            TWord


{-| The aggcall family (J1's call row): the fn expression and every argument
are `:word`, and the RESULT is the sret buffer ADDRESS as `:word` for BOTH
shapes — `ret` (80 B, read the fields with wload) and `val` (40 B, the
tagged Value the callee wrote).  The shape selects only the AGGREGATE SIZE
the callee's sret occupies, never the result class: Lower's isRawWordExp
classifies EVERY RawCallAgg as a word producer (the sret address), so the
checker must agree — the A4a AggVal->TVal reading made `val x = aggcall val`
check :val while Lower bound a raw word, an unreadable binder (stage 6 A4b
hit it: payload = "raw word in VALUE position", wload = "needs word, got
val").  The driver reaches the Value by PASSING the sret ADDRESS to the
rt_is_program/rt_run_program/rt_print_value seats — no Mid :val binder is
ever materialised, which is exactly the driver's shape.
-}
checkAggCall : Ctx -> AggShape -> Exp -> List Exp -> Result MidcError Type
checkAggCall ctx shape fnExp args =
    case checkExp ctx fnExp of
        Err msg ->
            Err msg

        Ok TWord ->
            case
                checkArgs argOk
                    ctx
                    "J1"
                    ("aggcall in '" ++ ctx.key ++ "'")
                    (List.repeat (List.length args) TWord)
                    args
            of
                Ok () ->
                    Ok TWord

                Err msg ->
                    Err msg

        Ok cls ->
            Err
                (reject ctx "J1"
                    ("aggcall fn must be word (the runtime code pointer), got "
                        ++ typeStr cls
                    )
                    |> withHint "pass the code pointer as a word"
                )


{-| The fixed-signature engine behind the operators and the builtins:
arguments are checked positionally against `Sig`'s operand classes, the
result is `Sig`'s.  The one variadic form (`mkval`) dispatches to
`checkMkVal`.
-}
checkSig : Ctx -> String -> Sig -> List Exp -> Result MidcError Type
checkSig ctx what sig args =
    case sig of
        Sig tys res ->
            case checkArgs sigArgOk ctx "J1" what tys args of
                Ok () ->
                    Ok res

                Err msg ->
                    Err msg

        SigMkVal ->
            checkMkVal ctx args


{-| `mkval(tag, words..)` — the one variadic form: the tag is `:word`,
each payload word is `:word` OR `:float` (Lower's isFloatWordExp decides
the store width), and a `:val` payload is a REJECT (a value cannot nest
inside the raw payload words).  Result `:val`.
-}
checkMkVal : Ctx -> List Exp -> Result MidcError Type
checkMkVal ctx args =
    case args of
        [] ->
            Err
                (reject ctx "J1"
                    "builtin 'mkval' needs at least the tag word" |> withTitle "BAD ARITY"
                    |> withHint "write `mkval(tag, words..)`; for a fixed tag prefer `mknum`/`mkbool`/`mknil`"
                )

        tag :: rest ->
            case checkExp ctx tag of
                Err msg ->
                    Err msg

                Ok TWord ->
                    mkValWords ctx 1 rest

                Ok cls ->
                    Err
                        (reject ctx "J1"
                            ("builtin 'mkval' tag must be word, got " ++ typeStr cls)
                            |> withHint "the tag is a raw word — pass a `word`/`int` value"
                        )


mkValWords : Ctx -> Int -> List Exp -> Result MidcError Type
mkValWords ctx i args =
    case args of
        [] ->
            Ok TVal

        a :: rest ->
            case checkExp ctx a of
                Err msg ->
                    Err msg

                Ok TVal ->
                    -- J1: a value cannot NEST in the raw payload words — the
                    -- payload is copied word-for-word, so a `val` there would
                    -- be a raw pointer in the box.
                    Err
                        (reject ctx "J1"
                            ("builtin 'mkval' payload argument "
                                ++ ByteString.fromInt i
                                ++ " is val"
                            )
                            |> withHint "the payload words are raw — pass word/int/float, or unbox with `payload(..)`"
                        )

                Ok _ ->
                    mkValWords ctx (i + 1) rest


{-| Zip the expected classes against the argument expressions; the first
mismatch (or arity difference) is the error.  `jn` names the owning
judgment (J1 builtins/operators, J2 call, J3 rawcall, J4 recur).  The
compatibility predicate is `argOk` at every boundary: a pointer, and since
B1 a bool, pass where a `word` is expected (both ARE words — the identity);
nothing passes into a `:val` slot unwrapped.
-}
checkArgs : (Type -> Type -> Bool) -> Ctx -> String -> String -> List Type -> List Exp -> Result MidcError ()
checkArgs ok ctx jn what tys args =
    checkArgsAt ok ctx jn what { declared = List.length tys, given = List.length args } 1 tys args


{-| The two counts an arity rejection states.  A RECORD, not two more `Int`
parameters: both are `Int`, so a transposed call site would compile and print
`takes 1 argument(s), got 2` — the same class of lie this field exists to
delete.
-}
type alias ArityCounts =
    { declared : Int
    , given : Int
    }


{-| `checkArgs` with the ARGUMENT INDEX and the ARITY COUNTS carried.  All
three have to be carried: `tys` and `args` both shrink at each step, so nothing
about the ORIGINAL call can be recovered from them at the terminal arms.

MEASURED (the review's probe, /tmp/rev-p1): `boxedSum(a, b)` called as
`boxedSum(a)` rendered `takes 1 argument(s), got 0`, because both terminals
printed `List.length` of the POST-recursion tails — the truth was takes 2,
got 1.  The index was the same bug one arm over (U7 fixed it); a count that
lies is worse than no count, so the terminals now print what the CALLER
supplied and what the CALLEE declared.
-}
checkArgsAt : (Type -> Type -> Bool) -> Ctx -> String -> String -> ArityCounts -> Int -> List Type -> List Exp -> Result MidcError ()
checkArgsAt ok ctx jn what counts i tys args =
    let
        -- THE TWO ARMS OF THIS WALK ARE TWO DIFFERENT JUDGMENTS, and this is
        -- the one place that knows it: the arity arm is BAD ARITY and the
        -- class arm is TYPE MISMATCH, whatever tag the caller passes.  The
        -- callers pass `jn` = the JUDGMENT that owns the check (J2 for `call`,
        -- J3 for `rawcall`, J4 for `recur`, J1 for the builtin table), and
        -- none of those tags names an arity disagreement — J2's own name is
        -- resolution.  MEASURED before this unit: `boxedSum(a)` against a
        -- 2-ary callee rendered `-- UNKNOWN NAME` over
        -- `call 'UserMid2.boxedSum' takes 2 argument(s), got 1`.
        arityMismatch =
            reject ctx jn
                (what
                    ++ " takes "
                    ++ ByteString.fromInt counts.declared
                    ++ " argument(s), got "
                    ++ ByteString.fromInt counts.given
                )
                |> withTitle "BAD ARITY"
    in
    case ( tys, args ) of
        ( [], [] ) ->
            Ok ()

        ( [], _ ) ->
            Err arityMismatch

        ( _, [] ) ->
            Err arityMismatch

        ( t :: ts, a :: as_ ) ->
            case checkExp ctx a of
                Err msg ->
                    Err msg

                Ok cls ->
                    if ok t cls then
                        checkArgsAt ok ctx jn what counts (i + 1) ts as_

                    else
                        Err
                            (reject ctx jn
                                (what
                                    ++ " argument "
                                    ++ ByteString.fromInt i
                                    ++ " needs "
                                    ++ typeStr t
                                    ++ ", got "
                                    ++ typeStr cls
                                )
                                |> withTitle "TYPE MISMATCH"
                            )


bindRoots : List String -> Dict String Type -> Dict String Type
bindRoots ids scope =
    List.foldl (\id acc -> Dict.insert id TVal acc) scope ids



-- ============================ J12: the coercion matrix ============================


{-| B3 — the ARRAY VALUE's decay: the pointer type an array decays to, or
`Nothing` for everything that is not an array.  Decay is FREE because an
array's representation IS the address of its storage (Ast's `TArray` note), so
this is a CLASS statement, not a conversion: no node is emitted anywhere the
decay is admitted.

`word`/`int`/pointer elements decay to `*word` (`*int` is the same family —
B1's alias), `val` elements to `*val`, struct elements to `*S`.  A NESTED
array decays to its ELEMENT's pointer (`word[3][4]` -> `*word`), which is what
makes a multidimensional array passable as the flat row-major block it is.
-}
decayTo : Type -> Maybe Type
decayTo t =
    case t of
        TArray TWord _ ->
            Just (TPtr PWord)

        TArray (TPtr _) _ ->
            Just (TPtr PWord)

        TArray TBool _ ->
            Just (TPtr PWord)

        TArray TVal _ ->
            Just (TPtr PVal)

        TArray (TStruct sname) _ ->
            Just (TPtr (PStruct sname))

        TArray inner _ ->
            decayTo inner

        _ ->
            Nothing


{-| Does `actual` DECAY to `expected`?  The one way an array reaches a
pointer slot without a cast (`*word p = a;`, `f(a)` into a `*T` parameter) —
the "decay-to-pointer is free" row of plan Q5.
-}
decays : Type -> Type -> Bool
decays expected actual =
    case decayTo actual of
        Just p ->
            p == expected

        Nothing ->
            False


{-| The ONE-WAY coercion matrix (J12) — the `coerce expected actual`
predicate a binder, store and return accept.  The legal movements:

  * `expected == actual` (identity, every class);
  * `word` <- any pointer (`*T -> word`: a pointer IS a word — rawcall/
    arithmetic/wstore/returns take it);
  * any pointer <- `word` (`word -> *T`: the view-cast, the direction the
    source spells);
  * `*word` <- `*S` (the universal raw view — the mark-stack/freelist
    overlap sites);
  * `val` <- `bool` (B1, plan Q2: the ONE implicit coercion — the bool is
    BOXED to `RawMkValue tagBoolean` at lowering, the exact tree the
    `true`/`false` sugar emitted.  This is what keeps `return true;` in a
    `-> val` defun legal and byte-identical and what lets a `?:` arm be
    `false` beside a val).

Everything else — `*S1 -> *S2` (cross-struct), `*word -> *S`, `*val -> *S`,
`*word -> *val`, `val <-> word`, and `word <- bool` (a bool is the 0/1 word
but NAMING that is the explicit `[word](b)` cast, plan Q10) — is FALSE: go
through a `word` binder, one named line.  The only unchecked direction is
`word -> *T`, which is exactly the source-spelled one.
-}
coerce : Type -> Type -> Bool
coerce expected actual =
    if expected == actual then
        True

    else
        case ( expected, actual ) of
            ( TWord, TPtr _ ) ->
                True

            ( TPtr _, TWord ) ->
                True

            ( TPtr PWord, TPtr (PStruct _) ) ->
                True

            ( TWord, TArray _ _ ) ->
                -- B3: an array's value IS the address of its storage, so a
                -- WORD slot takes it exactly as it takes a pointer (the
                -- `*T -> word` row above, one step further out).
                True

            ( TVal, TBool ) ->
                True

            ( TWord, TBool ) ->
                -- B1: a bool IS the 0/1 word, so binding/storing/returning one
                -- where a WORD is expected is the IDENTITY — the same node, no
                -- conversion (the `[word](b)` cast, implicit).  MEASURED
                -- correction to the plan: it expected ZERO such sites ("the
                -- MEASURED 0-site fact is the safe row" for a reject), and
                -- runtime.mid has two — `word isStr = payload(stream, 1) > 1;`
                -- in Rt.close and a twin — which lower to a raw-word binder and
                -- rebox with `mkbool(isStr)`.  Rejecting the row would have
                -- moved the corpus, so the row is the legal one.  It is sound
                -- for the reason the word-binder COND reject gives: nothing
                -- here branches on the binder (`if (isStr)` is still a J1
                -- reject — write `bool b = ..` for that).
                True

            _ ->
                decays expected actual


{-| The ARGUMENT-compatibility predicate behind `checkArgs` (J1/J2/J3/J4):
the expected class must match, OR a pointer is acceptable where a `word`
is expected (`*T -> word` — a pointer is a word).  The reverse (`word ->
*T`) is NOT legal at a call/recur boundary — the view-cast is spelled only
at a typed binder, never implicit at a call.

A BOOL also passes where a `word` is expected (B1): a bool IS the 0/1 word,
so the conversion is the identity — `isWordish`, the same predicate the
arithmetic operator uses.  That is what keeps `mkbool(a == b)` (the
309-site corpus spelling), `payload(accN, 0) + (fdW == 0)` and a `word`
binder initialized from a compare legal and byte-identical.  It does NOT
admit a bool where a `:val` is expected — that is the box and needs the
spelling (`mkbool(..)` / `[val](b)`).

B3 adds the DECAY row: an ARRAY argument passes where its element's pointer
type is expected (`f(a)` into a `*word` parameter).  It is free — the array's
value already is that address — so nothing is boxed or converted.
-}
argOk : Type -> Type -> Bool
argOk expected actual =
    expected == actual
        || (expected == TWord && isPtr actual)
        || (expected == TWord && actual == TBool)
        || (expected == TWord && isArrayTy actual)
        || decays expected actual



{-| The BUILTIN/operator argument predicate (`checkSig`): `argOk` plus the
bool→val coercion.  Both halves are things the LOWERING boxes or passes
through with no guess, because a builtin's operand classes are STATIC
(`Ast.builtinClass`; `&&`/`||` are `Ast.shortSig`'s val,val): a bool at a
`:val` slot is boxed to `RawMkValue tagBoolean`, and a bool at a `word` slot
is already that word.  A CALL argument is deliberately NOT this predicate —
the lowering has no callee signatures, so a bool into a `:val` parameter
keeps the explicit `mkbool(..)`/`[val](b)` spelling (`argOk`).
-}
sigArgOk : Type -> Type -> Bool
sigArgOk expected actual =
    argOk expected actual || (expected == TVal && actual == TBool)


isPtr : Type -> Bool
isPtr t =
    case t of
        TPtr _ ->
            True

        _ ->
            False


{-| Is this class a WORD for the purpose of a word OPERAND?  `word`/`int`
(`TWord`), and — since B1 — `bool`, which IS the 0/1 word: `RawBin`/
`RawCmp`'s operands lower through `rawWordArg`, which computes a bool temp
with no node, so the arithmetic is exact.  MEASURED: runtime.mid already
relies on it (`mknum(payload(accN, 0) + (fdW == 0))` in Rt.epCountStdin),
which is why the plan's "bool is EXPLICIT only" line could not hold without
moving the corpus.  A POINTER is deliberately NOT wordish here — that is
J12's arithmetic firewall.
-}
isWordish : Type -> Bool
isWordish t =
    t == TWord || t == TBool


{-| J12's FIREWALL on top of the matrix: a pointer operand in `EWordBin`
arithmetic/bitwise (`p + 1`, `p - 1`, `p & 3`) is a REJECT even though
`*T -> word` otherwise holds.  Byte/word address math must happen on a
`word` binder (bind `word w = p;` first) — no context-dependent scaling
exists anywhere; struct-scaled math happens only through `p[i]`.  Both
operands must be `:word` (the firewall catches the pointer; a float/val
operand stays the J1 class reject).
-}
checkWordBin : Ctx -> WordBinOp -> Exp -> Exp -> Result MidcError Type
checkWordBin ctx op a b =
    case checkExp ctx a of
        Err msg ->
            Err msg

        Ok aCls ->
            if isPtr aCls then
                Err
                    (reject ctx "J12"
                        ("pointer arithmetic on '" ++ wordBinName op ++ "': address math must happen on a word binder")
                        |> withHint "bind `word w = p;` first — struct-scaled math happens only through `p[i]`"
                    )

            else if not (isWordish aCls) then
                Err (wordOperandReject ctx op aCls)

            else
                case checkExp ctx b of
                    Err msg ->
                        Err msg

                    Ok bCls ->
                        if isPtr bCls then
                            Err
                                (reject ctx "J12"
                                    ("pointer arithmetic on '" ++ wordBinName op ++ "': address math must happen on a word binder")
                                    |> withHint "bind `word w = p;` first — struct-scaled math happens only through `p[i]`"
                                )

                        else if not (isWordish bCls) then
                            Err (wordOperandReject ctx op bCls)

                        else
                            Ok TWord


{-| J1's word-operand reject, with the FLOAT spelling named when the
offending operand is a float (midc-converge S5's teaching reject): a
C-prior writes `x + y` on two floats, and the message has to say what
mid-c spells instead — the class is visible at the site, and there is no
overloading to fall back on.  Every other class keeps the old wording
(the hint already names the conversion).
-}
wordOperandReject : Ctx -> WordBinOp -> Type -> MidcError
wordOperandReject ctx op cls =
    let
        base =
            "operator '"
                ++ wordBinName op
                ++ "' needs word operands, got "
                ++ typeStr cls
    in
    if cls == TFloat then
        -- (the teaching half: the C spelling is what a C-prior writes, and
        -- the class is the ONE thing this surface makes visible instead)
        (reject ctx "J1"
            (base
                ++ " — mid-c spells float arithmetic `f+ f- f* f/` (no overloading: the class is visible at the site)"
            )
            |> withHint "write the `f` spelling (`f+` `f-` `f*` `f/` for arithmetic, `f<` `f<=` `f>` `f>=` `f==` `f!=` for compares), or convert with `[word](..)`"
        )

    else
        (reject ctx "J1" base
            |> withHint "convert the operand with `payload(..)`/`[word](..)`, or operate on the class it has"
        )


{-| B7 — the word-compare row (`== != < <= > >=`: word,word -> bool) with
the hint a `val` operand needs.  The judgment is `checkSig`'s, unchanged; only
the MESSAGE grows, and only when an operand was a `val`, because Ast's bridge
rules say a value has no `==`/`<` and a reject that does not say what to write
instead sends the reader to the wrong place (the sanctioned value comparisons
are CALLS — `Rt.=` for the boxed bool, `Rt.deepEq` for structural equality —
never an operator).

The val test is a RE-CHECK of the two operand classes rather than a look at
`msg`: the selfhost Prelude has no `String.contains` (see `isQualifiedKey`),
and it costs nothing here — it runs only on the error path.
-}
checkWordCmp : Ctx -> WordCmpOp -> Exp -> Exp -> Result MidcError Type
checkWordCmp ctx op a b =
    -- J1: the LABEL is the operator alone.  The parenthetical this used to
    -- carry ("yields a bool — branch on it directly, bind it `bool b = ..`,
    -- or box with mkbool") described the RESULT's use, not the operand
    -- mistake the message reports; the result class is `Ast.wordCmpSig`'s
    -- (`TBool`, and a bool result IS branchable — see `checkCond`'s TBool
    -- arm).
    case
        checkSig ctx
            ("operator '" ++ wordCmpName op ++ "'")
            wordCmpSig
            [ a, b ]
    of
        Err msg ->
            Err
                (if isFloatOperand ctx a || isFloatOperand ctx b then
                    -- midc-converge S5: a FLOAT operand at a word compare gets
                    -- the same teaching wordOperandReject gives the arithmetic
                    -- (the class is the one thing this surface makes visible).
                    { msg
                        | rule =
                            msg.rule
                                ++ " — mid-c spells float compares `f< f<= f> f>= f== f!=` (no overloading: the class is visible at the site)"
                        , hint =
                            Just
                                "write the `f` spelling (`f<` `f<=` `f>` `f>=` `f==` `f!=` for compares), or convert with `[word](..)`"
                    }

                 else if isValOperand ctx a || isValOperand ctx b then
                    { msg
                        | hint =
                            Just
                                ("there is no `"
                                    ++ wordCmpName op
                                    ++ "` on values: compare them with `call Rt.=(a, b)` (a boxed bool) or `Rt.deepEq` (structural)"
                                )
                    }

                 else
                    msg
                )

        Ok cls ->
            Ok cls


isValOperand : Ctx -> Exp -> Bool
isValOperand ctx e =
    case checkExp ctx e of
        Ok TVal ->
            True

        _ ->
            False


{-| Is this operand a FLOAT?  The re-check the word-compare teaching reject
makes on its error path (midc-converge S5), the same way `isValOperand` and
`isWordClassOperand` do it — and only on the error path, so it costs nothing
on a good module.
-}
isFloatOperand : Ctx -> Exp -> Bool
isFloatOperand ctx e =
    case checkExp ctx e of
        Ok TFloat ->
            True

        _ ->
            False


{-| Is this operand a WORD class (word/int, or a bool — `isWordish`)?  The
re-check the EFltBin teaching reject makes on its error path, the same way
`isValOperand` does it: a re-check rather than a look at the message, which
costs nothing where it runs.
-}
isWordClassOperand : Ctx -> Exp -> Bool
isWordClassOperand ctx e =
    case checkExp ctx e of
        Ok cls ->
            isWordish cls

        Err _ ->
            False


{-| A float operator's WORD twin, for the teaching reject (S5): `f+` -> `+`.
The float spellings are the word ones with an `f` in front, so the twin is
the name after that `f` — sliced from a 2-char constant, never a
`dropLeft` of a tail (the hot-path ban).
-}
wordSpellingOf : String -> String
wordSpellingOf fltName =
    ByteString.slice 1 (ByteString.length fltName) fltName



-- ============================ message spellings ============================


{-| The classes' surface spellings, for the error messages.
-}
typeStr : Type -> String
typeStr t =
    case t of
        TStruct sname ->
            sname

        TWord ->
            "word"

        TBool ->
            "bool"

        TFloat ->
            "float"

        TVal ->
            "val"

        TPtr pty ->
            case pty of
                PStruct name ->
                    "*" ++ name

                PWord ->
                    "*word"

                PVal ->
                    "*val"

        TArray elem n ->
            typeStr elem ++ "[" ++ ByteString.fromInt n ++ "]"


{-| Operator spellings for the J1 messages (checker-owned message text —
`Ast` has no op-name table and T6 gets its spellings from `Mid.Ir`'s own
enums).
-}
wordBinName : WordBinOp -> String
wordBinName op =
    case op of
        WAdd ->
            "+"

        WSub ->
            "-"

        WMul ->
            "*"

        WDiv ->
            "/"

        WBitAnd ->
            "&"

        WBitOr ->
            "|"

        WBitXor ->
            "^"

        WShl ->
            "<<"

        WShAr ->
            ">>"

        WShR ->
            ">>>"


wordCmpName : WordCmpOp -> String
wordCmpName op =
    case op of
        WCeq ->
            "=="

        WCne ->
            "!="

        WClts ->
            "<"

        WCles ->
            "<="

        WCgts ->
            ">"

        WCges ->
            ">="


fltBinName : FltBinOp -> String
fltBinName op =
    case op of
        FAdd ->
            "f+"

        FSub ->
            "f-"

        FMul ->
            "f*"

        FDiv ->
            "f/"


fltCmpName : FltCmpOp -> String
fltCmpName op =
    case op of
        FLt ->
            "f<"

        FLe ->
            "f<="

        FGt ->
            "f>"

        FGe ->
            "f>="

        FEq ->
            "f=="

        FNe ->
            "f!="
