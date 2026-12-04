module P0BareWord exposing (main)

import P0BareWordMid

-- POSITIVE (P0_BARE_WORD) — a bare `Word` is a COMPLETE value type, so a
-- value-type variable may be bound to it (the reviewer's F2 falsifier, fixed by
-- ONE table row).
--
-- `ignore : a -> Int` gives a value-type (KType) variable `a`; applying it to
-- `P0BareWordMid.mk 3 : Word` binds `a := Word` at `kindAdmitsBinding`'s
-- `KType` arm. `Word` is the `.mid` export's opaque (`TCon "Word" []`, arity 0,
-- `QbeModule.otyToElm`'s `OWord` arm) — a complete type, like every primitive.
-- It had no row in `Builtins.typeConstructorArities`, so the fail-closed
-- fallback read it as an unknown name and the legal bind was REFUSED.
--
-- MEASURED (the branch's own compiler.js without the `( "Word", 0 )` row —
-- this exact fixture):
--
--   err type error at 43:13: cannot unify a with Word
--
-- WHY THE BIND IS IN AN UNREACHED DEFINITION, MEASURED: the checker's
-- acceptance is the claim, and the EMIT of a raw word in a VALUE position is a
-- separate wall the type system does not open — `ignore (mk 3)` at a reachable
-- position answers `qbe: raw WORD node in a value position …` (the word arm's
-- rule: a raw word producer is legal only in a raw-argument position). An
-- unreached top-level defun is pruned before lowering (same rule as an
-- unreached `.mid` defun), so the typechecker still sees the bind and the
-- emitter never does. The `main` row therefore runs and prints `0`.
--
-- WOULD FAIL: the table without the `Word` row (the message above), and a
-- `Word` row DELETED on the grounds that a `word`-typed export is uncallable —
-- the export IS callable from a `val` argument, and its RESULT is a legal
-- complete type.


ignore : a -> Int
ignore x =
    0


unused : Int
unused =
    ignore (P0BareWordMid.mk 3)


main : Int
main =
    0
