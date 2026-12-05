module XmodValsRun exposing (main)

-- F7c's Osier driver: `import VL` resolves to the .mid beside this file, and
-- `Vals` is the group's exporter.  The hand-computed answer is 1 on the DEFAULT
-- heap AND under the churn arm (QBE_HEAP_MB=16), where the collection that
-- would expose an unrooted `val` word happens.
--
--   tools/qbe/qbe-mk.sh tools/qbe/fixtures/xmod-valslocal.elm \
--       tools/qbe/fixtures/xmod-vals.mid tools/qbe/fixtures/xmod-valslocal.mid \
--       XmodValsRun.main <outdir>
--   QBE_HEAP_MB=16 <outdir>/xmod-valslocal XmodValsRun.main

import VL

main =
    VL.go 0
