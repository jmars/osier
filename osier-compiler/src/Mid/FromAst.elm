module Mid.FromAst exposing
    ( Census
    , Context
    , Gen
    , Recorded
    , addCensus
    , censusSummary
    , emptyCensus
    , newContext
    , runGen
    , runGenJoin
    , pure
    , map
    , andThen
    , fail
    , freshBinder
    , freshBinders
    , freshBinderAt
    , freshBindersAt
    , withScope
    , withImport
    , withInfixImpls
    , withModuleAliases
    , withNodeTypes
    , withTypeCtlLit
    , withOpenTypeModules
    , withAliasCtors
    , fromExpression
    , lambdaExp
    , clauseCase
    , argNames
    )

-- Mid.FromAst — elm-syntax AST -> Mid.Ir, i.e. the middle tier's FRONT END.
--
-- This module absorbs, for the MIDTIER=1 path, what these do on the
-- MIDTIER=0 path today:
--   * `Lower.Resolve`'s alias tables (REUSED, not copied — see below),
--   * `Lower.Expr`'s resolution order and AST walk,
--   * `Lower.Pattern`'s `normalizeClauses` desugar and `compilePattern`
--     (rewritten here to build structural `Mid.Ir.Match` values instead of
--     raw instruction lists, so a later pass can reason about a case alt
--     instead of pattern-matching on emitted code),
--   * name-based scope handling, replaced by UNIQUE-INT BINDERS: resolution
--     still happens here, by NAME, against the lexical scope (that is what
--     Elm's scoping rules are), but the RESULT is re-interned as a binder id,
--     so the tree below this point never mentions a name again.
--
-- STAGE 1 IS A PURE REFACTOR: every emitted instruction was previously
-- produced by `Lower.Expr` and must come out identical.  The rules this file
-- implements are therefore copied from `Lower.Expr` clause by clause —
-- including the ORDER in which sub-expressions are visited, because Elm is
-- strict and the first error raised is the error the compiler reports (the
-- gate pins several `err <msg>` fixtures).
--
-- WHAT IS DELIBERATELY *NOT* COPIED: emission.  `Position` (Tail | NonTail),
-- the `p`/`t` choice, the RTL argument pushes, the env-slot arithmetic and the
-- endlet counts are all DECISIONS OF THE EMITTER (`Mid.ToZinc`), derived from
-- the tree plus the position it is emitted in.  That split is the point of
-- the middle tier: the tree says WHAT, the emitter says HOW the ZINC VM
-- wants it.
--
-- REUSED TABLES (stage-1 pragmatism, to be reclaimed by Mid at S7): the
-- operator/prim tables (`Lower.Expr.binaryPrims`/`primWrappers`/`unaryPrims`/
-- `ternaryPrims`/`wrapperGlobalName`/`resolveModuleAlias`) and the alias
-- tables (`Lower.Resolve.*`) are imported rather than duplicated.
-- `Lower.Resolve` is already the SHARED leaf module between the typechecker
-- and the lowerer (that is why it exists), so importing it from the middle
-- tier cannot introduce a cycle; the prim tables live in `Lower.Expr`, which
-- cannot be edited in stage 1 without changing the committed selfhost seed
-- (see the stage report).  Duplicating them would create exactly the
-- drift-between-two-tables failure this project has already paid for once.
--
-- ERROR-MESSAGE PARITY: `Lower.Module` and `Lower.Expr` each carry a private
-- `patternNames` with slightly different wording for the SAME unreachable
-- condition (only reachable if a non-variable pattern reaches a defun/lambda
-- argument list, which the clause desugarer never produces — every such path
-- builds fresh `$argN` variable binders first).  This module uses one copy,
-- with `Lower.Module`'s wording.

import Dict exposing (Dict)
import Elm.Syntax.Expression as Expression exposing (Expression(..))
import Elm.Syntax.Node as Node exposing (Node(..))
import Elm.Syntax.Pattern as Pattern exposing (Pattern(..), QualifiedNameRef)
import Elm.Syntax.Range as Range exposing (Range)
import Lower.Expr as LExpr
import Mid.Qbe.Types as QbeTypes
import Type.Representation as Rep exposing (Type)
import Mid.Ir exposing (Alt, AltKind(..), Binder, Defun, Exp(..), LetBinder(..), Lit(..), Match(..), Step(..), ValuePath(..))
import IntegerLiteral exposing (IntegerLiteral(..))



-- ============================ CONTEXT ============================


type alias Context =
    { moduleName : List String
    , scope : List Binder
    , globals : Dict String Int
    , imports : List ( String, String )
    , moduleAliases : List ( String, String )
    , openTypeModules : List (List String)
    , infixImpls : Dict String (List String)
    , nodeTypes : QbeTypes.NodeTypes
    , typeCtlLit : Bool
    , aliasCtors : Dict String (List String)
    }


newContext : List String -> Dict String Int -> Context
newContext moduleName globals =
    { moduleName = moduleName
    , scope = []
    , globals = globals
    , imports = []
    , moduleAliases = []
    , openTypeModules = []
    , infixImpls = Dict.empty
    , nodeTypes = Dict.empty
    , typeCtlLit = True
    , aliasCtors = Dict.empty
    }


{-| THE RECORD-ALIAS CONSTRUCTOR TABLE: every record type alias in the PROGRAM
as `<defining module>.<alias name> -> field names in SOURCE order`
(`Mid.Module.aliasCtorTable`, merged over every unit, so an imported alias
resolves the same way an imported ADT tag does).

`type alias W = { f : Int }` registers a CONSTRUCTOR `W : Int -> W`
(`Env.recordAliasCtorScheme`), and a record-alias VALUE has no tag: it IS the
record. So `case w of W v -> …` cannot be a tag test — the pattern is the
alias's field list, in declaration order, read out of the record by name. This
table is that name list; without it the pattern compiler emits the ADT tests
(`MVector` + `MTagEq`), which no record value ever satisfies.
-}
withAliasCtors : Dict String (List String) -> Context -> Context
withAliasCtors table ctx =
    { ctx | aliasCtors = table }


withScope : Context -> List Binder -> Context
withScope ctx binders =
    -- Binders are innermost-first, like Lower.Scope: appending the newly
    -- pushed block in SOURCE order puts its first binder outermost.
    { ctx | scope = binders ++ ctx.scope }


withImport : List ( String, String ) -> Context -> Context
withImport imports ctx =
    { ctx | imports = imports }


-- `infix left 5 (|=) = keeper` in ANY unit of the program, as
-- `"|=" -> ["Mod.keeper", ...]` (see `Mid.Module.infixTableOf`).  Only the
-- VALUE-position operator rule reads this; an infix APPLICATION goes through the
-- per-unit alias row (`imports`) instead.
withInfixImpls : Dict String (List String) -> Context -> Context
withInfixImpls impls ctx =
    { ctx | infixImpls = impls }


withModuleAliases : List ( String, String ) -> Context -> Context
withModuleAliases aliases ctx =
    { ctx | moduleAliases = aliases }


withOpenTypeModules : List (List String) -> Context -> Context
withOpenTypeModules mods ctx =
    { ctx | openTypeModules = mods }


{-| THE EXPRESSION-TYPE MAP (Gap-E E1): the unit's checker record
(`Mid.Qbe.Types.nodeTypeMap` — `RangeKey -> Type`, deny-on-conflict already
applied) handed to this run. Every `fromExpression` visit consults it by the
node's own range and RECORDS the answer (see `recordSite`); nothing here
changes what is emitted. An empty map is the ZINC path and every unit the
checker never typed: every consult misses, the recording is empty, and the
emitted tree is exactly what it was before the field existed.
-}
withNodeTypes : QbeTypes.NodeTypes -> Context -> Context
withNodeTypes types ctx =
    { ctx | nodeTypes = types }


{-| THE LITERAL FLIP'S HATCH (Gap-E E2): `False` is `QBE_NOTYPECTLIT=1` and
reproduces the pre-E2 bytes — every numeric token keeps `LNumber`/`LNumberBig`,
which is exactly what the E1 baseline pinned. It is its OWN flag and not a
rider on `QBE_TYPESPEC`: that flag's off-arm must keep reproducing the CURRENT
baseline (unit B's reads are landed and ON), and sharing it would silently
change what `QBE_NOTYPESPEC=1` means.
-}
withTypeCtlLit : Bool -> Context -> Context
withTypeCtlLit on ctx =
    { ctx | typeCtlLit = on }



-- ============================ BINDER SUPPLY ============================
-- The explicit threading the plan's addendum calls for: a generator is a
-- function from the generator STATE to a result plus the next state.
-- Nothing clever — a state monad written out by hand, so it ports to a
-- module/functor argument when Osier grows rank-2 first-class modules.
--
-- S2/M0b (monomorphisation): the generator state now carries, beside the
-- supply counter, the BINDER-ID <-> SOURCE-RANGE JOIN — the second half of the
-- correspondence `Mid.Qbe.Types` needs (the checker records types keyed by
-- `Range`; the Mid tree keys binders by unique-per-defun id; this map is the
-- only bridge).  `freshBinderAt` records the range of the SOURCE PATTERN NODE
-- a binder is issued from; `freshBinder` (synthetic binders: `$case`, `$argN`,
-- `$argv`, `rec`, wrappers, ctor params) records NOTHING, so a synthetic
-- binder is DENIED BY DEFAULT — a consumer looking up its type finds no entry,
-- which is the honest answer (no source node exists).  The ids and every
-- emitted instruction are UNCHANGED by this threading: only the side map
-- grows.  Because `runGen` restarts the supply at 0 per defun, the join is
-- PER-DEFUN; `runGenJoin` returns it so `Mid.Module.compileUnitJoin` can key
-- it by the defun's qualified key.


type alias GenState =
    { supply : Int
    , ranges : Dict Int Range
    , sites : List ( Range, Type )
    , census : Census
    }


{-| WHAT ONE RUN RECORDED (Gap-E E1): the S2/M0b binder join (`ranges`), the
expression-node types the checker record answered (`sites` — one entry per
`fromExpression` visit whose node range the unit's map knew), and the counters
the census reports (`census`). None of it is read by the emitter; it is the
evidence that the recording is live, and the numbers E3a's prediction is sized
from.
-}
type alias Recorded =
    { ranges : Dict Int Range
    , sites : List ( Range, Type )
    , census : Census
    }


{-| The join's own accounting, one counter per question the plan's census row
asks: how many expression nodes were consulted and how many the checker
answered (`consults`/`recorded`), how the INTEGER/HEX literal sites split
between a checker `Float` (the `f 3` fact — E2's flip candidates), a checker
`Int`, a flex number var (an unconstrained `number`: DENY) and no entry at all
(`absentSites`, which is also every ZINC/untested unit), the negated-literal
sites (E2's other arm), and the shape distribution of APPLICATION ARGUMENTS
(`argApp`/`argVar`/`argLit`/`argOther`) that sizes E3a's deny set.
-}
type alias Census =
    { consults : Int
    , recorded : Int
    , intSites : Int
    , floatIntSites : Int
    , intTypedSites : Int
    , flexSites : Int
    , absentSites : Int
    , negSites : Int
    , negFloatSites : Int
    , argApp : Int
    , argVar : Int
    , argLit : Int
    , argOther : Int
    }


emptyCensus : Census
emptyCensus =
    { consults = 0
    , recorded = 0
    , intSites = 0
    , floatIntSites = 0
    , intTypedSites = 0
    , flexSites = 0
    , absentSites = 0
    , negSites = 0
    , negFloatSites = 0
    , argApp = 0
    , argVar = 0
    , argLit = 0
    , argOther = 0
    }


addCensus : Census -> Census -> Census
addCensus a b =
    { consults = a.consults + b.consults
    , recorded = a.recorded + b.recorded
    , intSites = a.intSites + b.intSites
    , floatIntSites = a.floatIntSites + b.floatIntSites
    , intTypedSites = a.intTypedSites + b.intTypedSites
    , flexSites = a.flexSites + b.flexSites
    , absentSites = a.absentSites + b.absentSites
    , negSites = a.negSites + b.negSites
    , negFloatSites = a.negFloatSites + b.negFloatSites
    , argApp = a.argApp + b.argApp
    , argVar = a.argVar + b.argVar
    , argLit = a.argLit + b.argLit
    , argOther = a.argOther + b.argOther
    }


{-| The join's ONE-LINE census report (Gap-E E1), or `""` when nothing was
consulted — the same inertness property `Mid.Qbe.Monomorphise.summary` has: a
unit the checker never typed reports nothing, so an OFF hatch prepends no
comment and the emitted bytes cannot move. `conflicts` is the unit record's
deny-on-conflict count (`Mid.Qbe.Types.nodeTypeMapCensus`), which the join
itself cannot see (a conflicted key is already gone from its map).
-}
censusSummary : Census -> Int -> String
censusSummary c conflicts =
    if c.consults == 0 then
        ""

    else
        "join: consults="
            ++ ByteString.fromInt c.consults
            ++ " recorded="
            ++ ByteString.fromInt c.recorded
            ++ " int_lits="
            ++ ByteString.fromInt c.intSites
            ++ " int_lit_float="
            ++ ByteString.fromInt c.floatIntSites
            ++ " int_lit_int="
            ++ ByteString.fromInt c.intTypedSites
            ++ " int_lit_flex="
            ++ ByteString.fromInt c.flexSites
            ++ " int_lit_absent="
            ++ ByteString.fromInt c.absentSites
            ++ " neg_lits="
            ++ ByteString.fromInt c.negSites
            ++ " neg_lit_float="
            ++ ByteString.fromInt c.negFloatSites
            ++ " conflicts="
            ++ ByteString.fromInt conflicts
            ++ " args_app="
            ++ ByteString.fromInt c.argApp
            ++ " args_var="
            ++ ByteString.fromInt c.argVar
            ++ " args_lit="
            ++ ByteString.fromInt c.argLit
            ++ " args_other="
            ++ ByteString.fromInt c.argOther


type alias Gen a =
    GenState -> Result String ( a, GenState )


runGen : Gen a -> Result String a
runGen gen =
    Result.map Tuple.first (gen emptyState)


{-| Run a generator and return BOTH its result and what the run RECORDED
(`Recorded`: the binder-id -> Range join of S2/M0b plus the expression-type
sites and census of Gap-E E1; empty where nothing was recorded). `runGen` is
exactly this with the recording dropped, so the two cannot drift.
-}
runGenJoin : Gen a -> Result String ( a, Recorded )
runGenJoin gen =
    Result.map (\( a, st ) -> ( a, { ranges = st.ranges, sites = st.sites, census = st.census } )) (gen emptyState)


emptyState : GenState
emptyState =
    { supply = 0, ranges = Dict.empty, sites = [], census = emptyCensus }


{-| THE RECORDING (Gap-E E1) — one call per `fromExpression` visit, i.e. the
SAME node granularity `Type.Infer`'s `inferExpr` wrapper records at, so the
two sides key the same source nodes. A hit is appended to `sites` (the
expression-type map in the form a consumer reads it: `Range -> Type` per
defun); a miss is counted and nothing is guessed. The `Site` tag decides which
census counter the answer moves.
-}
recordSite : Context -> Site -> Range -> Gen ()
recordSite ctx site range =
    \s ->
        let
            found =
                Dict.get (QbeTypes.rangeKey range) ctx.nodeTypes

            census =
                countSite site found s.census
        in
        Ok
            ( ()
            , { s
                | census = census
                , sites =
                    case found of
                        Just t ->
                            ( range, t ) :: s.sites

                        Nothing ->
                            s.sites
              }
            )


{-| Which question a consulted node answers for the census. `Plain` is every
expression node; `IntLit` an `Integer`/`Hex` token (E2's flip site); `NegLit`
a `-<token>` (E2's negation arms, whose range is the NEGATION node's).
-}
type Site
    = Plain
    | IntLit
    | NegLit


siteOf : Expression -> Site
siteOf expr =
    case expr of
        Integer _ ->
            IntLit

        Hex _ ->
            IntLit

        Negation (Node _ (Integer _)) ->
            NegLit

        Negation (Node _ (Hex _)) ->
            NegLit

        _ ->
            Plain


{-| A checker type that is exactly `Float`/`Int` (no arguments). `TCon "Float"
[]` at an INTEGER token is the flex-number zonk (Infer.elm:782-784): the
token's type is a `number` var unified with `Float`, and the unit-end zonk
writes the unified type down — that is the `f 3` fact E2 stands on.
-}
isCon : String -> Type -> Bool
isCon name t =
    t == Rep.TCon name []


countSite : Site -> Maybe Type -> Census -> Census
countSite site found census =
    let
        base =
            { census | consults = census.consults + 1 }
    in
    case ( site, found ) of
        ( Plain, Just _ ) ->
            { base | recorded = base.recorded + 1 }

        ( Plain, Nothing ) ->
            base

        ( IntLit, Nothing ) ->
            { base | intSites = base.intSites + 1, absentSites = base.absentSites + 1 }

        ( IntLit, Just t ) ->
            { base | intSites = base.intSites + 1, recorded = base.recorded + 1 }
                |> (\c ->
                        if isCon "Float" t then
                            { c | floatIntSites = c.floatIntSites + 1 }

                        else if isCon "Int" t then
                            { c | intTypedSites = c.intTypedSites + 1 }

                        else
                            flexOrOther t c
                   )

        ( NegLit, Nothing ) ->
            { base | negSites = base.negSites + 1, absentSites = base.absentSites + 1 }

        ( NegLit, Just t ) ->
            { base | negSites = base.negSites + 1, recorded = base.recorded + 1 }
                |> (\c ->
                        if isCon "Float" t then
                            { c | negFloatSites = c.negFloatSites + 1 }

                        else
                            c
                   )


{-| A checker type that is neither `Float` nor `Int`: an unconstrained `number`
var is the FLEX bucket (E2 denies it), anything else is simply not a literal
answer this census reports. Deny-by-default either way.
-}
flexOrOther : Type -> Census -> Census
flexOrOther t c =
    case t of
        Rep.TVar _ ->
            { c | flexSites = c.flexSites + 1 }

        _ ->
            c


pure : a -> Gen a
pure a =
    \s -> Ok ( a, s )


map : (a -> b) -> Gen a -> Gen b
map f gen =
    \s -> Result.map (\( a, s1 ) -> ( f a, s1 )) (gen s)


andThen : (a -> Gen b) -> Gen a -> Gen b
andThen f gen =
    \s ->
        case gen s of
            Err msg ->
                Err msg

            Ok ( a, s1 ) ->
                f a s1


fail : String -> Gen a
fail msg =
    \_ -> Err msg


freshBinder : String -> Gen Binder
freshBinder name =
    \s -> Ok ( { id = s.supply, name = name }, { s | supply = s.supply + 1 } )


{-| A binder issued from a SOURCE PATTERN NODE: record its range in the join
(S2/M0b — see the BINDER SUPPLY header). Same id the plain `freshBinder` would
issue; only the side map grows.
-}
freshBinderAt : Range -> String -> Gen Binder
freshBinderAt r name =
    \s ->
        Ok
            ( { id = s.supply, name = name }
            , { s | supply = s.supply + 1, ranges = Dict.insert s.supply r s.ranges }
            )


freshBinders : List String -> Gen (List Binder)
freshBinders names =
    case names of
        [] ->
            pure []

        name :: rest ->
            andThen (\binder -> map (\binders -> binder :: binders) (freshBinders rest)) (freshBinder name)


{-| `freshBinders` for argument lists: each name paired with its argument
pattern node's range (the caller zips `argNames`' output with the node ranges).
-}
freshBindersAt : List ( Range, String ) -> Gen (List Binder)
freshBindersAt pairs =
    case pairs of
        [] ->
            pure []

        ( r, name ) :: rest ->
            andThen (\binder -> map (\binders -> binder :: binders) (freshBindersAt rest)) (freshBinderAt r name)



-- ============================ SCOPE / NAME RESOLUTION ============================


resolveScope : Context -> String -> Maybe Int
resolveScope ctx name =
    indexOfBinder name ctx.scope


indexOfBinder : String -> List Binder -> Maybe Int
indexOfBinder name binders =
    case binders of
        [] ->
            Nothing

        binder :: rest ->
            if binder.name == name then
                Just binder.id

            else
                indexOfBinder name rest


resolveImport : String -> List ( String, String ) -> Maybe String
resolveImport name imports =
    Maybe.map Tuple.second (listAssoc lookupPair name imports)


lookupPair : String -> ( String, String ) -> Bool
lookupPair a ( b, _ ) =
    a == b


listAssoc : (String -> a -> Bool) -> String -> List a -> Maybe a
listAssoc pred key items =
    case items of
        [] ->
            Nothing

        item :: rest ->
            if pred key item then
                Just item

            else
                listAssoc pred key rest


primOf : String -> Maybe String
primOf op =
    List.filterMap (\( o, p ) -> if o == op then Just p else Nothing) LExpr.binaryPrims
        |> List.head


primWrapperName : String -> Maybe String
primWrapperName op =
    if List.any (\( o, _ ) -> o == op) LExpr.binaryPrims then
        Just (LExpr.wrapperGlobalName op)

    else
        Nothing



-- ============================ EXPRESSIONS ============================


fromExpression : Context -> Node Expression -> Gen Exp
fromExpression ctx (Node range expr) =
    -- Gap-E E1: the ONE consult site, mirroring `Type.Infer`'s single
    -- `inferExpr` wrapper — every expression node the checker typed is a node
    -- this run records the type of, and nothing downstream reads the result
    -- yet (RECORD ONLY: the emitted tree is the body's, unchanged).
    andThen (\_ -> fromExpressionGo ctx range expr) (recordSite ctx (siteOf expr) range)


fromExpressionGo : Context -> Range -> Expression -> Gen Exp
fromExpressionGo ctx range expr =
    case expr of
        Integer lit ->
            literalExp ctx range lit

        Hex lit ->
            literalExp ctx range lit

        Literal str ->
            pure (Lit (LString str))

        CharLiteral c ->
            pure (Lit (LString (ByteString.fromChar c)))

        UnitExpr ->
            pure (Lit (LSymbol "()"))

        Floatable f ->
            pure (Lit (LFloat f))

        Negation inner ->
            negation ctx range inner

        ParenthesizedExpression inner ->
            fromExpression ctx inner

        FunctionOrValue modName name ->
            functionOrValue ctx modName name

        PrefixOperator op ->
            operatorValue ctx op

        Operator op ->
            operatorValue ctx op

        OperatorApplication op _ left right ->
            operatorApplication ctx range op left right

        Application es ->
            application ctx es

        IfBlock cond thenExpr elseExpr ->
            ifBlock ctx range cond thenExpr elseExpr

        LambdaExpression lambda ->
            lambdaExp ctx lambda

        LetExpression block ->
            letExpr ctx block

        CaseExpression block ->
            caseExprRange ctx range block

        RecordExpr setters ->
            recordExpr ctx setters

        RecordAccess rec nameNode ->
            recordAccess ctx rec nameNode

        RecordAccessFunction name ->
            recordAccessFunction ctx name

        RecordUpdateExpression baseName updates ->
            recordUpdate ctx baseName updates

        ListExpr es ->
            listExpr ctx es

        TupledExpression es ->
            tupledExpr ctx es

        InsertionValue inner ->
            -- An insertion setter RHS (`{r | f <- v}`) lowers identically to an
            -- update (prepend-pair), so unwrap to the inner expression.
            fromExpression ctx inner

        TypedQuote quote ->
            -- H2: a typed quote lowers as the RAW quote it desugared to — the
            -- very `Staging.quote [ … ]` application H1a's parser builds — so
            -- the emit machinery, the interpreter and the `--stage` hook see
            -- NOTHING new. The checker's `Code τ` is a phantom over that text.
            fromExpression ctx quote.desugared

        SpliceHole _ ->
            -- Unreachable: a hole outside a typed quote's body is refused by the
            -- checker (`inferSpliceHole`), and one inside it is lowered as its
            -- desugared `Staging.splice` piece.
            fail "a splice `.~e.` has no lowering outside a typed quote"

        _ ->
            fail "unsupported expression in the M1b subset (case/records/ADTs are M2)"


{-| A literal's Mid form.

`Int64MinMagnitude` is REFUSED here and accepted only by `negatedNumber`
below: exactly 2^63 is legal in this language ONLY as `-9223372036854775808`,
and the negation is the one place the sign is known. Refusing it here is what
makes a bare `9223372036854775808` a compile error instead of a positive i64
that is silently the INT64_MIN bit pattern.

GAP-E E2 — THE LITERAL FLIP (plan.md §2.1's fix, verbatim): a token whose
recorded checker type is EXACTLY `Float` constructs `LFloat` instead of
`LNumber`, so the CONSTRUCTOR IS THE TYPE CARRIER — `Lower`'s `LFloat` arm
emits `storew tagFloat` + the double, i.e. the value is tagFloat BY EMIT. That
is §2.1's general rule satisfied by construction ("an admitted shape must yield
a value the VM tags unconditionally"): today the same token materializes
`storew tagNumber; storel n` and only the VM's dynamic promotion keeps `f 3`
answering 4.0. `SmallInteger n` is a host-exact integer (|n| <= 2^53,
`Mid.Ir`'s own bound), so `Basics.toFloat` is EXACT here — no value moves, only
the tag. `LNumberBig` is DENIED (its digits are materialized exactly today;
`toFloat` would round them) and so is every other answer — Int-typed, an
unconstrained `number` var (FLEX), a conflicted range, an absent entry.
-}
literalExp : Context -> Range -> IntegerLiteral -> Gen Exp
literalExp ctx range lit =
    case lit of
        SmallInteger n ->
            if floatTypedAt ctx range then
                pure (Lit (LFloat (Basics.toFloat n)))

            else
                pure (Lit (LNumber n))

        BigInteger digits ->
            pure (Lit (LNumberBig digits))

        Int64MinMagnitude digits ->
            fail
                ("integer literal `"
                    ++ digits
                    ++ "` is out of range: it is the magnitude of INT64_MIN, which this language spells `-9223372036854775808`"
                )


{-| The flip's ONE predicate: the token's OWN range answers EXACTLY `Float`
through the unit's checker record (`Mid.Qbe.Types.nodeTypeMap`, deny-on-conflict
already applied), and the hatch is on. Everything else denies — `Int`, an
unconstrained `number` var, a conflicted range, a range the checker never
recorded (the E1 census measured 458 FLEX and 0 absent literal sites on the
registry slice, so the deny is the COMMON answer there, not a corner).
-}
floatTypedAt : Context -> Range -> Bool
floatTypedAt ctx range =
    ctx.typeCtlLit
        && (Dict.get (QbeTypes.rangeKey range) ctx.nodeTypes
                |> Maybe.map (isCon "Float")
                |> Maybe.withDefault False
           )


{-| `0 - lit`, in the EXACT form: a big literal negates by prefixing its digits,
so `-1152921504606846976` never becomes a host number. The 2^63 magnitude
becomes the canonical INT64_MIN digit string.
-}
negatedNumber : IntegerLiteral -> Lit
negatedNumber lit =
    case lit of
        SmallInteger n ->
            LNumber (-n)

        BigInteger digits ->
            LNumberBig ("-" ++ digits)

        Int64MinMagnitude _ ->
            LNumberBig "-9223372036854775808"


{-| `-<token>`: the SAME flip as `literalExp` (the negation node's own range is
the site the checker recorded), applied to the exact-digit negation so a big
literal still never becomes a host number.
-}
negatedLit : Context -> Range -> IntegerLiteral -> Gen Exp
negatedLit ctx range lit =
    case lit of
        SmallInteger n ->
            if floatTypedAt ctx range then
                -- `0 - n`, not `negate n`: the compiler's OWN Prelude has no
                -- `negate` (MEASURED — the selfhost emit answers `unknown name:
                -- negate`), and this file is a seed source.
                pure (Lit (LFloat (Basics.toFloat (0 - n))))

            else
                pure (Lit (negatedNumber lit))

        BigInteger _ ->
            pure (Lit (negatedNumber lit))

        Int64MinMagnitude _ ->
            pure (Lit (negatedNumber lit))


negation : Context -> Range -> Node Expression -> Gen Exp
negation ctx range inner =
    case inner of
        Node _ (Integer lit) ->
            negatedLit ctx range lit

        Node _ (Hex lit) ->
            negatedLit ctx range lit

        Node _ (Floatable f) ->
            pure (Lit (LFloat (-f)))

        _ ->
            -- `-e` is `0 - e`: the emitter pushes the args right-to-left, so
            -- the popped pair is (0, e) — exactly `code(e) n0 P -`.
            map (\e -> PrimApp { prim = "-", args = [ Lit (LNumber 0), e ] }) (fromExpression ctx inner)


functionOrValue : Context -> List String -> String -> Gen Exp
functionOrValue ctx modName name =
    if not (List.isEmpty modName) then
        if modName == ctx.moduleName then
            resolveGlobal ctx (ByteString.join "." (modName ++ [ name ]))

        else
            resolveName ctx (ByteString.join "." (modName ++ [ name ]))

    else if name == "True" then
        pure (Lit (LBoolean True))

    else if name == "False" then
        pure (Lit (LBoolean False))

    else
        case resolveScope ctx name of
            Just id ->
                pure (Var id)

            Nothing ->
                if name == "stdin" then
                    pure (StreamRef { varName = "*stinput*" })

                else if name == "stdout" then
                    pure (StreamRef { varName = "*stoutput*" })

                else if name == "argvPrim" then
                    argvPrimThunk

                else
                    resolveName ctx name


-- The argvPrim rewrite body: a 1-arg thunk `\_ -> value *argv*` over the
-- driver-installed plain list of argument strings.  ONE real binder (a fresh
-- id, so it can never collide with a scope binder) makes the QBE backend's
-- static arity 1 — the arity-1 shape the ZINC `Cur []` (zero grabs + Return)
-- has — while ToZinc still emits ZERO grabs for it (`repeat (1-1) Grab`), so
-- the csexp output is byte-identical.
argvPrimThunk : Gen Exp
argvPrimThunk =
    map
        (\b -> Lam { params = [ b ], body = PrimApp { prim = "value", args = [ Lit (LSymbol "*argv*") ] } })
        (freshBinder "$argv")


-- THE UNIFIED NAME RESOLUTION ORDER for a reference token t (bare or dotted):
-- local scope, alias-table rows, raw globals membership, error.
resolveName : Context -> String -> Gen Exp
resolveName ctx token =
    case resolveScope ctx token of
        Just id ->
            pure (Var id)

        Nothing ->
            let
                -- Self-qualified spelling of a BARE token: a module's own
                -- top-level names resolve BEFORE the alias table, mirroring
                -- the typechecker's `ctx.top`-first order.
                qualified =
                    ByteString.join "." ctx.moduleName ++ "." ++ token

                openTokens =
                    List.map (\m -> ByteString.join "." (m ++ [ token ])) ctx.openTypeModules
            in
            case tryAllTokens ctx (qualified :: token :: LExpr.resolveModuleAlias ctx.moduleAliases token :: openTokens) of
                Just exp ->
                    exp

                Nothing ->
                    fail ("unknown name: " ++ token)


tryToken : Context -> String -> Maybe (Gen Exp)
tryToken ctx token =
    case resolveImport token ctx.imports of
        Just gkey ->
            Just (globalRefByKey ctx gkey)

        Nothing ->
            if Dict.member token ctx.globals then
                Just (globalRefByKey ctx token)

            else
                Nothing


tryAllTokens : Context -> List String -> Maybe (Gen Exp)
tryAllTokens ctx tokens =
    case tokens of
        [] ->
            Nothing

        token :: rest ->
            case tryToken ctx token of
                Just exp ->
                    Just exp

                Nothing ->
                    tryAllTokens ctx rest


-- A resolved global key is emitted by the KEY'S OWN ARITY: 0-arity entries are
-- thunks and must be APPLIED; everything else loads the closure directly.
globalRefByKey : Context -> String -> Gen Exp
globalRefByKey ctx name =
    case Dict.get name ctx.globals of
        Just 0 ->
            pure (GRef { key = name, force = True })

        _ ->
            pure (GRef { key = name, force = False })


resolveGlobal : Context -> String -> Gen Exp
resolveGlobal ctx name =
    case Dict.get name ctx.globals of
        Just 0 ->
            pure (GRef { key = name, force = True })

        Just _ ->
            pure (GRef { key = name, force = False })

        Nothing ->
            fail ("unknown name: " ++ name)


{-| An operator in VALUE position (`keeper = (|=)`).

A prim operator (`(+)`) is the curried prim wrapper.  Anything else is a
package's own operator, and its value is the implementation function that some
unit's `infix` declaration names — preferring one from a module OTHER than this
one, because a module that re-exports an operator (`keeper = (|=)` in elm/parser's
Parser.elm) would otherwise name its own definition and recurse forever.  This
is the same rule `Type.Infer.resolveOperatorValue` applies, so the two passes
agree on the operand's type and its code.
-}
operatorValue : Context -> String -> Gen Exp
operatorValue ctx op =
    case primWrapperName op of
        Just wname ->
            pure (GRef { key = wname, force = False })

        Nothing ->
            case pipeAsValue op of
                Just exp ->
                    exp

                Nothing ->
                    case infixImplKey ctx op of
                        Just key ->
                            globalRefByKey ctx key

                        Nothing ->
                            fail ("unsupported operator used as a value: " ++ op)


-- `(<|)` / `(|>)` as FIRST-CLASS values (`map2 (<|) f g` — elm/parser's
-- `keeper`).  There is no curried prim wrapper behind them: an APPLICATION site
-- is lowered straight to a call (`pipeApply`), so the value form is minted here
-- as the 2-param lambda it means — `\f x -> f x` for `<|`, `\x f -> f x` for
-- `|>`.  `<>`-style operator values are not covered; this is the pair the
-- package needs and both are pipe aliases with no prim.
pipeAsValue : String -> Maybe (Gen Exp)
pipeAsValue op =
    if op == "|>" then
        Just (applyValueLambda "lpX" "lpF" True)

    else if op == "<|" then
        Just (applyValueLambda "lpF" "lpX" False)

    else
        Nothing


applyValueLambda : String -> String -> Bool -> Gen Exp
applyValueLambda nameF nameX swapped =
    andThen
        (\pf ->
            andThen
                (\px ->
                    pure
                        (Lam
                            { params = [ pf, px ]
                            , body =
                                if swapped then
                                    App { fn = Var px.id, args = [ Var pf.id ] }

                                else
                                    App { fn = Var pf.id, args = [ Var px.id ] }
                            }
                        )
                )
                (freshBinder nameX)
        )
        (freshBinder nameF)


{-| The qualified key of an operator's implementation, from the program-wide
table (`Mid.Module.infixTableOf`).  A module that re-exports an operator
(`keeper = (|=)`) is looking for the OTHER module's function: taking its own
would be the definition referring to itself.
-}
infixImplKey : Context -> String -> Maybe String
infixImplKey ctx op =
    let
        impls =
            Maybe.withDefault [] (Dict.get op ctx.infixImpls)

        selfPrefix =
            ByteString.join "." ctx.moduleName ++ "."

        foreign =
            List.filter (\impl -> not (ByteString.startsWith selfPrefix impl)) impls
    in
    case foreign of
        impl :: _ ->
            Just impl

        [] ->
            List.head impls


operatorApplication : Context -> Range -> String -> Node Expression -> Node Expression -> Gen Exp
operatorApplication ctx range op left right =
    case op of
        "&&" ->
            andShort ctx range left right

        "||" ->
            orShort ctx range left right

        "/=" ->
            notEqual ctx range left right

        "::" ->
            -- Cons sugar: `x :: xs` is a 2-arg cons application (RTL prim args).
            andThen
                (\rcode -> map (\lcode -> PrimApp { prim = "cons", args = [ lcode, rcode ] }) (fromExpression ctx left))
                (fromExpression ctx right)

        "|>" ->
            pipeApply ctx right left

        "<|" ->
            pipeApply ctx left right

        _ ->
            case primOf op of
                Just pname ->
                    andThen
                        (\rcode -> map (\lcode -> PrimApp { prim = pname, args = [ lcode, rcode ] }) (fromExpression ctx left))
                        (fromExpression ctx right)

                Nothing ->
                    -- A PACKAGE's own operator: `infix left 5 (|=) = keeper`
                    -- puts the row (`|=` -> `ThisModule.keeper`) in this unit's
                    -- alias table (`Lower.Resolve.infixAliases`), so the
                    -- application is the ordinary 2-arg call `keeper l r` and
                    -- nothing here names the package.  Right is emitted before
                    -- left, matching the prim arm above.
                    case tryAllTokens ctx [ op, ByteString.join "." ctx.moduleName ++ "." ++ op ] of
                        Just fnGen ->
                            andThen
                                (\rcode ->
                                    andThen
                                        (\lcode -> map (\f -> App { fn = f, args = [ lcode, rcode ] }) fnGen)
                                        (fromExpression ctx left)
                                )
                                (fromExpression ctx right)

                        Nothing ->
                            -- An operator IMPORTED from another unit
                            -- (`import Parser exposing ((|=))`): no alias row
                            -- exists for it, so resolve it through the
                            -- program-wide table — the same fallback
                            -- `Type.Infer.resolveOperator` takes.
                            case infixImplKey ctx op of
                                Just key ->
                                    andThen
                                        (\rcode ->
                                            andThen
                                                (\lcode ->
                                                    map (\f -> App { fn = f, args = [ lcode, rcode ] }) (globalRefByKey ctx key)
                                                )
                                                (fromExpression ctx left)
                                        )
                                        (fromExpression ctx right)

                                Nothing ->
                                    fail ("unsupported operator: " ++ op)


-- `x |> f a b` desugars to the SINGLE application `f a b x` (and `<|`
-- likewise): a stack-level "apply the partial afterwards" is NOT equivalent,
-- because completing a partial whose callee collects its remaining args with
-- Grabs misbinds.
pipeApply : Context -> Node Expression -> Node Expression -> Gen Exp
pipeApply ctx funcExpr argExpr =
    -- ALWAYS NonTail, whatever the surrounding position: that is what
    -- Lower.Expr.pipeApply does, and it is observable in the emitted bytes
    -- (`p`, never `t`), so the tree records it.
    map NoTail
        (case funcExpr of
            Node _ (Application (head :: args)) ->
                application ctx (head :: (args ++ [ argExpr ]))

            _ ->
                application ctx [ funcExpr, argExpr ]
        )


andShort : Context -> Range -> Node Expression -> Node Expression -> Gen Exp
andShort ctx range left right =
    let
        lfalse =
            label range "and_false"

        lend =
            label range "and_end"
    in
    andThen
        (\lcode ->
            map
                (\rcode -> ShortAnd { left = lcode, right = rcode, falseLabel = lfalse, endLabel = lend })
                (fromExpression ctx right)
        )
        (fromExpression ctx left)


orShort : Context -> Range -> Node Expression -> Node Expression -> Gen Exp
orShort ctx range left right =
    let
        lfalse =
            label range "or_false"

        lend =
            label range "or_end"
    in
    andThen
        (\lcode ->
            map
                (\rcode -> ShortOr { left = lcode, right = rcode, falseLabel = lfalse, endLabel = lend })
                (fromExpression ctx right)
        )
        (fromExpression ctx left)


notEqual : Context -> Range -> Node Expression -> Node Expression -> Gen Exp
notEqual ctx range left right =
    let
        lfalse =
            label range "ne_false"

        lend =
            label range "ne_end"
    in
    andThen
        (\rcode ->
            map
                (\lcode -> NotEqual { left = lcode, right = rcode, falseLabel = lfalse, endLabel = lend })
                (fromExpression ctx left)
        )
        (fromExpression ctx right)


ifBlock : Context -> Range -> Node Expression -> Node Expression -> Node Expression -> Gen Exp
ifBlock ctx range cond thenExpr elseExpr =
    let
        lfalse =
            label range "if_false"

        lend =
            label range "if_end"
    in
    andThen
        (\ccode ->
            andThen
                (\tcode ->
                    map
                        (\ecode -> If { cond = ccode, thenBranch = tcode, elseBranch = ecode, falseLabel = lfalse, endLabel = lend })
                        (fromExpression ctx elseExpr)
                )
                (fromExpression ctx thenExpr)
        )
        (fromExpression ctx cond)


application : Context -> List (Node Expression) -> Gen Exp
application ctx es =
    case es of
        [] ->
            fail "empty application"

        fn :: args ->
            andThen
                (\argExps -> map (\f -> App { fn = f, args = argExps }) (callee ctx fn))
                (andThen (\_ -> fromArgs ctx args) (countArgs args))


{-| E1's OPERAND-SHAPE census: what each argument node of an application IS,
which is the number E3a's deny set is sized from (an `App`/`Var`/literal
operand is one a callee-table peel could type; `Case`/`Let`/`If`/`PrimApp`
and everything else land in `argOther` and stay untyped — the plan's named
deny set). Pure counting: the argument's own emission is untouched.
-}
countArgs : List (Node Expression) -> Gen ()
countArgs nodes =
    \s -> Ok ( (), { s | census = List.foldl bumpArg s.census nodes } )


bumpArg : Node Expression -> Census -> Census
bumpArg (Node _ expr) c =
    case expr of
        Application _ ->
            { c | argApp = c.argApp + 1 }

        FunctionOrValue _ _ ->
            { c | argVar = c.argVar + 1 }

        Integer _ ->
            { c | argLit = c.argLit + 1 }

        Hex _ ->
            { c | argLit = c.argLit + 1 }

        Floatable _ ->
            { c | argLit = c.argLit + 1 }

        Literal _ ->
            { c | argLit = c.argLit + 1 }

        CharLiteral _ ->
            { c | argLit = c.argLit + 1 }

        UnitExpr ->
            { c | argLit = c.argLit + 1 }

        _ ->
            { c | argOther = c.argOther + 1 }


fromArgs : Context -> List (Node Expression) -> Gen (List Exp)
fromArgs ctx exprs =
    case exprs of
        [] ->
            pure []

        e :: rest ->
            andThen (\code -> map (\codes -> code :: codes) (fromArgs ctx rest)) (fromExpression ctx e)


callee : Context -> Node Expression -> Gen Exp
callee ctx fn =
    case fn of
        Node _ (FunctionOrValue modName name) ->
            calleeFunctionOrValue ctx modName name

        _ ->
            fromExpression ctx fn


-- The callee side of name resolution MIRRORS functionOrValue over the joined
-- token, EXCEPT that it has no stdin/stdout rewrite (they are Stream values,
-- never called) while it DOES keep argvPrim's (it is used APPLIED).
calleeFunctionOrValue : Context -> List String -> String -> Gen Exp
calleeFunctionOrValue ctx modName name =
    if not (List.isEmpty modName) then
        if modName == ctx.moduleName then
            resolveGlobal ctx (ByteString.join "." (modName ++ [ name ]))

        else
            resolveName ctx (ByteString.join "." (modName ++ [ name ]))

    else
        case resolveScope ctx name of
            Just id ->
                pure (Var id)

            Nothing ->
                if name == "argvPrim" then
                    argvPrimThunk

                else
                    resolveName ctx name


lambdaExp : Context -> Expression.Lambda -> Gen Exp
lambdaExp ctx lambda =
    if List.all isSimpleVarPattern lambda.args then
        emitLambda ctx lambda.args lambda.expression

    else
        andThen
            (\( params, caseExp ) -> pure (Lam { params = params, body = caseExp }))
            (clauseCase ctx [ ( lambda.args, lambda.expression ) ])


emitLambda : Context -> List (Node Pattern.Pattern) -> Node Expression -> Gen Exp
emitLambda ctx argNodes bodyNode =
    case argNames argNodes of
        Err msg ->
            fail msg

        Ok names ->
            andThen
                (\params ->
                    map (\body -> Lam { params = params, body = body })
                        (fromExpression (withScope ctx params) bodyNode)
                )
                -- S2/M0b: each lambda param's binder records its argument
                -- pattern node's range (the checker records the same node).
                (freshBindersAt (List.map2 (\n name -> ( Node.range n, name )) argNodes names))


letExpr : Context -> Expression.LetBlock -> Gen Exp
letExpr ctx block =
    andThen
        (\( binders, bodyCtx ) -> map (\body -> Let { binders = binders, body = body }) (fromExpression bodyCtx block.expression))
        (bindAll ctx block.declarations)


bindAll : Context -> List (Node Expression.LetDeclaration) -> Gen ( List LetBinder, Context )
bindAll ctx decls =
    case decls of
        [] ->
            pure ( [], ctx )

        decl :: rest ->
            andThen
                (\( binder, ctx1 ) -> map (\( restBinders, ctx2 ) -> ( binder :: restBinders, ctx2 )) (bindAll ctx1 rest))
                (bindOne ctx decl)


bindOne : Context -> Node Expression.LetDeclaration -> Gen ( LetBinder, Context )
bindOne ctx (Node _ decl) =
    case decl of
        Expression.LetDestructuring patNode eNode ->
            if isSimpleVarPattern patNode then
                case patternName patNode of
                    Err msg ->
                        fail msg

                    Ok name ->
                        andThen
                            (\value ->
                                map
                                    (\binder -> ( LetBind { binder = binder, value = value }, withScope ctx [ binder ] ))
                                    (freshBinderAt (Node.range patNode) name)
                            )
                            (fromExpression ctx eNode)

            else
                bindDestructuring ctx patNode eNode

        Expression.LetFunction fn ->
            lowerLetFunction ctx fn


-- A complex-pattern let-binding desugars to
-- `let $case = e in <tests; bindings>`: ONE scrutinee temp slot plus one slot
-- per pattern binding, which is what the NonTail endlet count must add up to.
bindDestructuring : Context -> Node Pattern.Pattern -> Node Expression -> Gen ( LetBinder, Context )
bindDestructuring ctx patNode eNode =
    andThen
        (\value ->
            andThen
                (\scrutId ->
                    case caseMatches ctx patNode of
                        Err msg ->
                            fail msg

                        Ok matched ->
                            map
                                (\binds ->
                                    ( LetDestruct
                                        { scrutId = scrutId
                                        , value = value
                                        , matches = matched.matches
                                        , binds = binds
                                        , badLabel = label (Node.range patNode) "let_bad"
                                        , okLabel = label (Node.range patNode) "let_ok"
                                        }
                                    , withScope ctx (List.map Tuple.first binds ++ [ scrutId ])
                                    )
                                )
                                (bindPatternNames matched.binds)
                )
                (freshBinder "$case")
        )
        (fromExpression ctx eNode)


lowerLetFunction : Context -> Expression.Function -> Gen ( LetBinder, Context )
lowerLetFunction ctx fn =
    case fn.declaration of
        Node _ impl ->
            let
                name =
                    nodeString impl.name
            in
            if List.isEmpty impl.arguments then
                -- `let a = <value>` parses as a 0-arg LetFunction: a VALUE
                -- binding (no Cur), so references Access the value.
                -- S2/M0b: the binder records the let-function NAME node's
                -- range (the checker's inferLetFunction records the same).
                andThen
                    (\value ->
                        map
                            (\binder -> ( LetBind { binder = binder, value = value }, withScope ctx [ binder ] ))
                            (freshBinderAt (Node.range impl.name) name)
                    )
                    (fromExpression ctx impl.expression)

            else
                -- Simple variable args and pattern args alike go through the
                -- lambda desugar (which routes pattern args to a case).
                andThen
                    (\value ->
                        map
                            (\binder -> ( LetBind { binder = binder, value = value }, withScope ctx [ binder ] ))
                            (freshBinderAt (Node.range impl.name) name)
                    )
                    (lambdaExp ctx { args = impl.arguments, expression = impl.expression })


-- ============================ CASE ============================


caseExprRange : Context -> Range -> Expression.CaseBlock -> Gen Exp
caseExprRange ctx range block =
    andThen (\scrutinee -> buildCaseFrom ctx range block.cases scrutinee) (fromExpression ctx block.expression)


buildCaseFrom : Context -> Range -> Expression.Cases -> Exp -> Gen Exp
buildCaseFrom ctx range cases scrutinee =
    let
        endLabel =
            label range "case_end"
    in
    andThen
        (\scrutId ->
            let
                scrutCtx =
                    withScope ctx [ scrutId ]
            in
            map
                (\alts -> Case { scrutinee = scrutinee, scrutId = scrutId, alts = alts, endLabel = endLabel })
                (lowerClauses scrutCtx range (List.indexedMap Tuple.pair cases) endLabel)
        )
        (freshBinder "$case")


lowerClauses : Context -> Range -> List ( Int, Expression.Case ) -> String -> Gen (List Alt)
lowerClauses ctx caseRange indexed endLabel =
    case indexed of
        [] ->
            pure []

        ( i, clause ) :: rest ->
            andThen
                (\alt -> map (\alts -> alt :: alts) (lowerClauses ctx caseRange rest endLabel))
                (lowerClause ctx caseRange i clause endLabel)


lowerClause : Context -> Range -> Int -> Expression.Case -> String -> Gen Alt
lowerClause ctx caseRange i ( patNode, bodyNode ) endLabel =
    let
        nextLabel =
            labelIndex caseRange "case_next" i
    in
    case caseMatches ctx patNode of
        Err msg ->
            fail msg

        Ok matched ->
            andThen
                (\binds ->
                    map
                        (\body ->
                            { kind = altKind ctx patNode
                            , matches = matched.matches
                            , binds = binds
                            , body = body
                            , nextLabel = nextLabel
                            }
                        )
                        (fromExpression (withScope ctx (List.map Tuple.first binds)) bodyNode)
                )
                (bindPatternNames matched.binds)


-- What the alt is ABOUT (metadata for later passes; emission is driven by the
-- match sequence).
{-| A literal pattern's alt METADATA. The 2^63 magnitude is `AltOther`
deliberately: it is not an Int value, and `numberMatch` below refuses it
loudly before anything is emitted (emission is driven by the match sequence,
not by this metadata — see `altKind`'s header).
-}
altLitOf : IntegerLiteral -> AltKind
altLitOf lit =
    case lit of
        SmallInteger n ->
            AltLit (LNumber n)

        BigInteger digits ->
            AltLit (LNumberBig digits)

        Int64MinMagnitude _ ->
            AltOther


altKind : Context -> Node Pattern.Pattern -> AltKind
altKind ctx (Node _ pat) =
    case pat of
        NamedPattern qref _ ->
            if List.isEmpty qref.moduleName && (qref.name == "True" || qref.name == "False") then
                AltLit (LBoolean (qref.name == "True"))

            else if aliasCtorFields ctx qref /= Nothing then
                -- A record-alias constructor's arm tests nothing (the value IS
                -- the record), so it is NOT a tag arm: `AltCtor` would tell a
                -- later pass to look for a tag the emit never wrote.
                AltOther

            else
                AltCtor qref.name

        UnitPattern ->
            AltLit (LSymbol "()")

        CharPattern c ->
            AltLit (LString (ByteString.fromChar c))

        StringPattern s ->
            AltLit (LString s)

        IntPattern lit ->
            altLitOf lit

        HexPattern lit ->
            altLitOf lit

        _ ->
            AltOther


-- ============================ CLAUSE DESUGAR ============================
-- normalizeClauses, rebuilt to produce Mid directly: `n` fresh `$argN`
-- variable binders plus a `case` over the tuple of them that re-matches the
-- original patterns.  The synthesized case's LABEL RANGE is the first clause's
-- first argument pattern (declaration-site-unique within the defun) — NOT the
-- body's range, because a body that is itself a `case` would otherwise collide
-- with it under Zinc.Emit's last-wins label map.


clauseCase : Context -> List ( List (Node Pattern.Pattern), Node Expression ) -> Gen ( List Binder, Exp )
clauseCase ctx clauses =
    case clauses of
        [] ->
            fail "empty clause list"

        ( firstArgs, firstBody ) :: _ ->
            let
                n =
                    List.length firstArgs

                uniform =
                    List.all (\( args, _ ) -> List.length args == n) clauses

                range =
                    case firstArgs of
                        (Node r _) :: _ ->
                            r

                        [] ->
                            Node.range firstBody
            in
            if not uniform then
                fail "clauses have differing arity"

            else if n == 0 then
                -- A 0-arg multi-clause function synthesizes `(,)` — an empty
                -- tuple, which the source-level rule rejects.  (Reproduced
                -- here so the MIDTIER=1 error is the MIDTIER=0 error.)
                fail "empty tuple"

            else
                andThen
                    (\params ->
                        let
                            paramCtx =
                                withScope ctx params

                            scrutinee =
                                case params of
                                    [ only ] ->
                                        Var only.id

                                    _ ->
                                        Tup (List.map (\p -> Var p.id) params)

                            wrappedCases =
                                List.map
                                    (\( args, body ) -> ( wrapPattern n args range, body ))
                                    clauses
                        in
                        map (\caseExp -> ( params, caseExp ))
                            (buildCaseFrom paramCtx range wrappedCases scrutinee)
                    )
                    (freshBinders (List.map (\i -> "$arg" ++ ByteString.fromInt i) (List.range 0 (n - 1))))


wrapPattern : Int -> List (Node Pattern.Pattern) -> Range -> Node Pattern.Pattern
wrapPattern n args range =
    case n of
        1 ->
            -- Single arg: the pattern directly (no tuple wrapper).
            List.head args |> Maybe.withDefault (Node range (VarPattern ""))

        _ ->
            Node range (TuplePattern args)



-- ============================ PATTERN COMPILER ============================
-- Mid.Ir.Match values instead of instruction lists; the ORDER of the tests and
-- of the bindings is identical to Lower.Pattern's (that order is what makes
-- the emitted tests byte-identical).
--
-- S2/M0b: each pattern BIND now carries the range of the source pattern node
-- it was issued from (`binds : List ( String, ValuePath, Range )`), so
-- `bindPatternNames` can record the binder-id -> Range join.  Tests, order
-- and binder names are UNCHANGED.


type alias MatchResult =
    { matches : List Match
    , binds : List ( String, ValuePath, Range )
    }


caseMatches : Context -> Node Pattern.Pattern -> Result String MatchResult
caseMatches ctx node =
    goPattern ctx node []


emptyMatch : MatchResult
emptyMatch =
    { matches = [], binds = [] }


{-| The literal test for an Int/hex pattern. A big literal compares through
`LNumberBig`, whose digits the emitter writes verbatim; the runtime compare is
an i64 compare, so the test is exact over the whole range.
-}
numberMatch : List Step -> IntegerLiteral -> Result String MatchResult
numberMatch path lit =
    case lit of
        SmallInteger n ->
            Ok { matches = [ MLitEq path (LNumber n) ], binds = [] }

        BigInteger digits ->
            Ok { matches = [ MLitEq path (LNumberBig digits) ], binds = [] }

        Int64MinMagnitude digits ->
            Err
                ("integer literal `"
                    ++ digits
                    ++ "` is out of range: it is the magnitude of INT64_MIN, which this language spells `-9223372036854775808`"
                )


goPattern : Context -> Node Pattern.Pattern -> List Step -> Result String MatchResult
goPattern ctx (Node r pat) path =
    case pat of
        AllPattern ->
            Ok emptyMatch

        VarPattern name ->
            Ok { matches = [], binds = [ ( name, VPath path, r ) ] }

        UnitPattern ->
            Ok { matches = [ MLitEq path (LSymbol "()") ], binds = [] }

        CharPattern c ->
            Ok { matches = [ MLitEq path (LString (ByteString.fromChar c)) ], binds = [] }

        StringPattern s ->
            Ok { matches = [ MLitEq path (LString s) ], binds = [] }

        IntPattern lit ->
            numberMatch path lit

        HexPattern lit ->
            numberMatch path lit

        FloatPattern _ ->
            Err "float patterns not supported"

        TuplePattern subs ->
            tupleMatch ctx subs path

        UnConsPattern left right ->
            unConsMatch ctx left right path

        ListPattern [] ->
            Ok { matches = [ MEmpty path ], binds = [] }

        ListPattern (p :: ps) ->
            listMatch ctx (p :: ps) path

        NamedPattern qref subs ->
            namedMatch ctx qref subs path

        AsPattern inner alias ->
            Result.map (\res -> { res | binds = res.binds ++ [ ( nodeString alias, VPath path, Node.range alias ) ] })
                (goPattern ctx inner path)

        ParenthesizedPattern inner ->
            goPattern ctx inner path

        RecordPattern fields ->
            Ok
                { matches = []
                , binds = List.map (\f -> ( nodeString f, VField path (nodeString f), Node.range f )) fields
                }


tupleMatch : Context -> List (Node Pattern.Pattern) -> List Step -> Result String MatchResult
tupleMatch ctx subs path =
    case subs of
        [] ->
            Err "empty tuple pattern"

        [ _ ] ->
            Err "single-element tuple pattern"

        _ ->
            let
                n =
                    List.length subs
            in
            Result.map (\res -> { res | matches = MCons path :: res.matches })
                (recurseIndexed ctx subs (\j -> path ++ List.repeat j SndStep ++ (if j < n - 1 then [ FstStep ] else [])))


unConsMatch : Context -> Node Pattern.Pattern -> Node Pattern.Pattern -> List Step -> Result String MatchResult
unConsMatch ctx left right path =
    Result.map2
        (\lres rres ->
            { matches = MCons path :: (lres.matches ++ rres.matches)
            , binds = lres.binds ++ rres.binds
            }
        )
        (goPattern ctx left (path ++ [ HdStep ]))
        (goPattern ctx right (path ++ [ TlStep ]))


listMatch : Context -> List (Node Pattern.Pattern) -> List Step -> Result String MatchResult
listMatch ctx elems path =
    let
        n =
            List.length elems

        consMatches =
            List.range 0 (n - 1)
                |> List.map (\j -> MCons (path ++ List.repeat j TlStep))

        emptyMatchTest =
            MEmpty (path ++ List.repeat n TlStep)
    in
    Result.map (\res -> { res | matches = consMatches ++ [ emptyMatchTest ] ++ res.matches })
        (recurseIndexed ctx elems (\j -> path ++ List.repeat j TlStep ++ [ HdStep ]))


namedMatch : Context -> QualifiedNameRef -> List (Node Pattern.Pattern) -> List Step -> Result String MatchResult
namedMatch ctx qref subs path =
    if List.isEmpty qref.moduleName && (qref.name == "True" || qref.name == "False") then
        -- Bool patterns arrive as NamedPattern; they compare against the
        -- boolean atom, never the ADT vector tag.
        case subs of
            [] ->
                Ok { matches = [ MLitEq path (LBoolean (qref.name == "True")) ], binds = [] }

            _ ->
                Err "boolean pattern cannot have sub-patterns"

    else
        case aliasCtorFields ctx qref of
            -- A RECORD TYPE ALIAS's constructor: the value has no tag, so the
            -- pattern is the alias's own field list (no test at all — every
            -- record of that alias matches). See `withAliasCtors`.
            Just fields ->
                aliasCtorMatch ctx qref.name fields subs path

            Nothing ->
                let
                    -- The tag is the BARE ctor name (ctor defuns emit `Symbol <bare>`).
                    tag =
                        qref.name

                    baseMatches =
                        [ MVector path, MTagEq (path ++ [ IdxStep 0 ]) tag ]
                in
                Result.map (\res -> { res | matches = baseMatches ++ res.matches })
                    (recurseIndexed ctx subs (\j -> path ++ [ IdxStep (j + 1) ]))


{-| One arm of a record-alias constructor pattern: each sub-pattern reads ONE
FIELD of the record, in the alias's DECLARATION order (the order the alias
constructor's arguments arrive in — `Mid.Module.aliasCtorDefun` builds the
record literal field by field in that order).

There is no test, because there is nothing to test: an alias value IS the
record, so any value of the scrutinee's type matches, and this is why the
`case`'s coverage seat (`Type.Exhaustive.specializeRecord`) keeps a
constructor-headed row over a record column.

A field can only be BOUND, so an `as` binder is accepted (it is a second bind of
the same field value — `aliasFieldBind`'s `AsPattern` arm) while a nested
REFUTABLE sub-pattern would need a tag or a second test on the field's value,
which this path form (`VField`) does not carry and the record-pattern seat
(`RecordPattern`, `{ f }`) cannot express either; that one is refused with a
named sentence instead of being emitted as the tag test that would never match.
-}
aliasCtorMatch : Context -> String -> List String -> List (Node Pattern.Pattern) -> List Step -> Result String MatchResult
aliasCtorMatch ctx ctor fields subs path =
    case ( subs, fields ) of
        ( [], _ ) ->
            Ok emptyMatch

        ( sub :: restSubs, field :: restFields ) ->
            Result.map2 mergeResults
                (aliasFieldBind ctx ctor field sub path)
                (aliasCtorMatch ctx ctor restFields restSubs path)

        ( _ :: _, [] ) ->
            Err ("the record-alias constructor `" ++ ctor ++ "` is applied to more patterns than its record has fields")


aliasFieldBind : Context -> String -> String -> Node Pattern.Pattern -> List Step -> Result String MatchResult
aliasFieldBind ctx ctor field sub path =
    case Node.value sub of
        VarPattern name ->
            Ok { matches = [], binds = [ ( name, VField path field, Node.range sub ) ] }

        AllPattern ->
            Ok emptyMatch

        ParenthesizedPattern inner ->
            aliasFieldBind ctx ctor field inner path

        AsPattern inner alias ->
            -- `(v as x)` IS IRREFUTABLE: it is a second BIND of the same field
            -- value, not a test, so it needs no path form the field bind does
            -- not already carry — both names are `VField path field` (the
            -- record's own field read, the same one `.f` lowers to). The inner
            -- pattern still has to be bindable: a refutable one (`Just v as x`)
            -- is refused by the arm below, and then this binder is not emitted
            -- either.
            Result.map
                (\res -> { res | binds = res.binds ++ [ ( nodeString alias, VField path field, Node.range alias ) ] })
                (aliasFieldBind ctx ctor field inner path)

        _ ->
            Err
                ("the record-alias constructor `"
                    ++ ctor
                    ++ "` carries no tag to test, so its pattern can only BIND a field, never nest a pattern in it: spell the field (`"
                    ++ ctor
                    ++ " "
                    ++ field
                    ++ "`) and `case` on `"
                    ++ field
                    ++ "` instead"
                )


{-| Resolve a pattern's constructor name to a record alias's field list, in the
SAME order the CHECKER resolves it (`Type.Infer.resolveScheme` /
`resolveCtorType`), so the two never disagree about which definition a spelling
names. Two shapes:

  - UNQUALIFIED (`W v`): the module's own qualified spelling, the bare name, the
    import-alias rewrite, then the open (imported `(..)`) modules — `resolveName`'s
    order, which `resolveScheme`'s empty-`modName` branch mirrors.
  - QUALIFIED (`AliassadorXaux.W v`, `Ax.W v`, `Sub.Deep.W v`): ONLY the
    module-alias rewrite of the dotted token, then the token itself. That is
    `resolveScheme`'s non-empty-`modName` branch, and the bare name must NOT be
    tried there — it would resolve a definition the checker never looked at.

A name that resolves to nothing here is NOT an alias constructor — it is an
ordinary ADT tag — and keeps the tag test.
-}
aliasCtorFields : Context -> QualifiedNameRef -> Maybe (List String)
aliasCtorFields ctx qref =
    let
        name =
            qref.name

        openTokens =
            List.map (\m -> ByteString.join "." (m ++ [ name ])) ctx.openTypeModules
    in
    if List.isEmpty qref.moduleName then
        firstAliasCtor ctx.imports ctx.aliasCtors
            ((ByteString.join "." ctx.moduleName ++ "." ++ name)
                :: name
                :: LExpr.resolveModuleAlias ctx.moduleAliases name
                :: openTokens
            )

    else
        let
            qualified =
                ByteString.join "." (qref.moduleName ++ [ name ])
        in
        firstAliasCtor ctx.imports ctx.aliasCtors
            [ LExpr.resolveModuleAlias ctx.moduleAliases qualified
            , qualified
            ]


firstAliasCtor : List ( String, String ) -> Dict String (List String) -> List String -> Maybe (List String)
firstAliasCtor imports table tokens =
    case tokens of
        [] ->
            Nothing

        token :: rest ->
            case lookupAliasCtor imports table token of
                Just fields ->
                    Just fields

                Nothing ->
                    firstAliasCtor imports table rest


{-| One candidate token: the alias-table rewrite of it (an import-exposed name
resolves to its defining module's `Mod.Name`), then the token itself.
-}
lookupAliasCtor : List ( String, String ) -> Dict String (List String) -> String -> Maybe (List String)
lookupAliasCtor imports table token =
    case resolveImport token imports of
        Just qname ->
            case Dict.get qname table of
                Just fields ->
                    Just fields

                Nothing ->
                    Dict.get token table

        Nothing ->
            Dict.get token table


recurseIndexed : Context -> List (Node Pattern.Pattern) -> (Int -> List Step) -> Result String MatchResult
recurseIndexed ctx subs pathOf =
    recurseIndexedHelp ctx 0 subs pathOf


recurseIndexedHelp : Context -> Int -> List (Node Pattern.Pattern) -> (Int -> List Step) -> Result String MatchResult
recurseIndexedHelp ctx idx subs pathOf =
    case subs of
        [] ->
            Ok emptyMatch

        sub :: rest ->
            Result.map2 mergeResults
                (goPattern ctx sub (pathOf idx))
                (recurseIndexedHelp ctx (idx + 1) rest pathOf)


mergeResults : MatchResult -> MatchResult -> MatchResult
mergeResults a b =
    { matches = a.matches ++ b.matches
    , binds = a.binds ++ b.binds
    }


-- Allocate one binder per pattern variable, in source order (so binding j sits
-- j slots above the scrutinee temp, which is the index the emitter reads it at).
-- S2/M0b: each binder is issued with `freshBinderAt` — the id -> Range join
-- entry — so its type can be looked up by the source pattern node's range.
bindPatternNames : List ( String, ValuePath, Range ) -> Gen (List ( Binder, ValuePath ))
bindPatternNames pairs =
    case pairs of
        [] ->
            pure []

        ( name, path, r ) :: rest ->
            andThen
                (\binder -> map (\tail -> ( binder, path ) :: tail) (bindPatternNames rest))
                (freshBinderAt r name)


-- ============================ RECORDS / LISTS / TUPLES ============================


recordExpr : Context -> List (Node Expression.RecordSetter) -> Gen Exp
recordExpr ctx setters =
    -- Lower.Expr folds over the setters in REVERSE source order (the assoc list
    -- is built right-to-left), which also fixes which setter's error is
    -- reported first; the IR stores them in SOURCE order and the emitter
    -- reverses again.
    map (\xs -> RecordLit (List.reverse xs)) (gatherSetters ctx (List.reverse setters) [])


gatherSetters : Context -> List (Node Expression.RecordSetter) -> List ( String, Exp ) -> Gen (List ( String, Exp ))
gatherSetters ctx setters acc =
    case setters of
        [] ->
            pure acc

        setter :: rest ->
            andThen (\pair -> gatherSetters ctx rest (acc ++ [ pair ])) (setterPair ctx setter)


setterPair : Context -> Node Expression.RecordSetter -> Gen ( String, Exp )
setterPair ctx (Node _ ( fieldNode, valNode )) =
    map (\value -> ( nodeString fieldNode, value )) (fromExpression ctx valNode)


recordAccess : Context -> Node Expression -> Node String -> Gen Exp
recordAccess ctx rec nameNode =
    map (\target -> RecordGet target (nodeString nameNode)) (fromExpression ctx rec)


recordAccessFunction : Context -> String -> Gen Exp
recordAccessFunction ctx name =
    -- `.x` arrives with a leading dot; record fields are interned BARE.  A
    -- 1-param closure: no leading grab (the first param is bound by APPLY).
    andThen
        (\param -> pure (Lam { params = [ param ], body = RecordGet (Var param.id) (ByteString.dropLeft 1 name) }))
        (freshBinder "rec")


recordUpdate : Context -> Node String -> List (Node Expression.RecordSetter) -> Gen Exp
recordUpdate ctx baseNode updates =
    let
        baseName =
            nodeString baseNode
    in
    case resolveScope ctx baseName of
        Just id ->
            andThen (\pairs -> pure (RecordUpdate { base = Var id, updates = pairs }))
                (gatherSetters ctx updates [])

        Nothing ->
            fail ("record update base must be a local variable: " ++ baseName)


listExpr : Context -> List (Node Expression) -> Gen Exp
listExpr ctx es =
    -- buildList lowers the tail first (error priority: last element first) and
    -- emits right-to-left; the IR keeps SOURCE order.
    map (\xs -> ListLit (List.reverse xs)) (fromArgs ctx (List.reverse es))


tupledExpr : Context -> List (Node Expression) -> Gen Exp
tupledExpr ctx es =
    case es of
        [] ->
            fail "empty tuple"

        [ _ ] ->
            fail "single-element tuple"

        _ ->
            -- tupleCode lowers the tail first, like buildList.
            map (\xs -> Tup (List.reverse xs)) (fromArgs ctx (List.reverse es))



-- ============================ LABELS / PATTERN HELPERS ============================
-- label names never reach the output (Zinc.Emit renders Label_ as nothing);
-- what must match is the POSITION and the uniqueness of each label.


label : Range -> String -> String
label range tag =
    tag ++ "_" ++ ByteString.fromInt range.start.row ++ "_" ++ ByteString.fromInt range.start.column


labelIndex : Range -> String -> Int -> String
labelIndex range tag i =
    label range tag ++ "_" ++ ByteString.fromInt i


isSimpleVarPattern : Node Pattern.Pattern -> Bool
isSimpleVarPattern (Node _ pat) =
    case pat of
        VarPattern _ ->
            True

        ParenthesizedPattern inner ->
            isSimpleVarPattern inner

        _ ->
            False


argNames : List (Node Pattern.Pattern) -> Result String (List String)
argNames nodes =
    case nodes of
        [] ->
            Ok []

        n :: rest ->
            Result.map2 (::) (patternName n) (argNames rest)


patternName : Node Pattern.Pattern -> Result String String
patternName (Node _ pat) =
    patName pat


patName : Pattern.Pattern -> Result String String
patName pat =
    case pat of
        VarPattern name ->
            Ok name

        ParenthesizedPattern (Node _ inner) ->
            patName inner

        _ ->
            Err "M1b supports only variable patterns in function arguments (pattern compiler is M2)"


nodeValue : Node a -> a
nodeValue (Node _ value) =
    value


nodeString : Node String -> String
nodeString (Node _ s) =
    s
