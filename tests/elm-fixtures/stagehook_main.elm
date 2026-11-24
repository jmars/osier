module StageHookMain exposing (main)

-- H4: the STAGE-2 program, compiled TOGETHER with the module the generator
-- emits.  `StageHookSpec` is NOT a source of this group: it arrives as text
-- from `StageHookGen.emit` through the staging dir, and this import is what
-- makes the hook's job real (the generated module must exist, typecheck and
-- lower before this program can be built at all).
import StageHookSpec exposing (classify)


-- "20:30:0": the two description-list entries the generator unrolled, then the
-- fallback arm.  Each part discriminates — a dropped arm answers 0, an arm
-- that ignored its value answers the entry INDEX (1/2/3) instead of n * 10.
main : String
main =
    String.fromInt (classify "two")
        ++ ":"
        ++ String.fromInt (classify "three")
        ++ ":"
        ++ String.fromInt (classify "nope")
