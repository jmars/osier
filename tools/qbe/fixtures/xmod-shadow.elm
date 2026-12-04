module XmodShadowRun exposing (main)

-- F2's Osier driver (plan §4 D-F2): the shadow-layout row. `Shadow.go` builds
-- one Base.Node, writes its `next` pointee's `n` through the IMPORTED field
-- type, and asks Base.sum to read it back. Expected stdout once the resolver
-- lands: 12. A bare-name field type would print 4 (see xmod-shadow.mid).
main =
    Shadow.go 0
