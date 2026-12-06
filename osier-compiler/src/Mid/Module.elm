module Mid.Module exposing (Unit, parseAll, collectAll, mergedGlobals, infixTableOf, compileUnit, compileUnitJoin, aliasCtorTable, sequenceMaps, collectTypeNames)

-- Mid.Module — the middle tier's ORCHESTRATION (sources -> Mid.Ir.Program).
--
-- Split (P8/P4): the ZINC-csexp OUTPUT half of this module — the batch
-- driver that ran the Simplify pass set over the programs and rendered them
-- to csexp — moved out when the surviving tree needed a backend-neutral
-- module here, and died with the format at P8.  What REMAINS is exactly the
-- orchestration every backend shares: parse, collect (with the loud
-- import-shadowing / ambiguous-import / duplicate-definition checks, in
-- order), the qualified global arity merge, and the per-unit lowering to
-- `Mid.Ir` via `Mid.FromAst`.  `Mid.QbeModule` (the QBE backend, the tree's
-- only backend since P8) builds on exactly these functions.
--
-- The corpus is parsed/typechecked/lowered ONCE and every group's program is
-- `corpusEntries ++ groupEntries`, so the emitted bytes are the same whether
-- the corpus was compiled in this process or in another.

import Dict exposing (Dict)
import Elm.Parser
import Elm.Syntax.Declaration as Declaration exposing (Declaration(..))
import Elm.Syntax.Expression as Expression exposing (Expression, Function)
import Elm.Syntax.File as File
import Elm.Syntax.Module as SyntaxModule
import Elm.Syntax.Node as Node exposing (Node(..))
import Elm.Syntax.Pattern as Pattern exposing (Pattern(..))
import Elm.Syntax.Range as Range exposing (Range)
import Elm.Syntax.Type as Type
import Elm.Syntax.TypeAnnotation as TypeAnnotation
import Lower.Expr as Expr
import Lower.Resolve as Resolve
import Mid.FromAst as FromAst
import Mid.Qbe.Types as QbeTypes
import Mid.Ir exposing (Defun, Exp(..), Program)
import Parser



-- ================================ BATCH API ================================
-- No batch driver lives here anymore: the csexp one died with the format at
-- P8, and the QBE backend's driver is Mid.QbeModule.compileEntry, called
-- once per group by src/Main.elm (run.js) with the corpus paid for once.


-- ============================ PARSING / COLLECTION ============================


type alias Unit =
    { moduleName : List String
    , funs : List ( String, Function )
    , ctors : List ( String, Int )
    , aliasCtors : List ( String, List String )
    , file : File.File
    }


parseAll : List String -> Result String (List File.File)
parseAll sources =
    sequenceMaps (List.map parseOne sources)


parseOne : String -> Result String File.File
parseOne source =
    case Elm.Parser.parseToFile source of
        Ok file ->
            Ok file

        Err deadEnds ->
            Err (parseErrorText deadEnds)


