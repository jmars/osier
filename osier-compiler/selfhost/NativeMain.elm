module NativeMain exposing (main)

{-| M15 → P8: the node-free compiler driver — a pure `Runtime.program` Task
app that replaces `osier-compiler/run.js` for the QBE batch shape.

CLI:

    elmc --ssa <entryKey> <manifest>          the QBE batch (below)
    elmc [--js] <src1.elm> [src2.elm ...] <out>   ONE fixture, run.js's own shape
    elmc --interpret <entry> <src...> [-- args...]

The QBE backend batch mode: each group's output file receives QBE IL text
(.ssa) lowered from `<entryKey>`'s defun (run.js's QBE_ENTRY=<key>), or
`err <msg>`.  (The csexp shapes this driver once had — the bare manifest
compile and the single-group CLI — died with the ZINC-csexp output path at
P8, osier-delete-zinc.)

THE SINGLE-FIXTURE DOOR is run.js's own CLI minus the node: the sources are
the arguments up to the last one, the last one is the output file, and the
entry key comes from `QBE_ENTRY` — the SAME env contract qbe-mk.sh and the
test-runner already use (`QBE_ENTRY=<Mod>.<fn> node run.js <src...> <out>`).
It exists because every tool that compiles ONE fixture (tools/qbe/qbe-mk.sh,
tools/test-runner/runner.js) had no native twin, so the native compiler could
only ever be driven by a whole batch.  `--js` is the same door with the JS
backend selected (`Mid.WasmModule`, the backend `OSIER_BACKEND=js` selects in
run.js); its artifact is JavaScript text to be run under node, and run.js's
width rule applies unchanged: the js lane is word@32 and a 64-bit word is
refused by name.

THE ENV KNOB SURFACE IS DERIVED FROM THE ENVIRONMENT, not hand-copied: every
switch run.js reads that changes a COMPILE's flags or its VALIDITY is read here
with the SAME default and the SAME comparison (`run.js`'s `!== '1'`,
`!== '0'`, `=== '1'`, the four `QBE_NOCSE` spellings, `QBE_WORDWIDTH`,
`QBE_ENTRY`, `OSIER_BACKEND`).  The hand-copied vector this file used to carry
could drift from run.js's silently — and the seed IS this file's own emit, so a
drifted default stops the .ssa fixed point closing.  THE REFUSALS ARE KNOBS TOO:
run.js exits 2 on `QBE_VALREP` (any value), `QBE_MIDGC=0`, `QBE_MIDDRIVER=0` and
an invalid `QBE_NOCSE`, and `knobRefusal` below refuses by run.js's own
sentence, in run.js's own order — a lane that silently ACCEPTED one of them
would be the same drift one level up (it compiled where run.js says the
invocation is invalid).  `knobRefusal` cannot see the difference between an
unset knob and an empty one (`Io.getenv` maps both to ""), so `QBE_VALREP=`
(empty) is accepted where run.js refuses it; every NON-EMPTY value is refused
exactly as run.js refuses it.

THE KNOBS WITH NO HALF HERE ARE NAMED (this list is the claim's evidence, and
`rg -o 'process\.env\.[A-Z_0-9]+' run.js` is how it was re-derived for P-b):
`QBE_NOMKASSERT=1` and `QBE_MIDGC_YOUNG=0` are, in run.js, also TEXT SPLICES of
`runtime.mid` (rewrite `mknum!(` / delete a `QBE_MIDGC_YOUNG-ONLY` region);
this driver reads that file verbatim, so it honours the FLAG half of
`midGcYoung` and neither half of `QBE_NOMKASSERT`.  `QBE_WORDARM_PROBE`,
`OSIER_TYPES_OUT`, `OSIER_STAGE_DIR`, `OSIER_HOLE_K`/`OSIER_HOLE_SEED` and
`RUN_STACK_KB`/`RUN_STACK_KB_DONE` drive channels this driver has no half for
(the word-arm probe defun, the `.types.json` sidecar, the staging hook, the hole
runner, node's own stack re-exec).  All are rollback/measurement hatches, unset
on every gate and corpus run, so the default arm — the one the fixed point pins
— is unaffected.  (Counted for P-b: run.js names 39 of these; `envNames` reads
31 and the eight above are this paragraph.)
`OSIER_HOLE_MODEL` (non-empty) IS refused: it needs the two-phase driver's
model runner and this lane has no runner half, so it says so by name instead of
compiling with the hatch silently off.  `OSIER_WORD32_PROBE=1` IS read: it
writes `WasmModule.word32ProbeModule` (base64) to the output instead of
compiling, which is run.js's own shape (Main.elm's `flags.word32Probe` seat).

The manifest is LINE-ORIENTED (no Json.Decode in the selfhost corpus): one
source path per line; each group terminated by an output marker line.
tools/qbe/qbe-selfhost.sh generates it from the gate's JSON manifest with

    jq -r '.groups[] | (.sources[] | .), "-> " + .output'

    <src1.elm>
    <src2.elm>
    -> <out1.ssa>
    <src3.elm>
    -> <out2.ssa>

(`--batch` is accepted as a no-op prefix for run.js symmetry; the manifest
argument follows it.)

The fixed corpus (Prelude, Runtime, the eight core-libs — run.js's exact
order, see corpusPaths) is compiled ONCE per process and every group compiles
against it, matching run.js's batch behavior byte for byte:
Mid.QbeModule.compileEntry is called with the same corpus texts in the same
order and the same per-group source texts in the same order, and its output
is a pure function of those inputs.

