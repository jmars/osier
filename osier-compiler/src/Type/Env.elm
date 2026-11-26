module Type.Env exposing
    ( Scheme
    , Env
    , Alias
    , empty
    , collectFile
    , merge
    , insert, insertCtor, insertAlias
    , infixImpls
    , lookupValue, lookupCtor, lookupAlias
    , labelTermBinders
    , firstNestedBinder
    , instantiate, instantiateRigid, instantiatePartial, instantiateExistential, expandAliases
    , generalize, generalizeAvoiding
    , freeVars, freeVarsOfScheme, freeVarsOfEnv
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

import Dict exposing (Dict)
import Elm.Syntax.Declaration as Declaration exposing (Declaration(..))
import Elm.Syntax.Exposing as Exposing exposing (Exposing(..), TopLevelExpose(..))
import Elm.Syntax.File as File
import Elm.Syntax.Import as Import
import Elm.Syntax.Module as SyntaxModule
import Elm.Syntax.Node as Node exposing (Node(..))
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
-}
type alias Alias =
    { name : String
    , generics : List String
    , annotation : TA.TypeAnnotation
    , genericVars : List VarId
    , body : Type
    }


{-| The merged type environment. Value (function) schemes and constructor
schemes live in separate tables but are both keyed by qualified `"Mod.name"`;
aliases are keyed the same way. `lookupValue` checks values then constructors.
-}
type alias Env =
    { values : Dict String Scheme
    , ctors : Dict String Scheme
    , aliases : Dict String Alias
    , infixes : Dict String (List String)
    }


empty : Env
empty =
    { values = Dict.empty
    , ctors = Dict.empty
    , aliases = Dict.empty
    , infixes = Dict.empty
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
            String.join "." (moduleNameOf file)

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
                    in
                    insert (self ++ "." ++ name)
                        (signatureScheme self typeTable typeKinds gadtNames sig.bound (Node.value sig.typeAnnotation))
                        env

                Nothing ->
                    env

        Node _ (CustomTypeDeclaration typeDecl) ->
            collectCtors self typeTable typeKinds typeDecl env

        Node _ (AliasDeclaration aliasDecl) ->
            let
                qname =
                    self ++ "." ++ nodeString aliasDecl.name

                alias =
                    buildAlias self qname typeTable aliasDecl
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

Open rows are NOT constructible (a `{ a | ... }` alias has no fixed field list):
nothing is inserted, which is the honest refusal — the name simply does not
resolve as a value, exactly as before.
-}
recordAliasCtorScheme : Alias -> Maybe Scheme
recordAliasCtorScheme alias =
    case alias.body of
        TRecord row ->
            if row.tail == REmpty then
                Just
                    (generalize
                        (List.foldr TFun
                            (TCon alias.name (List.map TVar alias.genericVars))
                            (List.map Tuple.second row.fields)
                        )
                    )

            else
                Nothing

        _ ->
            Nothing


{-| Build an `Alias` from its declaration: pre-convert the body annotation with
each generic bound to a NEGATIVE-id sentinel var (kind inferred from use
position — a generic used as a row tail becomes `KRow`). `genericVars` mirrors
`generics` order so `expandAliases` can substitute positionally.
-}
buildAlias : String -> String -> TypeTable -> TypeAlias.TypeAlias -> Alias
buildAlias self qname typeTable aliasDecl =
    let
        generics =
            List.map nodeString aliasDecl.generics

        ( body, varMap ) =
            convertAliasBody self typeTable (Node.value aliasDecl.typeAnnotation)
    in
    { name = qname
    , generics = generics
    , annotation = Node.value aliasDecl.typeAnnotation
    , genericVars = List.filterMap (\g -> Dict.get g varMap) generics
    , body = body
    }


-- Convert an alias-body annotation with sentinel (negative-id) generic vars,
-- returning the body type and the generic-name -> sentinel-var map.
convertAliasBody : String -> TypeTable -> TA.TypeAnnotation -> ( Type, Dict String VarId )
convertAliasBody self typeTable ann =
    let
        ( body, ctx1 ) =
            convert { self = self, typeTable = typeTable, vars = Dict.empty, next = -1, step = -1, labelBinders = [] } ann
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
                        { self = self, typeTable = typeTable, vars = Dict.empty, next = 0, step = 1, labelBinders = [] }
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
    generalize (List.foldr TFun resultType argTypes)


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
signatureScheme : String -> TypeTable -> Dict String (List Kind) -> List String -> List (Node String) -> TA.TypeAnnotation -> Scheme
signatureScheme self typeTable typeKinds gadtNames bound ann =
    let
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

        ctx0 =
            List.foldl (\n c -> Tuple.second (typeVar KRow n c))
                (List.foldl (\n c -> Tuple.second (typeVar KLabel n c))
                    { self = self, typeTable = typeTable, vars = Dict.empty, next = 0, step = 1, labelBinders = [] }
                    labelNames
                )
                rowNames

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
    { quantifiers = freeVars t, body = t, bound = rigidIds }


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

        TFun a b ->
            gadtIndexVars gadtNames a ++ gadtIndexVars gadtNames b

        TTuple ts ->
            List.concatMap (gadtIndexVars gadtNames) ts

        TRecord row ->
            List.concatMap (\( _, ft ) -> gadtIndexVars gadtNames ft) row.fields

        TLabel _ ->
            []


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

        -- The nested `type <names>+ .` binder (rank-2 U1): the walk descends
        -- into the annotation the binder wraps, so a name the prefix binds is
        -- still found where it is used. Whether a binder makes those names
        -- BOUND (rank-2 U2) is the converter's business, not this prescan's.
        TA.Bound _ inner ->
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