{-| THE PARSE PROBLEM, RENDERED — not collapsed to `"parse failed"`.

Every diagnostic the parser produces is a `Parser.Problem` carrying its own
text (the literal-range message is one: `ParserFast`'s `ExpectingCustom`), and
the old two-word collapse threw that text away: a 19-digit literal reported
`err parse failed` and nothing else (MEASURED at VR3b2). A refusal a reader
cannot act on is barely a refusal, so the first problem is spelled out with its
position. The `"parse failed"` fallback survives only for the degenerate
empty-list case.
-}
parseErrorText : List Parser.DeadEnd -> String
parseErrorText deadEnds =
    case deadEnds of
        de :: _ ->
            "parse error at row "
                ++ ByteString.fromInt de.row
                ++ " column "
                ++ ByteString.fromInt de.col
                ++ ": "
                ++ parseProblemText de.problem

        [] ->
            "parse failed"


parseProblemText : Parser.Problem -> String
parseProblemText problem =
    case problem of
        Parser.Expecting str ->
            "expected " ++ str

        Parser.ExpectingInt ->
            "expected an integer"

        Parser.ExpectingHex ->
            "expected hexadecimal digits"

        Parser.ExpectingOctal ->
            "expected octal digits"

        Parser.ExpectingBinary ->
            "expected binary digits"

        Parser.ExpectingFloat ->
            "expected a float"

        Parser.ExpectingNumber ->
            "expected a number"

        Parser.ExpectingVariable ->
            "expected a variable"

        Parser.ExpectingSymbol str ->
            "expected `" ++ str ++ "`"

        Parser.ExpectingKeyword keyword ->
            "expected keyword `" ++ keyword ++ "`"

        Parser.ExpectingEnd ->
            "unexpected input after the expression"

        Parser.UnexpectedChar ->
            "unexpected character"

        Parser.Problem message ->
            message

        Parser.BadRepeat ->
            "repetition"


collectAll : List File.File -> Result String (List Unit)
collectAll files =
    sequenceMaps (List.map collectUnit files)


collectUnit : File.File -> Result String Unit
collectUnit file =
    let
        modName =
            moduleNameOf file
    in
    collectFunctions file.declarations
        |> Result.andThen
            (\funs ->
                collectCtors file.declarations
                    |> Result.andThen
                        (\ctors ->
                            Resolve.checkImportShadowing
                                (List.map Tuple.first funs
                                    ++ List.map Tuple.first ctors
                                    ++ collectTypeNames file.declarations
                                )
                                file.imports
                                |> Result.andThen
                                    (\() -> Resolve.checkAmbiguousImports file.imports)
                                |> Result.map
                                    (\() ->
                                        { moduleName = modName
                                        , funs = funs
                                        , ctors = ctors
                                        , aliasCtors = collectAliasCtors file.declarations
                                        , file = file
                                        }
                                    )
                        )
            )


mergedGlobals : List Unit -> Result String (Dict String Int)
mergedGlobals units =
    List.foldl mergeStep (Ok Dict.empty) units


mergeStep : Unit -> Result String (Dict String Int) -> Result String (Dict String Int)
mergeStep unit accResult =
    case accResult of
        Err msg ->
            Err msg

        Ok acc ->
            let
                locals =
                    List.map Tuple.first unit.funs ++ List.map Tuple.first unit.ctors
            in
            case findDuplicate locals of
                Just dup ->
                    Err
                        ("duplicate top-level definition in "
                            ++ ByteString.join "." unit.moduleName
                            ++ ": "
                            ++ dup
                        )

                Nothing ->
                    let
                        fnsArity =
                            List.map (\( nm, fn ) -> ( nm, functionArity fn )) unit.funs

                        -- A record type alias's CONSTRUCTOR is a real function
                        -- (`DeadEnd : Int -> Int -> ... -> DeadEnd`), one arity per
                        -- field.  Registered here like a ctor so a cross-unit use
                        -- (`Parser.problemToDeadEnd`) resolves as a global.
                        aliasArity =
                            List.map (\( n, fields ) -> ( n, List.length fields )) unit.aliasCtors

                        qualifiedPairs =
                            List.map (\( n, ar ) -> ( Resolve.qualify unit.moduleName n, ar ))
                                (fnsArity ++ unit.ctors ++ aliasArity)
                    in
                    Ok (List.foldl (\( k, v ) d -> Dict.insert k v d) acc qualifiedPairs)


{-| The program's OPERATOR table: symbol -> the qualified implementation
functions that declare it, in unit order (`Resolve.infixAliases` is the same
information per unit, for the application path).  A program-wide table is what
makes a re-exported operator resolvable: elm/parser's Parser.elm writes
`keeper = (|=)` and the value must be Parser.Advanced.keeper, which only a table
covering BOTH units can name.
-}
infixTableOf : List Unit -> Dict String (List String)
infixTableOf units =
    List.foldl
        (\unit acc ->
            List.foldl
                (\( op, impl ) ->
                    Dict.update op (\old -> Just (Maybe.withDefault [] old ++ [ impl ]))
                )
                acc
                (Resolve.infixAliases unit.moduleName unit.file.declarations)
        )
        Dict.empty
        units


sequenceMaps : List (Result String a) -> Result String (List a)
sequenceMaps results =
    List.foldr (Result.map2 (::)) (Ok []) results



-- ==================== DECLARATION COLLECTION ====================


moduleNameOf : File.File -> List String
moduleNameOf file =
    case file.moduleDefinition of
        Node _ modDef ->
            SyntaxModule.moduleName modDef


collectFunctions : List (Node Declaration.Declaration) -> Result String (List ( String, Function ))
collectFunctions decls =
    List.foldr collectOne (Ok []) decls


collectOne : Node Declaration.Declaration -> Result String (List ( String, Function )) -> Result String (List ( String, Function ))
collectOne node acc =
    case acc of
        Err msg ->
            Err msg

        Ok funs ->
            case asFunction node of
                Just f ->
                    Ok (f :: funs)

                Nothing ->
                    case forbiddenDecl node of
                        Just msg ->
                            Err msg

                        Nothing ->
                            Ok funs


collectCtors : List (Node Declaration.Declaration) -> Result String (List ( String, Int ))
collectCtors decls =
    List.foldr collectCtorOne (Ok []) decls


collectCtorOne : Node Declaration.Declaration -> Result String (List ( String, Int )) -> Result String (List ( String, Int ))
collectCtorOne node acc =
    case acc of
        Err msg ->
            Err msg

        Ok ctors ->
            case node of
                Node _ (CustomTypeDeclaration typeDecl) ->
                    Ok (List.foldl addCtor ctors typeDecl.constructors)

                _ ->
                    Ok ctors


addCtor : Node Type.ValueConstructor -> List ( String, Int ) -> List ( String, Int )
addCtor node acc =
    case node of
        Node _ vc ->
            ( nodeString vc.name, List.length vc.arguments ) :: acc


{-| Every record type alias in the file, as (alias name, field names in SOURCE
order).  This is the CONSTRUCTOR elm gives a record alias for free
(`type alias DeadEnd c x = { row : Int, col : Int, problem : x, ... }` makes
`DeadEnd : Int -> Int -> x -> ... -> DeadEnd c x`), and elm/parser uses it:
`AddRight Empty (DeadEnd s.row s.col x s.context)`.  An OPEN record alias
(`{ a | ... }`) has no fixed field list and therefore no constructor; it is
skipped, which leaves the name unresolvable exactly as before.
-}
collectAliasCtors : List (Node Declaration.Declaration) -> List ( String, List String )
collectAliasCtors decls =
    List.filterMap aliasCtorOf decls


aliasCtorOf : Node Declaration.Declaration -> Maybe ( String, List String )
aliasCtorOf (Node _ decl) =
    case decl of
        AliasDeclaration aliasDecl ->
            case Node.value aliasDecl.typeAnnotation of
                TypeAnnotation.Record fields ->
                    Just
                        ( nodeString aliasDecl.name
                        , List.map (\(Node _ ( fieldName, _ )) -> nodeString fieldName) fields
                        )

                _ ->
                    Nothing

        _ ->
            Nothing


collectTypeNames : List (Node Declaration.Declaration) -> List String
collectTypeNames decls =
    List.filterMap typeName decls


typeName : Node Declaration.Declaration -> Maybe String
typeName (Node _ decl) =
    case decl of
        AliasDeclaration alias ->
            Just (nodeString alias.name)

        CustomTypeDeclaration typeDecl ->
            Just (nodeString typeDecl.name)

        _ ->
            Nothing


forbiddenDecl : Node Declaration.Declaration -> Maybe String
forbiddenDecl (Node _ decl) =
    case decl of
        Declaration.PortDeclaration _ ->
            Just "port declarations are not supported"

        -- ACCEPTED since the elm-core-parity slice: `infix left 5 (|=) = keeper`
        -- is how a package names the function behind its own operator, and
        -- elm/parser's two modules both declare one.  The declaration carries no
        -- body to lower — `Resolve.infixAliases` turns it into the one alias row
        -- (`|=` -> `ThisModule.keeper`) that both the typechecker and the
        -- lowerer already know how to follow.  The PRECEDENCE in the declaration
        -- is not read: the expression parser's table is fixed and already holds
        -- elm/parser's rows (`|=` 5 left, `|.` 6 left).

        _ ->
            Nothing


asFunction : Node Declaration.Declaration -> Maybe ( String, Function )
asFunction (Node _ decl) =
    case decl of
        FunctionDeclaration fn ->
            case fn.declaration of
                Node _ impl ->
                    Just ( nodeString impl.name, fn )

        _ ->
            Nothing


findDuplicate : List String -> Maybe String
findDuplicate names =
    Tuple.second (List.foldl findDuplicateStep ( Dict.empty, Nothing ) names)


findDuplicateStep : String -> ( Dict String (), Maybe String ) -> ( Dict String (), Maybe String )
findDuplicateStep name ( seen, dup ) =
    case dup of
        Just _ ->
            ( seen, dup )

        Nothing ->
            if Dict.member name seen then
                ( seen, Just name )

            else
                ( Dict.insert name () seen, Nothing )


functionArity : Function -> Int
functionArity fn =
    case fn.declaration of
        Node _ impl ->
            List.length impl.arguments



{-| One unit's Program: its function defuns, then its constructor defuns, then
the curried prim wrappers — the same order Lower.Module emits entries in.

(parseAll/collectAll/mergedGlobals/compileUnit are ALSO consumed by the
QBE native-backend driver Mid.QbeModule — exposed here so the native path
shares EXACTLY this orchestration.  Additive exposing only: no logic in
this module changed.)

S2/M0b ADDITION: `compileUnitJoin` is `compileUnit` plus the defun-keyed
BINDER JOIN — for every defun, the per-defun map `binderId -> Range` its
`FromAst` run recorded (empty for synthetic-only defuns: wrappers, ctors).
`compileUnit` is exactly this with the join dropped, so the ZINC path's
behaviour is unchanged and the two cannot drift.  The join is how the QBE
driver resolves a binder's CHECKER type: the checker's node-type record is
keyed by `Range`, the Mid tree by binder id, and this map is the only bridge.

GAP-E E2 ADDITION: the `Bool` is the literal flip's hatch
(`QBE_NOTYPECTLIT=1` -> `False`).  `compileUnit` passes `True` with an EMPTY
type map, so no consult can hit and the ZINC path is unchanged by
CONSTRUCTION, exactly as the empty map already made it.

A4 PATTERN SEATS: `compileUnit` passes `aliasCtorTable [ unit ]`, not an empty
table — a unit's OWN record aliases are always known at its own pattern sites,
so an alias-constructor pattern through THIS door binds the field instead of
silently regressing to the tag test that never matches a record. `[ unit ]`
rather than the program-wide table is the honest bound of what this door can
see (it compiles one unit); the four backends still hand every unit the
program-wide table (see `aliasCtorTable`).
-}
compileUnit : Dict String Int -> Unit -> Result String (List Defun)
compileUnit globals unit =
    Result.map Tuple.first (compileUnitJoin globals Dict.empty Dict.empty True (aliasCtorTable [ unit ]) unit)


{-| Every RECORD TYPE ALIAS in the whole program, as
`<defining module>.<alias name> -> field names in SOURCE order` (each unit's
own `aliasCtors`, qualified — see `collectAliasCtors`).

This is the table the pattern compiler needs to tell an alias CONSTRUCTOR
(`type alias W = { f : Int }` gives `W : Int -> W`) from an ADT TAG: an alias
value has no tag, so `case w of W v -> …` must bind `v` to the field `f`
instead of emitting a tag test that can never match a record. It is built over
EVERY unit and handed to every unit's context, so an IMPORTED alias resolves
exactly as an imported tag does — the alias's field list is known program-wide.
-}
aliasCtorTable : List Unit -> Dict String (List String)
aliasCtorTable units =
    List.foldl
        (\unit acc ->
            List.foldl
                (\( name, fields ) inner -> Dict.insert (Resolve.qualify unit.moduleName name) fields inner)
                acc
                unit.aliasCtors
        )
        Dict.empty
        units


compileUnitJoin : Dict String Int -> Dict String (List String) -> QbeTypes.NodeTypes -> Bool -> Dict String (List String) -> Unit -> Result String ( List Defun, Dict String FromAst.Recorded )
compileUnitJoin globals infixes nodeTypes typeCtlLit aliasCtors unit =
    let
        modName =
            unit.moduleName

        definedNames =
            List.map Tuple.first unit.funs ++ List.map Tuple.first unit.ctors

        exported =
            Resolve.exportedNames unit.file.moduleDefinition definedNames

        aliasTable =
            Resolve.aliasTableFor modName exported unit.file.declarations unit.file.imports

        baseCtx =
            FromAst.newContext modName globals
                |> FromAst.withInfixImpls infixes
                |> FromAst.withNodeTypes nodeTypes
                |> FromAst.withTypeCtlLit typeCtlLit
                |> FromAst.withImport aliasTable
                |> FromAst.withModuleAliases (Resolve.moduleAliasTable unit.file.imports)
                |> FromAst.withOpenTypeModules (Resolve.openTypeModules unit.file.imports)
                |> FromAst.withAliasCtors aliasCtors
    in
    compileFuns baseCtx unit.funs
        |> Result.andThen
            (\( fnDefuns, fnJoin ) ->
                sequenceMaps (List.map (\ctor -> FromAst.runGenJoin (ctorDefun modName ctor)) unit.ctors)
                    |> Result.andThen
                        (\ctorPairs ->
                            sequenceMaps (List.map (\a -> FromAst.runGenJoin (aliasCtorDefun modName a)) unit.aliasCtors)
                                |> Result.andThen
                                    (\aliasPairs ->
                                        wrapperDefuns
                                            |> Result.map
                                                (\wrapperDefs ->
                                                    ( fnDefuns ++ List.map Tuple.first ctorPairs ++ List.map Tuple.first aliasPairs ++ wrapperDefs
                                                    , let
                                                        joined =
                                                            List.foldl (\( defun, ranges ) acc -> Dict.insert defun.key ranges acc) fnJoin (ctorPairs ++ aliasPairs)
                                                      in
                                                      -- Wrappers' binders are all synthetic (no
                                                      -- source ranges exist): EMPTY join entries,
                                                      -- so the table's domain is every defun and
                                                      -- "absent" is reserved for "unit not checked".
                                                      List.foldl (\d a -> Dict.insert d.key emptyRecorded a) joined wrapperDefs
                                                    )
                                                )
                                    )
                        )
            )


