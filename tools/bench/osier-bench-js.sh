#!/usr/bin/env bash
# osier-bench-js.sh — the SAME bench-suite programs timed on THREE arms:
#
#   native    tools/qbe/qbe-mk.sh <src> <Entry> <outdir>   ->  <outdir>/<base> <Entry>
#   js/wasm   OSIER_BACKEND=js QBE_WORDWIDTH=32 QBE_ENTRY=<Mod>.<fn> node run.js <src> <out>.js
#             node <out>.js
#   fallback  tools/wasm/wasm-fallback.sh <out>.js   ->  <out>.fallback.js
#             OSIER_NO_WASM=1 node <out>.js
#
# WHY THIS EXISTS.  tools/osier-bench.sh times ONE arm (native QBE — the VM
# and AOT backends died with the interpreter at P8).  The js/wasm backend
# (docs/js-backend.md) had a correctness oracle — the gate's 113 `jsrun` +
# 121 `jsfallback` rows — and NO wall-clock number at all: the lane's cost was
# argued from call counts, never measured.  This runner is that instrument.
# It drives the same twelve programs `tools/osier-bench.sh` drives, so a
# native median from either script is the same quantity.
#
# DISCIPLINE (the same rules osier-bench.sh states, plus the one this arm
# needs):
#   * the COMPILE is never inside the timing: every arm builds once, then runs;
#   * RUNS runs per (program, arm) (OSIER_BENCH_RUNS, default 7) and the
#     MEDIAN is kept (OSIER_BENCH_STAT=median, the default here; `best` is
#     accepted so a run can be compared with osier-bench.sh's default);
#   * the arms are ALTERNATED within each round (native, wasm, fallback), so a
#     host-load excursion lands on all three arms instead of on one;
#   * EVERY run must print the SAME bytes, and every arm must agree with the
#     native one: a benchmark whose arms disagree is not a measurement, it is
#     a FAIL (the js arm is a second implementation — a divergence is a bug,
#     and a wrong-but-plausible number measures nothing);
#   * a fixture whose probe run exceeds OSIER_BENCH_TIMEOUT (default 300 s) is
#     NOT MEASURED, named in the output with the probe's wall time and with
#     the arms that were skipped BECAUSE of it — never dropped silently.  The
#     fallback is only probed when the wasm arm completed, because wasm2js is
#     the slower of the two by construction (measured, see docs/js-backend.md);
#   * scratch lives in $TMPDIR (put it on the data volume, not /tmp: a 9 MB
#     sidecar per fixture); the host load average is printed with the table.
#
# WHAT IT REPORTS.  Per program: native median, wasm median, the ratio, the
# fallback median and its ratio, the three artifact sizes, and the wasm
# module's own byte count (the base64 blob inside the artifact).  Then the
# totals and the per-arm COMPILE times, which are the other half of the
# comparison: the native arm pays qbe+cc per fixture, the js arm pays the
# typechecker+lowering+emit.
#
# EXIT: 0 when every probed fixture was measured and every arm agreed; 1 when
# an arm disagreed, a run was nondeterministic, or a build failed.  A timeout
# is a reported non-measurement, not a failure (the numbers are the product;
# a slow fixture is a finding, and the finding is printed).
#
# Usage: tools/bench/osier-bench-js.sh [program-name ...]   (default: all)
# Env:   OSIER_BENCH_RUNS=n        runs per (program, arm)        [7]
#        OSIER_BENCH_STAT=median|best                             [median]
#        OSIER_BENCH_TIMEOUT=s     per-run timeout, seconds       [300]
#        OSIER_BENCH_HEAP_MB=n     native heap, MB                [512]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SUITE="$ROOT/tools/bench/suite"
QBE_MK="$ROOT/tools/qbe/qbe-mk.sh"
RUNJS="$ROOT/osier-compiler/run.js"
FALLBACK="$ROOT/tools/wasm/wasm-fallback.sh"

RUNS="${OSIER_BENCH_RUNS:-7}"
STAT="${OSIER_BENCH_STAT:-median}"
RUN_TIMEOUT="${OSIER_BENCH_TIMEOUT:-300}"
HEAP_MB="${OSIER_BENCH_HEAP_MB:-512}"

