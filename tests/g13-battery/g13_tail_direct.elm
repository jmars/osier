module G13TailDirect exposing (main)

type Has l t rho
    = Here : Has l t { l : t | rho }
    | There : Has l t rho -> Has l t { k : s | rho }


type HList rho
    = HNil : HList {}
    | HCons : t -> HList rho -> HList { l : t | rho }


bad : type l t rho. Has l t rho -> HList rho -> HList rho
bad h xs =
    case ( h, xs ) of
        ( Here, HCons _ rest ) ->
            rest

        ( There h2, HCons _ rest ) ->
            bad h2 rest


main : Int
main =
    0
