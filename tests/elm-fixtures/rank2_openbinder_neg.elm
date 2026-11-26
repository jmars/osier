module Rank2OpenbinderNeg exposing (main)

-- NEGATIVE (RANK-2 U3) — THE OPEN FRAGMENT WITHOUT ITS BINDER STAYS REFUSED.
--
-- The flagship's rank-2 positive (`StagedRank2.apply`) renders an OPEN fragment
-- (`p3`, needing the row `{ x : Int }`) only after a quote binder has named the
-- label: the binder closes the context, and `render : Code {} a -> String`
-- takes closed code.  Rank-2 changes nothing here — the L1c discipline is about
-- the CONTEXT index, not the value index, and `apply`'s nested binder touches
-- only the latter.
--
-- This fixture is the same door without the binder: `render` applied to a
-- `Code { x : Int } Int` whose row has a field no binder removed.  The unifier
-- cannot unify `{ x : Int }` with `{}`, and the named refusal (`openCodeError`,
-- src/Type/Infer.elm:4158) rewrites the unifier's message so the payload says
-- which label to bind.  Pinned substring:
-- `open code cannot be rendered: bind x first`.
--
-- A checker that let an open fragment through `render` would emit a residual
-- whose free identifier is bound by nothing — the residual is re-parsed and
-- re-typechecked, so the staged build would refuse it there, but a lift that
-- silences THIS door would also silence the stage-1 check `stagedtypedopen`
-- pins.  This row is the plain-compile face of that rule, next to the rank-2
-- examples it belongs with.

openTok : Code { x : Int } Int
openTok =
    codeOfInt 0


main : String
main =
    render openTok
