module Mid.Rt
    exposing
        ( Impl
        , ParsedUserModule
        , Runtime
        , RuntimePart
        , UserModule
        , checkLowerUserModule
        , checkLowerUserModuleAt
        , floatRetTable
        , loadArm
        , loadArmParts
        , parseUserModule
        , runtimeModuleName
        , closureSeeds
        , conSeeds
        , driverSeeds
        , lowerSeatSeeds
        , word32Seeds
        , wordArmSeeds
        , gcSeeds
        , youngGcSeeds
        , hostSeeds
        , primImpl
        , activeSurf
        , allocationSeats
        , rawAbi
        , rawAbiArity
        , rtDeps
        , seeds
        , spliceArm
        , spliceSurface
        , structParamRoots
        , structParamTable
        , structRefMerge
        , structRefTable
        , structRootSeeds
        , applyCensusSeeds
        , structUnrooted
        , structUnrootedMerge
        , structValFieldWords
        )

-- Mid.Rt — the MID-WRITTEN RUNTIME's program assembly (handoff
-- osier-consspike, TRACK 2 step 4).
--
-- The runtime is COMPILER-INTERNAL defuns under the reserved `Rt.*` key
-- namespace, built here from the bodies in Mid.RtPrims and injected into the
-- compile by Mid.QbeModule AFTER Flatten (whose rewriter rightly rejects raw
-- nodes — Rt code is already final) and BEFORE Mid.Qbe.Lower.  This module
-- is the ONE place that knows which Rt defun implements which surface prim
-- (`primImpl`) and which Rt keys a used prim transitively needs (`seeds`) —
-- the seed list exists because `RawCall` crosses the Mid-level call graph as
-- an opaque symbol, invisible to Lower's GRef reachability walk (Mid.Ir's
-- header records the caveat); the builder that issued the calls is the only
-- side that can close the dependency.
--
-- BACKEND-NEUTRAL BY CONSTRUCTION: this module and Mid.RtPrims import only
-- Mid.Ir — a Lua backend consumes the SAME defuns through its own lowering.
-- (Since T7 this module ALSO imports the Mid.RtLang.* surface front end,
-- which is backend-neutral by the same contract: Ast/Parse/Check read only
-- Ast + the vendored ParserFast (already in the seed — it is the front end's
-- own parser) and LowerToIr reads only Mid.Ir.  Since M1 the surface TEXT
-- arrives as `load`'s argument — read from osier-compiler/runtime.mid by the
-- driver, never from a compiled-in blob.)
-- The seeding contract travels with them: seed exactly the used prims' keys,
-- so a program that never conses never carries the cons machinery (the
-- pruning a committed runtime blob could not offer).
--
-- THE `Rt` MODULE NAME IS RESERVED: a surface module actually named `Rt`
-- would emit keys under this same prefix and slip past Mid.Audit's
-- namespace test — Mid.QbeModule rejects it loudly at collect time (the
-- residual hole osier-rawnodes recorded for this step to close).

import Dict exposing (Dict)
import Mid.Ir exposing (Defun, Exp(..), LetBinder(..), Lit(..), Match, UnsafeNode(..), ValuePath(..))
import Mid.RtGc exposing (gcProgram)
import Mid.RtLayout as RtLayout
import Mid.RtLang.Ast as RtAst
import Mid.RtLang.Check as RtCheck
import Mid.RtLang.Error as MidErr
import Mid.RtLang.LowerToIr
import Mid.RtLang.Parse
import Mid.RtPrims exposing (helperDefuns, primDefuns)
import Set exposing (Set)


{-| The once-per-process LOAD of the runtime surface text — the record every
compile path threads through `QbeModule.compileEntry` -> `Lower`.  `load` is
the ONLY entry to the surface-derived tables: the old top-level exports
(`program`/`programPair`/`programGc`/`surf`/`externTypes` (M2, was
`externArities`)/`allocating`/`direct`) are now FIELDS of this record, computed over the text handed to
`load`, so a call site that still reaches for one is a compile error, never
a silent stale read.

THE ONCE-PER-PROCESS CONTRACT (plan R1, THE RE-PARSE WALL): the text is
PARSED ONCE, here, and the parse result is closed over by every field.
`surf` (check+lower, flag-dependent) re-runs per `program` call — twice per
compile (QbeModule's injection and `allocating`'s fixed point), exactly as
before the move — but the PARSE never re-runs.  The oracle is the corpus
wall clock: it must stay ~16 s-class (it was 705 s when the parse was
O(n^2)-per-call).

`load` fails (Err) exactly when the text does not parse — every compile
fails loudly on a bad surface text, the same behaviour the old top-level
`parsedSource` Result gave through `program`.
-}
type alias Runtime =
    { parsedSource : Result String RtAst.Program
    , header : RtAst.Header
    -- THE WIDTH the text was loaded at (`QBE_WORDWIDTH`). Read by ONE
    -- consumer outside this record's own closures — the user `.mid` lane,
    -- whose `@w32`/`@w64` guards must select at the SAME width the runtime
    -- text was spliced for (`checkLowerUserModuleAt`).
    , wordWidth : Int
    , surf : List RtAst.Flag -> Result String (Dict String Defun)
    , program : Bool -> Bool -> Bool -> Result String (List Defun)
    , programGc : Bool -> Bool -> Bool -> Result String (List Defun)
    , programPair : Bool -> Bool -> Bool -> Result String ( List Defun, List Defun )
    , externTypes : Dict String RtAst.ExportSig
    , exportedTypes : Dict String RtAst.ExportSig
    -- THE TYPE HALF of the same privacy boundary (mid-c modules S2): the
    -- structs/enums this file's header claims with `export type Rt.<S>`, and
    -- the declarations those names name. `Mid.QbeModule`'s resolver takes the
    -- runtime as a MEMBER of the user group, so `*Rt.Region` in a user `.mid`
    -- resolves through the SAME injection a user-to-user import uses.
    --
    -- `decls` is `module_.decls`, NOT a filtered subset: the resolver's rename
    -- reads the exporter's declaration, and the checker's table is what makes
    -- a private one refuse by name.
    , typeExports : List String
    , decls : List RtAst.Decl
    , allocating : Set String
    , direct : Defun -> Bool
    , abi : Dict String (List Int)
    , floatRet : Set String
    , valParams : Dict String (List Bool)
    , structRef : Dict String Bool
    , structParam : Dict String (List String)
    , structUnrooted : Dict String Bool
    , structParamRoots : Dict String (List (List Int))
    , hosted : Bool
    , applyCensus : Bool
    -- THE PARTS this runtime was loaded from, in load order (mid-c modules
    -- S3).  A one-text `loadArm` is one part named `runtime.mid`.  Read by
    -- nothing on the compile path — it is the record's account of WHICH files
    -- the program it carries came from, so a lane that finds a rejection's
    -- file name has it without re-deriving the list.
    , parts : List String
    }


{-| B6 — THE ABI CLASS TABLE (plan Q7): the keys that lower with the WORD ABI,
each mapped to its PER-PARAMETER word widths (1 for a `word`/`int`/`bool`/`*T`
parameter, the struct's word size for a struct VALUE parameter — the width is
what the callee's entry copy spills — and **0 for a `float` parameter**, which
is a `d` register: the class encoding DPARAM added, read by the prologue's
signature and by every call site).  A key ABSENT from this dict takes the
value ABI (`:val`/lean), which is every key that was value-ABI before B6, so
absence is the safe default.

THE RULE IS THE SIGNATURE (`RtAst.wordAbiSig`), not a hand list — with ONE
merge: `rawAbi` keys are INSERTED even when their signature classifies
value-ABI.  That is not a safety net, it is load-bearing and MEASURED: three of
the keys (`Rt.apply`, `Rt.apply-tail`, `Rt.applyTailGo`) RETURN an aggregate
`:val` through sret, so the signature rule alone would move them to the value
ABI and move the corpus with them.  The rest are exactly the all-word
signatures runtime.mid has.

The widths come from the CHECKER's ONE layout table (`Check.sizeofStruct`) —
no second size rule exists.
-}
abiTable : List RtAst.Decl -> RtAst.Program -> Dict String (List Int)
abiTable decls defuns =
    let
        bySignature =
            List.foldl
                (\d acc ->
                    if RtAst.wordAbiSig (List.map .ty d.params) d.ret then
                        Dict.insert d.key (List.map (paramWords decls) d.params) acc

                    else
                        acc
                )
                Dict.empty
                defuns
    in
    Set.foldl
        (\key acc ->
            if Dict.member key acc then
                acc

            else
                -- the OVERRIDE: a declared raw-word key keeps the word ABI
                -- whatever its declared RESULT class says.  The arity record
                -- is the width source here (every rawAbi key has one; a
                -- missing entry would be a compile Err at lowerDefun, never a
                -- silent 0-width).
                Dict.insert key
                    (List.repeat (Maybe.withDefault 0 (Dict.get key rawAbiArity)) 1)
                    acc
        )
        bySignature
        rawAbi


{-| (mid-c EMITTER6 F1) THE DECLARED PARAMETER CLASSES, per key: `True` for a
`:val` parameter — a possible heap REFERENCE — and `False` for the scalar
classes (`word`/`int`/`bool`/`float`/`*T`), whose argument slot can only hold a
word the collector neither moves nor frees.

THE CONSUMER is the pointer-read refuse (`Mid.Qbe.Lower`'s `pallocSlotRefusal`):
a frame-free caller that stages an argument for a pointer-reading callee is
refused ONLY at a `:val` position, because only there can the callee's lazy read
of the caller's unscanned slot go stale.  MEASURED (val arm): the literal-word
probe — a fixnum staged for `readw(w : word)` — is a 40-byte boxed fixnum in an
unscanned slot and reads correctly; the same shape with a `val` parameter does
not.  A `struct`/array parameter is `True` (its storage can hold pointers), so
only a KNOWN scalar class narrows the refuse, and a key absent from this table
is all-`:val` at the consumer.
-}
valParamsTable : RtAst.Program -> Dict String (List Bool)
valParamsTable defuns =
    List.foldl
        (\d acc -> Dict.insert d.key (List.map (\p -> isValClass p.ty) d.params) acc)
        Dict.empty
        defuns


isValClass : RtAst.Type -> Bool
isValClass ty =
    case ty of
        RtAst.TWord ->
            False

        RtAst.TBool ->
            False

        RtAst.TFloat ->
            False

        RtAst.TPtr _ ->
            False

        RtAst.TVal ->
            True

        RtAst.TStruct _ ->
            True

        RtAst.TArray _ _ ->
            True


{-| The OR-UNION of two struct-field-class tables: a name either side calls
reference-carrying stays `True`.

WHY NOT `Dict.union`: its bias would answer for whichever module came first,
and two `.mid` modules of one group MAY declare the same struct name with
different fields (the names are FILE-SCOPED, not qualified).  A left-biased
union could therefore DROP a reference and let a stale-pointer program through;
the OR can only ever ADD a refusal.  The reverse collision (two modules, one
name, one of them word-only) costs a loud error on a legal program, which is
the direction a fail-closed table has to err in.
-}
structRefMerge : Dict String Bool -> Dict String Bool -> Dict String Bool
structRefMerge a b =
    Dict.foldl
        (\name ref acc ->
            Dict.insert name (ref || Maybe.withDefault False (Dict.get name acc)) acc
        )
        a
        b


{-| (mid-c F2b) THE PER-DEFUN STRUCT-PARAMETER TABLE: a defun key -> the
STRUCT TYPE NAMES among its parameters, in declaration order.

`structRefTable` answers what a struct may hold; this answers WHICH params of a
defun are structs at all, which the lowerer cannot recover from the Mid.Ir
lowering (a `Binder` carries an id and a name, no type — the same reason
`valParamsTable` exists).  A struct parameter is admissible only in an all-word
signature (Check's J11), so an entry here is always a word-ABI defun.
-}
structParamTable : RtAst.Program -> Dict String (List String)
structParamTable defuns =
    List.foldl
        (\d acc ->
            Dict.insert d.key
                (List.filterMap
                    (\p ->
                        case p.ty of
                            RtAst.TStruct name ->
                                Just name

                            _ ->
                                Nothing
                    )
                    d.params
                )
                acc
        )
        Dict.empty
        defuns


{-| (mid-c G2) THE STRUCT TABLES' PUBLIC NAMES, kept here for the callers that
already spell `Mid.Rt.<name>` (QbeModule, TestMain, `structCopyRefusal`).  THE
BODIES LIVE IN `Mid.RtLang.Check`, beside the ONE layout table they walk
(`structFields`/`fieldWidth`), because the SURFACE lowering needs them too and
`Mid.Rt` imports `Mid.RtLang.LowerToIr` — the reverse import would be a cycle.
Every one of these is a one-line forwarder: a second body here would be the
second layout rule G2 refused (Lower.elm's `structCopyRefusal` note).
-}
structRefTable : List RtAst.Decl -> Dict String Bool
structRefTable decls =
    RtCheck.structRefTable decls


structValFieldWords : List RtAst.Decl -> Dict String (List Int)
structValFieldWords decls =
    RtCheck.structValFieldWords decls


structUnrooted : List RtAst.Decl -> Dict String Bool
structUnrooted decls =
    RtCheck.structUnrooted decls


structUnrootedMerge : Dict String Bool -> Dict String Bool -> Dict String Bool
structUnrootedMerge a b =
    RtCheck.structUnrootedMerge a b


structParamRoots : List RtAst.Decl -> RtAst.Program -> Dict String (List (List Int))
structParamRoots decls defuns =
    RtCheck.structParamRoots decls defuns


{-| THE FLOAT-RESULT SET: the defun keys whose declared result is a raw `float`
and whose parameters are word-class-or-`float`.  Those are C's
`double f(double x, long y)`: word-ABI parameters (`l`, and `d` for the float
ones since DPARAM) and a `d` result, so the lowerer reads this set to give the
result its `d` class in ONE place (`Lower.rawAbiRetSigClass`, which both the
signature and the call site read) and to route a float-result tail/operand
through `rawFltArg` rather than `rawWordArg`.

A `val` anywhere in the parameters keeps a key OUT: that signature is not
word-ABI, so it has no word tail for this set to classify.  A `float`
PARAMETER is admitted (it is a `d` register, never a `val`): it does not change
the RESULT's class, which is all this set is about.
-}
floatRetTable : RtAst.Program -> Set String
floatRetTable defuns =
    List.foldl
        (\d acc ->
            if List.all (\t -> RtAst.wordClassTy t || t == RtAst.TFloat) (List.map .ty d.params) && d.ret == RtAst.TFloat then
                Set.insert d.key acc

            else
                acc
        )
        Set.empty
        defuns


{-| One parameter's width in WORDS: a struct VALUE is its layout size (the
same `sizeof(S)` the checker computes), a `float` parameter is **0** — it is a
`d` REGISTER, so it consumes no word of the parameter list and no frame slot —
and everything else is one word.

The ZERO is the class encoding the call site and the prologue both read
(DPARAM): a width is `0` exactly for the `d` class, so `paramBases` gives it a
register ordinal and no width, `Lower`'s signature gives that ordinal the `d`
class, and the call site passes a float word through `rawFltArg` instead of a
word through `rawWordArg`.  A `float` parameter's ordinal is still its own
(`%a<i>`), so the `l` parameters' register numbers do not move.
-}
paramWords : List RtAst.Decl -> RtAst.Param -> Int
paramWords decls p =
    case p.ty of
        RtAst.TStruct sname ->
            Maybe.withDefault 1 (RtCheck.sizeofStruct decls sname)

        RtAst.TFloat ->
            0

        _ ->
            1


{-| (perf VR3c) The arm splice itself: keep one region kind, drop the other,
blank every dropped line (marker and unkept body alike — a dropped line leaves
its ROW behind, see `loadArm`), and refuse a malformed file loudly.

THE REGIONS ARE THE ONLY TEXT MECHANISM LEFT.  The inline-constant
substitution that used to run HERE, over the lines this function kept, is gone
(width phase 1, sub-phase 2): `VALBYTES` .. `VALBYTES31`, `HDRBYTES`, `RSBIT`
and `FWDBIT` are BUILTINS now (`Ast.WidthConst`), parsed like any other atom
and resolved to the width's value by the LOWERER (`LowerToIr.buildBuiltin`).

WHY THAT MATTERS BEYOND TIDINESS.  A substring rewrite cannot tell code from
prose, so a token that appeared in a COMMENT or a die MESSAGE was rewritten
too — the D9 defect class (ledger #918's two `VALBYTES` inside W64-only text,
#1153's prose fix, and `TestMain`'s `tokenRows` row exist because of it).  The
promoted constant is a parsed name: comments are dropped before it, string
literals are string content, and where it may appear is the checker's word
(arity 0, class `word`).  The substitution's answers are preserved exactly, so
no emit moves: a stride is still the width's literal, and the two bit
constants keep the two-factor PRODUCT they were spelled as in the text (a
folded literal would be a different tree).
-}


-- `spliceArm`'s width axis and its balance counters (see `go`).  The
-- VAL/WORDVAL axis is GONE (VAL-REMOVAL 0.4): the val representation is not in
-- the file any more, so the only choice the splice makes is the width.
type alias SpliceState =
    { widthRegion : Int
    , beganW32 : Int
    , endedW32 : Int
    , beganW64 : Int
    , endedW64 : Int
    }


spliceArm : Int -> String -> Result String String
spliceArm width source =
    let
        beginW32 =
            "// >>> QBE_W32-ONLY"

        endW32 =
            "// <<< QBE_W32-ONLY"

        beginW64 =
            "// >>> QBE_W64-ONLY"

        endW64 =
            "// <<< QBE_W64-ONLY"

        -- 0 = outside every width region, 1 = inside QBE_W32-ONLY, 2 = inside
        -- QBE_W64-ONLY.
        widthKept : Int -> Bool
        widthKept region =
            (region == 1 && width == 32) || (region == 2 && width /= 32)

        -- THE REGION STATE IS ONE RECORD, not eleven parameters: the selfhost's
        -- defunc pass lifts this `let`-bound `go` once per use site and the
        -- lifted defun's arity is params + captures, so eleven params plus the
        -- captures crossed rt_callN's 16-parameter table (`--emit-check`:
        -- `Mid.Rt.go$lift_10 has arity > 16`, measured when the bound WAS 16;
        -- it is 32 now, so the crossing that motivated this can no longer
        -- happen — the shape is kept because one record beats eleven params).
        go : List String -> SpliceState -> List String -> Result String (List String)
        go lines st acc =
            case lines of
                [] ->
                    if st.widthRegion /= 0 then
                        Err "the width-splice regions are UNTERMINATED — refusing to compile a half-spliced runtime"

                    else if st.beganW32 /= st.endedW32 || st.beganW64 /= st.endedW64 then
                        Err "the width-splice regions are UNBALANCED (a begin without its end, or the reverse) — refusing to compile a half-spliced runtime"

                    else
                        Ok (List.reverse acc)

                line :: rest ->
                    if startsAt beginW32 line then
                        go rest { st | widthRegion = 1, beganW32 = st.beganW32 + 1 } ("" :: acc)

                    else if startsAt beginW64 line then
                        go rest { st | widthRegion = 2, beganW64 = st.beganW64 + 1 } ("" :: acc)

                    else if startsAt endW32 line then
                        go rest { st | widthRegion = 0, endedW32 = st.endedW32 + 1 } ("" :: acc)

                    else if startsAt endW64 line then
                        go rest { st | widthRegion = 0, endedW64 = st.endedW64 + 1 } ("" :: acc)

                    else if st.widthRegion == 0 || widthKept st.widthRegion then
                        go rest st (line :: acc)

                    else
                        go rest st ("" :: acc)

        -- a marker is a line whose FIRST NON-SPACE text is the marker (the
        -- regions sit inside indented blocks, so leading whitespace is
        -- expected; a marker anywhere else in a line is prose and is left
        -- alone).
        startsAt : String -> String -> Bool
        startsAt marker line =
            if ByteString.startsWith " " line then
                startsAt marker (ByteString.dropLeft 1 line)

            else if ByteString.startsWith "\t" line then
                startsAt marker (ByteString.dropLeft 1 line)

            else
                ByteString.startsWith marker line

    in
    case
        go (RtAst.splitLines source)
            { widthRegion = 0
            , beganW32 = 0
            , endedW32 = 0
            , beganW64 = 0
            , endedW64 = 0
            }
            []
    of
        Err msg ->
            Err msg

        Ok lines ->
            Ok (ByteString.join "\n" lines)


{-| (perf VR3c; VAL-REMOVAL 0.4) THE WIDTH SPLICE — `loadArm width text`
selects the runtime TEXT for the WORD WIDTH before it is parsed (`width` is 64
or 32).  THE INLINE CONSTANTS ARE NOT ITS BUSINESS ANY MORE (phase 1
sub-phase 2): `VALBYTES`/`HDRBYTES`/`RSBIT`/`FWDBIT` are builtins the lowerer
resolves, so this function moves LINES and nothing else.

IT USED TO SELECT A REPRESENTATION ARM AS WELL, and that axis is gone: the
40-byte {tag,payload} cell is not in the file any more (VAL-REMOVAL 0.3 deleted
its 136 regions), so `wordVal` had no second answer to give and the parameter
went with it.  What it still protects is the WIDTH, which has the same shape and
the same hazard:

    // >>> QBE_W32-ONLY  ..  // <<< QBE_W32-ONLY   (kept at 32)
    // >>> QBE_W64-ONLY  ..  // <<< QBE_W64-ONLY   (kept at 64)

WHY A TEXT SPLICE FOR THE REGIONS.  The remaining regions are lines a width
cannot share: the 4-byte arm's heap reservation, its argv copy, its `copyVals`
seat and the `rt_callw0..15` chain differ in STRUCTURE, not in a number (the
numbers themselves — strides, header, flag bits — became constants in phase 1
sub-phase 2, so they are no longer why a region exists).  Until the region
families convert to `@w32`/`@w64` defun twins (phase 1 sub-phase 3), the two
widths cannot share these bodies: a body serving both would need a layout
VALUE in the surface language, which it does not have.  The splice is the same discipline `run.js` already applies to
the nursery's `QBE_MIDGC_YOUNG-ONLY` region (that one is a BUILD flag and stays
in the driver).

THE SPLICED TEXT KEEPS THE FILE'S ROWS (u12).  The marker lines are dropped and
a region's body is kept only for its own width — but every dropped line is
replaced by an EMPTY line, so row N of the spliced text is row N of
`osier-compiler/runtime.mid` and a rejection rendered from that text names the
row an editor of the file must go to.  Without it the splice shifted every later
line up: MEASURED, a J10 planted at FILE row 3029 rendered `2973|` (56 rows off,
the first drop being the marker at file row 2530), i.e. a caret pointing at the
wrong site — the failure class this arc exists to remove.  `run.js`'s
`spliceMidRegion` (the nursery build flag) carries the same rule.

A region that is unterminated or unbalanced is a LOUD refusal: a half-spliced
runtime would link cleanly and read the wrong bytes.  The marker text and the
die messages inside the regions must also be ASCII — the surface language
rejects a non-ASCII byte in a string literal, which is how a twin that would
have compiled at one width only is caught at the parse instead of at run time.
-}
loadArm : Int -> String -> Result String Runtime
loadArm width source =
    loadArmParts width [ { name = runtimeFile, text = source } ]


{-| ONE PART of a runtime module (mid-c modules S3): the file name a
rejection names, and the text as it sits on disk — UNSPLICED, because the
width splice runs per part and a width region may not span a cut.

TWO PARTS, ONE MODULE, ONE HEADER.  The first part carries the module's front
(`module Rt`, the export block, the declarations); the parts after it are
headerless FRAGMENTS of the same module — the `apply-census.mid` idiom, which
is this language's existing shape for "more defuns of a module already
opened".  Not a style choice: the union must BE the module text (one header,
first), so a second `module Rt` line would be a parse error.  What a part may
not do is claim a DIFFERENT module name — `mergeParts` refuses that, naming
the file that disagreed.
-}
type alias RuntimePart =
    { name : String
    , text : String
    }


-- a part AFTER the splice: the text its AST was parsed from (row for row the
-- part's own rows — the splice blanks dropped lines, u12 — so a rejection
-- rendered from it names a row an editor of that file can go to) and the parse.
type alias ParsedPart =
    { name : String
    , text : String
    , module_ : RtAst.Module
    }


