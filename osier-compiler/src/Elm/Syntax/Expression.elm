{- From stil4m/elm-syntax 7.3.9 (MIT, Copyright (c) 2018 Mats Stijlaart).
Diverged locally: the JSON codecs are pruned by
osier-compiler/selfhost/prune_codecs.py (the parse -> typecheck -> lower
path never serializes the AST). FXUI patch hunk 1 adds the `InsertionValue
(Node Expression)` constructor (the record-INSERTION setter RHS; see
THIRD-PARTY.md).
-}

module Elm.Syntax.Expression exposing
    ( Expression(..), Lambda, LetBlock, LetDeclaration(..), RecordSetter, CaseBlock, Cases, Case, Function, FunctionImplementation, TypedQuoteNode
    , functionRange, isLambda, isLet, isIfElse, isCase, isOperatorApplication
    )

{-| This syntax represents all that you can express in Elm.
Although it is a easy and simple language, you can express a lot! See the `Expression` type for all the things you can express.


## Types

@docs Expression, Lambda, LetBlock, LetDeclaration, RecordSetter, CaseBlock, Cases, Case, Function, FunctionImplementation, TypedQuoteNode


## Functions

@docs functionRange, isLambda, isLet, isIfElse, isCase, isOperatorApplication


-}

import Elm.Syntax.Documentation as Documentation exposing (Documentation)
import Elm.Syntax.Infix as Infix exposing (InfixDirection)
import Elm.Syntax.ModuleName as ModuleName exposing (ModuleName)
import Elm.Syntax.Node as Node exposing (Node(..))
import Elm.Syntax.Pattern as Pattern exposing (Pattern)
import Elm.Syntax.Range exposing (Range)
import IntegerLiteral exposing (IntegerLiteral)
import Elm.Syntax.Signature as Signature exposing (Signature)


{-| Type alias for a full function
-}
type alias Function =
    { documentation : Maybe (Node Documentation)
    , signature : Maybe (Node Signature)
    , declaration : Node FunctionImplementation

    -- THE INSTANCE MARKER (A3 U1): the `given` prefix on a top-level
    -- declaration (`given showInt : Show Int`).  The declaration IS an
    -- instance — the dictionary is the record value the marker's own
    -- implementation names — but what a marker MEANS (which class, which
    -- instance table entry, which argument the resolver inserts) is the
    -- checker's business (A3 U2).  The surface unit only records it; the
    -- parser is the one place that can tell `given x = …` (a marker on `x`)
    -- from `given = …` (a value named `given`), because `given` is a keyword
    -- by POSITION and stays a free identifier everywhere else.
    , isGiven : Bool
    }


{-| Get the full range of a function
-}
functionRange : Function -> Range
functionRange function =
    let
        declarationRange : Range
        declarationRange =
            Node.range function.declaration

        startRange : Range
        startRange =
            case function.documentation of
                Just (Node range _) ->
                    range

                Nothing ->
                    case function.signature of
                        Just (Node range _) ->
                            range

                        Nothing ->
                            declarationRange
    in
    { start = startRange.start
    , end = declarationRange.end
    }


{-| Type alias for a function's implementation
-}
type alias FunctionImplementation =
    { name : Node String
    , arguments : List (Node Pattern)
    , expression : Node Expression
    }


