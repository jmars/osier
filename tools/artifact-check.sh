#!/usr/bin/env bash
# artifact-check.sh — the artifact package's per-claim verification.
#
# The paper (docs/research/osier-paper.md) cites its evidence per claim: the
# planning spine's C1–C27 (paper-plan.md §5) and the staging arc's S1–S21 (§5b),
# plus the two claims those tables do not carry but the paper's §6.6/§8 make
# (the frame-contract validator, the adversarial battery).  THIS SCRIPT is the
# reviewer's command: it runs the instrument each claim names, and prints
# PASS / FAIL / STALE / SKIP per CLAIM, with the measured line beside it.
#
# WHAT IT IS NOT.  It is not a replacement for the full evidence chain
# (`tools/osier-numbers.sh` runs the whole gate + corpus + suite + Lean build),
# and it does not re-derive a number the paper prints: it REPRODUCES the claim
# and prints the number it got, so a referee can compare.  Two instruments are
# deliberately NOT run — the ~58-minute self-host fixed point
# (`tools/qbe-bootstrap.sh --verify`, a checkpoint, never a gate) and a full
# gate run.  Both are named on their claim's SKIP line with the cost measured
# here, so nothing is silently absent.
#
# COST TIERS (MEASURED — see docs/artifact/README.md §3/§6; the numbers are
# from a host running five other lanes, so they are upper bounds):
#   --fast      build + Lean build + the counts + the fixture matrix + the
#               document claims                                     (15 s)
#   (default)   + the fixture gate over the SPINE'S OWN ROWS in ONE --only
#               invocation, the validator's fixture pins + sweep, the battery,
#               the corpus byte-identity emit               (~60 min loaded)
#   --all       + the staged-interp measure and the runTask recount
#                                                          (~75 min loaded)
# The instruments are the cost: the gate re-typechecks the corpus per selected
# row, the corpus emit is one node process per group, and the battery compiles
# 30 probes.  A quiet host is several times faster; --jobs is passed through.
# A tier the reviewer does not run is reported as SKIP with the exact command
# and the measured cost, never silently.
#
# PREREQUISITES (a fresh clone has neither compiler.js nor a qbe binary):
#   on PATH: node, jq, rg (ripgrep), cc, make, python3, sha256sum
#   elm 0.19.2   -> $ELM_BIN, or `elm` on PATH
#   Lean 4       -> `lake` on PATH, or $ELAN_HOME/bin/lake (ELAN_HOME=/agent-home/.elan here)
#   the tree's own checkouts: osier-compiler/.elm-cache (the offline elm package
#   cache) and vendor/qbe (plain C).  The script BUILDS what is missing:
#       tools/elm-make-expanded.sh make osier-compiler src/Main.elm compiler.js
#       tools/elm-make-expanded.sh make osier-compiler src/TestMain.elm test-compiler.js   (--all)
#       make -C vendor/qbe -j$JOBS
#   `souffle` is NOT a prerequisite: the Datalog pilot is an optional stage and
#   no gate phase calls it, so its claim is a SKIP naming the tool.
#
# USAGE (from the repo root, or from anywhere):
#   tools/artifact-check.sh                     # the default tier
#   tools/artifact-check.sh --fast              # build + Lean + counts + matrix + battery
#   tools/artifact-check.sh --all               # every claim this script can run
#   tools/artifact-check.sh --only 'S1|S2|C27'  # a claim-id regex
#   tools/artifact-check.sh --list              # the claim -> command table (markdown)
#   tools/artifact-check.sh --check-list        # fail if docs/artifact/claims.md is stale
#   tools/artifact-check.sh --jobs 16 --keep    # parallelism; keep the scratch logs
#
# EXIT: 0 = every claim selected PASSed (STALE/SKIP are reported, not failures);
#       1 = a claim FAILED; 2 = a prerequisite/build step is missing.
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

MODE=run
TIER=default
ONLY=""
JOBS="$(nproc 2>/dev/null || echo 8)"
JOBS_GIVEN=0
KEEP=0
LIST_FILE="$ROOT/docs/artifact/claims.md"

while [ $# -gt 0 ]; do
  case "$1" in
    --fast)        TIER=fast ;;
    --all)         TIER=all ;;
    --only)        shift; [ $# -gt 0 ] || { echo "artifact-check: --only needs a claim-id regex" >&2; exit 2; }; ONLY="$1" ;;
    --only=*)      ONLY="${1#--only=}" ;;
    --list)        MODE=list ;;
    --check-list)  MODE=checklist ;;
    --jobs|-j)     shift; [ $# -gt 0 ] || exit 2; JOBS="$1"; JOBS_GIVEN=1 ;;
    --keep)        KEEP=1 ;;
    -h|--help)     sed -n '2,60p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "artifact-check: unknown argument '$1' (see --help)" >&2; exit 2 ;;
  esac
  shift
