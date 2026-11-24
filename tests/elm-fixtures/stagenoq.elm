module StageNoq exposing (main)

-- NEGATIVE 1: a splice OUTSIDE a quote.  A `.~e.` is a hole in a template, so
-- outside one there is nothing to insert into; it is refused at the `.~` with
-- a NAMED message (a committed refusal), not left to die as a `.` parse error.

main : String
main = .~ "nope" .