{-| THE RUNTIME AS A LIST OF PARTS (mid-c modules S3): each part is spliced
for the width on its OWN, parsed on its OWN, and then UNIONED into the one
`Module` the module-level judgments read.

WHERE THE SPLIT IS DRAWN IN THE JUDGMENTS, and why it is there:

  * the UNION sees `checkExportsMidc` (an export line may sit in a part other
    than its defun's), `keyCheck`, `guardCheck` (a `@x`/`@!x` pair split
    across two parts still has exactly one active variant), `declCheck` (a
    defun in part B may name a struct declared in part A), `floatRetTable`,
    `abiTable` and the four rooting tables — every table is the union's;
  * the PARTS see the body check and the lower.  The check runs with the
    union's `Env` (so a cross-part call typechecks) and the PART's text (so
    the span is part-relative); the lower runs per part with the union's decls
    and float-return set, and `lowerAll`'s inputs are per-defun pure, so the
    trees are the same trees.
  * THE EMIT IS BYTE-IDENTICAL BY CONSTRUCTION: `activeSurf` pairs the
    concatenated (ast, lowered) lists positionally, both concatenated in PART
    ORDER, and `spliceSurface` emits in the DSL lists' order with the appends
    in key order — neither of which is the file's order.  The corpus is the
    proof; this paragraph is the argument.
-}
loadArmParts : Int -> List RuntimePart -> Result String Runtime
loadArmParts width parts =
    case parts of
        [] ->
            Err (withOwnRuntimeNote "no runtime parts: the runtime is a LIST of files and this load was given none")

        _ ->
            case parseParts width parts of
                Err msg ->
                    Err msg

                Ok parsed ->
                    loadParts width parsed


-- splice, then parse, each part — the part's NAME on either refusal (a
-- half-spliced or unparsable PART is osier's own defect, so the own-runtime
-- note rides above it like every other runtime-lane failure).
parseParts : Int -> List RuntimePart -> Result String (List ParsedPart)
parseParts width parts =
    case parts of
        [] ->
            Ok []

        p :: rest ->
            case parsePart width p of
                Err msg ->
                    Err msg

                Ok parsed ->
                    Result.map (\more -> parsed :: more) (parseParts width rest)


parsePart : Int -> RuntimePart -> Result String ParsedPart
parsePart width part =
    case spliceArm width part.text of
        Err msg ->
            Err (withOwnRuntimeNote (part.name ++ ": " ++ msg))

        Ok text ->
            case Mid.RtLang.Parse.parseModule text of
                -- THE PARSE EXIT, part-relative: the parser renders the
                -- POSITION as the banner's path (U6), and the lane prefixes
                -- the part's name onto it.
                Err rendered ->
                    Err (withOwnRuntimeNote (namePayload part.name rendered))

                Ok module_ ->
                    Ok { name = part.name, text = text, module_ = module_ }


{-| THE UNION: the parts as ONE `Module`.  Concatenating in part order is what
makes the union the same module the one-file text was — the parts are a
PARTITION of it, so `source` is the file's exact bytes and a part-1 row is
still that row of `runtime.mid`.

The header name is the parts': the first part that has one decides, and a
later part naming a DIFFERENT module is refused (two modules' defuns under one
key namespace would be a silent collision, and `keyCheck` would see only the
result of the merge).
-}
mergeParts : List ParsedPart -> Result String RtAst.Module
mergeParts parsed =
    case partsHeaderName parsed of
        Err msg ->
            Err msg

        Ok name ->
            Ok
                { header =
                    { name = name
                    , exports = List.concat (List.map (\p -> p.module_.header.exports) parsed)
                    }
                , typeExports = List.concat (List.map (\p -> p.module_.typeExports) parsed)
                , typeModules =
                    List.foldl (\p acc -> Dict.union p.module_.typeModules acc) Dict.empty parsed
                , decls = List.concat (List.map (\p -> p.module_.decls) parsed)
                , defuns = List.concat (List.map (\p -> p.module_.defuns) parsed)
                , source = ByteString.join "" (List.map .text parsed)
                }


partsHeaderName : List ParsedPart -> Result String (Maybe String)
partsHeaderName parsed =
    case List.filterMap (\p -> p.module_.header.name) parsed of
        [] ->
            Ok Nothing

        first :: rest ->
            case List.filter (\n -> n /= first) rest of
                [] ->
                    Ok (Just first)

                other :: _ ->
                    Err
                        ("the runtime parts disagree about the module name: one is '"
                            ++ first
                            ++ "' and another is '"
                            ++ other
                            ++ "'"
                        )


loadParts : Int -> List ParsedPart -> Result String Runtime
loadParts width parsed =
    case mergeParts parsed of
        Err msg ->
            Err (withOwnRuntimeNote msg)

        Ok module_ ->
            let
                -- the defun list (the header rides beside it, never lowered).
                -- THE UNION's: every table below and every module-level
                -- judgment reads this list, and the position pairing
                -- (`activeSurf`) pairs it against the parts' lowered lists
                -- concatenated in the SAME part order.
                ast =
                    module_.defuns

                -- the parts as `Check`'s input: each one's SPLICED text (so a
                -- rejection's row is that file's row) and its own defuns.
                partChecks =
                    List.map
                        (\p -> { name = p.name, text = p.text, defuns = p.module_.defuns })
                        parsed

                -- the module's FRONT: the export block and the declarations
                -- live in the part that opens the module (the grammar puts
                -- them there), and an export rejection has no span (see
                -- `Check.checkExportsMidc`), so the banner's PATH is the only
                -- thing that needs naming.
                frontName =
                    case parsed of
                        p :: _ ->
                            p.name

                        [] ->
                            runtimeFile

                frontText =
                    partText frontName parsed

                header =
                    module_.header

                -- the surface AST's declared shapes: arity + the mid-c
                -- parameter classes and result the emitted signature is built
                -- from, guard variants included (they share one key and never
                -- differ — TestMain's T7 flag-stable row pins that).
                surfaceShapes =
                    List.map
                        (\d ->
                            ( d.key
                            , { arity = List.length d.params
                              , types = Just ( List.map .ty d.params, d.ret )
                              }
                            )
                        )
                        ast

                -- the module's key -> declared shape map (surface defuns UNION
                -- DSL seats) — the key agreement's known set AND the typed
                -- table's arity-only fallback source.  The DSL entries come
                -- LAST in the `fromList` fold, so for a key defined on BOTH
                -- sides the DSL arity wins (a drift is a TestMain FAIL).  A DSL
                -- seat's `Mid.Ir` binders carry no class, so its `types` is
                -- `Nothing` and the export judgment compares its arity only.
                moduleShapes =
                    Dict.fromList
                        (surfaceShapes
                            ++ List.map (\d -> ( d.key, { arity = lamArity d, types = Nothing } ))
                                (primDefuns True True True ++ helperDefuns True ++ gcProgram)
                        )

                -- the export block, keyed — the typed extern table's declared
                -- half (M2, plan.md §2.5).  Nothing in M2 CONSUMES a declared
                -- Osier type beyond J2's projection (Check.project) — the table
                -- is emit-inert otherwise.  `exportedTypes` below is this same
                -- dict, exposed as a record field: it is the PRIVACY BOUNDARY
                -- for the USER lane (M3fix) — a user `.mid` may `call` only the
                -- runtime's EXPORTED keys (unexported defuns are module-private,
                -- per the runtime.mid header), never the whole `externTypes`.
                exportedSigs =
                    Dict.fromList (List.map (\e -> ( e.key, e.sig )) header.exports)

                -- THE TYPED EXTERN TABLE (M2): every module key maps to an
                -- `ExportSig`.  An EXPORTED key carries its DECLARED signature
                -- (params + result in Osier type syntax, plus the `!io`/taint
                -- markers); an unexported key carries the arity-only fallback
                -- `val -> .. -> val` (today's all-`:val` extern seat, spelled
                -- as a type).  J2 uses the declared types where they exist and
                -- falls back to arity-only where they do not — exactly the
                -- brief's contract.
                externTypes =
                    Dict.map
                        (\key decl ->
                            case Dict.get key exportedSigs of
                                Just sig ->
                                    sig

                                Nothing ->
                                    { ty = RtAst.valArity decl.arity
                                    , effects = []
                                    , taint = False
                                    }
                        )
                        moduleShapes

                -- the ACTIVE surface defuns for one flag combo, keyed for the
                -- splice.  Parse is the per-process `ast` above; check and
                -- lower run here (flag-dependent).  DECL-CARRYING (midlang-u5):
                -- `lowerModule` threads the file's `struct`/`enum` decls into the
                -- lowering state, which the field/index arms read — without them
                -- runtime.mid's `region->f` accesses cannot lower at all.  For a
                -- decl-less module the two entries are the same function
                -- (`lowerAll decls [] defuns`, decls = []).
                surf flags =
                    -- THE RUNTIME LANE'S EXIT (U10): the RECORD is rendered
                    -- HERE with the PART's name in the banner and the
                    -- own-runtime Note above it, because this is the lane that
                    -- runs osier's OWN source.  `Check.checkModule` (the
                    -- string door) renders the same record as `Rt.mid` —
                    -- runtime.mid's HEADER name, which is all the checker
                    -- knows about a file — so the lane takes the record and
                    -- names the file itself.
                    --
                    -- PART-AWARE (S3): the judgment runs over the UNION and
                    -- says which part its rejection is in; the render uses
                    -- THAT part's text, so the row is a row of that file.
                    case RtCheck.checkModulePartsMidc externTypes flags False partChecks module_ of
                        Err ( partName, e ) ->
                            Err (renderRuntimeIn partName (partText partName parsed) e)

                        Ok () ->
                            case lowerParts width module_ partChecks of
                                Err ( partName, e ) ->
                                    Err (renderRuntimeIn partName (partText partName parsed) e)

                                Ok lowered ->
                                    Ok (activeSurf flags (List.map2 Tuple.pair ast lowered))

                -- THE WHOLE SPLICE (T18): ONE `surf` evaluation per call (the
                -- compile path runs this twice per compile — QbeModule's
                -- injection and `allocating`'s fixed point — exactly as before
                -- the move), spliced over the UNION of the three DSL lists and
                -- split back into the two halves the injection consumes.  The
                -- split is `List.partition` by the gc key set — MEASURED STABLE
                -- (elm/core 1.0.5: foldr + cons, original order preserved on
                -- both sides), which keeps the gc half in `gcProgram`'s exact
                -- list order (order is .ssa bytes).  No gc key exists outside
                -- `gcProgram` and no prim/helper key inside it.  T25: an
                -- APPENDED key is never in `gcKeys`, so every appended defun
                -- lands at the END of the prim half and `programGc`'s output is
                -- byte-identical to the pre-T25 gc half.
                programPair consArr rec eqPtrFast =
                    let
                        gcKeys =
                            Set.fromList (List.map .key gcProgram)
                    in
                    surf (activeFlags consArr rec eqPtrFast width)
                        |> Result.andThen
                            (\surface ->
                                spliceSurface surface
                                    (primDefuns consArr rec eqPtrFast
                                        ++ helperDefuns rec
                                        ++ gcProgram
                                    )
                            )
                        |> Result.map
                            (\spliced ->
                                let
                                    ( gcHalf, primHalf ) =
                                        List.partition (\d -> Set.member d.key gcKeys) spliced
                                in
                                ( primHalf, gcHalf )
                            )

                -- the PRIM/HELPER half of the splice (the same list `program`
                -- always returned).
                program consArr rec eqPtrFast =
                    Result.map Tuple.first (programPair consArr rec eqPtrFast)

                -- the GC half of the splice (T18): `gcProgram` with any
                -- surface-migrated collector defuns replaced at their list
                -- positions.  Emitted by QbeModule only under QBE_MIDGC=1.
                programGc consArr rec eqPtrFast =
                    Result.map Tuple.second (programPair consArr rec eqPtrFast)

                -- the Rt defuns whose execution can reach a GC SAFEPOINT (the
                -- lean ABI's frame decision; see the walkers below).  Computed
                -- over the default program (consArr/rec/eqPtrFast = True — the
                -- cons representation and the eq fast path do not change which
                -- defuns allocate) and the `direct` walker + the `rtDeps` fixed
                -- point.  T18: the gc half is the SPLICED half (the surface
                -- bodies are the live trees).
                allocating =
                    let
                        rtProgram =
                            case programPair True True True of
                                Ok ( primHalf, gcHalf ) ->
                                    primHalf ++ gcHalf

                                Err _ ->
                                    -- UNREACHABLE on a live compile (T7):
                                    -- `programPair`'s Err aborts the compile in
                                    -- Mid.QbeModule's injection before Lower/
                                    -- classification could read this set.
                                    []

                        -- same hoist as keepRtDependencies': the fold step
                        -- runs 226 defuns x the fixed-point passes, and every
                        -- one of those references would rebuild the Dict.
                        deps1 =
                            rtDeps

                        -- THE SEATS ARE A SEPARATE GROWTH SOURCE (perf
                        -- word-arm-records H1 FIX).  A defun that CALLS an
                        -- allocation seat can collect, so it must join; the
                        -- seats THEMSELVES must not (see `allocationSeats`).
                        seats =
                            Set.fromList allocationSeats

                        seatDeps1 =
                            Dict.fromList allocSeatDeps

                        -- fixed point: k allocates iff k has a DIRECT
                        -- safepoint or any rtDeps edge of k lands in the set.
                        grow : Set String -> Set String
                        grow acc =
                            let
                                new =
                                    List.foldl
                                        (\d set ->
                                            let
                                                deps =
                                                    Maybe.withDefault [] (Dict.get d.key deps1)
                                                        ++ Maybe.withDefault [] (Dict.get d.key seatDeps1)
                                            in
                                            if List.any (\dep -> Set.member dep set || Set.member dep seats) deps then
                                                Set.insert d.key set

                                            else
                                                set
                                        )
                                        acc
                                        rtProgram
                            in
                            if Set.size new == Set.size acc then
                                acc

                            else
                                grow new
                    in
                    -- THE ARM ARGUMENT IS `True` (the word arm): the val arm is
                    -- gone (VAL-REMOVAL 0.4), so the classifier's answer cannot
                    -- depend on which arm the TEXT was spliced for.  The
                    -- parameter stays because every branch below still states
                    -- both answers; only the word one is reachable.
                    grow (Set.fromList (List.filter (directArm True) rtProgram |> List.map .key))
            in
            case RtCheck.checkExportsMidc header.exports moduleShapes of
                -- U13: the RECORD, rendered — banner (`runtime.mid`), the law,
                -- the `Hint:` line U8 wrote into it, and the own-runtime Note
                -- above the banner.  U10 could only propagate the STRING here
                -- (Check exposed `checkExports` alone), which flattened the
                -- record to `EXPORT: <rule>`: no banner, no file, no hint.
                Err e ->
                    Err (renderRuntimeIn frontName frontText e)

                Ok () ->
                    Ok
                        { parsedSource = Ok ast
                        , header = header
                        , wordWidth = width
                        , surf = surf
                        , program = program
                        , programGc = programGc
                        , programPair = programPair
                        , externTypes = externTypes
                        , exportedTypes = exportedSigs
                        , typeExports = module_.typeExports
                        , decls = module_.decls
                        , allocating = allocating
                        , direct = directArm True
                        , abi = abiTable module_.decls ast
                        , floatRet = floatRetTable ast
                        , valParams = valParamsTable ast
                        , structRef = structRefTable module_.decls
                        , structParam = structParamTable ast
                        , structUnrooted = structUnrooted module_.decls
                        , structParamRoots = structParamRoots module_.decls ast
                        , hosted = List.any (\d -> d.key == "Rt.hostRun") ast

                        -- (apply-dispatch U0) THE APPLY-SITE CENSUS'S WITNESS.
                        -- The knob's carrier is the TEXT: the drivers append
                        -- osier-compiler/apply-census.mid to runtime.mid when
                        -- QBE_APPLY_CENSUS=1, so the parsed program either
                        -- defines `Rt.censApplySite` or it does not.  The test
                        -- is STRUCTURAL for the same reason `hosted`'s is: the
                        -- selfhost lane's Prelude has no `String.contains`, and
                        -- the defun's absence is the stronger fact anyway (a
                        -- raw-text reader — TestMain — sees the unappended
                        -- runtime.mid and therefore reads OFF).
                        , applyCensus = List.any (\d -> d.key == "Rt.censApplySite") ast
                        , parts = List.map .name parsed
                        }


-- ================= THE PER-PART BODY CHECK AND LOWER (S3) =================


{-| Lower every part with the UNION's decls and float-return set, and say
which part a rejection is in.

`acc = []` per part, so each part's lowered list is part-relative and the
concatenation below is in PART ORDER — the same order `ast` (the union's
defuns) concatenates in, which is what keeps `activeSurf`'s positional pairing
aligned.  A drift there is loud (`spliceSurface` refuses a key mismatch), but
the alignment is by construction: both sides are `concat` over the same list.
-}
lowerParts : Int -> RtAst.Module -> List RtCheck.PartCheck -> Result ( String, MidErr.MidcError ) (List Defun)
lowerParts width module_ parts =
    let
        -- ONCE for the union: a `-> float` defun in part A called from part B
        -- must be in the set (it is the callee's class, not the part's).
        floatRet =
            Mid.RtLang.LowerToIr.floatRetTable module_.defuns
    in
    case parts of
        [] ->
            Ok []

        p :: rest ->
            case Mid.RtLang.LowerToIr.lowerAll width module_.decls floatRet [] p.defuns of
                Err e ->
                    Err ( p.name, e )

                Ok lowered ->
                    Result.map (\more -> List.append lowered more) (lowerParts width module_ rest)


{-| The SPLICED text of a named part — what a rejection's row is a row OF.
`""` for a name no part carries (unreachable: the name came from a part), so
a renderer asking for a part that is not in the list degrades to a payload
without a snippet rather than to a wrong file's rows.
-}
partText : String -> List ParsedPart -> String
partText name parsed =
    case List.filter (\p -> p.name == name) parsed of
        p :: _ ->
            p.text

        [] ->
            ""


-- ===================== THE LANES' FILE NAMES (U10) =====================


{-| The RUNTIME lane's file name.  A CONSTANT, not a parameter: the lane is
`load`/`loadArm`, whose text comes from osier-compiler/runtime.mid by contract
(this module's header: the text arrives as `load`'s argument, never from a
compiled-in blob), so there is exactly one file this lane can be reading.
-}
runtimeFile : String
runtimeFile =
    "runtime.mid"


{-| The RUNTIME's module HEADER name — the `module Rt` line's name, as a
CONSTANT for the one reader that must know it without holding the text:
`Mid.QbeModule` prepends the runtime to the user group as a member named `Rt`,
so the resolver's qualified names (`Rt.Region`), the J11 message split and the
`export type` validation all agree with the header by construction rather than
by a copied literal.

It is also why the user lane RESERVES the name: a user `.mid` named `Rt` has all
its keys in the `Rt.*` namespace and is refused by `QbeModule.userCollisions`
before any program can depend on the overlap.
-}
runtimeModuleName : String
runtimeModuleName =
    "Rt"


{-| plan-b's OWN-RUNTIME NOTE — the line the runtime lane puts ABOVE any
rejection it reports.

Why a line of its own rather than the record's `hint`: the note is about WHO
OWNS the failure, not about how to fix it, and it must ride payloads that never
became a `MidcError` at all (the arm-splice refusal, the parse payload's
banner re-slot).  Above the banner, because the reader's first move on a broken
runtime.mid is to look for their own program's mistake — the note answers
before they start looking.
-}
ownRuntimeNote : String
ownRuntimeNote =
    "Note: this error is in osier's own runtime (runtime.mid), not in your program — please report it"


