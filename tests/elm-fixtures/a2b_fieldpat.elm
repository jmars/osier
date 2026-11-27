module A2bFieldPat exposing (main)

-- POSITIVE (A2b U3) — PINNED DIVERGENCE from the A2b U2 review: a RECORD PATTERN
-- destructuring a polytyped field needs NO seat.
--
-- The pattern's fresh variable is bound to the field's `TForall` by the ordinary
-- row unify (the unifier's deliberate "a flex variable may bind a polytype"
-- arm), and each USE instantiates it — the same mechanism as the read side
-- (`r.g`), so `g 1` and `g "x"` are two independent instantiations.
--
-- The row exists because that behaviour was MEASURED but UNPINNED: it appears in
-- no gate row and no TestMain row, so a future change to the pattern seat or to
-- the unifier's polytype arm could take it out silently.
--
-- Output: "1|x".


mk : { g : (type a. a -> a) }
mk =
    { g = \x -> x }


main : String
main =
    case mk of
        { g } ->
            String.fromInt (g 1) ++ "|" ++ g "x"
