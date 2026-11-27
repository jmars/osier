module A2bLetSig exposing (main)

-- NEGATIVE (A2b U1) — THE `let`-SIGNATURE WALK GAP, CLOSED (plan §9-iii).
--
-- A `let` function's signature lives in an EXPRESSION, not in a declaration, so
-- before A2b neither validator walk descended into one: MEASURED on main
-- @898f8ac, THIS EXACT PROGRAM COMPILED — a `type` binder in a TUPLE inside a
-- let annotation, a position the rule refuses at every other annotation site.
--
-- `Env.letSignatures` (walked by both `firstBadBinder` and
-- `firstBadPolyPosition`) now reaches every `let`-embedded signature, so the
-- same position rule applies there. The TUPLE element is still refused (the
-- let position legalizes the annotation's own scheme and the three scheme
-- positions, not tuple elements).
--
-- Pinned substring: `a `type` binder is allowed only in a function's argument
-- or result position, a record field, or a let annotation`.


main : Int
main =
    let
        f : ( (type a. a -> a), Int )
        f =
            ( \x -> x, 1 )
    in
    1
