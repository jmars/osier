module BadType exposing (main)

-- S1 document fixture: a SECOND, different document, so the gate can prove a
-- didChange really replaces the text (the mock's byte count + sha change).


main =
    greet 41


greet who =
    String.append "hello, " who
