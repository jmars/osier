{- From stil4m/elm-syntax 7.3.9 (MIT, Copyright (c) 2018 Mats Stijlaart).
FXUI patch hunk 3 lets `recordTypeAnnotation` accept an optional `|
tailvar` producing `GenericRecord`, so both tail-first and tail-last
record syntax parse (see THIRD-PARTY.md).
-}

module Elm.Parser.TypeAnnotation exposing (typeAnnotation, typeAnnotationNoFnExcludingTypedWithArguments, typeAnnotationWithBinders)

import Char.Extra
import Elm.Parser.Layout as Layout
import Elm.Parser.Tokens as Tokens
import Elm.Syntax.ModuleName exposing (ModuleName)
import Elm.Syntax.Node as Node exposing (Node(..))
import Elm.Syntax.Range exposing (Range)
import Elm.Syntax.TypeAnnotation as TypeAnnotation exposing (RecordDefinition, RecordField, TypeAnnotation)
import ParserFast exposing (Parser)
import ParserWithComments exposing (Comments, WithComments)
import Rope


typeAnnotation : Parser (WithComments (Node TypeAnnotation))
typeAnnotation =
    ParserFast.map3
        (\inType commentsAfterIn maybeOut ->
            { comments =
                inType.comments
                    |> Rope.prependTo commentsAfterIn
                    |> Rope.prependTo maybeOut.comments
            , syntax =
                case maybeOut.syntax of
                    Nothing ->
                        inType.syntax

                    Just out ->
                        Node.combine TypeAnnotation.FunctionTypeAnnotation inType.syntax out
            }
        )
        (ParserFast.lazy (\() -> typeAnnotationNoFnIncludingTypedWithArguments))
        Layout.optimisticLayout
        (ParserFast.map2OrSucceed
            (\commentsAfterArrow typeAnnotationResult ->
                { comments =
                    commentsAfterArrow
                        |> Rope.prependTo typeAnnotationResult.comments
                , syntax = Just typeAnnotationResult.syntax
                }
            )
            (ParserFast.symbolFollowedBy "->"
                (Layout.positivelyIndentedPlusFollowedBy 2
                    Layout.maybeLayout
                )
            )
            (ParserFast.lazy (\() -> typeAnnotation))
            { comments = Rope.empty, syntax = Nothing }
        )


{-| Locally abstract types: `type <lowerName>+ .` before an annotation
(`f : type a. a -> a`, `select : type rho l t. { rho | l : t } -> ...`).
Succeeds with the bound names (in source order); when the prefix is absent,
succeeds WITHOUT consuming (`type` cannot begin a type annotation, and every
inner step is wrapped in OrSucceed so the position is untouched on absence).
-}
typeBinders : Parser (WithComments (List (Node String)))
typeBinders =
    ParserFast.keywordFollowedBy "type"
        (ParserFast.map2 (\_ binders -> binders)
            Layout.optimisticLayout
            (ParserFast.map2
                (\firstName afterFirstName ->
                    { comments = afterFirstName.comments
                    , syntax = firstName :: afterFirstName.syntax
                    }
                )
                Tokens.functionNameNode
                typeBindersDotPrefixed
            )
        )


{-| After a first binder name: either the terminating `.` (done), or layout
and another name (recurse).  Both alternatives are OrSucceed-wrapped so the
position is untouched when neither follows (the OUTER caller then treats the
prefix as absent — impossible for a well-formed prefix, which always ends in
`.`).
-}
typeBindersDotPrefixed : Parser (WithComments (List (Node String)))
typeBindersDotPrefixed =
    ParserFast.oneOf2OrSucceed
        (ParserFast.map (\comments -> { comments = comments, syntax = [] })
            (ParserFast.symbolFollowedBy "." Layout.optimisticLayout)
        )
        (ParserFast.map2 (\_ binders -> binders)
            Layout.optimisticLayout
            (ParserFast.map2
                (\nextName afterNextName ->
                    { comments = afterNextName.comments
                    , syntax = nextName :: afterNextName.syntax
                    }
                )
                Tokens.functionNameNode
                (ParserFast.lazy (\_ -> typeBindersDotPrefixed))
            )
        )
        { comments = Rope.empty, syntax = [] }


