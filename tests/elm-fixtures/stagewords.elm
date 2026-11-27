module StageWords exposing (main, blank)

import Staging exposing (Code)

-- The SECOND positive row, for the parts of the scan `stagegen.elm` does not
-- reach: a `.` in the template TEXT is literal (the scan splits at dots and
-- concatenates, so `dot.sep` survives), TWO splices in one template are
-- threaded in source order, and each splice's body is a full expression in the
-- ENCLOSING scope (`String.fromInt (n + 1)` — an application, with the local
-- `n`; and the argument `who`).  `blank` is the empty template: `Staging.quote
-- []`, the empty string.
--
-- The closing `.` of a splice is followed by a space/`>` here on purpose: a
-- lower-case letter straight after it would read as a RECORD ACCESS on the
-- splice body (`.~x.y` is `x.y`), which is H1a's one syntax limit.

emit : Int -> String -> Code
emit n who =
    .<dot.sep .~Staging.text (String.fromInt (n + 1)). and .~Staging.text who.>.

blank : String
blank =
    Staging.render (.<>.)

main : String
main = Staging.render (emit 1 "bob")
