{- From stil4m/elm-syntax 7.3.9 (MIT, Copyright (c) 2018 Mats Stijlaart).
Diverged locally: the JSON codecs are pruned by
osier-compiler/selfhost/prune_codecs.py (the parse -> typecheck -> lower
path never serializes the AST).
-}

module Elm.Parser.Declarations exposing (declaration)

import Char.Extra
import Elm.Parser.Comments as Comments
import Elm.Parser.Expression exposing (expression)
import Elm.Parser.Layout as Layout
import Elm.Parser.Patterns as Patterns
import Elm.Parser.Tokens as Tokens
import Elm.Parser.TypeAnnotation as TypeAnnotation exposing (typeAnnotation, typeAnnotationNoFnExcludingTypedWithArguments, typeAnnotationWithBinders)
import Elm.Syntax.Declaration as Declaration exposing (Declaration)
import Elm.Syntax.Expression exposing (Expression)
import Elm.Syntax.Infix as Infix
import Elm.Syntax.Node as Node exposing (Node(..))
import Elm.Syntax.Pattern exposing (Pattern)
import Elm.Syntax.Range exposing (Location, Range)
import Elm.Syntax.Signature as Signature exposing (Signature)
import Elm.Syntax.Type exposing (ValueConstructor)
import Elm.Syntax.TypeAnnotation as SyntaxTypeAnnotation exposing (TypeAnnotation)
import ParserFast exposing (Parser)
import ParserWithComments exposing (Comments, WithComments)
import Rope


declaration : Parser (WithComments (Node Declaration))
declaration =
    -- THE MARKER IS DISPATCHED BY A LOOKAHEAD, not by a committing arm: `given`
    -- is a keyword only when a declaration NAME follows it, and `given : Int`
    -- (a signature for a value named `given`) has to keep parsing through the
    -- ordinary arms. A `oneOf` arm that consumed `given` and then failed would
    -- commit (`map2WithStartLocation` marks the failure), taking the whole
    -- declaration down; the peek below decides BEFORE anything is consumed.
    ParserFast.offsetSourceAndThen
        (\offset src ->
            if startsGivenDeclaration offset src then
                givenDeclaration

            else
                ordinaryDeclaration
        )


ordinaryDeclaration : Parser (WithComments (Node Declaration))
ordinaryDeclaration =
    ParserFast.oneOf5
        functionDeclarationWithoutDocumentation
        declarationWithDocumentation
        typeOrTypeAliasDefinitionWithoutDocumentation
        portDeclarationWithoutDocumentation
        infixDeclaration


{-| Is the text at `offset` a `given` marker followed by a declaration NAME?
(`given f : T`, `given f = …`.) The whitespace skipped is the marker's own
layout: the name may sit on the same line or on an indented one, and a name at
column 1 fails `maybeLayout`'s positive-indent rule at PARSE time, loudly.

The marker is NOT reserved (`Tokens.isNotReserved`), so this peek is what makes
`given` positional: `given = 1` and `given : Int` name a value, `given f = …`
marks `f`.
-}
startsGivenDeclaration : Int -> String -> Bool
startsGivenDeclaration offset src =
    ByteString.slice offset (offset + 5) src
        == "given"
        && not (isNameCharAt (offset + 5) src)
        && startsName (skipMarkerSpace (offset + 5) src) src


startsName : Int -> String -> Bool
startsName offset src =
    case ByteString.uncons (ByteString.slice offset (offset + 2) src) of
        Just ( first, _ ) ->
            Char.Extra.unicodeIsLowerFast first

        Nothing ->
            False


isNameCharAt : Int -> String -> Bool
isNameCharAt offset src =
    case ByteString.uncons (ByteString.slice offset (offset + 1) src) of
        Just ( c, _ ) ->
            Char.isAlphaNum c || c == '_'

        Nothing ->
            False


skipMarkerSpace : Int -> String -> Int
skipMarkerSpace offset src =
    case ByteString.uncons (ByteString.slice offset (offset + 1) src) of
        Just ( c, _ ) ->
            if c == ' ' || c == '\n' || c == '\u{000D}' || c == '\t' then
                skipMarkerSpace (offset + 1) src

            else
                offset

        Nothing ->
            offset


