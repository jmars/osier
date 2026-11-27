module GivenCodecParametric exposing (main)

-- THE I7 TIER-2 SPELLING THAT IS REFUSED (A3 U4) — a REPRODUCER, and the one
-- place in this directory that does not compile.
--
-- The design sentence is "a `(given Codec a) -> String -> Maybe a` consumer,
-- resolved to the Tier-1 GADT codec". Written that way, the checker refuses it:
--
--     err type error at 43:10: no instance for GivenCodecParametric.Codec a
--     matches GivenCodecParametric.codecInt : GivenCodecParametric.Codec Int
--
-- THE CAUSE IS RIGIDITY, not a missing instance: `a` is a direct index of the
-- GADT `Codec`, so `Env.gadtIndexVars` puts it in the signature's rigid set
-- (`Type/Env.elm:672-705`), and a constraint over a rigid variable has no
-- candidate to unify with — `codecInt : Codec Int` cannot be chosen for a
-- variable the signature promises to keep abstract. The message's tail
-- ("matches … : … Codec Int") names the near-miss candidate, which is why it
-- reads like a type mismatch; it is a rigidity refusal.
--
-- This is U2's recorded out-of-scope item 4 (a `given` constraint over a GADT
-- index is refused), reached by the shape I7 actually wants. It is NOT a
-- soundness hole: refusing is the sound direction. It is the NEXT step for the
-- Tier-2 story (a named refusal would need rigidity detection; a RESOLVABLE
-- one needs the index treated as a metavariable at the constraint, which is a
-- checker design question, not an example's).
--
-- `GivenCodec.elm` is the same program with CONCRETE constraints, which is what
-- compiles and runs today. This file exists so the gap has a reproducer with a
-- gate row (`given_codec_parametric`) instead of a sentence in a README: the
-- row goes RED the day the gap closes, which is the point.


type Codec a
    = CInt : Codec Int
    | CStr : Codec String


given codecInt : Codec Int
codecInt =
    CInt


decode : (given Codec a) -> String -> Maybe a
decode c s =
    case c of
        CInt ->
            Just (String.length s)

        CStr ->
            Just s


main : String
main =
    case decode "42" of
        Just n ->
            String.fromInt n

        Nothing ->
            "no"
