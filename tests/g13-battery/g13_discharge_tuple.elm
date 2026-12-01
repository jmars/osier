module G13DischargeTuple exposing (main)

type Expr a
    = Pair : Expr a -> Expr b -> Expr ( a, b )


bad : type a. Expr a -> a
bad e =
    case e of
        Pair l _ ->
            bad l


main : Int
main =
    0
