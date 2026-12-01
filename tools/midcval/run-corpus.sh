#!/usr/bin/env bash
# midcval/run-corpus.sh — run the Lean frame-contract validator (midcval) over
# the WHOLE QBE-emit corpus and over the bootstrap seed, and print the
# per-invariant table an operator reads.  The harness half of the midcval unit
# (plan S6, handoff-midc-validator-plan §3); the validator itself is
# `lake exe midcval <file.ssa>` and is built by a separate unit.
#
# WHAT IT DOES
#   1. EMIT   the corpus into a KEPT directory, exactly as
#             tools/osier-corpus-ssa.sh does (its plan.tsv + one.sh loop is
#             copied, NOT modified: that script rm -rf's its own work dir).
#   2. ORACLE sha256 every emitted .ssa against
#             tools/osier-corpus-baseline.ssa.sha256 and print
#             `BASELINE: N of 196 match`.  A mismatch is a HARNESS failure
#             (exit 2): the emit loop or the compiler moved, which is not a
#             validator finding.  --no-baseline SKIPS the comparison and the
#             run's own `current.sha256` is still written: the frozen oracle is
#             the COMPILER's regression check, and a validator run reads a
#             CURRENT emit, so a stale oracle is not a reason to refuse one.
#   3. CHECK  the validator on every IL `.ssa`, then (unless --no-seed) on
#             tools/bootstrap/compiler.ssa, capturing stdout per artifact.
#             THE SEED IS UNTRACKED SINCE 065d34b (it is gitignored, 68 MB), so
#             a fresh tree has none: the seed step then SKIPS with a notice
#             instead of exiting 2, because "the seed is not in this tree" is
#             not a corpus verdict and every seed number on record was measured
#             on the last TRACKED seed.  --require-seed turns the absence back
#             into a harness failure (exit 2) for a run that must have it.
#             NOT every artifact is IL: the gate's compile_error rows emit the
#             compiler's `err ...` payload and the baseline pins those bytes
#             too (MEASURED: 45 of 196).  Those are tallied NON-IL and never
#             handed to the validator — they have no frame to check, and a
#             validator that REFUSED them (exit 2) would make every corpus run
#             a harness failure instead of a measurement.
#   4. REPORT one table (per invariant R1/R2/R3/R5/R6/R7: corpus count, seed
#             count), the PASS/FAIL/REFUSED tallies and the wall times, with
#             every violation line written to <kept-dir>/midcval-report.txt.
#
# EXIT: 0 = every artifact PASS; 1 = at least one violation; 2 = HARNESS
# failure (missing tool, baseline mismatch, a REFUSED or malformed validator
# report, validator absent).  The counts are the product, so this script never
# `set -e`s its way around a non-zero from the validator.
#
# THE VALIDATOR'S REPORT CONTRACT (what this script parses — the harness and
# the validator are written in parallel, so it is stated here and in README.md):
#   * one VIOLATION line per violation:  R<k> <defun> <block> <instr> <temp-or-slot> <live>
#   * one SUMMARY line per invariant:    R<k> <count>          (two fields)
#   * last line:                         PASS | FAIL <n> | REFUSED <reason>
#     and the exit code must agree with it (0/1/2).  A validator whose exit
#     code and last line disagree is MALFORMED = harness failure, not a
#     violation report — that is what makes a broken binary (e.g. /bin/false)
#     exit 2 instead of silently counting as a corpus-wide FAIL.
#   * `FAIL <n>` must EQUAL the sum of the per-invariant counts.  A
#     disagreement is MALFORMED (exit 2), so a report shape this parser does
#     not recognise is LOUD instead of a silently zeroed table.
#   The summary line wins over counting violation lines when both are present;
#   without it the violation lines are counted.
#   CLASSIFICATION by the first two fields (a first field that is not
#   `R<digits>…` is not part of the contract and is ignored):
#     `R<k> <count>`            exactly two fields, numeric  -> SUMMARY
#     `R<k> <name> …`           second field NOT numeric     -> VIOLATION of R<k>
#     `R<k><letter> <name> …`   a sub-id (R1a, R1b)          -> VIOLATION of R<k>
#     `R7w <n>`                 unit 2's warning count       -> a WARNING tally
#                               that never affects the exit code (R7 is a
#                               warning invariant, not a violation)
#     anything else             (unit 1's unconditional `R7 <n> warning(s)`,
#                               its combined `R1a n  R1b n  R2 n …` line, a
#                               bare `R<k>`)                 -> neither: ignored,
#                               never counted as a violation.
#
# ENV: OSIER_ROOT=<main checkout> (the compiler + the seed live there; a fresh
#      worktree has no compiler.js and must set this), MIDCVAL_BIN=<validator>,
#      MIDCVAL_KEEP_DIR (default /tmp/midcval-corpus), OSIER_CORPUS_J (default 8).
#
# Usage (from the repo root):
#   tools/midcval/run-corpus.sh                  # emit + baseline + validate
#   tools/midcval/run-corpus.sh --emit-only      # emit + baseline, no validator
#   tools/midcval/run-corpus.sh --validate-only  # reuse MIDCVAL_KEEP_DIR
#   tools/midcval/run-corpus.sh --no-seed        # skip the 68 MB seed
#   tools/midcval/run-corpus.sh --require-seed   # a missing seed is exit 2
#   tools/midcval/run-corpus.sh --no-baseline    # do not require the frozen oracle
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"

