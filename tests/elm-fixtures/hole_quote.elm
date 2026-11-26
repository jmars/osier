module HoleQuote exposing (main)

-- NEGATIVE (HOLESYNTH U2) — A HOLE INSIDE A TYPED QUOTE IS REFUSED BY NAME.
--
-- `.[ e ].`'s body is inferred TWICE on failure — at the ambient store, then at
-- the store the site sees (`inferQuoteBody`'s tier_R gate) — so a search running
-- inside it would run twice and entangle the synthesized term with the escape
-- check. v1 parks the shape instead of guessing: a stage-1 term inside a quote
-- is already expressible as a `.~e.` splice hole, and the refusal names it
-- (plan §4/§9-2). The `quoteStore` field is the seat's discriminator.
--
-- BEFORE (U1): `err type error at 23:8: a hole is not synthesized yet
-- (holesynth U2)`. AFTER: `a synthesis hole inside a quote is not supported yet
-- (holesynth U2)`, at the hole's own range INSIDE the quote.
--
-- WOULD FAIL: a search that ran inside the quote (the program would compile and
-- emit `.[ 0 ].`'s text with no statement about staging), or one that refused
-- at the quote's range instead of the hole's.


main : Code {} Int
main =
    .[ _ ].
