module XmodUnexpRun exposing (main)

-- The export-closure group's driver: refused in the exporter's own file, so
-- nothing here runs.
import Unex

main =
    Unex.go 0
