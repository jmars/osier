#!/usr/bin/env bash
# run.sh — the cold-start instrument: one real-model session per task, then an
# INDEPENDENT re-verification of the artifact.
#
#   tools/midc-coldstart/run.sh <tree> <outdir> [task ...]
#
#     <tree>    the ARM: a checkout whose osier-compiler/compiler.js is built.
#               Its grammar is the arm's grammar — the BEFORE arm is a tree
#               without the bare-call/cast/unary-minus spellings, the AFTER arm
#               is one with them. The runner never inspects the grammar.
#     <outdir>  where the artifacts, logs and results.tsv go (made if absent)
#     [task]    task numbers, default 1 2 3 4 5 6
#
# Per task:
#   1. read the task's prose and its `<!-- harness: ... -->` line (module,
#      entry, args, extra modules);
#   2. build the prompt = task text + example.mid + how to verify + the
#      ATTEMPTS= protocol, and run ONE model session with cwd=<tree>;
#   3. RE-RUN verify.sh on the artifact itself. The model's own claim that it
#      compiled is never trusted — that independence is the instrument's whole
#      validity (a self-reporting harness cannot tell "compiles" from "says it
#      compiles");
#   4. append one row to <outdir>/results.tsv.
#
# Environment:
#   COLDSTART_HAX=<cmd>       the model CLI (default: hax)
#   COLDSTART_HAX_FLAGS=...   extra flags for it (word-split on purpose)
#   COLDSTART_HAX_TIMEOUT=n   wall cap per task in seconds (default 900)
#   COLDSTART_SKIP_MODEL=1    skip the model, verify whatever artifacts exist
#                             (this is how the harness itself is smoked)
#   COLDSTART_DOC=1           prepend docs/mid-c.md to the prompt. OFF by
#                             default: the measured population is a COLD model
#                             given a prose spec and one example, and the doc is
#                             the thing this package is trying to make
#                             unnecessary. Turn it on for a third arm.
#   COLDSTART_KEEP_LOGS=0     discard each session's transcript
#
# Exit: 0 if every task verified, 1 otherwise. Never aborts a task on a model
# failure — a failed session is a row, not an error.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"

[ "$#" -ge 2 ] || { echo "usage: run.sh <tree> <outdir> [task ...]" >&2; exit 2; }
TREE="$(cd "$1" && pwd)"
OUTDIR="$2"
case "$OUTDIR" in /*) ;; *) OUTDIR="$PWD/$OUTDIR" ;; esac
shift 2
TASKS=("$@")
[ "${#TASKS[@]}" -gt 0 ] || TASKS=(1 2 3 4 5 6)

HAX_CMD="${COLDSTART_HAX:-hax}"
HAX_FLAGS="${COLDSTART_HAX_FLAGS:-}"
HAX_TIMEOUT="${COLDSTART_HAX_TIMEOUT:-900}"
SKIP_MODEL="${COLDSTART_SKIP_MODEL:-0}"

mkdir -p "$OUTDIR/logs" "$OUTDIR/.verify"
RESULTS="$OUTDIR/results.tsv"
if [ ! -f "$RESULTS" ]; then
  printf 'task\tmodule\tattempts\tverify\ttimed_out\twall_s\tnote\n' > "$RESULTS"
fi

[ -f "$TREE/osier-compiler/compiler.js" ] || {
  echo "run.sh: $TREE/osier-compiler/compiler.js is missing — the arm must be BUILT" >&2
  echo "        (cd $TREE/osier-compiler && ELM_HOME=\$PWD/.elm-cache elm make src/Main.elm --output=compiler.js)" >&2
  exit 2
}

EXAMPLE="$HERE/example.mid"
# The doc is the ARM's, never the harness's: with COLDSTART_DOC=1 a BEFORE arm
# must prepend the BEFORE doc (the one that does NOT document the new
# spellings), so it is read out of $TREE and an explicit $DOC still wins.
DOC="${DOC:-$TREE/docs/mid-c.md}"

# The model CLI, checked once. A missing CLI is a hard stop with the honest
# answer the plan already names: the harness lands, the arm does not run.
if [ "$SKIP_MODEL" != 1 ]; then
  HAX_BIN="${HAX_CMD%% *}"
  command -v "$HAX_BIN" >/dev/null 2>&1 || {
    echo "run.sh: '$HAX_BIN' is not on PATH — the harness is built, the arm is NOT runnable here" >&2
    exit 2
  }
fi

# harness_field <file> <name> — one field out of the task's harness line. A
# quoted value (`args="1 2"`) may contain spaces; an unquoted one may not.
harness_field() {
  local v
  v="$(sed -n 's/.*[[:space:]]'"$2"'="\([^"]*\)".*/\1/p' "$1" | head -1)"
  if [ -z "$v" ]; then
    v="$(sed -n 's/.*[[:space:]]'"$2"'=\([^"[:space:]]*\).*/\1/p' "$1" | head -1)"
  fi
  printf '%s' "$v"
}