I/O discipline: stdout stays CLEAN — the driver prints the final model (a
status line) after the effect loop drains.  Per-group compile failures land
in that group's OWN output file as "err <msg>" (run.js parity, so `head -c4
| grep '^err '` checks keep working).  Usage/manifest-level failures write
`err <msg>` to `elmc.err` in the CWD.

Env contract: ELMC_ROOT = repo root; the corpus is read from
$ELMC_ROOT/osier-compiler/.  When unset or empty the corpus root is the plain
relative path `osier-compiler` (paths resolve against the process CWD
everywhere else, matching run.js).  The process arguments arrive via
Runtime.argv () (the *argv* pseudo-global the driver installs — run.js
argv[2:] shape: the binary path is NOT an element).
-}

import Dict
import Mid.Interp as Interp
import Mid.QbeModule as QbeModule
import Mid.Rt as Rt
import Mid.Wasm.Bin as Bin
import Mid.WasmModule as WasmModule


type Msg
    = Done String


type alias Job =
    { sources : List String
    , mids : List String
    , output : String
    }


{-| The knobs every compile lane needs, DERIVED FROM THE ENVIRONMENT once per
process (see the header's env contract).  `flags` is run.js's own QBE flag
vector, field for field: it is built by `flagsFromEnv` and never written out by
hand anywhere else, so a field run.js gains is a field this record is missing —
a type error in whichever compiler builds it, never a silently shifted slot.
-}
type alias Doors =
    { entry : String
    , backend : String
    , wordWidth : Int
    , -- THE js/wasm ARTIFACT'S MEMORY BUDGET, in MiB (run.js's
      -- `qbeModuleMb`; `Mid.Wasm.Emit.pinnedMaxPages`'s doc has the why).
      -- 64 is the emitter's own default, and `doorsForKnobs` refuses a value
      -- that is not a positive integer instead of resolving it to 64.
      moduleMb : Int
    , typeCtlLit : Bool
    , applyCensus : Bool
    , flags : QbeModule.Flags
    }


main =
    Runtime.program
        { init = init
        , update = update
        , subscriptions = \_ -> ()
        }


init () =
    ( "elmc: starting"
    , Task.perform Done (Task.andThen start (Task.succeed ()))
    )


update msg model =
    case msg of
        Done status ->
            ( status, Cmd.none )


-- ============================ entry ============================


start () =
    Task.andThen
        (\env ->
            if onIfOne "OSIER_WORD32_PROBE" env then
                runWidthProbe (stripFlags (Runtime.argv ()))

            else
                case parseArgs (stripFlags (Runtime.argv ())) of
                    Err msg ->
                        errLine msg

                    Ok [] ->
                        errLine usageMain

                    Ok ("--ssa" :: entry :: path :: []) ->
                        -- .ssa batch mode: drive the QBE backend (Mid.QbeModule.compileEntry)
                        -- and write QBE IL per group.  `entry` is the defun key the
                        -- lowering roots reachability from (run.js's QBE_ENTRY).
                        --
                        -- A MANIFEST PATH THAT IS NOT THERE IS A REFUSAL BY NAME, NOT A
                        -- VERDICT ABOUT THE MANIFEST'S CONTENTS.  `Io.readFile` maps a
                        -- failed open to "" (Rt.hostLeafReadFile's documented M6 arm), and
                        -- an absent manifest is then indistinguishable from an empty one:
                        -- MEASURED before this check, `--ssa M.main /tmp/d2a/nosuch-manifest.txt`
                        -- -> exit 0 in 0.004 s, stdout `"elmc: manifest has no groups"`,
                        -- elmc.err `err manifest has no groups` — a complaint about the
                        -- file's contents for a file that does not exist.  run.js throws
                        -- ENOENT at this same read, so the two lanes disagreed about
                        -- whether the run was even valid.  One STAT, before the read, and
                        -- the refusal names the path the caller typed.
                        withDoors "" env
                            (\doors ->
                                case ssaEntryKey doors entry of
                                    Err msg ->
                                        errLine msg

                                    Ok entryKey ->
                                        Task.andThen
                                            (\st ->
                                                if st.isFile then
                                                    Task.andThen (runSsa doors entryKey) (Io.readFile path)

                                                else
                                                    errLine ("manifest not found: " ++ path)
                                            )
                                            (Io.stat path)
                            )

                    Ok ("--interpret" :: rest) ->
                        -- THE `--interpret` LANE (handoff-native-interp): the node-free twin
                        -- of `node run.js --interpret <Entry.key> <src...> [-- args...]` —
                        -- the SAME front end, ONE INTERPRETER (Mid.Interp) instead of the
                        -- emitter, so no .ssa is written and qbe/cc never run.
                        case rest of
                            [] ->
                                errLine usageInterpret

                            entry :: more ->
                                withDoors ""
                                    env
                                    (\doors ->
                                        runInterpretLane doors entry (interpretProgs more) (interpretArgs more)
                                    )

                    Ok ("--js" :: rest) ->
                        -- the single-fixture door with run.js's `OSIER_BACKEND=js`.
                        withDoors "js" env (\doors -> runFixtureLane doors rest)

                    Ok args ->
                        withDoors "" env (\doors -> runFixtureLane doors args)
        )
        (readEnv envNames)


usageMain : String
usageMain =
    "usage: elmc --ssa <entry> <manifest> | elmc [--js] <src...> <out> (entry from QBE_ENTRY) | elmc --interpret <entry> <src...> [-- args...]"


usageInterpret : String
usageInterpret =
    "usage: elmc --interpret <entry> <src...> [-- args...]"


-- `doorsFor` refuses by name (an unknown backend or width, the js lane's
-- 64-bit word, the hole-model hatch this driver has no runner half for), and a
-- refusal is the final model — never an input to the lane below it.
withDoors : String -> List ( String, String ) -> (Doors -> Runtime.Task x String) -> Runtime.Task x String
withDoors override env k =
    case doorsFor override env of
        Err msg ->
            errLine msg

        Ok doors ->
            k doors


-- ==================== the single-fixture door ====================
-- run.js's own single-fixture CLI: `<src...> <out>`, entry from QBE_ENTRY.
-- Every guard the manifest lane applies applies here too (they live in
-- `runGroups`, which both doors share), so an absent source or corpus is a
-- refusal by name in this lane as well.


-- ==================== the width-32 layout probe ====================
-- run.js's `OSIER_WORD32_PROBE=1` seat (`Main.elm:265`'s `flags.word32Probe`):
-- the group's slot gets the width-32 LAYOUT PROBE module as base64 instead of
-- a compiled program — no sources are read, no entry is needed.  It is the
-- instrument that separates "the layout record is misread" from "the encoder
-- mis-executes" (docs/js-backend.md), and it was NODE-LANE-ONLY until P-b: the
-- knob was read by run.js and ignored here, so a reader who ran the probe
-- through elmc got a silently non-probing compile.  The shape is the fixture
-- door's — the last argument is the output — and the probe compiles nothing.
runWidthProbe : List String -> Runtime.Task x String
runWidthProbe argv_ =
    case argv_ of
        ("--ssa" :: _) ->
            errLine probeUsage

        ("--interpret" :: _) ->
            errLine probeUsage

        _ ->
            case reverse argv_ of
                out :: _ ->
                    case WasmModule.word32ProbeModule of
                        Ok bytes ->
                            Task.andThen (\_ -> Task.succeed ("elmc: wrote " ++ out)) (Io.writeFile out (Bin.base64 bytes))

                        Err msg ->
                            errLine msg

                [] ->
                    errLine probeUsage


probeUsage : String
probeUsage =
    "OSIER_WORD32_PROBE=1 with no output path: the probe is the single-fixture door's shape (elmc [--js] <src...> <out>), and the OUT is where the base64 probe module goes — the batch doors have per-group outputs this driver does not route the probe through"


runFixtureLane : Doors -> List String -> Runtime.Task x String
runFixtureLane doors argv_ =
    case reverse argv_ of
        [] ->
            errLine usageMain

        out :: revSrcs ->
            let
                srcs =
                    reverse revSrcs
            in
            case srcs of
                [] ->
                    errLine usageMain

                first :: _ ->
                    if String.startsWith "-" first then
                        errLine usageMain

                    else if doors.entry == "" then
                        errLine ("QBE_ENTRY is unset: the single-fixture door takes the entry key from the environment (run.js's contract): QBE_ENTRY=<Mod>.<fn> elmc " ++ joinPaths srcs ++ " " ++ out)

                    else
                        runGroups doors doors.entry [ splitJob srcs out ]


joinPaths : List String -> String
joinPaths paths =
    case paths of
        [] ->
            ""

        p :: rest ->
            if List.isEmpty rest then
                p

            else
                p ++ " " ++ joinPaths rest


-- run.js's split: everything before a bare `--` is a source path, everything
-- after it is the PROGRAM's argv (run.js's `dashdash < 0 ? rest : ...`).
interpretProgs : List String -> List String
interpretProgs argv_ =
    case argv_ of
        "--" :: _ ->
            []

        p :: rest ->
            p :: interpretProgs rest

        [] ->
            []


interpretArgs : List String -> List String
interpretArgs argv_ =
    case argv_ of
        "--" :: rest ->
            rest

        _ :: rest ->
            interpretArgs rest

        [] ->
            []


-- run.js accepts `--batch <manifest>`; keep the spelling working.
stripFlags : List String -> List String
stripFlags argv_ =
    case argv_ of
        "--batch" :: rest ->
            stripFlags rest

        arg :: rest ->
            arg :: stripFlags rest

        [] ->
            []


parseArgs : List String -> Result String (List String)
parseArgs argv_ =
    Ok argv_


-- ======================= manifest -> jobs =======================
-- One job per "-> <out>" line; the lines above it (since the previous marker
-- or the start) are that job's sources, in file order.  Blank lines and
-- lines between a marker and the next source are skipped.


manifestJobs : List String -> Result String (List Job)
manifestJobs lines =
    manifestGo lines [] []


manifestGo : List String -> List String -> List Job -> Result String (List Job)
manifestGo lines accSrcs accJobs =
    case lines of
        [] ->
            case accSrcs of
                [] ->
                    Ok (reverse accJobs)

                _ ->
                    Err "manifest ends with sources but no '-> output' line"

        line :: rest ->
            if line == "" then
                manifestGo rest accSrcs accJobs

            else if isMarker line then
                case accSrcs of
                    [] ->
                        Err ("manifest output marker with no sources: " ++ line)

                    _ ->
                        manifestGo rest [] (splitJob (reverse accSrcs) (markerPath line) :: accJobs)

            else
                manifestGo rest (line :: accSrcs) accJobs


-- M3: extension classification at the READER — a source path ending `.mid`
-- is a mid-c module (per-group input, compiled by Mid.RtLang), everything
-- else an Elm source.  Mirrors run.js's `isMidPath` exactly: the two drivers
-- must split the same group the same way, or their emits diverge.
splitJob : List String -> String -> Job
splitJob paths output =
    { sources = filter (\p -> not (String.endsWith ".mid" p)) paths
    , mids = filter (String.endsWith ".mid") paths
    , output = output
    }


isMarker : String -> Bool
isMarker line =
    String.startsWith "-> " line


markerPath : String -> String
markerPath line =
    String.dropLeft 3 line


reverse : List a -> List a
reverse xs =
    revGo xs []


revGo : List a -> List a -> List a
revGo xs acc =
    case xs of
        x :: rest ->
            revGo rest (x :: acc)

        [] ->
            acc


-- ======================= the .ssa pipeline =======================
-- `elmc --ssa <entry> <manifest>` drives the QBE backend (Mid.QbeModule):
-- read the corpus ONCE, then compile each group against it and write QBE IL
-- (.ssa) — or "err <msg>" — to that group's output path.  flatten/rep are
-- True, matching run.js's QBE defaults (QBE_NOFLATTEN / QBE_NOREP /
-- QBE_NOPRIMDIRECT are all UNSET on the stock emit this must reproduce
-- byte-for-byte).


-- THE `--ssa` ENTRY, RESOLVED ONCE AT THE DOOR.  The argv entry is the
-- contract the driver's own usage line and every script that drives it already
-- promise (`qbe-bootstrap.sh`'s emit₂ and `qbe-selfhost.sh` both pass
-- `--ssa <entry>`), and `QBE_ENTRY` is the single-fixture door's environment
-- form of the SAME key — so the argv value wins and the knob is the fallback.
-- BOTH EMPTY IS A REFUSAL IN SECONDS, NOT A COMPILE: `doors.entry` used to be
-- the only source, so `--ssa NativeMain.main <manifest>` with no QBE_ENTRY in
-- the env lowered reachability from "" and every group failed AFTER the whole
-- compile (~46 min, `err qbe: unknown global referenced: `, ledger #1305) —
-- a missing argv PLUMBING bug reported as a lowering error.  Threading
-- `entryKey` (never re-reading the knob downstream) is what makes the argv
-- value the one the pipeline compiles with.
ssaEntryKey : Doors -> String -> Result String String
ssaEntryKey doors argEntry =
    if argEntry /= "" then
        Ok argEntry

    else if doors.entry /= "" then
        Ok doors.entry

    else
        Err "no entry: pass --ssa <entry> <manifest> (or set QBE_ENTRY) — with both empty the lowering reaches from an empty key and every group fails after the whole compile"


runSsa : Doors -> String -> String -> Runtime.Task x String
runSsa doors entryKey text =
    case manifestJobs (Str.lines text) of
        Err msg ->
            errLine msg

        Ok [] ->
            errLine "manifest has no groups"

        Ok jobs ->
            runGroups doors entryKey jobs


-- THE LANE-INDEPENDENT COMPILE: the presence guards and the per-group
-- pipeline, shared by the manifest door and the single-fixture door so the two
-- cannot disagree about what a missing source, corpus or runtime.mid means.


runGroups : Doors -> String -> List Job -> Runtime.Task x String
runGroups doors entryKey jobs =
            -- A MANIFEST NAMES FILES, AND A FILE THAT IS NOT THERE IS A
            -- REFUSAL BY NAME, NOT AN EMPTY COMPILE.  `Io.readFile` maps a
            -- failed open to "" (the host lane's documented M6 arm,
            -- Rt.hostLeafReadFile), so without this check the group compiles
            -- empty text and the output is the CORE's complaint about it:
            -- MEASURED, `nosuchfile.elm` -> exit 0, "elmc: wrote 1 outputs",
            -- and a 60-byte output reading `err parse error at row 1 column 1:
            -- expected keyword `module``.  run.js (the twin this driver must
            -- match) instead throws ENOENT and exits 1, so the two lanes
            -- disagreed about whether the manifest was even valid.  The
            -- existence probe is a STAT, not a read: it costs one syscall per
            -- named source and it names the FIRST missing path, which is what
            -- a reader of a 78-file selfhost manifest needs.
            --
            -- Explicit `.mid` paths are manifest sources too and are checked
            -- the same way; an `import X` whose `<dir>/X.mid` does not exist is
            -- NOT checked, because that is an Elm import, not a manifest entry
            -- (run.js's rule, mirrored in `resolveExisting`).
            --
            -- THE CORPUS ROOT IS A PREMISE OF EVERY COMPILE, SO AN ABSENT ONE
            -- IS A REFUSAL BY NAME RATHER THAN A SILENT COMPILE OF NOTHING.
            -- `corpusPaths` resolves the fixed corpus against `corpusRoot`
            -- ("osier-compiler", CWD-relative — the same convention the
            -- selfhost manifest's own source paths use, and the mirror of
            -- run.js's process-CWD resolution), and each of those reads maps a
            -- failed open to "" like every other read in this driver.  From a
            -- CWD with no sibling `osier-compiler/` the WHOLE corpus therefore
            -- compiled as empty text and the driver reported SUCCESS:
            -- MEASURED, /tmp/d2b (a real source, a real manifest, no corpus)
            -- -> exit 0 in 0.145 s, stdout `"elmc: wrote 1 outputs"`, no
            -- elmc.err, and a 60-byte output reading `err parse error at row 1
            -- column 1: expected keyword `module``.  Not one bad path but the
            -- entire corpus missing, reported as a successful run — the worst
            -- shape in this family.  The probe is a STAT of the corpus ROOT
            -- (isDir) — the path the emitter already resolves — so a present
            -- corpus refuses nothing and pays one syscall.  Checked BEFORE the
            -- manifest's sources: when the corpus is gone those relative paths
            -- are usually gone too, and the corpus is the cause, not a symptom.
            Task.andThen
                (\corpusStat ->
                    if corpusStat.isDir then
                        Task.andThen
                            (\missing ->
                                case missing of
                                    Just path ->
                                        errLine ("source not found: " ++ path)

                                    Nothing ->
                                        runSsaJobs doors entryKey jobs
                            )
                            (firstMissing (allSourcePaths jobs))

                    else
                        errLine ("corpus not found: " ++ corpusRoot)
                )
                (Io.stat corpusRoot)


runSsaJobs : Doors -> String -> List Job -> Runtime.Task x String
runSsaJobs doors entryKey jobs =
    Task.andThen (ssaJobs doors entryKey jobs) (readAll (allElmPaths jobs))


-- Every path the manifest NAMES, Elm and .mid alike, in manifest order.
allSourcePaths : List Job -> List String
allSourcePaths jobs =
    concatMap2 (\j -> append2 j.sources j.mids) jobs


firstMissing : List String -> Runtime.Task x (Maybe String)
firstMissing paths =
    case paths of
        [] ->
            Task.succeed Nothing

        p :: rest ->
            Task.andThen
                (\st ->
                    if st.isFile then
                        firstMissing rest

                    else
                        Task.succeed (Just p)
                )
                (Io.stat p)


-- M4: read each job's ELM sources first (their texts are needed for the
-- import scan AND for the compile); the .mid files are resolved and read
-- AFTER (see `resolveJobs`), because which .mids exist depends on the
-- imports the Elm sources declare.
allElmPaths : List Job -> List String
allElmPaths jobs =
    concatMap2 .sources jobs


readAll paths =
    seqMap (List.map Io.readFile paths)


readCorpus =
    seqMap (List.map Io.readFile corpusPaths)


-- THE RUNTIME'S PARTS (mid-c modules S3): one module `Rt` in ten files,
-- resolved against the SAME anchor as the corpus paths.  THIS LIST IS THE
-- MODULE'S ORDER, and it mirrors run.js's `RUNTIME_PARTS` exactly (the two
-- lanes must load the same files in the same order or their emits diverge);
-- tools/qbe/selfhost-refusals.sh compares the two spellings, because no Elm
-- type can tie a JS array to this list.  `ssaJobs` STATs every part before
-- reading (see the guard there), so a missing LAST part cannot compile an
-- incomplete runtime silently.
runtimeParts : List String
runtimeParts =
    [ "runtime.mid", "runtime-literals.mid", "runtime-registry.mid", "runtime-boot.mid", "runtime-alloc.mid", "runtime-nursery.mid", "runtime-float.mid", "runtime-roots.mid", "runtime-apply.mid", "runtime-effect.mid" ]


runtimePartPaths : List String
runtimePartPaths =
    List.map (\p -> corpusRoot ++ "/" ++ p) runtimeParts


-- (apply-dispatch U0) THE APPLY-SITE CENSUS FRAGMENT.  `QBE_APPLY_CENSUS=1`
-- makes the runtime text the parts PLUS this file — appended to the LAST part,
-- the same concatenation run.js does — so the parsed program defines
-- `Rt.censApplySite` and `Mid.Rt.loadArmParts`'s STRUCTURAL witness
-- (`Runtime.applyCensus`) turns the census on.  With the knob off this helper
-- answers the parts' text BYTE FOR BYTE, which is the .ssa fixed point's
-- premise.
applyCensusPath : String
applyCensusPath =
    corpusRoot ++ "/apply-census.mid"


-- The runtime texts the .ssa lane loads, in part order.  The fragment is read
-- only under the knob; a failed read maps to "" (`Io.readFile`'s documented M6
-- arm) and costs one trailing newline, which the parts' text records as
-- emit-inert.
ioRuntimeParts : Doors -> Runtime.Task x (List String)
ioRuntimeParts doors =
    Task.andThen
        (\texts ->
            if doors.applyCensus then
                Task.map (\frag -> appendLast frag texts) (Io.readFile applyCensusPath)

            else
                Task.succeed texts
        )
        (seqMap (List.map Io.readFile runtimePartPaths))


-- The census fragment rides the module's TAIL: run.js appends it to the last
-- part, and the two lanes must agree about where the fragment sits because its
-- defuns are part of the same module `Rt`.
appendLast : String -> List String -> List String
appendLast tail texts =
    case texts of
        [] ->
            []

        t :: rest ->
            case rest of
                [] ->
                    [ t ++ "\n" ++ tail ]

                _ ->
                    t :: appendLast tail rest


-- The parts as the loader wants them: the NAME (the banner an error names) and
-- the text, zipped in part order.  NO type annotation: the self compiler will
-- not unify a record literal with an IMPORTED alias (`cannot unify
-- {name:String, text:String} with MidRt.RuntimePart`, MEASURED on the first
-- build of this unit), and `Rt.loadArmParts`'s own parameter carries the alias
-- on the other side of the call, where the literal is checked against it.
runtimePartList texts =
    zipWith (\name text -> { name = name, text = text }) runtimeParts texts


-- The first part whose text is EMPTY, by path — a refusal, not an incomplete
-- runtime.  Without it a parts list with one unreadable file still loads: the
-- missing part contributes no defuns and `loadArmParts` answers Ok.
firstEmptyPart : List String -> Maybe String
firstEmptyPart texts =
    firstEmptyPartAt runtimePartPaths texts


-- THE LOAD both lanes use: an EMPTY PART is refused BY NAME BEFORE the parse,
-- then the parts are loaded as one module.  The order is deliberate.  A part
-- that is there but zero bytes (or unreadable — `Io.readFile` maps a failed open
-- to "") is an INPUT problem, so the driver answers it; letting it through means
-- the load reports whatever the missing half breaks first, which for this
-- runtime is `EXPORT: key 'Rt.apply-at' names no defun in the module` (MEASURED
-- on the first build of this unit) — a true sentence about the wrong thing, and
-- a different one every time the cut moves.
-- THE ANNOTATION IS DELIBERATELY MISSING (selfhost fact, MEASURED twice in
-- this unit): the native compiler will not unify a function whose declared type
-- names an IMPORTED record alias with the expanded record the body produces —
-- `cannot unify {parsedSource: …, …} with MidRt.Runtime` at this defun's line,
-- and the same for a multi-field record literal returned as MidRt.RuntimePart.
-- `Mid.Rt.loadArmParts`'s own parameter carries the alias on the other side of
-- the call, which is where the shape is checked instead.
loadParts doors texts =
    case firstEmptyPart texts of
        Just path ->
            Err ("runtime part is empty: " ++ path)

        Nothing ->
            Rt.loadArmParts doors.wordWidth (runtimePartList texts)


-- A runtime that LOADED and still declares no defun anywhere — every part is
-- comments or declarations.  A refusal too: `loadArmParts` answers Ok, and a
-- group compiled against it reports SUCCESS with the CORE's complaint about one
-- seat (MEASURED — see the note at the .ssa lane's call site).
noDefunsRefusal : Result String (List a) -> Maybe String
noDefunsRefusal parsed =
    case parsed of
        Ok [] ->
            Just ("runtime has no defuns: no part of " ++ corpusRoot ++ " declares one")

        _ ->
            Nothing


firstEmptyPartAt : List String -> List String -> Maybe String
firstEmptyPartAt paths texts =
    case paths of
        [] ->
            Nothing

        p :: prest ->
            case texts of
                [] ->
                    Nothing

                t :: trest ->
                    if t == "" then
                        Just p

                    else
                        firstEmptyPartAt prest trest


corpusPaths : List String
corpusPaths =
    List.map (\p -> corpusRoot ++ "/" ++ p)
        ([ "src/Prelude.elm", "src/Runtime.elm" ]
            ++ List.map (\f -> "core-libs/" ++ f) coreLibs
        )


coreLibs : List String
coreLibs =
    [ "Dict.elm", "Set.elm", "Maybe.elm", "Result.elm"
    , "Tuple.elm", "JsArray.elm", "Array.elm", "Str.elm"
    ]


corpusRoot : String
corpusRoot =
    "osier-compiler"


-- A job's Elm source texts, in `allElmPaths` order (mids are NOT here — they
-- are read AFTER the import scan resolves them).
regroupElm : List Job -> List String -> List (List String)
regroupElm jobs elmTexts =
    splitAt (List.map (\j -> count j.sources) jobs) elmTexts


ssaJobs : Doors -> String -> List Job -> List String -> Runtime.Task x String
ssaJobs doors entryKey jobs elmTexts =
    -- AN ABSENT runtime.mid IS A REFUSAL BY NAME, NOT AN EMPTY RUNTIME.
    -- `Io.readFile` maps a failed open to "" (Rt.hostLeafReadFile's documented
    -- M6 arm), and "" is a VALID runtime.mid with no defuns: `Rt.loadArm`
    -- parses it to an empty module and answers Ok.  So with the file absent the
    -- driver compiled every group against a runtime that has no seats at all
    -- and then reported SUCCESS.  MEASURED before this check, from a CWD whose
    -- `osier-compiler/` holds src/ and core-libs/ (a real, readable corpus)
    -- but no runtime.mid: exit 0 in 31.8 s, stdout `"elmc: wrote 1 outputs"`,
    -- stderr empty, NO elmc.err, and a 106-byte output reading `err qbe:
    -- rawCall to Rt.@p.surface-seat — not a defun of this program` — the
    -- CORE's complaint about the missing runtime, never the missing FILE, with
    -- `wrote 1 outputs` on top of it.  run.js (the twin this driver must
    -- match) throws ENOENT at this same read, so the two lanes disagreed about
    -- whether the run was even valid.  The probe is a STAT of the very paths
    -- the reads use (`runtimePartPaths`), EVERY part not just the first, so a
    -- complete runtime refuses nothing and pays one syscall per part — and a
    -- missing LAST part is refused by name like a missing first one (an
    -- incomplete runtime otherwise loads Ok, the guard below does not see it,
    -- and the group compiles against half a runtime).
    --
    -- THE GUARD WRAPS THE WHOLE TASK, AND THAT IS NOT COSMETIC: `errLine`
    -- returns the model STRING (`"elmc: ..."`), and every stage below consumes
    -- a String as TEXT — the runtime source, the corpus, a group's Elm.  A
    -- refusal returned from INSIDE the pipeline is therefore handed to the next
    -- consumer as input: MEASURED with this guard placed on the runtime READ
    -- instead, the refusal text became the runtime source and the run ended
    -- `-- SYNTAX PROBLEM ... runtime.mid:1:1 ... 1| elmc: runtime.mid not
    -- found: ...` — the refusal still written to elmc.err, but the group
    -- compiled anyway.  At the head of `ssaJobs` the String is `runSsa`'s
    -- return value, i.e. the final model, which is what `errLine` is for.
    Task.andThen
        (\missing ->
            case missing of
                Just path ->
                    errLine ("runtime part not found: " ++ path)

                Nothing ->
                    ssaJobsCorpus doors entryKey jobs elmTexts
        )
        (firstMissing runtimePartPaths)


ssaJobsCorpus : Doors -> String -> List Job -> List String -> Runtime.Task x String
ssaJobsCorpus doors entryKey jobs elmTexts =
    readCorpus
        |> Task.andThen
            (\corpus ->
                -- M1: read the runtime surface FILES once (the SAME anchor the
                -- corpus paths use, `runtimePartPaths`), load them once, and
                -- thread the record to every group — the once-per-process
                -- hoist, so the surface parse never becomes
                -- per-compileEntry-call.
                Task.andThen
                    (\rtTexts ->
                        -- THE ARM MUST MATCH THE FLAGS (perf word-arm-host-evals).
                        -- This driver emits the WORD arm (`wordVal = True`
                        -- below, matching run.js's default) but used to load the
                        -- runtime through `Rt.load`, which IS `loadArm False` —
                        -- the VAL splice.  So the native compiler spliced a
                        -- val-laid-out runtime into word-arm code: `Rt.recUpd`'s
                        -- val body (a 3-payload-word `mkval(14, ..)`) reached the
                        -- word-arm emitter, which correctly REFUSED it by name,
                        -- and the host lane's evals blob was val-laid-out so
                        -- `Rt.apply-at` was handed a non-closure and died with
                        -- "host: apply of a non-function value".  MEASURED: the
                        -- whole-compiler emit under this driver failed at 48 min
                        -- with exactly those two messages; the STOCK compiler
                        -- (run.js -> Main.elm -> `MidRt.loadArm flags.qbeWordWidth`)
                        -- was always right, which is why every fixture and the
                        -- corpus passed while the self-hosted emit could not.
                        -- ONE ARM, ONE SOURCE OF TRUTH: the call was fixed to
                        -- take the arm the record carried, so the two could not
                        -- drift apart again; the arm ARGUMENT is gone altogether
                        -- (VAL-REMOVAL 0.4 — the word arm is the only one), so
                        -- the drift is now unexpressible.
                        --
                        -- (VAL-REMOVAL V1/U1c-1) AND ONE WIDTH: 64 is the flag
                        -- record's `wordWidth` twin below (`wordWidth = 64`,
                        -- matching run.js's default), hand-copied for the same
                        -- reason every other default here is — the seed is this
                        -- file's own emit, so a width left at 32 would make the
                        -- native compiler splice the 4-byte runtime while the
                        -- stock one splices the 8-byte text, and the .ssa fixed
                        -- point would stop closing.
                        case loadParts doors rtTexts of
                            Err msg ->
                                -- the payload already NAMES the part it is in
                                -- (`Mid.Rt`'s per-part render), so no prefix.
                                errLine msg

                            Ok rt ->
                                -- A runtime.mid THAT IS THERE BUT LOADS WITH NO
                                -- DEFUNS IS A REFUSAL TOO — the stat guard above
                                -- cannot see it, because the FILE exists.  The
                                -- empty text and a comments-only file both parse
                                -- to a module with no surface defuns, `loadArm`
                                -- answers Ok, and every group then compiles
                                -- against a runtime with no seats and reports
                                -- SUCCESS: MEASURED with the pre-guard tree
                                -- binary, BOTH variants from a complete corpus ->
                                -- exit 0 in 31.0 s / 32.0 s, stdout `"elmc: wrote
                                -- 1 outputs"`, stderr empty, NO elmc.err, and a
                                -- 115-byte output reading `err qbe: rawCall to
                                -- Rt.allocVector.surface-seat — not a defun of this
                                -- program (word-level C seats are rawCallRaw)` —
                                -- the CORE's complaint about one seat, never the
                                -- fact that the runtime has none at all.
                                --
                                -- PLACED HERE, IN THE LOAD'S `Ok` ARM, BECAUSE THIS
                                -- IS THE FINAL-MODEL SEAT (the same reason the
                                -- absent-runtime guard heads `ssaJobs`): `errLine`
                                -- returns the model STRING, and any stage that
                                -- PRODUCES text for a later stage would hand the
                                -- refusal to that consumer as input — the
                                -- measured failure mode of the first placement of
                                -- the guard above, where the refusal became the
                                -- runtime SOURCE and the group compiled anyway.
                                -- `parsedSource` is `Ok ast` on every loaded
                                -- runtime (`loadArmParts` builds it that way) and `ast`
                                -- is exactly the surface defun list, so `Ok []` is
                                -- "loaded, zero defuns" and not a guess.
                                case noDefunsRefusal rt.parsedSource of
                                    Just refusal ->
                                        errLine refusal

                                    Nothing ->
                                        let
                                            elmGroups =
                                                regroupElm jobs elmTexts
                                        in
                                        -- M4: resolve each job's `.mid` IMPORTS (reader-side,
                                        -- relative to the importing file), then read them plus
                                        -- the explicit mids, then compile each job.
                                        resolveJobs jobs elmGroups
                                            |> Task.andThen
                                                (\midResults ->
                                                    writeBundles
                                                        doors
                                                        (zipJobs jobs
                                                            (zipWith (renderJob doors entryKey rt corpus)
                                                                (zipWith (\job elmGroup -> ( job, elmGroup )) jobs elmGroups)
                                                                midResults
                                                            )
                                                        )
                                                        []
                                                )
                    )
                    (ioRuntimeParts doors)
            )


