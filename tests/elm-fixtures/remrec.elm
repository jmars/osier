module Remrec exposing (main)

-- RECORD REMOVAL on a LEGAL row: `Record.remove` drops the named field from a
-- record that carries it EXACTLY ONCE, and the rest of the row survives (the
-- trusted body returns `rest` on a match — the paper's `restrict`).
--
-- The duplicate-label demo this fixture used to run — `{ x = 1, x = 2 }` remove
-- x -> `{ x = 2 }`, so `.x` selects 2 — is NO LONGER EXPRESSIBLE: a repeated
-- field label is refused by name at all three doors (literal, pattern,
-- insertion; ledger #550, pinned by dupfield / links_dup / dupinsert). What
-- remains here is the removal itself on both a two-field row and a row whose
-- removed label is its head, read through the field that survives.

main =
    let
        r1 =
            Record.remove "x" { x = 1, y = 2 }

        a =
            r1.y

        r2 =
            Record.remove "x" { x = 5, y = 6 }

        b =
            r2.y
    in
    a + b