{-| THE INSTANCE-DECLARATION PREFIX (A3 U1): `given showInt : Show Int` /
`showInt = { show = String.fromInt }` — a top-level function declaration with a
`given` marker in front, recorded on `Function.isGiven` and consumed by the
instance table (A3 U2).

The marker is a keyword BY POSITION and nowhere else: `declaration` dispatches
on `startsGivenDeclaration`'s lookahead, so this arm only ever runs when the
marker IS followed by a declaration name. `given = 1` and `given : Int` (a value
named `given`) parse through the ordinary arms, `main = given` is an ordinary
reference, and `given x = 1` IS a marker on `x` — the prefix position reads as
an instance declaration, which is the deliberate reading the surface was
ratified with. A malformed instance (`given f : (`, `given` + a name at column
1) fails LOUDLY here rather than falling back, because the marker was real.

Not yet admitted: a DOC COMMENT in front of an instance declaration (the
lookahead sees the comment, not the marker); U2 can widen the peek when the
instance table gives the marker something to document.

`given` is NOT in `Tokens.isNotReserved` on purpose (see the note there): the
reservation would make it unusable as an ordinary identifier, and the marker
only needs the two prefix positions.
-}
givenDeclaration : Parser (WithComments (Node Declaration))
givenDeclaration =
    ParserFast.map2WithStartLocation
        (\start afterGiven declarationResult ->
            case declarationResult.syntax of
                Node functionRange (Declaration.FunctionDeclaration fn) ->
                    { comments =
                        afterGiven
                            |> Rope.prependTo declarationResult.comments
                    , syntax =
                        -- The declaration's range STARTS at the marker: a
                        -- diagnostic about the instance points at `given`, not
                        -- at the name it decorates.
                        Node { start = start, end = functionRange.end }
                            (Declaration.FunctionDeclaration { fn | isGiven = True })
                    }

                other ->
                    -- Unreachable: the arm's second parser only produces
                    -- function declarations.  Kept total rather than partial.
                    { comments = declarationResult.comments, syntax = other }
            )
        (ParserFast.keywordFollowedBy "given" Layout.maybeLayout)
        functionDeclarationWithoutDocumentation


