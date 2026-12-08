#!/usr/bin/env bash
# osier-corpus-ssa.sh — the QBE-emit corpus byte-identity baseline (P7,
# handoff osier-evidence).  The SUCCESSOR of tools/osier-corpus-baseline.sha256
# (149 CSEXP artifacts, a ZINC-output anchor that dies with the csexp format).
#
# WHAT IT PINS.  For every group the LANGUAGE GATE registers (the gate's own
# manifest, ELM_GATE_MANIFEST_ONLY=1, now carries each group's native ENTRY),
# compile the group's sources through the QBE backend
#
#     QBE_ENTRY=<Mod>.<fn> node run.js <sources...> <out>.ssa
#
# and sha256 the emitted .ssa — or its "err ..." payload: a group that must
# FAIL to compile (the gate's compile_error rows) has its error bytes pinned.  A moved hash is either a bug or
# a DELIBERATE re-freeze (--freeze, with the reason recorded in the commit —
# the 8da6fd7 discipline).
#
# WHY THE .ssa TEXT AND NOT THE NATIVE BINARIES' OUTPUTS.  (a) It is the
# direct analogue of the old anchor: the COMPILER'S OWN OUTPUT BYTES, so
# lowering drift is caught at emit time, independent of qbe/cc and of the
# runtime; (b) the binaries' BEHAVIOUR is already pinned by the gate's
# expected/*.txt on the native rows — pinning it twice would measure the same
# thing once more, not something new; (c) the .ssa is deterministic (the
# qbe-selfhost determinism oracle) and target-neutral.  What this baseline
# CANNOT see that the old one could, stated plainly:
#   * it pins the ENTRY-REACHABLE defun graph per group, not the whole
#     serialized bundle — a change to code unreachable from every group's
#     entry moves nothing (across 149 groups the reachable set is nearly all
#     of it, but "nearly" is the honest word);
#   * it says nothing about any other backend (there is none since P8).
#
# COST: one node process per group (the QBE path re-typechecks the corpus per
# group), MEASURED ~0.4-0.9 s each; -P OSIER_CORPUS_J (default 8) parallel.
##
# WIDTH (OSIER_CORPUS_WIDTH=64|32).  A width is not a knob on one baseline, it
# SELECTS a baseline file: 64 (the default) is tools/osier-corpus-baseline.ssa.sha256,
# the dev-loop oracle; 32 is the PARALLEL tools/osier-corpus-baseline-w32.ssa.sha256
# (its own .reasons), the byte oracle for runtime-side landings at the 4-byte
# word.  Every emit runs under QBE_WORDWIDTH=<width>, and neither file can be
# blessed from the other width.
#
# Usage (from the repo root):
#   tools/osier-corpus-ssa.sh             # check mode: diff vs the baseline
#   tools/osier-corpus-ssa.sh --freeze    # (re)write tools/osier-corpus-baseline.ssa.sha256
#   OSIER_CORPUS_WIDTH=32 tools/osier-corpus-ssa.sh --freeze
#                                         # (re)write the w32 baseline instead
#   tools/osier-corpus-ssa.sh --freeze --allow-midcval-stale
#                                         # freeze although the midcval canary
#                                         # disagrees (see THE MIDCVAL CANARY)
#
# THE MIDCVAL CANARY (the freeze door's own staleness check).  The frame-contract
# phase runs only inside tests/elm-fixtures/run-elm-gate.sh, so a landing that
# re-freezes the corpus WITHOUT running the gate used to move
# tools/midcval/gate-baseline.tsv silently (w754 named the recurrence, after
# 1019daa): the next gate run then reds on a baseline nobody meant to move.  A
# --freeze is the moment the emit was blessed, so it is also the moment to ask
# the validator whether the frozen baseline still describes it — ONE artifact
# (dictbasic) emitted the way the GATE emits its own (a one-group
# `run.js --batch`; MEASURED byte-identical to this script's per-group shape),
# swept through the same gate-sweep.sh the gate runs.  SILENT on agreement;
# LOUD — and the freeze REFUSED, before any baseline is written — on a
# disagreement; loud (but not refused) when the canary cannot run at all,
# because a check that silently does not run is the hole this closes.  THE
# CANARY EMITS AT THE GATE'S WIDTH (the default): gate-baseline.tsv is frozen
# from the gate's own QBE batch, so a w32 corpus freeze does not stale it.
#
# THE FAST PATH (opt-in): OSIER_CORPUS_VIA_RUNNER=1 runs the same 199 checks
# through tools/test-runner/runner.js against the runner's OWN content-keyed
# artifact cache, which nothing but runner.js fills — the fixture gate writes
# its artifacts into a fresh mktemp dir per run and has no cache at all — so a
# warm cache turns the whole check into seconds instead of one node process per
# group.  It prints the same verdict line, LAST, so `| tail -1` is unchanged.  A
# --freeze through the runner needs OSIER_CORPUS_REASON (the reason is
# recorded).  Without the env var this script behaves byte for byte as before.
#
# Exit: 0 = byte-identical (or frozen); 1 = DIFFERS (or a compile produced no
# output at all — that is a failure, not a hash); 2 = tooling/prerequisite.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