{-| A type annotation with an optional `type <n>+ .` prefix, for signature
positions. `result.bound` carries the prefix's names (empty when absent);
`result.syntax` is the annotation itself, with the prefix's comments merged in.
-}
typeAnnotationWithBinders : Parser (WithComments { syntax : Node TypeAnnotation, bound : List (Node String) })
typeAnnotationWithBinders =
    ParserFast.map2
        (\maybeBinders typeAnnotationResult ->
            case maybeBinders of
                Nothing ->
                    { comments = typeAnnotationResult.comments
                    , syntax =
                        { syntax = typeAnnotationResult.syntax
                        , bound = []
                        }
                    }

                Just binders ->
                    { comments =
                        binders.comments
                            |> Rope.prependTo typeAnnotationResult.comments
                    , syntax =
                        { syntax = typeAnnotationResult.syntax
                        , bound = binders.syntax
                        }
                    }
        )
        (ParserFast.orSucceed (ParserFast.map Just typeBinders) Nothing)
        typeAnnotation


typeAnnotationNoFnExcludingTypedWithArguments : Parser (WithComments (Node TypeAnnotation))
typeAnnotationNoFnExcludingTypedWithArguments =
    ParserFast.oneOf5
        parensTypeAnnotation
        typedTypeAnnotationWithoutArguments
        genericTypeAnnotation
        recordTypeAnnotation
        holeTypeAnnotation


typeAnnotationNoFnIncludingTypedWithArguments : Parser (WithComments (Node TypeAnnotation))
typeAnnotationNoFnIncludingTypedWithArguments =
    ParserFast.oneOf5
        parensTypeAnnotation
        typedTypeAnnotationWithArgumentsOptimisticLayout
        lowerHeadTypeAnnotation
        recordTypeAnnotation
        holeTypeAnnotation


parensTypeAnnotation : Parser (WithComments (Node TypeAnnotation))
parensTypeAnnotation =
    ParserFast.symbolFollowedBy "("
        (ParserFast.oneOf2
            (ParserFast.symbolWithEndLocation ")"
                (\end ->
                    { comments = Rope.empty
                    , syntax =
                        Node
                            { start = { row = end.row, column = end.column - 2 }
                            , end = end
                            }
                            TypeAnnotation.Unit
                    }
                )
            )
            (ParserFast.map6WithRange
                (\rangeAfterOpeningParens commentsBeforeFirstPart maybeGiven maybeBinders firstPart commentsAfterFirstPart lastToSecondPart ->
                    { comments =
                        commentsBeforeFirstPart
                            |> Rope.prependTo (givenComments maybeGiven)
                            |> Rope.prependTo (bindersComments maybeBinders)
                            |> Rope.prependTo firstPart.comments
                            |> Rope.prependTo commentsAfterFirstPart
                            |> Rope.prependTo lastToSecondPart.comments
                    , syntax =
                        Node
                            { start = { row = rangeAfterOpeningParens.start.row, column = rangeAfterOpeningParens.start.column - 1 }
                            , end = rangeAfterOpeningParens.end
                            }
                            (case lastToSecondPart.syntax of
                                Nothing ->
                                    -- parenthesized types are not a `Tupled [ firstPart.syntax ]`
                                    -- but their Range still extends to both parens.
                                    -- This is done to not break behavior of v7.
                                    -- This will likely change in v8 after discussion in issues like https://github.com/stil4m/elm-syntax/issues/204
                                    let
                                        (Node _ firstPartType) =
                                            firstPartNode maybeGiven maybeBinders firstPart
                                    in
                                    firstPartType

                                Just firstAndMaybeThirdPart ->
                                    case firstAndMaybeThirdPart.maybeThirdPart of
                                        Nothing ->
                                            TypeAnnotation.Tupled [ firstPartNode maybeGiven maybeBinders firstPart, firstAndMaybeThirdPart.secondPart ]

                                        Just thirdPart ->
                                            TypeAnnotation.Tupled [ firstPartNode maybeGiven maybeBinders firstPart, firstAndMaybeThirdPart.secondPart, thirdPart ]
                            )
                    }
                )
                Layout.maybeLayout
                (ParserFast.orSucceed (ParserFast.map Just givenPrefix) Nothing)
                (ParserFast.orSucceed (ParserFast.map Just typeBinders) Nothing)
                typeAnnotation
                Layout.maybeLayout
                (ParserFast.oneOf2
                    (ParserFast.symbol ")"
                        { comments = Rope.empty, syntax = Nothing }
                    )
                    (ParserFast.symbolFollowedBy ","
                        (ParserFast.map4
                            (\commentsBefore secondPartResult commentsAfter maybeThirdPartResult ->
                                { comments =
                                    commentsBefore
                                        |> Rope.prependTo secondPartResult.comments
                                        |> Rope.prependTo commentsAfter
                                , syntax = Just { maybeThirdPart = maybeThirdPartResult.syntax, secondPart = secondPartResult.syntax }
                                }
                            )
                            Layout.maybeLayout
                            typeAnnotation
                            Layout.maybeLayout
                            (ParserFast.oneOf2
                                (ParserFast.symbol ")"
                                    { comments = Rope.empty, syntax = Nothing }
                                )
                                (ParserFast.symbolFollowedBy ","
                                    (ParserFast.map3
                                        (\commentsBefore thirdPartResult commentsAfter ->
                                            { comments =
                                                commentsBefore
                                                    |> Rope.prependTo thirdPartResult.comments
                                                    |> Rope.prependTo commentsAfter
                                            , syntax = Just thirdPartResult.syntax
                                            }
                                        )
                                        Layout.maybeLayout
                                        typeAnnotation
                                        Layout.maybeLayout
                                        |> ParserFast.followedBySymbol ")"
                                    )
                                )
                            )
                        )
                    )
                )
            )
        )