declarationWithDocumentation : Parser (WithComments (Node Declaration))
declarationWithDocumentation =
    ParserFast.map2
        (\documentation afterDocumentation ->
            let
                start : Location
                start =
                    (Node.range documentation).start
            in
            case afterDocumentation.syntax of
                FunctionDeclarationAfterDocumentation functionDeclarationAfterDocumentation ->
                    case functionDeclarationAfterDocumentation.signature of
                        Just signature ->
                            let
                                (Node implementationNameRange _) =
                                    signature.implementationName

                                (Node expressionRange _) =
                                    functionDeclarationAfterDocumentation.expression
                            in
                            { comments = afterDocumentation.comments
                            , syntax =
                                Node { start = start, end = expressionRange.end }
                                    (Declaration.FunctionDeclaration
                                        { documentation = Just documentation
                                        , isGiven = False
                                        , signature =
                                            Just
                                                (Node.combine
                                                    (\nameNode typeAnnotationNode -> { name = nameNode, typeAnnotation = typeAnnotationNode, bound = functionDeclarationAfterDocumentation.boundTypes })
                                                    functionDeclarationAfterDocumentation.startName
                                                    signature.typeAnnotation
                                                )
                                        , declaration =
                                            Node { start = implementationNameRange.start, end = expressionRange.end }
                                                { name = signature.implementationName
                                                , arguments = functionDeclarationAfterDocumentation.arguments
                                                , expression = functionDeclarationAfterDocumentation.expression
                                                }
                                        }
                                    )
                            }

                        Nothing ->
                            let
                                (Node startNameRange _) =
                                    functionDeclarationAfterDocumentation.startName

                                (Node expressionRange _) =
                                    functionDeclarationAfterDocumentation.expression
                            in
                            { comments = afterDocumentation.comments
                            , syntax =
                                Node { start = start, end = expressionRange.end }
                                    (Declaration.FunctionDeclaration
                                        { documentation = Just documentation
                                        , isGiven = False
                                        , signature = Nothing
                                        , declaration =
                                            Node { start = startNameRange.start, end = expressionRange.end }
                                                { name = functionDeclarationAfterDocumentation.startName
                                                , arguments = functionDeclarationAfterDocumentation.arguments
                                                , expression = functionDeclarationAfterDocumentation.expression
                                                }
                                        }
                                    )
                            }

                TypeDeclarationAfterDocumentation typeDeclarationAfterDocumentation ->
                    let
                        end : Location
                        end =
                            case typeDeclarationAfterDocumentation.tailVariantsReverse of
                                (Node range _) :: _ ->
                                    range.end

                                [] ->
                                    let
                                        (Node headVariantRange _) =
                                            typeDeclarationAfterDocumentation.headVariant
                                    in
                                    headVariantRange.end
                    in
                    { comments = afterDocumentation.comments
                    , syntax =
                        Node { start = start, end = end }
                            (Declaration.CustomTypeDeclaration
                                { documentation = Just documentation
                                , name = typeDeclarationAfterDocumentation.name
                                , generics = typeDeclarationAfterDocumentation.parameters
                                , constructors =
                                    typeDeclarationAfterDocumentation.headVariant
                                        :: List.reverse typeDeclarationAfterDocumentation.tailVariantsReverse
                                }
                            )
                    }

                TypeAliasDeclarationAfterDocumentation typeAliasDeclarationAfterDocumentation ->
                    let
                        (Node typeAnnotationRange _) =
                            typeAliasDeclarationAfterDocumentation.typeAnnotation
                    in
                    { comments = afterDocumentation.comments
                    , syntax =
                        Node { start = start, end = typeAnnotationRange.end }
                            (Declaration.AliasDeclaration
                                { documentation = Just documentation
                                , name = typeAliasDeclarationAfterDocumentation.name
                                , generics = typeAliasDeclarationAfterDocumentation.parameters
                                , typeAnnotation = typeAliasDeclarationAfterDocumentation.typeAnnotation
                                }
                            )
                    }

                PortDeclarationAfterDocumentation portDeclarationAfterName ->
                    let
                        (Node typeAnnotationRange _) =
                            portDeclarationAfterName.typeAnnotation
                    in
                    { comments =
                        Rope.one documentation
                            |> Rope.filledPrependTo afterDocumentation.comments
                    , syntax =
                        Node
                            { start = portDeclarationAfterName.startLocation
                            , end = typeAnnotationRange.end
                            }
                            (Declaration.PortDeclaration
                                { name = portDeclarationAfterName.name
                                , typeAnnotation = portDeclarationAfterName.typeAnnotation
                                , bound = []
                                }
                            )
                    }
        )
        Comments.declarationDocumentation
        (Layout.layoutStrictFollowedByWithComments
            (ParserFast.oneOf3
                functionAfterDocumentation
                typeOrTypeAliasDefinitionAfterDocumentation
                portDeclarationAfterDocumentation
            )
        )
        |> ParserFast.validate
            (\result ->
                let
                    (Node _ decl) =
                        result.syntax
                in
                case decl of
                    Declaration.FunctionDeclaration letFunctionDeclaration ->
                        case letFunctionDeclaration.signature of
                            Nothing ->
                                True

                            Just (Node _ signature) ->
                                -- Subset-compatibility: sequential let (see the
                                -- matching reorder in Elm.Parser.Expression).
                                let
                                    (Node _ implementation) =
                                        letFunctionDeclaration.declaration

                                    (Node _ implementationName) =
                                        implementation.name

                                    (Node _ signatureName) =
                                        signature.name
                                in
                                implementationName == signatureName ++ ""

                    _ ->
                        True
            )
            "Expected to find the same name for declaration and signature"


type DeclarationAfterDocumentation
    = FunctionDeclarationAfterDocumentation
        { startName : Node String
        , signature :
            Maybe
                { typeAnnotation : Node TypeAnnotation
                , implementationName : Node String
                }
        , boundTypes : List (Node String)
        , arguments : List (Node Pattern)
        , expression : Node Expression
        }
    | TypeDeclarationAfterDocumentation
        { name : Node String
        , parameters : List (Node String)
        , headVariant : Node ValueConstructor
        , tailVariantsReverse : List (Node ValueConstructor)
        }
    | TypeAliasDeclarationAfterDocumentation
        { name : Node String
        , parameters : List (Node String)
        , typeAnnotation : Node TypeAnnotation
        }
    | PortDeclarationAfterDocumentation
        { startLocation : Location
        , name : Node String
        , typeAnnotation : Node TypeAnnotation
        }


type TypeOrTypeAliasDeclarationWithoutDocumentation
    = TypeDeclarationWithoutDocumentation
        { name : Node String
        , parameters : List (Node String)
        , headVariant : Node ValueConstructor
        , tailVariantsReverse : List (Node ValueConstructor)
        }
    | TypeAliasDeclarationWithoutDocumentation
        { name : Node String
        , parameters : List (Node String)
        , typeAnnotation : Node TypeAnnotation
        }


