module G13DischargeWrong exposing (main)

type Expr a
    = IntLit : Int -> Expr Int


bad : type a. Expr a -> a
bad e =
    case e of
        IntLit _ ->
            "not an int"


main : Int
main =
    0
