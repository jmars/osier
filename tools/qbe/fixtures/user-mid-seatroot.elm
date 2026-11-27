module UserMidSeatrootRun exposing (main)

-- EMITTER6 door 1's driver: `import UserMidSeatroot` resolves to the .mid
-- beside this file.  The module is a REFUSAL row after the fix (see
-- `user-mid-seatroot.mid`'s header), so this driver exists to name the entry
-- the refusal is measured against, exactly like `user-mid-rootref.elm`.

import UserMidSeatroot

main =
    UserMidSeatroot.go 0
