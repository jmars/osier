module G13Existential exposing (main)

type Some
    = Some : a -> Some


bad : Some -> Int
bad s =
    case s of
        Some v ->
            v


main : Int
main =
    0
