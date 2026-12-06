module ApplyBench exposing (main)

-- SHAPE: applybench -- THE MECHANISM-TARGETED INSTRUMENT FOR MLTON U0
-- (handoff-mlton-apply-plan §1c / §3 U0): the per-ENTRY cost of the generic
-- apply dispatch, generic-vs-direct on the same loop.
--
-- WHY THE SUITE CANNOT SEE THIS UNIT.  tools/bench/suite/* is a workload
-- mix; none of its programs is a higher-order loop, so the apply seat is
-- ~0% of their wall and a whole-suite delta would be noise.  The unit is a
-- per-entry runtime cost, so the instrument must hold everything else fixed
-- and count entries.
--
-- WHAT THIS IS: ONE self-tail loop whose whole work item is the application
-- `f y` -- Prelude.listFilterGo's body, the site that carries 36.3% of the
-- fib job's 424.7 M apply entries -- spelled four ways so the differences
-- cancel:
--
--   mode 0  go, `f` = the named defun `step` (a static closure VALUE, so the
--           call inside the loop is still a VARIABLE-head apply: the head is
--           a parameter, never a static callee)
--   mode 1  go, `f` = a CAPTURING lambda (`\y -> y + shift`; env /= 0)
--   mode 2  goDirect: the SAME loop with a direct defun call `step y`, i.e.
--           the same result computed with no dynamic dispatch at all
--   any other mode  runs mode 0 (the A-vs-A control: same code, separate
--           process, so the driver's own spread is measured, not assumed)
--
-- WHY TWO CALL SITES FOR `go`: the census's finding (§0(4)) is that the hot
-- sites are the UNSPECIALISED originals fed by dozens of callers.  A loop
-- with one call site is the one shape a per-site specialiser MAY collapse,
-- which would silently remove the apply this bench measures -- so the loop
-- has two call sites with different callee values (a named defun and a
-- capturing lambda).  The bench's driver checks the emit for that: the
-- generic arm must carry `q_Rt_x2eapply` calls and the direct arm none.
--
-- WHAT THE DRIVER COMPUTES (tools/bench/applybench.sh): wall / (passes * n)
-- ns per entry, per arm, alternating pinned runs, medians.  The DIRECT arm
-- is the control that pays the same list walk, the same accumulator, the
-- same tail recursion and the same number of callee invocations -- so the
-- delta of the two arms IS the dispatch machinery per entry (Rt.apply's
-- frame + malloc/free + rootPushValueArray/rootPop + applyGo's tag ladders).
-- With the census's 659k entries/s on the fib manifest, the family's wall
-- share = 0.659e6 x ns/entry (30 ns -> 2.0%, 50 ns -> 3.3%, 100 ns -> 6.6%).
--
-- NOT IN THE GATE: a bench, not a fixture (the intarith.elm precedent).  Its
-- value is hand-checked once: for a list 1..n and `y + 1`, one pass adds
-- n*(n+1)/2 + n, so the printed answer is passes * n * (n + 3) / 2 --
-- a constant, identical on all three arms and on both the generic and the
-- direct spelling.  A bench that prints anything else is not an instrument.


n : Int
n =
    100000


passes : Int
passes =
    1000


step : Int -> Int
step y =
    y + 1


-- ARM A: the generic path.  `f` is a parameter of the loop, so `f y` is a
-- var-head application and lowers to the dynamic dispatch.
go : (Int -> Int) -> Int -> List Int -> Int
go f acc xs =
    case xs of
        [] ->
            acc

        y :: ys ->
            go f (acc + f y) ys


-- ARM B: the direct path.  Same loop, same accumulator, same callee body --
-- `step y` is a static defun call, so this loop carries no apply at all.
goDirect : Int -> List Int -> Int
goDirect acc xs =
    case xs of
        [] ->
            acc

        y :: ys ->
            goDirect (acc + step y) ys


runA : (Int -> Int) -> Int -> Int -> List Int -> Int
runA f k acc xs =
    if k <= 0 then
        acc

    else
        runA f (k - 1) (acc + go f 0 xs) xs


runD : Int -> Int -> List Int -> Int
runD k acc xs =
    if k <= 0 then
        acc

    else
        runD (k - 1) (acc + goDirect 0 xs) xs


main : Int -> Int
main mode =
    let
        xs =
            List.range 1 n
    in
    if mode == 2 then
        runD passes 0 xs

    else if mode == 1 then
        let
            shift =
                1
        in
        runA (\y -> y + shift) passes 0 xs

    else
        runA step passes 0 xs
