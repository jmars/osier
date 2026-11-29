module HktFunctorMaybe exposing (main)

-- POSITIVE (A5 U3) — THE SAME CLASS, ITS OWN MODULE, THE OTHER CONSTRUCTOR.
--
-- `hkt_functor_list`'s twin with `Functor Maybe` and `Just 7`. The class and
-- the consumer are TEXTUALLY the same as the List fixture's; what changes is
-- the INSTANCE and therefore which constructor `f` resolves to. The two
-- fixtures are separate modules for a MEASURED reason, not tidiness:
-- resolution runs ONCE per callee clause against the scoped table (plan §0
-- P19, docs/implicits.md §5.7), so two `Functor` instances in ONE module make
-- the parametric consumer refuse at its own signature —
-- `ambiguous instance for …Functor a: …, …` (the `hkt_functor_ambig` row). One
-- instance per parametric consumer per module is the v1 rule, and this row is
-- its second half: the SAME class works over a DIFFERENT constructor when the
-- table holds exactly one.
--
-- THE VALUE: `fmap String.fromInt (Just 7)` — the argument binds `f := Maybe`
-- (unifier rule (ii): `f a ~ Maybe Int`), so `a := Int`, `b := String` and the
-- result is `Maybe String`, which `render` unwraps. The result being `Maybe
-- String` and not `String` is the composition doing its job: the constructor
-- variable is genuinely the constructor of the RESULT type.
--
-- NOT RED-FIRST, BY DESIGN (the plan's §6 U3: EXPECT ZERO src change). This
-- program needed no U3 code; the row pins that a SECOND instance of the same
-- class, in a different module, resolves to its own dictionary.
--
-- WOULD FAIL: an instance table keyed by the class NAME alone (the Maybe
-- instance would be invisible, or the List one chosen — the wrong dictionary
-- would print the list map's answer or refuse), a `Maybe.map` whose type is
-- not `(a -> b) -> Maybe a -> Maybe b` at the instance's scheme, and a
-- resolution that needed the constraint CONCRETE (the `given Functor f` is
-- parametric here, exactly as in the List fixture).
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
