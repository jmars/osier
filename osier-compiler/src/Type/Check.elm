module Type.Check exposing (checkUnits, checkBuiltins, checkUserGroup, checkUserGroupHatch)

{-| S6 pipeline orchestration: typecheck every compilation unit in DEPENDENCY
order and return the checker-REWRITTEN `File`s (the three surgical rewrites
from `Type.Infer`), ready for the existing lowering path.

`Lower.Module.compileSources` calls this after `collectAll`; it must live in its
own module (not `Lower.Module`, not `Type.Env`) because it imports `Type.Infer`,
which imports the shared alias tables from `Lower.Resolve` — and
`Lower.Module` imports `Type.Check`, so the only acyclic arrangement is:

    Lower.Module -> Type.Check -> Type.Infer -> Lower.Resolve -> Lower.Expr

The merged environment is built UP FRONT from every unit's signatures / ADT
constructor argument types / type aliases (exactly what `Env.collectFile`
collects).  Units are then checked in dependency order; each unit's inferred
schemes (its generalized unsignatured top-level functions) are merged back into
the environment so DOWNSTREAM units can resolve them.  This ordering is what
makes `Prelude`'s unsignatured `map`/`filter`/`compare`/`sum`/... resolvable
from `Dict`/`Set`/the fixtures even though `run.js` appends `Prelude` AFTER the
user units.

Reordering: the built-in modules go first in a fixed canonical order
(`canonicalOrder`: Prelude, Runtime, and the core-libs it lists —
dependencies satisfied: Prelude before Runtime/core-libs; JsArray before
Array; Dict before Set); a corpus core-lib absent from that list (today
`Str`) is topologically sorted with the user units instead, by their parsed
`import` lists (CLI order preserved for independent modules; a cycle is an
error).

TRUSTED UNITS: `JsArray` and `Array` are trusted-skipped (their bodies are NOT
checked) for two documented reasons, both discovered during planning:
  * `JsArray`'s body uses the VM vector prims, whose uniform-poly `JsArray a`
    schemes lie about slot 0 (an `Int` element count), so `length a = vectorGet
    a 0` cannot be typed as `JsArray a -> Int`.
  * `Array`'s ADT/alias annotations reference the undeclared opaque `JsArray`
    type unqualified AND it calls `JsArray.*` functions (unsignatured in the
    skipped `JsArray` unit), so its body has no resolvable schemes for those
    calls.  Its SIGNATURES are still collected (clean public API), so fixtures
    using `Array.foldl`/`get`/`push`/... typecheck normally.

-}

import Dict exposing (Dict)
import Elm.Syntax.File as File
import Elm.Syntax.Module as SyntaxModule
import Elm.Syntax.Node as Node exposing (Node(..))
import Elm.Syntax.Range exposing (Range)
import Frontend.Lift as Lift
import Type.Env as Env exposing (Env, Scheme)
import Type.Error as Error
import Type.HoleModel as HoleModel exposing (HoleHatch, HoleRequest)
import Type.Infer as Infer
import Type.Representation exposing (Type)


{-| Check all units in dependency order; return the rewritten files (same
length, dependency-ordered).  Errors are already rendered (`type error at ...`
for inference failures, a plain message for import cycles).
-}
checkUnits : List File.File -> Result String (List File.File)
checkUnits files =
    let
        -- Lift recursive local `let` groups BEFORE inference (see Frontend.Lift):
        -- the checker's sequential `let` cannot see a helper's own name, so the
        -- lift hoists each recursive group to the top level first.
        lifted =
            List.map Lift.liftFile files

        env0 =
            List.foldl (\f env -> Env.merge env (Env.collectFile f)) Env.empty lifted
    in
    orderUnits lifted
        |> Result.andThen (\ordered -> checkInOrder env0 ordered [])


