#!/usr/bin/env bash
# word-arm-diff.sh — THE WORD ARM'S PROGRAM-LEVEL BEHAVIOUR, PINNED (perf
# word-arm-area3rt; RE-GROUNDED by VAL-REMOVAL V3).
#
# WHAT IT USED TO BE.  Until V3 this was the differential between the two
# representations: every fixture was compiled TWICE (val and word), both
# binaries were run, and the row required identical exit codes and
# byte-identical stdout.  It was the only instrument in the tree that saw both
# arms at once, and the argument for it was that a .ssa comparison between the
# arms is meaningless (they are SUPPOSED to differ) while a program's OUTPUT is
# the shared observable.
#
# WHAT V3 LEFT.  The val arm is DELETED (`QBE_VALREP=val` is refused by name,
# exit 2, osier-compiler/run.js), so there is no second arm to compare against.
# The oracle is FROZEN instead: each fixture's exit code and stdout were
# captured from the pre-V3 tree's WORD arm — the same bytes the differential
# compared — and are committed under `expected/`.  A program that prints a
# different number, dies by signal, stops building, or starts looping is a
# failure exactly as before; what is gone is the second representation that
# could have been wrong instead.
#
# The format of `expected/<name>.txt` is one `rc=<n>` line followed by the
# program's stdout BYTES, so the exit code (a wrong offset does not print FAIL,
# it dies 139 or 134) and the text are pinned in one readable file.  Freeze
# with `tools/qbe/word-arm-diff.sh --freeze` — deliberately a separate step, so
# a behaviour change cannot land by re-running the gate.
#
# THE ARM IS NOT NAMED AND CANNOT BE (VAL-REMOVAL 0.8): `QBE_VALREP` is gone —
# the word is the only value representation — and naming it would now be an
# exit-2 refusal.  What this file used to say ("naming the arm keeps a row from
# silently changing subject when the default does") is discharged by there being
# no second subject left; the WIDTH knob (`QBE_WORDWIDTH`) is the naming that
# still exists, and the w32 rows name it.
#
# WHAT IT CANNOT SEE, still true and still the probes' job: a VECTOR built by
# the surface, a FLOAT (area 5) and CHAR/STRING ORDERING are out of the
# fixtures' reach, and a wrong element base inside a heap block can stay green
# on a program whose answer happens to be right — that is `word-arm-probe`'s
# hand-built-seat job, and the two rows are complements, not duplicates.
#
# Usage (from the repo root):  tools/qbe/word-arm-diff.sh [--freeze]
# Exit: 0 = every fixture matches its frozen output; 1 = a mismatch or a build
#       failure; 2 = tooling missing.
set -u

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CDIR="$ROOT/osier-compiler"
HERE="$ROOT/tools/qbe/word-arm-diff"
EXP="$HERE/expected"
QBE="$ROOT/vendor/qbe/qbe"

freeze=0
case "${1:-}" in
  --freeze) freeze=1 ;;
  "") ;;
  *) echo "usage: $(basename "$0") [--freeze]" >&2; exit 2 ;;
esac

[ -f "$CDIR/compiler.js" ] || { echo "word-arm-diff: $CDIR/compiler.js missing (run: osier-compiler/build.sh)" >&2; exit 2; }
[ -x "$QBE" ] || { echo "word-arm-diff: $QBE missing (run: tools/qbe-build.sh)" >&2; exit 2; }
command -v cc >/dev/null 2>&1 || { echo "word-arm-diff: cc missing" >&2; exit 2; }

# (VAL-REMOVAL V1/U1c-2a D11) the same rule as tools/qbe/qbe-mk.sh: a
# QBE_WORDWIDTH=32 link is non-PIE so static data stays below 2^28.
PIE_FLAG=()
if [ "${QBE_WORDWIDTH:-64}" = "32" ]; then
  PIE_FLAG=(-no-pie)
fi

BUILD="$(mktemp -d "${TMPDIR:-/tmp}/word-arm-diff.XXXXXX")" || exit 2
trap 'rm -rf "$BUILD"' EXIT
[ "$freeze" = 1 ] && { mkdir -p "$EXP" || exit 2; }

fails=0
frozen=0
for src in "$HERE"/*.elm; do
  name="$(basename "$src" .elm)"
  # the entry is the module's `main`, keyed by the module name in the source
  mod="$(sed -n 's/^module \([A-Za-z0-9_]*\) .*/\1/p' "$src" | head -1)"
  entry="$mod.main"
  want="$EXP/$name.txt"

  (cd "$CDIR" && QBE_ENTRY="$entry" node run.js "$src" "$BUILD/$name.ssa") >/dev/null 2>&1
  ssa="$BUILD/$name.ssa"
  if [ ! -s "$ssa" ]; then
    echo "FAIL $name: no .ssa emitted"
    fails=$((fails + 1))
    continue
  fi
  case "$(head -c 4 "$ssa")" in
    "err "*)
      echo "FAIL $name: the compile REFUSED — $(head -c 200 "$ssa")"
      fails=$((fails + 1))
      continue
      ;;
  esac
  if ! "$QBE" "$ssa" > "$BUILD/$name.s" 2> "$BUILD/$name.qerr"; then
    echo "FAIL $name: qbe rejected the .ssa — $(head -1 "$BUILD/$name.qerr")"
    fails=$((fails + 1))
    continue
  fi
  if ! cc "$BUILD/$name.s" "${PIE_FLAG[@]}" -o "$BUILD/$name" -lc -lm 2> "$BUILD/$name.cerr"; then
    echo "FAIL $name: cc failed — $(grep -m1 'undefined reference\|error' "$BUILD/$name.cerr")"
    fails=$((fails + 1))
    continue
  fi

  # A TIMEOUT, AND IT FAILS: a wrong count or stride can LOOP rather than crash,
  # and a gate that hangs reports nothing.  `timeout` exits 124, which no frozen
  # expectation carries.
  timeout 20 "$BUILD/$name" "$entry" > "$BUILD/$name.out" 2> "$BUILD/$name.err"
  rc=$?
  got="$BUILD/$name.got"
  { echo "rc=$rc"; cat "$BUILD/$name.out"; } > "$got"

  if [ "$rc" = 124 ]; then
    echo "FAIL $name: TIMED OUT — a wrong count/stride can loop instead of crashing; stderr: $(head -1 "$BUILD/$name.err")"
    fails=$((fails + 1))
  elif [ "$freeze" = 1 ]; then
    cp "$got" "$want"
    frozen=$((frozen + 1))
  elif [ ! -f "$want" ]; then
    echo "FAIL $name: no frozen expectation at ${want#$ROOT/} (freeze it: tools/qbe/word-arm-diff.sh --freeze)"
    fails=$((fails + 1))
  elif ! cmp -s "$got" "$want"; then
    echo "FAIL $name: does not match its frozen output — want [$(cat "$want")] got [$(cat "$got")]"
    fails=$((fails + 1))
  else
    echo "PASS $name: rc=$rc and $(sed -n '2,$p' "$want" | wc -c) B of stdout match the frozen expectation"
  fi
done

if [ "$freeze" = 1 ]; then
  echo "word-arm-diff: FROZE $frozen expectation(s) under ${EXP#$ROOT/}"
  [ "$fails" = 0 ] || { echo "word-arm-diff: $fails fixture(s) failed to build/run even when freezing"; exit 1; }
  exit 0
fi
if [ "$fails" != 0 ]; then
  echo "word-arm-diff: $fails failure(s) — the word arm no longer reproduces a frozen program output"
  exit 1
fi
exit 0