{-| The generic kinds of every ADT declared in the file, keyed by qualified
type name. An ADT generic is `KRow` iff its name appears at a record-tail
position in ANY of the type's constructor annotations (the same test
`ctorScheme` uses to kind the ADT's own generics).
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

                kinds =
                    List.map
                        (\g ->
                            if List.member g rowNames then
                                KRow

                            else if List.member g labelNames then
                                KLabel

                            else
                                KType
                        )
                        generics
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

        TA.Bound _ inner ->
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

        TA.Bound _ inner ->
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

        TA.Bound _ inner ->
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

        TA.Bound _ inner ->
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

        TA.Bound _ inner ->
            collectBareArgNames (Node.value inner) acc


-- ======================= THE NESTED BINDER'S REFUSAL SEAT =======================


{-| The first nested `type <names>+ .` binder (`TypeAnnotation.Bound`) in a
declaration list's ANNOTATIONS — a function or port signature, a constructor's
argument or result type, or an alias body.

RANK-2 U1 PARSES the form and does not convert it: `Type.Representation` has no
quantifier constructor until rank-2 U2, and `convert` cannot refuse BY NAME — it
is a pure `( Type, Ctx )` function with no error channel (`collectFile : File ->
Env`). So the refusal's seat is the first caller that HAS one:
`Type.Infer.inferUnit` runs this walk on the unit's own declarations and fails
with the named message before any inference. That is what makes "the parser
accepts a superset, the checker refuses by name" hold for EVERY annotation site
walked here, not only for signatures.
-}
firstNestedBinder : List (Node Declaration) -> Maybe (Node TA.TypeAnnotation)
firstNestedBinder decls =
    case List.filterMap declarationNestedBinder decls of
        found :: _ ->
            Just found

        [] ->
            Nothing


declarationNestedBinder : Node Declaration -> Maybe (Node TA.TypeAnnotation)
declarationNestedBinder decl =
    case Node.value decl of
        FunctionDeclaration fn ->
            case fn.signature of
                Just (Node _ sig) ->
                    nestedBinderOf sig.typeAnnotation

                Nothing ->
                    Nothing

        AliasDeclaration alias ->
            nestedBinderOf alias.typeAnnotation

        CustomTypeDeclaration custom ->
            firstFound (List.map constructorNestedBinder custom.constructors)

        PortDeclaration sig ->
            nestedBinderOf sig.typeAnnotation

        InfixDeclaration _ ->
            Nothing

        Destructuring _ _ ->
            Nothing


constructorNestedBinder : Node SyntaxType.ValueConstructor -> Maybe (Node TA.TypeAnnotation)
constructorNestedBinder ctor =
    let
        valueConstructor =
            Node.value ctor
    in
    case firstFound (List.map nestedBinderOf valueConstructor.arguments) of
        Just found ->
            Just found

        Nothing ->
            case valueConstructor.result of
                Just result ->
                    nestedBinderOf result

                Nothing ->
                    Nothing


nestedBinderOf : Node TA.TypeAnnotation -> Maybe (Node TA.TypeAnnotation)
nestedBinderOf node =
    case Node.value node of
        TA.Bound _ _ ->
            Just node

        TA.GenericType _ ->
            Nothing

        TA.Unit ->
            Nothing

        TA.Typed _ args ->
            firstFound (List.map nestedBinderOf args)

        TA.Tupled ts ->
            firstFound (List.map nestedBinderOf ts)

        TA.Record fields ->
            firstFound (List.map fieldNestedBinder fields)

        TA.GenericRecord _ (Node _ recordDef) ->
            firstFound (List.map fieldNestedBinder recordDef)

        TA.FunctionTypeAnnotation left right ->
            case nestedBinderOf left of
                Just found ->
                    Just found

                Nothing ->
                    nestedBinderOf right


fieldNestedBinder : Node TA.RecordField -> Maybe (Node TA.TypeAnnotation)
fieldNestedBinder field =
    nestedBinderOf (Tuple.second (Node.value field))


firstFound : List (Maybe (Node TA.TypeAnnotation)) -> Maybe (Node TA.TypeAnnotation)
firstFound items =
    case List.filterMap identity items of
        found :: _ ->
            Just found

        [] ->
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
    }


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