done
case "$JOBS" in ''|*[!0-9]*) echo "artifact-check: --jobs needs a number" >&2; exit 2 ;; esac

# ---------------------------------------------------------------------------
# THE CLAIM TABLE.  One ROW is one CHECK; rows sharing an id are one claim and
# the claim PASSes only when every one of its checks does.
#
#   id | class | payload | assertion | what it asserts
#
# class:
#   gate    payload = the gate's own check names (`name` or `name*N` = at least
#           N registrations); the assertion is an ERE one of that name's PASS
#           lines must match.  Every gate check is read from the ONE --only run.
#   lean    payload = theorem names; requires the Lean build, then each name
#           must be DECLARED in lean/*.lean.
#   script  payload = a shell command; assertion = an ERE its output must match.
#           A command shared by several claims runs ONCE (memoized).
#   count   payload = <what><op><n>; a measured count, printed beside the verdict.
#   skip    payload = the command that would run it; assertion = the reason.
#   stale   payload = the claim; assertion = why its evidence no longer holds.
CLAIMS=$(cat <<'EOF'
S1|lean|staging_escape_counterexample naive_types_the_escape payload_untypeable_ambient||the MetaOCaml prohibition, mechanized unconditionally
S2|lean|no_ill_scoped_code clean_mode_has_no_escapes clean_code_splices_under_refinement clean_rejects_escape||a code template is a store boundary
S3|lean|residual_sound relocation_fails_for_the_branch_store complete_staging_sound naive_residual_unsound||residual soundness, the store premise proved necessary
S4|lean|Reifies.det ResidualT.exists holes_ambient_licensed||the residual is a total function (theorems, not defs)
S5|lean|residual_text_deterministic mode_blind_text naive_escape_has_one_text demo_quote_text_is_unique emit_clam||emission determinism is a corollary
S6|gate|stagegen stageemit stagewords*2 stagenoq stageopen stagensp||the staging surface is real
S7|gate|stagehook_main*4 stagehook_bad stagehook_nomod||the compile-time hook, its four rows and two refusals
S8|script|tools/osier-staged-interp.sh|behaviour : staged == twin|the two paths print the same bytes
S8|script|tools/osier-staged-interp.sh|ratio  : twin/staged = ([1-9][0-9]+)\.[0-9]x|the specialisation pays (the direction, not the number)
S9|gate|stagedinterp_main*4||behavioural equality and determinism, four registrations
S10|gate|stagedinterp_main|byte-identical to expected/stagedinterp\.module\.txt|the raw residual's text is pinned
S10'|gate|stagedtyped_main*3 stagedtyped_oracle stagedtyped_open||the typed route's value/pin/determinism, the oracle, the open refusal
S10'|gate|stagedtyped_main|byte-identical to expected/stagedtyped\.module\.txt|the typed residual's text is pinned
S11|script|tools/osier-staged-interp.sh|StagedDsl=0 StagedPrograms=0 StagedDsl\.eval=0|the interpreter machinery is gone
S11|script|tools/osier-staged-interp.sh|delta \(staged-twin\) +-[0-9]+ bytes|the .ssa delta is small and negative
S12|gate|labelget labelname rowgadt_fsm rowgadt_lvar rowgadt_lvar_refuse labelrefuse labeluser_type labeluser_ctor||label variables and label terms are implemented
S13|skip|tools/qbe-bootstrap.sh --verify|~58-minute CHECKPOINT instrument: not a gate, not run here (the brief's own exclusion)|the self-host fixed point
S14|script|tools/osier-corpus-ssa.sh|BYTE-IDENTICAL \([0-9]+ artifacts = [0-9]+ baseline entries\)|the corpus compiles byte-identically
S14|skip|(cd osier-compiler && node test-run.js)|NOT minutes-scale even FILTERED (measured >10 min for one block, >25 min for the whole suite under load): the paper's assertion count is not re-derived here|the unit suite pins the checker by name
S15|lean|clam_hygienic holes_clam clean_rejects_escape_through_a_binder emit_clam||hygiene under the label binder
S16|gate|typedquote_binder_ok typedquote_ref_merge typedquote_binder_alias typedquote_binder_branch typedquote_openrender typedquote_binder_open typedquote_binder_dup typedquote_binder_wronglabel typedquote_binder_escape typedquote_binder_badname||the binder at the surface and the frozen-body rebuild
S17|gate|rank2_handler rank2_flagship rank2_id rank2_spec rank2_nested rank2_rigid_neg rank2_branch_neg rank2_escape_neg rank2_posrefuse rank2_shadow rank2_alpha rank2_aliasfield rank2_openbinder_neg rank2_render_name||rank-2 is checked, never inferred
S18|gate|links_main links_det links_oracle links_mismatch links_notlist links_dup links_openrender links_rigid||a library as staged text: accept, determinism, refusals
S18|gate|links_emit_text|byte-identical to expected/links_emit\.module\.txt|the Links record's generated text is pinned
S19|gate|hole_synth_adt hole_synth_record hole_synth_fun hole_synth_deep hole_synth_value hole_unchecked hole_undetermined hole_rigid hole_toodeep hole_never||a hole is filled by search, committed, re-checked
S20|gate|m1_stage m1_handler m1_multifield m1_nested m1_undetermined m1_rigid m1_nonrow m1_twohole m1_conflicting m1_extra_field m1_unchecked router_app router_types router_main router_emit_text router_oracle router_det router_mismatch router_badparam router_duplabel||the annotation hole, and the router as staged text
S21|gate|hole_toodeep*3 m3_refuse*4 m3bench||the deterministic search refuses; the model fills; the re-check types it
S21|gate|hole_toodeep|two \.m3bin compiles share sha256|the determinism pair
C1|doc|rg -n -A3 "VERDICT: SAFE" docs/research/osier-related-work.md|qualifier|no published type system refines a row variable by a branch-local equation
C2|doc|rg -n -F "not well specified" docs/research/osier-related-work.md|GADTs is not well specified|the idiom, in the 2024 maintainer record
C2|doc|rg -n -F "Garrigue & Rémy 2012" docs/research/osier-related-work.md|restricted|the first GADT implementation restricted objects/poly-variants
C3|doc|rg -n -F "Rows not instantiateable" docs/research/osier-related-work.md|Simonet|HMG(X) could carry a row theory and never has (never "cannot")
C4|doc|rg -n -F "new_a" docs/research/osier-related-work.md|unrestricted extension|insertion is typable in rows-only systems
C5|gate|rowgadt_setx|compiles clean|update is domain-preserving by construction
C5|lean|update_domain_preserving||the update theorem
C6|gate|rowgadt_select rowgadt_l3ii||only a branch-local capture type selects
C7|gate|rowgadt_eval|\[cons 1 \. true\]|the canonical three-branch evaluator type-checks and runs
C8|gate|rowgadt_escape rowgadt_hget_escape||a row equation never discharges at a result
C9|gate|rowgadt_absentfield||selection is licensed exactly by equation heads
C10|gate|rowgadt_escape_launder rowgadt_escape_wildcard||the two unsound programs the first escape check accepted, pinned
C10|lean|H2b_no_quantify_refined_tail H2b_wildcard_leak_shape h2b_let_severs_occurs||the two counterexamples, mechanized
C11|gate|rowgadt_shape_rebuild|compiles clean|the escape rule is domain-based: DROP rejected, REBUILD accepted
C12|gate|rowgadt_dup_rebuild rowgadt_dup_fewer||the duplicate-label coarse case, and the pinned false reject
C12|lean|h2b_domain_exactness h2b_overapproximation||exact for fresh labels, coarse for duplicates
C13|lean|h1_find_commutes h1_duplicate_shadow h1_no_shadow h1_head_only_vs_full h1_discharge_head_agrees||H1: the first-occurrence search commutes
C14|lean|h2a_truncation h2a_no_survival h2a_snapshot_is_suffix h2a_inner_snapshot_suffix||H2-a: truncation is exact and nesting-safe
C15|lean|update_reflexive_domain update_accepted_at_rho insertion_rejected_under_refinement insertion_shadow_domain_unchanged||update is well-typed at the abstract row; insertion is not
C15|gate|rowgadt_setx|compiles clean|the surface row that pins the update
C16|script|tools/osier-corpus-ssa.sh|BYTE-IDENTICAL|the corpus invariant (the gate's own count is C16's second check)
C16|count|gate-rows>=591||the gate registry only grows
C17|script|tools/osier-recount-runTask.sh|[0-9]+ of 20 branches check honestly|the interpreter branch recount (the spine prints 16; the tree's instrument answers 17 — README §4)
C18|skip||the typed-representation probes (probeA/probeA2/probeA_neg) live in /tmp: gap G3, nothing in the tree to run|the typed-representation experiment
C19|gate|rowgadt_l3i rowgadt_l3ii rowgadt_l3iii rowgadt_hget||the principality boundary sits on the native-row side
C20|skip||honest absence: no general soundness theorem exists, so there is nothing to execute|no general soundness theorem
C21|stale||SUPERSEDED: the spine says "no TForall in the type representation"; TForall is declared at osier-compiler/src/Type/Representation.elm:155 by the rank-2 arc (S17)|no general quantifier node
C22|gate|adtgaps refutpos refutneg refutbare||exhaustiveness and refutation both exist and work
C23|skip||stated as [U] in the plan: a cross-file kinding claim no corpus program exercises|ADT generic kinds, unexercised
C24|skip||the completeness probe (gNeg_letcase) is a /tmp artifact: gap G3|retry completeness
C25|doc|rg -n -F "discuss.ocaml.org" docs/research/osier-related-work.md|13718|practitioners hit this boundary today
C26|skip||build history (row-gadt.md §6): a record of what happened, not a re-runnable instrument|three of the four blockers were kinding defects
C27|count|theorems>=235||machine-checked theorems, by the chain's own method
C27|count|axioms=3||the trust base: the explicit unifier parameters
C27|count|sorry=0||no admitted proof
BAT|script|tools/g13-battery.sh|GREEN|the adversarial battery against the domain-based escape rule
MAT|script|tools/gen-fixture-matrix.sh --check||MATRIX.md is generated from the gate's registry and is not stale
M1|gate|midcval-sweep|0 FAIL|the frame-contract validator over this run's artifacts, plus its fixture pins
M2|skip|tools/midcval/souffle/gate.sh|needs `souffle` on PATH; an OPTIONAL pilot stage that no gate phase calls|the Datalog analysis over the exported fact set
EOF
)

# The tier a class belongs to.  `doc` runs an rg (seconds); `script` and
# `count` costs vary, so the two known-long commands are tiered by name.
tier_of() { # $1 = class, $2 = payload
  case "$1" in
    skip|stale) echo never ;;
    doc)        echo fast ;;
    lean)       echo fast ;;
    count)      echo fast ;;
    gate)       echo mid ;;
    script)
      case "$2" in
        tools/gen-fixture-matrix.sh*)                echo fast ;;
        tools/osier-staged-interp.sh*)               echo all ;;
        *TESTMAIN_FILTER*)                           echo all ;;
        *test-run.js*)                               echo never ;;
        tools/osier-corpus-ssa.sh*)                  echo mid ;;
        tools/osier-recount-runTask.sh*)             echo all ;;
        *)                                           echo mid ;;
      esac ;;
    *) echo mid ;;
  esac
}
tier_wanted() { # $1 = tier of this check
  case "$TIER" in
    fast)    [ "$1" = fast ] ;;
    all)     [ "$1" != never ] ;;
    *)       case "$1" in fast|mid) return 0 ;; *) return 1 ;; esac ;;
  esac
}
selected() { [ -z "$ONLY" ] || [[ "$1" =~ $ONLY ]]; }