OSIER_ROOT="${OSIER_ROOT:-$ROOT}"
KEEP="${MIDCVAL_KEEP_DIR:-/tmp/midcval-corpus}"
BASELINE="$ROOT/tools/osier-corpus-baseline.ssa.sha256"
SEED="$ROOT/tools/bootstrap/compiler.ssa"
GATE="$ROOT/tests/elm-fixtures/run-elm-gate.sh"
J="${OSIER_CORPUS_J:-8}"

DO_EMIT=1
DO_VALIDATE=1
DO_SEED=1
DO_BASELINE=1
REQUIRE_SEED=0
SEED_NOTE=""
while [ $# -gt 0 ]; do
  case "$1" in
    --emit-only)     DO_VALIDATE=0 ;;
    --validate-only) DO_EMIT=0 ;;
    --no-seed)       DO_SEED=0; SEED_NOTE="  (skipped: --no-seed)" ;;
    --require-seed)  REQUIRE_SEED=1 ;;
    --no-baseline)   DO_BASELINE=0 ;;
    -h|--help)       sed -n '2,80p' "$0"; exit 0 ;;
    *) echo "midcval/run-corpus.sh: unknown argument: $1 (see --help)" >&2; exit 2 ;;
  esac
  shift
done

die() { echo "midcval/run-corpus.sh: $*" >&2; exit 2; }

case "$KEEP" in ""|/) die "refusing to use '$KEEP' as the kept directory" ;; esac

now_ms() { date +%s%3N; }
secs() { awk -v a="$1" -v b="$2" 'BEGIN { printf "%.1f", (b - a) / 1000 }'; }

# ---------------------------------------------------------------- prerequisites
command -v sha256sum >/dev/null 2>&1 || die "sha256sum not found"
if [ "$DO_EMIT" -eq 1 ]; then
  command -v node >/dev/null 2>&1 || die "node not found"
  command -v jq   >/dev/null 2>&1 || die "jq not found"
  [ -f "$OSIER_ROOT/osier-compiler/compiler.js" ] || \
    die "osier-compiler/compiler.js missing under OSIER_ROOT=$OSIER_ROOT (run build.sh there, or set OSIER_ROOT to the main checkout)"
  [ -f "$OSIER_ROOT/osier-compiler/run.js" ] || \
    die "osier-compiler/run.js missing under OSIER_ROOT=$OSIER_ROOT"
  [ -x "$GATE" ] || die "the language gate is not executable: $GATE"
fi
if [ "$DO_BASELINE" -eq 1 ]; then
  [ -f "$BASELINE" ] || die "baseline missing: $BASELINE"
fi

