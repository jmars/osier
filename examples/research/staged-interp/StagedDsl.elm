module StagedDsl exposing (..)

-- L1 — THE STAGED-INTERPRETER DEMO: the DSL and its GENERIC interpreter.
--
-- THE ENVIRONMENT IS A ROW, AND THE WITNESS CARRIES ITS LABEL TERM.  The DSL is
-- a GADT indexed by its RESULT TYPE (`Expr env a`, `a` one of Int and Bool) and
-- by a ROW-INDEXED environment: `env` is the record the program reads its
-- variables from, and `Var` carries a `Label l` TERM plus a membership witness
-- `Has l Int env` that ties the label to the row.  That tie is the whole point
-- of the label story (ledger #222): the generator prints the variable's NAME
-- from the label TERM (`labelName`), so the residual's variable names ARE the
-- row labels — hygienic by construction, readable, and a pure function of the
-- program (§9.7 determinism) instead of a `v<n>` position counter.
--
-- `There` is G&J's extension `{·:·|·} :: lab -> τ -> row -> row` with its label
-- as a TERM.  It DECLARES clean and `There (Label "k") h` over a PARAMETER
-- witness typechecks, but a There CHAIN CANNOT BE CONSTRUCTED against a
-- concrete row on this compiler — MEASURED, and the same wall already on record
-- in docs/research/label-variables.md §1 (pa4) / §11.4:
--
--   prog : Expr { x : Int, y : Int } Int
--   prog = Var (Label "y") (There (Label "x") Here)
--     err type error at 16:22: cannot unify a with {a:b| c}
--
-- (There's `{ k : s | rho }` result index meets a non-empty record outside
-- branch mode; the label-free `There Here` is refused identically, so it is the
-- CONSTRUCTION, not the label term.)  The two-variable programs below therefore
-- build BOTH witnesses with `Here`: a record row is unordered, so `Here`'s
-- `{ l : t | rho }` splits at whichever field the label names (`rho` is the
-- rest of the row).  `There` stays in the declaration because it is the shape
-- the design is about and the refusal is a compiler finding, not a DSL choice.
--
-- `Let` is NOT in the DSL, and that is measured too: `Let : Label k -> Expr env
-- Int -> Expr ({ k : Int | env }) a -> Expr env a` DECLARES, but constructing
-- one is refused `cannot unify a with a (kind mismatch: a row variable vs a
-- value type variable)` (both the `{ k : Int | env }` and the `{ env | k : Int
-- }` spelling).  The de Bruijn version's shadowing program is therefore a
-- TWO-DISTINCT-NAME program here — which is also the program the row story is
-- about.  See README.md for the verdicts verbatim.
--
-- `Var` is Int-valued BY CONSTRUCTION (`Var : Label l -> Code env Int -> Has l
-- Int env -> Expr env Int`): the environment only ever holds Ints (Bool appears
-- as a result index but never as a binding), which is what lets the generic
-- interpreter below carry a homogeneous name→Int environment instead of an
-- existential value list.  Putting the value type ON the witness (`Has l a env`
-- with the result index `a`) is refused in `eval`: `escaping row equation: this
-- branch's refinement of a (to Int) is needed to type the result`.
--
-- `Var` ALSO CARRIES ITS RESIDUAL TOKEN (L1d U3): a `Code env Int` the PROGRAM
-- supplies, whose text is the variable's name.  The raw route ignores it (it
-- reads the name off the label term, `StagedGen`) and passes a dummy
-- `codeOfInt 0`, so its residual does not move; the TYPED route
-- (`StagedTypedGen`) answers the token itself.  The token is what makes the name
-- CHECKED rather than trusted: its type records the labels it needs
-- (`Code ctx τ`), `render` takes only CLOSED code, and the only way to close it
-- is a binder naming the label (`.[ .\( Label "x" ) -> … ].`), whose lowering is
-- a residual lambda of that same name.  Minting the token INSIDE `compile` is
-- refused (MEASURED): the quote's fresh context is bound before the signature's
-- rigid `env` arrives, so the program has to supply it.
--
-- `eval` is the GENERIC TWIN — the ordinary interpreter, run natively, that the
-- staged version must beat (and agree with, byte for byte).  It reads a
-- variable by the label's NAME (`labelName` works at run time, not only on the
-- staged lane): the same name the residual text carries.

-- The environment witness: `Here` is a field of the row, `There` walks past one
-- (see the module comment for the measured construction limit).
type Has l t rho
    = Here : Has l t { l : t | rho }
    | There : Label k -> Has l t rho -> Has l t { k : s | rho }


type Expr env a
    = Lit : Int -> Expr env Int
    | Var : Label l -> Code env Int -> Has l Int env -> Expr env Int
    | Add : Expr env Int -> Expr env Int -> Expr env Int
    | Lt : Expr env Int -> Expr env Int -> Expr env Bool
    | If : Expr env Bool -> Expr env a -> Expr env a -> Expr env a


-- The twin's run-time environment: a name→Int association list, keyed by the
-- label's own name.  Records, not tuples (B6).
type alias Binding =
    { name : String, value : Int }


lookup : String -> List Binding -> Int
lookup name vals =
    case vals of
        b :: rest ->
            if b.name == name then
                b.value

            else
                lookup name rest

        [] ->
            0


-- THE GENERIC INTERPRETER (the twin's evaluator): a tag-dispatching walk over
-- the static DSL value, at run time.  `type env a.` keeps the environment and
-- the result rigid while each branch discharges its own equation (`Lit` gives
-- a ~ Int, `Lt` a ~ Bool, `If` keeps a).
eval : type env a. Expr env a -> List Binding -> a
eval e vals =
    case e of
        Lit n ->
            n

        Var lbl _ _ ->
            lookup (labelName lbl) vals

        Add x y ->
            eval x vals + eval y vals

        Lt x y ->
            eval x vals < eval y vals

        If c t f ->
            if eval c vals then
                eval t vals

            else
                eval f vals