renderJob : Doors -> String -> Rt.Runtime -> List String -> ( Job, List String ) -> Result String (List String) -> String
renderJob doors entryKey rt corpus ( job, elmGroup ) midResult =
    case midResult of
        Err msg ->
            "err " ++ msg

        Ok midTexts ->
            -- TWO BACKENDS, ONE DISPATCH POINT — run.js's own split
            -- (`OSIER_BACKEND=js` routes the SAME front end through
            -- `Mid.WasmModule.compileEntry` and emits JavaScript text).  A
            -- `.js` output is never written when it starts `err ` (run.js's
            -- rule, mirrored in `writeBundles`): a refusal in a `.js` file
            -- would read as a SyntaxError far from the compiler error that
            -- caused it, while the QBE lane's `err ` payload IS the artifact
            -- convention the corpus and the compile_error rows read.
            if doors.backend == "js" then
                case WasmModule.compileEntry rt doors.wordWidth doors.moduleMb corpus elmGroup midTexts entryKey doors.typeCtlLit of
                    Ok js ->
                        js

                    Err msg ->
                        "err " ++ msg

            else
                -- THE FLAG VECTOR IS run.js's, DERIVED FROM THE ENVIRONMENT
                -- (`flagsFromEnv`): every `QBE_NO*` switch with run.js's own
                -- comparison and default.  It used to be a HAND-COPIED literal
                -- here, which is the drift class this file's history records
                -- three times (VR3b1's shifted positional slot and two
                -- "twin left off" fixed-point breaks): the seed is this file's
                -- own emit, so a default that disagrees with run.js's stops the
                -- .ssa fixed point closing.  A field run.js gains is now a
                -- MISSING FIELD — a type error in whichever compiler builds
                -- this file — never a silently shifted slot.
                renderSsa (QbeModule.compileEntry rt corpus elmGroup midTexts entryKey doors.flags)