# ------------------------------------------------------------ the validator
# MIDCVAL_BIN wins; then the built binary; then the interpreter fallback.  The
# binary is preferred because `lake env lean --run` re-elaborates the library
# on EVERY invocation (fine for one artifact, ruinous over 196 + the seed).
VAL_KIND=""
VAL=""
resolve_validator() {
  if [ -n "${MIDCVAL_BIN:-}" ]; then
    VAL="$MIDCVAL_BIN"; VAL_KIND=bin
    [ -x "$VAL" ] || die "MIDCVAL_BIN is not executable: $VAL"
    return
  fi
  if [ -x "$ROOT/lean/.lake/build/bin/midcval" ]; then
    VAL="$ROOT/lean/.lake/build/bin/midcval"; VAL_KIND=bin
    return
  fi
  if [ -f "$ROOT/lean/Midcval/Main.lean" ]; then
    # lake lives at ~/.elan/bin, which is not on PATH in a non-login shell.
    VAL="Midcval/Main.lean"; VAL_KIND=lake
    return
  fi
  die "no validator: build the validator first: cd lean && lake build (or set MIDCVAL_BIN)"
}
run_validator() { # $1 = .ssa path
  case "$VAL_KIND" in
    bin)  "$VAL" "$1" ;;
    lake) ( cd "$ROOT/lean" && PATH="$HOME/.elan/bin:$PATH" lake env lean --run "$VAL" "$1" ) ;;
  esac
}

# ------------------------------------------------------------------- emit
EMIT_MS=0
BASE_MS=0
if [ "$DO_EMIT" -eq 1 ]; then
  t0=$(now_ms)

  # The gate's own registry, with CDIR pointed at the checkout that HAS
  # compiler.js: in a fresh worktree the gate would refuse ($CDIR/compiler.js
  # missing) even though the manifest is built from the registry alone.
  # It is run from $ROOT in a subshell, as tools/osier-corpus-ssa.sh:42 does:
  # the gate's cwd guard (run-elm-gate.sh:115) is unconditional, and its
  # message is the only thing that says so — so its stderr is NOT discarded.
  MANIFEST="$( cd "$ROOT" && ELM_GATE_MANIFEST_ONLY=1 "$GATE" "$OSIER_ROOT/osier-compiler" )" || \
    die "the gate refused to build its manifest (see the gate's message above)"
  [ -n "$MANIFEST" ] && [ -f "$MANIFEST" ] || die "no manifest path from the gate"

  # Nothing is deleted until the manifest is in hand: a run that fails at the
  # gate must not destroy the previous kept corpus (MEASURED — it did).
  rm -rf "$KEEP/ssa" "$KEEP/logs"
  mkdir -p "$KEEP/ssa" "$KEEP/logs" || die "cannot create $KEEP"

  # <name>|<srcs>|<entry>, DEDUPED BY NAME: the manifest holds registrations
  # for 196 unique output names, and a name can be registered MANY times under
  # DIFFERENT entries (the 13/12/9 `affinev`/`defuncv`/`affince` rows), which
  # emit DIFFERENT bytes.  Under -P those emissions write the SAME path
  # concurrently, so the kept artifact's hash is whichever writer finished last
  # — MEASURED here (W500): without the -F'|' the plan kept 227 lines over 196
  # names, and the defuncv/affince/affinev artifacts came out 3-of-196 away
  # from the frozen baseline on one run and 196/196 on another.  The dedup key
  # is the NAME, first registration wins, exactly as tools/osier-corpus-ssa.sh
  # states it (its line 84 has had the -F'|' since that measurement; this script
  # was missing it, which is the flakiness, not a slow emit).
  jq -r '.groups[] | [(.output | split("/")[-1] | sub("\\.(csexp|ssa)$"; "")),
                     (.sources | join(" ")), .entry] | join("|")' \
    "$MANIFEST" | awk -F'|' '!seen[$1]++' > "$KEEP/plan.tsv"
  # The raw manifest is NOT kept: its per-group "output" is a path inside the
  # gate's own mktemp dir, so it differs between two identical runs and the
  # kept dir would never diff clean.  plan.tsv is the path-stable projection
  # of it (regenerate the raw one with ELM_GATE_MANIFEST_ONLY=1 tests/elm-fixtures/run-elm-gate.sh).
  rm -rf "$(dirname "$MANIFEST")"
  [ -s "$KEEP/plan.tsv" ] || die "empty plan"

  cat > "$KEEP/one.sh" <<'EOJ'
#!/usr/bin/env bash
# $1 = "<name>|<src...>|<entry>" -> $2/<name>.ssa, log in $3/<name>.log
IFS='|' read -r name srcs entry <<< "$1"
out="$2/$name.ssa"
( cd "$OSIER_ROOT/osier-compiler" &&
  QBE=1 QBE_ENTRY="$entry" node run.js $srcs "$out" ) > "$3/$name.log" 2>&1
