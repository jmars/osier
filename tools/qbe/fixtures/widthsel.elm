module WidthSelRun exposing (main)

-- THE `@w32`/`@w64` SELECTION'S PIN (width phase 1, sub-phase 1): ONE driver
-- program, and the `.mid` beside it carries a defun PAIR under one key.  The
-- two rows around this file compile the same two sources and differ ONLY in
-- QBE_WORDWIDTH, so the number they print IS the variant the checker
-- selected:
--
--   QBE_WORDWIDTH=64 -> 8   (run-elm-gate's `widthsel`)
--   QBE_WORDWIDTH=32 -> 4   (`widthsel-w32`)
--
-- See WidthSel.mid for why the pair exists before any runtime region moves.
main =
    WidthSel.probe 0