{-| THE IMPLICIT-PARAMETER MARKER (A3 U1): the `given` keyword inside a
parenthesized type — `(given Decode a)`, i.e. a class head applied to the type
the instance is wanted at.

It is an OPTIONAL prefix of the parens arm, tried through `orSucceed` so an
ordinary parenthesized type is unaffected (`(List Int)` still parses: a
committed failure here would take the whole parens arm down with it).  A
matched `given` whose constraint does not parse IS committed — a half-written
constraint is a loud parse error, never a fallback that reads `given` as a type
variable.

The marker opens a SUPERSET of the surface: which POSITION may carry it, and
which instance it resolves to, is the checker's business (A3 U2), and until the
instance table lands the unit's door refuses every `Given` by name.
-}
givenPrefix : Parser Comments
givenPrefix =
    ParserFast.keywordFollowedBy "given" Layout.maybeLayout


{-| A parenthesized type's FIRST part, with the marker(s) that preceded it
attached — the single-part case returns the bare inner annotation, so the
markers have to be attached here for the tuple case, where the same first part
is an ELEMENT of a `Tupled`.

Two markers, one per prefix: the nested `type <names>+ .` binder (rank-2, A2)
and the `given` constraint prefix (A3).  Each wrapped node takes the inner
annotation's range: the element's span stays the one the tuple's siblings have,
and the prefix is the enclosing parens' business.
-}
firstPartNode : Maybe Comments -> Maybe (WithComments (List (Node String))) -> WithComments (Node TypeAnnotation) -> Node TypeAnnotation
firstPartNode maybeGiven maybeBinders firstPart =
    let
        withBinders : Node TypeAnnotation
        withBinders =
            case maybeBinders of
                Nothing ->
                    firstPart.syntax

                Just binders ->
                    Node (Node.range firstPart.syntax) (TypeAnnotation.Bound binders.syntax firstPart.syntax)
    in
    case maybeGiven of
        Nothing ->
            withBinders

        Just _ ->
            Node (Node.range withBinders) (TypeAnnotation.Given withBinders)


givenComments : Maybe Comments -> Rope.Rope (Node String)
givenComments maybeGiven =
    case maybeGiven of
        Nothing ->
            Rope.empty

        Just comments ->
            comments


bindersComments : Maybe (WithComments (List (Node String))) -> Rope.Rope (Node String)
bindersComments maybeBinders =
    case maybeBinders of
        Nothing ->
            Rope.empty

        Just binders ->
            binders.comments


genericTypeAnnotation : Parser (WithComments (Node TypeAnnotation))
genericTypeAnnotation =
    Tokens.functionNameMapWithRange
        (\range var ->
            { comments = Rope.empty
            , syntax =
                Node range (TypeAnnotation.GenericType var)
            }
        )


