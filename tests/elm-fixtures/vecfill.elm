module Vecfill exposing (fill)

-- VECFILL — a code-10 vector body must be ZERO AT BIRTH (handoff vecfill).
--
-- THE HAZARD: `Array.initialize` (core-libs/JsArray.elm) allocates a vector
-- with `vectorMake` (`Rt.absvector`) whose body words the allocator leaves
-- UNINITIALIZED, roots it as `initializeHelp`'s parameter, and fills it ONE
-- CELL PER STEP — each step after an arbitrary `fn` that may allocate.  A
-- scavenge inside any `fn` promotes the vector with its unfilled cells still
-- holding the previous occupant's words, including a forwarded young body's
-- POISON 15; the collector scans a code-10 body as Values and the drain dies
-- (`scavenge read a POISONED (forwarded young) body`, rc 1).
--
-- THE ROW: one million one-element lists, summed through foldl, at the DEFAULT
-- heap — 499999500000.  It is a die (rc 1) before the fix and an answer after,
-- so the row discriminates on the exit status, not on a number that could be
-- wrong twice.  Each element is a LIST, i.e. a heap object, so every `fn` call
-- allocates and the scavenge window is wide.


fill : Int -> Int
fill n =
    let
        a =
            Array.initialize n (\i -> [ i ])
    in
    Array.foldl (\xs acc -> acc + Maybe.withDefault 0 (List.head xs)) 0 a
