module RouterMain exposing (main)

-- ROUTERGEN U2 — THE CONSUMER: the generated dispatch, used.
--
-- This module is STAGE 2.  It knows nothing about the generator: it imports
-- `RouterEmit` — a module that did not exist before this build started, written
-- by the `--stage` hook from RouterGen's text — and the compiler has re-parsed
-- and re-typechecked that text before this file compiles with it.
--
-- THE TWO CONSUMPTION SITES, and why they are what they are:
--
--   (1) `route`, the generated `String -> String` dispatch, called on a path
--       with a typed param and on a path that matches nothing.  The param arm
--       is the one that matters: `handleUser { id = toInt id }` has to meet the
--       handler's CLOSED scheme `{id:Int}` exactly — an extra field is
--       `missing field extra`, a missing one `missing field id`, a wrong
--       conversion a unify refusal, all at stage 2.  That re-check is the
--       licence.
--
--   (2) `getField (Label "user") table "42"`, the generated table at a LITERAL
--       label — the A7b tie.  The field's name is the route's own label, so the
--       generator and this term name the same label by construction, and a
--       disagreement is a stage-2 error, not a wrong answer.  A GENERIC
--       `getField` over a label that is not a literal is the C3 wall
--       (docs/staging.md:321-324), so the table is consumed at literal labels
--       only — which is what this main does.

import RouterEmit exposing (route, table)


main : String
main =
    route "/user/42" ++ "|" ++ route "/nope" ++ "|" ++ getField (Label "user") table "42"
