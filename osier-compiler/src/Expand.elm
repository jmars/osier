{- THE SOURCE-EXPANSION STEP (handoff expand): rewrite the Osier-only surface
syntax — `let*`, `let+ … and+`, the raw `.< … >.` quote and the typed
`.[ … ].` quote — out of a COPY of `src/`, so real elm 0.19.2 can keep building
`compiler.js` from it while the tree's own sources sit in Osier's grammar.

WHY A REWRITE AND NOT A PRINTER. There is no full Elm printer in this tree (H1a
chose source-slice capture for exactly that reason), so this engine is
RANGE/SOURCE-SLICE based: it parses a module with the project's OWN front end
(`Elm.Parser`), finds the construct sites in the AST, and rebuilds each site's
replacement from the SOURCE SLICES of its sub-nodes plus a few fixed tokens.
Nothing is ever re-printed from the AST.

HOW A SITE IS IDENTIFIED — exactly, with no heuristic. Each of the four
constructs is a PURE PARSE-TIME DESUGAR (`Elm/Parser/Expression.elm:956-1520`),
so the site is the desugared node itself, and it is recognised by BOTH of:

  1. the SOURCE SLICE at the node's range start spells the introducing token
     (`let*`, `let+`, `.<`, `.[`) — a real `andThen` / `map2` / `Staging.quote`
     call can never false-positive, because the slice at a real call's range
     start is that call's own head; and
  2. the AST has the desugared SHAPE (head name, lambda arity, operand count,
     the quote's piece list). A shape the engine does not fully understand is
     NOT expanded — it is left alone and stays plain Elm, which is the safe
     direction: a construct left unexpanded is a loud `elm make` syntax error,
     never a silently wrong rewrite.

WHAT THE REWRITE EMITS (the reverse of the desugar, from slices):

    let* p = e in body      ==>  andThen (\p -> body) e
    let+ a = e1 and+ b = e2 in body  ==>  map2 (\a b -> body) e1 e2
    .< t .~e. u >.          ==>  Staging.quote [ Staging.text "t ", Staging.splice e, Staging.text " u" ]
    .[ t .~e. u ].          ==>  the same `Staging.quote` text (see THE TYPED QUOTE below)

THE TYPED QUOTE `.[ … ].` (H3) NEEDS NO SECOND RENDERING PATH, and no printer.
Its node carries the raw route's DESUGARED half — `Staging.quote [ … ]` built by
the parser from the SAME `QuotePiece` list the raw route builds, the holes being
the body's `SpliceHole`s and the text pieces the source slices between them
(`Elm/Parser/Expression.elm:1407-1498`) — so the site is that application,
matched by the SAME shape test, and rendered by the SAME `Quote` arm. A hole's
expression is an ordinary piece, so a construct INSIDE a hole is expanded by
`renderArg` like any other argument. The text pieces are the PARSER's slices,
never a regex over the body: a `.~`, `].` or `>` inside a string literal in the
body is just bytes of that literal's slice, and is escaped into the emitted
`Staging.text` by `stringLiteral`.

Two consequences worth knowing, both inherited rather than new: the typed route
emits ONE text piece per gap between holes, where the raw scan splits its text
at every `.`/`>` (`Elm/Parser/Expression.elm:1284-1308`) — the two agree byte
for byte only when the delimiters abut the body (`.[x].` vs `.<x>.`), since the
layout just inside the delimiters belongs to neither body's range; and the
body's own TEXT is carried verbatim, so a `let*` written in a template's text
(rather than in a hole) is staged as text, exactly as the raw route carries it.

THE LABEL BINDER `.[ .\( lbl ) -> e ].` (L1d U1) adds NO rendering code either.
The parser BUILDS its pieces around the body's — `Staging.text "(\\"`, the
label's NAME (pure text for a literal `Label "x"`; `Staging.splice lbl` for a
variable binder, since a label value IS its string at run time), `Staging.text
" -> "`, and the closing `)` as the last piece — so a binder quote IS the same
`Staging.quote [ … ]` site with two more pieces, and the residual carries a real
Elm lambda around the raw route's body bytes. The binder node is a CHILD of the
site, so a construct inside the label term is expanded like any other site code.

THE PARENTHESIZATION MATRIX is the correctness-critical half. A replacement is
an APPLICATION (`andThen …`, `map2 …`) or a qualified call (`Staging.quote …`),
so wherever the ORIGINAL construct sat in a function-argument or operator-
operand position the replacement is wrapped in parentheses — otherwise the
application re-associates: `f let* w = Just 3 in w` (which the grammar DOES
admit, MEASURED) must become `f (andThen (\w -> w) (Just 3))`, not
`f andThen (\w -> w) (Just 3)`. The flag is read off the AST PARENT at
collection time (`Wrap` for an Application's non-head argument, an operator
operand, a negation operand or a record-access target; `Top` everywhere a full
expression is expected — a lambda body, an `if` branch, a `case` branch, a list
or record or tuple element, inside parentheses). A construct's parts keep their
own positions in the output (the body becomes the lambda body, the operand
becomes an argument), so a recorded flag is always the flag the new text needs.

NESTING is handled by construction rather than by an edit list: `renderRange`
splices the OUTERMOST sites it contains and each site is rendered from its own
parts, which recurses — so an inner construct is expanded before the text of
the site that contains it exists. That is the innermost-first order the design
asks for, without offset bookkeeping.

BOOTSTRAP FLOOR INVARIANT — STANDING RULE. This module and `ExpandMain.elm` (and
everything in their import graph) must stay INTERSECTION-GRAMMAR FOREVER: plain
Elm only, no `let*`, no `let+`, no `.< … >.`, no `>>`. The expander is what
lifts the two-grammar wall for the REST of `src/`; if it used the syntax it
expands, it could no longer be built without itself (deadlock).

TWO-STEP DISCIPLINE — STANDING RULE. A new Osier-only form lands its parser
support FIRST; `src/` adopts it in a LATER commit. `expand.js` is built from the
previous tree's parser and cannot know a form introduced in the same tree as its
first `src/` use.
-}

