module A3GivenDecode exposing (main)

-- POSITIVE (A3 U2) — A DECODE-LIKE INSTANCE, A ROUND TRIP THROUGH IT.
--
-- The second native positive, in the I7 Tier-2 shape the plan names: a
-- `Decode`-like class whose dictionary is a record of functions, one instance,
-- and a use site that decodes and then re-encodes. `decode` resolves its
-- constraint at the clause and runs the dictionary it is handed; `encode` is an
-- ORDINARY function over the decoded value, so the round trip is the value's,
-- not the dictionary's.
--
-- WOULD FAIL: the same four shapes as a3_given_show (no collection, a wrong
-- choice, a refusal of a unique candidate, a leaked marker), plus a
-- resolution that ran per BRANCH: `decode`'s body is a `case` over the
-- dictionary, so a per-branch resolution would appear here as a second
-- recorded choice (TestMain pins the count at 1).


type Decode a
    = Decode { decode : String -> Maybe a }


given decodeLength : Decode Int
decodeLength =
    Decode { decode = \s -> Just (String.length s) }


decode : (given Decode a) -> String -> Maybe a
decode d s =
    case d of
        Decode r ->
            r.decode s


encode : Int -> String
encode n =
    String.fromInt (n * 10)


main : String
main =
    case decode decodeLength "abcd" of
        Just n ->
            encode n

        Nothing ->
            "no"
