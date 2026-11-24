module LetStar exposing (main, andplus, shortcircuit)

-- THE BINDING OPERATORS `let*` / `let+ … and+` (OCaml's model), which are a
-- PURE PRE-TYPECHECK DESUGAR in the parser:
--
--     let* p = e in b                ==>  andThen (\p -> b) e
--     let+ p = e1 and+ q = e2 in b   ==>  map2 (\p q -> b) e1 e2
--
-- `andThen` / `map2` are ORDINARY unqualified references, so they resolve in
-- scope like any other name and the CHECKER NEVER SEES the construct: the rows
-- below would not even typecheck if the desugar produced the arguments in the
-- wrong order (`andThen e (\p -> b)` puts the callback in the result
-- position), and they answer a different number if it produced the wrong body.
--
-- THE ONE-MONAD-PER-MODULE CONSEQUENCE, and it is the OCaml model's own: the
-- desugar emits bare names, so a module can use the operators for the monad it
-- exposes — `import Maybe exposing (andThen)` here, and a second module
-- exposing `andThen` would be the existing loud ambiguity error
-- (letstar_ambig.elm).  A Result chain therefore lives in its own fixture
-- (letstar_res.elm), exactly as `( let* )` is one per scope in OCaml.

import Maybe exposing (andThen, map2)


-- A three-step `let*` CHAIN (nesting is what right-nests a monadic chain) that
-- answers 42.
main : Int
main =
    Maybe.withDefault -1
        (let* x = Just 20 in
         let* y = Just 22 in
         Just (x + y)
        )


-- `let+ … and+` is APPLICATIVE: both operands are `Just`, so `map2` answers 42.
andplus : Int
andplus =
    Maybe.withDefault -1 (let+ x = Just 20 and+ y = Just 22 in x + y)


-- The short-circuit direction: `map2`'s second operand is `Nothing`, so the
-- body never runs and the answer is the default (-1).  A desugar that dropped
-- the second operand — a `map` over the first only — would answer 1 here.
shortcircuit : Int
shortcircuit =
    Maybe.withDefault -1 (let+ x = Just 1 and+ y = Nothing in x + y)