# ---------------------------------------------------------------------------
# --list: the claim -> command table, generated from the table above.
# `a` `b` -> `a`, `b` (markdown code spans, for the generated table)
join_bt() { printf '%s' "$1" | tr ' ' '\n' | awk 'BEGIN { ORS="" } { printf "%s`%s`", (NR > 1 ? ", " : ""), $0 }'; }

list_markdown() {
  cat <<'HD'
<!-- GENERATED FILE — DO NOT EDIT BY HAND.
     Regenerate: tools/artifact-check.sh --list > docs/artifact/claims.md
     Staleness check: tools/artifact-check.sh --check-list -->

# Claim → command

One row per claim of the paper's spine (`C1–C27`, `S1–S21`), plus the four
claims the planning tables do not carry: `BAT` (the adversarial battery, §8),
`MAT` (the fixture matrix is generated and current), `M1` (the frame-contract
validator, §6.6) and `M2` (its Datalog pilot). Generated from the CHECK TABLE
inside `tools/artifact-check.sh`; the script and this table cannot drift, and
`--check-list` fails if they have.

`tier`: **fast** (seconds: the Lean build, the counts, the matrix, the document
greps), **mid** (the default tier adds the gate's `--only` run over the spine's
own rows, the validator's sweep, the battery and the corpus identity),
**all** (`--all` adds the staged-interp measure, the filtered unit suite and the
runTask recount), **never** (named with its cost and never run: the README §5).

| claim | what it asserts | exact command (from the repo root) | expected output | tier |
|---|---|---|---|---|
HD
  local id cls payload asrt note names cmd exp tier
  while IFS='|' read -r id cls payload asrt note; do
    [ -n "${id:-}" ] || continue
    selected "$id" || continue
    tier="$(tier_of "$cls" "$payload")"
    case "$cls" in
      gate)
        names="$(printf '%s' "$payload" | sed 's/\*[0-9]*//g')"
        if [ "$names" = midcval-sweep ]; then
          cmd="tests/elm-fixtures/run-elm-gate.sh --only '<the spine's rows; any selection that emits artifacts>'"
          exp="\`PASS midcval-sweep N artifacts … 0 FAIL\` — PHASE 2.9 of a gate run, over every artifact the run emits"
        else
          cmd="tests/elm-fixtures/run-elm-gate.sh --only '^($(printf '%s' "$names" | tr ' ' '|'))\$'"
          exp="PASS $(join_bt "$names")${asrt:+ — and one of its PASS lines matches \`/$asrt/\`}"
        fi ;;
      lean)
        cmd="rg -n '^\\s*(theorem|lemma) ($(printf '%s' "$payload" | tr ' ' '|'))\\b' lean/*.lean"
        exp="one declaration line per theorem: $(join_bt "$payload") (after \`cd lean && lake build\`)" ;;
      script|doc)
        cmd="$payload"
        if [ -z "$asrt" ]; then exp="exit 0, no output"; else exp="output matches \`/$asrt/\`"; fi ;;
      count)
        cmd="$(count_command "${payload%%[<>=]*}")"
        exp="\`$(printf '%s' "$payload" | sed -E 's/^[^<>=]*//')\` (measured value printed beside the verdict)" ;;
      skip)
        cmd="${payload:-—}"
        exp="**SKIP** — ${asrt}" ;;
      stale)
        cmd="— (no command: the claim's evidence is superseded)"
        exp="**STALE** — ${asrt}" ;;
      *)
        cmd="?"; exp="?" ;;
    esac
    printf '| `%s` | %s | `%s` | %s | %s |\n' "$id" "$note" "${cmd//|/\\|}" "${exp//|/\\|}" "$tier"
  done <<< "$CLAIMS"
}

