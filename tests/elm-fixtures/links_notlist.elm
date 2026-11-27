module LinksNotlist exposing (emit)

-- NEGATIVE (LINKS-VIA-STAGING U1, N4) — THE GENERATOR ADMITS A ROUTE LIST AND
-- NOTHING ELSE.
--
-- `linksOf : List (Alt String) -> String` is the whole stage-1 surface: the
-- walk is typed by the route list, so a value that is not a closed route list
-- never reaches the emit.  Here the list is a literal list of numbers, and the
-- ORDINARY checker refuses it at stage 1 (`cannot unify number with Alt String`)
-- — no staging-specific rule fires, which is the point: the generator's
-- signature is the filter, so there is no untyped corner for a non-route value
-- to slip through.
--
-- If this row ever goes green, stage 1 can be handed a value the walk cannot
-- interpret, and the "pure function of the route list" claim loses its type.

import LinksGen exposing (linksOf)
import Staging


emit : String
emit =
    Staging.render (.<module LinksEmit exposing (links)

links = { .~ Staging.text (linksOf [ 1, 2 ]) . }
>.)
