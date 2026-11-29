module UserMidFloatcallRun exposing (main)

-- F10: the end-to-end row for A CALL TO A `-> float` DEFUN IN A FLOAT POSITION.
-- This Osier module calls the mid-c defun `UserMidFloatcall.answer`
-- (user-mid-floatcall.mid), whose body negates a call, passes a call as a
-- `float` argument and multiplies a call by `-1.0` — then adds them and boxes
-- the sum with `mkflt`.
--
-- The printed `-Infinity` is the BEHAVIOURAL proof that `-(Mod.f(x))` is a
-- FLOAT negation: `neg(+0)` is `-0`, `1.0 f/ -0.0` is `-Infinity`.  On the base
-- tree the same source did not compile (`qbe: float-word position holds a
-- non-float raw node (rawBin)`) — the red-first state this fixture was written
-- against — so the golden is load-bearing against the whole unit, not against a
-- spelling.
main =
    UserMidFloatcall.answer 0
