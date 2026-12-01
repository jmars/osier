module G13DischargeOccurs exposing (main)

type Box a
    = MkBox : a -> Box (List a)


bad : type a. Box a -> a
bad b =
    case b of
        MkBox v ->
            v


main : Int
main =
    0
