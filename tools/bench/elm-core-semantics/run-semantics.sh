#!/usr/bin/env bash
# run-semantics.sh — the SEMANTICS half of the elm/core compatibility census.
#
# WHAT IT DOES.  Compiles ONE shared probe corpus (src/Probe*.elm +
# src/ParserFixture.elm) twice and byte-compares the two reports:
#
#   OURS  osier-compiler/run.js -> .ssa -> vendor/qbe/qbe -> cc -> native
#         the probe modules, OursMain (main : String), and elm/parser's own
#         Parser.elm + Parser/Advanced.elm straight from the package sources.
#
#   ORACLE oracle/ — real elm 0.19.2 + elm/core 1.0.5 + elm/parser 1.1.0 under
#         node (oracle/drive.js), the SAME probe modules, a port driver.
#
# The reference report is expected/oracle.txt (captured from the oracle side and
# committed, so the ours side is comparable offline).  With --oracle the oracle
# side is re-derived, which needs a network (elm make fetches the registry).
#
# The report is a `|`-separated list of name=value lines; every value is ASCII
# (string results are rendered as their code list, so the two sides' differing
# character models show up as NUMBERS rather than as mangled bytes).
#
# USAGE
#   tools/bench/elm-core-semantics/run-semantics.sh [--oracle] [--parser-dir DIR]
#
#   --oracle        re-derive expected/oracle.txt (elm + node + network)
#   --parser-dir    where elm/parser's sources live (default:
#                   tools/bench/elm-corpus/elm__parser/src, which
#                   tools/bench/fetch-elm-corpus.sh fills in)
#
# EXIT: 0 when the two reports are IDENTICAL, 3 when they differ (the diff is
# printed; that difference is the census, not a build failure), 2 on setup.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
PARSER_DIR="$ROOT/tools/bench/elm-corpus/elm__parser/src"
WANT_ORACLE=0
while [ $# -gt 0 ]; do
  case "$1" in
    --oracle) WANT_ORACLE=1; shift ;;
    --parser-dir) PARSER_DIR="$2"; shift 2 ;;
    -h|--help) sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "run-semantics: unknown argument $1" >&2; exit 2 ;;
  esac
done
SRCS=("$HERE/src/ProbeBasics.elm" "$HERE/src/ProbeStrings.elm" "$HERE/src/ProbeUnicode.elm"
      "$HERE/src/ProbeContainers.elm" "$HERE/src/ParserFixture.elm" "$HERE/src/OursMain.elm")
[ -f "$PARSER_DIR/Parser.elm" ] && [ -f "$PARSER_DIR/Parser/Advanced.elm" ] || {
  echo "run-semantics: elm/parser sources not at $PARSER_DIR (run tools/bench/fetch-elm-corpus.sh, or pass --parser-dir)" >&2
  exit 2
}
SRCS+=("$PARSER_DIR/Parser.elm" "$PARSER_DIR/Parser/Advanced.elm")

# The seam.  compiler.js is built by osier-compiler/build.sh; qbe by
# tools/qbe/qbe-mk.sh (or `make -C vendor/qbe`); both are cached between runs.
OUT="${TMPDIR:-/tmp}/elm-core-semantics.$$"
mkdir -p "$OUT" || exit 2
[ -f "$ROOT/osier-compiler/compiler.js" ] || ( cd "$ROOT" && ./osier-compiler/build.sh ) || exit 2
[ -x "$ROOT/vendor/qbe/qbe" ] || make -C "$ROOT/vendor/qbe" -j"$(nproc)" >/dev/null || exit 2

# ---- the OURS arm ---------------------------------------------------------
( cd "$ROOT/osier-compiler" && QBE_ENTRY=OursMain.main node run.js "${SRCS[@]}" "$OUT/ours.ssa" ) >/dev/null 2>&1
if head -c 4 "$OUT/ours.ssa" | grep -q '^err'; then
  # a REFUSAL is a census datum, not a crash: the type error names the missing
  # surface, and that is exactly what the report quotes.
  echo "OURS: the probe corpus was REFUSED by the compiler:" >&2
  head -1 "$OUT/ours.ssa" >&2
  exit 3
fi
"$ROOT/vendor/qbe/qbe" "$OUT/ours.ssa" > "$OUT/ours.s" || exit 2
# (VAL-REMOVAL V1/U1c-2a D11) the same rule as tools/qbe/qbe-mk.sh: a
# QBE_WORDWIDTH=32 link is non-PIE so static data stays below 2^28.
PIE_FLAG=()
if [ "${QBE_WORDWIDTH:-64}" = "32" ]; then
  PIE_FLAG=(-no-pie)
fi
cc -O1 "${PIE_FLAG[@]}" -o "$OUT/ours.bin" "$OUT/ours.s" -lm || exit 2
"$OUT/ours.bin" OursMain.main > "$OUT/ours.raw" 2>"$OUT/ours.err" || {
  echo "OURS: runtime exit $? — $(head -1 "$OUT/ours.err")" >&2
  exit 3
}
# The native driver prints a returned String Elm-style: quoted.  The port driver
# on the oracle side does not.  Strip the outer quotes before comparing.
python3 - "$OUT/ours.raw" "$OUT/ours.txt" <<'PY'
import sys
d = open(sys.argv[1], encoding='utf-8', errors='replace').read().strip()
if len(d) >= 2 and d[0] == '"' and d[-1] == '"':
    d = d[1:-1]
open(sys.argv[2], 'w').write(d.replace('|', '\n'))
PY

# ---- the ORACLE arm -------------------------------------------------------
if [ "$WANT_ORACLE" = 1 ]; then
  cp "$HERE"/src/Probe*.elm "$HERE"/src/ParserFixture.elm "$HERE/oracle/src/" || exit 2
  ( cd "$HERE/oracle" && elm make src/Main.elm --output=oracle.js >/dev/null 2>&1 ) || {
    echo "ORACLE: elm make failed (no network? no elm binary?)" >&2; exit 2
  }
  ( cd "$HERE/oracle" && node drive.js oracle.js 2>/dev/null | tr '|' '\n' ) > "$HERE/expected/oracle.txt" || exit 2
fi

# ---- compare --------------------------------------------------------------
if diff -u "$HERE/expected/oracle.txt" "$OUT/ours.txt" > "$OUT/diff"; then
  echo "elm-core-semantics: IDENTICAL — $(wc -l < "$OUT/ours.txt") report lines"
  exit 0
fi
N=$(grep -c '^-[^-]' "$OUT/diff")
TOT=$(wc -l < "$HERE/expected/oracle.txt")
echo "elm-core-semantics: $N of $TOT report lines DIVERGE (oracle < / ours >):"
cat "$OUT/diff"
echo
echo "(the survey that explains these rows: docs/research/elm-compat-survey.md)"
exit 3