{-| After the `:`: layout, the optional `type <n>+ .` prefix, and the
annotation — ONE `map2` so the prefix's internal backtracking cannot leak a
half-consumed signature (a present `:` commits the whole annotation).
-}
functionSignatureAfterColon : Parser (WithComments { typeAnnotation : Node TypeAnnotation, boundTypes : List (Node String) })
functionSignatureAfterColon =
    ParserFast.map2
        (\commentsBeforeTypeAnnotation typeAnnotationResult ->
            { comments =
                commentsBeforeTypeAnnotation
                    |> Rope.prependTo typeAnnotationResult.comments
            , syntax =
                { typeAnnotation = typeAnnotationResult.syntax.syntax
                , boundTypes = typeAnnotationResult.syntax.bound
                }
            }
        )
        Layout.maybeLayout
        TypeAnnotation.typeAnnotationWithBinders


functionSignature : Parser (Maybe { comments : Comments, implementationName : Node String, typeAnnotation : Node TypeAnnotation, boundTypes : List (Node String) })
functionSignature =
    ParserFast.orSucceed
        (ParserFast.symbolFollowedBy ":"
            (ParserFast.map2
                (\afterColon implementationName ->
                    Just
                        { comments = afterColon.comments
                        , implementationName = implementationName.syntax
                        , typeAnnotation = afterColon.syntax.typeAnnotation
                        , boundTypes = afterColon.syntax.boundTypes
                        }
                )
                functionSignatureAfterColon
                (ParserFast.map2
                    (\implementationName afterImplementationName ->
                        { comments =
                            implementationName.comments
                                |> Rope.prependTo afterImplementationName
                        , syntax = implementationName.syntax
                        }
                    )
                    (Layout.layoutStrictFollowedBy
                        Tokens.functionNameNode
                    )
                    Layout.maybeLayout
                )
            )
        )
        Nothing


functionAfterDocumentation : Parser (WithComments DeclarationAfterDocumentation)
functionAfterDocumentation =
    ParserFast.map6
        (\startName commentsAfterStartName maybeSignature arguments commentsAfterEqual result ->
            { comments =
                (case maybeSignature of
                    Nothing ->
                        commentsAfterStartName

                    Just signature ->
                        commentsAfterStartName |> Rope.prependTo signature.comments
                )
                    |> Rope.prependTo arguments.comments
                    |> Rope.prependTo commentsAfterEqual
                    |> Rope.prependTo result.comments
            , syntax =
                FunctionDeclarationAfterDocumentation
                    { startName = startName
                    , signature = maybeSignature |> Maybe.map (\s -> { typeAnnotation = s.typeAnnotation, implementationName = s.implementationName })
                    , arguments = arguments.syntax
                    , expression = result.syntax
                    , boundTypes = Maybe.map .boundTypes maybeSignature |> Maybe.withDefault []
                    }
            }
        )
        -- infix declarations itself don't have documentation
        Tokens.functionNameNode
        Layout.maybeLayout
        functionSignature
        parameterPatternsEqual
        Layout.maybeLayout
        expression


functionDeclarationWithoutDocumentation : Parser (WithComments (Node Declaration))
functionDeclarationWithoutDocumentation =
    ParserFast.map6WithStartLocation
        (\startNameStart startNameNode commentsAfterStartName maybeSignature arguments commentsAfterEqual result ->
            let
                allComments : Comments
                allComments =
                    (case maybeSignature of
                        Nothing ->
                            commentsAfterStartName

                        Just signature ->
                            commentsAfterStartName |> Rope.prependTo signature.comments
                    )
                        |> Rope.prependTo arguments.comments
                        |> Rope.prependTo commentsAfterEqual
                        |> Rope.prependTo result.comments
            in
            case maybeSignature of
                Nothing ->
                    let
                        (Node expressionRange _) =
                            result.syntax
                    in
                    { comments = allComments
                    , syntax =
                        Node { start = startNameStart, end = expressionRange.end }
                            (Declaration.FunctionDeclaration
                                { documentation = Nothing
                                , isGiven = False
                                , signature = Nothing
                                , declaration =
                                    Node { start = startNameStart, end = expressionRange.end }
                                        { name = startNameNode
                                        , arguments = arguments.syntax
                                        , expression = result.syntax
                                        }
                                }
                            )
                    }

                Just signature ->
                    let
                        (Node implementationNameRange _) =
                            signature.implementationName

                        (Node expressionRange _) =
                            result.syntax
                    in
                    { comments = allComments
                    , syntax =
                        Node { start = startNameStart, end = expressionRange.end }
                            (Declaration.FunctionDeclaration
                                { documentation = Nothing
                                , isGiven = False
                                , signature = Just (Node.combine (\nameNode typeAnnotationNode -> { name = nameNode, typeAnnotation = typeAnnotationNode, bound = signature.boundTypes }) startNameNode signature.typeAnnotation)
                                , declaration =
                                    Node { start = implementationNameRange.start, end = expressionRange.end }
                                        { name = signature.implementationName
                                        , arguments = arguments.syntax
                                        , expression = result.syntax
                                        }
                                }
                            )
                    }
        )
        Tokens.functionNameNotInfixNode
        Layout.maybeLayout
        functionSignature
        parameterPatternsEqual
        Layout.maybeLayout
        expression
        |> ParserFast.validate
            (\result ->
                let
                    (Node _ decl) =
                        result.syntax
                in
                case decl of
                    Declaration.FunctionDeclaration letFunctionDeclaration ->
                        case letFunctionDeclaration.signature of
                            Nothing ->
                                True

                            Just (Node _ signature) ->
                                -- Subset-compatibility: sequential let (see the
                                -- matching reorder in Elm.Parser.Expression).
                                let
                                    (Node _ implementation) =
                                        letFunctionDeclaration.declaration

                                    (Node _ implementationName) =
                                        implementation.name

                                    (Node _ signatureName) =
                                        signature.name
                                in
                                implementationName == signatureName ++ ""

                    _ ->
                        True
            )
            "Expected to find the same name for declaration and signature"


