module UserMidRootrefRun exposing (main)

-- UNIT B (mid-c correctness) — the driver for `user-mid-rootref.mid`
-- (`import UserMidRootref` resolves to the .mid next to this file).
--
--   QBE_HEAP_MB=16 tools/qbe/qbe-mk.sh \
--       tools/qbe/fixtures/user-mid-rootref.elm \
--       tools/qbe/fixtures/user-mid-rootref.mid UserMidRootrefRun.main <outdir>
--   QBE_HEAP_MB=16 <outdir>/user-mid-rootref UserMidRootrefRun.main
--
-- The hand-computed value is 1: the frame-free helper's read of its own slot
-- and the caller's read of its ROOTED slot name the same string cell's body.
--
-- BEFORE the fix the binary prints 0 — the referent was promoted (MEASURED:
-- `midgc: scavenge s=1 copied=64 bodies=1`), `go`'s slot was updated, and
-- `hold`'s slot still names the poisoned young original.  AFTER the fix this
-- module never builds: the compile refuses at `UserMidRootref.hold`.

import UserMidRootref

main =
    UserMidRootref.go 0
