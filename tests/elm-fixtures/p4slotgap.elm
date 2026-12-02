module P4slotgap exposing (main)

-- P4 (the slot gap): a NESTED LET-FUNCTION that captures TWO enclosing values,
-- one of them a constructor cell taken apart by a `case` inside it.  The
-- capture block is two consecutive frame slots and `Rt.closure` receives the
-- block's BASE as a boxed number, so the callee (`Rt.closureFill`) reads word 0
-- and word 8 through an address the emitter never rewrites.
--
-- THIS PROGRAM IS THE SEMANTIC ORACLE for the coalescer's observed-block move.
-- The block may be renumbered — its slot names and its base move together — but
-- BOTH captured words must still be found where the boxed base says they are:
-- the second capture is the one that reads word 8, so a move that broke the
-- block's relative geometry would answer with the wrong number rather than
-- fail.  The expected output below is that number.
--
-- `y` is a constructor cell whose ONE use is inside the nested function, so the
-- cell stays (AFFINE U2's rule: a capture can outlive the frame) and the
-- enclosing frame carries slots that die before the closure is built — the
-- padding the move reclaims.

type Box
    = Box Int
    | Empty


captured : Int -> Int
captured x =
    let
        y =
            Box x

        k n =
            case y of
                Box m ->
                    m + n + x

                Empty ->
                    0
    in
    k 1 + k 2


main : Int
main =
    captured 10