{-| Custom type for all expressions such as:

  - `Unit`: `()`
  - `Application`: `add a b`
  - `OperatorApplication`: `a + b`
  - `FunctionOrValue`: `add` or `True`
  - `IfBlock`: `if a then b else c`
  - `PrefixOperator`: `(+)`
  - `Operator`: `+` (not possible to get in practice)
  - `Integer`: `42`
  - `Hex`: `0x1F`
  - `Floatable`: `42.0`
  - `Negation`: `-a`
  - `Literal`: `"text"`
  - `CharLiteral`: `'a'`
  - `TupledExpression`: `(a, b)` or `(a, b, c)`
  - `ParenthesizedExpression`: `(a)`
  - `LetExpression`: `let a = 4 in a`
  - `CaseExpression`: `case a of` followed by pattern matches
  - `LambdaExpression`: `(\a -> a)`
  - `RecordExpr`: `{ name = "text" }`
  - `ListExpr`: `[ x, y ]`
  - `RecordAccess`: `a.name`
  - `RecordAccessFunction`: `.name`
  - `RecordUpdateExpression`: `{ a | name = "text" }`
  - `GLSLExpression`: `[glsl| ... |]`
  - `HoleExpr`: `_` in expression position — a SYNTHESIS HOLE

`HoleExpr` is Osier-only surface (holesynth U1): the bare underscore in
expression position, whose term the checker must synthesise from context. It is
NOT `SpliceHole` (the typed quote's `.~e.` piece, a different construct that
this node must never be confused with): a `SpliceHole` carries the expression
the splice names, a `HoleExpr` carries nothing. The parser admits exactly the
bare `_` (never `_x`); the checker refuses the node BY NAME until holesynth U2
implements the search, so no `HoleExpr` reaches the lowering.

-}
type Expression
    = UnitExpr
    | Application (List (Node Expression))
    | OperatorApplication String InfixDirection (Node Expression) (Node Expression)
    | FunctionOrValue ModuleName String
    | IfBlock (Node Expression) (Node Expression) (Node Expression)
    | PrefixOperator String
    | Operator String
    | Integer IntegerLiteral
    | Hex IntegerLiteral
    | Floatable Float
    | Negation (Node Expression)
    | Literal String
    | CharLiteral Char
    | TupledExpression (List (Node Expression))
    | ParenthesizedExpression (Node Expression)
    | LetExpression LetBlock
    | CaseExpression CaseBlock
    | LambdaExpression Lambda
    | RecordExpr (List (Node RecordSetter))
    | ListExpr (List (Node Expression))
    | RecordAccess (Node Expression) (Node String)
    | RecordAccessFunction String
    | RecordUpdateExpression (Node String) (List (Node RecordSetter))
    | InsertionValue (Node Expression)
    | GLSLExpression String
    | TypedQuote TypedQuoteNode
    | SpliceHole (Node Expression)

    -- The bare `_` in expression position (holesynth U1): a hole the checker
    -- fills from context, not a `SpliceHole` (which carries its expression).
    | HoleExpr


{-| The TYPED quote `.[ e ].` (TODOS H2): the calculus's `⟦e⟧`.

Unlike H1a's RAW quote (`.< … >.`, a pre-typecheck text desugar into a
`Staging.quote` application), this form keeps the body as a PARSED EXPRESSION
(`body`, whose splice holes are `SpliceHole` nodes) so the checker can type it
at the quote site, and carries the desugared `Staging.quote [ … ]` application
(`desugared`) so the emit is byte-for-byte the raw route's — the lowering is
`desugared`'s, unchanged.

`binder` (L1d U1) is the quote's LABEL BINDER prefix — `.[ .\( lbl ) -> e ].`
carries `Just` the label TERM the binder names (`Label "x"` or a variable), and
the plain form carries `Nothing`. It is SITE CODE (the checker types it, the
walks rewrite it), and the lowering never reads it directly: `desugared`'s
pieces already carry the binder's name, which is what keeps the emitted text
free of Osier-only syntax.
-}
type alias TypedQuoteNode =
    { body : Node Expression
    , desugared : Node Expression
    , binder : Maybe (Node Expression)
    }


{-| Expression for setting a record field
-}
type alias RecordSetter =
    ( Node String, Node Expression )


{-| Expression for a let block
-}
type alias LetBlock =
    { declarations : List (Node LetDeclaration)
    , expression : Node Expression
    }


{-| Union type for all possible declarations in a let block
-}
type LetDeclaration
    = LetFunction Function
    | LetDestructuring (Node Pattern) (Node Expression)


{-| Expression for a lambda
-}
type alias Lambda =
    { args : List (Node Pattern)
    , expression : Node Expression
    }


{-| Expression for a case block
-}
type alias CaseBlock =
    { expression : Node Expression
    , cases : Cases
    }


{-| A case in a case block
-}
type alias Case =
    ( Node Pattern, Node Expression )


{-| Type alias for a list of cases
-}
type alias Cases =
    List Case


{-| Check whether an expression is a lambda-expression
-}
isLambda : Expression -> Bool
isLambda e =
    case e of
        LambdaExpression _ ->
            True

        _ ->
            False


{-| Check whether an expression is a let-expression
-}
isLet : Expression -> Bool
isLet e =
    case e of
        LetExpression _ ->
            True

        _ ->
            False


{-| Check whether an expression is an if-else-expression
-}
isIfElse : Expression -> Bool
isIfElse e =
    case e of
        IfBlock _ _ _ ->
            True

        _ ->
            False


{-| Check whether an expression is a case-expression
-}
isCase : Expression -> Bool
isCase e =
    case e of
        CaseExpression _ ->
            True

        _ ->
            False


{-| Check whether an expression is an operator application expression
-}
isOperatorApplication : Expression -> Bool
isOperatorApplication e =
    case e of
        OperatorApplication _ _ _ _ ->
            True

        _ ->
            False