{-| A defun that recorded NOTHING: a wrapper, a ctor, or a unit the checker
never typed. Its join entry exists (the table's domain stays every defun) but
is empty, which is the honest "no source" answer — the same distinction
`BindersAbsent` draws one level up.
-}
emptyRecorded : FromAst.Recorded
emptyRecorded =
    { ranges = Dict.empty, sites = [], census = FromAst.emptyCensus }


compileFuns : FromAst.Context -> List ( String, Function ) -> Result String ( List Defun, Dict String FromAst.Recorded )
compileFuns baseCtx funs =
    groupByName funs
        |> List.foldl (compileGroup baseCtx) (Ok ( [], Dict.empty ))


groupByName : List ( String, Function ) -> List ( String, List Function )
groupByName pairs =
    case pairs of
        [] ->
            []

        ( name, fn ) :: rest ->
            let
                ( same, others ) =
                    List.partition (\( n, _ ) -> n == name) rest
            in
            ( name, fn :: List.map Tuple.second same ) :: groupByName others


compileGroup : FromAst.Context -> ( String, List Function ) -> Result String ( List Defun, Dict String FromAst.Recorded ) -> Result String ( List Defun, Dict String FromAst.Recorded )
compileGroup baseCtx ( name, funs ) accResult =
    case accResult of
        Err msg ->
            Err msg

        Ok ( defuns, join ) ->
            case compileGroupOne baseCtx name funs of
                Err msg ->
                    Err msg

                Ok ( defun, ranges ) ->
                    Ok ( defuns ++ [ defun ], Dict.insert defun.key ranges join )


compileGroupOne : FromAst.Context -> String -> List Function -> Result String ( Defun, FromAst.Recorded )
compileGroupOne baseCtx name funs =
    case funs of
        [ single ] ->
            -- Fast path: single-clause, all-variable args.
            if allSimpleVarArgs single then
                compileOne baseCtx name single

            else
                desugarAndCompile baseCtx name funs

        _ ->
            desugarAndCompile baseCtx name funs


-- S2/M0b: the desugared defun's $argN params are SYNTHETIC (no source range ->
-- no join entry, deny-by-default); its case-arm pattern binders DO record
-- ranges via the pattern walker, so a pattern-arg defun still joins.
desugarAndCompile : FromAst.Context -> String -> List Function -> Result String ( Defun, FromAst.Recorded )
desugarAndCompile baseCtx name funs =
    FromAst.runGenJoin
        (FromAst.clauseCase baseCtx (List.map clauseOf funs)
            |> FromAst.andThen
                (\( params, caseExp ) ->
                    FromAst.pure
                        { key = Resolve.qualify baseCtx.moduleName name
                        , value = Lam { params = params, body = caseExp }
                        }
                )
        )


