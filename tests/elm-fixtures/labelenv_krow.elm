module LabelenvKrow exposing (main)

-- NEGATIVE (D4b N10, THE KIND RESTRICTION — D-a).
--
-- Here the equation's TARGET is a ROW variable (`rho ~ { x : Int | rho' }`,
-- pushed by matching `MkBox`), not a KType variable: `needX r` is a use whose
-- record type lives in the store, exactly the shape the new rule discharges —
-- but for a KRow target that is `selDisch`'s territory, and this unit does not
-- widen to it. The refusal is today's, byte-identical.
--
-- The row is what stops a later widening of `dischargeRecord` from moving the
-- `rowgadt_*` world silently: it must stay `err … cannot be unified with
-- {y:Int| a}`.

type Box rho
    = MkBox : Box { x : Int | rho }


needX : { x : Int | rho } -> Int
needX r =
    r.x


f : type rho. { rho | y : Int } -> Box rho -> Int
f r b =
    case b of
        MkBox ->
            needX r


main : Int
main =
    f { y = 1 } (MkBox { x = 2, y = 1 })
