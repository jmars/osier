module Type.HoleModel exposing
    ( HoleHatch
    , HoleRequest
    , bounded
    , label
    , noHatch
    , parseCandidate
    , prompt
    , request
    , requestKey
    )

{-| M3 U1 — THE HOLE MODEL'S CHECKER-SIDE HALF: the hatch's configuration,
the REQUEST a refused hole hands to the driver, and the two pure conversions
the driver's answer comes back through (parse a surface candidate; render the
prompt).

WHAT THIS MODULE IS NOT. It does not call a model, does not read a file, and
does not decide anything about a candidate: `Type.Infer` re-checks every
proposal through the ordinary `synthAndRecheck` (`inferExpr` + `unifyM` with
the hole's variable), so the only thing a candidate can earn HERE is a
`Nothing` (unparseable, the wrong shape) — never an accept. The soundness
argument is untouched by this unit (holesynth U2 plan §7-i: a bad proposal can
only be REFUSED).

WHY A REQUEST EXISTS. When the bounded search refuses a hole and the hatch is
on, the checker cannot call the model (it is a pure synchronous fold: no
ports — see handoff-m3-plan §2 D-ARCH), so it RECORDS what the model would
need and the driver answers in a second invocation:

  * `key` — `"<row>:<col>@<clause>"`, the same string the driver keys its
    answer by. Both ends build it with `requestKey` from the SAME parse of the
    SAME sources, which is why phase 1 and phase 2 cannot disagree about it
    (plan §5-v);
  * `prompt` — the model's input, rendered HERE so a prompt is a pure function
    of what the checker already computed (plan §5-iv): the hole's zonked
    target through `Synth.renderType`, then the in-scope values in
    `holeValues` order (locals innermost-first, then the unit's top-level
    bindings in `Dict` key order), one `name : <type>` line each. `Rep.pretty`
    is the checker's own spelling, so the prompt reads like the source.

CANDIDATES COME BACK AS SURFACE ELM. `parseCandidate` wraps the text as a
one-declaration module and runs the VENDORED parser over it (`Elm.Parser`, in
the selfhost manifest already) — the ratified format (handoff-m3-plan §2
D-PROMPT): the tree has a parser, and a bespoke s-expression format would need
a printer and a parser for zero gain, since the re-check is identical either
way. A candidate that declares arguments, or that parses to anything other than
one `cand = <expr>` function declaration, or that does not parse at all, is
`Nothing` — a failed proposal, never an accept.

THE SUBSET RULE (plan §5-viii). This module rides in `selfhost/manifest.json`,
so it may use only names the SELFHOST compiler resolves: no `String.split`, no
`String.trim`, no `List.sortBy`, no `Json.*` (MEASURED absences — `Mid/Interp`
records the first three, and `selfhost/NativeMain` states that the selfhost
corpus has no Json). The two splits and the whitespace collapse below are
hand-rolled for that reason; the JSON encoding of a request lives in
`Main.elm`, which is NOT a selfhost source.

-}

import Dict exposing (Dict)
import Elm.Parser
import Elm.Syntax.Declaration as Declaration
import Elm.Syntax.Expression exposing (Expression)
import Elm.Syntax.Node as Node exposing (Node(..))
import Elm.Syntax.Range exposing (Range)
import Type.Env exposing (Scheme)
import Type.Representation as Rep
import Type.Synthesize as Synth


{-| THE HATCH's whole state, from the driver's flags to the one seat that
consults it (`Type.Infer.fillOne`).

`on` is `OSIER_HOLE_MODEL` having been set — the DEFAULT is off, and off is
byte-identical to the pre-M3 checker (plan §5-iii). `k` is `OSIER_HOLE_K`: the
most candidates one hole may be handed to the search in one go. `seed` is
`OSIER_HOLE_SEED`: CARRIED for the driver's sampler (the runner's seeded PRNG,
plan U2) and unread here — a deterministic seed cannot change a pure parse. Only a
`collect` pass (`Type.Infer.inferUnitCollectHoles`) has `collect = True`, and
that pass' FILE is discarded: its one product is the request list, so the
"a hole must never reach the lowering" invariant is untouched by it.
-}
type alias HoleHatch =
    { on : Bool
    , collect : Bool
    , k : Int
    , seed : Int
    , candidates : Dict String (List String)
    }


{-| The hatch's OFF state (the default, and the state of every existing
caller: `Type.Infer.inferUnit`).
-}
noHatch : HoleHatch
noHatch =
    { on = False
    , collect = False
    , k = 0
    , seed = 0
    , candidates = Dict.empty
    }


{-| ONE REFUSED HOLE, as the driver sees it. `key` is `requestKey`'s string (the
driver's dictionary key), `clause` the top-level name whose body spelled the
`_`, `range` the `_`'s own position (the diagnostic's, and the phase-1/phase-2
join's second half), `prompt` the model's input.
-}
type alias HoleRequest =
    { key : String
    , clause : String
    , range : Range
    , prompt : String
    }


{-| The request's stable identity: the hole's START POSITION and the clause that
spelled it. Deliberately NOT the type or the prompt: the key must survive the
gap between the two invocations, and positions and names come from the parse,
which is the same parse both times (plan §5-v).
-}
requestKey : Range -> String -> String
requestKey range clause =
    ByteString.fromInt range.start.row
        ++ ":"
        ++ ByteString.fromInt range.start.column
        ++ "@"
        ++ clause


