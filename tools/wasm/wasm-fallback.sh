#!/usr/bin/env bash
# wasm-fallback.sh — the wasm2js NO-WEBASSEMBLY FALLBACK for the Mid->wasm backend
# (plan §2 D8, units W5 and W5b).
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
#   2. it is require-able as a factory `module.exports = function (imports) {
#      return exports }` taking the WebAssembly import object `{ env: … }`;
#   3. it exposes the module's OWN export names, both the plain ones (`__boot`,
#      `__alloc`, `__reset`, `__box_*`, `__unbox_*`, `__vec_get`) and the mid keys
#      the module reached (`Rt.printValue`, …) — see THE TWO CONVENTIONS below;
#   4. it exposes `memory` with a real ArrayBuffer `.buffer` — the host builds a
#      DataView over it and marshals every boxed value through it.
#
# THE TWO CONVENTIONS, which is what the adapter this script appends is for.
#   WebAssembly's JS API carries an i64 as ONE BigInt; wasm2js carries it as TWO
#   i32 words (low, high) and reads the high word of a RESULT out of
#   `env.getTempRet0()` after the call has returned the low one.  The generated
#   host speaks the BigInt convention on both sides of the boundary (its $wasmEnv
#   seats take and return BigInts), so the sidecar converts in both directions —
#   every export and every import — from the parameter/result types read out of
#   the module's OWN type section (`wasm2wat`), never from a guess.  An i64 that
#   is not split is a silent wrong answer, not a crash: `__unbox_float` returns
#   f64 BITS, whose high word is almost never zero.
#
#   wasm2js also MANGLES an export name that is not a JS identifier: every
#   character outside [A-Za-z0-9] becomes `_`, so `Rt.<-address` is keyed
#   `Rt___address` and `Rt.c-strlen` is `Rt_c_strlen`.  The sidecar re-keys each
#   ORIGINAL name (read out of the artifact's own `["__boot", …].forEach` line)
#   onto its mangled key, and this script fails LOUDLY, naming them, if the
#   mangled key is not in wasm2js's output.
#
#   The module uses the bulk-memory feature (memory.copy), which wasm2js refuses
#   unless it is asked for: `--enable-bulk-memory` (node's WebAssembly.validate
#   accepts the module without it, so this is a wasm2js-only requirement).
#
#   THE ALIGNMENT HINT (MEASURED, and it was a silent wrong answer).  wasm2js
#   compiles a load/store to `HEAP32[addr >> 2]` — it BELIEVES the alignment
#   immediate — while the runtime's word copies (Rt.byteCopyGo: 8 bytes at a
#   time) write at ARBITRARY byte offsets.  A real engine must not rely on the
#   hint, so the wasm path is right; wasm2js truncates the address and a printed
#   string came out `6:5:x, y<NUL>, z"` instead of `"6:5:x, y, z"`.  This script
#   therefore runs the module through `wasm-opt --dealign` (alignment 1 on every
#   load/store) before wasm2js, which makes the translation byte-wise and exact.
#   THE ROOT CAUSE IS THE EMITTER's HINT (Mid/Wasm/Emit.elm claims natural
#   alignment for a store whose address is not aligned) — reported, not fixed
#   here: this script cannot change the module the wasm path runs.
#
# MEASURED (2026-11-27): binaryen 1:130-1 (`wasm2js 130`, `wasm-opt`) and wabt
# 1.0.42-2 (`wasm2wat`) are installed in this image; the Containerfile's pacman
# line names both packages, so a rebuilt image has them too.
#
# Usage:
#   tools/wasm/wasm-fallback.sh <artifact.js | module.wasm> [-o <sidecar.js>]
#   tools/wasm/wasm-fallback.sh --wat <artifact.js | module.wasm> [-o <module.wat>]
#
# Exit: 0 sidecar/text written · 1 a tool is missing or wasm2js's output is a
#       form this adapter does not understand · 2 usage or bad input

set -euo pipefail

usage() {
  sed -n '/^# Usage:$/,/^# Exit:/p' "$0" | sed 's/^# \{0,1\}//'
}

die() {
  printf 'wasm-fallback: %s\n' "$1" >&2
  exit "${2:-1}"
}