{-| THE LOWER-HEAD ARM (A5 U1, plan §2 A / D1b): a LOWERCASE type variable
APPLIED to arguments — `f a`, the spelling of a HIGHER-KINDED type variable.

It SUBSUMES `genericTypeAnnotation` (which the Excluding variant keeps): the
name is the same token, and only after it does the arm decide. The decision is
a NON-COMMITTING peek at the SOURCE (`offsetSourceAndThenOrSucceed`, the
`holeTypeAnnotation` precedent) because ParserFast COMMITS on the smallest
consumption — an arm that consumed the name and then backtracked would take the
whole declaration down with it.

THE PEEK IS SAME-LINE, and that is load-bearing, not a convenience: the
uppercase arm's separator is `Layout.optimisticLayout`, which crosses
newlines, so a head that consumed across a line break would EAT the next
declaration (`u : List` + a blank line + `main : …` already fails that way
today — the measured P20/P21 greed). Here every argument — the first and every
later one — must be preceded by `[ \t]+` and start on the SAME line. The price
is the v1 spelling limit: a constructor-variable application is written on one
line (`f\n    a` stays a parse error at the same seat it always was).

With no same-line argument the arm yields the bare `GenericType` with the SAME
range and value `genericTypeAnnotation` yields — `Tokens.functionNameNode` is
the token parser `functionNameMapWithRange` wraps, and the argument parser
consumes nothing in that case — so every existing annotation parses to the
byte-identical node.
-}
lowerHeadTypeAnnotation : Parser (WithComments (Node TypeAnnotation))
lowerHeadTypeAnnotation =
    ParserFast.map2
        (\nameNode argsResult ->
            let
                nameRange : Range
                nameRange =
                    Node.range nameNode

                name : String
                name =
                    Node.value nameNode
            in
            case argsResult.syntax of
                [] ->
                    { comments = Rope.empty
                    , syntax = Node nameRange (TypeAnnotation.GenericType name)
                    }

                args ->
                    let
                        typeRange : Range
                        typeRange =
                            List.foldl
                                (\arg range -> { start = range.start, end = (Node.range arg).end })
                                nameRange
                                args
                    in
                    { comments = argsResult.comments
                    , syntax =
                        Node typeRange
                            (TypeAnnotation.Typed (Node nameRange ( [], name )) args)
                    }
        )
        Tokens.functionNameNode
        lowerHeadArguments


{-| Zero or more arguments of a lower-head application, each consumed only when
a same-line argument START follows (the peek repeats per argument, so the
argument list cannot run on across a line break either).
-}
lowerHeadArguments : Parser (WithComments (List (Node TypeAnnotation)))
lowerHeadArguments =
    ParserFast.offsetSourceAndThenOrSucceed
        (\offset source ->
            if sameLineArgumentStart offset source then
                Just
                    (ParserFast.map2
                        (\arg rest ->
                            { comments = arg.comments |> Rope.prependTo rest.comments
                            , syntax = arg.syntax :: rest.syntax
                            }
                        )
                        (ParserFast.map2
                            (\_ arg -> arg)
                            sameLineSpaces
                            typeAnnotationNoFnExcludingTypedWithArguments
                        )
                        (ParserFast.lazy (\() -> lowerHeadArguments))
                    )

            else
                Nothing
        )
        { comments = Rope.empty, syntax = [] }


sameLineSpaces : Parser ()
sameLineSpaces =
    ParserFast.map
        (\_ -> ())
        (ParserFast.atLeastOneWhileWithoutLinebreak (\c -> c == ' ' || c == '\t'))


{-| Does a same-line argument start at `offset`? At least one space/tab, then a
character an ATOMIC type can start with — and NO line break, which is what
keeps the arm from eating the next declaration (P20/P21). A `{` that opens a
COMMENT (a brace followed by a dash) is not an argument start: comments stay
the caller's layout to consume, so a comment between a type variable and the
arrow keeps its current parse.
-}
sameLineArgumentStart : Int -> String -> Bool
sameLineArgumentStart offset source =
    let
        afterSpaces : Int
        afterSpaces =
            skipSameLineSpaces offset source
    in
    afterSpaces
        > offset
        && case ByteString.uncons (ByteString.slice afterSpaces (afterSpaces + 2) source) of
            Nothing ->
                False

            Just ( c, rest ) ->
                if c == '{' then
                    not (ByteString.startsWith "-" rest)

                else
                    c == '(' || c == '_' || Char.isAlpha c


