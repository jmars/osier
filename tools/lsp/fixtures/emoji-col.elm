module EmojiCol exposing (main)

-- THE UTF-16 FALSIFIER (review w737's Q4): an astral char BEFORE the error.
-- One emoji is 1 code point but 2 UTF-16 code units, so a server that counts
-- code points reports a column one LOWER than an editor reading the advertised
-- positionEncoding: "utf-16". And a server that counts BYTES -- which is what
-- this one did -- reports it three higher. parity.py's expected_character()
-- computes the right answer in UTF-16 units from this file, with no parser
-- involved.


main =
    "😀" ++ undefinedAfterEmoji