parameterPatternsEqual : Parser (WithComments (List (Node Pattern)))
parameterPatternsEqual =
    ParserWithComments.until Tokens.equal
        (ParserFast.map2
            (\patternResult commentsAfterPattern ->
                { comments = patternResult.comments |> Rope.prependTo commentsAfterPattern
                , syntax = patternResult.syntax
                }
            )
            Patterns.patternNotDirectlyComposing
            Layout.maybeLayout
        )


infixDeclaration : Parser (WithComments (Node Declaration))
infixDeclaration =
    ParserFast.map9WithRange
        (\range commentsAfterInfix direction commentsAfterDirection precedence commentsAfterPrecedence operator commentsAfterOperator commentsAfterEqual fn ->
            { comments =
                commentsAfterInfix
                    |> Rope.prependTo commentsAfterDirection
                    |> Rope.prependTo commentsAfterPrecedence
                    |> Rope.prependTo commentsAfterOperator
                    |> Rope.prependTo commentsAfterEqual
            , syntax =
                Node range
                    (Declaration.InfixDeclaration
                        { direction = direction, precedence = precedence, operator = operator, function = fn }
                    )
            }
        )
        (ParserFast.keywordFollowedBy "infix" Layout.maybeLayout)
        infixDirection
        Layout.maybeLayout
        (ParserFast.integerDecimalMapWithRange Node)
        Layout.maybeLayout
        (ParserFast.symbolFollowedBy "("
            (ParserFast.whileWithoutLinebreakAnd2PartUtf16ValidateMapWithRangeBacktrackableFollowedBySymbol
                (\operatorRange operator ->
                    Node
                        { start = { row = operatorRange.start.row, column = operatorRange.start.column - 1 }
                        , end = { row = operatorRange.end.row, column = operatorRange.end.column + 1 }
                        }
                        operator
                )
                Tokens.isOperatorSymbolChar
                Tokens.isAllowedOperatorToken
                ")"
            )
        )
        Layout.maybeLayout
        (ParserFast.symbolFollowedBy "=" Layout.maybeLayout)
        Tokens.functionNameNode


infixDirection : ParserFast.Parser (Node Infix.InfixDirection)
infixDirection =
    ParserFast.oneOf3
        (ParserFast.mapWithRange Node (ParserFast.keyword "right" Infix.Right))
        (ParserFast.mapWithRange Node (ParserFast.keyword "left" Infix.Left))
        (ParserFast.mapWithRange Node (ParserFast.keyword "non" Infix.Non))


portDeclarationAfterDocumentation : Parser (WithComments DeclarationAfterDocumentation)
portDeclarationAfterDocumentation =
    ParserFast.map5
        (\commentsAfterPort ((Node nameRange _) as name) commentsAfterName commentsAfterColon typeAnnotationResult ->
            { comments =
                commentsAfterPort
                    |> Rope.prependTo commentsAfterName
                    |> Rope.prependTo typeAnnotationResult.comments
                    |> Rope.prependTo commentsAfterColon
            , syntax =
                PortDeclarationAfterDocumentation
                    { startLocation = { row = nameRange.start.row, column = 1 }
                    , name = name
                    , typeAnnotation = typeAnnotationResult.syntax
                    }
            }
        )
        (ParserFast.keywordFollowedBy "port" Layout.maybeLayout)
        Tokens.functionNameNode
        Layout.maybeLayout
        (ParserFast.symbolFollowedBy ":" Layout.maybeLayout)
        typeAnnotation


