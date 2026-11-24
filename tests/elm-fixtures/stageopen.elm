module StageOpen exposing (main)

-- NEGATIVE 2: an UNTERMINATED quote.  The scan is raw text, so EOF is a legal
-- end of text; the closing `>.` is therefore checked by name, and the message
-- says which construct is open instead of a far-away dead end.

main : String
main = .< "never closed"
