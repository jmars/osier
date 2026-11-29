module HktPeruse exposing (main)

-- POSITIVE (A5 U3) — PER-USE INDEPENDENCE: ONE `f a` SIGNATURE, TWO
-- CONSTRUCTORS, ONE MODULE.
--
-- The U2 review's nice-to-have pin (handoff-a5-u2-review, finding 1): the
-- mechanism was verified by probe but no gate row walked it. `idk : f a -> f a`
-- is quantified over BOTH `f` (a `Type -> Type` constructor variable) and `a`;
-- `instantiate` freshens every quantifier at each use, so the two calls below
-- get INDEPENDENT `f`s — `List` for the first, `Maybe` for the second:
--
--   idk [ 1, 2 ]  : List Int      (f := List,   a := Int)
--   idk (Just "s") : Maybe String (f := Maybe,  a := String)
--
-- THE FAILURE THIS ROW MAKES VISIBLE: if `freeVars`/`collectVars` forgot a
-- stuck `TApp`'s HEAD, `f` would not be a quantifier of the scheme and the
-- second call would meet the FIRST call's `List` — a regression that fails
-- CLOSED at a later call with no row moving (the invisible-arm class). A gate
-- row at two different constructors is the falsifier.
--
-- Output: "2|s" (the list's length, then the unwrapped string).


idk : f a -> f a
idk x =
    x


showMaybe : Maybe String -> String
showMaybe m =
    case m of
        Just s ->
            s

        Nothing ->
            "none"


main : String
main =
    String.fromInt (List.length (idk [ 1, 2 ])) ++ "|" ++ showMaybe (idk (Just "s"))
