# word-arm-i61.sh — THE WORD ARM'S FIXNUM BOUNDARY, EXECUTED (perf
# word-arm-arith; REWRITTEN by perf word-arm-area4; RE-GROUNDED by VAL-REMOVAL
# V3, which DELETED the val arm this file used to compare against).
#
# WHAT CHANGED, AND WHY THE REWRITE IS THE UNIT'S PROOF RATHER THAN ITS CHORE.
# This script used to assert that the two arms DIVERGE at the i61 boundary: the
# val arm printed the exact i64 product and the word arm exited 1 with the named
# `mknum overflow` refusal, because the i61 OVERFLOW/BOXING path did not exist.
# It exists now, so the word arm BOXES the value and prints the same bytes — and
# the divergence this file was built to state is gone.  THE FAIL-BEFORE IS THE
# OLD FILE: same program, same invocation, exit 1 + a message, and now exit 0 +
# the exact value.  A row written at the same time as the fix could not
# distinguish "the box works" from "the row was written to match it".
#
# WHAT V3 CHANGED HERE.  Until V3 every row ran the SAME program on BOTH arms
# and required the same answer from each, the val arm being the oracle the word
# arm had to agree with.  The val arm is DELETED (`QBE_VALREP=val` is refused by
# name, exit 2), so each row now pins the word arm against the number the two
# arms agreed on — the expected value is written into the row, which is what the
# differential was standing in for.
#
# THE ROWS:
#   1. 2^61 (the OUTSIDE edge)  — exit 0 printing 2305843009213693952.  The word
#      arm reaches it through a code-13 boxed cell.
#   2. 2^59 (the INSIDE edge)   — exit 0 printing 576460752303423488, with NO
#      box.  This is what stops row 1 passing by boxing everything.
#   3. A NEGATIVE outside value  — `0 - (2^61)`.  A box is signed like any i64,
#      so a boxing path that only handled magnitudes would fail here and pass
#      row 1.
#   4. A ROUND TRIP              — `(2^61) // (2^61)` is 1.  The boxed operand
#      has to be READ BACK out of the cell by `Rt./`, so this is the row that
#      proves the cell's payload is the i64 and not something box-shaped.
#   5. WRAP THROUGH THE BOX      — `(2^60) * 16` wraps to 0, i.e. boxing does not
#      widen the value space (L3's i64 wrap is unchanged).
#
# BOTH VALUES ARE COMPUTED, never spelled: 2^61 is `536870912 * 4294967296`
# (2^29 * 2^32) and 2^59 is `536870912 * 1073741824`.  A big literal DOES work
# on both arms now (that is AREA 4's literal half, pinned by the `intbig` gate
# rows), but a computed value is what proves the ARITHMETIC path.
#
# Usage (from the repo root):  tools/qbe/word-arm-i61.sh
# Exit: 0 = every row passed; 1 = a row failed; 2 = tooling missing.
set -u

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CDIR="$ROOT/osier-compiler"
HERE="$ROOT/tools/qbe/word-arm-i61"
QBE="$ROOT/vendor/qbe/qbe"

[ -f "$CDIR/compiler.js" ] || { echo "word-arm-i61: $CDIR/compiler.js missing (run: osier-compiler/build.sh)" >&2; exit 2; }
[ -x "$QBE" ] || { echo "word-arm-i61: $QBE missing (run: tools/qbe-build.sh)" >&2; exit 2; }
command -v cc >/dev/null 2>&1 || { echo "word-arm-i61: cc missing" >&2; exit 2; }

# (VAL-REMOVAL V1/U1c-2a D11) the same rule as tools/qbe/qbe-mk.sh: a
# QBE_WORDWIDTH=32 link is non-PIE so static data stays below 2^28.
PIE_FLAG=()
if [ "${QBE_WORDWIDTH:-64}" = "32" ]; then
  PIE_FLAG=(-no-pie)
fi

BUILD="$(mktemp -d "${TMPDIR:-/tmp}/word-arm-i61.XXXXXX")" || exit 2
trap 'rm -rf "$BUILD"' EXIT

fails=0
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1"; fails=$((fails + 1)); }

