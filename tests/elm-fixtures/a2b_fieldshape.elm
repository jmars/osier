module A2bFieldShape exposing (main)

-- NEGATIVE (A2b U2) — THE CHECKED PATH KEEPS THE RECORD'S SHAPE.
--
-- The checked path builds the literal's row from the expected field types and
-- unifies it with the expected record, so a MISSING field is refused exactly as
-- the infer-then-unify path refused it. A seat that checked only the `TForall`
-- fields and skipped the row unify would accept a record that does not have
-- `h` — the shape check is what the seat must not absorb.
--
-- Pinned: `missing field h`.


mk : { g : (type a. a -> a), h : Int }
mk =
    { g = \x -> x }


main : Int
main =
    0
