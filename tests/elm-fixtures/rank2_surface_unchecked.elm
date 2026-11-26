module Rank2SurfaceUnchecked exposing (main)

-- NEGATIVE (RANK-2 U1): the nested `type` binder PARSES and is refused BY NAME.
--
-- `use` takes a rank-2 argument — `(type a. a -> a)` — the surface this unit
-- adds to the parser (`Elm/Parser/TypeAnnotation.parensTypeAnnotation` reusing
-- the signature head's `typeBinders`).  Nothing CHECKS it yet: `Type` has no
-- quantifier constructor and the argument check is rank-2 U2's work, so the
-- program must be REFUSED with the message that names the next unit, rather
-- than typed at the binder-dropped monotype (`(a -> a) -> Int`, whose `a` is an
-- ordinary flexible signature variable).
--
-- Pinned substring (the gate row's `elmerr`, verbatim):
-- `a \`type\` binder inside a type is not checked yet (A2 U2)`
--
-- The SPELLING itself is string-literal-only in this tree: `type` inside a type
-- is Osier-only (real elm cannot parse it), so no `src/` file adopts it.

use : (type a. a -> a) -> Int
use g =
    g 0


main : Int
main =
    use (\x -> x)
