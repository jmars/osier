module UserMidWordparamRun exposing (main)

-- The DRIVER for user-mid-wordparam.mid: F7's pin — a `word` (or `*T`) param of
-- a VALUE-ABI defun used in a raw position.  Every load-bearing line is in the
-- .mid; this module only calls each shape and hands the answers to the
-- runtime's printer, so the golden is one list and each slot is a claim.
--
-- Slots (the .mid's header has the table): 41 42 77 100 82 43 8.
--
-- The argument passed to each wrapper is unused (see the .mid's header: a
-- value-ABI call site cannot stage a raw word argument, so the wrappers drive
-- their callees with literals).
import UserMidWordparam

main =
    [ UserMidWordparam.box 0
    , UserMidWordparam.inc 0
    , UserMidWordparam.echo 0
    , UserMidWordparam.cmp 0
    , UserMidWordparam.alias 0
    , UserMidWordparam.flat 0
    , UserMidWordparam.assign 0
    ]