-- ======================= the `--interpret` lane =======================
-- `elmc --interpret <entry> <src...> [-- args...]` evaluates the program
-- instead of emitting it: the front end is the SAME one `--ssa` drives, and
-- the assembled `Mid.Ir` program is handed to Mid.Interp (see that module's
-- header for the machine, the word arm and the collector-never-runs decision).
--
-- THE PAYLOAD IS THE INTERPRETER'S OWN, VERBATIM — `ok <code> <outhex>|<errhex>`
-- or `err <msg>` — printed as this driver's model line.  That is exactly the
-- string run.js parses out of the emit port (run.js's `runInterpret`), so the
-- program's BYTES survive as a hex field instead of being re-encoded, and a
-- caller byte-compares after the hex decode.  ONE DELIBERATE GAP: run.js also
-- drives `--dump`/`--trace`, which are DIAGNOSTIC shapes (a machine dump, a
-- step trace) and not the payload the fidelity rests on; this lane runs
-- `mode = "run"` only.
--
-- The premise guards are the .ssa lane's, for the same measured reason: every
-- read in this driver maps a failed open to "" (`Rt.hostLeafReadFile`'s M6
-- arm), so an absent corpus / runtime.mid / source would compile EMPTY text
-- and report SUCCESS.  A refusal by name is the only honest answer.


runInterpretLane : Doors -> String -> List String -> List String -> Runtime.Task x String
runInterpretLane doors entryKey paths args =
    let
        job =
            splitJob paths ""
    in
    Task.andThen
        (\corpusStat ->
            if corpusStat.isDir then
                Task.andThen
                    (\missing ->
                        case missing of
                            Just path ->
                                errLine ("source not found: " ++ path)

                            Nothing ->
                                Task.andThen
                                    (\missing ->
                                        case missing of
                                            Just path ->
                                                errLine ("runtime part not found: " ++ path)

                                            Nothing ->
                                                interpretJob doors entryKey job args
                                    )
                                    (firstMissing runtimePartPaths)
                    )
                    (firstMissing (allSourcePaths [ job ]))

            else
                errLine ("corpus not found: " ++ corpusRoot)
        )
        (Io.stat corpusRoot)


interpretJob : Doors -> String -> Job -> List String -> Runtime.Task x String
interpretJob doors entryKey job args =
    readCorpus
        |> Task.andThen
            (\corpus ->
                Task.andThen
                    (\rtTexts ->
                        -- THE ARM IS THE WORD ARM, the same width the .ssa lane
                        -- passes to Rt.loadArmParts and the same arm the
                        -- interpreter's value representation is (Mid.Interp's
                        -- header).
                        case loadParts doors rtTexts of
                            Err msg ->
                                errLine msg

                            Ok rt ->
                                case noDefunsRefusal rt.parsedSource of
                                    Just refusal ->
                                        errLine refusal

                                    Nothing ->
                                        -- The group's .mid imports resolve
                                        -- exactly as the .ssa lane resolves
                                        -- them (resolveJob), so both lanes see
                                        -- the same runtime surface.
                                        Task.andThen
                                            (\elmTexts ->
                                                Task.andThen
                                                    (\midResult ->
                                                        case midResult of
                                                            Err msg ->
                                                                errLine msg

                                                            Ok midTexts ->
                                                                Task.succeed
                                                                    (Interp.run rt
                                                                        { corpusSources = corpus
                                                                        , groupSources = elmTexts
                                                                        , groupMids = midTexts
                                                                        , entry = entryKey
                                                                        , args = args
                                                                        , mode = "run"
                                                                        -- The env-derived vector's own
                                                                        -- `QBE_NOTYPECTLIT` value: the
                                                                        -- interpreter lane flips WITH the
                                                                        -- qbe lane, so the two agree.
                                                                        , typeCtlLit = doors.typeCtlLit
                                                                        }
                                                                    )
                                                    )
                                                    (resolveJob job elmTexts)
                                            )
                                            (readAll job.sources)
                    )
                    (ioRuntimeParts doors)
            )





