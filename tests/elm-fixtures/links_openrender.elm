module LinksOpenrender exposing (main)

-- NEGATIVE (LINKS-VIA-STAGING U1, N1) — A FIELD BODY REACHES THE RESIDUAL ONLY
-- INSIDE ITS BINDER.
--
-- The Links generator renders each field's VALUE with `render`, and
-- `render : Code {} a -> String` takes CLOSED code.  A payload fragment that
-- still names its label is OPEN: the quote's context records `{ n : Int }`, and
-- putting that text into the record would leave a free `n` in the residual that
-- nothing binds — a stage-2 error at best, a silently wrong field at worst.  The
-- checker refuses it by NAME at the render, naming the label to bind.
--
-- This is the links-specific spelling of the door `typedquote_openrender` and
-- `stagedtypedopen` already pin: the fragment is the one LinksGen's per-branch
-- helper produces (`segInt`, a payload reference with no lambda around it), and
-- the way out is exactly the generator's `.\( Label "n" ) -> … `.  A `render`
-- that took an arbitrary context would accept this and red the row.

import Staging


refInt : type l rho. Label l -> Code { l : Int | rho } Int
refInt lbl =
    .[ .~lbl. ].


segInt : Code { n : Int } String
segInt =
    .[ String.fromInt .~(refInt (Label "n")). ].


main : String
main =
    render segInt