Any NEGATIVE-id sentinel that survives a legal expansion (a row-kind generic
applied to a BARE type variable — its row tail is not a concrete record, so
`Rep.zonk`'s row-splice does not fire) is FRESHENED to a fresh non-negative id
drawn from the unification state's counter. This keeps sentinel ids out of the
shared substitution: `unify` can never bind one, so a later independent use of
the same alias can never observe an earlier use's binding through the same
negative key.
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

        TTuple ts ->
            expandAliasesList env ts state
                |> Result.map (\( ts2, st1 ) -> ( TTuple ts2, st1 ))

        TRecord row ->
            expandAliasesRow env row state
                |> Result.map (\( row2, st1 ) -> ( TRecord row2, st1 ))

        TLabel name ->
            Ok ( TLabel name, state )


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
        ++ String.fromInt expected
        ++ " type argument"
        ++ (if expected == 1 then "" else "s")
        ++ " but got "
        ++ String.fromInt actual


{-| Replace every NEGATIVE-id sentinel left in an expanded alias body with a
fresh non-negative variable of the same kind and flex. The mapping is memoized
per expansion so a sentinel appearing in several positions (a row generic used
as two row tails) stays a single shared variable.

A sentinel is only left by `expandAliasBody` when a row-kind generic is applied
to a BARE type variable (e.g. signature `f : Named r -> String` with
`type alias Named r = { name : String | r }`): `Rep.zonk` splices a row generic
only when its argument is a concrete `TRecord`, so a bare-var argument leaves
the `KRow` sentinel in the tail. Freshening it here to a fresh row var is what
makes `f` POLYMORPHIC in its row tail (`forall r'. { name : String | r' } ->
String`), which matches real Elm's reading of the signature.

LIMITATION (kind inference, not a leak): the bare `r` in the signature is
converted as `KType` (signatures do not know an alias's generic kinds at
conversion time), so it does NOT survive into the expanded type — the fresh row
var replaces it. For the common `Named r -> String` shape this is exactly right,
but a signature that ALSO uses the SAME variable at a `KType` position
(`f : Named r -> r -> String`) is ill-kinded and is silently accepted with the
two occurrences DISCONNECTED (the row occurrence becomes an independent row var,
the value occurrence stays `KType`). Rejecting it would need a full kind check
over type variables, which this kindless HM variant deliberately omits; it is
not reachable in the corpus/fixtures.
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

        TTuple ts ->
            let
                ( ts2, r2, st2 ) =
                    freshenList renames ts state
            in
            ( TTuple ts2, r2, st2 )

        TLabel _ ->
            ( t, renames, state )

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


collect : Type -> List VarId -> List VarId
collect t acc =
    case t of
        TVar v ->
            v :: acc

        TCon _ args ->
            List.foldl collect acc args

        TFun a b ->
            -- Left-to-right (argument then result), matching Rep.collectVars.
            collect b (collect a acc)

        TTuple ts ->
            List.foldl collect acc ts

        TRecord row ->
            collectRow row acc

        TLabel _ ->
            acc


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
type alias Ctx =
    { self : String
    , vars : Dict String VarId
    , next : Int
    , step : Int
    , typeTable : TypeTable
    , labelBinders : List String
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
            String.join "." mod

        aliases =
            case imp.moduleAlias of
                Just (Node _ aliasSegs) ->
                    ( String.join "." aliasSegs, mod ) :: table.aliases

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
            case ( codeBuiltinIn ctx.typeTable && List.isEmpty modName && name == "Code", args ) of
                ( True, [ arg ] ) ->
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

                ( True, [ ctxArg, arg ] ) ->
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

                _ ->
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

        TA.Bound _ inner ->
            -- The nested `type <names>+ .` binder (rank-2 U1) has no TYPE yet:
            -- `Type` has no quantifier constructor until rank-2 U2 adds
            -- `TForall`, so the binder is DROPPED here (the names it binds stay
            -- ordinary signature variables) and every program that spells one
            -- is refused by name before it is checked (`firstNestedBinder`,
            -- raised in `Type.Infer.inferUnit`) — this arm is never reached by
            -- a program the checker accepts.
            convert ctx (Node.value inner)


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
        String.join "." (resolveTypeModule typeTable modName ++ [ name ])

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
            if String.join "." modName == aliasSpelling then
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

    else if String.startsWith "comparable" name then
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
            TCon name (List.map (rename m) args)

        TFun a b ->
            TFun (rename m a) (rename m b)

        TTuple ts ->
            TTuple (List.map (rename m) ts)

        TRecord row ->
            TRecord (renameRow m row)

        TLabel _ ->
            t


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
