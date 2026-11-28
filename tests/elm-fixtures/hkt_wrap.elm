module HktWrap exposing (main)

-- POSITIVE (A5 U2) — A CONSTRUCTOR VARIABLE IN A DECLARATION, AND THE
-- REDUCTION AT A PATTERN.
--
-- `type Wrapped f = W (f Int)` makes f a `Type -> Type` parameter (the
-- DECLARATION clause of `collectFileTypeKinds`, so every constructor's scheme
-- kinds it the same way), and W's scheme is `f Int -> Wrapped f`.
--
-- At `W (B 5)` the unifier's rule (ii) reads the argument's type `Box number`,
-- binds `f := Box` and unifies `Int ~ number`; `zonk`'s reduction then makes W's
-- argument `Box Int`, which is what lets the PATTERN `W (B n)` match a
-- `Box Int` value — a stuck application reaching the pattern checker would read
-- as an abstract type.
--
-- Output: "5".


type Wrapped f
    = W (f Int)


type Box a
    = B a


w : Wrapped Box
w =
    W (B 5)


main : String
main =
    case w of
        W (B n) ->
            String.fromInt n