GATE="$ROOT/tests/elm-fixtures/run-elm-gate.sh"
J="${OSIER_CORPUS_J:-8}"
WIDTH="${OSIER_CORPUS_WIDTH:-64}"
case "$WIDTH" in
  32) BASELINE="$ROOT/tools/osier-corpus-baseline-w32.ssa.sha256" ;;
  64) BASELINE="$ROOT/tools/osier-corpus-baseline.ssa.sha256" ;;
  *)  echo "osier-corpus-ssa: OSIER_CORPUS_WIDTH='$WIDTH' is not a word width (expected 32 or 64)" >&2
      exit 2 ;;
esac
MODE=check
ALLOW_MIDCVAL_STALE=0
for _a in "$@"; do
  case "$_a" in
    --freeze) MODE=freeze ;;
    --allow-midcval-stale) ALLOW_MIDCVAL_STALE=1 ;;
    *) echo "osier-corpus-ssa: unknown argument '$_a'" >&2; exit 2 ;;
  esac
done
if [ "$MODE" != freeze ] && [ "$ALLOW_MIDCVAL_STALE" = 1 ]; then
  echo "osier-corpus-ssa: --allow-midcval-stale is a --freeze flag (the canary runs only on a freeze)" >&2
  exit 2
fi

command -v node >/dev/null 2>&1 || { echo "osier-corpus-ssa: node not found" >&2; exit 2; }
command -v jq   >/dev/null 2>&1 || { echo "osier-corpus-ssa: jq not found" >&2; exit 2; }
[ -f "$ROOT/osier-compiler/compiler.js" ] || {
  echo "osier-corpus-ssa: osier-compiler/compiler.js missing (run build.sh)" >&2; exit 2; }

