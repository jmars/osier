module XmodFptrRun exposing (main)

-- The foreign-pointer-signature group's driver: the group is refused at the
-- export line in xmod-fptr.mid, so nothing here runs.
import Fptr

main =
    Fptr.get 0
