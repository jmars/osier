module StageGen exposing (main)

import Staging exposing (Code)

-- H1a: THE STAGING SURFACE, v1 — `.< ... >.` is a QUOTE (raw source text, so
-- the emitted text is what the author wrote byte for byte) and `.~e.` is a
-- SPLICE (an ORDINARY expression whose String value is inserted).  The parser
-- desugars `gen` into
--
--     gen who = Staging.quote [ Staging.text "module StageEmit ...", Staging.splice who, Staging.text " ...!" ]
--
-- so the checker and the lowerer never see the construct; what proves the
-- desugar is ordinary value rows like this one.
--
-- WHAT THIS ROW PINS: the emitted text is a WHOLE MODULE laid out at column 1
-- (the template's continuation lines are raw text, not indented source — the
-- quote scan does not consult layout), the splice lands INSIDE a string
-- literal of the generated source, and the printed bytes are the pinned
-- expected file.  `stageemit.elm` IS that module and the gate's `stagesame` row
-- keeps the two byte-identical, so the text this generator prints is text this
-- compiler parses, typechecks and runs.

gen : String -> Code
gen who =
    .<module StageEmit exposing (main)

main : String
main = "hello, .~ Staging.text who .!"
>.

main : String
main = Staging.render (gen "world")
