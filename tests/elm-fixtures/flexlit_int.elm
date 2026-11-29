module FlexlitInt exposing (main)

-- POSITIVE (O1, the plain shape): an INTEGER LITERAL at a rigid GADT result
-- index.  `pick : type a. E a -> a` has a RIGID `a`, and each branch's equation
-- fixes it (`I` says `a ~ Int`); the answer `1` is a FLEX `number` variable
-- (`inferExprGo`'s `Integer` arm), so the branch's result unify is
-- `number ~ a` — which `unifyVarVar` refuses as `FlexConflict` BY DESIGN (the
-- `f : a -> a / f x = x + 1` rule).  R-RESULT-DISCHARGE is the rule that lets a
-- branch knowing `a ~ Int` answer an `Int` AT type `a`; O1 is that its door was
-- shaped for `RigidVar` only, so a literal (which arrives as `FlexConflict`)
-- never reached it.
--
-- MEASURED before the fix: `err type error at 10:1: cannot unify number with a`.
-- A compiler that dropped the flex marker instead of discharging it would also
-- accept `flexlit_string`/`flexlit_boolnum`, and one that DEFAULTED the literal
-- to `Int` would refuse `flexlit_float`; the three rows together pin the
-- property that matters — the marker is checked against the branch's equation.
--
-- NO QUOTE and no `Staging`: this row is what makes O1 a UNIFIER defect rather
-- than a staging one (`.[ 1 ].` inherits it, because a quote's type is its
-- body's type).


type E a
    = I : E Int
    | J : E Int


pick : type a. E a -> a
pick e =
    case e of
        I ->
            1

        J ->
            2


main : Int
main =
    pick I
