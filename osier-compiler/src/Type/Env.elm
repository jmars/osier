module Type.Env exposing
    ( Scheme
    , Env
    , Alias
    , Instance
    , empty
    , collectFile
    , collectFileTypeKinds
    , merge
    , insert, insertCtor, insertAlias
    , infixImpls
    , lookupValue, lookupCtor, lookupAlias
    , labelTermBinders
    , firstBadBinder
    , firstForeignCtorResult
    , firstBadPolyPosition
    , firstHigherKinded
    , letSignatureTypes
    , firstGiven
    , firstBadGivenPosition
    , givenParameterNodes
    , stripGiven
    , firstAnnotationHole
    , firstUnclosableHole
    , lookupHoles
    , instantiate, instantiateRigid, instantiatePartial, instantiatePartialRenaming, instantiateRigidExcept, instantiateExistential, expandAliases
    , skolemise, instantiatePoly
    , generalize, generalizeAvoiding
    , freeVars, freeVarsOfScheme, freeVarsOfEnv
    , ctorArities
    , monoScheme
    , closedCodeContext
    )

{-| The type environment: qualified schemes, constructor schemes, and type
aliases, collected from parsed `File`s and merged into one table keyed by
qualified `"Mod.name"` (mirroring `Lower.Module.mergedGlobals`).

  - A `Scheme` is a universally-quantified type (`forall a b. body`); the
    quantified variables are the `VarId`s that `instantiate` freshens.
  - `collectFile` gathers a unit's SIGNATURES, ADT constructor argument types,
    and type aliases (unsignatured functions are NOT collected — the Infer
    pass pre-seeds them with a fresh monomorphic var and generalizes them when
    the unit finishes, exactly like Elm).
  - `generalize` quantifies every free type variable (top-level); flex-marked
    `number`/`comparable` variables are KEPT in schemes and re-instantiated
    with the same marker (so `Dict.get : comparable -> Dict comparable v ->
    Maybe v` stays a legal polymorphic scheme).  `appendable` is the zonk
    exception: it is resolved to String/List at each `++` site by the Infer
    pass BEFORE generalization, so no scheme ever carries it.
  - `generalizeAvoiding` is let-generalization: it quantifies the free
    variables of a type that are NOT free in the enclosing environment.

This module is pure Elm (elm/core + elm-syntax + Type.Representation/Unify)
and must stay free of `Lower.*` imports so it can be unit-tested in isolation
via `src/TestMain.elm`.

-}

import Char.Extra
import Dict exposing (Dict)
import Elm.Syntax.Declaration as Declaration exposing (Declaration(..))
import Elm.Syntax.Expression as Expression exposing (Expression)
import Elm.Syntax.Exposing as Exposing exposing (Exposing(..), TopLevelExpose(..))
import Elm.Syntax.File as File
import Elm.Syntax.Import as Import
import Elm.Syntax.Module as SyntaxModule
import Elm.Syntax.Node as Node exposing (Node(..))
import Elm.Syntax.Range exposing (Range)
import Elm.Syntax.Signature as Signature
import Elm.Syntax.Type as SyntaxType
import Elm.Syntax.TypeAlias as TypeAlias
import Elm.Syntax.TypeAnnotation as TA
import Type.Representation as Rep exposing (Flex(..), Kind(..), Label(..), Row, RowTail(..), Type(..), VarId)
import Type.Unify as Uni


{-| A type scheme: a universally-quantified body type. The `quantifiers` are
the free variables of `body` (in first-appearance order); `instantiate`
replaces each with a fresh variable of the same kind and flex marker.

`bound` is the subset of `quantifiers` that must be SKOLEMIZED (rigid) while
checking the signature's own body (`instantiatePartial`); the rest are
instantiated flexibly. It holds (a) the `type <name>+ .` prefix names (locally
abstract types) PLUS (b) every quantified variable that appears as a DIRECT
type argument of a GADT constructor (`Has l t rho` / `Expr a`): such an index
is RIGID whether or not the surface binds it, because unification must never
specialize a GADT index. Ordinary (non-GADT) Elm signatures keep `bound` empty
and make every quantified variable flexible, with `Infer`'s "annotation is too
general" check restoring the soundness the flexibility would otherwise drop.
-}
type alias Scheme =
    { quantifiers : List VarId
    , body : Type
    , bound : List VarId
    }


{-| A type alias, stored as a type-level function (generics + an annotation),
expanded at use by the Infer pass. Row-kind generics are legal here
(`type alias Named r = { name : String | r }`); the kind of each generic is
inferred from its use position at expansion time.

The body is PRE-CONVERTED once at collection time, with each generic bound to a
NEGATIVE-id sentinel variable (`genericVars`, in declaration order). At
expansion, `expandAliases` builds a substitution from sentinel -> argument type
and zonks the body; a row-kind generic applied to a concrete record splices
into its tail via `Rep.zonk`'s row-splice. Negative ids can never collide with
the unification state's (non-negative) fresh ids, so the zonk is exact.

EVERY ALIAS HAS ITS OWN SENTINEL RANGE (`aliasSentinelBase`, stride
`aliasSentinelStride`), and that is a correctness requirement, not tidiness
(A4 U0): each alias's body is converted in its own `Ctx`, so numbering every
alias from -1 gave two aliases the SAME sentinels. An alias of an alias
(`type alias Q a b = P b a`) then substitutes a sentinel FOR ITSELF, and
`Rep.zonk` follows that mapping forever — MEASURED: a compiler HANG on main for
`Q a b = P b a` and for `Hk2 g = Hk g`, and a `RangeError` for
`Outer y = Inner (List y)`.
-}
type alias Alias =
    { name : String
    , generics : List String
    , annotation : TA.TypeAnnotation
    , genericVars : List VarId
    , body : Type
    }


{-| ONE INSTANCE-TABLE ROW (A3 U2): a `given` declaration's dictionary.

`modName` is the DECLARING module's dotted name and `name` the instance's
unqualified name — together the qualified value the dictionary is (`Env.values`
still carries its scheme too: the dictionary is an ordinary top-level value,
which is what makes U3's call-site insertion an ordinary argument and what lets
a program pass it explicitly at U2). `scheme` is the declaration's own
signature, converted: `given showInt : Show Int` stores the scheme whose body
is `TCon "Show" [Int]`, so the CLASS HEAD is the body's outermost `TCon` name
and unification against a use site's `C τ` is the ordinary unifier.
-}
type alias Instance =
    { name : String
    , modName : String
    , scheme : Scheme
    }


{-| The merged type environment. Value (function) schemes and constructor
schemes live in separate tables but are both keyed by qualified `"Mod.name"`;
aliases are keyed the same way. `lookupValue` checks values then constructors.

`instances` is the INSTANCE TABLE (A3 U2), keyed by the class head's qualified
type name (`"Mod.Show"`) — the converted outermost `TCon` of the instance's
signature — with the rows in COLLECTION order. Collection order is not the
resolution order: a use site's candidate list is filtered and ordered by
`Type.Infer` against the Resolve.elm table order (self, then bare-exposed
imports in source order, then the implicit Prelude), because only the unit
being checked knows its imports. Both modules' rows survive a merge (a
`Dict.union` would silently drop one, which is exactly the ambiguity the
resolver must be able to SEE).

`holes` is the ANNOTATION-HOLE side table (M1 U2): for a signature that spells
a `_`, the `(range, annotation-variable)` pair of every hole, in source order —
the annotation-side ids the signature's SCHEME quantifies. It is a SIDE table
and not a `Scheme` field on purpose: `Scheme` is constructed across
Lower/Mid, and the hole list is read by exactly one seat (the checker's close,
which pairs each id with the per-clause FRESH instantiation the body's demands
constrain). `Ctx.holes` in `signatureScheme` is the accumulator this is
collected from.
-}
type alias Env =
    { values : Dict String Scheme
    , ctors : Dict String Scheme
    , aliases : Dict String Alias
    , infixes : Dict String (List String)
    , instances : Dict String (List Instance)
    , holes : Dict String (List ( Range, VarId ))
    }


empty : Env
empty =
    { values = Dict.empty
    , ctors = Dict.empty
    , aliases = Dict.empty
    , infixes = Dict.empty
    , instances = Dict.empty
    , holes = Dict.empty
    }



-- ======================= COLLECTION =======================