portDeclarationWithoutDocumentation : Parser (WithComments (Node Declaration))
portDeclarationWithoutDocumentation =
    ParserFast.map5
        (\commentsAfterPort ((Node nameRange _) as name) commentsAfterName commentsAfterColon typeAnnotationResult ->
            let
                (Node { end } _) =
                    typeAnnotationResult.syntax
            in
            { comments =
                commentsAfterPort
                    |> Rope.prependTo commentsAfterName
                    |> Rope.prependTo commentsAfterColon
                    |> Rope.prependTo typeAnnotationResult.comments
            , syntax =
                Node
                    { start = { row = nameRange.start.row, column = 1 }
                    , end = end
                    }
                    (Declaration.PortDeclaration
                        { name = name
                        , typeAnnotation = typeAnnotationResult.syntax
                        , bound = []
                        }
                    )
            }
        )
        (ParserFast.keywordFollowedBy "port" Layout.maybeLayout)
        Tokens.functionNameNode
        Layout.maybeLayout
        (ParserFast.symbolFollowedBy ":" Layout.maybeLayout)
        typeAnnotation


typeOrTypeAliasDefinitionAfterDocumentation : Parser (WithComments DeclarationAfterDocumentation)
typeOrTypeAliasDefinitionAfterDocumentation =
    ParserFast.map2
        (\commentsAfterType declarationAfterDocumentation ->
            { comments = commentsAfterType |> Rope.prependTo declarationAfterDocumentation.comments
            , syntax = declarationAfterDocumentation.syntax
            }
        )
        (ParserFast.keywordFollowedBy "type" Layout.maybeLayout)
        (ParserFast.oneOf2
            typeAliasDefinitionAfterDocumentationAfterTypePrefix
            customTypeDefinitionAfterDocumentationAfterTypePrefix
        )


typeAliasDefinitionAfterDocumentationAfterTypePrefix : Parser (WithComments DeclarationAfterDocumentation)
typeAliasDefinitionAfterDocumentationAfterTypePrefix =
    ParserFast.map6
        (\commentsAfterAlias name commentsAfterName parameters commentsAfterEquals typeAnnotationResult ->
            { comments =
                commentsAfterAlias
                    |> Rope.prependTo commentsAfterName
                    |> Rope.prependTo parameters.comments
                    |> Rope.prependTo commentsAfterEquals
                    |> Rope.prependTo typeAnnotationResult.comments
            , syntax =
                TypeAliasDeclarationAfterDocumentation
                    { name = name
                    , parameters = parameters.syntax
                    , typeAnnotation = typeAnnotationResult.syntax
                    }
            }
        )
        (ParserFast.keywordFollowedBy "alias" Layout.maybeLayout)
        Tokens.typeNameNode
        Layout.maybeLayout
        typeGenericListEquals
        Layout.maybeLayout
        typeAnnotation


customTypeDefinitionAfterDocumentationAfterTypePrefix : Parser (WithComments DeclarationAfterDocumentation)
customTypeDefinitionAfterDocumentationAfterTypePrefix =
    ParserFast.map6
        (\name commentsAfterName parameters commentsAfterEqual headVariant tailVariantsReverse ->
            { comments =
                commentsAfterName
                    |> Rope.prependTo parameters.comments
                    |> Rope.prependTo commentsAfterEqual
                    |> Rope.prependTo headVariant.comments
                    |> Rope.prependTo tailVariantsReverse.comments
            , syntax =
                TypeDeclarationAfterDocumentation
                    { name = name
                    , parameters = parameters.syntax
                    , headVariant = headVariant.syntax
                    , tailVariantsReverse = tailVariantsReverse.syntax
                    }
            }
        )
        Tokens.typeNameNode
        Layout.maybeLayout
        typeGenericListEquals
        Layout.maybeLayout
        valueConstructorOptimisticLayout
        (ParserWithComments.manyWithoutReverse
            (ParserFast.symbolFollowedBy "|"
                (Layout.positivelyIndentedPlusFollowedBy 1
                    (ParserFast.map2
                        (\commentsBeforePipe variantResult ->
                            { comments =
                                commentsBeforePipe
                                    |> Rope.prependTo variantResult.comments
                            , syntax = variantResult.syntax
                            }
                        )
                        Layout.maybeLayout
                        valueConstructorOptimisticLayout
                    )
                )
            )
        )