module Expand exposing (expand)

import Array exposing (Array)
import Elm.Parser
import Elm.Syntax.Declaration as Declaration exposing (Declaration(..))
import Elm.Syntax.Expression as Expression exposing (Expression(..), LetDeclaration(..))
import Elm.Syntax.Node as Node exposing (Node(..))
import Elm.Syntax.Pattern exposing (Pattern)
import Elm.Syntax.Range as Range exposing (Location, Range)
import Parser exposing (Problem(..))


{-| Expand one module's source.

`Ok src` unchanged BYTE FOR BYTE when the module holds no construct — that is
what makes the landing-time check ("compiler.js built via the expansion is
identical to compiler.js built straight from `src/`") hold while `src/` has no
Osier-only syntax yet.

`Err` carries the front end's own diagnostic, because this engine is a
CONSUMER of the parser: a module the front end refuses is refused here, in the
same words, and the helper dies rather than building a half-expanded tree.
-}
expand : String -> Result String String
expand src =
    case Elm.Parser.parseToFile src of
        Err deadEnds ->
            Err ("parse error " ++ renderDeadEnds deadEnds)

        Ok file ->
            let
                starts : Array Int
                starts =
                    lineStarts src

                sites : List Site
                sites =
                    List.concatMap (declarationSites src starts) file.declarations

                env : Env
                env =
                    { src = src, starts = starts, sites = sites }
            in
            if List.isEmpty sites then
                Ok src

            else
                Ok (renderRange env (wholeRange src) 1)



-- ============================ THE SITE MODEL ============================


{-| One construct site: where it is, what it desugars from, and whether the
replacement has to be parenthesized in its position. -}
type alias Site =
    { start : Location
    , end : Location
    , kind : Kind
    , wrap : Bool
    }


{-| The construct, already decomposed into the parts the rewrite re-emits. Only
fully understood shapes are built here (see `constructKind`), so rendering never
needs a fallback that could silently drop source. -}
type Kind
    = LetStar (Node Pattern) (Node Expression) (Node Expression)
    | LetPlus (Node Pattern) (Node Pattern) (Node Expression) (Node Expression) (Node Expression)
    | Quote (List QuotePart)
    | RenderedQuote (List QuotePart)


type QuotePart
    = TextPart String
    | SplicePart (Node Expression)


{-| Where an expression sits, as far as parenthesization is concerned. -}
type Ctx
    = Top
    | Wrap


type alias Env =
    { src : String
    , starts : Array Int
    , sites : List Site
    }



-- ============================ COLLECTION ============================


declarationSites : String -> Array Int -> Node Declaration -> List Site
declarationSites src starts (Node _ decl) =
    case decl of
        FunctionDeclaration fn ->
            expressionSites src starts Top (fn.declaration |> Node.value |> .expression)

        Destructuring _ expr ->
            expressionSites src starts Top expr

        AliasDeclaration _ ->
            []

        CustomTypeDeclaration _ ->
            []

        PortDeclaration _ ->
            []

        InfixDeclaration _ ->
            []


{-| Collect every site in one expression, recording the parent context of each
so the render step knows which ones need parentheses. -}
expressionSites : String -> Array Int -> Ctx -> Node Expression -> List Site
expressionSites src starts ctx ((Node range expr) as node) =
    let
        here : List Site
        here =
            case constructKind src starts node of
                Just kind ->
                    [ { start = range.start, end = range.end, kind = kind, wrap = ctx == Wrap } ]

                Nothing ->
                    []
    in
    here ++ List.concatMap (\( childCtx, child ) -> expressionSites src starts childCtx child) (children expr)


{-| The sub-expressions of an expression, each with the context its position
imposes. `Top` = a full expression is expected there (no parentheses needed);
`Wrap` = the position needs an atom, so a replacement that is an application
must be parenthesized.
-}
children : Expression -> List ( Ctx, Node Expression )
children expr =
    case expr of
        Application [] ->
            []

        Application (head :: args) ->
            ( Top, head ) :: List.map (\arg -> ( Wrap, arg )) args

        OperatorApplication _ _ left right ->
            [ ( Wrap, left ), ( Wrap, right ) ]

        IfBlock condition ifTrue ifFalse ->
            [ ( Top, condition ), ( Top, ifTrue ), ( Top, ifFalse ) ]

        Negation inner ->
            [ ( Wrap, inner ) ]

        LambdaExpression lambda ->
            [ ( Top, lambda.expression ) ]

        LetExpression block ->
            List.concatMap letDeclarationChildren block.declarations
                ++ [ ( Top, block.expression ) ]

        CaseExpression block ->
            ( Top, block.expression )
                :: List.map (\( _, body ) -> ( Top, body )) block.cases

        TupledExpression items ->
            List.map (\item -> ( Top, item )) items

        ListExpr items ->
            List.map (\item -> ( Top, item )) items

        RecordExpr setters ->
            List.map (\(Node _ ( _, value )) -> ( Top, value )) setters

        RecordUpdateExpression _ setters ->
            List.map (\(Node _ ( _, value )) -> ( Top, value )) setters

        RecordAccess inner _ ->
            -- `.field` binds tighter than application, so a replacement in the
            -- record position must be parenthesized (`(andThen …).field`).
            [ ( Wrap, inner ) ]

        ParenthesizedExpression inner ->
            [ ( Top, inner ) ]

        InsertionValue inner ->
            [ ( Top, inner ) ]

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

        TypedQuote quote ->
            -- H3: the typed site renders from the parser's PIECES (see
            -- `constructKind`), so the body's own text is never re-rendered —
            -- it is the `Staging.text` slice the raw route would have carried.
            -- Descending is still load-bearing: a construct inside a HOLE is a
            -- piece rendered by `renderArg`, and its site is collected here.
            -- L1d U1: a LABEL BINDER is site code the parser kept on the node,
            -- and its name is one of the pieces, so it is a child too.
            case quote.binder of
                Just binder ->
                    [ ( Top, binder ), ( Top, quote.body ) ]

                Nothing ->
                    [ ( Top, quote.body ) ]

        SpliceHole inner ->
            [ ( Top, inner ) ]

        -- holesynth U1: a synthesis hole has no expression children, and `src/`
        -- never spells one (the two-grammar rule), so the arm is only here to
        -- keep the walk total.
        HoleExpr ->
            []


