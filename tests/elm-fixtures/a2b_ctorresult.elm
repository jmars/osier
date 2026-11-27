module A2bCtorResult exposing (main)

-- NEGATIVE (A2b U1) — A CONSTRUCTOR RESULT IS STILL REFUSED, BY NAME.
--
-- The ctor's result annotation is not on the scheme's arrow spine: it IS the
-- constructed type. A `TForall` there would make the constructor answer a
-- first-class polytype.
--
-- Pinned substring: `a `type` binder is allowed only in a function's argument
-- or result position, a record field, or a let annotation`.


type Box
    = MkBox : Int -> (type a. a -> a)


main : Int
main =
    0
