module Type.Infer exposing ( inferUnit, inferUnitHatch, inferUnitCollectHoles, CheckedUnit )

{-| Algorithm W over `Node Expression`/`Node Pattern`, reusing `Type.Unify`
state threading (`Uni.State{ subst, fresh }`).

This pass infers a type for every top-level function in a single module
(treated as ONE recursive group, order-independent), checks each body against
its signature (or a fresh mono variable for unsignatured definitions), and
EMITS the four surgical AST rewrites the lowerer needs:

  1. `a ++ b`  ->  `String.append a b` / `List.append a b`, chosen by zonking
     the site's `appendable` variable at the end of the declaration
     (still-flex -> `ambiguous (++)`).  `List.append` takes ANY element type.
  2. `Record.remove '<lit>' r`  ->  `Prelude.removeFieldImpl "<lit>" r`
     (the label literal is normalized to a `String`).
  3. `InsertionValue e`  ->  `e`  (an insertion setter RHS unwraps to its
     inner expression; insertion and update lower identically = prepend).
  4. `_` (a `HoleExpr`)  ->  the term `Type.Synthesize` found for it, at the
     clause's end, re-checked by the ordinary rules (holesynth U2; see
     `synthesizeHoles`).

The rewritten `File` is returned so `Lower.Module.compileSources` (S6) can
lower it unchanged.

Name resolution mirrors `Lower.Expr` (local scope -> alias-table rows
first-match -> globals membership -> self-qualified fallback), sharing
`Lower.Module.aliasTableFor`/`exportedNames` so the two passes cannot drift.

Type aliases are transparent: a `TCon` whose name is a registered alias is
expanded (row-kind generics splice into row-tail positions via `zonk`).

This module is pure Elm (elm/core + elm-syntax + the Type.* modules + the
shared Lower.Module alias tables).

-}

import Set exposing (Set)
import Dict exposing (Dict)
import Type.Exhaustive as Exhaustive
import Elm.Syntax.Declaration as Declaration exposing (Declaration(..))
import Elm.Syntax.Expression as Expression exposing ( Expression(..), Function, Case, RecordSetter, LetDeclaration(..), TypedQuoteNode )
import Elm.Syntax.File as File
import Elm.Syntax.Exposing as Exposing
import Elm.Syntax.Import as Import
import Elm.Syntax.Module as SyntaxModule
import Elm.Syntax.Node as Node exposing (Node(..))
import Elm.Syntax.Pattern as Pattern exposing (Pattern(..), QualifiedNameRef)
import Elm.Syntax.Range as Range exposing (Range)
import Lower.Expr as LowerExpr
import Lower.Resolve as LowerModule
import Type.Builtins as Builtins
import Type.Env as Env exposing (Scheme, Env)
import Type.Error as Error exposing (TypeError)
import Type.HoleModel as HoleModel exposing (HoleHatch, HoleRequest)
import Type.Representation as Rep exposing (Flex(..), Kind(..), Label(..), Row, RowTail(..), Type(..), VarId)
import Type.Synthesize as Synth
import Type.Unify as Uni



-- ======================= PUBLIC API =======================


{-| A checked + rewritten unit: the rewritten `File` (ready to lower) and the
unit's value schemes (qualified `"Mod.name"` keys) for merging into the global
environment for downstream units.

`nodeTypes` (monomorphisation S2/M0b) is a PURELY ADDITIVE instrumentation
record: every expression node's inferred type (one entry per `inferExpr` visit)
and every pattern binder's type, each zonked ONCE at unit end against the
unit's final substitution. It is built where the checker already computes the
type, changes no judgment, no unification, and no rewrite, and changes nothing
about the existing fields — `file`/`schemes` are bit-for-bit what they
were before this field existed. A range with TWO DIFFERENT zonked types in the
list is a real possibility (Lift's synthetic snapshot nodes share one range; a
GADT re-check re-infers a body), so the list is EXPOSED AS A LIST, duplicates
and all — turning it into a `Dict Range Type` is a POLICY (deny-on-conflict)
that belongs to the consumer, not to this module. S5's key decision (range vs
range+occurrence) reads this list.
-}
type alias CheckedUnit =
    { file : File.File
    , schemes : List ( String, Scheme )
    , nodeTypes : List ( Range, Type )
    , refinedVars : List Int
    , inferredHoles : List ( String, Range, Type )
    , holeRequests : List HoleRequest
    , givenChoices : List ( Range, String )
    }


{-| M1 U2 — `CheckedUnit.inferredHoles`: one entry per CLOSED annotation hole,
in DECLARATION order (the range sort below), each `(qualified name, the `_`
node's own range, the closed record)`. This is the reporting surface M2's route
generator consumes (in-process here; U3 adds the `.types.json` sidecar). The
type is the closed record the SCHEME now carries — the same value the clause's
body was checked against, zonked against the unit's final substitution, so a
consumer cannot see a shape the checker did not use.

M3 U1 — `CheckedUnit.holeRequests` rides beside it: the holes the bounded
search REFUSED while the hatch was on and no candidate had been supplied for
them, in the order they were refused, each a `HoleModel.HoleRequest` (the
driver's key, the clause, the `_`'s range, the prompt). It is EMPTY whenever
the hatch is off — which is every existing caller — and empty for a hole a
supplied candidate filled.
-}
inferredHolesOf : String -> InferState -> List ( String, Range, Type )
inferredHolesOf selfStr finalState =
    List.map
        (\hole ->
            ( selfStr ++ "." ++ hole.name
            , hole.range
            , Rep.zonk finalState.uni.subst hole.closed
            )
        )
        (sortByRange finalState.closedTypeHoles)


{-| Declaration order for the report: a stable insertion sort on the hole's
range. `List.sortBy` is NOT in the selfhost subset (MEASURED in the holesynth
unit: `unknown name: List.sortBy`), and the input is tiny (one entry per hole),
so the hand-written stable sort is both legal and cheap.
-}
sortByRange : List ClosedTypeHole -> List ClosedTypeHole
sortByRange holes =
    List.foldl insertByRange [] holes


insertByRange : ClosedTypeHole -> List ClosedTypeHole -> List ClosedTypeHole
insertByRange hole sorted =
    case sorted of
        [] ->
            [ hole ]

        first :: rest ->
            if rangeBefore hole.range first.range then
                hole :: sorted

            else
                first :: insertByRange hole rest


rangeBefore : Range -> Range -> Bool
rangeBefore a b =
    if a.start.row /= b.start.row then
        a.start.row < b.start.row

    else
        a.start.column < b.start.column


{-| S5/M2 (monomorphisation) — the `refinedVars` field's value: the VARIABLES
MENTIONED BY THE UNIT'S `refinedTypeEqs` — the union, over every branch-local equation pushed while
checking this unit, of the equation TARGET id and the free variables of its
body. This is the refusal-predicate input the specialiser cannot derive from
`nodeTypes`: the zonked types SHOW a refined variable (as a `TVar`) but do not
MARK it as refinement-touched, and equation-store identities are gone by unit
end (each branch rolls its equations back). ADDITIVE for exactly the reason
`nodeTypes` is: it is a pure recording of state the checker already computed,
read once at unit end; no judgment, no unification, no error, and no existing
field changes. THE VAR-ID NAMESPACE IS PER-UNIT (every `inferUnit` call starts
a fresh supply), so a consumer MUST intersect these ids with the types of the
SAME unit only.
-}
refinedVarsOf : InferState -> List Int
refinedVarsOf finalState =
    finalState.refinedVars