-- ======================= M4: reader-side .mid import resolution =======================
-- Mirrors run.js's resolveMidImports exactly (see run.js for the resolution
-- rule and the honest floor).  The two drivers must resolve the same group the
-- same way, or their emits diverge (the node-vs-native byte-compare is the
-- proof).  `import X` -> `<dir-of-importing-file>/X.mid`, by EXISTENCE; a
-- resolved .mid whose `module` header disagrees with the import name is LOUD.


resolveJobs : List Job -> List (List String) -> Runtime.Task x (List (Result String (List String)))
resolveJobs jobs elmGroups =
    seqMap (zipWith resolveJob jobs elmGroups)


resolveJob : Job -> List String -> Runtime.Task x (Result String (List String))
resolveJob job elmTexts =
    let
        -- (import name, resolved path) for each import whose .mid EXISTS — the
        -- existence is stat-checked below, so a missing file is never read (it
        -- is an Elm import, untouched).
        candidates =
            importedMids (zipWith (\p t -> ( p, t )) job.sources elmTexts)
    in
    resolveExisting candidates
        |> Task.andThen
            (\existing ->
                readAll (List.map (\( _, p ) -> p) existing ++ job.mids)
                    |> Task.map
                        (\texts ->
                            let
                                nImported =
                                    count existing

                                importedTexts =
                                    take nImported texts

                                explicitTexts =
                                    drop nImported texts
                            in
                            case firstHeaderMismatch existing importedTexts of
                                Just ( name, path, header ) ->
                                    Err ("import " ++ name ++ ": " ++ path ++ " declares module " ++ header ++ " (a .mid's module header must match the import name)")

                                Nothing ->
                                    Ok (importedTexts ++ explicitTexts)
                        )
            )


