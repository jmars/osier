module UserMidWordEntryRun exposing (main)

-- F9's value-ABI control: the ordinary call route into the same four word-ABI
-- defuns (no driver, no dispatch).  answer(1) = 7 + 3 + (-1) = 9, so this golden
-- is load-bearing on all three of `zero`/`add2`/`neg` being CALLED correctly —
-- the by-name rows beside it are what measure the DRIVER's route.
main =
    UserMidWordEntry.answer 1
