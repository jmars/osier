module XmodRtRun exposing (main)

-- The runtime-type row's Osier driver (mid-c modules S2): the group is this
-- driver plus `xmod-rt.mid`, whose module is `Rtu`. `Rtu.go` is the key the
-- group's export table resolves; `main` runs it, and the compiled binary must
-- print 741 — `magic * 100 + cursor` read through the runtime's `Region`
-- layout, at the default heap AND under the `midrun` churn arm.
main =
    Rtu.go 0
