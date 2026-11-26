module TailDeep exposing (main)

-- U3's SELF-TAIL path at a depth no JS call stack can carry.  `go`'s recursive
-- call is saturated and in TAIL position (inside a let body's if), so the JS
-- backend emits the in-frame `while` loop and the run is CONSTANT-stack: 10^7
-- hops against a V8 stack that a plain recursive call exhausts at ~10^4 frames
-- (MEASURED on this host; the ladder is in Mid.Js.Emit's header).
--
-- The same program as a plain call would need 10^7 frames — three orders of
-- magnitude past the emitted program's pinned 8192 KiB budget.
go n acc =
    let
        next =
            n - 1
    in
    if n <= 0 then
        acc

    else
        go next (acc + 1)


main =
    go 10000000 0
