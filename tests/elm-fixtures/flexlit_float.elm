module FlexlitFloat exposing (main)

-- POSITIVE (O1, the MARKER-VALIDATION witness): the SAME flex literal at a
-- FLOAT-indexed branch.  `number ~ Float` is legal — an integer literal IS a
-- `Float` when the context says so (`q : Float / q = 1` compiles, and the
-- native run below proves the VALUE is a real float, not an int with a float
-- type: `1 + 0.5` prints `1.5`).
--
-- WHY THIS ROW EXISTS: the fix discharges the branch result by substituting the
-- equation's body for the rigid index and re-unifying, which routes the pair
-- through `bindVar`'s `propagate`.  That is what makes the marker a CHECK
-- rather than a stamp:
--
--   * marker DROPPED (`addSubst` instead of `propagate`): `flexlit_string` and
--     `flexlit_boolnum` would compile — they red;
--   * literal DEFAULTED to `Int` at the branch exit: THIS row would refuse
--     (`cannot unify number with Float`) — it compiles and prints `1.5`;
--   * marker validated against the equation's body (the landed rule): Int and
--     Float accept, String and Bool refuse.  All four rows are registered.
--
-- docs/research/label-variables.md §15.3 predicted this shape would "still
-- refuse, correctly"; the measurement says otherwise, and this row is the
-- correction (a float-indexed `.[ 1 ].` is a float literal, exactly as the
-- no-quote form is).


type E a
    = F : E Float
    | I : E Int


pick : type a. E a -> a
pick e =
    case e of
        F ->
            1

        I ->
            2


main : Float
main =
    pick F + 0.5
