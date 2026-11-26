module LinksMain exposing (main)

-- LINKS-VIA-STAGING U1 — THE CONSUMER: the generated Links record, used.
--
-- This module is STAGE 2.  It knows nothing about the generator and nothing
-- about the route walk: it imports `LinksEmit` — a module that did not exist
-- before this build started, written by the `--stage` hook from the route list
-- in LinksDsl — and the compiler has re-parsed and re-typechecked that text
-- before this file compiles with it.
--
-- THE TWO CONSUMPTION SITES, and why they are what they are:
--
--   (1) THE LITERAL-LABEL SITE.  `getField (Label "user") links 42` names the
--       route with a LABEL TERM.  That term is the tie the generated field
--       name rests on (A7b): the generator wrote the field's name from the
--       route alt's own `Label`, so the two are the same label by
--       construction, and a disagreement is a stage-2 error, not a wrong
--       answer (`links_mismatch` pins the refusal).
--
--   (2) THE RANK-2 HANDLER, BESIDE IT.  `apply show alts` is the rank-2 pair
--       from examples/research/rank2-handler (the parameter is `renderAt`, never
--       `render` — the w226 discipline): one polymorphic argument used at
--       `Desc Int` in one branch and `Desc String` in the other.  The generated
--       record does not disturb it.
--
-- THE CONSUMPTION WALL (the plan's C3, pinned by the plan's probe, not by a row
-- here): a GENERIC `getField` over the record with the Alt pattern's
-- existential label is refused inside `apply` — `type variable a is rigid (from
-- the signature) and cannot be unified with {l:Int -> String| a}`.  So the
-- record is consumed at LITERAL-label sites, which is what this `main` does.

import LinksDsl exposing (Alt, Desc, DInt, DLit, DStr, IntAlt, StrAlt, alts, apply, show)
import LinksEmit exposing (links)


main : String
main =
    getField (Label "user") links 42 ++ "|" ++ apply show alts