typeOrTypeAliasDefinitionWithoutDocumentation : Parser (WithComments (Node Declaration.Declaration))
typeOrTypeAliasDefinitionWithoutDocumentation =
    ParserFast.map2WithStartLocation
        (\start commentsAfterType afterStart ->
            let
                allComments : Comments
                allComments =
                    commentsAfterType |> Rope.prependTo afterStart.comments
            in
            case afterStart.syntax of
                TypeDeclarationWithoutDocumentation typeDeclarationAfterDocumentation ->
                    let
                        end : Location
                        end =
                            case typeDeclarationAfterDocumentation.tailVariantsReverse of
                                (Node range _) :: _ ->
                                    range.end

                                [] ->
                                    let
                                        (Node headVariantRange _) =
                                            typeDeclarationAfterDocumentation.headVariant
                                    in
                                    headVariantRange.end
                    in
                    { comments = allComments
                    , syntax =
                        Node { start = start, end = end }
                            (Declaration.CustomTypeDeclaration
                                { documentation = Nothing
                                , name = typeDeclarationAfterDocumentation.name
                                , generics = typeDeclarationAfterDocumentation.parameters
                                , constructors =
                                    typeDeclarationAfterDocumentation.headVariant
                                        :: List.reverse typeDeclarationAfterDocumentation.tailVariantsReverse
                                }
                            )
                    }

                TypeAliasDeclarationWithoutDocumentation typeAliasDeclarationAfterDocumentation ->
                    let
                        (Node typeAnnotationRange _) =
                            typeAliasDeclarationAfterDocumentation.typeAnnotation
                    in
                    { comments = allComments
                    , syntax =
                        Node { start = start, end = typeAnnotationRange.end }
                            (Declaration.AliasDeclaration
                                { documentation = Nothing
                                , name = typeAliasDeclarationAfterDocumentation.name
                                , generics = typeAliasDeclarationAfterDocumentation.parameters
                                , typeAnnotation = typeAliasDeclarationAfterDocumentation.typeAnnotation
                                }
                            )
                    }
        )
        (ParserFast.keywordFollowedBy "type"
            Layout.maybeLayout
        )
        (ParserFast.oneOf2
            typeAliasDefinitionWithoutDocumentationAfterTypePrefix
            customTypeDefinitionWithoutDocumentationAfterTypePrefix
        )


typeAliasDefinitionWithoutDocumentationAfterTypePrefix : Parser (WithComments TypeOrTypeAliasDeclarationWithoutDocumentation)
typeAliasDefinitionWithoutDocumentationAfterTypePrefix =
    ParserFast.map6
        (\commentsAfterAlias name commentsAfterName parameters commentsAfterEqual typeAnnotationResult ->
            { comments =
                commentsAfterAlias
                    |> Rope.prependTo commentsAfterName
                    |> Rope.prependTo parameters.comments
                    |> Rope.prependTo commentsAfterEqual
                    |> Rope.prependTo typeAnnotationResult.comments
            , syntax =
                TypeAliasDeclarationWithoutDocumentation
                    { name = name
                    , parameters = parameters.syntax
                    , typeAnnotation = typeAnnotationResult.syntax
                    }
            }
        )
        (ParserFast.keywordFollowedBy "alias" Layout.maybeLayout)
        Tokens.typeNameNode
        Layout.maybeLayout
        typeGenericListEquals
        Layout.maybeLayout
        typeAnnotation


customTypeDefinitionWithoutDocumentationAfterTypePrefix : Parser (WithComments TypeOrTypeAliasDeclarationWithoutDocumentation)
customTypeDefinitionWithoutDocumentationAfterTypePrefix =
    ParserFast.map6
        (\name commentsAfterName parameters commentsAfterEqual headVariant tailVariantsReverse ->
            { comments =
                commentsAfterName
                    |> Rope.prependTo parameters.comments
                    |> Rope.prependTo commentsAfterEqual
                    |> Rope.prependTo headVariant.comments
                    |> Rope.prependTo tailVariantsReverse.comments
            , syntax =
                TypeDeclarationWithoutDocumentation
                    { name = name
                    , parameters = parameters.syntax
                    , headVariant = headVariant.syntax
                    , tailVariantsReverse = tailVariantsReverse.syntax
                    }
            }
        )
        Tokens.typeNameNode
        Layout.maybeLayout
        typeGenericListEquals
        Layout.maybeLayout
        valueConstructorOptimisticLayout
        (ParserWithComments.manyWithoutReverse
            (ParserFast.symbolFollowedBy "|"
                (Layout.positivelyIndentedPlusFollowedBy 1
                    (ParserFast.map2
                        (\commentsBeforePipe variantResult ->
                            { comments =
                                commentsBeforePipe
                                    |> Rope.prependTo variantResult.comments
                            , syntax = variantResult.syntax
                            }
                        )
                        Layout.maybeLayout
                        valueConstructorOptimisticLayout
                    )
                )
            )
        )


