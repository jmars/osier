module LinksOracle exposing (main)

-- LINKS-VIA-STAGING U1 — THE ORACLE: the generated record against the
-- hand-written twin, field by field, in ONE native binary.
--
-- `LinksDsl.linksHand` is the record a programmer writes by hand — the
-- boilerplate the generator removes — and `LinksDsl.link` is the hand-written
-- GENERIC URL builder over the same grammar.  This module runs all three over
-- the same routes and compares each answer as an exact String.  Two independent
-- derivations of the same URL table that agree by construction are only equal
-- if they are both right: a generator that dropped a segment, reordered the
-- fields or rendered a payload with the wrong conversion prints a `diff` here
-- even when each value is individually plausible.
--
-- The comparison is `==` on the Strings (structural equality), so a `diff` is
-- never a silent pass.

import LinksDsl exposing (DInt, DLit, DStr, link, linksHand)
import LinksEmit exposing (links)


main : String
main =
    "user=" ++ verdict (getField (Label "user") links 42) (getField (Label "user") linksHand 42)
        ++ ":search=" ++ verdict (getField (Label "search") links "cat") (getField (Label "search") linksHand "cat")
        ++ ":link=" ++ verdict (getField (Label "search") links "cat") (link (DLit (Label "search") (DLit (Label "q") (DStr "cat"))) "cat")


verdict : String -> String -> String
verdict got want =
    if got == want then
        "ok"

    else
        "diff:" ++ got ++ "/" ++ want
