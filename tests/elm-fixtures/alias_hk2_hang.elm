module AliasHk2Hang exposing (main)

-- RED-FIRST (A4 U0, Finding B): an alias of an alias at a CONSTRUCTOR
-- position. `Hk g = g Int` and `Hk2 g = Hk g` shared sentinel -1, so expanding
-- `Hk2 List` substituted `-1 := List` into a body whose own generic was also
-- `-1` — MEASURED on the pristine tree: HANG, killed at 60 s (rc 124). With
-- per-alias sentinel ranges the outer sentinel survives the inner expansion
-- and the program runs natively.
type alias Hk g = g Int


type alias Hk2 g = Hk g


xs : Hk2 List
xs =
    [ 1, 2 ]


main : String
main =
    String.fromInt (List.sum xs)
