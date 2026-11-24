module LetStarRes exposing (main, andplus, shortcircuit)

-- The SAME two operators over `Result` — the reason this is a second fixture
-- rather than a second function in `letstar.elm`: the desugar emits the bare
-- names `andThen` / `map2`, and `Maybe` and `Result` both expose them, so one
-- module can only import one of the two (the other would be the loud
-- ambiguity error pinned by letstar_ambig.elm).  That is OCaml's `( let* )`
-- model: one binding operator per scope.
--
-- What this row proves beyond `letstar.elm`: the desugar is monad-AGNOSTIC —
-- it names two functions and lets the checker unify them, so `Result`'s error
-- channel threads through the chain with no knowledge of Result in the parser.

import Result exposing (andThen, map2)


main : Int
main =
    Result.withDefault -1
        (let* x = Ok 20 in
         let* y = Ok 22 in
         Ok (x + y)
        )


andplus : Int
andplus =
    Result.withDefault -1 (let+ x = Ok 20 and+ y = Ok 22 in x + y)


-- The Err arm short-circuits the same way Nothing does in `letstar.elm`.
shortcircuit : Int
shortcircuit =
    Result.withDefault -1 (let+ x = Ok 1 and+ y = Err "no" in x + y)