missing_tool() {
  die "$1 is not in this image, and it is what the wasm2js fallback is made of (binaryen: wasm-opt, wasm2js; wabt: wasm2wat) — the Containerfile's pacman line installs both packages, so the remedy is the owner's rebuild: podman build -t osier-toolchain -f Containerfile ."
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

# THE TOOLS THE MODE NEEDS — named, before anything else is attempted.  The js
# mode needs wasm2wat too: the signature tables below are the module's own type
# section, and a guessed signature is a wrong answer rather than a loud one.
case "$MODE" in
  js)
    command -v wasm-opt >/dev/null 2>&1 || missing_tool wasm-opt
    command -v wasm2js >/dev/null 2>&1 || missing_tool wasm2js
    command -v wasm2wat >/dev/null 2>&1 || missing_tool wasm2wat
    ;;
  wat)
    command -v wasm2wat >/dev/null 2>&1 || missing_tool wasm2wat
    ;;
esac

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# THE MODULE: a bare .wasm as it is, or the base64 embedded in an artifact.
WASM="$TMP/module.wasm"
NAMES=""
if [ -n "$ARTIFACT" ]; then
  B64="$(sed -n 's/^var \$wasmB64 = "\(.*\)";$/\1/p' "$ARTIFACT" | head -1 || true)"
  if [ -z "$B64" ]; then
    die "no embedded wasm in $IN (expected a \`var \$wasmB64 = \"…\";\` line — is this an artifact the Mid->wasm backend emitted?)" 2
  fi
  printf '%s' "$B64" | base64 -d > "$WASM" || die "the embedded base64 in $IN did not decode" 2
  # The export names the host will ask for, from its own check line.  Absent (an
  # older artifact) -> no aliases, and the host's own check names the first
  # missing export.
  LINE="$(grep -m1 '^\[.*\]\.forEach(function (\$k)' "$ARTIFACT" || true)"
  if [ -n "$LINE" ]; then
    NAMES="$TMP/names.txt"
    printf '%s' "$LINE" | sed 's/^\[//; s/\]\.forEach.*$//' | tr ',' '\n' | tr -d '"' > "$NAMES"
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

# ---- THE ALIGNMENT (see the header): wasm2js BELIEVES the alignment immediate
# and the runtime's word copies are unaligned, so the module wasm2js sees is the
# dealigned one.  The wasm path is untouched (the artifact carries the original
# bytes), and the type tables below are read off the module wasm2js is handed.
wasm-opt --enable-bulk-memory --dealign "$WASM" -o "$TMP/dealigned.wasm" \
  || die "wasm-opt could not dealign the module (its own message is above)" 1
MODULE="$TMP/dealigned.wasm"

# ---- THE MODULE TEXT: types, imports and exports, straight out of wasm2wat ----
wasm2wat "$MODULE" -o "$TMP/module.wat" || die "wasm2wat could not render $IN as text" 1

type_text() {
  sed -n "s/^  (type (;$1;) (func\(.*\)))$/\1/p" "$TMP/module.wat" | head -1
}

func_type() {
  local t
  t="$(sed -n "s/^  (func (;$1;) (type \([0-9]*\)).*/\1/p" "$TMP/module.wat" | head -1)"
  if [ -z "$t" ]; then
    t="$(sed -n "s/^  (import \"[^\"]*\" \"[^\"]*\" (func (;$1;) (type \([0-9]*\))))$/\1/p" "$TMP/module.wat" | head -1)"
  fi
  printf '%s' "$t"
}

params_of() {
  { printf '%s' "$1" | grep -o '(param [^)]*)' | sed 's/^(param //; s/)$//' | paste -sd' ' -; } || true
}

result_of() {
  { printf '%s' "$1" | grep -o '(result [^)]*)' | sed 's/^(result //; s/)$//' | paste -sd' ' -; } || true
}

# One row per exported FUNCTION: [name, wasm2js key, params, result].
IMPORTS_TSV="$TMP/imports.tsv"
EXPORTS_TSV="$TMP/exports.tsv"
: > "$IMPORTS_TSV"
: > "$EXPORTS_TSV"

# `|` and not a tab: an empty field (an export with no parameters) survives a
# tab-separated read only by luck, because IFS whitespace collapses.
sed -n 's/^  (import "\([^"]*\)" "\([^"]*\)" (func (;[0-9]*;) (type \([0-9]*\))))$/\1|\2|\3/p' \
  "$TMP/module.wat" > "$TMP/imports.raw"
while IFS='|' read -r module name tidx; do
  [ "$module" = "env" ] || continue
  printf '%s|%s|%s\n' "$name" "$tidx" "$(type_text "$tidx")" >> "$IMPORTS_TSV"
done < "$TMP/imports.raw"

sed -n 's/^  (export "\([^"]*\)" (func \([0-9]*\)))$/\1|\2/p' \
  "$TMP/module.wat" > "$TMP/export_funcs.raw"
while IFS='|' read -r name idx; do
  tidx="$(func_type "$idx")"
  [ -n "$tidx" ] || die "the module exports \"$name\" (func $idx) but its type is not in the module text" 1
  txt="$(type_text "$tidx")"
  ps="$(params_of "$txt")"
  rs="$(result_of "$txt")"
  case "$rs" in
    *" "*) die "the module's export \"$name\" has a multi-value result ($rs), which this adapter does not speak" 1 ;;
  esac
  mangled="$(printf '%s' "$name" | sed 's/[^A-Za-z0-9]/_/g')"
  printf '%s|%s|%s|%s\n' "$name" "$mangled" "$ps" "$rs" >> "$EXPORTS_TSV"
