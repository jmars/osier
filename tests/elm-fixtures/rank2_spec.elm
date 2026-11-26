module Rank2Spec exposing (main)

-- RANK-2 U2 (A2) — THE SPEC ACCEPT: a rank-2 argument that is a NAMED VALUE.
--
-- `poly` has its own pre-existing `type a.` HEAD prefix signature, so its
-- call-site type is the ordinary rank-1 instantiation `b -> b`. `use` expects
-- `(type a. a -> a)`, so the argument check sees a monotype whose variable is
-- still FREE and unifies it with the SKOLEM — `∀b. b -> b` is an INSTANCE of
-- `∀a. a -> a`, which is an instantiation, not a unification of two polytypes.
--
-- THE OTHER DIRECTION IS THE NEGATIVE (`checkInferredArg`'s TForall arm): when
-- the argument's own type ZONKS to a `TForall` (a callee's rank-2 pattern
-- variable passed along — `outer g = use g`), it is flex-instantiated FIRST;
-- the unifier refuses two polytypes by name otherwise.
--
-- Value: the same "1|x" as `rank2_id`, reached through a value instead of a
-- lambda — which is why the two rows are separate: a checker that only handles
-- syntactic lambdas passes `rank2_id` and fails this one.


poly : type a. a -> a
poly x =
    x


use : (type a. a -> a) -> String
use g =
    String.fromInt (g 1) ++ "|" ++ g "x"


main : String
main =
    use poly
