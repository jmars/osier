module DupField exposing (main)

-- NEGATIVE (ledger #550) — A DUPLICATE RECORD FIELD MUST BE REFUSED BY NAME.
--
-- This used to COMPILE: the row carried two `user` fields and the first one won
-- every access, so `main.user` answered 1 with nothing said about the field that
-- could never be read. The refusal lives in the checker's record-literal fold
-- (`Type.Infer`, the fold that builds the row from the setters), which is the
-- same place the field labels are still in hand, so the message can name the
-- label the program wrote.
--
-- The STAGING twin is `links_dup` (two same-labelled routes generate exactly
-- this literal as stage-1 text; stage 2 re-typechecks it and now refuses it).
--
-- The expected value is the refusal in expected/dupfield.txt, NOT a program.

main =
    { user = 1, user = 2 }
