module G13TailInnerNested exposing (main)

type Has l t rho
    = Here : Has l t { l : t | rho }


type HList rho
    = HNil : HList {}
    | HCons : t -> HList rho -> HList { l : t | rho }


bad : type l t rho. Has l t rho -> HList rho -> HList rho
bad h xs =
    case h of
        Here ->
            case xs of
                HCons _ rest ->
                    rest

                HNil ->
                    xs


main : Int
main =
    0