clauseOf : Function -> ( List (Node Pattern.Pattern), Node Expression )
clauseOf fn =
    case fn.declaration of
        Node _ impl ->
            ( impl.arguments, impl.expression )


-- S2/M0b: each param's binder records its argument pattern node's range —
-- the same nodes the checker's `inferPatterns` types — so a simple defun's
-- params join exactly.
compileOne : FromAst.Context -> String -> Function -> Result String ( Defun, FromAst.Recorded )
compileOne baseCtx name fn =
    case fn.declaration of
        Node _ impl ->
            case FromAst.argNames impl.arguments of
                Err msg ->
                    Err msg

                Ok argNames ->
                    FromAst.runGenJoin
                        (FromAst.freshBindersAt (List.map2 (\n nm -> ( Node.range n, nm )) impl.arguments argNames)
                            |> FromAst.andThen
                                (\params ->
                                    FromAst.fromExpression (FromAst.withScope baseCtx params) impl.expression
                                        |> FromAst.map
                                            (\body ->
                                                { key = Resolve.qualify baseCtx.moduleName name
                                                , value = Lam { params = params, body = body }
                                                }
                                            )
                                )
                        )


allSimpleVarArgs : Function -> Bool
allSimpleVarArgs fn =
    case fn.declaration of
        Node _ impl ->
            List.all isSimpleVarPattern impl.arguments