skipSameLineSpaces : Int -> String -> Int
skipSameLineSpaces offset source =
    case ByteString.uncons (ByteString.slice offset (offset + 1) source) of
        Just ( ' ', _ ) ->
            skipSameLineSpaces (offset + 1) source

        Just ( '\t', _ ) ->
            skipSameLineSpaces (offset + 1) source

        _ ->
            offset


{-| THE ANNOTATION HOLE (M1 U1): the BARE `_` in a type annotation parses to
`HoleType`, a node that carries nothing — its type is the CHECKER's to
allocate from the body's demands (M1 U2), and until that close exists the
checker refuses the node BY NAME at the unit's door.

Exactly the bare underscore is admitted. `genericTypeAnnotation` cannot match
a leading `_` (`Tokens.functionName` requires a LOWERCASE first character), so
before this arm every `_` in an annotation was a parse error — MEASURED on the
pre-unit compiler: `handle : _ -> String` answered `expected '('`. A `_` that
STARTS A LONGER TOKEN (`_x`, `_1`) is not a hole: answering `problem` makes
this arm backtrack without consuming, exactly as the `HoleExpr` arm in
`Elm/Parser/Expression.elm` routes `_x` away from the hole, so what such a
token parses to is unchanged (`_` begins no type variable either, so it stays
a parse error). The corpus is the detector for that:
`tools/osier-corpus-ssa.sh` proves no live artifact moved.

-}
holeTypeAnnotation : Parser (WithComments (Node TypeAnnotation))
holeTypeAnnotation =
    ParserFast.offsetSourceAndThen
        (\offset source ->
            if startsHoleName offset source then
                ParserFast.problem "a type hole is exactly `_`"

            else
                ParserFast.mapWithRange
                    (\range _ ->
                        { comments = Rope.empty
                        , syntax = Node range TypeAnnotation.HoleType
                        }
                    )
                    (ParserFast.symbol "_" ())
        )


{-| Does the `_` at `offset` start a LONGER token (so it is not a bare hole)?
The continuation set is `Tokens.functionName`'s own, so the split between `_`
and `_x` cannot drift from what a name would have consumed.
-}
startsHoleName : Int -> String -> Bool
startsHoleName offset source =
    ByteString.any Char.Extra.unicodeIsAlphaNumOrUnderscoreFast (ByteString.slice (offset + 1) (offset + 2) source)