case "$STAT" in median|best) ;; *) echo "osier-bench-js: OSIER_BENCH_STAT must be median|best (got '$STAT')" >&2; exit 2 ;; esac
case "$RUNS" in ''|*[!0-9]*) echo "osier-bench-js: OSIER_BENCH_RUNS must be a positive integer" >&2; exit 2 ;; esac
[ "$RUNS" -ge 1 ] || { echo "osier-bench-js: OSIER_BENCH_RUNS must be >= 1" >&2; exit 2; }

for tool in node awk sed sort date head grep cmp timeout; do
  command -v "$tool" >/dev/null 2>&1 || { echo "osier-bench-js: $tool not on PATH" >&2; exit 2; }
done
[ -x "$ROOT/vendor/qbe/qbe" ] || { echo "osier-bench-js: vendor/qbe/qbe is not built (make -C vendor/qbe)" >&2; exit 2; }
[ -f "$RUNJS" ] || { echo "osier-bench-js: osier-compiler/run.js missing" >&2; exit 2; }
[ -x "$FALLBACK" ] || { echo "osier-bench-js: tools/wasm/wasm-fallback.sh missing or not executable" >&2; exit 2; }
command -v wasm2js >/dev/null 2>&1 || { echo "osier-bench-js: wasm2js not on PATH (binaryen; see Containerfile)" >&2; exit 2; }

# ---- program selection ----------------------------------------------------
want=()
for a in "$@"; do
  case "$a" in
    -*) echo "osier-bench-js: unknown option '$a' (usage: osier-bench-js.sh [program ...])" >&2; exit 2 ;;
    *)  want+=("$a") ;;
  esac
done
selected=()
for src in "$SUITE"/*.elm; do
  [ -f "$src" ] || continue
  name="$(basename "$src" .elm)"
  if [ "${#want[@]}" -eq 0 ]; then
    selected+=("$src")
  else
    for w in "${want[@]}"; do
      [ "$w" = "$name" ] && selected+=("$src")
    done
  fi
done
if [ "${#selected[@]}" -eq 0 ]; then
  echo "osier-bench-js: no such suite program: ${want[*]:-<suite empty>}" >&2
  exit 2
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/osier-bench-js.XXXXXX")" || { echo "osier-bench-js: mktemp failed" >&2; exit 2; }
trap 'rm -rf "$TMP"' EXIT

# ---- the host, stated rather than assumed ---------------------------------
LOAD="$(sed -n 's/^\([0-9.]*\).*/\1/p' /proc/loadavg 2>/dev/null || echo '?')"
TMPFREE="$(df -h "$TMP" 2>/dev/null | awk 'NR==2 {print $4}')"
echo "osier-bench-js: ${#selected[@]} programs x 3 arms, $STAT of $RUNS run(s), timeout ${RUN_TIMEOUT}s, native heap ${HEAP_MB}MB"
echo "osier-bench-js: scratch $TMP (${TMPFREE:-?} free), host load average $LOAD ($(nproc) cores) — a SHARED host, not a quiet box"

# ---- timing ---------------------------------------------------------------
LAST_MS=0
LAST_RC=0
run_timed() { # <prefix> <cmd...>
  local prefix="$1"; shift
  local t0 t1
  t0="$(date +%s%N)"
  set +e
  timeout "$RUN_TIMEOUT" "$@" >"$prefix.out" 2>"$prefix.err"
  LAST_RC=$?
  set -e
  t1="$(date +%s%N)"
  LAST_MS=$(( (t1 - t0) / 1000000 ))
}

# <file> -> the median (lower median, the same rule osier-bench.sh's
# pick_stat uses) of one integer per line, or the best.
stat_of() {
  local f="$1" n
  n="$(wc -l < "$f")"
  if [ "$STAT" = "best" ]; then
    sort -n "$f" | head -1
  else
    sort -n "$f" | sed -n "$(( (n + 1) / 2 ))p"
  fi
}

# ---- result accumulation --------------------------------------------------
declare -A R_STATUS R_NAT R_JS R_FB R_NBIN R_JART R_SIDE R_WASM R_TCN R_TCJ R_TCF R_NOTE
R_NAME=(); R_SHAPE=()
FAIL=0
note_fail() { echo "osier-bench-js: FAIL $1" >&2; FAIL=1; }

