module TypedQuoteEscape exposing (main)

-- NEGATIVE (H2 oracle A — THE §9.2 COUNTEREXAMPLE, refused IN-LANGUAGE).
--
-- `escape`'s branch refines the signature's row variable (`rho ~ { x : Int |
-- rho' }`), and the template's body reads `r.x` — a field ONLY that refinement
-- licenses: at the AMBIENT store the record's shape is `{ rho | y : Int }` with
-- `rho` rigid, so `x` is not selectable.
--
-- The gate row pins the refusal BY NAME: "CodeResult tier_R" — a template is
-- checked at the store the branch did not refine, so a body that needs the
-- refinement is the terminal escape (a refinement is a store FACT with no
-- substitution image). This is the shape MetaOCaml prohibits; here it is a
-- diagnostic, not an unsound program.

type Box rho
    = MkBox : Box { x : Int | rho }


escape : type rho. { rho | y : Int } -> Box rho -> Code Int
escape r b =
    case b of
        MkBox ->
            .[ r.x ].


main : Int
main =
    0
