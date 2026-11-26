#!/usr/bin/env bash
# wasm-fallback.sh — the wasm2js NO-WEBASSEMBLY FALLBACK for the Mid->wasm backend
# (plan §2 D8, unit W5).
#
# WHAT IT MAKES.  An emitted artifact carries the compiler-emitted wasm module as
# base64 (`var $wasmB64 = "…";`, Mid/Js/Emit.elm).  This script extracts that
# module and translates it to JavaScript with binaryen's `wasm2js`, writing the
# sidecar the generated host loads when the engine has no WebAssembly:
#
#   out.js            the artifact, unchanged (its wasm path)
#   out.fallback.js   the sidecar (this script): required by out.js when
#                     `typeof WebAssembly !== "object"` or `.instantiate` is absent
#
# It also takes a bare `.wasm` (the module alone, e.g. a W1 probe's).
#
# THE SIDECAR CONTRACT — what the generated host requires of it, and therefore
# what this script guarantees:
#   1. it sits BESIDE the artifact, `<artifact>.fallback.js`: the host derives the
#      path from `__filename`, so the pair travels together;
#   2. it exposes the module's own export names (`__boot`, `__alloc`, `__reset`,
#      `__box_*`, `__unbox_*`, and the mid keys the module reached);
#   3. it exposes `memory` with a real ArrayBuffer `.buffer` — the host builds a
#      DataView over it and marshals every boxed value through it;
#   4. it is require-able as EITHER shape (the host accepts both):
#        (a) module.exports = function (imports) { return exports }
#            — the wasm2js `asmFunc(asmLibrary)` factory, imports shaped {env: …};
#        (b) module.exports = <exports object>.
#   wasm2js's DEFAULT output is a bare `function asmFunc(asmLibrary) { … }` script
#   with no exports, so this script APPENDS an adapter that turns it into shape
#   (a) and checks the names the host will ask for (read out of the artifact's own
#   `["__boot", …].forEach(…)` line) before handing them over.
#
#   KNOWN, UNMEASURED RISK — the first thing a post-rebuild run must measure:
#   wasm2js mangles export names that are not valid JS identifiers (binaryen's
#   `asmangle`), and the mid keys carry dots (`Rt.printValue`).  The adapter's
#   check is what makes that LOUD (one named line, exit 1) rather than a wrong
#   answer; it cannot make it right, and the exact mangling is unmeasured here
#   because binaryen is absent from this image.
#
# NOT RUNNABLE IN THIS IMAGE (MEASURED 2026-11-26): `which wasm2js wasm2wat
# wat2wasm` is empty.  The Containerfile's pacman line now installs `binaryen
# wabt`, and the OWNER's rebuild — podman build -t osier-toolchain -f Containerfile .
# — is what makes this script's real work runnable.  Until then every mode exits 1
# with ONE named line saying which tool is missing: never a silent no-op.
#
# Usage:
#   tools/wasm/wasm-fallback.sh <artifact.js | module.wasm> [-o <sidecar.js>]
#   tools/wasm/wasm-fallback.sh --wat <artifact.js | module.wasm> [-o <module.wat>]
#
# Exit: 0 sidecar/text written · 1 a tool is missing (named) · 2 usage or bad input

set -euo pipefail

usage() {
  sed -n '46,49p' "$0" | sed 's/^# \{0,1\}//'
}

die() {
  printf 'wasm-fallback: %s\n' "$1" >&2
  exit "${2:-1}"
}

missing_tool() {
  die "$1 is not in this image, and it is what the wasm2js fallback is made of (binaryen: wasm2js; wabt: wasm2wat) — the Containerfile's pacman line installs both, so the remedy is the owner's rebuild: podman build -t osier-toolchain -f Containerfile ."
}

MODE=js
if [ "${1:-}" = "--wat" ]; then
  MODE=wat
  shift
fi

IN="${1:-}"
if [ -z "$IN" ]; then
  usage >&2
  exit 2
fi
if [ ! -f "$IN" ]; then
  die "no such input: $IN" 2
fi
shift

OUT=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    -o)
      [ "$#" -ge 2 ] || die "-o needs a path" 2
      OUT="$2"
      shift 2
      ;;
    *)
      die "unknown argument: $1" 2
      ;;
  esac
done

case "$IN" in
  *.js)
    ARTIFACT="$IN"
    case "$MODE" in
      js) DEF="${IN%.js}.fallback.js" ;;
      wat) DEF="${IN%.js}.wat" ;;
    esac
    ;;
  *.wasm)
    ARTIFACT=""
    case "$MODE" in
      js) DEF="${IN%.wasm}.fallback.js" ;;
      wat) DEF="${IN%.wasm}.wat" ;;
    esac
    ;;
  *)
    die "unknown input type: $IN (expected a .js artifact or a .wasm module)" 2
    ;;
