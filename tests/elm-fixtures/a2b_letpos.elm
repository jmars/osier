module A2bLetPos exposing (main)

-- POSITIVE (A2b U3) — THE LET SEAT: an annotated `let` function is CHECKED, and
-- the binding's scheme is the ANNOTATION.
--
-- `f : (type a. a -> a)` puts the binder at the let annotation's OWN top, a
-- legal position since A2b U1. Before this unit the annotation was IGNORED —
-- `inferLetFunction` never read `fn.signature` — so the binding meant whatever
-- the RHS inferred. Now `Env.letSignatureTypes` converts the annotation, the
-- seat freshens it (`instantiatePartial`), skolemises its top binder, checks the
-- RHS against the skolemised body (`checkLetBodyAgainst`), runs the escape check
-- with the LET-BOUND SCHEME'S BODY as the result surface (plan §4), and un-marks
-- the skolems. The scheme the binding gets is the annotation, so ONE binding
-- answers an Int and a String.
--
-- HONEST SCOPE: this program also compiled BEFORE the seat, because `\x -> x`
-- is inferred polymorphic and let-generalized (`f 1` and `f "x"` each
-- instantiate the generalized variable). What the seat changes for a LEGAL
-- annotated binding is that the annotation is now the binding's type instead of
-- a comment; the seat's own refusals are `a2b_letescape` (the escape check,
-- which only exists on the checked path) and the checker's rigidity.
--
-- Output: "1|x".


main : String
main =
    let
        f : (type a. a -> a)
        f =
            \x -> x
    in
    String.fromInt (f 1) ++ "|" ++ f "x"
