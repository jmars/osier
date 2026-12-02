module UserMidStructrefRun exposing (main)

-- mid-c F2b's driver: `import UserMidStructref` resolves to the .mid beside this
-- file.  It was a REFUSAL row until G2 rooted the entry copy's val field word;
-- the gate row `f2bstructrefword` is a RUN now (golden 1), on the default heap
-- and under the churn arm (see `user-mid-structref.mid`'s header).
--
--   QBE_VALREP=val tools/qbe/qbe-mk.sh \
--       tools/qbe/fixtures/user-mid-structref.elm \
--       tools/qbe/fixtures/user-mid-structref.mid UserMidStructrefRun.main <outdir>
--
-- The hand-computed value is 1 (the callee's read of its own entry copy and the
-- caller's read of its ROOTED slot name the same string cell's body); the
-- pre-G2 binary printed 0 at the default heap, because the copy was never
-- updated by the scavenge, and the rooted binary prints 1 on both heaps.

import UserMidStructref

main =
    UserMidStructref.go 0
