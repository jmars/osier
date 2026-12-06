module Type.Synthesize exposing
    ( Sandbox
    , Block(..)
    , CloseBlock(..)
    , closeRow
    , Attempt
    , depthLimit
    , search
    , blockOf
    , describeCandidates
    , renderType
    )

{-| HOLE SYNTHESIS (holesynth U2): the bounded, deterministic, type-directed
search that fills an expression-position hole `_` (`Expression.HoleExpr`) with a
term, given the hole's ZONKED type.

WHERE IT RUNS. `Type.Infer` records every hole's fresh type variable while the
clause's body is inferred, and runs this search ONCE per clause, at the clause's
END — after `unifyClauseResultM` has bound the body's type against the
signature's result. That timing is the whole reason `f : Color; f = _` works
(`Type.Infer.synthesizeHoles`, plan §7-iii).

THE TERM SPACE at a target type τ (zonked against the sandbox substitution):

  * `Int`/`Float`/`String`/`Char`/`()` — the fixed default literal `0` / `0.0` /
    `""` / `' '` / `()` (the owner's D1: without it only nullary-ADT holes land,
    and a record or lambda hole cannot bottom out);
  * an ADT `TCon name args` — the type's constructors, enumerated exactly as the
    exhaustiveness/refutation check enumerates them (`Type.Exhaustive.ctorsOf`,
    so `Bool` and `List` come from the same table the coverage check reads) and
    PRUNED by the refutation rule: a constructor whose RESULT type does not
    unify with τ is impossible at that index and is not a candidate. Each
    surviving constructor's arguments are recursive holes at depth-1;
  * `TTuple ts` — the tuple literal of recursive holes;
  * `TRecord row` — the record literal over the row's fields, each a recursive
    hole (an OPEN flex row tail is fine: the re-check closes it);
  * `TFun a b` — a lambda `\holeArgN -> <hole at b>`, or an in-scope value whose
    instantiated type is τ (fully applied to nothing — the long-normal-form
    restriction).
  * at `TVar` (flex or rigid), `TForall` and `TLabel` — nothing: those are the
    named refusals `blockOf` classifies, reported by `Type.Infer` by name.

BOUND AND TERMINATION. `depthLimit` (D=3, plan D3) bounds the recursion: every
recursive call is on a SUBTERM of τ (a constructor argument, a tuple/record
field, a lambda codomain) at depth-1, so the induction is on the depth and the
search terminates. The candidate set per node is finite (the type's own
constructors, plus the in-scope value list), so the tree is finitely branching.
Depth alone is not a completeness claim: a failure is a NAMED error listing the
candidates tried (`Type.Infer`'s diagnostic), never a bottom and never a loop.

THE SANDBOX, AND WHY IT IS NOT A NEW TYPING RULE. All pruning unification runs
on a COPY of the live unifier state (`Sandbox.uni` is the live `Uni.State` with
this search's own bindings layered on it), so nothing the search decides reaches
the live substitution: the ONE thing that types the synthesized term is the
ordinary re-check in `Type.Infer` (`inferExpr` on the built term, unified with
the hole's variable). Because the copy carries the LIVE rigid set, the global
unification path still refuses to bind a skolem
(`Type.Unify.unify`/`bindVar`'s `RigidVar`): a hole at a rigid target is pruned
here and refused by name there. That is plan §7-i/ii: the search may only
PROPOSE; the ordinary rules decide.

DETERMINISM. The candidate order is fixed — declaration/`Dict` order for
constructors within one arity, nullary constructors before `n`-ary ones
(`sortByArity` is stable, so equal arities keep the table's order), the atom
literal before any constructor, `[]`/`True` from the builtin tables, the
lambda before a function value, `True`/`False` from the checker's own literal
seat, locals before top-level bindings (innermost first), and `Dict.toList`'s
key order for the rest. Two compiles of one program
therefore propose the same terms and emit the same text (plan §7-iv).

THIS MODULE IS PURE and must stay free of `Lower.*` imports: it is a selfhost
source (`selfhost/manifest.json`) and is unit-tested from `src/TestMain.elm`.

-}

import Dict exposing (Dict)
import Elm.Syntax.Expression as Expression exposing (Expression(..))
import Elm.Syntax.Node as Node exposing (Node(..))
import Elm.Syntax.Pattern as Pattern exposing (Pattern(..))
import IntegerLiteral exposing (IntegerLiteral(..))
import Set exposing (Set)
import Type.Env as Env exposing (Env, Scheme)
import Type.Exhaustive as Exhaustive
import Type.Representation as Rep exposing (Flex(..), Kind(..), Label(..), Row, RowTail(..), Type(..), VarId)
import Type.Unify as Uni


{-| D3 (plan §9): the depth bound, a CONSTANT in v1. A flag is a later unit;
tuning it means changing this one line.
-}
depthLimit : Int
depthLimit =
    3


{-| What the search needs to know about its surroundings. `uni` is the live
unifier state COPIED — the search's bindings stay in the copy (see the module
header). `next` is this search's own NEGATIVE fresh-id counter (constructor
schemes are freshened below every live id, so a freshened quantifier can never
collide with one the live state owns). `values` are the value references the
clause may SPELL (innermost local first, then the unit's top-level bindings),
`localNames` and `spellable` keep a candidate from naming a binding that a
local shadows, and `excluded` is the clause's own name (a hole filled with its
own definition is a loop, not a value).
-}
type alias Sandbox =
    { env : Env
    , uni : Uni.State
    , next : Int
    , values : List ( String, Scheme )
    , localNames : List String
    , excluded : String
    , spellable : String -> Bool
    }


{-| The named refusals a target type can earn BEFORE the search runs (plan §3
and §9's parked cases). `Type.Infer` turns each into its own diagnostic.
-}
type Block
    = Undetermined
    | RigidTarget
    | PolyTarget


{-| One node's outcome: the term and the advanced sandbox when a candidate
succeeded, plus the candidate labels tried (the failure diagnostic's list).
-}
type alias Attempt =
    { found : Maybe ( Node Expression, Sandbox )
    , tried : List String
    }


{-| The refusal a target type earns by ITS OWN SHAPE, or `Nothing` when the
search is the right move. A target still flexible after the clause was checked
is UNDERDETERMINED (nothing constrains the hole); a rigid variable is a
signature skolem the search may never bind; a `TForall` target is parked in v1.
-}
blockOf : Sandbox -> Type -> Maybe Block
blockOf sb target =
    case Rep.zonk sb.uni.subst target of
        TVar v ->
            if Set.member v.id sb.uni.rigid then
                Just RigidTarget

            else
                Just Undetermined

        TForall _ _ ->
            Just PolyTarget

        _ ->
            Nothing


{-| The target's rendering for a diagnostic (`Rep.pretty`: the checker's own
spelling of a type, variables as letters, so the message reads like the
signature the programmer wrote).
-}
renderType : Type -> String
renderType =
    Rep.pretty


{-| M1 U2 — WHY A HOLE'S ROW COULD NOT BE CLOSED. Each case is a DIFFERENT named
refusal (`Type.Infer` turns it into a diagnostic at the hole's own range), so a
reader can tell them apart:

  * `CloseUndetermined` — the hole is still a bare flexible variable: nothing in
    the body demanded a field of it, so there is no record to close.
  * `CloseRigid` — the shape contains a RIGID variable (a signature skolem, a
    GADT index, a `type`-bound name). Closing over it would let a hole
    specialize what the annotation promised to keep general.
  * `CloseNonRow` — the demands bound the hole to something that is not a
    record at all (a `number`/`comparable` variable, a function, an ADT), so
    there is no row to close.
  * `CloseShared` — the hole's row TAIL (or the hole itself) is ANOTHER pending
    hole's variable: two holes that share a row cannot both be closed
    independently, and closing the first over the second would silently pick a
    shape for both.
-}
type CloseBlock
    = CloseUndetermined
    | CloseRigid
    | CloseNonRow
    | CloseShared


{-| THE CLOSE (M1 U2): given the live unifier state and the other pending
holes' variables, the closed form of a hole's ZONKED type — every record row
tail in the shape replaced by `REmpty` — or the named refusal above.

WHY THIS IS SOUND AND WHY IT IS ONLY INSPECTION. Closing a row is a guarded
flex bind: the guards are the four cases; once they pass, replacing `RVar t` by
`REmpty` is exactly the binding the ordinary unifier makes when an open record
meets a closed one. This function therefore does NOT touch the state — it
RETURNS the closed type, and the caller (`Type.Infer.closeOneTypeHole`) performs
the actual binding by `Uni.unify`ing the hole's zonked shape with this type.
That keeps the one substitution writer in the tree (`Type.Unify`) the only
writer, and makes the direction of the narrowing explicit: the closed type is
the more specific side.

The recursion covers the WHOLE shape (constructor arguments, function types,
tuples, record fields), so a hole whose demand reached a nested record
(`req.a.b`) closes every row the demand created, not just the outermost one.
-}
closeRow : Uni.State -> List VarId -> Type -> Result CloseBlock Type
closeRow uni others target =
    closeTop uni others (Rep.zonk uni.subst target)


{-| THE TOP of the hole's shape must BE a record. A bare flexible variable has
no row to close (`CloseUndetermined`); a flex-MARKED variable or any other type
constructor is the "constrained to something that is not a record row" refusal;
a polytype is refused as rigid. (Nested field types are NOT held to this — see
`closeType`: a field may be a number variable, a list, a function.)
-}
closeTop : Uni.State -> List VarId -> Type -> Result CloseBlock Type
closeTop uni others t =
    case t of
        TVar v ->
            if isOneOf others v then
                Err CloseShared

            else if Uni.isRigid uni v then
                Err CloseRigid

            else if v.flex == FNone then
                Err CloseUndetermined

            else
                Err CloseNonRow

        TRecord row ->
            closeRecord uni others row

        TForall _ _ ->
            Err CloseRigid

        _ ->
            Err CloseNonRow


{-| A NESTED position: close every record row inside it, refuse on a rigid
variable (closing over a skolem would specialize what the annotation keeps
general) and on another pending hole's variable (the two-hole interaction), and
ALLOW an ordinary flexible variable — that is an unconstrained field type, which
the scheme rewrite quantifies.
-}
closeType : Uni.State -> List VarId -> Type -> Result CloseBlock Type
closeType uni others t =
    case t of
        TVar v ->
            if isOneOf others v then
                Err CloseShared

            else if Uni.isRigid uni v then
                Err CloseRigid

            else
                Ok (TVar v)

        TCon name args ->
            case closeList uni others args of
                Err block ->
                    Err block

                Ok closed ->
                    Ok (TCon name closed)

        TFun a b ->
            case closeType uni others a of
                Err block ->
                    Err block

                Ok ca ->
                    case closeType uni others b of
                        Err block ->
                            Err block

                        Ok cb ->
                            Ok (TFun ca cb)

        TTuple ts ->
            case closeList uni others ts of
                Err block ->
                    Err block

                Ok closed ->
                    Ok (TTuple closed)

        TRecord row ->
            closeRecord uni others row

        TLabel name ->
            -- A literal label carries no variable, so nothing to guard.
            Ok (TLabel name)

        TApp head args ->
            -- A stuck application closes like a constructor's: the head is a
            -- variable (a rigid one refuses exactly as a bare variable does).
            case closeType uni others head of
                Err block ->
                    Err block

                Ok chead ->
                    case closeList uni others args of
                        Err block ->
                            Err block

                        Ok closed ->
                            Ok (TApp chead closed)

        TForall _ _ ->
            Err CloseRigid


closeList : Uni.State -> List VarId -> List Type -> Result CloseBlock (List Type)
closeList uni others ts =
    case ts of
        [] ->
            Ok []

        t :: rest ->
            case closeType uni others t of
                Err block ->
                    Err block

                Ok c ->
                    case closeList uni others rest of
                        Err block ->
                            Err block

                        Ok cs ->
                            Ok (c :: cs)


{-| A record: close each field's type (nested) and REPLACE the row tail by
`REmpty`, which is the narrowing. The binding itself happens in the caller's
`Uni.unify` of this type against the hole's zonked shape.
-}
closeRecord : Uni.State -> List VarId -> Row -> Result CloseBlock Type
closeRecord uni others row =
    case closeList uni others (List.map Tuple.second row.fields) of
        Err block ->
            Err block

        Ok closedFields ->
            case closeTail uni others row.tail of
                Err block ->
                    Err block

                Ok tail ->
                    Ok (TRecord { fields = List.map2 (\field ct -> ( Tuple.first field, ct )) row.fields closedFields, tail = tail })


{-| A row TAIL: `REmpty` is already closed (the body demanded a closed record,
so there is nothing to narrow); `RVar t` is narrowed to `REmpty` after the two
guards. Note what the ZONK already did: the shape arrives zonked, so a tail
variable bound to a record has been SPLICED into the field list and one bound to
a non-row cannot exist at all (the substitution is kinded — `KRow` variables
bind to rows only), which is why there is no third case here.
-}
closeTail : Uni.State -> List VarId -> RowTail -> Result CloseBlock RowTail
closeTail uni others tail =
    case tail of
        REmpty ->
            Ok REmpty

        RVar t ->
            if isOneOf others t then
                Err CloseShared

            else if Uni.isRigid uni t then
                Err CloseRigid

            else
                Ok REmpty


isOneOf : List VarId -> VarId -> Bool
isOneOf vars v =
    List.any (\other -> other.id == v.id) vars


{-| The candidate list as the diagnostic's detail: `C/1, D/0`, or `(none)`.
-}
describeCandidates : List String -> String
describeCandidates tried =
    if List.isEmpty tried then
        "(none)"

    else
        ByteString.join ", " tried


{-| The search: a term of the target type at most `depth` levels deep, with the
advanced sandbox, or the candidates tried at THIS node.
-}
search : Sandbox -> Int -> Type -> Attempt
search sb depth target =
    if depth <= 0 then
        nothing

    else
        case Rep.zonk sb.uni.subst target of
            TCon "Int" [] ->
                literal sb (Integer (SmallInteger 0)) "0"

            TCon "Float" [] ->
                literal sb (Floatable 0) "0.0"

            TCon "String" [] ->
                literal sb (Literal "") "\"\""

            TCon "Char" [] ->
                literal sb (CharLiteral ' ') "' '"

            TCon "()" [] ->
                literal sb UnitExpr "()"

            TCon "List" _ ->
                -- The empty list literal needs no NAME: `[]` and `::` are
                -- EXHAUSTIVE's builtin rows (there is no `List` constructor
                -- scheme), and the checker resolves `::` only as an OPERATOR, so
                -- an application of it would not re-check. The literal form is
                -- the one term the rules already accept, and it is nullary —
                -- first in the order, as the builtin table's `[]` row is.
                literal sb (ListExpr []) "[]"

            TCon _ _ ->
                searchConstructors sb depth target

            TFun _ cod ->
                searchFunction sb depth target cod

            TTuple ts ->
                searchTuple sb depth ts

            TRecord row ->
                searchRecord sb depth row

            _ ->
                nothing


{-| A single term with no sub-hole (`0`, `""`, `()`, ...). -}
literal : Sandbox -> Expression -> String -> Attempt
literal sb expr label =
    { found = Just ( Node.empty expr, sb )
    , tried = [ label ]
    }


{-| Constructor candidates at an ADT target: the refutation prunes the
IMPOSSIBLE ones (a constructor whose result index cannot unify with τ), then the
survivors are tried in (arity, table) order with their arguments as recursive
holes.
-}
searchConstructors : Sandbox -> Int -> Type -> Attempt
searchConstructors sb depth zt =
    let
        ( ctors, next2 ) =
            Exhaustive.ctorsOf sb.env sb.next zt

    in
    tryConstructorList { sb | next = next2 } (depth - 1) zt (sortByArity ctors)


{-| Sort constructors by ARITY, stably (equal arities keep the table's order) —
the candidate order plan §3 fixes for determinism.

This is a hand-written insertion sort on purpose: the Osier subset has NO
`List.sortBy` (`Mid/Rt.elm` records the emitter's own `unknown name: List.sortBy`
for the same reason), and this module is a selfhost source. `<=` on the arity is
what makes it STABLE: an equal-arity constructor is inserted AFTER the ones
already placed.
-}
sortByArity : List Exhaustive.Ctor -> List Exhaustive.Ctor
sortByArity ctors =
    List.foldl insertByArity [] ctors


insertByArity : Exhaustive.Ctor -> List Exhaustive.Ctor -> List Exhaustive.Ctor
insertByArity ctor sorted =
    case sorted of
        [] ->
            [ ctor ]

        first :: rest ->
            if List.length first.args <= List.length ctor.args then
                first :: insertByArity ctor rest

            else
                ctor :: sorted


tryConstructorList : Sandbox -> Int -> Type -> List Exhaustive.Ctor -> Attempt
tryConstructorList sb depth zt ctors =
    case ctors of
        [] ->
            nothing

        ctor :: rest ->
            case tryConstructor sb depth zt ctor of
                Just ( term, sb2 ) ->
                    { found = Just ( term, sb2 )
                    , tried = [ ctorLabel ctor ]
                    }

                Nothing ->
                    let
                        after =
                            tryConstructorList sb depth zt rest
                    in
                    { after | tried = ctorLabel ctor :: after.tried }


ctorLabel : Exhaustive.Ctor -> String
ctorLabel ctor =
    ctor.name ++ "/" ++ ByteString.fromInt (List.length ctor.args)


{-| One constructor candidate: pruned by the refutation rule (its result type
unified with τ on the SANDBOX state, so a rigid index refuses here), then its
arguments — zonked through that pruning — are recursive holes.
-}
tryConstructor : Sandbox -> Int -> Type -> Exhaustive.Ctor -> Maybe ( Node Expression, Sandbox )
tryConstructor sb depth zt ctor =
    if List.member ctor.name sb.localNames || not (sb.spellable ctor.name) then
        Nothing

    else
        case Uni.unify sb.uni ctor.result zt of
            Err _ ->
                Nothing

            Ok uni2 ->
                let
                    args =
                        List.map (Rep.zonk uni2.subst) ctor.args
                in
                case searchList { sb | uni = uni2 } depth args of
                    Nothing ->
                        Nothing

                    Just ( terms, sb2 ) ->
                        Just ( application ctor.name terms, sb2 )


{-| A constructor application: the bare (unqualified) name — the same spelling
`spellable` proved resolvable from the clause — applied to its synthesized
arguments, or the constructor itself when it is nullary. `Node.empty` is what
the checker's other synthesized nodes use (the lowerer needs no range).
-}
application : String -> List (Node Expression) -> Node Expression
application name terms =
    case terms of
        [] ->
            Node.empty (FunctionOrValue [] name)

        _ ->
            Node.empty (Application (Node.empty (FunctionOrValue [] name) :: terms))


{-| A FUNCTION target: the lambda first (a pattern variable the clause cannot
shadow, and a body synthesized at the codomain), then an in-scope value whose
instantiated type unifies with τ. The value candidates carry no arguments — a
hole is filled with a λ-normal term, not an arbitrary call (the long-normal-form
restriction the module header states).
-}
searchFunction : Sandbox -> Int -> Type -> Type -> Attempt
searchFunction sb depth zt cod =
    case (search sb (depth - 1) cod).found of
        Just ( body, sb2 ) ->
            { found =
                Just
                    ( Node.empty
                        (LambdaExpression
                            { args = [ Node.empty (VarPattern (parameterName sb 0)) ]
                            , expression = body
                            }
                        )
                    , sb2
                    )
            , tried = [ "lambda" ]
            }

        Nothing ->
            tryValueList sb zt sb.values [ "lambda" ]


{-| A lambda parameter's name: never one of the clause's locals or values, so
the synthesized body cannot be captured by it.
-}
parameterName : Sandbox -> Int -> String
parameterName sb n =
    let
        candidate =
            "holeArg" ++ ByteString.fromInt n
    in
    if List.member candidate sb.localNames || List.member candidate (List.map Tuple.first sb.values) then
        parameterName sb (n + 1)

    else
        candidate


tryValueList : Sandbox -> Type -> List ( String, Scheme ) -> List String -> Attempt
tryValueList sb zt values tried =
    case values of
        [] ->
            { found = Nothing, tried = tried }

        ( name, scheme ) :: rest ->
            if name == sb.excluded then
                tryValueList sb zt rest (tried ++ [ name ])

            else
                case tryValue sb zt name scheme of
                    Just ( term, sb2 ) ->
                        { found = Just ( term, sb2 ), tried = tried ++ [ name ] }

                    Nothing ->
                        tryValueList sb zt rest (tried ++ [ name ])


{-| One value candidate: its scheme instantiated AFresh on the sandbox (aliases
expanded, as the checker's own `resolveValue` does), then unified with τ. A
failure discards everything it bound.
-}
tryValue : Sandbox -> Type -> String -> Scheme -> Maybe ( Node Expression, Sandbox )
tryValue sb zt name scheme =
    let
        ( raw, uni2 ) =
            Env.instantiate scheme sb.uni
    in
    case Env.expandAliases sb.env raw uni2 of
        Err _ ->
            Nothing

        Ok ( t, uni3 ) ->
            case Uni.unify uni3 t zt of
                Err _ ->
                    Nothing

                Ok _ ->
                    Just ( Node.empty (FunctionOrValue [] name), { sb | uni = uni3 } )


searchTuple : Sandbox -> Int -> List Type -> Attempt
searchTuple sb depth ts =
    case searchList sb depth ts of
        Nothing ->
            nothing

        Just ( terms, sb2 ) ->
            { found = Just ( Node.empty (TupledExpression terms), sb2 ), tried = [ "tuple" ] }


{-| A RECORD target: one literal field per row field, each a recursive hole. Two
shapes have no term: a LABEL VARIABLE (the field's name is not determined by the
target) and a RIGID row tail (the literal is closed, so it would have to bind
the skolem — the unifier refuses that, and the search must not propose it).
-}
searchRecord : Sandbox -> Int -> Row -> Attempt
searchRecord sb depth row =
    if List.isEmpty row.fields || List.any (\( label, _ ) -> isLabelVar label) row.fields then
        nothing

    else if rigidTail sb row.tail then
        nothing

    else
        case searchFields sb depth row.fields of
            Nothing ->
                nothing

            Just ( setters, sb2 ) ->
                { found = Just ( Node.empty (RecordExpr setters), sb2 ), tried = [ "record" ] }


isLabelVar : Label -> Bool
isLabelVar label =
    case label of
        LVar _ ->
            True

        LLit _ ->
            False


rigidTail : Sandbox -> RowTail -> Bool
rigidTail sb tail =
    case tail of
        REmpty ->
            False

        RVar v ->
            Set.member v.id sb.uni.rigid


searchFields : Sandbox -> Int -> List ( Label, Type ) -> Maybe ( List (Node Expression.RecordSetter), Sandbox )
searchFields sb depth fields =
    case fields of
        [] ->
            Just ( [], sb )

        ( label, t ) :: rest ->
            case (search sb depth t).found of
                Just ( term, sb2 ) ->
                    case searchFields sb2 depth rest of
                        Just ( setters, sb3 ) ->
                            Just ( Node.empty ( Node.empty (Rep.labelName label), term ) :: setters, sb3 )

                        Nothing ->
                            Nothing

                Nothing ->
                    Nothing


searchList : Sandbox -> Int -> List Type -> Maybe ( List (Node Expression), Sandbox )
searchList sb depth ts =
    case ts of
        [] ->
            Just ( [], sb )

        t :: rest ->
            case (search sb depth t).found of
                Just ( term, sb2 ) ->
                    case searchList sb2 depth rest of
                        Just ( terms, sb3 ) ->
                            Just ( term :: terms, sb3 )

                        Nothing ->
                            Nothing

                Nothing ->
                    Nothing


nothing : Attempt
nothing =
    { found = Nothing, tried = [] }
