module TypedQuoteNotstring exposing (main)

-- NEGATIVE (H2 oracle C, the other direction): `Code τ` is a REAL type, not a
-- spelling of the text route's `String`. A typed quote's value is a String at
-- run time (it is the raw route's text), but the CHECKER refuses to let it pass
-- where a String is expected — the phantom is opaque, which is what makes the
-- splice rule and the tier gate mean anything.

quote : Code Int
quote =
    .[ 1 ].


main : String
main =
    quote
