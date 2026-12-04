module XmodPassRun exposing (main)

-- F3's Osier driver (plan §4 D-F3): a `*Geo.Pt` crosses into an EXPORTED
-- mid-c defun whose signature spells it. The expected stdout once P3 lands is
-- 3 (`Geo.mk(3, 4)` then `Geo.getx` = p->x).
main =
    Pass.go 0
