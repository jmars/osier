module A3fRefuseCapitalM exposing (main)

-- REFUSAL (A3f) — THE WBY CAPITAL-M SPELLING DOES NOT PARSE.
--
-- WBY writes a functor's domain as `{ M : S } -> t` (a capitalised binder). The
-- record type's field names are parsed by `Tokens.functionNameNode`, which is
-- LOWER-CASE only, so the capitalised form is a PARSE refusal — not a checker
-- decision, and not something the A3f seat changes. The surface is the ordinary
-- record spelling with a lowercase field (`Functors.elm`).
--
-- Measured (this tree, `QBE_ENTRY=A3fRefuseCapitalM.main node run.js …`):
--
--   err parse error at row 25 column 8: unexpected character
--
-- The refusal is the honest one: the spelling does not exist, so a reader who
-- types WBY's form is told where it stopped rather than silently getting a
-- monomorphic package.


type alias S =
    { twice : (type a. (a -> a) -> a -> a)
    }


mk : { M : S } -> String
mk p =
    String.fromInt (p.M.twice (\n -> n + 1) 1)


main : String
main =
    mk { M = { twice = \f x -> f (f x) } }