{-| The runtime lane's own-runtime frame around a payload that has no banner of
its own (the splice refusal, a parse payload's re-slotted banner).

NOT used for a `MidcError` the lane renders: `renderRuntimeIn` below puts the
note above the record's own banner, which is what the export judgment gets
since U13.
-}
withOwnRuntimeNote : String -> String
withOwnRuntimeNote payload =
    ownRuntimeNote ++ "\n" ++ payload


{-| A structured Mid-c rejection as the RUNTIME lane prints it: the own-runtime
Note above the banner, `name` in the banner's path, and the snippet quoting
`text` — the text the part's AST was actually parsed from, i.e. the SPLICED
part text.  Its row numbers ARE rows of the committed FILE because both
splices (this module's `spliceArm` and `run.js`'s nursery `spliceMidRegion`)
blank a dropped line instead of removing it (u12).  A splice that dropped
lines outright would render a row an editor of the file cannot find: MEASURED
before the fix, a break at file row 3029 printed `2973|`.

THE PART'S OWN TEXT, NOT THE UNION's (S3): a runtime that arrived as parts has
each part parsed on its own, so a span is a row of THAT part and every
rejection names the file an editor opens.  A union render would name a row of a
merged text no file has — the same u12 failure one level up.
-}
renderRuntimeIn : String -> String -> MidErr.MidcError -> String
renderRuntimeIn name text e =
    withOwnRuntimeNote (MidErr.render { source = text, path = name } e)


{-| Put the LANE's file name on a payload `Mid.RtLang.Parse` already rendered.

`Parse`'s entry points return the RENDERED `SYNTAX PROBLEM` and are TEXT-ONLY:
the banner's PATH slot therefore carries the position (`row:col`) and no file
name (U6's decision, Parse.elm:4240-4260).  The lane is the only place that
knows which file the text came from, so it PREFIXES it — `<file>:<row>:<col>` —
which keeps the position (it exists nowhere else in that payload) and names the
file.  This is a re-slot, NOT a re-render: `Parse` does not hand its
`MidcError` out, and rebuilding the rule/snippet here would be a second
renderer.  The edit is safe by construction: the renderer's banner is
`"-- " ++ title ++ " " ++ dashes ++ " " ++ path` (Error.elm's `banner`), so the
PATH is the LAST space-delimited field of line 1.  The dash run keeps the
length it was rendered with, so naming a file pushes the banner past
`lineWidth` by the name's length — the renderer's own long-path behaviour
(`banner` never wraps, it clamps the dashes at 1), and re-sizing the dashes
here would mean re-deriving the renderer's formula in the lane.  A payload with
no banner (a bare string) passes through untouched.
-}
namePayload : String -> String -> String
namePayload file rendered =
    case RtAst.splitLines rendered of
        banner :: rest ->
            if ByteString.startsWith "-- " banner then
                let
                    cut =
                        lastSpaceIndex banner

                    renamed =
                        ByteString.slice 0 cut banner
                            ++ " "
                            ++ file
                            ++ ":"
                            ++ ByteString.slice (cut + 1) (ByteString.length banner) banner
                in
                ByteString.join "\n" (renamed :: rest)

            else
                rendered

        [] ->
            rendered


{-| The index of the last space in a string (0 when there is none — the
degenerate banner then gets the file name in front of the whole line rather
than crashing; no rendered banner can reach that, since `banner` always emits
the two separators).
-}
lastSpaceIndex : String -> Int
lastSpaceIndex s =
    let
        go : Int -> Int
        go i =
            if i <= 0 then
                0

            else if ByteString.slice i (i + 1) s == " " then
                i

            else
                go (i - 1)
    in
    go (ByteString.length s - 1)


{-| The USER lane's file name: `<HeaderName>.mid` — plan-b's spelling, and
unambiguous because the header name is MANDATORY for a user module
(`parseUserModule` rejects the headerless form) and it is the namespace every
key is qualified by.

A file whose header the PARSER could not read cannot hand its name back, so the
scan below reconstructs it from the text (see `headerName`).  When even that
finds nothing, the LANE's name is used: a made-up filename would be a lie, and
"the user lane" is what is actually known.
-}
userFile : String -> String
userFile source =
    case headerName source of
        Just name ->
            name ++ ".mid"

        Nothing ->
            "user.mid"


{-| The module name of a `.mid` whose PARSE FAILED — the one case where the
name cannot be taken from the parsed header.

The reconstruction is a LINE scan for the header, and it is sound because the
grammar gives the word `module` no other role: the header is `module <ident>`
as a top-level construct (`Parse.moduleNameLine`, entered by peeking that exact
token), comments begin `//` (so a comment line's first token is never
`module`), and no expression or statement begins with it.  The scan STOPS at
the first other top-level construct (`defun`/`export`/`struct`/`enum`/`extern`),
because the header is the FIRST construct a module may carry — so a broken
headerless file whose body happens to contain a line starting with `module` is
NOT named after that line.  INTERPRETATION, not a measurement of every possible
text: a miss degrades to the lane's name (`userFile`) rather than to a wrong
filename.
-}
headerName : String -> Maybe String
headerName source =
    let
        go lines =
            case lines of
                [] ->
                    Nothing

                line :: rest ->
                    case headerNameIn line of
                        Just name ->
                            Just name

                        Nothing ->
                            if startsTopLevel line then
                                Nothing

                            else
                                go rest
    in
    go (RtAst.splitLines source)


{-| Does this line open one of the module's other top-level constructs?  (The
header, when there is one, comes before all of them.)
-}
startsTopLevel : String -> Bool
startsTopLevel line =
    let
        body =
            dropLeadingSpace line

        kw word =
            ByteString.startsWith (word ++ " ") body || ByteString.startsWith (word ++ "\t") body
    in
    kw "defun" || kw "export" || kw "struct" || kw "enum" || kw "extern"


headerNameIn : String -> Maybe String
headerNameIn line =
    let
        body =
            dropLeadingSpace line
    in
    if ByteString.startsWith "module " body || ByteString.startsWith "module\t" body then
        let
            name =
                firstWord (ByteString.dropLeft 7 body)
        in
        if name == "" then
            Nothing

        else
            Just name

    else
        Nothing


dropLeadingSpace : String -> String
dropLeadingSpace s =
    if ByteString.startsWith " " s || ByteString.startsWith "\t" s then
        dropLeadingSpace (ByteString.dropLeft 1 s)

    else
        s


{-| The text up to the first space or tab (the module name is one identifier —
`Parse.moduleName` is `surfaceName`, no dots, no spaces).
-}
firstWord : String -> String
firstWord s =
    let
        go : Int -> Int
        go i =
            if i >= ByteString.length s then
                i

            else if ByteString.slice i (i + 1) s == " " || ByteString.slice i (i + 1) s == "\t" then
                i

            else
                go (i + 1)
    in
    ByteString.slice 0 (go 0) s


-- ============================ USER .mid modules (M3) ============================


{-| One user `.mid` module, checked and lowered (M3).  `name` is the module
header's name — the namespace every key is qualified by; `exports` the
export block (the declared types M4 checks against); `defuns` the
LOWERED Mid.Ir defuns, keyed `<name>.<fn>`, ready to be appended to the
program by the caller (QbeModule) through the SAME splice path the
runtime uses (T25's ADD arm — a user key has no DSL position).  `abi` is the
module's B6 word-ABI table (`abiTable` over the module's own decls + defuns):
the caller unions it into the runtime's, so a user defun with an all-word
signature lowers with the word ABI — which is what makes a `.mid` able to
write the collector's word helpers.  `floatRet` is the module's own
`floatRetTable` for the same reason: a user defun that returns a raw `float`
must reach the lowerer with its `d` class, and the caller unions that set too.
-}
type alias UserModule =
    { name : String
    , exports : List RtAst.Export
    , defuns : List Defun
    , abi : Dict String (List Int)
    , floatRet : Set String
    , valParams : Dict String (List Bool)
    , structRef : Dict String Bool
    , structParam : Dict String (List String)
    , structUnrooted : Dict String Bool
    , structParamRoots : Dict String (List (List Int))
    }


{-| A PARSED (not yet checked/lowered) user `.mid`: the namespace-qualified
name, the export block, the file-scoped `struct`/`enum` decls, the defun
AST, and the EXACT text the module was parsed from (verbatim — it rides
out so `checkLowerUserModule` can put it on the `Ast.Module` it builds,
which is what a later diagnostic quotes a snippet from).  A RECORD rather
than a tuple (A2: Elm caps tuples at 3) so the DECLS ride through — before
A2 the parse result was a `(name, exports, ast)` 3-tuple that silently
DROPPED `module_.decls`, so a user `.mid` carrying a `struct` declaration
parsed it into nothing before the checker.

`typeExports`/`typeModules` are the cross-module TYPE-IMPORT half
(handoff-midc-xmod-types P2): the module's own `export type` lines, and the
group's export table `Mid.QbeModule`'s resolver fills in for the checker's
J11 message split.  `decls` is the module's OWN declarations at the parse
exit; the resolver REPLACES it with `own ++ injected` before the check, so
every consumer downstream (the checker's tables, the lowerer's offsets and
the five QBE rooting tables) reads the effective declarations.
-}
type alias ParsedUserModule =
    { name : String
    , exports : List RtAst.Export
    , typeExports : List String
    , typeModules : Dict String (List String)
    , decls : List RtAst.Decl
    , ast : RtAst.Program
    , source : String
    }


{-| Parse a USER `.mid` module and enforce the NAMESPACE RULE (the module
NAME from the header qualifies every key): a user module must carry a
`module Name` header, and every defun/export key must be spelled
`Name.<fn>`.  The `Rt.*`-only shape check lives in `Check.keyCheck`
(generalized M3); THIS is the ownership half — the prefix must be the
module's OWN name, so two modules can never silently share a key through
a typo'd prefix.  Returns the parsed name/exports/DECLS/ast for the caller to
build the cross-module extern table before the check+lower pass.
-}
parseUserModule : String -> Result String ParsedUserModule
parseUserModule source =
    let
        -- THE LANE'S FILE NAME (U10) — `<HeaderName>.mid`, or the lane's own
        -- name when the text carries no header line to read it from.  See
        -- `userFile`.
        file =
            userFile source
    in
    case Mid.RtLang.Parse.parseModule source of
        -- THE USER LANE'S PARSE EXIT (U10): the parser renders the SYNTAX
        -- PROBLEM and knows only the POSITION, so the lane prefixes the name it
        -- reconstructed from the text — `<Name>.mid:<row>:<col>`.
        Err rendered ->
            Err (namePayload file rendered)

        Ok module_ ->
            case module_.header.name of
                Nothing ->
                    -- no header came back, so `file` is the LANE's name here
                    -- (`userFile`'s fallback): a `.mid` that never declared a
                    -- namespace is exactly the file this lane cannot name.
                    Err (MidErr.render { source = source, path = file } noHeaderError)

                Just name ->
                    let
                        -- THE PARSED HEADER IS THE TRUTH for the banner path —
                        -- `userFile`'s scan exists only for the parse failure
                        -- above, where no header came back.
                        renderNamed =
                            MidErr.render { source = source, path = name ++ ".mid" }
                    in
                    case firstKeyNotPrefixed name (List.map .key module_.defuns) of
                        Just bad ->
                            Err (renderNamed (namespaceError name bad))

                        Nothing ->
                            case firstKeyNotPrefixed name (List.map .key module_.header.exports) of
                                Just bad ->
                                    Err (renderNamed (namespaceError name bad))

                                Nothing ->
                                    -- A2: the file-scoped `struct`/`enum`
                                    -- decls ride out WITH the name/exports/ast
                                    -- — the user lane used to drop them here, so
                                    -- a user `.mid` that declared a struct
                                    -- parsed it into nothing before the checker.
                                    Ok
                                        { name = name
                                        , exports = module_.header.exports
                                        , typeExports = module_.typeExports
                                        , typeModules = Dict.empty
                                        , decls = module_.decls
                                        , ast = module_.defuns
                                        , source = source
                                        }


{-| Check + lower a PARSED user module against the given extern table, at a
WORD WIDTH — the SAME decl-carrying pipeline as `runtime.mid` (`Check.checkExports` ->
`Check.checkModuleMidc` -> `LowerToIr.lowerModule`; A2 fixed this — the user lane
used to call the DECL-LESS `checkProgram`/`lowerProgram`, so a user `.mid`
carrying `struct`/`enum` declarations had them dropped), with the runtime's
own `surf` path.  `externs`
is the typed extern table the module's `call` sites resolve against: the
caller (QbeModule) supplies the runtime's EXPORTED keys (`exportedTypes` — the
M3fix privacy boundary) UNION every group user module's exports, so a user
module may `call Rt.<exported>` or another user module's exported defun at the
CHECKER (J2).

THE FLAG SET IS THE WIDTH'S (width phase 1, sub-phase 1): `[ widthFlag width ]`,
nothing else.  The runtime's BUILD switches (consArr/rec/eqPtrFast) stay
absent — they are the runtime's internals — while the target's width is the
compile's, so a user `.mid` may write a `@w32`/`@w64` twin pair and the
checker's J8 selects the one the driver's `QBE_WORDWIDTH` made live.  The
SELECTION is also PRUNED here (`activeSurf`'s predicate, in list order):
`lowerModule` lowers every parsed defun, so without the prune a twin pair
reaches the collision check as two defuns of one key and the GROUP is refused
— MEASURED with the prune removed: `err -- NAMING PROBLEM / key
'WidthSel.probe' is defined by two modules / -- NS`.  The prune is thus what
makes a width twin LEGAL, not what saves it from a silent pick.
-}
checkLowerUserModuleAt : Int -> Dict String RtAst.ExportSig -> ParsedUserModule -> Result String UserModule
checkLowerUserModuleAt width externs parsed =
    let
        flags =
            [ widthFlag width ]

        shapes =
            Dict.fromList
                (List.map
                    (\d ->
                        ( d.key
                        , { arity = List.length d.params
                          , types = Just ( List.map .ty d.params, d.ret )
                          }
                        )
                    )
                    parsed.ast
                )

        -- A2: a decl-carrying MODULE record — the SAME `Check.checkModuleMidc`
        -- the runtime lane uses, so a user `.mid`'s struct/enum decls reach
        -- the checker (J11/J14) and the lowerer (the field/index table).
        --
        -- THE SOURCE TEXT: `ParsedUserModule.source` is the text the parse
        -- consumed and this record COPIES it, so the two cannot disagree —
        -- the parsed one is the carrier across the parse/check split and this
        -- one is the same string, which is what makes rendering a snippet from
        -- either of them the same act.
        module_ =
            { header = { name = Just parsed.name, exports = parsed.exports }
            , typeExports = parsed.typeExports
            , typeModules = parsed.typeModules
            , decls = parsed.decls
            , defuns = parsed.ast
            , source = parsed.source
            }

        -- THE USER LANE'S EXIT (U10): every rejection renders with the file's
        -- own name in the banner and the module text for the snippet.  The
        -- header name is MANDATORY for a user module (`parseUserModule` rejects
        -- the headerless form), so `<HeaderName>.mid` is the module's
        -- namespace, not an invented path.
        renderErr =
            MidErr.render { source = parsed.source, path = parsed.name ++ ".mid" }
    in
    -- U13: the export judgment rendered as a RECORD, with this lane's own
    -- file name in the banner and the `Hint:` line U8 wrote into it.  It was
    -- the one family a USER hits directly and the only one rendered as a bare
    -- one-liner (`EXPORT: <rule>` — no banner, no file, no hint), because
    -- `Check.elm` exposed only the string adapter.
    RtCheck.checkExportsMidc parsed.exports shapes
        |> Result.mapError renderErr
        |> Result.andThen
            (\_ ->
                RtCheck.checkModuleMidc externs flags True module_ |> Result.mapError renderErr
            )
        |> Result.andThen (\_ -> Mid.RtLang.LowerToIr.lowerModuleAt width module_ |> Result.mapError renderErr)
        |> Result.map
            (\lowered ->
                let
                    -- J8's selection, PRUNED (see the doc above): the active
                    -- surface defun paired with its lowered body. The tables
                    -- below read the SAME list, so an inactive twin
                    -- contributes no ABI class either (a width twin's
                    -- parameter class CAN differ — that is the point).
                    active =
                        List.filter
                            (\( a, _ ) -> RtCheck.guardsHold flags a.flags)
                            (List.map2 Tuple.pair parsed.ast lowered)

                    activeAst =
                        List.map Tuple.first active
                in
                { name = parsed.name
                , exports = parsed.exports
                , defuns = List.map Tuple.second active
                , abi = abiTable parsed.decls activeAst
                , floatRet = floatRetTable activeAst
                , valParams = valParamsTable activeAst
                , structRef = structRefTable parsed.decls
                , structParam = structParamTable activeAst
                , structUnrooted = structUnrooted parsed.decls
                , structParamRoots = structParamRoots parsed.decls activeAst
                }
            )


{-| The width-less face of `checkLowerUserModuleAt`, kept because ONE caller is
frozen: `TestMain.elm`'s three direct rows (`rt.exportedTypes`/`rt.externTypes`
+ a parsed module) pin this arity, and TestMain is not this unit's file.  Its
fixtures carry no `@w32`/`@w64` guard, so the width flag is inert for them and
64 — the word arm the suite loads — is the honest default.  The GROUP lane
(QbeModule) calls the `…At` form with the runtime's own width.
-}
checkLowerUserModule : Dict String RtAst.ExportSig -> ParsedUserModule -> Result String UserModule
checkLowerUserModule externs parsed =
    checkLowerUserModuleAt 64 externs parsed


{-| The first key in the list that is NOT qualified by `name` (i.e. does
not start with `name ++ "."`).  `Nothing` = every key is `name.<fn>`.
`String.startsWith (name ++ ".")` rather than `String.startsWith name`:
`Foo` must not silently own `Foobar.baz`.
-}
firstKeyNotPrefixed : String -> List String -> Maybe String
firstKeyNotPrefixed name keys =
    case keys of
        [] ->
            Nothing

        k :: rest ->
            if ByteString.startsWith (name ++ ".") k then
                firstKeyNotPrefixed name rest

            else
                Just k


{-| THE NAMING PROBLEM of a key that is not qualified by its module's name —
re-housed as a `MidcError` (tag `NS`, no span this arc: the `Defun`/`Export`
key that would point at a position is not in hand at this site, and a
synthesized span is never allowed).

The three welded things split per the arc's policy: the RULE is the law
(`not qualified by the module name`), the HINT is the fix, and the site —
the module and the offending key — rides the rule itself because there is no
`key` field value that would mean the right thing here (the offending key is
NOT a key of this module; it is the one that fails to be).
-}
namespaceError : String -> String -> MidErr.MidcError
namespaceError name bad =
    { tag = "NS"
    , title = MidErr.titleFor "NS"
    , rule = "key '" ++ bad ++ "' is not qualified by the module name '" ++ name ++ "'"
    , hint =
        Just
            ("every defun/export key must be spelled '"
                ++ name
                ++ ".<fn>' — a module owns only its own keys"
            )
    , key = Nothing
    , span = Nothing
    }


{-| The user lane's OTHER naming problem: a `.mid` with no `module Name`
header at all.  Same family and same render (`NS`), so the lane's two
refusals read alike — this one has no name to put in the banner path, which
is why its caller passes the LANE's name (`userFile`'s fallback).
-}
noHeaderError : MidErr.MidcError
noHeaderError =
    { tag = "NS"
    , title = MidErr.titleFor "NS"
    , rule = "no `module Name` header"
    , hint = Just "a user module needs a namespace to qualify its keys — add `module <Name>` as the file's first line"
    , key = Nothing
    , span = Nothing
    }


{-| The three `program` switches as the surface language's ACTIVE flag set
(the `@flag`/`@!flag` guards hold against exactly this list; a False flag
is simply absent).  The measured variation is 4 defuns — cons/atp/eq/
deepEq — plus `helperDefuns`' rec emission.

THE WIDTH RIDES HERE TOO (width phase 1, sub-phase 1), and it is NOT a fourth
boolean: `@w32`/`@w64` name the TARGET's width, which the driver already hands
`loadArm` as the NUMBER `Flags.wordWidth`, so exactly one of them joins the set
at any width — J8's "exactly one active variant per key" then selects a twin
pair with the law it already enforces, unchanged.  A width the layout refuses
is `layoutOf`'s refusal (and `spliceArm`'s), never resolved to 64 here; this
function only answers which of the two flags is live.
-}
activeFlags : Bool -> Bool -> Bool -> Int -> List RtAst.Flag
activeFlags consArr rec eqPtrFast width =
    (if consArr then
        [ RtAst.ConsArr ]

     else
        []
    )
        ++ (if rec then
                [ RtAst.Rec ]

            else
                []
           )
        ++ (if eqPtrFast then
                [ RtAst.EqPtrFast ]

            else
                []
           )
        ++ [ widthFlag width ]


