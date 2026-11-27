module LinksGen exposing (emit, intLink, linksOf, linksType, pathText, refInt, refStr, strLink)

-- LINKS-VIA-STAGING U1 — THE GENERATOR: the Links record as STAGED TEXT.
--
-- ONE stage-1 function, `linksOf : List (Alt String) -> String`, walks the
-- reified route list and answers the record literal the compiled program needs.
-- `emit` wraps it in a raw `.< … >.` template (H1a's quote, whose result is the
-- text type the `--stage` hook wants); the hook writes that text as a module,
-- the compiler RE-PARSES AND RE-TYPECHECKS it, and only then is it compiled
-- together with the consumer.
--
-- THE TWO LAYERS, and the seam between them (the plan's §7-(i)):
--
--   (a) NAMES-AS-TEXT go through the RAW layer only.  A field's name is
--       `labelName lbl` — the route's label rendered to text at stage 1 — and
--       the path text is the desc walk's `/`-joined segments.  A computed string
--       CANNOT enter a typed quote: a quote's text is its SOURCE SLICE, so
--       `.[ "/" ++ labelName lbl ].` would put the literal words
--       `labelName lbl` in the residual and stage 2 would refuse it (MEASURED).
--       The field name's licence is therefore not a binder but the A7b label
--       tie — the generated name and the consumer's `getField (Label "user")`
--       are the same label BY CONSTRUCTION — plus stage 2, which refuses a name
--       the consumer cannot find (`missing field`) or a field that disagrees
--       (`unknown name`).  `links_mismatch` pins that refusal.
--
--   (b) IDENTIFIERS-AS-CODE go through the BINDER.  Each field's VALUE is
--       `render` of a TYPED quote whose context the binder closes — one binder
--       for the path text the record literal supplies, one for the payload the
--       caller supplies — so the residual is LAMBDA-SHAPED and every free
--       identifier inside it is bound by a residual lambda the generator wrote
--       (`clam_hygienic`'s implementation face; the residual is
--       `(\path -> (\n -> path ++ String.fromInt n))`).  `render : Code {} a ->
--       String` takes CLOSED code, which is what makes the binder mandatory:
--       a fragment whose context still names a label cannot be rendered
--       (`links_openrender` pins the named refusal).
--
-- WHY THE PATH IS A PARAMETER AND NOT A LITERAL INSIDE THE QUOTE: see (a).  The
-- path text is stage-1 text, so it must be spliced by the RAW layer — and the
-- only place the raw layer can put it without writing the payload parameter
-- itself as raw text is an ARGUMENT of the rendered lambda.  The generated
-- field therefore applies the path at construction:
--
--     user = (\path -> (\n -> path ++ String.fromInt n)) "/user/"
--
-- which is a `Int -> String` value, exactly the trout Links field's type.
--
-- THE BINDER LABELS (`path`, `n`) are the residual's parameter names; they are
-- the generator's own choice (the record's field names are the ROUTE labels, a
-- different thing).
--
-- DETERMINISM: everything here is a pure function of the route-list VALUE — no
-- clock, no environment, no file read — so two `--stage` runs write
-- byte-identical text (`links_det` pins it).

import LinksDsl exposing (Alt, Desc, DInt, DLit, DStr, IntAlt, StrAlt, alts)
import Staging


-- THE PATH TEXT of a description: the walk of its segment labels, `/`-joined,
-- with a trailing `/` at the leaf.  Names-as-text, so it lives in this layer.
pathText : Desc a -> String
pathText d =
    case d of
        DLit lbl rest ->
            "/" ++ labelName lbl ++ pathText rest

        DInt _ ->
            "/"

        DStr _ ->
            "/"


-- THE IDENTIFIER LICENCES.  `.~lbl.` is the checker's label REFERENCE (Q-REF):
-- `refStr`/`refInt` are ordinary functions whose bodies spend no trust — the
-- checker unifies the quote's context with `{ l : τ | rho }` at the label the
-- term names, and the signature records exactly that.  `render` cannot take
-- either result (the context is open); it closes only under a binder naming
-- `l`.
refStr : type l rho. Label l -> Code { l : String | rho } String
refStr lbl =
    .[ .~lbl. ].


