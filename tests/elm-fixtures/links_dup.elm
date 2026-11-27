module LinksDup exposing (emit)

-- NEGATIVE (LINKS-VIA-STAGING U1, N3) — A DUPLICATE ROUTE LABEL MUST FAIL THE
-- BUILD.
--
-- Two alternatives carrying the SAME `Label "user"` produce two record fields
-- of that name, because the field name IS the route's label (the A7b tie).  The
-- generator has no opinion about the duplicate — it renders what the route list
-- says — so the refusal has to come from stage 2, where the generated module is
-- re-parsed and re-typechecked like any source.  That is the same door the
-- binder's duplicate-label rule closes for identifiers (`typedquote_binder_dup`)
-- reached through the RECORD's text, which the plan's §4 flagged as unprobed.
--
-- If this row ever goes green, a route list with two same-labelled routes
-- generates a record whose second field silently shadows the first, and the
-- Links table is wrong for one of the two routes.

import LinksDsl exposing (Alt, DInt, DLit, DStr, IntAlt, StrAlt)
import LinksGen exposing (linksOf, linksType)
import Staging


dupAlts : List (Alt String)
dupAlts =
    [ IntAlt (Label "user") (DLit (Label "user") (DInt 42)) (\n -> String.fromInt n)
    , StrAlt (Label "user") (DLit (Label "user") (DStr "cat")) (\s -> s)
    ]


emit : String
emit =
    Staging.render (.<module LinksEmit exposing (links)

links : { .~ Staging.text (linksType dupAlts) . }
links = { .~ Staging.text (linksOf dupAlts) . }
>.)