{-| One request. `key` is derived here so a caller cannot build the two ends of
the join two different ways.
-}
request : String -> String -> Range -> String -> HoleRequest
request key clause range promptText =
    { key = key
    , clause = clause
    , range = range
    , prompt = promptText
    }


{-| THE PROMPT (plan §2 D-PROMPT, ratified): the hole's type, then the values
the clause may name, in the search's OWN resolution order
(`Type.Infer.holeValues`), one per line. Every input is already deterministic
(zonekd target, `Dict.toList` order), so two compiles of one program render the
same prompt — which is what the determinism row measures.
-}
prompt : String -> String -> List ( String, Scheme ) -> String
prompt clause target values =
    ByteString.join "\n"
        (("hole in " ++ clause ++ " at type " ++ target ++ ":")
            :: ("in scope:"
                    :: List.map (\( name, scheme ) -> "  " ++ name ++ " : " ++ Rep.pretty scheme.body) values)
        )
        ++ "\n"


{-| ONE candidate as a diagnostic label: its whitespace collapsed to single
spaces, so a multi-line proposal stays one line in the refusal that lists it.
-}
label : String -> String
label text =
    ByteString.join " " (List.filter (\word -> word /= "") (splitOn ' ' (ByteString.fromList (spaces (ByteString.toList text)))))


{-| The candidate list cut to `OSIER_HOLE_K`. `k <= 0` proposes nothing (the
hole then refuses exactly as with no model), so a caller cannot accidentally
mean "unbounded" with 0.
-}
bounded : Int -> List a -> List a
bounded k xs =
    if k <= 0 then
        []

    else
        firstN k xs


firstN : Int -> List a -> List a
firstN n xs =
    case ( n, xs ) of
        ( 0, _ ) ->
            []

        ( _, [] ) ->
            []

        ( _, x :: rest ) ->
            x :: firstN (n - 1) rest


{-| PARSE A CANDIDATE BACK (plan §2 D-PROMPT): the text is wrapped as a
one-declaration module and run through the vendored `Elm.Parser`; the single
declaration's body is the term. `Nothing` for text that does not parse, that
parses to another declaration shape, or that declares arguments (`cand x = …` is
a definition, not a term) — every one of those is a failed proposal, and the
re-check never sees it.

The returned node carries the WRAPPED module's ranges; `Type.Infer` re-wraps
the term in the HOLE's range before the re-check, exactly as it does for a
searched term (plan §5-vii), so no diagnostic can point into this module.

The length cap is not cosmetic: the candidate is COMPILED (parsed,
typechecked) by the same process that is compiling the program, so an
unbounded proposal is an unbounded amount of the checker's work.
-}
parseCandidate : String -> Maybe (Node Expression)
parseCandidate text =
    if ByteString.length text > maxCandidateChars then
        Nothing

    else
        case Elm.Parser.parseToFile (candidateModule text) of
            Ok file ->
                singleBody file.declarations

            Err _ ->
                Nothing


maxCandidateChars : Int
maxCandidateChars =
    4096


singleBody : List (Node Declaration.Declaration) -> Maybe (Node Expression)
singleBody declarations =
    case declarations of
        [ declaration ] ->
            case Node.value declaration of
                Declaration.FunctionDeclaration fn ->
                    if List.isEmpty (Node.value fn.declaration).arguments then
                        Just (Node.value fn.declaration).expression

                    else
                        Nothing

                _ ->
                    Nothing

        _ ->
            Nothing


candidateModule : String -> String
candidateModule text =
    "module M3C exposing (..)\n\n\ncand =\n" ++ indent text ++ "\n"


{-| Indent every non-blank line by the four spaces the `cand =` body needs. A
blank line stays empty (trailing whitespace is a parse hazard, not a
convenience), which is what lets a multi-line proposal (`case … of`, a lambda
with a `let`) round-trip.
-}
indent : String -> String
indent text =
    ByteString.join "\n" (List.map (\line -> indentOne line) (splitOn '\n' text))


indentOne : String -> String
indentOne line =
    if isBlank line then
        ""

    else
        "    " ++ line


isBlank : String -> Bool
isBlank line =
    List.all (\c -> c == ' ' || c == '\t' || c == '\r') (ByteString.toList line)


{-| `String.split` is NOT in the selfhost subset (Mid/Interp's SUBSET
SPELLINGS note), so this is the hand-rolled split: `splitOn '\n'` is `lines`
with the empty-line convention kept (`""` is one empty line).
-}
splitOn : Char -> String -> List String
splitOn sep text =
    List.foldr
        (\c acc ->
            case acc of
                current :: done ->
                    if c == sep then
                        "" :: current :: done

                    else
                        ByteString.fromList (c :: ByteString.toList current) :: done

                [] ->
                    [ ByteString.fromChar c ]
        )
        [ "" ]
        (ByteString.toList text)


{-| Every whitespace character a model's prose can carry, as one space.
-}
spaces : List Char -> List Char
spaces chars =
    List.map
        (\c ->
            if c == '\n' || c == '\t' || c == '\r' then
                ' '

            else
                c
        )
        chars