resolveExisting : List ( String, String ) -> Runtime.Task x (List ( String, String ))
resolveExisting candidates =
    case candidates of
        [] ->
            Task.succeed []

        ( name, path ) :: rest ->
            Task.andThen
                (\exists ->
                    Task.andThen
                        (\kept ->
                            Task.succeed
                                (if exists then
                                    ( name, path ) :: kept

                                 else
                                    kept
                                )
                        )
                        (resolveExisting rest)
                )
                (Task.map (\s -> s.isFile) (Io.stat path))


importedMids : List ( String, String ) -> List ( String, String )
importedMids pairs =
    importedMidsHelp [] pairs []


importedMidsHelp : List String -> List ( String, String ) -> List ( String, String ) -> List ( String, String )
importedMidsHelp seen pairs acc =
    case pairs of
        [] ->
            -- `acc` is built by APPEND in importNamesOf (acc ++ [ (n,p) ]), so
            -- it is ALREADY in first-import order — the old `reverse acc` here
            -- flipped it against run.js's order (masked today because
            -- userSurface key-sorts, but the first-mismatch error selection
            -- differed between the two lanes: the exact mirror hazard).
            acc

        ( path, text ) :: rest ->
            let
                ( acc1, seen1 ) =
                    importNamesOf (dirOf path) seen acc (importNames text)
            in
            importedMidsHelp seen1 rest acc1


importNamesOf : String -> List String -> List ( String, String ) -> List String -> ( List ( String, String ), List String )
importNamesOf dir seen acc names =
    case names of
        [] ->
            ( acc, seen )

        n :: rest ->
            let
                p =
                    resolveMidPath dir n
            in
            if memberPath p seen then
                importNamesOf dir seen acc rest

            else
                importNamesOf dir (p :: seen) (acc ++ [ ( n, p ) ]) rest


memberPath : String -> List String -> Bool
memberPath p seen =
    List.any (\q -> q == p) seen


importNames : String -> List String
importNames text =
    List.filterMap importNameOf (Str.lines text)


importNameOf : String -> Maybe String
importNameOf line =
    keywordName "import" 6 line


-- M4NICE: THE TOKEN RULE IS MIRRORED EXACTLY in run.js (`importNames` /
-- `midModuleName`): the keyword, then ONE OR MORE of the CORE's whitespace,
-- then an UPPERCASE-first name over the charset [A-Za-z0-9_.].  The separator
-- is space/`\r` only — that is the core's own whitespace (ParserFast.elm:2852
-- takes exactly space, `\n`, `\r`), and a `\n` cannot occur inside a
-- `Str.lines` line.  A TAB is therefore NOT a separator in either lane:
-- `import\tX` is not the language (the core refuses it "parse failed"), and
-- the old `startsWith "import "` + not-space/tab charset disagreed with
-- run.js's regex on exactly that class of line — inside a comment or a string
-- literal at column 0, where the file IS legal and the two lanes resolved
-- DIFFERENT `.mid` sets (MEASURED: run.js refused a legal program the native
-- lane compiled).
keywordName : String -> Int -> String -> Maybe String
keywordName kwd kwdLen s =
    if String.startsWith kwd s then
        case String.toList (String.dropLeft kwdLen s) of
            c :: rest ->
                if isSepWs c then
                    upperName (dropSepWs rest)

                else
                    Nothing

            [] ->
                Nothing

    else
        Nothing


-- run.js's `[ \r]+` VERBATIM: the separator class is space/CR and NOTHING
-- else, repeated.  A wider skip here (e.g. dropping a tab after the first
-- space) would make this lane resolve `import <SPACE><TAB>X` where run.js
-- resolves nothing — a divergence in the OTHER direction, the mirror hazard
-- this unit exists to close.
isSepWs : Char -> Bool
isSepWs c =
    c == ' ' || c == '\r'


dropSepWs : List Char -> List Char
dropSepWs chars =
    case chars of
        c :: rest ->
            if isSepWs c then
                dropSepWs rest

            else
                chars

        [] ->
            []


upperName : List Char -> Maybe String
upperName chars =
    case chars of
        c :: rest ->
            if isNameStart c then
                Just (String.fromList (c :: takeWhileName isNameChar rest))

            else
                Nothing

        [] ->
            Nothing


-- ASCII `[A-Z]` / `[A-Za-z0-9_.]` via the Prelude's `Char.isUpper` /
-- `Char.isAlphaNum` (which are `65 <= charToCode c <= 90` etc.), NOT
-- `c >= 'A'` — MEASURED: char ORDERING mislowers in the QBE core (`'A' >= 'A'`
-- evaluates FALSE), which is why every other selfhost module reaches for
-- Char.isUpper/toCode.  `Char.isUpper c` is exactly ASCII A-Z and
-- `Char.isAlphaNum c || c == '_' || c == '.'` is exactly run.js's
-- `[A-Za-z0-9_.]`.
isNameStart : Char -> Bool
isNameStart c =
    Char.isUpper c


isNameChar : Char -> Bool
isNameChar c =
    Char.isAlphaNum c || c == '_' || c == '.'