for src in "${selected[@]}"; do
  name="$(basename "$src" .elm)"
  mod="$(awk '/^[[:space:]]*module[[:space:]]/{print $2; exit}' "$src")"
  entry="$mod.main"
  shape="$(sed -n 's/^-- SHAPE: \([^ ]*\) .*/\1/p' "$src" | head -1)"
  R_NAME+=("$name"); R_SHAPE+=("${shape:-?}")
  work="$TMP/$name"
  mkdir -p "$work"
  R_STATUS["$name"]="?"
  R_NOTE["$name"]=""
  R_NAT["$name"]=""; R_JS["$name"]=""; R_FB["$name"]=""
  R_NBIN["$name"]=""; R_JART["$name"]=""; R_SIDE["$name"]=""; R_WASM["$name"]=""
  R_TCN["$name"]=""; R_TCJ["$name"]=""; R_TCF["$name"]=""

  # ---------- build: native (qbe + cc) ----------
  t0="$(date +%s%N)"
  set +e
  bin="$("$QBE_MK" "tools/bench/suite/$name.elm" "$entry" "$work/nat" 2>"$work/nat.build.err" | tail -1)"
  rc=$?
  set -e
  t1="$(date +%s%N)"
  R_TCN["$name"]=$(( (t1 - t0) / 1000000 ))
  if [ "$rc" -ne 0 ] || [ ! -x "$bin" ]; then
    R_STATUS["$name"]="NOT-MEASURED"
    R_NOTE["$name"]="native build failed: $(head -c 140 "$work/nat.build.err" | tr '\n' ' ')"
    note_fail "$name (native build)"
    continue
  fi
  R_NBIN["$name"]="$(stat -c%s "$bin")"

  # ---------- build: js/wasm ----------
  art="$work/$name.js"
  t0="$(date +%s%N)"
  set +e
  OSIER_BACKEND=js QBE_WORDWIDTH=32 QBE_ENTRY="$entry" node "$RUNJS" "tools/bench/suite/$name.elm" "$art" \
      >"$work/js.build.log" 2>&1
  rc=$?
  set -e
  t1="$(date +%s%N)"
  R_TCJ["$name"]=$(( (t1 - t0) / 1000000 ))
  if [ "$rc" -ne 0 ] || [ ! -s "$art" ]; then
    R_STATUS["$name"]="NOT-MEASURED"
    R_NOTE["$name"]="js compile refused (rc=$rc): $(tail -c 160 "$work/js.build.log" | tr '\n' ' ')"
    continue
  fi
  R_JART["$name"]="$(stat -c%s "$art")"
  R_WASM["$name"]="$(sed -n 's/^var \$wasmB64 = "\(.*\)";$/\1/p' "$art" | base64 -d 2>/dev/null | wc -c)"

  # ---------- probe: one run per arm, correctness + a timeout wall ----------
  # The probe is NOT part of the medians.  It is the cross-check (all arms must
  # print the native arm's bytes) and it is where a fixture too slow to measure
  # is caught: a timeout here names the arm and skips the timed loop.
  run_timed "$work/probe.nat" env QBE_HEAP_MB="$HEAP_MB" "$bin" "$entry"
  if [ "$LAST_RC" -ne 0 ]; then
    R_STATUS["$name"]="NOT-MEASURED"
    R_NOTE["$name"]="native probe rc=$LAST_RC: $(head -c 120 "$work/probe.nat.err" | tr '\n' ' ')"
    note_fail "$name (native probe)"
    continue
  fi
  run_timed "$work/probe.js" node "$art"
  if [ "$LAST_RC" -eq 124 ]; then
    R_STATUS["$name"]="NOT-MEASURED"
    R_NOTE["$name"]="wasm probe TIMED OUT after ${RUN_TIMEOUT}s (the fallback was not probed: wasm2js is the slower arm)"
    continue
  fi
  if [ "$LAST_RC" -ne 0 ]; then
    R_STATUS["$name"]="NOT-MEASURED"
    R_NOTE["$name"]="wasm probe rc=$LAST_RC: $(head -c 140 "$work/probe.js.err" | tr '\n' ' ')"
    note_fail "$name (wasm probe)"
    continue
  fi
  if ! cmp -s "$work/probe.nat.out" "$work/probe.js.out"; then
    R_STATUS["$name"]="FAIL"
    R_NOTE["$name"]="wasm DISAGREES: native='$(head -c 40 "$work/probe.nat.out")' wasm='$(head -c 40 "$work/probe.js.out")'"
    note_fail "$name (native vs wasm disagreement)"
    continue
  fi

  t0="$(date +%s%N)"
  set +e
  "$FALLBACK" "$art" >"$work/fb.build.log" 2>&1
  rc=$?
  set -e
  t1="$(date +%s%N)"
  R_TCF["$name"]=$(( (t1 - t0) / 1000000 ))
  if [ "$rc" -ne 0 ] || [ ! -s "${art%.js}.fallback.js" ]; then
    R_STATUS["$name"]="PARTIAL"
    R_NOTE["$name"]="fallback sidecar build failed: $(tail -c 140 "$work/fb.build.log" | tr '\n' ' ')"
    continue
  fi
  R_SIDE["$name"]="$(stat -c%s "${art%.js}.fallback.js")"
  run_timed "$work/probe.fb" env OSIER_NO_WASM=1 node "$art"
  if [ "$LAST_RC" -eq 124 ]; then
    R_STATUS["$name"]="PARTIAL"
    R_NOTE["$name"]="fallback probe TIMED OUT after ${RUN_TIMEOUT}s (wasm arm completed, so only the sidecar is unmeasured)"
    continue
  fi
  if [ "$LAST_RC" -ne 0 ]; then
    R_STATUS["$name"]="PARTIAL"
    R_NOTE["$name"]="fallback probe rc=$LAST_RC: $(head -c 140 "$work/probe.fb.err" | tr '\n' ' ')"
    continue
  fi
  if ! cmp -s "$work/probe.nat.out" "$work/probe.fb.out"; then
    R_STATUS["$name"]="FAIL"
    R_NOTE["$name"]="fallback DISAGREES: native='$(head -c 40 "$work/probe.nat.out")' fallback='$(head -c 40 "$work/probe.fb.out")'"
    note_fail "$name (native vs fallback disagreement)"
    continue
  fi

  # ---------- the timed loop: arms ALTERNATED within each round ----------
  : >"$work/nat.ms"; : >"$work/js.ms"; : >"$work/fb.ms"
  bad=0
  for ((i = 0; i < RUNS; i++)); do
    run_timed "$work/nat.$i" env QBE_HEAP_MB="$HEAP_MB" "$bin" "$entry"
    [ "$LAST_RC" -eq 0 ] || { bad=1; note_fail "$name (native run $i rc=$LAST_RC)"; break; }
    echo "$LAST_MS" >>"$work/nat.ms"
    cmp -s "$work/probe.nat.out" "$work/nat.$i.out" || { bad=1; note_fail "$name (native run $i printed different bytes)"; break; }

    run_timed "$work/js.$i" node "$art"
    [ "$LAST_RC" -eq 0 ] || { bad=1; note_fail "$name (wasm run $i rc=$LAST_RC)"; break; }
    echo "$LAST_MS" >>"$work/js.ms"
    cmp -s "$work/probe.nat.out" "$work/js.$i.out" || { bad=1; note_fail "$name (wasm run $i printed different bytes)"; break; }

    run_timed "$work/fb.$i" env OSIER_NO_WASM=1 node "$art"
    [ "$LAST_RC" -eq 0 ] || { bad=1; note_fail "$name (fallback run $i rc=$LAST_RC)"; break; }
    echo "$LAST_MS" >>"$work/fb.ms"
    cmp -s "$work/probe.nat.out" "$work/fb.$i.out" || { bad=1; note_fail "$name (fallback run $i printed different bytes)"; break; }
  done
  [ "$bad" -eq 0 ] || { R_STATUS["$name"]="FAIL"; continue; }

  R_STATUS["$name"]="OK"
  R_NAT["$name"]="$(stat_of "$work/nat.ms")"
  R_JS["$name"]="$(stat_of "$work/js.ms")"
  R_FB["$name"]="$(stat_of "$work/fb.ms")"
  echo "osier-bench-js: $name done (native ${R_NAT[$name]} ms, wasm ${R_JS[$name]} ms, fallback ${R_FB[$name]} ms)"
