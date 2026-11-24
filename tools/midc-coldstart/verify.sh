#!/usr/bin/env bash
# verify.sh — compile ONE user .mid module (or a small group) with a tiny Osier
# driver, and answer PASS/FAIL.
#
#   tools/midc-coldstart/verify.sh <tree> <module> <entry> <args> <artifact.mid> [more.mid ...]
#
#     <tree>       the arm's repo root — the directory that holds osier-compiler/
#                  (its compiler.js must already be built; see README)
#     <module>     the module name the artifact must declare (`module X`)
#     <entry>      the exported defun to call, without the module prefix
#     <args>       Osier argument expressions, space separated (may be "")
#     artifacts    one or more .mid files, compiled together
#
# What it does: writes `<Module>.<entry> <args>` as a tiny Osier driver, passes
# the driver AND the .mid files to the compiler's own driver
# (`osier-compiler/run.js`, the single-fixture CLI), and reads the emitted .ssa.
# The compiler's contract is the one every gate reads: an .ssa whose first four
# bytes are `err ` is a REFUSAL and its payload is the message.
#
# The driver carries NO `import` line on purpose: a .mid passed as an explicit
# source is globally visible to the Osier front end (MEASURED — that is how
# tools/qbe/fixtures/user-mid.elm reaches UserMid.answer with no import), so the
# artifact's FILE NAME is free and the module header is the only name that
# matters. A header that disagrees with <module> is reported as such, because
# the alternative is an "unknown name" that blames the wrong thing.
#
# Scratch (the generated driver, the .ssa, run.js's stderr) goes in `.verify/`
# next to the artifact — that is where a FAIL is debugged from, and it is safe to
# delete. Exit: 0 PASS, 1 FAIL, 2 usage/precondition. Prints one line either way.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"

if [ "$#" -lt 5 ]; then
  echo "usage: verify.sh <tree> <module> <entry> <args> <artifact.mid> [more.mid ...]" >&2
  exit 2
fi

TREE="$1"; MODULE="$2"; ENTRY="$3"; ARGS="$4"; shift 4
# run.js is invoked with cwd=<tree>/osier-compiler, so every path it is given
# must be absolute (a relative artifact would resolve against the compiler's
# own directory and the compile would fail on a file that is right there).
ARTIFACTS=()
for a in "$@"; do
  case "$a" in
    /*) ARTIFACTS+=("$a") ;;
    *)  ARTIFACTS+=("$PWD/$a") ;;
  esac
done
[ "${#ARTIFACTS[@]}" -gt 0 ] || { echo "usage: verify.sh <tree> <module> <entry> <args> <artifact.mid> [more.mid ...]" >&2; exit 2; }

[ -f "$TREE/osier-compiler/run.js" ] || {
  echo "FAIL $MODULE: no osier-compiler/run.js under $TREE" >&2
  exit 2
}
[ -f "$TREE/osier-compiler/compiler.js" ] || {
  echo "FAIL $MODULE: $TREE/osier-compiler/compiler.js is missing — build the bundle first (README: 'the tree must be built')" >&2
  exit 2
}
for a in "${ARTIFACTS[@]}"; do
  [ -f "$a" ] || { echo "FAIL $MODULE: no artifact at $a"; exit 1; }
done

# The artifact must declare the module the caller is going to name. Read the
# first `module X` line, skipping blank and `//` lines (the same reader rule the
# compiler's own header parser uses).
FIRST="${ARTIFACTS[0]}"
DECLARED="$(sed -n 's/^[[:space:]]*module[[:space:]][[:space:]]*\([A-Za-z_][A-Za-z0-9_]*\).*/\1/p' "$FIRST" | head -1)"
if [ "$DECLARED" != "$MODULE" ]; then
  echo "FAIL $MODULE: $(basename "$FIRST") declares module '${DECLARED:-<none>}', expected '$MODULE'"
  exit 1
fi

OUTDIR="$(cd "$(dirname "$FIRST")" && pwd)/.verify"
mkdir -p "$OUTDIR"
DRIVER="$OUTDIR/Cold$MODULE.elm"
SSA="$OUTDIR/$MODULE.ssa"
{
  printf 'module Cold%s exposing (main)\n\n' "$MODULE"
  printf 'main =\n    %s.%s' "$MODULE" "$ENTRY"
  if [ -n "$ARGS" ]; then printf ' %s' $ARGS; fi
  printf '\n'
} > "$DRIVER"

rm -f "$SSA"
LOG="$OUTDIR/$MODULE.stderr"
( cd "$TREE/osier-compiler" &&
  RUN_STACK_KB="${RUN_STACK_KB:-131072}" QBE=1 QBE_ENTRY="Cold$MODULE.main" \
    timeout "${VERIFY_TIMEOUT:-600}" node run.js "$DRIVER" "${ARTIFACTS[@]}" "$SSA"
) > "$LOG" 2>&1
RC=$?

if [ "$RC" -ne 0 ]; then
  echo "FAIL $MODULE: run.js exited $RC ($(tail -1 "$LOG" | cut -c1-160))"
  exit 1
fi
if [ ! -s "$SSA" ]; then
  echo "FAIL $MODULE: run.js wrote no .ssa"
  exit 1
fi
HEAD4="$(head -c 4 "$SSA")"
if [ "$HEAD4" = "err " ]; then
  # The .ssa refusal is `err -- TITLE ---- file` / blank / rule / blank / hint /
  # `-- TAG`. Report the rule (the first non-blank line after the banner) and
  # the tag, on one line, so results.tsv stays one row per task.
  RULE="$(sed -n '2,$p' "$SSA" | sed '/^[[:space:]]*$/d' | head -1 | cut -c1-200)"
  TAG="$(sed -n 's/^-- \(.*\)$/[\1]/p' "$SSA" | head -1)"
  echo "FAIL $MODULE: ${RULE} ${TAG}"
  exit 1
fi
echo "PASS $MODULE: $(wc -l < "$SSA") lines of .ssa"
exit 0