done < "$TMP/export_funcs.raw"
[ -s "$EXPORTS_TSV" ] || die "the module exports no functions — nothing to serve" 1

# ---- wasm2js, with the feature the module is written in -----------------------
wasm2js --enable-bulk-memory "$MODULE" -o "$TMP/raw.js" \
  || die "wasm2js refused the module (its own message is above)" 1

# THE KEYS wasm2js's factory actually returns, read off its own `export var` lines.
sed -n 's/^export var [A-Za-z0-9_$]* = retasmFunc\.\([A-Za-z0-9_$]*\);$/\1/p' \
  "$TMP/raw.js" > "$TMP/keys.txt"
[ -s "$TMP/keys.txt" ] || die "the wasm2js output has no \`export var NAME = retasmFunc.NAME;\` lines — the adapter does not understand this wasm2js form" 1

# CHECK 1: the mangling this script applies must be wasm2js's own — every key
# the export table will ask for must be one wasm2js actually returns.  This is
# the check that makes a mangling mismatch LOUD instead of a missing function.
MISSING=""
while IFS='|' read -r orig mangled _ps _rs; do
  [ -n "$orig" ] || continue
  grep -qxF "$mangled" "$TMP/keys.txt" || MISSING="$MISSING $orig"
done < "$EXPORTS_TSV"
if [ -n "$MISSING" ]; then
  die "the wasm2js output does not key$MISSING (wasm2js mangles export names that are not JS identifiers, and the mid keys carry dots; this script's mangling is every character outside [A-Za-z0-9] -> _) — refusing to write a sidecar that cannot answer the host" 1
fi

# CHECK 2: every name the artifact's host will ask for must be a module export
# (an artifact whose export list and module disagree is a stale pair).
if [ -n "$NAMES" ]; then
  NOTEXPORTED=""
  cut -d'|' -f1 "$EXPORTS_TSV" > "$TMP/exported.txt"
  while IFS= read -r want; do
    [ -n "$want" ] || continue
    grep -qxF "$want" "$TMP/exported.txt" || NOTEXPORTED="$NOTEXPORTED $want"
  done < "$NAMES"
  if [ -n "$NOTEXPORTED" ]; then
    die "the artifact's host asks for$NOTEXPORTED, which the module does not export — the artifact and its \$wasmB64 are not a pair" 1
  fi
fi

# ---- the ESM form -> the CJS factory form -------------------------------------
# binaryen 130 emits an ES module: a leading `import * as env from 'env';`, a
# top-level `var retasmFunc = asmFunc({ "env": env });` and `export var` lines.
# All three are removed here; the factory appended below calls asmFunc with the
# import object the host passes, so the ESM `env` binding is never needed.
RC=0
awk '
  /^import [^;]*;$/ { next }
  /^var retasmFunc = asmFunc\(\{$/ { skip = 1; found = 1; next }
  skip == 1 { if ($0 == "});") { skip = 0 } ; next }
  /^export var [A-Za-z0-9_$]+ = retasmFunc\.[A-Za-z0-9_$]+;$/ { next }
  { print }
  END { if (skip == 1) { exit 3 } ; if (found != 1) { exit 4 } }
' "$TMP/raw.js" > "$TMP/sidecar.js" || RC=$?
case "$RC" in
  0) ;;
  3) die "the wasm2js output opens a \`var retasmFunc = asmFunc({\` block that it never closes — the adapter does not understand this wasm2js form" 1 ;;
  4) die "the wasm2js output has no \`var retasmFunc = asmFunc({\` line — the adapter expects binaryen's ES-module form (wasm2js without --emscripten)" 1 ;;
  *) die "the ESM -> CJS conversion failed (awk exit $RC)" 1 ;;
esac