letDeclarationChildren : Node LetDeclaration -> List ( Ctx, Node Expression )
letDeclarationChildren (Node _ decl) =
    case decl of
        LetFunction fn ->
            [ ( Top, fn.declaration |> Node.value |> .expression ) ]

        LetDestructuring _ expr ->
            [ ( Top, expr ) ]


{-| Recognise a construct site. Both halves are required — the introducing token
in the SOURCE at the node's start, and the desugared SHAPE in the AST — so a
hand-written `andThen` / `Staging.quote` call can never be mistaken for one.
-}
constructKind : String -> Array Int -> Node Expression -> Maybe Kind
constructKind src starts (Node range expr) =
    case expr of
        Application nodes ->
            case ( tokenAt src starts range.start, nodes ) of
                ( Just "let*", [ head, lambda, operand ] ) ->
                    case lambdaParts lambda of
                        Just ( [ binder ], body ) ->
                            if isUnqualified "andThen" head then
                                Just (LetStar binder body operand)

                            else
                                Nothing

                        _ ->
                            Nothing

                ( Just "let+", [ head, lambda, first, second ] ) ->
                    case lambdaParts lambda of
                        Just ( [ a, b ], body ) ->
                            if isUnqualified "map2" head then
                                Just (LetPlus a b body first second)

                            else
                                Nothing

                        _ ->
                            Nothing

                ( Just ".<", _ ) ->
                    quoteKind False expr

                _ ->
                    Nothing

        TypedQuote quote ->
            -- H3: the typed quote's desugared half IS the raw route's
            -- `Staging.quote [ … ]` application (the parser builds it from the
            -- same pieces), WRAPPED in the raw lib's observer `Staging.render`
            -- — so it passes the SAME shape test one level in and renders with
            -- that wrap. The source token at the node's start is `.[`, which no
            -- real Elm expression spells, so the token half of the discipline
            -- holds here too.
            case tokenAt src starts range.start of
                Just ".[" ->
                    renderedQuoteKind (Node.value quote.desugared)

                _ ->
                    Nothing

        _ ->
            Nothing


