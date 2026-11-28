module UserMidStructrefRun exposing (main)

-- mid-c F2b's driver: `import UserMidStructref` resolves to the .mid beside this
-- file.  The module is a REFUSAL row after the fix (see
-- `user-mid-structref.mid`'s header).
--
--   QBE_VALREP=val tools/qbe/qbe-mk.sh \
--       tools/qbe/fixtures/user-mid-structref.elm \
--       tools/qbe/fixtures/user-mid-structref.mid UserMidStructrefRun.main <outdir>
--
-- The hand-computed value BEFORE the fix is 1 (the callee's read of its own
-- entry copy and the caller's read of its ROOTED slot name the same string
-- cell's body); the binary printed 0 at the default heap instead, because the
-- copy was never updated by the scavenge.

import UserMidStructref

main =
    UserMidStructref.go 0
