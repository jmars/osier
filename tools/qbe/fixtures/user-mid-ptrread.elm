module UserMidPtrreadRun exposing (main)

-- EMITTER6 door 2's driver: `import UserMidPtrread` resolves to the .mid
-- beside this file.  The module is a REFUSAL row after the fix (see
-- `user-mid-ptrread.mid`'s header).

import UserMidPtrread

main =
    UserMidPtrread.go 0
