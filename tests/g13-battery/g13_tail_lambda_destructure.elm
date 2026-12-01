module G13TailLambdaDestructure exposing (main)

-- NEGATIVE (CONTROL FOR THE G13 CHAIN HOLE): the SAME two-step drop as
-- g13_chain_two_case, with the second destructure supplied by a LAMBDA
-- pattern instead of an inner `case`. A lambda pattern unifies globally (the
-- tail is BOUND in the substitution), so the middle link `rho' ~ {k | rho''}`
-- is visible to tailReachesHead and the drop is refused. An inner `case`
-- pushes the same equation in BRANCH mode and the store is dropped at branch
-- end, which is what opens the hole: the pair contrast is the diagnosis.

type Has l t rho
    = Here : Has l t { l : t | rho }


type HList rho
    = HNil : HList {}
    | HCons : t -> HList rho -> HList { l : t | rho }


bad : type l t rho. Has l t rho -> HList rho -> HList rho
bad h xs =
    case ( h, xs ) of
        ( Here, HCons _ rest ) ->
            (\(HCons _ rest2) -> rest2) rest

        _ ->
            xs


main : Int
main =
    0
