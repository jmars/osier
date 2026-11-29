module LensDictCase exposing (main)

-- A4 U2's BOUNDARY, PINNED (the p2d class, in the lens's own types).
--
-- The natural spelling of a lens builder/field — the dictionary argument CASED
-- and its `fmap` field projected inside the polytype record field — is REFUSED
-- on the landed checker (main @04a24f2 = A4 U0 + U1). MEASURED
-- verdict, verbatim:
--
--   err type error at 55:21: type variable a is rigid (from the signature) and
--   cannot be unified with {name:String, age:a}
--
-- This row is the future checker unit's RED-FIRST pin: the accepted spelling
-- keeps every dictionary case in a plain top-level function whose `f` is a
-- flexible variable (`Lens.mapD`), and the field is an APPLICATION of a helper
-- (`Lens.runFor`), never a lambda. See examples/research/lenses/README.md.
--
-- The seat is NOT the binder and NOT the record field: a dictionary at a
-- CONCRETE type fails identically with no binder at all --
-- `fmapI : Functor Identity -> (Int -> Int) -> Identity Int -> Identity Int`
-- with `case d of Functor r -> r.fmap g xs` refuses `... cannot be unified with
-- Int` at the projection. A case whose branch IGNORES the payload compiles, and
-- a record-alias dictionary projected outside a case compiles; it is the
-- PROJECTION TAKEN INSIDE a case on a non-flex constructor parameter.

type Identity a
    = Identity a


type Functor f
    = Functor { fmap : (a -> b) -> f a -> f b }


functorIdentity : Functor Identity
functorIdentity =
    Functor { fmap = \g (Identity a) -> Identity (g a) }


type alias Lens s t a b =
    { run : (type f. Functor f -> (a -> f b) -> s -> f t)
    , get : s -> a
    }


type alias Person =
    { name : String, age : Int }


age : Lens Person Person Int Int
age =
    { run =
        \d k s ->
            case d of
                Functor r ->
                    r.fmap (\b -> { name = s.name, age = b }) (k s.age)
    , get = .age
    }


main : String
main =
    String.fromInt (age.get { name = "jo", age = 36 })
