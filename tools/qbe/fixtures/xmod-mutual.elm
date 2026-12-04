module XmodMutualRun exposing (main)

-- F6's Osier driver (plan §4 D-F6): builds A and B in Mb, rings them, and asks
-- Ma to walk the ring. Expected stdout once the resolver lands: 7.
main =
    Mb.go 0
