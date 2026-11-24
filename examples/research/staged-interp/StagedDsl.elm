module StagedDsl exposing (..)

-- L1 — THE STAGED-INTERPRETER DEMO: the DSL and its GENERIC interpreter.
--
-- The DSL is a GADT indexed by its RESULT TYPE (`Expr env a`, `a` one of Int
-- and Bool) and by a de Bruijn ENVIRONMENT (`env`, a nested type-level tuple
-- whose head is the most recently bound variable).  Two constructors carry the
-- index discipline: `If` returns whatever its branches return, and `Let` binds
-- an Int and runs its body in the extended environment, so `Var Here` is the
-- innermost binding and `Var (There Here)` the one before it.
--
-- THE ENVIRONMENT SHAPE IS THE PROBED ONE.  The aspirational form — a
-- row-indexed environment with LABEL-TYPED staged variables (`Var : String ->
-- Has l a rho -> Expr rho a` over `Here : Has l t { l : t | rho }`) — does not
-- clear this compiler: the witness cannot be CONSTRUCTED (MEASURED:
-- `missing field l` against a concrete row, `type variable a is rigid ... and
-- cannot be unified with {l:a| b}` against a bare one — tier_R), and even if it
-- could, the only source of the residual name would be the carried String,
-- with no singleton type tying it to `l`.  This module is therefore the
-- CLASSIC de Bruijn witness: `Idx env` is the existence proof, its value is the
-- runtime index, and the generator's environment is a plain `List String` of
-- residual names walked by that same witness.  See README.md for both
-- refusals verbatim.
--
-- `Var` is Int-valued BY CONSTRUCTION (`Var : Idx env -> Expr env Int`): the
-- environment only ever holds Ints (Bool appears as an index but never as a
-- binding), which is what lets the generic interpreter below use a HOMOGENEOUS
-- `List Int` for its runtime environment instead of an existential value list.
--
-- `eval` is the GENERIC TWIN — the ordinary interpreter, run natively, that the
-- staged version must beat (and agree with, byte for byte).


type Nil
    = Nil


-- The environment witness: `Here` is the innermost binding, `There` walks out.
-- The index type carries the env; the VALUE is the de Bruijn index the
-- interpreter walks at run time.
type Idx env
    = Here : Idx ( a, env )
    | There : Idx env -> Idx ( b, env )


type Expr env a
    = Lit : Int -> Expr env Int
    | Var : Idx env -> Expr env Int
    | Add : Expr env Int -> Expr env Int -> Expr env Int
    | Lt : Expr env Int -> Expr env Int -> Expr env Bool
    | If : Expr env Bool -> Expr env a -> Expr env a -> Expr env a
    | Let : Expr env Int -> Expr ( Int, env ) a -> Expr env a


headInt : List Int -> Int
headInt vals =
    case vals of
        n :: rest ->
            n

        [] ->
            0


tailInt : List Int -> List Int
tailInt vals =
    case vals of
        n :: rest ->
            rest

        [] ->
            []


at : Idx env -> List Int -> Int
at i vals =
    case i of
        Here ->
            headInt vals

        There rest ->
            at rest (tailInt vals)


-- THE GENERIC INTERPRETER (the twin's evaluator): a tag-dispatching walk over
-- the static DSL value, at run time.  `type env a.` keeps the environment and
-- the result rigid while each branch discharges its own equation (`Lit` gives
-- a ~ Int, `Lt` a ~ Bool, `If` keeps a), which is the rowgadt_eval discipline.
eval : type env a. Expr env a -> List Int -> a
eval e vals =
    case e of
        Lit n ->
            n

        Var i ->
            at i vals

        Add x y ->
            eval x vals + eval y vals

        Lt x y ->
            eval x vals < eval y vals

        If c t f ->
            if eval c vals then
                eval t vals

            else
                eval f vals

        Let bound body ->
            eval body (eval bound vals :: vals)
