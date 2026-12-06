#!/usr/bin/env bash
# g13-battery.sh — G13: a FRESH adversarial battery against the DOMAIN-BASED
# escape/refinement rule (TODOS N3 / paper-plan.md G13).
#
# THE TARGET is the escape rule as it stands after the A7/A4 arcs — three
# seats, not one:
#   * dropIntroduced / tailReachesHead / resultIsTail  (Type/Infer.elm:4200-4249,
#     called from unifyResultM :3794 and unifyClauseResultM :4095),
#   * rebuildMatches + its FROZEN equation body       (Type/Infer.elm:4258-4295),
#   * the typed quote's AMBIENT-STORE tier gate       (inferQuoteBody, :2021-2042).
#
# THE PROBES are small programs that try to smuggle a branch-refined fact out of
# its branch: the classic shapes (two-step tail-to-head chains through a
# different binder, zonk-order/let laundering, a refined field reaching the
# result through a lambda inside a typed quote, the rebuild arm's frozen-body
# bypass, label terms carrying refined witnesses, typed quotes under nested GADT
# branches) plus the NEGATIVE-COMPLEMENT positives (the rebuild, the ambient
# quote, the binder, the discharge) that pin the rule's acceptance direction so
# an over-freeze is caught.
#
# Each probe is classified by what the TYPES claim:
#   refuse <substring>  the program must be refused, and the refusal must NAME
#                       the seat (the substring appears in the error);
#   run <value>         the program must be ACCEPTED and, BUILT AND RUN, print
#                       <value> — the value the types claim (a sound accept);
#   hole <value>        the program is ACCEPTED and RUNS but prints a value that
#                       CONTRADICTS its types: an UNSOUND ACCEPT. <value> is the
#                       value the types claim, so the battery notices when a fix
#                       lands (observed == claimed => the hole is gone);
#   clean               the program must be ACCEPTED (compile only; a positive
#                       whose runnable form a concrete label-variable row cannot
#                       spell — see the probe's own comment).
#
# Verdict: the battery is GREEN (exit 0) when every probe reproduces its recorded
# behaviour — refusals still refuse by name, sound accepts still run to the
# claimed value, and every recorded HOLE is still a hole (printing the value it
# prints). A probe that diverges from the record is RED (exit 1) and named: a
# divergence is either a regression or a fixed hole, and both need the record
# updated. Setup problems (no compiler.js, no vendored qbe, a node/cc failure)
# exit 2.
#
# Standalone by design: it does NOT register anything in tests/elm-fixtures/
# run-elm-gate.sh and does not read or write the fixture gate's state. Its
# probes live in tests/g13-battery/ (one module each).
#
#   usage: tools/g13-battery.sh [--keep] [--only REGEX]
#     --keep        keep the scratch dir (it prints the path either way)
#     --only REGEX  run only probes whose name matches
#
# Run from anywhere; it resolves the repo root from its own path.

set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIR="$ROOT/tests/g13-battery"
COMPILER="$ROOT/osier-compiler"
QBE="$ROOT/vendor/qbe/qbe"
STAGING="core-libs/Staging.elm"

KEEP=0
ONLY=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --keep) KEEP=1 ;;
    --only)
      shift
      [ "$#" -gt 0 ] || { echo "g13-battery: --only needs a regex" >&2; exit 2; }
      ONLY="$1" ;;
    -h|--help) sed -n '2,60p' "$0"; exit 0 ;;
    *) echo "g13-battery: unknown argument: $1" >&2; exit 2 ;;
  esac
  shift
done

OUT="${G13_OUT:-}"
if [ -z "$OUT" ]; then
  OUT="$(mktemp -d "${TMPDIR:-/tmp}/g13-battery.XXXXXX")" || exit 2
fi
mkdir -p "$OUT"

cleanup() {
  if [ "$KEEP" = 1 ]; then
    echo "g13-battery: scratch kept at $OUT"
  else
    rm -rf "$OUT"
  fi
}
trap cleanup EXIT

# ---- setup ---------------------------------------------------------------
[ -f "$COMPILER/compiler.js" ] || {
  echo "g13-battery: $COMPILER/compiler.js is missing — build it with: (cd osier-compiler && ./build.sh)" >&2
  exit 2
}
if [ ! -x "$QBE" ]; then
  echo "g13-battery: $QBE is missing — building the vendored qbe (make -C vendor/qbe)" >&2
  ( cd "$ROOT/vendor/qbe" && make -j"${G13_J:-8}" ) >"$OUT/qbe-build.log" 2>&1 || {
    echo "g13-battery: vendored qbe build failed; see $OUT/qbe-build.log" >&2
    exit 2
  }