{-| The `Staging.quote [ … ]` application BOTH quote spellings desugar to, as a
`Quote` site — head qualified, one argument, and that argument a well-formed
piece list. Shared so the typed route cannot drift from the raw one: it is the
same match, hence the same rendering. `typed` decides how a SPLICE piece is
read: only the typed route's parser lifts its value through `Staging.text`.
-}
quoteKind : Bool -> Expression -> Maybe Kind
quoteKind typed expr =
    case expr of
        Application [ head, pieces ] ->
            case quoteParts typed pieces of
                Just parts ->
                    if isQualified [ "Staging" ] "quote" head then
                        Just (Quote parts)

                    else
                        Nothing

                Nothing ->
                    Nothing

        _ ->
            Nothing


{-| The TYPED route's desugared node: `Staging.render (Staging.quote [ … ])` —
the raw `Quote` site one level in, under the raw lib's observer. A separate
`Kind` from the raw spelling on purpose: the wrap must not leak into a `.<`
template's rendering, which would move every raw expand golden.
-}
renderedQuoteKind : Expression -> Maybe Kind
renderedQuoteKind expr =
    case expr of
        Application [ head, inner ] ->
            if isQualified [ "Staging" ] "render" head then
                case quoteKind True (Node.value inner) of
                    Just (Quote parts) ->
                        Just (RenderedQuote parts)

                    _ ->
                        Nothing

            else
                Nothing

        _ ->
            Nothing


