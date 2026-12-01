module G13PosEval exposing (main)

type Expr a
    = IntLit : Int -> Expr Int
    | Pair : Expr a -> Expr b -> Expr ( a, b )


eval : type a. Expr a -> a
eval e =
    case e of
        IntLit n ->
            n

        Pair l r ->
            ( eval l, eval r )


main : Int
main =
    Tuple.first (eval (Pair (IntLit 7) (IntLit 2))) + 35
