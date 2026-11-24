module RowgadtLvar exposing (main)

-- A7a's ACCEPTANCE PROGRAM (docs/research/label-variables.md §8.2): `Has l t
-- rho` with `l` a VARIABLE. `Here`'s row field is the label INDEX, not the
-- literal "l", so the witness `Here` type-checks over the concrete row
-- `{ x : Int }` — before A7a the same program was `missing field l` — and the
-- render answers "(1 + x)".
--
-- `l` is a label variable because `Here`'s result annotation has `l` as a
-- field AND as a bare type-variable argument of `Has` (§5.2's constructor
-- rule; no parser change). `There`'s `k` is only ever a label, so it stays a
-- literal: the extension label is not label-polymorphic without the label as
-- a term (that is A3's door, label-variables.md §8.4).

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