# ---- the midcval canary (see THE MIDCVAL CANARY in the header) ----
# $1 = the gate's manifest (optional; built here when empty/absent), $2 = 1 to
# let a disagreement through as a warning.  Returns 1 only when it REFUSES, and
# it always runs BEFORE the freeze writes a baseline, so a refusal leaves both
# baselines exactly as they were.
midcval_canary() { # $1 = manifest (may be ""), $2 = 1 to allow a stale baseline
  local m="${1:-}" allow="${2:-0}" d name line srcs entry rc
  local bin="${MIDCVAL_BIN:-$ROOT/lean/.lake/build/bin/midcval}"
  if [ -z "$m" ] || [ ! -f "$m" ]; then
    m="$(ELM_GATE_MANIFEST_ONLY=1 "$GATE" 2>/dev/null)" || m=""
  fi
  if [ -z "$m" ] || [ ! -f "$m" ]; then
    echo "osier-corpus-ssa: WARNING: the midcval canary did NOT run — the gate refused to build its manifest," >&2
    echo "  so tools/midcval/gate-baseline.tsv was NOT compared against this emit." >&2
    return 0
  fi
  if [ ! -x "$bin" ]; then
    echo "osier-corpus-ssa: WARNING: the midcval canary did NOT run — no validator binary at $bin," >&2
    echo "  so tools/midcval/gate-baseline.tsv was NOT compared against this emit.  Build it (cd lean && lake build midcval)." >&2
    return 0
  fi
  line="$(jq -r '.groups[] | [(.output | split("/")[-1] | sub("\\.(csexp|ssa)$"; "")),
                            (.sources | join(" ")), .entry] | join("|")' "$m" \
          | awk -F'|' '$1=="dictbasic"{print; exit}')"
  if [ -z "$line" ]; then
    echo "osier-corpus-ssa: WARNING: the midcval canary did NOT run — the gate's manifest has no 'dictbasic' group" >&2
    return 0
  fi
  IFS='|' read -r name srcs entry <<< "$line"
  d="$(mktemp -d "${TMPDIR:-/tmp}/osier-midcval-canary.XXXXXX")" || {
    echo "osier-corpus-ssa: WARNING: the midcval canary did NOT run (mktemp failed)" >&2
    return 0; }
  # THE GATE'S OWN EMIT SHAPE (a one-group --batch), at the gate's width: the
  # baseline was frozen from the gate's QBE batch, and this script's per-group
  # shape is byte-identical (MEASURED, sha256 18daf7c6… for dictbasic on both).
  jq -n --arg out "$d/$name.ssa" --arg entry "$entry" \
        --argjson srcs "$(printf '%s\n' $srcs | jq -R . | jq -s .)" \
        '{groups:[{sources:$srcs, output:$out, entry:$entry}]}' > "$d/manifest.json" || {
    echo "osier-corpus-ssa: WARNING: the midcval canary did NOT run (could not write its one-group manifest)" >&2
    rm -rf "$d"; return 0; }
  if ! ( cd "$ROOT/osier-compiler" && env -u QBE_WORDWIDTH -u OSIER_CORPUS_WIDTH \
           node run.js --batch "$d/manifest.json" --jobs 1 ) > "$d/emit.log" 2>&1 \
     || [ ! -s "$d/$name.ssa" ]; then
    echo "osier-corpus-ssa: WARNING: the midcval canary did NOT run — its emit of $name failed:" >&2
    tail -n 3 "$d/emit.log" | sed 's/^/  /' >&2
    rm -rf "$d"; return 0
  fi
  printf '%s\n' "$d/$name.ssa" > "$d/list.txt"
  MIDCVAL_BIN="$bin" bash "$ROOT/tools/midcval/gate-sweep.sh" \
      --list "$d/list.txt" --jobs 1 --no-fixtures > "$d/sweep.txt" 2>&1
  rc=$?
  if [ "$rc" -eq 0 ]; then rm -rf "$d"; return 0; fi
  if [ "$rc" -ne 1 ]; then
    echo "osier-corpus-ssa: WARNING: the midcval canary could not judge $name (gate-sweep exit $rc):" >&2
    head -n 12 "$d/sweep.txt" | sed 's/^/  /' >&2
    rm -rf "$d"; return 0
  fi
  if [ "$allow" = 1 ]; then
    echo "osier-corpus-ssa: WARNING: the midcval canary DISAGREES — this emit moves $name off tools/midcval/gate-baseline.tsv (allowed by --allow-midcval-stale):" >&2
  else
    echo "osier-corpus-ssa: REFUSED: the midcval canary DISAGREES — this emit moves $name off tools/midcval/gate-baseline.tsv, so this freeze would silently stale it (re-run with --allow-midcval-stale to freeze anyway):" >&2
  fi
  head -n 12 "$d/sweep.txt" | sed 's/^/  /' >&2
  echo "  the baseline is re-frozen from the GATE's whole artifact set, not one row: ELM_GATE_MANIFEST_ONLY=1 tests/elm-fixtures/run-elm-gate.sh," >&2
  echo "  node run.js --batch on that manifest, then tools/midcval/gate-sweep.sh --freeze --list <that set> (tools/midcval/README.md's gate phase)." >&2
  rm -rf "$d"
  [ "$allow" = 1 ] && return 0
  return 1
}

