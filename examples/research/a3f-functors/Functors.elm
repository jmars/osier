module A3fFunctors exposing (main)

-- A3f — THE PACKAGE / FUNCTOR SEAT: `{ m : S } -> t`, where S is a record whose
-- FIELDS are polytyped.
--
-- A2b legalized a nested `type` binder at a record FIELD, an arrow's RESULT and
-- an annotated `let`, and added the CHECK at each. This example is the shape
-- that composes them: a FUNCTOR whose domain is a one-field record, `{ m : S }`,
-- whose field type CONTAINS a binder (S is a record of binders) without BEING
-- one. Before A3f's checker seat the field was dispatched on `isForall`, so an
-- inline package literal was inferred and died in the unifier
-- (`a polymorphic type may not be unified`); since A3f it is dispatched on
-- `containsForall` and CHECKED, so the literal re-enters the record seat one
-- level down and each nested binder meets A2b U2's field seat (skolemise →
-- check → escape against the immediate enclosing record type → unmark).
--
-- WHAT THE PROGRAM SHOWS, in order:
--
--   * `S` is the package SIGNATURE — a record alias with two fields, each
--     carrying its own binder (`type a.` on `twice`, `type b.` on `pair`);
--   * `impl : S` is the package IMPLEMENTATION, a record literal checked
--     field-by-field against the signature;
--   * `mk : { m : S } -> String` is the FUNCTOR — it takes the package as its
--     domain and opens it (`p.m.twice`), reading each field at TWO
--     instantiations (Int and String), so a seat that shared one instantiation
--     would red the second read with the rank-1 wall (`cannot unify Int with
--     String`);
--   * `viaNamed` applies `mk` to the NAMED package (`{ m = impl }`), and
--     `viaInline` applies it to an INLINE package literal
--     (`{ m = { twice = …, pair = … } }`) — the two accepts the A3f seat adds;
--   * `run : ({ m : S } -> String) -> String` passes `mk` as a HIGHER-ORDER
--     argument, so the functor type is a first-class type in argument position
--     too (a domain that CONTAINS a binder is checked, not inferred).
--
-- WHAT THIS IS NOT: v1 is NON-DEPENDENT. `mk`'s result type may not mention the
-- package's fields, and the binder `m` is an ordinary pattern name at the
-- clause — the package is not a module whose signature feeds its result type.
-- The capital-M spelling WBY writes (`{ M : S } -> t`) does not parse
-- (`RefuseCapitalM.elm` quotes the refusal); the surface is the ordinary record
-- spelling with a lowercase field. A record UPDATE whose base field type
-- contains a binder still refuses (`RefuseUpdate.elm`, the parked follow-up).
--
-- Output: "3|x!!|3|y/3|x!!|3|y/3|x!!|3|y#3|x!!|3|y".


-- THE PACKAGE SIGNATURE: each field's type carries its own binder, which A2b
-- admits at a record field.
type alias S =
    { twice : (type a. (a -> a) -> a -> a)
    , pair : (type b. b -> ( b, b ))
    }


-- THE PACKAGE IMPLEMENTATION: checked field by field against the signature, so
-- each field's lambda meets that field's skolemised binder.
impl : S
impl =
    { twice = \f x -> f (f x)
    , pair = \x -> ( x, x )
    }


-- THE FUNCTOR: a package is its domain, and each field is read at two
-- instantiations.
mk : { m : S } -> String
mk p =
    String.fromInt (p.m.twice (\n -> n + 1) 1)
        ++ "|"
        ++ p.m.twice (\s -> s ++ "!") "x"
        ++ "|"
        ++ String.fromInt (Tuple.first (p.m.pair 3))
        ++ "|"
        ++ Tuple.second (p.m.pair "y")


-- THE NAMED PACKAGE.
viaNamed : String
viaNamed =
    mk { m = impl }


-- THE INLINE PACKAGE LITERAL — the route the A3f seat is for: the field's value
-- is a record literal, not a name, so it is checked one level down.
viaInline : String
viaInline =
    mk
        { m =
            { twice = \f x -> f (f x)
            , pair = \x -> ( x, x )
            }
        }


-- THE HIGHER-ORDER USE: the functor type is passed as an argument.
run : ({ m : S } -> String) -> String
run k =
    k { m = impl }
        ++ "#"
        ++ k
            { m =
                { twice = \f x -> f (f x)
                , pair = \x -> ( x, x )
                }
            }


main : String
main =
    viaNamed ++ "/" ++ viaInline ++ "/" ++ run mk
