module HktFunctorWrongtype exposing (main)

-- NEGATIVE (A5 U3) — THE RESOLVED INSTANCE'S CONSTRUCTOR MEETS THE WRONG
-- ARGUMENT: A PLAIN `cannot unify`, NOT A KIND ERROR.
--
-- The table holds ONE `Functor` instance (over List), so the consumer's
-- parametric `given Functor f` RESOLVES to it — `f := List` — and the call's
-- argument `Just 7` (`Maybe number`) then has to unify with `List a`:
--
--   err type error at 50:5: cannot unify List Int with Prelude.Maybe number
--
-- The row is the composition's SOUND refusal. Note where the failure lands:
-- the constraint RESOLVED (there is no "no instance" and no ambiguity), the
-- dictionary is inserted, and the ordinary unifier refuses the argument. A
-- resolver that let the instance be chosen per CALL would pick the same
-- dictionary and fail identically; one that chose by the ARGUMENT would accept
-- `Maybe` with the List dictionary and print garbage. This row pins that the
-- choice is the CONSTRAINT's, and the argument must fit it.
--
-- `List Int` (not `List a`) because `String.fromInt : Int -> String` pins the
-- element type before the argument is unified. The asymmetry in the message is
-- the corpus's own: the builtin `List` prints bare while `Maybe` lives in the
-- Prelude module and prints qualified, exactly as `hkt_mismatch` shows.
--
-- WOULD FAIL: a resolution that left `f` free (the argument would bind
-- `f := Maybe` and this program would COMPILE — the wrong dictionary, silently
-- accepted), an instance lookup keyed on the argument's head, and a kind
-- refusal here instead of the unifier's message (the kinds AGREE: List and
-- Maybe are both `Type -> Type`; it is the ARGUMENT that does not fit).


type Functor f
    = Functor { fmap : (a -> b) -> f a -> f b }


given functorList : Functor List
functorList =
    Functor { fmap = map }


fmap : (given Functor f) -> (a -> b) -> f a -> f b
fmap d g xs =
    case d of
        Functor r ->
            r.fmap g xs


main : String
main =
    fmap String.fromInt (Just 7)