recordTypeAnnotation : Parser (WithComments (Node TypeAnnotation))
recordTypeAnnotation =
    ParserFast.map2WithRange
        (\range commentsBefore afterCurly ->
            { comments =
                commentsBefore
                    |> Rope.prependTo afterCurly.comments
            , syntax =
                case afterCurly.syntax of
                    Nothing ->
                        Node range typeAnnotationRecordEmpty

                    Just afterCurlyResult ->
                        Node range afterCurlyResult
            }
        )
        (ParserFast.symbolFollowedBy "{" Layout.maybeLayout)
        (ParserFast.oneOf2
            (ParserFast.map3
                (\firstNameNode commentsAfterFirstName afterFirstName ->
                    { comments =
                        commentsAfterFirstName
                            |> Rope.prependTo afterFirstName.comments
                    , syntax =
                        Just
                            (case afterFirstName.syntax of
                                RecordExtensionExpressionAfterName fields ->
                                    TypeAnnotation.GenericRecord firstNameNode fields

                                FieldsAfterName fieldsAfterName ->
                                    case fieldsAfterName.tail of
                                        Nothing ->
                                            TypeAnnotation.Record (Node.combine Tuple.pair firstNameNode fieldsAfterName.firstFieldValue :: fieldsAfterName.tailFields)

                                        Just tailNode ->
                                            TypeAnnotation.GenericRecord tailNode
                                                (Node
                                                    (tailLastFieldsRange
                                                        (Node.combine Tuple.pair firstNameNode fieldsAfterName.firstFieldValue)
                                                        fieldsAfterName.tailFields
                                                    )
                                                    (Node.combine Tuple.pair firstNameNode fieldsAfterName.firstFieldValue :: fieldsAfterName.tailFields)
                                                )
                            )
                    }
                )
                Tokens.functionNameNode
                Layout.maybeLayout
                (ParserFast.oneOf2
                    (ParserFast.symbolFollowedBy "|"
                        (ParserFast.map3WithRange
                            (\range commentsBefore head tail ->
                                { comments =
                                    commentsBefore
                                        |> Rope.prependTo head.comments
                                        |> Rope.prependTo tail.comments
                                , syntax =
                                    RecordExtensionExpressionAfterName
                                        (Node range (head.syntax :: tail.syntax))
                                }
                            )
                            Layout.maybeLayout
                            recordFieldDefinition
                            (ParserWithComments.many
                                (ParserFast.symbolFollowedBy ","
                                    (ParserFast.map2
                                        (\commentsBefore field ->
                                            { comments = commentsBefore |> Rope.prependTo field.comments
                                            , syntax = field.syntax
                                            }
                                        )
                                        Layout.maybeLayout
                                        recordFieldDefinition
                                    )
                                )
                            )
                        )
                    )
                    (ParserFast.symbolFollowedBy ":"
                        (ParserFast.map5
                            (\commentsBeforeFirstFieldValue firstFieldValue commentsAfterFirstFieldValue tailFields tailResult ->
                                { comments =
                                    commentsBeforeFirstFieldValue
                                        |> Rope.prependTo firstFieldValue.comments
                                        |> Rope.prependTo commentsAfterFirstFieldValue
                                        |> Rope.prependTo tailFields.comments
                                        |> Rope.prependTo tailResult.comments
                                , syntax =
                                    FieldsAfterName
                                        { firstFieldValue = firstFieldValue.syntax
                                        , tailFields = tailFields.syntax
                                        , tail = tailResult.syntax
                                        }
                                }
                            )
                            Layout.maybeLayout
                            typeAnnotation
                            Layout.maybeLayout
                            (ParserFast.orSucceed
                                (ParserFast.symbolFollowedBy "," recordFieldsTypeAnnotation)
                                { comments = Rope.empty, syntax = [] }
                            )
                            (ParserFast.orSucceed
                                (ParserFast.symbolFollowedBy "|"
                                    (ParserFast.map3
                                        (\commentsBeforeTail tailNameNode commentsAfterTail ->
                                            { comments =
                                                commentsBeforeTail
                                                    |> Rope.prependTo commentsAfterTail
                                            , syntax = Just tailNameNode
                                            }
                                        )
                                        Layout.maybeLayout
                                        Tokens.functionNameNode
                                        Layout.maybeLayout
                                    )
                                )
                                { comments = Rope.empty, syntax = Nothing }
                            )
                        )
                    )
                )
                |> ParserFast.followedBySymbol "}"
            )
            (ParserFast.symbol "}" { comments = Rope.empty, syntax = Nothing })
        )


typeAnnotationRecordEmpty : TypeAnnotation
typeAnnotationRecordEmpty =
    TypeAnnotation.Record []


tailLastFieldsRange : Node RecordField -> List (Node RecordField) -> Range
tailLastFieldsRange first rest =
    case rest of
        [] ->
            Node.range first

        _ ->
            let
                lastNode =
                    rest
                        |> List.reverse
                        |> List.head
                        |> Maybe.withDefault first
            in
            { start = (Node.range first).start
            , end = (Node.range lastNode).end
            }


type RecordFieldsOrExtensionAfterName
    = RecordExtensionExpressionAfterName (Node RecordDefinition)
    | FieldsAfterName
        { firstFieldValue : Node TypeAnnotation
        , tailFields : List (Node RecordField)
        , tail : Maybe (Node String)
        }


recordFieldsTypeAnnotation : Parser (WithComments TypeAnnotation.RecordDefinition)
recordFieldsTypeAnnotation =
    ParserFast.map3
        (\commentsBefore head tail ->
            { comments =
                commentsBefore
                    |> Rope.prependTo head.comments
                    |> Rope.prependTo tail.comments
            , syntax = head.syntax :: tail.syntax
            }
        )
        Layout.maybeLayout
        recordFieldDefinition
        (ParserWithComments.many
            (ParserFast.symbolFollowedBy ","
                (ParserFast.map2
                    (\commentsBefore field ->
                        { comments = commentsBefore |> Rope.prependTo field.comments
                        , syntax = field.syntax
                        }
                    )
                    Layout.maybeLayout
                    recordFieldDefinition
                )
            )
        )


