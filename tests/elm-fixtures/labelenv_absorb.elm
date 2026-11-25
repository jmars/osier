module LabelenvAbsorb exposing (main)

-- NEGATIVE (D4b N5, THE ABSORB — the load-bearing row of the freeze).
--
-- The witness says only `env ~ { l : Int | rho' }` (the label is "l" at the
-- call). The body reads a DIFFERENT field, "x", which nothing guarantees: the
-- only thing that could absorb it is the equation body's FLEX tail `rho'` — a
-- determined quantifier the branch's capture left free.
--
-- WITHOUT the freeze (the bare rule of §13.2.4) this program COMPILES, and the
-- well-typed call `eval (Var (Label "l") (Here (Label "l"))) { l = 1 }` then
-- TRAPS at run time: `qbe-rt: division by zero: `// 0` has no i64 value` —
-- Prelude.getField's loud missing-field arm. That is the measured unsoundness
-- the freeze closes; a reviewer who removes it re-opens a crashing well-typed
-- program, and this row is the guard (it must stay `err … is rigid`).
--
-- Pinned substring: `cannot be unified with {a:Int| b}`.

type Has l t rho
    = Here : Label l -> Has l t { l : t | rho }


type Expr env a
    = Lit : Int -> Expr env Int
    | Var : Label l -> Has l Int env -> Expr env Int


eval : type env. Expr env Int -> env -> Int
eval e r =
    case e of
        Lit n ->
            n

        Var lbl w ->
            case w of
                Here _ ->
                    getField (Label "x") r


main : String
main =
    String.fromInt (eval (Var (Label "l") (Here (Label "l"))) { l = 1 })
