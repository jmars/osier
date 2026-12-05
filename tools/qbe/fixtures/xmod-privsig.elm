module XmodPrivsigRun exposing (main)

-- The private-signature group's driver: refused while the resolver builds the
-- type table.
import Privsig

main =
    Privsig.get 0