recordFieldDefinition : Parser (WithComments (Node TypeAnnotation.RecordField))
recordFieldDefinition =
    ParserFast.map6WithRange
        (\range commentsBeforeFunctionName name commentsAfterFunctionName commentsAfterColon value commentsAfterValue ->
            { comments =
                commentsBeforeFunctionName
                    |> Rope.prependTo commentsAfterFunctionName
                    |> Rope.prependTo commentsAfterColon
                    |> Rope.prependTo value.comments
                    |> Rope.prependTo commentsAfterValue
            , syntax = Node range ( name, value.syntax )
            }
        )
        Layout.maybeLayout
        Tokens.functionNameNode
        Layout.maybeLayout
        (ParserFast.symbolFollowedBy ":" Layout.maybeLayout)
        typeAnnotation
        -- This extra whitespace is just included for compatibility with earlier version
        -- TODO for v8: move to recordFieldsTypeAnnotation
        Layout.maybeLayout


typedTypeAnnotationWithoutArguments : Parser (WithComments (Node TypeAnnotation))
typedTypeAnnotationWithoutArguments =
    ParserFast.map2WithRange
        (\range startName afterStartName ->
            let
                name : ( ModuleName, String )
                name =
                    case afterStartName of
                        Nothing ->
                            ( [], startName )

                        Just ( qualificationAfterStartName, unqualified ) ->
                            ( startName :: qualificationAfterStartName, unqualified )
            in
            { comments = Rope.empty
            , syntax =
                Node range
                    (TypeAnnotation.Typed (Node range name) [])
            }
        )
        Tokens.typeName
        maybeDotTypeNamesTuple


maybeDotTypeNamesTuple : ParserFast.Parser (Maybe ( List String, String ))
maybeDotTypeNamesTuple =
    ParserFast.map2OrSucceed
        (\firstName afterFirstName ->
            case afterFirstName of
                Nothing ->
                    Just ( [], firstName )

                Just ( qualificationAfter, unqualified ) ->
                    Just ( firstName :: qualificationAfter, unqualified )
        )
        (ParserFast.symbolFollowedBy "." Tokens.typeName)
        (ParserFast.lazy (\() -> maybeDotTypeNamesTuple))
        Nothing


typedTypeAnnotationWithArgumentsOptimisticLayout : Parser (WithComments (Node TypeAnnotation))
typedTypeAnnotationWithArgumentsOptimisticLayout =
    ParserFast.map3
        (\((Node nameRange _) as nameNode) commentsAfterName argsReverse ->
            let
                range : Range
                range =
                    case argsReverse.syntax of
                        [] ->
                            nameRange

                        (Node lastArgRange _) :: _ ->
                            { start = nameRange.start, end = lastArgRange.end }
            in
            { comments =
                commentsAfterName
                    |> Rope.prependTo argsReverse.comments
            , syntax =
                Node range (TypeAnnotation.Typed nameNode (List.reverse argsReverse.syntax))
            }
        )
        (ParserFast.map2WithRange
            (\range startName afterStartName ->
                let
                    name : ( ModuleName, String )
                    name =
                        case afterStartName of
                            Nothing ->
                                ( [], startName )

                            Just ( qualificationAfterStartName, unqualified ) ->
                                ( startName :: qualificationAfterStartName, unqualified )
                in
                Node range name
            )
            Tokens.typeName
            maybeDotTypeNamesTuple
        )
        Layout.optimisticLayout
        (ParserWithComments.manyWithoutReverse
            (Layout.positivelyIndentedFollowedBy
                (ParserFast.map2
                    (\typeAnnotationResult commentsAfter ->
                        { comments =
                            typeAnnotationResult.comments
                                |> Rope.prependTo commentsAfter
                        , syntax = typeAnnotationResult.syntax
                        }
                    )
                    typeAnnotationNoFnExcludingTypedWithArguments
                    Layout.optimisticLayout
                )
            )
        )