valueConstructorOptimisticLayout : Parser (WithComments (Node ValueConstructor))
valueConstructorOptimisticLayout =
    ParserFast.map4
        (\((Node nameRange _) as name) commentsAfterName argumentsReverse maybeResult ->
            let
                ( colonArgs, result ) =
                    splitResultAnnotation maybeResult.syntax

                arguments =
                    List.reverse argumentsReverse.syntax ++ colonArgs

                fullRange : Range
                fullRange =
                    case ( argumentsReverse.syntax, result ) of
                        ( (Node lastArgRange _) :: _, _ ) ->
                            { start = nameRange.start, end = lastArgRange.end }

                        ( [], Just (Node resultRange _) ) ->
                            { start = nameRange.start, end = resultRange.end }

                        ( [], Nothing ) ->
                            nameRange
            in
            { comments =
                commentsAfterName
                    |> Rope.prependTo argumentsReverse.comments
                    |> Rope.prependTo maybeResult.comments
            , syntax =
                Node fullRange
                    { name = name
                    , arguments = arguments
                    , result = result
                    }
            }
        )
        Tokens.typeNameNode
        Layout.optimisticLayout
        (ParserWithComments.manyWithoutReverse
            (Layout.positivelyIndentedFollowedBy
                (ParserFast.map2
                    (\typeAnnotationResult commentsAfter ->
                        { comments = typeAnnotationResult.comments |> Rope.prependTo commentsAfter
                        , syntax = typeAnnotationResult.syntax
                        }
                    )
                    typeAnnotationNoFnExcludingTypedWithArguments
                    Layout.optimisticLayout
                )
            )
        )
        -- The optional per-constructor result annotation
        -- (`Here : Has l t { l : t | rho }`). `:` cannot start a declaration
        -- and the variant separator is `|`, so an immediately-following `:`
        -- is unambiguous; the OrSucceed fallback leaves the state untouched,
        -- so UNANNOTATED constructors parse exactly as before.
        (ParserFast.map3OrSucceed
            (\commentsBeforeColon typeAnnotationResult commentsAfter ->
                { comments =
                    commentsBeforeColon
                        |> Rope.prependTo typeAnnotationResult.comments
                        |> Rope.prependTo commentsAfter
                , syntax = Just typeAnnotationResult.syntax
                }
            )
            (ParserFast.symbolFollowedBy ":" Layout.optimisticLayout)
            TypeAnnotation.typeAnnotation
            Layout.optimisticLayout
            { comments = Rope.empty, syntax = Nothing }
        )


-- Split a GADT result annotation's function-arrow chain at its LAST arrow so
-- the ARROW spelling (`C : A -> B -> T`) produces the SAME AST as the plain
-- argument spelling (`C A B : T`): `arguments = [A, B]`, `result = T`.
-- Without the split the whole `A -> B -> T` lands in `result`, so the lowerer
-- emits an arity-0 ctor defun and applying the ctor crashes
-- (`apply non-callable`).  The final (non-function) annotation is the result;
-- every arrow to its left is one argument.
splitResultAnnotation : Maybe (Node TypeAnnotation) -> ( List (Node TypeAnnotation), Maybe (Node TypeAnnotation) )
splitResultAnnotation maybeResult =
    case maybeResult of
        Nothing ->
            ( [], Nothing )

        Just resultNode ->
            let
                ( args, result ) =
                    splitResultNode resultNode
            in
            ( args, Just result )


splitResultNode : Node TypeAnnotation -> ( List (Node TypeAnnotation), Node TypeAnnotation )
splitResultNode ((Node _ ann) as node) =
    case ann of
        SyntaxTypeAnnotation.FunctionTypeAnnotation left right ->
            let
                ( args, result ) =
                    splitResultNode right
            in
            ( left :: args, result )

        _ ->
            ( [], node )


typeGenericListEquals : Parser (WithComments (List (Node String)))
typeGenericListEquals =
    ParserWithComments.until Tokens.equal
        (ParserFast.map2
            (\name commentsAfterName ->
                { comments = commentsAfterName
                , syntax = name
                }
            )
            Tokens.functionNameNode
            Layout.maybeLayout
        )