{-| Collect one parsed file's signatures, ADT constructors, and type aliases
into an `Env` keyed by qualified name. Unsignatured functions, ports, infix
declarations, and destructuring are ignored (the Infer pass handles them).
-}
collectFile : File.File -> Env
collectFile file =
    let
        self =
            ByteString.join "." (moduleNameOf file)

        typeTable =
            buildTypeTable file.declarations file.imports

        -- ADT generic kinds, computed up front so a signature can kind a bare
        -- row parameter (`Has l t rho`) even when the signature never spells it
        -- at a record-tail position (the HList-encoding index shape).
        typeKinds =
            collectFileTypeKinds self file.declarations

        -- Type constructors whose own declarations carry per-ctor RESULT
        -- annotations (the GADT form `Here : Has l t { l : t | rho }`): a
        -- signature generic used as one of their DIRECT arguments is RIGID
        -- (position-directed), whether or not the surface binds it.
        gadtNames =
            collectGadtNames self file.declarations
    in
    -- The tree's checker requires a record-update base to be a LOCAL variable
    -- (real Elm accepts any expression here; the selfhost sources must stay
    -- inside the stricter rule — the §6 "elm make is not the tree compiling
    -- itself" trap, second instance in this landing).
    let
        base =
            empty
    in
    { base | infixes = infixDeclsOf self file.declarations }
        |> (\seed -> List.foldl (collectDecl self typeTable typeKinds gadtNames) seed file.declarations)


collectDecl : String -> TypeTable -> Dict String (List Kind) -> List String -> Node Declaration -> Env -> Env
collectDecl self typeTable typeKinds gadtNames node env =
    case node of
        Node _ (FunctionDeclaration fn) ->
            case fn.signature of
                Just (Node _ sig) ->
                    let
                        name =
                            nodeString sig.name

                        qualified =
                            self ++ "." ++ name

                        ( scheme, holes ) =
                            signatureScheme self typeTable typeKinds gadtNames sig.bound sig.typeAnnotation
                    in
                    insert qualified scheme env
                        |> (\e ->
                                if List.isEmpty holes then
                                    e

                                else
                                    { e | holes = Dict.insert qualified holes e.holes }
                           )
                        |> (\e ->
                                -- A3 U2: an instance declaration is ALSO the
                                -- ordinary value it names (its dictionary), so
                                -- it stays in `values`; the table row is what
                                -- resolution reads.
                                if fn.isGiven then
                                    insertInstance self name scheme e

                                else
                                    e
                           )

                Nothing ->
                    env

        Node _ (CustomTypeDeclaration typeDecl) ->
            collectCtors self typeTable typeKinds typeDecl env

        Node _ (AliasDeclaration aliasDecl) ->
            let
                qname =
                    self ++ "." ++ nodeString aliasDecl.name

                alias =
                    buildAlias self qname typeTable typeKinds (Dict.size env.aliases) aliasDecl
            in
            insertAlias qname alias env
                |> (\e ->
                        case recordAliasCtorScheme alias of
                            Just scheme ->
                                insertCtor qname scheme e

                            Nothing ->
                                e
                   )

        _ ->
            env


collectCtors : String -> TypeTable -> Dict String (List Kind) -> SyntaxType.Type -> Env -> Env
collectCtors self typeTable typeKinds typeDecl env =
    let
        typeName =
            nodeString typeDecl.name

        generics =
            List.map nodeString typeDecl.generics
    in
    List.foldl
        (\ctorNode e ->
            let
                vc =
                    Node.value ctorNode

                qname =
                    self ++ "." ++ nodeString vc.name
            in
            insertCtor qname
                (ctorScheme self typeTable typeKinds typeName generics vc.arguments vc.result)
                e
        )
        env
        typeDecl.constructors


{-| `type alias DeadEnd context problem = { row : Int, ... }` introduces a
CONSTRUCTOR: `DeadEnd : Int -> Int -> problem -> ... -> DeadEnd context problem`,
one argument per field in SOURCE order.  elm/parser writes exactly that
(`AddRight Empty (DeadEnd s.row s.col x s.context)`), so a package that uses the
record-alias constructor cannot compile without it.

The body is already a converted `TRecord` whose generic references are the
alias's own sentinel vars, so the scheme is the field types folded into a
function ending at `TCon <alias> <generics>` — `generalize` then quantifies the
generics, which is the same shape `ctorScheme` builds for an ADT constructor.

A variable PRIVATE to one FUNCTION-typed field is quantified at that field by
the same rule `ctorScheme` applies to a RECORD argument (`quantifyField`): the
alias's fields ARE this constructor's arguments, so the argument list handed to
the rule is the body itself, and the field's `outside` is its sibling fields
plus the result type. A DECLARED generic appears in `TCon <alias> <generics>`,
so it is shared with the result and is never quantified here — the parameter
reading of `type alias P a = { f : a -> a }` is untouched.

Open rows are NOT constructible (a `{ a | ... }` alias has no fixed field list):
nothing is inserted, which is the honest refusal — the name simply does not
resolve as a value, exactly as before.
-}
recordAliasCtorScheme : Alias -> Maybe Scheme
recordAliasCtorScheme alias =
    case alias.body of
        TRecord row ->
            if row.tail == REmpty then
                let
                    resultType =
                        TCon alias.name (List.map TVar alias.genericVars)

                    fields =
                        List.indexedMap
                            (\i field -> quantifyField resultType [ alias.body ] 0 i field)
                            row.fields
                in
                Just (generalize (List.foldr TFun resultType (List.map Tuple.second fields)))

            else
                Nothing

        _ ->
            Nothing


{-| Build an `Alias` from its declaration: pre-convert the body annotation with
each generic bound to a NEGATIVE-id sentinel var (kind inferred from use
position — a generic used as a row tail becomes `KRow`). `genericVars` mirrors
`generics` order so `expandAliases` can substitute positionally.

`index` is the alias's position among its module's aliases (`Dict.size
env.aliases` at the call site): it selects the alias's OWN sentinel range, so
two aliases never share a sentinel (see the `Alias` doc).
-}
buildAlias : String -> String -> TypeTable -> Dict String (List Kind) -> Int -> TypeAlias.TypeAlias -> Alias
buildAlias self qname typeTable typeKinds index aliasDecl =
    let
        generics =
            List.map nodeString aliasDecl.generics

        ( body, varMap ) =
            convertAliasBody self typeTable typeKinds index (Node.value aliasDecl.typeAnnotation)
    in
    { name = qname
    , generics = generics
    , annotation = Node.value aliasDecl.typeAnnotation
    , genericVars = List.filterMap (\g -> Dict.get g varMap) generics
    , body = body
    }


-- How many sentinel ids one alias may consume, and where its range starts. The
-- ranges are disjoint by construction and each sits strictly below -1 and
-- strictly above `binderVarBase`; `aliasSentinelLimit` is the number of aliases
-- those two bounds admit (see `firstBadBinder`, which refuses by name beyond
-- it — fail-closed, never a wrap into another range).
aliasSentinelStride : Int
aliasSentinelStride =
    1000


aliasSentinelBase : Int -> Int
aliasSentinelBase index =
    -(aliasSentinelStride * (index + 1)) - 1


-- Convert an alias-body annotation with sentinel (negative-id) generic vars,
-- returning the body type and the generic-name -> sentinel-var map. The
-- counter starts at the alias's own base and walks DOWN, so the ids an alias
-- can allocate are `aliasSentinelBase index` … `aliasSentinelBase index -
-- (aliasSentinelStride - 1)`; the stride must exceed the alias's generic count
-- (`firstBadBinder` refuses the other direction by name).
convertAliasBody : String -> TypeTable -> Dict String (List Kind) -> Int -> TA.TypeAnnotation -> ( Type, Dict String VarId )
convertAliasBody self typeTable typeKinds index ann =
    let
        ( body, ctx1 ) =
            convert { self = self, typeTable = typeTable, typeKinds = typeKinds, vars = Dict.empty, next = aliasSentinelBase index, step = -1, labelBinders = [], binders = 0, holes = [] } ann
    in
    ( body, ctx1.vars )


-- A constructor scheme: `Just : a -> Maybe a` (result type qualified by the
-- defining module; argument types may additionally introduce FRESH type
-- variables, e.g. `TaskAndThen : (a -> Task x b) -> Task x a -> Task x b` —
-- those are quantified too, so `generalize` on the whole ctor type is exact).
--
-- `maybeResult` is the ctor's optional per-ctor RESULT annotation (the GADT
-- form `Here : Has l t { l : t | rho }`), parsed after the argument list. When
-- present it is converted with the SAME ctx as the args, so it may reference
-- the ADT's generics AND introduce fresh existential variables (quantified
-- by `generalize`, exactly like fresh arg variables). When absent the scheme
-- falls back to the default `TCon typeName generics` result.
ctorScheme : String -> TypeTable -> Dict String (List Kind) -> String -> List String -> List (Node TA.TypeAnnotation) -> Maybe (Node TA.TypeAnnotation) -> Scheme
ctorScheme self typeTable typeKinds typeName generics argAnnos maybeResult =
    let
        -- Same row-tail prescan as `signatureScheme`: a generic used at a
        -- record-tail position anywhere in the ctor's annotations is KRow,
        -- whatever the first-use order says.
        rowTailNames =
            List.foldl (\a acc -> collectRowTailNames (Node.value a) acc)
                (case maybeResult of
                    Just (Node _ resultAnn) ->
                        collectRowTailNames resultAnn []

                    Nothing ->
                        []
                )
                argAnnos

        -- The label-position prescan (§5.2's constructor rule): a generic the
        -- ADT declares `KLabel` — collectFileTypeKinds derives that from a
        -- ctor RESULT annotation where the name is a field AND occurs
        -- elsewhere in it as a bare type-variable argument (`Here : Has l t
        -- { l : t | rho }` -> the field `l` IS the index `l`). Pre-bound
        -- `KLabel` for the same reason the row tails are pre-bound `KRow`:
        -- first-use order must not kind `l` `KType` before the record is
        -- reached. Reading the ADT-level answer (not just this ctor's own
        -- annotation) is what keeps `There`'s `Has l t rho` at the same kind
        -- as `Here`'s.
        paramKinds =
            Maybe.withDefault [] (Dict.get (self ++ "." ++ typeName) typeKinds)

        -- THE ADT'S DECLARATION IS THE AUTHORITY on its generics' kinds
        -- (docs/research/label-variables.md §13.1.4): a generic that is a row
        -- tail in ONE ctor is `KRow` in ALL of them, but the per-ctor prescan
        -- below cannot see a sibling's annotation — `Let`'s `env` was `KRow`
        -- while `Lit`'s fell through to `makeGeneric`'s `KType`, so `Let … (Lit
        -- …)` met a row variable with a value type variable. Pre-bind EVERY
        -- generic at the table's kind BEFORE the two prescan folds, but ONLY
        -- when the table has THIS type's entry of the right length: with no
        -- entry (an imported ADT, an empty table) pre-bind NOTHING and let the
        -- prescans rule as before, because `typeVar` answers the already-bound
        -- var — a blind `KType` fallback would kind every generic before the
        -- row-tail prescan could speak.
        adtKinds =
            if List.length paramKinds == List.length generics then
                List.map2 Tuple.pair generics paramKinds

            else
                []

        labelNames =
            let
                -- (a) the ADT's own generics that collectFileTypeKinds made
                -- `KLabel` (computed over EVERY ctor's annotations): a ctor may
                -- not disagree with its siblings about a generic's kind.
                fromGenerics =
                    List.filterMap
                        (\( g, k ) ->
                            if k == KLabel then
                                Just g

                            else
                                Nothing
                        )
                        (List.map2 Tuple.pair
                            generics
                            (paramKinds ++ List.repeat (max 0 (List.length generics - List.length paramKinds)) KType)
                        )

                -- (b) an EXISTENTIAL label index (`Var : String -> Has l a rho
                -- -> Expr rho a` — `l` is no generic of Expr): the same
                -- ADT-parameter test `signatureScheme` runs, so the ctor and
                -- the signature kind `l` the same way.
                fromArgs =
                    List.foldl (\a acc -> collectLabelArgNames typeTable self typeKinds (Node.value a) acc)
                        (case maybeResult of
                            Just (Node _ resultAnn) ->
                                collectLabelArgNames typeTable self typeKinds resultAnn []

                            Nothing ->
                                []
                        )
                        argAnnos
            in
            List.foldl (\n acc -> if List.member n acc then acc else acc ++ [ n ])
                fromGenerics
                fromArgs

        ctx0 =
            List.foldl (\n c -> Tuple.second (typeVar KRow n c))
                (List.foldl (\n c -> Tuple.second (typeVar KLabel n c))
                    (List.foldl preBindGeneric
                        { self = self, typeTable = typeTable, typeKinds = typeKinds, vars = Dict.empty, next = 0, step = 1, labelBinders = [], binders = 0, holes = [] }
                        adtKinds
                    )
                    labelNames
                )
                rowTailNames

        ( argTypes, ctx1 ) =
            convertList ctx0 argAnnos

        resultType =
            case maybeResult of
                Just (Node _ resultAnn) ->
                    convert { ctx1 | labelBinders = labelNames } resultAnn
                        |> Tuple.first

                Nothing ->
                    -- Default result `TCon name generics`: every ADT
                    -- generic at its (type-level) position. Generics
                    -- the annotations never mention still need a var.
                    let
                        ( genVars, ctx2 ) =
                            List.foldl makeGeneric ( [], ctx1 ) generics
                    in
                    TCon (self ++ "." ++ typeName) (List.map TVar genVars)
    in
    generalize (List.foldr TFun resultType (quantifyPayloadFields resultType argTypes))


{-| THE EXISTENTIAL PAYLOAD SEAT: where a constructor-argument variable is
QUANTIFIED, for a record payload.

A variable free in a constructor's arguments but NOT in its result is an
EXISTENTIAL of that constructor: a `case` binds it as a branch-scoped skolem
(`Env.instantiateExistential`), which is right when the payload carries the
variable as a VALUE (`Some : Witness a -> a -> Any`) — the constructor's caller
chose it and only that one choice is visible.

A RECORD argument is different. `type Functor f = Functor { fmap : (a -> b) ->
f a -> f b }` means the CALLER supplies `fmap`, and a `case` projects it. Checked
with `a`/`b` quantified at the CONSTRUCTOR (rank-1), the projection inside the
branch meets the branch's rigid `a`/`b` and any use at a concrete type refuses
(`type variable a is rigid (from the signature) and cannot be unified with Int`)
— while the same field written with an explicit `(type a b. …)` binder, which
quantifies AT THE FIELD, projects fine: each `r.fmap` re-instantiates the
binder with fresh flexible variables (the A2b field position).

So a variable that is PRIVATE to one FUNCTION-typed field of a record argument
is quantified at that field here, which makes the implicit spelling mean exactly
what the explicit `type` binder means. Two consequences, both wanted:

  - the branch binds the payload as a record whose field is a POLYTYPE, so a
    projection inside the `case` instantiates per use instead of meeting a
    skolem;
  - CONSTRUCTION is now checked against that polytype, i.e. the supplied field
    must be PARAMETRIC in the variable. Without that the projection would be
    unsound: the plain rank-1 reading accepted a field restricted to one
    instantiation and a top-level generic-`f` `case` then used it at another
    (measured: `Functor { fmap = restricted }` at `Int -> Int`, projected at
    `String -> Int`).

The rule is deliberately narrow — the variable must occur in exactly ONE field
of the record (`outside` below is the rest of the constructor's type — the
sibling fields, the other arguments and the result — and a variable it also
mentions is NOT quantified, so sharing keeps today's existential reading), and
that field must be a FUNCTION. A non-function field would quantify to a polytype no
value can inhabit, and a variable shared with the result is the ADT's own
generic, which was never quantified here anyway.
-}
quantifyPayloadFields : Type -> List Type -> List Type
quantifyPayloadFields resultType argTypes =
    List.indexedMap (quantifyArg resultType argTypes) argTypes


quantifyArg : Type -> List Type -> Int -> Type -> Type
quantifyArg resultType argTypes index arg =
    case arg of
        TRecord row ->
            TRecord { row | fields = List.indexedMap (quantifyField resultType argTypes index) row.fields }

        _ ->
            arg


quantifyField : Type -> List Type -> Int -> Int -> ( Label, Type ) -> ( Label, Type )
quantifyField resultType argTypes argIndex fieldIndex ( label, fieldType ) =
    case fieldType of
        TFun _ _ ->
            let
                -- Everything the constructor mentions OUTSIDE this one field:
                -- the other arguments, the sibling fields of this record, and
                -- the result type. A variable occurring here is shared, and a
                -- shared variable must keep the existential reading.
                outside =
                    freeVars
                        (List.foldr TFun resultType
                            (List.indexedMap
                                (\i a ->
                                    if i == argIndex then
                                        removeField fieldIndex a

                                    else
                                        a
                                )
                                argTypes
                            )
                        )

                private =
                    List.filter (\v -> not (memberById v.id outside)) (freeVars fieldType)
            in
            if List.isEmpty private then
                ( label, fieldType )

            else
                ( label, TForall private fieldType )

        _ ->
            ( label, fieldType )


removeField : Int -> Type -> Type
removeField fieldIndex arg =
    case arg of
        TRecord row ->
            TRecord { fields = dropIndex fieldIndex row.fields, tail = row.tail }

        _ ->
            arg


dropIndex : Int -> List a -> List a
dropIndex i xs =
    case xs of
        [] ->
            []

        x :: rest ->
            if i <= 0 then
                rest

            else
                x :: dropIndex (i - 1) rest


makeGeneric : String -> ( List VarId, Ctx ) -> ( List VarId, Ctx )
makeGeneric name ( acc, ctx ) =
    let
        ( v, ctx2 ) =
            typeVar KType name ctx
    in
    ( acc ++ [ v ], ctx2 )


-- Pre-bind one ADT generic at the kind its own declaration gives it (§13.1.4).
-- `typeVar` is first-use-wins, so this fold runs before the ctor's own
-- prescans as the authority they approximate; the prescans then still bind the
-- names the ADT's generic list does not cover (existential tails and labels).
preBindGeneric : ( String, Kind ) -> Ctx -> Ctx
preBindGeneric ( name, kind ) ctx =
    Tuple.second (typeVar kind name ctx)


-- A signature scheme: every `GenericType` leaf is quantified (with `number`/
-- `comparable`/`appendable` leaves given their flex marker); the row-kind of a
-- generic used as a row tail is inferred from its use position. `bound` (the
-- `type <name>+ .` prefix names) marks the subset that is SKOLEMIZED when the
-- signature's own body is checked; the rest stay flexible at the body.
--
-- POSITION-DIRECTED RIGIDITY: a generic used as a DIRECT argument of a GADT
-- type constructor (`gadtNames`) is added to `bound` even when the surface
-- binds nothing — a GADT index must never be specialized by unification, so it
-- is rigid exactly like a locally abstract type. Variables of PLAIN
-- constructors (`List a`, `Maybe a`) stay flexible.
signatureScheme : String -> TypeTable -> Dict String (List Kind) -> List String -> List (Node String) -> Node TA.TypeAnnotation -> ( Scheme, List ( Range, VarId ) )
signatureScheme self typeTable typeKinds gadtNames bound annNode =
    let
        ann =
            Node.value annNode

        -- Kinds are inferred from FIRST USE, but a generic mentioned at BOTH
        -- a type position (`Has l t rho`) and a record-tail position
        -- (`{ rho | m : t }`) is a ROW variable: the tail use is
        -- authoritative. Pre-bind every row-tail name so the first-use order
        -- inside the annotation cannot mis-kind it. A generic used as a BARE
        -- argument to a row-parameter ADT (`Has l t rho` / `HList rho`) is
        -- likewise a row variable even though the signature never spells it at
        -- a record-tail position — that spelling is exactly the HList encoding
        -- of a record index.
        rowNames =
            collectRowNames typeTable self typeKinds ann []

        -- The label prescan: a bare argument at a `KLabel` parameter of a
        -- known ADT (`Has l t rho` -> `l`), so a signature's spelling of a GADT
        -- index agrees with the constructor's scheme for it. Pre-bound
        -- `KLabel` before `convert` runs, exactly like `rowNames`.
        --
        -- A signature's FIELD name is deliberately NOT a label binder: the
        -- prefix's field-position half would turn `{ rho | l : t }` into a
        -- skolem label that no body can select or update by name (no label
        -- term exists without A3), which breaks the existing
        -- rowgadt_select/escape/setx/fsm fixtures — MEASURED. See the result
        -- node's DIVERGENCE observation.
        labelNames =
            collectLabelArgNames typeTable self typeKinds ann []

        -- A5 U2's two constructor-variable prescans, both pre-bound for the
        -- same reason the row/label ones are (kind is IMMUTABLE on a `VarId`,
        -- and `typeVar` is first-use-wins):
        --
        --   (1) a generic APPLIED AS A HEAD to `n` arguments has kind
        --       `Type -> … -> Type` (`collectHeadArities`);
        --   (2) a BARE generic at a `KArrow` PARAMETER position of a known ADT
        --       (`Functor f`) has that parameter's kind
        --       (`collectKarrowArgNames`).
        --
        -- Where both speak for one name the door refuses a disagreement
        -- (`f has kind Type -> Type but is applied to 2 arguments`), so the
        -- fold order here can never pick between two answers for an accepted
        -- program.
        headArities =
            collectHeadArities ann []

        karrowNames =
            collectKarrowArgNames typeTable self typeKinds ann []

        ctx0 =
            List.foldl (\( n, arity ) c -> Tuple.second (typeVar (arrowKindOf arity) n c))
                (List.foldl (\( n, kind ) c -> Tuple.second (typeVar kind n c))
                    (List.foldl (\n c -> Tuple.second (typeVar KRow n c))
                        (List.foldl (\n c -> Tuple.second (typeVar KLabel n c))
                            { self = self, typeTable = typeTable, typeKinds = typeKinds, vars = Dict.empty, next = 0, step = 1, labelBinders = [], binders = 0, holes = [] }
                            labelNames
                        )
                        rowNames
                    )
                    karrowNames
                )
                headArities

        -- The FIELD-position half (§5.2's signature case), keyed to the label
        -- TERM: `type l. Label l -> { l : t | rho }` makes the record's head
        -- field the SAME label `l` the argument carries. A7a dropped this half
        -- because without a term a prefixed field is a skolem nothing can
        -- select or update; with `Label l` in the annotation the name has a
        -- term, so the binder is usable. BOTH halves are required
        -- (`labelTermBinders`): the prefix binds the name, the term names it.
        -- An annotation that names no `Label` — or whose `Label l` shares a
        -- name with a plain field without binding it — keeps every field
        -- LITERAL.
        labelTermNames =
            if labelBuiltinIn typeTable then
                labelTermBinders bound ann

            else
                []

        ( t, finalCtx ) =
            convert { ctx0 | labelBinders = labelTermNames } ann

        -- The bound names map to their converted VarIds (a bound name MUST
        -- appear in the annotation as a generic; the filterMap silently drops
        -- a bound name with no annotation occurrence — a malformed prefix).
        boundIds =
            List.filterMap (\nameNode -> Dict.get (nodeString nameNode) finalCtx.vars) bound

        -- Position-directed rigidity: every quantified variable that is a
        -- DIRECT argument of a GADT constructor is rigid too (unioned with the
        -- prefix set, in first-appearance order).
        rigidIds =
            List.foldl
                (\v acc ->
                    if List.any (\u -> u.id == v.id) acc then
                        acc

                    else
                        acc ++ [ v ]
                )
                boundIds
                (gadtIndexVars gadtNames t)
    in
    ( { quantifiers = freeVars t, body = t, bound = rigidIds }
    , -- THE ANNOTATION HOLES (M1 U2), paired with their own `_` NODES: `convert`
      -- conses each hole's variable onto `Ctx.holes` in allocation order, and
      -- allocation order IS the annotation's structural left-to-right order
      -- (`convert` walks left-before-right everywhere: the arrow's domain then
      -- result, list/field order, a record's fields in source order), which is
      -- the same order `holeRangesIn` walks. So the two lists correspond
      -- element-for-element and `List.map2` is exact, not a guess.
      List.map2 Tuple.pair (holeRangesIn annNode) (List.reverse finalCtx.holes)
    )


{-| Every `_` node's RANGE under one annotation, pre-order — the same order
`convert` allocates the hole variables in (see `signatureScheme`'s `map2`).
-}
holeRangesIn : Node TA.TypeAnnotation -> List Range
holeRangesIn node =
    case Node.value node of
        TA.HoleType ->
            [ Node.range node ]

        TA.Typed _ args ->
            List.concatMap holeRangesIn args

        TA.Tupled ts ->
            List.concatMap holeRangesIn ts

        TA.Record fields ->
            List.concatMap (\( _, t ) -> holeRangesIn t) (List.map Node.value fields)

        TA.GenericRecord _ (Node _ recordDef) ->
            List.concatMap (\( _, t ) -> holeRangesIn t) (List.map Node.value recordDef)

        TA.FunctionTypeAnnotation left right ->
            holeRangesIn left ++ holeRangesIn right

        TA.Bound _ inner ->
            holeRangesIn inner

        TA.Given inner ->
            holeRangesIn inner

        TA.GenericType _ ->
            []

        TA.Unit ->
            []


{-| The quantified variables of a signature type that sit at a DIRECT argument
position of a GADT type constructor (`gadtNames`): `Has l t rho` contributes
`l t rho`, `Expr a` contributes `a`. Nested occurrences count only where the
GADT constructor itself is applied to a variable (`List (Has l t rho)` still
contributes `l t rho`); a variable under a PLAIN constructor (`List a`) does
not. Only the converted `Type` is walked — the result is a list of VarIds.
-}
gadtIndexVars : List String -> Type -> List VarId
gadtIndexVars gadtNames t =
    case t of
        TVar _ ->
            []

        TCon name args ->
            let
                direct =
                    if List.member name gadtNames then
                        List.filterMap isTVarId args

                    else
                        []
            in
            direct ++ List.concatMap (gadtIndexVars gadtNames) args

        TApp head args ->
            -- An application's arguments are not DIRECT GADT indices; the head
            -- is a variable, which `isTVarId` never counts at that position.
            gadtIndexVars gadtNames head ++ List.concatMap (gadtIndexVars gadtNames) args

        TFun a b ->
            gadtIndexVars gadtNames a ++ gadtIndexVars gadtNames b

        TTuple ts ->
            List.concatMap (gadtIndexVars gadtNames) ts

        TRecord row ->
            List.concatMap (\( _, ft ) -> gadtIndexVars gadtNames ft) row.fields

        TLabel _ ->
            []

        TForall qs body ->
            -- A binder's own variables are NOT quantified at the scheme level:
            -- an occurrence of one at a GADT index position belongs to the
            -- binder, so it must not be added to `bound`.
            List.filter (\v -> not (memberById v.id qs)) (gadtIndexVars gadtNames body)


isTVarId : Type -> Maybe VarId
isTVarId t =
    case t of
        TVar v ->
            Just v

        _ ->
            Nothing


{-| Every generic name that must be bound `KRow` in a signature: the record-tail
names (the existing prescan) PLUS bare generic names used as an argument to a
known ADT whose parameter at that position is a row. The second clause is the
HList-encoding index shape (`Has l t rho` / `HList rho`): `rho` is the ADT's
row parameter, but the signature spells it bare, with no record-tail position
to reveal its kind.
-}
collectRowNames : TypeTable -> String -> Dict String (List Kind) -> TA.TypeAnnotation -> List String -> List String
collectRowNames typeTable self typeKinds ann acc =
    case ann of
        TA.GenericType _ ->
            acc

        TA.Typed (Node _ ( modName, name )) args ->
            let
                qname =
                    qualifyTypeName typeTable self modName name

                kinds =
                    Maybe.withDefault [] (Dict.get qname typeKinds)

                argAnnos =
                    List.map Node.value args

                paramKinds =
                    kinds ++ List.repeat (max 0 (List.length argAnnos - List.length kinds)) KType

                rowArgNames =
                    List.filterMap
                        (\( a, k ) ->
                            case ( a, k ) of
                                ( TA.GenericType gname, KRow ) ->
                                    Just gname

                                _ ->
                                    Nothing
                        )
                        (List.map2 Tuple.pair argAnnos paramKinds)

                acc2 =
                    List.foldl (\n a2 -> if List.member n a2 then a2 else a2 ++ [ n ]) acc rowArgNames
            in
            List.foldl (\a acc3 -> collectRowNames typeTable self typeKinds (Node.value a) acc3) acc2 args

        TA.Unit ->
            acc

        TA.Tupled ts ->
            List.foldl (\a acc2 -> collectRowNames typeTable self typeKinds (Node.value a) acc2) acc ts

        TA.Record fields ->
            List.foldl (\f acc2 -> collectRowNames typeTable self typeKinds (Node.value (Tuple.second (Node.value f))) acc2) acc fields

        TA.GenericRecord (Node _ tailName) (Node _ recordDef) ->
            List.foldl (\f acc2 -> collectRowNames typeTable self typeKinds (Node.value (Tuple.second (Node.value f))) acc2)
                (if List.member tailName acc then acc else acc ++ [ tailName ])
                recordDef

        TA.FunctionTypeAnnotation left right ->
            collectRowNames typeTable self typeKinds (Node.value left) acc
                |> collectRowNames typeTable self typeKinds (Node.value right)

        -- An annotation hole (`_`, M1 U1) contributes no NAME to any prescan:
        -- it is a fresh variable, not a generic the surface spelled.
        TA.HoleType ->
            acc

        -- The nested `type <names>+ .` binder (rank-2 U1): the walk descends
        -- into the annotation the binder wraps, so a name the prefix binds is
        -- still found where it is used. Whether a binder makes those names
        -- BOUND (rank-2 U2) is the converter's business, not this prescan's.
        TA.Bound _ inner ->
            collectRowNames typeTable self typeKinds (Node.value inner) acc

        TA.Given inner ->
            collectRowNames typeTable self typeKinds (Node.value inner) acc


{-| `infix left 5 (|=) = keeper` -> `"|=" -> ["ThisModule.keeper"]`.  One entry
per declaration, in file order.  This is the table the VALUE-position operator
rule reads (`Type.Infer`) and the lowerer's `FromAst.operatorValue` mirrors; the
per-unit alias row (`Lower.Resolve.infixAliases`) is what governs an infix
APPLICATION.
-}
infixDeclsOf : String -> List (Node Declaration) -> Dict String (List String)
infixDeclsOf self decls =
    List.foldl (infixDeclStep self) Dict.empty decls


infixDeclStep : String -> Node Declaration -> Dict String (List String) -> Dict String (List String)
infixDeclStep self (Node _ decl) acc =
    case decl of
        InfixDeclaration infixDecl ->
            let
                impl =
                    self ++ "." ++ Node.value infixDecl.function
            in
            Dict.update (Node.value infixDecl.operator)
                (\old -> Just (Maybe.withDefault [] old ++ [ impl ]))
                acc

        _ ->
            acc


{-| The generic NAMES of every type declared in the file, keyed by qualified
type name — `collectFileTypeKinds`' companion: the same declarations in the
same order, so each list pairs with the other's kinds (`List.map2`). A5 U2's
door reads it for the name a kind message quotes ("`Wrapped`'s parameter `f`").
-}
collectFileTypeGenerics : String -> List (Node Declaration) -> Dict String (List String)
collectFileTypeGenerics self decls =
    List.foldl (collectTypeGenerics self) Dict.empty decls


collectTypeGenerics : String -> Node Declaration -> Dict String (List String) -> Dict String (List String)
collectTypeGenerics self (Node _ decl) acc =
    case decl of
        CustomTypeDeclaration typeDecl ->
            Dict.insert (self ++ "." ++ nodeString typeDecl.name) (List.map nodeString typeDecl.generics) acc

        AliasDeclaration aliasDecl ->
            Dict.insert (self ++ "." ++ nodeString aliasDecl.name) (List.map nodeString aliasDecl.generics) acc

        _ ->
            acc


{-| The generic kinds of every ADT declared in the file, keyed by qualified
type name. An ADT generic is `KRow` iff its name appears at a record-tail
position in ANY of the type's constructor annotations (the same test
`ctorScheme` uses to kind the ADT's own generics), `KLabel` iff it is a label
index, `KArrow^n` iff it is applied as a type constructor to `n` arguments
(A5 U2's clause (4): the DECLARATION is the authority on its generics' kinds,
`docs/research/label-variables.md` §13.1.4) and `KType` otherwise.
-}
collectFileTypeKinds : String -> List (Node Declaration) -> Dict String (List Kind)
collectFileTypeKinds self decls =
    List.foldl (collectTypeKind self) Dict.empty decls


collectTypeKind : String -> Node Declaration -> Dict String (List Kind) -> Dict String (List Kind)
collectTypeKind self (Node _ decl) acc =
    case decl of
        CustomTypeDeclaration typeDecl ->
            let
                qname =
                    self ++ "." ++ nodeString typeDecl.name

                generics =
                    List.map nodeString typeDecl.generics

                rowNames =
                    List.foldl
                        (\ctorNode names ->
                            let
                                vc =
                                    Node.value ctorNode

                                names2 =
                                    List.foldl (\a ns -> collectRowTailNames (Node.value a) ns) names vc.arguments
                            in
                            case vc.result of
                                Just (Node _ resultAnn) ->
                                    collectRowTailNames resultAnn names2

                                Nothing ->
                                    names2
                        )
                        []
                        typeDecl.constructors

                labelNames =
                    List.foldl
                        (\ctorNode names ->
                            case (Node.value ctorNode).result of
                                Just (Node _ resultAnn) ->
                                    collectLabelNames
                                        (\n -> List.member n (collectBareArgNames resultAnn []))
                                        resultAnn
                                        names

                                Nothing ->
                                    names
                        )
                        []
                        typeDecl.constructors

                -- A5 U2 clause (4): the ADT's own generics applied as type
                -- CONSTRUCTORS anywhere in ANY of its constructor annotations
                -- (`type Wrapped f = W (f Int)`). The declaration is the
                -- authority, over EVERY ctor, for the same reason the row/label
                -- clauses are: a per-ctor prescan cannot see a sibling.
                headArities =
                    List.foldl
                        (\ctorNode arities ->
                            let
                                valueConstructor =
                                    Node.value ctorNode

                                arities2 =
                                    List.foldl (\a pair -> collectHeadArities (Node.value a) pair) arities valueConstructor.arguments
                            in
                            case valueConstructor.result of
                                Just (Node _ resultAnn) ->
                                    collectHeadArities resultAnn arities2

                                Nothing ->
                                    arities2
                        )
                        []
                        typeDecl.constructors

                kinds =
                    List.map
                        (\g ->
                            if List.member g rowNames then
                                KRow

                            else if List.member g labelNames then
                                KLabel

                            else
                                case headArityOf g headArities of
                                    Just n ->
                                        arrowKindOf n

                                    Nothing ->
                                        KType
                        )
                        generics
            in
            Dict.insert qname kinds acc

        AliasDeclaration aliasDecl ->
            -- A type ALIAS's generics are kinded like an ADT's: `KRow` iff the
            -- name appears at a record-tail position in the alias body, and
            -- `KArrow^n` iff the body applies it as a type constructor
            -- (`type alias Hk g = g Int` — A5 U2, so a caller's bare argument
            -- at that parameter position is kinded a constructor variable too).
            -- The row clause is what makes a signature's `State rho` convert
            -- `rho` as `KRow` (`collectRowNames`), so the expansion's tail stays
            -- CONNECTED to the argument instead of being freshened away (see
            -- `expandAliases`/`freshenSentinels`).
            let
                qname =
                    self ++ "." ++ nodeString aliasDecl.name

                rowNames =
                    collectRowTailNames (Node.value aliasDecl.typeAnnotation) []

                headArities =
                    collectHeadArities (Node.value aliasDecl.typeAnnotation) []

                kinds =
                    List.map
                        (\g ->
                            if List.member g rowNames then
                                KRow

                            else
                                case headArityOf g headArities of
                                    Just n ->
                                        arrowKindOf n

                                    Nothing ->
                                        KType
                        )
                        (List.map nodeString aliasDecl.generics)
            in
            Dict.insert qname kinds acc

        _ ->
            acc


{-| The qualified names of the file's own GADT type constructors: an ADT with
at least one constructor carrying a per-ctor RESULT annotation (the
`Here : Has l t { l : t | rho }` form). These are exactly the constructors
whose type indices a signature must treat as RIGID (`signatureScheme`).
-}
collectGadtNames : String -> List (Node Declaration) -> List String
collectGadtNames self decls =
    List.concatMap (gadtNameOf self) decls


gadtNameOf : String -> Node Declaration -> List String
gadtNameOf self (Node _ decl) =
    case decl of
        CustomTypeDeclaration typeDecl ->
            if List.any (\ctorNode -> isGadtCtor (Node.value ctorNode)) typeDecl.constructors then
                [ self ++ "." ++ nodeString typeDecl.name ]

            else
                []

        _ ->
            []


isGadtCtor : SyntaxType.ValueConstructor -> Bool
isGadtCtor vc =
    case vc.result of
        Just _ ->
            True

        Nothing ->
            False


collectRowTailNames : TA.TypeAnnotation -> List String -> List String
collectRowTailNames ann acc =
    case ann of
        TA.GenericType _ ->
            acc

        TA.Typed _ args ->
            List.foldl (\a acc2 -> collectRowTailNames (Node.value a) acc2) acc args

        TA.Unit ->
            acc

        TA.Tupled ts ->
            List.foldl (\a acc2 -> collectRowTailNames (Node.value a) acc2) acc ts

        TA.Record fields ->
            List.foldl (\f acc2 -> collectRowTailNames (Node.value (Tuple.second (Node.value f))) acc2) acc fields

        TA.GenericRecord (Node _ tailName) (Node _ recordDef) ->
            List.foldl (\f acc2 -> collectRowTailNames (Node.value (Tuple.second (Node.value f))) acc2)
                (if List.member tailName acc then acc else acc ++ [ tailName ])
                recordDef

        TA.FunctionTypeAnnotation left right ->
            collectRowTailNames (Node.value left) acc
                |> collectRowTailNames (Node.value right)

        TA.HoleType ->
            acc

        TA.Bound _ inner ->
            collectRowTailNames (Node.value inner) acc

        TA.Given inner ->
            collectRowTailNames (Node.value inner) acc


{-| Every field NAME that the predicate accepts as a label binder, over a
type annotation: the label-position twin of `collectRowTailNames`. `accept` is
the surface rule — a signature's `type <name>+ .` prefix, or (for a GADT
constructor's result annotation) "occurs elsewhere in this annotation as a
bare type-variable argument".
-}
collectLabelNames : (String -> Bool) -> TA.TypeAnnotation -> List String -> List String
collectLabelNames accept ann acc =
    case ann of
        TA.GenericType _ ->
            acc

        TA.Typed _ args ->
            List.foldl (\a acc2 -> collectLabelNames accept (Node.value a) acc2) acc args

        TA.Unit ->
            acc

        TA.Tupled ts ->
            List.foldl (\a acc2 -> collectLabelNames accept (Node.value a) acc2) acc ts

        TA.Record fields ->
            addFieldNames accept fields acc

        TA.GenericRecord (Node _ _) (Node _ recordDef) ->
            addFieldNames accept recordDef acc

        TA.FunctionTypeAnnotation left right ->
            collectLabelNames accept (Node.value left) acc
                |> collectLabelNames accept (Node.value right)

        TA.HoleType ->
            acc

        TA.Bound _ inner ->
            collectLabelNames accept (Node.value inner) acc

        TA.Given inner ->
            collectLabelNames accept (Node.value inner) acc


addFieldNames : (String -> Bool) -> List (Node TA.RecordField) -> List String -> List String
addFieldNames accept fields acc =
    List.foldl
        (\fieldNode acc2 ->
            let
                name =
                    nodeString (Tuple.first (Node.value fieldNode))
            in
            if accept name && not (List.member name acc2) then
                acc2 ++ [ name ]

            else
                acc2
        )
        acc
        fields


{-| The bare generic names used as an argument to a KNOWN ADT at a `KLabel`
parameter position (`Has l t rho` -> `l`): the label-kind twin of
`collectRowNames`'s row-parameter clause. Needed so a signature's spelling of a
GADT index agrees with the constructor scheme's kind for it.
-}
collectLabelArgNames : TypeTable -> String -> Dict String (List Kind) -> TA.TypeAnnotation -> List String -> List String
collectLabelArgNames typeTable self typeKinds ann acc =
    case ann of
        TA.GenericType _ ->
            acc

        TA.Typed (Node _ ( modName, name )) args ->
            let
                kinds =
                    if labelBuiltinIn typeTable && List.isEmpty modName && name == "Label" && List.length args == 1 then
                        -- The builtin label constructor's parameter is a LABEL
                        -- (`Label : KLabel -> KType`), so a bare generic in
                        -- that position is a label name — the same rule the
                        -- ADT-parameter clause applies to `Has l t rho`. A user
                        -- type named `Label` shadows the builtin for the whole
                        -- module (`labelBuiltinIn`), so its argument is kinded
                        -- from the type table like any other ADT's.
                        [ KLabel ]

                    else
                        Maybe.withDefault []
                            (Dict.get (qualifyTypeName typeTable self modName name) typeKinds)

                argAnnos =
                    List.map Node.value args

                paramKinds =
                    kinds ++ List.repeat (max 0 (List.length argAnnos - List.length kinds)) KType

                labelArgNames =
                    List.filterMap
                        (\( a, k ) ->
                            case ( a, k ) of
                                ( TA.GenericType gname, KLabel ) ->
                                    Just gname

                                _ ->
                                    Nothing
                        )
                        (List.map2 Tuple.pair argAnnos paramKinds)

                acc2 =
                    List.foldl (\n a2 -> if List.member n a2 then a2 else a2 ++ [ n ]) acc labelArgNames
            in
            List.foldl (\a acc3 -> collectLabelArgNames typeTable self typeKinds (Node.value a) acc3) acc2 args

        TA.Unit ->
            acc

        TA.Tupled ts ->
            List.foldl (\a acc2 -> collectLabelArgNames typeTable self typeKinds (Node.value a) acc2) acc ts

        TA.Record fields ->
            List.foldl (\f acc2 -> collectLabelArgNames typeTable self typeKinds (Node.value (Tuple.second (Node.value f))) acc2) acc fields

        TA.GenericRecord (Node _ _) (Node _ recordDef) ->
            List.foldl (\f acc2 -> collectLabelArgNames typeTable self typeKinds (Node.value (Tuple.second (Node.value f))) acc2) acc recordDef

        TA.FunctionTypeAnnotation left right ->
            collectLabelArgNames typeTable self typeKinds (Node.value left) acc
                |> collectLabelArgNames typeTable self typeKinds (Node.value right)

        TA.HoleType ->
            acc

        TA.Bound _ inner ->
            collectLabelArgNames typeTable self typeKinds (Node.value inner) acc

        TA.Given inner ->
            collectLabelArgNames typeTable self typeKinds (Node.value inner) acc


{-| The names that a signature's record fields are LABEL VARIABLES by: the
intersection of (a) the names the annotation carries as a builtin `Label`
term's index (`Label l` -> `l`, via `collectLabelTermNames`) and (b) the names
the signature's `type <name>+ .` prefix BINDS.

(a) alone is not enough, and A7b's first rule — "a signature's field is a label
variable iff the same annotation also names it as a `Label` term's index" — was
MEASURED to be non-monotone and to refuse sound programs: `f : Label n -> { n :
Int } -> Int ; f lbl r = r.n + 1` became a label VARIABLE (so the literal read
`r.n` specialized it and the declaration was "too general"), although `n` there
is a plain record field that merely shares its name with an unrelated label
argument. Requiring the PREFIX as well is A7a's original field-position half,
restored: without a term a prefixed field is a skolem nothing can select or
update by name (§5.2), and with one the field and the term are the same label by
construction. A name the prefix binds is RIGID, which is exactly the case where
the field must be the label variable (a flexible label can bind to the literal
field instead, so no program that should compile stops compiling).

The binder is therefore predictable from the source: the signature says
`type l … .` AND mentions `Label l`.
-}
labelTermBinders : List (Node String) -> TA.TypeAnnotation -> List String
labelTermBinders bound ann =
    let
        prefixNames =
            List.map nodeString bound
    in
    List.filter (\n -> List.member n prefixNames) (collectLabelTermNames ann [])


{-| Every name used as the INDEX of the builtin `Label` constructor anywhere in
an annotation (`Label l -> …` -> `l`). The raw half of the surface rule — see
`labelTermBinders` for the filter that decides which of these make a FIELD a
label variable.
-}
collectLabelTermNames : TA.TypeAnnotation -> List String -> List String
collectLabelTermNames ann acc =
    case ann of
        TA.GenericType _ ->
            acc

        TA.Typed (Node _ ( modName, name )) args ->
            let
                acc2 =
                    if List.isEmpty modName && name == "Label" && List.length args == 1 then
                        List.foldl
                            (\a acc3 ->
                                case Node.value a of
                                    TA.GenericType gname ->
                                        if List.member gname acc3 then
                                            acc3

                                        else
                                            acc3 ++ [ gname ]

                                    _ ->
                                        acc3
                            )
                            acc
                            args

                    else
                        acc
            in
            List.foldl (\a acc3 -> collectLabelTermNames (Node.value a) acc3) acc2 args

        TA.Unit ->
            acc

        TA.Tupled ts ->
            List.foldl (\a acc2 -> collectLabelTermNames (Node.value a) acc2) acc ts

        TA.Record fields ->
            List.foldl (\f acc2 -> collectLabelTermNames (Node.value (Tuple.second (Node.value f))) acc2) acc fields

        TA.GenericRecord (Node _ _) (Node _ recordDef) ->
            List.foldl (\f acc2 -> collectLabelTermNames (Node.value (Tuple.second (Node.value f))) acc2) acc recordDef

        TA.FunctionTypeAnnotation left right ->
            collectLabelTermNames (Node.value left) acc
                |> collectLabelTermNames (Node.value right)

        TA.HoleType ->
            acc

        TA.Bound _ inner ->
            collectLabelTermNames (Node.value inner) acc

        TA.Given inner ->
            collectLabelTermNames (Node.value inner) acc


{-| Every generic name used as a BARE type-variable argument anywhere in an
annotation (`Has l t rho` -> `l`, `t`, `rho`). The constructor surface rule's
first half.
-}
collectBareArgNames : TA.TypeAnnotation -> List String -> List String
collectBareArgNames ann acc =
    case ann of
        TA.GenericType _ ->
            acc

        TA.Typed _ args ->
            List.foldl
                (\a acc2 ->
                    let
                        acc3 =
                            case Node.value a of
                                TA.GenericType gname ->
                                    if List.member gname acc2 then
                                        acc2

                                    else
                                        acc2 ++ [ gname ]

                                _ ->
                                    acc2
                    in
                    collectBareArgNames (Node.value a) acc3
                )
                acc
                args

        TA.Unit ->
            acc

        TA.Tupled ts ->
            List.foldl (\a acc2 -> collectBareArgNames (Node.value a) acc2) acc ts

        TA.Record fields ->
            List.foldl (\f acc2 -> collectBareArgNames (Node.value (Tuple.second (Node.value f))) acc2) acc fields

        TA.GenericRecord (Node _ _) (Node _ recordDef) ->
            List.foldl (\f acc2 -> collectBareArgNames (Node.value (Tuple.second (Node.value f))) acc2) acc recordDef

        TA.FunctionTypeAnnotation left right ->
            collectBareArgNames (Node.value left) acc
                |> collectBareArgNames (Node.value right)

        TA.HoleType ->
            acc

        TA.Bound _ inner ->
            collectBareArgNames (Node.value inner) acc

        TA.Given inner ->
            collectBareArgNames (Node.value inner) acc


{-| `n` value-type domains to a value-type result: the kind of a type
constructor VARIABLE applied to `n` arguments (A5 plan D2/D3). v1 admits only
`KType` domains — a constructor variable taking a constructor variable is
refused by the unit's door — so an arity is the whole kind: `1` is
`Type -> Type`, `2` is `Type -> Type -> Type`.
-}
arrowKindOf : Int -> Kind
arrowKindOf arity =
    if arity <= 0 then
        KType

    else
        KArrow KType (arrowKindOf (arity - 1))


{-| How many arrows a kind carries (`Type -> Type -> Type` is 2, `Type` is 0).
-}
arrowArity : Kind -> Int
arrowArity kind =
    case kind of
        KArrow _ codomain ->
            1 + arrowArity codomain

        _ ->
            0


{-| The first arity collected for a name (`Nothing` when it is never applied).
-}
headArityOf : String -> List ( String, Int ) -> Maybe Int
headArityOf name arities =
    List.filterMap
        (\( n, arity ) ->
            if n == name then
                Just arity

            else
                Nothing
        )
        arities
        |> List.head


{-| Every occurrence of a type-CONSTRUCTOR VARIABLE applied to arguments
(`f a`, `f a b`) as `(name, arity)`, in source order — A5 U2's clause (1)
prescan, the twin of `collectRowTailNames`. A lower-head application is the
parser's `Typed` node with a lowercase head (`Elm/Parser/TypeAnnotation.elm`'s
same-line arm), recognised by the same predicate `convert` branches on.

One name may appear at two arities; that is an ill-kinded signature the unit's
door refuses by name, and `signatureScheme`'s pre-bind takes the FIRST
occurrence because such a program never reaches conversion.
-}
collectHeadArities : TA.TypeAnnotation -> List ( String, Int ) -> List ( String, Int )
collectHeadArities ann acc =
    case ann of
        TA.GenericType _ ->
            acc

        TA.Typed (Node _ ( modName, name )) args ->
            let
                acc2 =
                    if List.isEmpty modName && lowercaseFirst name && not (List.isEmpty args) then
                        acc ++ [ ( name, List.length args ) ]

                    else
                        acc
            in
            List.foldl (\a acc3 -> collectHeadArities (Node.value a) acc3) acc2 args

        TA.Unit ->
            acc

        TA.Tupled ts ->
            List.foldl (\a acc2 -> collectHeadArities (Node.value a) acc2) acc ts

        TA.Record fields ->
            List.foldl (\f acc2 -> collectHeadArities (Node.value (Tuple.second (Node.value f))) acc2) acc fields

        TA.GenericRecord (Node _ _) (Node _ recordDef) ->
            List.foldl (\f acc2 -> collectHeadArities (Node.value (Tuple.second (Node.value f))) acc2) acc recordDef

        TA.FunctionTypeAnnotation left right ->
            collectHeadArities (Node.value left) acc
                |> collectHeadArities (Node.value right)

        TA.HoleType ->
            acc

        TA.Bound _ inner ->
            collectHeadArities (Node.value inner) acc

        TA.Given inner ->
            collectHeadArities (Node.value inner) acc


{-| Every BARE generic used as an argument at a `KArrow` PARAMETER position of
a KNOWN ADT (`Functor f`, `Wrapped f`), paired with that parameter's kind —
A5 U2's clause (2) prescan. It is `collectRowNames`' row-parameter clause one
kind over, with the same job: a signature's bare spelling of a constructor
variable must kind it the way the declaration does. Where clause (1) has an
arity for the same name too, the two must agree; the door refuses a pair that
does not.
-}
collectKarrowArgNames : TypeTable -> String -> Dict String (List Kind) -> TA.TypeAnnotation -> List ( String, Kind ) -> List ( String, Kind )
collectKarrowArgNames typeTable self typeKinds ann acc =
    case ann of
        TA.GenericType _ ->
            acc

        TA.Typed (Node _ ( modName, name )) args ->
            let
                kinds =
                    Maybe.withDefault [] (Dict.get (qualifyTypeName typeTable self modName name) typeKinds)

                argAnnos =
                    List.map Node.value args

                paramKinds =
                    kinds ++ List.repeat (max 0 (List.length argAnnos - List.length kinds)) KType

                found =
                    List.filterMap
                        (\( a, k ) ->
                            case a of
                                TA.GenericType gname ->
                                    if Rep.isArrowKind k then
                                        Just ( gname, k )

                                    else
                                        Nothing

                                _ ->
                                    Nothing
                        )
                        (List.map2 Tuple.pair argAnnos paramKinds)

                acc2 =
                    List.foldl
                        (\( n, k ) a2 ->
                            if List.any (\( n2, _ ) -> n2 == n) a2 then
                                a2

                            else
                                a2 ++ [ ( n, k ) ]
                        )
                        acc
                        found
            in
            List.foldl (\a acc3 -> collectKarrowArgNames typeTable self typeKinds (Node.value a) acc3) acc2 args

        TA.Unit ->
            acc

        TA.Tupled ts ->
            List.foldl (\a acc2 -> collectKarrowArgNames typeTable self typeKinds (Node.value a) acc2) acc ts

        TA.Record fields ->
            List.foldl (\f acc2 -> collectKarrowArgNames typeTable self typeKinds (Node.value (Tuple.second (Node.value f))) acc2) acc fields

        TA.GenericRecord (Node _ _) (Node _ recordDef) ->
            List.foldl (\f acc2 -> collectKarrowArgNames typeTable self typeKinds (Node.value (Tuple.second (Node.value f))) acc2) acc recordDef

        TA.FunctionTypeAnnotation left right ->
            collectKarrowArgNames typeTable self typeKinds (Node.value left) acc
                |> collectKarrowArgNames typeTable self typeKinds (Node.value right)

        TA.HoleType ->
            acc

        TA.Bound _ inner ->
            collectKarrowArgNames typeTable self typeKinds (Node.value inner) acc

        TA.Given inner ->
            collectKarrowArgNames typeTable self typeKinds (Node.value inner) acc


-- ======================= THE NESTED BINDER'S VALIDATION =======================


{-| THE POSITION RULE's name (A2b: the argument position, the arrow's RESULT
position, a record field, and a `let` annotation — the positions A2b widens the
rule to and gives a CHECK seat; everything else is still refused here).
-}
positionMessage : String
positionMessage =
    "a `type` binder is allowed only in a function's argument or result position, a record field, or a let annotation"


{-| THE NO-SHADOWING RULE's name.
-}
shadowMessage : String
shadowMessage =
    "a nested `type` binder may not reuse a name that is used elsewhere in the same annotation (no shadowing)"


-- ===================== THE IMPLICIT PARAMETER'S VALIDATION =====================


{-| THE POSITION RULE's name (A3 U2): the ONE legal seat of a `given`
constraint is a function signature's top-level parameter — the domain of the
scheme's arrow spine, i.e. the clause's implicit dictionary binder. Everything
else (a result, a record field, a tuple element, a type-constructor argument, a
constructor's own annotation, a port, an alias body) would be a dictionary with
no clause to bind it.
-}
givenPositionMessage : String
givenPositionMessage =
    "a `given` constraint is only legal on a function's top-level parameter (its arrow domain); it is refused in a result, a record field, a constructor, a port, a type argument, or a type alias body"


{-| THE INSTANCE DECLARATION's shape rule: a `given` declaration's signature is
the CLASS CONSTRAINT (`Show Int`), because that is what the instance table
stores and what a use site's `C τ` unifies against. A function type there
(`given f : Int -> Int`) would be a row keyed by nothing the resolver can match.
-}
givenDeclarationMessage : String
givenDeclarationMessage =
    "a `given` declaration's signature must be a class application (`C t`), not a function type"


{-| THE MARKER'S NAME in a converted type: `TA.Given` converts to
`TCon "$given" [C t]`, so the constraint survives conversion and alias
expansion for the POSITION walk (`givenPositionsOk`). `$` is not a legal
identifier character, so no user type can collide with it, and `stripGiven`
removes it at every scheme instantiation.
-}
givenWrapperName : String
givenWrapperName =
    "$given"


{-| Erase the constraint markers from a type: the ERASED reading a use site
sees (`C t`, an ordinary dictionary argument of the constraint's own type).

Applied inside `rename` — every scheme instantiation goes through it — and to
the schemes a checked unit hands on (`Type.Infer.inferModule`), so the marker
exists only where the position walk reads it.
-}
stripGiven : Type -> Type
stripGiven t =
    case t of
        TCon name args ->
            case args of
                [ inner ] ->
                    if name == givenWrapperName then
                        stripGiven inner

                    else
                        TCon name (List.map stripGiven args)

                _ ->
                    TCon name (List.map stripGiven args)

        TFun a b ->
            TFun (stripGiven a) (stripGiven b)

        TApp head args ->
            TApp (stripGiven head) (List.map stripGiven args)

        TTuple ts ->
            TTuple (List.map stripGiven ts)

        TRecord row ->
            TRecord { fields = List.map (\( l, ft ) -> ( l, stripGiven ft )) row.fields, tail = row.tail }

        TForall qs body ->
            TForall qs (stripGiven body)

        TVar _ ->
            t

        TLabel _ ->
            t


{-| The first `given` constraint (`TypeAnnotation.Given`) in a declaration
list's ANNOTATIONS, pre-order, PAIRED with the message its position earns. The
annotation sites walked are exactly `firstBadBinder`'s — a function or port
signature, a constructor's argument or result type, and an alias body — because
that is every place an annotation becomes a scheme.

TWO ANSWERS, one walk (the parked seat RETIRED, A3 P6/U4): on an arrow spine,
in domain position, the constraint is LEGAL (`givenParameterNodes` is the
clause's view of the same seats) — and a nested `type` binder RESTARTS the
spine, because its body is a first-class function type whose domains are where
a caller supplies the dictionary; anywhere else it is refused with
`givenPositionMessage`.

This is the SYNTACTIC half. `firstBadGivenPosition` is the CONVERTED half: a
constraint that reaches a refused position through an ALIAS is invisible here
(the alias body is its own annotation and is refused at the alias's own node,
but a constraint the alias COMPOSES is only visible after expansion), which is
the rank-2 PH2 lesson applied to the implicit parameter.
-}
firstGiven : List (Node Declaration) -> Maybe ( Node TA.TypeAnnotation, String )
firstGiven decls =
    firstFound (List.map declarationGiven decls)


declarationGiven : Node Declaration -> Maybe ( Node TA.TypeAnnotation, String )
declarationGiven decl =
    case Node.value decl of
        FunctionDeclaration fn ->
            case fn.signature of
                Just (Node _ sig) ->
                    -- `onSpine = True`: this is a clause's own signature, the
                    -- one seat whose arrow domains bind a dictionary.
                    givenIn True False sig.typeAnnotation

                Nothing ->
                    Nothing

        AliasDeclaration alias ->
            -- An alias body is a TYPE-LEVEL function: a constraint there could
            -- be applied in any position at all, so no seat in it is legal.
            givenIn False False alias.typeAnnotation

        CustomTypeDeclaration custom ->
            firstFound (List.map constructorGiven custom.constructors)

        PortDeclaration sig ->
            givenIn False False sig.typeAnnotation

        InfixDeclaration _ ->
            Nothing

        Destructuring _ _ ->
            Nothing


constructorGiven : Node SyntaxType.ValueConstructor -> Maybe ( Node TA.TypeAnnotation, String )
constructorGiven ctor =
    let
        valueConstructor =
            Node.value ctor
    in
    case firstFound (List.map (givenIn False False) valueConstructor.arguments) of
        Just found ->
            Just found

        Nothing ->
            case valueConstructor.result of
                Just result ->
                    givenIn False False result

                Nothing ->
                    Nothing


{-| The clause's view of the SAME seats, in ARROW ORDER: one entry per domain of
the signature's top-level arrow chain, `Just` the constraint's own node when that
domain is a `(given C t)` parameter. `Type.Infer.inferClause` pairs this with
`peelArity`'s argument types, so a constraint is resolved against the converted
type the signature gave that very parameter.

THE DEFERRED SEAT (A3 P6/U4), `bound` = the signature's own `type f.` names: a
constraint whose class application MENTIONS one of them is answered `Nothing`,
exactly like a domain that is not a constraint at all. Resolution against a
table row cannot be right there — the argument is a SKOLEM, so no instance
unifies, and a resolution that "succeeded" would be an instance chosen for a
variable the signature promises to keep abstract. Under the ERASED reading the
constraint is instead the ordinary dictionary parameter of a first-class
function type (`Functor f -> f Int -> f Int`), supplied at the INSTANTIATION
site by whoever writes the dictionary argument — the same ordinary-argument
mechanism the clause's own `given` uses, with no table lookup anywhere. So
`Nothing` here means: no choice recorded, no `givenTable` row, and every call
site spells the dictionary. A constraint that does NOT mention the binder
(`type f. (given Show Int) -> f Int -> f Int`) keeps resolving at the clause:
its type is fixed, so a unique instance is still the right answer.
-}
givenParameterNodes : List (Node String) -> Node TA.TypeAnnotation -> List (Maybe (Node TA.TypeAnnotation))
givenParameterNodes bound node =
    case Node.value node of
        TA.FunctionTypeAnnotation left right ->
            let
                here =
                    case Node.value left of
                        TA.Given inner ->
                            if List.any (\name -> mentionsBoundName (nodeString name) (Node.value inner)) bound then
                                Nothing

                            else
                                Just left

                        _ ->
                            Nothing
            in
            here :: givenParameterNodes bound right

        _ ->
            -- A NESTED `type f.` binder is a `TA.Bound` node INSIDE the
            -- annotation, so this walk stops at it and every constraint under
            -- it is deferred by construction (there is no entry to resolve).
            []


{-| Does one annotation MENTION `name` — as a bare generic, an applied head, a
record's label, or anywhere under an arrow, a binder, a constraint or a
record? The DEFERRED seat's test: a class application that mentions a
signature binder's name is over that binder's variable, whatever shape the
mention takes.
-}
mentionsBoundName : String -> TA.TypeAnnotation -> Bool
mentionsBoundName name ann =
    case ann of
        TA.GenericType other ->
            other == name

        TA.Typed (Node _ ( _, head )) args ->
            head == name || List.any (\a -> mentionsBoundName name (Node.value a)) args

        TA.Unit ->
            False

        TA.Tupled ts ->
            List.any (\t -> mentionsBoundName name (Node.value t)) ts

        TA.Record fields ->
            List.any (fieldMentions name) fields

        TA.GenericRecord _ (Node _ recordDef) ->
            List.any (fieldMentions name) recordDef

        TA.FunctionTypeAnnotation left right ->
            mentionsBoundName name (Node.value left) || mentionsBoundName name (Node.value right)

        TA.HoleType ->
            False

        TA.Bound _ inner ->
            mentionsBoundName name (Node.value inner)

        TA.Given inner ->
            mentionsBoundName name (Node.value inner)


fieldMentions : String -> Node TA.RecordField -> Bool
fieldMentions name field =
    let
        ( fieldName, fieldType ) =
            Node.value field
    in
    nodeString fieldName == name || mentionsBoundName name (Node.value fieldType)


{-| `onSpine` is True while walking an arrow chain whose DOMAINS are dictionary
positions; `inDomain` marks the current node as such a domain.

A BOUND (a nested `type f.` binder) RESTARTS the walk as a spine: the binder's
body is a first-class function type, not a clause's parameter list, and under
the erased reading (see `givenParameterNodes`) its domains are exactly where a
caller supplies the dictionary. The binder's body is therefore walked with
`onSpine = True`, wherever the binder itself sits.
-}
givenIn : Bool -> Bool -> Node TA.TypeAnnotation -> Maybe ( Node TA.TypeAnnotation, String )
givenIn onSpine inDomain node =
    case Node.value node of
        TA.Given inner ->
            if onSpine && inDomain then
                -- The constraint's own annotation is a class application's
                -- argument, never a domain position, and it is not on the
                -- spine: nothing inside it may be a `given` parameter.
                givenIn False False inner

            else
                Just ( node, givenPositionMessage )

        TA.Bound _ inner ->
            givenIn True False inner

        TA.FunctionTypeAnnotation left right ->
            case givenIn onSpine onSpine left of
                Just found ->
                    Just found

                Nothing ->
                    givenIn onSpine False right

        TA.Typed _ args ->
            firstFound (List.map (givenIn False False) args)

        TA.Tupled ts ->
            firstFound (List.map (givenIn False False) ts)

        TA.Record fields ->
            firstFound (List.map givenField fields)

        TA.GenericRecord _ (Node _ recordDef) ->
            firstFound (List.map givenField recordDef)

        TA.Unit ->
            Nothing

        TA.GenericType _ ->
            Nothing

        TA.HoleType ->
            Nothing


givenField : Node TA.RecordField -> Maybe ( Node TA.TypeAnnotation, String )
givenField field =
    givenIn False False (Tuple.second (Node.value field))


{-| A5 — THE HIGHER-KINDED DOOR, and the v1 kind rules that keep the fragment
sound. U1's link refused every lower-head application (`f a` parsed; nothing
knew its kind); U2 kinds the variable (`collectHeadArities`,
`collectKarrowArgNames`, `collectFileTypeKinds`' KArrow clauses) and ADMITS a
well-kinded program, so this link keeps only the rules v1 deliberately does not
admit — each refused BY NAME, at the same seat the binder/hole/given rules use
and for the same reason: `Env.convert` is PURE, so a refusal needs a caller
with an error channel.

The rules, in the order the walk reports them:

  (1) RETIRED (A4 U1): a nested binder's constructor variable is kinded by its
      body. `bindBinderNames` reads each binder name's kind from the INNER
      annotation's prescans (`collectRowTailNames` for a row tail,
      `collectHeadArities` + `arrowKindOf` for a head application, else
      `KType`), so `type f. f a -> f a` is ADMITTED and the rules below are
      what keep a binder's body sound. Rule (1) was v1's refusal of exactly
      that shape (`a type constructor variable cannot be bound by a nested
      `type` binder (f)`), and its number is kept so the rules that follow keep
      the names the rest of this file uses for them.
  (2) One name applied at TWO arities (`f a` and `f a b`). A variable's kind is
      its first-use arity and `VarId.kind` is immutable, so the second arity is
      a refusal, never a unification.
  (3) One name both APPLIED as a constructor and used as a record TAIL or a
      LABEL: two kinds for one name.
  (4) A DECLARATION giving one of its generics two roles — the ADT-level twin
      of (3), and not implied by it: the two roles may sit in DIFFERENT
      constructors, which no per-annotation walk can see.
  (5) A constructor variable taking a CONSTRUCTOR VARIABLE as an argument
      (`f g a`). Every v1 arrow domain is `KType` (plan D2: the representation
      holds the higher-rank kind, the rule does not admit it).
  (6) A constructor variable used as a TYPE (`f -> f a -> Int`): a bare
      occurrence has no argument to apply its kind to.
  (7) THE DECLARATION SEAT (plan §4-v): a KNOWN type constructor applied to an
      argument of the WRONG KIND (`Wrapped Int`, `Functor Map`). Refused HERE
      because a signature whose only mention of the application is its own
      annotation — no use site, so no unification — would otherwise be
      ACCEPTED. An argument whose kind cannot be read (an unknown name) is a
      refusal too, never a default: a default would admit `Functor Foreign` and
      move the failure to a use site with someone else's message.

NOT here: a general convert-time arity check on type constructors (`List Int
Int` keeps its unifier message — plan §9 P2 parks the tightening), and the
alias-as-head rule: a `TApp`'s head is a VARIABLE by construction (`convert`'s
lowercase arm is its only builder), so an alias can never be one, while an
alias applied to the wrong number of arguments is refused by `expandAliases`'
own named error before this link matters.
-}
firstHigherKinded : Dict String Int -> File.File -> Maybe ( Node TA.TypeAnnotation, String )
firstHigherKinded builtinArities file =
    let
        self =
            ByteString.join "." (moduleNameOf file)

        typeTable =
            buildTypeTable file.declarations file.imports

        tables =
            { self = self
            , typeTable = typeTable
            , typeKinds = collectFileTypeKinds self file.declarations
            , typeGenerics = collectFileTypeGenerics self file.declarations
            , builtinArities = builtinArities
            }
    in
    firstFound (List.map (declarationHigherKinded tables) file.declarations)


{-| What the door's rules read: the file's own two qualified type tables (the
same ones `collectFile` computes, so a signature cannot disagree with its own
declaration about a generic's kind) plus the BUILTIN arity table, which
`Type.Builtins` owns and this module cannot import (`Builtins` imports `Env`),
so the caller passes it.
-}
type alias KindTables =
    { self : String
    , typeTable : TypeTable
    , typeKinds : Dict String (List Kind)
    , typeGenerics : Dict String (List String)
    , builtinArities : Dict String Int
    }


declarationHigherKinded : KindTables -> Node Declaration -> Maybe ( Node TA.TypeAnnotation, String )
declarationHigherKinded tables decl =
    case Node.value decl of
        FunctionDeclaration fn ->
            firstFound
                ((case fn.signature of
                    Just (Node _ sig) ->
                        [ annotationHigherKinded tables sig.typeAnnotation ]

                    Nothing ->
                        []
                 )
                    ++ List.map (annotationHigherKinded tables) (letSignatures (Node.value fn.declaration).expression)
                )

        AliasDeclaration alias ->
            annotationHigherKinded tables alias.typeAnnotation

        CustomTypeDeclaration custom ->
            case declarationKindFinding tables custom of
                Just found ->
                    Just found

                Nothing ->
                    firstFound (List.map (constructorHigherKinded tables) custom.constructors)

        PortDeclaration sig ->
            annotationHigherKinded tables sig.typeAnnotation

        InfixDeclaration _ ->
            Nothing

        Destructuring _ e ->
            firstFound (List.map (annotationHigherKinded tables) (letSignatures e))


constructorHigherKinded : KindTables -> Node SyntaxType.ValueConstructor -> Maybe ( Node TA.TypeAnnotation, String )
constructorHigherKinded tables ctor =
    let
        valueConstructor =
            Node.value ctor
    in
    case firstFound (List.map (annotationHigherKinded tables) valueConstructor.arguments) of
        Just found ->
            Just found

        Nothing ->
            case valueConstructor.result of
                Just result ->
                    annotationHigherKinded tables result

                Nothing ->
                    Nothing


{-| Rules (2) and (4) over ONE custom type, BEFORE its annotations are walked:
the two roles may sit in different constructors, so only the declaration sees
both — and the refusal can name the type, which is what makes it a declaration
rule rather than an annotation rule.
-}
declarationKindFinding : KindTables -> SyntaxType.Type -> Maybe ( Node TA.TypeAnnotation, String )
declarationKindFinding tables custom =
    let
        annotations =
            List.concatMap
                (\ctorNode ->
                    let
                        valueConstructor =
                            Node.value ctorNode
                    in
                    valueConstructor.arguments
                        ++ (case valueConstructor.result of
                                Just result ->
                                    [ result ]

                                Nothing ->
                                    []
                           )
                )
                custom.constructors

        heads =
            List.concatMap (\a -> collectHeadApplications a []) annotations

        rowTails =
            List.concatMap (\a -> collectRowTailNames (Node.value a) []) annotations

        labelNames =
            List.foldl
                (\ctorNode names ->
                    case (Node.value ctorNode).result of
                        Just (Node _ resultAnn) ->
                            collectLabelNames (\n -> List.member n (collectBareArgNames resultAnn [])) resultAnn names

                        Nothing ->
                            names
                )
                []
                custom.constructors
    in
    case arityConflictFinding heads of
        Just found ->
            Just found

        Nothing ->
            roleFinding (nodeString custom.name) heads rowTails labelNames


{-| A5's per-ANNOTATION rules, in report order: (2) the two arities, (5) the
constructor-variable domain, (3) the two roles, the arity/param agreement,
(6) the type position, (7) the declaration seat. Rule (1) — the binder
refusal — is RETIRED by A4 U1: a nested binder's constructor variable is
kinded by its body (`bindBinderNames`), so it is not a refusal any more. Each
rule below reads the WHOLE annotation with its own prescan, and every prescan
descends into `TA.Bound`, so the rules keep walking under a binder.
-}
annotationHigherKinded : KindTables -> Node TA.TypeAnnotation -> Maybe ( Node TA.TypeAnnotation, String )
annotationHigherKinded tables node =
    let
        ann =
            Node.value node

        heads =
            collectHeadApplications node []

        arities =
            collectHeadArities ann []

        karrowArgs =
            collectKarrowArgNames tables.typeTable tables.self tables.typeKinds ann []
    in
    firstFound
        [ arityConflictFinding heads
        , domainFinding heads (List.map Tuple.first arities ++ List.map Tuple.first karrowArgs)
        , roleFinding "" heads (collectRowTailNames ann []) (collectLabelArgNames tables.typeTable tables.self tables.typeKinds ann [])
        , overapplyFinding heads karrowArgs
        , typeposFinding tables node arities
        , declarationSeatFinding tables node
        ]


{-| Rule (2): the first name applied at a second, different arity.
-}
arityConflictFinding : List ( Node TA.TypeAnnotation, String, List ( Node TA.TypeAnnotation ) ) -> Maybe ( Node TA.TypeAnnotation, String )
arityConflictFinding heads =
    arityConflictHelp [] heads


arityConflictHelp : List ( String, Int ) -> List ( Node TA.TypeAnnotation, String, List ( Node TA.TypeAnnotation ) ) -> Maybe ( Node TA.TypeAnnotation, String )
arityConflictHelp seen heads =
    case heads of
        [] ->
            Nothing

        ( node, name, args ) :: rest ->
            let
                arity =
                    List.length args
            in
            case List.filter (\( n, _ ) -> n == name) seen |> List.head of
                Just ( _, first ) ->
                    if first == arity then
                        arityConflictHelp seen rest

                    else
                        Just ( node, name ++ " is applied to " ++ argumentCount first ++ " and to " ++ ByteString.fromInt arity )

                Nothing ->
                    arityConflictHelp (seen ++ [ ( name, arity ) ]) rest


argumentCount : Int -> String
argumentCount n =
    ByteString.fromInt n
        ++ (if n == 1 then
                " argument"

            else
                " arguments"
           )


{-| Rule (3): a name applied as a constructor at one place and used as a record
tail or a label at another. `typeName` is empty for a signature/alias/ctor
annotation, where the name is a generic rather than one of a type's own.
-}
roleFinding : String -> List ( Node TA.TypeAnnotation, String, List ( Node TA.TypeAnnotation ) ) -> List String -> List String -> Maybe ( Node TA.TypeAnnotation, String )
roleFinding typeName heads rowTails labelNames =
    case heads of
        [] ->
            Nothing

        ( node, name, _ ) :: rest ->
            if List.member name rowTails then
                Just ( node, roleMessage typeName name "a record tail" )

            else if List.member name labelNames then
                Just ( node, roleMessage typeName name "a label" )

            else
                roleFinding typeName rest rowTails labelNames


roleMessage : String -> String -> String -> String
roleMessage typeName name role =
    if typeName == "" then
        name
            ++ " is applied as a type constructor and used as "
            ++ role
            ++ " — one name cannot have two kinds"

    else
        "type "
            ++ typeName
            ++ " gives "
            ++ name
            ++ " two kind roles: it is applied as a type constructor and used as "
            ++ role


{-| The arity clause (1) and the parameter clause (2) must AGREE about one
name: if the declaration says `f` has kind `Type -> Type` and the annotation
applies it to two arguments, the use contradicts the declaration.
-}
overapplyFinding : List ( Node TA.TypeAnnotation, String, List ( Node TA.TypeAnnotation ) ) -> List ( String, Kind ) -> Maybe ( Node TA.TypeAnnotation, String )
overapplyFinding heads karrowArgs =
    case heads of
        [] ->
            Nothing

        ( node, name, args ) :: rest ->
            case List.filter (\( n, _ ) -> n == name) karrowArgs |> List.head of
                Just ( _, expected ) ->
                    if arrowArity expected == List.length args then
                        overapplyFinding rest karrowArgs

                    else
                        Just
                            ( node
                            , name
                                ++ " has kind "
                                ++ Uni.kindSpelling expected
                                ++ " but is applied to "
                                ++ argumentCount (List.length args)
                            )

                Nothing ->
                    overapplyFinding rest karrowArgs


{-| Rule (5): a constructor variable applied to a name that is ITSELF a
constructor variable (by clause (1)'s arity or clause (2)'s parameter kind).
-}
domainFinding : List ( Node TA.TypeAnnotation, String, List ( Node TA.TypeAnnotation ) ) -> List String -> Maybe ( Node TA.TypeAnnotation, String )
domainFinding heads constructorNames =
    firstFound
        (List.map
            (\( node, _, args ) ->
                firstFound
                    (List.map
                        (\arg ->
                            case Node.value arg of
                                TA.GenericType gname ->
                                    if List.member gname constructorNames then
                                        Just ( node, "a type constructor variable may not take a constructor variable as an argument" )

                                    else
                                        Nothing

                                _ ->
                                    Nothing
                        )
                        args
                    )
            )
            heads
        )


{-| Rule (6): a name clause (1) applies as a constructor, used BARE — not at a
known ADT's constructor parameter (that is the legal spelling, clause (2)).
-}
typeposFinding : KindTables -> Node TA.TypeAnnotation -> List ( String, Int ) -> Maybe ( Node TA.TypeAnnotation, String )
typeposFinding tables node arities =
    firstFound
        (List.map
            (\( bareNode, name ) ->
                if List.any (\( n, _ ) -> n == name) arities then
                    Just ( bareNode, name ++ " is applied as a type constructor elsewhere in this annotation and cannot also be used as a type" )

                else
                    Nothing
            )
            (bareTypePositions tables False node [])
        )


{-| Every BARE generic occurrence that is NOT the argument of a known type
constructor's `KArrow` parameter — those are clause (2)'s constructor variables,
and a bare occurrence is exactly how the surface spells them. `(node, name)` in
source order.
-}
bareTypePositions : KindTables -> Bool -> Node TA.TypeAnnotation -> List ( Node TA.TypeAnnotation, String ) -> List ( Node TA.TypeAnnotation, String )
bareTypePositions tables atConstructorParameter node acc =
    case Node.value node of
        TA.GenericType name ->
            if atConstructorParameter then
                acc

            else
                acc ++ [ ( node, name ) ]

        TA.Typed (Node _ ( modName, name )) args ->
            let
                paramKinds =
                    parameterKinds tables modName name

                flags =
                    List.map Rep.isArrowKind
                        (paramKinds
                            ++ List.repeat (max 0 (List.length args - List.length paramKinds)) KType
                        )
            in
            List.foldl (\( a, flag ) acc2 -> bareTypePositions tables flag a acc2)
                acc
                (List.map2 Tuple.pair args flags)

        TA.Unit ->
            acc

        TA.Tupled ts ->
            List.foldl (\a acc2 -> bareTypePositions tables False a acc2) acc ts

        TA.Record fields ->
            List.foldl (\f acc2 -> bareTypePositions tables False (Tuple.second (Node.value f)) acc2) acc fields

        TA.GenericRecord _ (Node _ recordDef) ->
            List.foldl (\f acc2 -> bareTypePositions tables False (Tuple.second (Node.value f)) acc2) acc recordDef

        TA.FunctionTypeAnnotation left right ->
            List.foldl (\a acc2 -> bareTypePositions tables False a acc2) acc [ left, right ]

        TA.HoleType ->
            acc

        TA.Bound _ inner ->
            bareTypePositions tables False inner acc

        TA.Given inner ->
            bareTypePositions tables False inner acc


{-| Rule (7), THE DECLARATION SEAT: every application of a KNOWN type
constructor whose parameter at that position is a `KArrow` checks its argument's
kind — and an argument whose kind cannot be read, or that is a complete type,
is refused. A BARE VARIABLE argument is legal (its kind is the parameter's, and
`signatureScheme` pre-binds it); everything else must be a constructor.
-}
declarationSeatFinding : KindTables -> Node TA.TypeAnnotation -> Maybe ( Node TA.TypeAnnotation, String )
declarationSeatFinding tables node =
    case Node.value node of
        TA.Typed (Node _ ( modName, name )) args ->
            let
                params =
                    parameterNamesAndKinds tables modName name

                checks =
                    List.map2 Tuple.pair
                        args
                        (params ++ List.repeat (max 0 (List.length args - List.length params)) ( "", KType ))
            in
            case
                firstFound
                    (List.map
                        (\( argNode, ( paramName, expected ) ) ->
                            if Rep.isArrowKind expected then
                                checkConstructorArgument tables (surfaceName modName name) paramName expected argNode

                            else
                                Nothing
                        )
                        checks
                    )
            of
                Just found ->
                    Just found

                Nothing ->
                    firstFound (List.map (declarationSeatFinding tables) args)

        TA.Tupled ts ->
            firstFound (List.map (declarationSeatFinding tables) ts)

        TA.Record fields ->
            firstFound (List.map (\field -> declarationSeatFinding tables (Tuple.second (Node.value field))) fields)

        TA.GenericRecord _ (Node _ recordDef) ->
            firstFound (List.map (\field -> declarationSeatFinding tables (Tuple.second (Node.value field))) recordDef)

        TA.FunctionTypeAnnotation left right ->
            firstFound [ declarationSeatFinding tables left, declarationSeatFinding tables right ]

        TA.Bound _ inner ->
            declarationSeatFinding tables inner

        TA.Given inner ->
            declarationSeatFinding tables inner

        TA.Unit ->
            Nothing

        TA.GenericType _ ->
            Nothing

        TA.HoleType ->
            Nothing


checkConstructorArgument : KindTables -> String -> String -> Kind -> Node TA.TypeAnnotation -> Maybe ( Node TA.TypeAnnotation, String )
checkConstructorArgument tables typeName paramName expected argNode =
    case Node.value argNode of
        TA.GenericType _ ->
            -- A variable: its kind IS the parameter's (`collectKarrowArgNames`
            -- pre-binds it), so there is nothing to compare.
            Nothing

        _ ->
            let
                written =
                    writtenTypeName argNode

                notAConstructor =
                    written
                        ++ " is a type, not a type constructor: "
                        ++ typeName
                        ++ "'s parameter "
                        ++ paramName
                        ++ " expects "
                        ++ Uni.kindSpelling expected

                kindMismatch actual =
                    written
                        ++ " has kind "
                        ++ Uni.kindSpelling actual
                        ++ " but "
                        ++ typeName
                        ++ "'s parameter "
                        ++ paramName
                        ++ " expects "
                        ++ Uni.kindSpelling expected
            in
            case kindOfAnn tables argNode of
                Nothing ->
                    Just ( argNode, notAConstructor )

                Just actual ->
                    if actual == expected then
                        Nothing

                    else if actual == KType then
                        Just ( argNode, notAConstructor )

                    else
                        Just ( argNode, kindMismatch actual )


{-| The kind of a type ANNOTATION node, from the file's declaration tables and
the builtin arity table. `Nothing` means "not readable here": a bare variable
(its kind is the position's) or a name no table knows.
-}
kindOfAnn : KindTables -> Node TA.TypeAnnotation -> Maybe Kind
kindOfAnn tables node =
    case Node.value node of
        TA.Typed (Node _ ( modName, name )) args ->
            if List.isEmpty modName && lowercaseFirst name && not (List.isEmpty args) then
                -- A constructor variable's application is saturated by its own
                -- arguments (`f a` is a value type), so the kind here is KType.
                Just KType

            else
                kindOfName tables modName name (List.length args)

        TA.GenericType _ ->
            Nothing

        _ ->
            -- A tuple, record, function, unit, hole, binder or `given` wrapper
            -- is a value type at this position.
            Just KType


kindOfName : KindTables -> List String -> String -> Int -> Maybe Kind
kindOfName tables modName name nArgs =
    let
        qname =
            qualifyTypeName tables.typeTable tables.self modName name
    in
    case Dict.get qname tables.typeKinds of
        Just kinds ->
            if nArgs <= List.length kinds then
                Just (arrowKindOf (List.length kinds - nArgs))

            else
                Nothing

        Nothing ->
            -- A BUILTIN constructor is keyed BARE in
            -- `Builtins.typeConstructorArities` while the converter QUALIFIES
            -- (`Maybe` is `Prelude.Maybe`), so dequalify before the lookup —
            -- without this the table misses exactly the names a program spells
            -- bare and the "unknown name is a refusal" rule misfires on
            -- `Wrapped Maybe` (the U1 review's finding 3).
            case Dict.get (bareName qname) tables.builtinArities of
                Just arity ->
                    if nArgs <= arity then
                        Just (arrowKindOf (arity - nArgs))

                    else
                        Nothing

                Nothing ->
                    Nothing


bareName : String -> String
bareName qualified =
    -- HAND-ROLLED: `String.split` is not in the selfhost subset (the compiler
    -- compiles itself, and `Mid/Interp`'s SUBSET SPELLINGS note records the
    -- absence), so the last dot-separated component is taken by a fold.
    ByteString.toList qualified
        |> List.foldl
            (\c acc ->
                if c == '.' then
                    []

                else
                    c :: acc
            )
            []
        |> List.reverse
        |> ByteString.fromList


parameterKinds : KindTables -> List String -> String -> List Kind
parameterKinds tables modName name =
    Maybe.withDefault []
        (Dict.get (qualifyTypeName tables.typeTable tables.self modName name) tables.typeKinds)


parameterNamesAndKinds : KindTables -> List String -> String -> List ( String, Kind )
parameterNamesAndKinds tables modName name =
    let
        qname =
            qualifyTypeName tables.typeTable tables.self modName name
    in
    case ( Dict.get qname tables.typeGenerics, Dict.get qname tables.typeKinds ) of
        ( Just names, Just kinds ) ->
            List.map2 Tuple.pair names kinds

        _ ->
            []


writtenTypeName : Node TA.TypeAnnotation -> String
writtenTypeName node =
    case Node.value node of
        TA.GenericType name ->
            name

        TA.Typed (Node _ ( modName, name )) _ ->
            surfaceName modName name

        TA.Unit ->
            "()"

        TA.HoleType ->
            "_"

        _ ->
            "this type"


surfaceName : List String -> String -> String
surfaceName modName name =
    if List.isEmpty modName then
        name

    else
        ByteString.join "." modName ++ "." ++ name


{-| Every lower-head application in an annotation — the parser's `Typed` node
with a lowercase head and at least one argument — as `(node, name, args)` in
SOURCE order, so a refusal carries that application's own range.
-}
collectHeadApplications : Node TA.TypeAnnotation -> List ( Node TA.TypeAnnotation, String, List ( Node TA.TypeAnnotation ) ) -> List ( Node TA.TypeAnnotation, String, List ( Node TA.TypeAnnotation ) )
collectHeadApplications node acc =
    case Node.value node of
        TA.Typed (Node _ ( modName, name )) args ->
            let
                acc2 =
                    if List.isEmpty modName && lowercaseFirst name && not (List.isEmpty args) then
                        acc ++ [ ( node, name, args ) ]

                    else
                        acc
            in
            List.foldl (\a acc3 -> collectHeadApplications a acc3) acc2 args

        TA.Tupled ts ->
            List.foldl (\a acc2 -> collectHeadApplications a acc2) acc ts

        TA.Record fields ->
            List.foldl (\f acc2 -> collectHeadApplications (Tuple.second (Node.value f)) acc2) acc fields

        TA.GenericRecord _ (Node _ recordDef) ->
            List.foldl (\f acc2 -> collectHeadApplications (Tuple.second (Node.value f)) acc2) acc recordDef

        TA.FunctionTypeAnnotation left right ->
            List.foldl (\a acc2 -> collectHeadApplications a acc2) acc [ left, right ]

        TA.Bound _ inner ->
            collectHeadApplications inner acc

        TA.Given inner ->
            collectHeadApplications inner acc

        TA.Unit ->
            acc

        TA.GenericType _ ->
            acc

        TA.HoleType ->
            acc

{-| A type VARIABLE's spelling — a lowercase first letter, the same predicate the
parser's `Tokens.functionName` applies (`Char.Extra.unicodeIsLowerFast`), so a
name that parses as a variable is read as one here.
-}
lowercaseFirst : String -> Bool
lowercaseFirst name =
    case ByteString.uncons name of
        Just ( c, _ ) ->
            Char.Extra.unicodeIsLowerFast c

        Nothing ->
            False


{-| The first nested `type <names>+ .` binder (`TypeAnnotation.Bound`) in a
declaration list's ANNOTATIONS that the checker must REFUSE, with the message
naming the rule it broke. The annotation sites walked are a function or port
signature, a constructor's argument or result type, an alias body, and — A2b's
walk-gap closure — every `let`-embedded signature in a declaration's body.

TWO RULES, both by name (the plan's §2):

1. POSITION — a binder may appear only in a function's argument position, an
   arrow's result position, a record field, or a `let` annotation's own scheme.
   Every other position is refused: a tuple element, a constructor argument or
   result, a type-constructor argument, the top of a declaration's signature or
   an alias body. A binder in one of those would be a first-class polytype,
   which this unit does not check.
2. NO SHADOWING — a binder's name may not COLLIDE with another occurrence of
   the same name that the converter cannot tell it apart from: a name an
   enclosing binder already binds, or a FREE occurrence elsewhere in the
   annotation (`shadowingBinder`). A sibling binder reusing the name is legal
   (each occurrence is inside a binder that binds it), which is what makes the
   rule agree with alpha-equivalence.

The seat is here rather than in `convert` for the reason U1 measured:
`convert : Ctx -> TA.TypeAnnotation -> ( Type, Ctx )` is PURE (no error channel,
and `collectFile : File -> Env` is pure too), so the refusal has to live in the
first caller that HAS one — `Type.Infer.inferUnit`, which runs this walk on the
unit's own declarations and fails before any inference. That is what makes "the
parser accepts a superset, the checker refuses by name" hold for EVERY
annotation site walked here, not only for signatures.
-}
firstBadBinder : List (Node Declaration) -> Maybe ( Node TA.TypeAnnotation, String )
firstBadBinder decls =
    case aliasBudgetRefusal decls of
        Just found ->
            Just found

        Nothing ->
            case List.filterMap declarationBadBinder decls of
                found :: _ ->
                    Just found

                [] ->
                    Nothing


{-| How many aliases one module may declare, and WHY it is a budget: every
alias numbers its sentinel variables in its OWN range (`aliasSentinelBase`,
stride `aliasSentinelStride`), all of them below -1 and above
`binderVarBase`. `aliasSentinelBase i` reaches `-1000 * (i + 2)` at its lowest
id, so index 998 would touch `binderVarBase = -1000000` and an alias sentinel
would share an id with a nested binder's variable. The threshold is that
arithmetic, not a tuning knob.
-}
aliasSentinelLimit : Int
aliasSentinelLimit =
    998


{-| The alias-sentinel budget, refused BY NAME before conversion. `convert` and
`collectFile` are pure (no error channel), so the refusal lives at the
annotation door's first seat that HAS one (`firstBadBinder`, which the checker
runs before any inference). Fail-closed: an over-budget module is refused
rather than allowed to wrap into another alias's range or into the binder
range.
-}
aliasBudgetRefusal : List (Node Declaration) -> Maybe ( Node TA.TypeAnnotation, String )
aliasBudgetRefusal decls =
    let
        aliases =
            List.filterMap
                (\node ->
                    case Node.value node of
                        AliasDeclaration alias ->
                            Just alias

                        _ ->
                            Nothing
                )
                decls
    in
    case List.drop aliasSentinelLimit aliases of
        over :: _ ->
            Just
                ( over.typeAnnotation
                , "too many type aliases in one module: each alias numbers its own "
                    ++ ByteString.fromInt aliasSentinelStride
                    ++ "-id sentinel range and only "
                    ++ ByteString.fromInt aliasSentinelLimit
                    ++ " such ranges fit above the nested-binder range"
                )

        [] ->
            Nothing


firstAnnotationHole : List (Node Declaration) -> Maybe (Node TA.TypeAnnotation)
firstAnnotationHole decls =
    firstFound (List.map declarationHole decls)


{-| The first `_` (`HoleType`) node in an annotation the CLOSE does not cover
(M1 U2): a type alias's body, a constructor's argument or result, a port's
type. A FUNCTION SIGNATURE's hole is closed at the clause (it has a body whose
demands determine it); these positions have no clause to close at, so the
unit's door still refuses them BY NAME rather than letting a hole variable leak
into an alias body or a constructor scheme.
-}
firstUnclosableHole : List (Node Declaration) -> Maybe (Node TA.TypeAnnotation)
firstUnclosableHole decls =
    firstFound (List.map unclosableHole decls)


unclosableHole : Node Declaration -> Maybe (Node TA.TypeAnnotation)
unclosableHole decl =
    case Node.value decl of
        FunctionDeclaration _ ->
            Nothing

        AliasDeclaration alias ->
            firstHoleIn alias.typeAnnotation

        CustomTypeDeclaration custom ->
            firstFound (List.map constructorHole custom.constructors)

        PortDeclaration sig ->
            firstHoleIn sig.typeAnnotation

        InfixDeclaration _ ->
            Nothing

        Destructuring _ _ ->
            Nothing


declarationHole : Node Declaration -> Maybe (Node TA.TypeAnnotation)
declarationHole decl =
    case Node.value decl of
        FunctionDeclaration fn ->
            case fn.signature of
                Just (Node _ sig) ->
                    firstHoleIn sig.typeAnnotation

                Nothing ->
                    Nothing

        AliasDeclaration alias ->
            firstHoleIn alias.typeAnnotation

        CustomTypeDeclaration custom ->
            firstFound (List.map constructorHole custom.constructors)

        PortDeclaration sig ->
            firstHoleIn sig.typeAnnotation

        InfixDeclaration _ ->
            Nothing

        Destructuring _ _ ->
            Nothing


constructorHole : Node SyntaxType.ValueConstructor -> Maybe (Node TA.TypeAnnotation)
constructorHole ctor =
    let
        valueConstructor =
            Node.value ctor
    in
    case firstFound (List.map firstHoleIn valueConstructor.arguments) of
        Just found ->
            Just found

        Nothing ->
            case valueConstructor.result of
                Just result ->
                    firstHoleIn result

                Nothing ->
                    Nothing


{-| The first `_` (`HoleType`) node in an annotation, pre-order: the node the
unit's door reports, so the refusal carries the HOLE's own range rather than
the declaration's.
-}
firstHoleIn : Node TA.TypeAnnotation -> Maybe (Node TA.TypeAnnotation)
firstHoleIn node =
    case Node.value node of
        TA.HoleType ->
            Just node

        TA.Typed _ args ->
            firstFound (List.map firstHoleIn args)

        TA.Tupled ts ->
            firstFound (List.map firstHoleIn ts)

        TA.Record fields ->
            firstHoleInFields fields

        TA.GenericRecord _ (Node _ recordDef) ->
            firstHoleInFields recordDef

        TA.FunctionTypeAnnotation left right ->
            firstFound [ firstHoleIn left, firstHoleIn right ]

        TA.Bound _ inner ->
            firstHoleIn inner

        TA.Given inner ->
            firstHoleIn inner

        TA.GenericType _ ->
            Nothing

        TA.Unit ->
            Nothing


firstHoleInFields : List (Node TA.RecordField) -> Maybe (Node TA.TypeAnnotation)
firstHoleInFields fields =
    firstFound (List.map (\field -> firstHoleIn (Tuple.second (Node.value field))) fields)


declarationBadBinder : Node Declaration -> Maybe ( Node TA.TypeAnnotation, String )
declarationBadBinder decl =
    case Node.value decl of
        FunctionDeclaration fn ->
            firstFound
                ((case fn.signature of
                    Just (Node _ sig) ->
                        [ annotationBadBinder False sig.typeAnnotation ]

                    Nothing ->
                        []
                 )
                    ++ List.map (annotationBadBinder True) (letSignatures (Node.value fn.declaration).expression)
                )

        AliasDeclaration alias ->
            annotationBadBinder False alias.typeAnnotation

        CustomTypeDeclaration custom ->
            firstFound (List.map constructorBadBinder custom.constructors)

        PortDeclaration sig ->
            annotationBadBinder False sig.typeAnnotation

        InfixDeclaration _ ->
            Nothing

        Destructuring _ e ->
            firstFound (List.map (annotationBadBinder True) (letSignatures e))


constructorBadBinder : Node SyntaxType.ValueConstructor -> Maybe ( Node TA.TypeAnnotation, String )
constructorBadBinder ctor =
    let
        valueConstructor =
            Node.value ctor
    in
    case firstFound (List.map (annotationBadBinder False) valueConstructor.arguments) of
        Just found ->
            Just found

        Nothing ->
            case valueConstructor.result of
                Just result ->
                    annotationBadBinder False result

                Nothing ->
                    Nothing


{-| A constructor whose per-constructor RESULT annotation is not headed by the
type it belongs to. The lowering matches a constructor's arm by its ADT TAG,
and a value of some OTHER type (`{ f : Int }`, an alias of a record, another
ADT) carries no such tag: the program would compile — the checker unifies the
result with the scrutinee's column and coverage keeps the row — and then die
`non-exhaustive case` at runtime (MEASURED on 77e5312 by the A4 pattern-seat
review: `type T = Mk : Int -> { f : Int }`, native AND interp), or the arm
would be dead code.

The criterion is exactly "the result is this declaration's type, spelled the
way the declaration names it": a BARE `Typed` reference whose name is the
declared type's. A literal record, an alias of a record and a foreign ADT are
the same representation clash, so one rule refuses all three (an alias spelling
of the record result — `Mk : Int -> R` — is MEASURED compile-then-die too,
which is why the narrow "bare record only" reading would leave the class open).
A QUALIFIED reference is refused too: the walk would need the unit's import
table to tell another module's `T` from a self-qualified `T`, and a `Mk` whose
result is a foreign same-named type is the same clash — so the honest spelling
is the bare one the declaration itself uses. A parameterised result of the
declared type (`Mk : Int -> T Int`) is fine: it is a bare `T` application, so
the tag the lowering tests is the right one.

Refused BY NAME at the unit's door, the first seat that has an error channel —
`ctorScheme`/`collectFile` are pure, the same reason `firstBadBinder` lives
here. Runs AFTER the annotation-position rules so a `_`/binder/`given` in a
constructor's result keeps its own named sentence.
-}
firstForeignCtorResult : List (Node Declaration) -> Maybe ( Node TA.TypeAnnotation, String )
firstForeignCtorResult decls =
    firstFound (List.map declarationForeignCtorResult decls)


declarationForeignCtorResult : Node Declaration -> Maybe ( Node TA.TypeAnnotation, String )
declarationForeignCtorResult decl =
    case Node.value decl of
        CustomTypeDeclaration custom ->
            let
                typeName =
                    nodeString custom.name
            in
            firstFound (List.map (constructorForeignCtorResult typeName) custom.constructors)

        _ ->
            Nothing


constructorForeignCtorResult : String -> Node SyntaxType.ValueConstructor -> Maybe ( Node TA.TypeAnnotation, String )
constructorForeignCtorResult typeName ctor =
    let
        valueConstructor =
            Node.value ctor
    in
    case valueConstructor.result of
        Just result ->
            if resultHeadsWith typeName result then
                Nothing

            else
                Just ( result, foreignCtorResultMessage typeName valueConstructor.name )

        Nothing ->
            Nothing


resultHeadsWith : String -> Node TA.TypeAnnotation -> Bool
resultHeadsWith typeName node =
    case Node.value node of
        TA.Typed (Node _ ( modName, head )) _ ->
            List.isEmpty modName && head == typeName

        _ ->
            False


foreignCtorResultMessage : String -> Node String -> String
foreignCtorResultMessage typeName nameNode =
    "the result type of constructor `"
        ++ nodeString nameNode
        ++ "` is not `"
        ++ typeName
        ++ "`: a constructor's result must be the type it belongs to, because its arm is matched by that type's TAG — a record (or an alias of one) has no tag, so no pattern can match a constructor that produces one. To pattern-match a record, declare it as a type alias and use the ALIAS's own constructor (`type alias R = { f : Int }`, then `case r of R v -> v`)"


annotationBadBinder : Bool -> Node TA.TypeAnnotation -> Maybe ( Node TA.TypeAnnotation, String )
annotationBadBinder topAllowed node =
    case mispositioned True topAllowed node of
        Just binder ->
            Just ( binder, positionMessage )

        Nothing ->
            case shadowingBinder node of
                Just binder ->
                    Just ( binder, shadowMessage )

                Nothing ->
                    Nothing


{-| The position walk. TWO flags, the same pair `polyPositionsOk` (the walk on
the CONVERTED type) carries, so the two halves of the rule cannot disagree:

  - `onSpine` — the node is on a scheme's arrow spine: the DOMAIN of any arrow
    reached on the spine is an argument position, and a `let` annotation's own
    type and a record field's type open a spine of their own. Everything inside
    a type constructor, tuple or `Typed` application is walked OFF the spine,
    even under a legal position.
  - `allowed` — a binder is legal exactly here: an argument position, an
    arrow's RESULT side, a record field, or (A2b) the top of a `let`
    annotation's own scheme.

The top of a DECLARATION's annotation is `( True, False )` — on the spine but
not itself a legal position, so a binder wrapping a whole signature or an alias
body is still refused.
-}
mispositioned : Bool -> Bool -> Node TA.TypeAnnotation -> Maybe (Node TA.TypeAnnotation)
mispositioned onSpine allowed node =
    case Node.value node of
        TA.Bound _ inner ->
            if allowed then
                mispositioned True True inner

            else
                Just node

        -- A constraint's own annotation is the class application's ARGUMENT,
        -- never a legal position, so the walk descends with both flags False
        -- (a `Bound` inside the constraint is refused there, at its own node).
        TA.Given inner ->
            mispositioned False False inner

        -- The DOMAIN of an arrow on the spine is an argument position; its
        -- RESULT side is one too (A2b), so a spine arrow opens both. An arrow
        -- OFF the spine (inside a tuple, a constructor argument, a `List`)
        -- opens nothing: both sides are refused.
        TA.FunctionTypeAnnotation left right ->
            case mispositioned onSpine onSpine left of
                Just found ->
                    Just found

                Nothing ->
                    mispositioned onSpine onSpine right

        TA.Typed _ args ->
            firstFound (List.map (mispositioned False False) args)

        TA.Tupled ts ->
            firstFound (List.map (mispositioned False False) ts)

        TA.Record fields ->
            firstFound (List.map fieldMispositioned fields)

        TA.GenericRecord _ (Node _ recordDef) ->
            firstFound (List.map fieldMispositioned recordDef)

        TA.Unit ->
            Nothing

        TA.GenericType _ ->
            Nothing

        TA.HoleType ->
            Nothing


{-| A record field's type is a legal position of its own (A2b), and its arrow
spine is legal under it.
-}
fieldMispositioned : Node TA.RecordField -> Maybe (Node TA.TypeAnnotation)
fieldMispositioned field =
    mispositioned True True (Tuple.second (Node.value field))


{-| Every `let`-embedded SIGNATURE in an expression, depth-first.

THE GAP THIS CLOSES (A2b §9-iii, MEASURED): `firstBadBinder` and
`firstBadPolyPosition` read DECLARATIONS, and a `let` function's signature lives
inside an expression (`Elm.Syntax.Expression.LetBlock`), so before this walk
`let f : ( (type a. a -> a), Int ) = …` COMPILED — a binder in a TUPLE inside a
let annotation, a position the rule refuses in every other annotation site,
because neither walk ever saw the annotation.

The walk is only a COLLECTOR: the position and no-shadowing rules are the same
functions the declaration sites use (`annotationBadBinder True`, where the top
of a `let` annotation is a legal position), so the let position cannot drift
from the rest of the rule.
-}
letSignatures : Node Expression -> List (Node TA.TypeAnnotation)
letSignatures (Node _ expr) =
    case expr of
        Expression.LetExpression block ->
            List.concatMap letDeclarationSignatures block.declarations
                ++ letSignatures block.expression

        Expression.LambdaExpression lam ->
            letSignatures lam.expression

        Expression.Application nodes ->
            List.concatMap letSignatures nodes

        Expression.OperatorApplication _ _ left right ->
            letSignatures left ++ letSignatures right

        Expression.IfBlock cond thenBranch elseBranch ->
            letSignatures cond ++ letSignatures thenBranch ++ letSignatures elseBranch

        Expression.CaseExpression block ->
            letSignatures block.expression
                ++ List.concatMap (\( _, branch ) -> letSignatures branch) block.cases

        Expression.RecordExpr setters ->
            List.concatMap (\setter -> letSignatures (recordSetterValue setter)) setters

        Expression.RecordUpdateExpression _ setters ->
            List.concatMap (\setter -> letSignatures (recordSetterValue setter)) setters

        Expression.TypedQuote quote ->
            letSignatures quote.body
                ++ letSignatures quote.desugared
                ++ (case quote.binder of
                        Just binder ->
                            letSignatures binder

                        Nothing ->
                            []
                   )

        Expression.Negation e ->
            letSignatures e

        Expression.ParenthesizedExpression e ->
            letSignatures e

        Expression.TupledExpression xs ->
            List.concatMap letSignatures xs

        Expression.ListExpr xs ->
            List.concatMap letSignatures xs

        Expression.RecordAccess e _ ->
            letSignatures e

        Expression.InsertionValue e ->
            letSignatures e

        Expression.SpliceHole e ->
            letSignatures e

        _ ->
            []


letDeclarationSignatures : Node Expression.LetDeclaration -> List (Node TA.TypeAnnotation)
letDeclarationSignatures (Node _ decl) =
    case decl of
        Expression.LetFunction fn ->
            (case fn.signature of
                Just (Node _ sig) ->
                    [ sig.typeAnnotation ]

                Nothing ->
                    []
            )
                ++ letSignatures (Node.value fn.declaration).expression

        Expression.LetDestructuring _ e ->
            letSignatures e


recordSetterValue : Node Expression.RecordSetter -> Node Expression
recordSetterValue (Node _ ( _, value )) =
    value


{-| The no-shadowing walk, SCOPE-AWARE: a binder is refused only where its name
cannot be told apart from another occurrence — exactly what the converter's name
map cannot express.

`bindBinderNames` makes a binder's scope real: it binds the names to fresh
variables for the body, and the `TA.Bound` arm of `convert` RESTORES the outer
map afterwards, so two INDEPENDENT binders reusing one name get distinct
variables. The map is still first-use-wins and global, so a name BOUND in one
place and used FREE in another is one key. Two clauses, both by name:

1. an ENCLOSING binder already binds the name (true shadowing);
2. the name occurs as a generic OUTSIDE the binder's body where NO enclosing
   binder binds it — the `rank2_shadow` shape `(type a. a -> a) -> a -> a`,
   whose result `a` the reader and the converter would disagree about.

Sibling binders reusing a name (`(type a. a -> a) -> (type a. a -> a) -> Int`)
break neither clause — every occurrence is inside a binder that binds it — so
that spelling is alpha-equivalent to the distinct-names one and is LEGAL. The
pre-U2-fix rule counted NAME OCCURRENCES annotation-wide and refused it.
-}
shadowingBinder : Node TA.TypeAnnotation -> Maybe (Node TA.TypeAnnotation)
shadowingBinder whole =
    let
        scan =
            shadowScan [] whole
    in
    case scan.refused of
        Just binder ->
            Just binder

        Nothing ->
            firstFound
                (List.map
                    (\( names, binderNode ) ->
                        if List.any (\name -> List.member name scan.free) names then
                            Just binderNode

                        else
                            Nothing
                    )
                    scan.binders
                )


{-| What a scope-aware no-shadowing walk found: every binder in pre-order with
the names it binds, every occurrence of a name that NO enclosing binder binds (a
FREE occurrence), and the first binder that rebinds an enclosing one's name.
-}
type alias ShadowScan =
    { binders : List ( List String, Node TA.TypeAnnotation )
    , free : List String
    , refused : Maybe (Node TA.TypeAnnotation)
    }


shadowScan : List String -> Node TA.TypeAnnotation -> ShadowScan
shadowScan enclosing node =
    case Node.value node of
        TA.Bound names inner ->
            let
                bound =
                    List.map Node.value names

                innerScan =
                    shadowScan (bound ++ enclosing) inner
            in
            { binders = ( bound, node ) :: innerScan.binders
            , free = innerScan.free
            , refused =
                if List.any (\name -> List.member name enclosing) bound then
                    Just node

                else
                    innerScan.refused
            }

        -- A `given` constraint (A3 U1) binds nothing: the walk descends into the
        -- constraint so a name USED there is still seen, and the marker's own
        -- position adds no binder.
        TA.Given inner ->
            shadowScan enclosing inner

        TA.GenericType name ->
            freeUse enclosing name

        TA.FunctionTypeAnnotation left right ->
            mergeScans [ shadowScan enclosing left, shadowScan enclosing right ]

        TA.Typed _ args ->
            mergeScans (List.map (shadowScan enclosing) args)

        TA.Tupled ts ->
            mergeScans (List.map (shadowScan enclosing) ts)

        TA.Record fields ->
            shadowScanFields enclosing fields

        TA.GenericRecord (Node _ tailName) (Node _ recordDef) ->
            -- The tail name is a USE of a type variable, not a binder.
            mergeScans [ freeUse enclosing tailName, shadowScanFields enclosing recordDef ]

        TA.Unit ->
            emptyScan

        TA.HoleType ->
            emptyScan


shadowScanFields : List String -> List (Node TA.RecordField) -> ShadowScan
shadowScanFields enclosing fields =
    mergeScans (List.map (\field -> shadowScan enclosing (Tuple.second (Node.value field))) fields)


freeUse : List String -> String -> ShadowScan
freeUse enclosing name =
    if List.member name enclosing then
        emptyScan

    else
        -- Spelled out rather than `{ emptyScan | free = ... }`: the tree's
        -- checker requires a record-update base to be a LOCAL variable and
        -- `emptyScan` is a top-level value (MEASURED: `--emit-check` refuses
        -- `record update base must be a local variable`).
        { binders = [], free = [ name ], refused = Nothing }


mergeScans : List ShadowScan -> ShadowScan
mergeScans scans =
    { binders = List.concatMap .binders scans
    , free = List.concatMap .free scans
    , refused = firstFound (List.map .refused scans)
    }


emptyScan : ShadowScan
emptyScan =
    { binders = [], free = [], refused = Nothing }


firstFound : List (Maybe a) -> Maybe a
firstFound items =
    case List.filterMap identity items of
        found :: _ ->
            Just found

        [] ->
            Nothing



-- ================= THE POSITION RULE AT THE CONVERTED TYPE =================


{-| The POSITION rule re-run on the CONVERTED type, AFTER alias expansion, at
every scheme boundary — the half the syntactic walk (`mispositioned`) cannot do.

`mispositioned` reads the annotation the program WROTE, where an alias is just a
name. So `type alias F = (type a. a -> a) -> Int` is legal on its own (the
binder is F's own arrow domain), but `type alias R = { g : F }` then composes
that polytype into a RECORD FIELD, which only this walk can see: MEASURED
before this walk existed, `mk : F` / `use : R -> Int` / `main = use { g = mk }`
COMPILED end-to-end. Same bypass through `List F`. A2b U1 then made the field
position legal and U2 added its CHECK, so the walk admits a field; the
positions below are what it still refuses by name.

THE RULE, on the expanded type: a `TForall` may sit only in a function's
argument position, an arrow's RESULT position, or a record field — the
positions A2b legalized (a `let` annotation's own scheme is walked by
`letBadPolyPosition`, which starts with the top allowed). Everywhere else — a
tuple element, a constructor argument or result, a type-constructor argument,
and, the case the syntactic walk misses, INSIDE a `TFun` that is itself in one
of those positions — it is refused with the position rule's message.

The two flags say which of the two states a position is in:

  - `onSpine` — we are on a scheme's arrow spine, so a `TFun` HERE opens legal
    positions on BOTH sides (its domain and its result);
  - `inDomain` — a binder is ALLOWED exactly here.

The top of a DECLARATION's scheme type is `( True, False )`: on the spine but
not itself a legal position, so a `TForall` wrapping the whole type (an alias
body `(type a. a -> a)` with nothing outside it) is still refused. A record
field is `( True, True )`: the field's own type is legal and its arrow spine is
legal under it.
-}
polyPositionsOk : Bool -> Bool -> Type -> Maybe Type
polyPositionsOk onSpine inDomain t =
    case t of
        TVar _ ->
            Nothing

        TLabel _ ->
            Nothing

        TForall _ body ->
            if inDomain then
                polyPositionsOk True True body

            else
                Just t

        TFun a b ->
            -- A `TFun` ON THE SPINE opens a legal position on BOTH sides: its
            -- domain is an argument position and its result is a result
            -- position (A2b). OFF the spine (inside a tuple, a constructor
            -- argument, a `List`) it opens nothing, so a binder in either side
            -- is refused.
            case polyPositionsOk onSpine onSpine a of
                Just bad ->
                    Just bad

                Nothing ->
                    polyPositionsOk onSpine onSpine b

        TCon _ args ->
            firstFound (List.map (polyPositionsOk False False) args)

        TApp head args ->
            -- A `TApp` opens no position of its own: recurse with the flags it
            -- was handed, as a constructor application does.
            case polyPositionsOk onSpine inDomain head of
                Just bad ->
                    Just bad

                Nothing ->
                    firstFound (List.map (polyPositionsOk False False) args)

        TTuple ts ->
            firstFound (List.map (polyPositionsOk False False) ts)

        TRecord row ->
            -- A record FIELD's type is a legal position of its own (A2b), and
            -- its arrow spine is legal under it.
            firstFound (List.map (\( _, ft ) -> polyPositionsOk True True ft) row.fields)


{-| The CONVERTED half of `firstBadBinder`: the first declaration whose expanded
type puts a `TForall` off the arrow spine, with the position rule's message.
Run at the unit's door beside the syntactic walk, which keeps the precise node
for every annotation the program spells out and this one closes the alias route.

A signature/constructor is read from the merged environment (it already holds
this unit's own converted schemes); an alias body and a port signature are
converted here, since `collectFile` stores an alias's body but no port's.
-}
firstBadPolyPosition : Env -> File.File -> Maybe ( Node TA.TypeAnnotation, String )
firstBadPolyPosition env file =
    let
        self =
            ByteString.join "." (moduleNameOf file)

        -- Ports and `let` signatures are not collected into the Env (see
        -- `collectFile`), so their annotations are converted here.
        ownCtx =
            unitCtx file
    in
    firstFound (List.map (declarationBadPolyPosition env self ownCtx) file.declarations)


declarationBadPolyPosition : Env -> String -> Ctx -> Node Declaration -> Maybe ( Node TA.TypeAnnotation, String )
declarationBadPolyPosition env self ownCtx decl =
    case Node.value decl of
        FunctionDeclaration fn ->
            firstFound
                ((case fn.signature of
                    Just (Node _ sig) ->
                        [ schemeBadPolyPosition env sig.typeAnnotation env.values (self ++ "." ++ nodeString sig.name) ]

                    Nothing ->
                        []
                 )
                    ++ List.map (letBadPolyPosition env ownCtx) (letSignatures (Node.value fn.declaration).expression)
                )

        AliasDeclaration aliasDecl ->
            case Dict.get (self ++ "." ++ nodeString aliasDecl.name) env.aliases of
                Just alias ->
                    typeBadPolyPosition env aliasDecl.typeAnnotation alias.body

                Nothing ->
                    Nothing

        CustomTypeDeclaration custom ->
            firstFound (List.map (ctorBadPolyPosition env self) custom.constructors)

        PortDeclaration sig ->
            let
                ( t, _ ) =
                    convert ownCtx (Node.value sig.typeAnnotation)
            in
            typeBadPolyPosition env sig.typeAnnotation t

        InfixDeclaration _ ->
            Nothing

        Destructuring _ e ->
            firstFound (List.map (letBadPolyPosition env ownCtx) (letSignatures e))


ctorBadPolyPosition : Env -> String -> Node SyntaxType.ValueConstructor -> Maybe ( Node TA.TypeAnnotation, String )
ctorBadPolyPosition env self ctor =
    let
        valueConstructor =
            Node.value ctor

        -- The ctor scheme is its arguments folded into the result, so the
        -- ARGUMENTS are arrow domains (legal) and the result is not. The
        -- refusal is reported at the first annotation the ctor does spell.
        annNode =
            case valueConstructor.arguments of
                first :: _ ->
                    Just first

                [] ->
                    valueConstructor.result
    in
    case annNode of
        Just ann ->
            schemeBadPolyPosition env ann env.ctors (self ++ "." ++ nodeString valueConstructor.name)

        Nothing ->
            Nothing


schemeBadPolyPosition : Env -> Node TA.TypeAnnotation -> Dict String Scheme -> String -> Maybe ( Node TA.TypeAnnotation, String )
schemeBadPolyPosition env ann table qname =
    case Dict.get qname table of
        Just scheme ->
            typeBadPolyPosition env ann scheme.body

        Nothing ->
            Nothing


{-| A `let`-embedded signature's own scheme: the top of a LET annotation is a
legal position (A2b), unlike the top of a declaration's signature, so the walk
starts at `( True, True )`.
-}
letBadPolyPosition : Env -> Ctx -> Node TA.TypeAnnotation -> Maybe ( Node TA.TypeAnnotation, String )
letBadPolyPosition env ctx ann =
    let
        ( t, _ ) =
            convert ctx (Node.value ann)
    in
    case expandAliases env t Uni.emptyState of
        Ok ( expanded, _ ) ->
            case polyPositionsOk True True expanded of
                Just _ ->
                    Just ( ann, positionMessage )

                Nothing ->
                    Nothing

        Err _ ->
            Nothing


{-| A2b U3 — THE LET SEAT's input: every `let`-embedded signature that SPELLS a
nested `type` binder, converted to a TYPE and keyed by the annotation's own
range (`Type.Infer.inferLetFunction` looks its binding up there, because the
converter and the unit's type table live in this module).

Only annotations that spell a binder are converted. Every OTHER `let` signature
is still IGNORED by the checker — the pre-existing drop-not-trust behaviour,
unchanged by A2b: `inferLetFunction` reads `fn.signature` only when this table
has an entry, so the table must not grow a monomorphic entry per `let` signature
in the unit.

The alias route is NOT covered: an alias composing a binder into a legal `let`
position has no `Bound` node for this collector to see, so such an annotation
keeps being dropped (the door's converted walk, `letBadPolyPosition`, is what
still VALIDATES it).
-}
letSignatureTypes : File.File -> List ( Range, Type )
letSignatureTypes file =
    let
        base =
            unitCtx file
    in
    List.concatMap (declLetSignatureTypes base) file.declarations


declLetSignatureTypes : Ctx -> Node Declaration -> List ( Range, Type )
declLetSignatureTypes base decl =
    let
        anns =
            case Node.value decl of
                FunctionDeclaration fn ->
                    letSignatures (Node.value fn.declaration).expression

                Destructuring _ e ->
                    letSignatures e

                _ ->
                    []
    in
    List.foldl
        (\ann acc ->
            if spellsBinder (Node.value ann) then
                -- A FRESH converter context per annotation: `convert`'s name map
                -- is first-use-wins, so one shared context would give two
                -- independent `let` signatures' generics the SAME variable.
                ( Node.range ann
                , Tuple.first
                    (convert
                        { base | vars = Dict.empty, next = 0, step = 1, binders = 0, holes = [] }
                        (Node.value ann)
                    )
                )
                    :: acc

            else
                acc
        )
        []
        anns


{-| Does this annotation SPELL a nested `type <names> .` binder anywhere? The
collector's filter (see `letSignatureTypes`).
-}
spellsBinder : TA.TypeAnnotation -> Bool
spellsBinder ann =
    case ann of
        TA.Bound _ _ ->
            True

        TA.Typed _ args ->
            List.any (\arg -> spellsBinder (Node.value arg)) args

        TA.Tupled ts ->
            List.any (\t -> spellsBinder (Node.value t)) ts

        TA.Record fields ->
            List.any (\( _, t ) -> spellsBinder (Node.value t)) (List.map Node.value fields)

        TA.GenericRecord _ (Node _ recordDef) ->
            List.any (\( _, t ) -> spellsBinder (Node.value t)) (List.map Node.value recordDef)

        TA.FunctionTypeAnnotation left right ->
            spellsBinder (Node.value left) || spellsBinder (Node.value right)

        TA.Given inner ->
            spellsBinder (Node.value inner)

        _ ->
            False


{-| The converter context for THIS unit's own annotations: its type-name table
and module name, with a fresh variable space. Ports, `let` signatures and alias
bodies are not collected into the Env, so their annotations are converted here.
The row/label kind prescans `signatureScheme` runs do not matter to a position
walk or to a `let` annotation.
-}
unitCtx : File.File -> Ctx
unitCtx file =
    { self = ByteString.join "." (moduleNameOf file)
    , typeTable = buildTypeTable file.declarations file.imports
    , typeKinds = collectFileTypeKinds (ByteString.join "." (moduleNameOf file)) file.declarations
    , vars = Dict.empty
    , next = 0
    , step = 1
    , labelBinders = []
    , binders = 0
    , holes = []
    }


typeBadPolyPosition : Env -> Node TA.TypeAnnotation -> Type -> Maybe ( Node TA.TypeAnnotation, String )
typeBadPolyPosition env ann t =
    case expandAliases env t Uni.emptyState of
        Ok ( expanded, _ ) ->
            case polyPositionsOk True False expanded of
                Just _ ->
                    Just ( ann, positionMessage )

                Nothing ->
                    Nothing

        -- A malformed alias application is the INSTANTIATION site's error (it
        -- has the use site's range); a position walk must not report it.
        Err _ ->
            Nothing


-- ==================== THE IMPLICIT PARAMETER'S CONVERTED WALK ====================


{-| The CONVERTED half of `firstGiven` (A3 U2): the first declaration whose
EXPANDED type puts a `given` constraint off the one legal seat (a function
signature's top-level parameter), or whose `given` declaration is not a class
application at all.

Why a second walk. `convert` now records the marker (`TCon "$given" [C t]`), so
a constraint that a NAME hides — an alias composing one into a field, a result,
a constructor argument — is visible only AFTER `expandAliases`. The syntactic
walk refuses an alias body at the alias's own node, which closes the direct
route; this one closes the composed route, exactly as `firstBadPolyPosition`
does for the rank-2 binder (the PH2 alias lesson).

The message is `firstGiven`'s single one now (the PARKED seat was retired with
A3 P6/U4 — a `TForall` restarts the spine, see `givenPositionsOk`). An instance
declaration is checked here too,
because its signature is the table's row: `given f : Int -> Int` is refused by
name rather than silently entering no table.
-}
firstBadGivenPosition : Env -> File.File -> Maybe ( Node TA.TypeAnnotation, String )
firstBadGivenPosition env file =
    let
        self =
            ByteString.join "." (moduleNameOf file)

        -- Ports are not collected into the Env (see `collectFile`), so their
        -- annotation is converted here — the same shape `firstBadPolyPosition`
        -- uses; the row/label kind prescans do not matter to a POSITION walk.
        portCtx =
            { self = self
            , typeTable = buildTypeTable file.declarations file.imports
            , typeKinds = collectFileTypeKinds self file.declarations
            , vars = Dict.empty
            , next = 0
            , step = 1
            , labelBinders = []
            , binders = 0
            , holes = []
            }
    in
    firstFound (List.map (declarationBadGivenPosition env self portCtx) file.declarations)


declarationBadGivenPosition : Env -> String -> Ctx -> Node Declaration -> Maybe ( Node TA.TypeAnnotation, String )
declarationBadGivenPosition env self portCtx decl =
    case Node.value decl of
        FunctionDeclaration fn ->
            case fn.signature of
                Just (Node _ sig) ->
                    let
                        qname =
                            self ++ "." ++ nodeString sig.name

                        declared =
                            Dict.get qname env.values
                    in
                    if fn.isGiven then
                        case declared of
                            Just scheme ->
                                case scheme.body of
                                    TCon _ _ ->
                                        -- An instance's own signature is a
                                        -- class application, so its spine
                                        -- opens no legal seat: a `given`
                                        -- inside it is off-position.
                                        schemeBadGivenPosition env sig.typeAnnotation env.values qname False

                                    _ ->
                                        Just ( sig.typeAnnotation, givenDeclarationMessage )

                            Nothing ->
                                Nothing

                    else
                        -- A clause's signature: its top-level domains ARE the
                        -- legal seats.
                        schemeBadGivenPosition env sig.typeAnnotation env.values qname True

                Nothing ->
                    Nothing

        AliasDeclaration aliasDecl ->
            case Dict.get (self ++ "." ++ nodeString aliasDecl.name) env.aliases of
                Just alias ->
                    typeBadGivenPosition env aliasDecl.typeAnnotation alias.body

                Nothing ->
                    Nothing

        CustomTypeDeclaration custom ->
            firstFound (List.map (ctorBadGivenPosition env self) custom.constructors)

        PortDeclaration sig ->
            let
                ( t, _ ) =
                    convert portCtx (Node.value sig.typeAnnotation)
            in
            typeBadGivenPosition env sig.typeAnnotation t

        InfixDeclaration _ ->
            Nothing

        Destructuring _ _ ->
            Nothing


ctorBadGivenPosition : Env -> String -> Node SyntaxType.ValueConstructor -> Maybe ( Node TA.TypeAnnotation, String )
ctorBadGivenPosition env self ctor =
    let
        valueConstructor =
            Node.value ctor

        annNode =
            case valueConstructor.arguments of
                first :: _ ->
                    Just first

                [] ->
                    valueConstructor.result
    in
    case annNode of
        Just ann ->
            schemeBadGivenPosition env ann env.ctors (self ++ "." ++ nodeString valueConstructor.name) False

        Nothing ->
            Nothing


schemeBadGivenPosition : Env -> Node TA.TypeAnnotation -> Dict String Scheme -> String -> Bool -> Maybe ( Node TA.TypeAnnotation, String )
schemeBadGivenPosition env ann table qname onSpine =
    case Dict.get qname table of
        Just scheme ->
            typeBadGivenPositionOn onSpine env ann scheme.body

        Nothing ->
            Nothing


typeBadGivenPosition : Env -> Node TA.TypeAnnotation -> Type -> Maybe ( Node TA.TypeAnnotation, String )
typeBadGivenPosition env ann t =
    typeBadGivenPositionOn False env ann t


typeBadGivenPositionOn : Bool -> Env -> Node TA.TypeAnnotation -> Type -> Maybe ( Node TA.TypeAnnotation, String )
typeBadGivenPositionOn onSpine env ann t =
    case expandAliases env t Uni.emptyState of
        Ok ( expanded, _ ) ->
            case givenPositionsOk onSpine False expanded of
                Just message ->
                    Just ( ann, message )

                Nothing ->
                    Nothing

        -- A malformed alias application is the INSTANTIATION site's error (it
        -- has the use site's range); a position walk must not report it.
        Err _ ->
            Nothing


{-| The position walk over a CONVERTED type: `onSpine` says we are still on a
function signature's top-level arrow chain, `inDomain` that a constraint is
ALLOWED exactly here. A `TForall` above a marker RESTARTS the spine, the
converted twin of the syntactic walk's `TA.Bound` arm: the binder's body is a
function type of its own, so its domains are dictionary positions (A3 P6/U4 —
the parked seat is retired; `givenParameterNodes` says which of those
constraints are resolved at a clause and which are deferred).
-}
givenPositionsOk : Bool -> Bool -> Type -> Maybe String
givenPositionsOk onSpine inDomain t =
    case t of
        TCon name args ->
            if name == givenWrapperName then
                if onSpine && inDomain then
                    -- Inside the constraint nothing is a legal seat.
                    firstFound (List.map (givenPositionsOk False False) args)

                else
                    Just givenPositionMessage

            else
                firstFound (List.map (givenPositionsOk False False) args)

        TFun a b ->
            case givenPositionsOk onSpine onSpine a of
                Just message ->
                    Just message

                Nothing ->
                    givenPositionsOk onSpine False b

        TApp head args ->
            case givenPositionsOk onSpine inDomain head of
                Just message ->
                    Just message

                Nothing ->
                    firstFound (List.map (givenPositionsOk False False) args)

        TTuple ts ->
            firstFound (List.map (givenPositionsOk False False) ts)

        TRecord row ->
            firstFound (List.map (\( _, ft ) -> givenPositionsOk False False ft) row.fields)

        TForall _ body ->
            givenPositionsOk True False body

        TVar _ ->
            Nothing

        TLabel _ ->
            Nothing


moduleNameOf : File.File -> List String
moduleNameOf file =
    case file.moduleDefinition of
        Node _ modDef ->
            SyntaxModule.moduleName modDef



-- ======================= MERGING / LOOKUP =======================


merge : Env -> Env -> Env
merge a b =
    { values = Dict.union a.values b.values
    , ctors = Dict.union a.ctors b.ctors
    , aliases = Dict.union a.aliases b.aliases
    , infixes = mergeInfixes a.infixes b.infixes
    , instances = mergeInstances a.instances b.instances
    , holes = Dict.union a.holes b.holes
    }


{-| Instance tables UNION BY APPENDING (like `mergeInfixes`): two modules may
each declare an instance of one class, and BOTH must stay visible — the
resolver's ambiguity refusal is the whole reason the table exists, so a
`Dict.union` (first wins) would silently drop one and make an ambiguous program
resolve. Rows are deduped by (module, name), so a file collected twice (the
same module in two groups) does not double a row.
-}
mergeInstances : Dict String (List Instance) -> Dict String (List Instance) -> Dict String (List Instance)
mergeInstances a b =
    List.foldl
        (\( cls, rows ) acc ->
            Dict.update cls
                (\old -> Just (List.foldl appendUniqueInstance (Maybe.withDefault [] old) rows))
                acc
        )
        a
        (Dict.toList b)


{-| Operator tables UNION by appending (both sides' declarations survive, in
collection order): the whole point of the table is that `|=` declared by two
modules keeps BOTH implementations visible, so the value-position rule can pick
the one that is not the module's own.  `Dict.union` (first wins) would silently
drop the second, which is the case elm/parser creates.
-}
mergeInfixes : Dict String (List String) -> Dict String (List String) -> Dict String (List String)
mergeInfixes a b =
    List.foldl
        (\( op, impls ) acc ->
            Dict.update op (\old -> Just (Maybe.withDefault [] old ++ impls)) acc
        )
        a
        (Dict.toList b)


{-| The implementations of one operator, in collection order.  First element is
the module that declared it first; every element is a QUALIFIED global key.
-}
infixImpls : String -> Env -> List String
infixImpls op env =
    Maybe.withDefault [] (Dict.get op env.infixes)


insert : String -> Scheme -> Env -> Env
insert name scheme env =
    { env | values = Dict.insert name scheme env.values }


insertCtor : String -> Scheme -> Env -> Env
insertCtor name scheme env =
    { env | ctors = Dict.insert name scheme env.ctors }


insertAlias : String -> Alias -> Env -> Env
insertAlias name alias env =
    { env | aliases = Dict.insert name alias env.aliases }


{-| Register one instance row under its class head (the scheme body's
outermost `TCon`). A `given` declaration whose signature is NOT a class
application enters no table: `firstBadGivenPosition` refuses it by name, and a
row keyed by nothing would be an instance the resolver can never match.
-}
insertInstance : String -> String -> Scheme -> Env -> Env
insertInstance self name scheme env =
    case scheme.body of
        TCon cls _ ->
            let
                row =
                    { name = name, modName = self, scheme = scheme }
            in
            { env
                | instances =
                    Dict.update cls
                        (\old ->
                            Just
                                (appendUniqueInstance row
                                    (Maybe.withDefault [] old)
                                )
                        )
                        env.instances
            }

        _ ->
            env


appendUniqueInstance : Instance -> List Instance -> List Instance
appendUniqueInstance row rows =
    if List.any (\r -> r.modName == row.modName && r.name == row.name) rows then
        rows

    else
        rows ++ [ row ]


{-| The annotation holes of one signatured name, in source order: the pairs
`signatureScheme` recorded (M1 U2's close reads them to pair each hole's
annotation-side variable with the per-clause FRESH one the body constrains).
-}
lookupHoles : String -> Env -> List ( Range, VarId )
lookupHoles name env =
    Maybe.withDefault [] (Dict.get name env.holes)


lookupValue : String -> Env -> Maybe Scheme
lookupValue name env =
    case Dict.get name env.values of
        Just scheme ->
            Just scheme

        Nothing ->
            Dict.get name env.ctors


lookupCtor : String -> Env -> Maybe Scheme
lookupCtor name env =
    Dict.get name env.ctors


lookupAlias : String -> Env -> Maybe Alias
lookupAlias name env =
    Dict.get name env.aliases



-- ======================= INSTANTIATION =======================


{-| Instantiate a scheme: replace each quantified variable with a FRESH
variable of the same kind and flex marker, threading the unification state's
fresh-id counter. `instantiate` is how `Dict.get : comparable -> ...` becomes a
call-site monomorphic type with a fresh `comparable` variable.
-}
instantiate : Scheme -> Uni.State -> ( Type, Uni.State )
instantiate scheme state =
    let
        ( renames, st ) =
            List.foldl freshQuant ( Dict.empty, state ) scheme.quantifiers
    in
    ( rename renames scheme.body, st )


freshQuant : VarId -> ( Dict Int VarId, Uni.State ) -> ( Dict Int VarId, Uni.State )
freshQuant q ( renames, state ) =
    let
        ( f, st ) =
            Uni.freshVar q.kind q.flex state
    in
    ( Dict.insert q.id f renames, st )


{-| SKOLEMISE a nested `type` binder's variables for an ARGUMENT CHECK (rank-2,
A2): each quantified id is replaced by a FRESH variable of the same kind and
flex, and that fresh variable is marked RIGID, so the argument's body cannot
specialize it. Returns the skolems themselves — the caller runs the escape check
on them and un-marks them afterwards (`Infer.checkPolyArg`).

A skolem is a fresh id, so the equations of any branch already open when the
ARGUMENT CHECK began are about the CALLER's outer rigid variables, and
`Unify.dischargeRow`/`dischargeType` find nothing on an id created here. A
NESTED `case` inside the argument's OWN body DOES push an equation on the
skolem: its pattern-vs-scrutinee unify runs in BRANCH mode while the skolem is
rigid, so `Unify.bindVar`/`unifyVarVar` push one (MEASURED shape:
`use : (type a. Box2 a -> Int) -> Int` with
`use (\b -> case b of MkBox -> 1)` compiles). That is SOUND, not a leak: the
equation is a true fact under the branch witness, it is branch-local, and it is
dropped (`dropEqsFrom`) at that branch's end — before `Infer.checkPolyArg` runs
`escapeCheck` — so it cannot outlive the branch.
-}
skolemise : List VarId -> Type -> Uni.State -> ( List VarId, Type, Uni.State )
skolemise qs body state =
    let
        ( renames, st ) =
            List.foldl (freshBinder (List.map .id qs)) ( Dict.empty, state ) qs
    in
    ( List.filterMap (\q -> Dict.get q.id renames) qs, rename renames body, st )


{-| Instantiate a nested binder's variables FRESHLY and FLEXIBLY — the use-site
read of a polytype (rank-2, A2). `skolemise` without the rigid marks.
-}
instantiatePoly : List VarId -> Type -> Uni.State -> ( Type, Uni.State )
instantiatePoly qs body state =
    let
        ( renames, st ) =
            List.foldl (freshPoly (List.map .id qs)) ( Dict.empty, state ) qs
    in
    ( rename renames body, st )


{-| A fresh FLEXIBLE variable for a binder position (the use-site read): the
mirror of `freshBinder` WITHOUT the rigid mark, which would make every
instantiation of a rank-2 value unusable (`g 1` would meet a skolem).
-}
freshPoly : List Int -> VarId -> ( Dict Int VarId, Uni.State ) -> ( Dict Int VarId, Uni.State )
freshPoly avoid q ( renames, state ) =
    let
        ( f, st ) =
            freshBinderVar avoid q.kind q.flex state
    in
    ( Dict.insert q.id f renames, st )


{-| A fresh variable for a binder position, NEVER one of the binder's own ids:
the ids are avoided because `rename` maps id -> id silently, and a "fresh"
variable that IS a binder variable would let the binder reach the substitution
(the divergence `Unify.freshAvoiding` documents).
-}
freshBinder : List Int -> VarId -> ( Dict Int VarId, Uni.State ) -> ( Dict Int VarId, Uni.State )
freshBinder avoid q ( renames, state ) =
    let
        ( f, st ) =
            freshBinderVar avoid q.kind q.flex state
    in
    ( Dict.insert q.id f renames, Uni.markRigid f st )


freshBinderVar : List Int -> Kind -> Flex -> Uni.State -> ( VarId, Uni.State )
freshBinderVar avoid kind flex state =
    let
        ( v, st ) =
            Uni.freshVar kind flex state
    in
    if List.member v.id avoid then
        freshBinderVar avoid kind flex st

    else
        ( v, st )


{-| Instantiate a scheme with EVERY `FNone` quantifier (both `KType` and
`KRow`) marked RIGID (a skolem). This is the FULL-skolem instantiation, used
by `Infer.annotationNotTooGeneral`'s skolem check (the declared scheme is
skolemized against the body's flex-instantiated generalized type) — NOT by the
body check itself, which uses `instantiatePartial`.

`number`/`comparable`/`appendable` quantifiers stay FLEX (they are constrained
supers, and rigid-marking them would break `Dict`/`Set`/comparison call sites).
Row variables are always `FNone` (row tails carry no flex marker), so every
`KRow` quantifier is skolemized; `Unify.rewrite`'s row-var instantiation and
`Unify.bindRowVar` both reject binding a rigid row tail.
-}
instantiateRigid : Scheme -> Uni.State -> ( Type, Uni.State )
instantiateRigid scheme state =
    let
        ( renames, st ) =
            List.foldl freshRigid ( Dict.empty, state ) scheme.quantifiers
    in
    ( rename renames scheme.body, st )


freshRigid : VarId -> ( Dict Int VarId, Uni.State ) -> ( Dict Int VarId, Uni.State )
freshRigid q ( renames, state ) =
    let
        ( f, st ) =
            Uni.freshVar q.kind q.flex state

        st2 =
            if q.flex == FNone then
                Uni.markRigid f st

            else
                st
    in
    ( Dict.insert q.id f renames, st2 )


{-| Instantiate a scheme for checking its OWN signatured body: a `FNone`
quantifier in `scheme.bound` (the `type <name>+ .` prefix names PLUS every
GADT-index variable, see `signatureScheme`) is marked RIGID (a skolem,
unchanged from `instantiateRigid`), and every OTHER quantifier is instantiated
FLEXIBLY (ordinary HM). Reference sites keep using `instantiate` (flexible);
`Infer` re-checks the "not more general" property afterwards.
-}
instantiatePartial : Scheme -> Uni.State -> ( Type, Uni.State )
instantiatePartial scheme state =
    let
        ( renames, st ) =
            List.foldl (freshPartial scheme.bound) ( Dict.empty, state ) scheme.quantifiers
    in
    ( rename renames scheme.body, st )


{-| `instantiatePartial` WITH ITS RENAME MAP (M1 U2): the same freshening, but
the caller also learns which fresh variable each quantified id became. The
checker's annotation-hole close needs exactly that — the hole's annotation-side
id is what the SCHEME quantifies (and what the scheme rewrite at SCC end
replaces), while the FRESH id is the variable the clause's body demands
constrained.
-}
instantiatePartialRenaming : Scheme -> Uni.State -> ( Type, Dict Int VarId, Uni.State )
instantiatePartialRenaming scheme state =
    let
        ( renames, st ) =
            List.foldl (freshPartial scheme.bound) ( Dict.empty, state ) scheme.quantifiers
    in
    ( rename renames scheme.body, renames, st )


{-| `instantiateRigid` with a PINNED SUBSET (M1 U2): the quantifiers named in
the first argument are replaced by the given closed type instead of being
skolemized, and every other quantifier behaves exactly as `instantiateRigid`
does. This is the "annotation is too general" check's hole exemption — the
closed record IS what the annotation now means, so skolemizing the hole would
report every positive as too general.
-}
instantiateRigidExcept : List ( VarId, Type ) -> Scheme -> Uni.State -> ( Type, Uni.State )
instantiateRigidExcept pinned scheme state =
    let
        ( renames, st ) =
            List.foldl (freshRigidExcept pinned) ( Dict.empty, state ) scheme.quantifiers

        fixSubst =
            List.foldl (\pair acc -> Rep.extend (Tuple.first pair) (Tuple.second pair) acc) Rep.emptySubst pinned
    in
    ( rename renames (Rep.zonk fixSubst scheme.body), st )


freshRigidExcept : List ( VarId, Type ) -> VarId -> ( Dict Int VarId, Uni.State ) -> ( Dict Int VarId, Uni.State )
freshRigidExcept pinned q ( renames, state ) =
    if List.any (\pair -> (Tuple.first pair).id == q.id) pinned then
        ( renames, state )

    else
        freshRigid q ( renames, state )


freshPartial : List VarId -> VarId -> ( Dict Int VarId, Uni.State ) -> ( Dict Int VarId, Uni.State )
freshPartial bound q ( renames, state ) =
    let
        ( f, st ) =
            Uni.freshVar q.kind q.flex state

        st2 =
            if q.flex == FNone && memberById q.id bound then
                Uni.markRigid f st

            else
                st
    in
    ( Dict.insert q.id f renames, st2 )


{-| Instantiate a CONSTRUCTOR scheme for a PATTERN position (the GADT
existential rule): a quantifier that is NOT free in the constructor's result
type (the `determined` argument is the list of quantifier ids that ARE free in
it) is a TRUE EXISTENTIAL — the variable the constructor binds, visible only
through its arguments. It is instantiated RIGID (a branch-scoped skolem,
exactly OutsideIn's touchables): a nested match on a witness may then only
REFINE it branch-locally (the equation is captured by branch unification
instead of binding globally), so sibling branches may refine it differently.

Quantifiers that ARE free in the result (the index the scrutinee fixes)
stay FLEXIBLE exactly like `instantiate` — their value is determined by the
branch unify against the scrutinee type, not by the body.
-}
instantiateExistential : List VarId -> Scheme -> Uni.State -> ( Type, Uni.State )
instantiateExistential determined scheme state =
    let
        ( renames, st ) =
            List.foldl (freshExistential determined) ( Dict.empty, state ) scheme.quantifiers
    in
    ( rename renames scheme.body, st )


freshExistential : List VarId -> VarId -> ( Dict Int VarId, Uni.State ) -> ( Dict Int VarId, Uni.State )
freshExistential determined q ( renames, state ) =
    let
        ( f, st ) =
            Uni.freshVar q.kind q.flex state

        st2 =
            if q.flex == FNone && not (memberById q.id determined) then
                Uni.markRigid f st

            else
                st
    in
    ( Dict.insert q.id f renames, st2 )



-- ======================= ALIAS EXPANSION =======================


{-| Expand every registered type alias in a type, recursively. A `TCon` whose
name is a registered alias is rewritten to its body with the alias's generics
substituted for the `TCon`'s arguments (a row-kind generic applied to a
concrete record splices into the body's row tail via `Rep.zonk`). Nested
aliases and aliases inside argument/field types are expanded too.

Applying an alias to the WRONG number of type arguments is an error
(`Err <msg>`), reported at the alias-application site: a 1-generic alias used
with zero arguments would otherwise leave its sentinel(s) unbound (silently
accepting anything), and an alias given too many arguments has no meaning.
The arity check fires here, at expansion, so the Infer pass can attach the use
site's source range to the message.

Any NEGATIVE-id sentinel that survives a legal expansion is FRESHENED to a
fresh non-negative id drawn from the unification state's counter. This keeps
sentinel ids out of the shared substitution: `unify` can never bind one, so a
later independent use of the same alias can never observe an earlier use's
binding through the same negative key.

A row-kind generic applied to a BARE TYPE VARIABLE does NOT leave a sentinel:
`collectTypeKind` kinds the alias's row-tail generics `KRow`, so the
signature's variable is converted `KRow` too, and `expandAliasBody`'s
substitution binds the body's tail sentinel to THAT variable — `Rep.zonkRow`
follows the var-to-var binding, so the expanded tail IS the caller's variable
(one row, not two disconnected ones). What still leaves a sentinel is an
ILL-KINDED application — a row generic applied to something that is neither a
record nor a variable (`Named Int`): the arity check below does not catch it,
and freshening it keeps today's silent accept (see `freshenSentinels`).
-}
expandAliases : Env -> Type -> Uni.State -> Result String ( Type, Uni.State )
expandAliases env t state =
    case t of
        TVar v ->
            Ok ( TVar v, state )

        TCon name args ->
            case lookupAlias name env of
                Just alias ->
                    if List.length args /= List.length alias.generics then
                        Err (arityMessage alias (List.length args))

                    else
                        expandAliasesList env args state
                            |> Result.andThen
                                (\( args2, st1 ) ->
                                    let
                                        ( body, st2 ) =
                                            expandAliasBody alias args2 st1
                                    in
                                    expandAliases env body st2
                                )

                Nothing ->
                    expandAliasesList env args state
                        |> Result.map (\( args2, st1 ) -> ( TCon name args2, st1 ))

        TFun a b ->
            expandAliases env a state
                |> Result.andThen
                    (\( a2, st1 ) ->
                        expandAliases env b st1
                            |> Result.map (\( b2, st2 ) -> ( TFun a2 b2, st2 ))
                    )

        TApp head args ->
            -- An ALIAS as an application's HEAD is refused by the unit's door
            -- (`Env.firstHigherKinded`); the head here is a variable, so the
            -- walk only descends into it and the arguments.
            expandAliases env head state
                |> Result.andThen
                    (\( head2, st1 ) ->
                        expandAliasesList env args st1
                            |> Result.map (\( args2, st2 ) -> ( TApp head2 args2, st2 ))
                    )

        TTuple ts ->
            expandAliasesList env ts state
                |> Result.map (\( ts2, st1 ) -> ( TTuple ts2, st1 ))

        TRecord row ->
            expandAliasesRow env row state
                |> Result.map (\( row2, st1 ) -> ( TRecord row2, st1 ))

        TLabel name ->
            Ok ( TLabel name, state )

        TForall qs body ->
            -- The binder is opaque to alias expansion: only the body's aliases
            -- are expanded, and `qs` are carried through untouched.
            expandAliases env body state
                |> Result.map (\( body2, st ) -> ( TForall qs body2, st ))


expandAliasesList : Env -> List Type -> Uni.State -> Result String ( List Type, Uni.State )
expandAliasesList env ts state =
    case ts of
        [] ->
            Ok ( [], state )

        t :: rest ->
            expandAliases env t state
                |> Result.andThen
                    (\( t2, st1 ) ->
                        expandAliasesList env rest st1
                            |> Result.map (\( ts2, st2 ) -> ( t2 :: ts2, st2 ))
                    )


expandAliasBody : Alias -> List Type -> Uni.State -> ( Type, Uni.State )
expandAliasBody alias args state =
    let
        subst =
            List.foldl
                (\( gv, arg ) s -> Rep.extend gv arg s)
                Rep.emptySubst
                (List.map2 Tuple.pair alias.genericVars args)
    in
    freshenSentinels (Rep.zonk subst alias.body) state


expandAliasesRow : Env -> Row -> Uni.State -> Result String ( Row, Uni.State )
expandAliasesRow env row state =
    expandAliasesFields env row.fields state
        |> Result.map (\( fields2, st1 ) -> ( { fields = fields2, tail = row.tail }, st1 ))


expandAliasesFields : Env -> List ( Label, Type ) -> Uni.State -> Result String ( List ( Label, Type ), Uni.State )
expandAliasesFields env fields state =
    case fields of
        [] ->
            Ok ( [], state )

        ( n, t ) :: rest ->
            expandAliases env t state
                |> Result.andThen
                    (\( t2, st1 ) ->
                        expandAliasesFields env rest st1
                            |> Result.map (\( rest2, st2 ) -> ( ( n, t2 ) :: rest2, st2 ))
                    )


arityMessage : Alias -> Int -> String
arityMessage alias actual =
    let
        expected =
            List.length alias.generics
    in
    "type alias "
        ++ alias.name
        ++ " expects "
        ++ ByteString.fromInt expected
        ++ " type argument"
        ++ (if expected == 1 then "" else "s")
        ++ " but got "
        ++ ByteString.fromInt actual


{-| Replace every NEGATIVE-id sentinel left in an expanded alias body with a
fresh non-negative variable of the same kind and flex. The mapping is memoized
per expansion so a sentinel appearing in several positions (a row generic used
as two row tails) stays a single shared variable.

A sentinel is left by `expandAliasBody` only when a row-kind generic is applied
to something that is NEITHER a record NOR a type variable (e.g. `Named Int`, an
ill-kinded application the arity check at `expandAliases` does not catch):
`Rep.zonk` splices a row generic when its argument is a concrete `TRecord`, and
`Rep.zonkRow` follows it when the argument is a bare variable, so only the
remaining shapes reach here. Freshening such a sentinel to a fresh row var
keeps today's SILENT ACCEPT of the ill-kinded application (it ignores the
argument rather than refusing it) — unchanged by the connection fix, which
only covers the variable case.

The bare `r` of a signature is converted `KRow` when it is the argument of an
alias whose generic is a row tail (`collectTypeKind`), so it survives into the
expanded type: `f : Named r -> String` is `forall r. { name : String | r } ->
String` with the SAME variable on both sides. A signature that ALSO uses `r` at
a value position (`f : Named r -> r -> String`) is ill-kinded; the two
occurrences are now one variable rather than two disconnected ones, but no
kind check refuses the signature (kindless HM). Rejecting the remaining
ill-kinded shapes would need a full kind check over type variables, which this
variant deliberately omits; none is reachable in the corpus/fixtures.
-}
freshenSentinels : Type -> Uni.State -> ( Type, Uni.State )
freshenSentinels t state =
    let
        ( t2, _, st ) =
            freshen Dict.empty t state
    in
    ( t2, st )


freshen : Dict Int VarId -> Type -> Uni.State -> ( Type, Dict Int VarId, Uni.State )
freshen renames t state =
    case t of
        TVar v ->
            let
                ( v2, r2, st2 ) =
                    freshenId renames v state
            in
            ( TVar v2, r2, st2 )

        TCon name args ->
            let
                ( args2, r2, st2 ) =
                    freshenList renames args state
            in
            ( TCon name args2, r2, st2 )

        TFun a b ->
            let
                ( a2, r1, st1 ) =
                    freshen renames a state

                ( b2, r2, st2 ) =
                    freshen r1 b st1
            in
            ( TFun a2 b2, r2, st2 )

        TApp head args ->
            let
                ( head2, r1, st1 ) =
                    freshen renames head state

                ( args2, r2, st2 ) =
                    freshenList r1 args st1
            in
            ( TApp head2 args2, r2, st2 )

        TTuple ts ->
            let
                ( ts2, r2, st2 ) =
                    freshenList renames ts state
            in
            ( TTuple ts2, r2, st2 )

        TLabel _ ->
            ( t, renames, state )

        TForall qs body ->
            -- The binder's ids are BOUND inside: they are pinned to themselves
            -- in the rename map so a negative-id binder variable (an alias body
            -- converted with the sentinel counter) is not mistaken for a
            -- sentinel and freshened out from under the binder.
            let
                ( body2, r2, st2 ) =
                    freshen (List.foldl (\q m -> Dict.insert q.id q m) renames qs) body state
            in
            ( TForall qs body2, r2, st2 )

        TRecord row ->
            let
                ( fields2, r1, st1 ) =
                    freshenFields renames row.fields state
            in
            case row.tail of
                REmpty ->
                    ( TRecord { fields = fields2, tail = REmpty }, r1, st1 )

                RVar v ->
                    let
                        ( v2, r2, st2 ) =
                            freshenId r1 v st1
                    in
                    ( TRecord { fields = fields2, tail = RVar v2 }, r2, st2 )


freshenId : Dict Int VarId -> VarId -> Uni.State -> ( VarId, Dict Int VarId, Uni.State )
freshenId renames v state =
    if v.id < 0 then
        case Dict.get v.id renames of
            Just f ->
                ( f, renames, state )

            Nothing ->
                let
                    ( f, st ) =
                        Uni.freshVar v.kind v.flex state
                in
                ( f, Dict.insert v.id f renames, st )

    else
        ( v, renames, state )


freshenList : Dict Int VarId -> List Type -> Uni.State -> ( List Type, Dict Int VarId, Uni.State )
freshenList renames ts state =
    case ts of
        [] ->
            ( [], renames, state )

        t :: rest ->
            let
                ( t2, r1, st1 ) =
                    freshen renames t state

                ( rest2, r2, st2 ) =
                    freshenList r1 rest st1
            in
            ( t2 :: rest2, r2, st2 )


freshenFields : Dict Int VarId -> List ( Label, Type ) -> Uni.State -> ( List ( Label, Type ), Dict Int VarId, Uni.State )
freshenFields renames fields state =
    case fields of
        [] ->
            ( [], renames, state )

        ( l, t ) :: rest ->
            let
                ( l2, r0, st0 ) =
                    freshenLabel renames l state

                ( t2, r1, st1 ) =
                    freshen r0 t st0

                ( rest2, r2, st2 ) =
                    freshenFields r1 rest st1
            in
            ( ( l2, t2 ) :: rest2, r2, st2 )


{-| Fresh variables for a label's sentinel variable, exactly as `freshenId`
does for a row tail (a label variable never carries a sentinel today — an
alias body cannot declare one — but keeping the walk total means a future
surface cannot leak a negative id into the shared substitution through a
label).
-}
freshenLabel : Dict Int VarId -> Label -> Uni.State -> ( Label, Dict Int VarId, Uni.State )
freshenLabel renames l state =
    case l of
        LLit _ ->
            ( l, renames, state )

        LVar v ->
            let
                ( v2, renames2, st ) =
                    freshenId renames v state
            in
            ( LVar v2, renames2, st )



-- ======================= GENERALIZATION =======================


{-| Top-level generalization: quantify every free variable of the type. Flex
markers are preserved (a `FComparable` variable is quantified as-is).
-}
generalize : Type -> Scheme
generalize t =
    { quantifiers = freeVars t, body = t, bound = [] }


{-| Let-generalization: quantify the free variables of `t` that are NOT in the
`rigid` set (the free variables of the enclosing environment).
-}
generalizeAvoiding : List VarId -> Type -> Scheme
generalizeAvoiding rigid t =
    { quantifiers =
        List.filter (\v -> not (memberById v.id rigid)) (freeVars t)
    , body = t
    , bound = []
    }


{-| A monomorphic scheme (no quantifiers) — the shape used for lambda-bound and
pattern-bound variables, and for builtin monomorphic schemes.
-}
monoScheme : Type -> Scheme
monoScheme t =
    { quantifiers = [], body = t, bound = [] }



-- ======================= FREE VARIABLES =======================


{-| The free variables of a type, in first-appearance order, INCLUDING
flex-marked variables (unlike `Rep.collectVars`, which skips them for the
pretty-printer's letter assignment).
-}
freeVars : Type -> List VarId
freeVars t =
    dedupeById (collect t [])


freeVarsOfScheme : Scheme -> List VarId
freeVarsOfScheme scheme =
    List.filter (\v -> not (memberById v.id scheme.quantifiers)) (freeVars scheme.body)


freeVarsOfEnv : Env -> List VarId
freeVarsOfEnv env =
    dedupeById
        (List.concatMap freeVarsOfScheme (Dict.values env.values ++ Dict.values env.ctors))


{-| THE TYPE-CONSTRUCTOR ARITY TABLE (P10): every ADT this compilation declares,
qualified type name -> the number of type parameters it takes (`Const` -> 2).
Read from each constructor's SCHEME by peeling its arrows to the result type, so
it cannot disagree with what the constructor actually builds, and keyed by the
RESULT type's name — which is the name a `TCon` in a type carries (the ctor's own
key, e.g. `Pair`'s constructor `P`, is not).

The unifier's kind guard is the only reader (`Unify.kindAdmitsBinding`): without
the arity, `List Int` (saturated) and `Const b` (partial) are the same `TCon`
shape, so admitting a partially applied constructor would admit a complete type.
A name this table does not know is a refusal there, never a guess: builtin
`List` (arity 1) is absent by design — its only partial application would have
zero arguments, which the bare-constructor arm already decides — and a builtin
type is in the table whenever a unit declares it (`Prelude.Maybe`, `Dict.Dict`).
-}
ctorArities : Env -> Dict String Int
ctorArities env =
    Dict.foldl
        (\_ scheme acc -> ctorArityOf scheme.body acc)
        Dict.empty
        env.ctors


ctorArityOf : Type -> Dict String Int -> Dict String Int
ctorArityOf body acc =
    case body of
        TFun _ result ->
            ctorArityOf result acc

        TForall _ inner ->
            ctorArityOf inner acc

        TCon name args ->
            Dict.insert name (List.length args) acc

        _ ->
            acc


collect : Type -> List VarId -> List VarId
collect t acc =
    case t of
        TVar v ->
            v :: acc

        TCon _ args ->
            List.foldl collect acc args

        TApp head args ->
            -- A stuck application's HEAD var is a free variable (it is what
            -- `generalize` must quantify for `f a` to become a scheme).
            List.foldl collect (collect head acc) args

        TFun a b ->
            -- Left-to-right (argument then result), matching Rep.collectVars.
            collect b (collect a acc)

        TTuple ts ->
            List.foldl collect acc ts

        TRecord row ->
            collectRow row acc

        TLabel _ ->
            acc

        TForall qs body ->
            -- A binder's ids are BOUND in its body: not free variables of the
            -- type (the scheme's `quantifiers` are `freeVars body`, and a nested
            -- binder's variable must never be quantified at the outer level, or
            -- one instantiation would share it with another).
            List.filter (\v -> not (memberById v.id qs)) (collect body acc)


collectRow : Row -> List VarId -> List VarId
collectRow row acc =
    let
        accFields =
            List.foldl (\( l, t ) a -> collect t (collectLabelVar l a)) acc row.fields
    in
    case row.tail of
        REmpty ->
            accFields

        RVar v ->
            v :: accFields


{-| A label variable is a QUANTIFIABLE free variable: without it in
`freeVars`, `Here`'s scheme would not quantify `l` and two instantiations
would share one label variable.
-}
collectLabelVar : Label -> List VarId -> List VarId
collectLabelVar l acc =
    case l of
        LLit _ ->
            acc

        LVar v ->
            v :: acc



-- ======================= ANNOTATION -> TYPE =======================


-- Conversion context: the current (qualified) module for self-type
-- qualification, the generic-name -> var mapping (lazily built), the next
-- fresh var id (ids reflect first-appearance order), and the import-derived
-- type-resolution table (bare type names + module aliases).
--
-- `holes` is the ANNOTATION-HOLE accumulator (M1 U1): every `_` converts to a
-- fresh `KType` variable and is CONSED here, in allocation order (newest
-- first). It is per-SIGNATURE because `signatureScheme` starts from a fresh
-- record, and the order is the annotation's structural left-to-right order —
-- the same order a range walk over the annotation yields, which is how the
-- close (M1 U2) pairs each variable with its `_` node's own range.
type alias Ctx =
    { self : String
    , vars : Dict String VarId
    , next : Int
    , step : Int
    , typeTable : TypeTable
    , typeKinds : Dict String (List Kind)
    , labelBinders : List String
    , binders : Int
    , holes : List VarId
    }


{-| Import-derived type-name resolution plus the module's OWN type names:
`bareTypes` maps a bare type name exposed by an import (`import Dict exposing
(Dict)`) to its defining module's dotted name; `aliases` maps an import-alias
spelling (`import X as Y`) to the real module segments; `ownTypes` is every
type name the module itself declares (ADT or alias). Used by `qualifyTypeName`
so unqualified/aliased type names resolve to the module that DEFINES them
instead of self-qualifying, and by `labelBuiltinIn` so a user declaration
shadows the builtin `Label`.
-}
type alias TypeTable =
    { bareTypes : Dict String String
    , aliases : List ( String, List String )
    , ownTypes : List String
    }


buildTypeTable : List (Node Declaration) -> List (Node Import.Import) -> TypeTable
buildTypeTable decls imports =
    List.foldl addImportType { bareTypes = Dict.empty, aliases = [], ownTypes = ownTypeNames decls } imports


-- Every type name this module declares, ADT or alias (`type Label a = …`,
-- `type alias Label = …`): the module's own namespace, which shadows the
-- builtin `Label` (see `labelBuiltinIn`).
ownTypeNames : List (Node Declaration) -> List String
ownTypeNames decls =
    List.concatMap
        (\(Node _ decl) ->
            case decl of
                CustomTypeDeclaration typeDecl ->
                    [ nodeString typeDecl.name ]

                AliasDeclaration aliasDecl ->
                    [ nodeString aliasDecl.name ]

                _ ->
                    []
        )
        decls


{-| Does the builtin `Label : KLabel -> KType` apply in this module? Only while
no type of that name is in scope: a module's own `type Label a = …` (or one it
imports exposed) shadows the builtin, exactly as a user declaration shadows any
other name. MEASURED before this guard: `type Label a = Mk a` made a signature
`f : Label a -> a` compile as the BUILTIN, and the call `f (Mk 5)` then failed
`cannot unify P2c.Label a with Label a` far from the definition.

The remaining limit (stated, not papered over): an `import X exposing (..)`
does not populate `bareTypes`, so a type `Label` reached ONLY through a
wildcard import is not seen here.
-}
labelBuiltinIn : TypeTable -> Bool
labelBuiltinIn typeTable =
    not (List.member "Label" typeTable.ownTypes)
        && not (Dict.member "Label" typeTable.bareTypes)


{-| Does the builtin `Code` apply in this module? The same
shadowing rule as `labelBuiltinIn`, for the same reason (A7c): a module's own
`type Code a = …`, or one it imports explicitly, is the user's name and the
builtin must not reinterpret it. ARITY is the discriminator here too — a BARE
`Code` (arity 0) is somebody else's nullary type, which is exactly how H1a's
`type alias Code = String` keeps working as the RAW quote's text type.
-}
codeBuiltinIn : TypeTable -> Bool
codeBuiltinIn typeTable =
    not (List.member "Code" typeTable.ownTypes)
        && not (Dict.member "Code" typeTable.bareTypes)


{-| The context index of CLOSED code (L1d U2): `Code {} τ`. One definition, used
by the arity-1 spelling and by `render`'s scheme, so `Code τ` and `Code {} τ`
cannot drift into two shapes — a `RVar` tail here would accept open code at
`render` and silently re-open the hole the context index closes.
-}
closedCodeContext : Type
closedCodeContext =
    TRecord { fields = [], tail = REmpty }


addImportType : Node Import.Import -> TypeTable -> TypeTable
addImportType (Node _ imp) table =
    let
        mod =
            Node.value imp.moduleName

        modStr =
            ByteString.join "." mod

        aliases =
            case imp.moduleAlias of
                Just (Node _ aliasSegs) ->
                    ( ByteString.join "." aliasSegs, mod ) :: table.aliases

                Nothing ->
                    table.aliases

        bareTypes =
            case imp.exposingList of
                Just (Node _ exp) ->
                    exposeTypes modStr exp table.bareTypes

                Nothing ->
                    table.bareTypes
    in
    { bareTypes = bareTypes, aliases = aliases, ownTypes = table.ownTypes }


exposeTypes : String -> Exposing -> Dict String String -> Dict String String
exposeTypes modStr exp acc =
    case exp of
        All _ ->
            -- Cannot enumerate an `exposing (..)` module's types without a
            -- cross-module export pass (same limitation as the alias table).
            acc

        Explicit items ->
            List.foldl (exposeType modStr) acc items


exposeType : String -> Node TopLevelExpose -> Dict String String -> Dict String String
exposeType modStr (Node _ item) acc =
    case item of
        TypeOrAliasExpose n ->
            Dict.insert n modStr acc

        TypeExpose { name } ->
            Dict.insert name modStr acc

        _ ->
            acc


convert : Ctx -> TA.TypeAnnotation -> ( Type, Ctx )
convert ctx ann =
    case ann of
        TA.GenericType name ->
            let
                ( v, ctx2 ) =
                    typeVar KType name ctx
            in
            ( TVar v, ctx2 )

        TA.Typed (Node _ ( modName, name )) args ->
            -- A5 (plan §2 E): a LOWERCASE head with arguments is a
            -- type-CONSTRUCTOR VARIABLE applied — `f a`. U1 kept the head at
            -- `KType` (it admitted nothing: the door refused every such
            -- program); U2 kinds it: the arity IS the kind (`Type -> … ->
            -- Type`), and `typeVar` is first-use-wins, so a name the
            -- signature's prescan already bound (`ctx0`) keeps the PRE-BOUND
            -- kind and this is only the fallback for a name no prescan saw.
            case ( List.isEmpty modName && lowercaseFirst name && not (List.isEmpty args), codeBuiltinIn ctx.typeTable && List.isEmpty modName && name == "Code", args ) of
                ( True, _, _ ) ->
                    let
                        ( v, ctx1 ) =
                            typeVar (arrowKindOf (List.length args)) name ctx

                        ( argTs, ctx2 ) =
                            convertList ctx1 args
                    in
                    ( TApp (TVar v) argTs, ctx2 )

                ( False, True, [ arg ] ) ->
                    -- `Code : KType -> KType` — the TYPED code type
                    -- constructor (TODOS H2). Its argument is an ordinary
                    -- VALUE type, so it converts at KType like any other
                    -- parameter; the builtin is a PHANTOM over the text route
                    -- (the runtime representation is the String `Staging.quote`
                    -- returns), and it exists so a template's type is checked.
                    --
                    -- ARITY IS THE DISCRIMINATOR (the A7b `Label` trick): a
                    -- BARE `Code` is H1a's `type alias Code = String` — the raw
                    -- quote's text type — and must keep resolving as the
                    -- user-level alias. A USER type named `Code` shadows the
                    -- builtin for the whole module (`codeBuiltinIn`).
                    --
                    -- ONE ARGUMENT is CLOSED code (L1d U2): `Code τ` is sugar
                    -- for `Code {} τ`, the same `TRecord { fields = [], tail =
                    -- REmpty }` the quote rule leaves a closed body's context
                    -- at, so the two spellings cannot drift apart.
                    let
                        ( t, ctx2 ) =
                            convert ctx (Node.value arg)
                    in
                    ( TCon "Code" [ closedCodeContext, t ], ctx2 )

                ( False, True, [ ctxArg, arg ] ) ->
                    -- `Code : KType -> KType -> KType` (L1d U2) — the CONTEXT
                    -- index of a typed quote: the row of labels its free
                    -- references name. The context is an ordinary VALUE type (a
                    -- record type, `{}` when closed), so it converts at KType;
                    -- no kind is declared here and none needs to be — the
                    -- checker's rules are what force it to be a record
                    -- (`inferSpliceHole`'s reference rule, `inferTypedQuote`'s
                    -- binder split).
                    let
                        ( c, ctx2 ) =
                            convert ctx (Node.value ctxArg)

                        ( t, ctx3 ) =
                            convert ctx2 (Node.value arg)
                    in
                    ( TCon "Code" [ c, t ], ctx3 )

                ( False, _, _ ) ->
                    case ( labelBuiltinIn ctx.typeTable && List.isEmpty modName && name == "Label", args ) of
                        ( True, [ arg ] ) ->
                            -- `Label : KLabel -> KType` — the builtin label type
                            -- constructor (G&J §6.2), recognised by its ONE-argument
                            -- application. Its argument is a LABEL, not a value type,
                            -- so it converts at `KLabel` (a bare generic becomes the
                            -- label variable; a `type <name>+ .` prefix or a ctor
                            -- result annotation has already pre-bound it, see
                            -- `collectLabelArgNames`).
                            --
                            -- ARITY IS THE DISCRIMINATOR: a bare `Label` is somebody
                            -- else's nullary type (the checker's own
                            -- `type alias Label = LLit | LVar` is one — treating it as
                            -- builtin broke `src/Type/Representation.elm`'s own
                            -- `zonkLabel`, MEASURED), so only the applied form is the
                            -- builtin. A USER type named `Label` shadows it for the
                            -- whole module (`labelBuiltinIn`), so this arm cannot
                            -- reinterpret a declaration the program wrote itself.
                            let
                                ( t, ctx2 ) =
                                    convertLabelType ctx (Node.value arg)
                            in
                            ( TCon "Label" [ t ], ctx2 )

                        _ ->
                            let
                                ( argTs, ctx2 ) =
                                    convertList ctx args
                            in
                            ( TCon (qualifyTypeName ctx.typeTable ctx.self modName name) argTs, ctx2 )

        TA.Unit ->
            ( Rep.tUnit, ctx )

        TA.Tupled ts ->
            let
                ( ts2, ctx2 ) =
                    convertList ctx ts
            in
            ( TTuple ts2, ctx2 )

        TA.Record fields ->
            let
                ( fs, ctx2 ) =
                    convertFields ctx fields
            in
            ( TRecord { fields = fs, tail = REmpty }, ctx2 )

        TA.GenericRecord (Node _ tailName) (Node _ recordDef) ->
            let
                ( tv, ctx1 ) =
                    typeVar KRow tailName ctx

                ( fs, ctx2 ) =
                    convertFields ctx1 recordDef
            in
            ( TRecord { fields = fs, tail = RVar tv }, ctx2 )

        TA.FunctionTypeAnnotation left right ->
            let
                ( lt, ctx1 ) =
                    convert ctx (Node.value left)

                ( rt, ctx2 ) =
                    convert ctx1 (Node.value right)
            in
            ( TFun lt rt, ctx2 )

        TA.Bound names inner ->
            -- RANK-2 (A2 U2): the nested `type <names>+ .` binder becomes a
            -- `TForall`. The names are bound to FRESH vars for the inner
            -- conversion and afterwards ONLY THE BINDER'S OWN NAMES ARE
            -- UNBOUND — the rest of the map is kept.
            --
            -- WHY the partial unbind (A4 U0, a soundness fix): the converter's
            -- `vars` map is first-use-wins and GLOBAL, and the returned map is
            -- what an ALIAS's `genericVars` is read from (`buildAlias`) and what
            -- `signatureScheme`'s `boundIds` is read from. A generic of the
            -- ENCLOSING annotation whose FIRST occurrence lies INSIDE this
            -- binder therefore exists only in `ctx2.vars`; dropping it made
            -- `genericVars` empty for a lens-shaped alias
            -- (`type alias C s t a b = { run : (type x. (a -> Id x) -> s -> Id t) }`),
            -- so the expansion substituted NOTHING and the alias was disconnected
            -- from its arguments — MEASURED: a String flowed through a declared
            -- Int, natively.
            --
            -- WHY the unbind at all: a binder name must not stay in the map,
            -- because the map cannot express two scopes and a use of that name
            -- OUTSIDE the binder would then capture the binder's private-range
            -- var. That shape is refused by name before conversion
            -- (`firstBadBinder`), so `Dict.union` here is safe: no name can be
            -- genuinely shadowed, and the union only restores names the inner
            -- conversion never touched.
            let
                ( qs, ctx1 ) =
                    bindBinderNames names (Node.value inner) ctx

                ( t, ctx2 ) =
                    convert ctx1 (Node.value inner)

                vars3 =
                    List.foldl (\(Node _ n) m -> Dict.remove n m)
                        (Dict.union ctx2.vars ctx.vars)
                        names
            in
            ( TForall qs t, { ctx2 | vars = vars3 } )

        TA.Given constraint ->
            -- THE IMPLICIT PARAMETER (A3 U2): the constraint converts to a
            -- MARKED type — `TCon "$given" [C t]` — not to the erased reading.
            -- The marker is what the CONVERTED position walk
            -- (`firstBadGivenPosition`) reads after alias expansion: without it
            -- a constraint composed by an alias would convert to an ordinary
            -- dictionary argument and a program could carry one into a position
            -- no clause binds. The marker never reaches a clause's checking
            -- types: `rename` (every scheme instantiation) strips it, so a use
            -- site sees the ERASED reading — an ordinary argument of the
            -- constraint's own type, which is what makes U3's insertion an
            -- ordinary argument and what lets U2's fixtures pass it explicitly.
            let
                ( inner, ctx2 ) =
                    convert ctx (Node.value constraint)
            in
            ( TCon givenWrapperName [ inner ], ctx2 )

        TA.HoleType ->
            -- THE ANNOTATION HOLE (M1 U1): `_` is a FRESH type variable, never
            -- a name-keyed one — `typeVar`'s map would make two `_` share an id
            -- (they are distinct holes), so the id comes straight from
            -- `ctx.next`. The demands the body places on it arrive through the
            -- ordinary unifier at the clause's FRESH instantiation of this
            -- quantifier; the close and the per-clause rename are M1 U2's. The
            -- var is consed onto `ctx.holes` so a single conversion can say
            -- which holes it allocated, in source order.
            let
                v =
                    Rep.var ctx.next KType FNone
            in
            ( TVar v, { ctx | next = ctx.next + ctx.step, holes = v :: ctx.holes } )


{-| THE PRIVATE ID RANGE for a nested `type` binder's variables. It must be
disjoint from BOTH other id spaces, and this is not cosmetic:

  - a signature's generic ids are `Ctx.next` (0, 1, 2, …) and a SCHEME
    INSTANTIATION renames a quantifier to a fresh id from `Uni.State.fresh`
    (also 0, 1, 2, …), so an annotation id and a fresh id collide routinely —
    harmless while every annotation variable is renamed at every read, which is
    the existing design;
  - a nested binder's ids are NOT renamed at a scheme instantiation (`rename`
    pins them), so if they shared either space, `rename` could rename an outer
    quantifier ONTO a binder's id, and `Unify.bindVar` could bind that id —
    MEASURED: a `TVar v` whose id equals a binder id made `Rep.occurs` answer
    "not free" (the capture guard) and `bindVar` bind the id to the polytype
    that CONTAINS it, an infinite type and a `zonk` that diverges (a real
    RangeError from the compiler, on the simplest rank-2 program);
  - the alias sentinel space is now ONE RANGE PER ALIAS
    (`aliasSentinelBase`, stride `aliasSentinelStride` = 1000), the ranges
    stacking DOWN from -1001 and ending at -999000 for the last legal alias
    (`aliasSentinelLimit` = 998 per module, refused by name beyond that), so
    the binder space starts far below them.
-}
binderVarBase : Int
binderVarBase =
    -1000000


{-| Bind a nested binder's names to variables in the private binder range for
the inner conversion. A name's KIND is read from the inner annotation's
prescans — A5 U2's clause (1), restricted to the binder's body (A4 U1):

  - a name used as a record TAIL is `KRow` (the prescan `signatureScheme` runs
    at the head, `collectRowTailNames`);
  - a name APPLIED AS A HEAD to `n` arguments has kind
    `Type -> … -> Type` (`collectHeadArities`, the FIRST arity: a second arity
    is the door's refusal, so such a program never reaches conversion);
  - anything else is `KType`.

Clause (2) — a BARE binder variable at a class position (`Functor f`) — IS read
here (A3 P6/U4): `collectKarrowArgNames` reads the class's declared parameter
kind out of `ctx.typeKinds`, which is why `Ctx` carries that table. Without it a
binder name that only ever appears as a class ARGUMENT is kinded `KType`, and a
`KType` variable admits anything (`kindAdmitsBinding`), so the class application
would be kind-ill-formed and nothing would say so.

The name is REMOVED from the context first so a shadowing binder gets a
distinct variable even if the name was already bound, and `binders` advances so
two binders in one annotation never share an id.
-}
bindBinderNames : List (Node String) -> TA.TypeAnnotation -> Ctx -> ( List VarId, Ctx )
bindBinderNames names inner ctx =
    let
        rowNames =
            collectRowTailNames inner []

        headArities =
            collectHeadArities inner []

        karrowNames =
            collectKarrowArgNames ctx.typeTable ctx.self ctx.typeKinds inner []

        binderKind name =
            if List.member name rowNames then
                KRow

            else
                case List.filter (\( n, _ ) -> n == name) karrowNames of
                    ( _, kind ) :: _ ->
                        kind

                    [] ->
                        case headArityOf name headArities of
                            Just arity ->
                                arrowKindOf arity

                            Nothing ->
                                KType

        ( qs, nextBinder ) =
            List.foldl
                (\(Node _ name) ( acc, n ) ->
                    ( acc
                        ++ [ Rep.var (binderVarBase - n)
                                (binderKind name)
                                (specialFlex name)
                           ]
                    , n + 1
                    )
                )
                ( [], ctx.binders )
                names

        vars2 =
            List.foldl (\( Node _ name, q ) m -> Dict.insert name q m)
                ctx.vars
                (List.map2 Tuple.pair names qs)
    in
    ( qs, { ctx | vars = vars2, binders = nextBinder } )


{-| Convert the ARGUMENT of the builtin `Label` constructor: a bare generic is
a LABEL variable (`KLabel`), anything else converts normally.

A malformed `Label Int` is NOT caught here and NOT caught by `bindVar`'s kind
guard: MEASURED, `f : Label Int -> Int ; f lbl = 0` is ACCEPTED as a signature
(a phantom type with no inhabitants) and only a USE of it is refused —
`f (Label "x")` fails `cannot unify Int with x` through the `TCon`/`TLabel`
catch-all in `Unify.unifyGeneral`. A7b's comment claimed the kind guard
rejected the signature; it does not.
-}
convertLabelType : Ctx -> TA.TypeAnnotation -> ( Type, Ctx )
convertLabelType ctx ann =
    case ann of
        TA.GenericType name ->
            let
                ( v, ctx2 ) =
                    typeVar KLabel name ctx
            in
            ( TVar v, ctx2 )

        _ ->
            convert ctx ann


convertList : Ctx -> List (Node TA.TypeAnnotation) -> ( List Type, Ctx )
convertList ctx annos =
    case annos of
        [] ->
            ( [], ctx )

        (Node _ ann) :: rest ->
            let
                ( t, ctx1 ) =
                    convert ctx ann

                ( ts, ctx2 ) =
                    convertList ctx1 rest
            in
            ( t :: ts, ctx2 )


convertFields : Ctx -> List (Node TA.RecordField) -> ( List ( Label, Type ), Ctx )
convertFields ctx fields =
    case fields of
        [] ->
            ( [], ctx )

        (Node _ ( nameNode, typeNode )) :: rest ->
            let
                ( label, ctx1 ) =
                    fieldLabel ctx nameNode

                -- A label binder reaches the RECORD's OWN fields only: a
                -- nested record's fields are value-level types, so a
                -- same-named field inside one stays a LITERAL (`Label l ->
                -- { inner : { l : Int } }` must not re-type `inner.l` —
                -- MEASURED as a refused sound program before this clear).
                ( t, ctx2 ) =
                    convert { ctx1 | labelBinders = [] } (Node.value typeNode)

                ( fs, ctx3 ) =
                    convertFields ctx2 rest
            in
            ( ( label, t ) :: fs, ctx3 )


{-| Binder-keyed constantification (§5.2): a field name becomes a label
VARIABLE iff the enclosing annotation's surface said so — the name is in the
signature's `type <name>+ .` prefix, or (a GADT constructor's result
annotation) it is one of that annotation's own bare type-variable arguments.
Otherwise the field stays the literal name it always was, so `{ a : Int }` in a
signature that also mentions `a` as a type is unchanged.
-}
fieldLabel : Ctx -> Node String -> ( Label, Ctx )
fieldLabel ctx nameNode =
    let
        name =
            nodeString nameNode
    in
    if List.member name ctx.labelBinders then
        let
            ( v, ctx2 ) =
                typeVar KLabel name ctx
        in
        ( LVar v, ctx2 )

    else
        ( LLit name, ctx )


-- Resolve a (possibly unqualified) type name to its qualified form. Builtin
-- value types keep their bare spelling; the Prelude ADTs (Maybe/Result/Order)
-- get the "Prelude." prefix; a bare name exposed by an import resolves to the
-- module that DEFINES it (`import Dict exposing (Dict)` -> "Dict.Dict");
-- anything else unqualified is the current module's own type.
qualifyTypeName : TypeTable -> String -> List String -> String -> String
qualifyTypeName typeTable self modName name =
    if not (List.isEmpty modName) then
        ByteString.join "." (resolveTypeModule typeTable modName ++ [ name ])

    else
        case name of
            "Int" ->
                "Int"

            "Float" ->
                "Float"

            "Bool" ->
                "Bool"

            "Char" ->
                "Char"

            "String" ->
                "String"

            "List" ->
                "List"

            "Never" ->
                "Never"

            "Maybe" ->
                "Prelude.Maybe"

            "Result" ->
                "Prelude.Result"

            "Order" ->
                "Prelude.Order"

            _ ->
                case Dict.get name typeTable.bareTypes of
                    Just modStr ->
                        modStr ++ "." ++ name

                    Nothing ->
                        self ++ "." ++ name


-- Rewrite a qualified type reference's module prefix through import aliases:
-- `import Elm.Syntax.Node as Node` makes the type spelling `Node.Node` resolve
-- to `Elm.Syntax.Node.Node`.
resolveTypeModule : TypeTable -> List String -> List String
resolveTypeModule typeTable modName =
    case typeTable.aliases of
        [] ->
            modName

        ( aliasSpelling, real ) :: rest ->
            if ByteString.join "." modName == aliasSpelling then
                real

            else
                resolveTypeModule { typeTable | aliases = rest } modName


-- Lazily create (or fetch) the var for a generic name. `kind` is the use
-- position's kind (KRow only for a GenericRecord tail); first use wins if a
-- name is somehow used at two kinds.
typeVar : Kind -> String -> Ctx -> ( VarId, Ctx )
typeVar kind name ctx =
    case Dict.get name ctx.vars of
        Just v ->
            ( v, ctx )

        Nothing ->
            let
                v =
                    Rep.var ctx.next kind (specialFlex name)
            in
            ( v, { ctx | vars = Dict.insert name v ctx.vars, next = ctx.next + ctx.step } )


specialFlex : String -> Flex
specialFlex name =
    if name == "number" then
        FNumber

    else if name == "appendable" then
        FAppendable

    else if ByteString.startsWith "comparable" name then
        FComparable

    else
        FNone



-- ======================= RENAMING =======================


-- Substitute fresh variables for quantified ones. Hand-written (not
-- `Rep.zonk`) because zonk does not rename a ROW variable bound to a TVar — it
-- only splices `TRecord` bindings — and scheme instantiation must rename row
-- tails (e.g. `forall r. { x : Int | r }`).
rename : Dict Int VarId -> Type -> Type
rename m t =
    case t of
        TVar v ->
            case Dict.get v.id m of
                Just f ->
                    TVar f

                Nothing ->
                    TVar v

        TCon name args ->
            -- A3 U2: the `given` marker is ERASED at every instantiation — a
            -- scheme's constraint reaches its clause and every use site as the
            -- ordinary dictionary type it names (`rename` is the one choke
            -- point every `instantiate*` variant goes through).
            case args of
                [ inner ] ->
                    if name == givenWrapperName then
                        rename m inner

                    else
                        TCon name (List.map (rename m) args)

                _ ->
                    TCon name (List.map (rename m) args)

        TFun a b ->
            TFun (rename m a) (rename m b)

        TApp head args ->
            TApp (rename m head) (List.map (rename m) args)

        TTuple ts ->
            TTuple (List.map (rename m) ts)

        TRecord row ->
            TRecord (renameRow m row)

        TLabel _ ->
            t

        TForall qs body ->
            -- The binder is not instantiated here: a nested binder's variables
            -- are not scheme quantifiers, so `rename` must leave them bound
            -- (the map is pinned to identity for them, so an id collision with
            -- an OUTER quantifier — the capture guard's case — cannot rename a
            -- binder's own occurrences).
            TForall qs (rename (List.foldl (\q d -> Dict.insert q.id q d) m qs) body)


renameRow : Dict Int VarId -> Row -> Row
renameRow m row =
    { fields = List.map (\( l, t ) -> ( renameLabel m l, rename m t )) row.fields
    , tail =
        case row.tail of
            REmpty ->
                REmpty

            RVar v ->
                case Dict.get v.id m of
                    Just f ->
                        RVar f

                    Nothing ->
                        RVar v
    }


{-| Rename a label's variable through an instantiation map (a label variable
is quantified in the scheme, so an instantiation MUST give it a fresh one or
two instantiations would share it).
-}
renameLabel : Dict Int VarId -> Label -> Label
renameLabel m l =
    case l of
        LLit _ ->
            l

        LVar v ->
            case Dict.get v.id m of
                Just f ->
                    LVar f

                Nothing ->
                    l



-- ======================= HELPERS =======================


nodeString : Node String -> String
nodeString (Node _ s) =
    s


memberById : Int -> List VarId -> Bool
memberById id vars =
    List.any (\v -> v.id == id) vars


dedupeById : List VarId -> List VarId
dedupeById xs =
    List.foldl
        (\v acc ->
            if memberById v.id acc then
                acc

            else
                acc ++ [ v ]
        )
        []
        xs
