module HktDoor exposing (main)

-- NEGATIVE (A5 U1) — A HIGHER-KINDED APPLICATION PARSES, THEN IS REFUSED BY NAME.
--
-- On main (before U1) this file does not parse at all: `genericTypeAnnotation`
-- eats the lowercase head `f` and the declaration parser trips on ` a -> f a`,
-- so the program's verdict was `parse error`. U1's parser arm (the same-line,
-- non-committing peek in `Elm/Parser/TypeAnnotation.elm`) ACCEPTS the spelling
-- and records it as the existing `Typed ([], "f") [ GenericType "a" ]`; the
-- kind inference and the unifier rules that give it a meaning are A5 U2, so the
-- unit's door (`Env.firstHigherKinded`, in `Type.Infer.inferUnit`'s chain)
-- refuses EVERY lower-head application BY NAME.
--
-- THIS ROW MOVES IN A5 U2: the same fixture becomes `hkt_id` (a natrun printing
-- `ok`), so the row is retired there, not re-pinned.
--
-- Pinned substring: `a type constructor variable is applied to arguments —
-- higher-kinded types are checked from A5 U2` (with the spelling limit, that a
-- constructor-variable application must be written on one line, in the same
-- sentence).
--
-- The row registers NO compile group (the `elmerr` shape: it owns its compile),
-- so the corpus baseline's artifact set stays 170.


idk : f a -> f a
idk x =
    x


main : String
main =
    "ok"
