module A2bResEscape exposing (main)

-- NEGATIVE (A2b U2) — THE RESULT POSITION'S ESCAPE CHECK.
--
-- `bad : _ -> (type a. a -> a)` with `bad n = \x -> n`: the body `n` is the
-- clause's pattern variable, whose type is the signature's HOLE variable — a
-- substitution entry created DURING the check, so the `preKeys` half cannot see
-- it. The SCOPE half (`ctx.locals`, which holds `n`) is what refuses it: the
-- skolem would otherwise reach the hole, and the clause's scheme would mention
-- it. This is why §9-ii's three surfaces are all needed, not just the result.
--
-- Pinned: `the polymorphic binder's type variable escapes its position`.


bad : _ -> (type a. a -> a)
bad n =
    \x -> n


main : Int
main =
    0
