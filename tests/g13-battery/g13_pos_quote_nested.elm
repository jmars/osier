module G13PosQuoteNested exposing (main)

-- POSITIVE (the AMBIENT store is the store before the NEAREST enclosing
-- branch, so an OUTER branch's refinement is ambient at an inner one):
-- `q`'s template reads the outer `MkBox` branch's field `x`, and it typechecks
-- because the inner `case f of` clause's ambient store is taken at the inner
-- branch, where the outer row equation is live. SOUND: `MkBox` cannot be built
-- without a row that has `x`, so the residual's `r.x` is a real field read for
-- every value the branch can see — the same class as the direct `r.y` quote
-- (the signature mentions y; the ctor guarantees x). Prints the residual text
-- `r.x`.

type Box rho
    = MkBox : Box { x : Int | rho }


type Flag
    = On
    | Off


q : type rho. { rho | y : Int } -> Box rho -> Flag -> Code Int
q r b f =
    case b of
        MkBox ->
            case f of
                On ->
                    .[ r.x ].

                Off ->
                    .[ r.y ].


main : String
main =
    render (q { x = 0, y = 1 } MkBox On)
