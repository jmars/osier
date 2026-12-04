module XmodUseRun exposing (main)

-- F1's Osier driver (plan §4 D-F1). `Use.go` is the mid-c key the group's
-- export table resolves (the same spelling as `UserMid.answer` in
-- user-mid.elm); `main` runs the whole import: allocate a Shapes.Pt through
-- the exporter's exported defun, bind it as `*Shapes.Pt`, read its fields.
-- The expected stdout once the resolver lands is 34 (`p->x * 10 + p->y`).
main =
    Use.go 0
