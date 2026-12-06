module Type.Representation exposing
    ( Kind(..)
    , Flex(..)
    , VarId
    , Label(..)
    , Type(..)
    , Row
    , RowTail(..)
    , Subst
    , var
    , isArrowKind
    , tInt, tFloat, tBool, tChar, tString, tUnit, tNever, tList
    , emptySubst, extend, lookup, compose, zonk, zonkRow, zonkLabel, labelName
    , occurs, occursRow
    , pretty, prettyRow, renderLabel
    )

{-| The type representation for the fx-ui typechecker: a Hindley-Milner type
syntax extended with Leijen-style extensible records (scoped labels).

The interesting parts are the `Row` (an insertion-ordered field list plus a
row-typed tail, where DUPLICATE labels are legal and retained — a scoped label
is the *first* occurrence) and the `Flex` marker on type variables (Elm 0.19's
`number`/`comparable`/`appendable` flex-supers, which replace typeclasses).

This module is pure Elm (elm/core only) and must stay free of `Lower.*` imports
so it can be unit-tested in isolation via `src/TestMain.elm`.


## Kinds

`KType` is the kind of value types; `KRow` is the kind of row *tails* — a row
variable is only ever bound to a `Row` (see `zonkRow`), never to a value type.
`KLabel` is the kind of row LABELS: a label in `Row.fields` is either a
literal or a `KLabel` variable (`Label = LLit String | LVar VarId`), whose only
possible binding is `TLabel` — so a label variable never reaches lowering.


## Substitution

The substitution is keyed by the unique `id` field of `VarId` and is KINDED:
the unifier is responsible for binding `KRow` variables only to `TRecord`
values.  `zonk` applies a substitution to fixpoint, splicing a bound row
variable's fields into the enclosing row's field list (a `RVar` tail bound to
`TRecord { fields, tail }` expands to `outerFields ++ fields` with the bound
tail).

-}

import Dict exposing (Dict)