count_command() {
  case "$1" in
    theorems)  echo "rg -c '^\\s*theorem\\b' lean/*.lean" ;;
    axioms)    echo "rg -n '^\\s*axiom\\s+[A-Za-z_]' lean/*.lean | wc -l" ;;
    sorry)     echo "rg -n '^\\s*(sorry|admit)\\b' lean/*.lean | wc -l" ;;
    gate-rows) echo "ELM_GATE_MATRIX=1 tests/elm-fixtures/run-elm-gate.sh | wc -l" ;;
    *)         echo "?" ;;
  esac
}

if [ "$MODE" = list ]; then list_markdown; exit 0; fi
if [ "$MODE" = checklist ]; then
  if ! diff -u "$LIST_FILE" <(list_markdown) > /tmp/artifact-check-list.diff 2>&1; then
    echo "artifact-check: $LIST_FILE is STALE (regenerate: tools/artifact-check.sh --list > $LIST_FILE)"
    sed -n '1,40p' /tmp/artifact-check-list.diff
    exit 1
  fi
  echo "artifact-check: $LIST_FILE is current"
  exit 0
fi

# ---------------------------------------------------------------------------
# PHASE 0 — prerequisites, and the builds a fresh checkout cannot have.
LOG="$(mktemp -d "${TMPDIR:-/tmp}/artifact-check.XXXXXX")" || exit 2
done_cleanup() { [ "$KEEP" = 1 ] || rm -rf "$LOG"; }
trap done_cleanup EXIT