isSimpleVarPattern : Node Pattern.Pattern -> Bool
isSimpleVarPattern (Node _ pat) =
    case pat of
        VarPattern _ ->
            True

        ParenthesizedPattern inner ->
            isSimpleVarPattern inner

        _ ->
            False



-- ========================= CONSTRUCTOR / WRAPPER DEFUNS =========================
-- The three shapes `Lower.Module` emits as raw instruction lists, expressed as
-- Mid trees: a constructor defun builds the MX vector, a wrapper defun applies
-- a prim.  All are ordinary `Lam`s, so the emitter needs no special case for
-- them.


ctorDefun : List String -> ( String, Int ) -> FromAst.Gen Defun
ctorDefun modName ( name, n ) =
    FromAst.andThen
        (\params ->
            FromAst.pure
                { key = Resolve.qualify modName name
                , value =
                    Lam
                        { params = params
                        , body = Con { tag = name, args = List.map (\p -> Var p.id) params }
                        }
                }
        )
        (FromAst.freshBinders (List.map (\i -> "$arg" ++ ByteString.fromInt i) (List.range 1 n)))


{-| One defun per record type alias: bind one param per field and build the
record literal with those params.  `RecordLit`'s list is in SOURCE field order
(see `FromAst.recordExpr`), which is the order the alias constructor's arguments
arrive in.
-}
aliasCtorDefun : List String -> ( String, List String ) -> FromAst.Gen Defun
aliasCtorDefun modName ( name, fields ) =
    FromAst.andThen
        (\params ->
            FromAst.pure
                { key = Resolve.qualify modName name
                , value =
                    Lam
                        { params = params
                        , body = RecordLit (List.map2 (\f p -> ( f, Var p.id )) fields params)
                        }
                }
        )
        (FromAst.freshBinders (List.map (\i -> "$field" ++ ByteString.fromInt i) (List.range 1 (List.length fields))))


