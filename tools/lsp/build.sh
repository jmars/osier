#!/usr/bin/env bash
# build.sh — the S1 front end in one command: tools/lsp/Lsp.elm -> tools/lsp/out/Lsp
#
# The pipeline is tools/qbe/qbe-mk.sh (node run.js emit -> vendor/qbe -> cc), so
# this is the same door every native fixture takes; OSIER_LSP's dev loop is that
# build (MEASURED 3.4 s on this box) against the mock peer, with no compiler
# group to rebuild.
#
# The output paths MUST be absolute: qbe-mk.sh runs the emit from
# osier-compiler/ and writes $OUTDIR/….ssa from there.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
exec "$ROOT/tools/qbe/qbe-mk.sh" "$ROOT/tools/lsp/Lsp.elm" Lsp.main "$ROOT/tools/lsp/out"
