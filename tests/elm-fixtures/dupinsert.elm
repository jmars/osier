module DupInsert exposing (main)

-- NEGATIVE (ledger #550) — A DUPLICATE CREATED THROUGH THE INSERTION DOOR.
--
-- `{ base | x <- 9 }` is the free extension: the pair is PREPENDED, so
-- inserting a label `base` ALREADY carries leaves the old pair unreachable
-- behind the new one (`r.x` reads the head, and `Record.remove "x"` drops that
-- head and exposes a row no read expects). This used to COMPILE, and the row it
-- built died at run time in the word arm:
--
--   (Record.remove "x" r).x
--     -> qbe-rt: word arm: element base of a word that is neither a fixnum nor
--        a heap object (...001) - an immediate (nil/true/false/error) has no
--        elements, so a vecload/vecstore/vecaddr on it would read another
--        layout's bytes. Refusing.
--
-- MEASURED on main's compiler.js (built 16:42, before the insertion seat was
-- closed), exit 1.
--
-- The refusal is the SAME one the literal (`dupfield`) and pattern seats raise,
-- and it names the label the programmer inserted. Overwriting a field the base
-- already has is the UPDATE setter's job and stays legal (`{ r | x = v }`,
-- pinned by `insrec` and the update rows); inserting a label that is ABSENT is
-- what the free extension is for (`insrec`), and stays legal too.
--
-- The expected value is the refusal in expected/dupinsert.txt, NOT a program.

main =
    let
        base =
            { x = 1, y = 2 }

        r =
            { base | x <- 9 }
    in
    r.x
