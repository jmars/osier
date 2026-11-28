module HktRole exposing (main)

-- NEGATIVE (A5 U2) — A DECLARATION THAT GIVES ONE GENERIC TWO KIND ROLES.
--
-- `f` is APPLIED as a type constructor (`f Int`, so `Type -> Type`) and used as
-- a record TAIL (`{ x : Int | f }`, so `KRow`) in the SAME constructor. The
-- declaration is the authority on its generics' kinds, and the two roles are
-- self-contradictory, so the door refuses BY NAME — never a silent precedence
-- (the pre-U2 table would have picked `KRow`):
--
--   err type error at 19:9: type Bad gives f two kind roles: it is applied as a
--   type constructor and used as a record tail
--
-- The rule lives at the DECLARATION and not per annotation because the two
-- roles may sit in DIFFERENT constructors, which no per-annotation walk sees.


type Bad f
    = B (f Int) { x : Int | f }


main : String
main =
    "no"