refInt : type l rho. Label l -> Code { l : Int | rho } Int
refInt lbl =
    .[ .~lbl. ].


-- THE PER-BRANCH LINK BODIES — per branch, because the payload index must be
-- CONCRETE (the rigid-a wall: a `type a.`-generic body whose `Code` context
-- mentions `a` is refused, `links_rigid` pins it).  Both are `Code {} (String ->
-- τ -> String)`: the path first, then the payload, with the two binders naming
-- the two parameters the residual shows.
intLink : Code {} (String -> Int -> String)
intLink =
    .[ .\( Label "path" ) -> .~( .[ .\( Label "n" ) -> .~(refStr (Label "path")). ++ String.fromInt .~(refInt (Label "n")). ]. ). ].


strLink : Code {} (String -> String -> String)
strLink =
    .[ .\( Label "path" ) -> .~( .[ .\( Label "n" ) -> .~(refStr (Label "path")). ++ .~(refStr (Label "n")). ]. ). ].


-- THE RECORD LITERAL as a string literal (the path is spliced into a quote at
-- stage 2, so it is written as source text here; the route labels are plain
-- identifiers, so quoting is the identity on them).
quoted : String -> String
quoted s =
    "\"" ++ s ++ "\""


-- ONE ALT -> ONE FIELD.  The name is the route's label (raw text); the value is
-- the rendered, binder-closed typed body APPLIED to the path literal the walk
-- produced.
fieldOf : Alt String -> String
fieldOf alt =
    case alt of
        IntAlt lbl desc _ ->
            labelName lbl ++ " = (" ++ render intLink ++ ") " ++ quoted (pathText desc)

        StrAlt lbl desc _ ->
            labelName lbl ++ " = (" ++ render strLink ++ ") " ++ quoted (pathText desc)


-- THE FIELD TYPES (the plan's D2: emitting the annotation makes the generated
-- module's field types explicit; stage-2 inference would suffice, but the pin is
-- then unreadable).  One line per route, from the SAME branch the value came
-- from, so a value/type disagreement cannot be written.
typeOf : Alt String -> String
typeOf alt =
    case alt of
        IntAlt lbl _ _ ->
            labelName lbl ++ " : Int -> String"

        StrAlt lbl _ _ ->
            labelName lbl ++ " : String -> String"


-- THE ONE STAGE-1 FUNCTION: the record literal's body.  No trailing comma (a
-- generated record literal with one is a parse error, MEASURED).
linksOf : List (Alt String) -> String
linksOf alts0 =
    String.join ", " (List.map fieldOf alts0)


-- The same walk, for the annotation.
linksType : List (Alt String) -> String
linksType alts0 =
    String.join ", " (List.map typeOf alts0)


-- THE EMIT.  A raw quote (text, not code): the module's shape is stage-1 text,
-- and the two splices are the record's body and its annotation.  No import line
-- is needed — the residual only uses ambient Prelude names (`String.fromInt`,
-- `++`) — and `exposing (..)` must not appear inside a raw template (the `..`
-- breaks the raw scan, MEASURED).
emit : String
emit =
    Staging.render (.<module LinksEmit exposing (links)

-- GENERATED by LinksGen.emit (LINKS-VIA-STAGING U1, the `--stage` hook).  Do
-- not edit: this module is the residual of the route list in LinksDsl.alts, and
-- the hook re-parses and re-typechecks it before it is compiled.  Every field
-- name is the route's own label — the same `Label` term the consumer names in
-- `getField` — and every identifier inside a field's value is bound by a
-- residual lambda the generator's label binder wrote.

links : { .~ Staging.text (linksType alts) . }
links = { .~ Staging.text (linksOf alts) . }
>.)