{-| Infer + rewrite one module. `env` is the MERGED environment (all units'
signatures, ADT constructors, and aliases — `Env.collectFile`/`Env.merge`);
it must already contain this unit's own signatures/ctors/aliases.

The hatch is OFF here: this is the entry every pre-M3 caller uses, and with the
hatch off `fillOne` behaves exactly as it did before M3 (the search's refusal is
the unit's refusal, and no request is recorded).
-}
inferUnit : Env -> File.File -> Result TypeError CheckedUnit
inferUnit env file =
    inferUnitHatch HoleModel.noHatch env file


{-| M3 U1 — THE COLLECTING PASS: infer the unit with the hatch in `collect`
mode (a refused hole RECORDS its request and does not fail the clause) and hand
back only the requests. Every other judgment is the ordinary one, and the FILE
this pass produced is DISCARDED — a collect-mode unit still holds unfilled
holes, so nothing may lower it. It exists for `Type.Check.checkUserGroupHatch`,
which runs it over a unit that has ALREADY failed, purely to learn what the
model should be asked (plan §3 1d).
-}
inferUnitCollectHoles : HoleHatch -> Env -> File.File -> List HoleRequest
inferUnitCollectHoles hatch env file =
    case inferUnitHatch { hatch | collect = True } env file of
        Ok unit ->
            unit.holeRequests

        Err _ ->
            []


{-| The SAME inference with the M3 hatch's state in scope (`fillOne` reads it;
nothing else does). `Type.Check.checkUserGroupHatch` is the caller.
-}
inferUnitHatch : HoleHatch -> Env -> File.File -> Result TypeError CheckedUnit
inferUnitHatch hatch env file =
    let
        self =
            moduleNameOf file

        selfStr =
            joinName self

        fnDecls =
            List.filterMap
                (\nd ->
                    case Node.value nd of
                        FunctionDeclaration _ ->
                            Just nd

                        _ ->
                            Nothing
                )
                file.declarations

        groups =
            groupFnDecls fnDecls

        names =
            List.map Tuple.first groups

        definedNames =
            names ++ ctorNames file.declarations

        exported =
            LowerModule.exportedNames file.moduleDefinition definedNames

        aliasTable =
            LowerModule.aliasTableFor self exported file.declarations file.imports

        ( top, unsignatured, state0 ) =
            -- The constructor-arity table the unifier's kind guard reads (P10):
            -- built from the MERGED environment, so a constructor declared in
            -- any unit of this compilation is known at every use site. The
            -- BUILTIN arities are unioned in too: they carry the UNQUALIFIED
            -- spellings a `TCon` uses for a type no unit declares (`List` has
            -- no declaring type, so `Env.ctorArities` — keyed by qualified
            -- result name — omits it, and the guard's "unknown name" fallback
            -- then admitted a bare `List` at a value-type variable). Keys
            -- cannot collide: the env's are qualified, these are not.
            seedTop env selfStr names
                (Uni.withCtorArities
                    (Dict.union (Env.ctorArities env) Builtins.typeConstructorArities)
                    Uni.emptyState
                )

        ctx =
            { self = self
            , env = env
            , envFree = Env.freeVarsOfEnv env
            , top = top
            , locals = []
            , aliasTable = aliasTable
            , moduleAliases = LowerModule.moduleAliasTable file.imports
            , openTypeModules = LowerModule.openTypeModules file.imports
            , labelBuiltin = not (List.member "Label" (ctorNames file.declarations))
            , instances = instancesInScope env self file.imports
            , letTypes = Env.letSignatureTypes file
            }

        refs name =
            refsOf self names groups name

        sccs =
            sccOrder names refs

        -- RANK-2 (A2 U2-fix): the two halves of the annotation validator. The
        -- syntactic walk owns the positions the program spells out (it reports
        -- the binder's own node); the converted walk, after alias expansion,
        -- owns what a NAME can hide — an alias composing a polytype into a
        -- refused position (`type alias L = List F`) is refused here, and A2b
        -- U1's legal field position is what lets `{ g : F }` through.
        --
        -- A5 U1's higher-kinded door is the THIRD link of the same chain, in
        -- the place the plan fixes (after the position rule, before `given`):
        -- the parser now accepts a constructor VARIABLE applied to arguments
        -- (`f a`), and until A5 U2 kinds it every such application is refused
        -- BY NAME here.
        badAnnotation =
            case Env.firstBadBinder file.declarations of
                Just found ->
                    Just found

                Nothing ->
                    case Env.firstBadPolyPosition env file of
                        Just found ->
                            Just found

                        Nothing ->
                            Env.firstHigherKinded Builtins.typeConstructorArities file
    in
    case badAnnotation of
        Just ( binder, message ) ->
            -- RANK-2 (A2 U2) + A2B U1: the nested `type <names>+ .` binder
            -- PARSES (U1) and `Env.convert` turns it into a `TForall` — but
            -- only where the rule allows it: a function's ARGUMENT or RESULT
            -- position, a RECORD FIELD, or a `let` annotation's own scheme
            -- (A2b), and never as a shadowing name. Every other position is
            -- refused BY NAME here, at the unit's door, because `Env.convert`
            -- is pure (no error channel) and this is the first seat that has
            -- one; the walks (`Env.firstBadBinder`, `Env.firstBadPolyPosition`)
            -- cover every annotation site — signature, constructor argument and
            -- result, alias body, port, and (A2b) every `let`-embedded
            -- signature in a body — so a binder in a tuple or a constructor
            -- cannot slip through unconverted, however it is spelled.
            --
            -- A5 U1's link reports the same way: the application's own node and
            -- its own sentence (see `Env.firstHigherKinded`).
            Err (Error.atNode binder message "")

        Nothing ->
            case Env.firstGiven file.declarations of
                Just ( constraintNode, message ) ->
                    -- A3 U2: the `given` SURFACE parses (the instance prefix on
                    -- a declaration, the `(given C a)` parameter prefix) and the
                    -- AST records it. The legal seats are a function signature's
                    -- arrow domains, where `inferClause` resolves one against the
                    -- instance table (or DEFERS it, P6/U4, when its class
                    -- application mentions the signature's own `type f.` binder),
                    -- and the domains of a nested binder's body — a first-class
                    -- function type, whose dictionaries the instantiation site
                    -- supplies. Every other seat is refused BY NAME here, at the
                    -- unit's door, before any inference. The walk is
                    -- `Env.firstGiven`; it covers every annotation site —
                    -- signature, constructor argument and result, alias body,
                    -- port — so no spelling of a constraint can slip past
                    -- unconverted.
                    Err (Error.atNode constraintNode message "")

                Nothing ->
                    case Env.firstBadGivenPosition env file of
                        Just ( constraintNode, message ) ->
                            -- THE CONVERTED HALF (A3 U2): the same two rules on
                            -- the EXPANDED type, so a constraint an ALIAS
                            -- composes into a refused position is caught (the
                            -- rank-2 PH2 lesson). It also refuses a `given`
                            -- declaration whose signature is not a class
                            -- application — that row could enter no table.
                            Err (Error.atNode constraintNode message "")

                        Nothing ->
                            case Env.firstUnclosableHole file.declarations of
                            Just hole ->
                                -- M1 U2: a FUNCTION SIGNATURE's `_` is CLOSED at the clause
                                -- (the body's demands determine it), so the door no longer
                                -- refuses it. Every OTHER annotation position — a type
                                -- alias's body, a constructor's argument or result, a port's
                                -- type — has no clause to close at: a hole there would leak
                                -- a free variable into an alias body or a constructor scheme
                                -- (and, unlike the signature's quantifier, nothing would ever
                                -- rewrite it away), so it is still refused BY NAME here, at
                                -- the same seat and for the same reason as the binder rule
                                -- above. Refusing the UNIT rather than the clause is what
                                -- keeps a half-allowed hole out of the lowering.
                                Err (Error.atNode hole "an annotation hole `_` is not closed yet (M1 U2)" "")

                            Nothing ->
                                -- A4 PATTERN SEATS (the review's S1): a
                                -- constructor whose per-ctor RESULT is not the
                                -- ADT it belongs to (a bare record, an alias of
                                -- a record, a foreign ADT) has no tag for the
                                -- lowering to test, so `case … of Mk v` would
                                -- compile and die `non-exhaustive case` at
                                -- runtime (MEASURED). Refused BY NAME here,
                                -- after every annotation-position rule so a
                                -- `_`/binder/`given` in the same result keeps
                                -- its own sentence. The walk is
                                -- `Env.firstForeignCtorResult`.
                                case Env.firstForeignCtorResult file.declarations of
                                    Just ( resultNode, message ) ->
                                        Err (Error.atNode resultNode message "")

                                    Nothing ->
                                        -- Check the unit's top-level groups in DEPENDENCY order (SCCs), generalizing
                                        -- each non-recursive SCC before its dependents are checked — the authentic
                                        -- HM/Elm treatment (a helper used at many types, like `show`, must be
                                        -- polymorphic at its use sites; only mutually-recursive SCCs stay mono).
                                        checkSccs ctx unsignatured groups sccs { uni = state0, appends = [], refinedTargets = [], refinedTails = [], refinedTypeEqs = [], refinedRowEqs = [], existentials = [], nonExhaustive = Nothing, nodeTypes = [], refinedVars = [], ambientEqs = [], quoteStore = Nothing, pendingHoles = [], pendingTypeHoles = [], closedTypeHoles = [], hatch = hatch, holeRequests = [], givenChoices = [], givenTable = Dict.empty, givenSites = [] }
                                            |> Result.map
                                            (\( rewritten, finalTop, finalState ) ->
                                                { file = rebuildFile rewritten file
                                                , schemes =
                                                    -- A3 U2: the constraint marker is
                                                    -- ERASED before a scheme leaves
                                                    -- the checker — a dependent unit
                                                    -- and the monomorphiser see the
                                                    -- ordinary dictionary type.
                                                    List.map (\( n, s ) -> ( selfStr ++ "." ++ n, { s | body = Env.stripGiven s.body } )) (Dict.toList finalTop)
                                                , nodeTypes =
                                                    List.map (\( r, t ) -> ( r, Rep.zonk finalState.uni.subst t )) finalState.nodeTypes
                                                , refinedVars = refinedVarsOf finalState
                                                , inferredHoles = inferredHolesOf selfStr finalState
                                                , holeRequests = finalState.holeRequests
                                                , givenChoices = List.reverse finalState.givenChoices
                                                }
                                            )



-- ======================= INFERENCE MONAD =======================


{-| Inference state: the unification state (substitution + fresh counter) plus
the pending `++` sites accumulated while typing the current clause body.
`existentials` are the constructor-introduced EXISTENTIAL variable ids
instantiated rigid by the most recent pattern(s) — the branch-scope visitor
(see `inferCaseClause`) reads them per branch.

`ambientEqs` is the AMBIENT STORE (H2, calculus §9.3): the equation list as it
was BEFORE the nearest enclosing GADT branch — `[]` at a module's top level,
where no branch is open. `inferCaseClause` sets it to its pre-branch snapshot for
the branch body's duration, so a typed quote's body can be checked at the store
the branch did not refine (the `CodeResult` tier_R rule).

`quoteStore` is the branch store SAVED while a typed quote's body is being
checked: the body runs with `uni.eqs` swapped to `ambientEqs`, and a SPLICE
inside it is ordinary site code, so it is typed at the store the quote site sees
— this field is that store, `Nothing` outside a typed quote's body.

It also carries the quote's CONTEXT VARIABLE (L1d U2): the `Code ctx τ` index of
the quote whose body is being checked. A SPLICE consults it — a `Code` splice is
checked against it (Q-SPLICE) and a LABEL splice is licensed by it (Q-REF) — and
a LABEL BINDER splits it (Q-BIND). The context is a RECORD type, so two
references' contexts MERGE through the row unifier for free.
-}
type alias InferState =
    { uni : Uni.State
    , appends : List AppendSite
    , refinedTargets : List Int
    , refinedTails : List ( Int, Int )
    , refinedTypeEqs : List ( VarId, Type )
    , refinedRowEqs : List ( VarId, Type )
    , existentials : List Int
    , nonExhaustive : Maybe ( Range, String )
    , nodeTypes : List ( Range, Type )
    , refinedVars : List Int
    , ambientEqs : List Uni.Equation
    , quoteStore : Maybe ( VarId, List Uni.Equation )
    , pendingHoles : List PendingHole
    , pendingTypeHoles : List PendingTypeHole
    , closedTypeHoles : List ClosedTypeHole
    , hatch : HoleHatch
    , holeRequests : List HoleRequest
    , givenChoices : List ( Range, String )
    , givenTable : Dict String (List (Maybe GivenRef))
    , givenSites : List ( Range, List (Maybe GivenRef) )
    }


{-| ONE ANNOTATION HOLE OF THE CLAUSE BEING CHECKED (M1 U2). `annVar` is the
SIGNATURE SCHEME's id (what the scheme rewrite at SCC end replaces, and what
`annotationNotTooGeneral` pins to the closed type); `freshVar` is THIS clause's
instantiation of it — the variable the body's demands actually constrain, and
therefore the one the close must read (plan §12-i: zonk the annotation id
instead and every hole reads "undetermined").
-}
type alias PendingTypeHole =
    { range : Range
    , annVar : VarId
    , freshVar : VarId
    }


{-| ONE CLOSED ANNOTATION HOLE (M1 U2), accumulated for the scheme rewrite and
the report. `name` is the BARE top-level name (`Ctx.top`/`finalTop` are keyed
bare); `closed` is the closed record, a GROUND shape w.r.t. the annotation's
own quantifiers (any variable it still carries is quantified by the rewrite, so
nothing escapes the scheme).
-}
type alias ClosedTypeHole =
    { name : String
    , annVar : VarId
    , range : Range
    , closed : Type
    }


{-| A hole recorded while the current clause's body was inferred (holesynth
U2): its own range (the diagnostic points at the `_`, not the clause) and the
fresh type variable whose binding by the clause's context IS the hole's type.
The clause-end sweep `synthesizeHoles` searches each of them; the list is
PER-CLAUSE and cleared by that sweep (plan §7-viii).
-}
type alias PendingHole =
    { range : Range
    , var : VarId
    }


{-| A pending `++` application: the `appendable` variable to zonk, the source
range of the `++` node, and its (un-rewritten) operand nodes.
-}
type alias AppendSite =
    { var : VarId
    , range : Range
    , left : Node Expression
    , right : Node Expression
    }


{-| ONE RESOLVED DICTIONARY the elaboration passes (A3 U3): the instance's
defining module and its top-level name. It is exactly the pair
`Env.Instance` already carries, kept apart so the rewrite can build a
`FunctionOrValue [ modName ] name` node without re-splitting a dotted string.
-}
type alias GivenRef =
    { modName : String
    , name : String
    }


{-| A monadic action threading `InferState` and failing with a `TypeError`.
-}
type alias M a =
    InferState -> Result TypeError ( a, InferState )


emptyInferState : InferState
emptyInferState =
    { uni = Uni.emptyState, appends = [], refinedTargets = [], refinedTails = [], refinedTypeEqs = [], refinedRowEqs = [], existentials = [], nonExhaustive = Nothing, nodeTypes = [], refinedVars = [], ambientEqs = [], quoteStore = Nothing, pendingHoles = [], pendingTypeHoles = [], closedTypeHoles = [], hatch = HoleModel.noHatch, holeRequests = [], givenChoices = [], givenTable = Dict.empty, givenSites = [] }


{-| Record one node's/binder's type (monomorphisation S2/M0b — see
`CheckedUnit.nodeTypes`). The type is stored RAW (pre-zonk): a later unification
may still bind its variables, and the ONE zonk at unit end resolves them all —
so this is a pure accumulation with no effect on any judgment.
-}
recordNode : Range -> Type -> M ()
recordNode r t state =
    Ok ( (), { state | nodeTypes = ( r, t ) :: state.nodeTypes } )


ok : a -> M a
ok a state =
    Ok ( a, state )


fail : TypeError -> M a
fail err _ =
    Err err


-- Flipped bind, so `m |> andThen (\a -> ...)` reads as `andThen (\a -> ...) m`.
andThen : (a -> M b) -> M a -> M b
andThen f m state =
    case m state of
        Err err ->
            Err err

        Ok ( a, state2 ) ->
            f a state2


{-| Alternation: on failure run the handler with the ORIGINAL state (the
failed action's partial effects are discarded — the retry starts from the
pre-action state). Used by the GADT result-discharge retry, which must not
inherit the failed attempt's bindings.
-}
orElse : (TypeError -> M a) -> M a -> M a
orElse handler m state =
    case m state of
        Err err ->
            handler err state

        Ok res ->
            Ok res


map : (a -> b) -> M a -> M b
map f m =
    andThen (\a -> ok (f a)) m


mapM : (a -> M b) -> List a -> M (List b)
mapM f xs =
    case xs of
        [] ->
            ok []

        x :: rest ->
            let* b = f x in
            mapM f rest |> map (\bs -> b :: bs)


foldM : (a -> b -> M b) -> b -> List a -> M b
foldM f acc xs =
    case xs of
        [] ->
            ok acc

        x :: rest ->
            let* acc2 = f x acc in
            foldM f acc2 rest


fresh : Kind -> Flex -> M VarId
fresh kind flex state =
    let
        ( v, uni2 ) =
            Uni.freshVar kind flex state.uni
    in
    Ok ( v, { state | uni = uni2 } )


instantiate : Env -> Range -> Scheme -> M Type
instantiate env range scheme state =
    let
        ( t, uni2 ) =
            Env.instantiate scheme state.uni
    in
    case Env.expandAliases env t uni2 of
        Err msg ->
            Err (Error.atRange range msg "")

        Ok ( expanded, uni3 ) ->
            Ok ( expanded, { state | uni = uni3 } )


{-| Instantiate a constructor scheme for a PATTERN with its true existentials
rigid (see `Env.instantiateExistential` and `resolveCtorType`).
-}
instantiateExistential : Env -> Range -> Scheme -> List VarId -> M Type
instantiateExistential env range scheme determined state =
    let
        ( t, uni2 ) =
            Env.instantiateExistential determined scheme state.uni
    in
    case Env.expandAliases env t uni2 of
        Err msg ->
            Err (Error.atRange range msg "")

        Ok ( expanded, uni3 ) ->
            Ok ( expanded, { state | uni = uni3 } )


{-| Instantiate a signature scheme for checking the signatured function's own
body under OPTION-B: the `type <name>+ .`-bound quantifiers are skolemized
(rigid, locally abstract), the rest flexible. Reference sites keep using
`instantiate` (flexible) above; the "not more general" check in `inferClause`
restores soundness for the flexible ones.
-}
instantiatePartial : Env -> Range -> Scheme -> M Type
instantiatePartial env range scheme state =
    let
        ( t, uni2 ) =
            Env.instantiatePartial scheme state.uni
    in
    case Env.expandAliases env t uni2 of
        Err msg ->
            Err (Error.atRange range msg "")

        Ok ( expanded, uni3 ) ->
            Ok ( expanded, { state | uni = uni3 } )


{-| M1 U2 — `instantiatePartial` WITH THE RENAME MAP: the same clause freshening,
plus the annotation-side id -> fresh id map. The annotation-hole close needs
both halves of that pair (the fresh variable is what the body constrained; the
annotation id is what the signature scheme quantifies and what the SCC-end
rewrite replaces).
-}
instantiatePartialWith : Env -> Range -> Scheme -> M ( Type, Dict Int VarId )
instantiatePartialWith env range scheme state =
    let
        ( t, renames, uni2 ) =
            Env.instantiatePartialRenaming scheme state.uni
    in
    case Env.expandAliases env t uni2 of
        Err msg ->
            Err (Error.atRange range msg "")

        Ok ( expanded, uni3 ) ->
            Ok ( ( expanded, renames ), { state | uni = uni3 } )


{-| M1 U2 — pair each annotation hole with THIS clause's fresh instantiation of
it. A hole the scheme does not quantify is dropped: that cannot happen for a
function signature (every hole is a free variable of its annotation, hence a
quantifier), and every other annotation position is refused at the unit's door
before a clause is ever checked.
-}
typeHolesOf : Dict Int VarId -> List ( Range, VarId ) -> List PendingTypeHole
typeHolesOf renames pairs =
    List.filterMap
        (\( range, annVar ) ->
            case Dict.get annVar.id renames of
                Just freshVar ->
                    Just { range = range, annVar = annVar, freshVar = freshVar }

                Nothing ->
                    Nothing
        )
        pairs


{-| Record the clause's annotation holes. Set (not consed): the list is
PER-CLAUSE, exactly like `pendingHoles`, and the close clears it.
-}
setPendingTypeHoles : List PendingTypeHole -> M ()
setPendingTypeHoles holes state =
    Ok ( (), { state | pendingTypeHoles = holes } )

zonkM : Type -> M Type
zonkM t state =
    Ok ( Rep.zonk state.uni.subst t, state )


unifyM : Range -> Type -> Type -> M ()
unifyM range t1 t2 state =
    case Uni.unify state.uni t1 t2 of
        Err err ->
            Err (Error.atRange range (Uni.describe err) "")

        Ok uni2 ->
            Ok ( (), { state | uni = uni2 } )


{-| Unify at a BODY-INFERENCE use site (function application, if-join, list
element, operator argument): like `unifyM`, but on a RIGID-vs-concrete failure
consults the branch's equation store — a matching TYPE equation (the branch's
witness refinement, e.g. `a ~ Int` from matching `WInt`) licenses the use of
an already-bound `x : a` at the recovered type (one-way zonk through the
equation, never a binding; the equation still dies at branch end). This is
the variable-USE discharge, generalising the record-selection site; nothing
is bound, so a use can never leak the refinement out of the branch. A
RECORD-bodied equation on a TYPE variable (a branch's capture of a generic
`env`, `env ~ { l : t | rho }`) discharges here too — its body's free
variables are frozen rigid first (`freezeBody`), so only the wanted side's
own fresh variables bind.
-}
unifyUseM : Range -> Type -> Type -> M ()
unifyUseM range t1 t2 state =
    let
        -- Zonk BOTH sides first: the rigid variable the error names may only
        -- appear after resolving the substitution (an argument's type is a
        -- FRESH id bound to the signature's rigid var), so the discharge
        -- replacement below must operate on the resolved forms or it misses
        -- the target and re-unifies into the same rigid conflict.
        zt1 =
            Rep.zonk state.uni.subst t1

        zt2 =
            Rep.zonk state.uni.subst t2
    in
    case Uni.unify state.uni zt1 zt2 of
        Ok uni2 ->
            Ok ( (), { state | uni = uni2 } )

        Err (Uni.RigidVar a t) ->
            case Uni.dischargeType state.uni a of
                Just ( target, body ) ->
                    useDischarge range a t target body zt1 zt2 state

                Nothing ->
                    -- A RECORD-bodied equation on a TYPE variable is the
                    -- branch's capture of a generic `env` (`env ~ { l : t |
                    -- rho }`): the record's type is in the STORE, so the use is
                    -- licensed by the same one-way re-check — with the body's
                    -- free variables FROZEN first, so the re-unify can bind only
                    -- the wanted side's own fresh variables.
                    case Uni.dischargeRecord state.uni a of
                        Just ( target, body ) ->
                            useDischarge range a t target body zt1 zt2 (freezeBody body state)

                        Nothing ->
                            Err (Error.atRange range (Uni.describe (Uni.RigidVar a t)) "")

        Err err ->
            Err (Error.atRange range (Uni.describe err) "")


{-| The recovery for a LICENSED use: re-check the two zonked sides with the
rigid variable `a` one-way replaced by the equation's body. Nothing is bound for
`a` and no equation is pushed — the substitution only grows by the WANTED side's
own fresh variables (e.g. `getField`'s field type and row tail), which is what
keeps a use from leaking the refinement out of its branch. Moved here verbatim
from `unifyUseM`'s recovery arm, so its behaviour for TYPE equations is
unchanged; the recursion on a DIFFERENT rigid variable inherits `state` (the
frozen one, for the record caller).
-}
useDischarge : Range -> VarId -> Type -> VarId -> Type -> Type -> Type -> M ()
useDischarge range a t target body zt1 zt2 state =
    if Rep.occurs target body then
        Err (Error.atRange range (Uni.describe (Uni.RigidVar a t)) "")

    else
        case Uni.unify state.uni (replaceVar target.id body zt1) (replaceVar target.id body zt2) of
            Ok uni2 ->
                Ok ( (), { state | uni = uni2 } )

            Err err2 ->
                case err2 of
                    Uni.RigidVar b2 _ ->
                        if b2.id /= a.id then
                            unifyUseM range (replaceVar target.id body zt1) (replaceVar target.id body zt2) state

                        else
                            Err (Error.atRange range (Uni.describe err2) "")

                    _ ->
                        Err (Error.atRange range (Uni.describe err2) "")


{-| FREEZE an equation body for a use-discharge: every variable free in it —
the head label's variable, the field types and the ROW TAIL — is marked RIGID,
so the re-unify cannot bind any of them. This is LOAD-BEARING, not hygiene: the
branch's captured record `{ l : Int | rho' }` carries a flex tail (`rho'` is a
determined quantifier the capture left free), and a GLOBAL re-unify would let
`rewriteLiteral`'s extension arm absorb a wanted field the equation does not
name — the checker would then accept `getField (Label "x") r` and the
well-typed call would TRAP at run time in `Prelude.getField`
(`qbe-rt: division by zero`). With the freeze the failure is a rigid refusal
instead (and no `$<id>` label can leak into the message).

The marks are PERMANENT for the branch's remainder: the ids are pattern-fresh
(the constructor's `rho`/`t`), they occur only in the equation and in types the
result rule polices, and un-marking them would re-open the hole.
-}
freezeBody : Type -> InferState -> InferState
freezeBody body state =
    { state | uni = List.foldl (\v st -> Uni.markRigid v st) state.uni (Env.freeVars body) }


{-| Unify, but on the RIGID-ROW failure consult the branch's equation store:
if some equation explains the base row (zonked through ONCE) as exposing the
wanted label, the selection is licensed by the branch's local refinement —
return the discharged element type instead of failing. This is the row
discharge rule; nothing is bound.

The label is a `Label`, not a `String` (L1d U2): a label REFERENCE's field is
the label term's own index, which may be a label VARIABLE (`.[ .\( lbl ) -> .~lbl. ].`),
so the membership test cannot assume a literal spelling.
-}
unifyMOrDischarge : Range -> Type -> Label -> Type -> M ()
unifyMOrDischarge range base field wanted state =
    case Uni.unify state.uni base wanted of
        Ok uni2 ->
            Ok ( (), { state | uni = uni2 } )

        Err (Uni.RigidVar a t) ->
            case Uni.dischargeRow state.uni a field of
                Just ( t2, _ ) ->
                    -- The equation exposes the field; tie the site's fresh
                    -- element var to the discharged type instead.
                    case Uni.unify state.uni (TVar (elemVarOfWanted wanted)) t2 of
                        Ok uni2 ->
                            Ok ( (), { state | uni = uni2 } )

                        Err err ->
                            Err (Error.atRange range (Uni.describe err) "")

                Nothing ->
                    Err (Error.atRange range (Uni.describe (Uni.RigidVar a t)) "")

        Err err ->
            Err (Error.atRange range (Uni.describe err) "")


elemVarOfWanted : Type -> VarId
elemVarOfWanted wanted =
    case wanted of
        TRecord rec ->
            case rec.fields of
                [ ( _, TVar v ) ] ->
                    v

                _ ->
                    Rep.var (-1) KType FNone

        _ ->
            Rep.var (-1) KType FNone


recordAppend : AppendSite -> M ()
recordAppend site state =
    Ok ( (), { state | appends = site :: state.appends } )


resetAppends : M ()
resetAppends state =
    Ok ( (), { state | appends = [] } )



-- ======================= CONTEXT & RESOLUTION =======================


{-| The checking context: the current module name, the merged environment, the
unit's own top-level bindings (bare name -> scheme, seeded up front), the local
scope (innermost first), the shared alias table, and — A3 U2 — the unit's
SCOPED INSTANCE TABLE (`instances`), already filtered and ordered by the
Resolve.elm table order: the unit's own `given` declarations first, then each
import's bare-exposed instances in source order, then the implicit Prelude.
-}
type alias Ctx =
    { self : List String
    , env : Env
    , envFree : List VarId
    , top : Dict String Scheme
    , locals : List ( String, Scheme )
    , aliasTable : List ( String, String )
    , moduleAliases : List ( String, String )
    , openTypeModules : List (List String)
    , labelBuiltin : Bool
    , instances : List Env.Instance
    , letTypes : List ( Range, Type )
    }


lookupLocal : String -> List ( String, Scheme ) -> Maybe Scheme
lookupLocal name locals =
    case locals of
        [] ->
            Nothing

        ( n, s ) :: rest ->
            if n == name then
                Just s

            else
                lookupLocal name rest


{-| THE SCOPED INSTANCE TABLE (A3 U2), built once per unit in `inferModule` from
the merged `Env` and the unit's OWN imports: the candidate set is the unit's own
`given` declarations, then the instances its imports expose BARE (an explicit
`exposing (name)` item), then the implicit Prelude — `Lower.Resolve`'s
deterministic table order (`preludeModuleName` is the one source of truth for
the last group). Resolution is one pass over this list, so the answer cannot
depend on incidental typechecking order.

`exposing (..)` is NOT a bare expose here: a wildcard does not name the instance,
so it escapes the candidate set and the use site refuses with "no instance"
(plan §10-ii — the SOUND direction, a missing instance rather than a wrong one,
and the M3/B7 wildcard-import limitation this unit does not fix).
-}
instancesInScope : Env -> List String -> List (Node Import.Import) -> List Env.Instance
instancesInScope env self imports =
    let
        all =
            List.concat (Dict.values env.instances)

        selfStr =
            ByteString.join "." self

        preludeStr =
            ByteString.join "." LowerModule.preludeModuleName

        own =
            List.filter (\row -> row.modName == selfStr) all

        preludeRows =
            List.filter (\row -> row.modName == preludeStr) all

        imported =
            List.concatMap (importedInstances all) imports
    in
    dedupeInstances (own ++ imported ++ preludeRows)


importedInstances : List Env.Instance -> Node Import.Import -> List Env.Instance
importedInstances all node =
    let
        imp =
            Node.value node

        modName =
            ByteString.join "." (Node.value imp.moduleName)

        rows =
            List.filter (\row -> row.modName == modName) all
    in
    case imp.exposingList of
        Just (Node _ (Exposing.Explicit items)) ->
            List.filter (\row -> List.any (exposesValue row.name) items) rows

        _ ->
            []


exposesValue : String -> Node Exposing.TopLevelExpose -> Bool
exposesValue name item =
    case Node.value item of
        Exposing.FunctionExpose n ->
            n == name

        _ ->
            False


dedupeInstances : List Env.Instance -> List Env.Instance
dedupeInstances rows =
    List.foldl
        (\row acc ->
            if List.any (\r -> r.modName == row.modName && r.name == row.name) acc then
                acc

            else
                acc ++ [ row ]
        )
        []
        rows


{-| Resolve a (possibly qualified) value/constructor reference to its scheme,
mirroring `Lower.Expr`'s resolution order. `Nothing` = unknown name.
-}
resolveScheme : Ctx -> List String -> String -> Maybe Scheme
resolveScheme ctx modName name =
    if List.isEmpty modName then
        case lookupLocal name ctx.locals of
            Just s ->
                Just s

            Nothing ->
                case Dict.get name ctx.top of
                    Just s ->
                        Just s

                    Nothing ->
                        case resolveTokenScheme ctx name of
                            Just s ->
                                Just s

                            Nothing ->
                                resolveOpenCtor name ctx

    else if modName == ctx.self then
        -- Self-qualified reference: resolves to the unit's own TOP-LEVEL
        -- binding (like a bare name, but a local `SelfQual.x` is not allowed
        -- to reach a let-bound x).  Check the top group first — an
        -- unsignatured self function lives there, not in the env.
        case Dict.get name ctx.top of
            Just s ->
                Just s

            Nothing ->
                resolveGlobalScheme (joinName (ctx.self ++ [ name ])) ctx

    else
        resolveTokenScheme ctx (LowerExpr.resolveModuleAlias ctx.moduleAliases (joinName (modName ++ [ name ])))


resolveTokenScheme : Ctx -> String -> Maybe Scheme
resolveTokenScheme ctx token =
    case resolveImport token ctx.aliasTable of
        Just key ->
            resolveGlobalScheme key ctx

        Nothing ->
            case resolveGlobalScheme token ctx of
                Just s ->
                    Just s

                Nothing ->
                    resolveGlobalScheme (joinName (ctx.self ++ [ token ])) ctx


resolveGlobalScheme : String -> Ctx -> Maybe Scheme
resolveGlobalScheme key ctx =
    case Builtins.lookupValue key of
        Just s ->
            Just s

        Nothing ->
            Env.lookupValue key ctx.env


{-| `T(..)` imports put the type's constructors in scope as bare names; try
`M.name` against the env for each such module (see Lower.Resolve.openTypeModules).
-}
resolveOpenCtor : String -> Ctx -> Maybe Scheme
resolveOpenCtor name ctx =
    case ctx.openTypeModules of
        [] ->
            Nothing

        m :: rest ->
            case resolveGlobalScheme (joinName (m ++ [ name ])) ctx of
                Just s ->
                    Just s

                Nothing ->
                    resolveOpenCtor name { ctx | openTypeModules = rest }


resolveImport : String -> List ( String, String ) -> Maybe String
resolveImport name rows =
    case rows of
        [] ->
            Nothing

        ( alias, target ) :: rest ->
            if alias == name then
                Just target

            else
                resolveImport name rest


{-| Resolve + instantiate a value/constructor reference to a mono type.
-}
resolveValue : Ctx -> Range -> List String -> String -> M Type
resolveValue ctx range modName name =
    if List.isEmpty modName && (name == "True" || name == "False") then
        ok Rep.tBool

    else if modName == [ "Record" ] && name == "remove" then
        -- `Record.remove` only typechecks through the magic 2-argument literal
        -- surface in `inferExpr`; used as a value or partially applied it is
        -- not in `Builtins.valueTable`, so give a clear diagnostic instead of
        -- the misleading "unknown name: Record.remove".
        fail (Error.atRange range "Record.remove must be fully applied with a literal field name" "")

    else
        case resolveScheme ctx modName name of
            Just scheme ->
                instantiate ctx.env range scheme

            Nothing ->
                fail (Error.atRange range ("unknown name: " ++ joinName (modName ++ [ name ])) "")


{-| The scheme of an INFIX APPLICATION (`a |= b`).

Builtins first: the special-variable schemes (`+` is `number -> number ->
number`, not a real function).  Then the ALIAS TABLE, which is what an `infix`
declaration contributes (`|=` -> `ThisModule.keeper`, see
`Lower.Resolve.infixAliases`): the operator's type is then exactly its
implementation function's, taken from scope, so a package's operator is typed
like the function it names and nothing here has to know what `Parser` is.
-}
resolveOperator : Ctx -> Range -> String -> M Type
resolveOperator ctx range op =
    case Builtins.operatorScheme op of
        Just scheme ->
            instantiate ctx.env range scheme

        Nothing ->
            case resolveScheme ctx [] op of
                Just scheme ->
                    instantiate ctx.env range scheme

                Nothing ->
                    -- No row in this unit's table: a CONSUMER of the package.
                    -- `import Parser exposing ((|=), (|.))` is an InfixExpose,
                    -- which contributes no alias row (the row would have to name
                    -- the DEFINING module's implementation), so an operator
                    -- imported from another unit is resolved through the
                    -- program-wide table instead.  The lowerer's
                    -- `FromAst.operatorApplication` falls back exactly here.
                    case infixImplFor ctx op of
                        Just scheme ->
                            instantiate ctx.env range scheme

                        Nothing ->
                            fail (Error.atRange range ("unsupported operator: " ++ op) "")


{-| The scheme of an operator used as a VALUE (`(|=)`, `(::)`, ...).

This is NOT the alias-table question: Elm binds a first-class operator to the
implementation that is in scope as a NAME, and an `import A exposing ((|=))` is
exactly that.  A module that re-exports an operator writes

    keeper = (|=)

and its own `infix ... (|=) = keeper` would make that binding CIRCULAR, so the
declaring module that is not this one is preferred — elm/parser's Parser.elm
re-exports Parser.Advanced.keeper this way, and both are the same function.

The table is `Env.infixes` (every collected unit's declarations); a module with
no `infix` declaration and no import of the operator still fails here, which is
the honest answer — an operator is not in scope unless something declares it.
-}
resolveOperatorValue : Ctx -> Range -> String -> M Type
resolveOperatorValue ctx range op =
    case Builtins.operatorScheme op of
        Just scheme ->
            instantiate ctx.env range scheme

        Nothing ->
            case infixImplFor ctx op of
                Just impl ->
                    instantiate ctx.env range impl

                Nothing ->
                    fail (Error.atRange range ("unsupported operator used as a value: " ++ op) "")


infixImplFor : Ctx -> String -> Maybe Scheme
infixImplFor ctx op =
    let
        impls =
            Env.infixImpls op ctx.env

        selfStr =
            joinName ctx.self

        foreign =
            List.filter (\impl -> not (ByteString.startsWith (selfStr ++ ".") impl)) impls

        ordered =
            case foreign of
                [] ->
                    impls

                _ ->
                    foreign

        lookup impl =
            case Env.lookupValue impl ctx.env of
                Just scheme ->
                    Just scheme

                Nothing ->
                    Dict.get impl ctx.top
    in
    case ordered of
        impl :: _ ->
            lookup impl

        [] ->
            Nothing


{-| Free variables of the enclosing environment (globals + top-level group +
locals) — the rigid set for let-generalization.

THE BODIES ARE ZONKED FIRST (finding F0, the alias-aware half): a lambda-bound
parameter's scheme is `monoScheme (TVar v)` (`inferPattern`), and `v` is bound
in the unifier to the parameter's actual type, so an UN-zonked read names `v`
while the let-binding's own body names `v`'s IMAGE. The two lists then share no
id, the avoid-set misses the image, and `generalizeLet` quantifies it — which is
how `use x = let y = x in (y + 0, y == "s")` type-checked and printed
`[cons "7" . false]` at native speed. `ctx.envFree` stays un-zonked: it is the
merged environment's free variables, computed ONCE per unit (they are fixed
during a unit's checking) and recomputing them per let-binding over the ~4KLOC
core-libs corpus was the S5 deferred hot spot. That omission is SOUND, not merely
cheap: every variable `envFree` can name is either quantified already — imported
env schemes are closed (`Env.freeVarsOfScheme` drops their quantifiers,
Env.elm:1622-1624) and builtins carry no open `monoScheme` — or is `FAppendable`,
and `generalizeLet` never quantifies an appendable variable (Infer.elm:1738).
-}
scopeFreeVars : Rep.Subst -> Ctx -> List VarId
scopeFreeVars subst ctx =
    dedupeIds
        (ctx.envFree
            ++ List.concatMap (\( _, s ) -> schemeFreeVars subst s) ctx.locals
            ++ List.concatMap (schemeFreeVars subst) (Dict.values ctx.top)
        )


{-| One scheme's free variables after ONE zonk of its body — see `scopeFreeVars`.
-}
schemeFreeVars : Rep.Subst -> Scheme -> List VarId
schemeFreeVars subst scheme =
    Env.freeVarsOfScheme { scheme | body = Rep.zonk subst scheme.body }


-- ======================= EXPRESSIONS =======================


{-| Infer one expression node's type (S2/M0b): the S1-era body now lives in
`inferExprGo`, and this wrapper is the ONE hook that records the node's type
after the body computes it. Every recursive `inferExpr` call site in this
module (including the ones inside `inferExprGo`'s own arms) therefore records
its node too — one hook, all 30+ sites, no arm touched. ADDITIVE: the returned
type and the threaded unification state are exactly `inferExprGo`'s.
-}
inferExpr : Ctx -> Node Expression -> M Type
inferExpr ctx node =
    let* t = inferExprGo ctx node in
    recordNode (Node.range node) t
        |> map (\_ -> t)


inferExprGo : Ctx -> Node Expression -> M Type
inferExprGo ctx (Node range expr) =
    case expr of
        UnitExpr ->
            ok Rep.tUnit

        Integer _ ->
            fresh KType FNumber |> map TVar

        Hex _ ->
            fresh KType FNumber |> map TVar

        Floatable _ ->
            ok Rep.tFloat

        Literal _ ->
            ok Rep.tString

        CharLiteral _ ->
            ok Rep.tChar

        FunctionOrValue modName name ->
            resolveValue ctx range modName name

        PrefixOperator op ->
            resolveOperatorValue ctx range op

        Operator op ->
            resolveOperatorValue ctx range op

        Negation inner ->
            let* n = fresh KType FNumber in
            let* it = inferExpr ctx inner in
            unifyUseM range it (TVar n)
                |> map (\_ -> TVar n)

        ParenthesizedExpression inner ->
            inferExpr ctx inner

        Application nodes ->
            case nodes of
                [] ->
                    fail (Error.atRange range "empty application" "")

                head :: args ->
                    if isRecordRemove head args then
                        inferRecordRemove ctx range args

                    else
                        case labelLiteralName ctx head args of
                            Just name ->
                                ok (TCon "Label" [ TLabel name ])

                            Nothing ->
                                let* ft = inferExpr ctx head in
                                if isRenderRef ctx head then
                                    -- The BUILTIN `render` is the ONE
                                    -- application whose REFUSAL names the rule
                                    -- (`openCodeError` needs the argument
                                    -- TYPES, which only the plain path has).
                                    -- Its domain is `Code {} a` — never a
                                    -- polytype — so routing the BUILTIN here
                                    -- cannot skip a rank-2 check.
                                    -- `isRenderRef` answers by RESOLUTION, not
                                    -- by the surface name: a parameter or
                                    -- top-level binding that happens to be
                                    -- named `render` is an ordinary variable and
                                    -- takes `applyTypes`, the only path with the
                                    -- `TForall` head arm (a rank-2 parameter
                                    -- named `render` used to be refused
                                    -- `cannot apply (type a. … -> String) to an
                                    -- argument` — it landed here instead).
                                    let* argTypes = inferExprs ctx args in
                                    applyTypesPlain range ft argTypes
                                        |> orElse (\err state2 -> Err (openCodeError ctx state2 head ft argTypes err))

                                else
                                    spliceCallSite ctx range head args
                                        |> andThen (\args2 -> applyTypes ctx range ft args2)

        OperatorApplication op _ left right ->
            if op == "++" then
                inferAppend ctx range left right

            else
                let* opType = resolveOperator ctx range op in
                applyTypes ctx range opType [ left, right ]

        IfBlock c t e ->
            let* ct = inferExpr ctx c in
            unifyM range ct Rep.tBool
                |> andThen (\_ ->
                    inferExpr ctx t
                        |> andThen (\tt ->
                            inferExpr ctx e
                                |> andThen (\te ->
                                    unifyUseM range tt te |> map (\_ -> tt)
                                )
                        )
                )

        LambdaExpression lam ->
            inferPatterns False ctx lam.args
                |> andThen (\( argTypes, binds ) ->
                    inferExpr { ctx | locals = binds ++ ctx.locals } lam.expression
                        |> map (\bt -> List.foldr TFun bt argTypes)
                )

        LetExpression block ->
            let* ctx2 = inferLet ctx block.declarations in
            inferExpr ctx2 block.expression

        CaseExpression block ->
            let* st = inferExpr ctx block.expression in
            let* stZ0 = zonkM st in
            let* resultVar = fresh KType FNone in
            let* pts = mapM (inferCaseClause ctx stZ0 st (TVar resultVar)) block.cases in
            requireExhaustive ctx range st pts (List.map Tuple.first block.cases)
                |> map (\_ -> TVar resultVar)

        RecordExpr setters ->
            -- A RECORD'S FIELD LABELS ARE ITS ACCESSORS, so a repeated label
            -- would leave one field unreachable (`r.user` reads the FIRST). The
            -- parser accepts the repetition, so the refusal is HERE, where the
            -- label list is built, and it names the label the programmer wrote
            -- (ledger #550; the staging path's duplicate route label reaches the
            -- same door through the generated module's own literal).
            foldM
                (\setter fields ->
                    let
                        label =
                            nodeString (setterField setter)
                    in
                    if List.any (\( l, _ ) -> l == LLit label) fields then
                        fail (duplicateFieldError (Node.range (setterField setter)) label)

                    else
                        inferExpr ctx (setterValue setter)
                            |> map (\t -> fields ++ [ ( LLit label, t ) ])
                )
                []
                setters
                |> map (\fields -> TRecord { fields = fields, tail = REmpty })

        ListExpr xs ->
            let* elem = fresh KType FNone in
            let* ts = inferExprs ctx xs in
            foldM (\( xr, t ) _ -> unifyUseM (Node.range xr) t (TVar elem)) ()
                (List.map2 Tuple.pair xs ts)
                |> map (\_ -> Rep.tList (TVar elem))

        TupledExpression xs ->
            inferExprs ctx xs |> map TTuple

        RecordAccess rec nameNode ->
            let* rt = inferExpr ctx rec in
            let* a = fresh KType FNone in
            let* beta = fresh KRow FNone in
            let
                field =
                    nodeString nameNode
            in
            -- Selection through a RIGID row tail (e.g.
            -- `{ rho | m : t }.l` under a GADT refinement
            -- `rho ~ {l:t|rho'}`): before failing, consult
            -- the branch's equation store and zonk
            -- through ONE matching equation (no binding).
            --
            -- A failure on a record whose OWN field labels are label
            -- VARIABLES gets the named diagnostic (`labelFieldError`):
            -- that is the one refusal the A7b surface rule causes, and the
            -- plain unifier message says only `type variable a is rigid`.
            unifyMOrDischarge range rt (LLit field)
                (TRecord { fields = [ ( LLit field, TVar a ) ], tail = RVar beta })
                |> orElse (\err state -> Err (labelFieldError state rt field err))
                |> map (\_ -> TVar a)

        RecordAccessFunction name ->
            let
                field =
                    ByteString.dropLeft 1 name
            in
            let* a = fresh KType FNone in
            fresh KRow FNone
                |> map (\beta ->
                    TFun (TRecord { fields = [ ( LLit field, TVar a ) ], tail = RVar beta }) (TVar a)
                )

        RecordUpdateExpression baseNode setters ->
            let
                baseName =
                    nodeString baseNode
            in
            case lookupLocal baseName ctx.locals of
                Nothing ->
                    fail (Error.atNode baseNode "record update base must be a local variable" ("cannot update " ++ baseName))

                Just scheme ->
                    let* baseType = instantiate ctx.env (Node.range baseNode) scheme in
                    inferSetters ctx baseType setters

        InsertionValue inner ->
            inferExpr ctx inner

        GLSLExpression _ ->
            fail (Error.atRange range "GLSL is not supported" "")

        TypedQuote quote ->
            inferTypedQuote ctx range quote

        SpliceHole inner ->
            inferSpliceHole ctx range inner

        HoleExpr ->
            -- holesynth U2: a hole's TERM is synthesized from its context by
            -- the bounded search (`synthesizeHoles`), which runs ONCE at the
            -- clause's end — after `unifyClauseResultM` has bound the body's
            -- type against the signature's result, so `f : Color; f = _` sees
            -- Color and not a bare flex variable. Until then the hole answers a
            -- FRESH type variable, which is the hook the clause's context binds;
            -- the arm records it here. The one shape refused at the SITE is a
            -- hole inside a typed quote (the tier_R interaction, plan §4): a
            -- stage-1 term inside a quote is a `.~e.` splice hole, and the
            -- ambient/branch retry would run the search twice.
            holeArm range


{-| The hole SEAT (holesynth U2): record the pending hole and answer a FRESH
type variable — the variable the clause's context binds, and the one the
clause-end sweep searches.

A hole inside a TYPED QUOTE's body is refused HERE, by name (plan §4): a stage-1
term inside a quote is already expressible as a `.~e.` splice hole, and
`inferQuoteBody`'s ambient-then-site-store retry would run the search twice and
entangle it with the tier_R escape check. The refusal is a v1 boundary, not a
semantic wall — the `quoteStore` field is what distinguishes the two seats.
-}
holeArm : Range -> M Type
holeArm range state =
    case state.quoteStore of
        Just _ ->
            Err (Error.atRange range "a synthesis hole inside a quote is not supported yet (holesynth U2)" "")

        Nothing ->
            let
                ( v, uni2 ) =
                    Uni.freshVar KType FNone state.uni
            in
            Ok
                ( TVar v
                , { state
                    | uni = uni2
                    , pendingHoles = { range = range, var = v } :: state.pendingHoles
                  }
                )


{-| M1 U2 — THE CLOSE, at the clause tail. For each annotation hole this clause
instantiated, in ANNOTATION SOURCE ORDER (plan §7-e: holes close in source
order, so two holes that interact refuse deterministically):

  1. zonk the clause's FRESH variable — the one the body's demands constrained
     (`Uni.unify` binds it through the ordinary `RecordAccess` seat);
  2. classify the zonked shape (`Synth.closeRow`) — a bare flex var is
     undetermined, a rigid one is refused, a non-record is refused, and a row
     tail that is ANOTHER pending hole is refused;
  3. BIND by unifying the zonked shape with the closed type `closeRow` returned
     — the ordinary flex bind, performed by the one substitution writer in the
     tree (`Type.Unify`), never by a hand-built substitution here;
  4. record `(annotation id, closed type)` for the scheme rewrite and the
     report. A MULTI-CLAUSE function closes the same annotation quantifier once
     per clause, so a later clause's close is unified with the earlier one: two
     clauses demanding different fields are a type error, not a silent pick.

The list is cleared here (per-clause, the `synthesizeHoles` discipline).
-}
closeTypeHoles : String -> M (List ( VarId, Type ))
closeTypeHoles name state =
    closeTypeHolesGo name (List.map .freshVar state.pendingTypeHoles) state.pendingTypeHoles [] { state | pendingTypeHoles = [] }


closeTypeHolesGo : String -> List VarId -> List PendingTypeHole -> List ( VarId, Type ) -> M ( List ( VarId, Type ) )
closeTypeHolesGo name allHoles remaining acc state =
    case remaining of
        [] ->
            Ok ( List.reverse acc, state )

        hole :: rest ->
            case closeOneTypeHole name allHoles hole state of
                Err err ->
                    Err err

                Ok ( fixed, s2 ) ->
                    closeTypeHolesGo name allHoles rest (fixed :: acc) s2


closeOneTypeHole : String -> List VarId -> PendingTypeHole -> M ( VarId, Type )
closeOneTypeHole name allHoles hole state =
    let
        others =
            List.filter (\v -> v.id /= hole.freshVar.id) allHoles

        zoned =
            Rep.zonk state.uni.subst (TVar hole.freshVar)
    in
    case Synth.closeRow state.uni others zoned of
        Err block ->
            Err (typeHoleRefusal hole.range block)

        Ok closed ->
            case Uni.unify state.uni zoned closed of
                Err err ->
                    Err (Error.atRange hole.range (Uni.describe err) "")

                Ok uni2 ->
                    let
                        st2 =
                            { state | uni = uni2 }

                        earlier =
                            List.filter
                                (\h -> h.name == name && h.annVar.id == hole.annVar.id)
                                state.closedTypeHoles
                    in
                    case earlier of
                        [] ->
                            Ok
                                ( ( hole.annVar, closed )
                                , { st2
                                    | closedTypeHoles =
                                        { name = name
                                        , annVar = hole.annVar
                                        , range = hole.range
                                        , closed = closed
                                        }
                                            :: st2.closedTypeHoles
                                  }
                                )

                        first :: _ ->
                            case Uni.unify st2.uni closed first.closed of
                                Err err ->
                                    Err (Error.atRange hole.range (Uni.describe err) "")

                                Ok uni3 ->
                                    Ok ( ( hole.annVar, Rep.zonk uni3.subst first.closed ), { st2 | uni = uni3 } )


{-| The four named close refusals, each a DIFFERENT sentence (a reader must be
able to tell them apart), each at the `_`'s own range.
-}
typeHoleRefusal : Range -> Synth.CloseBlock -> TypeError
typeHoleRefusal range block =
    case block of
        Synth.CloseUndetermined ->
            Error.atRange range
                "an annotation hole `_` is not determined by its definition's demands"
                "The hole is still a bare type variable: nothing in this clause's body demanded a field of it, so there is no record to close. Select a field of the hole in the body, or annotate the parameter or result concretely."

        Synth.CloseRigid ->
            Error.atRange range
                "an annotation hole `_` cannot be closed over a shape containing a rigid type variable"
                "The demand that reached this hole also mentions a variable the annotation must keep general (a `type <name> .` binder, a GADT index, or another skolem), and closing the record would specialize it. Name that position concretely instead of asking the hole to absorb it."

        Synth.CloseNonRow ->
            Error.atRange range
                "an annotation hole `_` was constrained to a type that is not a record row"
                "The body's demands bound the hole to a non-record type (a `number`/`comparable` variable, a function, an ADT), so there is no row to close: an annotation hole closes into a RECORD of the fields the body selects."

        Synth.CloseShared ->
            Error.atRange range
                "two annotation holes `_` would share a row; the interaction is refused"
                "This hole's row tail (or the hole itself) is another `_` of the same annotation. Holes close independently, in source order, so two that share a row cannot both be closed without deciding a shape for both — name one of them concretely."


{-| THE CLAUSE-END SWEEP (holesynth U2) — the one place a hole becomes a term.

It runs at `inferClause`'s tail, ONCE per clause and AFTER
`unifyClauseResultM`, so the hole's type is whatever the clause's context made
it (plan §7-iii). For each pending hole, in source order:

  1. ZONK the hole's variable — that is the target type τ;
  2. REFUSE BY NAME the three shapes the search cannot take (`Synth.blockOf`):
     a still-flexible τ (undetermined), a rigid τ (a signature skolem), a
     `TForall` τ (parked in v1);
  3. SEARCH (bounded, deterministic) on a sandbox copy of the live unifier
     state, so pruning never binds anything the re-check does not;
  4. RE-CHECK (§7-i): the synthesized term is a new AST node, RE-INFERRED by the
     ordinary `inferExpr` and unified with the hole's variable by the ordinary
     `unifyM`. That step is the whole soundness argument — no new typing rule
     exists, so a bad term can only be REFUSED here, never accepted;
  5. RECORD the rewrite: τ's node key -> the synthesized node, for
     `rewriteExpr`'s `holes` table (plan §7-v: every seat of the AST walk).

The pending list is CLEARED here (§7-viii): a hole belongs to the clause that
spelled it, and a leaked one would be searched against the next clause's store.
-}

synthesizeHoles : Ctx -> String -> M (Dict NodeKey (Node Expression))
synthesizeHoles ctx clauseName state =
    fillHoles ctx clauseName (List.reverse state.pendingHoles) Dict.empty
        { state | pendingHoles = [] }


fillHoles : Ctx -> String -> List PendingHole -> Dict NodeKey (Node Expression) -> M (Dict NodeKey (Node Expression))
fillHoles ctx clauseName holes acc =
    \state ->
        case holes of
            [] ->
                Ok ( acc, state )

            hole :: rest ->
                fillOne ctx clauseName hole rest acc state


fillOne : Ctx -> String -> PendingHole -> List PendingHole -> Dict NodeKey (Node Expression) -> M (Dict NodeKey (Node Expression))
fillOne ctx clauseName hole rest acc state =
    let
        target =
            Rep.zonk state.uni.subst (TVar hole.var)

        sb =
            holeSandbox ctx clauseName state
    in
    case Synth.blockOf sb target of
        Just Synth.RigidTarget ->
            Err
                (Error.atRange hole.range
                    ("cannot synthesize a term at the rigid type variable " ++ Synth.renderType target)
                    "the hole's type is a skolem of the enclosing signature (a `type`-bound name or a GADT index), which no term may specialise"
                )

        Just Synth.Undetermined ->
            Err
                (Error.atRange hole.range
                    "cannot synthesize a term for a hole whose type is not determined by its context"
                    "the hole's type is still a type variable after the clause was checked: annotate the clause, or put the hole where a signature or a literal fixes its type"
                )

        Just Synth.PolyTarget ->
            Err
                (Error.atRange hole.range
                    "a hole at a polytype target is not supported yet (holesynth U2)"
                    "a synthesized term is never a `type`-bound polytype; splice or name a value of that type instead"
                )

        Nothing ->
            let
                attempt =
                    Synth.search sb Synth.depthLimit target
            in
            case attempt.found of
                Nothing ->
                    -- M3 U1: the ONE seat the model may be consulted from. The
                    -- three `blockOf` arms above and the quote refusal never
                    -- reach it (plan §5-ii).
                    modelSeat ctx clauseName hole rest acc target attempt.tried state

                Just ( term, _ ) ->
                    synthAndRecheck ctx clauseName hole rest acc term state


{-| M3 U1 — THE MODEL SEAT, reached ONLY from the bounded search's own refusal
(`Nothing` above): every other refusal a hole can earn is decided by the target
type's SHAPE before the search runs, so rigid/undetermined/poly/quote never
consult the model (plan §5-ii — the gate's hatch-on refusal rows are what pin
that).

Three cases, in the order they are decided:

  * HATCH OFF — the pre-M3 behaviour, byte for byte: the search's named refusal,
    no request, no candidate;
  * CANDIDATES SUPPLIED — each one, in the FIXED order the driver sent them, is
    parsed back and run through the ordinary re-check (`recheckTerm`, the same
    two steps `synthAndRecheck` uses). The first that re-checks wins; if NONE
    does, the refusal is extended with the labels of what the model proposed —
    so a failed proposal is reported, never silently dropped (plan §5-i);
  * NO CANDIDATES — the driver has not answered this hole yet. In a
    COLLECTING pass (`Type.Infer.inferUnitCollectHoles`) the hole records a
    request and the clause carries on; in any other pass the search's refusal
    is the unit's error, exactly as before M3. `OSIER_HOLE_K` cuts the list, so
    a driver that sends more than k has the excess ignored here too.

A REFUSED hole in a COLLECTING pass records a `HoleRequest` and returns
without filling it: the pass' file is discarded by its only caller
(`Type.Check.checkUserGroupHatch`, which turns the unit's first hole refusal
into the group's error), so the invariant that a hole never reaches the
lowering is untouched. In a NON-collecting pass (every ordinary compile) the
refusal is the unit's error exactly as before.
-}
modelSeat : Ctx -> String -> PendingHole -> List PendingHole -> Dict NodeKey (Node Expression) -> Type -> List String -> M (Dict NodeKey (Node Expression))
modelSeat ctx clauseName hole rest acc target tried state =
    let
        hatch =
            state.hatch

        key =
            HoleModel.requestKey hole.range clauseName

        texts =
            HoleModel.bounded hatch.k (Maybe.withDefault [] (Dict.get key hatch.candidates))
    in
    if not hatch.on then
        Err (searchRefusal hole.range target tried [])

    else
        case texts of
            [] ->
                if hatch.collect then
                    fillHoles ctx clauseName rest acc
                        { state
                            | holeRequests =
                                state.holeRequests
                                    ++ [ HoleModel.request key clauseName
                                            hole.range
                                            (HoleModel.prompt clauseName (Synth.renderType target) (holeValues ctx))
                                       ]
                        }

                else
                    Err (searchRefusal hole.range target tried [])

            _ ->
                tryModelCandidates ctx clauseName hole rest acc target tried (List.map HoleModel.label texts) texts state


{-| Try the driver's candidates in the order it sent them: first that re-checks
wins. A candidate that does not parse, or that parses but fails the re-check, is
a FAILED PROPOSAL — its state is thrown away and the next one starts from the
same `state`, so a failed attempt cannot leak a binding (or a fresh id) into the
one after it. When the list is exhausted the refusal lists every proposal the
model made (plan §5-i: the diagnostic names what was tried, never a bare "no").
-}
tryModelCandidates : Ctx -> String -> PendingHole -> List PendingHole -> Dict NodeKey (Node Expression) -> Type -> List String -> List String -> List String -> M (Dict NodeKey (Node Expression))
tryModelCandidates ctx clauseName hole rest acc target tried labels texts state =
    case texts of
        [] ->
            Err (searchRefusal hole.range target tried labels)

        text :: more ->
            case HoleModel.parseCandidate text of
                Nothing ->
                    tryModelCandidates ctx clauseName hole rest acc target tried labels more state

                Just term ->
                    case recheckTerm ctx hole term state of
                        Err _ ->
                            tryModelCandidates ctx clauseName hole rest acc target tried labels more state

                        Ok ( termAt, state2 ) ->
                            fillHoles ctx clauseName rest (Dict.insert (keyOf hole.range) termAt acc) state2


{-| Step 4 for one hole (§7-i, §7-v): RE-INFER the term with the ordinary
`inferExpr`, UNIFY it with the hole's variable, and record the replacement. The
term is wrapped in the HOLE's range so any lowering diagnostic on it points at
the `_` the programmer wrote.

THE ONE RE-CHECK. Both accept paths go through here — the search's term
(`synthAndRecheck`) and a model candidate (`tryModelCandidates`) — so there is
no second typing rule to drift: a proposal is accepted if and only if the
ordinary rules re-check it against the hole's variable.
-}
recheckTerm : Ctx -> PendingHole -> Node Expression -> InferState -> Result TypeError ( Node Expression, InferState )
recheckTerm ctx hole term state =
    let
        termAt =
            Node hole.range (Node.value term)
    in
    case inferExpr ctx termAt state of
        Err err ->
            Err err

        Ok ( termType, state2 ) ->
            case unifyM hole.range (TVar hole.var) termType state2 of
                Err err ->
                    Err (recheckRefusal hole.range err)

                Ok ( _, state3 ) ->
                    Ok ( termAt, state3 )


synthAndRecheck : Ctx -> String -> PendingHole -> List PendingHole -> Dict NodeKey (Node Expression) -> Node Expression -> M (Dict NodeKey (Node Expression))
synthAndRecheck ctx clauseName hole rest acc term state =
    case recheckTerm ctx hole term state of
        Err err ->
            Err err

        Ok ( termAt, state2 ) ->
            fillHoles ctx clauseName rest (Dict.insert (keyOf hole.range) termAt acc) state2


{-| The search's named failure (plan §3): the target type, the depth bound, and
the candidates the search actually tried — a failed search says what it looked
for, never a bare "no".

`modelLabels` (M3 U1) extends it with what the MODEL proposed, and is empty on
every path that did not consult one — so the pre-M3 refusal text is unchanged
byte for byte when the model was never asked.
-}
searchRefusal : Range -> Type -> List String -> List String -> TypeError
searchRefusal range target tried modelLabels =
    Error.atRange range
        ("cannot synthesize a term of type "
            ++ Synth.renderType target
            ++ " after depth "
            ++ ByteString.fromInt Synth.depthLimit
            ++ " - candidates tried: "
            ++ Synth.describeCandidates tried
            ++ (if List.isEmpty modelLabels then
                    ""

                else
                    " + model: " ++ ByteString.join ", " modelLabels
               )
        )
        ""


{-| The re-check's failure (§7-i). It is not expected to fire — the search and
the re-check agree on every shape v1 admits — so the summary SAYS it is the
internal-consistency case rather than dressing a solver bug as a program bug.
-}
recheckRefusal : Range -> TypeError -> TypeError
recheckRefusal range err =
    Error.atRange range
        ("internal: the synthesized term does not re-check against the hole's type (" ++ err.summary ++ ")")
        err.detail


{-| The search's surroundings: the LIVE unifier state COPIED (its substitution,
its fresh counter and — the point — its RIGID set, so the sandbox path refuses a
skolem exactly as the live path does, plan §7-ii), the value references the
clause may spell, and this search's own negative constructor-freshening counter.
-}
holeSandbox : Ctx -> String -> InferState -> Synth.Sandbox
holeSandbox ctx clauseName state =
    { env = ctx.env
    , uni = state.uni
    , next = -1
    , values = holeValues ctx
    , localNames = List.map Tuple.first ctx.locals
    , excluded = clauseName
    , spellable = holeSpellable ctx
    }


{-| The value references a synthesized term may name, in resolution order:
locals innermost-first, then the unit's top-level bindings that no local
shadows. `Dict.toList` is key-ordered, so the list is deterministic.
-}
holeValues : Ctx -> List ( String, Scheme )
holeValues ctx =
    let
        localNames =
            List.map Tuple.first ctx.locals
    in
    ctx.locals
        ++ List.filter (\( name, _ ) -> not (List.member name localNames)) (Dict.toList ctx.top)


{-| Can the clause SPELL this bare constructor name? The synthesized application
uses the bare name, and a name that does not resolve from here (a constructor
that is not imported/exposed) must not become a candidate: the re-check would
fail on a term the programmer could not have written either.

`True`/`False` are the one exception, and it is `resolveValue`'s own exception
(they are boolean LITERALS with no constructor scheme), so the search's
candidate test must agree with the seat that will re-check the term.
-}
holeSpellable : Ctx -> String -> Bool
holeSpellable ctx name =
    if name == "True" || name == "False" then
        True

    else
        case resolveScheme ctx [] name of
            Just _ ->
                True

            Nothing ->
                False


{-| THE TYPED QUOTE RULE (TODOS H2; calculus §9.3, §9.6, `CodeResult`'s tiers;
L1d U2 adds the CONTEXT index and the LABEL BINDER).

  * the BODY is inferred at the AMBIENT STORE — `ambientEqs`, the store as it was
    before the nearest enclosing GADT branch, NOT the branch store live at the
    quote site;
  * the quote's type is `Code Λ τ`, Λ a FRESH context variable (a record type)
    and τ the body's type there. A closed body leaves Λ unconstrained, so the
    quote generalizes to `∀Λ. Code Λ τ` — closed code lives under any context;
  * THE GATE: if the body fails at the ambient store, retry it at the store the
    site actually sees. A body that typechecks ONLY under the branch store is the
    §9.2 counterexample — a template consuming a branch-local refinement — and is
    refused BY NAME (`tier_R`, the terminal escape: a refinement is a store fact
    with no substitution image). A body that fails under BOTH stores is simply
    ill-typed, and the AMBIENT error is the one reported (that is the rule the
    program must satisfy). `tier_T` needs no arm: an equation that also holds at
    the ambient store just unifies there.
  * A LABEL BINDER `.[ .\( lbl ) -> e ].` (Q-BIND) is the prefix that REMOVES a
    label from the context: the body is checked exactly as above with Γ extended
    by the binder's label term, and the context is then SPLIT at that label —
    `Λ ~ { l : a | Λ' }` — at the SITE store, so a context that only resolves
    through the branch's equation makes the result carry a branch-local tail and
    the existing escape rule refuses it. The answer is `Code Λ' (a -> τ)`: the
    function type is REAL (the lowering is a residual lambda), and the context
    index says which labels the residual still needs.
-}
inferTypedQuote : Ctx -> Range -> TypedQuoteNode -> M Type
inferTypedQuote ctx range quote =
    let* branchStore = snapshotEqsM in
    case quote.binder of
        Nothing ->
            let* ctxVar = fresh KType FNone in
            inferQuoteBody ctx range branchStore ctxVar quote.body
                |> map (\bodyType -> TCon "Code" [ TVar ctxVar, bodyType ])

        Just binder ->
            inferBinderLabel ctx binder
                |> andThen
                    (\( label, ctx2 ) ->
                        let* ctxVar = fresh KType FNone in
                        let* bodyType = inferQuoteBody ctx2 range branchStore ctxVar quote.body in
                        let* fieldType = fresh KType FNone in
                        let* rest = fresh KRow FNone in
                        unifyUseM range
                            (TVar ctxVar)
                            (TRecord { fields = [ ( label, TVar fieldType ) ], tail = RVar rest })
                            |> orElse (\err state2 -> Err (binderSplitError state2 (TVar ctxVar) label err))
                            |> map
                                (\_ ->
                                    TCon "Code"
                                        [ TRecord { fields = [], tail = RVar rest }
                                        , TFun (TVar fieldType) bodyType
                                        ]
                                )
                    )


{-| A typed quote's BODY at the ambient store, with the quote's context var in
`quoteStore` so its holes are licensed. The tier_R gate is H2's, unchanged: a
body that fails at the ambient store and succeeds at the site's store is the
escape, and a body that fails at both reports the ambient error.
-}
inferQuoteBody : Ctx -> Range -> List Uni.Equation -> VarId -> Node Expression -> M Type
inferQuoteBody ctx range branchStore ctxVar body state =
    let
        store =
            Just ( ctxVar, branchStore )

        bodyAtAmbient =
            withQuoteStoreM store
                (withStoreM state.ambientEqs (inferExpr ctx body))
    in
    case bodyAtAmbient state of
        Ok ( bodyType, state2 ) ->
            Ok ( bodyType, state2 )

        Err ambientError ->
            -- Classify: does the body typecheck under the store the site sees?
            case inferExpr ctx body { state | quoteStore = store } of
                Ok _ ->
                    Err (tierREscapeError range)

                Err _ ->
                    Err ambientError


{-| Q-BIND's LABEL TERM (L1d U2): what a `.[ .\( … ) -> e ].` prefix names.

  * `Label "x"` is the literal label — the index IS the literal, tied by
    construction (A7b), and the residual's name is static text;
  * a VARIABLE must be a `Label l` ALREADY IN SCOPE, and the binder reuses that
    `l`. That is the useful shape (a program parameterized by its label, where the
    binder's name and the context index are the same variable) and it is the ONLY
    variable shape the lowering can honour: the residual's name piece is the label
    VALUE (`Staging.splice lbl`), so a name nothing binds is a value nothing can
    print — MEASURED, an unbound `.[ .\( lbl ) -> .~lbl. + 1 ].` typechecks if the
    checker binds it fresh and then FAILS AT LOWERING with `unknown name: lbl`.
    The checker and the lowerer must agree, so this is refused by name instead.
    (The plan's Q-BIND said "a variable binds `v : Label l` with l fresh"; the
    LOWERING is the arbiter, and its piece is the value, so a fresh binder has no
    text. A literal binder is how a program introduces a name that is not already
    a value.)
  * anything else — a term that is not a label term, or a name in scope at
    another type (`.[ .\( 1 + 2 ) -> e ].`, `.[ .\( x ) -> e ].` with `x : Int`)
    — is refused BY NAME: the parser accepts a superset (U1) and this is the rule
    that makes it a label binder.
-}
inferBinderLabel : Ctx -> Node Expression -> M ( Label, Ctx )
inferBinderLabel ctx binder state =
    case Node.value binder of
        Application nodes ->
            case nodes of
                head :: args ->
                    case labelLiteralName ctx head args of
                        Just name ->
                            Ok ( ( LLit name, ctx ), state )

                        Nothing ->
                            Err (binderNameError binder)

                [] ->
                    Err (binderNameError binder)

        FunctionOrValue [] name ->
            case resolveValue ctx (Node.range binder) [] name state of
                Ok ( t, state2 ) ->
                    let
                        zt =
                            Rep.zonk state2.uni.subst t
                    in
                    case labelOfZonked zt of
                        Just l ->
                            Ok ( ( l, ctx ), state2 )

                        Nothing ->
                            -- A name in scope whose type is STILL FLEX is the
                            -- unannotated parameter (`q lbl = .[ .\( lbl ) -> … ].`):
                            -- the body that would pin `lbl : Label l` is inferred
                            -- AFTER the binder, so "must be a label term" is the
                            -- wrong rule — annotate the parameter and it compiles.
                            case zt of
                                TVar v ->
                                    if Uni.isRigid state2.uni v then
                                        Err (binderNameError binder)

                                    else
                                        Err (binderUnannotatedError binder name)

                                _ ->
                                    Err (binderNameError binder)

                Err _ ->
                    Err (binderScopeError binder name)

        _ ->
            Err (binderNameError binder)


{-| THE SPLICE RULE (H2; Q-SPLICE / Q-REF in L1d U2). `.~e.` inside a typed
quote's body: `e` is ordinary SITE code — typed at the store the quote site sees
(`quoteStore`), not at the ambient store the template's body is checked under.

The hole's meaning is decided by the SITE expression's ZONKED type, which is the
whole discrimination:

  * `e : Label l` — a LABEL REFERENCE (Q-REF). The quote's context must HAVE
    that label at the hole's type: `Λ ~ { l : a | β }` is unified at the BODY
    store. A flex Λ is BOUND by it (the reference is what establishes the
    quote's context), a concrete context is CHECKED for membership, and a rigid
    context with a branch equation discharges like a selection. The hole stands
    for `a`. This is how a staged variable's token is minted from a label the
    residual's binder will name — and it is why `render` must take closed code:
    a reference leaves its label in the context.
  * anything else — the H2 SPLICE: it must have type `Code Λ τ'` (the SAME
    context as the quote it is spliced into, which is what keeps a spliced
    quote's free labels in the outer quote's context), and the hole stands for
    `τ'`. The failure for a non-`Code` is the unifier's own words.
-}
inferSpliceHole : Ctx -> Range -> Node Expression -> M Type
inferSpliceHole ctx range inner =
    let* saved = quoteStoreM in
    case saved of
        Nothing ->
            fail
                (Error.atRange range
                    "a splice `.~e.` is only valid inside a quote: `.~e.` is a hole in a template, and only the typed quote `.[ … ].` parses its body as an expression (a raw quote `.< … >.` is scanned as text, so its splices never reach the checker)"
                    ""
                )

        Just ( ctxVar, siteStore ) ->
            -- `e` is SITE code: typed at the store the quote site sees, with
            -- `quoteStore` cleared so a hole inside a splice is refused.
            let* siteType = withQuoteStoreM Nothing (withStoreM siteStore (inferExpr ctx inner)) in
            -- Back at the body's own store (`withStoreM` restored it).
            let* zt = zonkM siteType in
            case labelOfZonked zt of
                Just label ->
                    let* fieldType = fresh KType FNone in
                    let* rest = fresh KRow FNone in
                    unifyMOrDischarge range
                        (TVar ctxVar)
                        label
                        (TRecord { fields = [ ( label, TVar fieldType ) ], tail = RVar rest })
                        |> orElse (\err state2 -> Err (labelRefError state2 (TVar ctxVar) label err))
                        |> map (\_ -> TVar fieldType)

                Nothing ->
                    let* holeType = fresh KType FNone in
                    unifyM range siteType (TCon "Code" [ TVar ctxVar, TVar holeType ])
                        |> map (\_ -> TVar holeType)


{-| Is this type a LABEL TERM's index — `Label "x"` or a label VARIABLE — and if
so which label? The index is a TYPE (`TLabel` for a literal, a `KLabel`-kinded
`TVar` for a variable), so it is not the `Label` a record field carries; this is
the bridge between the two, and it is what Q-REF and Q-BIND discriminate on. A
flex `KType` variable is NOT a label: `.~x.` with `x : a` is a splice whose
expression is not a `Code`, which is the unifier's error to report.
-}
labelOfZonked : Type -> Maybe Label
labelOfZonked t =
    case t of
        TCon "Label" [ index ] ->
            labelOfIndex index

        _ ->
            Nothing


labelOfIndex : Type -> Maybe Label
labelOfIndex index =
    case index of
        TLabel name ->
            Just (LLit name)

        TVar v ->
            if v.kind == KLabel then
                Just (LVar v)

            else
                Nothing

        _ ->
            Nothing


{-| The §9.2 counterexample, refused in-language: a typed quote whose body needs
a fact that holds only inside a case branch. The message names the tier so the
refusal is checkable, and names the two ways out (splice from the SITE, or move
the quote out of the branch).
-}
tierREscapeError : Range -> TypeError
tierREscapeError range =
    Error.atRange range
        "this template needs a branch-local refinement: the typed quote's body typechecks only under the case branch's store, and a template is checked at the AMBIENT store (the store as it was before the nearest enclosing branch) — CodeResult tier_R, the terminal escape. Splice the branch-local value into the template from the SITE instead (a splice is site code), or move the quote out of the branch"
        ""


inferExprs : Ctx -> List (Node Expression) -> M (List Type)
inferExprs ctx nodes =
    mapM (inferExpr ctx) nodes


{-| Apply a function type to ARGUMENT TYPES by peeling one `TFun` per argument
(with a fresh result variable between steps).  Applying a CONCRETE non-function
to an argument is the arity error; a type variable still unifies against a
fresh `TFun` (an occurs check rejects the infinite `5 3` case).

THIS IS THE PLAIN PATH and it is unchanged by rank-2: the arguments are already
inferred, in source order, before any of them is applied (`inferExprs` in the
Application arm) — so every pre-existing diagnostic keeps its position (risk
R-d). `applyTypes` below routes here for every program that writes no nested
`type` binder, which is the whole corpus.
-}
applyTypesPlain : Range -> Type -> List Type -> M Type
applyTypesPlain range fn args =
    case args of
        [] ->
            ok fn

        a :: rest ->
            let* zfn = zonkM fn in
            case zfn of
                TVar _ ->
                    applyStep range zfn a rest

                TFun _ _ ->
                    applyStep range zfn a rest

                _ ->
                    fail (Error.atRange range "apply non-function" ("cannot apply " ++ Rep.pretty zfn ++ " to an argument"))


applyStep : Range -> Type -> Type -> List Type -> M Type
applyStep range fn a rest =
    let* res = fresh KType FNone in
    unifyUseM range fn (TFun a (TVar res))
        |> andThen (\_ -> applyTypesPlain range (TVar res) rest)


{-| Apply a function type to ARGUMENT NODES (rank-2 A2 threads the nodes in: a
polymorphic domain must CHECK its argument, and checking needs the syntax).

THE DISPATCH IS A PREDICATE over the zonked type, so the pre-existing path is
untouched: with no `TForall` in the arrow chain this is exactly
`applyTypesPlain`'s behaviour (arguments inferred first, in source order).
Only a program that WRITES a nested `type` binder takes the one-at-a-time
checking path, where each argument meets its expected type before the next one
is inferred.
-}
applyTypes : Ctx -> Range -> Type -> List (Node Expression) -> M Type
applyTypes ctx range fn args =
    let* zfn = zonkM fn in
    if hasPolyDomain zfn args then
        applyPolyArgs ctx range zfn args

    else
        let* argTypes = inferExprs ctx args in
        applyTypesPlain range fn argTypes


{-| Does the arrow chain have a `TForall` where an argument will meet it? True
when a head is itself a polytype (the use-site instantiation arm) or when a
domain IS or CONTAINS a nested binder. Pure over the ZONKED type: it peels the
`TFun` structure and binds nothing.
-}
hasPolyDomain : Type -> List (Node Expression) -> Bool
hasPolyDomain t args =
    case args of
        [] ->
            False

        _ :: rest ->
            case t of
                TForall _ _ ->
                    True

                TFun dom cod ->
                    if containsForall dom then
                        True

                    else
                        hasPolyDomain cod rest

                _ ->
                    False


{-| Does a type mention a nested `type` binder anywhere? A domain that CONTAINS
one (the nested argument position, `((type a. a -> a) -> Int) -> Int`) has to
reach the argument's pattern variables before its body is inferred, so the
argument is checked against it rather than inferred and unified.
-}
containsForall : Type -> Bool
containsForall t =
    case t of
        TForall _ _ ->
            True

        TCon _ args ->
            List.any containsForall args

        TApp head args ->
            containsForall head || List.any containsForall args

        TFun a b ->
            containsForall a || containsForall b

        TTuple ts ->
            List.any containsForall ts

        TRecord row ->
            List.any (\( _, ft ) -> containsForall ft) row.fields

        TVar _ ->
            False

        TLabel _ ->
            False


{-| The checking-mode application (rank-2 A2), one argument at a time:

  - a head that ZONKS to a `TForall` is INSTANTIATED, freshly and FLEXIBLY, on
    every use (`g 1` and `g "x"` each get their own instantiation — sharing one
    would collapse back to P5's `cannot unify Int with String`);
  - a domain that IS a `TForall` is the ARGUMENT CHECK (`checkPolyArg`:
    skolemise, check, escape, unmark);
  - a domain that CONTAINS one is checked too, without skolems;
  - anything else is the ordinary infer-then-unify step.
-}
applyPolyArgs : Ctx -> Range -> Type -> List (Node Expression) -> M Type
applyPolyArgs ctx range fn args =
    case args of
        [] ->
            ok fn

        argNode :: rest ->
            let* zfn = zonkM fn in
            case zfn of
                TForall qs body ->
                    instantiateUse qs body
                        |> andThen (\inst -> applyPolyArgs ctx range inst args)

                TFun dom cod ->
                    let* zdom = zonkM dom in
                    case zdom of
                        TForall qs body ->
                            checkPolyArg ctx range qs body cod argNode
                                |> andThen (\_ -> applyPolyArgs ctx range cod rest)

                        _ ->
                            if containsForall zdom then
                                checkAgainst ctx range zdom argNode
                                    |> andThen (\_ -> applyPolyArgs ctx range cod rest)

                            else
                                applyOneArg ctx range zfn argNode rest

                _ ->
                    applyOneArg ctx range zfn argNode rest


applyOneArg : Ctx -> Range -> Type -> Node Expression -> List (Node Expression) -> M Type
applyOneArg ctx range fn argNode rest =
    let* at = inferExpr ctx argNode in
    let* res = fresh KType FNone in
    unifyUseM range fn (TFun at (TVar res))
        |> andThen (\_ -> applyPolyArgs ctx range (TVar res) rest)


{-| THE ARGUMENT CHECK (rank-2 A2, the unit's soundness seat). The expected
domain zonks to `TForall qs body`, so:

  1. SNAPSHOT the substitution's keys (the escape check's substitution half);
  2. SKOLEMISE `qs` — fresh RIGID ids, never an equation target — and
     substitute them into `body`;
  3. CHECK the argument against the skolemised body (`checkAgainst`: a lambda
     gets its patterns and body checked, anything else is inferred and — if it
     is itself a polytype — flex-instantiated first, the SPEC case);
  4. THE ESCAPE CHECK — no skolem may reach the application's result, an outer
     substitution entry, or the type of a variable in scope;
  5. UN-MARK the skolems.

The skolems are RIGID in the unifier for the check's duration, and they are in
`state.uni.rigid`, which `generalizationRigid` already consults (U0's F0 fix) —
so a `let` inside the argument cannot quantify one (the `let y = \z -> s z`
laundering shape, F0's rank-2 twin).
-}
checkPolyArg : Ctx -> Range -> List VarId -> Type -> Type -> Node Expression -> M ()
checkPolyArg ctx range qs body cod argNode =
    let* preKeys = substKeys in
    skolemiseM qs body
        |> andThen
            (\( skolems, skBody ) ->
                checkAgainst ctx range skBody argNode
                    |> andThen (\_ -> escapeCheck ctx range skolems cod preKeys)
                    |> andThen (\_ -> unmarkSkolems skolems)
            )


{-| Check an argument against an EXPECTED type: a lambda is checked
annotation-directed (patterns first, then the body against the peeled
codomain), anything else is inferred and unified. This is `inferClause`'s
discipline applied at the argument, which is what makes the polytype reach the
lambda's own pattern variables before its body is inferred.
-}
checkAgainst : Ctx -> Range -> Type -> Node Expression -> M ()
checkAgainst ctx range expected argNode =
    case Node.value argNode of
        LambdaExpression lam ->
            inferPatterns False ctx lam.args
                |> andThen
                    (\( argTypes, binds ) ->
                        peelArity range expected (List.length lam.args)
                            |> andThen
                                (\( domains, codomain ) ->
                                    unifyEach range argTypes domains
                                        |> andThen
                                            (\_ ->
                                                inferExpr { ctx | locals = binds ++ ctx.locals } lam.expression
                                                    |> andThen (\bt -> unifyUseM range bt codomain)
                                            )
                                )
                    )

        ParenthesizedExpression inner ->
            -- `(\x -> ...)` is how a lambda is SPELLED as an argument: the
            -- parens must not hide the checking mode (without this arm the
            -- argument is inferred first and its pattern variable is already
            -- a function type when the skolem meets it).
            checkAgainst ctx range expected inner

        RecordExpr setters ->
            -- A2b U2 — THE FIELD POSITION's check seat: an expected record
            -- type whose FIELD zonks to a `TForall` cannot meet the literal
            -- through the ordinary infer-then-unify route (the unifier refuses
            -- `a -> a` vs `type a. a -> a` by name), so each such field is
            -- CHECKED against the skolemised field type instead.
            checkRecordAgainst ctx range expected argNode setters

        TupledExpression elems ->
            -- A2b U3 — THE TUPLE-NESTED FIELD, SETTLED BY SEATING IT. The door
            -- legalizes `( { g : type a. a -> a }, Int )` (a record field's type
            -- is a legal position however the record is nested), but the checker
            -- only descended into a record literal the expected type reached
            -- DIRECTLY, so a record inside a TUPLE was inferred and the unifier
            -- refused its field by name (`a polymorphic type may not be
            -- unified`) — a door/checker split. The expected tuple is now
            -- walked element by element.
            let* zexp = zonkM expected in
            case zexp of
                TTuple ts ->
                    if List.length ts == List.length elems && List.any containsForall ts then
                        checkTupleAgainst ctx range ts elems

                    else
                        checkInferredArg ctx range zexp argNode

                _ ->
                    checkInferredArg ctx range zexp argNode

        _ ->
            checkInferredArg ctx range expected argNode


{-| A2b U3 — one element at a time for an expected TUPLE that CONTAINS a nested
`type` binder somewhere: an element whose expected type contains one is CHECKED
(`checkAgainst`, so a record literal there reaches the field seat), every other
element keeps the pre-existing infer-then-unify step. Nothing outside a tuple
that contains a binder changes: the caller only routes a `TTuple` whose elements
contain one here, so every other tuple argument is inferred exactly as before.
-}
checkTupleAgainst : Ctx -> Range -> List Type -> List (Node Expression) -> M ()
checkTupleAgainst ctx range ts elems =
    case ( ts, elems ) of
        ( [], [] ) ->
            ok ()

        ( t :: restT, e :: restE ) ->
            (if containsForall t then
                checkAgainst ctx range t e

             else
                inferExpr ctx e
                    |> andThen (\et -> unifyUseM range et t)
            )
                |> andThen (\_ -> checkTupleAgainst ctx range restT restE)

        _ ->
            ok ()


{-| A2b U2 — THE FIELD CHECK (record field, plan §3b/§4). An expected record
type (the clause's signature, an alias expansion, or a constructor's argument)
meets a record LITERAL here. When the expected FIELD type zonks to `TForall`,
that field's value is checked exactly like a rank-2 ARGUMENT:

  1. snapshot the substitution's keys; 2. skolemise the field's binder; 3. check
the value against the skolemised field type (`checkAgainst` — a lambda is
annotation-directed); 4. the escape check, with THE RECORD TYPE as the result
surface (the record must not gain the skolem outside the field); 5. un-mark.

Every other field is inferred and unified into the expected field type, and the
row built from the expected field types is unified with the expected record —
that final unify is what still refuses a MISSING or an EXTRA field, so the
literal's shape is checked as before. The duplicate-label rule is the literal's
own (`RecordExpr`'s seat, kept here because this path builds the row).
-}
checkRecordAgainst : Ctx -> Range -> Type -> Node Expression -> List (Node RecordSetter) -> M ()
checkRecordAgainst ctx range expected argNode setters =
    let* zexp = zonkM expected in
    case zexp of
        TRecord row ->
            -- A3f U1 — `containsForall`, NOT `isForall`: a field whose type
            -- merely CONTAINS a binder (the functor's package shape `{ m : S }`,
            -- S a record of polytyped fields) has to reach the field seat too.
            -- Under `isForall` such a field fell to infer-then-unify and the
            -- unifier refused its literal by name (`a polymorphic type may not
            -- be unified`, MEASURED: a3f_pkg_inline/a3f_pkg_result).
            if List.any (\( _, ft ) -> containsForall ft) row.fields then
                checkRecordFields ctx range zexp row setters

            else
                checkInferredArg ctx range zexp argNode

        _ ->
            checkInferredArg ctx range zexp argNode


checkRecordFields : Ctx -> Range -> Type -> Row -> List (Node RecordSetter) -> M ()
checkRecordFields ctx range recType row setters =
    foldM
        (\setter fields ->
            let
                label =
                    nodeString (setterField setter)
            in
            if List.any (\( l, _ ) -> l == LLit label) fields then
                fail (duplicateFieldError (Node.range (setterField setter)) label)

            else
                case restrictField (LLit label) row of
                    Nothing ->
                        -- The label is not in the expected row: infer it and
                        -- let the final unify report the shape (the same
                        -- refusal the infer-then-unify path gives).
                        inferExpr ctx (setterValue setter)
                            |> map (\t -> fields ++ [ ( LLit label, t ) ])

                    Just ( expectedField, _ ) ->
                        case expectedField of
                            TForall qs body ->
                                checkFieldAgainst ctx range recType qs body (setterValue setter)
                                    |> map (\_ -> fields ++ [ ( LLit label, expectedField ) ])

                            _ ->
                                if containsForall expectedField then
                                    -- A3f U1 — a field type that CONTAINS a
                                    -- binder without being one (the package
                                    -- shape): CHECK the value against the field
                                    -- type, so a record literal re-enters
                                    -- `checkRecordAgainst` one level down and
                                    -- each binder inside meets its own
                                    -- `checkFieldAgainst` (skolemise → check →
                                    -- escape against the IMMEDIATE enclosing
                                    -- record type → unmark). There is no binder
                                    -- at THIS level, so no skolem is created
                                    -- and no escape surface is owed here.
                                    checkAgainst ctx range expectedField (setterValue setter)
                                        |> map (\_ -> fields ++ [ ( LLit label, expectedField ) ])

                                else
                                    inferExpr ctx (setterValue setter)
                                        |> andThen (\t -> unifyUseM range t expectedField)
                                        |> map (\_ -> fields ++ [ ( LLit label, expectedField ) ])
        )
        []
        setters
        |> andThen (\fields -> unifyUseM range (TRecord { fields = fields, tail = REmpty }) recType)


{-| One `TForall` field of a checked record literal: the same five steps as
`checkPolyArg`, with the record type as the escape surface.
-}
checkFieldAgainst : Ctx -> Range -> Type -> List VarId -> Type -> Node Expression -> M ()
checkFieldAgainst ctx range recType qs body valNode =
    let* preKeys = substKeys in
    skolemiseM qs body
        |> andThen
            (\( skolems, skBody ) ->
                checkAgainst ctx range skBody valNode
                    |> andThen (\_ -> escapeCheck ctx range skolems recType preKeys)
                    |> andThen (\_ -> unmarkSkolems skolems)
            )


{-| A2b U2 — THE RESULT CHECK (plan §3a/§4). The clause's expected RESULT type
is the one position `peelArity` leaves after the clause's own arrows, so a
nested binder there arrives as a bare `TForall`. The body is then CHECKED
against the skolemised body (a lambda annotation-directed, exactly like a
rank-2 argument) instead of inferred-then-unified — the unifier refuses the
latter by name, and that refusal is what `rank2_posrefuse` pinned before this
seat landed.

The clause's recorded body type is the SIGNATURE's `TForall`, never the
skolemised body: the skolem is check-local, and a clause type mentioning it
would be a first-class polytype through the signature — which the escape
check's result surface (the clause's own type) refuses.
-}
checkClauseResultM : Ctx -> Range -> List Type -> Node Expression -> Type -> M Type
checkClauseResultM ctx range argTypes bodyNode resultExpected =
    let* zexp = zonkM resultExpected in
    if containsForall zexp then
        checkResultAgainst ctx range (List.foldr TFun zexp argTypes) zexp bodyNode
            |> map (\_ -> zexp)

    else
        inferExpr ctx bodyNode
            |> andThen
                (\bodyType ->
                    unifyClauseResultM range bodyType resultExpected
                        |> map (\_ -> bodyType)
                )


checkResultAgainst : Ctx -> Range -> Type -> Type -> Node Expression -> M ()
checkResultAgainst ctx range surface expected bodyNode =
    case expected of
        TForall qs body ->
            let* preKeys = substKeys in
            skolemiseM qs body
                |> andThen
                    (\( skolems, skBody ) ->
                        checkAgainst ctx range skBody bodyNode
                            |> andThen (\_ -> escapeCheck ctx range skolems surface preKeys)
                            |> andThen (\_ -> unmarkSkolems skolems)
                    )

        _ ->
            checkAgainst ctx range expected bodyNode


isForall : Type -> Bool
isForall t =
    case t of
        TForall _ _ ->
            True

        _ ->
            False


{-| The base record's field, when that field IS or CONTAINS a nested `type`
binder: the `(fieldType, remainder)` pair the update seat needs. `Nothing`
means "take the ordinary path" (the field is absent, the record is not known,
or its type is a monotype).
-}
polyFieldOf : Label -> Type -> Maybe ( Type, Row )
polyFieldOf label t =
    case t of
        TRecord row ->
            case restrictField label row of
                Just ( ft, remainder ) ->
                    -- A3f U3 — `containsForall`, NOT `isForall`, the same
                    -- dispatch U1 made at the record-LITERAL seat: a field whose
                    -- type merely CONTAINS a binder (the functor's package shape
                    -- `{ m : S }`, S a record of polytyped fields) has to reach
                    -- the update seat's CHECK too. Under `isForall` such a field
                    -- fell to infer-then-unify and the unifier refused its
                    -- value by name (`a polymorphic type may not be unified`,
                    -- MEASURED: examples/research/a3f-functors/RefuseUpdate.elm).
                    if containsForall ft then
                        Just ( ft, remainder )

                    else
                        Nothing

                Nothing ->
                    Nothing

        _ ->
            Nothing


{-| The non-lambda argument: infer it, and if the result is ITSELF a polytype,
instantiate it flexibly before unifying (`use poly`, or a rank-2 parameter
passed along: `∀b. b -> b ⊑ ∀a. a -> a` is an instantiation, not a unification
of two polytypes — the unifier refuses the latter by name).
-}
checkInferredArg : Ctx -> Range -> Type -> Node Expression -> M ()
checkInferredArg ctx range expected argNode =
    inferExpr ctx argNode
        |> andThen
            (\at ->
                let* zat = zonkM at in
                case zat of
                    TForall qs2 body2 ->
                        instantiateUse qs2 body2
                            |> andThen (\inst -> unifyUseM range inst expected)

                    _ ->
                        unifyUseM range zat expected
            )


{-| THE ESCAPE CHECK (§8-iii). A skolem is an ARGUMENT-LOCAL universal, so it
must appear in none of:

  - the application's RESULT (the callee arrow's codomain);
  - the zonked value of every substitution entry whose KEY pre-dates the check —
    an outer variable that now HOLDS a skolem would let the argument's type
    variable outlive the argument, and the failure would surface later, in
    someone else's error message;
  - the zonked type of every variable IN SCOPE (`ctx.locals` and the unit's
    top-level seeds): the second half of the same rule, and the half that
    catches an outer variable that was UNBOUND at the snapshot and only became a
    substitution key during the check.

WHY THE SCOPE HALF CAN SKIP `ctx.envFree` (the merged environment's own free
variables): every variable it can name is either QUANTIFIED already — imported
schemes are closed (`Env.freeVarsOfScheme` drops their quantifiers) and builtins
carry no open `monoScheme` — or RIGID, or `FAppendable`, and an appendable
variable refuses a `KType` skolem through the unifier's `FlexConflict` check
rather than binding it. A variable that is not quantified but IS a substitution
key already at the snapshot is covered by the `preKeys` walk, which is taken
before the check. So `ctx.envFree` adds no reachable surface; it stays out for
the performance reason `scopeFreeVars` records (Infer.elm:836-843).

`Rep.occurs` is the test, so a skolem that shares an id with an unrelated
annotation's nested binder is not miscounted (the capture guard).
-}
escapeCheck : Ctx -> Range -> List VarId -> Type -> List Int -> M ()
escapeCheck ctx range skolems resultType preKeys state =
    let
        subst =
            state.uni.subst

        mentions t =
            List.any (\v -> Rep.occurs v (Rep.zonk subst t)) skolems

        leakedEntry key =
            case Dict.get key subst of
                Just val ->
                    mentions val

                Nothing ->
                    False

        scopeSchemes =
            List.map Tuple.second ctx.locals ++ Dict.values ctx.top

        leakedScope =
            List.any
                (\scheme ->
                    List.any (\v -> mentions (TVar v)) (Env.freeVarsOfScheme scheme)
                )
                scopeSchemes
    in
    if mentions resultType || List.any leakedEntry preKeys || leakedScope then
        Err (skolemEscapeError range)

    else
        Ok ( (), state )


{-| THE ESCAPE CHECK's refusal (rank-2 A2; A2b U2 generalized its wording to
every checked position — a rank-2 argument, a record field, a clause result).
BOTH strings are pinned: the SUMMARY names the general rule, the DETAIL keeps
the argument-position sentence the pre-existing rows match verbatim.
-}
skolemEscapeError : Range -> TypeError
skolemEscapeError range =
    Error.atRange range
        "the polymorphic binder's type variable escapes its position"
        ("the polymorphic argument's type variable escapes its argument: the value was checked "
            ++ "at a `type`-bound variable, and that variable then reached a type OUTSIDE the "
            ++ "checked position (the application's result, the clause's own type, a record type, "
            ++ "or a variable in scope). A `type`-bound variable is universal for its position "
            ++ "only: pass a LAMBDA (`use (\\x -> x)`) or a value with its own `type a.` "
            ++ "signature, not a monomorphic value that would have to be specialized."
        )


substKeys : M (List Int)
substKeys state =
    Ok ( Dict.keys state.uni.subst, state )


{-| Instantiate a nested binder's variables FRESHLY and FLEXIBLY — the
use-site read of a polytype. `Env.instantiate` is exactly this (a scheme whose
quantifiers are the binder's ids and whose body is the binder's body).
-}
instantiateUse : List VarId -> Type -> M Type
instantiateUse qs body state =
    let
        ( t, uni2 ) =
            Env.instantiatePoly qs body state.uni
    in
    Ok ( t, { state | uni = uni2 } )


skolemiseM : List VarId -> Type -> M ( List VarId, Type )
skolemiseM qs body state =
    let
        ( skolems, t, uni2 ) =
            Env.skolemise qs body state.uni
    in
    Ok ( ( skolems, t ), { state | uni = uni2 } )


unmarkSkolems : List VarId -> M ()
unmarkSkolems skolems state =
    Ok ( (), { state | uni = List.foldl (\v st -> Uni.unmarkRigid v st) state.uni skolems } )


inferAppend : Ctx -> Range -> Node Expression -> Node Expression -> M Type
inferAppend ctx range left right =
    let* a = fresh KType FAppendable in
    let* lt = inferExpr ctx left in
    let* rt = inferExpr ctx right in
    unifyM range lt (TVar a)
        |> andThen
            (\_ ->
                unifyM range rt (TVar a)
                    |> andThen
                        (\_ ->
                            recordAppend { var = a, range = range, left = left, right = right }
                                |> map (\_ -> TVar a)
                        )
            )


{-| Is this application the magic `Label <string-literal>` surface — the label
TERM (G&J §6.2's `Label l`)? The literal's type is `Label "x"`, the index being
the literal ITSELF: tied by construction, no solver (Osier's answer to GHC's
`KnownSymbol` / Scala's `ValueOf`).

`ctx.labelBuiltin` is the SHADOWING half: when the module declares a
constructor named `Label` (`type T = Label String`), the name is the user's and
this returns `Nothing`, so `Label "x"` types as an ordinary application of that
constructor. MEASURED before the guard: one constructor had two meanings by
literal-vs-variable (`case Label "x" of Label s -> s` failed `cannot unify P2o.T
with Label x` while `Label s` compiled), and the phase-2 rewrite turned the
value into a bare String.

Returns the label's name, so the application arm needs no second shape test: the
shape test IS the extraction (A7b had a separate `inferLabelLiteral` whose
"expects a string literal" arm no input could reach).
-}
labelLiteralName : Ctx -> Node Expression -> List (Node Expression) -> Maybe String
labelLiteralName ctx head args =
    if ctx.labelBuiltin then
        case ( Node.value head, args ) of
            ( FunctionOrValue [] "Label", [ Node _ (Literal name) ] ) ->
                Just name

            _ ->
                Nothing

    else
        Nothing


{-| Is this application the magic `Record.remove <lit> r` surface?
-}
isRecordRemove : Node Expression -> List (Node Expression) -> Bool
isRecordRemove head args =
    case ( Node.value head, args ) of
        ( FunctionOrValue [ "Record" ] "remove", [ labelNode, _ ] ) ->
            case Node.value labelNode of
                Literal _ ->
                    True

                CharLiteral _ ->
                    True

                _ ->
                    False

        _ ->
            False


inferRecordRemove : Ctx -> Range -> List (Node Expression) -> M Type
inferRecordRemove ctx range args =
    case args of
        [ labelNode, recNode ] ->
            case labelString labelNode of
                Nothing ->
                    fail (Error.atRange range "Record.remove requires a literal field name" "")

                Just l ->
                    let* rt = inferExpr ctx recNode in
                    let* zrt = zonkM rt in
                    case zrt of
                        TRecord row ->
                            case restrictField (LLit l) row of
                                Nothing ->
                                    fail (Error.atNode labelNode ("record does not have field " ++ l) "")

                                Just ( _, remainder ) ->
                                    ok (TRecord remainder)

                        _ ->
                            fail (Error.atNode recNode "Record.remove expects a record" "")

        _ ->
            fail (Error.atRange range "Record.remove expects a field and a record" "")


labelString : Node Expression -> Maybe String
labelString (Node _ e) =
    case e of
        Literal s ->
            Just s

        CharLiteral c ->
            Just (ByteString.fromChar c)

        _ ->
            Nothing


{-| Infer a record update/insertion's setters sequentially.  An `InsertionValue`
RHS is a free extension (may duplicate); any other RHS is an update
(restrict+extend: the label MUST already exist).
-}
inferSetters : Ctx -> Type -> List (Node RecordSetter) -> M Type
inferSetters ctx baseType setters =
    case setters of
        [] ->
            ok baseType

        setter :: rest ->
            let* newBase = inferSetter ctx baseType setter in
            inferSetters ctx newBase rest


inferSetter : Ctx -> Type -> Node RecordSetter -> M Type
inferSetter ctx baseType (Node r ( fieldNode, valNode )) =
    let
        f =
            nodeString fieldNode
    in
    case Node.value valNode of
        InsertionValue inner ->
            let* tv = inferExpr ctx inner in
            let* zb = zonkM baseType in
            -- INSERTION is shape-CHANGING: under a branch's
            -- row refinement the inserted label would extend
            -- the refined row beyond what the equation (and
            -- the branch-local discharge discipline) license.
            -- The store must NOT be consulted (the conjecture's
            -- boundary case): reject explicitly.
            let* maybe = refinedTailVarM zb in
            case maybe of
                Just a ->
                    fail (Error.atNode fieldNode
                        ("insertion under rigid row refinement: cannot insert "
                            ++ f
                            ++ " while "
                            ++ Rep.pretty (TVar a)
                            ++ " is refined by this branch"
                        )
                        ""
                    )

                Nothing ->
                    let* row = ensureRecordForInsert r zb in
                    -- INSERTION IS NOT A DUPLICATE DOOR (ledger #550): the free
                    -- extension appends, so inserting a label the base ALREADY
                    -- carries leaves the old pair unreachable behind the new
                    -- one — `{ base | x <- 9 }` on a base with `x` builds a row
                    -- with two `x`s, the second read of it dies in the word arm
                    -- (`(Record.remove "x" r).x` -> "element base of a word that
                    -- is neither a fixnum nor a heap object"), and nothing was
                    -- said at compile time. Overwriting is the update setter's
                    -- job (`{ r | x = v }` below); this refusal is the same one
                    -- the literal and pattern seats raise.
                    if List.any (\( l, _ ) -> l == LLit f) row.fields then
                        fail (duplicateFieldError (Node.range fieldNode) f)

                    else
                        ok (TRecord { fields = ( LLit f, tv ) :: row.fields, tail = row.tail })

        _ ->
            -- A2b U2 — THE UPDATE SEAT, taken BEFORE the value is inferred: the
            -- base's field is a nested `type` binder, so the value is CHECKED
            -- against the skolemised field type (the record type is the escape
            -- surface) instead of inferred and unified. The peek is read-only;
            -- every other shape takes the pre-existing path VERBATIM, whose
            -- order (value first, then the base zonk) is load-bearing: a value
            -- like `p.y * k` EXTENDS an unbound base row through its access, so
            -- the row must not be snapshotted before the value is inferred.
            let* zbPeek = zonkM baseType in
            case polyFieldOf (LLit f) zbPeek of
                Just ( fieldType, remainder ) ->
                    case fieldType of
                        TForall qs body ->
                            checkFieldAgainst ctx r zbPeek qs body valNode
                                |> map
                                    (\_ ->
                                        TRecord { fields = ( LLit f, fieldType ) :: remainder.fields, tail = remainder.tail }
                                    )

                        _ ->
                            -- A3f U3 — a field type that CONTAINS a binder
                            -- without being one (the package shape): CHECK the
                            -- value against the field type, so a record literal
                            -- re-enters `checkRecordAgainst` one level down and
                            -- each binder inside meets its own
                            -- `checkFieldAgainst` (skolemise → check → escape
                            -- against the IMMEDIATE enclosing record type →
                            -- unmark). There is no binder at THIS level, so no
                            -- skolem is created and no escape surface is owed —
                            -- the same shape as `checkRecordFields`'s arm.
                            checkAgainst ctx r fieldType valNode
                                |> map
                                    (\_ ->
                                        TRecord { fields = ( LLit f, fieldType ) :: remainder.fields, tail = remainder.tail }
                                    )

                Nothing ->
                    let* tv = inferExpr ctx valNode in
                    let* zb = zonkM baseType in
                    case zb of
                        TRecord row ->
                            case restrictField (LLit f) row of
                                Nothing ->
                                    -- R-UPD discharge: the label may
                                    -- be present only through the
                                    -- branch's refinement equation;
                                    -- zonk through it ONCE (no
                                    -- binding) and update in place
                                    -- on the discharged shape.
                                    dischargeSetterM fieldNode r f row tv

                                Just ( oldT, remainder ) ->
                                    unifyM r tv oldT
                                        |> map (\_ -> TRecord { fields = ( LLit f, tv ) :: remainder.fields, tail = remainder.tail })

                        -- An unbound base variable is constrained to
                        -- carry the field (Elm's own behavior for
                        -- `{ p | x = v }` with a fresh `p`).
                        TVar v ->
                            let* tf = fresh KType FNone in
                            let* beta = fresh KRow FNone in
                            unifyM r (TVar v) (TRecord { fields = [ ( LLit f, TVar tf ) ], tail = RVar beta })
                                |> andThen
                                    (\_ ->
                                        unifyM r tv (TVar tf)
                                            |> map (\_ -> TRecord { fields = [ ( LLit f, tv ) ], tail = RVar beta })
                                    )

                        _ ->
                            fail (Error.atNode valNode "expected a record for update" "")


{-| The update-setter discharge: `restrictField` failed on the KNOWN fields,
but the branch's store may explain the base's rigid tail as exposing `f`.
Zonk through ONE matching equation and update in place on the discharged
shape (shape-preserving: same domain, the equation licenses reading it).
Still fails when no equation exposes `f`.
-}
dischargeSetterM : Node String -> Range -> String -> Row -> Type -> M Type
dischargeSetterM fieldNode r f row tv state =
    let
        missing =
            fail (Error.atNode fieldNode ("record does not have field " ++ f) "") state
    in
    case rowTailVar row of
        Just a ->
            case Uni.dischargeRow state.uni a (LLit f) of
                Just ( oldT, remainder ) ->
                    case unifyM r tv oldT state of
                        Err err ->
                            Err err

                        Ok ( (), state2 ) ->
                            Ok ( TRecord { fields = ( LLit f, tv ) :: row.fields ++ remainder.fields, tail = remainder.tail }, state2 )

                Nothing ->
                    missing

        Nothing ->
            missing


{-| The row tail variable of a record, if it is a variable at all.
-}
rowTailVar : Row -> Maybe VarId
rowTailVar row =
    case row.tail of
        RVar a ->
            Just a

        REmpty ->
            Nothing


{-| Does this (zonked) base type mention a row tail that the CURRENT branch
refines? Used by the insertion rejection.
-}
refinedTailVarM : Type -> M (Maybe VarId)
refinedTailVarM zb state =
    case zb of
        TRecord row ->
            case rowTailVar row of
                Just a ->
                    if List.any (\eq -> eq.target.id == a.id) state.uni.eqs then
                        Ok ( Just a, state )

                    else
                        Ok ( Nothing, state )

                Nothing ->
                    Ok ( Nothing, state )

        _ ->
            Ok ( Nothing, state )


{-| Ensure a base is a record for INSERTION; an unbound type variable becomes
an open empty record (`{ | beta }`), a concrete record passes through.
-}
ensureRecordForInsert : Range -> Type -> M Row
ensureRecordForInsert range t =
    case t of
        TRecord row ->
            ok row

        TVar v ->
            let* beta = fresh KRow FNone in
            let
                emptyRecord =
                    TRecord { fields = [], tail = RVar beta }
            in
            unifyM range (TVar v) emptyRecord
                |> map (\_ -> { fields = [], tail = RVar beta })

        _ ->
            fail (Error.atRange range "expected a record for insertion" "")


{-| The paper's `restrict`: remove the FIRST concrete occurrence of `l`,
returning its type and the remainder row (inner duplicates are kept).
`Nothing` means `l` is not a concrete field (scoped labels forbid removing an
unknown/tail-only field).
-}
restrictField : Label -> Row -> Maybe ( Type, Row )
restrictField l row =
    case row.fields of
        [] ->
            Nothing

        ( l2, t ) :: rest ->
            if l2 == l then
                Just ( t, { fields = rest, tail = row.tail } )

            else
                restrictField l { fields = rest, tail = row.tail }
                    |> Maybe.map
                        (\( ft, remainder ) ->
                            ( ft, { fields = ( l2, t ) :: remainder.fields, tail = remainder.tail } )
                        )


setterField : Node RecordSetter -> Node String
setterField (Node _ ( f, _ )) =
    f


setterValue : Node RecordSetter -> Node Expression
setterValue (Node _ ( _, v )) =
    v



-- ======================= LET =======================


inferLet : Ctx -> List (Node LetDeclaration) -> M Ctx
inferLet ctx decls =
    case decls of
        [] ->
            ok ctx

        d :: rest ->
            let* ctx2 = inferLetDecl ctx d in
            inferLet ctx2 rest


inferLetDecl : Ctx -> Node LetDeclaration -> M Ctx
inferLetDecl ctx (Node _ decl) =
    case decl of
        LetFunction fn ->
            inferLetFunction ctx fn
                |> map (\scheme -> { ctx | locals = ( fnName fn, scheme ) :: ctx.locals })

        LetDestructuring patNode eNode ->
            let* et = inferExpr ctx eNode in
            inferPattern False ctx patNode
                |> andThen
                    (\( binds, pt ) ->
                        unifyM (Node.range patNode) pt et
                            |> andThen
                                (\_ state ->
                                    generalizeBinds (Node.range patNode) (generalizationRigid ctx state) binds state
                                        |> Result.map (\( gens, state2 ) -> ( { ctx | locals = gens ++ ctx.locals }, state2 ))
                                )
                    )

inferLetFunction : Ctx -> Function -> M Scheme
inferLetFunction ctx fn =
    let
        impl =
            Node.value fn.declaration
    in
    case letSignatureType ctx fn of
        Just annotatedType ->
            inferAnnotatedLet ctx fn impl annotatedType

        Nothing ->
            inferPatterns False ctx impl.arguments
                |> andThen (\( argTypes, binds ) ->
                    inferExpr { ctx | locals = binds ++ ctx.locals } impl.expression
                        |> andThen
                            (\bt ->
                                zonkM (List.foldr TFun bt argTypes)
                                    |> andThen
                                        (\zt ->
                                            -- A2b U3 — THE F0 TWIN at `let`: a body whose
                                            -- inferred type IS a nested `type` binder would be
                                            -- generalized into a first-class POLYTYPE value, a
                                            -- shape with no rule behind it. Refused BY NAME,
                                            -- before the scheme is stored.
                                            noPolytypeGeneralization (Node.range impl.name) zt
                                                |> andThen
                                                    (\_ ->
                                                        -- S2/M0b: record the let-function's own binder
                                                        -- (its NAME node) at the type the checker just
                                                        -- computed for it. Additive: the returned
                                                        -- scheme is unchanged.
                                                        recordNode (Node.range impl.name) zt
                                                            |> andThen
                                                                (\_ state2 ->
                                                                    Ok ( generalizeLet (generalizationRigid ctx state2) zt, state2 )
                                                                )
                                                    )
                                        )
                            )
                )


{-| The `let` signature this binding has, CONVERTED, when the annotation SPELLS
a nested `type` binder (`Env.letSignatureTypes` collects exactly those, keyed by
the annotation's own range). Every other `let` signature stays ignored, the
pre-existing behaviour.
-}
letSignatureType : Ctx -> Function -> Maybe Type
letSignatureType ctx fn =
    case fn.signature of
        Just (Node _ sig) ->
            lookupRangeType (Node.range sig.typeAnnotation) ctx.letTypes

        Nothing ->
            Nothing


lookupRangeType : Range -> List ( Range, Type ) -> Maybe Type
lookupRangeType range entries =
    case entries of
        [] ->
            Nothing

        ( r, t ) :: rest ->
            if r == range then
                Just t

            else
                lookupRangeType range rest


{-| A2b U3 — THE LET SEAT (plan §3c/§4). An annotated `let` function whose
signature SPELLS a nested `type` binder is CHECKED, not dropped:

  1. the annotation is CONVERTED (by `Env.letSignatureTypes`) and FRESHENED into
     this clause's variable space (`instantiatePartial`), so its generic ids
     cannot collide with the unifier's own;
  2. its top-level binder, if any, is SKOLEMISED (`Env.skolemise`: fresh rigid
     ids, never one of the binder's own);
  3. the arguments meet the annotation's arrow DOMAINS and the body is checked
     against the codomain — a codomain that itself CONTAINS a binder takes the
     result seat (`checkResultAgainst`), so a nested binder is checked, never
     inferred;
  4. THE ESCAPE CHECK, with THE LET-BOUND SCHEME'S BODY as the result surface
     (plan §4): a skolem reaching the annotation would be a polytype leaking
     into a binding, the F0 shape;
  5. un-mark the skolems;
  6. THE NOT-TOO-GENERAL RE-CHECK (`letAnnotationNotTooGeneral`), the top-level
     clause tail's `annotationNotTooGeneral` replicated here: the annotation's
     FREE generics are freshened FLEXIBLY by step 1, so the body check can BIND
     one, and the scheme stored below is the annotation.

The binding's scheme is the ANNOTATION (quantifiers = its free variables), never
whatever the body inferred: that is what makes the binding usable at two types,
and it is the whole difference from the pre-existing behaviour, where
`inferLetFunction` never read `fn.signature` and the RHS was inferred and
let-generalized instead.
-}
inferAnnotatedLet : Ctx -> Function -> Expression.FunctionImplementation -> Type -> M Scheme
inferAnnotatedLet ctx fn impl annotatedType =
    let
        range =
            Node.range fn.declaration

        -- The re-check's refusal names the ANNOTATION, the thing the definition
        -- over-promises about (the top-level one names the declaration, whose
        -- range there starts at the signature; a `let`'s starts at the RHS).
        annotRange =
            case fn.signature of
                Just (Node _ sig) ->
                    Node.range sig.typeAnnotation

                Nothing ->
                    range

        scheme =
            { quantifiers = Env.freeVars annotatedType, body = annotatedType, bound = [] }
    in
    instantiatePartial ctx.env range scheme
        |> andThen
            (\expected ->
                let* preKeys = substKeys in
                case expected of
                    TForall qs body ->
                        skolemiseM qs body
                            |> andThen
                                (\( skolems, skBody ) ->
                                    checkLetBodyAgainst ctx range impl skBody annotatedType
                                        |> andThen (\_ -> escapeCheck ctx range skolems annotatedType preKeys)
                                        |> andThen (\_ -> unmarkSkolems skolems)
                                )
                            |> andThen (\_ -> letAnnotationNotTooGeneral ctx annotRange scheme expected)
                            |> map (\_ -> scheme)

                    _ ->
                        checkLetBodyAgainst ctx range impl expected annotatedType
                            |> andThen (\_ -> letAnnotationNotTooGeneral ctx annotRange scheme expected)
                            |> map (\_ -> scheme)
            )


{-| A2b U3-FIX — THE "ANNOTATION IS TOO GENERAL" RE-CHECK ON THE LET PATH.

`instantiatePartial` freshens the annotation's FREE generics FLEXIBLY (only a
binder's own variables are skolemised), so the RHS check may BIND one — and the
scheme this seat stores IS the annotation. A binding that specialized a generic
the annotation promises to keep general therefore makes the stored scheme a lie:
`let f : (type a. a -> b) -> b; f = \g -> 3` compiled and answered `3` for a
`main : String`, because the call site instantiates `b` at its own choice. The
top level has refused exactly this shape since OPTION-B soundness
(`annotationNotTooGeneral`, the clause tail); a `let` annotation is a
DECLARATION too, so the same check runs here, before the scheme is stored.

`fullType` is the FRESHENED ANNOTATION after the check (zonked), not the body's
inferred type: the body was CHECKED against this type, so every specialization
it forced is exactly a binding of one of these fresh variables, and keeping the
annotation's own shape is what makes the shapes that are legal ONLY at a `let`
checkable — a `type` binder at the annotation's top is a legal `let` position
(`a2b_letpos`) and an ILLEGAL top-level one, so the top level never sees it.

`typeFixes` is empty: that exemption pins CLOSED holes, and this seat does not
close holes (there is no `closeTypeHoles` on this path), so a hole here is an
ordinary generic of the scheme.
-}
letAnnotationNotTooGeneral : Ctx -> Range -> Scheme -> Type -> M ()
letAnnotationNotTooGeneral ctx range scheme expected =
    zonkM expected
        |> andThen (\zexp -> annotationNotTooGeneral ctx.env range [] [] scheme zexp)


{-| The let seat's body check: the annotation's arrow spine peels by the number
of the binding's own arguments (a lambda-shaped `f x = ...`), the patterns meet
the domains, and the body is checked against the codomain — through the RESULT
seat when the codomain contains a binder, and by the ordinary infer-then-unify
step otherwise. `surface` is the whole annotation: the escape check's result
surface (plan §4).
-}
checkLetBodyAgainst : Ctx -> Range -> Expression.FunctionImplementation -> Type -> Type -> M ()
checkLetBodyAgainst ctx range impl expected surface =
    peelArity range expected (List.length impl.arguments)
        |> andThen
            (\( domains, codomain ) ->
                inferPatterns False ctx impl.arguments
                    |> andThen
                        (\( argTypes, binds ) ->
                            unifyEach range argTypes domains
                                |> andThen
                                    (\_ ->
                                        let
                                            ctx2 =
                                                { ctx | locals = binds ++ ctx.locals }
                                        in
                                        zonkM codomain
                                            |> andThen
                                                (\zcod ->
                                                    if containsForall zcod then
                                                        checkResultAgainst ctx2 range surface zcod impl.expression

                                                    else
                                                        inferExpr ctx2 impl.expression
                                                            |> andThen (\bt -> unifyUseM range bt codomain)
                                                )
                                    )
                        )
            )


{-| Generalize a list of destructuring binds.  Each bind's body is ZONKED first:
a pattern variable bound to a CLOSED type (e.g. `let y = h x` with a concrete
record result) would otherwise still look like a free `TVar` (bound in the
substitution) to `freeVars`, get quantified, and re-instantiate to a FRESH var —
losing the concrete record and making a later `{ y | f = ... }` update fail with
"record does not have field f".  Zonking first turns such a body into the closed
record, whose free-variable set is empty, so nothing is quantified.
-}
generalizeBinds : Range -> List Int -> List ( String, Scheme ) -> M (List ( String, Scheme ))
generalizeBinds range rigid binds =
    case binds of
        [] ->
            ok []

        ( n, s ) :: rest ->
            let* zt = zonkM s.body in
            noPolytypeGeneralization range zt
                |> andThen
                    (\_ ->
                        generalizeBinds range rigid rest
                            |> map (\gens -> ( n, generalizeLet rigid zt ) :: gens)
                    )


{-| A2b U3 — THE F0 TWIN AT GENERALIZATION. A binding whose inferred type IS a
nested `type` binder would be generalized into a first-class POLYTYPE value,
which this checker has no rule for: a polytype is CHECKED at a position (an
argument, a record field, a result, a `let` annotation) and never stored as a
value to be read at its own type. That is F0's shape at `let` — a universal
carried into a scope that generalizes it — and `generalizationRigid` is the
other half of the same fix (the variables rigid while a body is checked must not
be quantified either). Only an ANNOTATED `let` signature — A2b U3's seat, which
checks the RHS against the skolemised annotation — may bind a polytype.

THE TEST IS `isForall`, NOT `containsForall`: a value whose type merely HAS a
polytyped FIELD (`let r2 = { r | g = \x -> x }`, `let p = mk 1`) is an ordinary
value whose field is read and instantiated per use, which is exactly what U2's
seats support — MEASURED: the wider test refused the landed `a2b_fieldupdate`
positive. A first-class polytype VALUE is the shape with no rule behind it.
-}
noPolytypeGeneralization : Range -> Type -> M ()
noPolytypeGeneralization range t =
    if isForall t then
        fail (forallGeneralizeError range)

    else
        ok ()


forallGeneralizeError : Range -> TypeError
forallGeneralizeError range =
    Error.atRange range
        "a binding may not be let-generalized to a polytype"
        ("the inferred type of this binding IS a nested `type <names> .` binder, so the binding "
            ++ "would be a first-class POLYTYPE value, and a polytype is CHECKED at a position (an "
            ++ "argument, a record field, a result, or a `let` annotation) rather than stored as a "
            ++ "value. Apply it where it is read (`mk.g 1`), or give the binding its own `type a.` "
            ++ "signature (`f : (type a. a -> a)`), which the checker CHECKS."
        )


{-| Let-generalization: quantify the free variables of `t` that are not rigid
in the enclosing environment AND are not `appendable` (the zonk exception — an
`appendable` variable stays shared so it can be resolved at the enclosing
declaration's end-of-declaration zonk).
-}
generalizeLet : List Int -> Type -> Scheme
generalizeLet rigid t =
    { quantifiers =
        Env.freeVars t
            |> List.filter (\v -> not (List.member v.id rigid) && v.flex /= FAppendable)
    , body = t
    , bound = []
    }


{-| The variables let-generalization must NOT quantify: the enclosing scope's
free variables PLUS every variable RIGID in the unifier PLUS every variable a
branch-local equation is currently refining.

THE RIGID SET IS FINDING F0's OTHER HALF: a `type a.` binder is instantiated
rigid while its body is checked (`Env.instantiatePartial`), and a rigid
variable is universally quantified in an ENCLOSING scope — quantifying it in a
`let` re-instantiates a fresh copy at each use, so `use : type a. a -> String`
with `let y = x in String.fromInt (y + 0) ++ "|" ++ y` compiled and printed
pointer garbage (native `"7|7"`/`"2|94909591433569"`). The scope list alone
cannot see it: the parameter's scheme body is `TVar v` and `v`'s substitution
image IS the rigid variable (`scopeFreeVars` zonks to close that gap, this set
closes it for any variable the unifier holds rigid, alias or no alias).

The equation's TAIL is the crucial one: it is a FLEXIBLE variable that is a
proper sub-row of the equation's rigid head, so quantifying it in a `let` would
let the binding be re-instantiated at the head's row and the tail escape its
branch — the `escapeViaTail` check sees only the direct tail, so the laundered
(fresh) variable slips past it (the let-laundering counterexample). Heads and
refined targets are included too (harmless: heads are signature skolems already
in the rigid set; targets are the KType equation subjects).
-}
generalizationRigid : Ctx -> InferState -> List Int
generalizationRigid ctx state =
    dedupeInts
        (List.map .id (scopeFreeVars state.uni.subst ctx)
            ++ Set.toList state.uni.rigid
            ++ state.refinedTargets
            ++ List.concatMap (\( h, t ) -> [ h, t ]) state.refinedTails
            -- The KType equation BODIES' free variables (the determined field
            -- vars): a `let` inside the branch must not generalize them, or the
            -- binding launders the field var away from the equation and the
            -- occurs check can no longer see `a ~ List a_field` reach `List a`.
            -- This is the KType mirror of the row-tail laundering guard above.
            ++ List.concatMap (\( _, body ) -> List.map .id (Env.freeVars body)) state.refinedTypeEqs
        )



-- ======================= CASE =======================


inferCaseClause : Ctx -> Type -> Type -> Type -> Case -> M Type
inferCaseClause ctx scrutinee0 scrutineeType resultType ( patNode, bodyNode ) =
    -- BRANCH-LOCAL REFINEMENT: unify the pattern type against the scrutinee in
    -- BRANCH mode (would-be rigid bindings become delayed equations on the
    -- store), infer the body with those equations visible (the discharge sites
    -- consult them), then roll the store back to the pre-branch snapshot so
    -- nothing global binds — each case branch refines only itself.
    --
    -- The snapshot is taken BEFORE pattern inference: a NESTED constructor's
    -- sub-pattern unification now also runs in branch mode (see `peelCtor`), so
    -- the equations it pushes are captured by this same snapshot and dropped at
    -- branch end — a nested `Then prev Unlock` refines the outer ctor's
    -- existential branch-locally, exactly like the top-level unify below.
    --
    -- WITNESS REFINEMENT AT VARIABLE USES (the `a` of a rigid index, e.g.
    -- `Witness a`): a signature index variable that this branch's pattern
    -- RESULT fixes to a NON-VARIABLE type (WInt -> a ~ Int) is LIFTED to rigid
    -- for the branch's duration (and restored after), so the equation
    -- `a ~ Int` is CAPTURED by the branch unify below instead of binding `a`
    -- globally through the global path — sibling branches may then fix `a`
    -- differently. The lift is targeted: only variables free in the scrutinee
    -- type that the ctor result equates to a concrete (non-variable) type are
    -- lifted, and only inside this branch.
    let* snapshot = snapshotEqsM in
    inferPattern True ctx patNode
        |> andThen
            (\( binds, pt ) ->
                let* branchExistentials = branchExistentialsM in
                let* lifted = liftRefinedIndicesM scrutinee0 pt in
                unifyBranchM (Node.range patNode) pt scrutineeType
                    |> andThen
                        (\_ ->
                            let* postPatternUni = captureUniM in
                            withAmbientM snapshot (inferExpr { ctx | locals = binds ++ ctx.locals } bodyNode)
                                |> andThen
                                    (\bt ->
                                        unifyResultM postPatternUni (Node.range bodyNode) bt resultType
                                            |> andThen (\_ -> restoreEqsM snapshot)
                                            |> andThen (\_ -> unliftRigidM lifted)
                                            |> andThen (\_ -> restoreExistentialsM branchExistentials)
                                            |> andThen (\_ -> zonkM pt)
                                    )
                        )
            )


{-| The branch's own constructor-introduced existentials: the ids recorded by
`resolveCtorType` while inferring THIS branch's pattern (the pending list
carries them once the pattern is inferred; a pattern without ctor existentials
records nothing new).
-}
branchExistentialsM : M (List Int)
branchExistentialsM state =
    Ok ( state.existentials, state )


{-| Collect (variable, non-variable) pairs from two ctor-shaped types' parallel
argument lists: a type variable on one side and a concrete type on the other is
a potential index refinement (`Witness a` vs `Witness Int` gives `(a, Int)`).
Top-level (not a local `let`) because the self-hosted checker does not resolve
LOCAL recursive bindings — and this one recurses on nested `TCon` arguments.
-}
argPairs : Type -> Type -> List ( Type, Type )
argPairs t1 t2 =
    case ( t1, t2 ) of
        ( TCon n1 a1, TCon n2 a2 ) ->
            if n1 == n2 then
                List.concatMap (\( x, y ) -> argPairs x y) (List.map2 Tuple.pair a1 a2)

            else
                []

        _ ->
            if isVarType t1 then
                [ ( t1, t2 ) ]

            else if isVarType t2 then
                [ ( t2, t1 ) ]

            else
                []


isVarType : Type -> Bool
isVarType t =
    case t of
        TVar _ ->
            True

        _ ->
            False


{-| The scrutinee type's free variables that the pattern's ctor RESULT fixes
to a non-variable type: e.g. scrutinee `Witness a` with pattern `WInt` (ctor
result `Witness Int`) equates `a ~ Int`. Only these are lifted to rigid —
the targeted set for the branch scope. Returns the lifted ids (for restore).

`scrutinee0` is the scrutinee ZONKED AT CASE START (before any branch's
pattern inference), NOT re-zonked per branch. That is the whole point: an
earlier branch's pattern unification may bind a PATTERN-INTRODUCED variable
into the scrutinee (`x := Maybe c1` from the `Nothing` arm), which the
per-branch zonk would then mistake for a signature index. Lifting such a
variable captures `c1 ~ (a,b)` as a dropped equation, leaving the scrutinee
`Maybe c1` dangling and every `Just (a,b)` arm reported non-exhaustive.
The case-start snapshot has no pattern-introduced variables in it, so only
the enclosing signature's index variables are liftable.
-}
liftRefinedIndicesM : Type -> Type -> M (List Int)
liftRefinedIndicesM scrutinee0 pt state =
    case scrutinee0 of
        TVar _ ->
            -- BARE-variable scrutinee (an unsignatured lambda/case scrutinee
            -- whose type is still a fresh variable): there is NO enclosing
            -- signature index to protect. Lifting the var and then dropping
            -- its branch equation would leave it UNBOUND at branch end, so the
            -- function over-generalises to `forall a. a -> r` (the CE-2
            -- counterexample: `f x = case x of A -> 1` then `f B` compiles
            -- clean and crashes), and `requireExhaustive`'s `mostResolved`
            -- fallback would then concretise to the single arm's index and
            -- wrongly refute the siblings. Leave the var FLEXIBLE: the pattern
            -- unify below binds it globally (`f : Tag Int -> r`), and the
            -- exhaustiveness check sees the concrete index.
            Ok ( [], state )

        zScrutinee ->
            let
                scrutineeVars =
                    -- ONLY variables free in the (case-start-zonked) SCRUTINEE
                    -- type are liftable: they are the enclosing signature's index
                    -- variables (w1's `Witness a`), whose branch-local refinement
                    -- must not bind globally. A PATTERN-fresh variable (the ctor
                    -- scheme's own instantiation, e.g. `Just exponent`'s `a` under
                    -- a CONCRETE scrutinee `Maybe Int`) is NOT lifted — it must
                    -- stay flexible and bind normally, because rigidifying it
                    -- would turn every later `number`/`comparable` unification
                    -- against it into a FlexConflict (the constraint discipline
                    -- for genuine skolems, wrong for an ordinary ADT payload).
                    Env.freeVars zScrutinee
            in
            case argPairs zScrutinee (Rep.zonk state.uni.subst pt) of
                [] ->
                    Ok ( [], state )

                pairs ->
                    let
                        liftOne scrutVar bound acc =
                            case ( scrutVar, bound ) of
                                ( TVar v, _ ) ->
                                    if
                                        v.flex == FNone
                                            && not (Uni.isRigid state.uni v)
                                            -- The var must be the SIGNATURE's index
                                            -- (free in the scrutinee), not the
                                            -- pattern's fresh instantiation.
                                            && memberById v.id scrutineeVars
                                    then
                                        v.id :: acc

                                    else
                                        acc

                                _ ->
                                    acc

                        lifted =
                            List.foldl (\( x, y ) acc -> if isVarType y then acc else liftOne x y acc) [] pairs
                    in
                    -- Mark lifted ids rigid and remember them for restore. The
                    -- branch unify below then CAPTURES their binding as an equation
                    -- (branch mode) instead of binding through the global path.
                    Ok
                        ( lifted
                        , { state
                            | uni =
                                List.foldl (\id_ st -> { st | rigid = Set.insert id_ st.rigid })
                                    state.uni
                                    lifted
                          }
                        )


{-| Restore the branch's lifted rigid ids (the witness-refinement scope exit).
-}
unliftRigidM : List Int -> M ()
unliftRigidM lifted state =
    Ok
        ( ()
        , { state | uni = List.foldl (\id_ st -> { st | rigid = Set.remove id_ st.rigid }) state.uni lifted }
        )


{-| Restore the pre-branch existentials list (the branch's constructor
existentials die with the branch).
-}
restoreExistentialsM : List Int -> M ()
restoreExistentialsM previous state =
    Ok ( (), { state | existentials = previous } )


{-| The branch's result unification. If it fails on a RIGID variable that a
branch equation could have explained, the equation was needed OUTSIDE the
branch — the refinement cannot survive the branch boundary: report the
explicit escape error (the calculus's H2 obligation).

R-RESULT-DISCHARGE (classic GADTs): when the branch's equation on `a` is a
TYPE equation (`a ~ Int`, i.e. NOT a row refinement — `TRecord` bodies are row
equations and never discharge here), the equation IS discharged at the branch
result: the branch body is RE-CHECKED against the expected type with `a`
one-way replaced by the equation's body. This is the standard GADT rule — a
branch knowing `a ~ Int` may return an `Int` AT type `a` — and it is a
one-way coercion, never a bind: the equation still dies at branch end.

TWO DOORS reach that re-check. The first is `RigidVar` (a CONCRETE `Int` — or
`.[ n ].` with `n : Int` — meeting the rigid index). The second is
`FlexConflict` (O1): an integer literal's type is a FLEX `number` variable
(`inferExprGo`'s `Integer` arm), so `.[ 1 ].` at a rigid index is `number ~ a`,
which `unifyVarVar` refuses by design. The refusal is the SAME rule that makes
`f : a -> a / f x = x + 1` red, so the fix is NOT to drop it: it is to let the
pair reach the discharge, where the equation's body is substituted for the
rigid index and the flex marker meets a CONCRETE type instead. `bindVar`'s
`propagate` then VALIDATES the marker — `number ~ Int`/`number ~ Float` are
fine, `number ~ String`/`number ~ Bool` still refuse — so a literal's type
becomes exactly the branch's index and nothing is defaulted.
-}
unifyResultM : Uni.State -> Range -> Type -> Type -> M ()
unifyResultM postPattern range t1 t2 state =
    let
        -- Zonk BOTH sides first (same reason as `unifyUseM`): the rigid var
        -- the error names may only appear after resolving the substitution.
        zt1 =
            Rep.zonk state.uni.subst t1

        zt2 =
            Rep.zonk state.uni.subst t2
    in
    case Uni.unify state.uni zt1 zt2 of
        Ok uni2 ->
            if dropIntroduced postPattern state.uni uni2 t1 state.refinedTails state.refinedRowEqs then
                Err (tailEscapeError range)

            else
                case refinedTargetAliasedBy state.uni state.refinedTargets t1 t2 of
                    Just target ->
                        Err (Error.atRange range (Uni.describe (Uni.RigidVar target (Rep.zonk state.uni.subst t1))) "")

                    Nothing ->
                        -- The branch-end occurs check (the equation lifecycle's
                        -- discharge): a pending KType equation whose zonked body
                        -- now contains its target is refuting and must error,
                        -- not be dropped at restoreEqsM unexamined. Covers the
                        -- alias formed in the body or by this result unify (the
                        -- retry path, where the equations are still in scope).
                        case Uni.pendingTypeOccurs uni2 of
                            Just ( target, body ) ->
                                Err (Error.atRange range (Uni.describe (Uni.InfiniteType target body)) "")

                            Nothing ->
                                Ok ( (), { state | uni = uni2 } )

        Err (Uni.RigidVar a t) ->
            if rebuildMatches state a t then
                -- Domain-preserving rebuild: `t` IS the head's refinement
                -- re-built, so the identification is the equation itself.
                -- Accept without binding anything (the rigid head stays
                -- unbound; the equation still dies at branch end).
                Ok ( (), state )

            else
                case Uni.dischargeType state.uni a of
                    Just ( target, body ) ->
                        -- TYPE equation: discharge at the branch result. Re-check
                        -- the branch body against the expected type with `a`
                        -- one-way coerced to the equation's body. A wrong body
                        -- (e.g. String where the equation says Int) still fails —
                        -- this unify, not the escape check, rejects it.
                        --
                        -- Guard: the equation is only usable when its body does
                        -- not depend on the very type being re-checked (a
                        -- refinement `a ~ (a, b)` must not coerce `a` in the
                        -- RESULT: the equation's own `a` is the branch's
                        -- existential, but if the body mentions rigid vars that
                        -- survive in t2's context, the discharge would identify
                        -- two unrelated skolems — refuse and fall through to the
                        -- escape error). Concretely: `body` may not mention `a`
                        -- itself (occurs) — the single-pass replaceVar keeps the
                        -- re-check terminating.
                        --
                        -- The replacement is applied to BOTH sides: the refined
                        -- variable may sit in the BODY's type (t1 — e.g. a branch
                        -- returning an argument `x : a` under `a ~ Int` where
                        -- the expected result mentions the signature's abstract
                        -- `a`) or in the EXPECTED type (t2 — the classic GADT
                        -- shape). Neither direction binds anything.
                        if Rep.occurs target body then
                            Err (escapeOrRigid range state.uni a t)

                        else
                            recheckDischarged postPattern range a target body zt1 zt2 state

                    Nothing ->
                        if List.member a.id state.existentials then
                            -- The rigid variable is this branch's CONSTRUCTOR
                            -- INTRODUCED existential (e.g. `Some w x`'s `a`):
                            -- the payload's type is only known inside the
                            -- branch (through its witness), so it may not
                            -- escape into the result.
                            Err
                                (Error.atRange range
                                    ("escaping existential: the constructor's type variable "
                                        ++ Rep.pretty (TVar a)
                                        ++ " (known in this branch only as "
                                        ++ Rep.pretty t
                                        ++ ") cannot escape the branch that matched it"
                                    )
                                    ""
                                )

                        else if escapesThrough state.uni a then
                            Err
                                (Error.atRange range
                                    ("escaping row equation: the branch's refinement of "
                                        ++ Rep.pretty (TVar a)
                                        ++ " ("
                                        ++ Rep.pretty t
                                        ++ ") is needed to type the result, but a branch equation may not escape its branch"
                                    )
                                    ""
                                )

                        else
                            Err (Error.atRange range (Uni.describe (Uni.RigidVar a t)) "")

        Err (Uni.FlexConflict flex (TVar rigid)) ->
            -- O1, the SECOND door: a FLEX-marked variable (a literal's
            -- `number`) met the branch's rigid index, which `unifyVarVar`
            -- refuses as `FlexConflict` by design. If that rigid variable has a
            -- dischargeable TYPE equation in scope, the same re-check applies:
            -- substitute the equation's body for the index on both sides, and
            -- let `bindVar`/`propagate` decide whether the marker survives.
            case Uni.dischargeType state.uni rigid of
                Just ( target, body ) ->
                    if Rep.occurs target body then
                        Err (Error.atRange range (Uni.describe (Uni.FlexConflict flex (TVar rigid))) "")

                    else
                        recheckDischarged postPattern range rigid target body zt1 zt2 state

                Nothing ->
                    Err (Error.atRange range (Uni.describe (Uni.FlexConflict flex (TVar rigid))) "")

        Err err ->
            Err (Error.atRange range (Uni.describe err) "")


{-| The discharge's RE-CHECK, shared by its two doors (`RigidVar` and, since
O1, `FlexConflict`): replace the equation's target by its body on BOTH sides
(one-way — nothing is bound, the equation still dies at branch end) and unify
again. A nested rigid failure on ANOTHER refined variable (e.g. `Pair`'s
`(a, b)` under a second equation on `b`) recurses once; any other failure —
including a flex marker the body violates (`number ~ String`) — is the result
error, reported in the unifier's own words.
-}
recheckDischarged : Uni.State -> Range -> VarId -> VarId -> Type -> Type -> Type -> M ()
recheckDischarged postPattern range a target body zt1 zt2 state =
    case Uni.unify state.uni (replaceVar target.id body zt1) (replaceVar target.id body zt2) of
        Ok uni2 ->
            Ok ( (), { state | uni = uni2 } )

        Err err2 ->
            -- A nested rigid failure (the replaced type mentions ANOTHER
            -- refined variable, e.g. Pair's `(a, b)` under a second equation on
            -- `b`): recurse once instead of failing.
            case err2 of
                Uni.RigidVar b2 _ ->
                    if b2.id /= a.id then
                        unifyResultM postPattern range (replaceVar target.id body zt1) (replaceVar target.id body zt2) state

                    else
                        Err (Error.atRange range (Uni.describe err2) "")

                _ ->
                    Err (Error.atRange range (Uni.describe err2) "")


escapeOrRigid : Range -> Uni.State -> VarId -> Type -> TypeError
escapeOrRigid range uni a t =
    if escapesThrough uni a then
        Error.atRange range
            ("escaping row equation: the branch's refinement of "
                ++ Rep.pretty (TVar a)
                ++ " ("
                ++ Rep.pretty t
                ++ ") is needed to type the result, but a branch equation may not escape its branch"
            )
            ""

    else
        Error.atRange range (Uni.describe (Uni.RigidVar a t)) ""


{-| One-way variable replacement (the discharge coercion): `t` with every
occurrence of variable `id` replaced by `body`. SINGLE PASS, deliberately NOT
`Rep.zonk` — the equation body may itself mention `a` (e.g. Pair's refinement
`a ~ (a, b)`, where the ctor's `a` is the branch-local existential), and a
fixpoint zonk would loop or capture. The replacement happens in the type the
branch is re-checked against, never in the substitution.
-}
replaceVar : Int -> Type -> Type -> Type
replaceVar id body t =
    if Rep.occurs (Rep.var id KType FNone) t then
        case t of
            TVar v ->
                if v.id == id then
                    body

                else
                    t

            TCon n args ->
                TCon n (List.map (replaceVar id body) args)

            TApp head args ->
                TApp (replaceVar id body head) (List.map (replaceVar id body) args)

            TFun p q ->
                TFun (replaceVar id body p) (replaceVar id body q)

            TTuple ts ->
                TTuple (List.map (replaceVar id body) ts)

            TLabel _ ->
                t

            TRecord row ->
                TRecord
                    { fields = List.map (\( l, ft ) -> ( replaceLabel id body l, replaceVar id body ft )) row.fields
                    , tail =
                        case row.tail of
                            RVar v ->
                                if v.id == id then
                                    -- A KType equation can never target a row
                                    -- tail (kinds are guarded upstream), so
                                    -- this is unreachable; kept total.
                                    row.tail

                                else
                                    row.tail

                            REmpty ->
                                row.tail
                    }

            TForall qs inner ->
                -- THE CAPTURE GUARD (§8-i, the third seat): a discharge
                -- substitution must never act under a nested binder that
                -- REBINDS its target. Converter ids are per-annotation-local
                -- (`Ctx.next` restarts per signature), so a discharge target id
                -- CAN textually equal an unrelated annotation's binder id; the
                -- unguarded arm would rewrite the polytype's bound variable
                -- with the branch's equation body and corrupt it silently.
                if List.any (\q -> q.id == id) qs then
                    t

                else
                    TForall qs (replaceVar id body inner)

    else
        t


{-| Replace a label's variable through the same equation-body substitution as
`replaceVar` (a KLabel index the branch refined: `LVar v ~ "x"`).
-}
replaceLabel : Int -> Type -> Label -> Label
replaceLabel id body l =
    case l of
        LLit _ ->
            l

        LVar v ->
            if v.id == id then
                case Rep.zonk Rep.emptySubst body of
                    TLabel name ->
                        LLit name

                    TVar w ->
                        LVar w

                    _ ->
                        l

            else
                l


escapesThrough : Uni.State -> VarId -> Bool
escapesThrough uni a =
    List.any (\eq -> eq.target.id == a.id) uni.eqs


{-| Did a result unification silently alias a FLEXIBLE variable to a RIGID
variable that the branch's equations refined (`refinedTargets`)? That is the
UNSOUND flex → rigid alias: the flexible variable binds to the rigid index and
the equation that refined it is DROPPED, so the body is accepted at the index's
type without ever satisfying the refinement. `get : type a. Box a -> a` whose
body returns the ctor field `v : a` of `MkBox : a -> Box (List a)` is exactly
this — the equation `a ~ List a` is dropped and `get (MkBox 3)` is accepted at
`List Int` while its value is `3`. Returns the rigid target when the shape is
present.
-}
refinedTargetAliasedBy : Uni.State -> List Int -> Type -> Type -> Maybe VarId
refinedTargetAliasedBy uni targets t1 t2 =
    case ( Rep.zonk uni.subst t1, Rep.zonk uni.subst t2 ) of
        ( TVar v1, TVar v2 ) ->
            if
                v1.id /= v2.id
                    && not (Uni.isRigid uni v1)
                    && Uni.isRigid uni v2
                    && List.member v2.id targets
            then
                Just v2

            else
                Nothing

        _ ->
            Nothing


{-| The clause's final result unification (signature-directed): a rigid
failure on a variable a BRANCH refined during this clause means the branch's
refinement was needed to type the result — the equation tried to ESCAPE
its branch. Report the explicit escape error.
-}
unifyClauseResultM : Range -> Type -> Type -> M ()
unifyClauseResultM range t1 t2 state =
    case Uni.unify state.uni t1 t2 of
        Ok uni2 ->
            if dropIntroduced state.uni state.uni uni2 t1 state.refinedTails state.refinedRowEqs then
                Err (tailEscapeError range)

            else
                case refinedTargetAliasedBy state.uni state.refinedTargets t1 t2 of
                    Just target ->
                        Err (Error.atRange range (Uni.describe (Uni.RigidVar target (Rep.zonk state.uni.subst t1))) "")

                    Nothing ->
                        -- The clause-end occurs check: the alias that refutes a
                        -- KType equation may form HERE (the plain path — the
                        -- branch-level `unifyResultM` unified against a fresh
                        -- result var, so the field variable was still free), so
                        -- the check runs over the surviving refined-type
                        -- equations on the clause's result substitution.
                        case Uni.typeOccursIn state.refinedTypeEqs uni2 of
                            Just ( target, body ) ->
                                Err (Error.atRange range (Uni.describe (Uni.InfiniteType target body)) "")

                            Nothing ->
                                Ok ( (), { state | uni = uni2 } )

        Err (Uni.RigidVar a t) ->
            if List.member a.id (List.map (\( h, _ ) -> h) state.refinedTails) then
                -- A refined ROW head that the result unification could not
                -- join against the result type: either the bare tail (the
                -- silent-alias drop, caught above by `dropIntroduced`) or a
                -- domain CHANGE (the body added/dropped a field the head's
                -- refinement does not expose). Both are the row refinement
                -- escaping its branch. The domain-preserving REBUILD never
                -- reaches here — the retry's branch-level `unifyResultM`
                -- accepts it (see `rebuildMatches`).
                Err (tailEscapeError range)

            else if List.member a.id state.refinedTargets then
                Err
                    (Error.atRange range
                        ("escaping row equation: this branch's refinement of "
                            ++ Rep.pretty (TVar a)
                            ++ " (to "
                            ++ Rep.pretty t
                            ++ ") is needed to type the result, but a branch equation may not escape its branch"
                        )
                        ""
                    )

            else
                Err (Error.atRange range (Uni.describe (Uni.RigidVar a t)) "")

        Err err ->
            Err (Error.atRange range (Uni.describe err) "")


{-| The result unify's escape check is DOMAIN-based, not syntactic. A row
refinement `head ~ { L | tail }` (recorded in `refinedTails` as a (head, tail)
pair) may not escape its branch: the tail is a PROPER sub-row of the head, so
identifying them — directly, or by binding the flexible tail to a row whose
tail chain reaches the rigid head — would claim a value one (or more) cells
shorter at the full row's type. That identification is the silent flex-alias
unification cannot see on its own.

The check is therefore NOT "does the tail occur in the body": a REBUILT row
`{ L | tail }` (e.g. `HCons x rest : HList { l : t | rho' }`) also mentions
the tail, yet preserves the head's domain and is legitimate. Instead it asks
whether THIS result unify newly made the tail reach the head — whether the
tail's (zonked) row now has the head in its tail spine. The bare-tail return
(drop) does; the rebuild (accepted below by `rebuildMatches`) does not bind
the tail at all.
-}
tailEscapeError : Range -> TypeError
tailEscapeError range =
    Error.atRange range
        "escaping row equation: a branch refined the row and returned only its tail where the full row is expected"
        ""


{-| Is `tailId`'s zonked row reaching `headId` in its tail spine? A `KRow`
variable only ever binds to a `TRecord` (never a bare `TVar`), so zonk splices
empty/fielded wrappers transitively; `headId` reachable means the tail has
been identified with the head (or with a row built on the head) — the drop.
-}
tailReachesHead : Uni.State -> Int -> Int -> Bool
tailReachesHead uni tailId headId =
    Rep.occurs (Rep.var headId KRow FNone) (Rep.zonk uni.subst (TVar (Rep.var tailId KRow FNone)))


{-| The COMPOSED reachability (G13-U1): does `tailId`'s row reach `headId` in
its tail spine, through the substitution AND through the retained row-equation
bodies (`refinedRowEqs`)?

`tailReachesHead` reads the SUBSTITUTION only, and `restoreEqsM` rolls the
equation store back at every branch end — so a tail refined a SECOND time in a
NESTED branch keeps no record of the second link, and the third end of the
chain (`rho'' := rho`, made later at the enclosing result unify) then reaches
nothing it can see. Walking the retained bodies one tail link at a time is
what lets the clause-level check see that `rho'` still names `rho''`.

The walk follows ONLY the tail of each link, never a zonked-and-occurred field
type: a field type may name a row (`HList rho`) that has nothing to do with the
spine. `fuel` bounds the walk because a refuting chain may revisit a variable;
`tailReachesHead` on each step keeps the direct substitution reading intact.
-}
tailReachesHeadThrough : Uni.State -> List ( VarId, Type ) -> Int -> Int -> Bool
tailReachesHeadThrough uni rowEqs tailId headId =
    let
        go fuel current =
            if tailReachesHead uni current headId then
                True

            else if fuel <= 0 then
                False

            else
                case rowTailOf uni rowEqs current of
                    Just next ->
                        if next == current then
                            False

                        else
                            go (fuel - 1) next

                    Nothing ->
                        False
    in
    go 16 tailId


{-| The row ONE tail link past `tailId`: the row `tailId` is bound to in the
substitution, or — when it is still unbound there — the retained equation body
whose target it is. `Nothing` when the spine ends here.
-}
rowTailOf : Uni.State -> List ( VarId, Type ) -> Int -> Maybe Int
rowTailOf uni rowEqs tailId =
    let
        rowFor id =
            case Rep.zonk uni.subst (TVar (Rep.var id KRow FNone)) of
                TRecord r ->
                    Just r

                _ ->
                    List.filter (\( t, _ ) -> t.id == id) rowEqs
                        |> List.head
                        |> Maybe.andThen
                            (\( _, body ) ->
                                case Rep.zonk uni.subst body of
                                    TRecord r ->
                                        Just r

                                    _ ->
                                        Nothing
                            )
    in
    rowFor tailId
        |> Maybe.andThen
            (\r ->
                case r.tail of
                    RVar b ->
                        Just b.id

                    REmpty ->
                        Nothing
            )


{-| Did a refined tail ESCAPE the branch? Two shapes, both sound:

DIRECT drop — the tail (fresh just after the pattern unify, before the body)
reaches its head after this result unification AND the result type IS the tail
(`rest : HList rho'`). The post-pattern baseline (not the pre-result-unify
state) is what closes the CE-1 bypass: a body that aliases the tail to the head
BEFORE the result unify (`choose True xs rest` forcing `HList rho ~ HList rho'`)
still fires, because the tail was fresh before the body and the result is the
tail.

INDIRECT leak — this result unify NEWLY aliased a refined tail to its head
(the shared-resultVar wildcard leak: a sibling branch returned the tail, this
branch returns the full row, and unifying them against the shared result var
is the alias). The pre-result-unify baseline here is deliberate: a tail the
BODY already aliased (as a side effect) must not fire — that is what keeps
`rowgadt_select`'s / `rowgadt_setx`'s `There` branch clean, whose recursive
call aliases the tail to the signature's rigid index while its result type
(`t` / `{rho|l:t}`) does not mention the tail.

BOTH arms read the composed reachability (`tailReachesHeadThrough`), so a chain
refined in a NESTED branch counts: `rho ~ {l|rho'}` there, `rho' ~ {k|rho''} in
an inner case, and this level's `rho'' := rho` is the drop even though the
middle link's equation died with its branch (G13-U1).
-}
dropIntroduced : Uni.State -> Uni.State -> Uni.State -> Type -> List ( Int, Int ) -> List ( VarId, Type ) -> Bool
dropIntroduced postPattern pre post resultType tails rowEqs =
    List.any
        (\( headId, tailId ) ->
            let
                reachesPost =
                    tailReachesHeadThrough post rowEqs tailId headId
            in
            (not (tailReachesHeadThrough postPattern rowEqs tailId headId) && reachesPost && resultIsTail postPattern resultType tailId)
                || (not (tailReachesHeadThrough pre rowEqs tailId headId) && reachesPost)
        )
        tails


{-| Is the branch result type literally the refined tail (the drop: a value of
the tail's type returned where the head's type is expected)? Zonked with the
POST-PATTERN substitution — after the pattern unify bound the pattern's variable
to the tail's row but BEFORE the body's alias — so the tail occurrence is still
visible (zonking with the post-body substitution would chase the tail straight
to the head and hide exactly the occurrence we must catch).
-}
resultIsTail : Uni.State -> Type -> Int -> Bool
resultIsTail postPattern resultType tailId =
    Rep.occurs (Rep.var tailId KRow FNone) (Rep.zonk postPattern.subst resultType)


{-| The domain-preserving REBUILD: unifying a branch result against a rigid
row head fails (`RigidVar a t`) whenever the body presents a fielded row, yet
that row may be exactly the head's refinement (`a ~ { L | tail }`) re-built —
`HCons x rest : HList { l : t | rho' }` at `HList rho`. Such a result is
legitimate iff the presented row `t` unifies with the head's equation body
(domain AND field types AND tail all consistent) — the identification is the
equation itself, not a domain change. Accept without binding anything (the
rigid head stays unbound). A row that does NOT unify with the equation body
(a different label, a wrong field type, a tail that is not the equation's) is
a domain change and falls through to the escape error.

The equation body is FROZEN for the test (`freezeBody`, the same discipline
`unifyUseM` applies to a discharged body): the body's free variables — the
field types and the ROW TAIL — are marked rigid, so the test cannot bind any
of them. Without the freeze a body with a FLEX tail (`a ~ { x : a | b }`, the
shape a label REFERENCE establishes) absorbs a FOREIGN label by extending that
tail, and the rebuild "matches" a row that is not the equation's: the branch
result then carries the declared context while its residual text needs a label
the context does not record (MEASURED: `.[ .\( Label "q" ) -> .~( g (Here
(Label "q")) ). ].` rendered `(\q -> x)` with `x` bound by nothing). The
freeze turns that into the rigid refusal the escape error reports.

The freeze is not only about the TAIL: a result that would DETERMINE an
unconstrained FIELD TYPE of the equation is refused too, because unfrozen the
test bound it in its throwaway state and accepted on a consistency the branch
never made true. MEASURED with `W : Label l -> Wit { l : a | rho }` returned at
`Code env String`: accepted before the freeze (`(\q -> q ++ "s")`), `escaping
row equation` with it. What the freeze must NOT refuse is the ACCEPTANCE half —
a flex alias of the body's own tail still unifies — which
`typedquote_binder_alias` pins (green before and after the fix, so a future
over-freeze reds it).
-}
rebuildMatches : InferState -> VarId -> Type -> Bool
rebuildMatches state a t =
    -- `a` must not occur in `t`: the rebuild is `a ~ { L | tail }` with `t` the
    -- fielded row built on the equation's TAIL. A `RigidVar a (TRecord r2)`
    -- where `a` is r2's own tail comes from the row REWRITE extending a rigid
    -- tail (a fielded-vs-fielded mismatch, e.g. the body adds a field the
    -- expected row's tail cannot absorb) — that is a domain CHANGE, not a
    -- rebuild, and must fall through to the escape error.
    if List.member a.id (List.map (\( h, _ ) -> h) state.refinedTails) && not (Rep.occurs a t) then
        case t of
            TRecord _ ->
                case findEquation state.uni a of
                    Just body ->
                        -- FROZEN: the equation's tail must not absorb a foreign
                        -- label (see the doc comment above).
                        case Uni.unify (freezeBody body state).uni t body of
                            Ok _ ->
                                True

                            Err _ ->
                                False

                    Nothing ->
                        False

            _ ->
                False

    else
        False


{-| The most recent equation on `a` in the branch store, zonked. The store is
most-recent-first (`pushEq` prepends).
-}
findEquation : Uni.State -> VarId -> Maybe Type
findEquation uni a =
    List.filter (\eq -> eq.target.id == a.id) uni.eqs
        |> List.head
        |> Maybe.map (\eq -> Rep.zonk uni.subst eq.body)


{-| The unifier state just AFTER the branch's pattern-vs-scrutinee unify (the
refined tails are recorded, and each tail var is still UNBOUND — its equation
lives on the store, not the substitution), and BEFORE the body. This is the
baseline for the DIRECT drop check in `dropIntroduced`: a tail that reaches its
head after the result unify, but was fresh here, escaped either in the body or
in the result unify. It is also the substitution `resultIsTail` zonks with — the
body's later alias would otherwise zonk the tail away, hiding the occurrence we
must catch.
-}
captureUniM : M Uni.State
captureUniM state =
    Ok ( state.uni, state )


snapshotEqsM : M (List Uni.Equation)
snapshotEqsM state =
    Ok ( Uni.snapshotEqs state.uni, state )


{-| Run an action with the AMBIENT STORE set to `eqs` — the branch body's
duration in `inferCaseClause`, so a typed quote inside it can check its body at
the pre-branch store (§9.3). Restored on success; a failure discards the state
whole, exactly as the other scope visitors do.
-}
withAmbientM : List Uni.Equation -> M a -> M a
withAmbientM eqs m state =
    case m { state | ambientEqs = eqs } of
        Err err ->
            Err err

        Ok ( a, state2 ) ->
            Ok ( a, { state2 | ambientEqs = state.ambientEqs } )


{-| Run an action with the branch store replaced by `eqs`, restoring the
caller's store afterwards. This is the mechanism behind the typed quote's
ambient-store rule: the body is inferred with `uni.eqs` swapped to the ambient
store, and the swap is undone before the quote's own type is returned.
-}
withStoreM : List Uni.Equation -> M a -> M a
withStoreM eqs m state =
    let
        before =
            state.uni

        swapped =
            { before | eqs = eqs }
    in
    case m { state | uni = swapped } of
        Err err ->
            Err err

        Ok ( a, state2 ) ->
            let
                after =
                    state2.uni

                restored =
                    { after | eqs = state.uni.eqs }
            in
            Ok ( a, { state2 | uni = restored } )


{-| Run an action with `quoteStore` replaced (and restored afterwards): the
splice rule clears it so a hole inside a splice's own expression is refused, and
restores it so a later sibling splice still works.
-}
withQuoteStoreM : Maybe ( VarId, List Uni.Equation ) -> M a -> M a
withQuoteStoreM saved m state =
    case m { state | quoteStore = saved } of
        Err err ->
            Err err

        Ok ( a, state2 ) ->
            Ok ( a, { state2 | quoteStore = state.quoteStore } )


quoteStoreM : M (Maybe ( VarId, List Uni.Equation ))
quoteStoreM state =
    Ok ( state.quoteStore, state )


restoreEqsM : List Uni.Equation -> M ()
restoreEqsM snapshot state =
    Ok ( (), { state | uni = Uni.dropEqsFrom snapshot state.uni } )


{-| Branch-local unification: like `unifyM` but captures rigid bindings as
delayed equations (see `Uni.unifyBranch`). Fails with the same error surface
for every non-rigid conflict.
-}
unifyBranchM : Range -> Type -> Type -> M ()
unifyBranchM range t1 t2 state =
    case Uni.unifyBranch state.uni t1 t2 of
        Err err ->
            Err (Error.atRange range (Uni.describe err) "")

        Ok ( uni2, pushed ) ->
            -- The pushed equations die at branch end, but the clause REMEMBERS
            -- which variables were refined by a branch: a later rigid failure
            -- on such a variable is an escaping-refinement error, not a plain
            -- skolem error. It also remembers each row equation's TAIL (head,
            -- tail): the tail is a proper sub-row of the head, so returning a
            -- value whose row is the tail where the head is expected is an
            -- escape even though the flexible tail would alias the head
            -- "successfully" (see `escapeViaTail`).
            let
                newTargets =
                    List.foldl (\eq acc -> if List.member eq.target.id acc then acc else eq.target.id :: acc)
                        state.refinedTargets
                        pushed

                -- S5/M2: every variable a pushed equation mentions joins the
                -- unit-level `refinedVars` record (see `refinedVarsOf`).
                newRefinedVars =
                    List.foldl
                        (\v acc -> if List.member v acc then acc else v :: acc)
                        state.refinedVars
                        (List.concatMap (\eq -> eq.target.id :: List.map .id (Env.freeVars (Rep.zonk uni2.subst eq.body))) pushed)

                newTails =
                    List.foldl
                        (\eq acc ->
                            case Rep.zonk uni2.subst eq.body of
                                TRecord r ->
                                    case r.tail of
                                        RVar b ->
                                            let
                                                pair =
                                                    ( eq.target.id, b.id )
                                            in
                                            if List.member pair acc then
                                                acc

                                            else
                                                pair :: acc

                                        REmpty ->
                                            acc

                                _ ->
                                    acc
                        )
                        state.refinedTails
                        pushed

                -- The KType equations survive the branch (like refinedTargets)
                -- so the clause-level result unification can run their occurs
                -- check: the flex → rigid alias that refutes them (`a ~ List a`)
                -- may form in `unifyClauseResultM`, after `restoreEqsM` has
                -- already dropped the live store.
                newTypeEqs =
                    List.foldl
                        (\eq acc ->
                            if eq.target.kind == KType && not (List.any (\( t, _ ) -> t.id == eq.target.id) acc) then
                                ( eq.target, eq.body ) :: acc

                            else
                                acc
                        )
                        state.refinedTypeEqs
                        pushed

                -- THE ROW MIRROR of `newTypeEqs`, and the reason G13-U1 closed:
                -- a row equation's BODY survives its branch too. The (head,
                -- tail) PAIRS above name only the two ends of a refinement, so
                -- a chain refined twice -- `rho ~ {l|rho'}` in one branch,
                -- `rho' ~ {k|rho''}` in a nested one -- lost its MIDDLE LINK
                -- when `restoreEqsM` dropped the store at the nested branch's
                -- end: `tailReachesHead` could no longer see that `rho'`
                -- reaches `rho''`, and the enclosing clause-result unify's
                -- `rho'' := rho` alias went unnoticed (MEASURED: the G13
                -- battery's `g13_chain_two_case` / `g13_chain_three_case`
                -- printed a value two/three cells shorter than the row type
                -- claims). `tailReachesHeadThrough` composes through these
                -- bodies; they are never read as live equations (the discharge
                -- sites read `uni.eqs` only), so the branch semantics are
                -- unchanged.
                newRowEqs =
                    List.foldl
                        (\eq acc ->
                            case Rep.zonk uni2.subst eq.body of
                                TRecord _ ->
                                    if List.any (\( t, _ ) -> t.id == eq.target.id) acc then
                                        acc

                                    else
                                        ( eq.target, eq.body ) :: acc

                                _ ->
                                    acc
                        )
                        state.refinedRowEqs
                        pushed
            in
            Ok ( (), { state | uni = uni2, refinedTargets = newTargets, refinedTails = newTails, refinedTypeEqs = newTypeEqs, refinedRowEqs = newRowEqs, refinedVars = newRefinedVars } )



-- ======================= PATTERNS =======================


inferPatterns : Bool -> Ctx -> List (Node Pattern) -> M ( List Type, List ( String, Scheme ) )
inferPatterns branchMode ctx pats =
    case pats of
        [] ->
            ok ( [], [] )

        p :: rest ->
            inferPattern branchMode ctx p
                |> andThen (\( binds, pt ) ->
                    inferPatterns branchMode ctx rest
                        |> map (\( pts, moreBinds ) -> ( pt :: pts, binds ++ moreBinds ))
                )


inferPattern : Bool -> Ctx -> Node Pattern -> M ( List ( String, Scheme ), Type )
inferPattern branchMode ctx (Node r pat) =
    case pat of
        AllPattern ->
            fresh KType FNone |> map (\v -> ( [], TVar v ))

        UnitPattern ->
            ok ( [], Rep.tUnit )

        CharPattern _ ->
            ok ( [], Rep.tChar )

        StringPattern _ ->
            ok ( [], Rep.tString )

        IntPattern _ ->
            ok ( [], Rep.tInt )

        HexPattern _ ->
            ok ( [], Rep.tInt )

        FloatPattern _ ->
            ok ( [], Rep.tFloat )

        VarPattern name ->
            let* v = fresh KType FNone in
            recordNode r (TVar v)
                |> map (\_ -> ( [ ( name, Env.monoScheme (TVar v) ) ], TVar v ))

        TuplePattern ps ->
            inferPatterns branchMode ctx ps |> map (\( pts, binds ) -> ( binds, TTuple pts ))

        RecordPattern fields ->
            let* tail = fresh KRow FNone in
            -- The same duplicate-label rule as `RecordExpr` (one refusal, two
            -- seats): a pattern's repeated field would bind the name twice and
            -- destructure one field.
            foldM
                (\field ( fieldTypes, binds ) ->
                    if List.any (\( l, _ ) -> l == LLit (nodeString field)) fieldTypes then
                        fail (duplicateFieldError (Node.range field) (nodeString field))

                    else
                        let* v = fresh KType FNone in
                        recordNode (Node.range field) (TVar v)
                            |> map
                                (\_ ->
                                    ( fieldTypes ++ [ ( LLit (nodeString field), TVar v ) ]
                                    , binds ++ [ ( nodeString field, Env.monoScheme (TVar v) ) ]
                                    )
                                )
                )
                ( [], [] )
                fields
                |> map (\( fieldTypes, binds ) -> ( binds, TRecord { fields = fieldTypes, tail = RVar tail } ))

        UnConsPattern left right ->
            let* elem = fresh KType FNone in
            inferPattern branchMode ctx left
                |> andThen
                    (\( lb, lt ) ->
                        unifyM r lt (TVar elem)
                            |> andThen
                                (\_ ->
                                    inferPattern branchMode ctx right
                                        |> andThen
                                            (\( rb, rt ) ->
                                                unifyM r rt (Rep.tList (TVar elem))
                                                    |> map (\_ -> ( lb ++ rb, Rep.tList (TVar elem) ))
                                            )
                                )
                    )

        ListPattern ps ->
            let* elem = fresh KType FNone in
            inferPatterns branchMode ctx ps
                |> andThen
                    (\( pts, binds ) ->
                        foldM (\( pr, pt ) _ -> unifyM (Node.range pr) pt (TVar elem)) ()
                            (List.map2 Tuple.pair ps pts)
                            |> map (\_ -> ( binds, Rep.tList (TVar elem) ))
                    )

        NamedPattern qref subpats ->
            let* ctorType = resolveCtorType ctx r qref in
            peelCtor branchMode ctx subpats ctorType

        AsPattern inner nameNode ->
            inferPattern branchMode ctx inner
                |> andThen
                    (\( binds, t ) ->
                        recordNode (Node.range nameNode) t
                            |> map (\_ -> ( binds ++ [ ( nodeString nameNode, Env.monoScheme t ) ], t ))
                    )

        ParenthesizedPattern inner ->
            inferPattern branchMode ctx inner



{-| Peel the `TFun` chain off a ctor scheme's type to reach its RESULT type
(e.g. `Witness Int` for `WInt`, `Any` for `Some`, `Dict k v` for a Dict ctor).
-}
peelResult : Type -> Type
peelResult t =
    case t of
        TFun _ res ->
            peelResult res

        _ ->
            t


{-| RECORD a non-exhaustive `case` (do not fail here): zonk the scrutinee,
resolve its EFFECTIVE type (the first pattern's type when the scrutinee still
holds a flexible, non-rigid variable — an unsignatured `List a` element — but
the RIGID abstract index of a GADT scrutinee stays authoritative), and run the
coverage check. A gap is stashed in the state and reported by
`failNonExhaustive` only AFTER the clause's body and result type-check — so a
pre-existing type error (the escape rejection in `rowgadt_evalbad`, say) keeps
its own diagnostic, and exhaustiveness fires exactly where a `case` would
otherwise COMPILE CLEAN and raise `non-exhaustive case` at runtime. `pts` are
the clauses' inferred pattern types (one per `case`), from `inferCaseClause`.
-}
requireExhaustive : Ctx -> Range -> Type -> List Type -> List (Node Pattern) -> M ()
requireExhaustive ctx range st pts pats state =
    case Rep.zonk state.uni.subst st of
        stZ ->
            let
                flexible =
                    List.any (\v -> not (Set.member v.id state.uni.rigid)) (Env.freeVars stZ)

                scrut =
                    if flexible then
                        -- A bare flexible type variable must never license
                        -- refutation. A `type a.`-less index (`Tag a`) is
                        -- genuinely polymorphic, so every constructor is
                        -- POSSIBLE; handing the check a single clause's
                        -- concrete index (`Tag Int`) is what made
                        -- `f : Tag a -> Int` matching only `A` refute `B` and
                        -- accept a partial function. The zonked scrutinee is
                        -- authoritative for its index; the only recovery from
                        -- the clause pattern types is the HEAD when the
                        -- scrutinee is still a bare variable (an unsignatured
                        -- scrutinee whose variable the branch lift rolled
                        -- back), so the check can find the constructors.
                        case stZ of
                            TVar _ ->
                                mostResolved pts stZ

                            _ ->
                                stZ

                    else
                        stZ
            in
            case Exhaustive.check ctx.env scrut pats of
                Ok () ->
                    Ok ( (), state )

                Err witness ->
                    Ok
                        ( ()
                        , { state
                            | nonExhaustive =
                                case state.nonExhaustive of
                                    Just _ ->
                                        state.nonExhaustive

                                    Nothing ->
                                        Just ( range, witness )
                          }
                        )


{-| The most-resolved of the clauses' pattern types (the one with the FEWEST
free variables) — used as the effective scrutinee when the zonked scrutinee
still carries an unresolved flexible variable. A leading `Nothing` arm infers
`Maybe a` (generic payload) while a later `Just (a, b)` arm infers
`Maybe (a, b)`; the latter is the type the patterns really refine to.
-}
mostResolved : List Type -> Type -> Type
mostResolved pts fallback =
    case pts of
        [] ->
            fallback

        p :: rest ->
            pickMostResolved p rest


pickMostResolved : Type -> List Type -> Type
pickMostResolved best rest =
    case rest of
        [] ->
            best

        p :: more ->
            if List.length (Env.freeVars p) < List.length (Env.freeVars best) then
                pickMostResolved p more

            else
                pickMostResolved best more


{-| Report the first recorded non-exhaustive `case` (if any) once the clause's
own type-checking has succeeded.
-}
failNonExhaustive : M ()
failNonExhaustive state =
    case state.nonExhaustive of
        Just ( range, witness ) ->
            Err (Error.atRange range ("non-exhaustive case: missing " ++ witness) "")

        Nothing ->
            Ok ( (), state )


resolveCtorType : Ctx -> Range -> QualifiedNameRef -> M Type
resolveCtorType ctx range qref =
    if List.isEmpty qref.moduleName && (qref.name == "True" || qref.name == "False") then
        ok Rep.tBool

    else
        case resolveScheme ctx qref.moduleName qref.name of
            Just scheme ->
                -- A constructor matched in a PATTERN: its TRUE EXISTENTIALS
                -- (quantifiers absent from the ctor's result type, e.g.
                -- `Some : Witness a -> a -> Any`'s `a`) are instantiated
                -- RIGID (branch-scoped skolems — OutsideIn's touchables), so
                -- a nested witness match can only REFINE them branch-locally
                -- instead of binding globally. Quantifiers free in the
                -- result stay flexible; the branch unify against the
                -- scrutinee fixes them exactly as before.
                --
                -- Non-GADT constructors (result = `TCon name generics`) have
                -- EVERY quantifier free in the result, so nothing is
                -- rigidified and ordinary ADT patterns are unchanged.
                let
                    -- The quantifiers the SCRUTINEE determines are those free in
                    -- the ctor's RESULT type (the scrutinee's type unifies with
                    -- the whole result, so every result-generic is fixed by it).
                    -- Quantifiers free ONLY in the arguments are the ctor's TRUE
                    -- EXISTENTIALS and stay rigid. (The old "last result arg"
                    -- heuristic missed the earlier args — e.g. `Dict k v`'s `k` —
                    -- and wrongly rigidified them, and `Any`'s zero-arg result
                    -- made `Some`'s `a` look determined.)
                    determined =
                        List.filter
                            (\v -> memberById v.id (Env.freeVars (peelResult scheme.body)))
                            scheme.quantifiers
                in
                instantiateExistential ctx.env range scheme determined
                    |> andThen
                        (\ctorType state ->
                            let
                                exVars =
                                    List.filter
                                        (\v -> not (memberById v.id determined))
                                        (Env.freeVars ctorType)
                            in
                            Ok ( ctorType, { state | existentials = List.foldl (\v acc -> if List.member v acc then acc else v :: acc) state.existentials (List.map .id exVars) } )
                        )

            Nothing ->
                fail (Error.atRange range ("unknown name: " ++ joinName (qref.moduleName ++ [ qref.name ])) "")


peelCtor : Bool -> Ctx -> List (Node Pattern) -> Type -> M ( List ( String, Scheme ), Type )
peelCtor branchMode ctx subpats ctorType =
    case subpats of
        [] ->
            ok ( [], ctorType )

        p :: rest ->
            case ctorType of
                TFun arg res ->
                    inferPattern branchMode ctx p
                        |> andThen (\( binds, pt ) ->
                            -- In a case branch the sub-pattern unifies against
                            -- the ctor's argument type in BRANCH mode, so a
                            -- NESTED constructor's GADT result index is captured
                            -- as a branch-local equation (the same discipline
                            -- the top-level pattern-vs-scrutinee unify gets) —
                            -- a nested `Then prev Unlock` can then refine the
                            -- outer ctor's existential `from ~ {}` without
                            -- binding it globally. Outside a branch (function
                            -- argument / let / lambda patterns) the global path
                            -- is unchanged: a rigid binding there is still an
                            -- error, never a captured equation.
                            (if branchMode then
                                unifyBranchM (Node.range p) pt arg

                             else
                                unifyM (Node.range p) pt arg
                            )
                                |> andThen (\_ ->
                                    peelCtor branchMode ctx rest res
                                        |> map (\( more, result ) -> ( binds ++ more, result ))
                                )
                        )

                _ ->
                    fail (Error.atRange (Node.range p) "constructor applied to too many arguments" "")



-- ======================= TOP-LEVEL GROUP =======================


{-| Group `FunctionDeclaration` nodes by (bare) name, preserving clause order.
-}
groupFnDecls : List (Node Declaration) -> List ( String, List (Node Declaration) )
groupFnDecls decls =
    case decls of
        [] ->
            []

        nd :: rest ->
            let
                name =
                    declName nd

                ( same, others ) =
                    List.partition (\d -> declName d == name) rest
            in
            ( name, nd :: same ) :: groupFnDecls others


declName : Node Declaration -> String
declName (Node _ decl) =
    case decl of
        FunctionDeclaration fn ->
            fnName fn

        _ ->
            ""


fnName : Function -> String
fnName fn =
    case fn.declaration of
        Node _ impl ->
            nodeString impl.name


ctorNames : List (Node Declaration) -> List String
ctorNames decls =
    List.concatMap
        (\(Node _ decl) ->
            case decl of
                CustomTypeDeclaration typeDecl ->
                    List.map
                        (\vcNode ->
                            case Node.value vcNode of
                                vc ->
                                    nodeString vc.name
                        )
                        typeDecl.constructors

                _ ->
                    []
        )
        decls


{-| Seed the unit's top-level bindings: signatured names get their (already
generalized) scheme from the merged environment; unsignatured names get a
fresh mono variable (monomorphic recursion, generalized per-SCC — see
`checkSccs`).
-}
seedTop : Env -> String -> List String -> Uni.State -> ( Dict String Scheme, List String, Uni.State )
seedTop env selfStr names state =
    List.foldl (seedOne env selfStr) ( Dict.empty, [], state ) names


seedOne : Env -> String -> String -> ( Dict String Scheme, List String, Uni.State ) -> ( Dict String Scheme, List String, Uni.State )
seedOne env selfStr name ( dict, unsig, state ) =
    case Env.lookupValue (selfStr ++ "." ++ name) env of
        Just scheme ->
            ( Dict.insert name scheme dict, unsig, state )

        Nothing ->
            let
                ( v, st ) =
                    Uni.freshVar KType FNone state
            in
            ( Dict.insert name (Env.monoScheme (TVar v)) dict, name :: unsig, st )


generalizeUnsig : List String -> Dict String Scheme -> Uni.State -> Dict String Scheme
generalizeUnsig names top state =
    List.foldl
        (\n dict ->
            case Dict.get n dict of
                Just scheme ->
                    Dict.insert n (Env.generalize (Rep.zonk state.subst scheme.body)) dict

                Nothing ->
                    dict
        )
        top
        names



-- ======================= SCC ORDER + CHECK =======================
-- Real Elm checks top-level definitions in STRONGLY-CONNECTED-COMPONENT order
-- (dependencies first) and generalizes a non-recursive definition BEFORE its
-- dependents see it.  The previous "one recursive group, generalized at the
-- end" design was too conservative: a helper used at several types in the same
-- unit (e.g. `show` in cmporder) stayed monomorphic and failed to unify its
-- multiple uses.


{-| The top-level names a function's (checked) body references, restricted to
the unit's own top-level names.  Trusted bodies are skipped, so they contribute
NO references — this also breaks the fake cycle `compare <-> cmpList`, where
`compare`'s body is skipped but its signature is already fixed.
-}
refsOf : List String -> List String -> List ( String, List (Node Declaration) ) -> String -> List String
refsOf self names groups name =
    if Builtins.isTrusted (joinName (self ++ [ name ])) then
        []

    else
        case List.filterMap (\( n, cl ) -> if n == name then Just cl else Nothing) groups of
            clauses :: _ ->
                List.concatMap (clauseRefs self names) clauses

            [] ->
                []


clauseRefs : List String -> List String -> Node Declaration -> List String
clauseRefs self names (Node _ decl) =
    case decl of
        FunctionDeclaration fn ->
            fnRefs self names fn

        _ ->
            []


fnRefs : List String -> List String -> Function -> List String
fnRefs self names fn =
    case fn.declaration of
        Node _ impl ->
            collectRefs self names impl.expression


collectRefs : List String -> List String -> Node Expression -> List String
collectRefs self names (Node _ expr) =
    collectRefsExpr self names expr


collectRefsExpr : List String -> List String -> Expression -> List String
collectRefsExpr self names expr =
    case expr of
        FunctionOrValue modName name ->
            if (List.isEmpty modName || modName == self) && List.member name names then
                [ name ]

            else
                []

        Application nodes ->
            List.concatMap (collectRefs self names) nodes

        OperatorApplication _ _ l r ->
            collectRefs self names l ++ collectRefs self names r

        Negation x ->
            collectRefs self names x

        ParenthesizedExpression x ->
            collectRefs self names x

        IfBlock c t e ->
            collectRefs self names c ++ collectRefs self names t ++ collectRefs self names e

        LambdaExpression lam ->
            collectRefs self names lam.expression

        LetExpression lb ->
            List.concatMap (collectRefsLetDecl self names) lb.declarations
                ++ collectRefs self names lb.expression
        CaseExpression cb ->
            collectRefs self names cb.expression
                ++ List.concatMap (\( _, e ) -> collectRefs self names e) cb.cases

        RecordExpr setters ->
            List.concatMap (\(Node _ ( _, v )) -> collectRefs self names v) setters

        ListExpr xs ->
            List.concatMap (collectRefs self names) xs

        TupledExpression xs ->
            List.concatMap (collectRefs self names) xs

        RecordAccess rec _ ->
            collectRefs self names rec

        RecordUpdateExpression _ setters ->
            List.concatMap (\(Node _ ( _, v )) -> collectRefs self names v) setters

        InsertionValue x ->
            collectRefs self names x

        TypedQuote quote ->
            (case quote.binder of
                Just binder ->
                    collectRefs self names binder

                Nothing ->
                    []
            )
                ++ collectRefs self names quote.body

        SpliceHole x ->
            collectRefs self names x

        _ ->
            []


collectRefsLetDecl : List String -> List String -> Node LetDeclaration -> List String
collectRefsLetDecl self names (Node _ decl) =
    case decl of
        LetFunction fn ->
            fnRefs self names fn

        LetDestructuring _ e ->
            collectRefs self names e


{-| Compute the SCCs of the top-level names in dependency order (dependencies
first).  A name is ready once every name it references has already been placed;
if nothing is ready but names remain, the remaining names are mutually
recursive and form ONE SCC (a sound over-grouping for the tiny corpus).
-}
sccOrder : List String -> (String -> List String) -> List (List String)
sccOrder names refs =
    sccGo names [] [] (Dict.fromList (List.map (\n -> ( n, refs n )) names))


sccGo : List String -> List String -> List (List String) -> Dict String (List String) -> List (List String)
sccGo remaining placed acc refs =
    case remaining of
        [] ->
            List.reverse acc

        _ ->
            case findReady remaining placed refs of
                Just n ->
                    sccGo (List.filter (\m -> m /= n) remaining) (n :: placed) ([ n ] :: acc) refs

                Nothing ->
                    sccGo [] (placed ++ remaining) (remaining :: acc) refs


{-| THE REFERENCE TABLE IS BUILT ONCE PER UNIT, not per probe (w760).

`refs` is `refsOf`, which walks the WHOLE body expression of the function it
names; `findReady` probes every remaining name on every placement, so the
table used to be rebuilt O(n²) times per unit, each rebuild re-walking bodies
— and re-walking them again for the unit's second inference. MEASURED (node
`--cpu-prof` on this tree's own selfhost emit): 8.7% of the emit's CPU inside
the `refs` walk, its largest single attributable term, with `List.member` in
`collectRefsExpr` driving most of the equality time.

`refsOf` is a pure function of `(self, names, groups, name)`, so hoisting it
to one `Dict` per `sccOrder` call changes no answer: the same lists, in the
same order, for the same names.
-}
findReady : List String -> List String -> Dict String (List String) -> Maybe String
findReady remaining placed refs =
    case remaining of
        [] ->
            Nothing

        n :: rest ->
            -- A self-recursive function (refs n includes n) is ready on its
            -- own: monomorphic recursion generalizes a SINGLE function fine,
            -- and grouping it with unrelated helpers that USE it at another
            -- type (e.g. `map` used at `Char` by a String helper) would
            -- wrongly constrain its scheme.  Only genuinely mutual recursion
            -- (n -> m -> n, neither placed) still forms one SCC.
            if List.all (\r -> r == n || List.member r placed) (Maybe.withDefault [] (Dict.get n refs)) then
                Just n

            else
                findReady rest placed refs


checkSccs : Ctx -> List String -> List ( String, List (Node Declaration) ) -> List (List String) -> InferState -> Result TypeError ( Dict NodeKey Function, Dict String Scheme, InferState )
checkSccs ctx unsig groups sccs state =
    case sccs of
        [] ->
            Ok ( Dict.empty, ctx.top, state )

        scc :: rest ->
            checkScc ctx scc groups state
                |> Result.andThen
                    (\( dict, s2 ) ->
                        let
                            generalized =
                                generalizeScc scc unsig ctx.top s2.uni
                        in
                        case firstPolytypeGeneralization scc unsig groups generalized of
                            Just badRange ->
                                -- A2b U3 — THE F0 TWIN at the SCC end: refused
                                -- BEFORE the scheme is stored in `ctx.top`.
                                Err (forallGeneralizeError badRange)

                            Nothing ->
                                let
                                    ctx2 =
                                        { ctx
                                            | top =
                                                applyClosedTypeHoles s2.closedTypeHoles generalized
                                        }
                                in
                                checkSccs ctx2 unsig groups rest s2
                                    |> Result.map (\( dict2, finalTop, s3 ) -> ( Dict.union dict dict2, finalTop, s3 ))
                    )


{-| A2b U3 — the SCC-end half of the generalization guard: an UNSIGNATURED
top-level binding whose zonked body IS a nested `type` binder must not be
generalized either (the same `isForall` rule as `noPolytypeGeneralization`, at
the one other place a scheme is stored). A SIGNATURED scheme is exempt BY
CONSTRUCTION: its body may legally carry a binder at a record field or an arrow
result, and this is not where it is generalized.
-}
firstPolytypeGeneralization : List String -> List String -> List ( String, List ( Node Declaration ) ) -> Dict String Scheme -> Maybe Range
firstPolytypeGeneralization scc unsig groups top =
    case List.filter (\n -> List.member n unsig) scc of
        [] ->
            Nothing

        name :: others ->
            case Dict.get name top of
                Just scheme ->
                    if isForall scheme.body then
                        declarationRange groups name

                    else
                        firstPolytypeGeneralization others unsig groups top

                Nothing ->
                    firstPolytypeGeneralization others unsig groups top


declarationRange : List ( String, List ( Node Declaration ) ) -> String -> Maybe Range
declarationRange groups name =
    case List.filter (\( n, _ ) -> n == name) groups of
        ( _, node :: _ ) :: _ ->
            Just (Node.range node)

        _ ->
            Nothing


{-| M1 U2 — THE SCHEME REWRITE, at SCC end. For every annotation hole closed
while this SCC was checked, replace the signature scheme's hole QUANTIFIER by
the closed record and DROP it from `quantifiers` AND `bound` (plan §12-iii: a
leftover quantifier re-freshens a flex variable at every use, which is the
leak-across-bindings hazard the whole unit exists to remove).

WHY PER-SCC AND NOT AT UNIT END: the rewrite must be visible to LATER SCCs, or
a caller's extra field would still be accepted (m1_extra_field is the row that
would go red). Every SCC re-applies the whole accumulated list; the fold is
idempotent because a name whose hole quantifier is already gone is skipped.

ANY VARIABLE THE CLOSED RECORD STILL CARRIES is added to the scheme's
quantifiers. That is the ordinary generalization of an unconstrained body
variable (`f : _ -> String; f r = r.n` leaves `n`'s type free) and it is what
keeps the closed type from escaping the scheme as a unit-local free variable.
-}
applyClosedTypeHoles : List ClosedTypeHole -> Dict String Scheme -> Dict String Scheme
applyClosedTypeHoles holes top =
    List.foldl applyClosedTypeHole top holes


applyClosedTypeHole : ClosedTypeHole -> Dict String Scheme -> Dict String Scheme
applyClosedTypeHole hole dict =
    case Dict.get hole.name dict of
        Nothing ->
            dict

        Just scheme ->
            if List.any (\q -> q.id == hole.annVar.id) scheme.quantifiers then
                Dict.insert hole.name
                    { quantifiers =
                        List.filter (\q -> q.id /= hole.annVar.id) scheme.quantifiers
                            ++ List.filter
                                (\v -> not (List.any (\q -> q.id == v.id) scheme.quantifiers))
                                (Env.freeVars hole.closed)
                    , body = Rep.zonk (Rep.extend hole.annVar hole.closed Rep.emptySubst) scheme.body
                    , bound = List.filter (\q -> q.id /= hole.annVar.id) scheme.bound
                    }
                    dict

            else
                dict


checkScc : Ctx -> List String -> List ( String, List (Node Declaration) ) -> InferState -> Result TypeError ( Dict NodeKey Function, InferState )
checkScc ctx scc groups state =
    typeClauses ctx (List.concatMap (\( n, cl ) -> if List.member n scc then cl else []) groups) state


generalizeScc : List String -> List String -> Dict String Scheme -> Uni.State -> Dict String Scheme
generalizeScc scc unsig top state =
    generalizeUnsig (List.filter (\n -> List.member n scc) unsig) top state


typeClauses : Ctx -> List (Node Declaration) -> InferState -> Result TypeError ( Dict NodeKey Function, InferState )
typeClauses ctx clauses state =
    case clauses of
        [] ->
            Ok ( Dict.empty, state )

        clause :: rest ->
            typeOneClause ctx clause state
                |> Result.andThen
                    (\( key, fn, s2 ) ->
                        typeClauses ctx rest s2
                            |> Result.map (\( d, s3 ) -> ( Dict.insert key fn d, s3 ))
                    )


typeOneClause : Ctx -> Node Declaration -> InferState -> Result TypeError ( NodeKey, Function, InferState )
typeOneClause ctx node state =
    case node of
        Node r (FunctionDeclaration fn) ->
            case inferClause ctx fn state of
                Err err ->
                    Err err

                Ok ( fn2, s2 ) ->
                    Ok ( keyOf r, fn2, s2 )

        _ ->
            Err (Error.atRange Range.empty "internal: not a function declaration" "")


{-| Peel an (instantiated) signature type into its argument types and result
type.  A concrete `TFun` chain is split directly; a bare type variable (an
unsignatured mono var, possibly already bound by an earlier clause) is unified
against a fresh `arg1 -> ... -> argn -> rest` shape so the split always
succeeds.
-}
peelArity : Range -> Type -> Int -> M ( List Type, Type )
peelArity range t n =
    let* zt = zonkM t in
    case ( n, zt ) of
        ( 0, _ ) ->
            ok ( [], zt )

        ( _, TFun a b ) ->
            peelArity range b (n - 1)
                |> map (\( args, res ) -> ( a :: args, res ))

        ( _, TVar v ) ->
            let* a = fresh KType FNone in
            let* rest = fresh KType FNone in
            unifyM range (TVar v) (TFun (TVar a) (TVar rest))
                |> andThen
                    (\_ ->
                        peelArity range (TVar rest) (n - 1)
                            |> map (\( args, res ) -> ( TVar a :: args, res ))
                    )

        _ ->
            fail (Error.atRange range "arity mismatch: too many arguments for the signature" "")


unifyEach : Range -> List Type -> List Type -> M ()
unifyEach range ts1 ts2 =
    case ( ts1, ts2 ) of
        ( [], [] ) ->
            ok ()

        ( t1 :: r1, t2 :: r2 ) ->
            unifyM range t1 t2
                |> andThen (\_ -> unifyEach range r1 r2)

        _ ->
            fail (Error.atRange range "arity mismatch" "")


-- ======================= THE INSTANCE TABLE (A3 U2) =======================


{-| Resolve EVERY `(given C t)` parameter of one clause, ONCE, before the body.

The constraint POSITIONS come from the syntactic signature
(`Env.givenParameterNodes`), paired with the CONVERTED argument types
`peelArity` produced; the marker was erased at instantiation, so the pairing is
by POSITION and the constraint's type is exactly the one the signature gave that
binder.

THE STORED-CHOICE RULE: this is the only seat that resolves, and the choice it
makes is RECORDED in the clause state (`InferState.givenChoices`, surfaced as
`CheckedUnit.givenChoices`). The three frozen-body re-check seats
(`unifyUseM`'s recovery arm, `rebuildMatches`) re-run unifications against
captured bodies, where a fresh resolution would be order-sensitive — two
re-checks could pick different instances and a residual would be typechecked
against the wrong dictionary. Nothing below this point can resolve, because the
marker is gone from every type the clause holds and no other function in this
module reads `Ctx.instances`.

DIVERGENCE FROM THE BRIEF'S LETTER, deliberate and MEASURED: the brief says
"exactly one → resolve + unify at the use site", and this seat resolves but does
NOT commit that unification into the clause's types. Committing it binds the
constraint's FLEX variables (`(given Show a)` becomes `Show Int`), which makes
the clause's inferred type an INSTANCE of the declared scheme — and
`annotationNotTooGeneral` then refuses every polymorphic `given` function with
"annotation is too general", MEASURED on the first probe. Worse, the direction
is UNSOUND: the same binding hides a body that silently specializes the
constraint variable (`render d x = ... r.show 5`), which is exactly what the
P17b check exists to refuse. Keeping the clause parametric leaves the dictionary
binder at the constraint's own type — the abstract `C a` a call site's
dictionary unifies with (and the type U3 inserts against) — and the resolution
still refuses no-instance / ambiguous / wrong-type BY NAME at the clause. The
stored choice is what U3's call-site insertion consumes; the choice's
MONOMORPHICITY is the binder's (its type carries no quantifiers after the
clause's flex instantiation), which is what makes a `let` alias of it generalize
nothing (pinned by TestMain's `a3GivenU2Rows`).
-}
resolveClauseGivens : Ctx -> String -> Range -> List (Maybe Range) -> List Type -> M ()
resolveClauseGivens ctx qualified fallback givenRanges argTypes state =
    (resolveEach ctx fallback (List.map2 Tuple.pair givenRanges argTypes)
        |> andThen (\shape -> recordGivenShape qualified shape)
    )
        state


{-| THE CLAUSE'S DOMAIN SHAPE goes into the unit's `givenTable`, keyed by the
clause's QUALIFIED name, ONLY when at least one domain is a constraint: a
function with no `(given C t)` parameter takes no dictionary argument, and a row
of all `Nothing` would make every call site of it a rewrite site for nothing.
This table is what `inferExpr`'s Application arm reads to splice the dictionary
into a call — so it must be keyed exactly the way a call site derives the key
(`givenCalleeKey`: `self.name` for a bare head, the alias-resolved
`Module.name` for a qualified one).

WITHIN-UNIT ONLY (A3 U3): the table lives in the unit's inference state, so a
call site in ANOTHER unit does not see it and must pass the dictionary
explicitly (U2's surface). Carrying it across units needs the driver to merge it
into `Env` the way schemes are merged — a `Mid` change, out of this unit's file
set; a cross-unit call with the dictionary omitted is a TYPE ERROR
(`cannot unify …`), never a silent wrong call.
-}
recordGivenShape : String -> List (Maybe GivenRef) -> M ()
recordGivenShape qualified shape state =
    if List.any isGivenRef shape then
        ok () { state | givenTable = Dict.insert qualified shape state.givenTable }

    else
        ok () state


isGivenRef : Maybe GivenRef -> Bool
isGivenRef entry =
    case entry of
        Just _ ->
            True

        Nothing ->
            False


{-| One entry per DECLARED arrow domain, in order: `Just` the resolved instance
for a `(given C t)` domain, `Nothing` for an ordinary one. The pair list is
`List.map2`'d, so a clause that spells fewer patterns than its signature has
domains keeps the shape of the domains the patterns actually cover. -}
resolveEach : Ctx -> Range -> List ( Maybe Range, Type ) -> M (List (Maybe GivenRef))
resolveEach ctx fallback constraints state =
    case constraints of
        [] ->
            ok [] state

        ( maybeRange, constraintType ) :: rest ->
            case maybeRange of
                Nothing ->
                    (resolveEach ctx fallback rest
                        |> map (\refs -> Nothing :: refs)
                    )
                        state

                Just range ->
                    (resolveOne ctx fallback range constraintType
                        |> andThen
                            (\ref ->
                                resolveEach ctx fallback rest
                                    |> map (\refs -> Just ref :: refs)
                            )
                    )
                        state


{-| One constraint against the unit's scoped table, in table order:
exactly one unifiable candidate resolves (and unifies at the use site); more
than one is the AMBIGUITY refusal, BY NAME, listing the modules (the
`ambiimperr` precedent); none is either "no instance" (no candidate for the
class at all) or the wrong-type refusal (candidates exist, none unifies).
-}
resolveOne : Ctx -> Range -> Range -> Type -> M GivenRef
resolveOne ctx fallback range constraintType state =
    let
        zt =
            Rep.zonk state.uni.subst constraintType

        here =
            if range == Range.empty then
                fallback

            else
                range

        headName =
            case zt of
                TCon name _ ->
                    Just name

                _ ->
                    Nothing

        candidates =
            List.filter (\row -> classHeadOf row.scheme.body == headName) ctx.instances

        unifiers =
            List.filter (\row -> trialInstance ctx zt state row) candidates
    in
    case unifiers of
        [ chosen ] ->
            -- THE STORED CHOICE: recorded, and NOT unified into the clause's
            -- types (see `resolveClauseGivens` for why the binding is refused).
            -- The REFERENCE is what A3 U3's call-site splice passes.
            Ok
                ( { modName = chosen.modName, name = chosen.name }
                , { state | givenChoices = ( here, chosen.modName ++ "." ++ chosen.name ) :: state.givenChoices }
                )

        [] ->
            case candidates of
                [] ->
                    Err (Error.atRange here ("no instance for " ++ Rep.pretty zt) "")

                _ ->
                    Err
                        (Error.atRange here
                            ("no instance for "
                                ++ Rep.pretty zt
                                ++ " matches "
                                ++ ByteString.join ", " (List.map candidateShape candidates)
                            )
                            ""
                        )

        many ->
            Err
                (Error.atRange here
                    ("ambiguous instance for "
                        ++ Rep.pretty zt
                        ++ ": "
                        ++ ByteString.join ", " (List.map .modName many)
                    )
                    ""
                )


classHeadOf : Type -> Maybe String
classHeadOf t =
    case t of
        TCon name _ ->
            Just name

        _ ->
            Nothing


candidateShape : Env.Instance -> String
candidateShape row =
    row.modName ++ "." ++ row.name ++ " : " ++ Rep.pretty row.scheme.body


{-| A TRIAL unification: instantiate the candidate and unify the constraint
against it, THROWING THE STATE AWAY. `Uni.unify` is pure over the state it is
handed, so a failed trial leaves the real state untouched and every candidate
sees the same constraint type (the flex variables the trial bound are not
committed).
-}
trialInstance : Ctx -> Type -> InferState -> Env.Instance -> Bool
trialInstance ctx constraintType state row =
    let
        ( body, uni2 ) =
            Env.instantiate row.scheme state.uni
    in
    case Env.expandAliases ctx.env body uni2 of
        Err _ ->
            False

        Ok ( body2, uni3 ) ->
            case Uni.unify uni3 constraintType body2 of
                Ok _ ->
                    True

                Err _ ->
                    False


-- ======================= A3 U3: THE CALL-SITE SPLICE =======================


{-| The key the unit's `givenTable` is keyed by, for one application HEAD, or
`Nothing` when the head cannot be a top-level function with dictionary
parameters.

The LOCAL check is the load-bearing one: a parameter or `let` binding named
`render` SHADOWS the top-level `render`, so `render 7` inside such a scope is an
ordinary call of the local and must take no dictionary (the same rule
`isRenderRef` follows by resolution, not by surface name).
-}
givenCalleeKey : Ctx -> Node Expression -> Maybe String
givenCalleeKey ctx head =
    case Node.value head of
        FunctionOrValue modName name ->
            if List.isEmpty modName then
                case lookupLocal name ctx.locals of
                    Just _ ->
                        Nothing

                    Nothing ->
                        Just (joinName (ctx.self ++ [ name ]))

            else
                Just (joinName [ LowerExpr.resolveModuleAlias ctx.moduleAliases (joinName modName), name ])

        _ ->
            Nothing


{-| THE SPLICE: walk the callee's DOMAIN SHAPE beside the source's argument
list, emitting the dictionary node for a `given` domain and consuming one source
argument for an ordinary one. The dictionary node is the resolved instance's
qualified reference — an ordinary `FunctionOrValue`, which is exactly what makes
the lowering need no change (the dictionary is an ordinary argument).

A PARTIAL application that stops before a `given` domain emits nothing for it
(the argument list ran out); one that stops AFTER it keeps the dictionary, which
is the correct reading of `f 1` for `f : Int -> (given C a) -> …` — the
dictionary is fixed by the DEFINITION, so `f 1 dict` is the partial application
of the rest. The same function runs in the checker (before typechecking, so the
dictionary's type meets the erased `C t` domain) and in the rewrite (so the tree
the lowering sees is the tree the checker typed).
-}
spliceGivens : List (Maybe GivenRef) -> List (Node Expression) -> List (Node Expression)
spliceGivens shape args =
    case shape of
        [] ->
            args

        entry :: rest ->
            case entry of
                Just ref ->
                    Node.empty (FunctionOrValue [ ref.modName ] ref.name) :: spliceGivens rest args

                Nothing ->
                    case args of
                        [] ->
                            []

                        arg :: rest2 ->
                            arg :: spliceGivens rest rest2


{-| The rewrite's view of the same splice: the shape recorded for THIS
application node's range, if any. The node list here is the WHOLE application
(head first), while the checker's is the argument TAIL — so the head is held
aside and the splice walks the arguments, exactly as `inferExpr` does.
-}
spliceGivensAt : SiteMap -> Range -> List (Node Expression) -> List (Node Expression)
spliceGivensAt sites range nodes =
    case ( Dict.get (keyOf range) sites.givens, nodes ) of
        ( Just shape, head :: args ) ->
            head :: spliceGivens shape args

        _ ->
            nodes


{-| The checker's half of the splice, at `inferExpr`'s Application arm: replace
the source's argument list with the spliced one and RECORD the site so the
rewrite reproduces it. Recording is skipped when the head is not a top-level
function with constraints, which is every application in the corpus — so the
pre-existing path is untouched.
-}
spliceCallSite : Ctx -> Range -> Node Expression -> List (Node Expression) -> M (List (Node Expression))
spliceCallSite ctx range head args state =
    case givenCalleeKey ctx head of
        Nothing ->
            Ok ( args, state )

        Just key ->
            case Dict.get key state.givenTable of
                Nothing ->
                    Ok ( args, state )

                Just shape ->
                    Ok ( spliceGivens shape args, { state | givenSites = ( range, shape ) :: state.givenSites } )


inferClause : Ctx -> Function -> M Function
inferClause ctx fn =
    let
        impl =
            Node.value fn.declaration

        name =
            nodeString impl.name

        qualified =
            joinName (ctx.self ++ [ name ])

        -- The signature's label binders (prefix AND `Label` term — see
        -- `Env.labelTermBinders`), carried into the two refusals below so a
        -- "too general" that the surface rule caused can NAME the binder.
        labelBinders =
            case fn.signature of
                Just (Node _ sig) ->
                    Env.labelTermBinders sig.bound (Node.value sig.typeAnnotation)

                Nothing ->
                    []

        -- A3 U2: this clause's `given` parameters, in ARROW ORDER — `Nothing`
        -- for a domain that is not a constraint. Paired with `peelArity`'s
        -- argument types, this is the clause's whole view of the instance table.
        -- A constraint OVER the signature's own `type f.` binder is `Nothing`
        -- too (A3 P6/U4): it is DEFERRED, an ordinary dictionary parameter the
        -- instantiation site supplies, so no choice is recorded and no call
        -- site is spliced.
        givenRanges =
            case fn.signature of
                Just (Node _ sig) ->
                    List.map (Maybe.map Node.range) (Env.givenParameterNodes sig.bound sig.typeAnnotation)

                Nothing ->
                    []
    in
    if Builtins.isTrusted qualified then
        -- Trusted body (e.g. Prelude.removeFieldImpl): skip inference AND
        -- rewriting; its call-site scheme comes from Type.Builtins (the
        -- record-removal impl pattern-matches a record as a raw assoc list,
        -- which the TRecord-typed checker must never see).
        ok fn

    else
        case Dict.get name ctx.top of
            Nothing ->
                fail (Error.atRange (Node.range fn.declaration) ("internal: unseeded top-level name " ++ name) "")

            Just scheme ->
                instantiatePartialWith ctx.env (Node.range fn.declaration) scheme
                    |> andThen (\( expected, renames ) ->
                        let
                            -- M1 U2: THIS CLAUSE's annotation holes. The signature
                            -- scheme quantifies each hole's ANNOTATION-side id; this
                            -- clause's freshening renames it to the variable the
                            -- body's demands actually constrain, so the close reads
                            -- the fresh id and the scheme rewrite keeps the
                            -- annotation-side one (plan §12-i).
                            clauseTypeHoles =
                                typeHolesOf renames (Env.lookupHoles qualified ctx.env)
                        in
                        inferPatterns False ctx impl.arguments
                            |> andThen (\( argTypes, binds ) ->
                                peelArity (Node.range fn.declaration) expected (List.length argTypes)
                                    |> andThen (\( argExpecteds, resultExpected ) ->
                                        -- Annotation-directed: constrain each pattern
                                        -- arg by the signature BEFORE the body, so a
                                        -- signatured record update sees the concrete
                                        -- field set (and can raise "does not have
                                        -- field x") instead of an unbound variable.
                                        unifyEach (Node.range fn.declaration) argTypes argExpecteds
                                            |> andThen (\_ ->
                                                -- A3 U2: resolve every `given`
                                                -- parameter ONCE, here — after the
                                                -- patterns meet the signature and
                                                -- before the body.
                                                resolveClauseGivens ctx qualified (Node.range fn.declaration) givenRanges argExpecteds
                                               )
                                            |> andThen (\_ ->
                                                let
                                                    ctx2 =
                                                        { ctx | locals = binds ++ ctx.locals }
                                                in
                                                resetAppends
                                                    |> andThen (\_ ->
                                                        setPendingTypeHoles clauseTypeHoles
                                                            |> andThen (\_ ->
                                                                -- A2b U2: the RESULT position. When the
                                                                -- expected result zonks to (or contains) a
                                                                -- nested `type` binder the body is CHECKED
                                                                -- against its skolemised body; otherwise
                                                                -- this is the pre-existing infer-then-unify.
                                                                checkClauseResultM ctx2 (Node.range fn.declaration) argTypes impl.expression resultExpected
                                                                    |> andThen (\bodyType ->
                                                                                -- M1 U2: the annotation holes are CLOSED
                                                                                -- here, at the clause tail, immediately
                                                                                -- after the result unify — the zonk must
                                                                                -- see exactly the ambient demands, and the
                                                                                -- closed record must be in the scheme
                                                                                -- before this clause's
                                                                                -- `annotationNotTooGeneral` reads it.
                                                                                closeTypeHoles name
                                                                                    |> andThen (\typeFixes ->
                                                                                        -- HOLESYNTH U2: the holes this clause recorded are
                                                                                        -- searched HERE, after the result unify and before the
                                                                                        -- rewrite, so the synthesized nodes are the ones the
                                                                                        -- AST carries out of the checker.
                                                                                        synthesizeHoles ctx2 name
                                                                                            |> andThen (\holes ->
                                                                                                resolveAppends ctx.labelBuiltin
                                                                                                    |> andThen (\siteMap ->
                                                                                                        checkNoResidualAppendable (Node.range fn.declaration) (List.foldr TFun bodyType argTypes)
                                                                                                            |> andThen (\_ ->
                                                                                                                annotationNotTooGeneral ctx.env (Node.range fn.declaration) labelBinders typeFixes scheme (List.foldr TFun bodyType argTypes)
                                                                                                                    |> andThen (\_ ->
                                                                                                                        failNonExhaustive
                                                                                                                            |> map
                                                                                                                                (\_ ->
                                                                                                                                    { fn
                                                                                                                                        | declaration =
                                                                                                                                            Node (Node.range fn.declaration)
                                                                                                                                                { impl | expression = rewriteExpr { siteMap | holes = holes } impl.expression }
                                                                                                                                    }
                                                                                                                                )
                                                                                                                    )
                                                                                                            )
                                                                                                    )
                                                                                            )
                                                                                    )
                                                                    )
                                                                    |> orElse
                                                                        (\plainErr ->
                                                                            -- R-RESULT-DISCHARGE (classic GADTs): the
                                                                            -- plain path cannot join a GADT case's
                                                                            -- branches bottom-up (each branch refines
                                                                            -- the result index differently), so when
                                                                            -- the body IS a case and the plain path
                                                                            -- failed, re-check it DECLARATION-DIRECTED:
                                                                            -- each branch body checks against the
                                                                            -- declared result type, with the branch's
                                                                            -- own equations discharged at its result
                                                                            -- (see unifyResultM). Non-GADT programs
                                                                            -- never reach here (plain succeeds), and
                                                                            -- if the retry also fails the HISTORICAL
                                                                            -- error is reported — every pre-existing
                                                                            -- diagnostic is unchanged.
                                                                            case Node.value impl.expression of
                                                                                CaseExpression block2 ->
                                                                                    (inferExpr ctx2 block2.expression
                                                                                        |> andThen (\st2 ->
                                                                                            zonkM st2
                                                                                                |> andThen (\stZ20 ->
                                                                                                    mapM (inferCaseClause ctx2 stZ20 st2 resultExpected) block2.cases
                                                                                                        |> andThen (\pts2 ->
                                                                                                            requireExhaustive ctx2 (Node.range impl.expression) st2 pts2 (List.map Tuple.first block2.cases)
                                                                                                        )
                                                                                                )
                                                                                        )
                                                                                    )
                                                                                        |> andThen
                                                                                            (\_ ->
                                                                                                -- Same tail as the plain path: resolve
                                                                                                -- the retry's `++` sites (the retry is a
                                                                                                -- full re-inference, so its appends
                                                                                                -- must be rewritten too) and reject a
                                                                                                -- residual appendable.
                                                                                                -- M1 U2 + HOLESYNTH U2: the retry is a
                                                                                                -- FULL re-inference, so it recorded this
                                                                                                -- clause's annotation AND expression holes
                                                                                                -- again; both sweeps run here for the same
                                                                                                -- reason they run on the plain path.
                                                                                                closeTypeHoles name
                                                                                                    |> andThen (\typeFixes ->
                                                                                                        synthesizeHoles ctx2 name
                                                                                                            |> andThen (\holes ->
                                                                                                                resolveAppends ctx.labelBuiltin
                                                                                                                    |> andThen (\siteMap ->
                                                                                                                        checkNoResidualAppendable (Node.range fn.declaration) resultExpected
                                                                                                                            |> andThen (\_ ->
                                                                                                                                annotationNotTooGeneral ctx.env (Node.range fn.declaration) labelBinders typeFixes scheme (List.foldr TFun resultExpected argTypes)
                                                                                                                                    |> andThen (\_ ->
                                                                                                                                        failNonExhaustive
                                                                                                                                            |> map
                                                                                                                                                (\_ ->
                                                                                                                                                    { fn
                                                                                                                                                        | declaration =
                                                                                                                                                            Node (Node.range fn.declaration)
                                                                                                                                                                { impl | expression = rewriteExpr { siteMap | holes = holes } impl.expression }
                                                                                                                                                    }
                                                                                                                                                )
                                                                                                                                    )
                                                                                                                            )
                                                                                                                    )
                                                                                                            )
                                                                                                    )
                                                                                            )
                                                                                        |> orElse (\_ -> fail plainErr)

                                                                                _ ->
                                                                                    fail plainErr
                                                                        )
                                                                )
                                                    )
                                            )
                                    )
                            )
                    )



-- ======================= APPENDABLE ZONK & REWRITES =======================


{-| The phase-2 rewrite's inputs: the resolved `++` sites plus the module's
label-term mode. `labelBuiltin` is `Ctx.labelBuiltin` carried into the rewrite
so a module that declares its OWN `Label` constructor never has its
applications turned into bare String literals.

`givens` is the A3 U3 call-site map: one entry per APPLICATION whose head is a
top-level function with `(given C t)` parameters, holding that function's
DOMAIN SHAPE (`Just` the resolved instance for a `given` domain, `Nothing` for
an ordinary one). The rewrite splices the dictionary nodes into the argument
list from that shape — the same splice the checker ran before typechecking, so
the tree the lowering sees is the tree the checker typed.
-}
type alias SiteMap =
    { appends : Dict NodeKey ( String, Node Expression, Node Expression )
    , labelBuiltin : Bool
    , holes : Dict NodeKey ( Node Expression )
    , givens : Dict NodeKey (List (Maybe GivenRef))
    }


resolveAppends : Bool -> M SiteMap
resolveAppends labelBuiltin state =
    resolveSites state.appends Dict.empty state
        |> Result.map
            (Tuple.mapFirst
                (\acc ->
                    { appends = acc
                    , labelBuiltin = labelBuiltin
                    , holes = Dict.empty
                    , givens = Dict.fromList (List.map (\( r, shape ) -> ( keyOf r, shape )) state.givenSites)
                    }
                )
            )


resolveSites : List AppendSite -> Dict NodeKey ( String, Node Expression, Node Expression ) -> InferState -> Result TypeError ( Dict NodeKey ( String, Node Expression, Node Expression ), InferState )
resolveSites sites acc state =
    case sites of
        [] ->
            Ok ( acc, { state | appends = [] } )

        site :: rest ->
            case Rep.zonk state.uni.subst (TVar site.var) of
                TCon "String" [] ->
                    resolveSites rest (Dict.insert (keyOf site.range) ( "String.append", site.left, site.right ) acc) state

                TCon "List" _ ->
                    resolveSites rest (Dict.insert (keyOf site.range) ( "List.append", site.left, site.right ) acc) state

                _ ->
                    Err (Error.atRange site.range "ambiguous (++)" "")


checkNoResidualAppendable : Range -> Type -> M ()
checkNoResidualAppendable range t state =
    case residualAppendable (Rep.zonk state.uni.subst t) of
        Just v ->
            Err (Error.atRange range "ambiguous (++)" ("cannot resolve appendable of type " ++ Rep.pretty (TVar v)))

        Nothing ->
            Ok ( (), state )


{-| OPTION-B soundness (the "(c)" check): a signature whose generic variables
are NOT bound by a `type <name>+ .` prefix is checked with those variables
FLEXIBLE, so a body may specialize them (`f : a -> a / f x = "hello"` binds
`a := String`). Call sites still use the DECLARED scheme (`forall a. a -> a`),
so that specialization would be silently wrong. After inferring the body,
generalize its inferred type `fullType` and reject if the declared scheme is
NOT an instance of it — i.e. if the declared annotation is more general than
what the body actually implements (Elm's "annotation is too general").

The instance test is the standard skolem check: skolemize the declared
scheme's quantifiers, flex-instantiate the body's generalized scheme, unify; a
rigid-bind failure means the body specialized a variable the annotation
promised to keep general.
-}
annotationNotTooGeneral : Env -> Range -> List String -> List ( VarId, Type ) -> Scheme -> Type -> M ()
annotationNotTooGeneral env range labelBinders typeFixes declared fullType state =
    let
        bodyScheme =
            Env.generalize (Rep.zonk state.uni.subst fullType)

        -- M1 U2 — THE HOLE EXEMPTION, scoped to the hole ids of THIS clause and
        -- nothing else (plan §12-ii). A closed annotation hole is PINNED to its
        -- closed record instead of being skolemized: the annotation now MEANS
        -- that record, and the body was checked against it, so skolemizing the
        -- hole would report every positive as "too general". Every OTHER
        -- quantifier is still skolemized exactly as before, which is what keeps
        -- P17b's silent-specialization refusal alive (the TestMain row that
        -- pins a NON-hole signature variable still firing is the detector).
        ( rigidDeclared, st1 ) =
            Env.instantiateRigidExcept typeFixes declared state.uni

        ( flexBody, st2 ) =
            Env.instantiate bodyScheme st1
    in
    case Env.expandAliases env rigidDeclared st2 of
        Err msg ->
            Err (Error.atRange range msg "")

        Ok ( rigidExpanded, st3 ) ->
            case Env.expandAliases env flexBody st3 of
                Err msg ->
                    Err (Error.atRange range msg "")

                Ok ( flexExpanded, st4 ) ->
                    case Uni.unify st4 rigidExpanded flexExpanded of
                        Ok _ ->
                            Ok ( (), state )

                        Err _ ->
                            Err
                                (Error.atRange range
                                    ("annotation is too general: the definition specializes a type variable the annotation promises to keep general"
                                        ++ labelBinderHint labelBinders declared
                                    )
                                    ""
                                )


{-| The named half of the surface rule's refusal: when a signature's record
field IS a label variable (`type l. Label l -> { l : t | rho }`), a body that
treats it as the literal field `l` is refused — and the message must say so,
because the unifier's own words (`type variable a is rigid`) name nothing the
programmer wrote. Only a signature that actually binds a label into a field
position gets the hint; every other "too general" keeps its message.
-}
labelBinderHint : List String -> Scheme -> String
labelBinderHint binders declared =
    if List.isEmpty binders || List.isEmpty (labelFieldVars declared.body) then
        ""

    else
        let
            quoted =
                List.map (\n -> "`" ++ n ++ "`") binders

            verbs =
                if List.length binders == 1 then
                    " is a LABEL VARIABLE"

                else
                    " are LABEL VARIABLES"
        in
        " — " ++ ByteString.join ", " quoted ++ verbs ++ " here: the signature's `type … .` prefix binds the name and its `Label` term names it, so the annotation's record field of that name is the label variable, not the literal field. Rename one of the two, or read the field with `getField`"


{-| Every label variable that occurs in a record's FIELD position (the shape
the surface rule makes): `{ l : t | rho }` with `l` a `KLabel` variable.
-}
labelFieldVars : Type -> List VarId
labelFieldVars t =
    case t of
        TVar _ ->
            []

        TCon _ args ->
            List.concatMap labelFieldVars args

        TApp head args ->
            labelFieldVars head ++ List.concatMap labelFieldVars args

        TFun a b ->
            labelFieldVars a ++ labelFieldVars b

        TTuple ts ->
            List.concatMap labelFieldVars ts

        TRecord row ->
            List.filterMap
                (\( l, _ ) ->
                    case l of
                        LVar v ->
                            if v.kind == KLabel then
                                Just v

                            else
                                Nothing

                        LLit _ ->
                            Nothing
                )
                row.fields
                ++ List.concatMap (\( _, ft ) -> labelFieldVars ft) row.fields

        TLabel _ ->
            []

        TForall qs inner ->
            -- Unreachable (a polytype is never a value's type); kept total. The
            -- binder is opaque: its ids are bound inside.
            List.filter (\v -> not (List.any (\q -> q.id == v.id) qs)) (labelFieldVars inner)


{-| THE DUPLICATE RECORD FIELD'S NAMED REFUSAL (ledger #550). A record's field
labels are its ACCESSORS, so two fields with the same label leave one of them
unreachable (`r.user` reads the first), and the unifier has nothing to say about
it — a row with a repeated label unifies happily. The refusal therefore lives at
the two seats that BUILD a row from source text (a record literal and a record
pattern), where the label list is still in hand and the message can name the
label the programmer wrote. The offending occurrence is the SECOND one, so the
range points at the repeat, not at the definition it duplicates.
-}
duplicateFieldError : Range -> String -> TypeError
duplicateFieldError range label =
    Error.atRange range
        ("a record field label must be defined once: `" ++ label ++ "` is defined twice")
        ("`"
            ++ label
            ++ "` appears more than once in this record's field list. A record's fields are its accessors, so a repeat would leave one of them unreachable (`r."
            ++ label
            ++ "` reads the FIRST); rename one field, or drop the repeat."
        )


{-| The named diagnostic for a literal record SELECTION that a label variable
blocks: the record's own field labels are label VARIABLES (the surface rule
fired), so no field is a literal name the body can select. The unifier's
message here names nothing the programmer wrote, so it is replaced — the range
and detail of the underlying error are kept.
-}
labelFieldError : InferState -> Type -> String -> TypeError -> TypeError
labelFieldError state rt field err =
    case Rep.zonk state.uni.subst rt of
        TRecord row ->
            if List.any (\( l, _ ) -> isLabelVarLabel l) row.fields then
                { err
                    | summary = "record field `" ++ field ++ "` is a label variable here, not a literal field"
                    , detail =
                        "The annotation's record field is the LABEL VARIABLE the signature's `Label "
                            ++ field
                            ++ "` term names (the `type … .` prefix binds it), so the body cannot select it by name. Read it with `getField lbl` and the label term, or rename the field. (unifier: "
                            ++ err.summary
                            ++ ")"
                }

            else
                err

        _ ->
            err


isLabelVarLabel : Label -> Bool
isLabelVarLabel l =
    case l of
        LVar v ->
            v.kind == KLabel

        LLit _ ->
            False


{-| THE LABEL REFERENCE'S NAMED REFUSAL (L1d U2, Q-REF). The context a quote
carries is a record type; a reference `.~lbl.` is licensed only when that record
HAS `lbl` at the hole's type. The plain unifier message names the row's shape but
not the rule the programmer broke, so it is replaced (the underlying error's
range and detail are kept).
-}
labelRefError : InferState -> Type -> Label -> TypeError -> TypeError
labelRefError state ctx label err =
    { err
        | summary = "a label reference needs its label in the code's context"
        , detail =
            "The quote's context is "
                ++ Rep.pretty (Rep.zonk state.uni.subst ctx)
                ++ ", which has no field "
                ++ labelSpelling label
                ++ ". `.~lbl.` stands for the label's TYPE and is licensed only when the quote's `Code ctx τ` records that label; splice a `Code` value instead (a quote is `.~code.`), or let a binder name it: `.[ .\\( "
                ++ labelSpelling label
                ++ " ) -> e ].` removes one label from the context of its body. (unifier: "
                ++ err.summary
                ++ ")"
    }


{-| THE LABEL BINDER'S SPLIT REFUSAL (L1d U2, Q-BIND). The binder removes its
label from the quote's context, so the context must HAVE it: a context that does
not (the body never needed the label, or an earlier binder already removed it)
is refused here rather than silently producing a lambda nothing needs.
-}
binderSplitError : InferState -> Type -> Label -> TypeError -> TypeError
binderSplitError state ctx label err =
    { err
        | summary = "a label binder must name a label the code's context has"
        , detail =
            "The body's context is "
                ++ Rep.pretty (Rep.zonk state.uni.subst ctx)
                ++ ", which has no field "
                ++ labelSpelling label
                ++ ". A binder `.[ .\\( "
                ++ labelSpelling label
                ++ " ) -> e ].` removes ITS label from the context the body's code needs, so the label must be there: name one the code references, or drop the binder. (unifier: "
                ++ err.summary
                ++ ")"
    }


{-| THE LABEL BINDER'S NAME REFUSAL (L1d U2, Q-BIND). The parser accepts any
expression between the binder's parens (U1: a PATTERN would have no expression
image to hand the checker), so this is the rule that makes the prefix a LABEL
binder: a literal `Label "x"` or a variable that is (or becomes) a label term.
-}
binderNameError : Node Expression -> TypeError
binderNameError binder =
    Error.atRange (Node.range binder)
        "a label binder's name must be a label term"
        "`.[ .\\( lbl ) -> e ].` binds a LABEL: write a literal `Label \"x\"`, or a variable already in scope at type `Label l`. A binder names the label its body's references use, so it cannot be an arbitrary expression."


{-| THE UNANNOTATED-BINDER REFUSAL (L1d U2-fix, Q-BIND's diagnostic). A binder
variable that IS in scope but whose type is still an unconstrained variable at
the moment the binder is checked: the quote's body — which would have pinned it
to `Label l` — is inferred afterwards, so the rule "must be a label term" names
the wrong cause. Annotating the parameter is the whole fix (MEASURED: h6
`q lbl = .[ .\\( lbl ) -> .~(Label \"x\"). + 1 ].` -> `7:12 must be a label term`;
with `q : Label l -> …` the same body compiles and renders).
-}
binderUnannotatedError : Node Expression -> String -> TypeError
binderUnannotatedError binder name =
    Error.atRange (Node.range binder)
        "a label binder's name is not yet known to be a label — annotate it"
        ("`"
            ++ name
            ++ "` is in scope, but its type is not determined yet when the binder is checked (the quote's body is inferred after it), so it is not yet known to be a label. Give the parameter a signature that says so (`q : Label l -> …`) and the binder reuses that label, or write a literal binder (`.[ .\\( Label \"x\" ) -> e ].`)."
        )


{-| THE LABEL BINDER'S SCOPE REFUSAL (L1d U2, Q-BIND). A binder's VARIABLE is the
residual's NAME, and the lowering builds that name from the label's run-time
VALUE (`Staging.splice lbl`) — so a name nothing binds has no value to print.
The plan's Q-BIND said a variable binder binds a FRESH label; the lowering is the
arbiter and it cannot honour that, so the checker refuses it here instead of
accepting a program that fails one pass later (MEASURED before this rule:
`.[ .\\( lbl ) -> .~lbl. + 1 ].` typechecked and the lowering answered
`unknown name: lbl`). A literal binder is how a program introduces a name.
-}
binderScopeError : Node Expression -> String -> TypeError
binderScopeError binder name =
    Error.atRange (Node.range binder)
        "a label binder must name a label value in scope"
        ("`"
            ++ name
            ++ "` is not in scope. A binder's variable is the identifier the residual prints, and the residual's text is built from the label VALUE at run time (a label IS its string, A7b), so the name must be a `Label l` the program already has: take the label as a parameter (`q : Label l -> …`) or write a literal binder (`.[ .\\( Label \"x\" ) -> e ].`)."
        )


{-| THE `render` REFUSAL'S NAME (L1d U2, Q-RENDER). `render : Code {} a -> String`
takes CLOSED code, so an open quote's context cannot unify with `{}` — the
unifier's message is about a row, not about the rule. Named here, at the
application, because that is where the door is: the value being rendered still
needs labels no binder has removed.
-}
openCodeError : Ctx -> InferState -> Node Expression -> Type -> List Type -> TypeError -> TypeError
openCodeError ctx state head fnType argTypes err =
    if isRenderRef ctx head then
        case ( Rep.zonk state.uni.subst fnType, List.map (Rep.zonk state.uni.subst) argTypes ) of
            ( TFun (TCon "Code" [ wantedCtx, _ ]) _, [ TCon "Code" [ argCtx, _ ] ] ) ->
                if isClosedContext wantedCtx && isRecordContext argCtx && not (isClosedContext argCtx) then
                    { err
                        | summary = openCodeSummary argCtx
                        , detail =
                            "The value's context is "
                                ++ Rep.pretty argCtx
                                ++ ", and `render` takes `Code {} a` — CLOSED code only. Wrap the quote in a binder that names each label the context holds (`.[ .\\( lbl ) -> … ].`), so every free identifier in the rendered text is bound by a residual lambda of the same name. (unifier: "
                                ++ err.summary
                                ++ ")"
                    }

                else
                    err

            _ ->
                err

    else
        err


{-| Is this application the BUILTIN `render` — the one-way door out of a
`Code {} a`? Answered by RESOLUTION, not by the surface name.

A bare `render` is the builtin only when nothing nearer binds the name, in the
order `resolveScheme` walks (a local, the unit's own top level, then the alias
table — whose `render` row `Lower.Resolve`'s prelude table points at
`Prelude.render`, the key `Type.Builtins` registers the scheme under). A
parameter or top-level function named `render` is an ordinary variable: the
name-based test used to route ITS applications to `applyTypesPlain`, which has
no `TForall` head arm, so a rank-2 parameter named `render` was refused
(`cannot apply (type a. … -> String) to an argument`) while the same program
with the parameter renamed compiled.
-}
isRenderRef : Ctx -> Node Expression -> Bool
isRenderRef ctx node =
    case Node.value node of
        FunctionOrValue modName name ->
            (name == "render")
                && (if List.isEmpty modName then
                        bareRenderIsBuiltin ctx

                    else
                        modName == [ "Prelude" ]
                   )

        _ ->
            False


bareRenderIsBuiltin : Ctx -> Bool
bareRenderIsBuiltin ctx =
    case lookupLocal "render" ctx.locals of
        Just _ ->
            False

        Nothing ->
            case Dict.get "render" ctx.top of
                Just _ ->
                    False

                Nothing ->
                    case resolveImport "render" ctx.aliasTable of
                        Just key ->
                            key == Builtins.renderImpl

                        Nothing ->
                            True


isClosedContext : Type -> Bool
isClosedContext t =
    case t of
        TRecord row ->
            List.isEmpty row.fields
                && (case row.tail of
                        REmpty ->
                            True

                        RVar _ ->
                            False
                   )

        _ ->
            False


{-| Can a BINDER help? Only a RECORD context can lose a label: `Code c a` with a
RIGID `c` (`type c a. Code c a -> String`) has no field to bind, so the named
`render` refusal's advice ("bind each label the context holds") is false there —
the unifier's own words stand instead (L1d U2-fix, the review's h3).
-}
isRecordContext : Type -> Bool
isRecordContext t =
    case t of
        TRecord _ ->
            True

        _ ->
            False


openCodeSummary : Type -> String
openCodeSummary ctx =
    case ctx of
        TRecord row ->
            case List.filterMap (\( l, _ ) -> literalLabelName l) row.fields of
                [ one ] ->
                    "open code cannot be rendered: bind " ++ one ++ " first"

                _ ->
                    "open code cannot be rendered: bind its free labels first"

        _ ->
            "open code cannot be rendered: bind its free labels first"


literalLabelName : Label -> Maybe String
literalLabelName l =
    case l of
        LLit name ->
            Just name

        LVar _ ->
            Nothing


labelSpelling : Label -> String
labelSpelling l =
    case l of
        LLit name ->
            "`" ++ name ++ "`"

        LVar _ ->
            "a label variable"


residualAppendable : Type -> Maybe VarId
residualAppendable t =
    case t of
        TVar v ->
            if v.flex == FAppendable then
                Just v

            else
                Nothing

        TCon _ args ->
            firstJust (List.map residualAppendable args)

        TApp head args ->
            firstJust (residualAppendable head :: List.map residualAppendable args)

        TFun a b ->
            firstJust [ residualAppendable a, residualAppendable b ]

        TTuple ts ->
            firstJust (List.map residualAppendable ts)

        TRecord row ->
            firstJust (List.map (\( _, ft ) -> residualAppendable ft) row.fields)

        TLabel _ ->
            Nothing

        TForall _ inner ->
            -- Unreachable (an `appendable` is resolved at its `++` site before
            -- a polytype could hold one); kept total, and recursing keeps a
            -- future surface honest.
            residualAppendable inner


{-| The phase-2 rewrite: replace resolved `++` sites and the clause's
SYNTHESIZED HOLES (holesynth U2), rewrite `Record.remove` applications, and
unwrap `InsertionValue` markers (recursively).
-}
rewriteExpr : SiteMap -> Node Expression -> Node Expression
rewriteExpr sites (Node range expr) =
    case Dict.get (keyOf range) sites.holes of
        Just synthesized ->
            -- HOLESYNTH U2 (§7-v): the hole this node WAS is replaced by the
            -- term the clause-end sweep synthesized and re-checked. The term is
            -- returned as built: it holds only literals, constructor
            -- applications, tuples, record literals and lambdas — no `++` site
            -- and no `Record.remove` — so it needs no second rewrite pass.
            synthesized

        Nothing ->
            rewriteNoHole sites (Node range expr)


rewriteNoHole : SiteMap -> Node Expression -> Node Expression
rewriteNoHole sites (Node range expr) =
    case expr of
        InsertionValue inner ->
            rewriteExpr sites inner

        _ ->
            case Dict.get (keyOf range) sites.appends of
                Just ( appendFn, left, right ) ->
                    Node range
                        (Application
                            [ Node.empty (FunctionOrValue [] appendFn)
                            , rewriteExpr sites left
                            , rewriteExpr sites right
                            ]
                        )

                Nothing ->
                    Node range (rewriteExprValue sites range expr)


{-| The expression rewrite. `range` is the node's own range, needed only for the
A3 U3 call-site map: the dictionary argument(s) of a `(given C t)` function are
spliced into the head's argument list here, keyed by the APPLICATION's range —
the same splice `inferExpr`'s Application arm ran before typechecking, so the
tree the lowering sees is the tree the checker typed.
-}
rewriteExprValue : SiteMap -> Range -> Expression -> Expression
rewriteExprValue sites range expr =
    case expr of
        UnitExpr ->
            UnitExpr

        Application nodes ->
            case recordRemoveArgs nodes of
                Just ( labelNode, recNode ) ->
                    Application
                        [ Node.empty (FunctionOrValue [ "Prelude" ] "removeFieldImpl")
                        , labelNode
                        , rewriteExpr sites recNode
                        ]

                Nothing ->
                    case ( sites.labelBuiltin, labelLiteralArgs nodes ) of
                        ( True, Just name ) ->
                            -- A label TERM's run-time representation IS its
                            -- string (`labelName` is the identity and
                            -- `Prelude.getField` interns it to match the
                            -- record's symbol keys), so the literal lowers to
                            -- the plain String literal it already carries. A
                            -- module that declares its OWN `Label` constructor
                            -- keeps the ordinary application (the value IS the
                            -- constructor's).
                            Literal name

                        _ ->
                            Application (List.map (rewriteExpr sites) (spliceGivensAt sites range nodes))

        OperatorApplication op dir l r ->
            OperatorApplication op dir (rewriteExpr sites l) (rewriteExpr sites r)

        FunctionOrValue m n ->
            FunctionOrValue m n

        IfBlock c t e ->
            IfBlock (rewriteExpr sites c) (rewriteExpr sites t) (rewriteExpr sites e)

        PrefixOperator op ->
            PrefixOperator op

        Operator op ->
            Operator op

        Integer n ->
            Integer n

        Hex n ->
            Hex n

        Floatable f ->
            Floatable f

        Negation x ->
            Negation (rewriteExpr sites x)

        Literal s ->
            Literal s

        CharLiteral c ->
            CharLiteral c

        TupledExpression xs ->
            TupledExpression (List.map (rewriteExpr sites) xs)

        ParenthesizedExpression x ->
            ParenthesizedExpression (rewriteExpr sites x)

        LetExpression lb ->
            LetExpression
                { declarations = List.map (rewriteLetDecl sites) lb.declarations
                , expression = rewriteExpr sites lb.expression
                }

        CaseExpression cb ->
            CaseExpression
                { expression = rewriteExpr sites cb.expression
                , cases = List.map (\( p, e ) -> ( p, rewriteExpr sites e )) cb.cases
                }

        LambdaExpression lam ->
            LambdaExpression { args = lam.args, expression = rewriteExpr sites lam.expression }

        RecordExpr setters ->
            RecordExpr (List.map (rewriteSetter sites) setters)

        ListExpr xs ->
            ListExpr (List.map (rewriteExpr sites) xs)

        RecordAccess rec n ->
            RecordAccess (rewriteExpr sites rec) n

        RecordAccessFunction n ->
            RecordAccessFunction n

        RecordUpdateExpression base setters ->
            RecordUpdateExpression base (List.map (rewriteSetter sites) setters)

        InsertionValue x ->
            Node.value (rewriteExpr sites x)

        GLSLExpression s ->
            GLSLExpression s

        TypedQuote quote ->
            -- BOTH halves are rewritten: the body (site code, incl. its holes'
            -- splice expressions) and the desugared `Staging.quote` application
            -- the lowering consumes, so a `++` inside a splice is rewritten on
            -- the tree that is actually lowered. A LABEL BINDER (L1d U1) is site
            -- code too — a `Label "x"` literal there lowers as the string it
            -- names, exactly as one in the body does.
            TypedQuote
                { binder = Maybe.map (rewriteExpr sites) quote.binder
                , body = rewriteExpr sites quote.body
                , desugared = rewriteExpr sites quote.desugared
                }

        SpliceHole x ->
            SpliceHole (rewriteExpr sites x)

        -- holesynth U2: the hole's REPLACEMENT is looked up one level up
        -- (`rewriteExpr`'s `holes` table, by the hole's own range) and this arm
        -- is the total fallback: a HoleExpr still here would be one the
        -- clause-end sweep never filled, which cannot happen because a hole
        -- that cannot be filled is a named error before the rewrite runs. The
        -- arm stays TOTAL so a missed seat would fail as "unknown name" at
        -- lowering rather than crash the walk, exactly as U1's sweep required.
        HoleExpr ->
            HoleExpr


labelLiteralArgs : List (Node Expression) -> Maybe String
labelLiteralArgs nodes =
    case nodes of
        [ headNode, labelNode ] ->
            case ( Node.value headNode, Node.value labelNode ) of
                ( FunctionOrValue [] "Label", Literal s ) ->
                    Just s

                _ ->
                    Nothing

        _ ->
            Nothing


recordRemoveArgs : List (Node Expression) -> Maybe ( Node Expression, Node Expression )
recordRemoveArgs nodes =
    case nodes of
        headNode :: labelNode :: recNode :: [] ->
            case ( Node.value headNode, Node.value labelNode ) of
                ( FunctionOrValue [ "Record" ] "remove", Literal s ) ->
                    Just ( Node (Node.range labelNode) (Literal s), recNode )

                ( FunctionOrValue [ "Record" ] "remove", CharLiteral c ) ->
                    Just ( Node (Node.range labelNode) (Literal (ByteString.fromChar c)), recNode )

                _ ->
                    Nothing

        _ ->
            Nothing


rewriteSetter : SiteMap -> Node RecordSetter -> Node RecordSetter
rewriteSetter sites (Node r ( field, val )) =
    Node r ( field, rewriteExpr sites val )


rewriteLetDecl : SiteMap -> Node LetDeclaration -> Node LetDeclaration
rewriteLetDecl sites (Node r decl) =
    Node r
        (case decl of
            LetFunction fn ->
                LetFunction (rewriteFnExpr sites fn)

            LetDestructuring pat e ->
                LetDestructuring pat (rewriteExpr sites e)
        )


rewriteFnExpr : SiteMap -> Function -> Function
rewriteFnExpr sites fn =
    case fn.declaration of
        Node r impl ->
            { fn | declaration = Node r { impl | expression = rewriteExpr sites impl.expression } }



-- ======================= FILE REBUILD =======================


rebuildFile : Dict NodeKey Function -> File.File -> File.File
rebuildFile rewritten file =
    { file | declarations = List.map (rewriteDecl rewritten) file.declarations }


rewriteDecl : Dict NodeKey Function -> Node Declaration -> Node Declaration
rewriteDecl rewritten (Node r decl) =
    case decl of
        FunctionDeclaration fn ->
            case Dict.get (keyOf r) rewritten of
                Just fn2 ->
                    Node r (FunctionDeclaration fn2)

                Nothing ->
                    Node r decl

        _ ->
            Node r decl



-- ======================= HELPERS =======================


moduleNameOf : File.File -> List String
moduleNameOf file =
    case file.moduleDefinition of
        Node _ modDef ->
            SyntaxModule.moduleName modDef


nodeString : Node String -> String
nodeString (Node _ s) =
    s


joinName : List String -> String
joinName =
    ByteString.join "."


{-| A node identity key: the node's FULL range (start + end).  The START alone
is not unique (a parent node's range starts where its leftmost child's does),
which would make `++`-site matching rewrite the wrong node and loop.
-}
type alias NodeKey =
    String


keyOf : Range -> NodeKey
keyOf range =
    ByteString.fromInt range.start.row
        ++ ":"
        ++ ByteString.fromInt range.start.column
        ++ "-"
        ++ ByteString.fromInt range.end.row
        ++ ":"
        ++ ByteString.fromInt range.end.column


memberById : Int -> List VarId -> Bool
memberById id vars =
    List.any (\v -> v.id == id) vars


dedupeIds : List VarId -> List VarId
dedupeIds xs =
    List.foldl (\v acc -> if memberById v.id acc then acc else acc ++ [ v ]) [] xs


dedupeInts : List Int -> List Int
dedupeInts xs =
    List.foldl (\n acc -> if List.member n acc then acc else acc ++ [ n ]) [] xs


firstJust : List (Maybe a) -> Maybe a
firstJust xs =
    case xs of
        [] ->
            Nothing

        Just a :: _ ->
            Just a

        Nothing :: rest ->
            firstJust rest