{-| The introducing token at a location, when the source there spells one of the
constructs. Read from the SOURCE, so identification never depends on a
synthesized node's own (keyword-shaped) range.
-}
tokenAt : String -> Array Int -> Location -> Maybe String
tokenAt src starts loc =
    let
        offset : Int
        offset =
            offsetOf starts loc

        head : String
        head =
            ByteString.slice offset (offset + 4) src
    in
    if ByteString.startsWith "let*" head then
        Just "let*"

    else if ByteString.startsWith "let+" head then
        Just "let+"

    else if ByteString.startsWith ".<" head then
        Just ".<"

    else if ByteString.startsWith ".[" head then
        Just ".["

    else
        Nothing


isUnqualified : String -> Node Expression -> Bool
isUnqualified name (Node _ expr) =
    case expr of
        FunctionOrValue [] actual ->
            actual == name

        _ ->
            False


isQualified : List String -> String -> Node Expression -> Bool
isQualified moduleName name (Node _ expr) =
    case expr of
        FunctionOrValue actualModule actualName ->
            actualModule == moduleName && actualName == name

        _ ->
            False


lambdaParts : Node Expression -> Maybe ( List (Node Pattern), Node Expression )
lambdaParts (Node _ expr) =
    case expr of
        LambdaExpression lambda ->
            Just ( lambda.args, lambda.expression )

        _ ->
            Nothing


quoteParts : Bool -> Node Expression -> Maybe (List QuotePart)
quoteParts typed (Node _ expr) =
    case expr of
        ListExpr pieces ->
            List.foldr (quotePart typed) (Just []) pieces

        _ ->
            Nothing


quotePart : Bool -> Node Expression -> Maybe (List QuotePart) -> Maybe (List QuotePart)
quotePart typed (Node _ expr) rest =
    case expr of
        Application [ head, arg ] ->
            case ( Node.value head, Node.value arg ) of
                ( FunctionOrValue [ "Staging" ] "text", Literal text ) ->
                    Maybe.map (\parts -> TextPart text :: parts) rest

                ( FunctionOrValue [ "Staging" ] "splice", _ ) ->
                    Maybe.map
                        (\parts ->
                            SplicePart
                                (if typed then
                                    liftedPiece arg

                                 else
                                    arg
                                )
                                :: parts
                        )
                        rest

                _ ->
                    Nothing

        _ ->
            Nothing


{-| A TYPED splice's value is a typed `Code` — a bare String at run time — so the
parser hands it to the raw `splice` through `Staging.text`; the piece's
expression is the value INSIDE that lift, which is the node whose source range
the renderer must print (the lift's own range is the whole `.~e.` span, which is
not an expression). The lift itself is re-emitted by `renderPart`'s typed arm, so
the expansion and the desugared node are the same program.

A RAW splice is read exactly as written: the parser does not lift it, so a
`Staging.text` the author wrote there is the piece's own expression and prints
as written (`Staging.splice (Staging.text e)`), matching the desugared node.
-}
liftedPiece : Node Expression -> Node Expression
liftedPiece arg =
    case Node.value arg of
        Application [ head, inner ] ->
            case Node.value head of
                FunctionOrValue [ "Staging" ] "text" ->
                    inner

                _ ->
                    arg

        _ ->
            arg



-- ============================ RENDERING ============================


{-| The expanded text of a source range, emitted with its first character at
output column `col`: the range's slice, with the OUTERMOST construct sites it
contains replaced by their expansions.

`col` is what makes a MULTI-LINE part survive: a slice carries the columns it
had in the original source, so every chunk is re-indented by the difference
between the column it is emitted at and the column it came from. Without that,
`let* n =\n    compute\n        x` would emit its continuation lines at their
old columns, under a head that moved right, and the layout would re-associate
or fail to parse.
-}
renderRange : Env -> Range -> Int -> String
renderRange env range col =
    splice env
        range.start
        range.end
        (List.sortBy (\site -> offsetOf env.starts site.start) (outermost env.sites range))
        col
        (col - range.start.column)


