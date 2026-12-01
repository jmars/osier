module G13ChainThreeCase exposing (main)

-- UNSOUND ACCEPT (G13, MEASURED): the two-step chain hole at depth three.
-- `bad` refines the row once (the Here witness), then refines the tail TWO
-- more times with inner cases, and returns the row THREE cells down at
-- `HList rho`. The types say the result's x cell is 1; the running program
-- reads 4. Sound value: 1.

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
                    case rest2 of
                        HCons _ _ rest3 ->
                            rest3

                        HNil ->
                            xs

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


mkw : type rho. HList rho -> HList { w : Int | rho }
mkw rest =
    HCons (Label "w") 4 rest


list : HList { x : Int, y : Int, z : Int, w : Int }
list =
    mkx (mky (mkz (mkw HNil)))


main : Int
main =
    hget (Here (Label "x")) (bad (Here (Label "x")) list)