# ---- the runner's fast path (opt-in) ----
# The runner builds the same plan from this gate's manifest (ELM_GATE_MANIFEST_ONLY=1)
# and checks each baseline entry against the content-keyed artifact cache, so an
# artifact the gate already compiled is a VERIFIED hit (every input the compile
# measured is re-hashed) instead of a second compile.  Opt-in: a caller that has
# not adopted the runner keeps this script's own path, byte for byte.
#
# The four OSIER_CORPUS_* variables are THIS script's, but the runner hashes
# every OSIER_* knob into a unit's key (an unkeyed knob is a stale hit waiting
# to happen), so leaving them set would key the corpus under a name no earlier
# run used and every unit would MISS.  They are unset for the runner, and only
# they — any OTHER ambient knob still reaches the key, as it must.  The width
# still reaches it: it is passed to the runner's own --corpus-width, which is
# what sets QBE_WORDWIDTH and keys the width half of the unit.
if [ "${OSIER_CORPUS_VIA_RUNNER:-0}" = "1" ]; then
  if [ "$MODE" = freeze ]; then
    [ -n "${OSIER_CORPUS_REASON:-}" ] || {
      echo "osier-corpus-ssa: a --freeze via the runner needs OSIER_CORPUS_REASON (the reason is recorded)" >&2
      exit 2; }
    # THE CANARY BEFORE THE WRITE (the runner rewrites the baseline itself, so a
    # refusal after it would leave the freeze half-applied).
    midcval_canary "" "$ALLOW_MIDCVAL_STALE" || exit 1
    exec env -u OSIER_CORPUS_VIA_RUNNER -u OSIER_CORPUS_REASON -u OSIER_CORPUS_J -u OSIER_CORPUS_WIDTH \
      node "$ROOT/tools/test-runner/runner.js" --corpus --update \
      --corpus-width "$WIDTH" --baseline "$BASELINE" \
      --reason "$OSIER_CORPUS_REASON" --jobs "$J"
  fi
  exec env -u OSIER_CORPUS_VIA_RUNNER -u OSIER_CORPUS_REASON -u OSIER_CORPUS_J -u OSIER_CORPUS_WIDTH \
    node "$ROOT/tools/test-runner/runner.js" --corpus --jobs "$J" \
    --corpus-width "$WIDTH" --baseline "$BASELINE"
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/osier-corpus-ssa.XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

# ---- the groups + entries, from the GATE's own registry ----
MANIFEST="$(ELM_GATE_MANIFEST_ONLY=1 "$GATE" 2>/dev/null)" || {
  echo "osier-corpus-ssa: the gate refused to build its manifest" >&2; exit 2; }
[ -n "$MANIFEST" ] && [ -f "$MANIFEST" ] || {
  echo "osier-corpus-ssa: no manifest path from the gate" >&2; exit 2; }

# One plan line per group: <name>|<src1 elm> <src2 elm> ...|<entry>
# (the output file the manifest names is IGNORED — every .ssa goes to scratch,
# so nothing can clobber a committed artifact; see the stage-4 lesson).
#
# THE PLAN IS DEDUPED BY NAME: the gate can register the same output twice
# (sub.elm is registered twice today), and under -P the two identical emissions
# of one name write the SAME scratch path concurrently — MEASURED (2026-11-22,
# U-P1's gate runs): two of five corpus runs died with "sub produced NO output"
# when the duplicate emissions collided.  Both emissions are of the same group
# (identical bytes either way), so dropping the duplicate changes no artifact —
# it only stops two writers racing on one file.  The dedup key is the NAME
# (awk -F'|' below): a name registered under DIFFERENT entries (the 12
# `run defuncv` rows, measured 2026-11-26) emits DIFFERENT bytes per entry, and
# without -F'|' the whole line is $1 so nothing dedupes and the parallel
# emissions race — the artifact's hash becomes run-dependent.  First
# registration wins.  For anyone reproducing an
# enumeration: the raw manifest still holds 160 registrations over 159 unique
# names; counting registrations is not counting artifacts.
jq -r '.groups[] | [(.output | split("/")[-1] | sub("\\.(csexp|ssa)$"; "")),
                   (.sources | join(" ")), .entry] | join("|")' \
  "$MANIFEST" | awk -F'|' '!seen[$1]++' > "$WORK/plan.tsv"
