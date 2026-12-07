module EmojiCol exposing (main)

-- THE UTF-16 FALSIFIER (review w737's Q4): an astral char BEFORE the error.
-- One emoji is 1 code point but 2 UTF-16 code units, so a server that counts
-- code points reports a column one LOWER than an editor reading the advertised
-- positionEncoding: "utf-16". The marker identifier below is what parity.py
-- locates to compute the expected `character` in UTF-16 units -- independently
-- of any parser (see EXPECTED_UNITS).


main =
    "😀" ++ undefinedAfterEmoji