{-| The range's text, spliced around its topmost sites.

`col` is where the range's first character lands (it places each replacement);
`delta` is how far the whole range moved (it re-indents every chunk, including
the chunks BETWEEN two sites, because they are continuations of the same
expression). The two are not the same number: after a replacement the rest of
that line sits at a different column, while the following LINES keep the
range's one shift.
-}
splice : Env -> Location -> Location -> List Site -> Int -> Int -> String
splice env fromLoc toLoc sites col delta =
    case sites of
        [] ->
            reindent delta (sliceLocations env fromLoc toLoc)

        site :: rest ->
            let
                before : String
                before =
                    reindent delta (sliceLocations env fromLoc site.start)

                beforeCol : Int
                beforeCol =
                    nextCol col before

                replacement : String
                replacement =
                    wrapText site.wrap (renderKind env site.kind beforeCol)
            in
            before ++ replacement ++ splice env site.end toLoc rest (nextCol beforeCol replacement) delta


{-| The sites a range contains that no other contained site contains: the ones
whose replacement text has to be produced at this level. A site EQUAL to the
range counts (a `let*` chain's body IS the next construct), which is why the
test is containment, not strict containment.
-}
outermost : List Site -> Range -> List Site
outermost sites range =
    let
        inside : List Site
        inside =
            List.filter (\site -> contains range site.start site.end) sites
    in
    List.filter
        (\site ->
            not (List.any (\other -> strictlyContains other site) inside)
        )
        inside


contains : Range -> Location -> Location -> Bool
contains range start end =
    Range.compareLocations range.start start /= GT && Range.compareLocations end range.end /= GT


strictlyContains : Site -> Site -> Bool
strictlyContains other site =
    contains { start = other.start, end = other.end } site.start site.end
        && not (other.start == site.start && other.end == site.end)


siteAt : Env -> Range -> Maybe Site
siteAt env range =
    List.filter (\site -> site.start == range.start && site.end == range.end) env.sites
        |> List.head


{-| One construct's replacement text, emitted with its first character at
output column `col`.
-}
renderKind : Env -> Kind -> Int -> String
renderKind env kind col =
    case kind of
        LetStar binder body operand ->
            let
                afterBinder : String
                afterBinder =
                    "andThen (\\" ++ sliceRange env (Node.range binder) ++ " -> "

                afterBody : String
                afterBody =
                    afterBinder ++ renderRange env (Node.range body) (nextCol col afterBinder) ++ ") "
            in
            afterBody ++ renderArg env operand (nextCol col afterBody)

        LetPlus first second body firstOperand secondOperand ->
            let
                afterBinders : String
                afterBinders =
                    "map2 (\\"
                        ++ sliceRange env (Node.range first)
                        ++ " "
                        ++ sliceRange env (Node.range second)
                        ++ " -> "

                afterBody : String
                afterBody =
                    afterBinders ++ renderRange env (Node.range body) (nextCol col afterBinders) ++ ") "

                afterFirst : String
                afterFirst =
                    afterBody ++ renderArg env firstOperand (nextCol col afterBody) ++ " "
            in
            afterFirst ++ renderArg env secondOperand (nextCol col afterFirst)

        Quote parts ->
            let
                head : String
                head =
                    "Staging.quote [ "
            in
            head ++ renderParts env False parts (nextCol col head) ++ " ]"

        RenderedQuote parts ->
            let
                head : String
                head =
                    "Staging.render (Staging.quote [ "
            in
            head ++ renderParts env True parts (nextCol col head) ++ " ])"


{-| `typed` is the typed route's splice spelling: its splice value is a TYPED
`Code` (a bare string at run time), so the piece lifts it through
`Staging.text` — the same lift the parser's desugared node carries, so the
expansion and the lowering are the same program (§7 ii).
-}
renderParts : Env -> Bool -> List QuotePart -> Int -> String
renderParts env typed parts col =
    case parts of
        [] ->
            ""

        [ part ] ->
            renderPart env typed part col

        part :: rest ->
            let
                here : String
                here =
                    renderPart env typed part col
            in
            here ++ ", " ++ renderParts env typed rest (nextCol col (here ++ ", "))


renderPart : Env -> Bool -> QuotePart -> Int -> String
renderPart env typed part col =
    case part of
        TextPart text ->
            "Staging.text " ++ stringLiteral text

        SplicePart expr ->
            if typed then
                "Staging.splice (Staging.text " ++ renderArg env expr (col + 29) ++ ")"

            else
                "Staging.splice " ++ renderArg env expr (col + 15)


{-| A node in FUNCTION-ARGUMENT position: a construct's operand, a splice's
expression. Anything whose text does not begin with an atom is parenthesized, or
the application it now sits in re-associates (`andThen (\\p -> p) Just 1` would
apply `andThen` to three arguments).
-}
renderArg : Env -> Node Expression -> Int -> String
renderArg env node col =
    if isAtomic (Node.value node) then
        renderNodeAt env node col

    else
        "(" ++ renderNodeAt env node (col + 1) ++ ")"


{-| One node's text, emitted with its first character at output column `col`.
-}
renderNodeAt : Env -> Node Expression -> Int -> String
renderNodeAt env (Node range _) col =
    case siteAt env range of
        Just site ->
            renderKind env site.kind col

        Nothing ->
            renderRange env range col


{-| Does this expression's own text begin with an atom (a token that needs no
parentheses as a function argument)? Structural, not textual: the answer is read
off the AST the front end built.
-}
isAtomic : Expression -> Bool
isAtomic expr =
    case expr of
        UnitExpr ->
            True

        FunctionOrValue _ _ ->
            True

        Integer _ ->
            True

        Hex _ ->
            True

        Floatable _ ->
            True

        Literal _ ->
            True

        CharLiteral _ ->
            True

        TupledExpression _ ->
            True

        ListExpr _ ->
            True

        RecordExpr _ ->
            True

        RecordUpdateExpression _ _ ->
            True

        ParenthesizedExpression _ ->
            True

        RecordAccessFunction _ ->
            True

        PrefixOperator _ ->
            True

        GLSLExpression _ ->
            True

        SpliceHole _ ->
            False

        TypedQuote _ ->
            False

        RecordAccess inner _ ->
            isAtomic (Node.value inner)

        InsertionValue _ ->
            False

        Application _ ->
            False

        OperatorApplication _ _ _ _ ->
            False

        IfBlock _ _ _ ->
            False

        Negation _ ->
            False

        LetExpression _ ->
            False

        CaseExpression _ ->
            False

        LambdaExpression _ ->
            False

        Operator _ ->
            False

        -- holesynth U1: a hole is never a rendered piece (`src/` never spells
        -- one), so it is not atomic; the arm keeps `isAtomic` total.
        HoleExpr ->
            False