PRE=0
need() {
  command -v "$1" >/dev/null 2>&1 && return 0
  printf 'FAIL prereq: %s is not on PATH — %s\n' "$1" "$2" >&2
  PRE=1
}
need node "node runs the compiler driver (run.js) and the suites."
need jq   "jq builds the fixture gate's manifests and the corpus plan."
need rg   "ripgrep counts the Lean theorems/axioms — without it those counts print 0."
need cc   "cc builds every native fixture and the vendored qbe."
need make "make builds vendor/qbe."
need python3 "python3 runs the runTask recount (--all)."
need sha256sum "sha256sum is the corpus oracle's hash."
ELM="${ELM_BIN:-$(command -v elm 2>/dev/null || true)}"
[ -n "$ELM" ] && [ -x "$ELM" ] || { echo "FAIL prereq: elm 0.19.2 not found — set ELM_BIN" >&2; PRE=1; }
LAKE="${LAKE:-$(command -v lake 2>/dev/null || true)}"
if [ -z "$LAKE" ]; then
  for l in "${ELAN_HOME:-/agent-home/.elan}/bin/lake"; do
    [ -x "$l" ] && LAKE="$l"
  done
fi
[ -n "$LAKE" ] || { echo "FAIL prereq: lake not found — set ELAN_HOME (the Lean toolchain home)" >&2; PRE=1; }
[ "$PRE" = 0 ] || { echo "artifact-check: environment incomplete (exit 2)"; exit 2; }

# Export the seam the tools themselves read: ELM_BIN (elm 0.19.2 — not on PATH
# on the paper's build host) and ELAN_HOME/PATH (the Lean toolchain).  A claim's
# command is then the paper's command, not a wrapper.
export ELM_BIN="$ELM"
export ELAN_HOME="${ELAN_HOME:-/agent-home/.elan}"
case ":$PATH:" in *":$ELAN_HOME/bin:"*) ;; *) export PATH="$PATH:$ELAN_HOME/bin" ;; esac
# The tools' own parallelism knobs: the corpus emit is one node process per
# group and defaults to 8 (~0.4-0.9 s each on an idle host, so 8 is the wall).
export OSIER_CORPUS_J="${OSIER_CORPUS_J:-$JOBS}"
export G13_J="${G13_J:-$JOBS}"

START=$(date +%s)
echo "artifact-check @ $(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo 'no-git')  tier=$TIER  jobs=$JOBS"
echo "logs       : $LOG"

