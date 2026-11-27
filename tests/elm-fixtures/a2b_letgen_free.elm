module A2bLetGenFree exposing (main)

-- NEGATIVE (A2b U3-FIX) — A `let` ANNOTATION'S FREE GENERIC MAY NOT BE
-- SPECIALIZED BY THE RHS, refused by the same rule the top level uses.
--
-- `b` is not the binder's variable: it is a FREE generic of the annotation, so
-- the let seat's `instantiatePartial` freshens it FLEXIBLY (only a binder's own
-- variables are skolemised) and the RHS check can BIND it. `f = \g -> 3` binds
-- it at `number` — and the binding's scheme IS the annotation, so the stored
-- scheme would promise `forall b. (type a. a -> b) -> b` while the body can
-- only ever answer a number. The call site then instantiates `b` at its own
-- choice: MEASURED on the branch before this fix, this program COMPILED and its
-- native binary printed `3` for a `main : String` (an Int where a String was
-- promised).
--
-- The rule is the top level's OPTION-B soundness check, `annotationNotTooGeneral`
-- (Infer.elm's clause tail), replicated at the let seat
-- (`letAnnotationNotTooGeneral`): skolemise the DECLARED annotation, generalize
-- the type the body actually implements, unify — a rigid bind means the
-- definition specializes a variable the annotation promises to keep general.
-- MEASURED: the top-level spelling of the same shape refuses identically
-- (`f : (type a. a -> b) -> b; f = \g -> 3`), which is what makes this the let
-- path's missing half rather than a new rule.
--
-- NOT the shape this row is about: a binder at the annotation's TOP
-- (`f : (type a. a -> a) -> String` with body `3`) already refused before the
-- fix, because the skolem is rigid (`cannot unify number with String`).
--
-- Pinned: `annotation is too general`.


main : String
main =
    let
        f : (type a. a -> b) -> b
        f =
            \g -> 3
    in
    f (\x -> "s")