esac
OUT="${OUT:-$DEF}"

# THE TOOL THE MODE NEEDS — named, before anything else is attempted.
case "$MODE" in
  js) command -v wasm2js >/dev/null 2>&1 || missing_tool wasm2js ;;
  wat) command -v wasm2wat >/dev/null 2>&1 || missing_tool wasm2wat ;;
esac

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# THE MODULE: a bare .wasm as it is, or the base64 embedded in an artifact.
WASM="$TMP/module.wasm"
EXPORTS=""
if [ -n "$ARTIFACT" ]; then
  B64="$(sed -n 's/^var \$wasmB64 = "\(.*\)";$/\1/p' "$ARTIFACT" | head -1 || true)"
  if [ -z "$B64" ]; then
    die "no embedded wasm in $IN (expected a \`var \$wasmB64 = \"…\";\` line — is this an artifact the Mid->wasm backend emitted?)" 2
  fi
  printf '%s' "$B64" | base64 -d > "$WASM" || die "the embedded base64 in $IN did not decode" 2
  # The export names the host will ask for, from its own check line.  Absent (an
  # older artifact) -> the adapter checks nothing and the host's own check names
  # the first missing export.
  LINE="$(grep -m1 '^\[.*\]\.forEach(function (\$k)' "$ARTIFACT" || true)"
  if [ -n "$LINE" ]; then
    EXPORTS="$(printf '%s' "$LINE" | sed 's/^\[//; s/\]\.forEach.*$//')"
  fi
else
  cp "$IN" "$WASM"
fi

if [ "$(head -c4 "$WASM" | od -An -tx1 | tr -d ' \n')" != "0061736d" ]; then
  die "$IN does not hold a wasm module (no \\0asm magic) — is the artifact's \$wasmB64 stale?" 2
fi

if [ "$MODE" = "wat" ]; then
  wasm2wat "$WASM" -o "$OUT"
  printf 'wasm-fallback: %s — the module as text (wasm2wat), for diffing the emitter\n' "$OUT"
  exit 0
fi

wasm2js "$WASM" -o "$TMP/sidecar.js"

# THE ADAPTER (contract clause 4): see the header.  `$EXPORTS` is already a JS
# array body (`"__boot","Rt.printValue"`); empty means the artifact did not carry
# the list and the host's own export check is the loud one.
{
  printf '\n'
  printf '%s\n' '// --- appended by tools/wasm/wasm-fallback.sh (the sidecar contract) ----------'
  printf '%s\n' '// wasm2js DEFAULT output is a bare `function asmFunc(asmLibrary) { … }` script:'
  printf '%s\n' '// nothing here exports it.  The generated host requires this file and takes'
  printf '%s\n' '// EITHER a factory or the exports object, so expose the factory as'
  printf '%s\n' '// `module.exports` and check the names the host asks for.  An output that'
  printf '%s\n' '// already exports (the ES module form) is left alone: `module` is undefined'
  printf '%s\n' '// there, so this block is dead.'
  printf '%s\n' 'if (typeof module !== "undefined" && module.exports && typeof asmFunc === "function" && Object.keys(module.exports).length === 0) {'
  printf '%s\n' '  module.exports = function ($imports) {'
  printf '%s\n' '    var $ex = asmFunc($imports);'
  printf '    var $want = [%s];\n' "$EXPORTS"
  printf '%s\n' '    var $missing = [];'
  printf '%s\n' '    for (var $i = 0; $i < $want.length; $i = $i + 1) {'
  printf '%s\n' '      if (typeof $ex[$want[$i]] !== "function") { $missing.push($want[$i]); }'
  printf '%s\n' '    }'
  printf '%s\n' '    if ($ex.memory === undefined) { $missing.push("memory"); }'
  printf '%s\n' '    if ($missing.length > 0) {'
  printf '%s\n' '      process.stderr.write("wasm-fallback: the sidecar does not expose " + $missing.join(", ") + " (wasm2js mangles export names that are not JS identifiers, and the mid keys carry dots)" + String.fromCharCode(10));'
  printf '%s\n' '      process.exit(1);'
  printf '%s\n' '    }'
  printf '%s\n' '    return $ex;'
  printf '%s\n' '  };'
  printf '%s\n' '}'
} >> "$TMP/sidecar.js"

mv "$TMP/sidecar.js" "$OUT"
printf 'wasm-fallback: %s — the no-WebAssembly sidecar for %s\n' "$OUT" "${ARTIFACT:-$IN}"
