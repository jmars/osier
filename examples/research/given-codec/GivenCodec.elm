module GivenCodec exposing (main)

-- THE I7 TIER-2 CODEC, RESOLVED (A3 U4; TODOS group I, I7 — "the dictionary
-- the resolver passes IS the Tier-1 GADT value").
--
-- I7's three-tier design says the encode/decode classes are implicits' canonical
-- customer, and that Tier 2 is NOT a detour: the dictionary a resolver hands a
-- `decode` IS the Tier-1 `Codec a` GADT VALUE, so the instance vocabulary A3
-- needs is the vocabulary Tier 1 already defined. This example is that
-- sentence as a running program.
--
-- THE TIER-1 SHAPE, unchanged: `Codec a` is a GADT whose constructors are the
-- codecs (`CInt : Codec Int`, `CStr : Codec String`); `decodeWith`/`encodeWith`
-- take the codec as an ORDINARY argument and case over it. Every existing
-- Tier-1 program keeps working — the class adds a table, not a type.
--
-- THE INSTANCES ARE THE GADT VALUES: `given codecInt : Codec Int` with
-- `codecInt = CInt`. There is no wrapper record here — the dictionary a call
-- site receives is the codec value itself, which is what makes Tier 2 cheap
-- (no boxing, no conversion, the same runtime representation Tier 1 has).
--
-- THE USE SITES ARE CONCRETE, and that is the MEASURED part of this example.
-- The consumer's constraint must name a concrete index:
--
--     decodeInt : (given Codec Int) -> String -> Maybe Int
--
-- The PARAMETRIC spelling the design would prefer —
-- `decode : (given Codec a) -> String -> Maybe a` — is REFUSED today, by name:
--
--     err type error at <clause>:10: no instance for <Mod>.Codec a
--
-- because `a` sits at a DIRECT index position of a GADT type constructor, so
-- `Env.gadtIndexVars` puts it in the signature's RIGID set; a constraint over
-- a rigid variable is not resolvable and the wrong-type refusal fires.
-- `GivenCodecParametric.elm` in this directory is that spelling, kept as the
-- reproducer, and the gate row `given_codec_parametric` pins the refusal (it
-- MOVES when the rigid-index gap closes — U2's recorded out-of-scope item 4,
-- which is also what the Tier-2 story needs next).
--
-- WHY THE CONCRETE FORM IS STILL WORTH A ROW: it proves the three things the
-- design claims, end to end and natively — the table holds TWO instances of one
-- class without ambiguity (because each constraint is concrete, so exactly one
-- candidate unifies: `Codec Int` vs `Codec String`), the resolver INSERTS the
-- chosen GADT value at each call site (the emitted `main` calls
-- `$q_GivenCodec_x2ecodecInt()` and passes it as the first argument to
-- `encodeInt`), and the round trip is the codec's, not the dictionary's.
--
-- WOULD FAIL: a table that collected only record-shaped instances (no
-- resolution), a resolver that picked `codecStr` for `Codec Int` (the
-- wrong-instance refusal), an insertion that dropped the dictionary (a
-- wrong-arity call at run time), and a Tier-1 rewrite that made the codec value
-- no longer an ordinary value (the assoc-list/word representation would move).


type Codec a
    = CInt : Codec Int
    | CStr : Codec String


given codecInt : Codec Int
codecInt =
    CInt


given codecStr : Codec String
codecStr =
    CStr


digit : Char -> Int
digit c =
    Char.toCode c - 48


decodeWith : Codec a -> String -> Maybe a
decodeWith c s =
    case c of
        CInt ->
            Just (List.foldl (\ch acc -> acc * 10 + digit ch) 0 (String.toList s))

        CStr ->
            Just s


encodeWith : Codec a -> a -> String
encodeWith c v =
    case c of
        CInt ->
            String.fromInt v

        CStr ->
            v


decodeInt : (given Codec Int) -> String -> Maybe Int
decodeInt c s =
    decodeWith c s


encodeInt : (given Codec Int) -> Int -> String
encodeInt c v =
    encodeWith c v


encodeStr : (given Codec String) -> String -> String
encodeStr c v =
    encodeWith c v


main : String
main =
    case decodeInt "42" of
        Just n ->
            encodeInt n ++ "|" ++ encodeStr "hi"

        Nothing ->
            "no"
