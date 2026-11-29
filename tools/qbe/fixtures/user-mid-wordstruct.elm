module UserMidWordStructRun exposing (main)

-- F9 fix round's value-ABI control: the ordinary call route into the struct
-- parameter (no driver, no dispatch).  answer(1) = take({1,2}) = 1, so the
-- golden is load-bearing on the struct-VALUE parameter being CALLED correctly —
-- the by-name rows beside it are what measure the DRIVER's route.
main =
    UserMidWordStruct.answer 1
