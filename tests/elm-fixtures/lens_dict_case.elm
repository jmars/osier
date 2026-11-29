module LensDictCase exposing (main)

-- POSITIVE (A4: the existential payload seat) — THE NATURAL LENS SPELLING:
-- the dictionary argument CASED inside the polytype record field, its `fmap`
-- projected in the branch.
--
-- A4 U2 pinned this as a REFUSAL, measured on the landed checker (U0 +
-- U1):
--
--   err type error at 55:21: type variable a is rigid (from the signature) and
--   cannot be unified with {name:String, age:a}
--
-- THE SEAT FLIPS IT: measured natively `"36"` on the fixed tree, the same
-- value the library spelling prints. The seat was never the binder and never
-- the record field — the same shape at a CONCRETE `Functor Identity` with no
-- binder at all refused identically (`lens_dict_proj`'s program: `... cannot
-- be unified with Int`). It was the QUANTIFICATION POSITION of the ctor's
-- payload variables: `a`/`b` are free in the ctor's ARGUMENT and absent from
-- its RESULT, so they were quantified at the CONSTRUCTOR, and a `case` bound
-- them as rigid existentials. A variable PRIVATE to one FUNCTION-typed field
-- of a record argument is now quantified AT THAT FIELD
-- (`Env.quantifyPayloadFields`), so the branch binds the payload as a record
-- whose field is a POLYTYPE and every projection instantiates it — the shape
-- the explicit spelling `{ fmap : (type a b. …) }` always had.
--
-- The library keeps its helper spelling (`Lens.mapD` + `Lens.runFor`: the case
-- in a plain top-level function at a flexible `f`) because both spellings now
-- work; this fixture pins that the DIRECT one is admitted too.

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
