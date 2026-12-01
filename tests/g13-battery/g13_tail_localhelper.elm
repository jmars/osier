module G13TailLocalhelper exposing (main)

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
                keep : HList rho -> HList rho
                keep a = a

                ys = keep rest
            in
            ys

        _ ->
            xs


main : Int
main =
    0