[ -s "$WORK/plan.tsv" ] || { echo "osier-corpus-ssa: empty plan" >&2; exit 2; }

# ---- one QBE emit per group, in parallel ----
cat > "$WORK/one.sh" <<'EOJ'
#!/usr/bin/env bash
# $1 = "<name>|<src...>|<entry>" -> $2/<name>.ssa (+ .ssa.log on failure)
# $3 = the word width (32|64): 32 exports QBE_WORDWIDTH=32 into the emit, and
# 64 leaves the environment alone (run.js's own default, so the w64 path is
# byte for byte what it was before the width knob existed).
IFS='|' read -r name srcs entry <<< "$1"
[ "${3:-64}" = 32 ] && export QBE_WORDWIDTH=32
out="$2/$name.ssa"
if ! ( cd "$OSIER_ROOT/osier-compiler" &&
       QBE=1 QBE_ENTRY="$entry" node run.js $srcs "$out" ) > "$out.log" 2>&1; then
  : # run.js exits 0 on a compile error and writes the payload — a NONZERO
    # exit is the driver failing; the emptiness check below catches both.
fi
# An empty file is a FAILURE, not a hash: hash-of-empty would silently pin
# "the compiler wrote nothing".
[ -s "$out" ] || { echo "osier-corpus-ssa: $name produced NO output (see $out.log)" >&2; exit 1; }
EOJ
chmod +x "$WORK/one.sh"

mkdir -p "$WORK/ssa"
rc=0
while IFS= read -r line; do
  [ -n "$line" ] || continue
  printf '%s\0' "$line"
done < "$WORK/plan.tsv" \
  | OSIER_ROOT="$ROOT" xargs -0 -r -P "$J" -I{} "$WORK/one.sh" "{}" "$WORK/ssa" "$WIDTH" || rc=1
[ "$rc" -eq 0 ] || { echo "osier-corpus-ssa: one or more groups failed to emit" >&2; exit 1; }

n_emitted="$(ls "$WORK/ssa"/*.ssa | wc -l | tr -d ' ')"

# ---- hash + compare / freeze ----
(cd "$WORK/ssa" && for f in *.ssa; do sha256sum "$f"; done) | sort -k2 > "$WORK/current.sha"

if [ "$MODE" = freeze ]; then
  # THE CANARY BEFORE THE WRITE: this emission moved nothing (or did), and the
  # midcval baseline describes the same emit — a disagreement means the freeze
  # would stale it, so the freeze is refused before a byte is written.
  midcval_canary "$MANIFEST" "$ALLOW_MIDCVAL_STALE" || exit 1
  sort -k2 > "$BASELINE" < "$WORK/current.sha"
  echo "osier-corpus-ssa: FROZE $n_emitted .ssa hashes into $BASELINE"
  echo "  (a later re-freeze is a COMMIT that says why — the 8da6fd7 discipline)"
  echo "  (node tools/test-runner/runner.js --corpus --update --reason \"<why>\" records the why)"
  exit 0
fi

[ -f "$BASELINE" ] || {
  echo "osier-corpus-ssa: baseline missing: $BASELINE (freeze it first: --freeze)" >&2
  exit 2
}
n_base="$(wc -l < "$BASELINE" | tr -d ' ')"
sort -k2 "$BASELINE" > "$WORK/baseline.sha"
if diff -u "$WORK/baseline.sha" "$WORK/current.sha" > "$WORK/diff"; then
  echo "corpus .ssa: BYTE-IDENTICAL ($n_emitted artifacts = $n_base baseline entries)"
else
  echo "corpus .ssa: DIFFERS ($n_emitted artifacts vs $n_base baseline entries)"
  sed 's/^/    /' "$WORK/diff"
  echo "  a moved hash is a bug or a deliberate change: if deliberate, re-freeze"
  echo "  with tools/osier-corpus-ssa.sh --freeze and say why in the commit."
  exit 1
fi
