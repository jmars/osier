module A2bLetGen exposing (main)

-- NEGATIVE (A2b U3) — THE F0 TWIN AT `let` GENERALIZATION, refused BY NAME.
--
-- `h = mk.g` INFERS the field's `TForall` as the binding's WHOLE type, so
-- generalizing it would make the binding a first-class POLYTYPE value — a shape
-- this checker has no rule for: a polytype is CHECKED at a position (an
-- argument, a record field, a result, a `let` annotation) and never stored as a
-- value to be read at its own type. That is F0's shape at `let`
-- (`generalizationRigid` is the other half of the same fix: the variables rigid
-- while a body is checked must not be quantified either).
--
-- The rule: only an ANNOTATED `let` signature may bind a polytype, because that
-- is the one form the checker CHECKS (the let seat, `a2b_letpos`). MEASURED:
-- this program COMPILED before this unit (main @8db3d7c — each use instantiated
-- the shared `TForall`), so the row pins a deliberate CONSERVATIVE refusal, not
-- a repaired hole: the direct use (`mk.g 1`) still works, and the annotated form
-- still works.
--
-- THE TEST IS `isForall`, NOT `containsForall`: a value whose type merely HAS a
-- polytyped FIELD (`let r2 = { r | g = \x -> x }`, U2's `a2b_fieldupdate`) is an
-- ordinary value whose field is read and instantiated per use, and it must keep
-- compiling — MEASURED: the wider test refused that landed positive.
--
-- Pinned: `a binding may not be let-generalized to a polytype`.


mk : { g : (type a. a -> a) }
mk =
    { g = \x -> x }


main : String
main =
    let
        h =
            mk.g
    in
    String.fromInt (h 1) ++ "|" ++ h "x"