build() { # $1 = label, $2 = the command, $3 = a file that must exist afterwards
  local label="$1" cmd="$2" want="$3"
  if [ -e "$want" ]; then printf 'build %-12s present\n' "$label"; return 0; fi
  local t0 t1 rc
  t0=$(date +%s)
  if eval "$cmd" > "$LOG/build-$label.log" 2>&1; then rc=0; else rc=$?; fi
  t1=$(date +%s)
  if [ "$rc" = 0 ] && [ -e "$want" ]; then
    printf 'build %-12s built (%ss)\n' "$label" "$((t1 - t0))"
    return 0
  fi
  printf 'FAIL build %s (rc=%s) — see %s\n' "$label" "$rc" "$LOG/build-$label.log"
  TAIL="$(tail -n 20 "$LOG/build-$label.log")"
  printf '%s\n' "$TAIL" | sed 's/^/    /'
  exit 2
}

build compiler    "tools/elm-make-expanded.sh make osier-compiler src/Main.elm compiler.js"            osier-compiler/compiler.js
build qbe         "make -C vendor/qbe -j$JOBS"                                                        vendor/qbe/qbe
if [ "$TIER" = all ]; then
  build unittest  "tools/elm-make-expanded.sh make osier-compiler src/TestMain.elm test-compiler.js"  osier-compiler/test-compiler.js
fi
# The validator's binary: the gate's own PHASE 2.9 caches it; build it here so
# M1's sweep does not pay for it inside the gate's transcript.
build midcval     "cd lean && ELAN_HOME=\"${ELAN_HOME:-/agent-home/.elan}\" PATH=\"\$PATH:/agent-home/.elan/bin\" $LAKE build midcval" lean/.lake/build/bin/midcval

# ---------------------------------------------------------------------------
# Collect the gate rows every selected gate claim needs — ONE --only regex.
GATE_NAMES="$(while IFS='|' read -r id cls payload asrt note; do
  [ -n "${id:-}" ] || continue
  selected "$id" || continue
  tier_wanted "$(tier_of "$cls" "$payload")" || continue
  [ "$cls" = gate ] && printf '%s\n' "$payload"
done <<< "$CLAIMS" | tr ' ' '\n' | sed 's/\*[0-9]*$//' | grep -v '^$' | awk '!seen[$0]++' | tr '\n' '|')"
GATE_NAMES="${GATE_NAMES%|}"

# ---------------------------------------------------------------------------
# PHASE 1 — the Lean build (S1–S5, S15, the C-row lemmas, C27).
LEAN_RC=0; LEAN_T0=$(date +%s)
( cd lean && ELAN_HOME="${ELAN_HOME:-/agent-home/.elan}" PATH="$PATH:/agent-home/.elan/bin" "$LAKE" build ) \
  > "$LOG/lean-build.log" 2>&1 || LEAN_RC=$?
LEAN_T1=$(date +%s)
printf 'lean     : lake build exit %s (%ss)%s\n' "$LEAN_RC" "$((LEAN_T1 - LEAN_T0))" \
  "$([ "$LEAN_RC" = 0 ] && echo '' || echo " — $LOG/lean-build.log")"

# ---------------------------------------------------------------------------
# PHASE 2 — the fixture gate, ONE --only invocation over the spine's own rows.
GATE_RC=0; GATE_T0=$(date +%s)
if [ -n "$GATE_NAMES" ]; then
  ulimit -n 16384 2>/dev/null || true
  # --jobs is passed THROUGH only when the caller asked for it: the gate's own
  # default (nproc/4) is the width its 120 s per-compile budget was measured at,
  # and an over-wide run is what loses a compile-only row to the timeout under
  # a loaded host (see the README's §6).
  GATE_JOBS=(); [ "$JOBS_GIVEN" = 1 ] && GATE_JOBS=(--jobs "$JOBS")
  tests/elm-fixtures/run-elm-gate.sh "${GATE_JOBS[@]}" --only "^($GATE_NAMES)$" > "$LOG/gate.log" 2>&1 || GATE_RC=$?
  GATE_T1=$(date +%s)
  printf 'gate     : --only over %s of the spine rows, exit %s (%ss) — %s\n' \
    "$(printf '%s' "$GATE_NAMES" | tr '|' '\n' | wc -l)" "$GATE_RC" "$((GATE_T1 - GATE_T0))" "$LOG/gate.log"
  grep -E '^(PASS=|FILTERED)' "$LOG/gate.log" | sed 's/^/          /'
else
  printf 'gate     : no gate claim selected\n'
fi
GATE_ROWS_MEASURED="$(sed -nE 's/.* selected [0-9]+ of ([0-9]+) declared rows.*/\1/p' "$LOG/gate.log" 2>/dev/null | head -1)"
: "${GATE_ROWS_MEASURED:=0}"

