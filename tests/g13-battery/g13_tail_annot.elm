module G13TailAnnot exposing (main)

type Has l t rho
    = Here : Has l t { l : t | rho }


type HList rho
    = HNil : HList {}
    | HCons : t -> HList rho -> HList { l : t | rho }


bad : type l t rho. Has l t rho -> HList rho -> HList rho
bad h xs =
    case ( h, xs ) of
        ( Here, HCons _ rest ) ->
            let
                ys : HList rho
                ys = rest
            in
            ys

        _ ->
            xs


main : Int
main =
    0
