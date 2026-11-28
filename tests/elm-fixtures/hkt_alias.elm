module HktAlias exposing (main)

-- POSITIVE (A5 U2) — A PARAMETRISED TYPE ALIAS WHOSE PARAMETER IS APPLIED.
--
-- `type alias Hk g = g Int` is a type-level function. The alias clause of
-- `collectFileTypeKinds` kinds g `Type -> Type`, so `Hk List` checks List at
-- that kind (arity 1 — the declaration seat's job), and the expansion
-- substitutes the BARE constructor `List` for the head; `zonk` then reduces
-- `TApp (TCon "List" []) [Int]` to `List Int`, which is what `[ 1 ]` unifies
-- against.
--
-- Output: "1".


type alias Hk g =
    g Int


xs : Hk List
xs =
    [ 1 ]


main : String
main =
    String.fromInt (List.length xs)
