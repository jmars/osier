module Rank2RenderName exposing (main)

-- RANK-2 (A2) — A PARAMETER NAMED `render` IS AN ORDINARY VARIABLE.
--
-- `apply`'s first argument is a rank-2 parameter — `type a. Desc a -> String`,
-- the nested `type` binder in ARGUMENT position — and its name is `render`,
-- the one name the checker used to special-case.  The parameter is used at TWO
-- `Desc` instantiations (`Desc Int` twice, `Desc String` once) and passed ALONG
-- on the recursion, which is the same three-way exercise the trout example
-- makes.
--
-- THE BUG THIS ROW PINS SHUT (MEASURED: this file refused by main @ 71f2f36's
-- compiler, the name-based `isRenderRef`) — verbatim:
--
--   err type error at 55:9: apply non-function
--   cannot apply (type a. Rank2RenderName.Desc a -> String) to an argument
--
-- and the same program with the parameter renamed `renderAt` compiled and ran
-- (U3 measured the identical refusal on the trout example, at 109:29).  The
-- cause was that the check asked the SURFACE name: a call whose head was
-- spelled `render` was routed to `applyTypesPlain`, which has no `TForall` head
-- arm, so the rank-2 instantiation never happened and the head's type stayed
-- the polytype the apply refused.  `isRenderRef` now answers by RESOLUTION (the
-- builtin `Prelude.render`, not a nearer binding), so this parameter takes the
-- ordinary `applyTypes` path and the program compiles.
--
-- THE OTHER HALF, which must not move: the BUILTIN `render` door. `render
-- (Lit 7)` with a local `render` in scope is ordinary; the builtin's `Code {} a`
-- argument still refuses open code by name (`rank2_openbinder_neg` and
-- `typedquote_openrender` pin that, unchanged by this row).
--
-- Value: `2;1;0|<hi>` — the Int instantiations on two recursion levels, then
-- the String one, so a checker that shared ONE instantiation across the uses
-- would refuse here (`cannot unify Int with String`, P5's wall).


type Desc a
    = Lit : Int -> Desc Int
    | Txt : String -> Desc String


show : type a. Desc a -> String
show d =
    case d of
        Lit n ->
            String.fromInt n

        Txt s ->
            "<" ++ s ++ ">"


apply : (type a. Desc a -> String) -> Int -> String
apply render n =
    if n > 0 then
        render (Lit n) ++ ";" ++ apply render (n - 1)

    else
        render (Lit 0) ++ "|" ++ render (Txt "hi")


main : String
main =
    apply show 2
