module A5FunctorMaybe exposing (main)

-- A5 — THE SAME CLASS, ITS OWN MODULE, THE OTHER CONSTRUCTOR.
--
-- `Functor.elm`'s twin. The class and the consumer are textually the same; what
-- changes is the INSTANCE (`Functor Maybe`) and therefore which constructor the
-- consumer's `f` resolves to. The two programs are separate modules for a
-- MEASURED reason: resolution runs ONCE per callee clause against the scoped
-- instance table (docs/implicits.md §5.7), so two `Functor` instances in one
-- module make the parametric consumer refuse at its own signature —
-- `ambiguous instance for …Functor a: …, …` (gate row `hkt_functor_ambig`).
-- One instance per parametric consumer per module is the v1 rule, and this file
-- is its other half: the SAME class, over a DIFFERENT constructor, with the
-- table holding exactly one.
--
-- THE VALUE: `fmap String.fromInt (Just 7)` binds `f := Maybe` from the
-- argument (`f a ~ Maybe Int`, unifier rule (ii)), so `a := Int`, `b :=
-- String`, and the RESULT type is `Maybe String` — the constructor variable is
-- genuinely the constructor of the result, not a decoration on the argument.
-- `render` unwraps it.
--
-- Output: "7".


type Functor f
    = Functor { fmap : (a -> b) -> f a -> f b }


given functorMaybe : Functor Maybe
functorMaybe =
    Functor { fmap = Maybe.map }


fmap : (given Functor f) -> (a -> b) -> f a -> f b
fmap d g xs =
    case d of
        Functor r ->
            r.fmap g xs


render : Maybe String -> String
render m =
    case m of
        Just s ->
            s

        Nothing ->
            "none"


main : String
main =
    render (fmap String.fromInt (Just 7))