wrapText : Bool -> String -> String
wrapText wrap text =
    if wrap then
        "(" ++ text ++ ")"

    else
        text


sliceRange : Env -> Range -> String
sliceRange env range =
    sliceLocations env range.start range.end


sliceLocations : Env -> Location -> Location -> String
sliceLocations env from to =
    ByteString.slice (offsetOf env.starts from) (offsetOf env.starts to) env.src


{-| Move a source chunk from the column it came from to the column it is being
written at: the FIRST line is already placed by the caller, every later line is
shifted by the same difference, so the chunk's internal layout is preserved
exactly. A shift left is clamped at the chunk's own indentation, which can only
leave a continuation line MORE indented than it was — the safe direction.
-}
reindent : Int -> String -> String
reindent delta text =
    if delta == 0 then
        text

    else
        case ByteString.split "\n" text of
            [] ->
                text

            first :: rest ->
                ByteString.join "\n" (first :: List.map (shiftLine delta) rest)


shiftLine : Int -> String -> String
shiftLine delta line =
    if ByteString.isEmpty line then
        line

    else if delta > 0 then
        ByteString.repeat delta " " ++ line

    else
        dropLeading -delta line


{-| Remove up to `n` leading spaces — the clamped half of a shift left.
-}
dropLeading : Int -> String -> String
dropLeading n line =
    if n <= 0 || not (ByteString.startsWith " " line) then
        line

    else
        dropLeading (n - 1) (ByteString.dropLeft 1 line)