FAILED=0
for n in "${TASKS[@]}"; do
  TASKFILE="$HERE/tasks/task$n.md"
  [ -f "$TASKFILE" ] || { echo "run.sh: no $TASKFILE" >&2; FAILED=1; continue; }
  MODULE="$(harness_field "$TASKFILE" module)"
  ENTRY="$(harness_field "$TASKFILE" entry)"
  ARGS="$(harness_field "$TASKFILE" args)"
  EXTRA="$(harness_field "$TASKFILE" extra)"
  [ -n "$MODULE" ] && [ -n "$ENTRY" ] || {
    echo "run.sh: task$n.md has no module=/entry= harness line" >&2; FAILED=1; continue
  }

  ARTIFACTS=("$OUTDIR/task$n.mid")
  if [ -n "$EXTRA" ]; then
    IFS=',' read -r -a EXTRAS <<< "$EXTRA"
    for e in "${EXTRAS[@]}"; do ARTIFACTS+=("$OUTDIR/$e.mid"); done
  fi
  VERIFY=("$HERE/verify.sh" "$TREE" "$MODULE" "$ENTRY" "$ARGS" "${ARTIFACTS[@]}")

  echo "== task$n ($MODULE.$ENTRY) ==" >&2

  ATTEMPTS="-"
  TIMED_OUT="no"
  NOTE=""
  START=$SECONDS
  if [ "$SKIP_MODEL" = 1 ]; then
    NOTE="model skipped (COLDSTART_SKIP_MODEL=1)"
  else
    PROMPT="$(cat "$TASKFILE")"
    # The task prose writes `<outdir>/taskN.mid`; the placeholder is the
    # runner's to fill in, so the model is told a real path.
    PROMPT="${PROMPT//<outdir>/$OUTDIR}"
    PROMPT+=$'\n\n## The one example (the current canonical spelling — this is the reference for the syntax)\n\n```c\n'
    PROMPT+="$(cat "$EXAMPLE")"
    PROMPT+=$'\n```\n'
    if [ "${COLDSTART_DOC:-0}" = 1 ] && [ -f "$DOC" ]; then
      PROMPT+=$'\n## Reference document\n\n'
      PROMPT+="$(cat "$DOC")"
      PROMPT+=$'\n'
    fi
    PROMPT+=$'\n## How to verify\n\nWrite the module to `'"$OUTDIR"'/task$n.mid`, then run:\n\n'
    PROMPT+="    ${VERIFY[*]}"$'\n\n'
    PROMPT+="Iterate until it passes. Use at most 6 attempts. When you stop, end your final message with a line of exactly the form ATTEMPTS=<n>, where <n> is how many attempts you made.\n"

    LOG="$OUTDIR/logs/task$n.log"
    # shellcheck disable=SC2086  # HAX_FLAGS is a flag string on purpose
    ( cd "$TREE" && timeout "$HAX_TIMEOUT" $HAX_CMD $HAX_FLAGS -p "$PROMPT" ) > "$LOG" 2>&1
    RC=$?
    case "$RC" in
      0) ;;
      124) TIMED_OUT="yes"; NOTE="wall cap ${HAX_TIMEOUT}s" ;;
      *)   NOTE="model exited $RC" ;;
    esac
    # The self-report is recorded, and recorded AS a self-report: it is the
    # model's claim, and the verify column is the measurement.
    REPORTED="$(sed -n 's/.*ATTEMPTS=\([0-9][0-9]*\).*/\1/p' "$LOG" | tail -1)"
    [ -n "$REPORTED" ] && ATTEMPTS="$REPORTED"
    [ "${COLDSTART_KEEP_LOGS:-1}" = 0 ] && rm -f "$LOG"
  fi
  WALL=$((SECONDS - START))

  VERIFY_OUT="$("${VERIFY[@]}" 2>&1)"
  VRC=$?
  if [ "$VRC" -eq 0 ]; then
    VCOL="PASS"
    echo "   $VERIFY_OUT" >&2
  else
    VCOL="FAIL"
    FAILED=1
    [ -n "$NOTE" ] && NOTE="$NOTE; "
    NOTE+="$(printf '%s' "$VERIFY_OUT" | head -1 | tr -d '\t' | cut -c1-240)"
    echo "   $VERIFY_OUT" >&2
  fi

  printf 'task%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
    "$n" "$MODULE" "$ATTEMPTS" "$VCOL" "$TIMED_OUT" "$WALL" "$NOTE" >> "$RESULTS"
done

echo "run.sh: results -> $RESULTS" >&2
exit "$FAILED"