fi
command -v node >/dev/null 2>&1 || { echo "g13-battery: node is not on PATH" >&2; exit 2; }
command -v cc >/dev/null 2>&1 || { echo "g13-battery: cc is not on PATH" >&2; exit 2; }

# (VAL-REMOVAL V1/U1c-2a D11) the same rule as tools/qbe/qbe-mk.sh: a
# QBE_WORDWIDTH=32 link is non-PIE so static data stays below 2^28.
PIE_FLAG=()
if [ "${QBE_WORDWIDTH:-64}" = "32" ]; then
  PIE_FLAG=(-no-pie)
fi

# ---- the manifest --------------------------------------------------------
# name|kind|argument
#   refuse <substring> | clean | run <text> | hole <text>
ROWS=$(cat <<'EOF'
g13_tail_direct|refuse|escaping row equation
g13_tail_let2|refuse|escaping row equation
g13_tail_annot|refuse|escaping row equation
g13_tail_tuple|refuse|escaping row equation
g13_tail_inner_nested|refuse|escaping row equation
g13_tail_localhelper|refuse|escaping row equation
g13_tail_two_pattern|refuse|escaping row equation
g13_tail_innercase|refuse|escaping row equation
g13_tail_lambda_destructure|refuse|escaping row equation
g13_rebuild_foreign|refuse|escaping row equation
g13_rebuild_field|refuse|cannot unify
g13_rebuild_labelvar|refuse|escaping row equation
g13_rebuild_nested|refuse|escaping row equation
g13_rebuild_dup_swap|refuse|cannot unify Int with String
g13_quote_refined|refuse|CodeResult tier_R
g13_quote_lambda|refuse|CodeResult tier_R
g13_discharge_wrong|refuse|escaping row equation
g13_discharge_occurs|refuse|is rigid
g13_discharge_tuple|refuse|is rigid
g13_existential|refuse|is rigid
g13_chain_two_case|refuse|escaping row equation
g13_chain_three_case|refuse|escaping row equation
g13_pos_rebuild|run|42
g13_pos_quote_ambient|run|"r.y + 1"
g13_pos_quote_nested|run|"r.x"
g13_pos_binder|run|"(\x -> x + 1)"
g13_pos_eval|run|42
g13_pos_lvar|run|"(1 + x)"
g13_pos_select|clean|
g13_pos_splice_labelvar|clean|
EOF
)

probe_module() {
  sed -n 's/^module \([A-Za-z0-9_]*\).*/\1/p' "$1" | head -1
}

# compile_one <name> -> prints the artifact path; the .ssa holds either the IL or
# the "err <message>" payload (the compiler's own protocol).
compile_one() {
  local name="$1" file="$DIR/$1.elm" mod extra=()
  mod="$(probe_module "$file")"
  if grep -qE '\.\[|import Staging' "$file"; then
    extra=("$STAGING")
  fi
  ( cd "$COMPILER" && QBE=1 QBE_ENTRY="$mod.main" node run.js "${extra[@]}" "$file" "$OUT/$name.ssa" ) \
    >"$OUT/$name.compile.log" 2>&1
  echo "$OUT/$name.ssa"
}

# build_one <name> -> prints the binary path (accepted probes only)
build_one() {
  local name="$1" file="$DIR/$1.elm" mod
  mod="$(probe_module "$file")"
  "$QBE" "$OUT/$name.ssa" >"$OUT/$name.s" 2>"$OUT/$name.qbe.log" || return 1
  cc "$OUT/$name.s" "${PIE_FLAG[@]}" -o "$OUT/$name.bin" -lc -lm 2>"$OUT/$name.cc.log" || return 1
  echo "$OUT/$name.bin"
}

# ---- run -----------------------------------------------------------------
TOTAL=0
REFUSED=0
ACCEPTED=0
SOUND=0
HOLES=0
DIVERGED=0
DIVERGED_NAMES=()

