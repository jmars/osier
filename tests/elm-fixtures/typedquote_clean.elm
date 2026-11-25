module TypedQuoteClean exposing (main)

-- POSITIVE (H2 oracle B): the CLEAN typed-quote cases.
--
--   * a typed quote OUTSIDE any branch (`outside`),
--   * a typed quote over an AMBIENT variable — a function argument (`overAmbient`),
--   * a typed quote INSIDE a GADT branch whose body does NOT use the branch's
--     refinement (`cleanUnderRefinement`): the store boundary §9.3 draws is a
--     boundary on what the TEMPLATE may need, not a ban on quoting in a branch.
--
-- `main` prints the emitted text of `.[ 40 + 2 ].` — the piece slicing carries
-- the source bytes through verbatim, so the residual is real Osier source.

import Staging


type Box rho
    = MkBox : Box { x : Int | rho }


-- Inside a branch, over a field the AMBIENT record shape already names: `y` is
-- in `{ rho | y : Int }`, so nothing about this body needs the refinement the
-- branch (`rho ~ { x : Int | rho' }`) introduced — accepted at the ambient
-- store, exactly as it would be outside the branch.
cleanUnderRefinement : type rho. { rho | y : Int } -> Box rho -> Code Int
cleanUnderRefinement r b =
    case b of
        MkBox ->
            .[ r.y ].


-- Over an ambient (function-argument) variable, outside any branch.
overAmbient : Int -> Code Int
overAmbient n =
    .[ n * 2 ].


outside : Code Int
outside =
    .[ 40 + 2 ].


main : Code Int
main =
    outside
