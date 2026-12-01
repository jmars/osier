module G13PosRebuild exposing (main)

type Box l t rho
    = MkBox : Label l -> t -> Box l t { l : t | rho }


val : type l t rho. Box l t rho -> t
val b =
    case b of
        MkBox _ v ->
            v


rebuild : type l t rho. Box l t rho -> Box l t rho
rebuild b =
    case b of
        MkBox lbl v ->
            MkBox lbl v


main : Int
main =
    val (rebuild (MkBox (Label "x") 42))
