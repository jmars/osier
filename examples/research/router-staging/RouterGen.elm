module RouterGen exposing (emit)

-- ROUTERGEN U2 — THE GENERATOR: the dispatch module as STAGED TEXT.
--
-- ONE stage-1 function, `emit : String`, walks the route list in Routes.routes
-- and the checker's own hole report in M1Types.typesJson and answers the text of
-- `module RouterEmit`.  The `--stage` hook writes that text as a module, and the
-- compiler RE-PARSES AND RE-TYPECHECKS it against the handlers before it is
-- compiled — the LinksGen shape one level up: there the generated value was a
-- record of URL builders, here it is the router itself.
--
-- THE TWO INPUTS, and why there are exactly two:
--
--   (a) `Routes.routes` — the route list as a VALUE: each route's label, its
--       path segments (literals plus typed params) and its handler name.
--   (b) `M1Types.typesJson` — M1's report, as TEXT: for every handler whose
--       request type is an annotation hole, the CLOSED RECORD the checker
--       inferred (`{"name": "App.handleUser", "type": "{id:Int}", …}`).  It is
--       the record, not the function's scheme, and it is the only producer of
--       the request contract the dispatch is generated against.
--
-- The two arrive in DIFFERENT invocations (MEASURED, docs/staging.md:378-386):
-- M1Types.elm is written after stage 1 has already typechecked its source list,
-- so importing it in the same invocation is refused (`unknown name:
-- M1Types.typesJson`).  Invocation 1 compiles the app with OSIER_TYPES_OUT=1 and
-- writes `$S1/M1Types.elm`; invocation 2 runs THIS module over it.
--
-- WHAT IS CHECKED AT STAGE 1 (each a named refusal, and each fail-able again at
-- stage 2 — that second door is the licence):
--
--   * the handler's record is found at all: a route WITH params whose handler
--     has no reported hole is `router: no reported hole for handler <h>`;
--   * every reported field type is one the dispatch can build (`Int`, `String`):
--     anything else is `router: unsupported request field type <t>`;
--   * the route's params EQUAL the reported record — same names, same rendered
--     types (`PInt` is `Int`, `PStr` is `String`) — else
--     `router: route params do not match the reported record of <h>`.
--
-- HOW A REFUSAL SURFACES (MEASURED): `emit` answers the sentence ITSELF, with no
-- `module` header, so the hook refuses to write a module and the build stops at
-- STAGE 1 (`err --stage: the text RouterGen.emit emitted declares no `module
-- <Name>` header, so it cannot be written as a module`); stage 2 never runs.  A
-- String-returning generator cannot raise a message of its own through the
-- hook — the hook's channel carries the compiler's or the interpreter's words,
-- not the generator's — so the sentence is the generator's ANSWER and the hook's
-- message is what a caller reads.  What the licence needs is what this gives:
-- no module is emitted, and the build stops before anything is compiled.
--
-- A STATIC route (no params) has no request record and no hole at all: a hole
-- whose body demands no field is refused (`an annotation hole `_` is not
-- determined by its definition's demands`, MEASURED in U1), so its handler is an
-- ordinary value and the generated dispatch calls it with NO argument.  The
-- "no reported hole" refusal therefore applies to param'd routes only.
--
-- THE IMPORT MODULE comes from the report's first entry (`App.handleUser` ->
-- `App`): every handler is exposed from that one module.  A static route's
-- handler has no entry of its own, so it is imported from that same module —
-- v1's route list is one app, and a wrong module is refused at stage 2 by
-- `unknown name` (the licence), not silently.
--
-- RESERVED NAMES: the generated module defines `route`, `table`, `splitPath`,
-- `pathSegment` and `toInt` (FIVE, not four — `pathSegment` is splitPath's own
-- helper and was the one the first version of this guard missed), so a route
-- label, a param name or a handler name equal to one of them is refused here
-- (`router: reserved name <n>`) rather than left to a confusing stage-2
-- collision.
--
-- DETERMINISM: everything below is a pure function of (routes, typesJson) — no
-- clock, no environment, no file read — so two runs write byte-identical text.
--
-- THE EMIT IS A RAW TEMPLATE (`.< … >.`, Staging's text surface): the module's
-- skeleton is literal text and the four computed blocks (the import line, the
-- case arms, the table's type and its body) are splices.  Names-as-text go
-- through the raw layer only — a computed string cannot enter a typed quote,
-- whose text is its source slice (LinksGen's measured lesson) — and their
-- licence is the stage-1 equality check above PLUS the stage-2 re-check.

import M1Types exposing (typesJson)
import Routes exposing (Lit, PInt, PStr, PType, Param, Route, Seg, routes)
import Staging exposing (Code)


-- ============================ THE INPUTS ============================


type alias Entry =
    { name : String
    , ty : String
    }


type alias Field =
    { fname : String
    , ftype : String
    }


type alias Matched =
    { label : String
    , segs : List Seg
    , handler : String
    , entry : Maybe Entry
    }


-- The report's entries, in the order they appear.
entries : List Entry
entries =
    parseEntries typesJson


-- The module every handler is imported from (the report's first entry), and ""
-- when the report is empty.
moduleName : String
moduleName =
    case entries of
        e :: _ ->
            moduleOf e.name

        [] ->
            ""


-- One record per route: its label, its segments, its handler, and the report
-- entry the handler's hole closed into (Nothing for a static route, and Nothing
-- for a param'd route whose handler reported no hole — the refusal below tells
-- those apart by looking at the params).
matched : List Matched
matched =
    List.map (matchRoute entries) routes


matchRoute : List Entry -> Route -> Matched
matchRoute es r =
    case r of
        Route label segs handler ->
            { label = label
            , segs = segs
            , handler = handler
            , entry = findEntry handler es
            }


findEntry : String -> List Entry -> Maybe Entry
findEntry handler es =
    case es of
        [] ->
            Nothing

        e :: rest ->
            if functionOf e.name == handler then
                Just e

            else
                findEntry handler rest


-- `App.handleUser` -> "App" / "handleUser", split at the FIRST dot (module names
-- cannot contain dots in this tree).
moduleOf : String -> String
moduleOf name =
    case cutAt "." name of
        ( m, _ ) ->
            m


functionOf : String -> String
functionOf name =
    case cutAt "." name of
        ( _, Just fn ) ->
            fn

        ( _, Nothing ) ->
            ""


-- ============================ THE CHECKS ============================


-- The first refusal, or Nothing when every route agrees with the report.
refusal : Maybe String
refusal =
    if moduleName == "" then
        Just "router: the report names no handler, so there is no module to import"

    else
        firstRefusal matched


firstRefusal : List Matched -> Maybe String
firstRefusal ms =
    case ms of
        [] ->
            Nothing

        m :: rest ->
            case routeRefusal m of
                Just msg ->
                    Just msg

                Nothing ->
                    firstRefusal rest


routeRefusal : Matched -> Maybe String
routeRefusal m =
    case reservedName m of
        Just msg ->
            Just msg

        Nothing ->
            case paramsOf m.segs of
                [] ->
                    Nothing

                ps ->
                    case m.entry of
                        Nothing ->
                            Just ("router: no reported hole for handler " ++ m.handler)

                        Just e ->
                            case unsupportedType (fieldsOf e.ty) of
                                Just t ->
                                    Just ("router: unsupported request field type " ++ t)

                                Nothing ->
                                    if sameFields ps (fieldsOf e.ty) then
                                        Nothing

                                    else
                                        Just ("router: route params do not match the reported record of " ++ m.handler)


-- A label, a param or a handler equal to one of the generated module's own FIVE
-- definitions (`route`, `table`, `splitPath`, `pathSegment`, `toInt`) would
-- collide with it; the message names which.
reservedName : Matched -> Maybe String
reservedName m =
    case reservedIn m.label of
        Just n ->
            Just ("router: reserved name " ++ n)

        Nothing ->
            case reservedIn m.handler of
                Just n ->
                    Just ("router: reserved name " ++ n)

                Nothing ->
                    firstReserved (paramNames m.segs)


firstReserved : List String -> Maybe String
firstReserved ns =
    case ns of
        [] ->
            Nothing

        n :: rest ->
            case reservedIn n of
                Just hit ->
                    Just ("router: reserved name " ++ hit)

                Nothing ->
                    firstReserved rest


reservedIn : String -> Maybe String
reservedIn n =
    if n == "route" then
        Just n

    else if n == "table" then
        Just n

    else if n == "splitPath" then
        Just n

    else if n == "pathSegment" then
        Just n

    else if n == "toInt" then
        Just n

    else
        Nothing


-- `Int` and `String` are the two field types the dispatch can build (a `toInt`
-- and the segment itself).  Anything else is refused with the report's own
-- rendering, so the message names what the checker actually said.
unsupportedType : List Field -> Maybe String
unsupportedType fs =
    case fs of
        [] ->
            Nothing

        f :: rest ->
            if f.ftype == "Int" then
                unsupportedType rest

            else if f.ftype == "String" then
                unsupportedType rest

            else
                Just f.ftype


-- The route's params against the record: same length, every param found, and
-- its rendered type equal to the report's.
sameFields : List ( String, PType ) -> List Field -> Bool
sameFields ps fs =
    if List.length ps == List.length fs then
        allParams ps fs

    else
        False


allParams : List ( String, PType ) -> List Field -> Bool
allParams ps fs =
    case ps of
        [] ->
            True

        p :: rest ->
            if paramFound p fs then
                allParams rest fs

            else
                False


paramFound : ( String, PType ) -> List Field -> Bool
paramFound p fs =
    case p of
        ( nm, pt ) ->
            case findField nm fs of
                Nothing ->
                    False

                Just f ->
                    f.ftype == renderedType pt


findField : String -> List Field -> Maybe Field
findField nm fs =
    case fs of
        [] ->
            Nothing

        f :: rest ->
            if f.fname == nm then
                Just f

            else
                findField nm rest


renderedType : PType -> String
renderedType pt =
    case pt of
        PInt ->
            "Int"

        PStr ->
            "String"


paramsOf : List Seg -> List ( String, PType )
paramsOf segs =
    List.filterMap paramOf segs


paramOf : Seg -> Maybe ( String, PType )
paramOf seg =
    case seg of
        Lit _ ->
            Nothing

        Param nm pt ->
            Just ( nm, pt )


-- ============================ THE REPORT'S TEXT ============================
--
-- The report's bytes are pinned by the `router_types` row: 2-space pretty JSON,
-- and the TYPE string has NO spaces (`{id:Int}`, `{user:String, role:String}` —
-- the checker's own renderer).  So the parse is: find `"name"` / `"type"`, read
-- the quoted string, and split the type on `,` and the first `:`.  A shape
-- change reds `router_types` and must move this parser in the same unit.


parseEntries : String -> List Entry
parseEntries s =
    case afterKey "name" s of
        Nothing ->
            []

        Just r1 ->
            case readQuoted r1 of
                Nothing ->
                    []

                Just ( nm, rest1 ) ->
                    case afterKey "type" rest1 of
                        Nothing ->
                            []

                        Just r2 ->
                            case readQuoted r2 of
                                Nothing ->
                                    []

                                Just ( ty, rest2 ) ->
                                    { name = nm, ty = ty } :: parseEntries rest2


-- The rest of the text after `"<key>"` and the `:` and whitespace that follow.
afterKey : String -> String -> Maybe String
afterKey key s =
    case findAfter ("\"" ++ key ++ "\"") s of
        Nothing ->
            Nothing

        Just rest ->
            Just (skipSeparators rest)


skipSeparators : String -> String
skipSeparators s =
    if String.startsWith ":" s then
        skipSeparators (String.dropLeft 1 s)

    else if String.startsWith " " s then
        skipSeparators (String.dropLeft 1 s)

    else if String.startsWith "\n" s then
        skipSeparators (String.dropLeft 1 s)

    else if String.startsWith "\r" s then
        skipSeparators (String.dropLeft 1 s)

    else if String.startsWith "\t" s then
        skipSeparators (String.dropLeft 1 s)

    else
        s


findAfter : String -> String -> Maybe String
findAfter needle s =
    if String.startsWith needle s then
        Just (String.dropLeft (String.length needle) s)

    else if String.isEmpty s then
        Nothing

    else
        findAfter needle (String.dropLeft 1 s)


-- A JSON string literal at the head of `s`, as (content, rest after the closing
-- quote).  Only `\"` and `\\` can occur in the report's own strings (the names
-- are `Module.fn` and the types are rendered records), and both are handled.
readQuoted : String -> Maybe ( String, String )
readQuoted s =
    if String.startsWith "\"" s then
        readChars (String.dropLeft 1 s) ""

    else
        Nothing


readChars : String -> String -> Maybe ( String, String )
readChars s acc =
    if String.isEmpty s then
        Nothing

    else if String.startsWith "\\" s then
        case unescape (String.dropLeft 1 s) of
            Nothing ->
                Nothing

            Just ( c, rest ) ->
                readChars rest (acc ++ c)

    else if String.startsWith "\"" s then
        Just ( acc, String.dropLeft 1 s )

    else
        readChars (String.dropLeft 1 s) (acc ++ String.slice 0 1 s)


unescape : String -> Maybe ( String, String )
unescape s =
    if String.startsWith "\"" s then
        Just ( "\"", String.dropLeft 1 s )

    else if String.startsWith "\\" s then
        Just ( "\\", String.dropLeft 1 s )

    else if String.startsWith "n" s then
        Just ( "\n", String.dropLeft 1 s )

    else if String.startsWith "r" s then
        Just ( "\r", String.dropLeft 1 s )

    else if String.startsWith "t" s then
        Just ( "\t", String.dropLeft 1 s )

    else if String.startsWith "/" s then
        Just ( "/", String.dropLeft 1 s )

    else
        Nothing


-- `{id:Int}` -> [ { fname = "id", ftype = "Int" } ].  The empty record cannot
-- occur (a hole demanding no field is refused), so `{}` answers [].
fieldsOf : String -> List Field
fieldsOf ty =
    if String.startsWith "{" ty && String.endsWith "}" ty then
        fieldsFrom (String.slice 1 (String.length ty - 1) ty)

    else
        []


fieldsFrom : String -> List Field
fieldsFrom inner =
    if inner == "" then
        []

    else
        List.map fieldOf (splitOn "," inner)


fieldOf : String -> Field
fieldOf part =
    case cutAt ":" part of
        ( nm, Just tv ) ->
            { fname = trimSpace nm, ftype = trimSpace tv }

        ( nm, Nothing ) ->
            { fname = trimSpace nm, ftype = "" }


trimSpace : String -> String
trimSpace s =
    if String.startsWith " " s then
        trimSpace (String.dropLeft 1 s)

    else if String.endsWith " " s then
        trimSpace (String.dropRight 1 s)

    else
        s


-- ============================ THE TEXT HELPERS ============================


quoted : String -> String
quoted s =
    "\"" ++ s ++ "\""


-- `splitOn "," "a,b"` -> [ "a", "b" ]; `cutAt "," "a,b"` -> ( "a", Just "b" ).
splitOn : String -> String -> List String
splitOn sep s =
    case cutAt sep s of
        ( head, Nothing ) ->
            [ head ]

        ( head, Just rest ) ->
            head :: splitOn sep rest


cutAt : String -> String -> ( String, Maybe String )
cutAt sep s =
    if String.startsWith sep s then
        ( "", Just (String.dropLeft (String.length sep) s) )

    else if String.isEmpty s then
        ( "", Nothing )

    else
        case cutAt sep (String.dropLeft 1 s) of
            ( h, r ) ->
                ( String.slice 0 1 s ++ h, r )


paramNames : List Seg -> List String
paramNames segs =
    namesOf (paramsOf segs)


namesOf : List ( String, PType ) -> List String
namesOf ps =
    case ps of
        [] ->
            []

        ( nm, _ ) :: rest ->
            nm :: namesOf rest


-- ============================ THE FOUR SPLICES ============================


-- The tail of the import line — `App exposing (handleIndex, handleUser)`: the
-- report's module, the route list's handlers, in route order.  The `import `
-- keyword itself is literal template text (a splice cannot start a line: the
-- template's lines are at column 1, so the splice's expression is written on a
-- line that already has text — see the emit below).
importText : String
importText =
    moduleName ++ " exposing (" ++ String.join ", " (List.map handlerOf matched) ++ ")"


handlerOf : Matched -> String
handlerOf m =
    m.handler


-- The case's arms, one per route, in route order.
armsText : String
armsText =
    String.join "\n\n        " (List.map armText matched) ++ "\n\n"


armText : Matched -> String
armText m =
    patternOf m.segs ++ " ->\n            " ++ callText m


-- `"user" :: id :: []` — literals as string patterns, a param by its own name.
patternOf : List Seg -> String
patternOf segs =
    String.join " :: " (List.map segPattern segs) ++ " :: []"


segPattern : Seg -> String
segPattern seg =
    case seg of
        Lit s ->
            quoted s

        Param nm _ ->
            nm


-- A static route's handler is a value, so the arm is just its name; a param'd
-- route's arm builds the request record the handler's scheme is.
callText : Matched -> String
callText m =
    case paramsOf m.segs of
        [] ->
            m.handler

        ps ->
            m.handler ++ " " ++ recordText ps


recordText : List ( String, PType ) -> String
recordText ps =
    "{ " ++ String.join ", " (List.map fieldText ps) ++ " }"


fieldText : ( String, PType ) -> String
fieldText p =
    case p of
        ( nm, pt ) ->
            nm ++ " = " ++ valueOf pt nm


valueOf : PType -> String -> String
valueOf pt nm =
    case pt of
        PInt ->
            "toInt " ++ nm

        PStr ->
            nm


-- `{ index : String -> String, user : String -> String }` — one arrow per param
-- plus the result, so the table's field types and its values cannot disagree.
tableTypeText : String
tableTypeText =
    String.join ", " (List.map tableFieldType matched)


tableFieldType : Matched -> String
tableFieldType m =
    m.label ++ " : " ++ String.join " -> " (List.repeat (arrowPieces (List.length (paramsOf m.segs))) "String")


-- A table field takes the route's params and answers the path's body: a route
-- with no params still takes (and ignores) one String, so the field is
-- `String -> String` either way.
arrowPieces : Int -> Int
arrowPieces n =
    if n == 0 then
        2

    else
        n + 1


-- `{ index = \_ -> route ("/index"), user = \id -> route ("/user" ++ ("/" ++ id)) }`
-- — the route re-entered through its own path, which is what makes the table a
-- LABEL-KEYED view of the same dispatch (the A7b tie at the consumer).
tableBodyText : String
tableBodyText =
    String.join "\n    , " (List.map tableFieldText matched)


tableFieldText : Matched -> String
tableFieldText m =
    m.label ++ " = " ++ lambdaText m


lambdaText : Matched -> String
lambdaText m =
    case paramNames m.segs of
        [] ->
            "\\_ -> route (" ++ pathText m.segs ++ ")"

        names ->
            "\\" ++ String.join " " names ++ " -> route (" ++ pathText m.segs ++ ")"


pathText : List Seg -> String
pathText segs =
    String.join " ++ " (List.map segPiece segs)


segPiece : Seg -> String
segPiece seg =
    case seg of
        Lit s ->
            quoted ("/" ++ s)

        Param nm _ ->
            "(\"/\" ++ " ++ nm ++ ")"


-- ============================ THE EMIT ============================


emit : String
emit =
    case refusal of
        Just msg ->
            msg

        Nothing ->
            Staging.render routerEmit


-- THE MODULE TEXT, as a TOP-LEVEL template: the quote's `>.` has to close at
-- column 1 (anything before it on that line would be TEXT, and the pinned
-- module text would gain those bytes), which a `case` arm's layout cannot carry
-- — so the template lives in its own definition and `emit` renders it.
routerEmit : Code
routerEmit =
    .<module RouterEmit exposing (route, table)

-- GENERATED by RouterGen.emit (M2 U2, the `--stage` hook).  Do not edit: this
-- module is the residual of the route list in Routes.routes, and the hook
-- re-parses and re-typechecks it against the handlers' inferred request
-- records before it is compiled.  Every handler name, route label and request
-- field name below is the route list's own text, checked at stage 1 against the
-- checker's report (M1Types.typesJson); `route`, `table`, `splitPath`,
-- `pathSegment` and `toInt` are the generator's own identifiers.

import .~ Staging.text importText .


route : String -> String
route path =
    case splitPath path of
        .~ Staging.text armsText .        _ ->
            "404"


table : { .~ Staging.text tableTypeText . }
table =
    { .~ Staging.text tableBodyText .
    }


splitPath : String -> List String
splitPath s =
    if String.isEmpty s then
        []

    else if String.startsWith "/" s then
        splitPath (String.dropLeft 1 s)

    else
        let
            seg =
                pathSegment s
        in
        seg :: splitPath (String.dropLeft (String.length seg) s)


pathSegment : String -> String
pathSegment s =
    if String.isEmpty s then
        ""

    else if String.startsWith "/" s then
        ""

    else
        String.slice 0 1 s ++ pathSegment (String.dropLeft 1 s)


toInt : String -> Int
toInt s =
    List.foldl (\c acc -> acc * 10 + (Char.toCode c - 48)) 0 (String.toList s)
>.
