module LiftSelfLoop exposing (main)

-- W3 (js lane): `Frontend.Lift` hoists a recursive local helper to a top-level
-- defun whose CAPTURES are ordinary leading parameters, so every reference to
-- it is a curried spine — `$app($app(go, [captures]), [own params])` — and the
-- js emitter's saturated-self-tail test used to demand a BARE `GRef` head, so
-- the recursion stayed a call (four JS frames per iteration) while the native
-- lane, whose `Lower.spine` flattens the spine, already looped it.
--
-- Every part below is a net for a way a WRONG rewrite answers silently:
--   * `walk`'s first own argument reads `i`, which the SAME call's second
--     argument slot rebinds, so an in-place blit (no stage-then-blit) drifts by
--     one per iteration; its captures `n`, `xs` and `sign` are read on EVERY
--     iteration after the previous rebinding, so a dropped, garbled or
--     reordered capture moves the total (the prefix carries an Int, a List and
--     a negative Int, so a mis-order cannot come out right by accident);
--   * `sibling` captures a SIBLING let-binder (`step`), not an enclosing
--     parameter — the alias shape;
--   * `deep` runs 50000 iterations with one capture.  Through `$app`/`$part`
--     that is ~46 MiB of JS stack, so on this artifact's own 8192 KiB pin the
--     row is RED BY STACK until the self-tail fires; as a loop it is nothing.

walk n xs sign =
    let
        go i acc =
            if i >= n then
                acc
            else
                go (i + 1) (acc + i * List.length xs * sign)
    in
    go 0 0


sibling xs =
    let
        step =
            List.length xs

        go i =
            if i >= 4 then
                0
            else
                step + go (i + 1)
    in
    go 0


deep limit =
    let
        go i =
            if i >= limit then
                i
            else
                go (i + 1)
    in
    go 0


main =
    walk 4 [ 10, 20, 30 ] (0 - 1) + sibling [ 1, 2, 3, 4, 5 ] + deep 50000
