{- From stil4m/elm-syntax 7.3.9 (MIT, Copyright (c) 2018 Mats Stijlaart).
Diverged locally: the JSON codecs are pruned by
osier-compiler/selfhost/prune_codecs.py (the parse -> typecheck -> lower
path never serializes the AST). FXUI patch hunk 2 lets the record-setter
separator accept `<-` as well as `=` (an `<-` RHS is wrapped in
`InsertionValue`; see THIRD-PARTY.md). Hunk 4 (Osier's own) adds the binding
operators `let*` / `let+ … and+`, desugared HERE into the `andThen` / `map2`
application the source means — see "Binding operators" below, and
THIRD-PARTY.md. Hunk 5 (Osier's own) adds the staging surface `.< e >.` (quote)
and `.~e.` (splice), desugared HERE into the `Staging.quote` application — see
"Staging: quote and splice" below, and THIRD-PARTY.md. Hunk 6 (Osier's own, H2)
adds the TYPED quote `.[ e ].` — the body is a parsed expression with `.~e.`
holes and the node carries the raw route's `Staging.quote` application — see
"the TYPED quote" below. Hunk 7 (Osier's own, L1d U1) adds that quote's LABEL
BINDER prefix `.[ .\( lbl ) -> e ].` — see "the LABEL BINDER" below.
-}

module Elm.Parser.Expression exposing (expression)

import Char.Extra
import Elm.Parser.Layout as Layout
import Elm.Parser.Patterns as Patterns
import Elm.Parser.Tokens as Tokens
import Elm.Parser.TypeAnnotation as TypeAnnotation
import Elm.Syntax.Expression as Expression exposing (Case, Expression(..), LetDeclaration(..), RecordSetter)
import Elm.Syntax.Infix as Infix
import Elm.Syntax.Node as Node exposing (Node(..))
import Elm.Syntax.Pattern exposing (Pattern(..))
import Elm.Syntax.Range exposing (Location, Range)
import Elm.Syntax.Signature exposing (Signature)
import ParserFast exposing (Parser)
import ParserWithComments exposing (Comments, WithComments)
import Rope


subExpression : Parser (WithComments (Node Expression))
subExpression =
    -- functionally, a simple oneOf would be correct as well.
    -- However, since this parser is called _a lot_,
    --   we squeeze out a bit more speed by de-duplicating slices etc
    ParserFast.offsetSourceAndThen
        (\offset source ->
            case ByteString.slice offset (offset + 1) source of
                "\"" ->
                    literalExpression

                "(" ->
                    tupledExpressionIfNecessaryFollowedByRecordAccess

                "[" ->
                    listOrGlslExpression

                "{" ->
                    recordExpressionFollowedByRecordAccess

                "c" ->
                    caseOrUnqualifiedReferenceExpression

                "\\" ->
                    lambdaExpression

                "l" ->
                    letOrUnqualifiedReferenceExpression

                "i" ->
                    ifOrUnqualifiedReferenceExpression

                "." ->
                    if ByteString.slice offset (offset + 2) source == ".<" then
                        quoteExpression

                    else if ByteString.slice offset (offset + 2) source == ".[" then
                        typedQuoteExpression

                    else if ByteString.slice offset (offset + 2) source == ".~" then
                        -- A splice is a HOLE IN A TEMPLATE: it is an expression
                        -- node (`SpliceHole`), and the CHECKER refuses one that
                        -- is not inside a typed quote's body (`.[ … ].`) with a
                        -- NAMED message.  Parsing it here (rather than refusing
                        -- at `.~`, which is where H1a refused it) is what makes
                        -- a hole an EXPRESSION the typed quote's body can hold.
                        spliceHoleExpression

                    else
                        recordAccessFunctionExpression

                "-" ->
                    negationOperation

                "'" ->
                    charLiteralExpression

                "_" ->
                    -- holesynth U1: the bare `_` in EXPRESSION position is a
                    -- SYNTHESIS HOLE (`HoleExpr`). Exactly the bare underscore:
                    -- a `_` that starts a longer token (`_x`) keeps today's
                    -- parse — the fall-through to the reference parser, which
                    -- refuses it (`_` begins no name: a function name starts
                    -- with a lower-case letter) — so the hole arm cannot
                    -- swallow an identifier that used to fail.
                    if startsHoleName offset source then
                        referenceOrNumberExpression

                    else
                        holeExpression

                "a" ->
                    if ByteString.slice offset (offset + 4) source == "and+" then
                        -- `and+` is a RESERVED TOKEN (the binding-operator
                        -- separator), not an application argument: without this
                        -- the greedy application parser reads `e1 and+ y` as
                        -- `((e1 and) + y)` and swallows the separator — MEASURED,
                        -- `1 and` parses and only the checker objects
                        -- (`unknown name: and`).  Refusing the token here is what
                        -- makes an application stop at `and+` exactly as it stops
                        -- at the reserved word `in`.
                        ParserFast.problem "`and+` separates the bindings of a `let+` and cannot be a name here"

                    else
                        referenceOrNumberExpression

                _ ->
                    referenceOrNumberExpression
        )


caseOrUnqualifiedReferenceExpression : Parser (WithComments (Node Expression))
caseOrUnqualifiedReferenceExpression =
    ParserFast.oneOf2
        caseExpression
        unqualifiedFunctionReferenceExpressionFollowedByRecordAccess


letOrUnqualifiedReferenceExpression : Parser (WithComments (Node Expression))
letOrUnqualifiedReferenceExpression =
    ParserFast.oneOf4
        letStarExpression
        letPlusExpression
        letExpression
        unqualifiedFunctionReferenceExpressionFollowedByRecordAccess


ifOrUnqualifiedReferenceExpression : Parser (WithComments (Node Expression))
ifOrUnqualifiedReferenceExpression =
    ParserFast.oneOf2
        ifBlockExpression
        unqualifiedFunctionReferenceExpressionFollowedByRecordAccess


referenceOrNumberExpression : Parser (WithComments (Node Expression))
referenceOrNumberExpression =
    ParserFast.oneOf3
        qualifiedOrVariantOrRecordConstructorReferenceExpressionFollowedByRecordAccess
        unqualifiedFunctionReferenceExpressionFollowedByRecordAccess
        numberExpression


multiRecordAccess : ParserFast.Parser (List (Node String))
multiRecordAccess =
    ParserFast.loopWhileSucceeds
        (recordAccessStep Tokens.functionNameNode)
        []
        (::)
        List.reverse


multiRecordAccessMap : (List (Node String) -> res) -> ParserFast.Parser res
multiRecordAccessMap fieldsToRes =
    ParserFast.loopWhileSucceeds
        (recordAccessStep Tokens.functionNameNode)
        []
        (::)
        (\reversed -> fieldsToRes (List.reverse reversed))


{-| `.name`, and the ONE place a `.` is allowed to be something else: a `.`
that cannot begin a field name is NOT a record access, so it fails
UNCOMMITTED here and the caller decides what it is.  Before this guard
`symbol "."` committed first and the name parser then died one column PAST the
dot (`main = identity 1 .` was `unexpected character` at col 20, MEASURED on
the pre-staging compiler), which is what made a splice's closing `.~e.` dot
inexpressible.

The predicate is the field-name START a record access could actually take
(`Char.Extra.unicodeIsLowerFast`, the same one `Tokens.functionName` requires),
so an accepted program's parse is unchanged — only a dot that was already a
parse error becomes a different, later message.
-}
recordAccessStep : ParserFast.Parser field -> ParserFast.Parser field
recordAccessStep nameParser =
    ParserFast.offsetSourceAndThen
        (\offset source ->
            if startsRecordField offset source then
                ParserFast.symbolFollowedBy "." nameParser

            else
                ParserFast.problem "a `.` here starts no record field"
        )


startsRecordField : Int -> String -> Bool
startsRecordField offset source =
    ByteString.any Char.Extra.unicodeIsLowerFast (ByteString.slice (offset + 1) (offset + 2) source)


precedence1ApR : InfixOperatorInfo
precedence1ApR =
    infixLeft 1 "|>"


precedence1ApL : InfixOperatorInfo
precedence1ApL =
    infixRight 1 "<|"


precedence2Or : InfixOperatorInfo
precedence2Or =
    infixRight 2 "||"


precedence3And : InfixOperatorInfo
precedence3And =
    infixRight 3 "&&"


precedence4Eq : InfixOperatorInfo
precedence4Eq =
    infixNonAssociative 4 "=="


precedence4Neq : InfixOperatorInfo
precedence4Neq =
    infixNonAssociative 4 "/="


precedence4Le : InfixOperatorInfo
precedence4Le =
    infixNonAssociative 4 "<="


precedence4Ge : InfixOperatorInfo
precedence4Ge =
    infixNonAssociative 4 ">="


precedence4Gt : InfixOperatorInfo
precedence4Gt =
    infixNonAssociative 4 ">"


precedence4Lt : InfixOperatorInfo
precedence4Lt =
    infixNonAssociative 4 "<"


precedence5append : InfixOperatorInfo
precedence5append =
    infixRight 5 "++"


precedence5Cons : InfixOperatorInfo
precedence5Cons =
    infixRight 5 "::"


precedence5Keep : InfixOperatorInfo
precedence5Keep =
    infixLeft 5 "|="


precedence6Add : InfixOperatorInfo
precedence6Add =
    infixLeft 6 "+"


precedence6Sub : InfixOperatorInfo
precedence6Sub =
    infixLeft 6 "-"


precedence6Ignore : InfixOperatorInfo
precedence6Ignore =
    infixLeft 6 "|."


precedence7Idiv : InfixOperatorInfo
precedence7Idiv =
    infixLeft 7 "//"


precedence7Mul : InfixOperatorInfo
precedence7Mul =
    infixLeft 7 "*"


precedence7Fdiv : InfixOperatorInfo
precedence7Fdiv =
    infixLeft 7 "/"


precedence7Slash : InfixOperatorInfo
precedence7Slash =
    infixRight 7 "</>"


precedence8QuestionMark : InfixOperatorInfo
precedence8QuestionMark =
    infixLeft 8 "<?>"


precedence8Pow : InfixOperatorInfo
precedence8Pow =
    infixRight 8 "^"


precedence9ComposeR : InfixOperatorInfo
precedence9ComposeR =
    infixRight 9 ">>"


precedence9ComposeL : InfixOperatorInfo
precedence9ComposeL =
    infixLeft 9 "<<"


expression : Parser (WithComments (Node Expression))
expression =
    extendedSubExpressionOptimisticLayout Ok .extensionRight


glslExpressionAfterOpeningSquareBracket : Parser (WithComments (Node Expression))
glslExpressionAfterOpeningSquareBracket =
    ParserFast.symbolFollowedBy "glsl|"
        (ParserFast.mapWithRange
            (\range s ->
                { comments = Rope.empty
                , syntax =
                    Node
                        -- TODO for v8: don't include extra end width (from bug in elm/parser) in range
                        { start = { row = range.start.row, column = range.start.column - 6 }
                        , end = { row = range.end.row, column = range.end.column + 2 }
                        }
                        (GLSLExpression s)
                }
            )
            (ParserFast.loopUntil
                (ParserFast.symbol "|]" ())
                (ParserFast.oneOf2
                    (ParserFast.symbol "|" "|")
                    (ParserFast.atLeastOneWhile (\c -> c /= '|'))
                )
                ""
                (\extension soFar ->
                    soFar ++ extension ++ ""
                )
                identity
            )
        )


listOrGlslExpression : Parser (WithComments (Node Expression))
listOrGlslExpression =
    ParserFast.symbolFollowedBy "[" expressionAfterOpeningSquareBracket


expressionAfterOpeningSquareBracket : Parser (WithComments (Node Expression))
expressionAfterOpeningSquareBracket =
    ParserFast.oneOf2
        glslExpressionAfterOpeningSquareBracket
        (ParserFast.map2WithRange
            (\range commentsBefore elements ->
                { comments = commentsBefore |> Rope.prependTo elements.comments
                , syntax =
                    Node
                        { start = { row = range.start.row, column = range.start.column - 1 }
                        , end = range.end
                        }
                        elements.syntax
                }
            )
            Layout.maybeLayout
            (ParserFast.oneOf2
                (ParserFast.symbol "]" { comments = Rope.empty, syntax = ListExpr [] })
                (ParserFast.map3
                    (\head commentsAfterHead tail ->
                        { comments =
                            head.comments
                                |> Rope.prependTo commentsAfterHead
                                |> Rope.prependTo tail.comments
                        , syntax = ListExpr (head.syntax :: tail.syntax)
                        }
                    )
                    expression
                    Layout.maybeLayout
                    (ParserWithComments.many
                        (ParserFast.symbolFollowedBy ","
                            (Layout.maybeAroundBothSides expression)
                        )
                    )
                    |> ParserFast.followedBySymbol "]"
                )
            )
        )



-- recordExpression


recordExpressionFollowedByRecordAccess : Parser (WithComments (Node Expression))
recordExpressionFollowedByRecordAccess =
    ParserFast.symbolFollowedBy "{"
        (ParserFast.map2
            (\leftestResult recordAccesses ->
                case recordAccesses of
                    [] ->
                        leftestResult

                    _ :: _ ->
                        { comments = leftestResult.comments
                        , syntax =
                            recordAccesses
                                |> List.foldl
                                    (\((Node fieldRange _) as fieldNode) ((Node leftRange _) as leftNode) ->
                                        Node { start = leftRange.start, end = fieldRange.end }
                                            (Expression.RecordAccess leftNode fieldNode)
                                    )
                                    leftestResult.syntax
                        }
            )
            (ParserFast.map2WithRange
                (\range commentsBefore afterCurly ->
                    { comments =
                        commentsBefore
                            |> Rope.prependTo afterCurly.comments
                    , syntax = Node (rangeMoveStartLeftByOneColumn range) afterCurly.syntax
                    }
                )
                Layout.maybeLayout
                recordContentsCurlyEnd
            )
            multiRecordAccess
        )


recordContentsCurlyEnd : Parser (WithComments Expression)
recordContentsCurlyEnd =
    ParserFast.oneOf2
        (ParserFast.map5
            (\nameNode commentsAfterFunctionName afterNameBeforeFields tailFields commentsBeforeClosingCurly ->
                { comments =
                    commentsAfterFunctionName
                        |> Rope.prependTo afterNameBeforeFields.comments
                        |> Rope.prependTo tailFields.comments
                        |> Rope.prependTo commentsBeforeClosingCurly
                , syntax =
                    case afterNameBeforeFields.syntax of
                        RecordUpdateFirstSetter firstField ->
                            RecordUpdateExpression nameNode (firstField :: tailFields.syntax)

                        FieldsFirstValue firstFieldValue ->
                            RecordExpr (Node.combine Tuple.pair nameNode firstFieldValue :: tailFields.syntax)
                }
            )
            Tokens.functionNameNode
            Layout.maybeLayout
            (ParserFast.oneOf2
                (ParserFast.symbolFollowedBy "|"
                    (ParserFast.map2
                        (\commentsBefore setterResult ->
                            { comments = commentsBefore |> Rope.prependTo setterResult.comments
                            , syntax = RecordUpdateFirstSetter setterResult.syntax
                            }
                        )
                        Layout.maybeLayout
                        recordSetterNodeWithLayout
                    )
                )
                (ParserFast.symbolFollowedBy "="
                    (ParserFast.map3
                        (\commentsBefore expressionResult commentsAfter ->
                            { comments =
                                commentsBefore
                                    |> Rope.prependTo expressionResult.comments
                                    |> Rope.prependTo commentsAfter
                            , syntax = FieldsFirstValue expressionResult.syntax
                            }
                        )
                        Layout.maybeLayout
                        expression
                        Layout.maybeLayout
                    )
                )
            )
            recordFields
            (Layout.maybeLayout |> ParserFast.followedBySymbol "}")
        )
        (ParserFast.symbol "}" { comments = Rope.empty, syntax = RecordExpr [] })


type RecordFieldsOrUpdateAfterName
    = RecordUpdateFirstSetter (Node RecordSetter)
    | FieldsFirstValue (Node Expression)


recordFields : Parser (WithComments (List (Node RecordSetter)))
recordFields =
    ParserWithComments.many
        (ParserFast.symbolFollowedBy ","
            (ParserFast.map2
                (\commentsBefore setterResult ->
                    { comments = commentsBefore |> Rope.prependTo setterResult.comments
                    , syntax = setterResult.syntax
                    }
                )
                Layout.maybeLayout
                recordSetterNodeWithLayout
            )
        )


recordSetterNodeWithLayout : Parser (WithComments (Node RecordSetter))
recordSetterNodeWithLayout =
    ParserFast.map5WithRange
        (\range name commentsAfterFunctionName ( isInsertion, commentsAfterSeparator ) expressionResult commentsAfterExpression ->
            { comments =
                commentsAfterFunctionName
                    |> Rope.prependTo commentsAfterSeparator
                    |> Rope.prependTo expressionResult.comments
                    |> Rope.prependTo commentsAfterExpression
            , syntax =
                Node range
                    ( name
                    , if isInsertion then
                        Node (Node.range expressionResult.syntax) (InsertionValue expressionResult.syntax)

                      else
                        expressionResult.syntax
                    )
            }
        )
        Tokens.functionNameNode
        Layout.maybeLayout
        (ParserFast.oneOf2
            (ParserFast.symbolFollowedBy "=" (ParserFast.map (\comments -> ( False, comments )) Layout.maybeLayout))
            (ParserFast.symbolFollowedBy "<-" (ParserFast.map (\comments -> ( True, comments )) Layout.maybeLayout))
        )
        expression
        -- This extra whitespace is just included for compatibility with earlier version
        -- TODO for v8: remove
        Layout.maybeLayout


literalExpression : Parser (WithComments (Node Expression))
literalExpression =
    Tokens.singleOrTripleQuotedStringLiteralMapWithRange
        (\range string ->
            { comments = Rope.empty
            , syntax = Node range (Literal string)
            }
        )


charLiteralExpression : Parser (WithComments (Node Expression))
charLiteralExpression =
    Tokens.characterLiteralMapWithRange
        (\range char ->
            { comments = Rope.empty
            , syntax = Node range (CharLiteral char)
            }
        )



-- lambda


lambdaExpression : Parser (WithComments (Node Expression))
lambdaExpression =
    ParserFast.symbolFollowedBy "\\"
        (ParserFast.map6WithStartLocation
            (\start commentsAfterBackslash firstArg commentsAfterFirstArg secondUpArgs commentsAfterArrow expressionResult ->
                let
                    (Node expressionRange _) =
                        expressionResult.syntax
                in
                { comments =
                    commentsAfterBackslash
                        |> Rope.prependTo firstArg.comments
                        |> Rope.prependTo commentsAfterFirstArg
                        |> Rope.prependTo secondUpArgs.comments
                        |> Rope.prependTo commentsAfterArrow
                        |> Rope.prependTo expressionResult.comments
                , syntax =
                    Node
                        { start = { row = start.row, column = start.column - 1 }
                        , end = expressionRange.end
                        }
                        (LambdaExpression
                            { args = firstArg.syntax :: secondUpArgs.syntax
                            , expression = expressionResult.syntax
                            }
                        )
                }
            )
            Layout.maybeLayout
            Patterns.patternNotDirectlyComposing
            Layout.maybeLayout
            (ParserWithComments.until
                (ParserFast.symbol "->" ())
                (ParserFast.map2
                    (\patternResult commentsAfter ->
                        { comments =
                            patternResult.comments
                                |> Rope.prependTo commentsAfter
                        , syntax = patternResult.syntax
                        }
                    )
                    Patterns.patternNotDirectlyComposing
                    Layout.maybeLayout
                )
            )
            Layout.maybeLayout
            expression
        )



-- Case Expression


caseExpression : Parser (WithComments (Node Expression))
caseExpression =
    ParserFast.keywordFollowedBy "case"
        (ParserFast.map5WithStartLocation
            (\start commentsAfterCase casedExpressionResult commentsBeforeOf commentsAfterOf casesResult ->
                let
                    ( firstCase, lastToSecondCase ) =
                        casesResult.syntax
                in
                { comments =
                    commentsAfterCase
                        |> Rope.prependTo casedExpressionResult.comments
                        |> Rope.prependTo commentsBeforeOf
                        |> Rope.prependTo commentsAfterOf
                        |> Rope.prependTo casesResult.comments
                , syntax =
                    Node
                        { start = { row = start.row, column = start.column - 4 }
                        , end =
                            case lastToSecondCase of
                                ( _, Node lastCaseExpressionRange _ ) :: _ ->
                                    lastCaseExpressionRange.end

                                [] ->
                                    let
                                        ( _, Node firstCaseExpressionRange _ ) =
                                            firstCase
                                    in
                                    firstCaseExpressionRange.end
                        }
                        (CaseExpression
                            { expression = casedExpressionResult.syntax
                            , cases = firstCase :: List.reverse lastToSecondCase
                            }
                        )
                }
            )
            Layout.maybeLayout
            expression
            Layout.maybeLayout
            (ParserFast.keywordFollowedBy "of" Layout.maybeLayout)
            (ParserFast.withIndentSetToColumn caseStatements)
        )


caseStatements : Parser (WithComments ( Case, List Case ))
caseStatements =
    ParserFast.map5
        (\firstCasePatternResult commentsAfterFirstCasePattern commentsAfterFirstCaseArrowRight firstCaseExpressionResult lastToSecondCase ->
            { comments =
                firstCasePatternResult.comments
                    |> Rope.prependTo commentsAfterFirstCasePattern
                    |> Rope.prependTo commentsAfterFirstCaseArrowRight
                    |> Rope.prependTo firstCaseExpressionResult.comments
                    |> Rope.prependTo lastToSecondCase.comments
            , syntax =
                ( ( firstCasePatternResult.syntax, firstCaseExpressionResult.syntax )
                , lastToSecondCase.syntax
                )
            }
        )
        Patterns.pattern
        Layout.maybeLayout
        (ParserFast.symbolFollowedBy "->" Layout.maybeLayout)
        expression
        (ParserWithComments.manyWithoutReverse caseStatement)


caseStatement : Parser (WithComments Case)
caseStatement =
    Layout.onTopIndentationFollowedBy
        (ParserFast.map4
            (\pattern commentsBeforeArrowRight commentsAfterArrowRight expr ->
                { comments =
                    pattern.comments
                        |> Rope.prependTo commentsBeforeArrowRight
                        |> Rope.prependTo commentsAfterArrowRight
                        |> Rope.prependTo expr.comments
                , syntax = ( pattern.syntax, expr.syntax )
                }
            )
            Patterns.pattern
            Layout.maybeLayout
            (ParserFast.symbolFollowedBy "->" Layout.maybeLayout)
            expression
        )



-- Let Expression


letExpression : Parser (WithComments (Node Expression))
letExpression =
    ParserFast.keywordFollowedBy "let"
        (ParserFast.map3WithStartLocation
            (\start declarations commentsAfterIn expressionResult ->
                let
                    (Node expressionRange _) =
                        expressionResult.syntax
                in
                { comments =
                    declarations.comments
                        |> Rope.prependTo commentsAfterIn
                        |> Rope.prependTo expressionResult.comments
                , syntax =
                    Node
                        { start = { row = start.row, column = start.column - 3 }
                        , end = expressionRange.end
                        }
                        (LetExpression
                            { declarations = declarations.declarations
                            , expression = expressionResult.syntax
                            }
                        )
                }
            )
            (ParserFast.withIndentSetToColumnMinus 3
                (ParserFast.map2
                    (\commentsAfterLet declarations ->
                        { comments =
                            commentsAfterLet
                                |> Rope.prependTo declarations.comments
                        , declarations = declarations.syntax
                        }
                    )
                    Layout.maybeLayout
                    (ParserFast.withIndentSetToColumn letDeclarationsIn)
                )
            )
            -- checks that the `in` token used as the end parser in letDeclarationsIn is indented correctly
            (Layout.positivelyIndentedPlusFollowedBy 2
                Layout.maybeLayout
            )
            expression
        )


letDeclarationsIn : Parser (WithComments (List (Node LetDeclaration)))
letDeclarationsIn =
    Layout.onTopIndentationFollowedBy
        (ParserFast.map3
            (\headLetResult commentsAfter tailLetResult ->
                { comments =
                    headLetResult.comments
                        |> Rope.prependTo commentsAfter
                        |> Rope.prependTo tailLetResult.comments
                , syntax = headLetResult.syntax :: tailLetResult.syntax
                }
            )
            (ParserFast.oneOf2
                letFunction
                letDestructuringDeclaration
            )
            Layout.optimisticLayout
            (ParserWithComments.until Tokens.inToken blockElement)
        )


blockElement : Parser (WithComments (Node LetDeclaration))
blockElement =
    Layout.onTopIndentationFollowedBy
        (ParserFast.map2
            (\letDeclarationResult commentsAfter ->
                { comments = letDeclarationResult.comments |> Rope.prependTo commentsAfter
                , syntax = letDeclarationResult.syntax
                }
            )
            (ParserFast.oneOf2
                letFunction
                letDestructuringDeclaration
            )
            Layout.optimisticLayout
        )


letDestructuringDeclaration : Parser (WithComments (Node LetDeclaration))
letDestructuringDeclaration =
    ParserFast.map4
        (\pattern commentsAfterPattern commentsAfterEquals expressionResult ->
            let
                (Node { start } _) =
                    pattern.syntax

                (Node { end } _) =
                    expressionResult.syntax
            in
            { comments =
                pattern.comments
                    |> Rope.prependTo commentsAfterPattern
                    |> Rope.prependTo commentsAfterEquals
                    |> Rope.prependTo expressionResult.comments
            , syntax =
                Node { start = start, end = end }
                    (LetDestructuring pattern.syntax expressionResult.syntax)
            }
        )
        Patterns.patternNotDirectlyComposing
        Layout.maybeLayout
        (ParserFast.symbolFollowedBy "=" Layout.maybeLayout)
        expression


letFunction : Parser (WithComments (Node LetDeclaration))
letFunction =
    ParserFast.map6WithStartLocation
        (\startNameStart startNameNode commentsAfterStartName maybeSignature arguments commentsAfterEqual expressionResult ->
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
                        |> Rope.prependTo expressionResult.comments
            in
            case maybeSignature of
                Nothing ->
                    let
                        (Node expressionRange _) =
                            expressionResult.syntax
                    in
                    { comments = allComments
                    , syntax =
                        Node { start = startNameStart, end = expressionRange.end }
                            (LetFunction
                                { documentation = Nothing
                                , isGiven = False
                                , signature = Nothing
                                , declaration =
                                    Node { start = startNameStart, end = expressionRange.end }
                                        { name = startNameNode
                                        , arguments = arguments.syntax
                                        , expression = expressionResult.syntax
                                        }
                                }
                            )
                    }

                Just signature ->
                    let
                        (Node implementationNameRange _) =
                            signature.implementationName

                        (Node expressionRange _) =
                            expressionResult.syntax
                    in
                    { comments = allComments
                    , syntax =
                        Node { start = startNameStart, end = expressionRange.end }
                            (LetFunction
                                { documentation = Nothing
                                , isGiven = False
                                , signature = Just (Node.combine (\nameNode typeAnnotationNode -> { name = nameNode, typeAnnotation = typeAnnotationNode, bound = [] }) startNameNode signature.typeAnnotation)
                                , declaration =
                                    Node { start = implementationNameRange.start, end = expressionRange.end }
                                        { name = signature.implementationName
                                        , arguments = arguments.syntax
                                        , expression = expressionResult.syntax
                                        }
                                }
                            )
                    }
        )
        Tokens.functionNameNode
        Layout.maybeLayout
        (ParserFast.map4OrSucceed
            (\commentsBeforeTypeAnnotation typeAnnotationResult implementationName afterImplementationName ->
                Just
                    { comments =
                        commentsBeforeTypeAnnotation
                            |> Rope.prependTo typeAnnotationResult.comments
                            |> Rope.prependTo implementationName.comments
                            |> Rope.prependTo afterImplementationName
                    , implementationName = implementationName.syntax
                    , typeAnnotation = typeAnnotationResult.syntax
                    }
            )
            (ParserFast.symbolFollowedBy ":" Layout.maybeLayout)
            TypeAnnotation.typeAnnotation
            (Layout.layoutStrictFollowedBy
                Tokens.functionNameNode
            )
            Layout.maybeLayout
            Nothing
        )
        parameterPatternsEqual
        Layout.maybeLayout
        expression
        |> ParserFast.validate
            (\result ->
                let
                    (Node _ letDeclaration) =
                        result.syntax
                in
                case letDeclaration of
                    LetDestructuring _ _ ->
                        True

                    LetFunction letFunctionDeclaration ->
                        case letFunctionDeclaration.signature of
                            Nothing ->
                                True

                            Just (Node _ signature) ->
                                -- Subset-compatibility: let-bindings are
                                -- lowered sequentially (not Elm's order-
                                -- independent mutual visibility), so the
                                -- `implementation` binding is hoisted before
                                -- its use in `implementationName`.  A pure
                                -- reorder — Elm let is order-independent.
                                let
                                    (Node _ implementation) =
                                        letFunctionDeclaration.declaration

                                    (Node _ implementationName) =
                                        implementation.name

                                    (Node _ signatureName) =
                                        signature.name
                                in
                                implementationName == signatureName ++ ""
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



-- Binding operators: `let*` and `let+ … and+`


{-| OCaml's binding-operator model, as a PURE PRE-TYPECHECK DESUGAR built HERE,
at parse time — no new `Expression` constructor, no AST pass, and therefore no
line in `Type/Infer.elm` or `Mid/FromAst.elm`:

    let* p = e in body               ==>  andThen (\p -> body) e
    let+ p1 = e1 and+ p2 = e2 in body ==>  map2 (\p1 p2 -> body) e1 e2

`andThen` / `map2` are ORDINARY unqualified references, so they resolve in scope
by the rules every other name uses (`import Maybe exposing (andThen)`); a module
that exposes one of them from two different modules gets the existing loud
ambiguity error (`Lower.Resolve.checkAmbiguousImports`) instead of a silent pick
— the desugar forces qualification, which is the point.

Chains are spelled by NESTING (`let* a = e1 in let* b = e2 in body`), which is
exactly `andThen (\a -> andThen (\b -> body) e2) e1`. `let+` takes exactly two
bindings: a general n-ary `and+` chain cannot be right-nested with `map2` alone
(the later binders' body must sit INSIDE the earlier binder's lambda, so
`map2 (\a acc -> acc) e …` — the obvious right-nesting — leaves the inner
expression outside that scope and its names unbound), so 0, 1 or 3+ bindings are
refused with a NAMED message rather than mis-desugared.

`and+` is a RESERVED TOKEN, not an application argument (see `subExpression`).
-}
type alias BindingOperatorBinding =
    { pattern : Node Pattern
    , expression : Node Expression
    }


letStarExpression : Parser (WithComments (Node Expression))
letStarExpression =
    bindingOperatorExpression "let*"
        (ParserFast.map (\binding -> { comments = binding.comments, syntax = [ binding.syntax ] })
            bindingOperatorBinding
        )


letPlusExpression : Parser (WithComments (Node Expression))
letPlusExpression =
    bindingOperatorExpression "let+"
        (ParserFast.map2
            (\first rest ->
                { comments = first.comments |> Rope.prependTo rest.comments
                , syntax = first.syntax :: rest.syntax
                }
            )
            bindingOperatorBinding
            (ParserWithComments.many
                (ParserFast.symbolFollowedBy "and+" bindingOperatorBinding)
            )
            |> ParserFast.validate
                (\bindings -> List.length bindings.syntax == 2)
                "`let+` takes exactly two bindings (`let+ a = e1 and+ b = e2 in body`, which is `map2`); nest `let*` for a longer chain"
        )


{-| The shared shape: `<keyword> <binding>+ in <body>`. -}
bindingOperatorExpression :
    String
    -> Parser (WithComments (List BindingOperatorBinding))
    -> Parser (WithComments (Node Expression))
bindingOperatorExpression keyword bindingsParser =
    ParserFast.keywordFollowedBy keyword
        (ParserFast.map3WithStartLocation
            (\start bindings commentsAfterIn body ->
                desugarBindingOperators
                    { start = start
                    , keywordLength = ByteString.length keyword
                    , bindings = bindings.syntax
                    , body = body.syntax
                    }
                    (bindings.comments
                        |> Rope.prependTo commentsAfterIn
                        |> Rope.prependTo body.comments
                    )
            )
            (ParserFast.withIndentSetToColumnMinus (ByteString.length keyword)
                bindingsParser
            )
            bindingOperatorIn
            expression
        )


{-| `in`, plus the layout after it. The indentation rule is `letExpression`'s
own (the column right after `in` must be more than `indent + 2`), so a `let*`
body may sit on the next line exactly where a `let` body may.
-}
bindingOperatorIn : Parser Comments
bindingOperatorIn =
    ParserFast.map2
        (\commentsBefore commentsAfter ->
            commentsBefore |> Rope.prependTo commentsAfter
        )
        Layout.maybeLayout
        (ParserFast.keywordFollowedBy "in"
            (Layout.positivelyIndentedPlusFollowedBy 2 Layout.maybeLayout)
        )


{-| One `p = e` of the chain.
-}
bindingOperatorBinding : Parser (WithComments BindingOperatorBinding)
bindingOperatorBinding =
    ParserFast.map4
        (\commentsBefore pattern commentsAfterEqual expressionResult ->
            { comments =
                commentsBefore
                    |> Rope.prependTo pattern.comments
                    |> Rope.prependTo commentsAfterEqual
                    |> Rope.prependTo expressionResult.comments
            , syntax =
                { pattern = pattern.syntax
                , expression = expressionResult.syntax
                }
            }
        )
        Layout.maybeLayout
        bindingOperatorPattern
        (ParserFast.symbolFollowedBy "=" Layout.maybeLayout)
        expression


{-| The binder, plus the layout between it and `=` (so `=` may be preceded by a
comment).  v1 binds ONE variable: a destructuring binder is refused with a named
message instead of the generic one the name parser would give.
-}
bindingOperatorPattern : Parser (WithComments (Node Pattern))
bindingOperatorPattern =
    ParserFast.map2
        (\patternResult commentsAfterPattern ->
            { comments = patternResult.comments |> Rope.prependTo commentsAfterPattern
            , syntax = patternResult.syntax
            }
        )
        (Patterns.patternNotDirectlyComposing
            -- NOT `(.syntax >> isVariablePattern)`: `>>` is outside the
            -- subset this compiler accepts of ITSELF (the selfhost emit fails
            -- on it), so the composition is spelled out.
            |> ParserFast.validate (\result -> isVariablePattern result.syntax)
                "a binding operator binds a single variable (v1)"
        )
        Layout.maybeLayout


isVariablePattern : Node Pattern -> Bool
isVariablePattern (Node _ pattern) =
    case pattern of
        VarPattern _ ->
            True

        _ ->
            False


{-| Build the `andThen` / `map2` application the source means. The synthesized
nodes carry ranges that point at the SOURCE construct — the keyword for the name
reference, the binder-to-body span for the lambda, the whole construct for the
application — so a diagnostic about the invented name lands on the `let*`.
-}
desugarBindingOperators :
    { start : Location
    , keywordLength : Int
    , bindings : List BindingOperatorBinding
    , body : Node Expression
    }
    -> Comments
    -> WithComments (Node Expression)
desugarBindingOperators info comments =
    let
        (Node bodyRange _) =
            info.body

        -- `map3WithStartLocation` reports the location AFTER the keyword
        -- (`letExpression` subtracts its own 3 the same way), so the construct
        -- starts `keywordLength` columns to the left.
        constructStart : Location
        constructStart =
            { row = info.start.row, column = info.start.column - info.keywordLength }

        constructRange : Range
        constructRange =
            { start = constructStart, end = bodyRange.end }

        keywordRange : Range
        keywordRange =
            { start = constructStart, end = info.start }

        nameRef : String -> Node Expression
        nameRef name =
            Node keywordRange (FunctionOrValue [] name)

        lambdaFrom : List (Node Pattern) -> Node Expression
        lambdaFrom args =
            Node
                { start =
                    case args of
                        (Node firstRange _) :: _ ->
                            firstRange.start

                        [] ->
                            constructStart
                , end = bodyRange.end
                }
                (LambdaExpression { args = args, expression = info.body })
    in
    { comments = comments
    , syntax =
        case info.bindings of
            [ binding ] ->
                Node constructRange
                    (Application
                        [ nameRef "andThen"
                        , lambdaFrom [ binding.pattern ]
                        , binding.expression
                        ]
                    )

            [ first, second ] ->
                Node constructRange
                    (Application
                        [ nameRef "map2"
                        , lambdaFrom [ first.pattern, second.pattern ]
                        , first.expression
                        , second.expression
                        ]
                    )

            -- Unreachable: `letPlusExpression` refuses any other count with a
            -- named error, and `let*` parses exactly one binding.
            _ ->
                info.body
    }



-- Staging: the quote `.< e >.` and the splice `.~e.`


{-| The v1 staging surface (TODOS H1a), as a PURE PRE-TYPECHECK DESUGAR built
here at parse time — the same seam as the binding operators above, so no new
`Expression` constructor and no line in `Type/Infer.elm` or `Mid/FromAst.elm`:

    .< a .~x. b >.   ==>   Staging.quote [ Staging.text "a ", Staging.splice x, Staging.text " b" ]

THE QUOTED REGION IS RAW SOURCE, not a parsed expression: everything between
`.<` and `>.` is the text the author wrote, byte for byte (newlines and
indentation included), and `.~e.` is the ONLY structure the scan recognises.
That is what makes the emitted text re-parseable source — a generator can lay
its template out at COLUMN 1 and the text carries that layout through — and it
is why no AST printer or reifier is needed here (those are H3/H6).

THE SPLICE'S BODY IS AN ORDINARY EXPRESSION (the full `expression` parser), so
its names resolve in the ENCLOSING scope like any other expression's; the
closing `.` is left to this parser by `recordAccessStep`'s uncommitted refusal
(see its doc).  Consequences worth knowing, all of them v1 limits rather than
accidents:

  * the closing `.` must not be followed by a lower-case letter — `.~x. y`
    reads as the record access `x.y`, so write `.~x >.` or `.~(x).`;
  * `>.` inside the quoted text ENDS the quote (there is no escape), and a
    `.~` inside it always starts a splice, even where the author meant the
    two characters literally;
  * quotes do not nest (the scan does not know `.<`).

`Staging.quote` / `text` / `splice` are ORDINARY qualified references, so a
module that uses this syntax says `import Staging` and gets the normal
resolution errors when it does not — there is no ambient magic.  (The lib is
`osier-compiler/core-libs/Staging.elm`; it is NOT in the fixed corpus list
yet, so it is compiled as an explicit source, exactly like any other module.)
-}
type QuotePiece
    = TextPiece Range String
    | SplicePiece Range (Node Expression)


quoteExpression : Parser (WithComments (Node Expression))
quoteExpression =
    ParserFast.mapWithRange
        (\range pieces ->
            { comments = Rope.empty
            , syntax = Node range (desugarQuote False range pieces)
            }
        )
        (ParserFast.symbolFollowedBy ".<" quotePieces)


quotePieces : ParserFast.Parser (List QuotePiece)
quotePieces =
    ParserFast.map2 (\pieces _ -> pieces)
        (ParserFast.loopWhileSucceeds quotePiece [] (::) List.reverse)
        quoteEnd


{-| `>.`, named: an unterminated template is the one mistake a raw-text scan
cannot report as a far-away dead end, because EOF is a legal end of text.
-}
quoteEnd : ParserFast.Parser ()
quoteEnd =
    ParserFast.offsetSourceAndThen
        (\offset source ->
            if ByteString.slice offset (offset + 2) source == ">." then
                ParserFast.symbol ">." ()

            else
                ParserFast.problem "unterminated quote: the template must be closed with `>.`"
        )


{-| One piece of the template: the closing `>.`, a splice, or text up to the
next `.`/`>` (a character that starts neither is literal text, one at a time —
the pieces are concatenated, so splitting changes nothing).  `>` must stop the
run too: the end marker is TWO characters and a greedy text run would eat the
`>` before `>.` could be recognised.
-}
quotePiece : ParserFast.Parser QuotePiece
quotePiece =
    ParserFast.offsetSourceAndThen
        (\offset source ->
            if ByteString.slice offset (offset + 2) source == ">." then
                -- Uncommitted ON PURPOSE: the loop stops, `quoteEnd` consumes it.
                ParserFast.problem "the quote ends here"

            else if ByteString.slice offset (offset + 2) source == ".~" then
                splicePiece

            else
                textPiece
        )


textPiece : ParserFast.Parser QuotePiece
textPiece =
    ParserFast.oneOf3
        (ParserFast.mapWithRange TextPiece
            (ParserFast.atLeastOneWhile (\c -> c /= '.' && c /= '>'))
        )
        (ParserFast.mapWithRange
            (\range _ -> TextPiece range ".")
            (ParserFast.symbol "." ())
        )
        (ParserFast.mapWithRange
            (\range _ -> TextPiece range ">")
            (ParserFast.symbol ">" ())
        )


splicePiece : ParserFast.Parser QuotePiece
splicePiece =
    ParserFast.mapWithRange
        (\range expressionResult -> SplicePiece range expressionResult.syntax)
        spliceInner


{-| The `.~e.` body, shared by a RAW quote's splice piece and a TYPED quote's
hole (`SpliceHole`), so the two spellings of a hole cannot drift. The closing
`.` is left to this parser by `recordAccessStep`'s uncommitted refusal (see its
doc), exactly as in v1.
-}
spliceInner : ParserFast.Parser (WithComments (Node Expression))
spliceInner =
    ParserFast.symbolFollowedBy ".~"
        (ParserFast.map3 (\_ expressionResult _ -> expressionResult)
            Layout.maybeLayout
            expression
            (ParserFast.map2 (\_ _ -> ())
                Layout.maybeLayout
                (ParserFast.symbol "." ())
            )
        )


{-| Build the `Staging.quote` application the source means.  Every synthesized
node carries a range pointing at the SOURCE construct — the whole quote for
both `quote` and the list, the chunk's own span for `text`, the `.~e.` span for
`splice` — so "unknown name `Staging.quote`" lands on the `.<` the user wrote.

`typed` is the TYPED route's half.  A typed quote's splice value has the
BUILTIN `Code ctx τ` type, whose run-time representation is the text itself
(the builtin `render`'s trusted body is the identity), while the raw lib's
`quote` joins raw `Code` payloads — a NOMINAL type since U1.  So a typed splice
piece lifts its expression through `Staging.text` (the raw lib's one
String -> Code door) and the raw route's pieces are emitted unchanged.  The
desugared node is not type-checked (the checker types the `TypedQuote`, the
lowerer lowers this), so the lift costs the checker nothing; without it the
raw `quote` would pattern-match a String and die.
-}
desugarQuote : Bool -> Range -> List QuotePiece -> Expression
desugarQuote typed constructRange pieces =
    Application
        [ Node constructRange (FunctionOrValue [ "Staging" ] "quote")
        , Node constructRange (ListExpr (List.map (pieceExpression typed) pieces))
        ]


pieceExpression : Bool -> QuotePiece -> Node Expression
pieceExpression typed piece =
    case piece of
        TextPiece range text ->
            Node range
                (Application
                    [ Node range (FunctionOrValue [ "Staging" ] "text")
                    , Node range (Literal text)
                    ]
                )

        SplicePiece range expressionNode ->
            Node range
                (Application
                    [ Node range (FunctionOrValue [ "Staging" ] "splice")
                    , if typed then
                        Node range
                            (Application
                                [ Node range (FunctionOrValue [ "Staging" ] "text")
                                , expressionNode
                                ]
                            )

                      else
                        expressionNode
                    ]
                )



-- H2: the TYPED quote `.[ e ].` — the calculus's `⟦e⟧`


{-| The v2 staging surface (TODOS H2), and the ONE place it differs from H1a's
raw quote: the BODY IS A PARSED EXPRESSION, not a raw source slice.

    .[ a .~x. b ].   ==>   TypedQuote { body = a <hole x> b, desugared = Staging.render (Staging.quote [ … ]) }

Why a new form at all: the checker can only apply the staging DISCIPLINE (§9.3's
ambient store, §9.6's code-literal rule, `CodeResult`'s tiers) to a body it can
TYPE, and a raw slice is not an expression. So `.[` parses `expression` — which
is why `.~e.` in expression position is a `SpliceHole` NODE (see
`subExpression`), and why the typed form needs no text scanner of its own.

THE EMIT IS THE RAW ROUTE'S, BY CONSTRUCTION. `desugared` is built HERE, at
parse time, by H1a's own `desugarQuote` from the SAME `QuotePiece` list the raw
route builds: the splice pieces are the body's holes (in source order) and the
text pieces are the SOURCE SLICES between them, so `Staging.quote [ … ]` is the
node a raw quote of the same bytes would have produced. The lowering
(`Mid/FromAst.elm`) therefore lowers `desugared` and nothing else, and the
interpreter and the `--stage` hook see nothing new.

WHY THE RAW `Staging.render` WRAP. The raw level's `Code` is a NOMINAL type with
a private constructor (core-libs/Staging.elm), while the TYPED level's runtime
value must stay a `String`: the builtin typed `render : Code {} a -> String` has
the trusted identity body `render code = code` (src/Prelude.elm), and user code
does `render q ++ "!"`. So the wrap is added to the DESUGARED node — not in
`FromAst`, not in the expander — and every consumer of `desugared` (FromAst, Lift,
TaintCheck, Expand) sees the same node. `Staging.render` here is the RAW lib's
observer, a different name resolution from the builtin `render` at the typed
surface (this module spells it qualified).

WHY THE PIECES ARE SLICED FROM THE SOURCE (not re-printed from the AST): there
is no Osier printer in this tree (H3), and the emitted text must be
RE-PARSEABLE source, so the bytes between the holes are carried through
verbatim — including comments, layout and the parentheses the author wrote.
Consequence worth knowing: the leading/trailing layout INSIDE the delimiters is
not part of the body node's range, so `.[  1 ].` emits `1`, where a raw quote of
the same text would emit `  1 `.

v1 LIMITS, inherited from the splice syntax and stated rather than hidden: a
hole's closing `.` must not be followed by a lower-case letter (`.~x. y` reads
as the record access `x.y`, exactly as in a raw quote); a `.~` INSIDE a string
literal in the body is a hole to the expression parser only if it parses as
one — the body is one expression, so this is a parse error rather than a
silently different emit; typed quotes do not nest into each other's pieces.

THE LABEL BINDER (L1d U1) — `.[ .\( lbl ) -> e ].` — is this form's PREFIX: the
quote BINDS the label its body's references name. `.\` cannot begin any
expression of its own today (a `.` there starts no record field — MEASURED, so
the two-character choice in `typedQuoteHead` is committed and no parse that does
not spell `.\` can change), and a `.\` anywhere else stays the dead end it is.
The binder's LABEL TERM is SITE CODE: it is parsed as an expression and carried
on the node (`TypedQuoteNode.binder`), so the checker types it and the walks
rewrite it; a term that is not a label term is refused by the CHECKER, by name
(L1d U2), because a pattern would have no expression image to hand it.
-}
typedQuoteExpression : Parser (WithComments (Node Expression))
typedQuoteExpression =
    ParserFast.offsetSourceAndThen
        (\_ source ->
            ParserFast.map3WithRange
                (\range _ headResult _ ->
                    { comments = headResult.comments
                    , syntax =
                        Node range
                            (TypedQuote
                                { binder = headResult.syntax.binder
                                , body = headResult.syntax.body
                                , desugared =
                                    Node range
                                        (Application
                                            [ Node range (FunctionOrValue [ "Staging" ] "render")
                                            , Node range
                                                (desugarQuote True range
                                                    (typedQuotePieces source range headResult.syntax)
                                                )
                                            ]
                                        )
                                }
                            )
                    }
                )
                (ParserFast.symbol ".[" ())
                (ParserFast.map2 (\_ headResult -> headResult)
                    Layout.maybeLayout
                    typedQuoteHead
                )
                typedQuoteEnd
        )


{-| The typed quote's PREFIX and its body: an optional LABEL BINDER, then the
body expression. Both are `WithComments` values, so the comments between them
are carried in source order.
-}
typedQuoteHead : Parser (WithComments TypedQuoteHead)
typedQuoteHead =
    ParserFast.offsetSourceAndThen
        (\offset source ->
            if ByteString.slice offset (offset + 2) source == ".\\" then
                ParserFast.map2
                    (\binderResult bodyResult ->
                        { comments = Rope.prependTo bodyResult.comments binderResult.comments
                        , syntax =
                            { binder = Just binderResult.syntax
                            , body = bodyResult.syntax
                            }
                        }
                    )
                    labelBinder
                    (ParserFast.map2 (\_ bodyResult -> bodyResult)
                        Layout.maybeLayout
                        expression
                    )

            else
                ParserFast.map
                    (\bodyResult ->
                        { comments = bodyResult.comments
                        , syntax = { binder = Nothing, body = bodyResult.syntax }
                        }
                    )
                    expression
        )


{-| The typed quote's prefix and body (see `typedQuoteExpression`).
-}
type alias TypedQuoteHead =
    { binder : Maybe (Node Expression)
    , body : Node Expression
    }


{-| The LABEL BINDER prefix `.\` `(` label-term `)` `->` (L1d U1).

The label TERM is parsed by the ordinary expression parser — it is site code,
not a template piece — and the surrounding layout (and any comment) is consumed
here so `.[ .\( Label "x" ) -> …` and `.[ .\(lbl) -> …` are the same prefix.
-}
labelBinder : Parser (WithComments (Node Expression))
labelBinder =
    ParserFast.symbolFollowedBy ".\\"
        (ParserFast.map5
            (\_ _ termResult _ _ ->
                { comments = termResult.comments
                , syntax = termResult.syntax
                }
            )
            Layout.maybeLayout
            (ParserFast.symbol "(" ())
            (ParserFast.map2 (\_ termResult -> termResult)
                Layout.maybeLayout
                expression
            )
            (ParserFast.map2 (\_ _ -> ())
                Layout.maybeLayout
                (ParserFast.symbol ")" ())
            )
            (ParserFast.map2 (\_ _ -> ())
                Layout.maybeLayout
                (ParserFast.symbol "->" ())
            )
        )


{-| `].`, named for the same reason `quoteEnd` is: an unterminated template is
otherwise reported at a far-away dead end.
-}
typedQuoteEnd : ParserFast.Parser ()
typedQuoteEnd =
    ParserFast.offsetSourceAndThen
        (\offset source ->
            if ByteString.slice offset (offset + 2) source == "]." then
                ParserFast.symbol "]." ()

            else
                ParserFast.problem "unterminated typed quote: the template must be closed with `].`"
        )


{-| A `.~e.` in EXPRESSION position: the hole of a typed quote's body. Its range
spans the whole `.~e.`, so the piece slicing below (and the `Staging.splice`
node the desugar builds) covers exactly the bytes the delimiters occupy.
-}
spliceHoleExpression : Parser (WithComments (Node Expression))
spliceHoleExpression =
    ParserFast.mapWithRange
        (\range expressionResult ->
            { comments = expressionResult.comments
            , syntax = Node range (SpliceHole expressionResult.syntax)
            }
        )
        spliceInner


{-| THE SYNTHESIS HOLE (holesynth U1): the BARE `_` in expression position
parses to `HoleExpr`, a node that carries nothing — its term is the CHECKER's to
synthesise from context (holesynth U2), and until that search exists the checker
refuses the node BY NAME (`a hole is not synthesized yet (holesynth U2)`).

Two spellings must stay distinct, and both are already in the tree: `SpliceHole`
is a `.~e.` — a hole in a TYPED QUOTE's template, which CARRIES the expression
the splice names — and the PATTERN `_` (`AllPattern`, `Patterns.elm`) is only
ever parsed by the pattern parser, not here. This arm adds no meaning to `_`
anywhere else.

Only the bare underscore is admitted: `subExpression` sends a `_` that starts a
longer token (`_x`, `_1`) to the reference parser, which refuses it exactly as
it did before this arm existed (a name cannot begin with `_`). The corpus is the
detector for that (`tools/osier-corpus-ssa.sh`): every pre-existing program
spelling `_` in expression position was a PARSE ERROR, so no live parse may move.
-}
holeExpression : Parser (WithComments (Node Expression))
holeExpression =
    ParserFast.mapWithRange
        (\range _ ->
            { comments = Rope.empty
            , syntax = Node range HoleExpr
            }
        )
        (ParserFast.symbol "_" ())


{-| Does a `_` at `offset` start a LONGER token (so it is not a bare hole)? The
continuation set is exactly `Tokens.functionName`'s own
(`unicodeIsAlphaNumOrUnderscoreFast`), so the split between `_` and `_x` cannot
drift from what a name would have consumed.
-}
startsHoleName : Int -> String -> Bool
startsHoleName offset source =
    ByteString.any Char.Extra.unicodeIsAlphaNumOrUnderscoreFast (ByteString.slice (offset + 1) (offset + 2) source)



{-| The typed quote's `QuotePiece` list, in source order: a LABEL BINDER's own
pieces wrapped around the body's holes and the source text between them.

The binder prefix's bytes lie BETWEEN `.[` and the body, so they are BUILT here,
never sliced — the body's slice starts at the body node's own range, which is
what keeps `.[ .\( Label "x" ) -> 1 ].` from emitting Osier-only syntax into the
residual. The closing `)` is the list's last piece.
-}
typedQuotePieces : String -> Range -> TypedQuoteHead -> List QuotePiece
typedQuotePieces source quoteRange head =
    let
        bodyPieces =
            quotePiecesBetween source (Node.range head.body).start (Node.range head.body).end (spliceHoles head.body)
    in
    case head.binder of
        Nothing ->
            bodyPieces

        Just binder ->
            binderPieces binder ++ bodyPieces ++ [ TextPiece quoteRange ")" ]


{-| The binder's pieces: `(\`, the label's NAME, ` -> `. A LITERAL binder's name
is pure TEXT, so real elm never sees a `Label` application in the residual; a
VARIABLE binder's name is a SPLICE of the label VALUE, because a label value IS
its string at run time (A7b), so the piece needs no `labelName` call — and the
synthesized node would be rendered by its SOURCE SLICE anyway (the expander has
no printer), which is the same text.
-}
binderPieces : Node Expression -> List QuotePiece
binderPieces binder =
    let
        range =
            Node.range binder
    in
    [ TextPiece range "(\\"
    , binderNamePiece binder
    , TextPiece range " -> "
    ]


binderNamePiece : Node Expression -> QuotePiece
binderNamePiece binder =
    case labelLiteralOf binder of
        Just ( labelRange, name ) ->
            TextPiece labelRange name

        Nothing ->
            SplicePiece (Node.range binder) binder


{-| `Label "x"` as the binder spells it, with the literal's own range.
-}
labelLiteralOf : Node Expression -> Maybe ( Range, String )
labelLiteralOf (Node _ expr) =
    case expr of
        Application [ headNode, labelNode ] ->
            case ( Node.value headNode, Node.value labelNode ) of
                ( FunctionOrValue [] "Label", Literal name ) ->
                    Just ( Node.range labelNode, name )

                _ ->
                    Nothing

        _ ->
            Nothing


quotePiecesBetween : String -> Location -> Location -> List (Node Expression) -> List QuotePiece
quotePiecesBetween source from to holes =
    case holes of
        [] ->
            quoteTextPiece source from to

        hole :: rest ->
            let
                holeRange =
                    Node.range hole
            in
            quoteTextPiece source from holeRange.start
                ++ (SplicePiece holeRange (spliceHoleOf hole) :: quotePiecesBetween source holeRange.end to rest)


quoteTextPiece : String -> Location -> Location -> List QuotePiece
quoteTextPiece source from to =
    let
        start =
            offsetOfLocation source from

        end =
            offsetOfLocation source to
    in
    if end <= start then
        []

    else
        [ TextPiece { start = from, end = to } (ByteString.slice start end source) ]


spliceHoleOf : Node Expression -> Node Expression
spliceHoleOf node =
    case Node.value node of
        SpliceHole inner ->
            inner

        _ ->
            node


{-| The body's holes, in SOURCE ORDER. AST order IS source order for every
Osier construct (application head-then-args, operators left-then-right, `let`
declarations before the body, `case` scrutinee before branches), so no sort is
needed. A NESTED typed quote's holes belong to the nested quote, not to this
one, so that arm does not descend — and a hole's own body is not searched
either (a hole is one piece, whatever it contains).
-}
spliceHoles : Node Expression -> List (Node Expression)
spliceHoles ((Node _ expr) as node) =
    case expr of
        SpliceHole _ ->
            [ node ]

        TypedQuote _ ->
            []

        Application nodes ->
            List.concatMap spliceHoles nodes

        OperatorApplication _ _ left right ->
            spliceHoles left ++ spliceHoles right

        Negation inner ->
            spliceHoles inner

        ParenthesizedExpression inner ->
            spliceHoles inner

        IfBlock cond thenBranch elseBranch ->
            spliceHoles cond ++ spliceHoles thenBranch ++ spliceHoles elseBranch

        LambdaExpression lam ->
            spliceHoles lam.expression

        LetExpression block ->
            List.concatMap spliceHolesLet block.declarations ++ spliceHoles block.expression

        CaseExpression block ->
            spliceHoles block.expression
                ++ List.concatMap (\( _, branch ) -> spliceHoles branch) block.cases

        RecordExpr setters ->
            List.concatMap (\(Node _ ( _, value )) -> spliceHoles value) setters

        RecordUpdateExpression _ setters ->
            List.concatMap (\(Node _ ( _, value )) -> spliceHoles value) setters

        RecordAccess inner _ ->
            spliceHoles inner

        ListExpr items ->
            List.concatMap spliceHoles items

        TupledExpression items ->
            List.concatMap spliceHoles items

        InsertionValue inner ->
            spliceHoles inner

        -- A synthesis hole carries no expression, so it holds no splice holes
        -- (holesynth U1; the arm exists because this match is exhaustive).
        HoleExpr ->
            []

        UnitExpr ->
            []

        FunctionOrValue _ _ ->
            []

        PrefixOperator _ ->
            []

        Operator _ ->
            []

        Integer _ ->
            []

        Hex _ ->
            []

        Floatable _ ->
            []

        Literal _ ->
            []

        CharLiteral _ ->
            []

        RecordAccessFunction _ ->
            []

        GLSLExpression _ ->
            []


spliceHolesLet : Node LetDeclaration -> List (Node Expression)
spliceHolesLet (Node _ declaration) =
    case declaration of
        LetFunction fn ->
            spliceHoles (fn.declaration |> Node.value |> .expression)

        LetDestructuring _ value ->
            spliceHoles value


{-| A source position as a utf16 offset — the inverse of ParserFast's row/column
advance (`ParserFast.elm:375-381`): rows are 1-based and counted on `'\n'`,
columns are 1-based utf16 units WITHIN the row (so a `String.length` sum over the
preceding lines plus `column - 1` is exact).
-}
offsetOfLocation : String -> Location -> Int
offsetOfLocation source location =
    -- `String.split "\n"` is NOT in this language's String surface — the
    -- self-host front end refuses it (Mid.RtLang.Ast's `splitLines` note), and
    -- THIS file is a self-host source, so the first spelling of this helper
    -- (String.split + List.take + a length fold) made the whole seed un-emittable
    -- (MEASURED 2026-11-25: `unknown name: String.split` at this line from
    -- tools/qbe/qbe-selfhost.sh).  Walk the text instead: `need` is the number
    -- of row terminators still to pass before the row starts, `n` the utf16
    -- units consumed; the row's offset is the units up to and including the
    -- last of them.  `String.toList` is in the subset (Mid.Interp uses it).
    let
        go : List Char -> Int -> Int -> Int
        go chars need n =
            if need <= 0 then
                n

            else
                case chars of
                    [] ->
                        n

                    '\n' :: rest ->
                        go rest (need - 1) (n + 1)

                    _ :: rest ->
                        go rest need (n + 1)
    in
    go (ByteString.toList source) (location.row - 1) 0
        + (location.column - 1)


numberExpression : Parser (WithComments (Node Expression))
numberExpression =
    ParserFast.floatOrIntegerDecimalOrHexadecimalMapWithRangeExact
        (\range n ->
            { comments = Rope.empty
            , syntax = Node range (Floatable n)
            }
        )
        (\range n ->
            { comments = Rope.empty
            , syntax = Node range (Integer n)
            }
        )
        (\range n ->
            { comments = Rope.empty
            , syntax = Node range (Hex n)
            }
        )


ifBlockExpression : Parser (WithComments (Node Expression))
ifBlockExpression =
    ParserFast.keywordFollowedBy "if"
        (ParserFast.map8WithStartLocation
            (\start commentsAfterIf condition commentsBeforeThen commentsAfterThen ifTrue commentsBeforeElse commentsAfterElse ifFalse ->
                let
                    (Node ifFalseRange _) =
                        ifFalse.syntax
                in
                { comments =
                    commentsAfterIf
                        |> Rope.prependTo condition.comments
                        |> Rope.prependTo commentsBeforeThen
                        |> Rope.prependTo commentsAfterThen
                        |> Rope.prependTo ifTrue.comments
                        |> Rope.prependTo commentsBeforeElse
                        |> Rope.prependTo commentsAfterElse
                        |> Rope.prependTo ifFalse.comments
                , syntax =
                    Node
                        { start = { row = start.row, column = start.column - 2 }
                        , end = ifFalseRange.end
                        }
                        (IfBlock
                            condition.syntax
                            ifTrue.syntax
                            ifFalse.syntax
                        )
                }
            )
            Layout.maybeLayout
            expression
            Layout.maybeLayout
            (ParserFast.keywordFollowedBy "then" Layout.maybeLayout)
            expression
            Layout.maybeLayout
            (ParserFast.keywordFollowedBy "else" Layout.maybeLayout)
            expression
        )


negationOperation : Parser (WithComments (Node Expression))
negationOperation =
    ParserFast.symbolBacktrackableFollowedBy "-"
        (ParserFast.offsetSourceAndThen
            (\offset source ->
                case ByteString.slice (offset - 2) (offset - 1) source of
                    " " ->
                        negationAfterMinus

                    -- not "\n" or "\r" since expressions are always indented
                    "(" ->
                        negationAfterMinus

                    ")" ->
                        negationAfterMinus

                    -- from the end of a multiline comment
                    "}" ->
                        negationAfterMinus

                    "," ->
                        negationAfterMinus

                    -- TODO only for tests
                    "" ->
                        negationAfterMinus

                    _ ->
                        negationWhitespaceProblem
            )
        )


negationWhitespaceProblem : Parser a
negationWhitespaceProblem =
    ParserFast.problem "if a negation sign is not preceded by whitespace, it's considered subtraction"


negationAfterMinus : Parser (WithComments (Node Expression))
negationAfterMinus =
    ParserFast.map
        (\subExpressionResult ->
            let
                (Node subExpressionRange _) =
                    subExpressionResult.syntax
            in
            { comments = subExpressionResult.comments
            , syntax =
                Node
                    { start =
                        { row = subExpressionRange.start.row
                        , column = subExpressionRange.start.column - 1
                        }
                    , end = subExpressionRange.end
                    }
                    (Negation subExpressionResult.syntax)
            }
        )
        (ParserFast.lazy (\() -> subExpression))


qualifiedOrVariantOrRecordConstructorReferenceExpressionFollowedByRecordAccess : Parser (WithComments (Node Expression))
qualifiedOrVariantOrRecordConstructorReferenceExpressionFollowedByRecordAccess =
    ParserFast.map2WithRange
        (\range firstName after ->
            { comments = Rope.empty
            , syntax =
                case after of
                    Nothing ->
                        Node range (FunctionOrValue [] firstName)

                    Just ( qualificationAfter, unqualified, recordAccesses ) ->
                        case recordAccesses of
                            [] ->
                                Node range (FunctionOrValue (firstName :: qualificationAfter) unqualified)

                            (Node firstRecordAccessRange _) :: _ ->
                                let
                                    referenceNode : Node Expression
                                    referenceNode =
                                        Node
                                            { start = range.start
                                            , end =
                                                { row = firstRecordAccessRange.start.row
                                                , column = firstRecordAccessRange.start.column - 1
                                                }
                                            }
                                            (FunctionOrValue (firstName :: qualificationAfter) unqualified)
                                in
                                recordAccesses
                                    |> List.foldl
                                        (\((Node fieldRange _) as fieldNode) ((Node leftRange _) as leftNode) ->
                                            Node { start = leftRange.start, end = fieldRange.end }
                                                (Expression.RecordAccess leftNode fieldNode)
                                        )
                                        referenceNode
            }
        )
        Tokens.typeName
        maybeDotReferenceExpressionTuple


maybeDotReferenceExpressionTuple : ParserFast.Parser (Maybe ( List String, String, List (Node String) ))
maybeDotReferenceExpressionTuple =
    ParserFast.orSucceed
        (ParserFast.symbolFollowedBy "."
            (ParserFast.oneOf2Map
                Just
                (ParserFast.map2
                    (\firstName after ->
                        case after of
                            Nothing ->
                                ( [], firstName, [] )

                            Just ( qualificationAfter, unqualified, recordAccess ) ->
                                ( firstName :: qualificationAfter, unqualified, recordAccess )
                    )
                    Tokens.typeName
                    (ParserFast.lazy (\() -> maybeDotReferenceExpressionTuple))
                )
                Basics.identity
                (ParserFast.map2
                    (\name recordAccesses ->
                        Just ( [], name, recordAccesses )
                    )
                    Tokens.functionName
                    multiRecordAccess
                )
            )
        )
        Nothing


unqualifiedFunctionReferenceExpressionFollowedByRecordAccess : Parser (WithComments (Node Expression))
unqualifiedFunctionReferenceExpressionFollowedByRecordAccess =
    ParserFast.map2
        (\leftestResult recordAccesses ->
            case recordAccesses of
                [] ->
                    leftestResult

                _ :: _ ->
                    { comments = leftestResult.comments
                    , syntax =
                        recordAccesses
                            |> List.foldl
                                (\((Node fieldRange _) as fieldNode) ((Node leftRange _) as leftNode) ->
                                    Node { start = leftRange.start, end = fieldRange.end }
                                        (Expression.RecordAccess leftNode fieldNode)
                                )
                                leftestResult.syntax
                    }
        )
        (Tokens.functionNameMapWithRange
            (\range unqualified ->
                { comments = Rope.empty
                , syntax =
                    Node range (FunctionOrValue [] unqualified)
                }
            )
        )
        multiRecordAccess


recordAccessFunctionExpression : Parser (WithComments (Node Expression))
recordAccessFunctionExpression =
    ParserFast.mapWithRange
        (\range field ->
            { comments = Rope.empty
            , syntax = Node range (RecordAccessFunction ("." ++ field))
            }
        )
        (recordAccessStep Tokens.functionName)


rangeMoveStartLeftByOneColumn : Range -> Range
rangeMoveStartLeftByOneColumn range =
    { start = { row = range.start.row, column = range.start.column - 1 }
    , end = range.end
    }


tupledExpressionIfNecessaryFollowedByRecordAccess : Parser (WithComments (Node Expression))
tupledExpressionIfNecessaryFollowedByRecordAccess =
    ParserFast.symbolFollowedBy "("
        (ParserFast.oneOf3
            (ParserFast.symbolWithEndLocation ")"
                (\end ->
                    { comments = Rope.empty
                    , syntax =
                        Node { start = { row = end.row, column = end.column - 2 }, end = end }
                            UnitExpr
                    }
                )
            )
            allowedPrefixOperatorFollowedByClosingParensOneOf
            tupledExpressionInnerAfterOpeningParens
        )


allowedPrefixOperatorFollowedByClosingParensOneOf : Parser (WithComments (Node Expression))
allowedPrefixOperatorFollowedByClosingParensOneOf =
    ParserFast.whileWithoutLinebreakAnd2PartUtf16ValidateMapWithRangeBacktrackableFollowedBySymbol
        (\operatorRange operator ->
            { comments = Rope.empty
            , syntax =
                Node
                    { start = { row = operatorRange.start.row, column = operatorRange.start.column - 1 }
                    , end = { row = operatorRange.end.row, column = operatorRange.end.column + 1 }
                    }
                    (PrefixOperator operator)
            }
        )
        Tokens.isOperatorSymbolChar
        Tokens.isAllowedOperatorToken
        ")"


tupledExpressionInnerAfterOpeningParens : Parser (WithComments (Node Expression))
tupledExpressionInnerAfterOpeningParens =
    ParserFast.map4WithRange
        (\rangeAfterOpeningParens commentsBeforeFirstPart firstPart commentsAfterFirstPart tailParts ->
            { comments =
                commentsBeforeFirstPart
                    |> Rope.prependTo firstPart.comments
                    |> Rope.prependTo commentsAfterFirstPart
                    |> Rope.prependTo tailParts.comments
            , syntax =
                case tailParts.syntax of
                    TupledParenthesizedFollowedByRecordAccesses recordAccesses ->
                        case recordAccesses of
                            [] ->
                                Node
                                    { start = { row = rangeAfterOpeningParens.start.row, column = rangeAfterOpeningParens.start.column - 1 }
                                    , end = rangeAfterOpeningParens.end
                                    }
                                    (ParenthesizedExpression firstPart.syntax)

                            (Node firstRecordAccessRange _) :: _ ->
                                let
                                    range : Range
                                    range =
                                        { start = { row = rangeAfterOpeningParens.start.row, column = rangeAfterOpeningParens.start.column - 1 }
                                        , end =
                                            { row = firstRecordAccessRange.start.row
                                            , column = firstRecordAccessRange.start.column - 1
                                            }
                                        }

                                    parenthesizedNode : Node Expression
                                    parenthesizedNode =
                                        Node range (ParenthesizedExpression firstPart.syntax)
                                in
                                recordAccesses
                                    |> List.foldl
                                        (\((Node fieldRange _) as fieldNode) ((Node leftRange _) as leftNode) ->
                                            Node { start = leftRange.start, end = fieldRange.end }
                                                (Expression.RecordAccess leftNode fieldNode)
                                        )
                                        parenthesizedNode

                    TupledTwoOrThree ( secondPart, maybeThirdPart ) ->
                        Node
                            { start = { row = rangeAfterOpeningParens.start.row, column = rangeAfterOpeningParens.start.column - 1 }
                            , end = rangeAfterOpeningParens.end
                            }
                            (case maybeThirdPart of
                                Nothing ->
                                    TupledExpression [ firstPart.syntax, secondPart ]

                                Just thirdPart ->
                                    TupledExpression [ firstPart.syntax, secondPart, thirdPart ]
                            )
            }
        )
        Layout.maybeLayout
        expression
        Layout.maybeLayout
        (ParserFast.oneOf2
            (ParserFast.symbolFollowedBy ")"
                (multiRecordAccessMap
                    (\recordAccesses -> { comments = Rope.empty, syntax = TupledParenthesizedFollowedByRecordAccesses recordAccesses })
                )
            )
            (ParserFast.symbolFollowedBy ","
                (ParserFast.map4
                    (\commentsBefore partResult commentsAfter maybeThirdPart ->
                        { comments =
                            commentsBefore
                                |> Rope.prependTo partResult.comments
                                |> Rope.prependTo commentsAfter
                                |> Rope.prependTo maybeThirdPart.comments
                        , syntax = TupledTwoOrThree ( partResult.syntax, maybeThirdPart.syntax )
                        }
                    )
                    Layout.maybeLayout
                    expression
                    Layout.maybeLayout
                    (ParserFast.oneOf2
                        (ParserFast.symbol ")" { comments = Rope.empty, syntax = Nothing })
                        (ParserFast.symbolFollowedBy ","
                            (ParserFast.map3
                                (\commentsBefore partResult commentsAfter ->
                                    { comments =
                                        commentsBefore
                                            |> Rope.prependTo partResult.comments
                                            |> Rope.prependTo commentsAfter
                                    , syntax = Just partResult.syntax
                                    }
                                )
                                Layout.maybeLayout
                                expression
                                Layout.maybeLayout
                                |> ParserFast.followedBySymbol ")"
                            )
                        )
                    )
                )
            )
        )


type Tupled
    = TupledParenthesizedFollowedByRecordAccesses (List (Node String))
    | TupledTwoOrThree ( Node Expression, Maybe (Node Expression) )



---


extendedSubExpressionOptimisticLayout :
    (InfixOperatorInfo -> Result String intermediate)
    -> (intermediate -> Parser (WithComments ExtensionRight))
    -> Parser (WithComments (Node Expression))
extendedSubExpressionOptimisticLayout toResult afterCommitting =
    ParserFast.loopWhileSucceedsOntoResultFromParser
        (Layout.positivelyIndentedFollowedBy
            (infixOperatorAndThen toResult afterCommitting)
        )
        subExpressionMaybeAppliedOptimisticLayout
        (\extensionRightResult leftNodeWithComments ->
            { comments =
                leftNodeWithComments.comments
                    |> Rope.prependTo extensionRightResult.comments
            , syntax =
                leftNodeWithComments.syntax
                    |> applyExtensionRight extensionRightResult.syntax
            }
        )
        Basics.identity


infixOperatorAndThen : (InfixOperatorInfo -> Result String intermediate) -> (intermediate -> Parser res) -> Parser res
infixOperatorAndThen toResult afterCommitting =
    ParserFast.whileWithoutLinebreakAnd2PartUtf16ToResultAndThen
        Tokens.isOperatorSymbolChar
        (\operator ->
            case operator of
                "|>" ->
                    toResult precedence1ApR

                "++" ->
                    toResult precedence5append

                "<|" ->
                    toResult precedence1ApL

                ">>" ->
                    toResult precedence9ComposeR

                "==" ->
                    toResult precedence4Eq

                "*" ->
                    toResult precedence7Mul

                "::" ->
                    toResult precedence5Cons

                "+" ->
                    toResult precedence6Add

                "-" ->
                    toResult precedence6Sub

                "|." ->
                    toResult precedence6Ignore

                "&&" ->
                    toResult precedence3And

                "|=" ->
                    toResult precedence5Keep

                "<<" ->
                    toResult precedence9ComposeL

                "/=" ->
                    toResult precedence4Neq

                "//" ->
                    toResult precedence7Idiv

                "/" ->
                    toResult precedence7Fdiv

                "</>" ->
                    toResult precedence7Slash

                "||" ->
                    toResult precedence2Or

                "<=" ->
                    toResult precedence4Le

                ">=" ->
                    toResult precedence4Ge

                ">" ->
                    toResult precedence4Gt

                "<?>" ->
                    toResult precedence8QuestionMark

                "<" ->
                    toResult precedence4Lt

                "^" ->
                    toResult precedence8Pow

                _ ->
                    errUnknownInfixOperator
        )
        afterCommitting


subExpressionMaybeAppliedOptimisticLayout : Parser (WithComments (Node Expression))
subExpressionMaybeAppliedOptimisticLayout =
    ParserFast.map3
        (\leftExpressionResult commentsBeforeExtension maybeArgsReverse ->
            { comments =
                leftExpressionResult.comments
                    |> Rope.prependTo commentsBeforeExtension
                    |> Rope.prependTo maybeArgsReverse.comments
            , syntax =
                case maybeArgsReverse.syntax of
                    [] ->
                        leftExpressionResult.syntax

                    ((Node lastArgRange _) :: _) as argsReverse ->
                        let
                            ((Node leftRange _) as leftNode) =
                                leftExpressionResult.syntax
                        in
                        Node { start = leftRange.start, end = lastArgRange.end }
                            (Expression.Application
                                (leftNode :: List.reverse argsReverse)
                            )
            }
        )
        (ParserFast.lazy (\() -> subExpression))
        Layout.optimisticLayout
        (ParserWithComments.manyWithoutReverse
            (ParserFast.map2
                (\arg commentsAfter ->
                    { comments = arg.comments |> Rope.prependTo commentsAfter
                    , syntax = arg.syntax
                    }
                )
                (Layout.positivelyIndentedFollowedBy
                    (ParserFast.lazy (\() -> subExpression))
                )
                Layout.optimisticLayout
            )
        )


applyExtensionRight : ExtensionRight -> Node Expression -> Node Expression
applyExtensionRight (ExtendRightByOperation operation) ((Node leftRange _) as leftNode) =
    let
        ((Node rightExpressionRange _) as rightExpressionNode) =
            operation.expression
    in
    Node { start = leftRange.start, end = rightExpressionRange.end }
        (OperatorApplication operation.symbol
            operation.direction
            leftNode
            rightExpressionNode
        )


type alias InfixOperatorInfo =
    { leftPrecedence : Int
    , symbol : String
    , extensionRight : Parser (WithComments ExtensionRight)
    }


errUnknownInfixOperator : Result String a
errUnknownInfixOperator =
    Err "unknown infix operator"


infixLeft : Int -> String -> InfixOperatorInfo
infixLeft leftPrecedence symbol =
    { leftPrecedence = leftPrecedence
    , symbol = symbol
    , extensionRight =
        ParserFast.map2
            (\commentsBeforeFirst first ->
                { comments =
                    commentsBeforeFirst
                        |> Rope.prependTo first.comments
                , syntax =
                    ExtendRightByOperation
                        { symbol = symbol
                        , direction = Infix.Left
                        , expression = first.syntax
                        }
                }
            )
            Layout.maybeLayout
            (extendedSubExpressionOptimisticLayout
                (\info ->
                    if info.leftPrecedence > leftPrecedence then
                        Ok info

                    else
                        temporaryErrPrecedenceTooHigh
                )
                .extensionRight
            )
    }


infixNonAssociative : Int -> String -> InfixOperatorInfo
infixNonAssociative leftPrecedence symbol =
    { leftPrecedence = leftPrecedence
    , symbol = symbol
    , extensionRight =
        ParserFast.map2
            (\commentsBefore right ->
                { comments = commentsBefore |> Rope.prependTo right.comments
                , syntax =
                    ExtendRightByOperation
                        { symbol = symbol
                        , direction = Infix.Non
                        , expression = right.syntax
                        }
                }
            )
            Layout.maybeLayout
            (extendedSubExpressionOptimisticLayout
                (\info ->
                    if info.leftPrecedence >= leftPrecedence then
                        Ok info

                    else
                        temporaryErrPrecedenceTooHigh
                )
                (\info ->
                    if info.leftPrecedence == leftPrecedence then
                        problemCannotMixNonAssociativeInfixOperators

                    else
                        -- info.leftPrecedence > leftPrecedence
                        info.extensionRight
                )
            )
    }


problemCannotMixNonAssociativeInfixOperators : Parser a
problemCannotMixNonAssociativeInfixOperators =
    ParserFast.problem "cannot mix non-associative infix operators without parenthesis"


infixRight : Int -> String -> InfixOperatorInfo
infixRight leftPrecedence symbol =
    { leftPrecedence = leftPrecedence
    , symbol = symbol
    , extensionRight =
        ParserFast.map2
            (\commentsBeforeFirst first ->
                { comments =
                    commentsBeforeFirst
                        |> Rope.prependTo first.comments
                , syntax =
                    ExtendRightByOperation
                        { symbol = symbol
                        , direction = Infix.Right
                        , expression = first.syntax
                        }
                }
            )
            Layout.maybeLayout
            (extendedSubExpressionOptimisticLayout
                (\info ->
                    if info.leftPrecedence >= leftPrecedence then
                        Ok info

                    else
                        temporaryErrPrecedenceTooHigh
                )
                .extensionRight
            )
    }


temporaryErrPrecedenceTooHigh : Result String a
temporaryErrPrecedenceTooHigh =
    Err "infix operator precedence too high"


type ExtensionRight
    = ExtendRightByOperation
        { symbol : String
        , direction : Infix.InfixDirection
        , expression : Node Expression
        }