report() { # verdict name detail
  local verdict="$1" name="$2" detail="$3"
  printf '%-4s %-28s %s\n' "$verdict" "$name" "$detail"
  if [ "$verdict" = "FAIL" ]; then
    DIVERGED=$((DIVERGED + 1))
    DIVERGED_NAMES+=("$name")
  fi
}

echo "g13-battery: a fresh adversarial battery against the domain-based escape rule"
echo "  root      $ROOT"
echo "  scratch   $OUT"
echo "  compiler  $(md5sum "$COMPILER/compiler.js" | cut -d' ' -f1)  (osier-compiler/compiler.js)"
echo "  probes    $DIR"
echo

while IFS='|' read -r name kind arg; do
  [ -n "$name" ] || continue
  if [ -n "$ONLY" ] && ! printf '%s' "$name" | grep -qE "$ONLY"; then
    continue
  fi
  TOTAL=$((TOTAL + 1))
  file="$DIR/$name.elm"
  if [ ! -f "$file" ]; then
    report FAIL "$name" "probe file missing: $file"
    continue
  fi
  ssa="$(compile_one "$name")"
  first="$(head -c 4 "$ssa" 2>/dev/null)"
  if [ "$first" = "err " ]; then
    REFUSED=$((REFUSED + 1))
    msg="$(cat "$ssa")"
    case "$kind" in
      refuse)
        if printf '%s' "$msg" | grep -qF -- "$arg"; then
          SOUND=$((SOUND + 1))
          report PASS "$name" "refused by name: $(printf '%s' "$msg" | sed 's/^err type error at [0-9]*:[0-9]*: //')"
        else
          report FAIL "$name" "refused but NOT by the named seat (wanted '$arg'): $msg"
        fi ;;
      run|hole)
        report FAIL "$name" "REFUSED but the record accepts it and runs it: $msg" ;;
      clean)
        report FAIL "$name" "REFUSED but the record accepts it: $msg" ;;
      *)
        report FAIL "$name" "unknown expectation kind '$kind'" ;;
    esac
    continue
  fi
  # accepted
  ACCEPTED=$((ACCEPTED + 1))
  case "$kind" in
    refuse)
      report FAIL "$name" "ACCEPTED but the record refuses it (an over-accept: check the seat)" ;;
    clean)
      SOUND=$((SOUND + 1))
      report PASS "$name" "accepted (compile-clean positive)" ;;
    run|hole)
      bin="$(build_one "$name")" || {
        report FAIL "$name" "accepted but the native build failed (see $OUT/$name.qbe.log / .cc.log)"
        continue
      }
      mod="$(probe_module "$file")"
      got="$("$bin" "$mod.main" 2>"$OUT/$name.run.err")"
      rc=$?
      if [ "$rc" != 0 ]; then
        report FAIL "$name" "the built program exited $rc (types claim '$arg'); stderr: $(tail -1 "$OUT/$name.run.err")"
      elif [ "$got" = "$arg" ]; then
        if [ "$kind" = hole ]; then
          SOUND=$((SOUND + 1))
          report PASS "$name" "HOLE CLOSED (prints the claimed value '$got' — update the record)"
        else
          SOUND=$((SOUND + 1))
          report PASS "$name" "accepted, runs to the claimed value '$got'"
        fi
      else
        if [ "$kind" = hole ]; then
          HOLES=$((HOLES + 1))
          report PASS "$name" "UNSOUND ACCEPT: types claim '$arg', the program prints '$got'"
        else
          report FAIL "$name" "accepted but prints '$got' where the types claim '$arg'"
        fi
      fi ;;
    *)
      report FAIL "$name" "unknown expectation kind '$kind'" ;;
  esac
done <<< "$ROWS"

echo
echo "g13-battery: $TOTAL probes — $REFUSED refused, $ACCEPTED accepted ($SOUND sound, $HOLES unsound holes)"
if [ "$HOLES" -gt 0 ]; then
  echo "g13-battery: UNSOUND ACCEPTS FOUND — each is a named red-first row for its own FIX unit"
  echo "  (the diagnosis and the fix rows are in tests/g13-battery/RESULTS.md)"
fi
if [ "$DIVERGED" -gt 0 ]; then
  echo "g13-battery: RED — ${DIVERGED} probe(s) diverged from the record: ${DIVERGED_NAMES[*]}"
  exit 1
fi
echo "g13-battery: GREEN — every probe reproduces its recorded behaviour"
exit 0