# ---------------------------------------------------------------------------
# PHASE 3 — the script claims, each command run ONCE however many claims cite it.
declare -A CMD_KEY
run_once() { # $1 = the command -> sets CMD_KEY[<cmd>] = log path; rc in <log>.rc
  local cmd="$1" key log
  key="$(printf '%s' "$cmd" | sha1sum | cut -d' ' -f1)"
  log="$LOG/cmd-$key.log"
  if [ -z "${CMD_KEY[$cmd]:-}" ]; then
    CMD_KEY["$cmd"]="$log"
    local t0 t1 rc
    t0=$(date +%s)
    if eval "$cmd" > "$log" 2>&1; then rc=0; else rc=$?; fi
    printf '%s\n' "$rc" > "$log.rc"
    t1=$(date +%s)
    printf 'script   : %s — exit %s (%ss)\n' "$cmd" "$rc" "$((t1 - t0))"
  fi
}

mapfile -t SCRIPT_CMDS < <(while IFS='|' read -r id cls payload asrt note; do
  [ -n "${id:-}" ] || continue
  selected "$id" || continue
  tier_wanted "$(tier_of "$cls" "$payload")" || continue
  { [ "$cls" = script ] || [ "$cls" = doc ]; } && [ -n "$payload" ] && printf '%s\n' "$payload"
done <<< "$CLAIMS" | awk '!seen[$0]++')
for c in "${SCRIPT_CMDS[@]:-}"; do [ -n "$c" ] && run_once "$c"; done

# ---------------------------------------------------------------------------
# PHASE 4 — evaluate every check and print one line per CLAIM.
declare -A CLAIM_STATE CLAIM_DETAIL
verdict() { # $1 = id, $2 = the state this CHECK reached (PASS|FAIL|STALE|SKIP), $3 = detail
  local id="$1" st="$2" d="$3"
  local cur="${CLAIM_STATE[$id]:-}"
  # FAIL outranks everything; a claim PASSES only when all its checks passed; a
  # SKIP/STALE half of an otherwise-PASSed claim stays VISIBLE on the line.
  case "$st" in
    FAIL) CLAIM_STATE[$id]=FAIL; CLAIM_DETAIL[$id]="$d" ;;
    PASS)
      case "$cur" in
        FAIL) ;;
        "") CLAIM_STATE[$id]=PASS; CLAIM_DETAIL[$id]="$d" ;;
        PASS) CLAIM_DETAIL[$id]="${CLAIM_DETAIL[$id]} | $d" ;;
      esac ;;
    STALE|SKIP)
      case "$cur" in
        FAIL) ;;
        "") CLAIM_STATE[$id]="$st"; CLAIM_DETAIL[$id]="$d" ;;
        PASS) CLAIM_DETAIL[$id]="${CLAIM_DETAIL[$id]} | NOT DECIDED: $d" ;;
      esac ;;
  esac
}