# ---- the adapter: the two conventions, and the original export names ----------
{
  printf '\n'
  cat <<'JS'
// --- appended by tools/wasm/wasm-fallback.sh (the sidecar contract) ----------
// THE TWO CONVENTIONS.  WebAssembly's JS API carries an i64 as ONE BigInt;
// wasm2js carries it as TWO i32 words (low, high) and reads the high word of a
// RESULT back out of `env.getTempRet0()` after the call returned the low one.
// The generated host (Mid/Js/Emit.elm: $wasmEnv, $bnd) is written against the
// BigInt convention on both sides, so every export and every import is converted
// here, using the parameter/result types this script read out of the module's own
// type section — not a guess.  An unsplit i64 is a silent wrong answer: the
// runtime's f64 bits (`__unbox_float`) almost always have a non-zero high word.
//
// wasm2js also MANGLES an export name that is not a JS identifier (every
// character outside [A-Za-z0-9] -> `_`), so each ORIGINAL name is re-keyed onto
// its mangled key: `$wasmExportSig = [original, mangled key, params, result]`.
var $wasmTempRet0 = 0;

function $wasmParamList($sig) {
  return $sig === "" ? [] : $sig.split(" ");
}

function $wasmJoin($args, $params) {
  var $a = [];
  var $i = 0;
  for (var $p = 0; $p < $params.length; $p = $p + 1) {
    if ($params[$p] === "i64") {
      $a.push(BigInt.asIntN(64, (BigInt($args[$i + 1] | 0) << 32n) | BigInt($args[$i] >>> 0)));
      $i = $i + 2;
    } else {
      $a.push($args[$i]);
      $i = $i + 1;
    }
  }
  return $a;
}

function $wasmSplit($args, $params) {
  var $a = [];
  for (var $p = 0; $p < $params.length; $p = $p + 1) {
    if ($params[$p] === "i64") {
      var $b = typeof $args[$p] === "bigint" ? $args[$p] : BigInt($args[$p]);
      $a.push(Number(BigInt.asIntN(32, $b)));
      $a.push(Number(BigInt.asIntN(32, $b >> 32n)));
    } else {
      $a.push(Number($args[$p]));
    }
  }
  return $a;
}

function $wasmTake($r, $result) {
  if ($result !== "i64") { return $r; }
  return BigInt.asIntN(64, (BigInt($wasmTempRet0) << 32n) | BigInt($r >>> 0));
}
JS
  printf '\nvar $wasmImportSig = [\n'
  while IFS='|' read -r name _tidx txt; do
    [ -n "$name" ] || continue
    ps="$(params_of "$txt")"
    rs="$(result_of "$txt")"
    printf '  ["%s", "%s", "%s"],\n' "$name" "$ps" "$rs"
  done < "$IMPORTS_TSV"
  printf '];\n\nvar $wasmExportSig = [\n'
  while IFS='|' read -r orig mangled ps rs; do
    [ -n "$orig" ] || continue
    printf '  ["%s", "%s", "%s", "%s"],\n' "$orig" "$mangled" "$ps" "$rs"
  done < "$EXPORTS_TSV"
  printf '];\n'
  cat <<'JS'

module.exports = function ($imports) {
  var $env = {};
  var $k;
  for ($k in $imports.env) { $env[$k] = $imports.env[$k]; }
  $env.setTempRet0 = function ($v) { $wasmTempRet0 = $v | 0; };
  $env.getTempRet0 = function () { return $wasmTempRet0; };
  $wasmImportSig.forEach(function ($spec) {
    var $host = $env[$spec[0]];
    if (typeof $host !== "function") { return; }
    var $params = $wasmParamList($spec[1]);
    $env[$spec[0]] = function () {
      var $r = $host.apply(null, $wasmJoin(arguments, $params));
      if ($spec[2] !== "i64") { return $r; }
      var $b = BigInt($r);
      $wasmTempRet0 = Number(BigInt.asIntN(32, $b >> 32n));
      return Number(BigInt.asIntN(32, $b));
    };
  });
  var $ex = asmFunc({ env: $env });
  var $out = {};
  $wasmExportSig.forEach(function ($spec) {
    var $fn = $ex[$spec[1]];
    if (typeof $fn !== "function") { return; }
    var $params = $wasmParamList($spec[2]);
    var $wrapped = function () {
      return $wasmTake($fn.apply(null, $wasmSplit(arguments, $params)), $spec[3]);
    };
    $out[$spec[1]] = $wrapped;
    $out[$spec[0]] = $wrapped;
  });
  if ($ex.memory !== undefined) { $out.memory = $ex.memory; }
  return $out;
};
JS
} >> "$TMP/sidecar.js"

node --check "$TMP/sidecar.js" >/dev/null 2>&1 \
  || die "the generated sidecar does not parse as JavaScript (this is a bug in tools/wasm/wasm-fallback.sh)" 1

mv "$TMP/sidecar.js" "$OUT"
printf 'wasm-fallback: %s — the no-WebAssembly sidecar for %s\n' "$OUT" "${ARTIFACT:-$IN}"