{-| The kind of a type variable.  `KRow` variables range over row tails (they
only ever appear as the `RVar` tail of a `Row`); `KLabel` variables range over
field LABELS (they only ever appear as a `Label`'s `LVar` — or as a type
argument whose position's kind is `KLabel`, e.g. `Has l t rho`); `KType`
variables range over ordinary value types.

The well-formedness rule is the analogue of the row calculus's WF-VAR-TAIL: a
`KLabel` variable may occur only in label position, and a `KType`/`KRow`
variable may not (enforced at `Type.Unify.bindVar`/`unifyVarVar`).

`KArrow` is the kind of a type CONSTRUCTOR variable (A5): `List` has kind
`KArrow KType KType`, `Result` is `KArrow KType (KArrow KType KType)`. It is
curried, so kind equality stays structural `==`. A `KArrow`-kinded variable is
applied through `TApp` (`f a`), never by `TCon`.
-}
type Kind
    = KType
    | KRow
    | KLabel
    | KArrow Kind Kind


{-| A flex marker on a `KType` variable, mirroring Elm 0.19's special built-in
type variables.  `FNone` is an ordinary (rigid once inferred) variable.
-}
type Flex
    = FNone
    | FNumber
    | FComparable
    | FAppendable


{-| A type-variable identity: a globally-unique `id` plus its `kind` and flex
marker.  Two `VarId`s are the same variable iff their `id` fields match.
-}
type alias VarId =
    { id : Int
    , kind : Kind
    , flex : Flex
    }


{-| Build a `VarId`.  `var 0 KType FNone` is an ordinary type variable 0.
-}
var : Int -> Kind -> Flex -> VarId
var id kind flex =
    { id = id, kind = kind, flex = flex }


{-| Is this the kind of a type CONSTRUCTOR variable (`Type -> Type`, …)? The
one predicate every kind-aware seat asks (`Unify.bindVar`'s guard,
`sameKindUnifiable`, `kindNote`, `Env`'s kind prescans), so no seat can drift
from the others about which kinds are arrows.
-}
isArrowKind : Kind -> Bool
isArrowKind kind =
    case kind of
        KArrow _ _ ->
            True

        _ ->
            False


{-| A field label: a literal name, or a `KLabel` VARIABLE — the label-variable
form (`Has l t { l : t | rho }`).  A label is deliberately not a `Type`: most
`Row.fields` readers only ever want the name, so `LLit` keeps them mechanical,
and the variable form exists only where unification looks.

A `KLabel` variable's only possible binding is `TLabel` (or another `KLabel`
variable), so the binding rides the existing `Subst`.
-}
type Label
    = LLit String
    | LVar VarId


{-| A type.  Named types (`Int`, `Float`, `Bool`, `Char`, `String`, `()`,
`List`, `Never`, and user ADTs qualified as `"Mod.Name"`) are `TCon name args`;
tuples are `TTuple`; rows are `TRecord`; a `KLabel` variable's value is
`TLabel` (its only binding; it is never a value type).

A NESTED `type` binder (rank-2, A2) is `TForall qs body` — the `qs` are BOUND
in `body`, not free variables: `occurs` and the free-variable walks SKIP them
(the capture guard: a substitution must never act under a binder that rebinds
its target), every READ of the polytype freshens it (skolemised at an
argument check, flex-instantiated at an application head), and the unifier
never decomposes one (`Type.Unify.unifyGeneral`'s explicit refusal).

`TApp head args` (A5) is a type-constructor application whose head is a
VARIABLE — the higher-kinded spelling `f a` — and, transiently, a head the
substitution has already resolved (`zonk` reduces that to `TCon n (as ++ args)`,
so no reader ever meets a stuck application whose head is known).
-}
type Type
    = TVar VarId
    | TCon String (List Type)
    | TApp Type (List Type)
    | TFun Type Type
    | TTuple (List Type)
    | TRecord Row
    | TLabel String
    | TForall (List VarId) Type


{-| A row: fields in INSERTION order plus a tail.  Duplicate labels are legal
and retained (scoped labels); the FIRST occurrence of a label is the one
`select`/`restrict` act on.
-}
type alias Row =
    { fields : List ( Label, Type )
    , tail : RowTail
    }


{-| A row tail: closed (`REmpty`) or a `KRow` variable.
-}
type RowTail
    = REmpty
    | RVar VarId


{-| A kinded substitution, keyed by variable id.  Row variables are only ever
mapped to `TRecord` values (the unifier enforces this).
-}
type alias Subst =
    Dict Int Type



-- Convenient named types.


tInt : Type
tInt =
    TCon "Int" []


tFloat : Type
tFloat =
    TCon "Float" []


tBool : Type
tBool =
    TCon "Bool" []


tChar : Type
tChar =
    TCon "Char" []


tString : Type
tString =
    TCon "String" []


tUnit : Type
tUnit =
    TCon "()" []


tNever : Type
tNever =
    TCon "Never" []


tList : Type -> Type
tList elem =
    TCon "List" [ elem ]



-- Substitution.


emptySubst : Subst
emptySubst =
    Dict.empty


extend : VarId -> Type -> Subst -> Subst
extend v t s =
    Dict.insert v.id t s


lookup : VarId -> Subst -> Maybe Type
lookup v s =
    Dict.get v.id s


{-| Compose substitutions: `compose s1 s2` is `s1` after `s2` — every RHS of
`s2` is first zonked under `s1`, then `s1`'s own bindings win.
-}
compose : Subst -> Subst -> Subst
compose s1 s2 =
    Dict.union s1 (Dict.map (\_ t -> zonk s1 t) s2)


{-| Apply a substitution to a type to fixpoint (zonk).  A `TVar` bound to
another type is replaced and the result re-zonked; a bound row variable is
spliced into its enclosing row's field list.

A subtree the substitution cannot change is returned UNCHANGED — the shared
original node, not a fresh copy.  Types are immutable and Elm has no reference
identity, so sharing is observably identical to rebuilding; it just skips
allocating a copy of every untouched node on every zonk.  The touch test is
variable MEMBERSHIP itself, so an unbound leaf pays only the same `Dict` miss
the `TVar` arm would.
-}
zonk : Subst -> Type -> Type
zonk s t =
    if Dict.isEmpty s then
        -- Nothing is bound anywhere, so no type can change.
        t

    else
        case t of
            TVar v ->
                case Dict.get v.id s of
                    Just t2 ->
                        zonk s t2

                    Nothing ->
                        t

            TCon name args ->
                if substTouches s args then
                    TCon name (List.map (zonk s) args)

                else
                    t

            TApp head args ->
                -- THE REDUCTION (plan D1c): a constructor VARIABLE the
                -- substitution has resolved makes the application READ as the
                -- resolved constructor's own, so every reader behind zonk
                -- (Exhaustive, Monomorphise, `pretty`) meets `List a`, never
                -- `(f a)` with `f := List`. Fires HERE and nowhere else: zonk is
                -- the one point every read goes through.
                if appIsStuck s head args then
                    t

                else
                    reduceApp (zonk s head) (List.map (zonk s) args)

            TFun a b ->
                if typeTouches s a || typeTouches s b then
                    TFun (zonk s a) (zonk s b)

                else
                    t

            TTuple ts ->
                if substTouches s ts then
                    TTuple (List.map (zonk s) ts)

                else
                    t

            TRecord row ->
                if rowTouches s row then
                    TRecord (zonkRow s row)

                else
                    t

            TLabel _ ->
                t

            TForall qs body ->
                -- THE CAPTURE GUARD (§8-i, seat one): a substitution must never
                -- act under a binder that REBINDS its target, so the binder's
                -- ids are REMOVED from the substitution for the body's zonk.
                -- Nested binder ids live in a private id range
                -- (`Env.binderVarBase`), so nothing binds one today; the guard
                -- is what keeps that true if a future allocator shares the
                -- space (the Lean `substTyVar_fixes` lesson, MEASURED there).
                let
                    s2 =
                        List.foldl (\q d -> Dict.remove q.id d) s qs
                in
                if typeTouches s2 body then
                    TForall qs (zonk s2 body)

                else
                    t


{-| Is this application already in its NORMAL form — a head that is still a
VARIABLE, with nothing in it the substitution can touch? Only that form
survives a zonk; a head that is already a constructor (or another application)
REDUCES (`reduceApp`), whatever the substitution touches.

"NO READER MEETS A STUCK APPLICATION WHOSE HEAD IS KNOWN" therefore holds BY
CONSTRUCTION, not by these touch tests: `TApp` is built at exactly one site
(`Env.convert`'s lowercase-head arm, a `TVar` head), and this arm is the one
point every read goes through (`zonk`). The touch test below is the same
sharing short-circuit the file's other arms use — an application nothing can
change is returned as the shared node, never rebuilt.
-}
appIsStuck : Subst -> Type -> List Type -> Bool
appIsStuck s head args =
    case head of
        TVar _ ->
            not (typeTouches s head || substTouches s args)

        _ ->
            False


{-| The reduction `zonk`'s `TApp` arm applies to an application whose head has
been zonked: a resolved constructor ABSORBS the arguments into its own (a
nested application FLATTENS), so the stuck form — a head that is still a
variable — is the only `TApp` that survives a zonk.
-}
reduceApp : Type -> List Type -> Type
reduceApp head args =
    case head of
        TCon name headArgs ->
            TCon name (headArgs ++ args)

        TApp inner innerArgs ->
            TApp inner (innerArgs ++ args)

        _ ->
            TApp head args


{-| Zonk a row: zonk each field's label and type, then splice a bound row
tail.
-}
zonkRow : Subst -> Row -> Row
zonkRow s row =
    if rowTouches s row then
        let
            fields =
                List.map (\( l, t ) -> ( zonkLabel s l, zonk s t )) row.fields
        in
        case row.tail of
            REmpty ->
                { fields = fields, tail = REmpty }

            RVar v ->
                case Dict.get v.id s of
                    Just (TRecord bound) ->
                        -- A row variable bound to a Row expands into that row's
                        -- (zonked) fields with its tail becoming ours.
                        let
                            spliced =
                                zonkRow s bound
                        in
                        { fields = fields ++ spliced.fields
                        , tail = spliced.tail
                        }

                    Just (TVar w) ->
                        -- A row variable bound to ANOTHER VARIABLE. The only
                        -- writer of a row-var-to-var binding is the alias
                        -- expansion (`Env.expandAliasBody`), which binds the
                        -- body's tail sentinel to the caller's argument var:
                        -- the unifier always wraps a row bind in a `TRecord`
                        -- (the arm above). So the expanded tail IS `w`.
                        { fields = fields, tail = RVar w }

                    _ ->
                        -- Unbound (or a kind violation, which the unifier forbids).
                        { fields = fields, tail = RVar v }

    else
        row


{-| Zonk a label: a `LVar` bound to `TLabel` becomes the literal; a `LVar`
aliased to another `KLabel` variable follows the chain.  Anything else (an
unbound label variable) is returned unchanged.
-}
zonkLabel : Subst -> Label -> Label
zonkLabel s l =
    case l of
        LLit _ ->
            l

        LVar v ->
            case Dict.get v.id s of
                Just (TLabel name) ->
                    LLit name

                Just (TVar w) ->
                    zonkLabel s (LVar w)

                _ ->
                    l


{-| The field NAME of a label, for the sites that only ever see literal
labels (the lowerer, the pretty-printer's row text).  An unresolved label
variable renders as `$<id>`: a spelling no source field can have, so a
comparison against a real field name simply never matches.
-}
labelName : Label -> String
labelName l =
    case l of
        LLit s ->
            s

        LVar v ->
            "$" ++ ByteString.fromInt v.id


-- Touch tests for the zonk short-circuit: does the substitution bind ANY
-- variable occurring in the type/row?  Like `occurs`, these walks allocate
-- nothing (a miss is one `Dict` branch).


typeTouches : Subst -> Type -> Bool
typeTouches s t =
    case t of
        TVar v ->
            Dict.member v.id s

        TCon _ args ->
            substTouches s args

        TApp head args ->
            typeTouches s head || substTouches s args

        TFun a b ->
            typeTouches s a || typeTouches s b

        TTuple ts ->
            substTouches s ts

        TRecord row ->
            rowTouches s row

        TLabel _ ->
            False

        TForall qs body ->
            typeTouches (List.foldl (\q d -> Dict.remove q.id d) s qs) body


substTouches : Subst -> List Type -> Bool
substTouches s ts =
    List.any (typeTouches s) ts


rowTouches : Subst -> Row -> Bool
rowTouches s row =
    (case row.tail of
        REmpty ->
            False

        RVar v ->
            -- A bound tail SPLICES into the enclosing row, so it forces a
            -- rebuild on its own (never short-circuit past a row splice).
            Dict.member v.id s
    )
        || List.any (\( l, t ) -> labelTouches s l || typeTouches s t) row.fields


labelTouches : Subst -> Label -> Bool
labelTouches s l =
    case l of
        LLit _ ->
            False

        LVar v ->
            Dict.member v.id s



-- Occurs check (kind-aware: a KRow variable occurs via any row tail).


occurs : VarId -> Type -> Bool
occurs target t =
    case t of
        TVar v ->
            v.id == target.id

        TCon _ args ->
            List.any (occurs target) args

        TApp head args ->
            -- The head var IS an occurrence: `occurs f (f a)` is True.
            occurs target head || List.any (occurs target) args

        TFun a b ->
            occurs target a || occurs target b

        TTuple ts ->
            List.any (occurs target) ts

        TRecord row ->
            occursRow target row

        TLabel _ ->
            False

        TForall qs body ->
            -- THE CAPTURE GUARD: a binder that REBINDS the target hides it —
            -- the occurrences inside `body` are the binder's own variable, not
            -- the one being asked about (the Lean `substTyVar_fixes` lesson).
            if List.any (\q -> q.id == target.id) qs then
                False

            else
                occurs target body


occursRow : VarId -> Row -> Bool
occursRow target row =
    List.any
        (\( l, t ) ->
            occursLabel target l || occurs target t
        )
        row.fields
        || occursTail target row.tail


occursLabel : VarId -> Label -> Bool
occursLabel target l =
    case l of
        LLit _ ->
            False

        LVar v ->
            v.id == target.id


occursTail : VarId -> RowTail -> Bool
occursTail target tail =
    case tail of
        REmpty ->
            False

        RVar v ->
            v.id == target.id



-- Pretty-printer.  Renders scoped rows VERBATIM (duplicate labels are all
-- shown), assigns type variables lowercase names in first-appearance order,
-- and spells flex markers as Elm does (`number`/`comparable`/`appendable`).


pretty : Type -> String
pretty t =
    render (namesFor (dedupe (collectVars t []))) t


prettyRow : Row -> String
prettyRow row =
    renderRow (namesFor (dedupe (collectVarsRow row []))) row


{-| P8 — the naming, and the one thing a reader cannot see otherwise: a
CONSTRUCTOR variable (`KArrow` kind, `f : Type -> Type`) takes the next
CONSTRUCTOR letter (`f`, `g`, …) instead of the next value letter, so an error
message never says `a` where it means a type constructor — the `f a` shape a
source annotation would spell. Value/row/label variables keep `a`, `b`, …; a
name already taken is skipped, so two different variables never print alike.
-}
namesFor : List VarId -> Dict Int String
namesFor vars =
    let
        step v ( dict, nextVal, nextCtor ) =
            if Dict.member v.id dict then
                ( dict, nextVal, nextCtor )

            else if isArrowKind v.kind then
                ( Dict.insert v.id (freeName dict 102 21 nextCtor) dict, nextVal, nextCtor + 1 )

            else
                ( Dict.insert v.id (freeName dict 97 26 nextVal) dict, nextVal + 1, nextCtor )

        ( names, _, _ ) =
            List.foldl step ( Dict.empty, 0, 0 ) vars
    in
    names


{-| The `i`th name in a series — value variables from `a` (base 97, 26
letters), constructor variables from `f` (base 102, 21) — with the next index
taken while that name is already assigned, so two different variables never
print alike in one message.
-}
freeName : Dict Int String -> Int -> Int -> Int -> String
freeName taken base bound i =
    let
        letter =
            ByteString.fromChar (Char.fromCode (base + modBy bound i))

        candidate =
            if i < bound then
                letter

            else
                letter ++ ByteString.fromInt (i // bound)
    in
    if List.member candidate (Dict.values taken) then
        freeName taken base bound (i + 1)

    else
        candidate


render : Dict Int String -> Type -> String
render names t =
    case t of
        TVar v ->
            varName names v

        TCon name args ->
            if List.isEmpty args then
                name

            else
                name ++ " " ++ ByteString.join " " (List.map (renderAtomic names) args)

        TApp head args ->
            renderAtomic names head ++ " " ++ ByteString.join " " (List.map (renderAtomic names) args)

        TFun a b ->
            renderAtomic names a ++ " -> " ++ render names b

        TTuple ts ->
            "(" ++ ByteString.join ", " (List.map (render names) ts) ++ ")"

        TRecord row ->
            renderRow names row

        TLabel name ->
            name

        TForall qs body ->
            "(type "
                ++ ByteString.join " " (List.map (varName names) qs)
                ++ ". "
                ++ render names body
                ++ ")"


renderRow : Dict Int String -> Row -> String
renderRow names row =
    let
        fieldStrs =
            List.map (\( l, t ) -> renderLabel names l ++ ":" ++ render names t) row.fields

        body =
            ByteString.join ", " fieldStrs

        tailStr =
            case row.tail of
                REmpty ->
                    ""

                RVar v ->
                    "| " ++ varName names v
    in
    "{" ++ body ++ tailStr ++ "}"


{-| Render a label: a literal keeps its spelling, a variable its assigned
letter (a label variable that unification has not bound yet).
-}
renderLabel : Dict Int String -> Label -> String
renderLabel names l =
    case l of
        LLit name ->
            name

        LVar v ->
            varName names v


-- Parenthesize a type only when it would otherwise change precedence as an
-- argument (a function type).
renderAtomic : Dict Int String -> Type -> String
renderAtomic names t =
    case t of
        TFun _ _ ->
            "(" ++ render names t ++ ")"

        _ ->
            render names t


varName : Dict Int String -> VarId -> String
varName names v =
    case v.flex of
        FNumber ->
            "number"

        FComparable ->
            "comparable"

        FAppendable ->
            "appendable"

        FNone ->
            Maybe.withDefault ("t" ++ ByteString.fromInt v.id) (Dict.get v.id names)


collectVars : Type -> List VarId -> List VarId
collectVars t acc =
    case t of
        TVar v ->
            addVar v acc

        TCon _ args ->
            List.foldl collectVars acc args

        TApp head args ->
            -- The head is a free variable of the type, so `freeVars`/
            -- `generalize` quantify a constructor variable like any other.
            List.foldl collectVars (collectVars head acc) args

        TFun a b ->
            -- Left-to-right (argument then result) so `a -> b` names its
            -- variables in source order, matching Elm's own type rendering.
            collectVars b (collectVars a acc)

        TTuple ts ->
            List.foldl collectVars acc ts

        TRecord row ->
            collectVarsRow row acc

        TLabel _ ->
            acc

        TForall qs body ->
            -- The BINDER's ids are collected FIRST so they take the first
            -- letters (the body's occurrences of them are deduped away), and
            -- the body's OTHER free variables follow.
            collectVars body (List.foldl (\q a -> addVar q a) acc qs)


collectVarsRow : Row -> List VarId -> List VarId
collectVarsRow row acc =
    let
        accFields =
            List.foldl (\( l, t ) a -> collectVars t (collectLabelVars l a)) acc row.fields
    in
    case row.tail of
        REmpty ->
            accFields

        RVar v ->
            addVar v accFields


collectLabelVars : Label -> List VarId -> List VarId
collectLabelVars l acc =
    case l of
        LLit _ ->
            acc

        LVar v ->
            addVar v acc



-- Flex markers render literally, so they do not consume a letter.
addVar : VarId -> List VarId -> List VarId
addVar v acc =
    if v.flex /= FNone then
        acc

    else
        acc ++ [ v ]


dedupe : List VarId -> List VarId
dedupe xs =
    List.foldl
        (\x acc ->
            if List.any (\y -> y.id == x.id) acc then
                acc

            else
                acc ++ [ x ]
        )
        []
        xs



