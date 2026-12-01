module C1Top exposing (main)

-- C1Top — THE C1 CLASS'S BEHAVIOURAL SUBJECT (w512's probe, committed by the
-- small-fixes unit; the qbe-check.sh row `c1-mapheader` runs it).
--
-- THE SHAPE.  `fill 131040 []` walks a TRANSIENT frontier: 131040 conses =
-- 8.39 MB of 64-byte blocks (a cons is ONE 64-byte block under the word arm —
-- NOT 128 bytes, the arithmetic that made probe-midgc-grow's arms stale),
-- which drives the cursor into an 8 MB heap's ceiling's LAST 1024 bytes.  The
-- list is dropped before `live` is built, so the collector must reclaim it;
-- what the run prints is 131040 + the 200 live conses counted = 131240.
--
-- WHY IT IS AN ORACLE.  With the heap's block map flush against heapStart, the
-- first block's header IS the map's last bytes; an allocation landing there
-- writes map bytes over its class and count, Rt.gcSweep reads a garbage class
-- (16448) and NO-OPES, and the run dies 'out of memory' with a ~2 KB live set
-- (the C1 signature).  The qbe-check row pins the exit code, the number AND
-- the sweep duration: an `out of memory` die or a single-digit `sweepUs` both
-- fail.  MEASURED, both directions, in handoff-c1-fix-result / -midgc-flake.
--
-- The ceiling is pinned by the row (QBE_MIDGC_MAXMB=8) so growth cannot carry
-- the run past the collision, and the nursery is off (QBE_MIDGC_YOUNG=0) so
-- this is the mark-sweep path.

fill : Int -> List Int -> List Int
fill n acc =
    if n <= 0 then
        acc

    else
        fill (n - 1) (n :: acc)


main =
    let
        trash =
            fill 131040 []

        n =
            List.length trash

        live =
            List.length (fill 200 [])
    in
    n + live