# build <src> <tag> -> $BUILD/<tag> (or a FAIL and a non-zero return)
#
# THE ARM IS NOT NAMED AND CANNOT BE (VAL-REMOVAL 0.8): `QBE_VALREP` is refused
# for every value now, so there is no second subject a default could drift to —
# the rows' expected values are written in, not read off another arm.
build() {
  local src="$1" tag="$2" ssa="$BUILD/$2.ssa"
  (cd "$CDIR" && QBE_ENTRY=M.main node run.js "$src" "$ssa") >/dev/null 2>&1
  if [ ! -s "$ssa" ]; then fail "$tag: no .ssa emitted"; return 1; fi
  case "$(head -c 4 "$ssa")" in
    "err "*) fail "$tag: the compile REFUSED — $(head -c 200 "$ssa")"; return 1 ;;
  esac
  if ! "$QBE" "$ssa" > "$BUILD/$tag.s" 2> "$BUILD/$tag.qerr"; then
    fail "$tag: qbe rejected the .ssa — $(head -1 "$BUILD/$tag.qerr")"; return 1
  fi
  if ! cc "$BUILD/$tag.s" "${PIE_FLAG[@]}" -o "$BUILD/$tag" -lc -lm 2> "$BUILD/$tag.cerr"; then
    fail "$tag: cc failed — $(grep -m1 'undefined reference\|error' "$BUILD/$tag.cerr")"; return 1
  fi
  return 0
}

OVER="$HERE/over.elm"
[ -f "$OVER" ] || { echo "FAIL word-arm-i61: $OVER missing — the fixture that EXECUTES the i61 boundary was deleted" >&2; exit 1; }

# ---- the one comparison, in ONE place --------------------------------------
# agree <tag> <src> <expected> <what>
# Runs the program on the WORD arm and requires exit 0 and the pinned bytes.
# The message names the exit code, because a SIGSEGV (139)/SIGFPE (136) is a
# crash and 1 is the pre-AREA-4 refusal; neither is the boxed answer.
RC=0
OUT=""
agree() {
  local tag="$1" src="$2" want="$3" what="$4"
  build "$src" "$tag" || return
  timeout 20 "$BUILD/$tag" M.main > "$BUILD/$tag.out" 2> "$BUILD/$tag.err"
  RC=$?
  OUT="$(cat "$BUILD/$tag.out")"
  local err
  err="$(head -1 "$BUILD/$tag.err")"
  if [ "$RC" != 0 ]; then
    fail "$tag: must exit 0 — got $RC, stderr [$err].  A SIGSEGV (139)/SIGFPE (136) is a crash and 1 is the pre-AREA-4 refusal; neither is the boxed answer."
    return
  fi
  if [ "$OUT" != "$want" ]; then
    fail "$tag: must print [$want] and printed [$OUT] — $what"
    return
  fi
  pass "$tag: exit 0 printing [$want] — $what"
}

# ---- row 1: the OUTSIDE edge, boxed on the word arm, exact on both ---------
agree over "$OVER" "2305843009213693952" "2^61 does not fit the i61 fixnum, so the word arm BOXES it (a code-13 cell holding the raw i64).  PRE-AREA-4 this row was exit 1 + the named 'mknum overflow' refusal; that asymmetry is the proof."

# ---- row 2: the INSIDE edge is NOT boxed (row 1's control) ----------------
cat > "$BUILD/in.elm" <<'ELM'
module M exposing (main)

main =
    536870912 * 1073741824
ELM
agree inside "$BUILD/in.elm" "576460752303423488" "2^59 FITS the fixnum and stays inline on the word arm.  Without this row row 1 could pass by boxing everything."

# ---- row 3: a NEGATIVE outside value --------------------------------------
cat > "$BUILD/neg.elm" <<'ELM'
module M exposing (main)

main =
    0 - (536870912 * 4294967296)
ELM
agree negative "$BUILD/neg.elm" "-2305843009213693952" "a boxed cell is SIGNED like any i64, so a boxing path that only handled magnitudes would pass row 1 and fail here."

# ---- row 4: the boxed operand is READ BACK out of the cell ----------------
# `Rt./` reads its operands with `payload`, and on the word arm that reader
# dispatches on the SHAPE — a code-13 cell answers body unit 0.  If the cell's
# payload were anything but the i64, this is where it shows.
cat > "$BUILD/rt.elm" <<'ELM'
module M exposing (main)

main =
    (536870912 * 4294967296) // (536870912 * 4294967296)
ELM
agree roundtrip "$BUILD/rt.elm" "1" "the BOXED operand is read back out of its cell by Rt./ and divided by itself, so this proves the cell's body word IS the i64."

# ---- row 5: WRAP still wraps, THROUGH the box ----------------------------
# 2^60 is boxed (it does not fit), then `* 16` takes the wrapped product 2^64 to
# 0, which fits and is a fixnum again.  Boxing does NOT widen the value space.
cat > "$BUILD/wrap.elm" <<'ELM'
module M exposing (main)

main =
    (536870912 * 2147483648) * 16
ELM
agree wrap "$BUILD/wrap.elm" "0" "2^60 is boxed, then * 16 WRAPS the i64 product to 0 (L3's wrap is unchanged by the representation) and 0 fits a fixnum again — so the box does not widen the value space."

if [ "$fails" != 0 ]; then
  echo "word-arm-i61: $fails failure(s)"
  exit 1
fi
exit 0