-- ASCII whitespace, the set run.js's `midTrim` strips — MIRRORED, and
-- deliberately restricted to ASCII: the exotic members of JS `\s` are not
-- stripped in either lane (such a `.mid` is refused loudly by the core).
isMidWs : Char -> Bool
isMidWs c =
    c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\u{000B}' || c == '\u{000C}'


dropMidWs : List Char -> List Char
dropMidWs chars =
    case chars of
        c :: rest ->
            if isMidWs c then
                dropMidWs rest

            else
                chars

        [] ->
            []


midTrim : String -> String
midTrim s =
    String.fromList (reverse (dropMidWs (reverse (dropMidWs (String.toList s)))))


midModuleName : String -> Maybe String
midModuleName text =
    firstModuleName (Str.lines text)


-- M4NICE: the SKIP predicate is the mirror of run.js's `midModuleName` — a
-- line is skipped after TRIMMING, so a CRLF's `\r`, a blank FIRST line and an
-- indented comment are all skipped.  It used to skip only `l == ""`, which
-- made a `\r\n`-plus-blank-line `.mid` read as headerless while run.js saw
-- `module Othername` — a reader-side DIVERGENCE (MEASURED: run.js refused
-- "declares module Othername" while this lane deferred to the core's
-- "unknown name: Mismatch.answer").  `''`/`Just` here both mean "no header"
-- exactly as run.js's `''` does; the core's own header parser skips
-- whitespace and comments the same way (RtLang/Parse.elm:1217).
firstModuleName : List String -> Maybe String
firstModuleName lines =
    case lines of
        [] ->
            Nothing

        l :: rest ->
            let
                t =
                    midTrim l
            in
            if t == "" || String.startsWith "//" t then
                firstModuleName rest

            else
                keywordName "module" 6 t


firstHeaderMismatch : List ( String, String ) -> List String -> Maybe ( String, String, String )
firstHeaderMismatch imported texts =
    case ( imported, texts ) of
        ( ( name, path ) :: restImported, text :: restTexts ) ->
            case midModuleName text of
                Just header ->
                    if header == name then
                        firstHeaderMismatch restImported restTexts

                    else
                        Just ( name, path, header )

                Nothing ->
                    firstHeaderMismatch restImported restTexts

        _ ->
            Nothing


dirOf : String -> String
dirOf path =
    case reverse (Str.split "/" path) of
        _ :: rest ->
            String.join "/" (reverse rest)

        [] ->
            path


resolveMidPath : String -> String -> String
resolveMidPath dir name =
    if dir == "" then
        name ++ ".mid"

    else
        dir ++ "/" ++ name ++ ".mid"


takeWhileName : (Char -> Bool) -> List Char -> List Char
takeWhileName pred chars =
    case chars of
        c :: rest ->
            if pred c then
                c :: takeWhileName pred rest

            else
                []

        [] ->
            []


zipWith : (a -> b -> c) -> List a -> List b -> List c
zipWith f xs ys =
    case ( xs, ys ) of
        ( x :: xr, y :: yr ) ->
            f x y :: zipWith f xr yr

        _ ->
            []


renderSsa : Result String String -> String
renderSsa result =
    case result of
        Ok ssa ->
            ssa

        Err msg ->
            "err " ++ msg


writeBundles : Doors -> List ( Job, String ) -> List String -> Runtime.Task x String
writeBundles doors pairs done =
    case pairs of
        [] ->
            Task.succeed ("elmc: wrote " ++ String.fromInt (count done) ++ " outputs")

        ( job, bundle ) :: rest ->
            -- run.js's js rule, mirrored: a REFUSED group is a process
            -- failure, never an artifact.  A `.js` file holding `err <msg>`
            -- would run as a broken program reported as a SyntaxError, far
            -- from the compiler error that caused it — so nothing is written,
            -- and the refusal is the final model (plus elmc.err).  The QBE
            -- lane keeps writing its own error text into the `.ssa`: that IS
            -- the artifact convention the corpus and the compile_error rows
            -- read.
            if doors.backend == "js" && String.startsWith "err " bundle then
                errLine ("js: " ++ String.dropLeft 4 bundle)

            else
                Task.andThen
                    (\_ -> writeBundles doors rest (job.output :: done))
                    (Io.writeFile job.output bundle)


zipJobs : List Job -> List String -> List ( Job, String )
zipJobs jobs bundles =
    case jobs of
        [] ->
            []

        j :: jrest ->
            case bundles of
                b :: brest ->
                    ( j, b ) :: zipJobs jrest brest

                [] ->
                    []


-- ======================= tiny List helpers =======================
-- (Prelude's map/filter/... are in scope unqualified, but `length`/`concat`
-- spellings differ from elm/core; local helpers keep this self-contained.)


seqMap tasks =
    case tasks of
        [] ->
            Task.succeed []

        t :: rest ->
            Task.andThen (\v -> Task.andThen (\vs -> Task.succeed (v :: vs)) (seqMap rest)) t


concatMap2 : (a -> List b) -> List a -> List b
concatMap2 f xs =
    case xs of
        [] ->
            []

        x :: rest ->
            append2 (f x) (concatMap2 f rest)


append2 : List a -> List a -> List a
append2 xs ys =
    case xs of
        x :: rest ->
            x :: append2 rest ys

        [] ->
            ys


splitAt : List Int -> List a -> List (List a)
splitAt ns xs =
    case ns of
        [] ->
            []

        n :: rest ->
            take n xs :: splitAt rest (drop n xs)


count : List a -> Int
count xs =
    case xs of
        _ :: rest ->
            1 + count rest

        [] ->
            0


take : Int -> List a -> List a
take n xs =
    if n <= 0 then
        []

    else
        case xs of
            x :: rest ->
                x :: take (n - 1) rest

            [] ->
                []


drop : Int -> List a -> List a
drop n xs =
    if n <= 0 then
        xs

    else
        case xs of
            _ :: rest ->
                drop (n - 1) rest

            [] ->
                []


errLine : String -> Runtime.Task x String
errLine msg =
    Task.andThen (\_ -> Task.succeed ("elmc: " ++ msg)) (Io.writeFile "elmc.err" ("err " ++ msg ++ "\n"))


