#!/usr/bin/env bash
# build-check.sh — the LSP check server's ONE build.
#
#   bash tools/lsp/build-check.sh [manifest.json]
#
# The server is a compiler-group program: the selfhost manifest's sources MINUS
# selfhost/NativeMain.elm (a second `main` in one group is a second entry), PLUS
# the two modules this unit adds, with `LspServer.main` as the lowered entry
# (run.js's QBE_ENTRY). The manifest itself is NOT edited: it is the selfhost
# fixed point's source list, whose entry is NativeMain.main.
#
# Out: tools/lsp/out/LspServer (gitignored; LSP_OUT=<dir> moves it).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
MANIFEST="${1:-$ROOT/osier-compiler/selfhost/manifest.json}"
OUTDIR="${LSP_OUT:-$ROOT/tools/lsp/out}"

[ -f "$MANIFEST" ] || { echo "build-check: no manifest: $MANIFEST" >&2; exit 2; }

SRCS=()
while IFS= read -r src; do
  case "$src" in
    */selfhost/NativeMain.elm) continue ;;
  esac
  SRCS+=("$ROOT/$src")
done < <(jq -r '.groups[0].sources[]' "$MANIFEST")

SRCS+=("$ROOT/osier-compiler/src/LspCheck.elm" "$ROOT/osier-compiler/src/LspServer.elm")

mkdir -p "$OUTDIR"
echo "build-check: ${#SRCS[@]} sources, entry LspServer.main -> $OUTDIR" >&2

# run.js RE-EXECS node at a bigger stack when RUN_STACK_KB is set, and the
# compiler's own audit pass overflows node's default one (MEASURED: Mid.Audit's
# auditExps recurses through the group's expressions and node dies "Maximum
# call stack size exceeded" without it). tools/qbe/qbe-check.sh's selfhost emit
# sets the same value; this build carries it because the group IS the compiler.
export RUN_STACK_KB="${RUN_STACK_KB:-131072}"

exec bash "$ROOT/tools/qbe/qbe-mk.sh" "${SRCS[@]}" LspServer.main "$OUTDIR"
