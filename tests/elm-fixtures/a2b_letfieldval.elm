module A2bLetFieldVal exposing (main)

-- NEGATIVE (A2b U3) — PINNED DIVERGENCE from the A2b U2 review: a LET-BOUND
-- field value is REFUSED, not checked.
--
-- The clause result is `{ g : (type a. a -> a) }`, so the result seat
-- (`checkResultAgainst`) hands the body to `checkAgainst`. The body is a `let`
-- EXPRESSION, which `checkAgainst` does not descend into: it falls to
-- `checkInferredArg`, the let is inferred, and the record literal inside it is
-- built by the ordinary `RecordExpr` path and unified with the expected record —
-- the unifier refuses the field by name (`a -> a` vs `type a. a -> a`).
--
-- So the check seats are reached only for a DIRECT literal, update or lambda
-- value; a value that arrives through a `let` is a REFUSAL (never an unsound
-- accept). MEASURED unchanged by this unit: the same sentence, at the same
-- position, before and after the let seat — the seat acts on the let's
-- ANNOTATION, and this binding has none.
--
-- Pinned: `a polymorphic type may not be unified`.


main : { g : (type a. a -> a) }
main =
    let
        y =
            \x -> x
    in
    { g = y }
