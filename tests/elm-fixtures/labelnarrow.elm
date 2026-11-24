module LabelNarrow exposing (main)

-- A7c (F1): the surface rule is NARROW. A record field is a label VARIABLE
-- only when the signature BINDS the name (`type <name> .`) AND names it with a
-- `Label <name>` term. A7b's rule was the term alone, so any field sharing a
-- name with a `Label` index anywhere in the same annotation was re-typed, and
-- BOTH programs below — sound literal-field reads — were refused
-- "annotation is too general":
--
--   * `outer`'s `l` sits in a NESTED record, which is a value-level type, not
--     the label position (a binder reaches the record's OWN fields only);
--   * `flat`'s `n` merely shares the name of an unrelated `Label n` argument,
--     and with no prefix binder the label is FLEXIBLE, so the field stays the
--     literal `n` the body reads.
--
-- Must compile CLEAN and RUN.

outer : Label l -> { inner : { l : Int } } -> Int
outer lbl r =
    r.inner.l


flat : Label n -> { n : Int } -> Int
flat lbl r =
    r.n + 1


main : String
main =
    String.fromInt (outer (Label "x") { inner = { l = 7 } })
        ++ ":"
        ++ String.fromInt (flat (Label "n") { n = 41 })
