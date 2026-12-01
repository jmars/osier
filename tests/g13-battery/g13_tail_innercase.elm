module G13TailInnercase exposing (main)

type Has l t rho
    = Here : Has l t { l : t | rho }


type HList rho
    = HNil : HList {}
    | HCons : t -> HList rho -> HList { l : t | rho }


type Flag
    = On
    | Off


bad : type l t rho. Has l t rho -> HList rho -> Flag -> HList rho
bad h xs f =
    case ( h, xs ) of
        ( Here, HCons _ rest ) ->
            case f of
                On ->
                    rest

                Off ->
                    xs

        _ ->
            xs


main : Int
main =
    0
