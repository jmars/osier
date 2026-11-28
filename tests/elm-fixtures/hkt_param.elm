module HktParam exposing (main)

-- POSITIVE (A5 U2) — TWO APPLICATIONS OF ONE CONSTRUCTOR VARIABLE, AND A
-- TApp/TApp UNIFICATION UNDER A RIGID HEAD.
--
-- `Pair f` has one field of `f Int` and one of `f String`; `swap` returns the
-- pair flipped at the TYPE level, so its signature mentions `f String` and
-- `f Int` — the same head variable at the same arity, where the arity prescan
-- (clause (1)) and the ADT-parameter prescan (clause (2)) agree.
--
-- The body's `P a b` pattern instantiates P's scheme and unifies `Pair f'`
-- with the annotation's `Pair f`: two `Type -> Type` variables, which
-- `sameKindUnifiable` aliases (the rule that makes the head SHARED rather than
-- duplicated). The call `swap (P [ 1, 2 ] [ "a" ])` is a `Pair List`.
--
-- Output: "1:2".


type Pair f
    = P (f Int) (f String)


swap : Pair f -> ( f String, f Int )
swap pair =
    case pair of
        P a b ->
            ( b, a )


main : String
main =
    case swap (P [ 1, 2 ] [ "a" ]) of
        ( s, i ) ->
            String.fromInt (List.length s) ++ ":" ++ String.fromInt (List.length i)