{-| The output column at which the character AFTER `text` sits, given that the
text started at column `col`.
-}
nextCol : Int -> String -> Int
nextCol col text =
    if ByteString.contains "\n" text then
        lastLineLength text + 1

    else
        col + ByteString.length text


lastLineLength : String -> Int
lastLineLength text =
    ByteString.length (Maybe.withDefault "" (List.head (List.reverse (ByteString.split "\n" text))))


{-| A raw quoted-text chunk as an Elm string literal: the only characters that
have to change are the quote, the backslash and the three whitespace escapes.
Everything else is written through, so non-ASCII text stays readable source.
-}
stringLiteral : String -> String
stringLiteral text =
    "\"" ++ ByteString.concat (List.map escapeChar (ByteString.toList text)) ++ "\""


escapeChar : Char -> String
escapeChar char =
    case char of
        '"' ->
            "\\\""

        '\\' ->
            "\\\\"

        '\n' ->
            "\\n"

        '\r' ->
            "\\r"

        '\t' ->
            "\\t"

        _ ->
            ByteString.fromChar char



-- ============================ OFFSETS ============================


{-| Offset of each 1-based row's first character, plus a sentinel for the row
past the last line (which is where a whole-file range ends).
-}
lineStarts : String -> Array Int
lineStarts src =
    let
        step : String -> ( List Int, Int ) -> ( List Int, Int )
        step line ( acc, offset ) =
            ( offset :: acc, offset + ByteString.length line + 1 )

        ( reversed, _ ) =
            List.foldl step ( [], 0 ) (ByteString.split "\n" src)
    in
    Array.fromList (List.reverse (ByteString.length src :: reversed))


offsetOf : Array Int -> Location -> Int
offsetOf starts loc =
    Maybe.withDefault 0 (Array.get (loc.row - 1) starts) + loc.column - 1


wholeRange : String -> Range
wholeRange src =
    { start = { row = 1, column = 1 }
    , end = { row = List.length (ByteString.split "\n" src) + 1, column = 1 }
    }



-- ============================ DIAGNOSTICS ============================


{-| The front end's own first refusal, in words a reader can act on. The
`Parser.Problem` ctor set is spelled out here rather than shared with
`Mid.Module.parseErrorText`, so the expander's import graph stays small (it must
build before the compiler it helps build).
-}
renderDeadEnds : List Parser.DeadEnd -> String
renderDeadEnds deadEnds =
    case deadEnds of
        first :: _ ->
            "at row "
                ++ ByteString.fromInt first.row
                ++ " column "
                ++ ByteString.fromInt first.col
                ++ ": "
                ++ problemText first.problem

        [] ->
            ""


problemText : Problem -> String
problemText problem =
    case problem of
        Expecting text ->
            "expecting " ++ text

        ExpectingInt ->
            "expecting an Int"

        ExpectingHex ->
            "expecting a hexadecimal literal"

        ExpectingOctal ->
            "expecting an octal literal"

        ExpectingBinary ->
            "expecting a binary literal"

        ExpectingFloat ->
            "expecting a Float"

        ExpectingNumber ->
            "expecting a number"

        ExpectingVariable ->
            "expecting a variable name"

        ExpectingSymbol symbol ->
            "expecting " ++ symbol

        ExpectingKeyword keyword ->
            "expecting the keyword `" ++ keyword ++ "`"

        ExpectingEnd ->
            "expecting the end of the input"

        UnexpectedChar ->
            "unexpected character"

        Problem text ->
            text

        BadRepeat ->
            "bad repeat"
