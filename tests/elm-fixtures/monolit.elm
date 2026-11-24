module Monolit exposing (main)

-- GAP-E E3a — A LITERAL ARGUMENT INSTANTIATES A POLYMORPHIC FUNCTION, pinned
-- behaviourally (tools/bench/monoarith.elm is the shape; its header says a
-- literal argument "constrains nothing", which is exactly what changed).
--
-- THE SHAPE. `fibPoly` is typed `number -> number`, i.e. it is compiled ONCE,
-- generically: its parameter's reads keep the VM's tagged-Value form because no
-- pass could know what `number` would be.  The call site here is `fibPoly 20`
-- — a LITERAL, which before E3a typed nothing, so the site was refused as
-- `untyped` and no clone existed.
--
-- WHAT E3a CHANGES. `argTypeOf` now types a literal operand from its own IR
-- constructor (`LNumber` is Int, `LFloat` is Float — since E2 the constructor
-- IS the checker-accurate carrier), so the site derives `number := Int` and the
-- specialiser clones `fibPoly` at `Int -> Int`.  The clone's parameter is
-- Int-known, which is what `Lower`'s S4 binder map reads.
--
-- WHY THE ANSWER IS THE ASSERTION. A clone is the same function better typed;
-- if the instantiation were derived wrongly the answer would move (the
-- fib-family is sensitive to every argument), so `fibPoly 20 == 6765` is the
-- behaviour oracle for the mechanism, and it must hold IDENTICALLY with
-- `QBE_NOMONO=1` (a clone that changes behaviour is a wrong clone).
--
-- MEASURED (this fixture, worktree build): `# mono: candidates=5 converted=1
-- clones=1 refused_b=0 refused_c=0 refused_a=0 untyped=4 capped=0 collision=0
-- lit=1 app=0`, and the emitted `.ssa` carries the clone
-- `$q_Monolit_x2efibPoly_x24Int_x20_x2d_x3e_x20Int`.  The 4 `untyped` are the
-- recursive `fibPoly (n - 1)` / `(n - 2)` operands, which are `PrimApp`-shaped
-- and therefore in the deny set.


fibPoly : number -> number
fibPoly n =
    if n < 2 then
        n

    else
        fibPoly (n - 1) + fibPoly (n - 2)


main : Int
main =
    fibPoly 20