done

# ---- the table ------------------------------------------------------------
ratio() { # <num> <den> -> two decimals
  awk -v a="$1" -v b="$2" 'BEGIN { if (b <= 0 || a == "") { printf "-" } else { printf "%.1f", a / b } }'
}

echo
echo "======================= JS/WASM ARM vs NATIVE ($STAT of $RUNS) ======================="
printf '%-14s %-11s %10s %10s %7s %10s %7s\n' program shape native_ms wasm_ms ratio fallback_ms ratio
for i in "${!R_NAME[@]}"; do
  n="${R_NAME[$i]}"
  case "${R_STATUS[$n]}" in OK|PARTIAL) ;; *) continue ;; esac
  printf '%-14s %-11s %10s %10s %7s %10s %7s\n' \
    "$n" "${R_SHAPE[$i]}" "${R_NAT[$n]}" "${R_JS[$n]}" \
    "$(ratio "${R_JS[$n]}" "${R_NAT[$n]}")" "${R_FB[$n]:--}" \
    "$(ratio "${R_FB[$n]:-}" "${R_NAT[$n]}")"
done
echo "times are $STAT of $RUNS run(s) per arm, in ms, arms alternated; ratio = arm/native;"
echo "'-' in a fallback column = that arm is unmeasured for the fixture (see the last section)"