{-| Check ONLY the builtin corpus (the nine canonical modules): build the
environment up front from their signatures, check them in canonical order, and
return BOTH the final environment (env0 ++ every inferred builtin scheme, e.g.
`Prelude`'s unsignatured `map`/`compare`, `Runtime`'s `worker`/`task*`) and the
checker-rewritten corpus files.  The environment is what every user group is
then checked against — built ONCE per process, not per fixture.

`nodeTypes` (monomorphisation S2/M0b) is ADDITIVE: the per-node/per-binder type
record `Type.Infer` now attaches to every checked unit, keyed by MODULE NAME
(ranges are only unique within one file — a `Range` alone cannot name a corpus
unit's node).  Trusted-skipped units (`JsArray`, `Array` — see above) are
ABSENT from the dict: no inference ran for them, so no node-type source exists,
which is the deny-by-default fact a consumer must see (a missing key means "no
source", never "checked and empty").  `env`/`files` are unchanged.
-}
checkBuiltins : List File.File -> Result String { env : Env, files : List File.File, nodeTypes : Dict String (List ( Range, Type )), refinedVars : Dict String (List Int) }
checkBuiltins files =
    let
        lifted =
            List.map Lift.liftFile files

        env0 =
            List.foldl (\f env -> Env.merge env (Env.collectFile f)) Env.empty lifted
    in
    orderUnits lifted
        |> Result.andThen (\ordered -> checkInOrderEnv env0 ordered [])
        |> Result.map
            (\( env, checked ) ->
                { env = env
                , files = List.map .file checked
                , nodeTypes = collectNodeTypes checked
                , refinedVars = collectRefinedVars checked
                }
            )


{-| One ordered unit as checked: the rewritten file plus its node-type record.
`nodeTypes = Nothing` marks a TRUSTED-SKIPPED unit (no inference ran — the
absence-of-source case, distinct from a checked unit that recorded no nodes).
-}
type alias CheckedUnitInOrder =
    { file : File.File
    , nodeTypes : Maybe (List ( Range, Type ))
    , refinedVars : Maybe (List Int)
    }


collectNodeTypes : List CheckedUnitInOrder -> Dict String (List ( Range, Type ))
collectNodeTypes checked =
    List.foldl
        (\c acc ->
            case c.nodeTypes of
                Just nts ->
                    Dict.insert (moduleNameStr c.file) nts acc

                Nothing ->
                    acc
        )
        Dict.empty
        checked


{-| S5/M2: the per-unit `refinedTypeEqs` variable sets (see
`Type.Infer.refinedVarsOf`), keyed by module name exactly like `nodeTypes` —
the var-id namespace is per-unit, so the specialiser intersects a defun's
binder-type variables with ITS OWN unit's set only. Trusted-skipped units are
ABSENT (no inference ran).
-}
collectRefinedVars : List CheckedUnitInOrder -> Dict String (List Int)
collectRefinedVars checked =
    List.foldl
        (\c acc ->
            case c.refinedVars of
                Just vs ->
                    Dict.insert (moduleNameStr c.file) vs acc

                Nothing ->
                    acc
        )
        Dict.empty
        checked


{-| Check ONE user group (1-2 fixture modules) against the GIVEN builtin
environment.  The group's own signatures/ctors/aliases are collected up front
(so cross-module references inside the group resolve exactly as in `checkUnits`
regardless of topological order), the group is topologically sorted, and each
unit is checked — its inferred schemes merge back into the env only within the
group (each group is independent).  Returns the rewritten group files.
-}
checkUserGroup : Env -> List File.File -> Result String (List File.File)
checkUserGroup env files =
    Tuple.first (checkUserGroupHatch HoleModel.noHatch env files)


{-| M3 U1 — the SAME group check with the hole hatch in scope, and with the
REQUESTS a refused hole produced handed back EVEN WHEN the group fails: the
driver's phase 1 needs them for the group it is about to answer, and a group
that failed is exactly the one that has them (plan §3 1d, §5-vi).

The pair is deliberate. `Err` carries the group's refusal — the same
`Error.render`ed message `checkUserGroup` gives — and the second component is
whatever the run learned before it stopped, because a `Result` cannot carry
both.
-}
checkUserGroupHatch : HoleHatch -> Env -> List File.File -> ( Result String (List File.File), List HoleRequest )
checkUserGroupHatch hatch env files =
    let
        lifted =
            List.map Lift.liftFile files

        env0 =
            List.foldl (\f e -> Env.merge e (Env.collectFile f)) env lifted
    in
    case topoUser lifted of
        Err msg ->
            ( Err msg, [] )

        Ok ordered ->
            checkInOrderHatch hatch env0 ordered [] []


{-| `checkInOrder` with the hatch, and with the request accumulator. A unit that
fails gets ONE more inference — `Infer.inferUnitCollectHoles` — whose only
product is the requests (its file is discarded; see that function), and then the
group fails with the ORIGINAL message, unchanged. A unit that succeeds
contributes no requests: a non-collecting pass never records one.
-}
checkInOrderHatch : HoleHatch -> Env -> List File.File -> List File.File -> List HoleRequest -> ( Result String (List File.File), List HoleRequest )
checkInOrderHatch hatch env files acc requests =
    case files of
        [] ->
            ( Ok (List.reverse acc), requests )

        f :: rest ->
            if isTrustedUnit (moduleNameStr f) then
                checkInOrderHatch hatch env rest (f :: acc) requests

            else
                case Infer.inferUnitHatch hatch env f of
                    Err err ->
                        ( Err (Error.render err)
                        , requests
                            ++ (if hatch.on then
                                    Infer.inferUnitCollectHoles hatch env f

                                else
                                    []
                               )
                        )

                    Ok checked ->
                        checkInOrderHatch hatch (insertSchemes checked.schemes env) rest (checked.file :: acc) (requests ++ checked.holeRequests)


checkInOrder : Env -> List File.File -> List File.File -> Result String (List File.File)
checkInOrder env files acc =
    checkInOrderEnv env files []
        |> Result.map (\( _, checked ) -> List.map .file checked ++ acc)


{-| Like `checkInOrder`, but also returns the FINAL environment (the up-front
env plus every inferred scheme), so `checkBuiltins` can hand it to user groups.
S2/M0b: the accumulator is now `List CheckedUnitInOrder` so each unit's
node-type record can travel WITH its file (checkInOrder's own `acc` is
unchanged — it holds the caller's file list, which this helper no longer
consumes).
-}
checkInOrderEnv : Env -> List File.File -> List CheckedUnitInOrder -> Result String ( Env, List CheckedUnitInOrder )
checkInOrderEnv env files acc =
    case files of
        [] ->
            Ok ( env, List.reverse acc )

        f :: rest ->
            if isTrustedUnit (moduleNameStr f) then
                -- Body skipped; signatures/ctors/aliases are already in the
                -- (up-front) environment.  Keep the ORIGINAL file — no
                -- rewrites are needed because the body is never checked.
                -- S2/M0b: nodeTypes = Nothing (no inference ran: the
                -- absence-of-source case, see `collectNodeTypes`).
                checkInOrderEnv env rest ({ file = f, nodeTypes = Nothing, refinedVars = Nothing } :: acc)

            else
                case Infer.inferUnit env f of
                    Err err ->
                        Err (Error.render err)

                    Ok checked ->
                        checkInOrderEnv (insertSchemes checked.schemes env) rest ({ file = checked.file, nodeTypes = Just checked.nodeTypes, refinedVars = Just checked.refinedVars } :: acc)


insertSchemes : List ( String, Scheme ) -> Env -> Env
insertSchemes schemes env =
    List.foldl (\( n, s ) e -> Env.insert n s e) env schemes



-- ======================= REORDERING =======================


{-| The canonical dependency order for the built-in modules listed here.
`Prelude` first (its unsignatured List/Basics/compare functions are used by
every other module); `Runtime` next (its unsignatured `worker`/`task*`
functions are used by the effects fixtures); then the core-libs below in
dependency order (`JsArray` before `Array`, `Dict` before `Set`).  The
corpus's eighth core-lib `Str` is absent from this list: `orderUnits` treats
any module absent from it as user code and topo-sorts it.
-}
canonicalOrder : List String
canonicalOrder =
    [ "Prelude"
    , "Runtime"
    , "JsArray"
    , "Dict"
    , "Set"
    , "Array"
    , "Maybe"
    , "Result"
    , "Tuple"
    ]


{-| Units whose bodies are trusted-skipped (see the module docstring).
-}
trustedUnits : List String
trustedUnits =
    [ "JsArray", "Array" ]


isKnown : String -> Bool
isKnown name =
    List.member name canonicalOrder


isTrustedUnit : String -> Bool
isTrustedUnit name =
    List.member name trustedUnits


orderUnits : List File.File -> Result String (List File.File)
orderUnits files =
    let
        known =
            List.filterMap (\name -> findByModule name files) canonicalOrder

        user =
            List.filter (\f -> not (isKnown (moduleNameStr f))) files
    in
    topoUser user
        |> Result.map (\u -> known ++ u)


findByModule : String -> List File.File -> Maybe File.File
findByModule name files =
    case files of
        [] ->
            Nothing

        f :: rest ->
            if moduleNameStr f == name then
                Just f

            else
                findByModule name rest


{-| A stable topological sort of the USER units by their parsed import lists.
CLI order is preserved for independent modules; a module is "ready" once every
import is either already placed or names a built-in/unknown module (resolved
outside the user set).  If no module is ready but units remain, the import
graph has a cycle.
-}
topoUser : List File.File -> Result String (List File.File)
topoUser files =
    topoUserHelp files []


topoUserHelp : List File.File -> List File.File -> Result String (List File.File)
topoUserHelp remaining placed =
    case remaining of
        [] ->
            Ok (List.reverse placed)

        _ ->
            let
                placedNames =
                    List.map moduleNameStr placed

                remainingNames =
                    List.map moduleNameStr remaining

                ready =
                    List.filter
                        (\f ->
                            List.all
                                (\imp -> List.member imp placedNames || not (List.member imp remainingNames))
                                (importTargets f)
                        )
                        remaining
            in
            case ready of
                [] ->
                    Err ("import cycle detected among modules: " ++ ByteString.join ", " remainingNames)

                f :: _ ->
                    topoUserHelp (List.filter (\g -> g /= f) remaining) (f :: placed)


importTargets : File.File -> List String
importTargets file =
    List.map (\(Node _ imp) -> ByteString.join "." (Node.value imp.moduleName)) file.imports



-- ======================= HELPERS =======================


moduleNameStr : File.File -> String
moduleNameStr file =
    ByteString.join "." (moduleNameOf file)


moduleNameOf : File.File -> List String
moduleNameOf file =
    case file.moduleDefinition of
        Node _ modDef ->
            SyntaxModule.moduleName modDef
