module TailSwap exposing (main)

-- The self-tail loop's ARGUMENT STAGING, pinned by a 10^6-deep recursion whose
-- arguments READ the parameters the step is about to overwrite: `go b a (n-1)`
-- swaps them.  The loop must stage every argument into a temp BEFORE blitting
-- the parameter slots (Mid.Qbe.Lower.lowerSelfTail's "stage args, blit to the
-- param slots"), or the second assignment reads an already-overwritten binding.
--
-- 1000001 swaps is odd, so the surviving pair is (a,b) = (2,1) and the pin is
-- 21; a sequential in-place blit yields (2,2) and 22, so the pin separates the
-- two implementations instead of accepting both.
go a b n =
    if n <= 0 then
        a * 10 + b

    else
        go b a (n - 1)


main =
    go 1 2 1000001