{-| The ONE `@w32`/`@w64` flag that is live at a width — the width's entry in
any ACTIVE flag set (the runtime lane's `activeFlags`, and the user `.mid`
lane's whole flag set: a user module carries the runtime's build switches
nowhere, but the target's width is the compile's, not a module's).  Mirrors
`QbeModule.layoutOf`'s selection: 32 is the only width that answers `W32`,
so a width the layout refuses is refused THERE, by name.
-}
widthFlag : Int -> RtAst.Flag
widthFlag width =
    if width == 32 then
        RtAst.W32

    else
        RtAst.W64


{-| The arity of a DSL-built defun (the Lam param count) — `load`'s
`moduleShapes` (the typed extern table's fallback) reads it for the DSL half.
-}
lamArity : Defun -> Int
lamArity d =
    case d.value of
        Lam l ->
            List.length l.params

        _ ->
            0


{-| The ACTIVE surface defuns for one flag combo, keyed for the splice.
`ast` and `lowered` are paired POSITIONALLY, not keyed: guard variants
SHARE one key, so a key-keyed dict of the lowered list would be last-wins
and could fetch an INACTIVE variant's tree under a flag combo whose active
variant is not last in source order.  The pairing relies on
`lowerProgram` preserving the input order and count 1:1 (its `lowerAll`
walks the program defun by defun and reverses its accumulator).  Only
ACTIVE variants enter the dict — the checker has already guaranteed at
most one active defun per key, so a duplicate key cannot fire silently.
-}
activeSurf : List RtAst.Flag -> List ( RtAst.Defun, Defun ) -> Dict String Defun
activeSurf flags pairs =
    List.filter (\( a, _ ) -> RtCheck.guardsHold flags a.flags) pairs
        |> List.map (\( a, d ) -> ( a.key, d ))
        |> Dict.fromList


{-| THE SPLICE (T25: REPLACE an existing position, or ADD a new key).
Every DSL entry whose key is in `surf` is REPLACED by the surface defun at
its old position — list order is .ssa bytes, so order is preserved and
untouched entries pass through unchanged.  A surface defun whose key has NO
DSL position is a legitimate ADD (T25, handoff-osier-tier2-t25): it is
APPENDED after the WHOLE DSL list, the appended group ordered by key
ASCENDING — taken from `Dict.keys`, whose order elm/core documents as
"sorted from lowest to highest" (its Dict is an ordered tree); deterministic
because order is bytes (why the Dict's own order and not `List.sort`: the
selfhost lane's Prelude has NO sort function — see the `appended` binding).
`programPair`'s partition then lands every appended key at
the END of the PRIM half: `gcKeys` is the raw `gcProgram` key set (MEASURED:
exactly the 12 collector seats) and an appended key is by definition not one
of them, so `programGc`'s output is untouched by appends.  A future GC-ONLY
appended defun would need the partition predicate extended — NOT built here
(no such key exists; stage 6's new defuns are the driver/ABI family, emitted
with the prim half under their own hatch).  (Since T18 the caller passes the
UNION `primDefuns ++ helperDefuns ++ gcProgram`, so surface Rt.gc* keys
splice into their `gcProgram` positions too; `programPair` splits the
halves.)

THE LOUD ERROR MOVED (T25) — what is now loud that used to be loud.  The old
ORPHAN check made "a surface key with no DSL position" an Err precisely so a
defun could never vanish while `rtDeps` still routes to it.  That position is
now the ADD above, so keeping the check would make every ADD impossible; the
error moved onto the thing that is actually wrong.  The splice substitutes
the WHOLE defun, so the defun's OWN `.key` — not the dict key — is what lands
in the program; the dict key is only the routing label.  A surface defun
whose own key differs from the key it is spliced under would therefore
COLLIDE with an existing program key (an appended defun keyed like a
pass-through DSL entry => two defuns, one emitted name) or silently RENAME a
replaced key (a replacement keyed differently drops its DSL key from the
program while `rtDeps` still routes to it — the very "vanished defun" class
the orphan check existed to prevent; Lower's rawCall arm fails loudly on it,
but later and cryptically).  That mismatch is the new LOUD Err, naming both
keys, and it is the totality witness: program keys = DSL keys UNION surface
keys, each exactly once.  The real pipeline cannot trip it — `activeSurf`
pairs each AST key with the lowered defun keyed by that same key
(`LowerToIr.lowerDefun`).

NOT CHECKED HERE, and why: REACHABILITY.  The splice cannot know the
used-prim roots (`seeds`' argument), and the remaining stage-6 arc's new
defuns (`Rt.die`/`Rt.halt`, `Rt.main`) are reached from LOWER-GENERATED call
sites rather than from an Rt body, so a static "must appear in `rtDeps`"
guard would reject the driver.  The "never called" weight is borne by the
existing machinery, VERIFIED not assumed: Lower keeps only the SEEDED subset,
so an appended defun nothing reaches is PRUNED and never emitted (dead
source, not silent corruption); a call to a key absent from the program fails
LOUDLY in Lower's rawCall arm; and `externTypes` covers every surface key
via `surfaceSigs` (the parsed AST, guard variants included), so `call` to an
appended key typechecks and the T7 safety-net row holds it to an arity.  The
entry-point defuns get an EXPLICIT seed list when they land (the stage-6
plan's `driverSeeds`/`abiSeeds`, the `conSeeds`/`closureSeeds` precedent) —
an obligation recorded for stage 6, not a check that can exist before it.
-}
spliceSurface : Dict String Defun -> List Defun -> Result String (List Defun)
spliceSurface surface dsl =
    let
        dslKeys =
            Set.fromList (List.map .key dsl)

        -- T25: the key-agreement walk (the new loud error).  `Dict.toList`
        -- visits ASCENDING by key (elm/core's Dict is an ordered tree), so the
        -- mismatch NAMED is always the lowest offending key — deterministic.
        mismatched =
            List.filter (\( k, d ) -> d.key /= k) (Dict.toList surface)

        -- T25: the ADDs — appended after the DSL list, ordered by key
        -- ASCENDING.  `Dict.keys` IS that order: elm/core documents it
        -- ("Get all of the keys in a dictionary, sorted from lowest to
        -- highest") because its Dict is an ordered tree.  This is not a
        -- stylistic choice — the selfhost lane's Prelude carries NO sort
        -- function at all (MEASURED: `qbe-bootstrap.sh --status` died
        -- `unknown name: List.sortBy`), so the Dict's own documented order is
        -- the deterministic rule, and TestMain's T25 append row pins it.
        appended =
            Dict.keys surface
                |> List.filter (\k -> not (Set.member k dslKeys))
                |> List.filterMap (\k -> Dict.get k surface)
    in
    case mismatched of
        ( k, d ) :: _ ->
            Err
                (k
                    ++ ": the surface defun spliced under this key is itself keyed '"
                    ++ d.key
                    ++ "' — the splice substitutes the whole defun, so the two keys must agree: a mismatch would COLLIDE with the existing program key '"
                    ++ d.key
                    ++ "' (an appended defun keyed like a DSL entry, two defuns one emitted name) or drop '"
                    ++ k
                    ++ "' from the program while rtDeps still routes to it (a replacement)"
                )

        [] ->
            Ok
                (List.map
                    (\d ->
                        case Dict.get d.key surface of
                            Just replacement ->
                                replacement

                            Nothing ->
                                d
                    )
                    dsl
                    ++ appended
                )


{-| One Mid prim implementation: the Rt defun key AND its arity — the arity
the route check reads (Lower's midPrimRoute).  Step 5's hand-off #1: a
hardcoded arity silently mis-handles every non-binary prim, so the table
carries it next to the key it belongs to.
-}
type alias Impl =
    { key : String
    , arity : Int
    }


{-| prim name -> the Rt defun implementing it.  A prim absent here has no
Mid implementation (the host-only and unreachable prims — the
classification lives in Mid.RtPrims' header); Lower consults this for the
per-prim call route (the step-6 flip generalizes it).
-}
impls : Dict String Impl
impls =
    Dict.fromList
        [ ( "cons", { key = "Rt.cons", arity = 2 } )
        , ( "@p", { key = "Rt.@p", arity = 2 } )
        , ( "emptylist", { key = "Rt.emptylist", arity = 1 } )
        , ( "=", { key = "Rt.=", arity = 2 } )
        , ( "+", { key = "Rt.+", arity = 2 } )
        , ( "-", { key = "Rt.-", arity = 2 } )
        , ( "*", { key = "Rt.*", arity = 2 } )
        , ( "/", { key = "Rt./", arity = 2 } )
          -- L1: the `^` operator's runtime prim (square-and-multiply).
        , ( "pow", { key = "Rt.pow", arity = 2 } )
        , ( "f/", { key = "Rt.f/", arity = 2 } )
        , ( "<", { key = "Rt.<", arity = 2 } )
        , ( "<=", { key = "Rt.<=", arity = 2 } )
        , ( ">", { key = "Rt.>", arity = 2 } )
        , ( ">=", { key = "Rt.>=", arity = 2 } )
        , ( "bitwise-and", { key = "Rt.bitwise-and", arity = 2 } )
        , ( "bitwise-or", { key = "Rt.bitwise-or", arity = 2 } )
        , ( "bitwise-xor", { key = "Rt.bitwise-xor", arity = 2 } )
        , ( "bitwise-not", { key = "Rt.bitwise-not", arity = 1 } )
        , ( "bitwise-shift-left", { key = "Rt.bitwise-shift-left", arity = 2 } )
        , ( "bitwise-shift-right", { key = "Rt.bitwise-shift-right", arity = 2 } )
        , ( "bitwise-shift-right-zf", { key = "Rt.bitwise-shift-right-zf", arity = 2 } )
        , ( "number?", { key = "Rt.number?", arity = 1 } )
        , ( "string?", { key = "Rt.string?", arity = 1 } )
        , ( "cons?", { key = "Rt.cons?", arity = 1 } )
        , ( "empty?", { key = "Rt.empty?", arity = 1 } )
        , ( "c-strlen", { key = "Rt.c-strlen", arity = 1 } )
          -- DUAL STRING: the code-point seats (runtime.mid's block).  The
          -- arity is the defun's parameter count, in its own call order.
        , ( "cp-length", { key = "Rt.cp-length", arity = 1 } )
        , ( "cp-index", { key = "Rt.cp-index", arity = 2 } )
        , ( "cp-slice", { key = "Rt.cp-slice", arity = 3 } )
        , ( "char-code", { key = "Rt.char-code", arity = 2 } )
        , ( "substring", { key = "Rt.substring", arity = 3 } )
        , ( "cn", { key = "Rt.cn", arity = 2 } )
        , ( "repeat", { key = "Rt.repeat", arity = 2 } )
        , ( "joinPrim", { key = "Rt.join", arity = 2 } )
        , ( "shen.str->bytes", { key = "Rt.shen.str->bytes", arity = 1 } )
        , ( "shen.bytes->string", { key = "Rt.shen.bytes->string", arity = 1 } )
        , ( "absvector", { key = "Rt.absvector", arity = 1 } )
        , ( "address->", { key = "Rt.address->", arity = 3 } )
        , ( "<-address", { key = "Rt.<-address", arity = 2 } )
        , ( "assoc", { key = "Rt.assoc", arity = 2 } )
        , ( "snd", { key = "Rt.snd", arity = 1 } )
        , ( "recGet", { key = "Rt.recGet", arity = 2 } )
        , ( "recUpd", { key = "Rt.recUpd", arity = 3 } )
        , ( "recInsert", { key = "Rt.recInsert", arity = 3 } )
        , ( "recToChain", { key = "Rt.recToChain", arity = 1 } )
        , ( "write-byte", { key = "Rt.write-byte", arity = 2 } )
        , ( "read-byte", { key = "Rt.read-byte", arity = 1 } )
        , ( "open", { key = "Rt.open", arity = 2 } )
        , ( "close", { key = "Rt.close", arity = 1 } )
        , ( "intern", { key = "Rt.intern", arity = 1 } )
        , ( "value", { key = "Rt.value", arity = 1 } )
        , ( "str", { key = "Rt.str", arity = 1 } )
          -- String.toFloat's conversion: the grammar is validated in Elm
          -- (Prelude.stringToFloat) and the digits go to libc's correctly
          -- rounded strtod through this seat.
        , ( "strToFloat", { key = "Rt.strToFloat", arity = 1 } )
          -- THE `Basics` FLOAT KERNEL (float-kernel unit): the sixteen
          -- Math-backed prims.  Each is one libm/extern call (or, for
          -- isNaN/isInfinite, IEEE arithmetic) in runtime.mid's block; the
          -- arity is the C prototype's, and the TWO-argument seats carry
          -- Elm's own argument order (logBase base n, atan2 y x).
        , ( "sqrt", { key = "Rt.sqrt", arity = 1 } )
        , ( "log", { key = "Rt.log", arity = 1 } )
        , ( "logBase", { key = "Rt.logBase", arity = 2 } )
        , ( "sin", { key = "Rt.sin", arity = 1 } )
        , ( "cos", { key = "Rt.cos", arity = 1 } )
        , ( "tan", { key = "Rt.tan", arity = 1 } )
        , ( "asin", { key = "Rt.asin", arity = 1 } )
        , ( "acos", { key = "Rt.acos", arity = 1 } )
        , ( "atan", { key = "Rt.atan", arity = 1 } )
        , ( "atan2", { key = "Rt.atan2", arity = 2 } )
        , ( "round", { key = "Rt.round", arity = 1 } )
        , ( "floor", { key = "Rt.floor", arity = 1 } )
        , ( "ceiling", { key = "Rt.ceiling", arity = 1 } )
        , ( "truncate", { key = "Rt.truncate", arity = 1 } )
        , ( "isNaN", { key = "Rt.isNaN", arity = 1 } )
        , ( "isInfinite", { key = "Rt.isInfinite", arity = 1 } )
        , ( "getpid", { key = "Rt.getpid", arity = 1 } )
        , ( "getcwd", { key = "Rt.getcwd", arity = 1 } )
        , ( "cd", { key = "Rt.cd", arity = 1 } )
        , ( "getenv", { key = "Rt.getenv", arity = 1 } )
        , ( "setenv", { key = "Rt.setenv", arity = 2 } )
        , ( "glob", { key = "Rt.glob", arity = 1 } )
        , ( "exec-plan", { key = "Rt.exec-plan", arity = 1 } )
        , ( "read-file-as-string", { key = "Rt.read-file-as-string", arity = 1 } )
        ]


{-| The Rt defun implementing a prim, if any.
-}
primImpl : String -> Maybe Impl
primImpl prim =
    Dict.get prim impls


-- THE QBE_MIDHOST GATE (stage 7A) — the host's REACHABILITY switch, and the
-- ONE place the port is allowed to be conditional.
--
-- `run.js` COMPILE-TIME-splices the Mid effect host: `Rt.main`'s host arm
-- (region 1) AND the host's own defuns (region 2) are marked lines the reader
-- keeps BY DEFAULT and drops when QBE_MIDHOST=0 (stage 7 O2's flip; the Zig host
-- is the escape hatch until O4 deletes it).  The witness of that decision here is
-- therefore STRUCTURAL, not textual — the parsed program either defines
-- `Rt.hostRun` or it does not (a `String.contains` on the text would break the
-- selfhost lane, whose Prelude has no such function, and the defuns being absent
-- is the stronger fact anyway: a host-less program carries no host key at all).
--
-- WHY THE GATE IS NEEDED AT ALL: the Rt program's reachability is the hand table
-- `rtDeps` closed from SEED ROOTS, not a walk of the bodies (`reach` never enters
-- an Rt defun that is only seeded — see Lower's `keys`).  `Rt.main` is a seed
-- root UNCONDITIONALLY, so an edge `Rt.main -> Rt.hostRun` in `rtDeps` would drag
-- the whole host into EVERY artifact even when the region was dropped, because
-- `$main` is in every artifact.  The edge therefore lives in NO table: the host's
-- entry points are GATED ROOTS (`hostSeeds`), present only when `hosted` — which
-- is why a host-less emit is still possible with the host present in the file.
--


{-| The host's ENTRY POINTS: the two defuns `Rt.main`'s host arm calls.  Their
bodies' edges are declared in `rtDeps` like every other Rt->Rt edge, so this
list closes over the whole machine (24 defuns).  GATED — see `midHostMarker`.
-}
hostSeeds : List String
hostSeeds =
    keepRtDependencies [ "Rt.hostRun", "Rt.hostIsProgram" ]


{-| The Rt defun keys a USED-PRIM census seeds: for every used prim with a
Mid implementation, its key plus every Rt key it transitively references
(the RawCall edges — GRef reachability cannot see them, so they are
declared in `rtDeps` below and closed to a fixed point here).  `used` is
the set of prim names the REACHED surface defuns will call
(Mid.QbeLower.calledPrims — including the ListLit/RecordLit/RecordGet/
Tup/StreamRef desugars, which lower to cons/@p/emptylist/assoc/snd/value).
-}
seeds : Set String -> List String
seeds used =
    Set.toList used
        |> List.filterMap (\p -> Maybe.map .key (primImpl p))
        |> keepRtDependencies


{-| The transitive Rt->Rt edge list, keyed by the REFERENCING defun —
exactly the RawCall keys each body names (Mid.RtPrims is the only
producer; a key named in a body but absent here makes that defun
unreachable, and Lower's rawCall arm fails LOUDLY on it).
-}
rtDeps : Dict String (List String)
rtDeps =
    Dict.fromList
        [ ( "Rt.=", [ "Rt.deepEq", "Rt.symEq", "Rt.bytesEqGo", "Rt.asF" ] )
        , ( "Rt.+", [ "Rt.asF" ] )
        , ( "Rt.-", [ "Rt.asF" ] )
        , ( "Rt.*", [ "Rt.asF" ] )
          -- L3-U2: `//`'s two corners (zero divisor, INT64_MIN // -1) halt
          -- through Rt.die, so the divide now has an edge the seed closure
          -- must see — a key named in a body but absent here makes that
          -- defun unreachable, and Lower's rawCall arm fails LOUDLY on it.
        , ( "Rt./", [ "Rt.die" ] )
          -- L1: the `^` prim. `Rt.pow` rejects a negative exponent through
          -- Rt.die and hands the loop to `Rt.powGo`, whose square-and-multiply
          -- is a self-tail `recur` (its own edge, like every recur loop here).
        , ( "Rt.pow", [ "Rt.powGo", "Rt.die" ] )
        , ( "Rt.powGo", [ "Rt.powGo" ] )
        , ( "Rt.f/", [ "Rt.asF" ] )
        , ( "Rt.<", [ "Rt.asF" ] )
        , ( "Rt.<=", [ "Rt.asF" ] )
        , ( "Rt.>", [ "Rt.asF" ] )
        , ( "Rt.>=", [ "Rt.asF" ] )
        , ( "Rt.bitwise-and", [ "Rt.toI32" ] )
        , ( "Rt.bitwise-or", [ "Rt.toI32" ] )
        , ( "Rt.bitwise-xor", [ "Rt.toI32" ] )
        , ( "Rt.bitwise-not", [ "Rt.toI32" ] )
        , ( "Rt.bitwise-shift-left", [ "Rt.toI32" ] )
        , ( "Rt.bitwise-shift-right", [ "Rt.toI32" ] )
        , ( "Rt.bitwise-shift-right-zf", [ "Rt.toI32" ] )
        , ( "Rt.deepEq", [ "Rt.deepEq", "Rt.bytesEqGo", "Rt.symEq", "Rt.vecEq" ] )
        , ( "Rt.vecEq", [ "Rt.vecEq", "Rt.deepEq" ] )
        , ( "Rt.bytesEqGo", [ "Rt.bytesEqGo" ] )
        , ( "Rt.symEq", [ "Rt.symEq" ] )
        , ( "Rt.revGo", [ "Rt.revGo", "Rt.cons" ] )
        , ( "Rt.numText", [ "Rt.digitCount", "Rt.numFill" ] )
        , ( "Rt.digitCount", [ "Rt.digitCount" ] )
        , ( "Rt.numFill", [ "Rt.numFill" ] )
        , ( "Rt.bytesToStr", [ "Rt.countL", "Rt.fillGo" ] )
        , ( "Rt.countL", [ "Rt.countGo" ] )
        , ( "Rt.countGo", [ "Rt.countGo" ] )
        , ( "Rt.fillGo", [ "Rt.fillGo" ] )
        , ( "Rt.cn", [ "Rt.cn2", "Rt.strOf" ] )
        , ( "Rt.cn2", [ "Rt.byteCopyGo" ] )
        , ( "Rt.byteCopyGo", [ "Rt.byteCopyGo" ] )
        , ( "Rt.join", [ "Rt.joinLen", "Rt.joinFill" ] )
        , ( "Rt.joinLen", [ "Rt.joinLen" ] )
        , ( "Rt.joinFill", [ "Rt.joinFill", "Rt.byteCopyGo" ] )
        , ( "Rt.strOf", [ "Rt.numText", "Rt.symToStr" ] )
        , ( "Rt.symToStr", [ "Rt.cStrLenGo", "Rt.byteCopyGo" ] )
        , ( "Rt.assoc", [ "Rt.assocGo" ] )
        , ( "Rt.assocGo", [ "Rt.assocGo", "Rt.deepEq" ] )
        , ( "Rt.substring", [ "Rt.byteCopyGo" ] )

        -- DUAL STRING: the code-point seats.  cp-length/cp-index only walk
        -- bytes (no safepoint, correctly non-collecting).  cp-slice CALLS
        -- substring, which allocates directly, so the edge is what puts
        -- cp-slice in `allocating` — without it a caller could keep a value
        -- live in a register across a String.slice and lose it to a GC move.
        , ( "Rt.cp-length", [] )
        , ( "Rt.cp-index", [] )
        , ( "Rt.cp-slice", [ "Rt.cp-index", "Rt.substring" ] )
        , ( "Rt.repeat", [ "Rt.repGo" ] )
        , ( "Rt.repGo", [ "Rt.repGo", "Rt.cn2" ] )
        , ( "Rt.shen.str->bytes", [ "Rt.bytesBuild" ] )
        , ( "Rt.bytesBuild", [ "Rt.bytesBuild", "Rt.cons" ] )
        , ( "Rt.shen.bytes->string", [ "Rt.bytesToStr" ] )
        , ( "Rt.recGet", [ "Rt.recGetGo" ] )
        , ( "Rt.recGetGo", [ "Rt.recGetGo", "Rt.symEq" ] )
        , ( "Rt.recUpd", [ "Rt.recUpdFind", "Rt.recUpdCopy" ] )
        , ( "Rt.recUpdFind", [ "Rt.recUpdFind", "Rt.symEq" ] )
        , ( "Rt.recUpdCopy", [ "Rt.recUpdCopy" ] )
        , ( "Rt.symLess", [ "Rt.symLess" ] )
        , ( "Rt.recAppendFind", [ "Rt.recAppendFind", "Rt.symLess" ] )
        , ( "Rt.recAppendDataGo", [ "Rt.recAppendDataGo" ] )
        , ( "Rt.recAppendNamesGo", [ "Rt.recAppendNamesGo" ] )
        , ( "Rt.recAppend", [ "Rt.recAppendFind", "Rt.recAppendDataGo", "Rt.recAppendNamesGo" ] )
        , ( "Rt.recInsert", [ "Rt.recUpdFind", "Rt.recUpd", "Rt.recAppend" ] )
        , ( "Rt.recToChain", [ "Rt.recToChainGo" ] )
        , ( "Rt.recToChainGo", [ "Rt.recToChainGo", "Rt.@p", "Rt.cons" ] )
        , -- ===== the mark-sweep collector (zigretire stage 4, Mid.RtGc)
          ( "Rt.allocVector", [ "Rt.gcInit", "Rt.gcAlloc" ] )
        , ( "Rt.allocRaw", [ "Rt.gcInit", "Rt.gcAlloc" ] )
        , ( "Rt.gcAlloc", [ "Rt.gcAllocGo", "Rt.collect", "Rt.die", "Rt.gcNumOut", "Rt.gcGrow" ] )
        , ( "Rt.gcGrow", [ "Rt.gcNumOut" ] )
        , ( "Rt.gcAllocGo", [] )
        , ( "Rt.kindHdr", [] )
        , ( "Rt.allocKind", [ "Rt.gcInit", "Rt.gcAlloc", "Rt.die" ] )
        , ( "Rt.allocCons", [ "Rt.gcInit", "Rt.gcAlloc" ] )
        , ( "Rt.allocFloat", [ "Rt.gcInit", "Rt.gcAlloc" ] )
          -- THE RECORD FAMILY'S WORD-ONLY SEATS (perf word-arm-records
          -- R1/R2).  THESE EDGES ARE NOT BOOKKEEPING: `allocating` below is a
          -- fixed point over THIS table, and a seat with no entry is declared
          -- NON-collecting, so its call site is not a safepoint and a value
          -- live in a register across it goes stale when gcAlloc moves the
          -- heap.  `Rt.allocSym` shipped without one for one unit (nothing
          -- called it but a probe); `Rt.allocRecord` is called by every record
          -- literal, so the omission would have been live.
        , ( "Rt.allocSym", [ "Rt.gcInit", "Rt.gcAlloc" ] )
        , ( "Rt.allocRecord", [ "Rt.gcInit", "Rt.gcAlloc" ] )
        , ( "Rt.recEqGo", [ "Rt.recEqGo", "Rt.deepEq" ] )
        , ( "Rt.mkStream", [ "Rt.allocKind" ] )
        , ( "Rt.gcInit", [ "Rt.die", "Rt.gcEnvNum" ] )
        , ( "Rt.gcEnvNum", [ "Rt.gcEnvNum" ] )
        , ( "Rt.collect", [ "Rt.gcMarkRoots", "Rt.gcMarkValuesTab", "Rt.gcDrain", "Rt.gcSweep", "Rt.gcClearClasses", "Rt.gcNumOut", "Rt.die", "Rt.gcVerify" ] )
        , ( "Rt.gcVerify", [ "Rt.gcVerify", "Rt.gcVerifyList", "Rt.gcVD" ] )
        , ( "Rt.gcVerifyList", [ "Rt.gcVerifyList", "Rt.gcVD" ] )
        , ( "Rt.gcVD", [ "Rt.gcNumOut", "Rt.die" ] )
        , ( "Rt.gcNumOut", [ "Rt.gcNum", "Rt.cStrLenGo" ] )
        , ( "Rt.gcNum", [ "Rt.gcNum" ] )
        , ( "Rt.gcMarkRoots", [ "Rt.gcMarkRoots", "Rt.gcScanValueArray", "Rt.gcMarkPtr", "Rt.gcMarkValue", "Rt.die" ] )
        , ( "Rt.gcMarkValuesTab", [ "Rt.gcMarkValuesTab", "Rt.gcMarkValue" ] )
        , ( "Rt.gcScanValueArray", [ "Rt.gcScanValueArray", "Rt.gcMarkValue" ] )
        , ( "Rt.gcDrain", [ "Rt.gcDrain", "Rt.gcScanValueArray" ] )
        , ( "Rt.gcSweep", [ "Rt.gcSweep" ] )
        , ( "Rt.gcClearClasses", [ "Rt.gcClearClasses" ] )
        , ( "Rt.gcMarkPtr", [ "Rt.die", "Rt.gcVD" ] )
        , ( "Rt.gcMarkValue", [ "Rt.gcMarkPtr", "Rt.die" ] )
        , -- ===== the nursery's scavenge family (GC NURSERY unit).  These keys
          -- exist in the surface ONLY in a QBE_MIDGC_YOUNG=1 build (run.js
          -- splices the region out otherwise), so they are seeded from
          -- `youngGcSeeds` ONLY under that flag — an ALWAYS-PRESENT defun's
          -- row must never name one of them (the closure would drag an absent
          -- key into a plain MIDGC build's seeds and Lower dies "unknown
          -- global"; TestMain pins that rule).
          ( "Rt.gcScavenge", [ "Rt.gcScavRoots", "Rt.gcScavValuesTab", "Rt.gcScavRemembered", "Rt.gcScavDrain", "Rt.gcNumOut" ] )
        , ( "Rt.gcScavRoots", [ "Rt.gcScavRoots", "Rt.gcScavValue", "Rt.gcScavValueArray", "Rt.gcScavPtr", "Rt.die" ] )
        , ( "Rt.gcScavValue", [ "Rt.gcScavPtr", "Rt.gcVD", "Rt.die" ] )
        , ( "Rt.gcScavValuesTab", [ "Rt.gcScavValuesTab", "Rt.gcScavValue" ] )
        , ( "Rt.gcScavValueArray", [ "Rt.gcScavValueArray", "Rt.gcScavValue" ] )
        , ( "Rt.gcScavPtr", [ "Rt.gcPromoteAlloc", "Rt.gcScavCopyWords", "Rt.die" ] )
        , ( "Rt.gcScavCopyWords", [ "Rt.gcScavCopyWords" ] )
        , ( "Rt.gcScavRemembered", [ "Rt.gcScavRemembered", "Rt.gcScavOne", "Rt.gcVD", "Rt.die" ] )
        , ( "Rt.gcScavOne", [ "Rt.gcScavValueArray", "Rt.gcVD" ] )
        , ( "Rt.gcScavDrain", [ "Rt.gcScavDrain", "Rt.gcScavValueArray" ] )
        , ( "Rt.gcPromoteAlloc", [ "Rt.gcGrow", "Rt.gcNumOut", "Rt.die" ] )
        , -- ===== the Mid ADT constructor (zigretire stage 5)
        -- (perf word-arm-area3rt) THE WORD-ARM-ONLY EDGES ARE IN THIS TABLE TOO.
        -- A missing edge does not fail on the val arm — the callee simply is
        -- not emitted there — so it links cleanly and then fails on the word
        -- arm as an UNDEFINED SYMBOL at cc time.  MEASURED exactly that way:
        -- `Rt.gcAlloc`'s word-arm header write calls `Rt.kindHdr` (VR3c added
        -- the defun and the calls but not the edge), and the first word-arm
        -- link of a real program died with `undefined reference to
        -- q_Rt_x2ekindHdr`.  Every edge below is a call that exists in the
        -- WORD-spliced text only.
          ( "Rt.con", [ "Rt.conFill" ] )
        , ( "Rt.conFill", [ "Rt.conFill" ] )
        , ( "Rt.absvector", [] )
        , ( "Rt.cons", [] )
        , -- ===== the Mid closure (zigretire stage 5 PART 2)
          ( "Rt.closure", [ "Rt.closureFill" ] )
        , ( "Rt.closureFill", [ "Rt.closureFill" ] )
        , -- ===== THE VEC-STORE SEAM + THE CLOSURE CACHE (zighost Z2/Z3).
          -- Lower names both seats directly (`q_Rt_x2evecStorePlain` from the
          -- RawVecStore arm and the record arms, `q_Rt_x2eglobalClosure` from
          -- lowerGRefValue), so they are seeded from `lowerSeatSeeds`; the
          -- YOUNG writer lives in the QBE_MIDGC_YOUNG-ONLY region and is
          -- seeded from `youngGcSeeds` — this row is the only place that says
          -- so, and the die edge is the only dependency it has.
          ( "Rt.vecStorePlain", [] )
        , ( "Rt.vecStoreYoung", [ "Rt.die" ] )
        , -- ===== the fd prims (zigretire stage 3 GROUP 1)
          ( "Rt.write-byte", [] )
        , ( "Rt.read-byte", [ "Rt.readFull", "Rt.ssReadbyte" ] )
        , ( "Rt.open", [ "Rt.=", "Rt.cStrFill", "Rt.ssIn" ] )
        , ( "Rt.close", [ "Rt.ssClose" ] )
        , -- ===== THE STRING-STREAM REGISTRY (O5): the former rt_ss_* C seats
          -- re-homed into Mid — a lazily-malloc'd 8-cell (data,len,pos) table
          -- off Region slots 38..39, so Rt.open's ENOENT arm and the
          -- read/close string arms need no Zig seat at all.
          ( "Rt.ssTab", [] )
        , ( "Rt.ssIn", [ "Rt.ssTab", "Rt.ssInGo" ] )
        , ( "Rt.ssInGo", [ "Rt.ssInGo" ] )
        , ( "Rt.ssReadbyte", [] )
        , ( "Rt.ssClose", [] )
        , -- ===== THE INTERN TABLE (O5 seat 2): rt_sym_intern's replacement —
          -- a lazily-malloc'd (name,len)-pair array off the GLOBALS BLOCK
          -- words 8208..8210, a LINEAR byte-compare walk (every measured
          -- call site is a rawstr literal; 9 distinct names), find-or-insert.
          ( "Rt.intTab", [] )
        , ( "Rt.intFindGo", [ "Rt.intFindGo", "Rt.intBytesEq" ] )
        , ( "Rt.intBytesEq", [ "Rt.intBytesEq" ] )
        , ( "Rt.intStrCopy", [ "Rt.intStrCopy" ] )
        , ( "Rt.intPairsCopy", [ "Rt.intPairsCopy" ] )
        , ( "Rt.intern", [ "Rt.intTab", "Rt.intFindGo", "Rt.intInsert" ] )
        , ( "Rt.intGrow", [ "Rt.intPairsCopy" ] )
        , ( "Rt.intInsert", [ "Rt.intInsertGo", "Rt.intInsertAt" ] )
        , ( "Rt.intInsertGo", [ "Rt.intGrow", "Rt.intInsertAt" ] )
        , ( "Rt.intInsertAt", [ "Rt.intStrCopy" ] )
        , -- ===== THE VALUES TABLE (O5 seat 3): rt_value_slot's replacement —
          -- the HOST's 256-entry {name,value} table read through the GLOBALS
          -- BLOCK word 3 (rt_boot publishes vm.values_table there), a LINEAR
          -- 256-slot scan reusing the cStrLenGo/intBytesEq self-tails; a miss
          -- falls to the interned symbol.
          ( "Rt.valScanGo", [ "Rt.cStrLenGo", "Rt.intBytesEq" ] )
        , ( "Rt.value", [ "Rt.valScanGo", "Rt.cStrLenGo", "Rt.intern" ] )
        , -- readFull recurses only on the EINTR RETRY (one frame per retry,
          -- bounded by signal frequency, not by data length) — callR is fine.
        ( "Rt.readFull", [ "Rt.readFull" ] )
        , -- ===== the VM-state + str prims (zigretire stage 3 GROUP 2)
          -- ZIGHOST Z4a: the float arm is Rt.floatText's now (the Zig seat is
          -- deleted).  Rt.floatCopy stays as a surface helper — the float path
          -- no longer uses it, and it is pruned from every emit by
          -- reachability; Z6 sweeps it with the rest.
          ( "Rt.str", [ "Rt.floatText", "Rt.numText" ] )
        , ( "Rt.floatCopy", [ "Rt.floatCopy" ] )
        , -- ===== THE FLOAT PARSE.  One edge: the NUL-terminated copy of the
          -- string's bytes into the buffer strtod reads (Rt.cStrFill is
          -- allocation-free, so the address holds across it).
          ( "Rt.strToFloat", [ "Rt.cStrFill" ] )
        , -- ===== THE `Basics` FLOAT KERNEL (float-kernel unit).  Every seat
          -- promotes its argument through Rt.asF first (the val -> float
          -- widening the arithmetic prims use); the four Int-returning seats
          -- also halt through Rt.die on NaN/Infinity.  No other Rt key is
          -- reached: the math itself is a libm `rawcall`, which rtDeps does
          -- not track.
          ( "Rt.sqrt", [ "Rt.asF" ] )
        , ( "Rt.log", [ "Rt.asF" ] )
        , ( "Rt.logBase", [ "Rt.asF" ] )
        , ( "Rt.sin", [ "Rt.asF" ] )
        , ( "Rt.cos", [ "Rt.asF" ] )
        , ( "Rt.tan", [ "Rt.asF" ] )
        , ( "Rt.asin", [ "Rt.asF" ] )
        , ( "Rt.acos", [ "Rt.asF" ] )
        , ( "Rt.atan", [ "Rt.asF" ] )
        , ( "Rt.atan2", [ "Rt.asF" ] )
        , ( "Rt.round", [ "Rt.asF", "Rt.die" ] )
        , ( "Rt.floor", [ "Rt.asF", "Rt.die" ] )
        , ( "Rt.ceiling", [ "Rt.asF", "Rt.die" ] )
        , ( "Rt.truncate", [ "Rt.asF", "Rt.die" ] )
        , ( "Rt.isNaN", [ "Rt.asF" ] )
        , ( "Rt.isInfinite", [ "Rt.asF" ] )
        , -- ===== THE FLOAT TEXT (ZIGHOST Z4a).  One entry per defun, exactly
          -- its `call Rt.*` targets: the shortest-round-trip search (render +
          -- strtod round-trip), the exponent reader, and the expansion writer
          -- (byte-at-j + the bounded loop).  Rt.fRender and Rt.fDigit reach no
          -- Rt key at all — their only calls are rawcall (libc) and the
          -- builtins.
          ( "Rt.floatText", [ "Rt.fShortest", "Rt.fExpAt", "Rt.fExpGo", "Rt.fEmit", "Rt.copyWords" ] )
        , ( "Rt.fShortest", [ "Rt.fRender", "Rt.fShortest" ] )
        , ( "Rt.fRender", [] )
        , ( "Rt.fExpAt", [ "Rt.fExpAt" ] )
        , ( "Rt.fExpGo", [ "Rt.fExpGo" ] )
        , ( "Rt.fEmit", [ "Rt.fEmit", "Rt.fEmitByte" ] )
        , ( "Rt.fEmitByte", [ "Rt.fDigit" ] )
        , ( "Rt.fDigit", [] )
        , -- ===== THE BOOT (ZIGHOST Z5).  Rt.boot mallocs the values table and
          -- installs the three standard streams; Rt.valSlot is the one helper
          -- (Rt.valFreeGo's first free slot + the name write).  Both reach
          -- nothing but rawcalls and that helper.
          ( "Rt.boot", [ "Rt.valSlot" ] )
        , ( "Rt.valSlot", [ "Rt.valFreeGo" ] )
        , -- ===== THE PRINTER (ZIGHOST Z4b).  One entry per defun, exactly its
          -- `call Rt.*` targets.  Rt.pvV is the tag walk (recursive, so it
          -- names itself) and reaches the two formatters the walk delegates:
          -- Rt.numText for the number text and Rt.floatText (Z4a) for the
          -- float text — the printer reimplements NEITHER.  Rt.pvRec is the
          -- record element loop; the four appenders reach Rt.copyWords /
          -- Rt.byteCopyGo / Rt.cStrLenGo and nothing else.  Rt.die is already a
          -- driverSeed, so the two refused-by-name arms are closure edges.
          ( "Rt.printValue", [ "Rt.pvV" ] )
        , ( "Rt.pvV", [ "Rt.pvV", "Rt.pvRec", "Rt.pvS", "Rt.pvZ", "Rt.pvByte", "Rt.numText", "Rt.floatText", "Rt.die" ] )
        , ( "Rt.pvRec", [ "Rt.pvRec", "Rt.pvV", "Rt.pvByte" ] )
        , ( "Rt.pvNeed", [ "Rt.pvNeed", "Rt.copyWords" ] )
        , ( "Rt.pvN", [ "Rt.pvNeed", "Rt.byteCopyGo" ] )
        , ( "Rt.pvByte", [ "Rt.pvNeed" ] )
        , ( "Rt.pvZ", [ "Rt.cStrLenGo", "Rt.pvN" ] )
        , ( "Rt.pvS", [ "Rt.pvN" ] )
        , -- ===== the simple process prims (zigretire stage 3 GROUP 3A)
          ( "Rt.getpid", [] )
        , ( "Rt.getcwd", [ "Rt.cStrLenGo" ] )
        , ( "Rt.cd", [ "Rt.cStrFill" ] )
        , ( "Rt.getenv", [ "Rt.cStrFill", "Rt.cStrLenGo", "Rt.cStrCopyGo" ] )
        , ( "Rt.setenv", [ "Rt.cStrFill" ] )
        , -- ===== glob (zigretire stage 3 GROUP 3B)
          -- The match table and dupes live on the C heap (malloc/free via
          -- RawCallRaw — non-moving, so the scan/sort loops hold their raw
          -- pointers across every safepoint by construction).
          ( "Rt.glob"
          , [ "Rt.globLastSlash"
            , "Rt.globIsDot"
            , "Rt.globIsDotDot"
            , "Rt.globScanGo"
            , "Rt.globSortGo"
            , "Rt.globBuildGo"
            , "Rt.cStrFill"
            , "Rt.intern"
            , "Rt.cons"
            ]
          )
        , ( "Rt.globScanGo", [ "Rt.globIsDot", "Rt.globIsDotDot", "Rt.cStrLenGo", "Rt.cStrCopyGo" ] )
        , ( "Rt.globSortGo", [ "Rt.globSortShift" ] )
        , ( "Rt.globSortShift", [ "Rt.globStrLess" ] )
        , ( "Rt.globBuildGo", [ "Rt.cStrLenGo", "Rt.cStrCopyGo", "Rt.cons", "Rt.intern" ] )
        , -- ===== exec-plan DECODE (zigretire stage 3 GROUP 3B-2a).  The
          -- ep* helpers are ALL non-allocating (the whole decode is
          -- safepoint-free — see RtPrims' execPlanDefun doc); the ep* ->
          -- ep* edges below are plain callR closures, and epCmd <-> epProg
          -- is a genuine CYCLE (the subshell recursion) — fine for both the
          -- seeds closure and the allocating fixed point, both of which are
          -- fixed points over this table.  The five loop bodies that INLINE
          -- tagCountState (epProgGo/epPipeGo/epCmd/epArgvGo/epRedirsGo)
          -- carry its epSymIs edge here too — the call sits in THEIR body
          -- after inlining, so the call-graph row reads it there.
          ( "Rt.exec-plan"
          , [ "Rt.epProg"
            , "Rt.epFreeChains"
            , "Rt.mkTmpAt"
            , "Rt.execGo"
            , "Rt.exec-run"
            ]
          )
        , -- ===== exec-plan SLURP+RESULT (zigretire stage 3 GROUP 3B-2c).  The
          -- rt_exec_run Zig seat is DELETED; Rt.exec-run allocates DIRECTLY
          -- (the two result RawAllocRaws, the intern literals, the cons
          -- tree), so it is a natural `allocating` member and Rt.exec-plan
          -- reaches a safepoint through this edge — the fixed point's
          -- load-bearing rule, no manual override.
          ( "Rt.exec-run"
          , [ "Rt.readFileGo"
            , "Rt.memGo"
            , "Rt.cons"
            , "Rt.intern"
            ]
          )
        , -- ===== exec-plan RUN (zigretire stage 3 GROUP 3B-2b).  Like the
          -- ep* decode helpers, every run defun is NON-ALLOCATING (the whole
          -- run is safepoint-free: fork/exec/wait and the blob/cbuf/state
          -- walks are RawCallRaw + raw loads over C-heap memory) — the
          -- allocating half now lives in Rt.exec-run (3B-2c), and Rt.exec-plan
          -- is classified through that edge.
          ( "Rt.execGo"
          , [ "Rt.wirePipeGo"
            , "Rt.closePipeTmpfds"
            , "Rt.applyRedirects"
            , "Rt.runBuiltinInprocess"
            , "Rt.isChildBuiltin"
            , "Rt.waitStatusCode"
            , "Rt.closePipesGo"
            , "Rt.closeOthersGo"
            , "Rt.closeCmdTmpfds"
            , "Rt.childBuiltin"
            , "Rt.wStr"
            ]
          )
        , ( "Rt.mkTmpAt", [ "Rt.cStrCopyGo" ] )
        , ( "Rt.cStrEqLit", [] )
        , ( "Rt.wStr", [ "Rt.cStrLenGo" ] )
        , ( "Rt.wRaw", [] )
        , ( "Rt.waitStatusCode", [] )
        , ( "Rt.envHome", [ "Rt.cStrLenGo" ] )
        , ( "Rt.isChildBuiltin", [ "Rt.cStrEqLit" ] )
        , ( "Rt.echoGo", [ "Rt.wRaw", "Rt.wStr" ] )
        , ( "Rt.childCd", [ "Rt.envHome", "Rt.cStrLenGo", "Rt.cStrCopyGo", "Rt.wStr", "Rt.wRaw" ] )
        , ( "Rt.childPwd", [ "Rt.cStrLenGo", "Rt.wRaw" ] )
        , ( "Rt.childBuiltin", [ "Rt.cStrEqLit", "Rt.echoGo", "Rt.childCd", "Rt.childPwd" ] )
        , ( "Rt.applyOneRedir", [ "Rt.wStr", "Rt.wRaw" ] )
        , ( "Rt.applyRedirects", [ "Rt.applyOneRedir" ] )
        , ( "Rt.bodyWriteGo", [] )
        , ( "Rt.openBodyTmpfile", [ "Rt.cStrCopyGo", "Rt.cStrLenGo", "Rt.bodyWriteGo" ] )
        , ( "Rt.wireCmdGo", [ "Rt.openBodyTmpfile" ] )
        , ( "Rt.wirePipeGo", [ "Rt.wireCmdGo" ] )
        , ( "Rt.closeCmdTmpfds", [] )
        , ( "Rt.closePipeTmpfds", [ "Rt.closeCmdTmpfds" ] )
        , ( "Rt.closePipesGo", [] )
        , ( "Rt.closeOthersGo", [ "Rt.closeCmdTmpfds" ] )
        , ( "Rt.runBuiltinInprocess", [ "Rt.applyRedirects", "Rt.childBuiltin" ] )
        , ( "Rt.epProg", [ "Rt.epCount", "Rt.epProgGo", "Rt.epFreeChains" ] )
        , ( "Rt.epProgGo", [ "Rt.epSymIs", "Rt.epChain" ] )
        , ( "Rt.epChain", [ "Rt.epCount", "Rt.epElem", "Rt.epSymOf", "Rt.epSymIs", "Rt.epPipeline" ] )
        , ( "Rt.epPipeline", [ "Rt.epCount", "Rt.epPipeGo", "Rt.epFreeCmds" ] )
        , ( "Rt.epPipeGo", [ "Rt.epSymIs", "Rt.epCmd" ] )
        , ( "Rt.epCmd"
          , [ "Rt.epSymIs"
            , "Rt.epCount"
            , "Rt.epElem"
            , "Rt.epArgvGo"
            , "Rt.epRedirsGo"
            , "Rt.epProg"
            , "Rt.epFreeArgv"
            , "Rt.epFreeRedirs"
            , "Rt.epFreeChains"
            , "Rt.epCountStdin"
            ]
          )
        , ( "Rt.epArgvGo", [ "Rt.epSymIs", "Rt.epStr", "Rt.cStrFill", "Rt.epFreeArgv" ] )
        , ( "Rt.epRedirsGo", [ "Rt.epSymIs", "Rt.epRedir", "Rt.epFreeRedirs" ] )
        , ( "Rt.epRedir", [ "Rt.epCount", "Rt.epElem", "Rt.epSymOf", "Rt.epSymIs", "Rt.epNum", "Rt.epStr", "Rt.cStrFill" ] )
        , ( "Rt.epCount", [ "Rt.epSymIs" ] )
        , ( "Rt.epSymIs", [] )
        , ( "Rt.epElem", [] )
        , ( "Rt.epNum", [ "Rt.epSymIs" ] )
        , ( "Rt.epStr", [ "Rt.epSymIs" ] )
        , ( "Rt.epSymOf", [ "Rt.epSymIs" ] )
        , ( "Rt.epCountStdin", [] )
        , ( "Rt.epFreeChains", [ "Rt.epFreeCmds" ] )
        , ( "Rt.epFreeCmds", [ "Rt.epFreeCmd" ] )
        , ( "Rt.epFreeCmd", [ "Rt.epFreeArgv", "Rt.epFreeRedirs", "Rt.epFreeChains" ] )
        , ( "Rt.epFreeArgv", [] )
        , ( "Rt.epFreeRedirs", [] )
        -- globLastSlash/globScanGo/globStrLess/globSortShift/globSortGo/
        -- globBuildGo recurse through `App` on their OWN key (the SF2
        -- pattern: the in-frame loop), so they name no self RawCall edge.
        -- cStrFill/cStrLenGo/cStrCopyGo recurse through `App` on their OWN
        -- key (the SF2 fix: App self-tail = the in-frame loop on the
        -- DEFAULT route; the RawCall self-tail is unconditional since Z0), so they
        -- name NO RawCall edge — no entries here.  A future revert to
        -- callR fails TestMain's rt-call-graph check loudly, by design.
        , -- ===== read-file-as-string (zigretire stage 3 GROUP 3B-3).  The
          -- C-heap read loop and the byte memcpy are non-allocating (the
          -- loop state is a malloc'd block; readFull/memGo/malloc/free are
          -- raw), so Rt.readFileGo and Rt.memGo stay frame-free — the
          -- acc/tmp raw pointers are sound across iterations exactly while
          -- no safepoint can intervene, which the partition row pins.  The
          -- prim itself allocates DIRECTLY (cStrOf, the result RawAllocRaw)
          -- — no manual override needed, unlike Rt.exec-plan.
          ( "Rt.read-file-as-string"
          , [ "Rt.cStrFill"
            , "Rt.readFull"
            , "Rt.readFileGo"
            , "Rt.memGo"
            ]
          )
        , ( "Rt.readFileGo", [ "Rt.readFull", "Rt.memGo" ] )
        , ( "Rt.memGo", [] )
        , -- ===== the stage-6 U2 raw-word-ABI die/halt family.  Rt.die is a
          -- rawAbi defun (a WORD param, word result) reached from BOTH the
          -- Mid collector's failure arms (seeded transitively under
          -- QBE_MIDGC=1 via the gc* edges above) and Lower's non-exhaustive
          -- die emission (seeded under QBE_MIDDRIVER=1 via `driverSeeds`
          -- below).  Rt.halt is its 0-arg sibling, reached from Lower's
          -- rt_halt routing under QBE_MIDDRIVER=1.  Both write a static
          -- message via `rawstr` (no allocation) and exit(1); cStrLenGo is
          -- the only RawCall edge.
          ( "Rt.die", [ "Rt.cStrLenGo" ] )
        , ( "Rt.halt", [ "Rt.cStrLenGo" ] )
        , -- ===== the stage-6 A3b meta-walk family.  Rt.cStrEq is a rawAbi
          -- defun (WORD a/b in, WORD 0/1 out) — the meta walk's dynamic
          -- cStr-vs-cStr compare — reached from Rt.metaGo (the 24-B-row
          -- walker); its ONLY RawCall edge is Rt.cStrEqGo (the val-ABI
          -- NUL-terminated byte loop).  Rt.cStrEqGo and Rt.metaGo self-tail
          -- via recur (no RawCall edge) so neither names itself here (the
          -- cStrFill/cStrLenGo rule above).
          ( "Rt.cStrEq", [ "Rt.cStrEqGo" ] )
        , ( "Rt.cStrEqGo", [] )
        , ( "Rt.metaGo", [ "Rt.cStrEq" ] )
        , -- ===== the stage-6 A4a arg loop, and (O5 seat 4b) the arg
          -- PARSER it now calls.  Rt.parseArgsGo was a frame-free val defun
          -- whose only seat call was the rawcall rt_parse_arg (RawCallRaw —
          -- NOT an rtDeps edge), so its edge list was empty; the seat is
          -- gone, so the loop now owns a real Mid edge.  The parser family is
          -- frame-free by construction (malloc + byte/word stores only, no
          -- allocraw/allocvec/LString), which is what lets Rt.parseArg be
          -- called with the unrooted raw abuf pointer in hand.
          ( "Rt.parseArgsGo", [ "Rt.parseArg" ] )
        , ( "Rt.argHasFloatCh", [] )
        , ( "Rt.argIsFloat", [ "Rt.cStrEq", "Rt.argHasFloatCh" ] )
        , ( "Rt.argWs", [] )
        , ( "Rt.argErrGo", [ "Rt.cStrLenGo" ] )
        , ( "Rt.argErrFloat", [ "Rt.argErrGo" ] )
        , ( "Rt.argErrInt", [ "Rt.argErrGo" ] )
        , ( "Rt.parseArg", [ "Rt.argWs", "Rt.argIsFloat", "Rt.argErrFloat", "Rt.argErrInt" ] )
        , -- ===== (O5 seat 4b) the *argv* list + its table entry.
          -- Rt.argvGo ALLOCATES (allocraw for each argument's bytes and
          -- Rt.cons for each cell), so it is in the framed/allocating set;
          -- the accumulator it moves lives in a C-heap slot rooted with
          -- rt_root_push_value, never in a frame slot (a frame slot is not a
          -- root).  Rt.valEntry/valFreeGo are the table's write side: a
          -- linear walk like Rt.valScanGo, no allocation, no safepoint.
          ( "Rt.argvGo", [ "Rt.argvPush" ] )
        , ( "Rt.argvPush", [ "Rt.cStrLenGo", "Rt.cStrCopyGo", "Rt.cons" ] )
        , ( "Rt.valFreeGo", [] )
        , ( "Rt.valEntry", [ "Rt.valScanGo", "Rt.valFreeGo" ] )
        , ( "Rt.argvInstall", [ "Rt.valEntry", "Rt.argvGo", "Rt.rootPushValue", "Rt.rootPop" ] )
        , -- ===== (residuals-A) the low *argv* copy.  `Rt.argvLowCopy`/`argvLowGo`
          -- are `QBE_W32-ONLY` defuns (a stack address is always above the
          -- 4-byte box's bound), so they are ROOTS in `word32Seeds`, not an
          -- edge on `Rt.main` — an edge would name an absent defun at 8 bytes.
          -- Both are malloc/strdup/word-store bodies: no allocation on the GC
          -- heap, no safepoint, so neither joins the framed set.
          ( "Rt.argvLowCopy", [ "Rt.argvLowGo" ] )
        , ( "Rt.argvLowGo", [] )
        , -- ===== the stage-6 A3a driver entry.  Rt.main is a rawAbi defun
          -- (WORD argc/argv in, WORD exit-code out) reached from
          -- driverSeeds; its RawCall edges are Rt.cStrLenGo (the three
          -- not-in-meta writes' lengths), Rt.metaGo (the meta walk) and
          -- Rt.parseArgsGo (the A4a arg loop).  The usage/toomany error paths
          -- reached cStrLenGo before A3b; A3b adds the meta-walk edge, A4a
          -- the arg loop.  Everything else it reaches is a rawcall
          -- (write/exit/getenv/malloc/rt_boot/
          -- rt_root_push_value_array +
          -- A4b's rt_root_push_value/rt_is_program/rt_run_program/
          -- rt_print_value) or a rawstr/rawsym static def — neither is an
          -- rtDeps edge.
          -- STAGE 7 O3 adds Rt.die: the default build's Rt.main carries the
          -- RUN-time half of the MIDGC x MIDHOST refusal (runtime.mid's
          -- QBE_MIDGC-ONLY region), which is a `call Rt.die(...)` and therefore
          -- a call-graph edge this list has to declare (the row that walks
          -- every program key's call targets would otherwise go red).  The
          -- edge costs the emit NOTHING: Rt.die is already a driverSeed ROOT,
          -- so the closure it pulls (Rt.cStrLenGo) is in every artifact
          -- already — an edge, not a new root, exactly like Rt.frame-leave's.
          ( "Rt.main", [ "Rt.cStrLenGo", "Rt.metaGo", "Rt.parseArgsGo", "Rt.argvInstall", "Rt.die", "Rt.rootPushValueArray", "Rt.rootPushValue", "Rt.printValue", "Rt.boot" ] )
        , -- ===== the stage-6 B0 frame machinery.  Rt.frame-enter's RawCall
          -- edges are its one helper; Rt.frame-leave's only edge is Rt.die
          -- (the no-frame panic — Rt.die is already a driverSeed, so this is
          -- a closure edge, not a new root).  Rt.frameBlock (malloc + the
          -- freelist pop, all rawcall/raw-word) names no Rt target.  The
          -- rt_root_push_value_array/rt_root_watermark/rt_root_pop_to calls
          -- are rawcall (RawCallRaw — NOT rtDeps edges), and P1e's bulk-zero
          -- `memset` is likewise a rawcall (RawCallRaw — NOT an rtDeps edge).
          ( "Rt.frame-enter", [ "Rt.frameBlock", "Rt.rootWatermark", "Rt.rootPushValueArray" ] )
        , ( "Rt.frame-leave", [ "Rt.die", "Rt.rootPopTo" ] )
        , ( "Rt.frameBlock", [] )
        , -- ===== THE MID-OWNED ROOT REGISTRY (ZIGHOST Z1).  The six write
          -- seats the frame machinery, the apply family, argvInstall, Rt.main
          -- and the host used to reach through `rawcall rt_root_*` are Mid
          -- defuns now, so each is a REAL call-graph edge.  Rt.rootPush is the
          -- ONE push body (three kinds share it); Rt.rootGrow mallocs + copies
          -- through Rt.copyWords (libc malloc/free — no safepoint, so the whole
          -- registry stays alloc-free from the collector's view and these
          -- defuns stay out of the framed set).
          ( "Rt.rootPushValue", [ "Rt.rootPush" ] )
        , ( "Rt.rootPushPtr", [ "Rt.rootPush" ] )
        , ( "Rt.rootPushValueArray", [ "Rt.rootPush" ] )
        , ( "Rt.rootPush", [ "Rt.rootGrow" ] )
        , ( "Rt.rootGrow", [ "Rt.copyWords" ] )
        , ( "Rt.rootPop", [ "Rt.die" ] )
        , ( "Rt.rootWatermark", [] )
        , ( "Rt.rootPopTo", [ "Rt.die" ] )
        , -- ===== the stage-6 B1 apply family.  Rt.apply/Rt.apply-tail are
          -- rawAbi WRAPPERS (root the caller's f/args, then hand off); their
          -- one RawCall edge each is the val-ABI LOOP.  The loops reach
          -- Rt.callArity (the 33-arm rt_callN dispatch) and Rt.copyWords (the
          -- raw-word Value-array copy) and Rt.die (the non-function/
          -- closure-env panics — already a driverSeed, so these are closure
          -- edges, not new roots).  rt_callN is an aggcall (RawCallAgg — NOT
          -- an rtDeps edge); malloc/rt_root_* are rawcall (RawCallRaw — NOT
          -- rtDeps edges).
          ( "Rt.apply", [ "Rt.applyGo", "Rt.rootPushValueArray", "Rt.rootPop" ] )
        , -- U2 review fix: the CONVENTION GUARD's die is a RawCall edge too —
          -- a caller that does not pass `fslot + 40` must die loudly, not scan
          -- the wrong range.
          ( "Rt.apply-tail", [ "Rt.applyTailGo", "Rt.rootPushValueArray", "Rt.rootPop", "Rt.die" ] )
        , -- STAGE 7 O3-fix: both apply LOOPS' partial arms (`rem > nargs`) now
          -- hand off to Rt.applyPartGo instead of spelling the capture/args
          -- interleave inline, so the edge is theirs AND the host applier's:
          -- ONE defun owns the interleave, so the two routes cannot drift.
          ( "Rt.applyGo", [ "Rt.callArity", "Rt.copyWords", "Rt.die", "Rt.applyPartGo" ] )
        , ( "Rt.applyTailGo", [ "Rt.callArity", "Rt.copyWords", "Rt.die", "Rt.applyPartGo", "Rt.rootPushPtr", "Rt.rootPop" ] )
        , ( "Rt.applyPartGo", [ "Rt.copyWords", "Rt.rootPushPtr", "Rt.rootPop" ] )
        , -- (apply-dispatch U5a) THE STATIC PARTIAL's edges: the general seat it
          -- allocates the kind-6 cell through (a RawCall edge — this defun is
          -- the only caller that is not an apply loop), and nothing else.  Its
          -- copy is a machine-word `while` in its own body, not a call, which is
          -- the point of the seat: no malloc/free and no registry pair per
          -- entry.  `Rt.allocKind` is what keeps it an `allocating` member on
          -- both arms (via `allocationSeats`), i.e. what gives its frame the
          -- root array `capsV` relies on.
          ( "Rt.applyStatic", [ "Rt.allocKind" ] )
        , ( "Rt.callArity", [] )
        , -- Rt.copyWords is the raw-word WRAPPER (malloc the counter cell,
          -- hand off, free); Rt.copyWordsGo is the raw-word LOOP (wload/wstore
          -- + a self-tail recur — no RawCall edge, the cStrFill/[] precedent).
          -- Neither reaches a GC safepoint: malloc/free are libc (RawCallRaw),
          -- not allocvec/allocRaw, so both stay frame-free.
          ( "Rt.copyWords", [ "Rt.copyWordsGo" ] )
        , ( "Rt.copyWordsGo", [] )
        , -- (VAL-REMOVAL V1/U1c-2a) THE VALUE-CELL COPY.  A defun of its own because
          -- a value cell is HALF a machine word at 4 bytes, and `Rt.copyWords`
          -- above is the machine-word copy the runtime's C-shaped blocks need.
          -- It exists only in the 4-byte runtime TEXT (a `QBE_W32-ONLY` region
          -- in runtime.mid), so at 8 bytes the key resolves to no defun and
          -- nothing is emitted: the entry is what lets the 4-byte walk reach it,
          -- and the 8-byte emit stays byte-identical (the corpus is the proof).
          ( "Rt.copyVals", [ "Rt.copyValsGo" ] )
        , ( "Rt.copyValsGo", [] )
        , -- (apply-dispatch U0) THE APPLY-SITE CENSUS's own edges.  These keys
          -- exist ONLY when the driver appended osier-compiler/apply-census.mid
          -- to the runtime text (QBE_APPLY_CENSUS=1), so on every default
          -- compile the rows name keys no program carries and nothing walks
          -- them — `keepRtDependencies` tolerates a key it cannot resolve, and
          -- the absence is what makes the census unreachable, not an error.
          -- `Rt.censApplySite`'s atexit target is a rawsym CODE ADDRESS, not a
          -- call, so the seed list names `Rt.censApplyDump` directly.
          ( "Rt.censApplyDump", [ "Rt.censApplyDumpGo" ] )
        , ( "Rt.censApplyDumpGo", [ "Rt.censApplyDumpOne" ] )
        , ( "Rt.censApplyDumpOne", [ "Rt.gcNumOut" ] )
        , -- Q1b stage 1: the tcall staging seat's only RawCall edge is the same
          -- raw-word Value-array copy (allocvec is a raw node, not an edge).
          ( "Rt.stage-tail", [ "Rt.copyWords" ] )
        , -- U2: the F-site staging seat — same shape, same single edge.
          ( "Rt.stage-apply", [ "Rt.copyWords" ] )
        , -- ===== THE STAGE 7A MID HOST (QBE_MIDHOST).  One entry per host
          -- defun, exactly its RawCall targets — the machine's call graph,
          -- declared by hand like every other Rt->Rt edge (`reach` never walks
          -- an Rt body that is only seeded).  The ROOTS are `hostSeeds`, NOT
          -- an edge from Rt.main: Rt.main is seeded unconditionally ($main is
          -- in every artifact), so an edge here would pull the host into the
          -- default route and move all 159 corpus hashes.  See midHostMarker.
          -- The dispatch's edges are the ctor arms (Succeed/Fail/AndThen/
          -- OnError/Now/Quit land in complete*/pushFrame; 7B-7E's leaves land
          -- in their own seated defuns) plus hostArity/cStrEq for the tag
          -- probe and hostDieErr for the note below.
          --
          -- STAGE 7E DELETED ( "Rt.hostDieUnported", [ "Rt.hostDieErr" ] ).
          -- It was the porting gate: 7A-7D had 18 of twenty ctors, and the
          -- other two had to die loudly.  7E implements ListDir and Stat, so
          -- no ctor routes there any more and the seat was removed from the
          -- rawAbi set, the arity record and this table alike.  The dispatch's
          -- tail is now the ZIG's unhandled-ctor arm, hostDieErr with its own
          -- `unhandled Task effect: ` prefix.
          ( "Rt.hostDieErr", [ "Rt.cStrLenGo" ] )
        , ( "Rt.dieErr", [ "Rt.hostDieErr" ] )
        , ( "Rt.hostNowMs", [] )
        -- hostInit ALLOCATES ONLY: the slot array is EMPTY when it returns, and
        -- the run-lifetime root is pushed by `Rt.hostRun`.  A root pushed inside
        -- a frame is truncated by that frame's own leave (MEASURED: the word arm
        -- gave hostInit a frame for its `mknum` boxing seat and the root died
        -- there) — see runtime.mid's `Rt.hostInit`.
        , ( "Rt.hostInit", [] )
        , ( "Rt.hostIsProgram", [ "Rt.cStrEq" ] )
        , ( "Rt.hostArity", [ "Rt.cStrEq" ] )
        , -- STAGE 7 O3-fix: the applier's rawcall set grew by the two non-call
          -- edges its three nargs/rem arms need — Rt.applyPartGo (the partial
          -- arm; a call edge, because the interleave is a defun) and Rt.die
          -- (the saturated arm's missing-env guard, the SAME message and the
          -- same condition as applyGo's).  Rt.callArity is still the
          -- saturated napp == 0 seat (trap 1) and Rt.apply/Rt.applyGo are
          -- still absent from it by pin.
          -- The SELF edge is real and is the over-applied arm: `nargs > rem`
          -- applies the first `rem` through this same seat (a recursive call,
          -- which lands in one of the other two arms) and `recur`s on the
          -- result with the rest.  keepRtDependencies closes over cycles, so a
          -- key that names itself costs the seed walk nothing.
          ( "Rt.apply-at", [ "Rt.dieErr", "Rt.callArity", "Rt.applyPartGo", "Rt.die", "Rt.apply-at" ] )
        , ( "Rt.hostCall", [ "Rt.apply-at" ] )
        , ( "Rt.hostClearGo", [] )
        , ( "Rt.hostClearFrom", [ "Rt.hostClearGo" ] )
        , ( "Rt.hostDeactivate", [ "Rt.hostClearFrom" ] )
        , ( "Rt.hostSpawnAt", [ "Rt.hostClearFrom" ] )
        , ( "Rt.hostSpawnFind", [ "Rt.dieErr", "Rt.hostSpawnAt" ] )
        , ( "Rt.hostSpawn", [ "Rt.hostSpawnFind" ] )
        , ( "Rt.hostSpawnFromCmd", [ "Rt.hostSpawn" ] )
        , ( "Rt.hostPushFrame", [ "Rt.dieErr" ] )
        , ( "Rt.hostDispatch", [ "Rt.hostDeactivate", "Rt.hostArity", "Rt.cStrEq", "Rt.hostCompleteOk", "Rt.hostCompleteErr", "Rt.hostPushFrame", "Rt.hostNowMs", "Rt.hostDieErr", "Rt.hostWriteStr", "Rt.hostReadLine", "Rt.hostWriteFileLeaf", "Rt.hostLeafReadFile", "Rt.hostLeafExec", "Rt.hostLeafListDir", "Rt.hostLeafStat", "Rt.hostLeafSpawn", "Rt.hostLeafAsk", "Rt.hostStdinReady", "Rt.getenv", "Rt.setenv", "Rt.cd", "Rt.getcwd", "Rt.getpid", "Rt.glob" ] )
        , ( "Rt.hostCompleteOk", [ "Rt.hostDeliver", "Rt.hostCall" ] )
        , ( "Rt.hostCompleteErr", [ "Rt.hostDeactivate", "Rt.hostCall" ] )
        , ( "Rt.hostDeliver", [ "Rt.hostCall", "Rt.hostDeactivate", "Rt.hostSpawnFromCmd" ] )
        , ( "Rt.hostStepGo", [ "Rt.hostDispatch" ] )
        , ( "Rt.hostStep", [ "Rt.hostStepGo" ] )
        , ( "Rt.hostStepAllGo", [ "Rt.hostStep" ] )
        , ( "Rt.hostStepAll", [ "Rt.hostStepAllGo" ] )
        , ( "Rt.hostRunLoop", [ "Rt.hostStepAll", "Rt.hostFlushExpiredSleeps", "Rt.hostRunnableScan", "Rt.hostPollTimeout", "Rt.hostRebuildPollfds", "Rt.hostDrainReady", "Rt.hostReapChildren", "Rt.hostCompleteReady", "Rt.hostReapBlocking", "Rt.dieErr" ] )
        , ( "Rt.hostRun", [ "Rt.hostInit", "Rt.rootPushValueArray", "Rt.hostSpawnFromCmd", "Rt.hostRunLoop", "Rt.hostCleanupAll", "Rt.hostKidShutdown", "Rt.rootPop" ] )
        , -- ===== THE STAGE 7B SYNCHRONOUS LEAVES + THE DEADLINE MACHINERY.
          -- Same rule as the 7A block above: one entry per host defun, exactly
          -- its `call Rt.*` targets.  The prim leaves' targets (Rt.getenv/
          -- setenv/cd/getcwd/getpid/glob) are the GROUP 3A/3B defuns, whose
          -- own edges are declared further up — that is why the closure pulls
          -- the whole prim (Rt.glob's cons/intern included) into an arm-B
          -- binary and into nothing on the default route.
          ( "Rt.hostWriteAll", [] )
        , ( "Rt.hostWriteStr", [ "Rt.cStrFill", "Rt.hostWriteAll" ] )
        , ( "Rt.hostWriteFileLeaf", [ "Rt.cStrFill", "Rt.hostWriteStr" ] )
        , ( "Rt.hostLineGrow", [ "Rt.memGo" ] )
        , ( "Rt.hostReadLineLoop", [ "Rt.hostLineGrow" ] )
        , ( "Rt.hostReadLineFd", [ "Rt.hostReadLineLoop", "Rt.memGo" ] )
        , ( "Rt.hostReadLine", [ "Rt.hostReadLineFd" ] )
        , ( "Rt.hostSleepScan", [] )
        , ( "Rt.hostNearestSleep", [ "Rt.hostSleepScan" ] )
        , ( "Rt.hostPollTimeout", [ "Rt.hostNearestSleep", "Rt.hostNowMs" ] )
        , ( "Rt.hostSleepComplete", [ "Rt.hostCompleteOk" ] )
        , ( "Rt.hostFlushExpiredSleeps", [ "Rt.hostNowMs", "Rt.hostSleepScan", "Rt.hostSleepComplete" ] )
        , ( "Rt.hostRunnableScan", [] )
        , -- ===== THE STAGE 7C fd TABLE + THE POLL.  Same rule again: one entry
          -- per host defun, exactly its `call Rt.*` targets.  `hostSetNonblocking`
          -- has NO Rt target at all — its one call is the DECLARED `fcntl`
          -- (explicitly not a rawcallArity row, so not a RawCall symbol), which
          -- is also why its edge list is empty rather than missing.
          ( "Rt.hostRfGrow", [ "Rt.memGo" ] )
        , ( "Rt.hostReadFileDrain", [ "Rt.hostRfGrow", "Rt.memGo" ] )
        , ( "Rt.hostReadFileComplete", [ "Rt.memGo", "Rt.hostCompleteOk" ] )
        , ( "Rt.hostLeafReadFile", [ "Rt.cStrFill", "Rt.hostReadFileDrain", "Rt.hostReadFileComplete", "Rt.hostCompleteOk" ] )
        , ( "Rt.hostPollFd", [] )
        , ( "Rt.hostAddPoll", [ "Rt.hostPollFd", "Rt.dieErr" ] )
        , ( "Rt.hostRebuildPollGo", [ "Rt.hostAddPoll" ] )
        , ( "Rt.hostRebuildPollfds", [ "Rt.hostRebuildPollGo" ] )
        , ( "Rt.hostPollEntry", [ "Rt.hostReadFileDrain", "Rt.hostReadFileComplete", "Rt.hostExecDrainOut", "Rt.hostExecDrainErr" ] )
        , ( "Rt.hostDrainReadyGo", [ "Rt.hostPollEntry" ] )
        , ( "Rt.hostDrainReady", [ "Rt.hostDrainReadyGo" ] )
        , ( "Rt.hostCleanupGo", [ "Rt.hostEpFreePlan", "Rt.hostCloseFd" ] )
        , ( "Rt.hostCleanupAll", [ "Rt.hostCleanupGo" ] )
        , ( "Rt.hostSetNonblocking", [] )
        , -- ===== THE STAGE 7D EXEC.  Same rule again: one entry per host defun,
          -- exactly its `call Rt.*` targets.  The DECODER (`Rt.epProg` and the
          -- Rt.ep* family) and the SYNCHRONOUS runner (`Rt.exec-plan`) are
          -- pre-existing keys with their own edges further up, which is why
          -- the async leaf pulls the whole plan machinery into an arm-B binary
          -- and into nothing on the default route.
          ( "Rt.hostEpCbuf", [ "Rt.cStrFill" ] )
        , ( "Rt.hostSingleCommandArgv", [] )
        , ( "Rt.hostCloseFd", [] )
        , ( "Rt.hostEpFreePlan", [ "Rt.epFreeChains" ] )
        , ( "Rt.hostExecChild", [ "Rt.hostCloseFd", "Rt.childBuiltin", "Rt.wStr" ] )
        , ( "Rt.hostCStrOf", [ "Rt.memGo" ] )
        , ( "Rt.hostExOutGrow", [ "Rt.memGo" ] )
        , ( "Rt.hostExErrGrow", [ "Rt.memGo" ] )
        , ( "Rt.hostExOutEof", [ "Rt.hostCloseFd" ] )
        , ( "Rt.hostExErrEof", [ "Rt.hostCloseFd" ] )
        , ( "Rt.hostExecDrainOutGo", [ "Rt.hostExOutEof", "Rt.hostExOutGrow", "Rt.memGo" ] )
        , ( "Rt.hostExecDrainErrGo", [ "Rt.hostExErrEof", "Rt.hostExErrGrow", "Rt.memGo" ] )
        , ( "Rt.hostExecDrainOut", [ "Rt.hostExecDrainOutGo", "Rt.hostExOutEof" ] )
        , ( "Rt.hostExecDrainErr", [ "Rt.hostExecDrainErrGo", "Rt.hostExErrEof" ] )
        , ( "Rt.hostRegisterChild", [] )
        , ( "Rt.hostReapGo", [ "Rt.waitStatusCode" ] )
        , ( "Rt.hostReapChildren", [ "Rt.hostReapGo" ] )
        , ( "Rt.hostReapBlockGo", [ "Rt.waitStatusCode" ] )
        , ( "Rt.hostReapBlocking", [ "Rt.hostReapBlockGo" ] )
        , ( "Rt.hostExecComplete", [ "Rt.hostCStrOf", "Rt.cons", "Rt.hostEpFreePlan", "Rt.hostCompleteOk" ] )
        , ( "Rt.hostCompleteReadyGo", [ "Rt.hostExecComplete" ] )
        , ( "Rt.hostCompleteReady", [ "Rt.hostCompleteReadyGo" ] )
        , ( "Rt.hostLeafExec", [ "Rt.hostEpCbuf", "Rt.epProg", "Rt.hostDieErr", "Rt.hostSingleCommandArgv", "Rt.epFreeChains", "Rt.exec-plan", "Rt.hostCompleteOk", "Rt.hostExecChild", "Rt.hostSetNonblocking", "Rt.hostRegisterChild" ] )
        , -- ===== THE STAGE 7E DIR/STAT LEAVES.  Same rule again: one entry per
          -- host defun, exactly its `call Rt.*` targets.  `Rt.revGo` is the
          -- list flip the walk needs (the accumulator is built in reverse
          -- order, since each record is PREPENDED), and `Rt.cons`/`Rt.@p`/
          -- `Rt.intern` are the record builders' primitive forms — the Zig's
          -- values.valCons/values.valSymbol/runPrim("@p"), which is why the
          -- record shape is an ASSOC CHAIN and not a compiled vector.
          ( "Rt.hostLeafListDir", [ "Rt.cStrFill", "Rt.hostListDirDrain", "Rt.revGo", "Rt.hostCompleteOk" ] )
        , ( "Rt.hostListDirDrain", [ "Rt.hostListDirChunk" ] )
        , ( "Rt.hostListDirChunk", [ "Rt.cStrLenGo", "Rt.hostCStrOf", "Rt.hostDirIsDir", "Rt.hostDirRecord" ] )
        , ( "Rt.hostDirIsDir", [] )
        , ( "Rt.hostDirRecord", [ "Rt.@p", "Rt.intern", "Rt.cons" ] )
        , ( "Rt.hostLeafStat", [ "Rt.cStrFill", "Rt.hostStatRecord", "Rt.hostCompleteOk" ] )
        , ( "Rt.hostStatRecord", [ "Rt.cons", "Rt.@p", "Rt.intern" ] )
        , -- ===== THE STAGE S3 PERSISTENT-CHILD SEAT (the F-E gap).  Same rule
          -- again: one entry per host defun, exactly its `call Rt.*` targets.
          -- The plan machinery (`Rt.epProg`, `Rt.hostSingleCommandArgv`,
          -- `Rt.epFreeChains`) is SHARED with 7D's exec leaf, so a program that
          -- uses either seat pays for one decoder, not two; and `hostKidChild`
          -- reuses 7D's child arm (`Rt.childBuiltin`, `Rt.wStr`) rather than
          -- growing a second one.
          ( "Rt.hostKidFree", [] )
        , ( "Rt.hostKidFind", [] )
        , ( "Rt.hostKidChild", [ "Rt.hostCloseFd", "Rt.childBuiltin", "Rt.wStr" ] )
        , ( "Rt.hostLeafSpawn", [ "Rt.hostEpCbuf", "Rt.epProg", "Rt.hostSingleCommandArgv", "Rt.epFreeChains", "Rt.hostKidFree", "Rt.hostKidChild", "Rt.hostCompleteOk" ] )
        , ( "Rt.hostEmptyStr", [] )
        , ( "Rt.hostLeafAsk", [ "Rt.hostKidFind", "Rt.hostWriteStr", "Rt.hostReadLineFd", "Rt.hostEmptyStr", "Rt.hostCompleteOk" ] )
        , ( "Rt.hostStdinReady", [ "Rt.hostPollRevent" ] )
        , ( "Rt.hostPollRevent", [] )
        , ( "Rt.hostKidShutdownGo", [] )
        , ( "Rt.hostKidShutdown", [ "Rt.hostKidShutdownGo" ] )
        ]


keepRtDependencies : List String -> List String
keepRtDependencies roots =
    let
        -- RTDEPS IS BUILT ONCE PER CALL, NOT ONCE PER QUEUE ELEMENT.  It is a
        -- 0-arity TOP-LEVEL value, and this emit has no load-time initialiser:
        -- every REFERENCE to it is a `call` to a defun that rebuilds the whole
        -- 83-entry Dict (no memo guard).  The walk below references it once
        -- per queue element, i.e. once per Rt key it closes over — MEASURED
        -- (2026-10-19, a counter at the seeded defun's entry): 1 289 entries
        -- per compile of the profiler's small workload, 28.45% of that run's
        -- CPU.  Bound here, the emitted closure CAPTURES it, so a call of
        -- keepRtDependencies builds the Dict once however large the closure.
        deps0 =
            rtDeps

        step : List String -> List String -> List String
        step acc queue =
            case queue of
                [] ->
                    List.reverse acc

                key :: rest ->
                    if List.member key acc then
                        step acc rest

                    else
                        case Dict.get key deps0 of
                            Just deps ->
                                step (key :: acc) (deps ++ rest)

                            Nothing ->
                                step (key :: acc) rest
    in
    step [] roots


{-| The Rt defun keys the collector needs, transitively closed over the
`rtDeps` edges above.  Seeded by Mid.Qbe.Lower when QBE_MIDGC=1: the two
allocating seats (`Rt.allocVector`/`Rt.allocRaw`) are the only roots, and
the mark/sweep machinery (`Rt.collect` and its walkers) follows them.
-}
gcSeeds : List String
gcSeeds =
    keepRtDependencies [ "Rt.allocVector", "Rt.allocRaw" ]


{-| THE NURSERY'S SEED ROOT (GC NURSERY unit): the scavenge entry point, whose
rtDeps closure above pulls in the whole young family.  Seeded by Lower ONLY
when the QBE_MIDGC_YOUNG=1 build flag is on (the surface defuns exist only
then); the young dispatch sites in Rt.gcAlloc / Rt.collect are inside the
spliced region, so nothing else needs to name these keys.
-}
youngGcSeeds : List String
youngGcSeeds =
    keepRtDependencies [ "Rt.gcScavenge", "Rt.vecStoreYoung" ]


{-| THE 4-BYTE WORD'S SEED ROOT (VAL-REMOVAL V1/U1c-2a): `Rt.copyVals`, the
VALUE-CELL copy — `Rt.copyWords`'s twin for a block whose cells are half a
machine word.  It is the `wordArmSeeds` shape again, one axis over: its DEFUN
lives inside a `QBE_W32-ONLY` region in runtime.mid (so it does not exist at 8
bytes at all), while its CALLERS (`Rt.applyPartGo`/`Rt.applyTailGo`) are SHARED
defuns whose `rtDeps` rows are followed on BOTH widths — so an edge there would
name an absent defun at 8 bytes and the checker would refuse the compile
(`unknown global Rt.copyVals`, MEASURED).  A root, added by `Lower.lowerArm`
only when the instance's word is 4 bytes, is the one shape that works.

WHY IT EXISTS AT ALL: the apply family copies VALUE cells, and at 4 bytes a
value cell is half a machine word — `Rt.copyWords` would copy two cells' worth
of bytes per step and leave the odd tail unwritten (a wrong capture block, read
back as params).

THE SECOND KIND (residuals-A): `Rt.argvLowCopy`/`Rt.argvLowGo` — the low C-heap
copy of `Rt.main`'s `argv`.  Same shape and same reason: both defuns live
inside a `QBE_W32-ONLY` region (a stack address is ALWAYS above the 4-byte
box's bound, so the copy is a 4-byte-only fix), while the CALLER (`Rt.main`) is
SHARED and is a seed root in every artifact — so an `rtDeps` edge
`Rt.main -> Rt.argvLowCopy` would name an absent defun at 8 bytes.  A root,
added only when the word is 4 bytes.  Their own `rtDeps` rows carry the
`argvLowCopy -> argvLowGo` edge.
-}
word32Seeds : List String
word32Seeds =
    keepRtDependencies [ "Rt.copyVals", "Rt.argvLowCopy" ]

{-| The Mid-routed CONSTRUCTOR seeds (zigretire stage 5): the Rt defuns Lower
retargets a surface construct to under QBE_MIDGC=1 — `Rt.con` (the ADT
constructor) and its transitive closure.  Seeded alongside `gcSeeds` when the
hatch is on, because Lower's `lowerCon` names `q_Rt_con` directly (it is not
a prim, so the used-prim census does not seed it).
-}
conSeeds : List String
conSeeds =
    keepRtDependencies [ "Rt.con" ]


{-| The Mid-routed CLOSURE seed (zigretire stage 5 PART 2): `Rt.closure` (the
closure env allocator) and its transitive closure — Rt.closureFill, the
0-based copy loop.  Seeded alongside `conSeeds` when the hatch is on, because
Lower's `lowerClosure` names `q_Rt_closure` directly (it is not a prim, so the
used-prim census does not seed it).
-}
closureSeeds : List String
closureSeeds =
    keepRtDependencies [ "Rt.closure" ]


{-| (perf word-arm-area3rt) THE WORD-ARM-ONLY SEATS.  Every key here exists in
runtime.mid ONLY inside a `QBE_WORDVAL-ONLY` region, so seeding it on the val arm
is not "an unused defun" — the checker resolves the key and refuses the compile
(`unknown global Rt.kindHdr`, MEASURED).  It therefore cannot ride the normal
`rtDeps` edges: an edge on a SHARED defun (`Rt.con -> Rt.allocKind`) is followed
on both arms.  These are ROOTS instead, added by `Lower.lowerArm` only when the
word arm is on; their own `rtDeps` entries then pull in gcInit/gcAlloc/die.

WHY THEY ARE NEEDED AT ALL: the seed walk is what decides which Rt defuns are
EMITTED, and a runtime.mid call edge to a defun that is never seeded links
cleanly on the val arm and dies as an undefined symbol on the word arm —
MEASURED (`undefined reference to q_Rt_x2ekindHdr` on the first word-arm link of
a real program, because VR3c added the defun and the calls but no seed).

`Rt.symToStr` IS THE SECOND KIND (perf word-arm-letdestr): its DEFUN is not
inside a splice region — it exists on both arms — but only the WORD arm's
`Rt.value` CALLS it (the val splice is `cStrLenGo` + a direct `mkstr`), and
`Rt.value`'s `rtDeps` row cannot carry the edge without emitting a dead defun on
the val arm for every program that looks a symbol up (MEASURED: the corpus moved
8 `exec*` .ssa hashes, all of them only gaining `q_Rt_x2esymToStr`).  So it is
seeded HERE, where the seed exists only under `layout.heapTagIsKind`.  MEASURED
without it: `taskpure`/`taskseq` died at LINK, `undefined reference to
q_Rt_x2esymToStr`.

THE ALLOCATION CENSUS'S FIVE (QBE_ALLOC_CENSUS): `Rt.censInit`/`censBump`/
`censTick`/`censKind`/`censDump` are word-arm-only defuns CALLED FROM SHARED
ones (gcInit, gcAlloc, Rt.apply, Rt.apply-tail, Rt.main), so — the
`Rt.con -> Rt.allocKind` case above — no `rtDeps` edge may name them: an edge
on a shared defun is followed on both arms and the val arm would go "unknown
global".  Same failure class, same remedy: roots here.  They have no `rtDeps`
rows of their own because everything they call (`Rt.gcNumOut`/`Rt.gcNum`) is
already emitted on every arm.

THE SEAT CENSUS'S TWO (`Rt.censSeat`/`censSeatLine`, affine U0) ride the same
list for the same reason: `censSeat` is called from the word-arm half of
`Rt.allocVector`/`allocRaw` (SHARED defuns) and from `Rt.censDump`, and
`censSeatLine` only from `censDump`.  Unseeded, the word arm links and dies
(`undefined reference to q_Rt_x2ecensSeat`) — the `Rt.censTick` lesson above,
so they are seeded with it rather than rediscovered.
-}
wordArmSeeds : List String
wordArmSeeds =
    keepRtDependencies [ "Rt.allocKind", "Rt.allocCons", "Rt.allocFloat", "Rt.allocSym", "Rt.allocRecord", "Rt.boxInt", "Rt.recEqGo", "Rt.kindHdr", "Rt.mkStream", "Rt.symToStr", "Rt.censInit", "Rt.censBump", "Rt.censTick", "Rt.censSeat", "Rt.censSeatLine", "Rt.censKind", "Rt.censDump" ]


{-| THE SEATS LOWER NAMES DIRECTLY (zighost Z2/Z3): the plain vec-store writer
and the per-Desc closure-cache slot.  Neither is a prim (so the used-prim
census does not seed them) and neither is a collector defun (so `gcSeeds`
does not either), yet both are ALWAYS PRESENT and always emitted when Lower's
RawVecStore arm / `lowerGRefValue` names them.

The YOUNG vec-store seat is the exception: its body lives in runtime.mid's
QBE_MIDGC_YOUNG-ONLY region, so it is seeded from `youngGcSeeds` instead — an
always-present row here naming it would drag an absent defun into a plain
build's seed closure and Lower would die "unknown global".
-}
lowerSeatSeeds : List String
lowerSeatSeeds =
    keepRtDependencies [ "Rt.vecStorePlain", "Rt.globalClosure" ]


{-| (mid-c G2) THE STRUCT-PARAM ROOT SEEDS: the two registry defuns a defun
with rooted val-class struct-param fields calls from LOWER-GENERATED sites
(`Rt.rootPushValue` per field word after the entry copy, `Rt.rootPopTo` at
every exit).  The closure is `rtDeps`' (push -> rootPush -> rootGrow ->
copyWords, popTo -> die), so seeding the two roots pulls the whole push body.

GATED, NOT ALWAYS-ON (the lesson `hostSeeds`/`youngGcSeeds` carry): these
defuns are named by LOWER, never by a surface prim, so nothing else can seed
them — but seeding them unconditionally would add them to EVERY artifact and
move the corpus for a program that takes no struct parameter at all.
`Mid.Qbe.Lower` seeds this list only when a reached defun has a rootable
val-class struct parameter, which is exactly when a push is emitted.
-}
structRootSeeds : List String
structRootSeeds =
    keepRtDependencies [ "Rt.rootPushValue", "Rt.rootPopTo" ]


{-| (apply-dispatch U0) THE APPLY-SITE CENSUS — the four defuns that live in
`osier-compiler/apply-census.mid`, a text FRAGMENT the drivers append to
runtime.mid's text when `QBE_APPLY_CENSUS=1` (run.js's `RUNTIME_MID_APPLY`;
`selfhost/NativeMain.elm` reads the same file).  Three of the four are reached
from the first one and `Rt.censApplyDump` from nowhere but a `rawsym` code
address, so they are ROOTS, not an rtDeps closure — and they must therefore be
seeded ONLY when `Runtime.applyCensus` says the program defines them: seeding
them unconditionally on a default compile would name four absent keys and fail
loudly (the `wordArmSeeds` lesson, `unknown global`), while pruning them is
what keeps the knob-off emit byte-identical.
-}
applyCensusSeeds : List String
applyCensusSeeds =
    keepRtDependencies [ "Rt.censApplySite", "Rt.censApplyDump", "Rt.censApplyDumpGo", "Rt.censApplyDumpOne" ]


{-| THE RAW-WORD DEFUN CONVENTION (stage 6 U2, plan obs-4): the Rt keys that
lower with a WORD calling convention instead of the lean `:val` ABI — their
defuns emit `(params Base L, ret Base L/W)` and every caller (Lower-generated
sites AND surface `call` sites) emits a matching WORD call.
`driverSeeds` (below) is the seed list, `seeds`/`gcSeeds`/`conSeeds`/
`closureSeeds` are the `:val` ones.
  * B6 CHANGED THIS SET'S ROLE: it is no longer the ONLY place the ABI class
    is declared.  The class is now DERIVED from the signature (`abiTable`
    below, plan Q7) for every surface and user defun; THIS set is the
    OVERRIDE that keeps the THREE aggregate-returning keys (Rt.apply,
    Rt.apply-tail, Rt.applyTailGo — all-word parameters, `val` results) on the
    word side, where the signature rule alone would move them and the corpus
    with them.  The other keys are word-ABI because their signatures say so;
    declaring them here as well is what makes the two statements agree, and
    TestMain pins that they do (the `derived == rawAbi` row).  U3b removed
    Rt.tail-known and Rt.bounce from this set with their bodies.
-}
rawAbi : Set String
rawAbi =
    Set.fromList
        [ "Rt.cStrEq"
        , "Rt.die"
        , "Rt.halt"
        , "Rt.main"
        , -- ===== the stage-6 B0 frame machinery (raw-word ABI: word in/out).
          -- Rt.frame-enter/leave are the raw-word pair the prologue/return
          -- retarget reaches; Rt.frameBlock (the freelist pop-or-malloc) is a
          -- word helper so the rawAbi->rawAbi `call` stays on the raw-word
          -- path.  P1e's bulk-zero is a rawcall memset (RawCallRaw — no
          -- rawAbi defun), so frameZero no longer exists.
          "Rt.frame-enter"
        , "Rt.frame-leave"
        , "Rt.frameBlock"
        , -- ===== the stage-6 B1 apply family.  Rt.apply/Rt.apply-tail are
          -- raw-word defuns whose RESULT is an AGGREGATE (the stage-6 B1
          -- rawAbi-ret-class extension — Mid.Qbe.Lower.rawAbiRetClass maps
          -- them to Agg "val"): 3 word params (fslot *Value,
          -- args [*]Value, nargs), reached from Lower's rtApply retarget.
          -- U3a flipped their class to `:val` and U3b deleted the `:ret` one
          -- outright, so NO rawAbi key returns `:ret` any more.
          "Rt.apply"
        , "Rt.apply-tail"
        , -- (apply-dispatch U5a) THE STATIC PARTIAL's seat.  The same override
          -- shape as Rt.apply one line up and Rt.globalClosure below: all-word
          -- parameters (the descriptor's address, the caller's staged arg
          -- block, the count) with an aggregate `val` result, so
          -- `Ast.allWordSig` alone would classify it value-ABI and the hand set
          -- is what keeps it on the word side.  Lower's `rtStaticPart` names it
          -- directly, which is why it is also a `driverSeeds` root.
          "Rt.applyStatic"
        , -- ===== the stage-6 B1fix copyWords WORD pair.  Rt.copyWords (the
          -- wrapper: dst/src/n word params, allocates the counter cell) and
          -- Rt.copyWordsGo (the loop: dst/src/cnt word params, self-tail
          -- `recur` on its three constant params with the count in the cell)
          -- are BOTH rawAbi word defuns — no :val on the copy path (the same
          -- frameZero discipline), removing the per-word blit/boxing.
          "Rt.copyWords"
        , "Rt.copyWordsGo"
        , -- ===== zighost Z2's VEC-STORE SEAM.  Both writers are all-word
          -- signatures, so the B6 rule derives them anyway; declaring them
          -- here is what makes the two statements AGREE (the B6 THE TABLE row
          -- asserts derived == rawAbi over the shipped text), and the arity
          -- record is what checks every call site's 3 words.
          "Rt.vecStorePlain"
        , "Rt.vecStoreYoung"
        , -- ===== U3a's TAIL LOOP.  Rt.applyTailGo was a lean `:val` defun with
          -- TWO `val` parameters (state, f) until the apply chain's hops became
          -- `tcall`s: J16 refuses a `val` parameter on a TailDefun, because a
          -- val crosses a tcall as a pointer into the caller's frame and the
          -- tcall tears that frame down.  So the loop's parameters are WORDS —
          -- (state, fslot), where fslot is the address of the 40-byte cell
          -- holding the current closure — and the signature (word, word) ->
          -- val lands on the word side by OVERRIDE, exactly the shape
          -- Rt.globalClosure below has.
          --
          -- WHY A FRAME-FREE rawAbi BODY IS SOUND HERE (the design's stated
          -- reason for keeping the loop lean): the loop-carried closure must be
          -- GC-scanned across the hops' safepoints, and it IS — cell 0 of the
          -- staged block is inside the kind-2 registration Rt.apply-tail
          -- pushes (`live = nargs + 1` from the block base), so the collector
          -- rewrites it in place.  The defun's own `val f = vecload(fslot, 0)`
          -- is a per-iteration READ, never live across a safepoint — and the
          -- claim is about the READ, not about the arm being alloc-free: the
          -- saturated arm DOES allocate (the arg copy at runtime.mid:8107) and
          -- simply never reads `f` after it; the over arm's `rt_call2r` hop
          -- ends in a SELF `tcall` that re-derives the closure from cell 0 on
          -- the next iteration; and the partial arm passes `f` to
          -- Rt.applyPartGo BEFORE that call allocates.
          "Rt.applyTailGo"
        , -- ===== zighost Z3's CLOSURE CACHE.  Its signature is (word) -> val,
          -- so the B6 signature rule would put it on the VALUE side; this
          -- override is load-bearing (that is the override's whole purpose),
          -- and the ret class is Agg "val" (Lower.rawAbiRetClass) — the
          -- deleted Zig seat's sret ABI.
          "Rt.globalClosure"
        , -- Q1b stage 1: the tcall STAGING seat.  An all-word signature
          -- ((argblock, nargs) -> buf), so the B6 rule derives it; declaring
          -- it here is what keeps the derived set and this table in step (the
          -- B6 THE TABLE row asserts they agree over the shipped text), and
          -- rawAbiArity is what checks both the defun and Lower's call site.
          "Rt.stage-tail"
        , -- U2: the F-site STAGING seat — an all-word signature
          -- ((fslot, argblock, nargs) -> buf), derived by the B6 rule and
          -- declared here for the same reason as Rt.stage-tail above.
          "Rt.stage-apply"
        , -- ===== THE STAGE 7A HOST's die family (QBE_MIDHOST).  These are not
          -- driver seats: they are declared so the B6 RULE's derived set (an
          -- all-word SIGNATURE) and this table agree — they are word-ABI by
          -- signature, and declaring them keeps the two statements of one fact
          -- from drifting.  Rt.die's own precedent: a die takes the raw C
          -- string it prints.
          "Rt.dieErr"
        , "Rt.hostDieErr"
        , -- ===== THE MID-OWNED ROOT REGISTRY (ZIGHOST Z1): eight word-ABI
          -- defuns, word-ABI by SIGNATURE (all-word params, word result), so
          -- they land in the derived set and are declared here to keep the two
          -- statements of one fact in step.  Rt.rootPush is the ONE push body
          -- (kind, slot, np), the three public pushes are its 1/1/2-param
          -- spellings, and Rt.rootWatermark/Rt.rootPop/Rt.rootPopTo are the
          -- depth seats.
          "Rt.rootGrow"
        , "Rt.rootPush"
        , "Rt.rootPushPtr"
        , "Rt.rootPushValue"
        , "Rt.rootPushValueArray"
        , "Rt.rootPop"
        , "Rt.rootWatermark"
        , "Rt.rootPopTo"
        , -- ===== AREA 4 (perf word-arm-area4): the BOXED INTEGER seat.  An
          -- all-word PARAMETER with a `:val` RESULT, i.e. exactly the
          -- `Rt.globalClosure` shape — so the B6 signature rule would move it
          -- to the value ABI and the override is load-bearing, and the ret
          -- class is `Agg "val"` (Lower.rawAbiRetClass).  The parameter is a
          -- raw i64 because that is what the emitter holds when a value does
          -- not fit the i61 fixnum.
          "Rt.boxInt"
        ]


{-| THE rawAbi ARITY RECORD (stage 6 A1, U2 review nice-to-have 5): the ONE
place the raw-word defuns' param counts are declared, beside the `rawAbi`
set above (which keys are word-ABI) — the two tables are the convention.
Checked by Mid.Qbe.Lower against the defun's ACTUAL params at lowerDefun
(a param added in U3-U5 without touching this record is a compile Err, not
a silent under-apply) and against the hand-wired generated call sites (the
die arm passes exactly 1 word, the halt arm 0).  The arity is an Int —
backend-neutral (the RESULT CLASS, `l` vs `w`, is a QBE fact and lives in
Mid.Qbe.Lower.rawAbiRetClass, not here).  Rt.main's 2 = argc + argv.
-}
rawAbiArity : Dict String Int
rawAbiArity =
    Dict.fromList
        [ ( "Rt.cStrEq", 2 )
        , ( "Rt.die", 1 )
        , ( "Rt.halt", 0 )
        , ( "Rt.main", 2 )
        , ( "Rt.frame-enter", 1 )
        , ( "Rt.frame-leave", 0 )
        , ( "Rt.frameBlock", 1 )
        , ( "Rt.boxInt", 1 )
        , -- stage 6 B1: Rt.apply/Rt.apply-tail take the SAME 3 word params
          -- as the Zig seats (fslot, args, nargs) — the retarget site and
          -- lowerDefun both check this against the actual param count.
        ( "Rt.apply", 3 )
        , ( "Rt.apply-tail", 3 )
        , -- (apply-dispatch U5a) the STATIC PARTIAL takes Rt.apply's three
          -- words (desc address, arg block, count) — the same claim, checked
          -- the same way at lowerDefun and at Lower's `rtStaticPart`.
          ( "Rt.applyStatic", 3 )
        , -- U3a: the apply TAIL LOOP takes (state, fslot) — the ApplyState
          -- pointer and the address of the closure cell — both words, which is
          -- what makes it a legal `tcall` target (J16).
          ( "Rt.applyTailGo", 2 )
        , -- ZIGHOST Z1: the root registry's eight word-ABI defuns.
          ( "Rt.rootGrow", 0 )
        , ( "Rt.rootPush", 3 )
        , ( "Rt.rootPushPtr", 1 )
        , ( "Rt.rootPushValue", 1 )
        , ( "Rt.rootPushValueArray", 2 )
        , ( "Rt.rootPop", 0 )
        , ( "Rt.rootWatermark", 0 )
        , ( "Rt.rootPopTo", 1 )
        , -- stage 6 B1fix: the copyWords WORD pair — the wrapper takes 3 word
          -- params (dst, src, n), the loop 3 (dst, src, cnt).  Both checked
          -- against the actual param count at lowerDefun (rawAbiArityAgree).
        ( "Rt.copyWords", 3 )
        , ( "Rt.copyWordsGo", 3 )
        , -- Q1b stage 1: the tcall staging seat takes (argblock, nargs) — the
          -- block to copy and its arg count — and returns the buffer address.
          ( "Rt.stage-tail", 2 )
        , -- U2: the F-site staging seat takes (fslot, argblock, nargs) — the
          -- closure cell, the caller's contiguous arg block, and the count —
          -- and returns the staged block's address.
          ( "Rt.stage-apply", 3 )
        , -- zighost Z2: the two vec-store writers take (vec, index, *Value) —
          -- three words, checked against both the defun and Lower's seam.
          ( "Rt.vecStorePlain", 3 )
        , ( "Rt.vecStoreYoung", 3 )
        , -- zighost Z3: the closure-cache seat takes the descriptor's address.
          ( "Rt.globalClosure", 1 )
        , -- stage 7A's die family (see the rawAbi set above): the message, and
          -- the two-part variant's prefix + name.
          ( "Rt.dieErr", 1 )
        , ( "Rt.hostDieErr", 2 )
        ]


{-| The MIDDRIVER seed (stage 6 U2): the rawAbi defuns reached from
LOWER-GENERATED call sites (not from an Rt body, so the used-prim census
cannot seed them — the `conSeeds`/`closureSeeds` precedent).  Seeded by
Lower when QBE_MIDDRIVER=1; transitively closed over `rtDeps` so Rt.die
pulls Rt.cStrLenGo.  The MIDGC collector reaches Rt.die through its own
`gcSeeds` closure (the gc* defuns' rtDeps edges), so the two hatches agree
on the same defun.
-}
driverSeeds : List String
driverSeeds =
    -- The B0 frame pair joins the seed roots: Lower's prologue/return
    -- retarget (QBE_MIDDRIVER=1) names q_Rt_x2eframeEnter/Leave directly, so
    -- the census cannot seed them — the driverSeeds precedent.  Rt.die is
    -- already a root; frame-leave's Rt.die edge is a closure edge, not a
    -- new root.
    keepRtDependencies
        [ "Rt.die"
        , "Rt.halt"
        , "Rt.main"
        , "Rt.frame-enter"
        , "Rt.frame-leave"
        , -- stage 6 B1: Lower's rtApply retarget (QBE_MIDDRIVER=1) names
          -- q_Rt_x2eapply/q_Rt_x2eapply_x2dtail directly, so the census
          -- cannot seed them — the frame-pair precedent.
        "Rt.apply"
        , "Rt.apply-tail"
        , -- (apply-dispatch U5a) Lower's `rtStaticPart` names this seat directly
          -- too (a named-under-applied gref site never reaches rtApply), so the
          -- census cannot seed it — the same argument as the two lines above.
          "Rt.applyStatic"
        , -- Q1b stage 1: the tcall staging seat, named directly by Lower's
          -- tcall arm — the same "the census cannot seed it" argument.
          "Rt.stage-tail"
        , -- U2: the F-site staging seat, named directly by rtApply's tcall arm.
          "Rt.stage-apply"
        ]


-- THE SAFEPOINT WALKERS ARE TOP-LEVEL, NOT let-BOUND INSIDE `allocating`.
-- `safepoint` and `unsafeSafepoint` are MUTUALLY recursive (an unsafe
-- node's arms walk Exp children, and an Exp's `Unsafe` arm walks the
-- node), and the tree's OWN front end — the Mid lane, which compiles
-- this file in the selfhost/bootstrap emit — resolves `let` binders
-- STRICTLY IN ORDER: a forward reference inside a `let` is "unknown
-- name", where elm 0.19.2 accepts it.  MEASURED, not assumed: with
-- these let-bound, `tools/qbe-bootstrap.sh --freeze` died with
--   err type error at 239:21: unknown name: safepoint
-- i.e. the compiler could not compile itself and the bootstrap seed
-- could not be regenerated.  Top-level declarations are order-
-- independent in this lane (the parser modules already rely on it),
-- so the walkers live here.  Semantics are unchanged: the refactor is
-- pinned by the corpus byte-identity check (the emit must stay
-- identical to the frozen baseline).

-- the DIRECT safepoints: one walk per body, every constructor
-- handled (a future Mid.Ir node forces this walker's arm to exist,
-- which is the point of writing it over the tree instead of over a
-- hand-maintained key list).
{-| THE ALLOCATION SEATS — the defuns a NORMAL Rt defun calls to allocate.

WHY THIS LIST EXISTS (perf word-arm-records H1 FIX).  `allocating`'s fixed point
was seeded ONLY from `direct` bodies (a defun containing an `allocvec`/`allocraw`
PRIM).  In the Rt lane a `call` is an EDGE, and NO defun in the gc/alloc family
contains an alloc prim — `Rt.gcAlloc` moves the cursor through `rawcall`/`wstore`,
not through a prim — so the seed set was EMPTY for the whole allocation family and
every seat CALLER classified `RtLeanFree` (an unrooted `alloc8` frame) however many
`rtDeps` rows named the seat.  MEASURED consequence: the word arm's `Rt.recAppend`
kept `rec` in a slot the scavenger cannot see, and the first promotion inside
`Rt.allocKind` left it pointing at the FORWARDED record — SIGSEGV at
QBE_HEAP_MB=1, green at default knobs because no scavenge runs.

THE SEVEN TRUE SEATS DO NOT JOIN `allocating`: each holds no Value across its own
`gcAlloc` call (the call is the last statement of its body), so a rooted frame
would be pure cost.  For `gcAlloc`/`gcInit` — the cursor movers — a registered
frame would be a HAZARD, not a cost, which is why neither is in this list.
They are still SAFEPOINTS to the liveness analysis on BOTH arms: `noCollect`
subtracts this list (`Mid.Qbe.Lower`'s `seatKeys`), so a seat CALL is a
collection point whatever the frame-class table says.

`Rt.mkStream` IS THE ONE SEAT THAT DOES JOIN, AND IT MUST (perf word-arm-records
H1 review FINDING 2).  Its body is `allocKind` FIRST and then
`payload(what, 0)`/`payload(flags, 0)` — it holds two `:val`s ACROSS its own seat
call, the exact shape this class is about, so the "seats hold nothing" invariant is
FALSE for it and its safety rests on being rooted, not on the invariant.  MEASURED
(per-arm dump, `QBE_VALREP=word` vs default): `Rt.mkStream` is frame-free on the VAL
arm (it is absent from the val splice entirely) and ROOTED on the WORD arm, where it
joins through its OWN `rtDeps` row naming `Rt.allocKind` — i.e. a caller can be
admitted through EITHER table, which is why it is listed here as well: so that ITS
callers join too.  Removing it from this list, or "restoring" it to frame-free to
match the old comment, would CREATE the defect.

THE ANTI-STALENESS ORACLE IS A ROW, not this comment: TestMain pins the FRAME CLASS
of the defuns that call a seat (`q_Rt_x2erecAppend` and `q_Rt_x2erecUpd` open with a
pooled-frame call and no `alloc8`) AND pins every one of the nine seat keys over the
WORD load's `allocating` — with `Rt.mkStream` asserted as the stated exception.  A
defun that loses its rooted frame, or a seat that joins silently, is RED there
whatever the cause.
-}
allocationSeats : List String
allocationSeats =
    [ "Rt.allocKind"
    , "Rt.allocCons"
    , "Rt.allocVector"
    , "Rt.allocRaw"
    , "Rt.allocSym"
    , "Rt.allocFloat"
    , "Rt.allocRecord"
    , "Rt.mkStream"
    , -- AREA 4 (perf word-arm-area4): the boxed-integer seat.  It is a real
      -- allocation (a code-13 block), so every defun that can reach it must
      -- join `allocating` — including `Rt.+`/`-`/`*`/`/`/`powGo`, whose only
      -- allocation is the `mknum` that closes them.
      "Rt.boxInt"
    ]

{-| THE CLASSIFICATION-ONLY SEAT EDGES — which defuns CALL an allocation seat.

WHY NOT `rtDeps`.  `rtDeps` has TWO consumers: emit-reachability
(`keepRtDependencies`) and this classification's fixed point.  The seats are
WORD-ONLY defuns (`QBE_WORDVAL-ONLY`), so naming one in a SHARED defun's row makes
the VAL arm try to emit it — MEASURED: `err qbe: unknown global Rt.allocRecord` for
every record fixture, the moment the row was extended.  So the edge that matters
HERE lives in its own table, read by the fixed point only.

WHY THE SEAT KEYS CAN BE ABSENT FROM `rtDeps` AND STILL CORRECT: the val twins
spell the alloc PRIM (`allocvec(...)`), a DIRECT safepoint, so on that arm these
defuns are members by the `direct` seed already — the edges below only ADD
membership on the arm that needs it, and set membership is idempotent.

THIS TABLE CANNOT GO STALE THE SAME WAY `rtDeps` DID, and the reason is a ROW, not
this comment: TestMain pins the FRAME CLASS of `q_Rt_x2erecAppend` in the emitted
WORD text (a pooled-frame call in the prologue and NO `alloc8`), and pins that the
seats are not members, so a defun that silently loses its rooted frame is RED
whatever the cause — a missing entry here, a stale `rtDeps` row, or a new seat
nobody listed.

=== THE CLASS AUDIT (perf word-arm-records H1 FIX, Step 2; corrected by its review) ===

Every Rt defun that allocates — directly or through a seat — with its MEASURED
frame class on BOTH ARMS and its verdict.

THE DUMP IS PER ARM AND DIFFED, and that is the METHOD, not a detail (review
FINDING 1).  `allocating` is computed from the SPLICED program each arm loads
(`Main.elm` calls `MidRt.loadArm` per arm), so the val and word classifications are
DIFFERENT SETS.  A single-arm dump — the first version of this table — cannot see
the whole defect class, which IS an arm asymmetry.  Measured by dumping
`runtime.allocating` through a scratch compiler under each arm and diffing: exactly
TWO defuns differ, and both are rows this table had wrong or missing.

THE DIFF IS 244 DEFUNS AT HEAD 1aa7a4c (val 86 members, word 330) — the METHOD is
unchanged, the NUMBER is not, and the reason is the same seat row that closed the
latent set (see the summary below).  So "dump it per arm and diff" is still the
instruction; "exactly two differ" was a reading of the tree it was taken on, not a
property of the arms.

| defun | allocates by | val | word | verdict |
|---|---|---|---|---|
| `Rt.recAppend` | seats allocKind+allocRecord | ROOTED | ROOTED | FIXED. Was word-frame-free: `rec` went stale on the first promotion inside `allocKind` (the h1 SEGV). |
| `Rt.recUpd` | seat allocRecord | ROOTED | ROOTED | FIXED (same class; measured RED at 60000 iterations pre-fix). |
| `Rt.recToChainGo` | seat allocSym | ROOTED | ROOTED | SAFE, and already was: its `rtDeps` row names `Rt.cons`/`Rt.@p`, both allocating. The `allocSym` edge is belt-and-braces — stated so nobody reads it as the fix. |
| `Rt.con` | seat allocKind (word) | ROOTED | ROOTED | SAFE, and already was: the val twin spells the alloc PRIM (`allocvec`). Belt-and-braces entry. |
| `Rt.recInsert` | forwards to recUpd/recAppend | ROOTED | ROOTED | SAFE by inheritance. |
| `Rt.applyTailGo` | `allocvec` in its arg-copy arm | ROOTED | ROOTED | SAFE (member by the `direct` seed). |
| `Rt.stage-tail` | `allocvec` prim directly | ROOTED | ROOTED | SAFE (member by the `direct` seed). |
| `Rt.shen.str->bytes` | reaches `Rt.cons` via `bytesBuild` | ROOTED | ROOTED | SAFE (member through the `rtDeps` chain). Was ABSENT from the first table (review FINDING 1, second-order). |
| `Rt.mkStream` | seat allocKind (word) | frame-free | **ROOTED** | SAFE ON THE WORD ARM **BECAUSE IT IS ROOTED** — and it is the one seat that MUST be. Its `allocKind` call is its FIRST statement and it reads `payload(what,0)`/`payload(flags,0)` AFTER it, so it holds two `:vals` across the allocation. The first version of this table called it frame-free and listed it as a latent risk; that was WRONG (review FINDING 2) and "restoring" it to frame-free would create the defect. It is frame-free on the val arm only because it is absent from the val splice. |
| `Rt.absvector` | seat allocKind (word twin) + a `mknum` | ROOTED | **ROOTED** | LATENT WHEN WRITTEN, CLOSED AT AREA 4 — and NOBODY FIXED IT. Its word body is `vecbody(allocKind(...))` then `mkval(10, body)`; `cnt` is consumed in the ARGUMENTS and only the fresh body is read after, so nothing is live across the call — which is why this table called it SAFE BY NON-USE, and it was MISSING from the first table entirely (review FINDING 1). What changed is not the body but the SEAT TABLE: its `mknum(10)` is a DIRECT safepoint once `wordMkAllocSeat` answers `Just "Rt.boxInt"` for `tagNumber` (AREA 4 STAGE 2, 339a7d9), so the classifier roots it and the word prologue opens `%f =l call $q_Rt_x2eframe_x2denter(l 5)`. THE AGGRAVATOR STILL STANDS: its `rtDeps` row is EMPTY, so nothing propagates allocating to it — that one seat row is the whole protection, which is why the frame class is pinned in TestMain. MEASURED per arm: word `frame-enter`, no stack block; val `frame-enter` too (its `allocvec` prim). The condition that would un-root it: a `mknum` that stops being a safepoint. |
| `Rt.intern` | seat allocKind (word HIT path) + `mknum`s | frame-free | **ROOTED** | LATENT WHEN WRITTEN, CLOSED AT AREA 4 by the same ONE seat row as `absvector`: its word body's `intTab(mknum(0))`, `intFindGo(mknum(dataPtr), ...)` and `allocKind(mknum(2), mknum(1))` are direct safepoints under `wordMkAllocSeat`'s `tagNumber` answer. The old non-use reason still describes the BODY (at the `allocKind` call its only `:val` (`str`) is already reduced to `dataPtr`/`len` and never read again) and it is still effect-host-only on this arm, so no surface fixture reaches it — the FRAME, not a fixture, is what keeps it safe. MEASURED: word `frame-enter(l 15)`, no stack block; val `alloc8 440`. |
| `Rt.intInsertAt` | seat allocKind (word) + `mknum`s | frame-free | **ROOTED** | LATENT WHEN WRITTEN, CLOSED AT AREA 4 by the same seat row (`allocKind(mknum(2), mknum(1))`). The old SAFE BY C-HEAP reason still describes the body — the only live word across the allocation is a `malloc`'d buffer, outside the GC heap, so the scavenger's range test never moves it — and that was a reason it was SAFE, never a reason it was rooted. MEASURED: word `frame-enter(l 16)`, no stack block; val `alloc8 480`. |
| `Rt.intInsert` | reaches `allocKind` via `intInsertAt`; own `mknum`s | frame-free | **ROOTED** | LATENT WHEN WRITTEN, CLOSED AT AREA 4 — and now by its OWN body, not by the chain: its `mknum(n)` arguments are direct safepoints under the seat row, so it no longer depends on reaching `intInsertAt`. The first table's reason ("allocate nothing — malloc only") was FALSE and stays corrected: it DOES reach a seat, one call deeper (review FINDING 1, second-order). MEASURED: word `frame-enter(l 10)`, no stack block; val `alloc8 400`. |
| `Rt.intInsertGo` | reaches `allocKind` via `intInsertAt`; own `mknum`s | frame-free | **ROOTED** | LATENT WHEN WRITTEN, CLOSED AT AREA 4 the same way as `intInsert` (`mknum(payload(nN, 0))` is the safepoint). The old reason is kept because it is still true of the body: it reads its `:val` params after `intGrow`, which is C-heap only. Same FALSE reason corrected as `intInsert`. MEASURED: word `frame-enter(l 10)`, no stack block; val `alloc8 400`. |
| `Rt.value` | reaches `allocKind` via `intern`; own `mknum`s | frame-free | **ROOTED** | LATENT WHEN WRITTEN, CLOSED AT AREA 4 the same way (`valScanGo(mknum(tab), ...)` and `cStrLenGo(mknum(payload(sym, 0)), ...)` are the safepoints). ABSENT from the first table (review FINDING 1, second-order). MEASURED: word `frame-enter(l 9)`, no stack block; val `alloc8 440`. |
| `Rt.snd` | — | frame-free | frame-free | NOT IN THE CLASS, measured: its body is one `vecload(vecbody(x), 1)` and calls no seat. The diagnosis listed it as a hypothesis; the body scan refutes it. |
| the record walkers (`recUpdFind`/`recUpdCopy`/`recAppendFind`/`recAppendDataGo`/`recAppendNamesGo`), `intGrow`/`intTab` | — | frame-free | frame-free | NOT IN THE CLASS: they allocate nothing. |
| the SEVEN true seats (`allocKind`/`allocRecord`/`allocSym`/`allocCons`/`allocVector`/`allocRaw`/`allocFloat`) and `gcAlloc`/`gcInit` | their own `gcAlloc` | frame-free | frame-free | CORRECT, and must stay so: each holds no `:val` across its own allocation, and for `gcAlloc`/`gcInit` a registered frame would be a hazard. `Rt.mkStream` is NOT in this group — see its row. |

SUMMARY OF THE CORRECTED COUNT, RE-MEASURED AT HEAD 1aa7a4c (perf word-arm-latent
settle): on the WORD arm **ZERO** defuns in this table are latent.  The three it
named — `absvector`, `intern`, `intInsertAt` — plus the three reached one call
deeper (`intInsert`/`intInsertGo`/`value`) are ALL `allocating` members and ALL open
their word prologue with `frame-enter` and allocate no stack block.  The first
table's "3 latent" counted `mkStream`, which is rooted, and missed `absvector`, which
was not — that correction stands as history; what does not stand is the latent set.

NOTHING FIXED THEM, AND THAT IS THE POINT.  The closure is a SIDE EFFECT of AREA 4's
boxing seat (339a7d9, 2026-10-29): `wordMkAllocSeat` answering `Just "Rt.boxInt"` for
`tagNumber` makes every `mknum` a DIRECT safepoint, and every body here holds one.  A
side effect is exactly what regresses unremarked, so the FRAME CLASS of all six is
pinned on the emitted word text by TestMain's "...THREE LATENT FRAME-CLASS RISKS..."
row — the prologue, not the classifier's agreement.  MEASURED BOTH WAYS, one line of
`wordMkAllocSeat` disabled in a scratch edit: the six fall out of `allocating` (word
set 330 -> 99), their prologues go back to `alloc8` stack blocks (40/120/128/80/80/72
bytes) — i.e. the state this table recorded — while `mkStream` and `recAppend` STAY
rooted.  So the six ride on that ONE seat row and not on a shared edge.

THE VAL ARM DID NOT MOVE: `absvector` was and is rooted (its `allocvec` prim, a
DIRECT safepoint there), the other five are frame-free there (`alloc8` 440/480/400/
400/440).  So this is still the arm asymmetry the table exists to catch; it has
simply flipped direction, and a single-arm dump would still see only half of it.
-}
allocSeatDeps : List ( String, List String )
allocSeatDeps =
    [ ( "Rt.recAppend", [ "Rt.allocKind", "Rt.allocRecord" ] )
    , ( "Rt.recUpd", [ "Rt.allocRecord" ] )
    , ( "Rt.recToChainGo", [ "Rt.allocSym" ] )
    , ( "Rt.con", [ "Rt.allocKind" ] )
    ]

directArm : Bool -> Defun -> Bool
directArm arm d =
    case d.value of
        Lam l ->
            safepoint arm d.key (List.length l.params) l.body

        _ ->
            True

safepoint : Bool -> String -> Int -> Exp -> Bool
safepoint arm selfKey selfArity e =
    case e of
        Lit (LString _) ->
            -- A STRING LITERAL IS AN ALLOCATION ON THE WORD ARM, and `True` is
            -- the answer the VAL arm has always given — kept, because it is in
            -- the val arm's FROZEN classification and because the direction is
            -- safe: over-approximating a frame costs a registration,
            -- under-approximating drops roots.  On the word arm the `True` is
            -- now true for a reason rather than by luck
            -- (`storeWordStringLiteral` -> `Rt.allocRaw`).
            True

        Lit (LFloat _) ->
            -- ARM-AWARE, like the `RawMkValue` arm above (perf word-arm-floats
            -- review SHOULD-FIX 1).  The trap this unit discharged one node over
            -- was re-armed here: the classifier now ADMITS `Lit (LFloat _)`, and
            -- under the word arm that literal is `storeWordFloatCell` ->
            -- `midGcAllocSeat "Rt.allocFloat"` — an allocation the `.mid` tree
            -- never shows.  On the val arm it is `reboxFloat`: a tag word plus
            -- `stored`, nothing allocated, which is why the answer is `False`
            -- there and the val emit does not move.
            arm && (RtLayout.wordLitAllocSeat RtLayout.tagFloat /= Nothing)

        Lit (LSymbol _) ->
            -- THE PRE-EXISTING HALF, and it was armed by perf word-arm-records
            -- R1 (`storeWordSymbolLiteral` -> `Rt.allocSym`) — nobody noticed
            -- because no `.mid` body contains a symbol literal.  A LITERAL has
            -- no caller to allocate its cell, which is exactly what
            -- `wordLitAllocSeat` states; `mkval(2, body)` (a `mk*` node) still
            -- allocates nothing, and `wordMkAllocSeat` still says so.
            arm && (RtLayout.wordLitAllocSeat RtLayout.tagSymbol /= Nothing)

        Lit (LNumberBig digits) ->
            -- AREA 4 (perf word-arm-area4): THE THIRD PLACE THE `mk*`-AS-
            -- SAFEPOINT RULE HOLDS, and the one the table CANNOT state.  A big
            -- literal outside i61 is BOXED on the word arm
            -- (`storeWordCell`/`boxWordInt` -> `Rt.boxInt`), so a defun whose
            -- only allocation is such a literal would classify FRAME-FREE and
            -- drop its roots.
            --
            -- THE ANSWER IS EXACT RATHER THAN ARM-WIDE, and it has to be,
            -- because `wordLitAllocSeat` is keyed by CODE and BOTH number
            -- literal forms share `tagNumber` while differing here: `LNumber`
            -- is always inside i61 (the frontend's small arm stops at 2^53) and
            -- never allocates; `LNumberBig` allocates exactly when it does not
            -- fit.  So the decision is `RtLayout.bigLiteralFitsFixnum` — the
            -- SAME lexical test the emitter uses to choose between the fixnum
            -- shift and the box, read from ONE place, so the classifier and the
            -- emitter cannot disagree about a literal.
            --
            -- The val arm allocates nothing here (a 40-byte tag-plus-payload
            -- store), so the answer is False there and the val emit does not
            -- move.
            arm && not (RtLayout.bigLiteralFitsFixnum digits)

        Lit _ ->
            -- The IMMEDIATES: `mknum`/`mkbool` are shifts and a small number is
            -- inside i61 by construction.  Nothing to allocate, so this is the
            -- arm that keeps the answer from being "True for every literal".
            False

        Var _ ->
            False

        GRef _ ->
            True

        StreamRef _ ->
            True

        Lam _ ->
            True

        NoTail inner ->
            safepoint arm selfKey selfArity inner

        App app ->
            -- A SATURATED, NON-FORCED GRef-App on THIS defun's own key is
            -- an EDGE, not a direct safepoint, exactly like RawCall below.
            -- In TAIL position it is the SELF-TAIL LOOP (Lower's
            -- lowerSelfTail: stage the args into slots, blit the params,
            -- jmp @body — no call, no staging, so no allocation at ANY
            -- arity); out of tail position it is the saturated direct call,
            -- which allocates nothing itself (the staging allocation lives on
            -- the CROSS-defun tail path, never taken here).
            -- The args are walked; the callee is SELF, and a loop re-runs
            -- THIS body, so any allocation the body can reach is already
            -- caught by this very walk — no cycle is introduced.
            --
            -- EVERY OTHER SHAPE IS A DIRECT SAFEPOINT, deny-by-default:
            -- an UNDER-/OVER-applied head, or a forced one, routes
            -- lowerGRefValue + rtApply (Lower.elm lowerApp's GRef arm),
            -- and rt_apply BUILDS A PARTIAL CLOSURE (applyGo's env
            -- allocArray — a real GC safepoint) — so treating those as an
            -- edge would keep an allocating defun classified frame-free,
            -- the exact unsoundness the partition exists to prevent.  The
            -- arity is the walked Lam's OWN param count (always known
            -- here); had it been unavailable, the rule denies (safepoint)
            -- — the conservative direction.
            case app.fn of
                GRef r ->
                    if r.key == selfKey && not r.force && List.length app.args == selfArity then
                        List.any (safepoint arm selfKey selfArity) app.args

                    else
                        True

                _ ->
                    True

        PrimApp _ ->
            True

        Let b ->
            List.any (\v -> safepoint arm selfKey selfArity (letValue v)) b.binders || safepoint arm selfKey selfArity b.body

        Case c ->
            safepoint arm selfKey selfArity c.scrutinee || List.any (\alt -> List.any (safepointMatch) alt.matches || List.any (\( _, p ) -> safepointPath p) alt.binds || safepoint arm selfKey selfArity alt.body) c.alts

        Con _ ->
            True

        Tup _ ->
            True

        RecordLit _ ->
            True

        RecordGet root _ ->
            safepoint arm selfKey selfArity root

        RecordUpdate r ->
            safepoint arm selfKey selfArity r.base || List.any (\( _, v ) -> safepoint arm selfKey selfArity v) r.updates

        ListLit _ ->
            True

        If b ->
            safepoint arm selfKey selfArity b.cond || safepoint arm selfKey selfArity b.thenBranch || safepoint arm selfKey selfArity b.elseBranch

        ShortAnd b ->
            safepoint arm selfKey selfArity b.left || safepoint arm selfKey selfArity b.right

        ShortOr b ->
            safepoint arm selfKey selfArity b.left || safepoint arm selfKey selfArity b.right

        NotEqual b ->
            safepoint arm selfKey selfArity b.left || safepoint arm selfKey selfArity b.right

        Loop b ->
            -- (B4) both subtrees are ordinary code; Break/Continue allocate
            -- and call nothing at all.
            safepoint arm selfKey selfArity b.cond || safepoint arm selfKey selfArity b.body

        Break ->
            False

        Continue ->
            False

        Unsafe node ->
            unsafeSafepoint arm selfKey selfArity node

unsafeSafepoint : Bool -> String -> Int -> UnsafeNode -> Bool
unsafeSafepoint arm selfKey selfArity node =
    case node of
        RawCall c ->
            -- edge, not a direct safepoint: the FIXED POINT below
            -- resolves it (a call to a non-allocating helper is
            -- allocation-free).
            List.any (safepoint arm selfKey selfArity) c.args

        RawCallRaw _ ->
            False

        RawCallExtern _ ->
            -- (cffi U2) a DECLARED C call: the callee is libc, and no C
            -- callee can move the MID heap — the same class RawCallRaw has.
            -- Marking it allocating would force every libc call into a
            -- mallocing frame (a performance cliff with no rooting reason),
            -- and the reason for changing this must be a MID-heap reason
            -- (a Mid-allocating seat), never a C-heap one (plan §10.2).
            False

        RawCallAgg _ ->
            -- CONSERVATIVELY ALLOCATING, deny-by-default: the callee is
            -- UNKNOWN GENERATED CODE (a runtime word — the apply port's Desc
            -- code pointer), so the node allocates
            -- nothing itself but its CALLEE can allocate, and an apply
            -- defun containing one must never classify frame-free (the
            -- stage-1 lesson: a False here silently misclassifies the
            -- apply defuns and hands them unrooted scratch across the
            -- callee's collection).
            True

        -- U1: a DSL `tailcall`'s callee is arbitrary generated code, exactly
        -- like RawCallAgg's — conservatively ALLOCATING, deny-by-default, so a
        -- defun containing one can never classify frame-free.
        RawTailCall _ ->
            True

        RawTagOf _ ->
            False

        RawPayload p ->
            safepoint arm selfKey selfArity p.value

        RawMkValue m ->
            -- NON-SAFEPOINT ONLY WHERE THE CELL WRITER ALLOCATES NOTHING, and
            -- THAT IS AN ARM QUESTION (perf word-arm-floats, discharging the
            -- standing instruction this arm carried).
            --
            -- The val arm's `mk*` is a tag word plus payload writes into a frame
            -- slot: nothing is allocated, so `m.words` is the whole walk.
            -- UNDER THE WORD ARM a `mk*` is a HEAP CELL and the writer may call
            -- an allocation seat — a call the `.mid` tree never shows, because
            -- it is injected by the EMITTER (`storeWordFloatCell` ->
            -- `midGcAllocSeat "Rt.allocFloat"`).  A defun whose only allocation
            -- is such a cell therefore classified FRAME-FREE and dropped its
            -- roots: silent, and only reachable once the arm could build the
            -- cell at all.
            --
            -- WHICH CODES ALLOCATE IS ONE STATEMENT, `RtLayout.wordMkAllocSeat`,
            -- and it is stated there rather than here because the answer is a
            -- property of the WRITERS (float allocates; `mkstr` does NOT since
            -- perf word-arm-rawroot put the bytes inline in the block
            -- `Rt.allocRaw` already made; the generic one-word arm tags a body
            -- the CALLER allocated).  A bool here would be a second copy of that
            -- enumeration — the drift this repo keeps paying for — so this arm
            -- asks for the SEAT and treats any answer as a DIRECT safepoint.
            if arm && (RtLayout.wordMkAllocSeat m.tag /= Nothing) then
                True

            else
                List.any (safepoint arm selfKey selfArity) m.words

        RawMkNumAssert a ->
            -- NON-ALLOCATING BY CONSTRUCTION (perf payload u1).  The word
            -- writer is `shl tagBits` plus the SAME round trip the `mknum` arm
            -- computes, and its failure arm is a named `Rt.die` — it never
            -- reaches `Rt.boxInt`, so no cell is ever allocated and
            -- `wordMkAllocSeat`'s `tagNumber` row does not apply to this node.
            -- The walk is the operand's, which is also the val arm's answer:
            -- the val classification stays exactly what it was, and the
            -- verdict is the same on both arms (the assert node differs only
            -- where the box would have been).
            safepoint arm selfKey selfArity a.word

        RawAllocVector _ ->
            True

        RawVecLoad v ->
            safepoint arm selfKey selfArity v.vec || safepoint arm selfKey selfArity v.index

        RawVecAddr v ->
            safepoint arm selfKey selfArity v.vec || safepoint arm selfKey selfArity v.index

        RawVecBody v ->
            safepoint arm selfKey selfArity v.value

        RawVecLen v ->
            safepoint arm selfKey selfArity v.value

        RawVecStore v ->
            -- the write-barrier seat is malloc-class, NOT a GC
            -- safepoint (MEASUREDED in heap.zig dirtyVectorsAdd;
            -- the consspike record), so the store alone does not
            -- frame a defun — address-> stores into an existing
            -- vector frame-free.
            safepoint arm selfKey selfArity v.vec || safepoint arm selfKey selfArity v.index || safepoint arm selfKey selfArity v.value

        RawStrByte b ->
            safepoint arm selfKey selfArity b.str || safepoint arm selfKey selfArity b.index

        WithRoots _ ->
            True

        RawPayload32 p ->
            safepoint arm selfKey selfArity p.value

        RawTagIs t ->
            safepoint arm selfKey selfArity t.value

        RawBin r ->
            safepoint arm selfKey selfArity r.a || safepoint arm selfKey selfArity r.b

        RawUn r ->
            safepoint arm selfKey selfArity r.v

        RawCmp r ->
            safepoint arm selfKey selfArity r.a || safepoint arm selfKey selfArity r.b

        RawFltBin r ->
            safepoint arm selfKey selfArity r.a || safepoint arm selfKey selfArity r.b

        RawFltCmp r ->
            safepoint arm selfKey selfArity r.a || safepoint arm selfKey selfArity r.b

        RawIToF x ->
            safepoint arm selfKey selfArity x

        RawLoadFlt x ->
            safepoint arm selfKey selfArity x

        RawAllocRaw _ ->
            True

        RawByteLoad b ->
            safepoint arm selfKey selfArity b.ptr || safepoint arm selfKey selfArity b.index

        RawByteStore b ->
            safepoint arm selfKey selfArity b.ptr || safepoint arm selfKey selfArity b.index || safepoint arm selfKey selfArity b.value

        RawWordLoad w ->
            safepoint arm selfKey selfArity w.ptr || safepoint arm selfKey selfArity w.index

        RawWordStore w ->
            safepoint arm selfKey selfArity w.ptr || safepoint arm selfKey selfArity w.index || safepoint arm selfKey selfArity w.value

        RawMemLoad m ->
            -- cffi U6: a width-typed load allocates nothing.
            safepoint arm selfKey selfArity m.ptr

        RawMemStore m ->
            -- cffi U6: a width-typed store allocates nothing; the VALUE still
            -- rides through (a sibling operand may itself allocate).
            safepoint arm selfKey selfArity m.ptr || safepoint arm selfKey selfArity m.value

        RawDataAddr _ ->
            False

        RawCStr _ ->
            -- (stage 6 U2) a static data-def address — no allocation, no
            -- safepoint (the def is content-keyed static data, never moved).
            False

        RawSym _ ->
            -- (stage 6 A1b) a static FUNCTION-symbol address — like RawCStr,
            -- no allocation and no safepoint (a code label is never moved).
            False

        RawAllocN _ ->
            -- (B4) STACK storage: the block is carved from the current frame,
            -- touches no heap, triggers no collection and holds no Value the
            -- collector scans.  NOT a safepoint — which is also why a defun
            -- whose only allocation is a cell can keep the frame-free lean
            -- ABI (its liveness never has to be spilled to a root array).
            False

letValue : LetBinder -> Exp
letValue b =
    case b of
        LetBind bind ->
            bind.value

        LetDestruct d ->
            d.value

safepointMatch : Match -> Bool
safepointMatch m =
    False

safepointPath : ValuePath -> Bool
safepointPath p =
    case p of
        VPath _ ->
            False

        VField _ _ ->
            True