while IFS='|' read -r id cls payload asrt note; do
  [ -n "${id:-}" ] || continue
  selected "$id" || continue
  tr="$(tier_of "$cls" "$payload")"
  case "$cls" in
    skip)  verdict "$id" SKIP "${asrt:-not run}${payload:+  command: $payload}" ; continue ;;
    stale) verdict "$id" STALE "$asrt" ; continue ;;
  esac
  if ! tier_wanted "$tr"; then
    verdict "$id" SKIP "not in tier '$TIER' — run --all to include it${payload:+  command: $payload}"
    continue
  fi
  case "$cls" in
    gate)
      bad=0; det=""
      for w in $payload; do
        name="${w%%\**}"; n=1
        case "$w" in *\**) n="${w##*\*}" ;; esac
        c="$(grep -cE "^PASS ${name}([:( ]|$)" "$LOG/gate.log" 2>/dev/null || true)"
        f="$(grep -cE "^FAIL ${name}([:( ]|$)" "$LOG/gate.log" 2>/dev/null || true)"
        : "${c:=0}"; : "${f:=0}"
        det="$det ${name}=$c"
        if [ "$f" != 0 ] || [ "$c" -lt "$n" ]; then
          bad=1
          msg="$(grep -m1 -E "^FAIL ${name}([:( ]|$)" "$LOG/gate.log" 2>/dev/null | cut -c1-150)"
          det="$det${msg:+ [${msg}]}"
          case "$msg" in
            *"got []"*) LOAD_LOST=1 ;;
          esac
        fi
        if [ -n "$asrt" ]; then
          grep -E "^PASS ${name}([:( ]|$)" "$LOG/gate.log" 2>/dev/null | grep -qE "$asrt" || bad=1
        fi
      done
      if [ "$name" = midcval-sweep ] || printf '%s' "$payload" | grep -q 'midcval-sweep'; then
        if grep -q '^SKIP midcval-sweep' "$LOG/gate.log" 2>/dev/null; then
          verdict "$id" SKIP "the gate skipped its sweep phase: $(grep '^SKIP midcval-sweep' "$LOG/gate.log" | head -1)"
          continue
        fi
      fi
      if [ "$bad" = 0 ]; then verdict "$id" PASS "PASS lines:${det}${asrt:+ (matched /$asrt/)}"
      else
        hint=""
        [ "${LOAD_LOST:-0}" = 1 ] && hint=" — a \`got []\` row LOST ITS COMPILE (the gate's own 120 s budget under load, or a batch shard): re-run with a smaller --jobs"
        verdict "$id" FAIL "missing or failing row(s):${det}${asrt:+ (assert /$asrt/)}${hint} — $LOG/gate.log"
      fi ;;
    lean)
      bad=0; det=""
      if [ "$LEAN_RC" != 0 ]; then verdict "$id" FAIL "the Lean build failed (exit $LEAN_RC) — $LOG/lean-build.log"; continue; fi
      for t in $payload; do
        if rg -q "^\s*(theorem|lemma) ${t}\b" lean/*.lean 2>/dev/null; then det="$det $t"; else det="$det MISSING:$t"; bad=1; fi
      done
      if [ "$bad" = 0 ]; then verdict "$id" PASS "declared:${det}"; else verdict "$id" FAIL "not declared:${det}"; fi ;;
    script|doc)
      log="${CMD_KEY[${payload:-}]:-}"
      if [ -z "$log" ] || [ ! -f "$log" ]; then verdict "$id" FAIL "command did not run: $payload"; continue; fi
      rc="$(cat "$log.rc" 2>/dev/null || echo '?')"
      if [ "$rc" != 0 ]; then verdict "$id" FAIL "exit $rc from '$payload' — $log"; continue; fi
      if [ -z "$asrt" ]; then
        verdict "$id" PASS "exit 0 from '$payload'"
      elif grep -qE "$asrt" "$log"; then
        verdict "$id" PASS "$(grep -m1 -E "$asrt" "$log" | cut -c1-140)"
      else
        verdict "$id" FAIL "output does not match /$asrt/ — $log"
      fi ;;
    count)
      what="${payload%%[<>=]*}"; op="$(printf '%s' "$payload" | sed -E 's/^[^<>=]*//; s/[0-9]+$//')"
      want="$(printf '%s' "$payload" | grep -oE '[0-9]+$')"
      case "$what" in
        theorems) got="$(rg -c --no-filename '^\s*theorem\b' lean/*.lean 2>/dev/null | awk '{s+=$1} END {print s+0}')" ;;
        axioms)   got="$(rg -n '^\s*axiom\s+[A-Za-z_]' lean/*.lean 2>/dev/null | wc -l)" ;;
        sorry)    got="$(rg -n '^\s*(sorry|admit)\b' lean/*.lean 2>/dev/null | wc -l)" ;;
        gate-rows) got="$(ELM_GATE_MATRIX=1 tests/elm-fixtures/run-elm-gate.sh 2>/dev/null | wc -l | awk '{print $1 - 1}')" ;;
        *)        got=0 ;;
      esac
      ok=0
      case "$op" in
        '>=') [ "$got" -ge "$want" ] && ok=1 ;;
        '=')  [ "$got" -eq "$want" ] && ok=1 ;;
      esac
      if [ "$ok" = 1 ]; then verdict "$id" PASS "$what = $got (asserted $op $want)"
      else verdict "$id" FAIL "$what = $got, asserted $op $want"; fi ;;
    skip)
      verdict "$id" SKIP "${asrt:-not run}${payload:+  command: $payload}" ;;
    stale)
      verdict "$id" STALE "$asrt" ;;
  esac
done <<< "$CLAIMS"

# The claims in table order, each printed once.
ORDER="$(while IFS='|' read -r id rest; do [ -n "${id:-}" ] && echo "$id"; done <<< "$CLAIMS" | awk '!seen[$0]++')"
P=0; F=0; S=0; K=0
for id in $ORDER; do
  selected "$id" || continue
  st="${CLAIM_STATE[$id]:-SKIP}"; det="${CLAIM_DETAIL[$id]:-not selected}"
  case "$st" in PASS) P=$((P+1)) ;; FAIL) F=$((F+1)) ;; STALE) S=$((S+1)) ;; *) K=$((K+1)) ;; esac
  printf '%-5s %-4s %s\n' "$st" "$id" "$det"
done

END=$(date +%s)
echo
printf 'artifact-check: PASS %s  FAIL %s  STALE %s  SKIP %s  (%ss)  tier=%s\n' \
  "$P" "$F" "$S" "$K" "$((END - START))" "$TIER"
if [ "$F" != 0 ]; then echo "artifact-check: RED — $F claim(s) failed; logs in $LOG"; exit 1; fi
if [ "$K" != 0 ] || [ "$S" != 0 ]; then
  echo "artifact-check: every selected claim PASSED, but $K skipped and $S stale — read their lines above"
fi
exit 0
