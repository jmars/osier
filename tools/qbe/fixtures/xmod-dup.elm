module XmodDupRun exposing (main)

-- The duplicate-export group's driver: the group must be REFUSED while the
-- resolver builds the type table, so nothing here runs.
import Dup

main =
    Dup.go 0
