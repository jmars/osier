module TypedQuoteBinderUnchecked exposing (main)

-- NEGATIVE (L1d U1): the LABEL BINDER has a SURFACE and no RULE yet.
--
-- `.[ .\( lbl ) -> e ].` parses — `.\` starts no expression of its own, so the
-- prefix is free — and the parser hands the checker the label TERM as site
-- code. The checker's rule (the context split that removes the label and
-- answers `Code Λ' (a -> b)`) is L1d U2, so until it exists the binder is
-- refused BY NAME rather than silently treated as an ordinary lambda: a
-- binder quote that typechecked as `Code (a -> b)` would be an UNCHECKED
-- binder, which is exactly the hole this unit must not open.
--
-- The gate pins the refusal's text (`a label binder is not checked yet`).

main : Code Int
main =
    .[ .\( Label "x" ) -> 1 ].
