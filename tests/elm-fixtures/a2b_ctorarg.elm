module A2bCtorArg exposing (main)

-- NEGATIVE (A2b U1) — A CONSTRUCTOR ARGUMENT IS STILL REFUSED, BY NAME.
--
-- A constructor's arguments fold into the ctor scheme's arrow domains, so the
-- CONVERTED walk would call this position legal; the SYNTACTIC walk
-- (`Env.constructorBadBinder` -> `annotationBadBinder False`) refuses it at its
-- own node because a constructor's argument is not a function's argument — the
-- value it stores would be a first-class polytype, which A2b does not admit.
-- The stricter of the two halves is the rule.
--
-- Pinned substring: `a `type` binder is allowed only in a function's argument
-- or result position, a record field, or a let annotation`.


type Box
    = Box (type a. a -> a)


main : Int
main =
    0
