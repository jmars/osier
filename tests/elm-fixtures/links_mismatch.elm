module LinksMismatch exposing (emit)

-- NEGATIVE (LINKS-VIA-STAGING U1, N2) — A WRONG FIELD NAME MUST FAIL THE BUILD.
--
-- The generated record's field names are RAW TEXT (`labelName lbl` at stage 1),
-- so no binder checks them: their licence is the A7b label tie — the generator
-- and the consumer name the same `Label` term — plus the stage-2 RE-CHECK, which
-- is the only thing that turns a wrong name into a build failure.  This fixture
-- IS that failure: the same field-builder as LinksGen, with the `IntAlt`
-- branch's name spelled `userz` instead of `user`.
--
-- The consumer (`LinksMain`) asks for `getField (Label "user") links 42`, and
-- stage 2 must refuse the generated module — `missing field` / `unknown name`,
-- whichever door the checker opens on the record's absence — rather than
-- compile a program that reads a field nobody wrote.  If this row ever goes
-- green, the stage-2 re-check is no longer the licence for field names and the
-- generator's raw-name path should be re-litigated.
--
-- Stage 1 needs this module's own `emit`, so the row compiles it beside the
-- DSL and the generator; stage 2 is the ordinary consumer.

import LinksDsl exposing (Alt, DInt, DLit, DStr, IntAlt, StrAlt, alts)
import LinksGen exposing (intLink, pathText, strLink)
import Staging


field : Alt String -> String
field alt =
    case alt of
        IntAlt lbl desc _ ->
            labelName lbl ++ "z = (" ++ render intLink ++ ") \"" ++ pathText desc ++ "\""

        StrAlt lbl desc _ ->
            labelName lbl ++ " = (" ++ render strLink ++ ") \"" ++ pathText desc ++ "\""


emit : String
emit =
    Staging.render (.<module LinksEmit exposing (links)

links = { .~ Staging.text (String.join ", " (List.map field alts)) . }
>.)
