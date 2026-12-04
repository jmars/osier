module Type.Unify exposing
    ( UnifyError(..)
    , State
    , Equation
    , emptyState
    , withCtorArities
    , freshVar
    , markRigid
    , unmarkRigid
    , isRigid
    , pushEq
    , dropEqsFrom
    , snapshotEqs
    , unify
    , unifyBranch
    , dischargeRow
    , dischargeType
    , dischargeRecord
    , pendingTypeOccurs
    , typeOccursIn
    , describe
    , kindName
    , kindSpelling
    )

{-| Row/type unification: Robinson unification (the paper's Fig-2) extended
with the row-rewrite relation (Fig-3) for Leijen-style extensible records with
scoped labels.

Records are unified by `uni-row`: to unify `Row(l :: t | r)` with `s`, the
right-hand row `s` is *rewritten* (Fig-3) to expose `l` at its head, then the
field types and tails are unified. The rewrite has three cases: `row-head`
(the label is already first), `row-swap` (bubble `l` to the front, only across
a prefix of DISTINCT labels — Fig-1's `eq-swap`), and `row-var` (the tail is a
variable `a`, which binds to `Row(l :: fresh-gamma | fresh-beta)`). The
`row-var` case is guarded by the paper's side condition `a /= tail(r)` — the
LEFT row's tail variable is passed down as `forbidden` — which is what makes
unification terminate for the classic `\r -> if True then {x=2|r} else {y=2|r}`
program (that program is then a type error, not a loop).

This module is pure Elm (elm/core + Type.Representation) and must stay free of
`Lower.*` imports so it can be unit-tested in isolation via `src/TestMain.elm`.

-}

import Dict exposing (Dict)
import Set exposing (Set)
import Type.Representation as Rep exposing (Flex(..), Kind(..), Label(..), Row, RowTail(..), Subst, Type(..), VarId)


{-| A unification failure. `describe` renders it as a human-readable message;
the Infer pass attaches a source range before reporting it.
-}
type UnifyError
    = MissingField Label
    | CannotUnify Type Type
    | InfiniteType VarId Type
    | FlexConflict Flex Type
    | RigidVar VarId Type
    | UnboundLabel VarId
    | PolyUnify Type Type


{-| Unification state: the accumulated kinded substitution, the next fresh
variable id, and the set of RIGID (skolem) variable ids. Fresh ids are globally
unique across kinds (see `freshVar`).

A rigid variable is a signature's universally-quantified variable while its
body is being checked. It may be aliased BY a flexible variable (the common
`f : a -> a / f x = x` case binds the pattern's fresh var TO the skolem), but
it may never itself be bound to anything — so the body cannot specialize it.

`ctorArities` is the TYPE-CONSTRUCTOR ARITY TABLE the kind guard reads (P10):
a qualified type name mapped to the number of type parameters its ADT takes
(`Const` -> 2). It is the one fact the representation does NOT carry — a `TCon
n args` does not say whether `args` is the constructor's whole application or a
PREFIX of it — and without it a saturated application (`List Int`) and a
partially applied constructor (`Const b`) are the same shape. `Env.ctorArities`
builds it from the MERGED environment's constructor schemes (every ADT this
compilation declares) and `Builtins.typeConstructorArities` adds the BUILTIN
and PRIMITIVE spellings (`List`, `Stream`, `Int` …), which no declared type
owns. A name neither table knows has no arity, and when the table is
authoritative (non-empty) the value arm REFUSES it while the constructor arm
refuses it too — fail-closed, since an unmeasurable application is the shape
both arms exist to catch. `emptyState` has NO table, which keeps the pre-P10
readings (an unknown name at a value variable admits no partial application
there either once a table is present, and with no table at all the historical
admission stands).
-}
type alias State =
    { subst : Subst
    , fresh : Int
    , rigid : Set Int
    , eqs : List Equation
    , ctorArities : Dict String Int
    }


{-| A DELAYED unification obligation (the row-GADT refinement store). Written
by `unifyBranch` when a rigid variable's binding is captured instead of
solved, read by the discharge sites (record select/update) inside the
refining branch, and dropped wholesale at branch end. Never read by the
global `unify` path.
-}
type alias Equation =
    { target : VarId
    , body : Type
    }


emptyState : State
emptyState =
    { subst = Rep.emptySubst, fresh = 0, rigid = Set.empty, eqs = [], ctorArities = Dict.empty }


{-| Seed the constructor-arity table (the P10 kind guard's input). The checker
calls it ONCE per unit with `Env.ctorArities` unioned with
`Builtins.typeConstructorArities` (the builtin spellings); a state without it —
every `TestMain` unit row that builds `emptyState` — keeps the pre-P10
readings, so a partial application is refused there and no row moves by
omission.
-}
withCtorArities : Dict String Int -> State -> State
withCtorArities arities state =
    { state | ctorArities = arities }


{-| Push a delayed equation onto the store (most recent first).
-}
pushEq : Equation -> State -> State
pushEq eq state =
    { state | eqs = eq :: state.eqs }


{-| Drop every equation pushed after the given snapshot (the branch-end
restore: the store is rolled back to its state at the snapshot point).
-}
dropEqsFrom : List Equation -> State -> State
dropEqsFrom snapshot state =
    { state | eqs = snapshot }


{-| Mark a variable id as rigid (a skolem).
-}
markRigid : VarId -> State -> State
markRigid v state =
    { state | rigid = Set.insert v.id state.rigid }


{-| Un-mark a variable id (branch scope exit: a constructor-introduced
existential is rigid only WITHIN its case branch — see `inferCaseClause`).
-}
unmarkRigid : VarId -> State -> State
unmarkRigid v state =
    { state | rigid = Set.remove v.id state.rigid }


{-| Is a variable id rigid (a skolem)?
-}
isRigid : State -> VarId -> Bool
isRigid state v =
    Set.member v.id state.rigid


{-| DISCHARGE (the calculus's TYPE-equation half of the result rule): consult
the equation store for a TYPE equation on the (rigid) variable `a` — a
KType-kinded equation body, NOT a row (`TRecord` bodies are row equations and
are never discharged at results; their escape check stays). Returns the
equation's TARGET and its zonked body WITHOUT binding anything. `Nothing` =
no usable type equation (the caller keeps its historical failure).
-}
dischargeType : State -> VarId -> Maybe ( VarId, Type )
dischargeType state a =
    findEq state.eqs a
        |> Maybe.andThen
            (\eq ->
                case Rep.zonk state.subst eq.body of
                    TRecord _ ->
                        -- A row equation (rho ~ {l:t|rho'}): never discharged
                        -- at a result — discharging it would let a row's DOMAIN
                        -- change escape its branch (rowgadt_escape).
                        Nothing

                    body ->
                        Just ( eq.target, body )
            )


{-| DISCHARGE (the USE-site half of the record rule, `R-APP-RECORD-DISCH`):
consult the equation store for a RECORD-bodied equation on the (rigid) TYPE
variable `a` — the branch's capture `a ~ { l : t | rho }`, where the record's
type lives in the STORE and not in the substitution. Returns the equation's
TARGET and its ZONKED body WITHOUT binding anything. `Nothing` = no usable
equation (the caller keeps its historical failure).

Mirrors `dischargeType`: the FIRST equation on `a` only, and the target must be
KType-kinded — a ROW target's record equation is `dischargeRow`'s territory
(the `selDisch` shape), and widening here would move the `rowgadt_*` world.
-}
dischargeRecord : State -> VarId -> Maybe ( VarId, Type )
dischargeRecord state a =
    if a.kind /= KType then
        Nothing

    else
        findEq state.eqs a
            |> Maybe.andThen
                (\eq ->
                    let
                        body =
                            Rep.zonk state.subst eq.body
                    in
                    case body of
                        TRecord _ ->
                            Just ( eq.target, body )

                        _ ->
                            Nothing
                )


{-| The equation lifecycle's occurs check: is any pending KType equation
refuting — its ZONKED body contains its own target? A captured refinement
`a ~ List a_field` turns into `a ~ List a` (an infinite type) once the branch
aliases the determined field variable `a_field` to the rigid index `a`
(`unifyVarVar`'s flex → rigid alias), and that refutation must be caught
before the equation is discarded or a result is accepted. Row equations are
excluded: their tail-vs-head escape is the domain check's job. Returns the
refuting (target, body) pair, most recent first.
-}
pendingTypeOccurs : State -> Maybe ( VarId, Type )
pendingTypeOccurs state =
    typeOccursIn (ktypeEqs state.eqs) state


{-| `pendingTypeOccurs` over an explicit list of `(target, body)` KType
equations (the clause's surviving refined-equation set — see
`Infer.refinedTypeEqs`), so the check runs on the clause's result
substitution even after `restoreEqsM` dropped the live store.
-}
typeOccursIn : List ( VarId, Type ) -> State -> Maybe ( VarId, Type )
typeOccursIn eqs state =
    List.filterMap
        (\( target, body ) ->
            let
                z =
                    Rep.zonk state.subst body
            in
            if Rep.occurs target z then
                Just ( target, z )

            else
                Nothing
        )
        eqs
        |> List.head


ktypeEqs : List Equation -> List ( VarId, Type )
ktypeEqs eqs =
    List.filterMap
        (\eq ->
            if eq.target.kind == KType then
                Just ( eq.target, eq.body )

            else
                Nothing
        )
        eqs



{-| Allocate a fresh type variable of the given kind and flex marker.
-}
freshVar : Kind -> Flex -> State -> ( VarId, State )
freshVar kind flex state =
    ( Rep.var state.fresh kind flex, { state | fresh = state.fresh + 1 } )



{-| DISCHARGE (the calculus's row-discharge rule): consult the equation
store for an equation on the (rigid) row variable `a` whose row, after ONE
zonk, exposes label `l`. Returns the exposed field type and the remainder
row — WITHOUT binding anything. `Nothing` = no usable equation (the caller
keeps its historical failure). This is the only reader of the store.
-}
dischargeRow : State -> VarId -> Label -> Maybe ( Type, Row )
dischargeRow state a l =
    findEq state.eqs a
        |> Maybe.andThen
            (\eq ->
                case Rep.zonk state.subst eq.body of
                    TRecord row ->
                        case row.fields of
                            ( l2, t ) :: rest ->
                                if l2 == l then
                                    Just ( t, { fields = rest, tail = row.tail } )

                                else
                                    -- The equation's head label differs: the
                                    -- refinement does not expose `l`.
                                    Nothing

                            [] ->
                                Nothing

                    _ ->
                        Nothing
            )


findEq : List Equation -> VarId -> Maybe Equation
findEq eqs a =
    case eqs of
        [] ->
            Nothing

        eq :: rest ->
            if eq.target.id == a.id then
                Just eq

            else
                findEq rest a


{-| The equation-store snapshot: the identity of the store at snapshot time.
Restore by `dropEqsFrom`. (The list IS the prefix; restoring truncates every
equation pushed after the snapshot point, however deeply nested the branch.)
-}
snapshotEqs : State -> List Equation
snapshotEqs state =
    state.eqs



-- Unification.


{-| Unify two types under the current substitution, returning the extended
substitution (kinded: row variables only ever bind to `TRecord` values).

GLOBAL discipline: a rigid (skolem) variable is never bound — the guards in
`unifyVarVar`/`bindVar`/`bindRowVar`/`rewrite` fail with `RigidVar`. `unify`
is `unifyGeneral False`; every decision on that path is unchanged.
-}
unify : State -> Type -> Type -> Result UnifyError State
unify =
    unifyGeneral False


{-| BRANCH-LOCAL unification (the GADT refinement path). Like `unify`, except
that a would-be binding of a RIGID variable is CAPTURED as a delayed
`Equation` on the store (the rigid var stays unbound) and unification
continues. The caller snapshots `eqs` first and restores at branch end, so
nothing global is ever bound by these equations. All other failures — kind
mismatch, occurs, flex markers, missing fields, shared tails — behave exactly
like the global path.
-}
unifyBranch : State -> Type -> Type -> Result UnifyError ( State, List Equation )
unifyBranch state t1 t2 =
    unifyGeneral True state t1 t2
        |> Result.map (\st -> ( st, st.eqs ))


unifyGeneral : Bool -> State -> Type -> Type -> Result UnifyError State
unifyGeneral branch state t1 t2 =
    let
        z1 =
            Rep.zonk state.subst t1

        z2 =
            Rep.zonk state.subst t2
    in
    case ( z1, z2 ) of
        ( TVar v1, TVar v2 ) ->
            unifyVarVar branch state v1 v2

        ( TVar v, TRecord row ) ->
            if v.kind == KRow && rowIsSameVar v row then
                -- `rho ~ { | rho }`: the bare-var-vs-record identity. The
                -- flex-alias path in `bindRowVar` binds a flex var to the
                -- RECORD wrapper `{|rigid}`, which resurfaces here when the
                -- rigid var meets its own alias (previously a spurious
                -- CannotUnify on a legal program).
                Ok state

            else if v.kind == KRow && not (isRigid state v) then
                -- A FLEX row variable's only value is a record, so this arm is
                -- `bindRowVar` in BOTH modes — the mirror of the
                -- `( t, TVar v )` arm below, which already binds a `KRow`
                -- variable to a `TRecord` outside a branch. Keeping this arm on
                -- `bindVar` made the pair order-dependent: `bindVar`'s
                -- `v.kind /= KType` guard refuses a row variable bound to ANY
                -- value type, records included, so `Lit : Int -> Expr env Int`
                -- against `Expr {} Int` failed in the `( TVar, TRecord )` order
                -- and succeeded in the other (MEASURED on the D3 oracle: the
                -- ADT-level kind fix in Type/Env.elm:337-420 makes `env` `KRow`
                -- in every constructor, and K1's `Expr {} Int` is the first
                -- program that reaches this arm with a row variable).
                --
                -- A RIGID row variable deliberately stays on `bindVar`: that is
                -- today's refusal for it (`cannot unify a with {x:Int| a}`),
                -- which `rowgadt_dup_fewer` pins as the message of its known
                -- false reject. Moving it here would answer `RigidVar`
                -- instead — a different message for the same refusal, and a
                -- blast radius this fix does not need.
                bindRowVar branch state v row

            else
                bindVar branch state v (TRecord row)

        ( TVar v, t ) ->
            -- A bare KRow variable against a NON-record type: only the
            -- GADT index shapes reach here with a record; anything else is
            -- the historical kind-mismatch error.
            if branch && v.kind == KRow then
                case t of
                    TRecord row ->
                        bindRowVar branch state v row

                    _ ->
                        bindVar branch state v t

            else
                bindVar branch state v t

        ( t, TVar v ) ->
            if v.kind == KRow then
                case t of
                    TRecord row ->
                        if rowIsSameVar v row then
                            Ok state

                        else
                            bindRowVar branch state v row

                    _ ->
                        bindVar branch state v t

            else
                bindVar branch state v t

        ( TCon n1 a1, TCon n2 a2 ) ->
            if n1 /= n2 then
                Err (CannotUnify z1 z2)

            else if List.length a1 /= List.length a2 then
                Err (CannotUnify z1 z2)

            else
                unifyList branch state a1 a2

        ( TApp h1 as1, TApp h2 as2 ) ->
            -- A5 U2, rule (i): CONSTRUCTOR APPLICATION IS INJECTIVE (the
            -- standard HKT rule — GHC's, and sound here because type
            -- constructors are injective and a constructor variable ranges
            -- over constructors): `f a ~ g b` is `f ~ g` and `a ~ b`. The
            -- arities must already agree; a mismatch is a refusal, never a
            -- guess.
            if List.length as1 /= List.length as2 then
                Err (CannotUnify z1 z2)

            else
                unifyGeneral branch state h1 h2
                    |> Result.andThen (\s -> unifyList branch s as1 as2)

        ( TApp (TVar f) as1, TCon n args ) ->
            -- A5 U2, rule (ii): an application whose head is still a VARIABLE
            -- meets a RESOLVED constructor — the head BECOMES that constructor
            -- (`f a ~ List Int` binds `f := List`), which requires the arities
            -- to agree. `bindVar`'s kind guard is what makes the binding legal.
            -- P10: when the written application is LONGER than the head's own
            -- arity, the head becomes the constructor's PREFIX (a partially
            -- applied constructor: `f b ~ Const c b` binds `f := Const c`) and
            -- the remaining arguments are the application's.
            unifyCtorHead branch state f as1 n args z1 z2

        ( TCon n args, TApp (TVar f) as1 ) ->
            -- The mirror of rule (ii); `unifyGeneral` has no symmetry of its
            -- own, so both orders are spelled out.
            unifyCtorHead branch state f as1 n args z1 z2

        -- Any OTHER pairing — a `TApp` against a function, a tuple, a record, a
        -- label, a resolved application with a non-variable head, or an arity
        -- mismatch above — falls through to the fail-closed `_ ->` arm at the
        -- bottom (and a `TApp` against a `TForall` to the polytype refusals
        -- below them, which stay in front of every guess).

        ( TFun p1 q1, TFun p2 q2 ) ->
            unifyGeneral branch state p1 p2 |> Result.andThen (\s -> unifyGeneral branch s q1 q2)

        ( TTuple ts1, TTuple ts2 ) ->
            if List.length ts1 == List.length ts2 then
                unifyList branch state ts1 ts2

            else
                Err (CannotUnify z1 z2)

        ( TRecord r1, TRecord r2 ) ->
            unifyRow branch state r1 r2

        ( TLabel a, TLabel b ) ->
            -- Two KLabel variables whose bindings are both known: the label
            -- literals must be the same label.
            if a == b then
                Ok state

            else
                Err (CannotUnify z1 z2)

        ( TForall qs1 body1, TForall qs2 body2 ) ->
            -- TWO POLYTYPES are compared ALPHA-EQUIVALENTLY: their bodies are
            -- renamed onto ONE common set of fresh RIGID variables and unified
            -- there. This is the only sound reading available — the checker has
            -- no subsumption — and it is what the "annotation is too general"
            -- police needs (a signatured definition's declared type and its
            -- inferred body type are the SAME polytype, sometimes with
            -- different binder ids because the two annotations were converted
            -- separately). A different binder ARITY is a refusal.
            if List.length qs1 /= List.length qs2 then
                Err (PolyUnify z1 z2)

            else
                unifyPolyBodies branch state qs1 body1 qs2 body2

        ( TForall _ _, _ ) ->
            -- THE UNIFIER NEVER DECOMPOSES A POLYTYPE (rank-2, A2). A nested
            -- `type` binder is not a monotype: matching one against a function,
            -- a constructor, a tuple or a record would be an impredicative
            -- instantiation, and this checker does not have one. The refusal is
            -- BY NAME because the unifier's own words ("cannot unify (type a. a
            -- -> a) with Int -> Int") do not say what to do about it.
            --
            -- The TVar arms ABOVE are the deliberate exception, and they are
            -- the reason this arm sits here: a FLEX variable may be bound to a
            -- polytype (that is how a callee's pattern variable and a `let`
            -- alias carry one — `use g = ...` binds `g`'s fresh variable to the
            -- signature's `TForall`), and a RIGID one refuses through
            -- `bindVar`'s skolem guard. Both leave the polytype INTACT, so a
            -- later use still instantiates it (`Infer.applyTypes`) instead of
            -- unifying it away at a monotype.
            Err (PolyUnify z1 z2)

        ( _, TForall _ _ ) ->
            Err (PolyUnify z1 z2)

        _ ->
            Err (CannotUnify z1 z2)


{-| Rules (ii) and its mirror, factored (P10): a constructor-variable HEAD
applied to `as` meets the resolved application `TCon n args`.

Three counts decide it. More application arguments than the written constructor
takes is a refusal (an over-applied `TCon` cannot be what a shorter application
means). EQUAL counts are the A5 reading: the head IS the constructor
(`f a ~ List Int` binds `f := List`). FEWER is P10: the head is the constructor
applied to its first `|args| - |as|` arguments — a PARTIALLY APPLIED
constructor — and the remaining arguments are the application's (`f b ~ Const c
b` binds `f := Const c`, unifies `b ~ b`).

The kind question is `bindVar`'s guard, not this function's: it admits the
prefix only when the constructor's arity, minus the prefix's length, IS the
variable's kind (`Const`, arity 2, one argument, at a `Type -> Type` variable),
and the table's absence is a refusal. So the counts here are only the SHAPE; a
wrong remaining kind is caught there, and an unknown constructor there too.
-}
unifyCtorHead : Bool -> State -> VarId -> List Type -> String -> List Type -> Type -> Type -> Result UnifyError State
unifyCtorHead branch state f as1 n args z1 z2 =
    if List.length as1 > List.length args then
        Err (CannotUnify z1 z2)

    else if List.length as1 == List.length args then
        bindVar branch state f (TCon n [])
            |> Result.andThen (\s -> unifyList branch s as1 args)

    else
        let
            taken =
                List.length args - List.length as1
        in
        bindVar branch state f (TCon n (List.take taken args))
            |> Result.andThen (\s -> unifyList branch s as1 (List.drop taken args))


{-| The body comparison behind `unifyGeneral`'s two-polytype arm: allocate one
common fresh variable per binder position, mark them all RIGID, rename both
bodies onto them (`Rep.zonk` with a substitution built from the binder ids, so
a nested binder's own ids are still skipped) and unify.

The rigid marks are PERMANENT, like `Infer.freezeBody`'s: the ids are fresh, so
nothing else can reach them, and un-marking would re-open the hole the
comparison exists to close.
-}
unifyPolyBodies : Bool -> State -> List VarId -> Type -> List VarId -> Type -> Result UnifyError State
unifyPolyBodies branch state qs1 body1 qs2 body2 =
    let
        avoid =
            List.map .id qs1 ++ List.map .id qs2

        ( pairs, st1 ) =
            List.foldl
                (\q ( acc, st ) ->
                    let
                        ( f, stFresh ) =
                            freshAvoiding avoid q.kind q.flex st
                    in
                    ( acc ++ [ ( q, f ) ], stFresh )
                )
                ( [], state )
                qs1

        st2 =
            List.foldl (\v st -> markRigid v st) st1 (List.map Tuple.second pairs)

        substFor qs =
            Dict.fromList (List.map2 (\q ( _, f ) -> ( q.id, TVar f )) qs pairs)
    in
    unifyGeneral branch st2 (Rep.zonk (substFor qs1) body1) (Rep.zonk (substFor qs2) body2)


{-| A fresh variable whose id is NOT in `avoid` — the ids of the binders being
renamed onto it. `freshVar` allocates from the state's counter, which in this
tree's live id space cannot collide with a nested binder's (they live in
`Env.binderVarBase`'s private range), so the loop is normally one iteration.
It is here because the collision IS a divergence, MEASURED: a common variable
whose id equalled a binder's made the binder's `zonk` substitution
self-referential (`0 -> TVar 0`) and the compiler hung on the simplest
synthetic polytype. A test row and any future allocator that shares the space
must not be able to rebuild that.
-}
freshAvoiding : List Int -> Kind -> Flex -> State -> ( VarId, State )
freshAvoiding avoid kind flex state =
    let
        ( v, st ) =
            freshVar kind flex state
    in
    if List.member v.id avoid then
        freshAvoiding avoid kind flex st

    else
        ( v, st )


unifyList : Bool -> State -> List Type -> List Type -> Result UnifyError State
unifyList branch state ts1 ts2 =
    case ( ts1, ts2 ) of
        ( [], [] ) ->
            Ok state

        ( t1 :: r1, t2 :: r2 ) ->
            unifyGeneral branch state t1 t2 |> Result.andThen (\s -> unifyList branch s r1 r2)

        -- Unreachable: callers pre-check that the two lists have equal length.
        _ ->
            Err (CannotUnify (TTuple ts1) (TTuple ts2))


{-| Which variable-KIND pairs `unifyVarVar` may identify: two value types, two
LABELS (a label variable's only value is `TLabel`, and the LVar ~ LVar alias of
the label-unification rule is this very case), or two CONSTRUCTOR variables of
the SAME kind (A5 U2: `f a` and `g b` may share a head only when `f` and `g`
have the same arity — kind equality is structural, so `Type -> Type` never
aliases `Type -> Type -> Type`). `KRow` pairs are handled by the row-variable
arm before this test; every CROSS-kind pair is the well-formedness violation (a
`KLabel` variable outside label position, a `KType` variable in it, a value type
in a constructor position) and stays an error.
-}
sameKindUnifiable : VarId -> VarId -> Bool
sameKindUnifiable v1 v2 =
    (v1.kind == KType && v2.kind == KType)
        || (v1.kind == KLabel && v2.kind == KLabel)
        || (Rep.isArrowKind v1.kind && v1.kind == v2.kind)


unifyVarVar : Bool -> State -> VarId -> VarId -> Result UnifyError State
unifyVarVar branch state v1 v2 =
    if v1.id == v2.id then
        Ok state

    else if v1.kind == KRow && v2.kind == KRow then
        -- Two bare ROW variables (the GADT index shape: the tail of one row
        -- refinement meeting the tail of another — `hget`'s recursive call
        -- unifies `rho' ~ rho1` with both sides bare KRow vars). Alias them
        -- through the row-variable path, which already carries the rigid/flex
        -- discipline (a rigid tail may only be aliased BY a flex var, never
        -- bound; two rigid tails stay an error, or a captured equation in
        -- branch mode). This was previously an unreachable-seeming
        -- `CannotUnify`; it is in fact reachable and legitimate.
        bindRowVar branch state v1 { fields = [], tail = RVar v2 }

    else if not (sameKindUnifiable v1 v2) then
        Err (CannotUnify (TVar v1) (TVar v2))

    else if isRigid state v1 && isRigid state v2 then
        -- Two distinct skolems cannot be identified (e.g. `f : a -> b -> a`
        -- with a body that returns its second argument). In branch mode the
        -- identification is only the branch's local refinement: capture it.
        if branch then
            Ok (pushEq { target = v1, body = TVar v2 } state)

        else
            Err (RigidVar v1 (TVar v2))

    else if isRigid state v1 then
        -- v1 is a skolem: it may not be bound, so alias the FLEX v2 to it —
        -- unless v2 carries a `number`/`comparable`/`appendable` constraint
        -- the signature does not promise (`f : a -> a / f x = x + 1`).
        case v2.flex of
            FNone ->
                Ok (addSubst state v2 (TVar v1))

            flex ->
                Err (FlexConflict flex (TVar v1))

    else if isRigid state v2 then
        case v1.flex of
            FNone ->
                Ok (addSubst state v1 (TVar v2))

            flex ->
                Err (FlexConflict flex (TVar v2))

    else
        case ( v1.flex, v2.flex ) of
            ( FNone, _ ) ->
                Ok (addSubst state v1 (TVar v2))

            ( _, FNone ) ->
                Ok (addSubst state v2 (TVar v1))

            -- numbers are comparable, so the more specific marker wins.
            ( FNumber, FComparable ) ->
                Ok (addSubst state v2 (TVar v1))

            ( FComparable, FNumber ) ->
                Ok (addSubst state v1 (TVar v2))

            ( f1, f2 ) ->
                if f1 == f2 then
                    Ok (addSubst state v1 (TVar v2))

                else
                    Err (FlexConflict f1 (TVar v2))


{-| Bind a type variable `v` to type `t` (already zonked). Enforces the occurs
check and the flex-marker constraint, propagating the marker through `List`
and `Tuple` structure (e.g. `comparable ~ List a` marks `a` comparable).
-}
bindVar : Bool -> State -> VarId -> Type -> Result UnifyError State
bindVar branch state v t =
    if v.kind == KLabel then
        -- A label variable's ONLY value is `TLabel` (the WF analogue of
        -- WF-VAR-TAIL). A RIGID label is a signature's skolemized `type l .`
        -- binder: it may not be committed to a literal, which is exactly what
        -- makes selection through a prefixed label RED.
        case t of
            TLabel _ ->
                if isRigid state v then
                    Err (RigidVar v t)

                else
                    Ok (addSubst state v t)

            _ ->
                Err (CannotUnify (TVar v) t)

    else if not (kindAdmitsBinding state.ctorArities v.kind t) then
        -- THE KIND GUARD (plan §4-iii, §7-iii). `KRow`: only `bindRowVar` binds
        -- a row variable, and this is the historical refusal
        -- `rowgadt_dup_fewer` pins as its known false reject. `KArrow`: a
        -- constructor variable may hold a BARE constructor name (`TCon n []` —
        -- a constructor VALUE with no arguments yet, the shape P18 made legal)
        -- or, since P10, a PARTIALLY APPLIED constructor whose remaining kind
        -- is this variable's kind (`Const b` at a `Type -> Type` variable). A
        -- SATURATED `TCon`, a record, a function, a tuple or another
        -- application is a COMPLETE type, and equating one with a constructor
        -- variable is the direction that is unsound.
        Err (CannotUnify (TVar v) t)

    else if isLabelValue t then
        -- The mirror of the KLabel guard above: `TLabel` is a label's value,
        -- and a KType variable never ranges over labels (the WF analogue).
        --
        -- THIS GUARD IS LIVE, not belt-and-braces. MEASURED from source:
        -- `type Box a = Box a` with `f : Label a -> Box a -> Int` and the call
        -- `f (Label "x") (Box 5)` reaches it — `5`'s flexible `number`
        -- variable (KType) meets `TLabel "x"` through this exact `( TVar v, t
        -- )` arm and errors `cannot unify number with x`. Remove it and the
        -- pair falls through to `addSubst`, which binds a KType variable to a
        -- label value. (A7b's record said "no cross-kind pair reaches here
        -- today" — that was wrong; TestMain's "a value variable never binds a
        -- label value (WF)" row is the guard on the guard.)
        Err (CannotUnify (TVar v) t)

    else if isRigid state v then
        -- A skolem cannot be specialized to a concrete type (e.g.
        -- `f : a -> a / f x = "hello"` binds the skolem to String). In
        -- branch mode the specialization is the branch's local refinement
        -- (the row-GADT equation, e.g. rho^ ~ {l:t|rho'}): capture it and
        -- leave the skolem unbound.
        if branch then
            Ok (pushEq { target = v, body = t } state)

        else
            Err (RigidVar v t)

    else if Rep.occurs v t then
        Err (InfiniteType v t)

    else
        case v.flex of
            FNone ->
                Ok (addSubst state v t)

            flex ->
                propagate flex t state
                    |> Result.map (\( t2, st ) -> addSubst st v t2)


{-| May `bindVar` commit a variable of this kind to `t`? A VALUE type (`KType`)
admits a COMPLETE type — a `TCon` is one once its arity no longer exceeds its
argument count, so a PARTIALLY APPLIED constructor (kind `Type -> Type -> …`) is
not (the label/label-value guards are separate arms). A CONSTRUCTOR variable
(`KArrow`) admits a bare `TCon n []` (a constructor value, P18) or —
P10 — a partially applied constructor: `TCon n args` whose arity leaves exactly
this variable's kind (`arity - length args == kindArity kind`). `arity` comes
from `State.ctorArities`, and a name the table does not know is a REFUSAL at a
constructor variable, never a guess — that is what keeps a saturated `List Int`
(arity 1, one argument, `Type -> Type` wanted: 0 /= 1) refused while `Const b`
(arity 2, one argument: 1 == 1) is admitted. A `KRow` variable is bound by
`bindRowVar`, never here, and `KLabel` has its own arm.
-}
kindAdmitsBinding : Dict String Int -> Kind -> Type -> Bool
kindAdmitsBinding arities kind t =
    if kind == KType then
        -- A value-type variable holds a COMPLETE type, so a PARTIALLY APPLIED
        -- constructor — a `TCon n args` whose arity exceeds its argument count,
        -- kind `Type -> Type -> …` — is not one. Before this arm read the table
        -- it admitted anything, so a `type f.` binder that nothing head-applies
        -- is kinded `KType` (prescan clause (1) has no arity for it, clause (2)
        -- only sees a class parameter) and a partial application bound it
        -- freely — the P10 opening reached through a value-type variable.
        -- MEASURED, the red-first shape: `bad : (type f. f -> Int) -> Const c
        -- -> Int` bound `f := Const c` and compiled.
        --
        -- A name the table does not know is REFUSED, because a name with no
        -- arity is exactly the shape this arm exists to catch: `Foo c` (an
        -- undeclared spelling — the converter self-qualifies it, no ctor
        -- scheme keys it) is a partial application the table cannot measure,
        -- and the old ADMISSION here left the whole class open (MEASURED: `bad
        -- : (type f. f -> Int) -> Foo -> Int` with `Foo` declared nowhere
        -- COMPILED). The table is this arm's only kind channel, so the
        -- refusal is only sound over a table that is COMPLETE, which is why
        -- the checker's seed (`Infer.seedTop`: `Env.ctorArities` unioned with
        -- `Builtins.typeConstructorArities`) also carries the builtin and
        -- PRIMITIVE spellings — `Int`/`String`/… are `TCon`s with arity 0 and
        -- an ordinary value bind must still answer. An EMPTY table is "no
        -- table" (the `emptyState` readings) and keeps the historical
        -- admission; the KArrow arm answers the opposite way for an unknown
        -- name because there the arity IS the question. A bare `TCon n []`
        -- whose arity is non-zero is the zero-argument case of the same
        -- partial application and is refused with it. An OVER-applied `TCon`
        -- (`Const Int String Int`) is left ADMITTED: it has no kind at all
        -- rather than an arrow one, and its arity check is the parked P2 seat —
        -- `hkt_partial_overapply` pins that the refusal a reader sees for it is
        -- the CONSTRUCTOR variable's (`cannot unify f with …`, kind mismatch),
        -- and this arm must not answer first.
        case t of
            TCon name args ->
                case Dict.get name arities of
                    Just arity ->
                        arity - List.length args <= 0

                    Nothing ->
                        -- FAIL-CLOSED when the table is AUTHORITATIVE: a name
                        -- it does not know has no arity, and no arity is
                        -- exactly the `List`-shaped hole (an undeclared name
                        -- spelling). An EMPTY table is "no table" — the
                        -- pre-P10 readings that `emptyState` and every literal
                        -- `State` in TestMain keep; no caller that has arity
                        -- information passes an empty one (the checker's seed
                        -- always carries the builtin/primitive spellings).
                        Dict.isEmpty arities

            _ ->
                True

    else if Rep.isArrowKind kind then
        case t of
            TCon _ [] ->
                True

            TCon name args ->
                case Dict.get name arities of
                    Just arity ->
                        arity - List.length args == kindArity kind

                    Nothing ->
                        False

            _ ->
                False

    else
        False


{-| How many arguments a kind consumes (`Type -> Type -> Type` is 2, any
non-arrow is 0) — the number a partially applied constructor must leave.
-}
kindArity : Kind -> Int
kindArity kind =
    case kind of
        KArrow _ codomain ->
            1 + kindArity codomain

        _ ->
            0



{-| Bind a label variable to a label: a literal becomes its `TLabel` value, a
variable becomes the alias of the label-unification rule's LVar ~ LVar case.
Both go through the kinded guards (`bindVar`'s `KLabel` arm / `unifyVarVar`'s
same-kind test), so a rigid label refuses here.
-}
bindLabel : Bool -> State -> VarId -> Label -> Result UnifyError State
bindLabel branch state v l =
    case l of
        LLit name ->
            bindVar branch state v (TLabel name)

        LVar w ->
            if w.id == v.id then
                Ok state

            else
                unifyVarVar branch state v w



-- Row unification (the paper's `uni-row` + Fig-3 rewrite).


unifyRow : Bool -> State -> Row -> Row -> Result UnifyError State
unifyRow branch state r1 r2 =
    case r1.fields of
        ( l, t ) :: rest1 ->
            case rewrite branch state (tailVar r1) r2 l of
                Err (MissingFieldE l2) ->
                    -- Zonk the label: an uncommitted label VARIABLE would
                    -- otherwise reach the message as an internal id
                    -- ("missing field $42").
                    Err (MissingField (Rep.zonkLabel state.subst l2))

                Err (SharedTailE _) ->
                    Err (CannotUnify (TRecord r1) (TRecord r2))

                Err (RigidRowE a) ->
                    Err (RigidVar a (TRecord r2))

                Err (UnboundLabelE v) ->
                    Err (UnboundLabel v)

                Err (RigidLabelE v) ->
                    Err (RigidVar v (TRecord r2))

                Ok ( t2, s2, state1 ) ->
                    unifyGeneral branch state1 t t2
                        |> Result.andThen
                            (\state2 ->
                                unifyRow branch state2
                                    (Rep.zonkRow state2.subst { fields = rest1, tail = r1.tail })
                                    (Rep.zonkRow state2.subst s2)
                            )

        [] ->
            unifyTail branch state r1.tail r2


unifyTail : Bool -> State -> RowTail -> Row -> Result UnifyError State
unifyTail branch state tail r2 =
    case tail of
        REmpty ->
            case r2.fields of
                [] ->
                    case r2.tail of
                        REmpty ->
                            Ok state

                        RVar b ->
                            bindRowVar branch state b { fields = [], tail = REmpty }

                ( l, _ ) :: _ ->
                    Err (MissingField (Rep.zonkLabel state.subst l))

        RVar a ->
            bindRowVar branch state a r2


bindRowVar : Bool -> State -> VarId -> Row -> Result UnifyError State
bindRowVar branch state a row =
    if a.kind /= KRow then
        Err (CannotUnify (TVar a) (TRecord row))

    else if rowIsSameVar a row then
        Ok state

    else if isRigid state a then
        -- A rigid row tail may only be ALIASED to another (flex) row variable
        -- (the row analogue of the flex -> skolem alias in `unifyVarVar`):
        -- binding it to a closed, fielded, or extended row specializes the
        -- signature's row variable.  `rowIsSameVar` above already handled the
        -- `a ~ a` no-op, so `b` here is a DIFFERENT variable.  In branch mode
        -- the specialization is the branch's local row equation
        -- (rho^ ~ {l:t|rho'}): capture it, leave the rigid tail unbound.
        if branch then
            case ( row.fields, row.tail ) of
                ( [], RVar b ) ->
                    if isRigid state b then
                        Ok (pushEq { target = a, body = TRecord row } state)

                    else
                        -- The flex alias is legal globally; no equation needed.
                        Ok (addSubst state b (TRecord { fields = [], tail = RVar a }))

                _ ->
                    Ok (pushEq { target = a, body = TRecord row } state)

        else
            case ( row.fields, row.tail ) of
                ( [], RVar b ) ->
                    if isRigid state b then
                        Err (RigidVar a (TRecord row))

                    else
                        Ok (addSubst state b (TRecord { fields = [], tail = RVar a }))

                _ ->
                    Err (RigidVar a (TRecord row))

    else if Rep.occurs a (TRecord row) then
        Err (InfiniteType a (TRecord row))

    else
        Ok (addSubst state a (TRecord row))


rowIsSameVar : VarId -> Row -> Bool
rowIsSameVar a row =
    case ( row.fields, row.tail ) of
        ( [], RVar b ) ->
            b.id == a.id

        _ ->
            False


tailVar : Row -> Maybe VarId
tailVar row =
    case row.tail of
        REmpty ->
            Nothing

        RVar a ->
            Just a


type RewriteError
    = MissingFieldE Label
    | SharedTailE Label
    | RigidRowE VarId
    | UnboundLabelE VarId
    | RigidLabelE VarId


{-| Rewrite a row to expose `l` at its head (Fig-3), returning the exposed
field type, the remainder row, and the extended state.

`forbidden` is the tail variable of the LEFT row (`tail(r)`): if the rewrite
reaches a row variable equal to it, instantiation is rejected (the paper's
side condition), turning the divergent common-tail program into an error.
-}
rewrite : Bool -> State -> Maybe VarId -> Row -> Label -> Result RewriteError ( Type, Row, State )
rewrite branch state forbidden row l =
    let
        zrow =
            Rep.zonkRow state.subst row
    in
    case Rep.zonkLabel state.subst l of
        LVar v ->
            -- The label to expose is a VARIABLE: COMMIT to the head field of
            -- the row being rewritten (the documented commit discipline — a
            -- label variable in a row has no most general unifier, so the
            -- choice is made left-to-right and the ambiguity is a documented
            -- restriction, never papered over).
            case zrow.fields of
                ( l2, t ) :: rest ->
                    case bindLabel branch state v l2 of
                        Err (RigidVar _ _) ->
                            Err (RigidLabelE v)

                        Err _ ->
                            -- Unreachable: `v` is a label variable and `l2`
                            -- is a label, so the kind guards cannot fire.
                            Err (UnboundLabelE v)

                        Ok st ->
                            Ok ( t, { fields = rest, tail = zrow.tail }, st )

                [] ->
                    -- No fields to commit to. Never EXTEND a bare tail with an
                    -- unknown label: no `Row` can express "some label v"
                    -- (Gaster & Jones' non-empty-rows restriction).
                    Err (UnboundLabelE v)

        LLit name ->
            rewriteLiteral branch state forbidden zrow name (zrow.fields)


{-| The literal-label half of `rewrite` (the historical algorithm): expose the
named field at the head of the row, bubbling it left across fields and
extending a flex row tail when it is absent.
-}
rewriteLiteral : Bool -> State -> Maybe VarId -> Row -> String -> List ( Label, Type ) -> Result RewriteError ( Type, Row, State )
rewriteLiteral branch state forbidden zrow name fields =
    case fields of
        ( l2, t ) :: rest ->
            if l2 == LLit name then
                -- row-head: l is already first; the FIRST occurrence is the
                -- selectable one (scoped labels).
                Ok ( t, { fields = rest, tail = zrow.tail }, state )

            else
                -- row-swap: recurse into the tail, then prepend this field back.
                rewrite branch state forbidden { fields = rest, tail = zrow.tail } (LLit name)
                    |> Result.map
                        (\( t2, s2, st ) ->
                            ( t2, { fields = ( l2, t ) :: s2.fields, tail = s2.tail }, st )
                        )

        [] ->
            case zrow.tail of
                REmpty ->
                    -- tail-Empty and l absent: cannot expose l.
                    Err (MissingFieldE (LLit name))

                RVar a ->
                    if forbidden == Just a then
                        -- Paper side condition a /= tail(r): reject instantiating
                        -- the LEFT row's tail, or unification would loop.
                        Err (SharedTailE (LLit name))

                    else if isRigid state a then
                        -- A rigid (skolemized) row tail must not be EXTENDED
                        -- with a new field `l`: that would specialize the
                        -- signature's row variable (the row analogue of the
                        -- KType skolem guard).  In branch mode the extension is
                        -- the branch's local row equation: capture it, still
                        -- hand out the fresh-field view, bind nothing.
                        if branch then
                            let
                                ( gamma, st1 ) =
                                    freshVar KType FNone state

                                ( beta, st2 ) =
                                    freshVar KRow FNone st1
                            in
                            Ok
                                ( TVar gamma
                                , { fields = [], tail = RVar beta }
                                , pushEq { target = a, body = TRecord { fields = [ ( LLit name, TVar gamma ) ], tail = RVar beta } } st2
                                )

                        else
                            Err (RigidRowE a)

                    else
                        let
                            ( gamma, st1 ) =
                                freshVar KType FNone state

                            ( beta, st2 ) =
                                freshVar KRow FNone st1
                        in
                        Ok
                            ( TVar gamma
                            , { fields = [], tail = RVar beta }
                            , addSubst st2 a (TRecord { fields = [ ( LLit name, TVar gamma ) ], tail = RVar beta })
                            )



-- Flex-marker propagation (Elm 0.19's number/comparable/appendable supers).


propagate : Flex -> Type -> State -> Result UnifyError ( Type, State )
propagate flex t state =
    case flex of
        FNone ->
            Ok ( t, state )

        FNumber ->
            if isInt t || isFloat t then
                Ok ( t, state )

            else
                Err (FlexConflict flex t)

        FAppendable ->
            if isString t then
                Ok ( t, state )

            else
                case t of
                    -- List of ANY element is appendable; no element constraint.
                    TCon "List" [ _ ] ->
                        Ok ( t, state )

                    _ ->
                        Err (FlexConflict flex t)

        FComparable ->
            comparableType t state


comparableType : Type -> State -> Result UnifyError ( Type, State )
comparableType t state =
    case t of
        TCon "Int" [] ->
            Ok ( t, state )

        TCon "Float" [] ->
            Ok ( t, state )

        TCon "Char" [] ->
            Ok ( t, state )

        TCon "String" [] ->
            Ok ( t, state )

        TCon "List" [ e ] ->
            comparableType e state |> Result.map (\( e2, st ) -> ( TCon "List" [ e2 ], st ))

        TTuple ts ->
            mapAccumState comparableType ts state |> Result.map (\( ts2, st ) -> ( TTuple ts2, st ))

        TVar e ->
            comparableVar e state

        _ ->
            Err (FlexConflict FComparable t)


comparableVar : VarId -> State -> Result UnifyError ( Type, State )
comparableVar e state =
    if isRigid state e then
        -- A skolem must not be re-marked comparable (re-marking binds it to a
        -- fresh comparable variable): the body imposes a constraint the
        -- signature does not promise.
        Err (FlexConflict FComparable (TVar e))

    else
        case e.flex of
            FComparable ->
                Ok ( TVar e, state )

            -- numbers are comparable; keep the more specific marker.
            FNumber ->
                Ok ( TVar e, state )

            FNone ->
                -- Redirect e to a FRESH comparable variable (a distinct id, never a
                -- same-id re-mark: the substitution is keyed by id, so binding e to
                -- a same-id var would be a self-cycle that makes zonk diverge).
                let
                    ( marked, st ) =
                        freshVar KType FComparable state
                in
                Ok ( TVar marked, addSubst st e (TVar marked) )

            FAppendable ->
                Err (FlexConflict FComparable (TVar e))


mapAccumState : (a -> State -> Result e ( b, State )) -> List a -> State -> Result e ( List b, State )
mapAccumState f xs state =
    case xs of
        [] ->
            Ok ( [], state )

        x :: rest ->
            case f x state of
                Err err ->
                    Err err

                Ok ( b, st ) ->
                    mapAccumState f rest st
                        |> Result.map (\( bs, st2 ) -> ( b :: bs, st2 ))


isInt : Type -> Bool
isInt t =
    case t of
        TCon "Int" [] ->
            True

        _ ->
            False


isFloat : Type -> Bool
isFloat t =
    case t of
        TCon "Float" [] ->
            True

        _ ->
            False


isString : Type -> Bool
isString t =
    case t of
        TCon "String" [] ->
            True

        _ ->
            False


isLabelValue : Type -> Bool
isLabelValue t =
    case t of
        TLabel _ ->
            True

        _ ->
            False



-- Substitution helpers.


addSubst : State -> VarId -> Type -> State
addSubst state v t =
    { state | subst = Rep.extend v t state.subst }



-- Error rendering.


describe : UnifyError -> String
describe err =
    case err of
        MissingField l ->
            "missing field " ++ Rep.labelName l

        UnboundLabel v ->
            "cannot determine label "
                ++ Rep.pretty (TVar v)
                ++ " from a row with no fields"

        CannotUnify t1 t2 ->
            "cannot unify " ++ Rep.pretty t1 ++ " with " ++ Rep.pretty t2 ++ kindNote t1 t2

        InfiniteType v t ->
            "infinite type: " ++ Rep.pretty (TVar v) ++ " = " ++ Rep.pretty t

        FlexConflict flex t ->
            "cannot unify " ++ flexName flex ++ " with " ++ Rep.pretty t

        RigidVar v t ->
            "type variable " ++ Rep.pretty (TVar v) ++ " is rigid (from the signature) and cannot be unified with " ++ Rep.pretty t

        PolyUnify t1 t2 ->
            "a polymorphic type may not be unified — annotate the argument ("
                ++ Rep.pretty t1
                ++ " vs "
                ++ Rep.pretty t2
                ++ ")" 


flexName : Flex -> String
flexName flex =
    case flex of
        FNone ->
            "type variable"

        FNumber ->
            "number"

        FComparable ->
            "comparable"

        FAppendable ->
            "appendable"


{-| Name the KINDS when two bare variables of different kinds are the clash:
`Rep.pretty` renders every variable as a letter, so a KLabel/KType mismatch
reads `cannot unify a with a` — a message with no information in it (MEASURED
on `f : Label l -> l -> Int`). Two variables of the SAME kind say nothing new,
so the note is empty there and every other message is unchanged.

A5 U2 extends the note to a CONSTRUCTOR variable against a NON-variable: with a
`Type -> Type` variable on one side, `cannot unify a with List` would otherwise
hide that the clash is a KIND one, and `a Int` against `Int Int` would read as
two value types.
-}
kindNote : Type -> Type -> String
kindNote t1 t2 =
    case ( t1, t2 ) of
        ( TVar a, TVar b ) ->
            if a.kind == b.kind then
                ""

            else
                " (kind mismatch: " ++ kindName a.kind ++ " vs " ++ kindName b.kind ++ ")"

        ( TVar a, _ ) ->
            arrowKindNote a

        ( _, TVar b ) ->
            arrowKindNote b

        _ ->
            ""


{-| The one-sided half of `kindNote`: only a CONSTRUCTOR variable says anything
a reader cannot see (a value/row/label variable meeting a non-variable type is
the shape every ordinary refusal has).
-}
arrowKindNote : VarId -> String
arrowKindNote v =
    if Rep.isArrowKind v.kind then
        " (kind mismatch: a type-constructor variable of kind " ++ kindSpelling v.kind ++ " vs a value type)"

    else
        ""


kindName : Kind -> String
kindName kind =
    case kind of
        KType ->
            "a value type variable"

        KRow ->
            "a row variable"

        KLabel ->
            "a label variable"

        KArrow domain codomain ->
            kindDomainSpelling domain ++ " -> " ++ kindSpelling codomain


{-| A kind as the LEFT of an arrow: a `KArrow` there needs parentheses
(`(Type -> Type) -> Type`), everything else reads as itself.
-}
kindDomainSpelling : Kind -> String
kindDomainSpelling kind =
    case kind of
        KArrow _ _ ->
            "(" ++ kindSpelling kind ++ ")"

        _ ->
            kindSpelling kind


{-| The kind as the SURFACE spells it (`Type`, `Type -> Type`) — the arm
`kindName`'s arrow case composes with, since the scalar arms are prose
("a value type variable").
-}
kindSpelling : Kind -> String
kindSpelling kind =
    case kind of
        KType ->
            "Type"

        KRow ->
            "Row"

        KLabel ->
            "Label"

        KArrow domain codomain ->
            kindDomainSpelling domain ++ " -> " ++ kindSpelling codomain