# run.js exits 0 on a compile error and writes the payload, so the emptiness
# check — not the exit code — is what catches a group that produced nothing.
[ -s "$out" ] || { echo "midcval/run-corpus.sh: $name produced NO output (see $3/$name.log)" >&2; exit 1; }
EOJ
  chmod +x "$KEEP/one.sh"

  rc=0
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    printf '%s\0' "$line"
  done < "$KEEP/plan.tsv" \
    | OSIER_ROOT="$OSIER_ROOT" xargs -0 -r -P "$J" -I{} "$KEEP/one.sh" "{}" "$KEEP/ssa" "$KEEP/logs" || rc=1
  [ "$rc" -eq 0 ] || die "one or more groups failed to emit (logs in $KEEP/logs)"

  EMIT_MS=$(( $(now_ms) - t0 ))
fi

[ -d "$KEEP/ssa" ] || die "no emitted artifacts in $KEEP/ssa (run without --validate-only first)"

# ------------------------------------------------------- the Lean-free oracle
# The run's OWN sha256 file is written either way: it is the run's provenance,
# the record of what the validator was actually handed.  The COMPARISON against
# the frozen baseline is the compiler's regression check, and --no-baseline
# skips it — a validator run reads a CURRENT emit, so a stale oracle is not a
# reason to refuse one, and the skip is never a harness failure.
t0=$(now_ms)
n_cur=$(ls "$KEEP"/ssa/*.ssa 2>/dev/null | wc -l | tr -d ' ')
[ "$n_cur" -gt 0 ] || die "no .ssa in $KEEP/ssa"
( cd "$KEEP/ssa" && for f in *.ssa; do sha256sum "$f"; done ) | sort -k2 > "$KEEP/current.sha256"
if [ "$DO_BASELINE" -eq 1 ]; then
  n_base=$(wc -l < "$BASELINE" | tr -d ' ')
  n_match=$(awk 'NR==FNR { h[$2]=$1; next } ($2 in h) && h[$2]==$1 { n++ } END { print n+0 }' \
              <(sort -k2 "$BASELINE") "$KEEP/current.sha256")
  echo "BASELINE: $n_match of $n_base match"
else
  echo "BASELINE: skipped (--no-baseline) — the validator reads a CURRENT emit; the frozen oracle is the compiler's regression check, not the validator's"
fi
BASE_MS=$(( $(now_ms) - t0 ))
if [ "$DO_BASELINE" -eq 1 ] && { [ "$n_cur" -ne "$n_base" ] || [ "$n_match" -ne "$n_base" ]; }; then
  echo "  the emit loop or the compiler MOVED — this is a harness failure, not a finding:" >&2
  diff -u <(sort -k2 "$BASELINE") "$KEEP/current.sha256" | sed 's/^/    /' >&2
  echo "  ($n_cur artifacts emitted vs $n_base baseline entries)" >&2
  exit 2
fi

if [ "$DO_VALIDATE" -eq 0 ]; then
  echo "EMIT: $n_cur artifacts in $KEEP/ssa, emit $(secs 0 "$EMIT_MS")s, baseline $(secs 0 "$BASE_MS")s"
  echo "(--emit-only: the validator was not run)"
  exit 0
fi

resolve_validator

# ------------------------------------------------------------------ validate
REPORT="$KEEP/midcval-report.txt"
INV="R1 R2 R3 R5 R6 R7"
declare -A C_V=() S_V=()
for k in $INV; do C_V[$k]=0; S_V[$k]=0; done
C_OTHER=0; S_OTHER=0
C_WARN=0; S_WARN=0
N_PASS=0; N_FAIL=0; N_REFUSED=0; N_MALFORMED=0; N_NONIL=0
S_STATUS=""

last_line() { grep -v '^[[:space:]]*$' "$1" 2>/dev/null | tail -n 1; }

# counts <out-file> -> "r1 r2 r3 r5 r6 r7 other warn" (summary line wins, else
# count the violation lines).  The classification is the contract stated at the
# top of this file; the two shapes it must NOT confuse are unit 1's
# unconditional `R7 <n> warning(s)` (a summary-shaped line that is not a
# violation) and unit 1's combined `R1a n  R1b n  R2 n …` counts line (a
# violation-shaped first field that is not a violation).
counts() {
  awk '
    {
      n = split($0, f, " ")
      if (n < 1) next
      # `R7w <n>` also rides INSIDE unit 2 combined counts line
      # (`  R1a 1001  R1b 106  R7w 1 warning(s)`), so it is looked for
      # wherever it appears, not only as the first field.
      for (i = 2; i < n; i++) if (f[i] == "R7w" && f[i+1] ~ /^[0-9]+$/) warn += f[i+1] + 0
      h = f[1]
      if (h !~ /^R[0-9]+[a-z]*$/) next        # not a contract line at all
      base = h
      sub(/[a-z]+$/, "", base)                # R1a -> R1, R7w -> R7
      num2 = (n >= 2 && f[2] ~ /^[0-9]+$/)
      if (base == "R7") {
        # R7 is a WARNING invariant: `R7 <n>`, `R7 <n> warning(s)` (unit 1
        # prints this on EVERY artifact, PASS included) and `R7w <n>` are its
        # COUNT — never a violation, never in the exit code.
        if (num2) warn += f[2] + 0
        else cnt["R7"]++                     # `R7 <defun> …`: a violation line
        next
      }
      if (n == 2 && num2) sum[base] = f[2] + 0            # SUMMARY  R<k> <count>
      else if (n >= 2 && !num2) cnt[base]++               # VIOLATION R<k> <name> …
      # else neither (a bare `R<k>`, a combined `R1a n  R1b n  …` line):
      # ignored here — the FAIL/Σ cross-check in the caller is what makes such
      # a shape loud instead of a silent zero.
    }
    END {
      m = split("R1 R2 R3 R5 R6 R7", inv, " ")
      other = 0
      for (k in cnt) { known = 0; for (i = 1; i <= m; i++) if (inv[i] == k) known = 1; if (!known) other += cnt[k] }
      for (k in sum) { known = 0; for (i = 1; i <= m; i++) if (inv[i] == k) known = 1; if (!known && sum[k] + 0 > 0) other += sum[k] }
      out = ""
      for (i = 1; i <= m; i++) {
        k = inv[i]
        v = (k in sum) ? sum[k] + 0 : ((k in cnt) ? cnt[k] : 0)
        out = out v " "
      }
      print out other, warn + 0
    }' "$1"
}

# A stale per-artifact capture from an earlier run must not survive as
# evidence for a run that did not produce it (--no-seed leaves no seed line).
# The dir is created here, not only in the emit path: --validate-only on a kept
# dir holding ssa/ but no logs/ would otherwise fail every capture redirect and
# report the validator as MALFORMED (MEASURED).
mkdir -p "$KEEP/logs" || die "cannot create $KEEP/logs"
rm -f "$KEEP"/logs/*.midcval.txt

{
  echo "midcval corpus report — $n_cur artifacts + $([ "$DO_SEED" -eq 1 ] && echo "the seed" || echo "no seed")"
  echo "validator: $VAL_KIND ${VAL}"
  echo "kept dir : $KEEP"
  echo
} > "$REPORT"

t_val0=$(now_ms)
for f in "$KEEP"/ssa/*.ssa; do
  name="$(basename "$f" .ssa)"
  out="$KEEP/logs/$name.midcval.txt"
  # NOT every corpus artifact is IL.  A group the gate registers as a
  # compile_error row emits the compiler's `err ...` payload, and the frozen
  # baseline pins those bytes exactly as it pins a .ssa (MEASURED: 45 of the
  # 196 are `err ` payloads).  Such a file has no frame to check, so it is
  # tallied NON-IL and never handed to the validator — a validator that
  # REFUSED it (exit 2, per its contract) would turn every corpus run into a
  # harness failure instead of a measurement.
  if [ "$(head -c 4 "$f")" = "err " ]; then
    N_NONIL=$(( N_NONIL + 1 ))
    printf '%s\n' "$(head -n 1 "$f" | cut -c1-100)" > "$out"
    echo "[NON-IL] $name  exit=-  last=\"(compiler error payload, not IL)\"  first line: $(head -n 1 "$f" | cut -c1-100)" >> "$REPORT"
    continue
  fi
  run_validator "$f" > "$out" 2>&1
  rc=$?
  last="$(last_line "$out")"
  status=""
  case "$rc" in
    0) [ "$last" = "PASS" ] && status=PASS || status=MALFORMED ;;
    1) case "$last" in "FAIL "[0-9]*) status=FAIL ;; *) status=MALFORMED ;; esac ;;
    2) status=REFUSED ;;
    *) status=MALFORMED ;;
  esac
  read -r r1 r2 r3 r5 r6 r7 oth warn < <(counts "$out")
  note=""
  if [ "$status" = FAIL ]; then
    got=$(( r1 + r2 + r3 + r5 + r6 + r7 + oth ))
    if [ "${last#FAIL }" != "$got" ]; then
      note="  COUNT MISMATCH: last line \"$last\" vs table sum $got"
      status=MALFORMED
    fi
  fi
  vals="$r1 $r2 $r3 $r5 $r6 $r7"
  i=1
  for k in $INV; do
    v=$(echo "$vals" | cut -d' ' -f"$i")
    C_V[$k]=$(( ${C_V[$k]} + v ))
    i=$(( i + 1 ))
  done
  C_OTHER=$(( C_OTHER + oth ))
  C_WARN=$(( C_WARN + warn ))
  case "$status" in
    PASS) N_PASS=$(( N_PASS + 1 )) ;;
    FAIL) N_FAIL=$(( N_FAIL + 1 )) ;;
    REFUSED) N_REFUSED=$(( N_REFUSED + 1 )) ;;
    *) N_MALFORMED=$(( N_MALFORMED + 1 )) ;;
  esac
  echo "[$status] $name  exit=$rc  last=\"$last\"  violations: R1=$r1 R2=$r2 R3=$r3 R5=$r5 R6=$r6 R7=$r7$([ "$oth" -gt 0 ] && echo " R?=$oth")$([ "$warn" -gt 0 ] && echo " warn=$warn")$note" >> "$REPORT"
  if [ "$status" = FAIL ] || [ "$oth" -gt 0 ]; then
    grep -E '^(R[0-9]+|FAIL)' "$out" | sed "s/^/    $name: /" >> "$REPORT"
  fi
done
VAL_MS=$(( $(now_ms) - t_val0 ))

SEED_MS=0
if [ "$DO_SEED" -eq 1 ] && [ ! -f "$SEED" ]; then
  # The seed is UNTRACKED since 065d34b (gitignored, 68 MB): a fresh tree has
  # none, and that is not a corpus verdict.  Skip it with a notice and leave the
  # exit code to the corpus; --require-seed makes the absence fatal instead.
  [ "$REQUIRE_SEED" -eq 1 ] && die "the seed is required but absent: $SEED"
  echo "SEED: tools/bootstrap/compiler.ssa absent (untracked since 065d34b) — skipped; --freeze locally to measure a seed"
  S_STATUS="ABSENT"
  SEED_NOTE="  (skipped: the seed is not in this tree)"
  DO_SEED=0
fi
if [ "$DO_SEED" -eq 1 ]; then
  t0=$(now_ms)
  out="$KEEP/logs/SEED.compiler.midcval.txt"
  run_validator "$SEED" > "$out" 2>&1
  rc=$?
  last="$(last_line "$out")"
  case "$rc" in
    0) [ "$last" = "PASS" ] && S_STATUS=PASS || S_STATUS=MALFORMED ;;
    1) case "$last" in "FAIL "[0-9]*) S_STATUS=FAIL ;; *) S_STATUS=MALFORMED ;; esac ;;
    2) S_STATUS=REFUSED ;;
    *) S_STATUS=MALFORMED ;;
  esac
  read -r r1 r2 r3 r5 r6 r7 oth warn < <(counts "$out")
  note=""
  if [ "$S_STATUS" = FAIL ]; then
    got=$(( r1 + r2 + r3 + r5 + r6 + r7 + oth ))
    if [ "${last#FAIL }" != "$got" ]; then
      note="  COUNT MISMATCH: last line \"$last\" vs table sum $got"
      S_STATUS=MALFORMED
    fi
  fi
  vals="$r1 $r2 $r3 $r5 $r6 $r7"
  i=1
  for k in $INV; do
    v=$(echo "$vals" | cut -d' ' -f"$i")
    S_V[$k]=$(( ${S_V[$k]} + v ))
    i=$(( i + 1 ))
  done
  S_OTHER=$oth
  S_WARN=$warn
  SEED_MS=$(( $(now_ms) - t0 ))
  echo "[$S_STATUS] SEED tools/bootstrap/compiler.ssa  exit=$rc  last=\"$last\"  violations: R1=$r1 R2=$r2 R3=$r3 R5=$r5 R6=$r6 R7=$r7$([ "$oth" -gt 0 ] && echo " R?=$oth")$([ "$warn" -gt 0 ] && echo " warn=$warn")$note" >> "$REPORT"
  if [ "$S_STATUS" = FAIL ] || [ "$oth" -gt 0 ]; then
    grep -E '^(R[0-9]+|FAIL)' "$out" | sed "s/^/    SEED: /" >> "$REPORT"
  fi
fi

# ------------------------------------------------------------------- the table
echo
echo "=== midcval corpus run — $n_cur artifacts$([ "$DO_SEED" -eq 1 ] && echo " + seed") ==="
printf '  artifacts : %d   PASS %d  FAIL %d  REFUSED %d  MALFORMED %d  NON-IL %d\n' \
  "$n_cur" "$N_PASS" "$N_FAIL" "$N_REFUSED" "$N_MALFORMED" "$N_NONIL"
printf '  seed      : %s%s\n' "$S_STATUS" "$SEED_NOTE"
echo
printf '  %-4s %10s %10s\n' "inv" "corpus" "seed"
for k in $INV; do
  printf '  %-4s %10d %10s\n' "$k" "${C_V[$k]}" \
    "$([ "$DO_SEED" -eq 1 ] && echo "${S_V[$k]}" || echo "-")"
done
if [ "$C_OTHER" -gt 0 ] || [ "$S_OTHER" -gt 0 ]; then
  printf '  %-4s %10d %10s\n' "R?" "$C_OTHER" "$([ "$DO_SEED" -eq 1 ] && echo "$S_OTHER" || echo "-")"
  echo "  (R? = violation lines naming an invariant outside R1/R2/R3/R5/R6/R7)"
fi
if [ "$C_WARN" -gt 0 ] || [ "$S_WARN" -gt 0 ]; then
  printf '  %-4s %10d %10s\n' "warn" "$C_WARN" "$([ "$DO_SEED" -eq 1 ] && echo "$S_WARN" || echo "-")"
  echo "  (warn = \`R7w\` warning lines: counted, never a violation, never in the exit code)"
fi
echo
printf '  wall: emit %ss  baseline %ss  validate %ss  seed %ss  total %ss\n' \
  "$(secs 0 "$EMIT_MS")" "$(secs 0 "$BASE_MS")" "$(secs 0 "$VAL_MS")" \
  "$(secs 0 "$SEED_MS")" "$(secs 0 "$(( EMIT_MS + BASE_MS + VAL_MS + SEED_MS ))")"
echo "  report: $REPORT"
echo
echo "TRIAGE: violations are findings to triage (validator-bug / emitter-quirk / real) — none are suppressed by this script."

# ---------------------------------------------------------------- exit code
viol=$(( C_V[R1] + C_V[R2] + C_V[R3] + C_V[R5] + C_V[R6] + C_V[R7] + C_OTHER \
       + S_V[R1] + S_V[R2] + S_V[R3] + S_V[R5] + S_V[R6] + S_V[R7] + S_OTHER ))
if [ "$N_REFUSED" -gt 0 ] || [ "$N_MALFORMED" -gt 0 ]; then
  echo "HARNESS: $N_REFUSED artifact(s) REFUSED, $N_MALFORMED malformed — exit 2 (not a corpus verdict)" >&2
  exit 2
fi
case "$S_STATUS" in
  REFUSED|MALFORMED) echo "HARNESS: the seed's report is $S_STATUS — exit 2" >&2; exit 2 ;;
esac
if [ "$N_FAIL" -gt 0 ] || [ "$S_STATUS" = FAIL ] || [ "$viol" -gt 0 ]; then
  exit 1
fi
exit 0
