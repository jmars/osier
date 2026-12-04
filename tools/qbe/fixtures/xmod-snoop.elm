module XmodSnoopRun exposing (main)

-- F5's Osier driver (plan §4 D-F5): the group must be REFUSED (the snoop names
-- a private struct), so this driver never runs.
main =
    Snoop.go 0
