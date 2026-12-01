module G13ChainTwoCase exposing (main)

type Has l t rho
    = Here : Label l -> Has l t { l : t | rho }
    | There : Has l t rho -> Has l t { k : s | rho }


type HList rho
    = HNil : HList {}
    | HCons : Label l -> t -> HList rho -> HList { l : t | rho }


hget : type l t rho. Has l t rho -> HList rho -> t
hget h xs =
    case ( h, xs ) of
        ( Here _, HCons _ x _ ) ->
            x

        ( There h2, HCons _ _ rest ) ->
            hget h2 rest


bad : type l t rho. Has l t rho -> HList rho -> HList rho
bad h xs =
    case ( h, xs ) of
        ( Here _, HCons _ _ rest ) ->
            case rest of
                HCons _ _ rest2 ->
                    rest2

                HNil ->
                    xs

        _ ->
            xs


mkx : type rho. HList rho -> HList { x : Int | rho }
mkx rest =
    HCons (Label "x") 1 rest


mky : type rho. HList rho -> HList { y : Int | rho }
mky rest =
    HCons (Label "y") 2 rest


mkz : type rho. HList rho -> HList { z : Int | rho }
mkz rest =
    HCons (Label "z") 3 rest


-- The types say this list's x cell is 1.
list : HList { x : Int, y : Int, z : Int }
list =
    mkx (mky (mkz HNil))


main : Int
main =
    hget (Here (Label "x")) (bad (Here (Label "x")) list)