-- 2-arg curried wrapper: the body's args are in the prim's POP order, so the
-- emitter pushes param2 then param1 — the shape `Lower.Module.wrapperEntry`
-- writes by hand as `a[1:n]0 a[1:n]1 P<prim>`.
wrapperDefun : ( String, String ) -> FromAst.Gen Defun
wrapperDefun ( op, prim ) =
    let
        key =
            Expr.wrapperGlobalName (if op == "" then prim else op)
    in
    FromAst.andThen
        (\p1 ->
            FromAst.andThen
                (\p2 ->
                    FromAst.pure
                        { key = key
                        , value =
                            Lam
                                { params = [ p1, p2 ]
                                , body = PrimApp { prim = prim, args = [ Var p1.id, Var p2.id ] }
                                }
                        }
                )
                (FromAst.freshBinder "$p2")
        )
        (FromAst.freshBinder "$p1")


-- 1-arg wrapper: ZERO grabs (a lone `r` misbehaves on this VM — see
-- Lower.Module.unaryWrapperEntry), i.e. an arity-1 closure, and access 0 reads
-- back the pushed arg.
unaryWrapperDefun : String -> FromAst.Gen Defun
unaryWrapperDefun prim =
    FromAst.andThen
        (\p1 ->
            FromAst.pure
                { key = Expr.wrapperGlobalName prim
                , value =
                    Lam
                        { params = [ p1 ]
                        , body = PrimApp { prim = prim, args = [ Var p1.id ] }
                        }
                }
        )
        (FromAst.freshBinder "$p1")


