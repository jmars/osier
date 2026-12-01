module HktFunctorAmbig exposing (main)

-- NEGATIVE (A5 U3) — TWO INSTANCES OF THE CLASS, ONE PARAMETRIC CONSUMER:
-- THE ADMITTED AMBIGUITY, REFUSED BY NAME.
--
-- The unit's scoped table holds TWO `Functor` instances (`functorList` and
-- `functorMaybe`). The consumer's constraint `Functor f` has a FLEX `f`, so
-- both candidates' heads unify with it and uniqueness-per-resolution fails at
-- the CONSTRAINT's own node:
--
--   err type error at 45:8: ambiguous instance for HktFunctorAmbig.Functor f: HktFunctorAmbig, HktFunctorAmbig
--
-- The class parameter renders as `f` since P8 (`Rep.namesFor` gives a KArrow
-- variable the next CONSTRUCTOR letter); this comment's older text claimed the
-- prettier was parked — it landed. The message is still unambiguous about WHICH
-- class and which modules. Both candidates are in the SAME module, so the
-- module list repeats.
--
-- This is the row that EXPLAINS the two-fixture split of the positives: v1's
-- resolution is once per callee clause and ambiguity is refused rather than
-- guessed (docs/implicits.md §5.7, the `a3_given_ambig` shape). Over-refusal
-- is the documented price; a wrong pick would be a soundness hole, and this
-- row makes sure the refusal is loud.
--
-- WOULD FAIL: a resolver that picked the FIRST candidate (this program would
-- COMPILE — with the List dictionary, silently wrong for a Maybe argument), one
-- that resolved per CALL (the same), and a message that named only one module
-- or dropped the class's name (the row pins the whole sentence).


type Functor f
    = Functor { fmap : (a -> b) -> f a -> f b }


given functorList : Functor List
functorList =
    Functor { fmap = map }


given functorMaybe : Functor Maybe
functorMaybe =
    Functor { fmap = Maybe.map }


fmap : (given Functor f) -> (a -> b) -> f a -> f b
fmap d g xs =
    case d of
        Functor r ->
            r.fmap g xs


main : String
main =
    "no"