# ---- totals ---------------------------------------------------------------
# TWO sets, summed separately: a PARTIAL row's fallback is unmeasured, so it
# must not be folded into the three-arm total (its native/wasm would inflate
# the other two arms' denominator).
sn3=0; sj3=0; sf3=0; nok=0
sn2=0; sj2=0; npartial=0
for n in "${R_NAME[@]}"; do
  case "${R_STATUS[$n]}" in
    OK)      sn3=$((sn3 + R_NAT[$n])); sj3=$((sj3 + R_JS[$n])); sf3=$((sf3 + R_FB[$n])); nok=$((nok + 1)) ;;
    PARTIAL) sn2=$((sn2 + R_NAT[$n])); sj2=$((sj2 + R_JS[$n])); npartial=$((npartial + 1)) ;;
  esac
done
echo
echo "---- totals ----"
if [ "$nok" -gt 0 ]; then
  printf 'all three arms, %d fixture(s): native %d ms  wasm %d ms (x%s)  fallback %d ms (x%s)\n' \
    "$nok" "$sn3" "$sj3" "$(ratio "$sj3" "$sn3")" "$sf3" "$(ratio "$sf3" "$sn3")"
fi
if [ "$npartial" -gt 0 ]; then
  printf 'wasm only, %d fixture(s): native %d ms  wasm %d ms (x%s)  (fallback unmeasured)\n' \
    "$npartial" "$sn2" "$sj2" "$(ratio "$sj2" "$sn2")"
fi

# ---- artifact sizes -------------------------------------------------------
echo
echo "---- artifact sizes (bytes) ----"
printf '%-14s %10s %10s %10s %10s\n' program native_bin js_artifact wasm_module fallback_js
for i in "${!R_NAME[@]}"; do
  n="${R_NAME[$i]}"
  case "${R_STATUS[$n]}" in
    OK|PARTIAL) printf '%-14s %10s %10s %10s %10s\n' "$n" "${R_NBIN[$n]:--}" "${R_JART[$n]:--}" "${R_WASM[$n]:--}" "${R_SIDE[$n]:--}" ;;
  esac
done

# ---- compile times --------------------------------------------------------
echo
echo "---- compile times (ms, one build per arm, never inside a run) ----"
printf '%-14s %10s %10s %10s\n' program native_qbe_cc js_compile fallback_build
tn=0; tj=0; tf=0
for i in "${!R_NAME[@]}"; do
  n="${R_NAME[$i]}"
  [ -n "${R_TCN[$n]}" ] || continue
  printf '%-14s %10s %10s %10s\n' "$n" "${R_TCN[$n]}" "${R_TCJ[$n]:--}" "${R_TCF[$n]:--}"
  tn=$((tn + ${R_TCN[$n]:-0})); tj=$((tj + ${R_TCJ[$n]:-0})); tf=$((tf + ${R_TCF[$n]:-0}))
done
printf '%-14s %10s %10s %10s\n' TOTAL "$tn" "$tj" "$tf"

# ---- what was not measured, and why --------------------------------------
echo
echo "---- not measured, and why ----"
any=0
for i in "${!R_NAME[@]}"; do
  n="${R_NAME[$i]}"
  if [ "${R_STATUS[$n]}" != "OK" ]; then
    any=1
    printf '  %-14s %-12s %s\n' "$n" "${R_STATUS[$n]}" "${R_NOTE[$n]}"
  fi
done
[ "$any" = 0 ] && echo "  (none: every fixture was measured on all three arms and every arm agreed)"

echo
if [ "$FAIL" = 0 ]; then
  echo "osier-bench-js: OK — every measured arm agreed byte-for-byte with native ($STAT of $RUNS, load $LOAD)"
else
  echo "osier-bench-js: FAIL — see the FAIL lines above" >&2
fi
exit "$FAIL"
