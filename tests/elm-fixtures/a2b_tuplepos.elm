module A2bTuplePos exposing (main)

-- NEGATIVE (A2b U1) — A TUPLE ELEMENT IS STILL REFUSED, BY NAME.
--
-- A2b legalizes three positions (a function's argument, an arrow's RESULT, a
-- record field) plus a `let` annotation's own scheme. A TUPLE element is not
-- one of them: the element sits off the arrow spine, so a `TForall` there is a
-- first-class polytype in a data position.
--
-- Both halves of the rule say so: the syntactic walk (`Env.mispositioned`
-- descends into a tuple with both flags False) and the converted walk
-- (`polyPositionsOk`'s `TTuple` arm). The refusal is the position rule's name,
-- at the binder's own node.
--
-- Pinned substring: `a `type` binder is allowed only in a function's argument
-- or result position, a record field, or a let annotation`.


use : ( (type a. a -> a), Int ) -> Int
use p =
    0


main : Int
main =
    0