-- ================ the environment (run.js's env contract) ================
-- ONE read of every knob run.js reads, then a pure decode.  The comparison for
-- each knob is run.js's OWN: `!== '1'` (a rollback hatch, ON unless set to 1),
-- `!== '0'` (ON unless set to 0), `=== '1'` (a measurement hatch, OFF unless
-- set), and `QBE_NOCSE`'s three levels.  Copying the DEFAULTS without copying
-- the comparisons is how a twin drifts, so the comparisons live here and
-- nowhere else.


envNames : List String
envNames =
    [ "QBE_ENTRY"
    , "OSIER_BACKEND"
    , "QBE_WORDWIDTH"
    , "OSIER_HOLE_MODEL"
    , "QBE_NOFLATTEN"
    , "QBE_NOREP"
    , "QBE_NOPRIMDIRECT"
    , "QBE_NOMIDRT"
    , "QBE_MIDZIG"
    , "QBE_NORTLEAN"
    , "QBE_NOMONO"
    , "QBE_NODEFUNC"
    , "QBE_NOAFFINE"
    , "QBE_NODEADFN"
    , "QBE_NOCLONEMERGE"
    , "QBE_AFFINECENSUS"
    , "QBE_NOCONSARR"
    , "QBE_NOREC"
    , "QBE_NOEQPTRFAST"
    , "QBE_NOTYPESPEC"
    , "QBE_TYPECENSUS"
    , "QBE_LOWCENSUS"
    , "QBE_APPLY_CENSUS"
    , "QBE_NOTYPECTLIT"
    , "QBE_MIDGC_YOUNG"
    , "QBE_NOCSE"
    , "QBE_NOLEAF"
    , "QBE_NOFASTPAYLOAD"
    , "QBE_VALREP"
    , "QBE_MIDGC"
    , "QBE_MIDDRIVER"
    , "OSIER_WORD32_PROBE"
    , "OSIER_MODULE_MB"
    ]


readEnv : List String -> Runtime.Task x (List ( String, String ))
readEnv names =
    seqMap (List.map (\n -> Task.map (\v -> ( n, v )) (Io.getenv n)) names)


-- An UNSET and an EMPTY variable are the same answer (`""`), which is what
-- every comparison below wants: `knob "X" env /= "1"` is run.js's
-- `process.env.X !== '1'` for both spellings.
knob : String -> List ( String, String ) -> String
knob name env =
    case env of
        ( n, v ) :: rest ->
            if n == name then
                v

            else
                knob name rest

        [] ->
            ""


onUnlessOne : String -> List ( String, String ) -> Bool
onUnlessOne name env =
    knob name env /= "1"


onUnlessZero : String -> List ( String, String ) -> Bool
onUnlessZero name env =
    knob name env /= "0"


onIfOne : String -> List ( String, String ) -> Bool
onIfOne name env =
    knob name env == "1"


-- `QBE_NOCSE`: unset/empty -> 1 (C1's hoist, the shipping level), `0` -> 0,
-- `2` -> 2.  run.js parses with `Number()`.  A level this lane does not know is
-- REFUSED before it gets here (`knobRefusal`, run.js:210-212's own sentence),
-- so this resolver only ever sees the three spellings above — the old
-- "resolve an unknown level to the shipping one" arm is gone with the refusal.
cseLevelOf : List ( String, String ) -> Int
cseLevelOf env =
    case knob "QBE_NOCSE" env of
        "0" ->
            0

        "2" ->
            2

        _ ->
            1


-- THE LOUD REFUSALS, in run.js's own order (run.js reads them at module load:
-- QBE_MIDGC :196, QBE_NOCSE :209, QBE_VALREP :616, QBE_MIDDRIVER :769) and
-- with run.js's own sentence.  A lane that ACCEPTED one of these would compile
-- an invocation run.js calls INVALID — the drift this file's env contract
-- exists to prevent, one level up from a drifted default.  Every sentence is
-- run.js's verbatim minus its `run.js: ` program prefix (this driver's
-- refusals land in `elmc.err` as `err <msg>`).
knobRefusal : List ( String, String ) -> Maybe String
knobRefusal env =
    if knob "QBE_MIDGC" env == "0" then
        Just "QBE_MIDGC=0 is no longer supported — the Zig collector is deleted (zighost Z0); the Mid collector is the only one. Nothing selects a collector any more."

    else if not (List.member (knob "QBE_NOCSE" env) [ "", "0", "1", "2" ]) then
        Just ("QBE_NOCSE='" ++ knob "QBE_NOCSE" env ++ "' is not a contraction level (expected 0, 1 or 2)")

    else if knob "QBE_VALREP" env /= "" then
        valRepRefusal (knob "QBE_VALREP" env)

    else if knob "QBE_MIDDRIVER" env == "0" then
        Just "QBE_MIDDRIVER=0 is no longer supported — the Zig arm is gone; the attribution window closed at B4. The Mid driver is the only route."

    else
        Nothing


-- run.js keeps TWO sentences for `QBE_VALREP` (:620-631): `val` is the DELETED
-- arm's own sentence (the absence pin — what a reader of an old script types),
-- and every other value gets the KNOB-IS-GONE one.
valRepRefusal : String -> Maybe String
valRepRefusal raw =
    if raw == "val" then
        Just "QBE_VALREP=val is DELETED (VAL-REMOVAL V3) - the 40-byte {tag,payload} value cell is gone; the word is the only value representation and it is not a choice: QBE_WORDWIDTH=64|32"

    else
        Just ("QBE_VALREP='" ++ raw ++ "' is gone along with the val arm (VAL-REMOVAL 0.8) - the value representation is not a switch any more; unset QBE_VALREP and set QBE_WORDWIDTH=64|32")


-- THE REFUSAL WITH A RUNNER HALF.  `OSIER_HOLE_MODEL` needs the two-phase
-- driver (a hole search's refused requests answered by a model runner in
-- `tools/m3-runner.mjs`); this lane has no runner half, and an empty
-- `holeCandidates` dict with the hatch ON would compile a report the checker
-- never gets an answer for.  A sentence is the only honest answer.
holeModelRefusal : String
holeModelRefusal =
    "OSIER_HOLE_MODEL is set: the hole-model hatch needs the two-phase driver's model runner, which this driver has no half for — unset OSIER_HOLE_MODEL (or use run.js) for the native lane"


doorsFor : String -> List ( String, String ) -> Result String Doors
doorsFor override env =
    case knobRefusal env of
        Just msg ->
            Err msg

        Nothing ->
            doorsForKnobs override env


doorsForKnobs : String -> List ( String, String ) -> Result String Doors
doorsForKnobs override env =
    let
        asked =
            if override == "" then
                knob "OSIER_BACKEND" env

            else
                override

        backend =
            if asked == "" then
                "qbe"

            else
                asked

        widthRaw =
            knob "QBE_WORDWIDTH" env

        -- `OSIER_MODULE_MB` — the js/wasm artifact's memory budget, run.js's
        -- own knob and its own default.  It is read in the SAME place as the
        -- width because it changes the ARTIFACT's shape (the module's declared
        -- memory maximum + the GC layout carved out of it), so it belongs to
        -- the flags a compile is valid under, not to a diagnostic.
        moduleMbRaw =
            knob "OSIER_MODULE_MB" env

        moduleMb =
            if moduleMbRaw == "" then
                Just 64

            else
                String.toInt moduleMbRaw
    in
    if moduleMb == Nothing || Maybe.withDefault 0 moduleMb < 1 then
        Err ("OSIER_MODULE_MB='" ++ moduleMbRaw ++ "' is not a memory budget in MiB (expected a positive integer)")

    else if backend /= "qbe" && backend /= "js" then
        Err ("OSIER_BACKEND='" ++ backend ++ "' is not a backend (expected 'qbe' or 'js')")

    else if knob "OSIER_HOLE_MODEL" env /= "" then
        Err holeModelRefusal

    else if widthRaw == "32" then
        Ok (doorsWith backend 32 moduleMb env)

    else if widthRaw == "64" || widthRaw == "" then
        if backend == "js" then
            Err "OSIER_BACKEND=js has no 64-bit word — a 64-bit word does not fit a JS number; BigInt is parked (plan F1). Set QBE_WORDWIDTH=32 for the js word model"

        else
            Ok (doorsWith backend 64 moduleMb env)

    else
        Err ("QBE_WORDWIDTH='" ++ widthRaw ++ "' is not a word width (expected '32' or '64')")


doorsWith : String -> Int -> Maybe Int -> List ( String, String ) -> Doors
doorsWith backend width moduleMb env =
    { entry = knob "QBE_ENTRY" env
    , backend = backend
    , wordWidth = width
    , moduleMb = Maybe.withDefault 64 moduleMb
    , typeCtlLit = onUnlessOne "QBE_NOTYPECTLIT" env
    , applyCensus = onIfOne "QBE_APPLY_CENSUS" env
    , flags = flagsFromEnv width env
    }


flagsFromEnv : Int -> List ( String, String ) -> QbeModule.Flags
flagsFromEnv width env =
    { flatten = onUnlessOne "QBE_NOFLATTEN" env
    , rep = onUnlessOne "QBE_NOREP" env
    , primDirect = onUnlessOne "QBE_NOPRIMDIRECT" env
    , midRt = onUnlessOne "QBE_NOMIDRT" env
    , midCons = onUnlessOne "QBE_MIDZIG" env
    , rtLean = onUnlessOne "QBE_NORTLEAN" env
    , mono = onUnlessOne "QBE_NOMONO" env
    , defunc = onUnlessZero "QBE_NODEFUNC" env
    , affine = onUnlessZero "QBE_NOAFFINE" env
    , deadFn = onUnlessOne "QBE_NODEADFN" env
    , cloneMerge = onUnlessOne "QBE_NOCLONEMERGE" env
    , affineCensus = onIfOne "QBE_AFFINECENSUS" env
    , wordWidth = width
    , consArr = onUnlessOne "QBE_NOCONSARR" env
    , rec = onUnlessOne "QBE_NOREC" env
    , typeSpec = onUnlessOne "QBE_NOTYPESPEC" env
    , midGc = True
    , cseLevel = cseLevelOf env
    , midGcYoung = onUnlessZero "QBE_MIDGC_YOUNG" env
    , leafFree = onUnlessOne "QBE_NOLEAF" env
    , fastPayload = onUnlessOne "QBE_NOFASTPAYLOAD" env
    , eqPtrFast = onUnlessOne "QBE_NOEQPTRFAST" env
    , typeCensus = onIfOne "QBE_TYPECENSUS" env
    , typeCtlLit = onUnlessOne "QBE_NOTYPECTLIT" env
    , lowCensus = onIfOne "QBE_LOWCENSUS" env
    , holeModel = ""
    , holeK = 8
    , holeSeed = 0
    , holeCandidates = Dict.empty
    }
