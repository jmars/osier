#!/usr/bin/env bash
# elm-make-expanded.sh — THE ONE SEAM between `src/` and real elm 0.19.2.
#
# `src/` may use Osier-only syntax (`let*`, `let+ … and+`, `.< … >.`); real elm
# cannot parse it, and `compiler.js` / `test-compiler.js` are still built by
# real elm.  This helper expands a COPY of src/ into <compiler-dir>/.expand/src/
# — the engine is src/Expand.elm, driven by src/ExpandMain.elm, both plain Elm
# by the bootstrap-floor invariant — and runs `elm make` THERE.  Every elm-make
# site in the tree goes through this script, so removing the real-elm
# dependency later is a deletion in one place.
#
# Usage:
#   tools/elm-make-expanded.sh make  <compiler-dir> <entry> <output>
#   tools/elm-make-expanded.sh print <compiler-dir> <file>
#
#   make   expand the whole tree, then `elm make <entry>` inside it.  <output>
#          is resolved against <compiler-dir>, so `make . src/Main.elm
#          compiler.js` leaves compiler.js exactly where build.sh put it.
#   print  expand ONE file and write it to stdout — the gate's
#          expand-fixtures rows compare it against tests/expand-fixtures/
#          expected/.
#
# ELM_HOME: the CALLER'S when it sets one (the /tmp-COPY rule at the sites that
# already copy the tracked cache).  Unset -> <compiler-dir>/.elm-cache, the
# tracked cache build.sh uses, so an offline run still resolves packages.
# ELM_BIN: the caller's when it sets one (build.sh discovers its own binary);
# otherwise `elm` on PATH.
#
# Build products live in <compiler-dir>/.expand/ (gitignored): expand.js, the
# expanded tree and its elm-stuff.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

usage() {
  sed -n '12,27p' "$0" | sed 's/^# \{0,1\}//'
}

MODE="${1:-}"
if [ -z "$MODE" ] || [ "$MODE" = "-h" ] || [ "$MODE" = "--help" ]; then
  usage
  [ -n "$MODE" ] && exit 0
  exit 2
fi

CDIR="${2:-}"
if [ -z "$CDIR" ] || [ ! -d "$CDIR/src" ]; then
  echo "elm-make-expanded: $MODE needs a compiler dir holding src/ (got '${CDIR:-}')" >&2
  exit 2
fi
CDIR="$(cd "$CDIR" && pwd)"

ELM_BIN="${ELM_BIN:-elm}"
export ELM_HOME="${ELM_HOME:-$CDIR/.elm-cache}"

WORK="$CDIR/.expand"
EXPAND_JS="$WORK/expand.js"
mkdir -p "$WORK"

# The expander is rebuilt every call: `elm make` is incremental (~0.3 s when
# nothing moved), and a stale expand.js would silently expand yesterday's
# grammar into today's tree.
if ! ( cd "$CDIR" && "$ELM_BIN" make src/ExpandMain.elm --output="$EXPAND_JS" ) \
    > "$WORK/build.log" 2>&1; then
  echo "elm-make-expanded: building the expander failed (log: $WORK/build.log)" >&2
  tail -n 20 "$WORK/build.log" >&2
  exit 1
fi

case "$MODE" in
  make)
    ENTRY="${3:-}"
    OUTPUT="${4:-}"
    if [ -z "$ENTRY" ] || [ -z "$OUTPUT" ]; then
      echo "elm-make-expanded: make needs <entry> and <output>" >&2
      exit 2
    fi
    case "$OUTPUT" in
      /*) OUT="$OUTPUT" ;;
      *) OUT="$CDIR/$OUTPUT" ;;
    esac
    rm -rf "$WORK/src"
    node "$ROOT/tools/elm-expand.js" tree "$EXPAND_JS" "$CDIR/src" "$WORK/src"
    cp "$CDIR/elm.json" "$WORK/elm.json"
    # --optimize IS THE DEFAULT (2026-11-25).  compiler.js was built in DEV
    # mode, which keeps Elm's curried-call wrappers (A2/F2) and the per-call
    # arity checks — the self-emit profile (handoff-selfemit-profile) measured
    # those helpers as 18% of the emit and 43% of a small group's compile.
    # MEASURED A/B (same tree, interleaved, byte-identical output BOTH times):
    # the selfhost emit 110.0 -> 100.2 s (-9%); a gate group's compile
    # 3.9 -> 2.2 s (-43%).  The emitted .ssa is the same Elm program's output
    # either way — `cmp` clean on the 65 MB selfhost emit and on an int7 group.
    # ELM_MAKE_DEV=1 opts out: the DEV build keeps function names, which
    # `node --cpu-prof` needs (the optimized bundle is minified), and the
    # profile's method (handoff-selfemit-profile obs 1) depends on it.
    if [ "${ELM_MAKE_DEV:-0}" = "1" ]; then
      ( cd "$WORK" && "$ELM_BIN" make "$ENTRY" --output="$OUT" )
    else
      ( cd "$WORK" && "$ELM_BIN" make "$ENTRY" --optimize --output="$OUT" )
    fi
    ;;

  print)
    FILE="${3:-}"
    if [ -z "$FILE" ]; then
      echo "elm-make-expanded: print needs a file" >&2
      exit 2
    fi
    node "$ROOT/tools/elm-expand.js" one "$EXPAND_JS" "$FILE"
    ;;

  *)
    echo "elm-make-expanded: unknown mode '$MODE'" >&2
    exit 2
    ;;
esac
