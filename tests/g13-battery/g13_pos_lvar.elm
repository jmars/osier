module G13PosLvar exposing (main)

-- POSITIVE (the row-GADT witness path at a CONCRETE row): Here's label index
-- commits from the row rather than from a label term, and render reads the
-- witness's variable. Sound accept: prints "(1 + x)".

type Has l t rho
    = Here : Has l t { l : t | rho }
    | There : Has l t rho -> Has l t { k : s | rho }


type Expr rho a
    = Lit : Int -> Expr rho Int
    | Var : String -> Has l a rho -> Expr rho a
    | Add : Expr rho Int -> Expr rho Int -> Expr rho Int


render : Expr { x : Int } Int -> String
render e =
    case e of
        Lit n ->
            String.fromInt n

        Var s _ ->
            s

        Add a b ->
            "(" ++ render a ++ " + " ++ render b ++ ")"


prog : Expr { x : Int } Int
prog =
    Add (Lit 1) (Var "x" Here)


main : String
main =
    render prog
