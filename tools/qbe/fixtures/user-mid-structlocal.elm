module UserMidStructlocalRun exposing (main)

-- mid-c scan-map's driver: `import UserMidStructlocal` resolves to the .mid
-- beside this file.  The hand-computed answer is 1 — `read`'s read of its own
-- struct LOCAL's `val` word and the caller's ROOTED slot name the same string
-- cell's body — on the default heap AND under the churn arm
-- (QBE_HEAP_MB=16), where the collection that used to make this program print 0
-- happens.  See `user-mid-structlocal.mid`'s header for the pre-fix numbers.
--
--   tools/qbe/qbe-mk.sh tools/qbe/fixtures/user-mid-structlocal.elm \
--       tools/qbe/fixtures/user-mid-structlocal.mid \
--       UserMidStructlocalRun.main <outdir>
--   QBE_HEAP_MB=16 <outdir>/user-mid-structlocal UserMidStructlocalRun.main

import UserMidStructlocal

main =
    UserMidStructlocal.go 0
