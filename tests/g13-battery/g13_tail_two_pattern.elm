module G13TailTwoPattern exposing (main)

type Has l t rho
    = Here : Has l t { l : t | rho }


type HList rho
    = HNil : HList {}
    | HCons : t -> HList rho -> HList { l : t | rho }


bad : type l t rho. Has l t rho -> HList rho -> HList rho
bad h xs =
    case ( h, xs ) of
        ( Here, HCons _ (HCons _ rest2) ) ->
            rest2

        _ ->
            xs


main : Int
main =
    0
