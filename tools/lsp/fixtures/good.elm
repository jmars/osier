module Good exposing (main)

-- S1 document fixture: an ordinary well-formed source.  The mock peer ignores
-- the content in S1 (it states the BYTES it received), so this file's job is to
-- be a realistic document for the smoke gate: comments, strings, and a call.


main =
    greet "osier"


greet who =
    String.append "hello, " who
