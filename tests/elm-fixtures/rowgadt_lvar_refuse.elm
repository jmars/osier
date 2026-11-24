module RowgadtLvarRefuse exposing (main)

-- NEGATIVE (A7a): a label variable can be UNIFIED but not PROJECTED THROUGH.
-- `Here`'s field label IS the signature's label index `l` (a skolem here), and
-- the body spells the field literally, so the selection cannot be tied to it:
-- the refinement `rho ~ { l : t | rho' }` is not readable by name.
--
-- This is the shape label-variables.md §8.3's P4 names (selection through a
-- label variable must be refused); the positive twin is rowgadt_hget, where a
-- witness STATES a shape and the HList carries a LITERAL `l`.

type Has l t rho
    = Here : Has l t { l : t | rho }


read : type l t rho. Has l t rho -> { rho | n : Int } -> t
read w rec =
    case w of
        Here ->
            rec.l


main : Int
main =
    0