-- 3-arg wrapper: two grabs; params in the prim's pop order.
ternaryWrapperDefun : String -> FromAst.Gen Defun
ternaryWrapperDefun prim =
    FromAst.andThen
        (\p1 ->
            FromAst.andThen
                (\p2 ->
                    FromAst.andThen
                        (\p3 ->
                            FromAst.pure
                                { key = Expr.wrapperGlobalName prim
                                , value =
                                    Lam
                                        { params = [ p1, p2, p3 ]
                                        , body = PrimApp { prim = prim, args = [ Var p1.id, Var p2.id, Var p3.id ] }
                                        }
                                }
                        )
                        (FromAst.freshBinder "$p3")
                )
                (FromAst.freshBinder "$p2")
        )
        (FromAst.freshBinder "$p1")


-- `substring` in String.sliceLen's SOURCE order (start len str), keyed
-- "substring.curried".  The prim pops (string, start, len), so the POP-order
-- arg list is [param3, param1, param2] — the permutation
-- `Lower.Module.substringWrapperEntry` writes by hand as
-- `a[1:n]1 a[1:n]2 a[1:n]0 P substring`.
substringWrapperDefun : FromAst.Gen Defun
substringWrapperDefun =
    FromAst.andThen
        (\p1 ->
            FromAst.andThen
                (\p2 ->
                    FromAst.andThen
                        (\p3 ->
                            FromAst.pure
                                { key = Expr.wrapperGlobalName "substring"
                                , value =
                                    Lam
                                        { params = [ p1, p2, p3 ]
                                        , body = PrimApp { prim = "substring", args = [ Var p3.id, Var p1.id, Var p2.id ] }
                                        }
                                }
                        )
                        (FromAst.freshBinder "$p3")
                )
                (FromAst.freshBinder "$p2")
        )
        (FromAst.freshBinder "$p1")


-- Every unit emits the same wrapper defuns (identical duplicates are harmless:
-- defunSet is later-store-wins with byte-identical bodies).
wrapperDefuns : Result String (List Defun)
wrapperDefuns =
    sequenceMaps
        (List.map (\w -> FromAst.runGen (wrapperDefun w)) Expr.primWrappers
            ++ List.map (\p -> FromAst.runGen (unaryWrapperDefun p)) Expr.unaryPrims
            ++ List.map (\p -> FromAst.runGen (ternaryWrapperDefun p)) Expr.ternaryPrims
            ++ [ FromAst.runGen substringWrapperDefun ]
        )


nodeString : Node String -> String
nodeString (Node _ s) =
    s
