module A2bFieldPos exposing (main)

-- POSITIVE (A2b U2) — THE RECORD-FIELD CHECK SEAT, at the field's TOP.
--
-- A2b U1 made a record field a legal POSITION for a nested `type` binder; this
-- row is the CHECK that makes the position usable. `mk : { g : (type a. a -> a) }`
-- puts the binder at the TOP of the field's type, so the literal's `\x -> x` is
-- not merely inferred and unified — it is CHECKED against the field's
-- SKOLEMISED body (`Type.Infer.checkFieldAgainst`: skolemise → check → escape →
-- unmark), the same five steps as a rank-2 argument.
--
-- BEFORE (main @9dd9607, MEASURED): `err type error at 21:1: a polymorphic type
-- may not be unified — annotate the argument (a -> a vs (type a. a -> a))` —
-- the literal's field was inferred at a fresh `b -> b` and the enclosing
-- clause result unified it with the field's `TForall`.
--
-- The two reads `mk.g 1` and `mk.g "x"` are the READ side: each use
-- INSTANTIATES the field's polytype, so the same field answers an Int and a
-- String. A checker that shared one instantiation reds with the rank-1 wall
-- (`cannot unify Int with String`).
--
-- Output: "1|x".


mk : { g : (type a. a -> a) }
mk =
    { g = \x -> x }


main : String
main =
    String.fromInt (mk.g 1) ++ "|" ++ mk.g "x"
