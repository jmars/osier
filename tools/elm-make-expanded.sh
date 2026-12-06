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
#   tools/elm-make-expanded.sh home  <compiler-dir>
#
#   make   expand the whole tree, then `elm make <entry>` inside it.  <output>
#          is resolved against <compiler-dir>, so `make . src/Main.elm
#          compiler.js` leaves compiler.js exactly where build.sh put it.
#   print  expand ONE file and write it to stdout — the gate's
#          expand-fixtures rows compare it against tests/expand-fixtures/
#          expected/.
#   home   print the ELM_HOME this seam would build against, WITHOUT building
#          anything — build.sh's stale-cache guard needs that directory.
#
# ELM_HOME: the CALLER'S when it names another directory (workers point at their
# own /tmp copies today).  Unset — or naming the TRACKED <compiler-dir>/
# .elm-cache itself, the spelling most call sites still use — resolves to a
# scratch COPY of that cache, so `elm make` never writes the tracked bytes (see
# THE ELM_HOME COPY below).
# ELM_BIN: the caller's when it sets one (build.sh discovers its own binary);
# otherwise `elm` on PATH.
#
# Build products live in <compiler-dir>/.expand/ (gitignored): expand.js, the
# expanded tree and its elm-stuff.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

usage() {
  sed -n '12,32p' "$0" | sed 's/^# \{0,1\}//'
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

# ---- THE ELM_HOME COPY -------------------------------------------------------
# The tree's `.elm-cache` is TRACKED (an offline build needs it) and elm 0.19.2
# WRITES INTO IT: `elm make` rewrites a package's artifacts.dat, and build.sh's
# stale-cache guard DELETES one first when a package's source looks newer.  A
# fresh worktree's checkout already gives elm/core's and elm/json's sources
# later mtimes than their artifacts.dat, so the first build there fires the
# guard and the tracked bytes move (MEASURED before this: the guard fired on
# three packages and `json/1.1.3/artifacts.dat` was GONE after `build.sh`,
# leaving every landing with a deleted tracked file to explain).  The cache is
# build INPUT, so the seam hands elm a scratch COPY of it: keyed by the cache's
# own content, made once (~500 KB, milliseconds — the cache is stable), reused
# while the tracked bytes are unchanged, and never written back.
scratch_elm_home() { # prints the copy's path; fails when the tracked cache is absent
  local cache="$CDIR/.elm-cache" key dest tmp
  if [ ! -d "$cache/0.19.2/packages" ]; then
    echo "elm-make-expanded: no package cache at $cache (ELM_HOME is unset and the tracked cache is missing)" >&2
    return 2
  fi
  key="$( cd "$cache" && find . -type f -print0 | LC_ALL=C sort -z \
             | xargs -0 sha256sum | sha256sum | cut -c1-16 )" || return 2
  dest="${TMPDIR:-/tmp}/osier-elm-home-$key"
  if [ -f "$dest/.copy-complete" ]; then
    printf '%s\n' "$dest"
    return 0
  fi
  tmp="$dest.tmp.$$"
  rm -rf "$tmp"
  if ! { mkdir -p "$tmp" && cp -a "$cache/." "$tmp/"; }; then
    rm -rf "$tmp"
    echo "elm-make-expanded: cannot copy $cache to $tmp" >&2
    return 2
  fi
  : > "$tmp/.copy-complete"
  # Two builds can race to make the same copy; the loser's bytes are identical,
  # so dropping its own is not a failure.
  mv -T "$tmp" "$dest" 2>/dev/null || rm -rf "$tmp"
  printf '%s\n' "$dest"
}

# The tracked cache's real path: most call sites in the tree still spell
# `ELM_HOME=$PWD/.elm-cache`, and those are exactly the writes to redirect.
TRACKED_HOME="$( cd "$CDIR/.elm-cache" 2>/dev/null && pwd -P )" || TRACKED_HOME=""

resolve_elm_home() { # prints the ELM_HOME to build against
  local want
  if [ -n "${ELM_HOME:-}" ]; then
    want="$( cd "$ELM_HOME" 2>/dev/null && pwd -P )" || want=""
    if [ -z "$want" ] || [ "$want" != "$TRACKED_HOME" ]; then
      printf '%s\n' "$ELM_HOME"
      return 0
    fi
  fi
  scratch_elm_home
}

ELM_HOME="$(resolve_elm_home)" || exit 2
export ELM_HOME

if [ "$MODE" = "home" ]; then
  printf '%s\n' "$ELM_HOME"
  exit 0
fi

WORK="$CDIR/.expand"
EXPAND_JS="$WORK/expand.js"
mkdir -p "$WORK"

# The expander is rebuilt every call: `elm make` is incremental (~0.3 s when
# nothing moved), and a stale expand.js would silently expand yesterday's
# grammar into today's tree.
#
# THE EXPANDER IS ITSELF BUILT FROM A REWRITTEN COPY: it imports the vendored
# Elm.Parser sources in src/, which use the same ByteString.* spellings as the
# rest of the compiler (see the make arm's note).  The copy lives at a STABLE
# path ($WORK/expander) so its elm-stuff stays incremental, `cp -a` preserves
# source mtimes, and the rewriter preserves the mtime it finds — so a seam call
# with nothing changed rebuilds nothing.
EXP="$WORK/expander"
rm -rf "$EXP/src"
mkdir -p "$EXP"
cp "$CDIR/elm.json" "$EXP/elm.json"
cp -a "$CDIR/src" "$EXP/src"
command -v python3 >/dev/null 2>&1 || {
  echo "elm-make-expanded: python3 is required for the ByteString->String rewrite of the real-elm copy" >&2
  exit 1
}
python3 "$ROOT/tools/byte-namespace-rewrite.py" "$EXP/src" >/dev/null
if ! ( cd "$EXP" && "$ELM_BIN" make src/ExpandMain.elm --output="$EXPAND_JS" ) \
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
    # THE DUAL-STRING HALF (ledger #1423/#1424): src/ spells the byte layer
    # `ByteString.*` for the Osier resolver (Lower/Resolve.elm's alias table),
    # and real elm has no such module.  In THIS COPY — never the tracked tree —
    # every qualified ByteString.<name> becomes String.<name>, i.e. exactly the
    # source compiler.js was built from before the split.  Token-aware: prose
    # and literals are untouched.  The skip list is Prelude.elm (never imported
    # by src/Main.elm) and TestMain.elm (the suite still uses real elm's String).
    command -v python3 >/dev/null 2>&1 || {
      echo "elm-make-expanded: python3 is required for the ByteString->String rewrite of the real-elm copy" >&2
      exit 1
    }
    python3 "$ROOT/tools/byte-namespace-rewrite.py" "$WORK/src"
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
