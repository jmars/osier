module StagedRank2 exposing (main)

-- RANK-2 U3 (A2) — THE FLAGSHIP'S OWN RANK-2 POSITIVE: `compile` passed as a
-- rank-2 argument and used at SEVERAL `Expr env a` instantiations.
--
-- `StagedTypedGen.compile` has the flagship's rank-1 head signature
-- (`type env a. Expr env a -> Code env a`).  Handed to `apply` here it meets a
-- NESTED binder in ARGUMENT position — the rank-2 spelling P8 measured as a
-- PARSE error before A2 (`err parse error at row 9 column 10: expected '('`)
-- and the checker now admits.  What rank-2 BUYS the flagship, in one line: ONE
-- parameter used at several instantiations, where the rank-1 workaround needed
-- one monomorphic parameter per instantiation (`StagedTypedGen.emit` is the
-- older spelling: four separate `compile` call sites, each pinned to its own
-- program's type).
--
-- THE INSTANTIATIONS, and why each is a different one.  `apply` calls its
-- argument at `Expr {} Int` twice (`p1`, `p2`), at `Expr {} Bool` once (`pb`)
-- and at the OPEN row `Expr { x : Int } Int` once (`p3`, through a label
-- binder).  The `a` index is Int in one use and Bool in another, so a checker
-- that freshened the binder ONCE and shared the instantiation would refuse this
-- file with P5's `cannot unify Int with Bool`.  The empty row `{}` closes the
-- first three fragments, which `render` requires.
--
-- THE OPEN PROGRAM STILL GOES THROUGH A BINDER (the L1c discipline, unchanged
-- by rank-2): `p3` needs a `Code { x : Int } Int` token, `ref` builds the
-- checker's label REFERENCE, and the fragment is closed by the quote binder
-- that names `x` — so `render` sees `Code {} Int` only after a residual lambda
-- has bound the label.  Rendering the same fragment WITHOUT the binder stays
-- refused (`open code cannot be rendered: bind x first`); the gate's
-- `rank2_openbinder_neg` row pins that, and it is an ordinary Prelude.render
-- call, not this module's parameter, so the rule is untouched here.
--
-- The line the native binary prints is the three closed fragments' rendered
-- text plus the open one's lambda-shaped residual, byte-pinned by the gate
-- (`expected/rank2_flagship.txt`).

import StagedDsl exposing (Expr)
import StagedPrograms exposing (p1, p2, p3, pb)
import StagedTypedGen exposing (compile, ref)
import Staging


apply : (type env a. Expr env a -> Code env a) -> String
apply gen =
    String.join "|"
        [ render (gen p1)
        , render (gen p2)
        , render (gen pb)
        , render (.[ .\( Label "x" ) -> .~(gen (p3 (ref (Label "x")))). ].)
        ]


main : String
main =
    apply compile
